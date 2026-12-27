import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/installed_file.dart';
import 'package:mod_manager_flutter/models/mod_download.dart';
import 'package:mod_manager_flutter/models/mod_origin.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/screens/dialogs/remove_patch_flow.dart';
import 'package:mod_manager_flutter/services/backup/snapshot_service.dart';
import 'package:mod_manager_flutter/services/layer_store.dart';
import 'package:mod_manager_flutter/services/patch_record.dart';
import 'package:mod_manager_flutter/services/update_apply/update_applier.dart';
import 'package:mod_manager_flutter/services/update_apply/update_write_route.dart';
import 'package:mod_manager_flutter/services/update_check.dart';
import 'package:mod_manager_flutter/utils/notifications.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';
import 'package:path/path.dart' as p;

import 'support/localized_harness.dart';
import 'support/origin_shorthand.dart';
import 'support/recording_service.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// A snapshot store with no room for any snapshot.
class _RefusingSnapshots extends SnapshotService {
  _RefusingSnapshots(String rootPath) : super(rootPath: rootPath);

  @override
  Future<SnapshotAttempt> take({
    required String modName,
    required String modUid,
    required Directory modFolder,
    required SnapshotReason reason,
    String? version,
    String? versionLabel,
    DateTime? now,
  }) async =>
      const SnapshotAttempt.refused((requiredBytes: 2, availableBytes: 1));
}

/// A mod that is off and stays off.
class _Off implements ModActivationPort {
  @override
  Future<bool> isActive(String modName) async => false;

  @override
  Future<bool> activate(String modName) async => true;

  @override
  Future<bool> deactivate(String modName) async => true;
}

/// An empty library held in memory that tells [onRead] each time it is read.
class _CountedLibrary extends LibraryNotifier {
  _CountedLibrary(this.onRead);

  final void Function() onRead;

  @override
  FutureOr<List<ModInfo>> build() {
    onRead();
    return const <ModInfo>[];
  }
}

