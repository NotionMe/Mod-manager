import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/gamebanana/gb_file.dart';
import 'package:mod_manager_flutter/models/mod_download.dart';
import 'package:mod_manager_flutter/models/mod_origin.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/screens/dialogs/reinstall_flow.dart';
import 'package:mod_manager_flutter/services/download/download_queue.dart';
import 'package:mod_manager_flutter/services/download/update_job.dart';
import 'package:mod_manager_flutter/services/gamebanana/gamebanana_client.dart';
import 'package:mod_manager_flutter/services/update_check.dart';
import 'package:mod_manager_flutter/utils/notifications.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/fake_http_transport.dart';
import 'support/fixtures.dart';
import 'support/localized_harness.dart';
import 'support/log_capture.dart';
import 'support/origin_shorthand.dart';
import 'support/recording_queue.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// **Reinstalling the version already installed**, up to the point where it
/// becomes a job of the update run.
///
/// The refusals and the job are what this covers, because they are the only part
/// that is this flow's own: past them the run writes it, which the run's tests
/// exercise. And the refusal that matters is the one where the recorded file has
/// gone from the page — substituting the current file there would install a
/// **different version** over a folder the user asked to have put back as it
/// was, which is the failure a repair must never be.
void main() {
  const modId = 531649;
  final profileUrl =
      Uri.parse('https://gamebanana.com/apiv13/Mod/$modId/ProfilePage');

  late TempLibrary library;
  late FakeHttpTransport http;
  bool? changed;

  setUp(() async {
    library = await TempLibrary.create(prefix: 'zzz_reinstall_flow_');
    http = FakeHttpTransport()
      ..stub(profileUrl, body: loadGbFixture('mod_profile_531649'));
    changed = null;
  });

  ModInfo modWith(ModOrigin? origin) => ModInfo(
        id: 'RabbitFX',
        name: 'RabbitFX',
        characterId: 'unknown',
        isActive: false,
        origin: origin,
      );

  /// A folder that knows which mod page and which file it came from.
  ModOrigin tracked({int? fileId}) => originFixture(
        modId: modId,
        modIdConfidence: OriginConfidence.exact,
        fileId: fileId,
      );

  /// Every card raised while the flow ran, in every state it was in.
  late List<AppNotification> raised;

  /// The queue the flow puts its job in, which starts nothing.
  late RecordingQueue queue;

  /// Presses Reinstall on [mod], with [check] as the session's verdict for it. The queue adds a job for the mods in
  /// [adds] and nothing for the rest, for the reason [notAdded].
  Future<ProviderContainer> press(
    WidgetTester tester,
    ModInfo mod, {
    UpdateCheck? check,
    Set<String> adds = const {'RabbitFX'},
    UpdateNotAdded notAdded = UpdateNotAdded.inRun,
  }) async {
    queue = RecordingQueue(adds: adds, notAdded: notAdded);
    final container = testContainer(overrides: [
      gameBananaClientProvider.overrideWithValue(
        GameBananaClient(transport: http, maxRetries: 0),
      ),
      downloadQueueProvider.overrideWith(() => queue),
      ...library.overrides,
    ]);
    addTearDown(container.dispose);
    if (check != null) container.read(modUpdateChecksProvider.notifier).state = {mod.id: check};
    raised = [];
    container.listen(notificationsProvider, (_, next) => raised.addAll(next));
    await pumpLocalized(
      tester,
      Consumer(
        builder: (context, ref, _) => ElevatedButton(
          onPressed: () async {
            changed = await reinstallFlow(context, ref, mod: mod);
          },
          child: const Text('open'),
        ),
      ),
      container: container,
    );
    expectBuilt(ElevatedButton);
    await tapWithIo(tester, find.text('open'));
    return container;
  }

  testWidgets('a file the page no longer carries is refused, not substituted',
      (tester) async {
    // The fixture publishes fourteen files and none of them is 999999 — the
    // ordinary state of a mod whose author has re-uploaded.
    await press(tester, modWith(tracked(fileId: 999999)));

    expect(changed, isFalse);
    expect(find.text("That version isn't on the page any more"), findsOneWidget);
    expect(find.text('RabbitFX?'), findsNothing,
        reason: 'no confirmation, because there is nothing to confirm');
  });

  testWidgets('a mod with no recorded file asks for nothing at all',
      (tester) async {
    // What the menu entry is hidden for. Reaching the network to discover we
    // have no id to look for would be a request the user did not ask for.
    await press(tester, modWith(tracked()));

    expect(changed, isFalse);
    expect(http.requests, isEmpty);
  });

  testWidgets('an untracked folder asks for nothing at all', (tester) async {
    await press(tester, modWith(null));

    expect(changed, isFalse);
    expect(http.requests, isEmpty);
  });

  test('is offered on a guessed page, which is the user\'s own registration', () {
    // Decided with the user (`docs/applying-updates.md` §6): the write still waits for their yes behind a snapshot.
    for (final version in [OriginConfidence.exact, OriginConfidence.inferred]) {
      final guessed = originFixture(
        modId: modId,
        modIdConfidence: OriginConfidence.inferred,
        fileId: 1732269,
        versionConfidence: version,
      );
      expect(canReinstall(modWith(guessed)), isTrue, reason: 'file at ${version.name}');
    }
  });

  testWidgets('a page that will not load says so and changes nothing',
      (tester) async {
    // Worth telling apart from the file being gone: this one is worth retrying
    // and that one never is.
    http = FakeHttpTransport()
      ..enqueueError(profileUrl, const SocketFailure());

    await press(tester, modWith(tracked(fileId: 1732269)));

    expect(changed, isFalse);
    expect(find.text("Couldn't reach GameBanana"), findsOneWidget,
        reason: 'this one is worth trying again, and the other never is');
  });

  testWidgets('getting the page shows a Working card, which becomes the error with no second card', (tester) async {
    http = FakeHttpTransport()..enqueueError(profileUrl, const SocketFailure());

    final container = await press(tester, modWith(tracked(fileId: 1732269)));

    final working = raised.where((n) => n.kind == NotificationKind.working).toList();
    expect(working.map((n) => n.title), contains('Getting the mod page…'));
    expect(working.first.body, 'RabbitFX');
    final card = container.read(notificationsProvider).single;
    expect(card.kind, NotificationKind.error);
    expect(card.title, "Couldn't reach GameBanana");
    expect(card.id, working.first.id, reason: 'the Working card became the error');
  });

  testWidgets('the Working card is down once the question is asked, and Reinstall puts one reinstall job in the queue',
      (tester) async {
    // The page carries the file, so the flow asks. The card is the consent, so the job is all the press does.
    final ignored = DateTime.utc(2026, 9, 1);
    final newer = GbFile(idRow: 1800000, dateAdded: DateTime.utc(2026, 10, 1));
    final capture = LogCapture.install();
    final mod = modWith(tracked(fileId: 1732269).copyBase(updatesDismissedUntil: ignored)).copyWith(uid: 'uid-rabbit');
    final container = await press(tester, mod, check: UpdateCheck(
      outcome: UpdateOutcome.updateAvailable,
      newerFiles: [newer],
      subject: const DownloadKey.base(modId),
    ));

    expect(raised.map((n) => n.title), contains('Getting the mod page…'));
    expect(container.read(notificationsProvider).where((n) => n.kind == NotificationKind.working), isEmpty);
    expect(find.text('Reinstall RabbitFX?'), findsOneWidget);

    await tapWithIo(tester, find.byKey(const ValueKey('reinstall_confirm')));

    expect(changed, isTrue);
    expect(find.byType(Dialog), findsNothing, reason: 'no window follows the card');
    expect(container.read(notificationsProvider), isEmpty, reason: 'the run says what happens, on the row and its cards');
    final job = queue.pressed.single.single;
    expect(job.file.idRow, 1732269, reason: 'the file the folder records, from the real page');
    expect(job.subject, 'RabbitFX');
    expect(job.task.kind, UpdateKind.reinstall);
    expect(job.task.mods.single.modId, 'RabbitFX');
    expect(job.task.mods.single.layer, const DownloadKey.base(modId));
    expect(job.task.mods.single.uid, 'uid-rabbit');
    expect(job.task.mods.single.heldFileId, 1732269);
    expect(job.task.mods.single.heldDismissedUntil, ignored);
    expect(job.task.published, isEmpty,
        reason: 'a reinstall passes nothing over, so the files the card never showed record no dismissal');
    expect(job.task.mods.single.dismissUpTo, isNull);
    expect(
      [for (final r in capture.records) if (r.fields['action'] == 'update.reinstall') r.fields['decision']],
      ['accepted'],
      reason: 'the card is the consent, and it is logged',
    );
  });

  testWidgets('a layer already in the run adds nothing and says so', (tester) async {
    final container = await press(tester, modWith(tracked(fileId: 1732269)), adds: const {});

    await tapWithIo(tester, find.byKey(const ValueKey('reinstall_confirm')));

    expect(changed, isFalse);
    expect(queue.pressed, hasLength(1));
    expect(container.read(notificationsProvider).single.title, 'Reinstall not added: the mod is already in Downloads');
  });

  testWidgets('a file another download holds adds nothing and says so, as a reinstall', (tester) async {
    final container =
        await press(tester, modWith(tracked(fileId: 1732269)), adds: const {}, notAdded: UpdateNotAdded.fileHeld);

    await tapWithIo(tester, find.byKey(const ValueKey('reinstall_confirm')));

    expect(changed, isFalse);
    expect(container.read(notificationsProvider).single.title, 'Reinstall not added: its file is already in another download');
  });

  testWidgets('the question names the file from the real page, and says what the repair does', (tester) async {
    await press(tester, modWith(tracked(fileId: 1732269)));

    final facts = find.textContaining('v77.zip · 7.7 · Main file · uploaded 2026-', findRichText: true);
    expect(facts, findsOneWidget);
    expect(find.textContaining('· 8.8 KB', findRichText: true), findsOneWidget);
    expect(find.text('The folder as it is now is saved as a snapshot.'), findsOneWidget);
    expect(find.textContaining('then the folder is cleared'), findsOneWidget);
    expect(find.textContaining('stays in the snapshot only'), findsOneWidget);
    expect(find.textContaining('keys included, are put back'), findsNothing,
        reason: 'a rebound key is not put back; only the snapshot has it');
  });

  testWidgets('Cancel changes nothing and the update never starts', (tester) async {
    final container = await press(tester, modWith(tracked(fileId: 1732269)));

    await tapWithIo(tester, find.text('Cancel'));

    expect(changed, isFalse);
    expect(find.text('Reinstall RabbitFX?'), findsNothing);
    expect(container.read(notificationsProvider), isEmpty);
    expect(queue.pressed, isEmpty, reason: 'nothing is put in the queue');
  });
}

/// Stands in for no connectivity.
class SocketFailure implements Exception {
  const SocketFailure();
}
