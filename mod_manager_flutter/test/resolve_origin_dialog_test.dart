import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/core/palette.dart';
import 'package:mod_manager_flutter/l10n/app_localizations.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/gamebanana/gamebanana.dart';
import 'package:mod_manager_flutter/models/installed_file.dart';
import 'package:mod_manager_flutter/models/mod_download.dart';
import 'package:mod_manager_flutter/models/mod_ingest.dart';
import 'package:mod_manager_flutter/models/mod_origin.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/services/folder_contents.dart';
import 'package:mod_manager_flutter/services/layer_moves.dart' show LayerFolder, LayerRefusal;
import 'package:mod_manager_flutter/services/origin_write.dart';
import 'package:mod_manager_flutter/services/patch_order.dart';
import 'package:mod_manager_flutter/screens/components/character_tile.dart' show CharacterGroundTile;
import 'package:mod_manager_flutter/screens/components/mod_detail_parts.dart' show LayerRow, LayerRowLook;
import 'package:mod_manager_flutter/screens/components/question_parts.dart'
    show ChoiceCheck, ChoiceGroup, ChoiceRadio, ChoiceRowFrame, DashedHint, NumberBox;
import 'package:mod_manager_flutter/screens/components/resolve/file_choice_panel.dart';
import 'package:mod_manager_flutter/screens/components/resolve/identity_search_panel.dart';
import 'package:mod_manager_flutter/screens/components/zenith_controls.dart';
import 'package:mod_manager_flutter/screens/dialogs/companion_resolve_dialog.dart';
import 'package:mod_manager_flutter/screens/dialogs/resolve_origin_dialog.dart';
import 'package:mod_manager_flutter/screens/dialogs/resolve_origin_view.dart';
import 'package:mod_manager_flutter/services/bulk_update_check.dart';
import 'package:mod_manager_flutter/services/gamebanana/gamebanana_client.dart';
import 'package:mod_manager_flutter/services/gamebanana/gamebanana_endpoints.dart';
import 'package:mod_manager_flutter/services/gamebanana/remote_mod_metadata.dart';
import 'package:mod_manager_flutter/services/http/http_transport.dart';
import 'package:mod_manager_flutter/services/patch_record.dart' show withPatchShape;
import 'package:mod_manager_flutter/services/update_apply/update_write_route.dart';
import 'package:mod_manager_flutter/services/update_check.dart';
import 'package:mod_manager_flutter/utils/marketplace_providers.dart' show categoryChildrenProvider;
import 'package:mod_manager_flutter/utils/relative_age.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/fake_http_transport.dart';
import 'support/fixtures.dart';
import 'support/localized_harness.dart';
import 'support/origin_shorthand.dart';
import 'support/test_container.dart';

/// Records what the dialog would have done locally, and touches nothing.
///
/// The real gateway goes through `ApiService`, which lazily builds a
/// `ConfigService` that writes the developer's actual `<appData>/config.json` —
/// so a test using it would clobber their library paths and favourites just by
/// mounting the widget.
class _FakeGateway implements ResolveOriginGateway {
  _FakeGateway({
    this.probe,
    this.result = OriginWriteResult.written,
    this.current,
    this.facts,
    this.orderResult,
  });

  /// What the stores and the folder hold, for the dialog's plan of a reorder; null reads as unreadable. A test sets it
  /// again to stand in for the folder changing while the dialog is open.
  ({Set<(String, String)> held, FolderContents onDisk})? facts;

  /// Whether a reorder that stopped part-way left files to put back, which the dialog then plans nothing against.
  bool pending = false;

  /// What a save that moves files answers when it fails; null runs the record write and answers by it. A test sets it
  /// again to stand in for what the write finds in the folder.
  PatchOrderResult? orderResult;

  /// The writes in the order they ran: `files` for a save that moves files, `record` for each record write.
  final List<String> events = [];

  /// The new order of each save that moved files, and the layers it was opened on.
  final List<({List<String> order, List<String> opened})> orders = [];

  final DateTime? probe;

  /// What a write that the transform did not decline answers.
  final OriginWriteResult result;

  /// The block "on disk" the write path hands to the update function. Set it
  /// to something other than what the dialog was opened with to stand in for a
  /// sidecar rewritten while the dialog was up.
  final ModOrigin? current;

  int probeCalls = 0;
  int writes = 0;
  ModOrigin? written;
  bool abandoned = false;
  final List<String> filled = [];
  final List<RemoteModMetadata> fills = [];

  @override
  Future<DateTime?> installDateProxy(String modId) async {
    probeCalls++;
    return probe;
  }

  @override
  Future<OriginWriteResult> writeOrigin(
    String modId,
    ModOrigin? Function(ModOrigin? current) update,
  ) async {
    writes++;
    events.add('record');
    written = update(current);
    abandoned = written == null;
    return abandoned ? OriginWriteResult.declined : result;
  }

  @override
  Future<void> fillMetadata(String modId, RemoteModMetadata remote) async {
    filled.add(modId);
    fills.add(remote);
  }

  @override
  Future<({LayerFolder? read, bool pending})> layerFacts(String modId) async => (read: facts, pending: pending);

  @override
  Future<PatchOrderResult> writeOrder(
    String modId,
    ModOrigin? Function(ModOrigin? current) update, {
    required List<String> opened,
    required List<String> order,
  }) async {
    events.add('files');
    orders.add((order: order, opened: opened));
    if (orderResult case final failed?) return failed;
    final recorded = await writeOrigin(modId, update);
    return PatchOrderResult(
      recorded == OriginWriteResult.written ? PatchOrderOutcome.written : PatchOrderOutcome.declined,
      movedFiles: true,
    );
  }
}

/// A gateway whose writes wait for [release], so a test can look at the dialog while Save is running.
class _HeldGateway extends _FakeGateway {
  _HeldGateway({super.current});

  final release = Completer<void>();

  @override
  Future<OriginWriteResult> writeOrigin(String modId, ModOrigin? Function(ModOrigin? current) update) async {
    await release.future;
    return super.writeOrigin(modId, update);
  }
}

/// A gateway whose read of the stores and the folder answers only once [late] does, so a test can move a row first.
class _LateGateway extends _FakeGateway {
  _LateGateway({super.current, required this.late});

  final Future<({Set<(String, String)> held, FolderContents onDisk})?> late;

  @override
  Future<({LayerFolder? read, bool pending})> layerFacts(String modId) async => (read: await late, pending: false);
}

/// A transport whose answers wait for [release], so a test can look at the dialog while a page loads.
class _HeldTransport implements HttpTransport {
  _HeldTransport(this.inner);

  final FakeHttpTransport inner;
  final release = Completer<void>();

  @override
  Future<HttpResponse> get(Uri url, {Map<String, String> headers = const {}, Duration timeout = const Duration(seconds: 30)}) async {
    await release.future;
    return inner.get(url, headers: headers, timeout: timeout);
  }

  @override
  void close() {}
}

/// A transport whose answer for [held] alone waits for [release], so a test can let a page arrive late.
class _OneHeldTransport implements HttpTransport {
  _OneHeldTransport(this.inner, this.held);

  final FakeHttpTransport inner;
  final Uri held;
  final release = Completer<void>();

  @override
  Future<HttpResponse> get(Uri url, {Map<String, String> headers = const {}, Duration timeout = const Duration(seconds: 30)}) async {
    if (url == held) await release.future;
    return inner.get(url, headers: headers, timeout: timeout);
  }

  @override
  void close() {}
}

/// Stands in for a `SocketException` without importing `dart:io` into a widget
/// test — the client only cares that the transport threw.
class _TransportFailure implements Exception {
  const _TransportFailure();
}

