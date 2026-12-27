import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/l10n/app_localizations.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/gamebanana/gb_file.dart';
import 'package:mod_manager_flutter/models/mod_download.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/screens/components/library_actions_host.dart';
import 'package:mod_manager_flutter/screens/components/update_press.dart';
import 'package:mod_manager_flutter/screens/dialogs/update_modal.dart';
import 'package:mod_manager_flutter/services/download/download_queue.dart';
import 'package:mod_manager_flutter/services/download/update_job.dart';
import 'package:mod_manager_flutter/services/update_check.dart';
import 'package:mod_manager_flutter/utils/notifications.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/all_mods_harness.dart';
import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/origin_shorthand.dart';
import 'support/recording_queue.dart';
import 'support/test_container.dart';

/// The press of "Update N" (`docs/update-runs.md` §3, §9): the picks go into the download queue as a run and the list
/// closes, with no window per mod, and the button is never held off by the run.
void main() {
  ModInfo mod(String id, int modId, {String? uid, DateTime? dismissed}) => ModInfo(
        id: id,
        name: '$id Outfit',
        characterId: 'ellen',
        isActive: false,
        uid: uid,
        origin: originFixture(
          modId: modId,
          modIdConfidence: OriginConfidence.exact,
          fileId: 1,
          versionConfidence: OriginConfidence.exact,
        ).copyBase(updatesDismissedUntil: dismissed),
      );

  final ignoredUntil = DateTime.utc(2026, 9, 1);

  GbFile newer(int fileId) => GbFile(idRow: fileId, file: 'f$fileId.zip', dateAdded: DateTime.utc(2026, 10, 1));

  UpdateCheck withFile(int modId, int fileId) => UpdateCheck(
        outcome: UpdateOutcome.updateAvailable,
        newerFiles: [newer(fileId)],
        subject: DownloadKey.base(modId),
      );

  final mods = [mod('A', 100, uid: 'uid-a', dismissed: ignoredUntil), mod('B', 200, uid: 'uid-b')];

  testWidgets('the press puts every pick in the queue and closes the list, with no window per mod', (tester) async {
    final queue = RecordingQueue();
    final container = await pumpAllModsTable(
      tester,
      mods,
      overrides: [downloadQueueProvider.overrideWith(() => queue)],
    );
    container.read(modUpdateChecksProvider.notifier).state = {'A': withFile(100, 2), 'B': withFile(200, 3)};
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Update 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Update 2 mods'));
    await tester.pumpAndSettle();

    expect(find.byType(UpdateModal), findsNothing, reason: 'the list closes on the press');
    expect(find.byType(Dialog), findsNothing, reason: 'nothing is confirmed, waited on or reported in a window');
    expect(queue.pressed, hasLength(1), reason: 'one press is one call');
    final press = queue.pressed.single;
    expect([for (final p in press) p.task.primary.modId], ['A', 'B']);
    expect(press.first.file.idRow, 2);
    expect(press.first.subject, 'A Outfit');
    expect(press.first.characterId, 'ellen');
    expect(press.first.task.primary.layer, const DownloadKey.base(100));
    expect(press.first.task.primary.uid, 'uid-a');
    expect(press.first.task.primary.heldFileId, 1, reason: 'the file the layer held, to tell a write meanwhile');
    expect(press.first.task.primary.heldDismissedUntil, ignoredUntil,
        reason: 'the dismissal the layer held, so only one written since reads as an Ignore');
    expect(press.first.task.primary.name, 'A Outfit');
    expect(press.first.task.published.map((f) => f.idRow), [2]);
    // This queue adds none of them, so the press says both are already in the run, in one Note.
    final note = container.read(notificationsProvider).single;
    expect(note.kind, NotificationKind.note);
    expect(note.title, '2 updates not added: they are already in Downloads');
    expect(note.body, 'A Outfit and B Outfit');
  });

  testWidgets('a mod gone from the library between the list and the press is left out', (tester) async {
    final queue = RecordingQueue();
    final container = testContainer(
      overrides: [libraryOf([mods.first]), downloadQueueProvider.overrideWith(() => queue)],
    );
    addTearDown(container.dispose);
    await pumpLocalized(
      tester,
      LibraryActionsHost(
        child: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => LibraryActionsHost.of(context).updateMods([
              for (final (id, modId) in [('A', 100), ('B', 200)])
                UpdatePick(modId: id, file: newer(2), subject: DownloadKey.base(modId), published: [newer(2)]),
            ]),
            child: const Text('press'),
          ),
        ),
      ),
      container: container,
    );
    expectBuilt(ElevatedButton);

    await tester.tap(find.text('press'));
    await tester.pump();

    expect([for (final p in queue.pressed.single) p.task.primary.modId], ['A']);
  });

  testWidgets('a pick that adds nothing says so, rather than closing as if it worked', (tester) async {
    // Adds A and not B, as the queue does when B's file is already in another download.
    final queue = RecordingQueue(adds: {'A'}, notAdded: UpdateNotAdded.fileHeld);
    final container = testContainer(
      overrides: [libraryOf(mods), downloadQueueProvider.overrideWith(() => queue)],
    );
    addTearDown(container.dispose);
    await pumpLocalized(
      tester,
      LibraryActionsHost(
        child: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => LibraryActionsHost.of(context).updateMods([
              UpdatePick(modId: 'A', file: newer(2), subject: const DownloadKey.base(100), published: [newer(2)]),
              UpdatePick(modId: 'B', file: newer(3), subject: const DownloadKey.base(200), published: [newer(3)]),
            ]),
            child: const Text('press'),
          ),
        ),
      ),
      container: container,
    );
    expectBuilt(ElevatedButton);

    await tester.tap(find.text('press'));
    await tester.pump();

    final note = container.read(notificationsProvider).single;
    expect(note.kind, NotificationKind.note);
    expect(note.title, '1 update not added: its file is already in another download');
    expect(note.body, 'B Outfit');
  });

  group('the Notes of a press that leaves picks out', () {
    setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

    final library = [mod('A', 100), mod('B', 200), mod('C', 300)];
    UpdatePick pick(String id, int modId) =>
        UpdatePick(modId: id, file: newer(modId), subject: DownloadKey.base(modId), published: [newer(modId)]);

    /// Presses [picks] in [locale] through a queue that adds none of them, each for the reason [reasons] gives its mod,
    /// and answers the Notes raised as (title, body).
    Future<List<(String, String)>> press(
      List<UpdatePick> picks, {
      Map<String, UpdateNotAdded> reasons = const {},
      String locale = 'en',
    }) async {
      final container = testContainer(overrides: [
        libraryOf(library),
        downloadQueueProvider.overrideWith(() => RecordingQueue(reasons: reasons)),
      ]);
      addTearDown(container.dispose);
      final loc = AppLocalizations(Locale(locale));
      await loc.load();
      pressUpdates(container, picks, loc: loc, notify: container.read(notificationsProvider.notifier));
      return [
        for (final note in container.read(notificationsProvider))
          if (note.kind == NotificationKind.note) (note.title, note.body),
      ];
    }

    final two = [pick('A', 100), pick('B', 200)];
    final gone = [pick('X', 900), pick('Y', 901)];

    test('counts two picks already in the run in the plural', () async {
      expect(await press(two, reasons: {'A': UpdateNotAdded.inRun, 'B': UpdateNotAdded.inRun}),
          [('2 updates not added: they are already in Downloads', 'A Outfit and B Outfit')]);
      expect((await press(two, locale: 'uk')).single.$1, '2 оновлення не додано: вони вже в Завантаженнях');
    });

    test('counts two picks whose files other downloads hold in the plural', () async {
      final reasons = {'A': UpdateNotAdded.fileHeld, 'B': UpdateNotAdded.fileHeld};
      expect(await press(two, reasons: reasons),
          [('2 updates not added: their files are already in other downloads', 'A Outfit and B Outfit')]);
      expect((await press(two, reasons: reasons, locale: 'uk')).single.$1,
          '2 оновлення не додано: їхні файли вже в інших завантаженнях');
    });

    test('counts two picks whose mods left the library in the plural', () async {
      expect(await press(gone), [('2 updates not added: their mods are no longer in your library', 'X and Y')]);
      expect((await press(gone, locale: 'uk')).single.$1, '2 оновлення не додано: їхніх модів уже немає у вашій бібліотеці');
    });

    test('raises a Note for each reason of one press', () async {
      final notes = await press([pick('A', 100), pick('X', 900)], reasons: {'A': UpdateNotAdded.inRun});
      expect(notes, unorderedEquals([
        ('1 update not added: it is already in Downloads', 'A Outfit'),
        ('1 update not added: its mod is no longer in your library', 'X'),
      ]));
    });
  });
}
