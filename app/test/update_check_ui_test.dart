import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/core/palette.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/gamebanana/gb_exceptions.dart';
import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/models/gamebanana/gb_mod.dart';
import 'package:zenith/models/installed_file.dart';
import 'package:zenith/models/mod_ingest.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/services/origin_write.dart';
import 'package:zenith/screens/all_mods/all_mods_view.dart';
import 'package:zenith/screens/components/library_actions_host.dart';
import 'package:zenith/screens/components/mods_toolbar.dart';
import 'package:zenith/screens/components/update_file_rows.dart' show YouHaveBox;
import 'package:zenith/screens/components/zenith_controls.dart';
import 'package:zenith/screens/dialogs/bulk_resolution_dialog.dart';
import 'package:zenith/screens/dialogs/mod_update_dialog.dart';
import 'package:zenith/screens/updates/updates_page.dart';
import 'package:zenith/services/bulk_update_check.dart';
import 'package:zenith/services/download/download_queue.dart';
import 'package:zenith/services/download/update_job.dart';
import 'package:zenith/services/gamebanana/gamebanana_client.dart';
import 'package:zenith/services/gamebanana/gamebanana_endpoints.dart';
import 'package:zenith/services/update_check.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/all_mods_harness.dart';
import 'support/fake_http_transport.dart';
import 'support/fixtures.dart';
import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/origin_shorthand.dart';
import 'support/recording_queue.dart';
import 'support/test_container.dart';

