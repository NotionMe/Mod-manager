import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/l10n/app_localizations.dart';
import 'package:zenith/models/addon.dart';
import 'package:zenith/models/gamebanana/gamebanana.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/screens/addons/addons_screen.dart';
import 'package:zenith/screens/components/marketplace/gb_creator_view.dart';
import 'package:zenith/screens/components/marketplace/gb_mod_card.dart';
import 'package:zenith/screens/components/marketplace/gb_top_subs_carousel.dart';
import 'package:zenith/screens/components/marketplace/marketplace_install_flow.dart';
import 'package:zenith/screens/marketplace_screen.dart';
import 'package:zenith/screens/shell/back_and_forward.dart';
import 'package:zenith/services/addons/addon_catalog.dart';
import 'package:zenith/services/download/download_job.dart';
import 'package:zenith/services/download/download_queue.dart';
import 'package:zenith/services/gamebanana/content_filter.dart';
import 'package:zenith/services/update_check.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/marketplace_providers.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/addons_page_rig.dart';
import 'support/fixtures.dart';
import 'support/localized_harness.dart';

const _rabbit = AddonId.rabbitFx;
const _censor = AddonId.censorRemover;

/// The addons in Browse, and the ways to a mod's page that lead to the Addons page for them.
///
/// Every test has a real library and the captured pages, and no request leaves it.
void main() {
  late AddonsPageRig addons;

  setUp(() async => addons = await AddonsPageRig.create());

  /// The pages asked for since the test began.
  final fetched = <int>[];
  setUp(fetched.clear);

  GbMod pageOf(AddonId id) => GbMod.fromJson(
    parseObject(loadGbFixture('addon_page_${addonCatalog[id]!.modId}')),
  )!;
  const ordinary = GbMod(
    idRow: 1,
    name: 'Ellen Swimsuit',
    visibility: GbVisibility.show,
    files: [GbFile(idRow: 11, file: 'ellen.zip')],
  );
  GbMod listing(AddonId id) => GbMod(
    idRow: addonCatalog[id]!.modId,
    name: addonCatalog[id]!.name,
    visibility: GbVisibility.show,
    submitter: const GbSubmitter(idRow: 7, name: 'someone'),
  );
  GbMod enriched(AddonId id) => GbMod(
    idRow: addonCatalog[id]!.modId,
    files: [GbFile(idRow: addonFiles[id]!, file: 'one.zip')],
  );

  /// Browse on RabbitFX, Censor Remover and an ordinary mod, each with one current file.
  List<Override> browse({
    List<MarketplaceRoute> routes = const [],
    List<GbMod> extra = const [],
    bool topSubs = false,
  }) {
    final page = GbPage<GbMod>(
      records: [listing(_rabbit), listing(_censor), ordinary, ...extra],
      recordCount: 3 + extra.length,
      perPage: 50,
      isComplete: true,
    );
    return [
      marketplacePageFetcherProvider.overrideWithValue(
        (query, number, {refresh = false}) async => page,
      ),
      creatorPageFetcherProvider.overrideWithValue(
        (listing, number) async => page,
      ),
      modEnrichmentProvider.overrideWith(
        (ref, key) async => {
          for (final id in AddonId.mods) addonCatalog[id]!.modId: enriched(id),
          1: ordinary,
        },
      ),
      rootCategoriesProvider.overrideWith((ref) async => []),
      categoryChildrenProvider.overrideWith((ref, id) async => []),
      topSubsProvider.overrideWith(
        (ref) async => [
          if (topSubs)
            GbTopSub(
              idRow: addonCatalog[_rabbit]!.modId,
              name: 'RabbitFX',
              period: GbTopSubPeriod.today,
              visibility: GbVisibility.show,
            ),
        ],
      ),
      modUpdatesProvider.overrideWith((ref, id) async => <GbUpdate>[]),
      contentFilterProvider.overrideWith((ref) => ContentFilterMode.show),
      modProfileProvider.overrideWith((ref, id) async {
        fetched.add(id);
        return switch (addonOfPage(id)) {
          final addon? => pageOf(addon),
          null => ordinary,
        };
      }),
      marketplaceRoutesProvider.overrideWith(
        (ref) => MarketplaceRoutesController(routes),
      ),
    ];
  }

  Future<void> pump(
    WidgetTester tester,
    ProviderContainer container, {
    Locale locale = const Locale('en'),
    Size size = const Size(1240, 1400),
  }) async {
    container.read(destinationProvider.notifier).state = AppDestination.browse;
    await pumpLocalized(
      tester,
      // As the shell draws it: the page of the sidebar's row, and nothing kept of the others.
      Consumer(
        builder: (_, ref, _) => switch (ref.watch(destinationProvider)) {
          AppDestination.addons => const AddonsScreen(),
          AppDestination.browse => const BackAndForward(child: MarketplaceScreen()),
          _ => const SizedBox.shrink(),
        },
      ),
      container: container,
      locale: locale,
      surfaceSize: size,
      settle: false,
    );
    expectBuilt(MarketplaceScreen);
    await tester.pump();
    // Browse reads the library again when it opens.
    await until(
      tester,
      () => !container.read(libraryProvider).isLoading,
      'the library is read',
    );
    await settleIo(tester);
  }

  MarketplaceRoute modRoute(AddonId id) =>
      MarketplaceModRoute(addonCatalog[id]!.modId);

  Finder cardOf(int modId) =>
      find.byWidgetPredicate((w) => w is GbModCard && w.mod.idRow == modId);
  Finder onCard(AddonId id, String label) => find.descendant(
    of: cardOf(addonCatalog[id]!.modId),
    matching: find.text(label),
  );

  void expectOnAddons(ProviderContainer container, AddonId id) {
    expect(container.read(destinationProvider), AppDestination.addons);
    expect(container.read(downloadQueueProvider), isEmpty);
  }

  group("an addon's page", () {
    for (final locale in const [Locale('en'), Locale('uk')]) {
      testWidgets('leads to Addons in ${locale.languageCode}', (tester) async {
        final loc = await tester.runAsync(
          () => AppLocalizations.delegate.load(locale),
        );
        String t(String key) => loc!.t(key);
        for (final (id, body) in [
          (_rabbit, 'marketplace.addon.install_rabbitfx'),
          (_censor, 'marketplace.addon.install_censor_remover'),
          (AddonId.hideUid, 'marketplace.addon.install_hideuid'),
          (AddonId.agentViewer, 'marketplace.addon.install_agent_viewer'),
          (
            AddonId.universalHideUi,
            'marketplace.addon.install_universal_hide_ui',
          ),
        ]) {
          final container = await addons.open(
            tester,
            overrides: browse(routes: [modRoute(id)]),
          );
          await pump(tester, container, locale: locale);

          expect(find.text(t('marketplace.addon.title')), findsOneWidget);
          expect(find.text(t(body)), findsOneWidget);
          expect(
            find.text(t('marketplace.addon.not_ordinary')),
            findsOneWidget,
          );
          expect(find.byKey(const ValueKey('install_for')), findsNothing);
          expect(find.byKey(const ValueKey('install_button')), findsNothing);
          expect(
            find.text(t('marketplace.turn_on_after_install')),
            findsNothing,
          );
          expect(find.text(t('addons.addon')), findsOneWidget);

          await press(tester, find.text(t('marketplace.addon.open')));
          expectOnAddons(container, id);
          await tester.pumpWidget(const SizedBox.shrink());
        }
      });
    }

    testWidgets('still saves its files to the Downloads folder', (
      tester,
    ) async {
      final container = await addons.open(
        tester,
        overrides: browse(routes: [modRoute(_rabbit)]),
      );
      await pump(tester, container);
      final save = find.widgetWithText(TextButton, 'Save to Downloads folder');
      expect(enabled(tester, save), isFalse, reason: 'no file is ticked');

      final file = pageOf(_rabbit).files!.first;
      await press(tester, find.byKey(ValueKey('file_${file.idRow}')));
      await press(tester, save);
      final job = container.read(downloadQueueProvider).single;
      expect(job.file.idRow, file.idRow);
      expect(job.intent, DownloadIntent.keepArchive);
      expect(container.read(destinationProvider), AppDestination.browse);
    });

    testWidgets(
      'says that the addon is installed, and not where in the library',
      (tester) async {
        final container = await addons.open(
          tester,
          installed: {_rabbit},
          overrides: browse(routes: [modRoute(_rabbit)]),
        );
        await pump(tester, container);
        expect(find.textContaining("It's installed."), findsOneWidget);
        expect(find.textContaining('In your library as'), findsNothing);
        expect(find.textContaining('Install it from Addons'), findsNothing);
      },
    );

    testWidgets('names the settings only of an addon that has them', (
      tester,
    ) async {
      for (final id in [AddonId.hideUid, AddonId.universalHideUi]) {
        final container = await addons.open(
          tester,
          installed: {id},
          overrides: browse(routes: [modRoute(id)]),
        );
        await pump(tester, container);
        expect(
          find.text(
            id == AddonId.hideUid
                ? "It's installed. Turn it on or off and change its settings in Addons."
                : "It's installed. Turn it on or off in Addons.",
          ),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('says that the addon has an update', (tester) async {
      final container = await addons.open(
        tester,
        installed: {_rabbit},
        fileIds: {_rabbit: 10},
        overrides: browse(routes: [modRoute(_rabbit)]),
      );
      await pump(tester, container);
      expect(find.textContaining('there is an update for it'), findsOneWidget);
    });

    testWidgets('offers to move a copy, which keeps its place in the library', (
      tester,
    ) async {
      final container = await addons.open(
        tester,
        copies: {_rabbit},
        overrides: browse(routes: [modRoute(_rabbit)]),
      );
      await pump(tester, container);
      expect(find.textContaining('Move it to Addons'), findsOneWidget);
      expect(find.textContaining('In your library as'), findsOneWidget);
      await press(tester, find.text('Show'));
      await settleIo(tester);
      expect(container.read(destinationProvider), AppDestination.characters);
    });

    testWidgets('leaves the page of any other mod as it is', (tester) async {
      final container = await addons.open(
        tester,
        overrides: browse(routes: [const MarketplaceModRoute(1)]),
      );
      await pump(tester, container);
      expect(find.byKey(const ValueKey('install_for')), findsOneWidget);
      expect(find.byKey(const ValueKey('install_button')), findsOneWidget);
      expect(find.text('Zenith supports this as an addon'), findsNothing);
    });
  });

  group('the card of an addon', () {
    testWidgets('that is not installed opens Addons with Install', (
      tester,
    ) async {
      final container = await addons.open(tester, overrides: browse());
      await pump(tester, container);
      await press(tester, onCard(_rabbit, 'Install'));
      expectOnAddons(container, _rabbit);
      expect(container.read(marketplacePendingInstallsProvider), isEmpty);
    });

    testWidgets('that is installed says so, and opens Addons', (tester) async {
      final container = await addons.open(
        tester,
        installed: {_rabbit},
        overrides: browse(),
      );
      await pump(tester, container);
      expect(onCard(_rabbit, 'Installed'), findsOneWidget);
      expect(onCard(_rabbit, 'Install'), findsNothing);
      await press(tester, onCard(_rabbit, 'In Addons'));
      expectOnAddons(container, _rabbit);
    });

    testWidgets('with an update opens Addons with Update', (tester) async {
      final container = await addons.open(
        tester,
        installed: {_rabbit},
        fileIds: {_rabbit: 10},
        overrides: browse(),
      );
      await pump(tester, container);
      await press(tester, onCard(_rabbit, 'Update'));
      expectOnAddons(container, _rabbit);
    });

    testWidgets('that was not moved is an ordinary mod in the library', (
      tester,
    ) async {
      final container = await addons.open(
        tester,
        copies: {_rabbit},
        overrides: browse(),
      );
      await pump(tester, container);
      await press(tester, onCard(_rabbit, 'In library'));
      await settleIo(tester);
      expect(container.read(destinationProvider), AppDestination.characters);
    });

    testWidgets('that was not moved opens Addons with Update', (tester) async {
      final container = await addons.open(
        tester,
        copies: {_rabbit},
        overrides: browse(),
      );
      container.read(modUpdateChecksProvider.notifier).state = {
        addonCatalog[_rabbit]!.folderName: const UpdateCheck(
          outcome: UpdateOutcome.updateAvailable,
        ),
      };
      await pump(tester, container);
      await press(tester, onCard(_rabbit, 'Update'));
      expectOnAddons(container, _rabbit);
    });

    testWidgets('is not called installed for a demo from its page', (
      tester,
    ) async {
      final container = await addons.open(
        tester,
        copies: {_rabbit},
        overrides: browse(),
      );
      await tester.runAsync(() async {
        await addons.library.writeOrigin(
          addonCatalog[_rabbit]!.folderName,
          ModOrigin(
            source: 'gamebanana',
            provenance: OriginProvenance.downloaded,
            downloads: [
              ModDownload(
                modId: addonCatalog[_rabbit]!.modId,
                modIdConfidence: OriginConfidence.exact,
                fileId: 5,
                fileName: 'demo.zip',
                versionConfidence: OriginConfidence.exact,
              ),
            ],
          ),
        );
        File(
          p.join(
            addons.library.modFolder(addonCatalog[_rabbit]!.folderName).path,
            'RabbitFX.ini',
          ),
        ).writeAsStringSync('[TextureOverrideDemo]\nhash = 1\n');
        await container.read(libraryProvider.notifier).rescan();
      });
      await pump(tester, container);
      expect(onCard(_rabbit, 'Install'), findsOneWidget);
    });

    testWidgets('is hidden by Hide installed, also without a recorded page', (
      tester,
    ) async {
      final container = await addons.open(
        tester,
        installed: {_rabbit},
        overrides: [
          ...browse(),
          marketplaceHideInstalledProvider.overrideWith((ref) => true),
        ],
      );
      await tester.runAsync(() async {
        await addons.library.writeOrigin(
          addonCatalog[_rabbit]!.folderName,
          const ModOrigin(provenance: OriginProvenance.importedFolder),
        );
        await container.read(libraryProvider.notifier).rescan();
      });
      await pump(tester, container);
      expect(cardOf(addonCatalog[_rabbit]!.modId), findsNothing);
      expect(cardOf(addonCatalog[_censor]!.modId), findsOneWidget);
    });

    testWidgets("on a creator's page opens Addons too", (tester) async {
      final container = await addons.open(
        tester,
        overrides: browse(
          routes: [
            const MarketplaceCreatorRoute(
              GbSubmitter(idRow: 7, name: 'someone'),
            ),
          ],
        ),
      );
      await pump(tester, container);
      expectBuilt(GbCreatorView);
      await press(
        tester,
        find.descendant(
          of: find.byType(GbCreatorView),
          matching: onCard(_censor, 'Install'),
        ),
      );
      expectOnAddons(container, _censor);
    });

    testWidgets('in the carousel opens Addons too', (tester) async {
      final container = await addons.open(
        tester,
        overrides: browse(topSubs: true),
      );
      await pump(tester, container);
      await press(
        tester,
        find.descendant(
          of: find.byType(GbTopSubsCarousel),
          matching: find.text('Install'),
        ),
      );
      expectOnAddons(container, _rabbit);
    });
  });

  group('the install guard', () {
    testWidgets('adds no job for an addon, whoever asks', (tester) async {
      final loc = (await tester.runAsync(
        () => AppLocalizations.delegate.load(const Locale('en')),
      ))!;
      final container = await addons.open(tester, overrides: browse());
      final mod = pageOf(_rabbit);
      enqueueMarketplaceFile(
        container,
        loc,
        mod,
        mod.files!.first,
        DownloadIntent.install,
        characterId: null,
      );
      expectOnAddons(container, _rabbit);
      expect(container.read(addonInViewProvider), _rabbit);
    });

    testWidgets('fetches nothing for a card', (tester) async {
      final loc = (await tester.runAsync(
        () => AppLocalizations.delegate.load(const Locale('en')),
      ))!;
      final container = await addons.open(tester, overrides: browse());
      await tester.runAsync(
        () => installSoleFile(
          container,
          loc,
          modId: addonCatalog[_rabbit]!.modId,
          file: GbFile(idRow: addonFiles[_rabbit]!, file: 'v710.zip'),
          screenMounted: () => true,
        ),
      );
      expect(container.read(marketplacePendingInstallsProvider), isEmpty);
      expect(fetched, isEmpty);
      expectOnAddons(container, _rabbit);
    });
  });

  group('there and back', () {
    testWidgets('Open on GameBanana keeps the pages that were open', (
      tester,
    ) async {
      final container = await addons.open(
        tester,
        installed: {_rabbit},
        overrides: browse(routes: [const MarketplaceModRoute(1)]),
      );
      await pump(tester, container);
      container.read(destinationProvider.notifier).state =
          AppDestination.addons;
      await tester.pump();
      await settleIo(tester);
      await press(tester, more(_rabbit));
      await settleIo(tester);
      await press(tester, find.text('Open on GameBanana'));
      await settleIo(tester);

      expect(container.read(destinationProvider), AppDestination.browse);
      expect(container.read(marketplaceRoutesProvider), [
        const MarketplaceModRoute(1),
        modRoute(_rabbit),
      ]);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(container.read(marketplaceRoutesProvider), [
        const MarketplaceModRoute(1),
      ]);
    });

    testWidgets('the grid is where it was left', (tester) async {
      final container = await addons.open(
        tester,
        overrides: browse(
          extra: [
            for (var i = 100; i < 140; i++)
              GbMod(idRow: i, name: 'Mod $i', visibility: GbVisibility.show),
          ],
        ),
      );
      await pump(tester, container, size: const Size(1240, 800));
      double offset() => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(CustomScrollView),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position
          .pixels;
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
      await settleIo(tester);
      final left = offset();
      expect(left, greaterThan(400));

      openAddon(container, _rabbit);
      await tester.pump();
      await settleIo(tester);
      expect(find.byType(MarketplaceScreen), findsNothing);
      container.read(destinationProvider.notifier).state =
          AppDestination.browse;
      await tester.pump();
      await settleIo(tester);
      expect(offset(), moreOrLessEquals(left, epsilon: 1));

      // Another listing is read from its top.
      openAddon(container, _rabbit);
      await tester.pump();
      setMarketplaceSearch(container, 'maid');
      container.read(destinationProvider.notifier).state =
          AppDestination.browse;
      await tester.pump();
      await settleIo(tester);
      expect(offset(), 0);
    });
  });

  group('opening the mod of an addon', () {
    testWidgets('goes to Addons, and an ordinary mod to its own place', (
      tester,
    ) async {
      final container = await addons.open(
        tester,
        installed: {_rabbit},
        copies: {_censor},
      );
      final mods = container.read(modsProvider);
      final rabbit = mods.singleWhere(
        (m) => m.id == addonCatalog[_rabbit]!.folderName,
      );
      final copy = mods.singleWhere(
        (m) => m.id == addonCatalog[_censor]!.folderName,
      );
      void home() => container.read(destinationProvider.notifier).state =
          AppDestination.settings;

      home();
      showModPage(container, rabbit);
      expect(container.read(destinationProvider), AppDestination.addons);
      expect(container.read(addonInViewProvider), _rabbit);
      expect(container.read(openModPageProvider), isNull);

      home();
      expect(
        await tester.runAsync(() => showModInCharacters(container, rabbit.id)),
        ShowModResult.shown,
      );
      expect(container.read(destinationProvider), AppDestination.addons);
      expect(container.read(selectedModIdProvider), isNull);

      home();
      showModPage(container, copy);
      expect(container.read(destinationProvider), AppDestination.characters);
      expect(container.read(openModPageProvider)?.modId, copy.id);
    });
  });
}
