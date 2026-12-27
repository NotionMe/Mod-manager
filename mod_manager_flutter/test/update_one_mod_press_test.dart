import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/l10n/app_localizations.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/gamebanana/gb_file.dart';
import 'package:mod_manager_flutter/models/mod_download.dart';
import 'package:mod_manager_flutter/models/mod_origin.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/screens/components/update_press.dart';
import 'package:mod_manager_flutter/screens/dialogs/mod_update_dialog.dart';
import 'package:mod_manager_flutter/services/download/download_queue.dart';
import 'package:mod_manager_flutter/services/origin_write.dart';
import 'package:mod_manager_flutter/services/download/update_job.dart';
import 'package:mod_manager_flutter/services/gamebanana/gamebanana_client.dart';
import 'package:mod_manager_flutter/services/update_check.dart';
import 'package:mod_manager_flutter/services/writes_in_flight.dart';
import 'package:mod_manager_flutter/utils/notifications.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/all_mods_harness.dart' show loadTableFonts;
import 'support/download_queue_rig.dart';
import 'support/fake_http_transport.dart';
import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/log_capture.dart';
import 'support/mods_screen_harness.dart';
import 'support/origin_shorthand.dart';
import 'support/recording_queue.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// One mod's Update is a run of one (`docs/update-runs.md` §9): the update window's button puts one job in the queue,
/// through the press Update N uses, and closes, with nothing confirmed, waited on or reported in a window.
void main() {
  const remoteId = 531649;
  final held = DateTime.utc(2026, 8, 12);
  final ignoredUntil = DateTime.utc(2026, 9, 1);
  final newer = GbFile(idRow: 2, file: 'ellen2.zip', dateAdded: DateTime.utc(2026, 10, 1));
  final newest = GbFile(idRow: 3, file: 'ellen3.zip', dateAdded: DateTime.utc(2026, 10, 5));

  ModInfo ellen() => ModInfo(
        id: 'Ellen',
        name: 'Ellen Outfit',
        characterId: 'ellen',
        isActive: false,
        uid: 'uid-ellen',
        origin: originFixture(
          source: 'gamebanana',
          modId: remoteId,
          modIdConfidence: OriginConfidence.exact,
          fileId: 1,
          versionConfidence: OriginConfidence.exact,
          provenance: OriginProvenance.downloaded,
        ).copyBase(updatesDismissedUntil: ignoredUntil),
      );

  /// The session's verdict: two newer files, the newest the app's pick.
  UpdateCheck verdict() => UpdateCheck(
        outcome: UpdateOutcome.updateAvailable,
        installedFile: GbFile(idRow: 1, file: 'ellen1.zip', dateAdded: held),
        newerFiles: [newest, newer],
        candidate: newest,
        subject: const DownloadKey.base(remoteId),
      );

  /// A client that answers every request with nothing, for the update posts the window asks for on open.
  GameBananaClient quietClient() => GameBananaClient(
        transport: FakeHttpTransport()..stubAnything(body: '{"_aMetadata":{"_nRecordCount":0},"_aRecords":[]}'),
        maxRetries: 0,
      );

  group('the update window', () {
    late RecordingQueue queue;
    late ProviderContainer container;

    Future<void> open(WidgetTester tester, {ModInfo? of, UpdateCheck? check, ModUpdateGateway? gateway}) async {
      final mod = of ?? ellen();
      queue = RecordingQueue(adds: {mod.id});
      container = testContainer(overrides: [
        libraryOf([mod]),
        downloadQueueProvider.overrideWith(() => queue),
        gameBananaClientProvider.overrideWithValue(quietClient()),
      ]);
      addTearDown(container.dispose);
      container.read(modUpdateChecksProvider.notifier).state = {mod.id: check ?? verdict()};
      await pumpLocalized(
        tester,
        Builder(
          builder: (context) =>
              TextButton(onPressed: () => showModUpdateDialog(context, mod, gateway: gateway), child: const Text('open')),
        ),
        container: container,
        surfaceSize: const Size(1200, 1000),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expectBuilt(ModUpdateDialog);
    }

    testWidgets('says the standard facts beside its Update, as the Update N list does', (tester) async {
      await open(tester);

      expect(find.byKey(const ValueKey('update_facts')), findsOneWidget);
      expect(
        find.text("Each update keeps the file you have now as a snapshot, then replaces the folder's contents. "
            "Changes you made by hand and keys you rebound are replaced by the author's."),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('update_patch_facts')), findsNothing, reason: "a base's update is no patch's");
      expect(find.byKey(const ValueKey('update_apply')), findsOneWidget);
    });

    const patchPage = 605460;
    final patchNew = GbFile(idRow: 12, file: 'fix2.zip', dateAdded: DateTime.utc(2026, 10, 3));
    final patched = originFixture(
      source: 'gamebanana',
      modId: remoteId,
      modIdConfidence: OriginConfidence.exact,
      fileId: 1,
      versionConfidence: OriginConfidence.exact,
      provenance: OriginProvenance.downloaded,
      patches: [patchFixture(modId: patchPage, fileId: 11, versionConfidence: OriginConfidence.exact)],
    );

    /// A folder whose base is current and whose patch layer has a newer file.
    UpdateCheck patchVerdict() {
      final patchCheck = UpdateCheck(
        outcome: UpdateOutcome.updateAvailable,
        newerFiles: [patchNew],
        candidate: patchNew,
        subject: const DownloadKey.patch(patchPage),
      );
      return UpdateCheck(
        outcome: UpdateOutcome.updateAvailable,
        newerFiles: [patchNew],
        candidate: patchNew,
        subject: const DownloadKey.patch(patchPage),
        layers: [
          DownloadCheck(
            download: patched.downloads.first,
            key: const DownloadKey.base(remoteId),
            check: const UpdateCheck(outcome: UpdateOutcome.upToDate, subject: DownloadKey.base(remoteId)),
          ),
          DownloadCheck(download: patched.downloads.last, key: const DownloadKey.patch(patchPage), check: patchCheck),
        ],
      );
    }

    testWidgets("a patch layer's Update says what a patch's update does, and not that the folder is emptied", (tester) async {
      await open(tester, of: ellen().copyWith(origin: patched), check: patchVerdict());

      expect(find.byKey(const ValueKey('update_patch_facts')), findsOneWidget);
      expect(
        find.text("Updating the patch keeps the folder as it is now as a snapshot, then puts the patch's new version in "
            'place of the old one. The mod under it stays as it is.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('update_facts')), findsNothing, reason: 'nothing is emptied by a patch update');
    });

    testWidgets('two patches of one page offer no Update, and say to take one out', (tester) async {
      final twoOfPage = patched.withLayerOnTop(patchFixture(modId: patchPage, fileId: 10, versionConfidence: OriginConfidence.exact));
      final layers = patchVerdict().layers;
      final check = UpdateCheck(
        outcome: UpdateOutcome.updateAvailable,
        newerFiles: [patchNew],
        candidate: patchNew,
        subject: const DownloadKey.patch(patchPage),
        layers: [
          ...layers,
          DownloadCheck(download: twoOfPage.downloads.last, key: const DownloadKey.patch(patchPage), check: layers.last.check),
        ],
      );

      await open(tester, of: ellen().copyWith(origin: twoOfPage), check: check);

      expect(find.byKey(const ValueKey('update_apply_patch')), findsNothing);
      expect(find.byKey(const ValueKey('update_two_patches_of_page')), findsWidgets);
      expect(
        find.text("Two patches from this page are in this mod, so Zenith can't tell which one to update. Take one out to update it."),
        findsWidgets,
      );
    });

    testWidgets("Update on a layer ignored in the same window holds that dismissal, so the run does not skip it as ignored meanwhile",
        (tester) async {
      final gateway = _WritingGateway(patched);
      await open(tester, of: ellen().copyWith(origin: patched), check: patchVerdict(), gateway: gateway);

      await tester.tap(find.byKey(const ValueKey('update_ignore')));
      await tester.pumpAndSettle();
      expect(gateway.written.single?.downloadOf(const DownloadKey.patch(patchPage))?.updatesDismissedUntil,
          patchNew.dateAdded);
      expect(find.byType(ModUpdateDialog), findsOneWidget, reason: "a layer's Ignore leaves the mixed view open");

      await tester.tap(find.byKey(const ValueKey('update_apply_patch')));
      await tester.pumpAndSettle();

      final mod = queue.pressed.single.single.task.mods.single;
      expect(mod.layer, const DownloadKey.patch(patchPage));
      expect(mod.heldDismissedUntil, patchNew.dateAdded,
          reason: 'the sidecar holds the dismissal at the press, though the library has not been read again');
    });

    testWidgets('Update puts one job in the queue, logs the press as the consent, and closes', (tester) async {
      final capture = LogCapture.install();
      await open(tester);
      // The user's own pick, below the newest.
      await tester.tap(find.text('ellen2.zip'));
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('update_apply')));
      await tester.pumpAndSettle();

      expect(find.byType(ModUpdateDialog), findsNothing, reason: 'the press closes the window');
      expect(find.byType(Dialog), findsNothing, reason: 'nothing is confirmed, waited on or reported in a window');
      final press = queue.pressed.single.single;
      expect(press.file.idRow, newer.idRow, reason: 'the file the user picked');
      expect(press.subject, 'Ellen Outfit');
      expect(press.characterId, 'ellen');
      expect(press.task.kind, UpdateKind.update);
      final mod = press.task.mods.single;
      expect(mod.modId, 'Ellen');
      expect(mod.layer, const DownloadKey.base(remoteId));
      expect(mod.uid, 'uid-ellen');
      expect(mod.heldFileId, 1);
      expect(mod.heldDismissedUntil, ignoredUntil);
      expect(mod.dismissUpTo, newest.dateAdded, reason: 'what Ignore would have written for this check');
      expect(press.task.published.map((f) => f.idRow), [newest.idRow, newer.idRow]);
      final consent = capture.records.where((r) => r.fields['action'] == 'update.run').single;
      expect(consent.fields['decision'], 'accepted');
      expect(consent.fields['mods'], ['Ellen']);
      expect(container.read(modUpdateChecksProvider)['Ellen']?.hasUpdate, isTrue, reason: 'nothing is written yet');
    });
  });

  group('a second press for the same layer, in the real queue', () {
    late DownloadQueueRig rig;
    late ProviderContainer container;
    late AppLocalizations loc;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      rig = DownloadQueueRig();
      container = rig.container([libraryOf([ellen()])]);
      loc = AppLocalizations(const Locale('en'));
      await loc.load();
    });

    tearDown(() {
      WritesInFlight.shared.reopenForTests();
      container.dispose();
      rig.dispose();
    });

    test('adds nothing and says so, and the first press keeps its one job', () async {
      // Held, so the first job is still in the run when the second press comes.
      rig.controlled(newer.idRow);
      final file = GbFile(
        idRow: newer.idRow,
        file: newer.file,
        filesize: 100,
        dateAdded: newer.dateAdded,
        downloadUrl: DownloadQueueRig.urlFor(newer.idRow).toString(),
      );
      final pick = UpdatePick(modId: 'Ellen', file: file, subject: const DownloadKey.base(remoteId), published: [file]);
      final notify = container.read(notificationsProvider.notifier);

      pressUpdates(container, [pick], loc: loc, notify: notify);
      final first = [for (final job in container.read(downloadQueueProvider)) if (job.isUpdate) job];
      expect(first, hasLength(1));
      expect(container.read(notificationsProvider), isEmpty);

      pressUpdates(container, [pick], loc: loc, notify: notify);

      final jobs = [for (final job in container.read(downloadQueueProvider)) if (job.isUpdate) job];
      expect([for (final job in jobs) job.seq], [first.single.seq], reason: 'the layer is already in the run');
      final note = container.read(notificationsProvider).single;
      expect(note.kind, NotificationKind.note);
      expect(note.title, '1 update not added: it is already in Downloads', reason: 'the layer, not the file, is what is taken');
      expect(note.body, 'Ellen Outfit');
    });

    test('a pick whose mod has left the library is counted on the Note, and the consent names only the picks queued',
        () async {
      final capture = LogCapture.install();
      rig.controlled(newer.idRow);
      final file = GbFile(
        idRow: newer.idRow,
        file: newer.file,
        filesize: 100,
        dateAdded: newer.dateAdded,
        downloadUrl: DownloadQueueRig.urlFor(newer.idRow).toString(),
      );
      final notify = container.read(notificationsProvider.notifier);

      pressUpdates(
        container,
        [
          UpdatePick(modId: 'Ellen', file: file, subject: const DownloadKey.base(remoteId), published: [file]),
          UpdatePick(modId: 'Deleted Mod', file: newest, subject: const DownloadKey.base(7), published: [newest]),
        ],
        loc: loc,
        notify: notify,
      );

      expect([for (final job in container.read(downloadQueueProvider)) if (job.isUpdate) job.subject], ['Ellen Outfit']);
      final note = container.read(notificationsProvider).single;
      expect(note.title, '1 update not added: its mod is no longer in your library');
      expect(note.body, 'Deleted Mod');
      final consent = capture.records.where((r) => r.fields['action'] == 'update.run').single;
      expect(consent.fields['mods'], ['Ellen']);
      expect(consent.fields['not_in_library'], 1);
    });
  });

  testWidgets("the Updates page row's Update reaches the same press", (tester) async {
    late TempLibrary temp;
    await tester.runAsync(() async => temp = await TempLibrary.create());
    final mod = ellen();
    final queue = RecordingQueue(adds: {mod.id});
    await loadTableFonts(tester);
    final container = await pumpModsScreen(
      tester,
      temp,
      [mod],
      surfaceSize: const Size(1400, 1000),
      overrides: [
        downloadQueueProvider.overrideWith(() => queue),
        gameBananaClientProvider.overrideWithValue(quietClient()),
      ],
    );
    container.read(modUpdateChecksProvider.notifier).state = {mod.id: verdict()};
    container.read(destinationProvider.notifier).state = AppDestination.updates;
    await tester.pumpAndSettle();

    await tester.tap(find.descendant(of: find.byKey(const ValueKey('Ellen')), matching: find.text('Update')));
    await tester.pumpAndSettle();
    expect(find.byType(ModUpdateDialog), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('update_apply')));
    await tester.pumpAndSettle();

    expect(find.byType(ModUpdateDialog), findsNothing);
    final press = queue.pressed.single.single;
    expect(press.task.primary.modId, 'Ellen');
    expect(press.file.idRow, newest.idRow, reason: "the app's pick, which the window starts on");
  });
}

/// Keeps what the window writes to the sidecar instead of writing it, and reads no library.
class _WritingGateway implements ModUpdateGateway {
  _WritingGateway(this._current);

  ModOrigin? _current;
  final List<ModOrigin?> written = [];

  @override
  Future<OriginWriteResult> writeOrigin(String modId, ModOrigin? Function(ModOrigin? current) update) async {
    _current = update(_current);
    written.add(_current);
    return OriginWriteResult.written;
  }

  @override
  Future<List<ModInfo>> library() async => const [];
}