/// The two surfaces the update check reaches the user through: the All mods
/// button that checks the whole library, and the per-mod dialog.
void main() {
  ModOrigin origin({int? modId = 531649, int? fileId, DateTime? installedAt}) =>
      originFixture(
        source: modId == null ? null : 'gamebanana',
        modId: modId,
        modIdConfidence:
            modId == null ? OriginConfidence.unknown : OriginConfidence.user,
        fileId: fileId,
        versionConfidence:
            fileId == null ? OriginConfidence.unknown : OriginConfidence.user,
        provenance: OriginProvenance.downloaded,
        installedAt: installedAt,
      );

  ModInfo mod(String name, {ModOrigin? origin, String characterId = 'ellen'}) => ModInfo(
        id: name,
        name: name,
        characterId: characterId,
        isActive: false,
        origin: origin,
      );

  // Dated, as every real record is: an undated one is a withheld mod's blank, and the check fetches its profile.
  GbMod record(int modId, {int fileId = 10}) => GbMod(
        idRow: modId,
        dateAdded: DateTime.utc(2026),
        files: [GbFile(idRow: fileId, dateAdded: DateTime.utc(2026))],
      );

  group('the library check', () {
    late ProviderContainer container;

    /// The character view's toolbar above the All mods page, so a test can start a check from the page and read
    /// the grid's filters. [selected] is the character on screen; the first with a mod otherwise. [search] narrows
    /// the All mods table; [toolbarOnly] leaves the page out, and [tableOnly] the toolbar, as the table replaces the
    /// character view in the app. [updatesPage] puts the Updates page where the table would be, for its doors to the
    /// tracking screen.
    Future<void> pumpLibrary(
      WidgetTester tester,
      List<ModInfo> mods, {
      String? selected,
      String search = '',
      ModRecordFetcherStub? fetch,
      List<String>? written,
      bool toolbarOnly = false,
      bool tableOnly = false,
      bool updatesPage = false,
      Size surfaceSize = const Size(1400, 900),
    }) async {
      await tester.pumpWidget(const SizedBox());
      container = testContainer(overrides: [libraryOf(mods)]);
      addTearDown(container.dispose);
      container.read(selectedCharacterIdProvider.notifier).state = selected;
      container.read(allModsSearchProvider.notifier).state = search;

      Future<OriginWriteResult> originWriter(String name, ModOrigin? Function(ModOrigin?) update) async {
        written?.add(name);
        return written != null ? OriginWriteResult.written : OriginWriteResult.writeFailed;
      }

      await loadTableFonts(tester);
      await pumpLocalized(
        tester,
        LibraryActionsHost(
          updateFetcher: fetch == null
              ? (ids) async => throw StateError('no fetch expected')
              : fetch.call,
          // Never the real `ApiService`: it lazily builds a `ConfigService`
          // against the developer's own `<appData>/config.json`.
          originWriter: originWriter,
          child: Column(
            children: [
              if (!tableOnly) const ModsToolbar(),
              if (!toolbarOnly)
                Expanded(
                  child: updatesPage
                      ? UpdatesPage(onOpenPage: (_) {}, onShowUpdate: (_) {}, originWriter: originWriter)
                      : allModsViewForTest(originWriter: originWriter),
                ),
            ],
          ),
        ),
        container: container,
        surfaceSize: surfaceSize,
      );
      if (!tableOnly) expectBuilt(ModsToolbar);
      if (!toolbarOnly) expectBuilt(updatesPage ? UpdatesPage : AllModsView);
    }

    Finder checkAll() => find.widgetWithText(OutlinedButton, 'Check all for updates');

    /// Presses the All mods page's "Check all for updates".
    Future<void> runCheck(WidgetTester tester) async {
      await tester.tap(checkAll());
      await tester.pumpAndSettle();
    }

    /// Presses the Updates page's door to the tracking screen: Sort out tracking… when a mod isn't tracked, and Pick
    /// the files one by one when every mod it can't check asks which file.
    Future<void> sortOut(WidgetTester tester) async {
      final sortOutTracking = find.text('Sort out tracking…');
      await tester.tap(sortOutTracking.evaluate().isNotEmpty ? sortOutTracking : find.text('Pick the files one by one'));
      await tester.pumpAndSettle();
    }

    /// A chip of the character view's toolbar.
    Finder chip(String label) =>
        find.descendant(of: find.byType(ModsToolbar), matching: find.widgetWithText(ZenithChip, label));

    testWidgets('nothing tracked means the check is offered but disabled',
        (tester) async {
      // Disabled rather than hidden, so the button stays where the user
      // looks for it instead of looking like the feature isn't there.
      await pumpLibrary(tester, [mod('bare')]);
      expect(checkAll(), findsOneWidget);
      expect(tester.widget<OutlinedButton>(checkAll()).onPressed, isNull);

      // Pressing it does nothing at all — the fetcher this page was given
      // throws if it is ever called.
      await tester.tap(checkAll());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('the Updates chip is a filter and nothing else',
        (tester) async {
      // Pressing it never runs the check: a filter with a hidden second job
      // makes re-checking take extra clicks and leaves the results screen
      // nowhere to be re-opened from.
      var runs = 0;
      final fetch = ModRecordFetcherStub((ids) async {
        runs++;
        return [record(1, fileId: 10)];
      });
      await pumpLibrary(
        tester,
        [
          mod('current', origin: origin(modId: 1, fileId: 10)),
          mod('stale', origin: origin(modId: 1, fileId: 99)),
        ],
        fetch: fetch,
      );

      await runCheck(tester);
      expect(runs, 1);

      await tester.tap(chip('Updates'));
      await tester.pumpAndSettle();
      expect(container.read(modGridFilterProvider), ModGridFilter.updates);
      expect(container.read(visibleModsProvider).map((m) => m.id), ['stale']);
      expect(runs, 1, reason: 'the filter fetches nothing');

      // All is the way back.
      await tester.tap(chip('All'));
      await tester.pumpAndSettle();
      expect(container.read(modGridFilterProvider), ModGridFilter.all);
      expect(container.read(visibleModsProvider), hasLength(2));
    });

    testWidgets('the results screen can be re-opened after it is dismissed',
        (tester) async {
      // A screen that appears only as a side effect of a check is gone once it
      // is cancelled or closed by accident. The records are session state, so
      // reopening it from the Updates page costs no request at all.
      var runs = 0;
      final fetch = ModRecordFetcherStub((ids) async {
        runs++;
        return [
          GbMod(
            idRow: 1,
            name: 'Ellen Swimsuit',
            files: [
              GbFile(idRow: 10, file: 'e.zip', dateAdded: DateTime.utc(2025)),
            ],
          ),
        ];
      });
      await pumpLibrary(
        tester,
        [mod('Ellen', origin: origin(modId: 1, installedAt: DateTime.utc(2026)))],
        fetch: fetch,
        updatesPage: true,
      );

      await runCheck(tester);
      expect(find.byType(BulkResolutionDialog), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(BulkResolutionDialog), findsNothing);

      await sortOut(tester);
      expect(find.byType(BulkResolutionDialog), findsOneWidget);
      expect(runs, 1, reason: 're-opened from the records already in hand');
    });

    testWidgets('both doors report the same library-wide summary',
        (tester) async {
      // Both read the whole library. With the pass's own count on one door and
      // the *view-scoped* toolbar count on the other, the same sentence in the
      // same dialog would mean something different on one character's page.
      final fetch = ModRecordFetcherStub(
        (ids) async => [
          for (final id in ids)
            GbMod(
              idRow: id,
              name: 'Mod $id',
              dateAdded: DateTime.utc(2025),
              files: [
                GbFile(idRow: 10, file: 'e.zip', dateAdded: DateTime.utc(2025)),
              ],
            ),
        ],
      );
      await pumpLibrary(
        tester,
        [
          mod('Ellen skin',
              origin: origin(modId: 1, installedAt: DateTime.utc(2026))),
          mod('Rina skin',
              characterId: 'rina',
              origin: origin(modId: 2, fileId: 99, installedAt: DateTime.utc(2026))),
        ],
        selected: 'ellen',
        search: 'Ellen skin',
        fetch: fetch,
        updatesPage: true,
      );

      // File 99 is gone from mod 2's list, so Rina — on the *other* tab and
      // outside the search — is the only mod with an update.
      await runCheck(tester);
      expect(find.textContaining('1 mod has an update'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await sortOut(tester);
      expect(find.textContaining('1 mod has an update'), findsOneWidget,
          reason: 'the view shows none of its own, the library has one');
    });

    testWidgets('opening it with nothing in hand runs the check first',
        (tester) async {
      // Otherwise the door would be dead on launch, before any check.
      var runs = 0;
      final fetch = ModRecordFetcherStub((ids) async {
        runs++;
        return [
          GbMod(
            idRow: 1,
            name: 'Ellen Swimsuit',
            files: [
              GbFile(idRow: 10, file: 'e.zip', dateAdded: DateTime.utc(2025)),
            ],
          ),
        ];
      });
      await pumpLibrary(
        tester,
        [mod('Ellen', origin: origin(modId: 1, installedAt: DateTime.utc(2026)))],
        fetch: fetch,
        updatesPage: true,
      );

      await sortOut(tester);
      expect(runs, 1);
      expect(find.byType(BulkResolutionDialog), findsOneWidget);
    });

    testWidgets('Sort out tracking lists untracked mods when no page was ever fetched',
        (tester) async {
      // Nothing is tracked, so there is nothing to check and no record to wait for; the untracked rows need none.
      await pumpLibrary(tester, [mod('handmade'), mod('my own thing')], updatesPage: true);

      await sortOut(tester);
      expect(find.byType(BulkResolutionDialog), findsOneWidget);
      expect(find.textContaining("2 mods aren't linked to a GameBanana page"),
          findsOneWidget);
      // Nothing was looked up, so nothing is reported as unreached.
      expect(find.textContaining("couldn't be checked"), findsNothing);
      expect(
        find.descendant(
          of: find.byType(BulkResolutionDialog),
          matching: find.byType(FilledButton),
        ),
        findsNothing,
      );
    });

    testWidgets('a check does not open the screen for untracked mods alone',
        (tester) async {
      // Mods that stay untracked would otherwise raise a modal after every check; Sort out tracking still reaches them.
      final fetch = ModRecordFetcherStub((ids) async => [record(1)]);
      await pumpLibrary(
        tester,
        [
          mod('done', origin: origin(modId: 1, fileId: 10)),
          mod('handmade'),
        ],
        fetch: fetch,
        updatesPage: true,
      );

      await runCheck(tester);
      expect(find.byType(BulkResolutionDialog), findsNothing);
      expect(find.text('No updates found'), findsOneWidget);

      await sortOut(tester);
      expect(find.byType(BulkResolutionDialog), findsOneWidget);
      expect(find.textContaining("1 mod isn't linked to a GameBanana page"),
          findsOneWidget);
    });

    testWidgets('Sort out tracking checks first, then lists the untracked mods',
        (tester) async {
      // Nothing in hand and a tracked mod to look up, so it runs the check; with no question rows that check alone would end in a notification.
      var runs = 0;
      final fetch = ModRecordFetcherStub((ids) async {
        runs++;
        return [record(1)];
      });
      await pumpLibrary(
        tester,
        [
          mod('done', origin: origin(modId: 1, fileId: 10)),
          mod('handmade'),
        ],
        fetch: fetch,
        updatesPage: true,
      );
      await sortOut(tester);

      expect(runs, 1);
      expect(find.byType(BulkResolutionDialog), findsOneWidget);
      expect(find.textContaining("1 mod isn't linked to a GameBanana page"),
          findsOneWidget);
      expect(find.text('No updates found'), findsNothing);
    });

    testWidgets('re-checking is one press, whatever the filters are doing',
        (tester) async {
      // The whole cost of the old overload: "check again" only existed while
      // the filter it hid behind was on.
      var runs = 0;
      final fetch = ModRecordFetcherStub((ids) async {
        runs++;
        return [record(1, fileId: 10)];
      });
      await pumpLibrary(
        tester,
        [mod('stale', origin: origin(modId: 1, fileId: 99))],
        fetch: fetch,
      );

      await runCheck(tester);
      await runCheck(tester);
      expect(runs, 2);
    });

    testWidgets('covers the whole library, not the rows on screen',
        (tester) async {
      // The deliberate departure from where "mark as current" gets its list.
      // That one *rewrites*, so it must not act past the rows shown; this one
      // writes nothing and its badges are drawn on every tab, so scoping it to
      // one character or one search would leave the rest looking clean.
      final asked = <int>[];
      final fetch = ModRecordFetcherStub((ids) async {
        asked.addAll(ids);
        return [for (final id in ids) record(id)];
      });
      await pumpLibrary(
        tester,
        [
          mod('a', origin: origin(modId: 1, fileId: 10)),
          mod('b', characterId: 'rina', origin: origin(modId: 2, fileId: 10)),
        ],
        selected: 'ellen',
        search: 'ellen',
        fetch: fetch,
      );
      // The grid is showing Ellen's one mod, and so is the table.
      expect(container.read(currentCharacterSkinsProvider), hasLength(1));
      expect(find.descendant(of: find.byType(AllModsView), matching: find.text('b')), findsNothing);

      await runCheck(tester);

      expect(asked, [1, 2]);
    });

    testWidgets('reports what it found, and badges the count', (tester) async {
      final fetch = ModRecordFetcherStub(
        // File 99 is not among what mod 1 offers, so it has been superseded.
        (ids) async => [record(1, fileId: 10)],
      );
      await pumpLibrary(
        tester,
        [
          mod('current', origin: origin(modId: 1, fileId: 10)),
          mod('stale', origin: origin(modId: 1, fileId: 99)),
        ],
        fetch: fetch,
      );
      // No number before a check: "0 updates" and "not checked yet" are different claims.
      expect(tester.widget<ZenithChip>(chip('Updates')).count, isNull);

      await runCheck(tester);

      expect(tester.widget<ZenithChip>(chip('Updates')).count, 1);
      expect(find.text('1 mod has an update'), findsOneWidget);
      expect(
        container.read(modUpdateChecksProvider)['stale']?.outcome,
        UpdateOutcome.updateAvailable,
      );
    });

    testWidgets('a fully sorted-out library gets a notification, not a modal',
        (tester) async {
      // The results screen appears only when it has something to ask — the
      // same rule the button itself follows. With nothing to resolve, a modal
      // would stand between the user and the badges they pressed for.
      final fetch = ModRecordFetcherStub((ids) async => [record(1)]);
      await pumpLibrary(
        tester,
        [mod('done', origin: origin(modId: 1, fileId: 10))],
        fetch: fetch,
      );
      await runCheck(tester);

      expect(find.byType(BulkResolutionDialog), findsNothing);
      expect(find.text('No updates found'), findsOneWidget);
    });

    testWidgets('an unresolved mod opens the results screen instead',
        (tester) async {
      // The same press, the same request: the check's own response is what the
      // resolution questions are asked against, so the screen costs nothing
      // extra.
      final fetch = ModRecordFetcherStub(
        (ids) async => [
          GbMod(
            idRow: 1,
            name: 'Ellen Swimsuit',
            dateAdded: DateTime.utc(2025),
            files: [
              GbFile(
                idRow: 10,
                file: 'ellen.zip',
                dateAdded: DateTime.utc(2025),
              ),
            ],
          ),
        ],
      );
      final written = <String>[];
      await pumpLibrary(
        tester,
        [mod('Ellen', origin: origin(modId: 1, installedAt: DateTime.utc(2026)))],
        fetch: fetch,
        written: written,
      );
      await runCheck(tester);

      expect(find.byType(BulkResolutionDialog), findsOneWidget);
      // And the summary is stated *here* rather than raised behind it — two
      // reports of one press is how a user ends up reading neither.
      expect(find.text('No updates found'), findsNothing);
      expect(written, ['Ellen'], reason: "the check saves the page's title on the sidecar first");

      written.clear();
      await tester.tap(find.widgetWithText(FilledButton, 'Save 1 mod'));
      await tester.pumpAndSettle();
      expect(written, ['Ellen']);
    });

    testWidgets('a page found gone is counted as one that could not be checked',
        (tester) async {
      // The check counts a gone page as answered, and the screen lists no row
      // for it, so without this line the mod would appear nowhere on it.
      final fetch = ModRecordFetcherStub(
        (ids) async => [
          GbMod(
            idRow: 1,
            name: 'Ellen Swimsuit',
            // Dated, as every real record is: an undated one is a withheld blank.
            dateAdded: DateTime.utc(2025),
            files: [
              GbFile(
                idRow: 10,
                file: 'ellen.zip',
                dateAdded: DateTime.utc(2025),
              ),
            ],
          ),
          const GbMod(idRow: 2, name: 'Gone', isTrashed: true),
        ],
      );
      await pumpLibrary(
        tester,
        [
          mod('Ellen', origin: origin(modId: 1, installedAt: DateTime.utc(2026))),
          mod('Vanished', origin: origin(modId: 2, fileId: 20)),
        ],
        fetch: fetch,
      );
      await runCheck(tester);

      expect(find.byType(BulkResolutionDialog), findsOneWidget);
      expect(find.descendant(of: find.byType(BulkResolutionDialog), matching: find.text('Vanished')), findsNothing);
      expect(find.textContaining("1 mod couldn't be checked"), findsOneWidget);
    });

    testWidgets('switches itself off when the last update is dealt with',
        (tester) async {
      // Ignoring the last flagged mod would otherwise leave the grid filtered
      // to nothing, with a control the user has to work out they need to press.
      // From the All mods table, with the character view and its toolbar not mounted.
      final target = mod('a', origin: origin(modId: 1, fileId: 99));
      await pumpLibrary(tester, [target], tableOnly: true);
      container.read(modUpdateChecksProvider.notifier).state = {
        'a': const UpdateCheck(outcome: UpdateOutcome.updateAvailable),
      };
      container.read(modGridFilterProvider.notifier).state = ModGridFilter.updates;
      container.read(characterListFilterProvider.notifier).state = CharacterListFilter.updates;
      await tester.pumpAndSettle();
      expect(container.read(visibleModsProvider), hasLength(1));

      // The dialog's "ignore" lands here: the verdict stays, `hasUpdate` goes.
      container.read(modUpdateChecksProvider.notifier).state = {
        'a': const UpdateCheck(
          outcome: UpdateOutcome.updateAvailable,
          dismissed: true,
        ),
      };
      await tester.pumpAndSettle();

      expect(container.read(modGridFilterProvider), ModGridFilter.all);
      expect(container.read(characterListFilterProvider), CharacterListFilter.all);
      expect(container.read(visibleModsProvider), hasLength(1),
          reason: 'the grid is whole again, not empty');
    });

    testWidgets('but not merely because this character tab has none',
        (tester) async {
      // The trap in keying that on the *view* count: the filter would evaporate
      // the moment the user looked at a tab with no updates of its own.
      final flagged = mod('rina', characterId: 'rina', origin: origin(modId: 1, fileId: 99));
      await pumpLibrary(
        tester,
        [
          flagged,
          mod('ellen skin', origin: origin(modId: 2, fileId: 10)),
        ],
        selected: 'rina',
      );
      container.read(modUpdateChecksProvider.notifier).state = {
        'rina': const UpdateCheck(outcome: UpdateOutcome.updateAvailable),
      };
      container.read(modGridFilterProvider.notifier).state = ModGridFilter.updates;
      await tester.pumpAndSettle();

      // Switch to the character with none of its own.
      container.read(selectedCharacterIdProvider.notifier).state = 'ellen';
      await tester.pumpAndSettle();

      expect(container.read(modsWithUpdatesCountProvider), 0);
      expect(container.read(modGridFilterProvider), ModGridFilter.updates,
          reason: 'the library still has one, so the filter stands');
      // And the chip still shows it on, to switch off by hand.
      expect(tester.widget<ZenithChip>(chip('Updates')).selected, isTrue);
    });

    testWidgets('the Updates chip says 0 only once the whole library was checked', (tester) async {
      await pumpLibrary(tester, [mod('one'), mod('two')], toolbarOnly: true);
      int? count() => tester.widget<ZenithChip>(chip('Updates')).count;

      container.read(modUpdateChecksProvider.notifier).state = {
        'one': const UpdateCheck(outcome: UpdateOutcome.upToDate),
      };
      await tester.pumpAndSettle();
      expect(count(), isNull, reason: 'one mod was checked');

      container.read(modUpdateChecksProvider.notifier).state = {
        'one': const UpdateCheck(outcome: UpdateOutcome.updateAvailable),
      };
      await tester.pumpAndSettle();
      expect(count(), 1, reason: 'an update is there, whatever else was checked');

      container.read(modUpdateChecksProvider.notifier).state = {
        'one': const UpdateCheck(outcome: UpdateOutcome.upToDate),
      };
      container.read(libraryCheckedAtProvider.notifier).state = DateTime.now();
      await tester.pumpAndSettle();
      expect(count(), 0);
    });

    testWidgets('the toolbar survives every control at the minimum window',
        (tester) async {
      // Where the last overflow bug came from: none of these labels can
      // ellipsise, so a Row that doesn't fit degrades into a red stripe.
      // 800px less the sidebar and the character list leaves 304.
      //
      // Every chip carries a three-digit count: mods identified by a **banked
      // archive hash** can carry an update while their version is unrecorded,
      // so they count under both Updates and Needs attention.
      await pumpLibrary(
        tester,
        [
          for (var i = 0; i < 120; i++)
            mod(
              'mod $i',
              origin: origin(
                modId: 1,
                installedAt: DateTime.utc(2026, 5, 8),
              ),
            ),
        ],
        toolbarOnly: true,
        surfaceSize: const Size(304, 600),
      );
      container.read(modUpdateChecksProvider.notifier).state = {
        for (var i = 0; i < 120; i++)
          'mod $i': const UpdateCheck(
            outcome: UpdateOutcome.updateAvailable,
            evidence: InstalledFileEvidence.archiveHash,
          ),
      };
      container.read(modGridFilterProvider.notifier).state = ModGridFilter.needsAttention;
      await tester.pumpAndSettle();

      expect(tester.widget<ZenithChip>(chip('Updates')).count, 120);
      expect(tester.widget<ZenithChip>(chip('Needs attention')).count, 120);
      expect(find.byIcon(Icons.swap_vert_rounded), findsOneWidget, reason: 'the sort, last in the row');
      expect(tester.takeException(), isNull);
    });

    testWidgets('says so when some mods could not be reached', (tester) async {
      // "No updates" and "no updates among the mods we could actually reach"
      // are different statements, and reporting the second as the first turns a
      // network failure into false reassurance across a whole library.
      final fetch = ModRecordFetcherStub(
        (ids) async => throw const GbNetworkException('offline'),
      );
      await pumpLibrary(
        tester,
        [mod('a', origin: origin(modId: 1, fileId: 10))],
        fetch: fetch,
      );

      await runCheck(tester);

      expect(find.text('No updates found'), findsNothing);
      expect(find.textContaining("couldn't be checked"), findsOneWidget);
    });
  });

  group('the per-mod dialog', () {
    /// A client wired to a scripted transport, so nothing here can reach the
    /// network — `GameBananaClient`'s only seam.
    (GameBananaClient, FakeHttpTransport) fakeClient() {
      final transport = FakeHttpTransport();
      final endpoints = GameBananaEndpoints(gameId: 19567);
      // `Mod/Multi` for one id, not the mod's profile — what the dialog asks
      // for. The record carries current and archived files in one list, so this
      // is also the shape that would catch a reader keying off `_aFiles` rather
      // than `_bIsArchived`.
      transport.stub(
        endpoints.modsMulti(const [531649], updateCheckProperties),
        body: gbMultiRecordFixture(531649),
      );
      // The release feed is fetched alongside the record. RabbitFX's own is
      // not captured, and an empty one is the honest stand-in: most mods have
      // no grouping to apply, and the verdict must be identical either way.
      transport.stub(
        endpoints.modUpdates(531649),
        body: '{"_aMetadata":{"_nRecordCount":0},"_aRecords":[]}',
      );
      return (
        GameBananaClient(transport: transport, endpoints: endpoints),
        transport,
      );
    }

    Future<List<ModOrigin?>> pumpDialog(
      WidgetTester tester,
      ModInfo target,
    ) async {
      await tester.pumpWidget(const SizedBox());
      final (client, _) = fakeClient();
      final written = <ModOrigin?>[];
      await pumpLocalized(
        tester,
        ModUpdateDialog(
          mod: target,
          gateway: _RecordingGateway(target.origin, written),
        ),
        overrides: [gameBananaClientProvider.overrideWithValue(client)],
      );
      return written;
    }

    testWidgets('checks on open and states the verdict', (tester) async {
      // File 1696178 is RabbitFX v7.4, archived on the real captured page.
      await pumpDialog(
        tester,
        mod('Ellen', origin: origin(fileId: 1696178)),
      );
      await tester.pumpAndSettle();

      expect(find.text('1 newer file on GameBanana'), findsOneWidget);
      // Both sides of the comparison are named, not just the verdict.
      expect(find.textContaining('7.4'), findsWidgets);
      expect(find.textContaining('7.7'), findsWidgets);
    });

    testWidgets("saving the page's title is a write on the mod while it runs", (tester) async {
      await tester.pumpWidget(const SizedBox());
      final (client, _) = fakeClient();
      final target = mod('Ellen', origin: origin(fileId: 1696178));
      final container = testContainer(overrides: [gameBananaClientProvider.overrideWithValue(client)]);
      addTearDown(container.dispose);
      final busyDuringWrites = <bool>[];

      await pumpLocalized(
        tester,
        ModUpdateDialog(
          mod: target,
          gateway: _RecordingGateway(
            target.origin,
            [],
            onWrite: () => busyDuringWrites.add(container.read(modWritesInProgressProvider).contains('Ellen')),
          ),
        ),
        container: container,
      );
      await tester.pumpAndSettle();

      expect(busyDuringWrites, [true], reason: 'a check running on this folder must see the write');
      expect(container.read(modWritesInProgressProvider), isEmpty, reason: 'and it ends with the write');
      expect(container.read(modWritesStartedProvider)['Ellen'], 1);
    });

    testWidgets('the newest file reads as current, with no update action',
        (tester) async {
      await pumpDialog(
        tester,
        mod('Ellen', origin: origin(fileId: 1732269)),
      );
      await tester.pumpAndSettle();

      expect(find.text('This is the latest file'), findsOneWidget);
      expect(find.text('Update'), findsNothing);
      expect(find.text('Ignore'), findsNothing);
    });

    testWidgets('a guessed answer is labelled as one', (tester) async {
      // The locked decision: with a guessed installed version the strongest
      // available claim is "possibly", and the caveat has to be visible.
      final guessed = originFixture(
        source: 'gamebanana',
        modId: 531649,
        modIdConfidence: OriginConfidence.inferred,
        fileId: 1696178,
        versionConfidence: OriginConfidence.inferred,
        provenance: OriginProvenance.importedFolder,
      );
      await pumpDialog(tester, mod('Ellen', origin: guessed));
      await tester.pumpAndSettle();

      expect(find.text('1 newer file on GameBanana'), findsOneWidget);
      expect(find.textContaining('best guess'), findsOneWidget);
    });

    testWidgets('an untracked mod asks nothing and points at the fix',
        (tester) async {
      await pumpDialog(tester, mod('Ellen', origin: null));
      await tester.pumpAndSettle();

      expect(find.text('Not tracked for updates'), findsOneWidget);
      expect(find.textContaining('Update tracking'), findsOneWidget);
      // Nothing to open a mod page for, and nothing to retry — this answer
      // came from the sidecar, so no request was made and none would help.
      expect(find.text('Try again'), findsNothing);
      expect(find.text('Open mod page'), findsNothing);
    });

    testWidgets('the upload date is a fact about the file, not part of its name',
        (tester) async {
      // Appended to the filename with a dash, it would read as part of the
      // name — `v77.zip — 2026-06-19` looks like a file called that. It
      // belongs on the greyed line with the version and the author's label,
      // which are the same kind of thing.
      await pumpDialog(tester, mod('Ellen', origin: origin(fileId: 1696178)));
      await tester.pumpAndSettle();

      expect(find.text('v77.zip'), findsWidgets);
      expect(find.textContaining('v77.zip — '), findsNothing);
      expect(find.textContaining('uploaded '), findsWidgets);
    });

    testWidgets('a known file states no cutoff, because its date is the row',
        (tester) async {
      // "Compared against <date>" was that same file's upload date under a
      // label that overclaimed: the check reads a mod page's file list and
      // never the mod folder, so *compared* invited the reading that something
      // about the files was.
      await pumpDialog(tester, mod('Ellen', origin: origin(fileId: 1696178)));
      await tester.pumpAndSettle();

      expect(find.text('Compared against'), findsNothing);
      expect(find.text('What counts as new'), findsNothing);
    });

    testWidgets('a date-only install says what the date does', (tester) async {
      // The one path where a date really is the whole of the answer: nothing
      // records which file is installed, so the cutoff is load-bearing — and it
      // says what it does rather than what it is, in the words the resolve
      // dialog uses for the same state.
      await pumpDialog(
        tester,
        mod(
          'Ellen',
          origin: originFixture(
            source: 'gamebanana',
            modId: 531649,
            modIdConfidence: OriginConfidence.user,
            versionConfidence: OriginConfidence.assumedLatest,
            provenance: OriginProvenance.downloaded,
            baselineRemoteDate: DateTime.utc(2026, 5, 1),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Marked as current'), findsOneWidget);
      expect(find.text('the newest on 2026-05-01'), findsOneWidget);
    });

    testWidgets('a retry appears only when the check actually failed',
        (tester) async {
      // There is no general "check again": a verdict from the bulk pass is
      // fresh, and a dialog opened without one checks on the way in. Neither
      // leaves anything to press. A failure does — and closing and reopening
      // should not be the only way back.
      await tester.pumpWidget(const SizedBox());
      final transport = FakeHttpTransport();
      final endpoints = GameBananaEndpoints(gameId: 19567);
      // One-shot failure, then a standing success: `enqueue` is consumed by the
      // next matching request while `stub` repeats, so this scripts "offline,
      // then fine" without the second setup having to replace the first.
      transport.enqueue(
        endpoints.modsMulti(const [531649], updateCheckProperties),
        statusCode: 500,
      );
      transport.stub(
        endpoints.modsMulti(const [531649], updateCheckProperties),
        body: gbMultiRecordFixture(531649),
      );
      transport.stub(
        endpoints.modUpdates(531649),
        body: '{"_aMetadata":{"_nRecordCount":0},"_aRecords":[]}',
      );
      final target = mod('Ellen', origin: origin(fileId: 1696178));

      await pumpLocalized(
        tester,
        ModUpdateDialog(
          mod: target,
          gateway: _RecordingGateway(target.origin, <ModOrigin?>[]),
        ),
        overrides: [
          gameBananaClientProvider.overrideWithValue(
            GameBananaClient(transport: transport, endpoints: endpoints),
          ),
        ],
      );
      await tester.pumpAndSettle();

      expect(find.textContaining("Couldn't reach GameBanana"), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);

      // And a successful check leaves no retry behind.
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();

      expect(find.text('1 newer file on GameBanana'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
    });

    testWidgets('ignoring an update writes it and silences the badge',
        (tester) async {
      // The escape hatch: an update the user does not want should stop marking
      // the card without turning tracking off, and without hiding the finding
      // from the dialog they would open to change their mind.
      final target = mod('Ellen', origin: origin(fileId: 1696178));
      final written = await pumpDialog(tester, target);
      await tester.pumpAndSettle();
      expect(find.text('1 newer file on GameBanana'), findsOneWidget);
      expect(written.single?.base?.name, isNotNull, reason: "the check saves the page's title first");

      written.clear();
      await tester.tap(find.text('Ignore'));
      await tester.pumpAndSettle();

      // Written as the date of the thing dismissed, not as "now" — anything
      // published later must still speak up.
      expect(written, hasLength(1));
      expect(written.single?.updatesDismissedUntil, DateTime.utc(2026, 6, 19, 12, 39, 6));
      // The dialog says what was ignored, and in words that do not promise the file is never offered again.
      expect(find.text('Update ignored'), findsOneWidget);
      expect(
        find.text("This file won't show as an update for Ellen again; anything uploaded after it will."),
        findsOneWidget,
      );
      expect(find.text('You can undo this here or from the mod\'s History tab.'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);
      expect(find.byKey(const ValueKey('open_on_gamebanana_531649')), findsOneWidget,
          reason: 'the page stays one press away after an Ignore');

      // Undo opens the files again, with the pick cleared.
      written.clear();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(written.single?.updatesDismissedUntil, isNull);
      expect(find.text('1 newer file on GameBanana'), findsOneWidget);
    });

    testWidgets('…including when the dialog was opened from the card badge',
        (tester) async {
      // Arriving from the badge means a verdict is already on record, so the
      // dialog fetches no mod page at all. A dismissal derived *from* that page
      // would produce nothing: the write succeeds and every surface keeps
      // showing the pre-dismissal state, which reads as a button that does
      // nothing.
      await tester.pumpWidget(const SizedBox());
      final (client, transport) = fakeClient();
      final target = mod('Ellen', origin: origin(fileId: 1696178));
      final written = <ModOrigin?>[];
      final container = testContainer(overrides: [
        gameBananaClientProvider.overrideWithValue(client),
      ]);
      addTearDown(container.dispose);
      container.read(modUpdateChecksProvider.notifier).state = {
        'Ellen': UpdateCheck(
          outcome: UpdateOutcome.updateAvailable,
          candidate: GbFile(idRow: 1732269, dateAdded: DateTime.utc(2026, 6, 19)),
        ),
      };

      await pumpLocalized(
        tester,
        ModUpdateDialog(
          mod: target,
          gateway: _RecordingGateway(target.origin, written),
        ),
        container: container,
      );
      await tester.pumpAndSettle();
      expect(
        transport.requests.map((r) => r.path),
        everyElement(endsWith('/Updates')),
        reason: 'the badge path fetches no mod page, only the update posts for the card',
      );

      await tester.tap(find.text('Ignore'));
      await tester.pumpAndSettle();

      expect(written, hasLength(1));
      expect(find.text('Update ignored'), findsOneWidget);
      // The three surfaces that were stale: this dialog, the card badge and the
      // toolbar count all read the same map.
      expect(container.read(modUpdateChecksProvider)['Ellen']?.dismissed, isTrue);
      expect(container.read(modUpdateChecksProvider)['Ellen']?.hasUpdate, isFalse);

      // And it undoes from the same place.
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(container.read(modUpdateChecksProvider)['Ellen']?.hasUpdate, isTrue);
      expect(written.last?.updatesDismissedUntil, isNull);
    });

    for (final (how, close) in <(String, Future<void> Function(WidgetTester))>[
      ('Escape', (tester) => tester.sendKeyEvent(LogicalKeyboardKey.escape)),
      ('a click outside', (tester) => tester.tapAt(const Offset(8, 8))),
    ]) {
      /// Opens the dialog the way the library does, from the card badge with an update on record, and hands back
      /// what [showModUpdateDialog] answered once it has: null while it hasn't. The app's container is [container].
      late ProviderContainer container;
      Future<bool? Function()> openFromBadge(WidgetTester tester, {Future<void>? hold}) async {
        await tester.pumpWidget(const SizedBox());
        final (client, _) = fakeClient();
        final target = mod('Ellen', origin: origin(fileId: 1696178));
        container = testContainer(overrides: [
          gameBananaClientProvider.overrideWithValue(client),
        ]);
        addTearDown(container.dispose);
        container.read(modUpdateChecksProvider.notifier).state = {
          'Ellen': UpdateCheck(
            outcome: UpdateOutcome.updateAvailable,
            candidate: GbFile(idRow: 1732269, dateAdded: DateTime.utc(2026, 6, 19)),
          ),
        };
        bool? reported;
        await pumpLocalized(
          tester,
          Builder(
            builder: (context) => TextButton(
              onPressed: () async => reported = await showModUpdateDialog(
                context,
                target,
                gateway: _RecordingGateway(target.origin, <ModOrigin?>[], hold: hold),
              ),
              child: const Text('open'),
            ),
          ),
          container: container,
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        return () => reported;
      }

      testWidgets('closing with $how after ignoring reports the write', (tester) async {
        // The caller rescans only on true, and the dismissal lives in the sidecar the library reads.
        final reported = await openFromBadge(tester);
        await tester.tap(find.text('Ignore'));
        await tester.pumpAndSettle();

        await close(tester);
        await tester.pumpAndSettle();

        expect(find.byType(ModUpdateDialog), findsNothing);
        expect(reported(), isTrue);
      });

      testWidgets('closing with $how while ignoring still writes reports it once written', (tester) async {
        final write = Completer<void>();
        final reported = await openFromBadge(tester, hold: write.future);
        await tester.tap(find.text('Ignore'));
        await tester.pump();

        await close(tester);
        await tester.pumpAndSettle();
        expect(find.byType(ModUpdateDialog), findsNothing);
        expect(reported(), isNull, reason: 'the answer waits for the write, so the rescan comes after it');

        write.complete();
        await tester.pumpAndSettle();
        expect(reported(), isTrue);
      });

      testWidgets('closing with $how while ignoring still writes leaves the badge ignored', (tester) async {
        // As it is when the dialog stays open: the card badge, the toolbar count and the Updates page read this map.
        final write = Completer<void>();
        await openFromBadge(tester, hold: write.future);
        await tester.tap(find.text('Ignore'));
        await tester.pump();
        await close(tester);
        await tester.pumpAndSettle();
        expect(container.read(modUpdateChecksProvider)['Ellen']?.hasUpdate, isTrue,
            reason: 'nothing is written yet');

        write.complete();
        await tester.pumpAndSettle();

        final verdict = container.read(modUpdateChecksProvider)['Ellen'];
        expect(verdict?.dismissed, isTrue);
        expect(verdict?.hasUpdate, isFalse);
      });

      testWidgets('closing with $how after nothing reports no write', (tester) async {
        final reported = await openFromBadge(tester);

        await close(tester);
        await tester.pumpAndSettle();

        expect(find.byType(ModUpdateDialog), findsNothing);
        expect(reported(), isFalse);
      });
    }

    testWidgets('several newer files are offered as a choice, not one answer',
        (tester) async {
      // The reported scenario: an SFW install, an NSFW sibling already ignored,
      // and then the author updates both. Naming a single file here hides the
      // decision from the one person who knows which variant they run.
      await tester.pumpWidget(const SizedBox());
      final (client, _) = fakeClient();
      final target = mod('Ellen', origin: origin(fileId: 10));
      final container = testContainer(overrides: [
        gameBananaClientProvider.overrideWithValue(client),
      ]);
      addTearDown(container.dispose);
      container.read(modUpdateChecksProvider.notifier).state = {
        'Ellen': UpdateCheck(
          outcome: UpdateOutcome.updateAvailable,
          candidateMatchesVariant: true,
          candidate: GbFile(
            idRow: 20,
            description: 'SFW Variants Only',
            dateAdded: DateTime.utc(2026, 6, 1),
          ),
          newerFiles: [
            GbFile(
              idRow: 21,
              description: 'NSFW Variants Included',
              dateAdded: DateTime.utc(2026, 6, 1, 0, 2),
            ),
            GbFile(
              idRow: 20,
              description: 'SFW Variants Only',
              dateAdded: DateTime.utc(2026, 6, 1),
            ),
          ],
        ),
      };

      await pumpLocalized(
        tester,
        ModUpdateDialog(
          mod: target,
          gateway: _RecordingGateway(target.origin, <ModOrigin?>[]),
        ),
        container: container,
      );
      await tester.pumpAndSettle();

      // Both variants are on screen…
      expect(find.text('SFW Variants Only'), findsOneWidget);
      expect(find.text('NSFW Variants Included'), findsOneWidget);
      // …exactly one is marked, and the chip says *why* it was marked, which is
      // the difference between a real match and a fallback to the newest file.
      expect(find.text('matches your variant'), findsOneWidget);
      expect(find.text('newest published'), findsNothing);
      // The single-file line is not also drawn — one shape or the other.
      expect(find.text('Published'), findsNothing);
    });

    testWidgets('and says when the mark is only a fallback', (tester) async {
      // Labels drifted, so the pick is merely the newest file and may well be
      // somebody else's variant. Presenting that identically to a real match is
      // the whole failure this chip exists to prevent.
      await tester.pumpWidget(const SizedBox());
      final (client, _) = fakeClient();
      final target = mod('Ellen', origin: origin(fileId: 10));
      final container = testContainer(overrides: [
        gameBananaClientProvider.overrideWithValue(client),
      ]);
      addTearDown(container.dispose);
      container.read(modUpdateChecksProvider.notifier).state = {
        'Ellen': UpdateCheck(
          outcome: UpdateOutcome.possiblyOutdated,
          isGuess: true,
          candidate: GbFile(
            idRow: 21,
            description: 'NSFW',
            dateAdded: DateTime.utc(2026, 6, 1, 0, 2),
          ),
          newerFiles: [
            GbFile(
              idRow: 21,
              description: 'NSFW',
              dateAdded: DateTime.utc(2026, 6, 1, 0, 2),
            ),
            GbFile(
              idRow: 20,
              description: 'SFW',
              dateAdded: DateTime.utc(2026, 6, 1),
            ),
          ],
        ),
      };

      await pumpLocalized(
        tester,
        ModUpdateDialog(
          mod: target,
          gateway: _RecordingGateway(target.origin, <ModOrigin?>[]),
        ),
        container: container,
      );
      await tester.pumpAndSettle();

      expect(find.text('newest published'), findsOneWidget);
      expect(find.text('matches your variant'), findsNothing);
    });

    group('the file list', () {
      GbFile file(int id, String description, {int size = 1048576}) => GbFile(
            idRow: id,
            file: 'f$id.zip',
            description: description,
            filesize: size,
            dateAdded: DateTime.utc(2026, 6, 1, 0, id),
          );

      Future<void> pumpChecked(WidgetTester tester, UpdateCheck check, {DownloadKey? subject, ModInfo? folder}) async {
        await tester.pumpWidget(const SizedBox());
        final (client, _) = fakeClient();
        final target = folder ?? mod('Ellen', origin: origin(fileId: 10));
        final container = testContainer(overrides: [gameBananaClientProvider.overrideWithValue(client)]);
        addTearDown(container.dispose);
        // As a real check carries it: the layer it is about, which is what lets Update write.
        container.read(modUpdateChecksProvider.notifier).state = {
          'Ellen': check.asSubject(subject ?? DownloadKey.base(531649), const []),
        };
        await pumpLocalized(
          tester,
          ModUpdateDialog(mod: target, gateway: _RecordingGateway(target.origin, <ModOrigin?>[])),
          container: container,
        );
        await tester.pumpAndSettle();
      }

      bool updateEnabled(WidgetTester tester) =>
          tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Update')).onPressed != null;

      testWidgets('the app\'s own pick starts selected, so Update is on, and a tap moves the pick and says it is yours',
          (tester) async {
        await pumpChecked(
          tester,
          UpdateCheck(
            outcome: UpdateOutcome.updateAvailable,
            candidateMatchesVariant: true,
            candidate: file(20, 'SFW'),
            newerFiles: [file(21, 'NSFW'), file(20, 'SFW')],
          ),
        );

        expect(updateEnabled(tester), isTrue);
        expect(find.text('2 newer files on GameBanana'), findsOneWidget);
        expect(find.text('matches your variant'), findsOneWidget);

        await tester.tap(find.text('NSFW'));
        await tester.pumpAndSettle();

        expect(find.text('your choice'), findsOneWidget);
        expect(find.text('matches your variant'), findsNothing);
        expect(updateEnabled(tester), isTrue);
      });

      testWidgets("the header opens the mod's GameBanana page, just left of the close button", (tester) async {
        await pumpChecked(
          tester,
          UpdateCheck(outcome: UpdateOutcome.updateAvailable, candidate: file(20, 'SFW'), newerFiles: [file(20, 'SFW')]),
        );

        final button = find.byKey(const ValueKey('open_on_gamebanana_531649'));
        expect(button, findsOneWidget);
        expect(tester.widget<IconButton>(button).tooltip, 'Open on GameBanana');
        expect(tester.widget<IconButton>(button).onPressed, isNotNull);
        final close = find.byTooltip('Close');
        expect(tester.getTopRight(button).dx, lessThanOrEqualTo(tester.getTopLeft(close).dx));
        expect(tester.getCenter(button).dy, closeTo(tester.getCenter(close).dy, 1));
        expect(find.text('Open the mod page to compare screenshots'), findsOneWidget, reason: 'the Browse link stays');
      });

      testWidgets('a file its author deleted from the page is named by what its install kept', (tester) async {
        final kept = origin(fileId: 10).withBase(
          (base) => base
              .copyWith(versionLabel: 'SFW')
              .withFileFacts(fileName: 'ellen_sfw.zip', fileUploadedAt: DateTime.utc(2026, 4, 2)),
        );
        await pumpChecked(
          tester,
          UpdateCheck(outcome: UpdateOutcome.updateAvailable, candidate: file(20, 'SFW'), newerFiles: [file(20, 'SFW')]),
          folder: mod('Ellen', origin: kept),
        );

        expect(find.text('ellen_sfw.zip'), findsOneWidget);
        expect(find.text('uploaded 2026-04-02'), findsOneWidget);
        expect(find.text('No longer on its page'), findsOneWidget);
      });

      testWidgets('with no name kept, a deleted file still says only that it is gone', (tester) async {
        await pumpChecked(
          tester,
          UpdateCheck(outcome: UpdateOutcome.updateAvailable, candidate: file(20, 'SFW'), newerFiles: [file(20, 'SFW')]),
        );

        final youHave = find.descendant(of: find.byType(YouHaveBox), matching: find.byType(Text));
        expect(tester.widgetList<Text>(youHave).map((text) => text.data), ['No longer on its page'],
            reason: 'no name, variant or upload date the layer never kept');
      });

      testWidgets('a verdict that never looked for the file names it by what its install kept, without calling it gone',
          (tester) async {
        final kept = origin(fileId: 10).withBase(
          (base) => base
              .copyWith(versionLabel: 'SFW')
              .withFileFacts(fileName: 'ellen_sfw.zip', fileUploadedAt: DateTime.utc(2026, 4, 2)),
        );
        for (final outcome in [UpdateOutcome.indeterminate, UpdateOutcome.sourceGone, UpdateOutcome.trackingOff]) {
          await pumpChecked(tester, UpdateCheck(outcome: outcome), folder: mod('Ellen', origin: kept));

          expect(find.byKey(const ValueKey('update_apply')), findsNothing, reason: '$outcome is a quiet verdict');
          expect(find.text('ellen_sfw.zip'), findsOneWidget, reason: '$outcome');
          expect(find.text('uploaded 2026-04-02'), findsOneWidget, reason: '$outcome');
          expect(find.text('No longer on its page'), findsNothing, reason: '$outcome found nothing gone');
        }
      });

      testWidgets('a verdict that never looked for the file, with no name or label kept, calls it unknown, not gone',
          (tester) async {
        for (final outcome in [UpdateOutcome.indeterminate, UpdateOutcome.sourceGone, UpdateOutcome.trackingOff]) {
          await pumpChecked(tester, UpdateCheck(outcome: outcome));

          final youHave = find.descendant(of: find.byType(YouHaveBox), matching: find.byType(Text));
          expect(tester.widgetList<Text>(youHave).map((text) => text.data), ['unknown'], reason: '$outcome');
          expect(find.text('No longer on its page'), findsNothing, reason: '$outcome found nothing gone');
        }
      });

      testWidgets('with several files and no candidate nothing is picked and Update waits', (tester) async {
        await pumpChecked(
          tester,
          UpdateCheck(
            outcome: UpdateOutcome.updateAvailable,
            newerFiles: [file(21, 'NSFW'), file(20, 'SFW')],
          ),
        );

        expect(updateEnabled(tester), isFalse);
        expect(find.text('matches your variant'), findsNothing);
        expect(find.text('newest published'), findsNothing);

        await tester.tap(find.text('SFW'));
        await tester.pumpAndSettle();

        expect(updateEnabled(tester), isTrue);
      });

      testWidgets('a mod already ignored when the dialog opens keeps its files, says so, and stops ignoring from the footer',
          (tester) async {
        await pumpChecked(
          tester,
          UpdateCheck(
            outcome: UpdateOutcome.updateAvailable,
            dismissed: true,
            candidate: file(20, 'SFW'),
            newerFiles: [file(21, 'NSFW'), file(20, 'SFW')],
          ),
        );

        expect(find.textContaining("You're ignoring this update"), findsOneWidget);
        expect(find.text('Stop ignoring it'), findsOneWidget);
        expect(find.text('Update ignored'), findsNothing, reason: 'the collapsed state is for an Ignore pressed here');
        expect(updateEnabled(tester), isTrue, reason: 'an ignored update is still installable');
      });

      testWidgets('a verdict with no file to install has no Update button and says why', (tester) async {
        await pumpChecked(tester, const UpdateCheck(outcome: UpdateOutcome.updateAvailable));

        expect(find.text('An update is available'), findsOneWidget);
        expect(find.textContaining('no longer offered'), findsOneWidget);
        expect(find.text('Update'), findsNothing);
      });

      testWidgets('a verdict about a mod the folder does not hold lists its files and has no Update button', (tester) async {
        // The write is refused for a layer the record does not key, so a button here could never be pressed.
        await pumpChecked(
          tester,
          UpdateCheck(
            outcome: UpdateOutcome.updateAvailable,
            candidate: file(20, 'SFW'),
            newerFiles: [file(20, 'SFW')],
          ),
          subject: DownloadKey.base(777),
        );

        expect(find.text('SFW'), findsOneWidget);
        expect(find.byKey(const ValueKey('update_apply')), findsNothing);
        expect(find.text('Later'), findsOneWidget);
      });

      testWidgets('a folder whose record names no page says it is not tracked, whatever the session holds', (tester) async {
        // The dialog never reads a layer's keyed answer for a record with no page, so nothing there can offer Update.
        await pumpChecked(
          tester,
          UpdateCheck(
            outcome: UpdateOutcome.updateAvailable,
            candidate: file(20, 'SFW'),
            newerFiles: [file(20, 'SFW')],
          ),
          folder: mod('Ellen', origin: origin(modId: null)),
        );

        expect(find.text('Not tracked for updates'), findsOneWidget);
        expect(find.byKey(const ValueKey('update_apply')), findsNothing);
        expect(find.text('SFW'), findsNothing);
      });
    });

    testWidgets('an already-checked mod is not re-fetched on open',
        (tester) async {
      // Re-checking what the bulk pass just answered spends a request to redraw
      // the same sentence — and would very likely be served from the client's
      // ten-minute cache anyway, which looks identical to doing nothing.
      await tester.pumpWidget(const SizedBox());
      final (client, transport) = fakeClient();
      await pumpLocalized(
        tester,
        ModUpdateDialog(mod: mod('Ellen', origin: origin(fileId: 1732269))),
        overrides: [
          gameBananaClientProvider.overrideWithValue(client),
          modUpdateChecksProvider.overrideWith(
            (ref) => {'Ellen': const UpdateCheck(outcome: UpdateOutcome.upToDate)},
          ),
        ],
      );
      await tester.pumpAndSettle();

      expect(transport.callCount, 0);
      expect(find.text('This is the latest file'), findsOneWidget);
    });

    /// **The archive's other mods, said before the download.**
    ///
    /// It promises nothing about them — whether each one's folder still matches
    /// the archive needs the archive, and there isn't one yet — so what is
    /// pinned is the count, and that a mod outside a group never pays for the
    /// library scan that produces it.
    group('other mods from the same archive', () {
      ModInfo member(String id, {String? group, int? fileId = 1696178}) => mod(
            id,
            origin: originFixture(
              source: 'gamebanana',
              modId: 531649,
              modIdConfidence: OriginConfidence.user,
              fileId: fileId,
              versionConfidence: OriginConfidence.user,
              provenance: OriginProvenance.downloaded,
              ingest: ModIngest(folders: [id], siblingGroup: group),
            ),
          );

      Future<_RecordingGateway> pumpWithLibrary(
        WidgetTester tester,
        ModInfo target,
        List<ModInfo> library, {
        /// A verdict already in the session cache, which is what makes
        /// `initState` skip its check — the **majority path**, since a launch
        /// check or "check all" fills that cache before the user opens
        /// anything.
        UpdateCheck? stored,
      }) async {
        await tester.pumpWidget(const SizedBox());
        final (client, _) = fakeClient();
        final gateway =
            _RecordingGateway(target.origin, <ModOrigin?>[], mods: library);
        await pumpLocalized(
          tester,
          ModUpdateDialog(mod: target, gateway: gateway),
          overrides: [
            gameBananaClientProvider.overrideWithValue(client),
            if (stored != null)
              modUpdateChecksProvider.overrideWith((ref) => {target.id: stored}),
          ],
        );
        await tester.pumpAndSettle();
        return gateway;
      }

      testWidgets('are counted next to the Update button', (tester) async {
        final target = member('Ellen Red', group: 'g1');
        await pumpWithLibrary(tester, target, [
          target,
          member('Ellen Blue', group: 'g1'),
          member('Ellen Green', group: 'g1'),
        ]);

        expect(
          find.textContaining('2 other mods came from the same archive'),
          findsOneWidget,
        );
      });

      testWidgets('are counted when the verdict was already in the cache',
          (tester) async {
        // **The majority path**, and the one that broke: a launch check or
        // "check all" fills the session cache, so `initState` skips its own
        // check and the lookup runs *synchronously inside it* up to its first
        // await. Reading the provider with `watch` there throws before the
        // lookup starts, and the `unawaited` sends the error to the zone — so
        // the notice silently never appeared and no test saw it, because both
        // other tests reach the lookup through `_check`'s async tail.
        final target = member('Ellen Red', group: 'g1');
        final gateway = await pumpWithLibrary(
          tester,
          target,
          [target, member('Ellen Blue', group: 'g1')],
          stored: UpdateCheck(
            outcome: UpdateOutcome.updateAvailable,
            // The layer the verdict is about, without which no write is offered
            // and so no notice sits beside one.
            subject: const DownloadKey.base(531649),
            candidate: GbFile(idRow: 1732269, dateAdded: DateTime.utc(2026, 6)),
            newerFiles: [
              GbFile(idRow: 1732269, dateAdded: DateTime.utc(2026, 6)),
            ],
          ),
        );

        expect(tester.takeException(), isNull);
        expect(gateway.libraryReads, 1);
        expect(
          find.textContaining('1 other mod came from the same archive'),
          findsOneWidget,
        );
      });

      testWidgets('a mod with no group costs no library scan', (tester) async {
        // The scan is a folder walk over the whole library, and no group is the
        // case for every mod that predates the origin block — so the field
        // being absent has to be the end of it, not the start of a lookup.
        final target = member('Ellen Red');
        final gateway = await pumpWithLibrary(tester, target, [
          target,
          member('Ellen Blue'),
        ]);

        expect(gateway.libraryReads, 0);
        expect(find.textContaining('came from the same archive'), findsNothing);
      });

      testWidgets('a mod in a group scans once', (tester) async {
        final target = member('Ellen Red', group: 'g1');
        final gateway = await pumpWithLibrary(tester, target, [
          target,
          member('Ellen Blue', group: 'g1'),
        ]);

        expect(gateway.libraryReads, 1);
      });

      testWidgets('an up-to-date mod in a group costs no scan either',
          (tester) async {
        // File 1732269 is the newest on the captured page, so there is no
        // Update button for the notice to sit beside — and the notice is the
        // only thing the scan feeds.
        final target = member('Ellen Red', group: 'g1', fileId: 1732269);
        final gateway = await pumpWithLibrary(tester, target, [
          target,
          member('Ellen Blue', group: 'g1'),
        ]);

        expect(find.text('This is the latest file'), findsOneWidget);
        expect(gateway.libraryReads, 0);
      });

      testWidgets('a member already on this file is not counted',
          (tester) async {
        // RabbitFX 7.7 is file 1732269 on the captured page, which is what the
        // Update button would install. A sibling already holding it has nothing
        // to gain from the write.
        final target = member('Ellen Red', group: 'g1');
        await pumpWithLibrary(tester, target, [
          target,
          member('Ellen Blue', group: 'g1', fileId: 1732269),
        ]);

        expect(find.textContaining('came from the same archive'), findsNothing);
      });

      testWidgets('a shared mod id is not a group', (tester) async {
        // Two mods from one *page*, which the offline backfill produces by
        // accident and which must never be read as one archive.
        final target = member('Ellen Red');
        await pumpWithLibrary(tester, target, [
          target,
          member('Ellen Blue'),
        ]);

        expect(find.textContaining('came from the same archive'), findsNothing);
      });
    });

    group('a folder holding two mods', () {
      /// The same fake client, plus the **other** mod in the folder — a second
      /// captured page whose newest file is not the one recorded here.
      (GameBananaClient, FakeHttpTransport) mixedClient({
        bool companionReachable = true,
      }) {
        final transport = FakeHttpTransport();
        final endpoints = GameBananaEndpoints(gameId: 19567);
        transport.stub(
          endpoints.modsMulti(const [531649], updateCheckProperties),
          body: gbMultiRecordFixture(531649),
        );
        transport.stub(
          endpoints.modUpdates(531649),
          body: '{"_aMetadata":{"_nRecordCount":0},"_aRecords":[]}',
        );
        if (companionReachable) {
          // A **separate** request per id, which is the property this group
          // depends on: an unreachable companion must not take the primary's
          // check down with it, and one batch of two would.
          transport.stub(
            endpoints.modsMulti(const [528481], updateCheckProperties),
            body: gbMultiRecordFixture(528481),
          );
          transport.stub(
            endpoints.modUpdates(528481),
            body: '{"_aMetadata":{"_nRecordCount":0},"_aRecords":[]}',
          );
        }
        return (
          GameBananaClient(transport: transport, endpoints: endpoints),
          transport,
        );
      }

      /// A folder holding RabbitFX's newest file — up to date on its own — with
      /// the other mod as a second layer.
      ModInfo mixedMod({
        int? otherFileId = 1258541,
        List<InstalledFile> patchFiles = const <InstalledFile>[],
      }) =>
          mod(
            'EllenBikini',
            origin: origin(fileId: 1732269).copyWith(downloads: [
              origin(fileId: 1732269).base!,
              patchFixture(
                modId: 528481,
                modIdConfidence: OriginConfidence.user,
                fileId: otherFileId,
                versionConfidence: otherFileId == null
                    ? OriginConfidence.unknown
                    : OriginConfidence.user,
                files: patchFiles,
              ),
            ]),
          );

      testWidgets('the other mod\'s page is fetched too', (tester) async {
        // Without this the fold sees no record for the companion and the
        // dialog reads "nothing may be concluded" — on the one screen the user
        // opened deliberately to find out.
        await tester.pumpWidget(const SizedBox());
        final (client, transport) = mixedClient();
        final target = mixedMod();
        await pumpLocalized(
          tester,
          ModUpdateDialog(
            mod: target,
            gateway: _RecordingGateway(target.origin, <ModOrigin?>[]),
          ),
          overrides: [gameBananaClientProvider.overrideWithValue(client)],
        );
        await tester.pumpAndSettle();

        expect(
          transport.requests,
          contains(
            GameBananaEndpoints(gameId: 19567)
                .modsMulti(const [528481], updateCheckProperties),
          ),
          reason: 'the other mod in the folder has to be asked about by name — '
              'a call count would pass on any second request at all, and an id '
              'folded into the primary\'s batch would lose the isolation the '
              'unreachable-companion case depends on',
        );
        // A section each, and the patch is on its newest file — so the finding
        // can only have come from the other mod's record, and the two verdicts
        // sit under their own names rather than one standing for the folder.
        expect(find.text('Possibly outdated'), findsOneWidget);
        expect(find.text('This is the latest file'), findsOneWidget);
      });

      testWidgets('both mods current still names the other one',
          (tester) async {
        // **The reported bug.** With nothing out of date the fold gives the
        // primary's verdict, so the line naming the other mod — which only
        // fires when a companion *wins* — stayed silent, and a folder holding
        // two mods read exactly like a folder holding one. The check had
        // looked at both and said so nowhere.
        await tester.pumpWidget(const SizedBox());
        final (client, _) = mixedClient();
        // A patch installed *into* this folder rather than the reverse, which
        // is the shape the patch installer writes and the direction that had
        // no surface anywhere.
        final target = mod(
          'EllenBikini',
          origin: origin(fileId: 1732269).copyWith(
            downloads: [
              origin(fileId: 1732269).base!,
              patchFixture(
                modId: 528481,
                modIdConfidence: OriginConfidence.exact,
                // Megalodon Maid Ellen's newest file, so this half is current
                // too and nothing in the folder is out of date.
                fileId: 1462303,
                versionConfidence: OriginConfidence.exact,
              ),
            ],
          ),
        );
        await pumpLocalized(
          tester,
          ModUpdateDialog(
            mod: target,
            gateway: _RecordingGateway(target.origin, <ModOrigin?>[]),
          ),
          overrides: [gameBananaClientProvider.overrideWithValue(client)],
        );
        await tester.pumpAndSettle();

        // **A full report each, not a verdict and a footnote.** Both are
        // current, so both say so — under their own names, each with its own
        // before-and-after box.
        expect(find.text('This is the latest file'), findsNWidgets(2));
        expect(find.text('Megalodon Maid Ellen'), findsOneWidget);
        // The folder's own download named by its **mod page**, not by the
        // folder — the check fetched it, so the better name is in hand.
        expect(
          find.text('ZZMI RabbitFX - Glow FX + Censor Remover'),
          findsOneWidget,
        );
        expect(find.text('Mod'), findsOneWidget);
        expect(find.text('Patch'), findsOneWidget);
        expect(find.text('YOU HAVE'), findsNWidgets(2));
      });

      testWidgets('a base and a patch from one page: each section is named by its file',
          (tester) async {
        await tester.pumpWidget(const SizedBox());
        final (client, _) = mixedClient(companionReachable: false);
        final target = mod(
          'EllenGlow',
          origin: origin(fileId: 1732269).copyWith(downloads: [
            origin(fileId: 1732269).base!,
            patchFixture(
              modId: 531649,
              modIdConfidence: OriginConfidence.exact,
              fileId: 1492636,
              versionLabel: 'Glow demo',
              versionConfidence: OriginConfidence.exact,
            ),
          ]),
        );
        await pumpLocalized(
          tester,
          ModUpdateDialog(mod: target, gateway: _RecordingGateway(target.origin, <ModOrigin?>[])),
          overrides: [gameBananaClientProvider.overrideWithValue(client)],
        );
        await tester.pumpAndSettle();

        // Both sections carry the page's name, so each names its file, the
        // variant text in grey beneath it.
        expect(find.text('ZZMI RabbitFX - Glow FX + Censor Remover'), findsNWidgets(2));
        expect(find.text('Mod'), findsOneWidget);
        expect(find.text('Patch'), findsOneWidget);
        final variant = find.text('Glow demo').first;
        expect(find.text('anbisworddemonew.zip'), findsWidgets);
        expect(tester.widget<Text>(variant).style?.color, ZenithPalette.of(tester.element(variant)).text3);
      });

      testWidgets('reopening the dialog does not lose the other mod\'s name',
          (tester) async {
        // **The second open fetches nothing**, because `initState` skips the
        // check when a verdict is already on record — and the verdict it finds
        // is the one the *first* open stored. So the records that named the
        // companion are gone with the disposed widget, and the session map only
        // ever holds what a **bulk** pass banked. A per-mod check banks
        // nothing, so a folder that read "Patched by Megalodon Maid Ellen" came
        // back as "Patched by GameBanana mod #528481".
        final container = testContainer(
          overrides: [
            gameBananaClientProvider.overrideWithValue(mixedClient().$1),
          ],
        );
        addTearDown(container.dispose);

        final target = mod(
          'EllenBikini',
          origin: origin(fileId: 1732269).copyWith(
            downloads: [
              origin(fileId: 1732269).base!,
              patchFixture(
                modId: 528481,
                modIdConfidence: OriginConfidence.exact,
                fileId: 1462303,
                versionConfidence: OriginConfidence.exact,
              ),
            ],
          ),
        );

        Future<void> open() async {
          await tester.pumpWidget(const SizedBox());
          await pumpLocalized(
            tester,
            ModUpdateDialog(
              mod: target,
              gateway: _RecordingGateway(target.origin, <ModOrigin?>[]),
            ),
            container: container,
          );
          await tester.pumpAndSettle();
        }

        await open();
        expect(find.text('Megalodon Maid Ellen'), findsOneWidget);
        // The verdict really was stored, or the second open would just re-check
        // and this would pass for the wrong reason.
        expect(
          container.read(modUpdateChecksProvider)[target.id],
          isNotNull,
        );

        await open();
        expect(find.text('Megalodon Maid Ellen'), findsOneWidget);
        expect(find.textContaining('#528481'), findsNothing);
      });

      testWidgets('a companion page that will not load is not reported clean',
          (tester) async {
        // The primary answered and the other half did not. "Up to date" would
        // be a claim about half a folder.
        await tester.pumpWidget(const SizedBox());
        final (client, _) = mixedClient(companionReachable: false);
        final target = mixedMod();
        await pumpLocalized(
          tester,
          ModUpdateDialog(
            mod: target,
            gateway: _RecordingGateway(target.origin, <ModOrigin?>[]),
          ),
          overrides: [gameBananaClientProvider.overrideWithValue(client)],
        );
        await tester.pumpAndSettle();

        // **The unreachable half admits it.** The primary answered and says so
        // in its own section, which is honest; what must not happen is the
        // other section quietly reading as clean on the strength of a request
        // that never landed.
        expect(find.text('The mod page listed no files'), findsOneWidget);
        expect(find.text('This is the latest file'), findsOneWidget);
      });

      testWidgets('a patch with no mod page is left out, so the base reads alone', (tester) async {
        await tester.pumpWidget(const SizedBox());
        final (client, _) = mixedClient(companionReachable: false);
        final target = mod(
          'EllenBikini',
          origin: origin(fileId: 1732269).copyWith(downloads: [
            origin(fileId: 1732269).base!,
            patchFixture(modId: null, modIdConfidence: OriginConfidence.unknown),
          ]),
        );
        await pumpLocalized(
          tester,
          ModUpdateDialog(
            mod: target,
            gateway: _RecordingGateway(target.origin, <ModOrigin?>[]),
          ),
          overrides: [gameBananaClientProvider.overrideWithValue(client)],
        );
        await tester.pumpAndSettle();

        expect(find.text('The mod page listed no files'), findsNothing);
        expect(find.text('This is the latest file'), findsOneWidget);
      });

      testWidgets('an update on the other mod can be installed from here',
          (tester) async {
        // **The write is chosen by which half of the folder it is**, so a
        // verdict about the mod a patch applies to is installable: the base is
        // written by layout and the patch placed back over it — see
        // `update_write_route.dart`.
        await tester.pumpWidget(const SizedBox());
        final (client, _) = mixedClient();
        final target = mixedMod();
        await pumpLocalized(
          tester,
          ModUpdateDialog(
            mod: target,
            gateway: _RecordingGateway(target.origin, <ModOrigin?>[]),
          ),
          overrides: [gameBananaClientProvider.overrideWithValue(client)],
        );
        await tester.pumpAndSettle();

        expect(find.text('Possibly outdated'), findsOneWidget);
        expect(find.text('Update'), findsOneWidget);
      });

      testWidgets("a layer with an update shows its page's latest post and the link to compare, on open and on reopening",
          (tester) async {
        final transport = FakeHttpTransport();
        final endpoints = GameBananaEndpoints(gameId: 19567);
        const empty = '{"_aMetadata":{"_nRecordCount":0},"_aRecords":[]}';
        transport.stub(endpoints.modsMulti(const [531649], updateCheckProperties), body: gbMultiRecordFixture(531649));
        transport.stub(endpoints.modUpdates(531649), body: empty);
        transport.stub(endpoints.modsMulti(const [528481], updateCheckProperties), body: gbMultiRecordFixture(528481));
        // Dated 2030, so newer than any file on the page; the second one has no date and is no news.
        transport.stub(
          endpoints.modUpdates(528481),
          body: '{"_aMetadata":{"_nRecordCount":2},"_aRecords":['
              '{"_idRow":901,"_sName":"Patch notes v9","_tsDateAdded":1900000000,"_sText":"<p>Fixed the hem</p>"},'
              '{"_idRow":902,"_sName":"Undated notes","_sText":"<p>Who knows when</p>"}]}',
        );
        final container = testContainer(
          overrides: [
            gameBananaClientProvider.overrideWithValue(
              GameBananaClient(transport: transport, endpoints: endpoints),
            ),
          ],
        );
        addTearDown(container.dispose);
        final target = mixedMod();

        Future<void> open() async {
          await tester.pumpWidget(const SizedBox());
          await pumpLocalized(
            tester,
            ModUpdateDialog(mod: target, gateway: _RecordingGateway(target.origin, <ModOrigin?>[])),
            container: container,
          );
          await tester.pumpAndSettle();
        }

        void expectPost() {
          expect(find.text('Possibly outdated'), findsOneWidget);
          expect(find.text('Patch notes v9'), findsOneWidget);
          expect(find.textContaining('Fixed the hem'), findsOneWidget);
          expect(find.text('Undated notes'), findsNothing);
          expect(find.text('Open the mod page to compare screenshots'), findsOneWidget, reason: 'the layer without an update has none');
        }

        await open();
        expectPost();
        expect(container.read(modUpdateChecksProvider)[target.id], isNotNull, reason: 'the second open must not check');

        await open();
        expectPost();
      });


      testWidgets('an update on this mod is still applied normally',
          (tester) async {
        // The guard must key on *whose* finding it is, not on the folder having
        // a companion at all — otherwise naming the other mod would silently
        // disable updating the mod you actually installed.
        await tester.pumpWidget(const SizedBox());
        final (client, _) = mixedClient();
        // The bottom layer is on an archived file, so the finding is its own;
        // the layer above is on its newest and has nothing to report.
        final target = mod(
          'EllenBikini',
          origin: origin(fileId: 1696178).copyWith(
            downloads: [
              origin(fileId: 1696178).base!,
              patchFixture(
                modId: 528481,
                modIdConfidence: OriginConfidence.user,
                fileId: 1462303,
                versionConfidence: OriginConfidence.user,
              ),
            ],
          ),
        );
        await pumpLocalized(
          tester,
          ModUpdateDialog(
            mod: target,
            gateway: _RecordingGateway(target.origin, <ModOrigin?>[]),
          ),
          overrides: [gameBananaClientProvider.overrideWithValue(client)],
        );
        await tester.pumpAndSettle();

        expect(find.text('An update is available'), findsOneWidget);
        expect(find.text('Update'), findsOneWidget);
      });

      testWidgets('the layer that can come out says so, and the mod does not',
          (tester) async {
        // The surface reporting a patch's update is where a user meets a patch
        // they do not want, and the other routes out of one are the card's
        // right-click menu and the tracking dialog. The menu is on the layer
        // rather than in the row below it: those buttons act on the update,
        // this acts on whether the folder holds the patch at all.
        await tester.pumpWidget(const SizedBox());
        final (client, _) = mixedClient();
        final target = mixedMod(patchFiles: const [
          InstalledFile(path: 'Hair.ini', role: InstalledFileRole.replaced),
        ]);
        await pumpLocalized(
          tester,
          ModUpdateDialog(
            mod: target,
            gateway: _RecordingGateway(target.origin, <ModOrigin?>[]),
          ),
          overrides: [gameBananaClientProvider.overrideWithValue(client)],
        );
        await tester.pumpAndSettle();

        // One, not two: the bottom layer is what the folder *is*, and a folder
        // cannot be asked to give that up from here.
        expect(find.byIcon(Icons.more_vert_rounded), findsOneWidget);

        await tester.tap(find.byIcon(Icons.more_vert_rounded));
        await tester.pumpAndSettle();
        expect(find.text('Remove patch…'), findsOneWidget);
      });

      testWidgets('a layer whose files were never recorded cannot come out',
          (tester) async {
        // `removablePatches` decides, so this offers exactly what the context
        // menu offers: with no file registry nothing says which of the folder's
        // files are the patch's, so there is nothing to take out.
        await tester.pumpWidget(const SizedBox());
        final (client, _) = mixedClient();
        final target = mixedMod();
        await pumpLocalized(
          tester,
          ModUpdateDialog(
            mod: target,
            gateway: _RecordingGateway(target.origin, <ModOrigin?>[]),
          ),
          overrides: [gameBananaClientProvider.overrideWithValue(client)],
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.more_vert_rounded), findsNothing);
      });

      testWidgets('ignoring a companion\'s update writes it on the companion',
          (tester) async {
        // Written on the primary it silences nothing — the companion carries
        // its own dismissal — and stamps another mod's release date onto this
        // folder's block.
        await tester.pumpWidget(const SizedBox());
        final (client, _) = mixedClient();
        final target = mixedMod();
        final written = <ModOrigin?>[];
        await pumpLocalized(
          tester,
          ModUpdateDialog(
            mod: target,
            gateway: _RecordingGateway(target.origin, written),
          ),
          overrides: [gameBananaClientProvider.overrideWithValue(client)],
        );
        await tester.pumpAndSettle();
        // The check saved both pages' titles first.
        expect(written.single?.downloads.map((d) => d.name), everyElement(isNotNull));
        written.clear();
        // In the companion's own section, not the shared action bar — so it
        // can be below the fold on a folder rendering two full reports.
        await tester.ensureVisible(find.text('Ignore'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ignore'));
        await tester.pumpAndSettle();

        final block = written.single!;
        expect(block.base!.updatesDismissedUntil, isNull,
            reason: 'the bottom layer\'s releases were never in question');
        expect(block.patches.single.updatesDismissedUntil, isNotNull);
      });

      testWidgets("a patch's Update puts one job for the patch layer in the queue and closes", (tester) async {
        // The run places it as a patch and drops the folder's verdict when it writes, so the press leaves both alone.
        await tester.pumpWidget(const SizedBox());
        final (client, _) = mixedClient();
        final target = mixedMod();
        final queue = RecordingQueue(adds: {'EllenBikini'});
        final container = testContainer(overrides: [
          gameBananaClientProvider.overrideWithValue(client),
          libraryOf([target]),
          downloadQueueProvider.overrideWith(() => queue),
        ]);
        addTearDown(container.dispose);
        await pumpLocalized(
          tester,
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showModUpdateDialog(
                context,
                target,
                gateway: _RecordingGateway(target.origin, <ModOrigin?>[]),
              ),
              child: const Text('open'),
            ),
          ),
          container: container,
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(container.read(modUpdateChecksProvider)['EllenBikini']?.hasUpdate, isTrue);

        await tester.ensureVisible(find.text('Update'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Update'));
        await tester.pumpAndSettle();

        expect(find.byType(ModUpdateDialog), findsNothing, reason: 'the press closes the dialog');
        final press = queue.pressed.single.single;
        expect(press.task.primary.modId, 'EllenBikini');
        expect(press.task.primary.layer, const DownloadKey.patch(528481));
        expect(press.task.kind, UpdateKind.update);
        expect(container.read(modUpdateChecksProvider)['EllenBikini']?.hasUpdate, isTrue,
            reason: 'nothing is written yet, so the verdict stands');
      });

      testWidgets('an unnamed patch still says only the patch is tracked',
          (tester) async {
        // The shipped half, unchanged: with no companion named there is
        // nothing to fetch and nothing to fold, and the folder gets the
        // admission rather than a clean bill.
        await tester.pumpWidget(const SizedBox());
        final (client, _) = mixedClient();
        final target = mod(
          'EllenBikini',
          origin: origin(fileId: 1732269)
              .copyWith(ingest: const ModIngest(patchShaped: true)),
        );
        await pumpLocalized(
          tester,
          ModUpdateDialog(
            mod: target,
            gateway: _RecordingGateway(target.origin, <ModOrigin?>[]),
          ),
          overrides: [gameBananaClientProvider.overrideWithValue(client)],
        );
        await tester.pumpAndSettle();

        expect(find.text('Only the patch is tracked here'), findsOneWidget);
      });
    });
  });
}

/// Captures what the dialog would write, instead of touching the real sidecar
/// (and, through `ApiService`, the developer's real `config.json`).
class _RecordingGateway implements ModUpdateGateway {
  _RecordingGateway(this._current, this._written, {this.mods = const [], this.hold, this.onWrite});
  final ModOrigin? _current;
  final List<ModOrigin?> _written;

  /// Called as each write runs, before it lands.
  final void Function()? onWrite;

  /// When set, every write waits for it before it lands.
  final Future<void>? hold;

  /// The library this dialog sees. Empty unless a test is about the archive's
  /// other mods — and never read at all for a mod with no sibling group, which
  /// is what the gateway seam is here to prove.
  final List<ModInfo> mods;

  /// How many times the library was scanned. Zero is the assertion for a mod
  /// with no sibling group: the scan is a folder walk over the whole library.
  int libraryReads = 0;

  @override
  Future<OriginWriteResult> writeOrigin(
    String modId,
    ModOrigin? Function(ModOrigin? current) update,
  ) async {
    onWrite?.call();
    await hold;
    _written.add(update(_current));
    return OriginWriteResult.written;
  }

  @override
  Future<List<ModInfo>> library() async {
    libraryReads++;
    return mods;
  }
}

/// A callable holder, so a stub can be passed where a bare function type is
/// expected without the closure being re-created on every rebuild.
class ModRecordFetcherStub {
  ModRecordFetcherStub(this._fn);
  final Future<List<GbMod>> Function(List<int>) _fn;
  Future<List<GbMod>> call(List<int> ids) => _fn(ids);
}
