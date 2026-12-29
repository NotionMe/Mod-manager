import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/l10n/app_localizations.dart';
import 'package:zenith/models/addon.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_origin_seed.dart';
import 'package:zenith/screens/dialogs/import_update_flow.dart';
import 'package:zenith/services/import_result.dart';
import 'package:zenith/services/import_review.dart';
import 'package:zenith/services/mod_manager_service.dart';
import 'package:zenith/services/update_check.dart';
import 'package:zenith/utils/notifications.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/state_providers.dart';
import 'package:path/path.dart' as p;

import 'support/breaking_snapshots.dart';
import 'support/held_write.dart';
import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/mods_screen_harness.dart';
import 'support/recording_service.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// What an import does with the rows set to Update it once the review is answered (`docs/importing-mods.md` §3, §5):
/// a mod that became busy meanwhile, a library that is not set, and a refused new mod next to an update.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TempLibrary temp;
  late AppLocalizations loc;

  setUpAll(() async {
    loc = AppLocalizations(const Locale('en'));
    await loc.load();
  });

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_import_update_');
  });

  ModInfo mod(String id) => ModInfo(id: id, name: id, characterId: 'ellen', isActive: false);

  /// Turns the real event loop and pumps until [finder] finds something, for up to two seconds.
  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Directory dropped(String name, Map<String, String> files) {
    final folder = Directory(p.join(temp.root.path, 'drop', name))..createSync(recursive: true);
    for (final entry in files.entries) {
      File(p.join(folder.path, entry.key)).writeAsStringSync(entry.value);
    }
    return folder;
  }

  /// The review's row for [source] set to Update it, as it stood when the user pressed Import: the mod not busy.
  ImportRow updateRow(Directory source, ModInfo target) {
    final review = evaluateImport(
      [
        ImportItem(
          id: source.path,
          sources: [source.path],
          label: p.basename(source.path),
          kind: ImportSourceKind.folder,
          name: target.id,
        ),
      ],
      [ExistingMod.of(target, busy: false)],
    );
    expect(review.rows.single.updates, isTrue);
    return review.rows.single;
  }

  group('updateFromDropped', () {
    late ProviderContainer container;
    late ModInfo ellen;

    setUp(() {
      ellen = mod('Ellen Maid');
      temp.write('Ellen Maid', 'ellen.ini', 'old ini');
      container = testContainer(overrides: [libraryOf([ellen]), ...temp.overrides]);
      addTearDown(container.dispose);
    });

    Future<({List<String> updated, List<NotificationLines> failures, Set<String> failedFolders})> run(
      List<ImportRow> rows, {
      bool noLibrary = false,
      ModManagerService? service,
    }) => updateFromDropped(
      container: container,
      loc: loc,
      service: service ?? temp.service,
      modsPath: noLibrary ? null : temp.mods.path,
      rows: rows,
      originSeeds: const {},
    );

    test('writes the dropped files into a mod that is not busy', () async {
      final row = updateRow(dropped('Ellen Maid', {'ellen.ini': 'new ini'}), ellen);

      final result = await run([row]);

      expect(result.updated, ['Ellen Maid']);
      expect(result.failures, isEmpty);
      expect(temp.read('Ellen Maid', 'ellen.ini'), 'new ini');
    });

    test('a mod left broken has Restore on its card', () async {
      container = testContainer(overrides: [
        libraryOf([ellen]),
        ...temp.overrides,
        snapshotServiceProvider.overrideWithValue(BreakingSnapshots(temp.snapshots.rootPath)),
      ]);
      addTearDown(container.dispose);

      final result = await run([updateRow(dropped('Ellen Maid', {'ellen.ini': 'new ini'}), ellen)]);

      expect(result.updated, isEmpty);
      expect(result.failures.single.title, '“Ellen Maid” is broken and turned off');
      expect([for (final a in result.failures.single.actions) a.label], contains('Restore'));
    });

    test("files from the mod's own folder change nothing, and the card says why", () async {
      final result = await run([updateRow(temp.modFolder('Ellen Maid'), ellen)]);

      expect(result.updated, isEmpty);
      expect(result.failures.single.title, 'Nothing was changed');
      expect(result.failures.single.body, 'The new files are in the folder of “Ellen Maid” itself.');
      expect(temp.read('Ellen Maid', 'ellen.ini'), 'old ini');
      expect(temp.snapshotsOf('Ellen Maid'), isEmpty);
    });

    test('skips a mod that became busy after the review, names it, and leaves it as it was', () async {
      final row = updateRow(dropped('Ellen Maid', {'ellen.ini': 'new ini'}), ellen);
      final held = holdWrite(container, 'Ellen Maid');

      final result = await run([row]);
      await held.release();

      expect(result.updated, isEmpty);
      expect(result.failures.single.title, 'Not updated');
      expect(result.failures.single.body, contains('Ellen Maid'));
      expect(temp.read('Ellen Maid', 'ellen.ini'), 'old ini', reason: 'nothing may write into a folder another write holds');
      expect(temp.snapshotsOf('Ellen Maid'), isEmpty);
    });

    test('skips a mod that became an addon after the review, names it, and leaves it as it was', () async {
      final row = updateRow(dropped('Ellen Maid', {'ellen.ini': 'new ini'}), ellen);
      container.dispose();
      container = testContainer(overrides: [...temp.overrides, libraryOf([ellen.copyWith(uid: 'a1')])]);
      addTearDown(container.dispose);
      await container.read(addonsProvider.notifier).change(
            (was) => was.copyWith(
              installed: const {AddonId.rabbitFx: AddonRecord(uid: 'a1', folder: 'Ellen Maid')},
            ),
          );

      final result = await run([row]);

      expect(result.updated, isEmpty);
      expect(result.failures.single.title, 'Not imported');
      expect(result.failures.single.body, contains('Ellen Maid is an addon'));
      expect(result.failedFolders, row.item.sources.toSet());
      expect(temp.read('Ellen Maid', 'ellen.ini'), 'old ini');
    });

    test('a mod whose record was not saved is a failure, and keeps its update mark', () async {
      const verdict = UpdateCheck(outcome: UpdateOutcome.updateAvailable, subject: DownloadKey.base(100));
      container.read(modUpdateChecksProvider.notifier).state = {'Ellen Maid': verdict};
      final row = updateRow(dropped('Ellen Maid', {'ellen.ini': 'new ini'}), ellen);

      final result = await run([row], service: RecordingService(temp)..failOriginWrites = true);

      expect(temp.read('Ellen Maid', 'ellen.ini'), 'new ini');
      expect(result.updated, isEmpty);
      expect(result.failures.single.title, 'Files put in, but not recorded');
      expect(result.failedFolders, row.item.sources.toSet());
      expect([for (final a in result.failures.single.actions) a.label], ['How to fix it']);
      expect(container.read(modUpdateChecksProvider)['Ellen Maid'], same(verdict));
    });

    test('a mod whose data is locked is left as it was, with the guide', () async {
      final row = updateRow(dropped('Ellen Maid', {'ellen.ini': 'new ini'}), ellen);
      final folder = p.join(temp.modFolder('Ellen Maid').path, '.zenith');
      Directory(folder).createSync();
      Process.runSync('chmod', ['555', folder]);
      addTearDown(() => Process.runSync('chmod', ['755', folder]));

      final result = await run([row]);

      expect(temp.read('Ellen Maid', 'ellen.ini'), 'old ini');
      expect(result.failures.single.title, 'Nothing was changed');
      expect([for (final a in result.failures.single.actions) a.label], ['How to fix it']);
    }, skip: Platform.isWindows ? 'chmod is POSIX-only' : false);

    test('a busy mod does not stop the rows after it', () async {
      final other = mod('Nicole Maid');
      temp.write('Nicole Maid', 'nicole.ini', 'old');
      container.dispose();
      container = testContainer(overrides: [libraryOf([ellen, other]), ...temp.overrides]);
      addTearDown(container.dispose);
      final rows = [
        updateRow(dropped('Ellen Maid', {'ellen.ini': 'new ini'}), ellen),
        updateRow(dropped('Nicole Maid', {'nicole.ini': 'new'}), other),
      ];
      final held = holdWrite(container, 'Ellen Maid');

      final result = await run(rows);
      await held.release();

      expect(result.updated, ['Nicole Maid']);
      expect(result.failures, hasLength(1));
      expect(temp.read('Nicole Maid', 'nicole.ini'), 'new');
    });

    test('with no library set, reports it once and writes nothing', () async {
      final row = updateRow(dropped('Ellen Maid', {'ellen.ini': 'new ini'}), ellen);

      final result = await run([row], noLibrary: true);

      expect(result.updated, isEmpty);
      expect(result.failures.map((lines) => lines.title), ['No mod library is set']);
      expect(temp.read('Ellen Maid', 'ellen.ini'), 'old ini');
    });

    test('with no rows has nothing to say, library or not', () async {
      final result = await run(const [], noLibrary: true);

      expect(result.updated, isEmpty);
      expect(result.failures, isEmpty);
    });
  });

  group("an update row that changes a Sunbringer mod's member", () {
    ModInfo sun(String id, {String? member, bool on = false}) =>
        ModInfo(id: id, name: id, characterId: 'sunbringer', characterMember: member, isActive: on);

    /// [mods] on disk with their members in their sidecars, those that are on linked.
    Future<void> install(List<ModInfo> mods) async {
      for (final m in mods) {
        temp.write(m.id, '${m.id}.ini', 'old ini');
        await temp.service.setModCharacter(m.id, 'sunbringer', member: m.characterMember);
        if (m.isActive) await temp.service.activateMod(m.id);
      }
    }

    /// [target]'s row set to Update it, with [member] picked in its Changes row.
    ImportRow memberRow(ModInfo target, MemberAnswer member) {
      final source = dropped(target.id, {'${target.id}.ini': 'new ini'});
      final review = evaluateImport(
        [
          ImportItem(
            id: source.path,
            sources: [source.path],
            label: target.id,
            kind: ImportSourceKind.folder,
            name: target.id,
            pickedMember: member,
          ),
        ],
        [ExistingMod.of(target, busy: false)],
      );
      expect(review.rows.single.updates, isTrue);
      return review.rows.single;
    }

    Map<String, dynamic> sidecar(String id) =>
        jsonDecode(File(p.join(temp.modFolder(id).path, '.zenith', 'metadata.json')).readAsStringSync())
            as Map<String, dynamic>;
    bool linked(String id) => Link(p.join(temp.saveMods.path, id)).existsSync();

    test('moves the mod', () async {
      final gala = sun('Sunbringer Gala', member: 'eldreda');
      await install([gala]);
      final container = testContainer(overrides: [libraryOf([gala]), ...temp.overrides]);
      addTearDown(container.dispose);

      final result = await updateFromDropped(
        container: container,
        loc: loc,
        service: temp.service,
        modsPath: temp.mods.path,
        rows: [memberRow(gala, (member: 'lindverne'))],
        originSeeds: const {},
      );

      expect(result.updated, ['Sunbringer Gala']);
      expect(temp.read('Sunbringer Gala', 'Sunbringer Gala.ini'), 'new ini');
      expect(sidecar('Sunbringer Gala')['character_id'], 'sunbringer');
      expect(sidecar('Sunbringer Gala')['character_member'], 'lindverne');
    });

    test("filed under another agent in the row, lands on the row's member", () async {
      final maid = ModInfo(id: 'Ellen Maid', name: 'Ellen Maid', characterId: 'ellen', isActive: false);
      temp.write(maid.id, 'ellen.ini', 'old ini');
      await temp.service.setModCharacter(maid.id, 'ellen');
      final container = testContainer(overrides: [libraryOf([maid]), ...temp.overrides]);
      addTearDown(container.dispose);
      final source = dropped(maid.id, {'ellen.ini': 'new ini'});
      final review = evaluateImport(
        [
          ImportItem(
            id: source.path,
            sources: [source.path],
            label: maid.id,
            kind: ImportSourceKind.folder,
            name: maid.id,
            pickedCharacter: 'sunbringer',
            pickedMember: (member: 'eldreda'),
          ),
        ],
        [ExistingMod.of(maid, busy: false)],
      );
      expect(review.rows.single.updates, isTrue);

      final result = await updateFromDropped(
        container: container,
        loc: loc,
        service: temp.service,
        modsPath: temp.mods.path,
        rows: review.rows,
        originSeeds: const {},
      );

      expect(result.updated, ['Ellen Maid']);
      expect(temp.read('Ellen Maid', 'ellen.ini'), 'new ini');
      expect(sidecar('Ellen Maid')['character_id'], 'sunbringer');
      expect(sidecar('Ellen Maid')['character_member'], 'eldreda');
    });

    /// The update of Gala, on for Lindverne, to all three while Battle Maid is on for Eldreda: the move would turn
    /// Battle Maid off, so it asks. [page] is where the popup is shown, null for a page that is gone.
    Future<({List<String> updated, List<NotificationLines> failures, Set<String> failedFolders})> moveToAllThree(
      WidgetTester tester, {
      required bool page,
    }) async {
      final gala = sun('Sunbringer Gala', member: 'lindverne', on: true);
      final battle = sun('Battle Maid', member: 'eldreda', on: true);
      await tester.runAsync(() => install([gala, battle]));
      final container = testContainer(overrides: [libraryOf([gala, battle]), ...temp.overrides]);
      addTearDown(container.dispose);
      late BuildContext context;
      await pumpLocalized(
        tester,
        Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
        container: container,
      );
      final row = memberRow(gala, (member: null));

      late Future<({List<String> updated, List<NotificationLines> failures, Set<String> failedFolders})> running;
      await tester.runAsync(() async {
        running = updateFromDropped(
          container: container,
          loc: loc,
          service: temp.service,
          modsPath: temp.mods.path,
          rows: [row],
          originSeeds: const {},
          context: page ? context : null,
        );
      });
      if (page) {
        // The snapshot, wipe, copy and turn-on come first, so the popup is waited for rather than timed.
        final popup = find.text('Move Sunbringer Gala?');
        await waitFor(tester, popup);
        await tester.pumpAndSettle();
        expect(popup, findsOneWidget);
        await tapWithIo(tester, find.text('Cancel'));
      }
      late ({List<String> updated, List<NotificationLines> failures, Set<String> failedFolders}) result;
      await tester.runAsync(() async => result = await running);
      return result;
    }

    testWidgets('that is on asks first, and Cancel keeps its member while the update lands', (tester) async {
      final result = await moveToAllThree(tester, page: true);

      expect(result.updated, ['Sunbringer Gala']);
      expect(temp.read('Sunbringer Gala', 'Sunbringer Gala.ini'), 'new ini');
      expect(sidecar('Sunbringer Gala')['character_member'], 'lindverne');
      expect([linked('Sunbringer Gala'), linked('Battle Maid')], [true, true], reason: 'Cancel turns nothing off');
    });

    testWidgets('that is on, with the page gone, keeps its member', (tester) async {
      final result = await moveToAllThree(tester, page: false);

      expect(result.updated, ['Sunbringer Gala']);
      expect(sidecar('Sunbringer Gala')['character_member'], 'lindverne');
      expect(linked('Battle Maid'), isTrue);
    });
  });

  group('a new mod the copy refuses, beside an Update it', () {
    const noFolders = 'No mod folders or archives found';

    testWidgets('is reported next to the update, not swallowed by it', (tester) async {
      final service = _RefusingImports(temp)..install();
      final ellen = mod('Ellen Maid');
      temp.write('Ellen Maid', 'ellen.ini', 'old ini');
      final update = dropped('Ellen Maid', {'ellen.ini': 'new ini'});
      final fresh = dropped('Ellen Fresh', {'fresh.ini': '[TextureOverrideBody]\n'});
      final container = await pumpModsScreen(tester, temp, [ellen], services: service.overrides);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') return {'text': '${update.path}\n${fresh.path}'};
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

      await tester.runAsync(() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      });
      // Two folders, each a mod of its own: straight to the review, with no folders question.
      final confirm = find.byKey(const ValueKey('import_confirm'));
      await waitFor(tester, confirm);
      expect(confirm, findsOneWidget, reason: 'the review is the step before the copy');
      expect(find.text('Pick what to install'), findsNothing);
      expect(find.text('Update it'), findsOneWidget, reason: 'the first folder is the mod the library has');
      await tester.tap(confirm);
      await tester.pump();

      List<AppNotification> cards() => container.read(notificationsProvider);
      for (var i = 0; i < 60 && !cards().any((n) => n.kind == NotificationKind.error); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(temp.read('Ellen Maid', 'ellen.ini'), 'new ini', reason: 'the update itself went through');
      expect(cards().where((n) => n.kind == NotificationKind.error).map((n) => n.title), [
        "The mod couldn't be copied in",
      ]);
      expect(find.text(noFolders), findsNothing);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });
  });
}

/// The library's real service, except that a copy of a new mod into the library is refused, as a read-only folder does.
class _RefusingImports extends RecordingService {
  _RefusingImports(super.temp);

  @override
  Future<ImportResult> importMods(
    List<String> folderPaths, {
    Map<String, String>? detectionHints,
    Map<String, ModOriginSeed>? originSeeds,
    Map<String, String>? knownCharacters,
    Map<String, String?>? knownMembers,
    Map<String, String>? targetNames,
    Map<String, String>? itemOf,
  }) async => const ImportResult.failed(ImportFailure.copyFailed);
}
