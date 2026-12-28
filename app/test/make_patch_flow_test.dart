import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/l10n/app_localizations.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/models/installed_file.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_ingest.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/screens/dialogs/make_patch_flow.dart';
import 'package:zenith/screens/dialogs/make_patch_modal.dart';
import 'package:zenith/screens/dialogs/update_failure_message.dart';
import 'package:zenith/services/update_apply/update_applier.dart';
import 'package:zenith/services/backup/retention.dart';
import 'package:zenith/services/backup/snapshot_service.dart';
import 'package:zenith/services/download/download_queue.dart';
import 'package:zenith/services/download/download_service.dart';
import 'package:zenith/services/folder_contents.dart';
import 'package:zenith/services/mod_manager_service.dart';
import 'package:zenith/services/mod_rollback.dart';
import 'package:zenith/services/patch_refusal.dart';
import 'package:zenith/services/platform_service.dart' show TrashResult;
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/notifications.dart';
import 'package:zenith/utils/state_providers.dart';
import 'package:path/path.dart' as p;

import 'support/addon_record.dart';
import 'support/breaking_snapshots.dart';
import 'support/fake_download_transport.dart';
import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/recording_service.dart';
import 'support/system_temp.dart';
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

/// A snapshot store whose retention throws, after a write that took its snapshot.
class _ThrowingPrune extends SnapshotService {
  _ThrowingPrune(String rootPath) : super(rootPath: rootPath);

  @override
  Future<RetentionPlan> prune() async => throw const FileSystemException('the snapshot store could not be pruned');
}