void main() {
  const endpoints = GameBananaEndpoints();

  /// The single-id `Mod/Multi` request both resolve steps make for a mod.
  Uri recordUrlOf(int modId) =>
      endpoints.modsMulti([modId], updateCheckProperties);
  final recordUrl = recordUrlOf(531649);
  // Asked for only by the optional metadata fill.
  final profileUrl = endpoints.modProfile(531649);
  final searchUrl = Uri.parse(
    'https://gamebanana.com/apiv13/Util/Search/Results'
    '?_sModelName=Mod&_sSearchString=Ellen%20Swimsuit&_idGameRow=19567&_nPage=1',
  );

  /// Scrolls [finder] into view, then taps it: the dialog's body scrolls,
  /// and a tap on a widget below the fold lands on whatever is painted there.
  Future<void> tapInView(WidgetTester tester, Finder finder) async {
    // Centred rather than at the top edge, where a row inside the file list can sit under the dialog's header.
    await Scrollable.ensureVisible(tester.element(finder), alignment: .5);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// The radio of a picked row.
  final pickedRadio = find.byWidgetPredicate((w) => w is ChoiceRadio && w.selected);

  /// A file list's own scroll view, bounded inside the dialog's.
  final fileList = find.descendant(of: find.byType(FileChoicePanel), matching: find.byType(Scrollable));

  /// Step 2's "I don't know which file", the link beside its heading.
  final dontKnowLink = find.widgetWithText(ResolveLink, "I don't know which file");

  /// Step 3's Add a patch from GameBanana.
  ButtonStyleButton addPatchButton(WidgetTester tester) => tester.widget<ButtonStyleButton>(find.ancestor(
        of: find.text('Add a patch from GameBanana'),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ));

  /// Step 2's number box once answered, as the board draws it (`.n.ok`): the digit on the accent.
  /// The tick is step 1's alone, so it is the only one.
  void expectStepTwoAnswered(WidgetTester tester) {
    final box = find.descendant(
      of: find.byType(ResolveStep),
      matching: find.byWidgetPredicate((w) => w is NumberBox && w.number == 2),
    );
    final palette = ZenithPalette.of(tester.element(box));
    final fill = tester.widget<Container>(find.descendant(of: box, matching: find.byType(Container)));
    expect((fill.decoration! as BoxDecoration).color, palette.accent);
    expect(tester.widget<Text>(find.descendant(of: box, matching: find.text('2'))).style?.color, palette.onAccent);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
  }

  /// The download card's box.
  final infoBox = find.byType(ChoiceCheck);
  bool infoTicked(WidgetTester tester) => tester.widget<ChoiceCheck>(infoBox).ticked;

  ModInfo mod({ModOrigin? origin, String name = 'RabbitFX', String characterId = 'unknown'}) => ModInfo(
        id: name,
        name: name,
        characterId: characterId,
        isActive: false,
        origin: origin,
      );

  ModOrigin tracked({
    int modId = 531649,
    String? archiveMd5,
    DateTime? installedAt,
    OriginConfidence modIdConfidence = OriginConfidence.inferred,
    OriginTracking tracking = OriginTracking.auto,
    int? fileId,
    String? version,
    String? versionLabel,
    OriginConfidence versionConfidence = OriginConfidence.unknown,
    OriginProvenance provenance = OriginProvenance.importedFolder,
    DateTime? baselineRemoteDate,
  }) =>
      originFixture(
        source: 'gamebanana',
        modId: modId,
        modIdConfidence: modIdConfidence,
        provenance: provenance,
        installedAt: installedAt,
        archiveMd5: archiveMd5,
        tracking: tracking,
        fileId: fileId,
        version: version,
        versionLabel: versionLabel,
        versionConfidence: versionConfidence,
        baselineRemoteDate: baselineRemoteDate,
      );

  /// Mounts the dialog with a scripted transport. Nothing here reaches a
  /// network or a filesystem.
  Future<_FakeGateway> pumpDialog(
    WidgetTester tester, {
    required ModInfo target,
    HttpTransport? transport,
    _FakeGateway? gateway,

    /// Extra overrides, for the one action this dialog does not perform
    /// itself: taking a patch out reaches the mod folder and the snapshot
    /// store, so a test of it mounts a `TempLibrary`'s.
    List<Override> overrides = const [],
  }) async {
    // Written out rather than as `transport ?? FakeHttpTransport()..stub(...)`:
    // a cascade binds looser than `??`, so that form silently stubs a
    // caller-supplied transport too.
    final http = transport ??
        (FakeHttpTransport()
          ..stub(recordUrl, body: gbMultiRecordFixture(531649))
          ..stub(profileUrl, body: loadGbFixture('mod_profile_531649')));
    // Unless a test is standing in for a sidecar rewritten mid-dialog, what the
    // write path reads back off disk is what the mod already carried.
    final fake = gateway ?? _FakeGateway(current: target.origin);
    await pumpLocalized(
      tester,
      ResolveOriginDialog(mod: target, gateway: fake),
      overrides: [
        gameBananaClientProvider.overrideWithValue(
          GameBananaClient(transport: http, maxRetries: 0),
        ),
        // The Character Skins tree the fill files a mod by, as captured.
        categoryChildrenProvider.overrideWith((ref, id) async => capturedCategoryChildren(id)),
        ...overrides,
      ],
    );
    return fake;
  }

  group('a mod whose identity is already known', () {
    testWidgets('lists every published file with a stated reason',
        (tester) async {
      await pumpDialog(
        tester,
        target: mod(origin: tracked(installedAt: DateTime.utc(2026, 5, 8, 14))),
      );
      expectBuilt(ResolveOriginDialog);

      // The mod page's name, so the identity card really resolved.
      expect(find.textContaining('RabbitFX'), findsWidgets);
      // Current files and archived ones both, because an old install matches a
      // superseded file far more often than the current one. The row is titled
      // by its **filename**; the author's label is the greyed line under it,
      // joined with the version — so it reads `7.7 · Main file`.
      expect(find.text('v77.zip'), findsOneWidget);
      expect(find.textContaining('Main file'), findsWidgets);
      // Ranked *and* explained — a ranking with no visible reason cannot be
      // argued with.
      expect(
        find.text('newest file that existed when you installed this'),
        findsOneWidget,
      );

      // A row is three lines now rather than two, so fewer fit the bounded
      // picker and the low-ranked ones are genuinely off-screen — that is what
      // the list scrolling inside itself is for. Worth asserting rather than
      // dropping: it is how "both kinds are listed" stays true.
      await tester.drag(fileList, const Offset(0, -260));
      await tester.pumpAndSettle();
      expect(find.textContaining('Glow demo'), findsOneWidget);
    });

    testWidgets('a banked hash settles it and says so', (tester) async {
      await pumpDialog(
        tester,
        target: mod(
          origin: tracked(archiveMd5: '18b741db96df8c640d7c897681c5e478'),
        ),
      );
      expect(find.text('byte-identical to your archive'), findsOneWidget);
      // Phrased as a match, never as verification: md5 is a matching key only.
      expect(find.textContaining('byte-identical to this file'), findsOneWidget);
      expect(find.textContaining('verified'), findsNothing);
    });

    testWidgets('saving a hash-matched pick writes exact confidence',
        (tester) async {
      final gateway = await pumpDialog(
        tester,
        target: mod(
          origin: tracked(archiveMd5: '18b741db96df8c640d7c897681c5e478'),
        ),
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(gateway.writes, 1);
      expect(gateway.written!.fileId, 1695165);
      expect(gateway.written!.version, '7.3');
      expect(gateway.written!.versionLabel, 'Main file');
      expect(gateway.written!.versionConfidence, OriginConfidence.exact);
      // Confirming an inferred identity raises it — it came from a free-form
      // field a human typed, and this is the human saying yes.
      expect(gateway.written!.modIdConfidence, OriginConfidence.user);
    });

    testWidgets("binding the mod saves its page's title with it", (tester) async {
      // So the details panel names the download after a restart, without a request.
      final pageName = (jsonDecode(gbMultiRecordFixture(531649)) as List).single['_sName'] as String;
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: tracked(archiveMd5: '18b741db96df8c640d7c897681c5e478')),
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(gateway.writes, 1);
      expect(gateway.written!.base!.name, pageName);
    });

    testWidgets('identity and file are one write, not two', (tester) async {
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: tracked()),
      );
      await tester.tap(find.text('v77.zip'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(gateway.writes, 1);
      expect(gateway.written!.versionConfidence, OriginConfidence.user);
    });

    testWidgets('abandons rather than binding a file to the wrong mod',
        (tester) async {
      // The sidecar was rebound to a different mod while the dialog was open.
      // The transform sees what is on disk now, and must decline.
      final gateway = _FakeGateway(current: tracked(modId: 999));
      await pumpDialog(
        tester,
        target: mod(
          origin: tracked(modIdConfidence: OriginConfidence.user),
        ),
        gateway: gateway,
      );
      await tester.tap(find.text('v77.zip'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(gateway.abandoned, isTrue);
      // Still open, with a warning that names the real reason rather than the filesystem.
      expect(find.byType(ResolveOriginDialog), findsOneWidget);
      expect(find.textContaining('changed while this dialog was open'), findsOneWidget);
      expect(find.textContaining('may be read-only'), findsNothing);
    });

    testWidgets('"I don\'t know which" is staged like a file, and Save records a baseline and no file',
        (tester) async {
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: tracked(installedAt: DateTime.utc(2026, 3, 1), fileId: 1732269, versionConfidence: OriginConfidence.user)),
      );
      await tapInView(tester, dontKnowLink);

      // The file list goes, and the dated card says what the answer records, dated as the write will date it.
      expect(gateway.writes, 0);
      expect(find.byType(FileChoicePanel), findsNothing);
      expect(find.text('You have it as of 2026-03-01'), findsOneWidget);
      expect(find.text('Updates uploaded after 2026-03-01 are found with the rest of your library.'), findsOneWidget);
      // Step 2's number box is answered, as for a picked file.
      expectStepTwoAnswered(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(gateway.writes, 1);
      expect(gateway.written!.versionConfidence, OriginConfidence.assumedLatest);
      expect(gateway.written!.baselineRemoteDate, DateTime.utc(2026, 3, 1));
      expect(gateway.written!.fileId, isNull, reason: 'one answer per layer: the date replaces the file on record');
    });

    testWidgets('"Pick a file instead" brings the list back with the recorded file picked', (tester) async {
      await pumpDialog(
        tester,
        target: mod(origin: tracked(
          modIdConfidence: OriginConfidence.user,
          installedAt: DateTime.utc(2026, 3, 1),
          fileId: 1492636,
          versionLabel: 'Glow demo',
          versionConfidence: OriginConfidence.user,
        )),
      );
      await tapInView(tester, dontKnowLink);
      final save = find.widgetWithText(FilledButton, 'Save');
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);

      await tapInView(tester, find.text('Pick a file instead'));
      expect(find.byType(FileChoicePanel), findsOneWidget);
      expect(pickedRadio, findsOneWidget);
      expect(tester.widget<FilledButton>(save).onPressed, isNull, reason: 'back to what is on record');
    });

    testWidgets('the assumed baseline is clamped to the mod\'s own age',
        (tester) async {
      // A hand-copied library keeps the author's build timestamps, so the proxy
      // install date can predate the mod itself — unclamped, that flags every
      // file it ever published. The fixture's mod was created 2024-07-29.
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: tracked(installedAt: DateTime.utc(2019))),
      );
      await tapInView(tester, dontKnowLink);
      // The card quotes the clamped date, the one the write records.
      expect(find.textContaining('You have it as of 2024-'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(gateway.written!.baselineRemoteDate!.year, 2024);
    });

    testWidgets('"not from GameBanana" silences it without erasing identity',
        (tester) async {
      final gateway = await pumpDialog(tester, target: mod(origin: tracked()));
      await tester.ensureVisible(find.text("Not from GameBanana, or it's my own"));
      await tester.pumpAndSettle();
      await tester.tap(find.text("Not from GameBanana, or it's my own"));
      await tester.pumpAndSettle();

      expect(gateway.written!.tracking, OriginTracking.off);
      // Kept so turning it back on is an undo rather than a second trip
      // through the dialog.
      expect(gateway.written!.modId, 531649);
    });

    testWidgets('a failed write says so instead of closing quietly',
        (tester) async {
      // A read-only mod folder or an odd network share. Closing on a failed
      // write would leave the user believing the mod is tracked when nothing
      // was recorded — and nothing re-attempts this write.
      final gateway = _FakeGateway(
        current: tracked(),
        result: OriginWriteResult.writeFailed,
      );
      await pumpDialog(
        tester,
        target: mod(origin: tracked()),
        gateway: gateway,
      );
      await tester.tap(find.text('v77.zip'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.byType(ResolveOriginDialog), findsOneWidget);
      expect(find.textContaining('may be read-only'), findsOneWidget);
    });

    testWidgets('"it\'s my own" survives the mod page being unreachable',
        (tester) async {
      // The hatch is a statement about the folder, so it needs nothing from the
      // network. "Assume current" is deliberately absent here instead — its
      // baseline is clamped against the mod's creation date, which is exactly
      // the field that just failed to arrive.
      final transport = FakeHttpTransport()
        ..enqueueError(recordUrl, const _TransportFailure());
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: tracked()),
        transport: transport,
      );

      expect(find.textContaining("Couldn't reach GameBanana"), findsOneWidget);
      expect(find.text("I don't know which file"), findsNothing);

      await tester.tap(find.text("Not from GameBanana, or it's my own"));
      await tester.pumpAndSettle();
      expect(gateway.written!.tracking, OriginTracking.off);
    });

    testWidgets('"Search instead" drops back to a search that has already run',
        (tester) async {
      // Not an empty box with the folder name already typed into it — that
      // reads as a control that did nothing.
      final transport = FakeHttpTransport()
        ..stub(recordUrl, body: gbMultiRecordFixture(531649))
        ..stub(
          Uri.parse(
            'https://gamebanana.com/apiv13/Util/Search/Results'
            '?_sModelName=Mod&_sSearchString=RabbitFX&_idGameRow=19567&_nPage=1',
          ),
          body: loadGbFixture('search_ellen'),
        );
      await pumpDialog(
        tester,
        target: mod(origin: tracked()),
        transport: transport,
      );

      await tester.tap(find.text('Search instead'));
      await tester.pumpAndSettle();

      expect(find.byType(IdentitySearchPanel), findsOneWidget);
      expect(find.text('Search instead'), findsNothing);
      expect(
        transport.requests.where((u) => u.path.contains('Search')),
        hasLength(1),
      );
    });

    testWidgets('"it\'s my own" does not pull data off the page it disowns',
        (tester) async {
      // The checkbox sits above the hatch in the same column, so ticking it and
      // then answering "not from GameBanana" is ordinary. Honouring both would
      // write that page's description and gallery into a mod the user has just
      // said isn't from there.
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: tracked()),
      );
      await tapInView(tester, infoBox);
      expect(infoTicked(tester), isTrue);
      await tester.ensureVisible(find.text("Not from GameBanana, or it's my own"));
      await tester.pumpAndSettle();
      await tester.tap(find.text("Not from GameBanana, or it's my own"));
      await tester.pumpAndSettle();

      expect(gateway.written!.tracking, OriginTracking.off);
      expect(gateway.filled, isEmpty);
    });

    testWidgets('Save is dead when there is nothing left to record',
        (tester) async {
      // Identity already confirmed, no file picked: saving would write the
      // block back byte-for-byte and trigger a rescan, which reads as an action.
      final gateway = await pumpDialog(
        tester,
        target: mod(
          origin: tracked(
            modIdConfidence: OriginConfidence.user,
            installedAt: DateTime.utc(2026, 3, 1),
          ),
        ),
      );
      final save = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save'),
      );
      expect(save.onPressed, isNull);

      await tester.tap(find.text('v77.zip'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(gateway.writes, 1);
    });

    // The dialog reads the mod's `Mod/Multi` record, which carries no
    // description, tags or gallery, so the fill is the one step that asks for
    // the full mod page — and only once Save is pressed with the box ticked.
    FakeHttpTransport recordAndProfile() => FakeHttpTransport()
      ..stub(recordUrl, body: gbMultiRecordFixture(531649))
      ..stub(profileUrl, body: loadGbFixture('mod_profile_531649'));

    testWidgets('the metadata fill stays off unless it is asked for',
        (tester) async {
      final transport = recordAndProfile();
      final gateway = await pumpDialog(
        tester,
        target:
            mod(origin: tracked(archiveMd5: '18b741db96df8c640d7c897681c5e478')),
        transport: transport,
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(gateway.filled, isEmpty);
      expect(transport.requests, isNot(contains(profileUrl)));
    });

    testWidgets('ticking the box fills what the mod is missing', (tester) async {
      final transport = recordAndProfile();
      final gateway = await pumpDialog(
        tester,
        target:
            mod(origin: tracked(archiveMd5: '18b741db96df8c640d7c897681c5e478')),
        transport: transport,
      );
      await tapInView(tester, infoBox);
      expect(infoTicked(tester), isTrue);
      expect(transport.requests, isNot(contains(profileUrl)),
          reason: 'ticking the box is not yet an answer');

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(gateway.filled, ['RabbitFX']);
      expect(transport.requests.where((u) => u == profileUrl), hasLength(1));
      // Only the profile carries a description; the `Mod/Multi` record has none.
      expect(gateway.fills.single.description, isNotNull);
    });

    testWidgets("the fill files a member's mod under its member", (tester) async {
      // 749518 is filed under "Eldreda Sunbringer", whose parent is Sunbringer rather than Character Skins.
      final transport = FakeHttpTransport()
        ..stub(recordUrlOf(749518), body: gbMultiRecordFixture(749518, batch: 'mod_multi_sunbringer_15'))
        ..stub(endpoints.modProfile(749518), body: loadGbFixture('mod_profile_749518'));
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: tracked(modId: 749518, archiveMd5: '27d91dc728788a1999bd5f008c69b309')),
        transport: transport,
      );
      await tapInView(tester, infoBox);

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final fill = gateway.fills.single;
      expect((fill.characterId, fill.characterMember), ('sunbringer', 'eldreda'));
    });

    testWidgets('a mod page that will not load still saves the origin',
        (tester) async {
      // The tracking data is what the user came to set; the fill is extra.
      final transport = FakeHttpTransport()
        ..stub(recordUrl, body: gbMultiRecordFixture(531649))
        ..enqueueError(profileUrl, const _TransportFailure());
      final gateway = await pumpDialog(
        tester,
        target:
            mod(origin: tracked(archiveMd5: '18b741db96df8c640d7c897681c5e478')),
        transport: transport,
      );
      await tapInView(tester, infoBox);
      expect(infoTicked(tester), isTrue);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(gateway.writes, 1);
      expect(gateway.written!.fileId, 1695165);
      expect(gateway.filled, isEmpty);
      expect(find.byType(ResolveOriginDialog), findsNothing,
          reason: 'it closes as any successful save does');
    });
  });

  group('what is already tracked', () {
    // The dialog states its own subject's answer: the recorded file is marked and picked in step 2,
    // and a date-only answer opens as the dated card. Step 1 adds no lines of its own under the Found card.

    testWidgets('a date-only mod opens on the dated card, quoting the recorded baseline', (tester) async {
      // Not the install date: `assumeCurrent` clamps the stored baseline to the
      // mod's creation date, so the two legitimately differ and quoting the
      // derived one would state a cutoff that is not in force.
      await pumpDialog(
        tester,
        target: mod(
          origin: tracked(
            modIdConfidence: OriginConfidence.user,
            installedAt: DateTime.utc(2024, 1, 1),
            baselineRemoteDate: DateTime.utc(2026, 6, 29),
            versionConfidence: OriginConfidence.assumedLatest,
          ),
        ),
      );
      expect(find.text('You have it since 2026-06-29'), findsOneWidget);
      expect(find.text('No file is recorded, only this date. Anything uploaded after it shows up as an update.'),
          findsOneWidget);
      expect(find.text('Updates uploaded after 2026-06-29 are found with the rest of your library.'), findsOneWidget);
      expect(find.textContaining('2024-01-01'), findsNothing);
      expect(find.byType(FileChoicePanel), findsNothing);
      expect(dontKnowLink, findsNothing, reason: 'it is the answer already');
      // Nothing changed, so there is nothing to save; reopened, the button is Save and the intro is gone.
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save')).onPressed, isNull);
      expect(find.textContaining('Tell Zenith where this mod came from'), findsNothing);
    });

    testWidgets("a recorded baseline from before the page existed is quoted as the page's date, as the check reads it",
        (tester) async {
      // "Mark as current" in bulk writes no clamp;
      // the update check floors the baseline at the page's creation date (2024-07-29 for the fixture),
      // so that is the date updates are found after.
      await pumpDialog(
        tester,
        target: mod(
          origin: tracked(baselineRemoteDate: DateTime.utc(2019, 1, 1), versionConfidence: OriginConfidence.assumedLatest),
        ),
      );
      expect(find.textContaining('You have it since 2024-07-'), findsOneWidget);
      expect(find.textContaining('2019-01-01'), findsNothing);
    });

    testWidgets('a chosen file is marked on its row and preselected, with nothing more under step 1', (tester) async {
      await pumpDialog(
        tester,
        target: mod(
          origin: tracked(
            fileId: 1492636,
            versionLabel: 'Glow demo',
            versionConfidence: OriginConfidence.user,
          ),
        ),
      );
      // Marked on the row it refers to...
      expect(find.text('on record'), findsOneWidget);
      // ...and selected, so the answer is visible rather than merely available.
      expect(pickedRadio, findsOneWidget);
      // Step 2's badge says which file is recorded, so step 1 does not repeat it.
      expect(find.textContaining('the file you chose'), findsNothing);
      expect(find.textContaining('not confirmed'), findsNothing);
    });

    testWidgets('Save is dead when the preselected row is what is recorded',
        (tester) async {
      // The recorded row being preselected makes Save live the instant the
      // dialog opens; pressing it would rewrite the block byte-for-byte, close,
      // and trigger a rescan, which reads as though it did something.
      //
      // The block has to match the file *completely* for that to be true —
      // including the variant label, which is what `_sDescription` carries.
      // A record missing it is genuinely improvable, and Save stays live.
      await pumpDialog(
        tester,
        target: mod(
          origin: tracked(
            fileId: 1492636,
            versionLabel: 'Glow demo',
            modIdConfidence: OriginConfidence.user,
            versionConfidence: OriginConfidence.user,
          ),
        ),
      );
      final save = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save'),
      );
      expect(save.onPressed, isNull);
    });

    testWidgets('re-saving a downloaded file does not demote it to a guess',
        (tester) async {
      // `exact` is the tier that gates unattended updates, and picking a row
      // records `user` unless a hash matched — so confirming what we downloaded
      // would have *lowered* it. Harmless while nothing preselected the recorded
      // row; with the fix above, pressing Save was enough.
      final gateway = await pumpDialog(
        tester,
        target: mod(
          origin: tracked(
            fileId: 1492636,
            versionLabel: 'Glow demo',
            modIdConfidence: OriginConfidence.inferred,
            versionConfidence: OriginConfidence.exact,
            provenance: OriginProvenance.downloaded,
          ),
        ),
      );
      // Identity is still `inferred`, so there is a real change to save.
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(gateway.written?.versionConfidence, OriginConfidence.exact);
      expect(gateway.written?.modIdConfidence, OriginConfidence.user);
    });

    testWidgets('re-picking a guessed row upgrades it to a confirmed one',
        (tester) async {
      // The other direction: `inferred` is waiting for exactly this, so the
      // no-demotion rule must not freeze a weak tier in place.
      final gateway = await pumpDialog(
        tester,
        target: mod(
          origin: tracked(
            fileId: 1492636,
            versionLabel: 'Glow demo',
            modIdConfidence: OriginConfidence.user,
            versionConfidence: OriginConfidence.inferred,
          ),
        ),
      );
      await tapInView(tester, find.textContaining('Glow demo · uploaded'));
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(gateway.written?.versionConfidence, OriginConfidence.user);
    });

    testWidgets('changing the mod stops quoting the old one\'s date', (tester) async {
      // After "Search instead" step 1 names no page, while the recorded baseline belongs to the previous one.
      await pumpDialog(
        tester,
        target: mod(
          origin: tracked(baselineRemoteDate: DateTime.utc(2026, 6, 29), versionConfidence: OriginConfidence.assumedLatest),
        ),
      );
      expect(find.textContaining('2026-06-29'), findsWidgets);

      await tester.tap(find.text('Search instead'));
      await tester.pumpAndSettle();
      expect(find.textContaining('2026-06-29'), findsNothing);
    });
  });

  group('a mod with no identity', () {
    testWidgets('searches for the folder name and probes an install date',
        (tester) async {
      final transport = FakeHttpTransport()
        ..stub(searchUrl, body: loadGbFixture('search_ellen'))
        ..stub(recordUrl, body: gbMultiRecordFixture(531649));
      final gateway = _FakeGateway(probe: DateTime.utc(2025, 1, 1));

      await pumpDialog(
        tester,
        target: mod(name: 'Ellen Swimsuit'),
        transport: transport,
        gateway: gateway,
      );

      expect(find.byType(IdentitySearchPanel), findsOneWidget);
      expect(find.text('Ellen Swimsuit'), findsWidgets);
      // A folder with no page yet starts tracking rather than saving, and it can't until a page is picked.
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Start tracking')).onPressed, isNull);
      // Nothing to pick from until a page is: the footer says nothing while the search is up.
      expect(find.text("Pick a file, or say you don't know which."), findsNothing);
      // The backfill only walks folders it can recover an identity for, so a mod
      // that never had a source_url has no install date until this probe.
      expect(gateway.probeCalls, 1);
    });

    testWidgets('Start tracking waits for a file or "I don\'t know which file", never a page alone', (tester) async {
      final transport = FakeHttpTransport()
        ..stub(searchUrl, body: loadGbFixture('search_ellen'))
        ..stub(recordUrl, body: gbMultiRecordFixture(531649));
      final gateway = _FakeGateway(probe: DateTime.utc(2025, 1, 1));
      await pumpDialog(tester, target: mod(name: 'Ellen Swimsuit'), transport: transport, gateway: gateway);
      await tester.enterText(find.byType(TextField), 'https://gamebanana.com/mods/531649');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      final start = find.widgetWithText(FilledButton, 'Start tracking');
      expect(tester.widget<FilledButton>(start).onPressed, isNull, reason: 'a page alone gives the check nothing to compare');
      expect(find.text("Pick a file, or say you don't know which."), findsOneWidget);

      await tapInView(tester, dontKnowLink);
      expect(tester.widget<FilledButton>(start).onPressed, isNotNull);
      await tapInView(tester, find.text('Pick a file instead'));
      expect(tester.widget<FilledButton>(start).onPressed, isNull);
      await tapInView(tester, find.text('v77.zip'));
      expect(tester.widget<FilledButton>(start).onPressed, isNotNull);

      await tester.tap(start);
      await tester.pumpAndSettle();
      expect(gateway.written!.base!.modId, 531649);
      expect(gateway.written!.base!.fileId, 1732269);
    });

    testWidgets('a pasted file link says why it cannot work', (tester) async {
      // Probed against the live API: neither apiv13 nor the legacy Core API
      // exposes the mod a file belongs to, so this is a dead end however it is
      // dressed up. Saying so beats searching for the url as if it were a name.
      await pumpDialog(tester, target: mod(name: 'Ellen Swimsuit'));

      await tester.enterText(
        find.byType(TextField),
        'https://gamebanana.com/dl/1701141',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(
        find.textContaining('points at a file, not at a mod page'),
        findsOneWidget,
      );
    });

    testWidgets('a pasted mod page resolves without searching', (tester) async {
      final transport = FakeHttpTransport()
        ..stub(searchUrl, body: loadGbFixture('search_ellen'))
        ..stub(recordUrl, body: gbMultiRecordFixture(531649));

      await pumpDialog(
        tester,
        target: mod(name: 'Ellen Swimsuit'),
        transport: transport,
      );
      await tester.enterText(
        find.byType(TextField),
        'https://gamebanana.com/mods/531649',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(find.text('Which file from that page is in this folder?'), findsOneWidget);
      // The url went to the mod's record, not into the search box's query —
      // searching for a url as if it were a mod name finds nothing.
      expect(
        transport.requests.where((u) => '$u'.contains('gamebanana.com%2Fmods')),
        isEmpty,
      );
    });

    testWidgets('"not from GameBanana" is reachable with no identity at all',
        (tester) async {
      // The single most common honest answer for a legacy library, so it cannot
      // be gated behind finding a mod page first.
      final gateway = await pumpDialog(tester, target: mod(name: 'my own thing'));
      await tester.tap(find.text("Not from GameBanana, or it's my own"));
      await tester.pumpAndSettle();

      expect(gateway.written!.tracking, OriginTracking.off);
    });
  });

  group('a mod the user declared their own', () {
    testWidgets('offers to resume rather than re-asking', (tester) async {
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: tracked(tracking: OriginTracking.off)),
      );
      expect(find.text('Which file from that page is in this folder?'), findsNothing);
      expect(find.text('Patches in this folder'), findsNothing);
      expect(find.text('Search instead'), findsNothing);
      expect(find.text("You marked this mod as your own, so it isn't checked for updates."), findsOneWidget);
      expect(find.text('Local'), findsOneWidget, reason: 'the header says how the card reads it');

      await tester.tap(find.text('Track this mod again'));
      await tester.pumpAndSettle();
      expect(gateway.written!.tracking, OriginTracking.auto);
    });

    testWidgets('fetches nothing it could never show', (tester) async {
      // The whole view is one notice and one button; a mod page cannot fill in
      // any of it, so the request would be a round trip for nothing. The probe
      // is a folder walk for the same nothing.
      final transport = FakeHttpTransport()
        ..stub(recordUrl, body: gbMultiRecordFixture(531649));
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: tracked(tracking: OriginTracking.off)),
        transport: transport,
      );

      expect(transport.requests, isEmpty);
      expect(gateway.probeCalls, 0);
    });
  });

  group('the other mod in the folder', () {
    // The second identity can only come from the user: they assembled the
    // folder by hand, possibly from a source the app never saw. This is the
    // only route by which one is ever recorded.
    // Any captured record with a file list will do for the *other* mod; this
    // one publishes ten, which is what makes the picker worth testing.
    const otherModId = 528481;
    const otherModName = 'Megalodon Maid Ellen';
    // The search's second result, for a test that picks one mod and then
    // another.
    const thirdModId = 541825;
    const thirdModName = 'Jane Doe +Skin - H Redux (Bottom Heavy | Vanilla)';
    final companionSearchUrl = Uri.parse(
      'https://gamebanana.com/apiv13/Util/Search/Results'
      '?_sModelName=Mod&_sSearchString=RabbitFX&_idGameRow=19567&_nPage=1',
    );

    FakeHttpTransport bothPages() => FakeHttpTransport()
      ..stub(recordUrl, body: gbMultiRecordFixture(531649))
      ..stub(recordUrlOf(otherModId), body: gbMultiRecordFixture(otherModId))
      ..stub(
        companionSearchUrl,
        body: gbSearchOfMultiRecords(const [otherModId, thirdModId]),
      );

    /// A folder that **is** a patch, with nothing recorded under it.
    ModOrigin patchShaped() => tracked(
          modIdConfidence: OriginConfidence.exact,
          fileId: 1732269,
          versionConfidence: OriginConfidence.exact,
          provenance: OriginProvenance.downloaded,
        ).copyWith(ingest: const ModIngest(patchShaped: true));

    /// The same folder after the user said what it patches: [base] inserted
    /// underneath, so the patch is the layer above it.
    ModOrigin patchShapedWithBase(List<ModDownload> base) =>
        patchShaped().withBaseInserted(base.single);

    testWidgets('an ordinary mod is never asked about a second one',
        (tester) async {
      // The row exists only where there is something to say. Offering it on
      // every mod would turn a rare, specific question into furniture.
      await pumpDialog(tester, target: mod(origin: tracked(fileId: 1732269)));
      await tester.pumpAndSettle();

      expect(find.text('Name the mod it patches'), findsNothing);
      expect(find.byType(ResolveOpenCard), findsNothing);
    });

    /// A folder holding the mod with a patch written over it. Both of the
    /// patch's axes are `exact` because the app performed that download, and
    /// [files] is what makes it removable.
    ModOrigin withPatchInside({bool files = true}) {
      final own = tracked(
        modIdConfidence: OriginConfidence.exact,
        fileId: 1732269,
        versionConfidence: OriginConfidence.exact,
        provenance: OriginProvenance.downloaded,
      );
      return own.copyWith(downloads: [
        own.base!,
        patchFixture(
          modId: otherModId,
          modIdConfidence: OriginConfidence.exact,
          fileId: 1462303,
          versionConfidence: OriginConfidence.exact,
          files: files
              ? const [InstalledFile(path: 'Textures/Body.dds')]
              : const [],
        ),
      ]);
    }

    /// The folder's own page, plus the name lookup the peer list does for the
    /// companion.
    FakeHttpTransport namedPatch() => FakeHttpTransport()
      ..stub(recordUrl, body: gbMultiRecordFixture(531649))
      ..stub(recordUrlOf(otherModId), body: gbMultiRecordFixture(otherModId));

    final removeOther = find.byTooltip('Remove $otherModName from tracking');
    const flattenNote = 'No patch here has a list of its files, so updating the mod under them takes their files out of '
        'the folder. The copy saved before the update keeps them.';
    final anyRemove = find.descendant(of: find.byType(ResolvePatchRow), matching: find.byIcon(Icons.close_rounded));
    final stepTwoList = find.byType(FileChoicePanel);
    Finder inStep(Finder finder) => find.descendant(of: find.byType(CompanionResolveDialog), matching: finder);

    testWidgets('a patch Zenith installed is listed on top, and only its History tab takes it out', (tester) async {
      // **Forgetting the record while the files stay is worse than doing nothing.**
      // The record is what makes the next base update set the patch aside instead of writing over it,
      // so a patch whose files the app knows has no ×;
      // the History tab's Take out removes the files and the record together.
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: withPatchInside()),
        transport: namedPatch(),
      );
      await tester.pumpAndSettle();

      expect(find.text('Patches in this folder'), findsOneWidget);
      // Named, because this dialog is already talking to GameBanana and an id is not something a person can act on.
      expect(find.text(otherModName), findsOneWidget);
      // The board's ordered rows carry their place in the order rather than a Patch badge.
      expect(find.descendant(of: find.byType(ResolvePatchRow), matching: find.byType(ZenithBadge)), findsNothing);
      expect(tester.widget<NumberBox>(find.descendant(of: find.byType(ResolvePatchRow), matching: find.byType(NumberBox))).number, 1);
      expect(removeOther, findsNothing);
      expect(find.text("Zenith installed this patch and knows its files. Take it out from the mod's History tab."),
          findsOneWidget);
      // The name is the link to the patch's page.
      final link = find.widgetWithText(ZenithLink, otherModName);
      expect(link, findsOneWidget);
      expect(find.ancestor(of: link, matching: find.byTooltip("Open this mod's page")), findsOneWidget);
      // Its files are listed, so an update sets it aside and puts it back: no flatten note.
      expect(find.text(flattenNote), findsNothing);
      // And *not* the naming card, which asks a question this folder never posed.
      expect(find.byType(ResolveOpenCard), findsNothing);
      expect(find.text('Not from GameBanana, or it\'s my own'), findsOneWidget);
      expect(gateway.writes, 0);
    });

    testWidgets('a patch with no file list is taken off the record on Save, and nothing else moves', (tester) async {
      // A folder patched before the registry existed, or a patch added here: it is only a record,
      // so its × forgets it, staged until Save. Never the removal flow, which deletes files.
      final opened = withPatchInside(files: false);
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: opened),
        transport: namedPatch(),
      );
      await tester.pumpAndSettle();
      // Nothing lists its files, so updating the mod under it takes them out of the folder, and step 3 says so.
      expect(find.text(flattenNote), findsOneWidget);

      await tapInView(tester, removeOther);
      expect(find.text(otherModName), findsNothing);
      expect(gateway.writes, 0, reason: 'staged, not written');
      expect(find.text(flattenNote), findsNothing, reason: 'no patch is left for an update to take out');

      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(gateway.writes, 1);
      expect(gateway.written!.downloads.map((d) => (d.modId, d.fileId)), [(531649, 1732269)]);
      expect(gateway.written!.base!.versionConfidence, OriginConfidence.exact, reason: 'the base keeps its tier');
      expect(gateway.written!.base!.files, opened.base!.files);
    });

    testWidgets('Cancel drops what step 3 staged', (tester) async {
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: withPatchInside(files: false)),
        transport: bothPages(),
      );
      await tester.pumpAndSettle();
      await tapInView(tester, removeOther);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(gateway.writes, 0);
      expect(find.byType(ResolveOriginDialog), findsNothing);
    });

    testWidgets('a patch added from GameBanana is written in the one Save, at user confidence and with no files',
        (tester) async {
      final gateway = await pumpDialog(tester, target: mod(origin: tracked(fileId: 1732269)), transport: bothPages());
      await tester.pumpAndSettle();

      await tapInView(tester, find.text('Add a patch from GameBanana'));
      expect(find.text('Add a patch'), findsOneWidget);
      expect(find.text('Which mod is the patch from?'), findsOneWidget);
      expect(inStep(find.text('This is just one mod after all')), findsNothing, reason: 'nothing to undo on top');
      await tester.tap(inStep(find.text(otherModName)));
      await tester.pumpAndSettle();

      // A layer must name its file or say it does not know: a page with neither reads "Which file?" for good.
      final add = find.widgetWithText(FilledButton, 'Add');
      expect(tester.widget<FilledButton>(add).onPressed, isNull);
      await tapInView(tester, inStep(find.textContaining('v3.4')).first);
      await tester.tap(add);
      await tester.pumpAndSettle();

      // Listed in step 3 and nothing written yet.
      expect(find.byType(CompanionResolveDialog), findsNothing);
      expect(find.text(otherModName), findsOneWidget);
      expect(removeOther, findsOneWidget, reason: 'a patch added here has no files, so it can be taken off again');
      expect(gateway.writes, 0);

      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(gateway.writes, 1);
      final written = gateway.written!;
      expect(written.base!.modId, 531649);
      expect(written.base!.modIdConfidence, OriginConfidence.user, reason: 'Save confirmed the page in the same write');
      final patch = written.patches.single;
      expect(patch.modId, otherModId);
      expect(patch.role, DownloadRole.patch);
      expect(patch.fileId, 1462303);
      expect(patch.modIdConfidence, OriginConfidence.user, reason: 'never exact: the app did not download it');
      expect(patch.versionConfidence, OriginConfidence.user);
      expect(patch.files, isEmpty);
      expect(patch.archiveMd5, isNull);
    });

    testWidgets('a page already recorded as a patch is refused, not replaced', (tester) async {
      // A second patch of one page would share the first's key, and neither could then be updated.
      await pumpDialog(tester, target: mod(origin: withPatchInside()), transport: bothPages());
      await tester.pumpAndSettle();

      await tapInView(tester, find.text('Add a patch from GameBanana'));
      final row = inStep(find.text(otherModName));
      expect(inStep(find.text('Already added')), findsOneWidget);
      expect(tester.widget<Opacity>(find.ancestor(of: row, matching: find.byType(Opacity)).first).opacity, .5);
      await tester.tap(row, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(inStep(find.byType(IdentitySearchPanel)), findsOneWidget, reason: 'the press did nothing');

      // A pasted link to it says why.
      await tester.enterText(inStep(find.byType(TextField)), 'https://gamebanana.com/mods/$otherModId');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(inStep(find.text('That mod is already recorded as a patch in this folder.')), findsOneWidget);
    });

    testWidgets("a held file is refused both ways: the base's file in the patch picker, a patch's in the base's",
        (tester) async {
      final transport = FakeHttpTransport()
        ..stub(recordUrl, body: gbMultiRecordFixture(531649))
        ..stub(
          companionSearchUrl,
          body: '{"_aMetadata":{"_nRecordCount":1},"_aRecords":'
              '[{"_idRow":531649,"_sName":"RabbitFX Ellen"}]}',
        );
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: tracked(fileId: 1732269, versionConfidence: OriginConfidence.user)),
        transport: transport,
      );
      await tester.pumpAndSettle();

      // The base's own page is offered as a patch; the file the base records is not.
      await tapInView(tester, find.text('Add a patch from GameBanana'));
      await tester.tap(inStep(find.text('RabbitFX Ellen')));
      await tester.pumpAndSettle();
      final held = inStep(find.text('v77.zip'));
      await tester.ensureVisible(held);
      expect(tester.widget<Opacity>(find.ancestor(of: held, matching: find.byType(Opacity)).first).opacity, .5);
      expect(inStep(find.text('Already in this folder')), findsOneWidget);
      await tester.tap(held, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(inStep(pickedRadio), findsNothing, reason: 'a held file cannot be picked');

      final fixer = inStep(find.text('rabbitfx_fixer_exe_version.zip'));
      await tester.dragUntilVisible(fixer, inStep(fileList).first, const Offset(0, -100));
      await tapInView(tester, fixer);
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();

      // Back in step 2, the file the staged patch names is greyed for the base.
      final staged = find.text('rabbitfx_fixer_exe_version.zip');
      await tester.ensureVisible(fileList.first);
      await tester.pumpAndSettle();
      await tester.dragUntilVisible(staged, fileList.first, const Offset(0, -100));
      expect(tester.widget<Opacity>(find.ancestor(of: staged, matching: find.byType(Opacity)).first).opacity, .5);
      expect(find.text('Already in this folder'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(gateway.written!.downloads.map((d) => (d.modId, d.fileId)), [(531649, 1732269), (531649, 1491924)],
          reason: 'a patch from the base page is a second layer, never a second copy of the base');
    });

    testWidgets('a layer added since the dialog opened refuses the staged patches', (tester) async {
      // A queued patch install can add a layer while the dialog is open;
      // the staged list was made against the old stack.
      final opened = withPatchInside(files: false);
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: opened),
        transport: namedPatch(),
        gateway: _FakeGateway(current: opened.withLayerOnTop(patchFixture(modId: thirdModId, fileId: 7))),
      );
      await tester.pumpAndSettle();
      await tapInView(tester, removeOther);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(gateway.abandoned, isTrue);
      expect(find.textContaining('changed while this dialog was open'), findsOneWidget);
    });

    testWidgets('a file a patch taken off held is free for step 2, and Save writes both at once', (tester) async {
      // The removals run before the file pick: the other order has `pickFile` find the file still held and decline.
      final own = tracked(modIdConfidence: OriginConfidence.user, fileId: 1732269, versionConfidence: OriginConfidence.user);
      final opened = own.copyWith(downloads: [
        own.base!,
        patchFixture(modId: 531649, modIdConfidence: OriginConfidence.user, fileId: 1491924, versionConfidence: OriginConfidence.user),
      ]);
      final gateway = await pumpDialog(tester, target: mod(origin: opened));
      await tester.pumpAndSettle();

      final fixer = find.descendant(of: stepTwoList, matching: find.text('rabbitfx_fixer_exe_version.zip'));
      double fixerOpacity() => tester.widget<Opacity>(find.ancestor(of: fixer, matching: find.byType(Opacity)).first).opacity;
      await tester.dragUntilVisible(fixer, fileList.first, const Offset(0, -100));
      expect(fixerOpacity(), .5, reason: 'the patch holds it');

      await tapInView(tester, anyRemove);
      await tester.dragUntilVisible(fixer, fileList.first, const Offset(0, -100));
      expect(fixerOpacity(), 1);
      await tapInView(tester, fixer);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(gateway.writes, 1);
      expect(gateway.abandoned, isFalse);
      expect(gateway.written!.downloads.map((d) => (d.modId, d.fileId)), [(531649, 1491924)]);
    });

    testWidgets('"I don\'t know which file" writes step 3\'s changes in the same write', (tester) async {
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: withPatchInside(files: false)),
        transport: namedPatch(),
      );
      await tester.pumpAndSettle();
      await tapInView(tester, removeOther);
      await tapInView(tester, dontKnowLink);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(gateway.writes, 1);
      final written = gateway.written!;
      expect(written.downloads.map((d) => d.modId), [531649], reason: 'the patch taken off goes in the same write');
      expect(written.base!.versionConfidence, OriginConfidence.assumedLatest);
      expect(written.base!.baselineRemoteDate, isNotNull);
    });

    testWidgets('a patch added here can be taken back off before Save', (tester) async {
      final gateway = await pumpDialog(tester, target: mod(origin: tracked(fileId: 1732269)), transport: bothPages());
      await tester.pumpAndSettle();
      await tapInView(tester, find.text('Add a patch from GameBanana'));
      await tester.tap(inStep(find.text(otherModName)));
      await tester.pumpAndSettle();
      await tapInView(tester, inStep(find.textContaining('v3.4')).first);
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();
      expect(find.byType(ResolvePatchRow), findsOneWidget);

      await tapInView(tester, removeOther);
      expect(find.byType(ResolvePatchRow), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(gateway.written!.patches, isEmpty);
    });

    testWidgets('"I don\'t know which file" for an added patch records the page\'s own date', (tester) async {
      final gateway = await pumpDialog(tester, target: mod(origin: tracked(fileId: 1732269)), transport: bothPages());
      await tester.pumpAndSettle();
      await tapInView(tester, find.text('Add a patch from GameBanana'));
      await tester.tap(inStep(find.text(otherModName)));
      await tester.pumpAndSettle();
      await tapInView(tester, inStep(find.text("I don't know which file")));
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      final page = GbMod.fromJson((jsonDecode(gbMultiRecordFixture(otherModId)) as List).single as Map<String, dynamic>)!;
      final patch = gateway.written!.patches.single;
      expect(patch.modId, otherModId);
      expect(patch.fileId, isNull);
      expect(patch.versionConfidence, OriginConfidence.assumedLatest);
      expect(patch.baselineRemoteDate, page.dateAdded);
    });

    testWidgets('a patch with its files listed and no page has no ×, and is taken out from the History tab',
        (tester) async {
      final own = tracked(modIdConfidence: OriginConfidence.exact, fileId: 1732269);
      await pumpDialog(
        tester,
        target: mod(origin: own.copyWith(downloads: [
          own.base!,
          patchFixture(modId: null, files: const [InstalledFile(path: 'Textures/Body.dds')]),
        ])),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ResolvePatchRow), findsOneWidget);
      expect(anyRemove, findsNothing);
      expect(find.textContaining('Take it out from'), findsOneWidget, reason: 'a dragged patch comes out like any other');
      // No page, so the name is plain text rather than a link.
      expect(find.descendant(of: find.byType(ResolvePatchRow), matching: find.byType(ZenithLink)), findsNothing);
      expect(find.text('Patch from a local file'), findsOneWidget);
    });

    testWidgets('a patch whose files only the older list names keeps its record', (tester) async {
      // Its files are in `ingest.patch_files`, from before each layer listed its own.
      // Taking it off would leave that list naming files no layer records.
      final opened = withPatchInside(files: false).copyWith(ingest: const ModIngest(patchFiles: ['Textures/Body.dds']));
      await pumpDialog(tester, target: mod(origin: opened), transport: namedPatch());
      await tester.pumpAndSettle();

      expect(removeOther, findsNothing);
      // Worded as the History tab words the same patch.
      expect(find.textContaining("Which files are its wasn't recorded"), findsOneWidget);
      expect(find.text(flattenNote), findsNothing, reason: 'the older list sets its files aside on an update');
    });

    testWidgets('the older list is never given to a patch added by hand', (tester) async {
      // A record with an older `patch_files` and no patch layer of its own, and a patch the user named in step 3:
      // that layer wrote no files, so it is only a record and keeps its ×.
      final own = tracked(modIdConfidence: OriginConfidence.exact, fileId: 1732269);
      final opened = own.copyWith(
        downloads: [own.base!, patchFixture(modId: otherModId, modIdConfidence: OriginConfidence.user, fileId: 1462303)],
        ingest: const ModIngest(patchFiles: ['Textures/Body.dds']),
      );
      await pumpDialog(tester, target: mod(origin: opened), transport: namedPatch());
      await tester.pumpAndSettle();

      expect(removeOther, findsOneWidget);
      expect(find.textContaining("Which files are its wasn't recorded"), findsNothing);
    });

    testWidgets("the folder's own patch has no × under a named base", (tester) async {
      // Taking it off would leave the base alone on record; "This is just one mod after all" undoes the naming.
      await pumpDialog(
        tester,
        target: mod(
          origin: patchShapedWithBase(const [ModDownload(modId: otherModId, modIdConfidence: OriginConfidence.user)]),
        ),
        transport: bothPages(),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ResolvePatchRow), findsOneWidget);
      expect(anyRemove, findsNothing);
      expect(find.text('This is just one mod after all'), findsOneWidget);
    });

    testWidgets('naming the base writes the file picked in step 2 on the folder\'s own layer, in the same write',
        (tester) async {
      final gateway = await pumpDialog(tester, target: mod(origin: patchShaped()), transport: bothPages());
      await tester.pumpAndSettle();

      final other = find.descendant(of: stepTwoList, matching: find.text('rabbitfx_fixer_exe_version.zip'));
      await tester.dragUntilVisible(other, fileList.first, const Offset(0, -100));
      await tapInView(tester, other);
      expect(tester.widget<ResolveOpenCard>(find.byType(ResolveOpenCard)).onTap, isNotNull, reason: 'nothing waits');

      await tapInView(tester, find.text('Name the mod it patches'));
      await tester.tap(find.text(otherModName).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      expect(gateway.writes, 1);
      expect(gateway.written!.downloads.map((d) => (d.modId, d.fileId)), [(otherModId, null), (531649, 1491924)]);
    });

    testWidgets('naming the base waits for step 2 on a layer with nothing on record, then keeps both answers',
        (tester) async {
      const empty = ModOrigin(provenance: OriginProvenance.importedFolder, ingest: ModIngest(patchShaped: true));
      final gateway = await pumpDialog(tester, target: mod(origin: empty), transport: bothPages());
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'https://gamebanana.com/mods/531649');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      // A page alone is not enough, as for Start tracking.
      ResolveOpenCard card() => tester.widget<ResolveOpenCard>(find.byType(ResolveOpenCard));
      const reason = "Pick a file, or say you don't know which, first.";
      expect(card().onTap, isNull);
      expect(find.text(reason), findsOneWidget);
      await tapInView(tester, dontKnowLink);
      expect(card().onTap, isNotNull);
      expect(find.text(reason), findsNothing);
      await tapInView(tester, find.text('Pick a file instead'));
      expect(card().onTap, isNull, reason: 'step 2 is unanswered again');

      final file = find.descendant(of: stepTwoList, matching: find.text('rabbitfx_fixer_exe_version.zip'));
      await tester.dragUntilVisible(file, fileList.first, const Offset(0, -100));
      await tapInView(tester, file);
      expect(card().onTap, isNotNull);
      await tapInView(tester, find.text('Name the mod it patches'));
      await tester.tap(find.text(otherModName).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      expect(gateway.writes, 1);
      final written = gateway.written!;
      expect(written.downloads.map((d) => (d.modId, d.fileId)), [(otherModId, null), (531649, 1491924)]);
      expect(written.patches.single.modIdConfidence, OriginConfidence.user);
    });

    testWidgets('naming the base does not fill from the page, whatever the download card says', (tester) async {
      final transport = bothPages()..stub(profileUrl, body: loadGbFixture('mod_profile_531649'));
      final gateway = await pumpDialog(tester, target: mod(origin: patchShaped()), transport: transport);
      await tester.pumpAndSettle();
      expect(tester.widget<ResolveOpenCard>(find.byType(ResolveOpenCard)).onTap, isNotNull);
      await tapInView(tester, infoBox);
      expect(infoTicked(tester), isTrue);

      await tapInView(tester, find.text('Name the mod it patches'));
      await tester.tap(find.text(otherModName).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      expect(gateway.writes, 1);
      expect(gateway.written!.base!.modId, otherModId);
      expect(gateway.filled, isEmpty);
      expect(transport.requests, isNot(contains(profileUrl)));
    });

    testWidgets("with the page unreachable, step 3's rows still show and a × still saves", (tester) async {
      final opened = withPatchInside(files: false);
      final transport = FakeHttpTransport()
        ..enqueueError(recordUrl, const _TransportFailure())
        ..stub(recordUrlOf(otherModId), body: gbMultiRecordFixture(otherModId));
      final gateway = _HeldGateway(current: opened);
      await pumpDialog(tester, target: mod(origin: opened), transport: transport, gateway: gateway);
      await tester.pumpAndSettle();

      expect(find.text("Couldn't reach GameBanana. Check your connection and try again."), findsOneWidget);
      expect(find.text('Patches in this folder'), findsOneWidget);
      expect(find.text(otherModName), findsOneWidget);
      final save = find.widgetWithText(FilledButton, 'Save');
      expect(tester.widget<FilledButton>(save).onPressed, isNull, reason: 'nothing to save yet');
      // No page, no file to pick: the footer says nothing rather than asking for a file.
      expect(find.text("Pick a file, or say you don't know which."), findsNothing);

      await tapInView(tester, removeOther);
      await tester.tap(save);
      await tester.pump();
      // While the save runs, Try again is dead too.
      final retry = find.ancestor(of: find.text('Try again'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
      expect(tester.widget<ButtonStyleButton>(retry).onPressed, isNull);

      gateway.release.complete();
      await tester.pumpAndSettle();
      expect(gateway.writes, 1);
      expect(gateway.written!.downloads.map((d) => (d.modId, d.fileId)), [(531649, 1732269)]);
      expect(gateway.written!.base, opened.base, reason: 'with no page loaded, only step 3 is written');
    });

    testWidgets('a picked file row is drawn as the board draws a picked file', (tester) async {
      await pumpDialog(tester, target: mod(origin: tracked()));
      await tapInView(tester, find.text('v77.zip'));

      final row = find.ancestor(of: find.text('v77.zip'), matching: find.byType(Material)).first;
      final material = tester.widget<Material>(row);
      final palette = ZenithPalette.of(tester.element(row));
      expect(material.color, pickedRowFill(palette));
      expect((material.shape! as RoundedRectangleBorder).side.color, pickedFileBorder(palette));
      expect(tester.getSize(pickedRadio), const Size(18, 18));
      // Step 2's number box takes the accent once a file is picked, keeping its digit where step 1's shows a tick.
      expectStepTwoAnswered(tester);
    });

    testWidgets('a patch-shaped folder offers to name what it patches',
        (tester) async {
      await pumpDialog(
        tester,
        target: mod(origin: patchShaped()),
        transport: bothPages(),
      );
      await tester.pumpAndSettle();

      expect(find.text('Name the mod it patches'), findsOneWidget);
      // Step 3 lists the folder's one layer, the patch, with no ×: it is the folder's only layer.
      expect(find.text('Patches in this folder'), findsOneWidget);
      final row = find.byType(ResolvePatchRow);
      expect(row, findsOneWidget);
      expect(find.descendant(of: row, matching: find.byIcon(Icons.close_rounded)), findsNothing);
      expect(find.descendant(of: row, matching: find.byIcon(Icons.drag_indicator_rounded)), findsNothing,
          reason: 'the only layer has nothing to be ordered against');
      // A patch with no base named is not tracked as a mod yet, as the library card says.
      expect(find.widgetWithText(ZenithBadge, 'Base unknown'), findsOneWidget);
      // Nothing goes on top until the base is named: in the record the bottom layer is the base,
      // so a layer added on top would make the stack read the patch as the base.
      expect(addPatchButton(tester).onPressed, isNull);
      expect(find.text('Name the mod this patches first.'), findsOneWidget);
      // The two escape hatches must still be reachable — the new row sits
      // above them, not in front of them.
      expect(dontKnowLink, findsOneWidget);
      expect(find.text('Not from GameBanana, or it\'s my own'), findsOneWidget);
    });

    testWidgets('naming the other mod writes it as a companion',
        (tester) async {
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: patchShaped()),
        transport: bothPages(),
      );
      await tester.pumpAndSettle();

      await tapInView(tester, find.text('Name the mod it patches'));

      // The search is seeded with the folder name and has already run.
      await tester.tap(find.text(otherModName).first);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      final companion = gateway.written!.base!;
      expect(companion.modId, otherModId);
      expect(companion.role, DownloadRole.base,
          reason: 'it went underneath, so it is the bottom of the stack');
      expect(
        companion.modIdConfidence,
        OriginConfidence.user,
        reason: 'the user told us; nothing here is exact, because we did not '
            'download these bytes',
      );
      // The patch's own record is untouched — it just sits above the base now.
      expect(gateway.written!.downloads, hasLength(2));
      expect(gateway.written!.patches.single.modId, 531649);
      expect(gateway.written!.patches.single.fileId, 1732269);
      expect(gateway.written!.patches.single.role, DownloadRole.patch);
    });

    testWidgets('picking a file for it records that too', (tester) async {
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: patchShaped()),
        transport: bothPages(),
      );
      await tester.pumpAndSettle();

      await tapInView(tester, find.text('Name the mod it patches'));
      await tester.tap(find.text(otherModName).first);
      await tester.pumpAndSettle();

      // v3.4, the newest file the other mod publishes.
      await tester.tap(find.textContaining('v3.4').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      final companion = gateway.written!.base!;
      expect(companion.fileId, 1462303);
      expect(companion.versionConfidence, OriginConfidence.user);
    });

    testWidgets('the file picker claims no reason it does not have',
        (tester) async {
      // The two mods in a mixed folder have unrelated names, unrelated
      // archives and unrelated dates — so every ranking signal the primary
      // picker uses describes the wrong download. Ranking the base mod's files
      // by the *patch's* folder name is the one that could put a chip on a row
      // for a reason that is not true of it.
      await pumpDialog(
        tester,
        target: mod(origin: patchShaped()),
        transport: bothPages(),
      );
      await tester.pumpAndSettle();
      await tapInView(tester, find.text('Name the mod it patches'));
      await tester.tap(find.text(otherModName).first);
      await tester.pumpAndSettle();

      for (final chip in const [
        'matches your folder name',
        'newest file that existed when you installed this',
        'byte-identical to your archive',
      ]) {
        expect(find.text(chip), findsNothing, reason: chip);
      }
      // And it says so, rather than leaving unranked rows to imply it tried.
      expect(find.textContaining('Nothing here records which of these'),
          findsOneWidget);
    });

    testWidgets('"I don\'t know which file" records a baseline for it',
        (tester) async {
      // The answer for a folder whose other half you cannot identify. It has to
      // reach the sidecar as `assumed_latest` **plus a date** — with neither,
      // the check has nothing to compare and the folder goes quiet.
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: patchShaped()),
        transport: bothPages(),
      );
      await tester.pumpAndSettle();
      await tapInView(tester, find.text('Name the mod it patches'));
      await tester.tap(find.text(otherModName).first);
      await tester.pumpAndSettle();

      // `.last`: the dialog underneath still has its own copy of this hatch,
      // mounted behind the barrier. The pushed one is the later of the two.
      await tapInView(tester, find.text('I don\'t know which file').last);
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      final companion = gateway.written!.base!;
      expect(companion.versionConfidence, OriginConfidence.assumedLatest);
      expect(companion.baselineRemoteDate, isNotNull);
      expect(companion.fileId, isNull);
    });

    testWidgets('changing the mod drops the answer given about the last one',
        (tester) async {
      // "I don't know which file" resolves to **that mod's** creation date, so
      // an answer held across a change of identity is recorded against a mod it
      // was never about. It fails silently in the worst direction: a baseline
      // later than the mod it describes hides every file published before it,
      // which is the false clean this whole feature exists to remove.
      final transport = bothPages()
        // Created two months *after* the mod picked second, so a leaked
        // baseline lands in that mod's future rather than being clamped
        // harmlessly back.
        ..stub(recordUrlOf(thirdModId), body: gbMultiRecordFixture(thirdModId));
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: patchShaped()),
        transport: transport,
      );
      await tester.pumpAndSettle();
      await tapInView(tester, find.text('Name the mod it patches'));

      await tester.tap(find.text(thirdModName).first);
      await tester.pumpAndSettle();
      await tapInView(tester, find.text('I don\'t know which file').last);

      // `.last` again: the dialog underneath has its own page link.
      await tapInView(tester, find.text('Search instead').last);
      await tester.tap(find.text(otherModName).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      final companion = gateway.written!.base!;
      expect(companion.modId, otherModId);
      expect(
        companion.baselineRemoteDate,
        isNull,
        reason: 'the date belonged to the mod that was picked and unpicked',
      );
      expect(
        companion.versionConfidence,
        OriginConfidence.unknown,
        reason: 'a new identity has not been answered for yet',
      );
    });

    testWidgets('naming one voids the verdict already on screen',
        (tester) async {
      // The update dialog does not re-check when a verdict is stored, so one
      // computed before the folder gained a second identity would go on being
      // shown as current — the mod's own "you have the latest file", about a
      // folder that is now known to be two things.
      await tester.pumpWidget(const SizedBox());
      final container = testContainer(overrides: [
        gameBananaClientProvider.overrideWithValue(
          GameBananaClient(transport: bothPages(), maxRetries: 0),
        ),
      ]);
      addTearDown(container.dispose);
      container.read(modUpdateChecksProvider.notifier).state = {
        'RabbitFX': const UpdateCheck(outcome: UpdateOutcome.upToDate),
      };

      final target = mod(origin: patchShaped());
      await pumpLocalized(
        tester,
        ResolveOriginDialog(
          mod: target,
          gateway: _FakeGateway(current: target.origin),
        ),
        container: container,
      );
      await tester.pumpAndSettle();
      await tapInView(tester, find.text('Name the mod it patches'));
      await tester.tap(find.text(otherModName).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      expect(
        container.read(modUpdateChecksProvider)['RabbitFX'],
        isNull,
        reason: 'the next open has to ask again rather than repeat an answer '
            'about what the folder used to be',
      );
    });

    testWidgets('a named base is shown and the answer can be undone',
        (tester) async {
      final gateway = await pumpDialog(
        tester,
        target: mod(
          origin: patchShapedWithBase(const [
            ModDownload(
              modId: otherModId,
              modIdConfidence: OriginConfidence.user,
            ),
          ]),
        ),
        transport: bothPages(),
      );
      await tester.pumpAndSettle();

      // Named, so there is no card: steps 1 and 2 are where the base changes.
      expect(find.byType(ResolveOpenCard), findsNothing);
      expect(find.widgetWithText(ResolveFoundCard, otherModName), findsOneWidget);
      // A patch on a named base is an ordinary stack: step 3 lists the patch, and more can go on top.
      expect(find.text('Patches in this folder'), findsOneWidget);
      expect(find.byType(ResolvePatchRow), findsOneWidget);
      expect(addPatchButton(tester).onPressed, isNotNull);
      expect(find.text('Name the mod this patches first.'), findsNothing);

      // "This is just one mod after all" is staged like a ×, and says what Save will do.
      await tapInView(tester, find.text('This is just one mod after all'));
      expect(gateway.writes, 0);
      expect(find.text('Saving takes $otherModName off the record, and this folder is tracked as one mod.'), findsOneWidget);
      await tapInView(tester, find.text('Keep it'));
      expect(find.text('This is just one mod after all'), findsOneWidget);
      await tapInView(tester, find.text('This is just one mod after all'));
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      // The base layer goes and the flag goes with it: what is left is one
      // download that patches nothing, which is an ordinary mod.
      expect(gateway.writes, 1);
      expect(gateway.written!.downloads, hasLength(1));
      expect(gateway.written!.needsBase, isFalse,
          reason: 'a wrong answer has to be undoable, or naming one is a trap');
      expect(gateway.written!.ingest?.patchShaped ?? false, isFalse);
      expect(gateway.written!.downloads.single.role, DownloadRole.base,
          reason: 'the stored role follows the position, so the layer left is the base');
    });

    testWidgets('"This is just one mod after all" locks steps 1 and 2, and no list names the mod\'s own files as a patch',
        (tester) async {
      const own = ModDownload(
        modId: 531649,
        modIdConfidence: OriginConfidence.exact,
        fileId: 1732269,
        versionConfidence: OriginConfidence.exact,
        files: [InstalledFile(path: 'Textures/Body.dds')],
      );
      final named = withPatchShape(
        const ModOrigin(provenance: OriginProvenance.downloaded, source: 'gamebanana', downloads: [own]),
        base: const ModDownload(modId: otherModId, modIdConfidence: OriginConfidence.user),
      )!;
      expect(named.ingest!.patchFiles, ['Textures/Body.dds'], reason: "the folder's own files, as the patch on the base");
      final gateway = await pumpDialog(tester, target: mod(origin: named), transport: bothPages());
      await tester.pumpAndSettle();
      // Step 2 answered with a date, so the footer has an answer to name.
      await tapInView(tester, dontKnowLink);
      expect(find.textContaining('are found with the rest of your library'), findsOneWidget);

      // Steps 1 and 2 answer for the base that comes off, and Save does not write them:
      // they go back to the record and take nothing meanwhile.
      await tapInView(tester, find.text('This is just one mod after all'));
      expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Search instead')).onPressed, isNull);
      expect(find.text('Pick a file instead'), findsNothing, reason: 'the date was chosen here, not on record');
      expect(tester.widget<FileChoicePanel>(stepTwoList).onSelected, isNull);
      expect(tester.widget<ResolveLink>(dontKnowLink).onPressed, isNull);
      expect(find.textContaining('are found with the rest of your library'), findsNothing);
      expect(find.text('Tracked mods are checked for updates with the rest of your library.'), findsOneWidget);
      expect(tester.widget<ResolveCheckCard>(find.byType(ResolveCheckCard)).onChanged, isNull,
          reason: 'the page it would fill from comes off with the base');

      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      final written = gateway.written!;
      expect(written.downloads.single.modId, 531649);
      expect(written.ingest?.patchFiles ?? const <String>[], isEmpty, reason: "the folder's own files are no patch now");
      expect(updateWriteRoute(origin: written, subject: written.keyAt(0)).patchFiles, isEmpty,
          reason: 'the next update writes the mod whole rather than setting its own files aside');
    });

    testWidgets('staging "This is just one mod after all" puts steps 1 and 2 back to the record, and "Keep it" restores nothing',
        (tester) async {
      const recordedFile = 1462303;
      await pumpDialog(
        tester,
        target: mod(
          origin: patchShapedWithBase(const [
            ModDownload(
              modId: otherModId,
              modIdConfidence: OriginConfidence.user,
              fileId: recordedFile,
              versionConfidence: OriginConfidence.user,
            ),
          ]),
        ),
        transport: bothPages()..stub(recordUrlOf(thirdModId), body: gbMultiRecordFixture(thirdModId)),
      );
      await tester.pumpAndSettle();
      int? selected() => tester.widget<FileChoicePanel>(stepTwoList).selectedFileId;
      final rows = find.descendant(of: stepTwoList, matching: find.byType(ChoiceRowFrame));
      expect(selected(), recordedFile);

      // Another file of the same page.
      await tapInView(tester, rows.first);
      if (selected() == recordedFile) await tapInView(tester, rows.at(1));
      expect(selected(), isNot(recordedFile));
      await tapInView(tester, find.text('This is just one mod after all'));
      expect(selected(), recordedFile, reason: 'the file picked here is not written, so it is not shown picked');
      await tapInView(tester, find.text('Keep it'));
      expect(selected(), recordedFile);

      // Another page, with a file of its own.
      await tapInView(tester, find.text('Search instead'));
      await tester.tap(find.text(thirdModName).first);
      await tester.pumpAndSettle();
      await tapInView(tester, rows.first);
      expect(find.widgetWithText(ResolveFoundCard, thirdModName), findsOneWidget);
      await tapInView(tester, find.text('This is just one mod after all'));
      expect(find.widgetWithText(ResolveFoundCard, otherModName), findsOneWidget);
      expect(find.widgetWithText(ResolveFoundCard, thirdModName), findsNothing);
      expect(selected(), recordedFile);

      await tapInView(tester, find.text('Keep it'));
      expect(find.widgetWithText(ResolveFoundCard, otherModName), findsOneWidget,
          reason: 'the page picked before staging is gone, and the user picks again');
      expect(selected(), recordedFile);
    });

    testWidgets('"I don\'t know which file" for a named base records its page\'s date, never the install date',
        (tester) async {
      final created = GbMod.fromJson(
        (jsonDecode(gbMultiRecordFixture(otherModId)) as List).single as Map<String, dynamic>,
      )!.dateAdded!;
      final gateway = await pumpDialog(
        tester,
        target: mod(
          origin: patchShapedWithBase(const [ModDownload(modId: otherModId, modIdConfidence: OriginConfidence.user)])
              .copyWith(installedAt: DateTime.utc(2026, 5, 8, 14)),
        ),
        transport: bothPages(),
      );
      await tester.pumpAndSettle();
      await tapInView(tester, dontKnowLink);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      final base = gateway.written!.base!;
      expect(base.modId, otherModId);
      expect(base.versionConfidence, OriginConfidence.assumedLatest);
      expect(base.baselineRemoteDate, created, reason: "the folder's install date is the patch's");
      expect(base.fileId, isNull);
      expect(gateway.written!.patches.single.fileId, 1732269, reason: 'the patch keeps its own answer');
    });

    testWidgets("naming the base waits while step 1's page failed to load and nothing is on record", (tester) async {
      const unnamed = ModOrigin(provenance: OriginProvenance.importedFolder, ingest: ModIngest(patchShaped: true));
      final transport = FakeHttpTransport()
        ..enqueueError(recordUrl, const _TransportFailure())
        ..stub(recordUrlOf(otherModId), body: gbMultiRecordFixture(otherModId))
        ..stub(companionSearchUrl, body: gbSearchOfMultiRecords(const [otherModId, thirdModId]));
      final gateway = await pumpDialog(tester, target: mod(origin: unnamed), transport: transport);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'https://gamebanana.com/mods/531649');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text("Couldn't reach GameBanana. Check your connection and try again."), findsOneWidget);

      expect(tester.widget<ResolveOpenCard>(find.byType(ResolveOpenCard)).onTap, isNull);
      expect(find.text("Pick a file, or say you don't know which, first."), findsOneWidget);
      await tapInView(tester, find.text('Name the mod it patches'));
      expect(find.byType(CompanionResolveDialog), findsNothing);
      expect(gateway.writes, 0);
    });

    testWidgets('naming the base after "Search instead" waits for step 2 about the page picked since',
        (tester) async {
      final transport = bothPages()..enqueueError(recordUrlOf(thirdModId), const _TransportFailure());
      await pumpDialog(tester, target: mod(origin: patchShaped()), transport: transport);
      await tester.pumpAndSettle();
      // The folder's own layer has a file on record for its page, so the card is live.
      expect(tester.widget<ResolveOpenCard>(find.byType(ResolveOpenCard)).onTap, isNotNull);
      expect(find.text("Pick a file, or say you don't know which, first."), findsNothing);

      await tester.tap(find.text('Search instead'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(thirdModName).first);
      await tester.pumpAndSettle();

      expect(tester.widget<ResolveOpenCard>(find.byType(ResolveOpenCard)).onTap, isNull,
          reason: "the file on record was the old page's");
      expect(find.text("Pick a file, or say you don't know which, first."), findsOneWidget);
    });

    testWidgets('a page that answers after another was picked is ignored', (tester) async {
      final third = GbMod.fromJson(
        (jsonDecode(gbMultiRecordFixture(thirdModId)) as List).single as Map<String, dynamic>,
      )!;
      final transport = _OneHeldTransport(
        bothPages()..stub(recordUrlOf(thirdModId), body: gbMultiRecordFixture(thirdModId)),
        recordUrlOf(otherModId),
      );
      final gateway = await pumpDialog(tester, target: mod(), transport: transport);
      await tester.pumpAndSettle();
      await tester.tap(find.text(otherModName).first);
      // The Found card's spinner runs while the page is held, so nothing settles until it is released.
      await tester.pump();
      await tester.tap(find.text('Search instead'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(thirdModName).first);
      await tester.pumpAndSettle();
      transport.release.complete();
      await tester.pumpAndSettle();

      expect(find.widgetWithText(ResolveFoundCard, thirdModName), findsOneWidget);
      expect(find.textContaining('v3.4'), findsNothing, reason: "the late page's files");
      await tapInView(tester, find.descendant(of: stepTwoList, matching: find.byType(ChoiceRowFrame)).first);
      await tester.tap(find.widgetWithText(FilledButton, 'Start tracking'));
      await tester.pumpAndSettle();
      expect(gateway.written!.base!.modId, thirdModId);
      expect(third.allFiles!.map((f) => f.idRow), contains(gateway.written!.base!.fileId));
    });

    testWidgets('in the patch picker too, a page that answers after another was picked is ignored', (tester) async {
      final transport = _OneHeldTransport(
        bothPages()..stub(recordUrlOf(thirdModId), body: gbMultiRecordFixture(thirdModId)),
        recordUrlOf(otherModId),
      );
      await pumpDialog(tester, target: mod(origin: tracked(fileId: 1732269)), transport: transport);
      await tester.pumpAndSettle();
      await tapInView(tester, find.text('Add a patch from GameBanana'));
      await tester.tap(inStep(find.text(otherModName)));
      await tester.pump();
      await tester.tap(inStep(find.text('Search instead')));
      await tester.pumpAndSettle();
      await tester.tap(inStep(find.text(thirdModName)));
      await tester.pumpAndSettle();
      transport.release.complete();
      await tester.pumpAndSettle();

      expect(inStep(find.widgetWithText(ResolveFoundCard, thirdModName)), findsOneWidget);
      expect(inStep(find.textContaining('v3.4')), findsNothing, reason: "the late page's files");
    });

    testWidgets('the patch picker\'s "I don\'t know which file" is a row of the file group, reached by the arrow keys',
        (tester) async {
      await pumpDialog(tester, target: mod(origin: tracked(fileId: 1732269)), transport: bothPages());
      await tester.pumpAndSettle();
      await tapInView(tester, find.text('Add a patch from GameBanana'));
      await tester.tap(inStep(find.text(otherModName)));
      await tester.pumpAndSettle();

      final dontKnowRow =
          find.ancestor(of: inStep(find.text("I don't know which file")), matching: find.byType(ChoiceRowFrame));
      expect(find.ancestor(of: dontKnowRow, matching: find.byType(ChoiceGroup)), findsOneWidget,
          reason: 'one radio group to a screen reader');

      final lastFile = find.descendant(of: inStep(fileList), matching: find.byType(ChoiceRowFrame)).last;
      await tester.ensureVisible(lastFile);
      await tester.pumpAndSettle();
      Focus.of(tester.element(find.descendant(of: lastFile, matching: find.byType(ChoiceRadio)))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();

      expect(tester.widget<ChoiceRowFrame>(dontKnowRow).selected, isTrue);
    });

    testWidgets('a reopened mod saves a change of page alone', (tester) async {
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: tracked(fileId: 1732269, modIdConfidence: OriginConfidence.user, versionConfidence: OriginConfidence.user)),
        transport: bothPages(),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Search instead'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(otherModName).first);
      await tester.pumpAndSettle();

      final save = find.widgetWithText(FilledButton, 'Save');
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(gateway.written!.base!.modId, otherModId);
      expect(gateway.written!.base!.fileId, isNull, reason: "the file on record was the old page's");
    });

    testWidgets('a layer added to the folder since the dialog opened refuses the answer', (tester) async {
      final opened = patchShaped();
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: opened),
        transport: bothPages(),
        gateway: _FakeGateway(current: opened.withLayerOnTop(patchFixture(modId: thirdModId, fileId: 7))),
      );
      await tester.pumpAndSettle();

      await tapInView(tester, find.text('Name the mod it patches'));
      await tester.tap(find.text(otherModName).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      expect(gateway.writes, 1);
      expect(gateway.abandoned, isTrue, reason: 'naming a base under a different stack would replace a layer');
      expect(find.byType(ResolveOriginDialog), findsOneWidget, reason: 'it stays open to say so');
    });

    testWidgets('cancelling the second step writes nothing', (tester) async {
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: patchShaped()),
        transport: bothPages(),
      );
      await tester.pumpAndSettle();

      await tapInView(tester, find.text('Name the mod it patches'));
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();

      expect(gateway.writes, 0);
    });

    testWidgets("the folder's own page can be its base, and only its own file is refused",
        (tester) async {
      // A patch whose file comes from its base's own page is a patch like any
      // other: the page is offered, and the file the folder already holds is
      // greyed with "Already in this folder" under it.
      final transport = FakeHttpTransport()
        ..stub(recordUrl, body: gbMultiRecordFixture(531649))
        ..stub(
          companionSearchUrl,
          body: '{"_aMetadata":{"_nRecordCount":1},"_aRecords":'
              '[{"_idRow":531649,"_sName":"RabbitFX Ellen"}]}',
        );
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: patchShaped()),
        transport: transport,
      );
      await tester.pumpAndSettle();

      await tapInView(tester, find.text('Name the mod it patches'));
      await tester.tap(find.text('RabbitFX Ellen').first);
      await tester.pumpAndSettle();

      // The held file: greyed, with the reason under it, and not pickable.
      final held = inStep(find.text('v77.zip'));
      await tester.ensureVisible(held);
      expect(tester.widget<Opacity>(find.ancestor(of: held, matching: find.byType(Opacity)).first).opacity, .5);
      expect(inStep(find.text('Already in this folder')), findsOneWidget);
      await tester.tap(held, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(inStep(pickedRadio), findsNothing, reason: 'a held file cannot be picked');
      final add = find.widgetWithText(FilledButton, 'Add');

      // Another file of the same page is an ordinary answer.
      final other = inStep(find.text('rabbitfx_fixer_exe_version.zip'));
      await tester.dragUntilVisible(other, inStep(fileList).first, const Offset(0, -100));
      await tester.ensureVisible(other);
      await tester.tap(other);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(add).onPressed, isNotNull);
      await tester.tap(add);
      await tester.pumpAndSettle();

      expect(gateway.written!.downloads.map((d) => (d.modId, d.fileId)), [(531649, 1491924), (531649, 1732269)],
          reason: 'the base goes underneath the patch of the same page, and both layers stay');
    });

    testWidgets("a base on file can be changed to the patch's own page, in steps 1 and 2",
        (tester) async {
      // A base and a patch of one page are two layers, and a read keeps both.
      // Step 2 ranks the base's files with nothing of the patch's: no folder-name or install-date hint.
      final transport = FakeHttpTransport()
        ..stub(recordUrl, body: gbMultiRecordFixture(531649))
        ..stub(recordUrlOf(otherModId), body: gbMultiRecordFixture(otherModId))
        ..stub(
          companionSearchUrl,
          body: '{"_aMetadata":{"_nRecordCount":1},"_aRecords":'
              '[{"_idRow":531649,"_sName":"RabbitFX Ellen"}]}',
        );
      final gateway = await pumpDialog(
        tester,
        target: mod(
          origin: patchShapedWithBase(const [
            ModDownload(
              modId: otherModId,
              modIdConfidence: OriginConfidence.user,
            ),
          ]).copyWith(installedAt: DateTime.utc(2026, 5, 8, 14)),
        ),
        transport: transport,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Search instead'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('RabbitFX Ellen').first);
      await tester.pumpAndSettle();

      expect(find.descendant(of: stepTwoList, matching: find.text('Already in this folder')), findsOneWidget,
          reason: "the patch's own file");
      expect(find.text('newest file that existed when you installed this'), findsNothing,
          reason: "the install date is the patch's");
      final other = find.descendant(of: stepTwoList, matching: find.text('rabbitfx_fixer_exe_version.zip'));
      await tester.dragUntilVisible(other, fileList.first, const Offset(0, -100));
      await tapInView(tester, other);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(gateway.written!.downloads.map((d) => (d.modId, d.fileId)), [(531649, 1491924), (531649, 1732269)]);
    });

    /// A folder with two patches on its base, by hand unless [files] gives each a list of its files.
    ModOrigin twoPatches({List<InstalledFile> lower = const [], List<InstalledFile> upper = const []}) {
      final own = tracked(modIdConfidence: OriginConfidence.exact, fileId: 1732269, versionConfidence: OriginConfidence.exact);
      return own.copyWith(downloads: [
        own.base!,
        patchFixture(modId: otherModId, modIdConfidence: OriginConfidence.user, fileId: 1462303, files: lower),
        patchFixture(modId: thirdModId, modIdConfidence: OriginConfidence.user, fileId: 7, files: upper),
      ]);
    }

    FakeHttpTransport threePages() => namedPatch()..stub(recordUrlOf(thirdModId), body: gbMultiRecordFixture(thirdModId));
    final grips = find.byIcon(Icons.drag_indicator_rounded);

    testWidgets('dragging a patch by its handle changes the order, written with Save', (tester) async {
      final gateway = await pumpDialog(tester, target: mod(origin: twoPatches()), transport: threePages());
      await tester.pumpAndSettle();
      expect(find.text('They go on the main file in this order, so where two change the same thing, the later one wins. '
          'Drag a patch by its handle to change the order.'), findsOneWidget);
      expect(grips, findsNWidgets(2));
      final save = find.widgetWithText(FilledButton, 'Save');

      await tester.ensureVisible(grips.first);
      await tester.pumpAndSettle();
      await tester.drag(grips.first, const Offset(0, 150));
      await tester.pumpAndSettle();
      expect(gateway.writes, 0, reason: 'staged, as adds and removals are');
      final names = [for (final row in tester.widgetList<ResolvePatchRow>(find.byType(ResolvePatchRow))) row.download.modId];
      expect(names, [thirdModId, otherModId]);

      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(gateway.written!.downloads.map((d) => d.modId), [531649, thirdModId, otherModId]);
      expect(gateway.written!.downloads.map((d) => d.role), [DownloadRole.base, DownloadRole.patch, DownloadRole.patch]);
    });

    testWidgets('↑ and ↓ on a focused handle move its row', (tester) async {
      final gateway = await pumpDialog(tester, target: mod(origin: twoPatches()), transport: threePages());
      await tester.pumpAndSettle();
      Focus.of(tester.element(grips.last)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();

      final names = [for (final row in tester.widgetList<ResolvePatchRow>(find.byType(ResolvePatchRow))) row.download.modId];
      expect(names, [thirdModId, otherModId]);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(gateway.written!.downloads.map((d) => d.modId), [531649, thirdModId, otherModId]);
    });

    /// [origin]'s stores and folder: every recorded path on disk, and each patch's copy of a path a patch above it
    /// shares held, except the `(uid, path)`s in [missing].
    ({Set<(String, String)> held, FolderContents onDisk}) factsOf(ModOrigin origin, {Set<(String, String)> missing = const {}}) {
      final paths = {for (final patch in origin.patches) for (final file in patch.files) file.path};
      final held = <(String, String)>{};
      for (var i = 0; i < origin.patches.length; i++) {
        for (final file in origin.patches[i].files) {
          final covered = origin.patches.skip(i + 1).any((above) => above.files.any((f) => f.path == file.path));
          final key = (origin.patches[i].uid!, file.path.toLowerCase());
          if (covered && !missing.contains(key)) held.add(key);
        }
      }
      return (
        held: held,
        onDisk: FolderContents(
          files: {for (final path in paths) path.toLowerCase()},
          actualPaths: {for (final path in paths) path.toLowerCase(): path},
        ),
      );
    }

    /// Two installed patches that both change Ellen.ini and two textures, the upper one Wet.ini too, each layer named.
    ModOrigin contested({bool oneFile = false}) {
      final shared = [
        const InstalledFile(path: 'Textures/Body.dds'),
        const InstalledFile(path: 'Ellen.ini'),
        if (!oneFile) const InstalledFile(path: 'Textures/Hair.dds'),
      ];
      return twoPatches(lower: shared, upper: [...shared, const InstalledFile(path: 'Wet.ini')]).withLayerUids();
    }

    Future<void> moveLastUp(WidgetTester tester) async {
      Focus.of(tester.element(grips.last)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
    }

    List<int?> rowIds(WidgetTester tester) =>
        [for (final row in tester.widgetList<ResolvePatchRow>(find.byType(ResolvePatchRow))) row.download.modId];

    testWidgets('two patches sharing files may be reordered: the line names the swap, and Save moves files, then records',
        (tester) async {
      final opened = contested();
      final gateway = _FakeGateway(current: opened, facts: factsOf(opened));
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();
      expect(find.textContaining('Saving '), findsNothing, reason: 'no line while the order is as recorded');

      await moveLastUp(tester);
      expect(rowIds(tester), [thirdModId, otherModId], reason: 'the move stands');
      // The first .ini among the paths, though the record lists a texture first.
      expect(find.text("Saving puts $otherModName's version of Ellen.ini and 2 other files in place of $thirdModName's."),
          findsOneWidget);
      expect(gateway.events, isEmpty);

      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(gateway.events, ['files', 'record'], reason: 'one write of the files, which records once they moved');
      final [_, lower, upper] = opened.downloads;
      expect(gateway.orders.single.order, [upper.uid, lower.uid]);
      expect(gateway.orders.single.opened, [for (final download in opened.downloads) download.uid]);
      expect(gateway.written!.patches.map((d) => d.uid), [upper.uid, lower.uid]);
      expect(find.byType(ResolveOriginDialog), findsNothing);
    });

    testWidgets('one shared file is named alone, and moving back takes the line away', (tester) async {
      final opened = contested(oneFile: true);
      await pumpDialog(
        tester,
        target: mod(origin: opened),
        transport: threePages(),
        gateway: _FakeGateway(current: opened, facts: factsOf(opened)),
      );
      await tester.pumpAndSettle();
      await moveLastUp(tester);
      expect(find.text("Saving puts $otherModName's version of Ellen.ini and 1 other file in place of $thirdModName's."),
          findsOneWidget);

      final single = twoPatches(
        lower: const [InstalledFile(path: 'Textures/Body.dds')],
        upper: const [InstalledFile(path: 'Textures/Body.dds'), InstalledFile(path: 'Wet.ini')],
      ).withLayerUids();
      await tester.pumpWidget(const SizedBox());
      await pumpDialog(
        tester,
        target: mod(origin: single),
        transport: threePages(),
        gateway: _FakeGateway(current: single, facts: factsOf(single)),
      );
      await tester.pumpAndSettle();
      await moveLastUp(tester);
      expect(find.text("Saving puts $otherModName's version of Body.dds in place of $thirdModName's."), findsOneWidget);

      Focus.of(tester.element(grips.first)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(rowIds(tester), [otherModId, thirdModId]);
      expect(find.textContaining('Saving '), findsNothing);
    });

    testWidgets('a move changing several pairs counts the files', (tester) async {
      final own = tracked(modIdConfidence: OriginConfidence.exact, fileId: 1732269, versionConfidence: OriginConfidence.exact);
      final opened = own.copyWith(downloads: [
        own.base!,
        patchFixture(modId: otherModId, fileId: 1462303, files: const [InstalledFile(path: 'A.ini')]),
        patchFixture(modId: thirdModId, fileId: 7, files: const [InstalledFile(path: 'B.dds')]),
        patchFixture(fileId: 8, files: const [InstalledFile(path: 'A.ini'), InstalledFile(path: 'B.dds')]),
      ]).withLayerUids();
      await pumpDialog(
        tester,
        target: mod(origin: opened),
        transport: threePages(),
        gateway: _FakeGateway(current: opened, facts: factsOf(opened)),
      );
      await tester.pumpAndSettle();
      Focus.of(tester.element(grips.last)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();

      expect(find.text('Saving changes 2 files to match this order.'), findsOneWidget);
    });

    testWidgets("a move needing a copy that isn't saved snaps back and says which", (tester) async {
      final opened = contested();
      final lower = opened.patches.first.uid!;
      final gateway = _FakeGateway(current: opened, facts: factsOf(opened, missing: {(lower, 'ellen.ini')}));
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();

      await moveLastUp(tester);
      expect(rowIds(tester), [otherModId, thirdModId], reason: 'the move snapped back');
      expect(
        find.text("$otherModName's copy of Ellen.ini isn't saved, so it can't go on top of $thirdModName. "
            'Take $otherModName out and install it again to fix this.'),
        findsOneWidget,
      );
      expect(find.textContaining('Saving puts'), findsNothing);
    });

    testWidgets('a patch copied in by hand moves with its note, no line, and a save of the record alone', (tester) async {
      final opened = twoPatches(lower: const [InstalledFile(path: 'Ellen.ini')]).withLayerUids();
      final gateway = _FakeGateway(current: opened, facts: factsOf(opened));
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();
      expect(find.text('Copied in by hand, so moving it changes no files'), findsOneWidget);

      await moveLastUp(tester);
      expect(rowIds(tester), [thirdModId, otherModId]);
      expect(find.textContaining('Saving '), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(gateway.events, ['record']);
      expect(gateway.written!.patches.map((d) => d.modId), [thirdModId, otherModId]);
    });

    testWidgets('while another write changes the mod, a save that moves files waits and the footer names the write',
        (tester) async {
      final opened = contested();
      final gateway = _FakeGateway(current: opened, facts: factsOf(opened));
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();
      await moveLastUp(tester);
      final save = find.widgetWithText(FilledButton, 'Save');
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);

      final container = ProviderScope.containerOf(tester.element(find.byType(ResolveOriginDialog)));
      final update = Completer<void>();
      unawaited(whileWritingMod(container, 'RabbitFX', kind: ModWriteKind.update, () => update.future));
      await tester.pump();
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      expect(find.text('Zenith is updating this mod. Save works again once that\'s done.'), findsOneWidget);

      update.complete();
      await tester.pump();
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);

      // A write that names nothing is said in general terms.
      final other = Completer<void>();
      unawaited(whileWritingMod(container, 'RabbitFX', () => other.future));
      await tester.pump();
      expect(find.text("Zenith is changing this mod's files. Save works again once that's done."), findsOneWidget);
      other.complete();
      await tester.pump();
      expect(gateway.events, isEmpty);
    });

    testWidgets('while another write runs, a reorder that moves no file still saves', (tester) async {
      final opened = twoPatches(lower: const [InstalledFile(path: 'Ellen.ini')]).withLayerUids();
      final gateway = _FakeGateway(current: opened, facts: factsOf(opened));
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();
      await moveLastUp(tester);
      final container = ProviderScope.containerOf(tester.element(find.byType(ResolveOriginDialog)));
      final update = Completer<void>();
      unawaited(whileWritingMod(container, 'RabbitFX', kind: ModWriteKind.update, () => update.future));
      await tester.pump();

      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(gateway.events, ['record']);
      update.complete();
      await tester.pump();
    });

    testWidgets('Cancel after a staged move writes nothing', (tester) async {
      final opened = contested();
      final gateway = _FakeGateway(current: opened, facts: factsOf(opened));
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();
      await moveLastUp(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(gateway.events, isEmpty);
      expect(find.byType(ResolveOriginDialog), findsNothing);
    });

    testWidgets('a reorder that stopped part-way stays open with a warning that Save tries again', (tester) async {
      final opened = contested();
      final gateway = _FakeGateway(
        current: opened,
        facts: factsOf(opened),
        orderResult: const PatchOrderResult(PatchOrderOutcome.partial, notPutBack: 2, movedFiles: true),
      );
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();
      await moveLastUp(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(find.byType(ResolveOriginDialog), findsOneWidget);
      expect(find.text('Patch order partly changed'), findsOneWidget);
      expect(
          find.text('"RabbitFX" — it stopped part-way and 2 files couldn\'t be put back, so the mod is left off. '
              'Press Save to try again.'),
          findsOneWidget);
      expect(rowIds(tester), [thirdModId, otherModId], reason: 'the staged order stays');
    });

    testWidgets('the Save that warning asks for moves files again, though the path it left is missing from the folder',
        (tester) async {
      final opened = twoPatches(
        lower: const [InstalledFile(path: 'Ellen.ini')],
        upper: const [InstalledFile(path: 'Ellen.ini'), InstalledFile(path: 'Wet.ini')],
      ).withLayerUids();
      final [_, lower, upper] = opened.downloads;
      final gateway = _FakeGateway(
        current: opened,
        facts: factsOf(opened),
        orderResult: const PatchOrderResult(PatchOrderOutcome.partial, notPutBack: 1, movedFiles: true),
      );
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();
      await moveLastUp(tester);
      // What the reorder leaves: Ellen.ini stashed and not raised, both copies held, so the dialog's plan swaps nothing.
      gateway.facts = (
        held: {(lower.uid!, 'ellen.ini'), (upper.uid!, 'ellen.ini')},
        onDisk: const FolderContents(files: {'wet.ini'}, actualPaths: {'wet.ini': 'Wet.ini'}),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.text('Patch order partly changed'), findsOneWidget);
      expect(find.textContaining('Saving puts'), findsNothing);

      gateway.orderResult = null;
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(gateway.events, ['files', 'files', 'record'], reason: 'never the record alone, which would leave the hole');
    });

    /// What a reorder that stopped part-way leaves when a pair was moved whole and its put-back failed: the lower
    /// patch's Ellen.ini on disk, the upper's in its store and nothing in the lower's. Planned against the record, which
    /// still has the upper patch on top, that refuses the move.
    LayerFolder leftPartWay(ModOrigin opened) => (
          held: {(opened.downloads.last.uid!, 'ellen.ini')},
          onDisk: const FolderContents(
            files: {'ellen.ini', 'wet.ini'},
            actualPaths: {'ellen.ini': 'Ellen.ini', 'wet.ini': 'Wet.ini'},
          ),
        );

    ModOrigin sharingEllenIni() => twoPatches(
          lower: const [InstalledFile(path: 'Ellen.ini')],
          upper: const [InstalledFile(path: 'Ellen.ini'), InstalledFile(path: 'Wet.ini')],
        ).withLayerUids();

    testWidgets('after a reorder that stopped part-way, the staged order stays and Save tries again', (tester) async {
      final opened = sharingEllenIni();
      final gateway = _FakeGateway(
        current: opened,
        facts: factsOf(opened),
        orderResult: const PatchOrderResult(PatchOrderOutcome.partial, notPutBack: 1, movedFiles: true),
      );
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();
      await moveLastUp(tester);
      gateway
        ..facts = leftPartWay(opened)
        ..pending = true;
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(find.text('Patch order partly changed'), findsOneWidget);
      expect(rowIds(tester), [thirdModId, otherModId], reason: 'the staged order stays');
      expect(find.textContaining("isn't saved, so it can't go on top"), findsNothing);

      gateway.orderResult = null;
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(gateway.events, ['files', 'files', 'record']);
      expect(gateway.orders.last.order, [opened.downloads.last.uid, opened.downloads[1].uid]);
      expect(find.byType(ResolveOriginDialog), findsNothing);
    });

    testWidgets('opened on a folder a reorder left part-way, it plans nothing and Save puts it right at the write',
        (tester) async {
      final opened = sharingEllenIni();
      final gateway = _FakeGateway(current: opened, facts: leftPartWay(opened))..pending = true;
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();
      await moveLastUp(tester);

      expect(rowIds(tester), [thirdModId, otherModId], reason: 'nothing snaps back');
      expect(find.textContaining("isn't saved, so it can't go on top"), findsNothing);
      expect(find.textContaining('Saving '), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(gateway.events, ['files', 'record']);
    });

    testWidgets('an earlier reorder that still cannot be finished keeps the warning, not "a file couldn\'t be moved"',
        (tester) async {
      final opened = contested();
      final gateway = _FakeGateway(
        current: opened,
        facts: factsOf(opened),
        orderResult: const PatchOrderResult(PatchOrderOutcome.unfinished, movedFiles: true),
      );
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();
      await moveLastUp(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(find.text('Patch order partly changed'), findsOneWidget);
      expect(
          find.text('"RabbitFX" — files from an earlier change to the patch order still couldn\'t be put back, '
              'so the mod is left off. Press Save to try again.'),
          findsOneWidget);
      expect(find.textContaining("a file couldn't be moved"), findsNothing);
    });

    testWidgets('a folder that cannot be read whole is said, and the order stays as it was', (tester) async {
      final opened = contested();
      final gateway = _FakeGateway(
        current: opened,
        facts: factsOf(opened),
        orderResult: const PatchOrderResult(PatchOrderOutcome.unreadable),
      );
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();
      await moveLastUp(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(find.text('"RabbitFX" — its folder couldn\'t be read, so the patches stay in their old order.'), findsOneWidget);
    });

    testWidgets('a move made before the stores are read, which they refuse, snaps back with its reason when they arrive',
        (tester) async {
      final opened = contested(oneFile: true);
      final lower = opened.patches.first.uid!;
      final late = Completer<({Set<(String, String)> held, FolderContents onDisk})?>();
      final gateway = _LateGateway(current: opened, late: late.future);
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();
      await moveLastUp(tester);
      expect(rowIds(tester), [thirdModId, otherModId], reason: 'nothing to check it against yet');

      late.complete(factsOf(opened, missing: {(lower, 'ellen.ini')}));
      await tester.pumpAndSettle();

      expect(rowIds(tester), [otherModId, thirdModId]);
      expect(
        find.text("$otherModName's copy of Ellen.ini isn't saved, so it can't go on top of $thirdModName. "
            'Take $otherModName out and install it again to fix this.'),
        findsOneWidget,
      );
      expect(gateway.events, isEmpty);
    });

    testWidgets('a new order the dialog sees no swap in is planned again at the write, on the folder as it is then',
        (tester) async {
      final opened = twoPatches(
        lower: const [InstalledFile(path: 'Textures/Body.dds')],
        upper: const [InstalledFile(path: 'Wet.ini')],
      ).withLayerUids();
      final [_, lower, upper] = opened.downloads;
      final gateway = _FakeGateway(current: opened, facts: factsOf(opened));
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();
      await moveLastUp(tester);
      expect(find.textContaining('Saving '), findsNothing);

      // The lower patch was updated in place since the dialog opened, now with a Wet.ini of its own and no copy kept.
      gateway.orderResult = PatchOrderResult(
        PatchOrderOutcome.refused,
        refusal: LayerRefusal(uid: lower.uid!, path: 'Wet.ini', over: upper.uid!),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(gateway.events, ['files']);
      expect(find.text("\"RabbitFX\" — $otherModName's copy of Wet.ini isn't saved any more, so the patches stay in their old order."),
          findsOneWidget);
    });

    testWidgets('while another write runs, a new order of patches with files waits even when it swaps nothing',
        (tester) async {
      final opened = twoPatches(
        lower: const [InstalledFile(path: 'Textures/Body.dds')],
        upper: const [InstalledFile(path: 'Wet.ini')],
      ).withLayerUids();
      final gateway = _FakeGateway(current: opened, facts: factsOf(opened));
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();
      await moveLastUp(tester);
      final container = ProviderScope.containerOf(tester.element(find.byType(ResolveOriginDialog)));
      final update = Completer<void>();
      unawaited(whileWritingMod(container, 'RabbitFX', kind: ModWriteKind.update, () => update.future));
      await tester.pump();

      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save')).onPressed, isNull);
      expect(find.text('Zenith is updating this mod. Save works again once that\'s done.'), findsOneWidget);
      update.complete();
      await tester.pump();
      expect(gateway.events, isEmpty);
    });

    testWidgets('a Save pressed as another write starts writes nothing and says what is running', (tester) async {
      final opened = contested();
      final gateway = _FakeGateway(current: opened, facts: factsOf(opened));
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();
      await moveLastUp(tester);
      final container = ProviderScope.containerOf(tester.element(find.byType(ResolveOriginDialog)));
      final takeOut = Completer<void>();
      unawaited(whileWritingMod(container, 'RabbitFX', kind: ModWriteKind.takeOut, () => takeOut.future));
      // No frame between the write's start and the press, so the button is still live.
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();

      expect(gateway.events, isEmpty);
      expect(find.text('Zenith is taking a patch out of this mod. Save works again once that\'s done.'), findsOneWidget);
      takeOut.complete();
      await tester.pump();
    });

    testWidgets('two patches of one page are told apart by their files in the line', (tester) async {
      final own = tracked(modIdConfidence: OriginConfidence.exact, fileId: 1732269, versionConfidence: OriginConfidence.exact);
      final opened = own.copyWith(downloads: [
        own.base!,
        patchFixture(modId: otherModId, fileId: 1462303, versionLabel: 'Dry', files: const [InstalledFile(path: 'Ellen.ini')]),
        patchFixture(modId: otherModId, fileId: 99, versionLabel: 'Wet', files: const [InstalledFile(path: 'Ellen.ini')]),
      ]).withLayerUids();
      await pumpDialog(
        tester,
        target: mod(origin: opened),
        transport: threePages(),
        gateway: _FakeGateway(current: opened, facts: factsOf(opened)),
      );
      await tester.pumpAndSettle();
      await moveLastUp(tester);

      expect(find.textContaining('Saving puts $otherModName · '), findsOneWidget);
      final line = tester.widget<Text>(find.textContaining('Saving puts')).data!;
      expect(line, isNot(contains("in place of $otherModName's")), reason: 'the two names differ');
    });

    testWidgets('a copy gone since the dialog opened refuses the save and names it', (tester) async {
      final opened = contested();
      final lower = opened.patches.first.uid!;
      final gateway = _FakeGateway(
        current: opened,
        facts: factsOf(opened),
        orderResult: PatchOrderResult(
          PatchOrderOutcome.refused,
          refusal: LayerRefusal(uid: lower, path: 'Textures/Hair.dds', over: opened.patches.last.uid!),
        ),
      );
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();
      await moveLastUp(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(find.text('Update tracking not saved'), findsOneWidget);
      expect(find.text("\"RabbitFX\" — $otherModName's copy of Hair.dds isn't saved any more, so the patches stay in their old order."),
          findsOneWidget);
    });

    testWidgets('patches with file lists that share no path may be reordered, through the write that moves files',
        (tester) async {
      final opened = twoPatches(
        lower: const [InstalledFile(path: 'Textures/Body.dds')],
        upper: const [InstalledFile(path: 'Wet.ini')],
      ).withLayerUids();
      final gateway = _FakeGateway(current: opened, facts: factsOf(opened));
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages(), gateway: gateway);
      await tester.pumpAndSettle();
      await moveLastUp(tester);
      expect(find.textContaining('Saving '), findsNothing, reason: 'nothing to swap');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(gateway.events, ['files', 'record'], reason: 'which plans again at the write and records alone');
      expect(gateway.written!.patches.map((d) => d.modId), [thirdModId, otherModId]);
      expect(gateway.written!.patches.first.files.single.path, 'Wet.ini', reason: 'each layer keeps its own files');
    });

    testWidgets('patches with files and no names for their layers decline a new order rather than record it alone',
        (tester) async {
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: twoPatches(
          lower: const [InstalledFile(path: 'Textures/Body.dds')],
          upper: const [InstalledFile(path: 'Textures/Body.dds')],
        )),
        transport: threePages(),
      );
      await tester.pumpAndSettle();
      await moveLastUp(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(gateway.events, isEmpty);
      expect(find.text('Update tracking not saved'), findsOneWidget);
      expect(find.byType(ResolveOriginDialog), findsOneWidget);
    });

    testWidgets("a patch-shaped folder's own patch stays first: it has no handle and nothing goes under it",
        (tester) async {
      final named = patchShapedWithBase(const [ModDownload(modId: otherModId, modIdConfidence: OriginConfidence.user)]);
      final opened = named.withLayerOnTop(patchFixture(modId: thirdModId, modIdConfidence: OriginConfidence.user, fileId: 7));
      await pumpDialog(tester, target: mod(origin: opened), transport: threePages());
      await tester.pumpAndSettle();

      expect(find.byType(ResolvePatchRow), findsNWidgets(2));
      expect(grips, findsOneWidget, reason: 'only the patch added by hand has a handle');
      Focus.of(tester.element(grips)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      final ids = [for (final row in tester.widgetList<ResolvePatchRow>(find.byType(ResolvePatchRow))) row.download.modId];
      expect(ids, [531649, thirdModId]);
    });

    testWidgets('a row held mid-drag is drawn lifted, with the drop line in the accent', (tester) async {
      await pumpDialog(tester, target: mod(origin: twoPatches()), transport: threePages());
      await tester.pumpAndSettle();
      await tester.ensureVisible(grips.first);
      await tester.pumpAndSettle();
      final palette = ZenithPalette.of(tester.element(grips.first));

      final gesture = await tester.startGesture(tester.getCenter(grips.first));
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump();
      await gesture.moveBy(const Offset(0, 40));
      await tester.pump();

      final lifted = find.byWidgetPredicate((w) => w is LayerRow && w.look == LayerRowLook.lifted);
      expect(lifted, findsOneWidget);
      final ground = tester.widget<Container>(find.descendant(of: lifted, matching: find.byType(Container)).first);
      expect((ground.decoration! as BoxDecoration).color, palette.rowLifted);
      expect((ground.decoration! as BoxDecoration).border!.top.color, pickedFileBorder(palette));
      final line = find.byWidgetPredicate((w) => w is Container && w.constraints == const BoxConstraints.tightFor(height: 2));
      expect(line, findsOneWidget);
      expect((tester.widget<Container>(line).decoration! as BoxDecoration).color, palette.accent);
      expect(tester.getSize(line).height, 2);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(lifted, findsNothing);
    });

    testWidgets('mid-drag the list keeps its height, the lifted row sits where it lands, and Add is not covered',
        (tester) async {
      await pumpDialog(tester, target: mod(origin: twoPatches()), transport: threePages());
      await tester.pumpAndSettle();
      await tester.ensureVisible(grips.first);
      await tester.pumpAndSettle();
      final list = find.byType(PatchOrderList);
      final add = find.ancestor(of: find.text('Add a patch from GameBanana'), matching: find.byType(OutlinedButton));
      final listBefore = tester.getRect(list);
      final addBefore = tester.getRect(add);

      // Well past the end of the list, so a row that followed the pointer would sit on the button.
      final gesture = await tester.startGesture(tester.getCenter(grips.first));
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump();
      await gesture.moveBy(const Offset(0, 200));
      await tester.pump();

      expect(tester.getRect(list), listBefore);
      expect(tester.getRect(add), addBefore);
      final lifted = find.byWidgetPredicate((w) => w is LayerRow && w.look == LayerRowLook.lifted);
      final place = find.descendant(
        of: find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0),
        matching: find.byType(LayerRow),
      );
      final slot = tester.getRect(place);
      expect(slot.bottom, closeTo(listBefore.bottom, .5), reason: 'it lands last');
      expect(tester.getCenter(lifted), offsetMoreOrLessEquals(slot.center + const Offset(6, 0), epsilon: .5));
      // Turned −0.6° about its centre, its lowest corner drops by half its width times the sine.
      final lowest = slot.center.dy + slot.height / 2 + slot.width / 2 * math.sin(.6 * math.pi / 180);
      expect(lowest, lessThan(addBefore.top));
      expect(tester.widget<ResolvePatchRow>(find.ancestor(of: lifted, matching: find.byType(ResolvePatchRow))).position, 2,
          reason: 'numbered as it would be after the drop');

      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('a picked file replaces an "I don\'t know" answer on record', (tester) async {
      final gateway = await pumpDialog(
        tester,
        target: mod(origin: tracked(
          modIdConfidence: OriginConfidence.user,
          baselineRemoteDate: DateTime.utc(2026, 6, 29),
          versionConfidence: OriginConfidence.assumedLatest,
        )),
      );
      final save = find.widgetWithText(FilledButton, 'Save');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tapInView(tester, find.text('Pick a file instead'));
      expect(find.text("Pick a file, or say you don't know which."), findsOneWidget);
      await tapInView(tester, find.text('v77.zip'));
      expect(find.text('Tracked mods are checked for updates with the rest of your library.'), findsOneWidget);
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(gateway.written!.base!.fileId, 1732269);
      expect(gateway.written!.base!.versionConfidence, OriginConfidence.user);
    });
  });

  group('how it is drawn', () {
    testWidgets('the footer says nothing while the page loads', (tester) async {
      final transport = _HeldTransport(FakeHttpTransport()..stub(recordUrl, body: gbMultiRecordFixture(531649)));
      await pumpLocalized(
        tester,
        ResolveOriginDialog(mod: mod(origin: tracked()), gateway: _FakeGateway(current: tracked())),
        overrides: [gameBananaClientProvider.overrideWithValue(GameBananaClient(transport: transport, maxRetries: 0))],
        // The Found card's spinner never settles.
        settle: false,
      );
      await tester.pump();
      expect(find.byType(ResolveFoundCard), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text("Pick a file, or say you don't know which."), findsNothing);
      expect(find.textContaining('Tracked mods are checked'), findsNothing);

      transport.release.complete();
      await tester.pumpAndSettle();
      expect(find.byType(FileChoicePanel), findsOneWidget);
    });

    testWidgets('a file on record with nothing changed says tracked mods are checked', (tester) async {
      await pumpDialog(
        tester,
        target: mod(
          origin: tracked(
            modIdConfidence: OriginConfidence.user,
            fileId: 1492636,
            versionLabel: 'Glow demo',
            versionConfidence: OriginConfidence.user,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save')).onPressed, isNull);
      expect(find.text("Pick a file, or say you don't know which."), findsNothing);
      expect(find.text('Tracked mods are checked for updates with the rest of your library.'), findsOneWidget);
      // The file on record answers step 2.
      expectStepTwoAnswered(tester);
    });

    testWidgets('a page with a file still to pick says so', (tester) async {
      await pumpDialog(
        tester,
        target: mod(origin: tracked(modIdConfidence: OriginConfidence.user, installedAt: DateTime.utc(2026, 3, 1))),
      );
      await tester.pumpAndSettle();
      expect(find.text("Pick a file, or say you don't know which."), findsOneWidget);
    });

    testWidgets("the Found line names the page's character from the search result, never the folder's",
        (tester) async {
      // The search result carries the page's category, Ellen's; the folder is filed under Anby.
      // The captured result is pointed at the page whose record the fixtures hold.
      final search = jsonDecode(loadGbFixture('search_ellen')) as Map<String, dynamic>;
      final result = Map<String, dynamic>.from((search['_aRecords'] as List).first as Map)..['_idRow'] = 531649;
      final transport = FakeHttpTransport()
        ..stub(
          Uri.parse('https://gamebanana.com/apiv13/Util/Search/Results'
              '?_sModelName=Mod&_sSearchString=Ellen+Swimsuit&_idGameRow=19567&_nPage=1'),
          body: jsonEncode({...search, '_aRecords': [result]}),
        )
        ..stub(recordUrl, body: gbMultiRecordFixture(531649));
      await pumpDialog(tester, target: mod(name: 'Ellen Swimsuit', characterId: 'anby'), transport: transport);
      await tester.pumpAndSettle();
      await tester.tap(find.text('ellen joe cheongsam').first);
      await tester.pumpAndSettle();

      final line = tester.widget<ResolveFoundCard>(find.byType(ResolveFoundCard)).line!;
      expect(line, contains('Ellen Joe'));
      expect(line, isNot(contains('Anby')));
    });

    testWidgets("the Found line counts and dates the page's current files, and names no character it does not hold",
        (tester) async {
      // The captured record, with an archived file dated after every current one.
      final record = (jsonDecode(gbMultiRecordFixture(531649)) as List).single as Map<String, dynamic>;
      for (final file in record['_aFiles'] as List) {
        if ((file as Map)['_idRow'] == 1696517) file['_tsDateAdded'] = 1790000000;
      }
      await pumpDialog(
        tester,
        target: mod(origin: tracked(), characterId: 'ellen'),
        transport: FakeHttpTransport()..stub(recordUrl, body: jsonEncode([record])),
      );
      await tester.pumpAndSettle();

      final loc = tester.element(find.byType(ResolveFoundCard)).loc;
      final newestCurrent = DateTime.fromMillisecondsSinceEpoch(1781872746 * 1000, isUtc: true);
      final age = relativeAgeLabel(loc, newestCurrent, DateTime.now().toUtc());
      // The record names no category, and the folder's character is not the page's.
      expect(find.text('6 files · newest uploaded $age'), findsOneWidget);
    });

    testWidgets('a file row keeps its badges under the name and its hint on one line at the right', (tester) async {
      await pumpDialog(tester, target: mod(origin: tracked(fileId: 1732269, installedAt: DateTime.utc(2026, 5, 8, 14))));
      await tester.pumpAndSettle();

      // "on record" sits under the filename, as Browse's file rows have their badges.
      final name = tester.getRect(find.text('v77.zip'));
      final onRecord = tester.getRect(find.widgetWithText(ZenithBadge, 'on record'));
      expect(onRecord.top, greaterThan(name.bottom));
      expect(onRecord.left, closeTo(name.left, 1));

      // The hint, a long sentence, stays one 20px line beside the name rather than growing the row.
      final hint = find.byType(DashedHint).first;
      expect(tester.getSize(hint).height, 20);
      final rowFinder = find.ancestor(of: hint, matching: find.byType(ChoiceRowFrame));
      final row = tester.getRect(rowFinder);
      final rowName = tester.getRect(find.descendant(of: rowFinder, matching: find.byType(Text)).first);
      // In the right-hand slot: after the name, and before the 52px size column with its 12px gap and the padding.
      expect(tester.getRect(hint).left, greaterThan(rowName.right));
      expect(tester.getRect(hint).right, closeTo(row.right - 12 - 52 - 12, 1));
      expect(tester.getSize(hint).width, lessThanOrEqualTo(row.width * .4));
    });

    testWidgets("a done step's tick is 12px, and the download card's box is the board's", (tester) async {
      await pumpDialog(tester, target: mod(origin: tracked()));
      await tester.pumpAndSettle();
      final palette = ZenithPalette.of(tester.element(find.byType(ResolveFoundCard)));

      expect(tester.getSize(find.byIcon(Icons.check_rounded).first), const Size(12, 12));
      expect(tester.getSize(infoBox), const Size(18, 18));
      await tapInView(tester, infoBox);
      final box = tester.widget<Container>(find.descendant(of: infoBox, matching: find.byType(Container)));
      expect((box.decoration! as BoxDecoration).color, palette.accent);
    });

    Color? badgeFill(WidgetTester tester, String label) {
      final box = tester.widget<Container>(
        find.descendant(of: find.widgetWithText(ZenithBadge, label), matching: find.byType(Container)).first,
      );
      return (box.decoration! as BoxDecoration).color;
    }

    testWidgets('the header badge is painted Tracked, the accent washed into the card', (tester) async {
      await pumpDialog(tester, target: mod(origin: tracked()));
      await tester.pumpAndSettle();
      final palette = ZenithPalette.of(tester.element(find.byType(ResolveFoundCard)));
      expect(badgeFill(tester, 'Tracked'), Color.lerp(palette.card, palette.accent, .16));
      final label = tester.widget<Text>(find.descendant(of: find.widgetWithText(ZenithBadge, 'Tracked'), matching: find.byType(Text)));
      expect(label.style?.color, palette.text);
    });

    testWidgets('a folder with no page is painted Not tracked', (tester) async {
      await pumpDialog(
        tester,
        target: mod(name: 'Ellen Swimsuit'),
        transport: FakeHttpTransport()..stub(searchUrl, body: loadGbFixture('search_ellen')),
      );
      final palette = ZenithPalette.of(tester.element(find.byType(IdentitySearchPanel)));
      expect(badgeFill(tester, 'Not tracked'), palette.badgeNeutral.background);
      // The intro is for a mod not tracked yet.
      expect(find.textContaining('Tell Zenith where this mod came from'), findsOneWidget);
    });

    testWidgets('the dated card and its calendar tile are drawn as the board draws them', (tester) async {
      await pumpDialog(
        tester,
        target: mod(origin: tracked(baselineRemoteDate: DateTime.utc(2026, 11, 14, 12), versionConfidence: OriginConfidence.assumedLatest)),
      );
      await tester.pumpAndSettle();
      final card = find.byType(ResolveDatedCard);
      final palette = ZenithPalette.of(tester.element(card));

      final frame = tester.widget<Container>(find.descendant(of: card, matching: find.byType(Container)).first);
      final decoration = frame.decoration! as BoxDecoration;
      expect(decoration.color, Color.lerp(palette.field, palette.accent, .05));
      expect(decoration.border!.top.color, Color.lerp(palette.line, palette.accent, .4));
      final tile = find.descendant(of: card, matching: find.byType(ExcludeSemantics)).first;
      expect(tester.getSize(tile).width, 64);
      expect(find.descendant(of: tile, matching: find.text('NOV')), findsOneWidget);
      expect(find.descendant(of: tile, matching: find.text('14')), findsOneWidget);
      expect(find.descendant(of: tile, matching: find.text('2026')), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Pick a file instead'), findsOneWidget);
    });

    testWidgets('"I don\'t know which file" is a link beside step 2\'s title, its icon in the accent', (tester) async {
      await pumpDialog(tester, target: mod(origin: tracked(installedAt: DateTime.utc(2026, 3, 1))));
      await tester.pumpAndSettle();
      final palette = ZenithPalette.of(tester.element(dontKnowLink));

      final title = tester.getRect(find.text('Which file from that page is in this folder?'));
      final link = tester.getRect(dontKnowLink);
      expect(link.center.dy, closeTo(title.center.dy, 2));
      expect(link.right, closeTo(tester.getRect(find.byType(FileChoicePanel)).right, 1), reason: 'at the right');
      expect(tester.widget<Icon>(find.descendant(of: dontKnowLink, matching: find.byType(Icon))).color, palette.accent);
      final label = tester.widget<Text>(find.descendant(of: dontKnowLink, matching: find.byType(Text)));
      expect(label.style?.color, palette.textProse);
      final underline = tester.widget<Container>(find.ancestor(of: find.byWidget(label), matching: find.byType(Container)).first);
      expect((underline.decoration! as BoxDecoration).border!.bottom.color, palette.edge);
    });

    testWidgets('the tiles are the dotted ground of the folder\'s character, at the board\'s sizes', (tester) async {
      final origin = tracked(fileId: 1732269);
      await pumpDialog(
        tester,
        target: mod(
          characterId: 'ellen',
          origin: origin.copyWith(downloads: [
            origin.base!,
            patchFixture(modId: null, files: const [InstalledFile(path: 'a.dds')]),
          ]),
        ),
      );
      await tester.pumpAndSettle();
      final palette = ZenithPalette.of(tester.element(find.byType(ResolveFoundCard)));

      Finder tileIn(Type parent) => find.descendant(of: find.byType(parent), matching: find.byType(CharacterGroundTile));
      expect(tester.getSize(tileIn(ResolveFoundCard)), const Size(72, 48));
      expect(tester.getSize(tileIn(ResolvePatchRow)), const Size(44, 30));
      for (final parent in [ResolveFoundCard, ResolvePatchRow]) {
        final ground = find.descendant(of: tileIn(parent), matching: find.byType(DottedGround));
        expect(tester.widget<DottedGround>(ground).ground, palette.groundFor(ElementTone.ice));
        expect(tester.getSize(ground), tester.getSize(tileIn(parent)));
      }
    });
  });

  group('what the dialog answers its caller', () {
    /// Opens the dialog through [showResolveOriginDialog], the library card's door, and collects its answer.
    Future<List<bool>> pumpDoor(WidgetTester tester, _FakeGateway gateway) async {
      final answers = <bool>[];
      await pumpLocalized(
        tester,
        Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async => answers.add(await showResolveOriginDialog(
              context,
              mod(origin: tracked(archiveMd5: '18b741db96df8c640d7c897681c5e478')),
              gateway: gateway,
            )),
            child: const Text('open'),
          ),
        ),
        overrides: [
          gameBananaClientProvider.overrideWithValue(
            GameBananaClient(
              transport: FakeHttpTransport()
                ..stub(recordUrl, body: gbMultiRecordFixture(531649)),
              maxRetries: 0,
            ),
          ),
        ],
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expectBuilt(ResolveOriginDialog);
      return answers;
    }

    testWidgets('the library card\'s door answers true after a save',
        (tester) async {
      final gateway = _FakeGateway(current: tracked());
      final answers = await pumpDoor(tester, gateway);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(gateway.writes, 1);
      expect(answers, [true]);
    });

    testWidgets('the library card\'s door answers false on cancel',
        (tester) async {
      final gateway = _FakeGateway(current: tracked());
      final answers = await pumpDoor(tester, gateway);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(gateway.writes, 0);
      expect(answers, [false]);
    });
  });
}