/// **Taking a patch out, from the press to the bytes.**
///
/// The three pieces of this were each covered on their own and never together:
/// `patch_removal_test` decides what should happen, `remove_patch_test` performs
/// a decided plan, and `remove_patch_confirm_test` renders one. What none of them
/// can see is the wiring — that the plan on screen is the plan that runs, that
/// declining writes nothing, and that the record and the files change in the
/// same act.
///
/// It runs against a real library in a temp directory ([TempLibrary]) because
/// the whole subject is a write: the mod's own file coming back is a byte
/// comparison, and a fake filesystem would replace it with an assertion that the
/// fake was called.
void main() {
  const modName = 'Ellen Swimsuit';
  const patchId = 605460;
  const store = LayerStore();

  late TempLibrary library;
  bool? changed;

  setUp(() async {
    library = await TempLibrary.create(prefix: 'zzz_remove_patch_flow_');
    changed = null;
  });

  /// One layer over the mod, recording both kinds of file a patch writes, every layer named as the scan names them,
  /// and the folder's `patch_files` derived from it as an install writes it.
  ModOrigin patchRecord({bool ini = true, bool added = true, int? page = patchId}) => withRebuiltPatchFiles(originFixture(
        modId: 100,
        modIdConfidence: OriginConfidence.exact,
        patches: [
          patchFixture(
            modId: page,
            files: [
              if (ini)
                const InstalledFile(
                    path: 'Ellen.ini', role: InstalledFileRole.replaced),
              if (added)
                const InstalledFile(
                    path: 'Textures/Patch.dds', role: InstalledFileRole.added),
            ],
          ),
        ],
      ).withLayerUids());

  /// The folder as it is after installing a patch over a mod: one of the mod's
  /// own files written over with the original kept, and one file the patch added.
  ///
  /// [keepOriginal] false stands in for a folder patched before the store
  /// existed, or one whose store could not be written.
  Future<ModOrigin> patchedFolder(
    WidgetTester tester, {
    bool keepOriginal = true,
    int? page = patchId,
  }) async {
    library.createMod(modName);
    library.write(modName, 'Ellen.ini', 'the mod');
    final origin = patchRecord(page: page);
    await tester.runAsync(() async {
      if (keepOriginal) {
        await store.keep(
          modFolder: library.modFolder(modName),
          uid: origin.base!.uid!,
          relativePath: 'Ellen.ini',
        );
      }
      await library.writeOrigin(modName, origin);
    });
    // After the store, the way an install writes it.
    library.write(modName, 'Ellen.ini', 'the patch');
    library.write(modName, 'Textures/Patch.dds', 'the patch');
    return origin;
  }

  /// Mounts the flow behind a button, so the confirmation is reached the way the
  /// menu reaches it and the return value is the one the caller rescans on.
  ///
  /// With [container], the notifications are read back from it.
  Future<void> press(WidgetTester tester, ModOrigin origin,
      {ProviderContainer? container}) async {
    await pumpLocalized(
      tester,
      Consumer(
        builder: (context, ref, _) => ElevatedButton(
          onPressed: () async {
            changed = await removePatchFlow(
              context,
              mod: ModInfo(
                id: modName,
                name: modName,
                characterId: 'ellen',
                isActive: false,
                origin: origin,
              ),
              patch: origin.patches.single,
              patchName: 'Ellen Fix',
            );
          },
          child: const Text('open'),
        ),
      ),
      overrides: container == null ? library.overrides : null,
      container: container,
    );
    expectBuilt(ElevatedButton);
    await tapWithIo(tester, find.text('open'));
  }

  /// Waits on the real event loop until the flow has returned, as [undo] waits for its card: a fixed wait would read
  /// the card before a slow write has turned it into its result.
  Future<void> untilDone(WidgetTester tester) async {
    for (var i = 0; i < 100 && changed == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(changed, isNotNull, reason: 'the flow never ended');
    await tester.pumpAndSettle();
  }

  /// Presses Remove patch and waits until the flow has returned.
  Future<void> confirm(WidgetTester tester) async {
    await tester.runAsync(() => tester.tap(find.text('Remove patch')));
    await untilDone(tester);
  }

  /// A container over the temp library, and every Working card its stack
  /// raises from now on, as each first appeared.
  ({ProviderContainer container, List<AppNotification> working}) watched() {
    final container = testContainer(overrides: library.overrides);
    addTearDown(container.dispose);
    final working = <AppNotification>[];
    final listening = container.listen<List<AppNotification>>(
        notificationsProvider, (_, next) {
      for (final n in next) {
        if (n.kind == NotificationKind.working &&
            !working.any((w) => w.id == n.id)) {
          working.add(n);
        }
      }
    });
    addTearDown(listening.close);
    return (container: container, working: working);
  }

  /// Presses the stack's only card's Undo, on the real event loop, and waits
  /// for the card it raises to become its result.
  Future<AppNotification> undo(
      WidgetTester tester, ProviderContainer container) async {
    final card = container.read(notificationsProvider).single;
    await tester.runAsync(() async =>
        card.actions.singleWhere((a) => a.label == 'Undo').onPressed());
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      final now = container.read(notificationsProvider);
      if (now.isNotEmpty &&
          now.last.kind != NotificationKind.working &&
          now.last.id != card.id) {
        break;
      }
    }
    return container.read(notificationsProvider).last;
  }

  testWidgets('a Working card shows while it runs and becomes the Done, with an Undo',
      (tester) async {
    final origin = await patchedFolder(tester);
    final run = watched();
    await press(tester, origin, container: run.container);
    expect(run.working, isEmpty,
        reason: 'nothing runs while the question is on screen');

    await confirm(tester);

    expect([for (final n in run.working) (n.title, n.body, n.characterId)],
        [('Taking the patch out…', 'Ellen Fix', 'ellen')]);
    final done = run.container.read(notificationsProvider).single;
    expect(done.id, run.working.single.id,
        reason: 'the same card, turned into its result');
    expect((done.kind, done.title, done.body),
        (NotificationKind.done, 'Patch removed', 'Ellen Fix'));
    expect([for (final a in done.actions) a.label], ['Undo']);
  });

  testWidgets('Undo puts the patch back, its record and kept originals too',
      (tester) async {
    final origin = await patchedFolder(tester);
    final run = watched();
    await press(tester, origin, container: run.container);
    await confirm(tester);
    expect(library.originOf(modName)!.patches, isEmpty);

    final result = await undo(tester, run.container);

    expect((result.kind, result.title, result.body),
        (NotificationKind.done, 'Patch put back', 'Ellen Fix'));
    expect(result.actions, isEmpty, reason: 'an undo is not offered again');
    expect(run.working.last.title, 'Putting the patch back…');
    expect(library.read(modName, 'Ellen.ini'), 'the patch');
    expect(library.read(modName, 'Textures/Patch.dds'), 'the patch');
    expect(library.originOf(modName)!.patches.single.modId, patchId);
    late Set<(String, String)> kept;
    await tester.runAsync(() async {
      kept = await store.held(library.modFolder(modName));
    });
    expect(kept, {(origin.base!.uid!, 'ellen.ini')},
        reason: 'the mod\'s own files are kept again, for the next removal');
  });

  testWidgets('an Undo that fails says what to do and can be pressed again', (tester) async {
    final origin = await patchedFolder(tester);
    final run = watched();
    await press(tester, origin, container: run.container);
    await confirm(tester);
    // Part of the saved copy can't be read, as a file another program holds.
    final saved = p.join(library.snapshots.rootPath, library.uidOf(modName)!, library.snapshotsOf(modName).single, 'files', 'Ellen.ini');
    Process.runSync('chmod', ['000', saved]);
    addTearDown(() => Process.runSync('chmod', ['600', saved]));

    final result = await undo(tester, run.container);

    expect((result.kind, result.title), (NotificationKind.error, "Couldn't put the patch back"));
    expect(result.body, contains('then try again'));
    expect(result.body, endsWith("The mod stays off until it's restored."));
    expect([for (final a in result.actions) a.label], ['Try again']);
  });

  testWidgets('Undo with the copy gone says so and changes nothing',
      (tester) async {
    final origin = await patchedFolder(tester);
    final run = watched();
    await press(tester, origin, container: run.container);
    await confirm(tester);
    // As pruning or the list of previous versions would delete it.
    final snapshot = Directory(p.join(library.snapshots.rootPath,
        library.uidOf(modName)!, library.snapshotsOf(modName).single));
    await tester.runAsync(() => snapshot.delete(recursive: true));

    final result = await undo(tester, run.container);

    expect((result.kind, result.title, result.body), (
      NotificationKind.error,
      "Couldn't put the patch back",
      'The copy saved before the patch was taken out is no longer kept.',
    ));
    expect(result.actions, isEmpty, reason: 'pressing it again could never work');
    expect(library.read(modName, 'Ellen.ini'), 'the mod');
    expect(library.originOf(modName)!.patches, isEmpty);
  });

  testWidgets('confirming puts the mod back and takes the patch away',
      (tester) async {
    final origin = await patchedFolder(tester);
    expect(origin.ingest!.patchFiles, ['Ellen.ini', 'Textures/Patch.dds']);
    await press(tester, origin);

    // The plan reached the screen before anything was touched.
    expect(find.text('Remove this patch?'), findsOneWidget);
    expect(library.has(modName, 'Textures/Patch.dds'), isTrue);

    await confirm(tester);

    expect(changed, isTrue);
    expect(library.read(modName, 'Ellen.ini'), 'the mod',
        reason: "the mod's own file has to come back, not stay patched");
    expect(library.has(modName, 'Textures/Patch.dds'), isFalse);
    expect(find.text('Patch removed'), findsOneWidget);

    // The record and the files change together: a `patch_files` still naming a
    // patch that has gone would have the next base update set aside files
    // nothing owns.
    final onDisk = library.originOf(modName);
    expect(onDisk!.patches, isEmpty);
    expect(onDisk.base?.modId, 100);
    expect(onDisk.ingest?.patchFiles ?? const <String>[], isEmpty);
  });

  testWidgets("a base update after the last patch is out keeps the new version's files", (tester) async {
    final origin = await patchedFolder(tester);
    await press(tester, origin);
    await confirm(tester);

    final after = library.originOf(modName);
    final route = updateWriteRoute(origin: after, subject: const DownloadKey.base(100));
    expect(route.patchFiles, isEmpty, reason: 'no patch is left to set aside');
    final applier = UpdateApplier(snapshots: library.snapshots, activation: _Off());
    final source = Directory(p.join(library.root.path, 'extract', 'v2'))..createSync(recursive: true);
    File(p.join(source.path, 'Ellen.ini')).writeAsStringSync('the mod v2');
    late UpdateApplyResult result;
    await tester.runAsync(() async {
      final preview = await applier.preview(modFolder: library.modFolder(modName), incomingFolders: [source.path]);
      result = await applier.applyBaseThenPatch(
        modName: modName,
        modFolder: library.modFolder(modName),
        preview: preview,
        patchFiles: route.patchFiles,
      );
    });

    expect(result.success, isTrue);
    expect(library.read(modName, 'Ellen.ini'), 'the mod v2', reason: "the old mod's file is not put back over it");
  });

  testWidgets('the displaced originals are dropped once they are back',
      (tester) async {
    final origin = await patchedFolder(tester);
    await press(tester, origin);
    await confirm(tester);

    // Nothing may be left in the folder that no record explains — an
    // unreferenced store is dead weight forever, and on a re-import there is
    // nothing left to say which patch it belonged to.
    late Set<(String, String)> remaining;
    await tester.runAsync(() async {
      remaining = await store.held(library.modFolder(modName));
    });
    expect(remaining, isEmpty);
  });

  testWidgets('a snapshot exists before the folder is changed', (tester) async {
    final origin = await patchedFolder(tester);
    await press(tester, origin);
    expect(library.snapshotsOf(modName), isEmpty,
        reason: 'nothing may be written while the question is still on screen');

    await confirm(tester);

    expect(library.snapshotsOf(modName), hasLength(1),
        reason: '"Restore a previous version…" is the way back from this');
  });

  /// A container over the temp library holding a session verdict for the folder that names the patch's layer.
  ProviderContainer withVerdict() {
    final container = watched().container;
    container.read(modUpdateChecksProvider.notifier).state = {
      modName: const UpdateCheck(outcome: UpdateOutcome.updateAvailable, subject: DownloadKey.patch(patchId)),
      'Another mod': const UpdateCheck(outcome: UpdateOutcome.upToDate),
    };
    return container;
  }

  testWidgets("taking the patch out drops the folder's verdict and only that one", (tester) async {
    final origin = await patchedFolder(tester);
    final container = withVerdict();
    await press(tester, origin, container: container);
    await confirm(tester);

    expect(changed, isTrue);
    expect(container.read(modUpdateChecksProvider).keys, ['Another mod'],
        reason: 'the verdict can name the layer that is gone');
  });

  testWidgets("a patch whose files are gone also drops the folder's verdict", (tester) async {
    final origin = await patchedFolder(tester);
    library.deleteMod(modName);
    library.createMod(modName);
    await tester.runAsync(() => library.writeOrigin(modName, origin));
    final container = withVerdict();

    await press(tester, origin, container: container);

    expect(changed, isTrue);
    expect(container.read(modUpdateChecksProvider).keys, ['Another mod']);
  });

  testWidgets("declining keeps the folder's verdict", (tester) async {
    final origin = await patchedFolder(tester);
    final container = withVerdict();
    await press(tester, origin, container: container);

    await tapWithIo(tester, find.text('Cancel'));

    expect(changed, isFalse);
    expect(container.read(modUpdateChecksProvider).keys, {modName, 'Another mod'});
  });

  testWidgets('declining changes nothing at all', (tester) async {
    final origin = await patchedFolder(tester);
    await press(tester, origin);

    await tapWithIo(tester, find.text('Cancel'));

    expect(changed, isFalse);
    expect(library.read(modName, 'Ellen.ini'), 'the patch');
    expect(library.has(modName, 'Textures/Patch.dds'), isTrue);
    expect(library.originOf(modName)!.patches, hasLength(1));
    expect(library.snapshotsOf(modName), isEmpty);
  });

  testWidgets('a patch whose files are gone loses only its record',
      (tester) async {
    final origin = await patchedFolder(tester);
    library.deleteMod(modName);
    library.createMod(modName);
    await tester.runAsync(() => library.writeOrigin(modName, origin));

    await press(tester, origin);

    // No question, because there is nothing to agree to — the folder
    // demonstrably does not hold this patch any more.
    expect(find.text('Remove this patch?'), findsNothing);
    expect(
        find.text('That patch is not in this folder any more'), findsOneWidget);
    expect(changed, isTrue);
    expect(library.originOf(modName)!.patches, isEmpty);
  });

  testWidgets("a patch whose files are gone and whose record can't be written says it couldn't remove it", (tester) async {
    final origin = await patchedFolder(tester);
    library.deleteMod(modName);
    library.createMod(modName);
    await tester.runAsync(() => library.writeOrigin(modName, origin));
    final service = RecordingService(library)..failOriginWrites = true;
    final container = testContainer(overrides: service.overrides);
    addTearDown(container.dispose);

    await press(tester, origin, container: container);
    await untilDone(tester);

    final card = container.read(notificationsProvider).single;
    expect((card.kind, card.title), (NotificationKind.error, 'Could not remove the patch'));
    expect(changed, isFalse);
    expect(library.originOf(modName)!.patches, hasLength(1));
  });

  testWidgets("a folder that can't be read whole asks nothing, changes nothing and says so", (tester) async {
    final origin = await patchedFolder(tester);
    final locked = Directory(p.join(library.modFolder(modName).path, 'Locked'))..createSync();
    Process.runSync('chmod', ['000', locked.path]);
    addTearDown(() => Process.runSync('chmod', ['755', locked.path]));
    final container = testContainer(overrides: library.overrides);
    addTearDown(container.dispose);

    await press(tester, origin, container: container);
    await untilDone(tester);

    final card = container.read(notificationsProvider).single;
    expect((card.kind, card.title, card.body), (
      NotificationKind.error,
      'Could not remove the patch',
      "The mod folder couldn't be read whole, so nothing was changed.",
    ));
    expect(find.text('Remove patch'), findsNothing, reason: 'no question is asked');
    expect(changed, isFalse);
    expect(library.read(modName, 'Ellen.ini'), 'the patch');
    expect(library.snapshotsOf(modName), isEmpty);
  });

  testWidgets("the mod's keys are dropped even when the record can't be written",
      (tester) async {
    // The files have moved by then, and the record is the last step.
    final origin = await patchedFolder(tester);
    final service = RecordingService(library)..failOriginWrites = true;
    final container = testContainer(overrides: service.overrides);
    addTearDown(container.dispose);

    await press(tester, origin, container: container);
    await confirm(tester);

    expect(changed, isTrue);
    expect(library.originOf(modName)!.patches, hasLength(1), reason: 'the record write failed');
    expect(library.read(modName, 'Ellen.ini'), 'the mod');
    expect(service.keysDropped, [modName]);
  });

  testWidgets('a Take out that fails reads the library and the saved versions again, and says it failed',
      (tester) async {
    final origin = await patchedFolder(tester);
    var backupsReads = 0;
    var libraryReads = 0;
    final container = testContainer(overrides: [
      modManagerServiceProvider.overrideWith((ref) async => library.service),
      snapshotServiceProvider.overrideWithValue(_RefusingSnapshots(library.snapshots.rootPath)),
      isGameRunningProvider.overrideWithValue(() async => false),
      modBackupsProvider.overrideWith((ref) async {
        backupsReads++;
        return <String>{};
      }),
      libraryProvider.overrideWith(() => _CountedLibrary(() => libraryReads++)),
    ]);
    addTearDown(container.dispose);
    final backups = container.listen(modBackupsProvider, (_, _) {});
    addTearDown(backups.close);
    final mods = container.listen(libraryProvider, (_, _) {});
    addTearDown(mods.close);
    expect((backupsReads, libraryReads), (1, 1));

    await press(tester, origin, container: container);
    await confirm(tester);
    await tester.pump();

    expect(changed, isFalse);
    final card = container.read(notificationsProvider).single;
    expect((card.kind, card.title), (NotificationKind.error, 'Could not remove the patch'));
    expect(library.snapshotsOf(modName), isEmpty, reason: 'nothing was written');
    expect(backupsReads, 2, reason: 'the saved versions are read again');
    expect(libraryReads, 2, reason: 'the library is read again');
  });

  testWidgets("a Take out of a mod whose data can't be saved moves nothing, says why and links the guide", (tester) async {
    final origin = await patchedFolder(tester);
    final before = library.read(modName, 'Ellen.ini');
    final container = testContainer(overrides: [
      modManagerServiceProvider.overrideWith((ref) async => library.service),
      snapshotServiceProvider.overrideWithValue(library.snapshots),
      isGameRunningProvider.overrideWithValue(() async => false),
    ]);
    addTearDown(container.dispose);
    final sidecar = '${library.modFolder(modName).path}/.zzz-mod-manager';
    Process.runSync('chmod', ['555', sidecar]);
    addTearDown(() => Process.runSync('chmod', ['755', sidecar]));

    await press(tester, origin, container: container);
    await confirm(tester);
    await tester.pump();

    expect(changed, isFalse);
    final card = container.read(notificationsProvider).single;
    expect((card.kind, card.title), (NotificationKind.error, 'Could not remove the patch'));
    expect(card.body, contains('so nothing was changed'));
    expect(card.actions, hasLength(1), reason: 'the way to the guide');
    expect(library.read(modName, 'Ellen.ini'), before);
    expect(library.snapshotsOf(modName), isEmpty);
  }, skip: Platform.isWindows);

  testWidgets('a file with no saved original stays, and is warned about first',
      (tester) async {
    library.createMod(modName);
    library.write(modName, 'Ellen.ini', 'the patch');
    final origin = patchRecord(added: false);
    await tester.runAsync(() => library.writeOrigin(modName, origin));

    await press(tester, origin);

    // The one loss on this screen is stated while it can still be declined.
    expect(
      find.textContaining('the version under it was never saved'),
      findsOneWidget,
    );

    await confirm(tester);

    expect(library.read(modName, 'Ellen.ini'), 'the patch',
        reason: "deleting this would take the mod's own file with the patch");
    expect(library.originOf(modName)!.patches, isEmpty);
  });

  testWidgets('a patch dragged in with no page comes out the same way', (tester) async {
    final origin = await patchedFolder(tester, page: null);
    expect(origin.patches.single.modId, isNull);

    await press(tester, origin);
    await confirm(tester);

    expect(changed, isTrue);
    expect(library.read(modName, 'Ellen.ini'), 'the mod');
    expect(library.has(modName, 'Textures/Patch.dds'), isFalse);
    expect(library.originOf(modName)!.patches, isEmpty);
  });

  testWidgets('a middle patch whose files are all covered asks first, changes no file, and drops its copies',
      (tester) async {
    library.createMod(modName);
    library.write(modName, 'Ellen.ini', 'the upper patch');
    final origin = originFixture(
      modId: 100,
      modIdConfidence: OriginConfidence.exact,
      patches: [
        patchFixture(modId: patchId, files: const [InstalledFile(path: 'Ellen.ini', role: InstalledFileRole.replaced)]),
        patchFixture(modId: 611203, files: const [InstalledFile(path: 'Ellen.ini', role: InstalledFileRole.replaced)]),
      ],
    ).withLayerUids();
    final middle = origin.patches.first;
    final folder = library.modFolder(modName);
    await tester.runAsync(() async {
      for (final (uid, text) in [(origin.base!.uid!, 'the mod'), (middle.uid!, 'the lower patch')]) {
        final kept = File(p.join(LayerStore.directoryFor(folder, uid).path, 'Ellen.ini${LayerStore.suffix}'));
        await kept.parent.create(recursive: true);
        await kept.writeAsString(text);
      }
      await library.writeOrigin(modName, origin);
    });

    await pumpLocalized(
      tester,
      Consumer(
        builder: (context, ref, _) => ElevatedButton(
          onPressed: () async {
            changed = await removePatchFlow(
              context,
              mod: ModInfo(id: modName, name: modName, characterId: 'ellen', isActive: false, origin: origin),
              patch: middle,
              patchName: 'Ellen Fix',
            );
          },
          child: const Text('open'),
        ),
      ),
      overrides: library.overrides,
    );
    await tapWithIo(tester, find.text('open'));

    expect(find.text('Remove this patch?'), findsOneWidget, reason: 'it is not "already gone"');
    expect(find.textContaining('also replaced by a patch above this one'), findsOneWidget);
    await confirm(tester);

    expect(changed, isTrue);
    expect(library.read(modName, 'Ellen.ini'), 'the upper patch');
    late Set<(String, String)> held;
    await tester.runAsync(() async => held = await store.held(folder));
    expect(held, {(origin.base!.uid!, 'ellen.ini')});
    expect(library.originOf(modName)!.patches.single.modId, 611203);
  });

  testWidgets('a record that cannot be saved after the files are out is said, not reported as done', (tester) async {
    final origin = await patchedFolder(tester);
    final service = RecordingService(library)..failOriginWrites = true;
    final container = testContainer(overrides: service.overrides);
    addTearDown(container.dispose);

    await press(tester, origin, container: container);
    await confirm(tester);

    expect(library.read(modName, 'Ellen.ini'), 'the mod', reason: 'the files moved');
    final card = container.read(notificationsProvider).single;
    expect((card.kind, card.title), (NotificationKind.warning, 'Patch taken out, but still listed'));
    expect(library.originOf(modName)!.patches, hasLength(1));
  });
}