/// Make this a patch for…'s two writes, against a real library in a temp directory: putting a mod into another and
/// trashing its folder only once that write is recorded, and installing the mod it patches underneath it
/// (`docs/applying-updates.md`, Making an installed mod a patch).
void main() {
  const modName = 'Ellen Fix';
  const targetName = 'Ellen Suit';
  const ownUid = '0aa00001';

  late TempLibrary temp;
  late RecordingService service;
  late ProviderContainer container;
  late AppLocalizations loc;
  late NotificationCenter notify;

  /// Every call of the delete seam: the mod, whether its saved versions went with it, and whether for good.
  final deletes = <(String, bool, bool)>[];

  /// Whether the mod was on when the delete was called.
  bool? onAtDelete;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_make_patch_');
    service = RecordingService(temp);
    deletes.clear();
    onAtDelete = null;
  });

  /// The trash delete, through the temp library's own service so the folder goes to its fake trash.
  Future<DeleteOutcome> delete(String modId, {bool deleteSnapshots = true, bool forGood = false}) async {
    onAtDelete = await temp.service.isModActive(modId);
    deletes.add((modId, deleteSnapshots, forGood));
    return temp.service.deleteMod(modId, deleteSnapshots: deleteSnapshots, forGood: forGood);
  }

  /// The mod's own download, page 300 file 30, as the folder's one layer.
  ModOrigin modRecord({List<ModDownload> extra = const []}) => ModOrigin(
        provenance: OriginProvenance.downloaded,
        source: 'gamebanana',
        ingest: const ModIngest(folders: ['Other'], siblingGroup: 'fix.zip'),
        downloads: [
          const ModDownload(
            uid: ownUid,
            modId: 300,
            modIdConfidence: OriginConfidence.exact,
            name: 'Ellen Fix page',
            fileId: 30,
            versionConfidence: OriginConfidence.inferred,
            files: [
              InstalledFile(path: 'Body.dds', role: InstalledFileRole.added),
              InstalledFile(path: 'New.dds', role: InstalledFileRole.added),
            ],
          ),
          ...extra,
        ],
      );

  ModOrigin targetRecord({List<ModDownload> extra = const [], bool patchShaped = false}) => ModOrigin(
        provenance: OriginProvenance.downloaded,
        source: 'gamebanana',
        ingest: ModIngest(patchShaped: patchShaped),
        downloads: [
          const ModDownload(uid: '0cc00001', modId: 100, modIdConfidence: OriginConfidence.exact, fileId: 10),
          ...extra,
        ],
      );

  String store(String uid, String relative) => '.zenith/layers/$uid/$relative.orig';

  AppNotification card() => container.read(notificationsProvider).last;

  List<String> labels(AppNotification n) => [for (final a in n.actions) a.label];

  group('put it into a mod you already have', () {
    Future<void> mount(WidgetTester tester, {SnapshotService? snapshots}) async {
      container = testContainer(overrides: [
        modManagerServiceProvider.overrideWith((ref) async => service),
        snapshotServiceProvider.overrideWithValue(snapshots ?? temp.snapshots),
        addonStoreProvider.overrideWithValue(temp.addons),
        isGameRunningProvider.overrideWithValue(() async => false),
      ]);
      addTearDown(container.dispose);
      late BuildContext captured;
      await pumpLocalized(
        tester,
        Builder(builder: (context) {
          captured = context;
          return const Text('host');
        }),
        container: container,
      );
      expect(find.text('host'), findsOneWidget);
      loc = captured.loc;
      notify = captured.notify;
    }

    /// The two folders: the mod with a file the target has and one it doesn't, and the target.
    Future<({ModInfo mod, ModInfo target})> folders(
      WidgetTester tester, {
      bool modOn = false,
      bool targetOn = false,
      ModOrigin? mod,
      ModOrigin? target,
    }) async {
      temp.write(modName, 'Body.dds', 'patch body');
      temp.write(modName, 'New.dds', 'new');
      temp.write(targetName, 'Suit.ini', 'suit ini');
      temp.write(targetName, 'Body.dds', 'base body');
      await tester.runAsync(() async {
        await temp.writeOrigin(modName, mod ?? modRecord());
        await temp.writeOrigin(targetName, target ?? targetRecord());
        if (modOn) expect(await temp.service.activateMod(modName), isTrue);
        if (targetOn) expect(await temp.service.activateMod(targetName), isTrue);
      });
      return (
        mod: ModInfo(id: modName, name: modName, characterId: 'ellen', isActive: modOn, origin: mod ?? modRecord()),
        target: ModInfo(
          id: targetName,
          name: targetName,
          characterId: 'ellen',
          isActive: targetOn,
          origin: target ?? targetRecord(),
          uid: temp.uidOf(targetName),
        ),
      );
    }

    Future<void> put(WidgetTester tester, ModInfo mod, ModInfo target) async {
      await tester.runAsync(() => putPatchInto(container, loc, notify, mod: mod, target: target, delete: delete));
      await tester.pump();
    }

    /// Nothing the flow could have changed did: both folders hold what they held, and the target took no snapshot.
    void unchanged() {
      expect(deletes, isEmpty, reason: 'the delete must never run unless the target recorded the write');
      expect(temp.read(modName, 'Body.dds'), 'patch body');
      expect(temp.read(targetName, 'Body.dds'), 'base body');
      expect(temp.has(targetName, 'New.dds'), isFalse);
      expect(temp.originOf(targetName)!.downloads, hasLength(targetRecord().downloads.length));
    }

    testWidgets("the mod's files go into the target as a layer of its page, and its folder goes to the trash, off first",
        (tester) async {
      await mount(tester);
      final pair = await folders(tester, modOn: true);

      await put(tester, pair.mod, pair.target);

      expect(temp.read(targetName, 'Body.dds'), 'patch body');
      expect(temp.read(targetName, 'New.dds'), 'new');
      final layers = temp.originOf(targetName)!.downloads;
      expect(layers, hasLength(2));
      final layer = layers.last;
      expect((layer.modId, layer.fileId, layer.modIdConfidence, layer.versionConfidence),
          (300, 30, OriginConfidence.exact, OriginConfidence.inferred),
          reason: "the mod's page and file go with it at the confidences it had, so its update check moves with it");
      expect(layer.uid, isNotNull);
      expect(layer.uid, isNot(ownUid), reason: 'a uid of its own in the stack, made by the write');
      expect(temp.read(targetName, store('0cc00001', 'Body.dds')), 'base body',
          reason: "the target's replaced file is kept under its owner's uid, so the patch can be taken out");
      expect(temp.has(targetName, store(layer.uid!, 'Body.dds')), isFalse, reason: 'the new layer owns the file on disk');

      expect(deletes, [(modName, false, false)], reason: 'to the trash, with its saved versions kept');
      expect(onAtDelete, isFalse, reason: 'turned off before the delete, so a refusing trash could not turn it back on');
      expect(temp.modFolder(modName).existsSync(), isFalse);
      expect(temp.trash.names, [modName]);

      final done = card();
      expect((done.kind, done.title, done.body), (NotificationKind.done, 'Patch put in', 'Ellen Fix, into Ellen Suit'));
      expect(labels(done), ['Show'], reason: 'no Undo: the target\'s snapshot could not bring the folder back from the trash');
    });

    testWidgets('a mod with no page becomes a layer with no page, named as it was', (tester) async {
      await mount(tester);
      final local = ModOrigin(
        provenance: OriginProvenance.importedFolder,
        tracking: OriginTracking.off,
        downloads: const [ModDownload(uid: ownUid, modId: 300, fileId: 30, name: 'Ellen Fix page')],
      );
      final pair = await folders(tester, mod: local);

      await put(tester, pair.mod, pair.target);

      final layer = temp.originOf(targetName)!.downloads.last;
      expect((layer.modId, layer.fileId, layer.name), (null, null, 'Ellen Fix page'),
          reason: "a Local mod's page would be checked once it sat in a folder that is not Local");
    });

    testWidgets('a snapshot the target cannot take writes nothing and deletes nothing', (tester) async {
      await mount(tester, snapshots: _RefusingSnapshots(temp.snapshots.rootPath));
      final pair = await folders(tester);

      await put(tester, pair.mod, pair.target);

      unchanged();
      expect(card().kind, NotificationKind.error);
    });

    testWidgets("a mod left broken has Restore on the card, which puts its files back; a Restore that fails can be pressed again",
        (tester) async {
      final snapshots = BreakingSnapshots(temp.snapshots.rootPath);
      await mount(tester, snapshots: snapshots);
      final pair = await folders(tester, targetOn: true);
      await tester.runAsync(() => container.read(libraryProvider.future));

      await put(tester, pair.mod, pair.target);

      expect(card().title, '“$targetName” is broken and turned off');
      expect(labels(card()), contains('Restore'));
      Future<void> pressRestore() async {
        final before = card().id;
        await tester.runAsync(() async {
          card().actions.firstWhere((a) => a.label == 'Restore').onPressed();
          for (var i = 0; i < 200 && (card().id == before || card().kind == NotificationKind.working); i++) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
        });
        await tester.pump();
      }

      await pressRestore();
      expect((card().kind, card().title), (NotificationKind.error, "Couldn't restore that version"));
      expect(labels(card()), ['Restore']);

      snapshots.locked = false;
      await pressRestore();
      expect(card().kind, NotificationKind.done);
      expect(temp.read(targetName, 'Body.dds'), 'base body');
      expect(temp.config.activeMods, [targetName]);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('a copy that breaks keeps the mod, puts the other one back and says how to fix it', (tester) async {
      await mount(tester);
      final pair = await folders(tester, modOn: true);
      final unreadable = File(p.join(temp.modFolder(modName).path, 'New.dds'));
      await tester.runAsync(() => Process.run('chmod', ['000', unreadable.path]));
      addTearDown(() => Process.runSync('chmod', ['644', unreadable.path]));

      await put(tester, pair.mod, pair.target);

      expect(deletes, isEmpty);
      expect(temp.read(modName, 'Body.dds'), 'patch body');
      expect(await tester.runAsync(() => temp.service.isModActive(modName)), isTrue);
      final failed = card();
      expect((failed.kind, failed.title, failed.body),
          (NotificationKind.error, 'Nothing was changed',
              'A file in “$targetName” is open in another program, such as the game, or can\'t be changed. The mod was put back as it was.'));
      expect(labels(failed), ['How to fix it']);
    });

    for (final (name, refuse) in <(String, void Function(RecordingService))>[
      ('refused', (s) => s.failOriginWrites = true),
      ('thrown', (s) => s.originWriteError = StateError('the record write threw')),
    ]) {
      testWidgets('a record $name after the files keeps the mod, still on, and offers Restore', (tester) async {
        await mount(tester);
        final pair = await folders(tester, modOn: true);
        refuse(service);

        await put(tester, pair.mod, pair.target);

        expect(deletes, isEmpty, reason: "the target's record is what licenses the delete");
        expect(temp.read(modName, 'Body.dds'), 'patch body');
        expect(await tester.runAsync(() => temp.service.isModActive(modName)), isTrue);
        final failed = card();
        expect((failed.kind, failed.title, failed.body),
            (NotificationKind.error, 'Patch put in, but not recorded', targetName));
        expect(labels(failed), ['Restore', 'How to fix it']);
      });
    }

    testWidgets('a trash that refuses leaves the mod off and says so until closed', (tester) async {
      await mount(tester);
      final pair = await folders(tester, modOn: true);
      temp.trash.answer = TrashResult.unavailable;

      await put(tester, pair.mod, pair.target);

      expect(deletes, [(modName, false, false)]);
      expect(temp.modFolder(modName).existsSync(), isTrue);
      expect(await tester.runAsync(() => temp.service.isModActive(modName)), isFalse,
          reason: 'the target holds its files now, so both on would load them twice');
      final warning = card();
      expect((warning.kind, warning.stays, warning.title), (NotificationKind.warning, true, 'Patch put in, but its folder is still there'));
      expect(warning.body, "Ellen Fix couldn't go to the trash. It's turned off, so its files aren't loaded twice.");
      expect(labels(warning), contains('Open folder'));
    });

    testWidgets("a mod that can't be turned off is kept, not trashed, and the warning says it's still on", (tester) async {
      await mount(tester);
      final pair = await folders(tester, modOn: true);
      service.refuseDeactivation = true;

      await put(tester, pair.mod, pair.target);

      expect(temp.read(targetName, 'New.dds'), 'new', reason: 'the patch is in');
      expect(deletes, isEmpty,
          reason: "the delete would fail to turn it off as well, and turn it back on when the trash refused");
      expect(temp.read(modName, 'Body.dds'), 'patch body');
      expect(await tester.runAsync(() => temp.service.isModActive(modName)), isTrue);
      final warning = card();
      expect((warning.kind, warning.stays, warning.title),
          (NotificationKind.warning, true, 'Patch put in, but its folder is still on'));
      expect(warning.body, "Ellen Fix couldn't be turned off, so its files may load twice. Turn it off, then delete it.");
      expect(labels(warning), ['Open folder']);
    });

    testWidgets('a prune that throws after the write is logged, and the mod still goes to the trash', (tester) async {
      await mount(tester, snapshots: _ThrowingPrune(temp.snapshots.rootPath));
      final pair = await folders(tester, modOn: true);

      await put(tester, pair.mod, pair.target);

      expect(temp.read(targetName, 'New.dds'), 'new');
      expect(deletes, [(modName, false, false)], reason: "a prune is not the placement, so it doesn't stop the flow");
      expect(temp.modFolder(modName).existsSync(), isFalse);
      expect((card().kind, card().title), (NotificationKind.done, 'Patch put in'));
    });

    testWidgets("a mod's shader files going into a target that is on leave the target on", (tester) async {
      await mount(tester);
      File(p.join(temp.root.path, 'd3dx.ini')).writeAsStringSync('[Rendering]\noverride_directory = ShaderFixes\n');
      temp.write(modName, 'ShaderFixes/abc123-ps_replace.txt', 'shader');
      final pair = await folders(tester, modOn: true, targetOn: true);
      final placed = File(p.join(temp.root.path, 'ShaderFixes', 'abc123-ps_replace.txt'));
      expect(placed.existsSync(), isTrue, reason: 'the mod placed its shader file when it came on');

      await put(tester, pair.mod, pair.target);

      expect(await tester.runAsync(() => temp.service.isModActive(targetName)), isTrue,
          reason: 'the same bytes the mod placed are joined, not refused, when the target comes back on');
      expect(placed.readAsStringSync(), 'shader', reason: 'the target holds it once the mod lets go');
      expect(deletes, [(modName, false, false)]);
      expect(card().kind, NotificationKind.done);
    });

    group("the mod's own folder is read whole, and one with no files refused", () {
      testWidgets('a subfolder that cannot be read refuses every pick and the press, with nothing changed', (tester) async {
        await mount(tester);
        final pair = await folders(tester);
        temp.write(modName, 'Sub/Extra.dds', 'extra');
        final sub = Directory(p.join(temp.modFolder(modName).path, 'Sub'));
        await tester.runAsync(() => Process.run('chmod', ['000', sub.path]));
        addTearDown(() => Process.runSync('chmod', ['755', sub.path]));
        const reason =
            "Part of Ellen Fix's folder couldn't be read, so it can't be made a patch. Check that its files can be opened, then try again.";

        final checked = await tester.runAsync(() async => checkMakePatchTarget(
            await readWholeFolderContents(temp.modFolder(modName)), pair.target,
            modsPath: temp.mods.path));
        expect(checked!.refused?.reason, PatchRefusal.unreadablePatch);

        await put(tester, pair.mod, pair.target);

        unchanged();
        expect((card().kind, card().body), (NotificationKind.error, reason));
      });

      testWidgets('a folder holding only its sidecar refuses the press, with nothing changed', (tester) async {
        await mount(tester);
        final pair = await folders(tester);
        temp.modFolder(modName).listSync().whereType<File>().forEach((file) => file.deleteSync());

        final checked = await tester.runAsync(
            () => checkMakePatchTarget(FolderContents.empty, pair.target, modsPath: temp.mods.path));
        expect(checked!.refused?.reason, PatchRefusal.emptyPatch);

        await put(tester, pair.mod, pair.target);

        expect(deletes, isEmpty, reason: 'a layer of no files would be recorded, and the folder trashed');
        expect(temp.modFolder(modName).existsSync(), isTrue);
        expect(temp.originOf(targetName)!.downloads, hasLength(1));
        expect(temp.snapshotsOf(targetName), isEmpty);
        expect((card().kind, card().body),
            (NotificationKind.error, "Ellen Fix's folder holds no files of its own, so there's nothing to make a patch of."));
      });
    });

    testWidgets("a base refused under a record that has its base says so, not that its files couldn't be placed",
        (tester) async {
      await mount(tester);
      final lines = updateFailureMessage(
        loc,
        UpdateApplyResult.failed(UpdateApplyFailure.baseUnderRefused),
        modName,
        container.read(notificationsProvider.notifier),
      );
      expect((lines.title, lines.body), ('Nothing was changed', '“Ellen Fix” now holds more than one mod, so nothing was put underneath it.'));
    });

    testWidgets('no room for the snapshot offers the guide, and a snapshot that failed otherwise does not', (tester) async {
      await mount(tester);
      for (final (room, offered) in [
        ((requiredBytes: 2, availableBytes: 1), ['How to fix it']),
        (null, <String>[]),
      ]) {
        final lines = updateFailureMessage(
          loc,
          UpdateApplyResult.failed(UpdateApplyFailure.snapshot, snapshotNoRoom: room),
          modName,
          container.read(notificationsProvider.notifier),
        );
        expect([for (final a in lines.actions) a.label], offered);
      }
    });

    group('read again at the press, and refused with nothing changed', () {
      Future<void> refused(WidgetTester tester, ModInfo mod, ModInfo target, String reason) async {
        await put(tester, mod, target);
        unchanged();
        final failed = card();
        expect((failed.kind, failed.title, failed.body), (NotificationKind.error, "Couldn't make it a patch", reason));
        expect(temp.snapshotsOf(targetName), isEmpty);
      }

      testWidgets('the target gone', (tester) async {
        await mount(tester);
        final pair = await folders(tester);
        final gone = pair.target.copyWith(id: 'Ellen Gone', name: 'Ellen Gone');
        await put(tester, pair.mod, gone);
        expect(deletes, isEmpty);
        expect(card().body, "Ellen Gone isn't in your library any more.");
        expect(temp.read(modName, 'Body.dds'), 'patch body');
      });

      testWidgets('the mod holding two downloads now', (tester) async {
        await mount(tester);
        final pair = await folders(tester,
            mod: modRecord(extra: const [ModDownload(uid: '0dd00001', modId: 400, modIdConfidence: OriginConfidence.exact)]));
        await refused(tester, pair.mod, pair.target, 'Ellen Fix now holds more than one download.');
      });

      testWidgets('the target replaced by another folder of its name', (tester) async {
        await mount(tester);
        final pair = await folders(tester);
        await refused(tester, pair.mod, pair.target.copyWith(uid: 'not-the-one'),
            'Ellen Suit was replaced by another folder of that name.');
      });

      testWidgets('the mod replaced by another folder of its name', (tester) async {
        await mount(tester);
        final pair = await folders(tester);
        await refused(tester, pair.mod.copyWith(uid: 'not-the-one'), pair.target,
            'Ellen Fix was replaced by another folder of that name.');
        expect(temp.modFolder(modName).existsSync(), isTrue, reason: 'a folder the window never showed is never trashed');
      });

      testWidgets('a target that is a patch with nothing named under it', (tester) async {
        await mount(tester);
        final pair = await folders(tester, target: targetRecord(patchShaped: true));
        await refused(tester, pair.mod, pair.target,
            'Ellen Suit is a patch with nothing named under it. Name the mod it patches first.');
      });

      testWidgets("a target already holding the mod's own file", (tester) async {
        await mount(tester);
        final pair = await folders(tester,
            target: targetRecord(extra: const [ModDownload(uid: '0ee00001', modId: 300, fileId: 30)]));
        await put(tester, pair.mod, pair.target);
        expect(deletes, isEmpty);
        expect(temp.read(targetName, 'Body.dds'), 'base body');
        expect(card().body, "Ellen Suit already holds Ellen Fix's file.");
      });

      for (final addon in [modName, targetName]) {
        testWidgets('$addon an addon now', (tester) async {
          await mount(tester);
          final pair = await folders(tester);
          await tester.runAsync(() => recordAsAddon(container, addon));
          await refused(tester, pair.mod, pair.target,
              '“$addon” is an addon now, so it can only be changed on the Addons page.');
        });
      }

      testWidgets('a target being written', (tester) async {
        await mount(tester);
        final pair = await folders(tester);
        final hold = Completer<void>();
        final writing = whileWritingMod(container, targetName, () => hold.future);
        await refused(tester, pair.mod, pair.target, 'Ellen Suit is being changed or updated. Try again when that\'s done.');
        hold.complete();
        await tester.runAsync(() => writing);
      });
    });
  });

  group('install the mod it patches underneath', () {
    late FakeDownloadTransport transport;
    late Directory systemTemp;
    var ended = false;

    setUp(() {
      transport = FakeDownloadTransport();
      systemTemp = Directory(p.join(temp.root.path, 'system_temp'))..createSync();
      IOOverrides.global = SystemTempIn(systemTemp);
      ended = false;
    });
    tearDown(() => IOOverrides.global = null);

    GbFile serve(int fileId, Map<String, String> files) {
      final archive = Archive();
      for (final entry in files.entries) {
        final bytes = utf8.encode(entry.value);
        archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
      }
      final body = ZipEncoder().encode(archive);
      final url = Uri.parse('https://gamebanana.com/dl/$fileId');
      transport.enqueue(url, body: body);
      return GbFile(idRow: fileId, file: 'base$fileId.zip', filesize: body.length, downloadUrl: '$url');
    }

    /// The mod's folder alone: its own `.ini` and the texture the base has too, recorded with an ingest naming a
    /// folder the base's archive does not have.
    Future<ModInfo> folder(WidgetTester tester, {bool on = false}) async {
      temp.write(modName, 'Fix.ini', 'fix ini');
      temp.write(modName, 'Body.dds', 'patch body');
      await tester.runAsync(() async {
        await temp.writeOrigin(modName, modRecord());
        if (on) expect(await temp.service.activateMod(modName), isTrue);
      });
      return ModInfo(id: modName, name: modName, characterId: 'ellen', isActive: on, origin: modRecord());
    }

    Future<void> combine(WidgetTester tester, ModInfo mod, GbFile file, {int page = 100}) async {
      container = testContainer(overrides: [
        ...service.overrides,
        libraryOf([mod]),
        isGameRunningProvider.overrideWithValue(() async => false),
        downloadServiceProvider.overrideWith(
          (ref) => DownloadService(
            transport: transport,
            directory: Directory(p.join(temp.root.path, 'downloads')),
            progressInterval: const Duration(milliseconds: 10),
            freeSpace: (_) async => 1 << 40,
          ),
        ),
      ]);
      addTearDown(container.dispose);
      await pumpLocalized(
        tester,
        Consumer(
          builder: (context, ref, _) => ElevatedButton(
            onPressed: () async {
              await combineWithBase(context, ref,
                  mod: mod, base: CombineWithBase(modId: page, file: file, name: 'Base page'));
              ended = true;
            },
            child: const Text('combine'),
          ),
        ),
        container: container,
      );
      expectBuilt(ElevatedButton);
      await tester.runAsync(() => tester.tap(find.text('combine')));
    }

    Future<void> pumpUntil(WidgetTester tester, bool Function() done, {String reason = 'it never happened'}) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      expect(done(), isTrue, reason: reason);
    }

    /// Every file of the folder, the sidecar and the stores included, by path.
    Map<String, String> everything() {
      final root = temp.modFolder(modName);
      return {
        for (final file in root.listSync(recursive: true).whereType<File>())
          p.relative(file.path, from: root.path): base64.encode(file.readAsBytesSync()),
      };
    }

    testWidgets('the base goes in under the mod, under a uid made for it, and the folder keeps its name and state',
        (tester) async {
      final mod = await folder(tester, on: true);
      final file = serve(7, {'Base/Base.ini': 'base ini', 'Base/Body.dds': 'base body', 'Base/Face.dds': 'face'});

      await combine(tester, mod, file);
      await pumpUntil(tester, () => ended);

      expect(temp.read(modName, 'Body.dds'), 'patch body', reason: "where both have a file, the mod's wins");
      expect(temp.read(modName, 'Base.ini'), 'base ini',
          reason: "the base's own folder is written, not the one the mod's ingest names");
      expect(temp.read(modName, 'Face.dds'), 'face');
      final origin = temp.originOf(modName)!;
      expect(origin.downloads, hasLength(2));
      final base = origin.downloads.first;
      final own = origin.downloads.last;
      expect((base.modId, base.fileId, base.modIdConfidence), (100, 7, OriginConfidence.exact));
      expect(base.uid, isNotNull);
      expect(base.uid, isNot(ownUid));
      expect((own.modId, own.fileId, own.uid), (300, 30, ownUid), reason: "the mod's own layer keeps its page and uid");
      expect(origin.ingest?.patchShaped, isTrue);
      expect(origin.ingest?.siblingGroup, isNull);
      expect(temp.read(modName, store(base.uid!, 'Body.dds')), 'base body',
          reason: "keyed by the mod's own layer, Take out would give back nothing");
      expect(temp.modFolder(modName).existsSync(), isTrue);
      expect(await tester.runAsync(() => temp.service.isModActive(modName)), isTrue);

      final done = card();
      expect((done.kind, done.title, done.body),
          (NotificationKind.done, 'Installed the mod it patches', 'Base page, under Ellen Fix'));
      expect(labels(done), ['Undo']);
    });

    testWidgets("another file of the mod's own page goes under it as a layer of its own, which Take out gives back",
        (tester) async {
      final mod = await folder(tester);
      final file = serve(31, {'Base/Base.ini': 'base ini', 'Base/Body.dds': 'base body'});

      await combine(tester, mod, file, page: 300);
      await pumpUntil(tester, () => ended);

      expect(card().kind, NotificationKind.done, reason: 'a base and a patch of one page are two layers, not a refusal');
      final origin = temp.originOf(modName)!;
      expect(origin.downloads, hasLength(2));
      final base = origin.downloads.first;
      final own = origin.downloads.last;
      expect((base.modId, base.fileId), (300, 31));
      expect(base.uid, isNot(ownUid));
      expect((own.modId, own.fileId, own.uid), (300, 30, ownUid));
      expect(temp.read(modName, store(base.uid!, 'Body.dds')), 'base body');

      final withRecord = ModInfo(id: modName, name: modName, characterId: 'ellen', isActive: false, origin: origin);
      final removed = await tester.runAsync(() async {
        final removal = await preparePatchRemoval(container, mod: withRecord, patch: own);
        return writePatchRemoval(container, removal!);
      });
      expect(removed!.success, isTrue);
      expect(temp.read(modName, 'Body.dds'), 'base body');
      expect(temp.has(modName, 'Fix.ini'), isFalse);
    });

    testWidgets('a folder holding only its sidecar downloads nothing and changes nothing', (tester) async {
      temp.createMod(modName);
      await tester.runAsync(() => temp.writeOrigin(modName, modRecord()));
      final mod = ModInfo(id: modName, name: modName, characterId: 'ellen', isActive: false, origin: modRecord());
      final before = everything();

      await combine(tester, mod, serve(7, {'Base/Base.ini': 'base ini'}));
      await pumpUntil(tester, () => ended);

      expect(everything(), before);
      expect(transport.requests, isEmpty, reason: 'refused before the download');
      expect((card().kind, card().body),
          (NotificationKind.error, "Ellen Fix's folder holds no files of its own, so there's nothing to make a patch of."));
    });

    testWidgets('a folder that cannot be read whole downloads nothing and changes nothing', (tester) async {
      final mod = await folder(tester);
      temp.write(modName, 'Sub/Extra.dds', 'extra');
      final sub = Directory(p.join(temp.modFolder(modName).path, 'Sub'));
      await tester.runAsync(() => Process.run('chmod', ['000', sub.path]));
      addTearDown(() => Process.runSync('chmod', ['755', sub.path]));

      await combine(tester, mod, serve(7, {'Base/Base.ini': 'base ini'}));
      await pumpUntil(tester, () => ended);

      expect(temp.has(modName, 'Base.ini'), isFalse);
      expect(temp.originOf(modName)!.downloads.single.uid, ownUid);
      expect(transport.requests, isEmpty, reason: 'refused before the download');
      expect(card().body, startsWith("Part of Ellen Fix's folder couldn't be read"));
    });

    testWidgets("Undo puts back the mod's files and its one-layer record", (tester) async {
      final mod = await folder(tester);
      final before = temp.originOf(modName)!;
      await combine(tester, mod, serve(7, {'Base/Base.ini': 'base ini', 'Base/Body.dds': 'base body'}));
      await pumpUntil(tester, () => ended);
      final done = card();

      await tester.runAsync(() async => done.actions.single.onPressed());
      await pumpUntil(tester, () => card().id != done.id && card().kind != NotificationKind.working,
          reason: 'the Undo never ended');

      expect(temp.has(modName, 'Base.ini'), isFalse);
      expect(temp.read(modName, 'Body.dds'), 'patch body');
      expect(temp.originOf(modName)!.downloads, hasLength(before.downloads.length));
      expect(temp.originOf(modName)!.downloads.single.uid, ownUid);
    });

    testWidgets("Cancel in the download's wait window changes nothing", (tester) async {
      final mod = await folder(tester);
      final before = everything();
      final stream = StreamController<List<int>>();
      addTearDown(stream.close);
      final url = Uri.parse('https://gamebanana.com/dl/6');
      transport.enqueueControlled(url, stream, contentLength: 100);

      await combine(tester, mod, GbFile(idRow: 6, file: 'base6.zip', filesize: 100, downloadUrl: '$url'));
      await pumpUntil(tester, () => find.text('Cancel download').evaluate().isNotEmpty, reason: 'no wait window');
      await tester.runAsync(() => tester.tap(find.text('Cancel download')));
      await pumpUntil(tester, () => ended);

      expect(everything(), before, reason: 'not a file, not the sidecar');
      expect(container.read(notificationsProvider), isEmpty, reason: 'the user ended it');
    });

    testWidgets('a base holding the mod\'s file twice installs nothing', (tester) async {
      final mod = await folder(tester);
      final before = everything();
      final file = serve(8, {'Base/Base.ini': 'base ini', 'Base/A/Body.dds': 'a', 'Base/B/Body.dds': 'b'});

      await combine(tester, mod, file);
      await pumpUntil(tester, () => ended);

      expect(everything(), before);
      final failed = card();
      expect((failed.kind, failed.title), (NotificationKind.error, "Couldn't make it a patch"));
      expect(failed.body, contains('holds two copies of the files Ellen Fix replaces'));
    });

    testWidgets('a record refused after the files offers Restore', (tester) async {
      final mod = await folder(tester);
      final file = serve(7, {'Base/Base.ini': 'base ini', 'Base/Body.dds': 'base body'});
      service.failOriginWrites = true;

      await combine(tester, mod, file);
      await pumpUntil(tester, () => ended);

      final failed = card();
      expect((failed.kind, failed.title, failed.body),
          (NotificationKind.error, 'The mod it patches is in, but not recorded', modName));
      expect(labels(failed), ['Restore', 'How to fix it']);
    });

    testWidgets("the mod's own file is refused at the press", (tester) async {
      final mod = await folder(tester);
      final before = everything();

      container = testContainer(overrides: [...service.overrides, libraryOf([mod])]);
      addTearDown(container.dispose);
      await pumpLocalized(
        tester,
        Consumer(
          builder: (context, ref, _) => ElevatedButton(
            onPressed: () async {
              await combineWithBase(context, ref,
                  mod: mod, base: CombineWithBase(modId: 300, file: GbFile(idRow: 30, file: 'fix.zip')));
              ended = true;
            },
            child: const Text('combine'),
          ),
        ),
        container: container,
      );
      await tester.runAsync(() => tester.tap(find.text('combine')));
      await pumpUntil(tester, () => ended);

      expect(everything(), before);
      expect(card().title, "Couldn't make it a patch");
    });
  });
}
