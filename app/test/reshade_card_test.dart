@TestOn('linux')
library;

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/l10n/app_localizations.dart';
import 'package:zenith/models/addon.dart';
import 'package:zenith/models/app_notification.dart';
import 'package:zenith/models/loadout.dart';
import 'package:zenith/screens/addons/addons_screen.dart';
import 'package:zenith/screens/components/marketplace/gb_thumbnail.dart';
import 'package:zenith/screens/components/zenith_switch.dart';
import 'package:zenith/screens/loadouts/apply_loadout.dart';
import 'package:zenith/services/addons/reshade/launcher_config.dart';
import 'package:zenith/services/addons/reshade/reshade_files.dart';
import 'package:zenith/services/loadout_store.dart';
import 'package:zenith/services/platform_service.dart' show TrashResult;
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/read_listened.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/addons_page_rig.dart';
import 'support/all_mods_harness.dart' show loadDisplayFont, loadTableFonts;
import 'support/launcher_settings.dart';
import 'support/localized_harness.dart';
import 'support/reshade_rig.dart';

const _id = AddonId.reShade;

const _gone =
    'ReShade’s file is gone, so the game won’t start. A virus scanner may have removed it.';
const _asks =
    'The XXMI Launcher asks about a changed setting the next time it starts. Press Keep.';
const _risk = 'No tool that loads into the game is free of ban risk.';
const _notInstalledYet =
    'The download failed. Check your internet connection and try again.';
const _notUpdated =
    'The update didn’t download, so nothing changed. Check your internet connection and try again.';
const _uiListRefused =
    'Zenith doesn’t support the newest file for “Keep filters off the UI” yet. After a game update, filters may cover the UI until it does.';

/// The pages of the five mods, as if they were read a moment ago: ReShade's card needs none of them.
class _CheckedPages extends AddonPagesNotifier {
  @override
  AddonPages build() => AddonPages(checkedAt: DateTime.now());
}

/// ReShade's card on the Addons page, over a real launcher's folder and real jobs.
void main() {
  late ReShadeRig rig;
  late ProviderContainer container;
  late List<String> opened;
  late AppLocalizations ukrainian;

  setUpAll(() async {
    ukrainian = AppLocalizations(const Locale('uk'));
    await ukrainian.load();
  });

  setUp(() async {
    rig = await ReShadeRig.create();
    opened = [];
    container = rig.container([
      addonPagesProvider.overrideWith(_CheckedPages.new),
      loadoutStoreProvider.overrideWithValue(
        LoadoutStore(path: p.join(rig.library.root.path, 'loadouts.json')),
      ),
      zzmiFoundProvider.overrideWith((ref) async => true),
    ]);
    container.read(modsPathProvider.notifier).state = rig.library.mods.path;
  });

  Future<void> read(WidgetTester tester) => tester.runAsync(() async {
    await container.read(libraryProvider.future);
    await container.read(addonsProvider.future);
    try {
      await container.read(reShadeProvider.future);
    } on ReShadeUnreadable {
      // The card says it.
    }
  });

  /// Waits until the disk is read. A read left halfway keeps the store of `reshade.json` busy for the next one.
  Future<void> isRead(WidgetTester tester) => until(
    tester,
    () => !container.read(reShadeProvider).isLoading,
    'the disk is read',
  );

  Future<void> pump(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
  }) async {
    await loadTableFonts(tester);
    await loadDisplayFont(tester);
    await read(tester);
    await pumpLocalized(
      tester,
      AddonsScreen(
        urlOpener: (url) async {
          opened.add(url);
          return true;
        },
      ),
      container: container,
      locale: locale,
      settle: false,
    );
    expectBuilt(AddonsScreen);
    await isRead(tester);
    await settleIo(tester);
  }

  /// Reads the disk again, as coming back to the window does.
  Future<void> reread(WidgetTester tester) async {
    container.invalidate(reShadeProvider);
    await isRead(tester);
    await tester.pump();
  }

  Finder calmLines() => inCard(_id, find.byIcon(Icons.info_outline_rounded));
  Finder warnings() => inCard(_id, find.byIcon(Icons.warning_amber_rounded));

  /// Expects [line] and no other under the description.
  void expectLine(String? line) {
    if (line != null) expect(text(_id, line), findsOneWidget);
    expect(
      calmLines().evaluate().length + warnings().evaluate().length,
      line == null ? 0 : 1,
    );
  }

  bool isOn(WidgetTester tester) =>
      tester.widget<ZenithSwitch>(toggle(_id)).value;

  Future<void> choose(WidgetTester tester, String entry) async {
    await press(tester, more(_id));
    await settleIo(tester);
    await press(tester, find.text(entry));
  }

  Future<void> jobEnds(WidgetTester tester, {void Function()? each}) async {
    await until(tester, () => idle(container), 'the job ends', each: each);
    await settleIo(tester);
  }

  /// The one card in the corner, after which there is none.
  Future<AppNotification> theCard(WidgetTester tester) async {
    await until(tester, () => cards(container).isNotEmpty, 'a card says so');
    await settleIo(tester);
    final card = cards(container).single;
    expect(card.kind, NotificationKind.error);
    return card;
  }

  List<String> actionsOf(AppNotification card) => [
    for (final action in card.actions) action.label,
  ];

  group('shows', () {
    testWidgets('its logo', (tester) async {
      await pump(tester);
      final pictures = tester
          .widgetList<Image>(inCard(_id, find.byType(Image)))
          .map((image) => image.image)
          .whereType<AssetImage>();
      expect(pictures.single.assetName, 'assets/addons/reshade.png');
      expect(File(pictures.single.assetName).existsSync(), isTrue);
    });

    testWidgets('Install and the risk, and no settings', (tester) async {
      await pump(tester);
      expect(enabled(tester, button(_id, 'Install')), isTrue);
      expect(text(_id, 'by crosire'), findsOneWidget);
      expect(
        text(
          _id,
          'Filters for colour, light and sharpness over the game. Press F11 in game to pick them.',
        ),
        findsOneWidget,
      );
      expectLine(_risk);
      for (final control in [toggle(_id), more(_id), gear(_id)]) {
        expect(control, findsNothing);
      }
    });

    testWidgets('what is missing before the folders are chosen', (
      tester,
    ) async {
      container.read(zzmiPathProvider.notifier).state = '';
      await pump(tester);
      expect(enabled(tester, button(_id, 'Install')), isFalse);
      expectLine('Choose your ZZMI folder and mod library first.');
    });

    testWidgets('its switch and its menu', (tester) async {
      await tester.runAsync(rig.place);
      await pump(tester);
      expect(isOn(tester), isTrue);
      expectLine(null);
      expect(gear(_id), findsOneWidget);
      expect(button(_id, 'Update'), findsNothing);
      expect(button(_id, 'Repair'), findsNothing);

      await press(tester, more(_id));
      await settleIo(tester);
      for (final entry in ['Open its folder', 'Uninstall']) {
        expect(find.text(entry), findsOneWidget);
      }
      expect(find.text('Open on GameBanana'), findsNothing);
      expect(find.text('Go back to the previous version'), findsNothing);
      await press(tester, find.text('Open reshade.me'));
      await settleIo(tester);
      expect(opened, ['https://reshade.me']);
    });

    testWidgets('the key that opens the menu now', (tester) async {
      await tester.runAsync(rig.place);
      await pump(tester);
      Future<void> setTo(String input) async {
        rig.file(reShadeIni).writeAsStringSync(input);
        await reread(tester);
      }

      expect(text(_id, 'Press F11 in game to pick them.'), findsOneWidget);
      await setTo('[INPUT]\r\nKeyOverlay=122,1,1,0\r\n');
      expect(
        text(_id, 'Press Ctrl Shift F11 in game to pick them.'),
        findsOneWidget,
      );
      await setTo('[INPUT]\r\n');
      expect(
        text(_id, 'Press HOME in game to pick them.'),
        findsOneWidget,
        reason: 'the key ReShade itself starts with',
      );
      await setTo('[INPUT]\r\nKeyOverlay=0,0,0,0\r\n');
      expect(text(_id, 'sharpness over the game.'), findsOneWidget);
      expect(text(_id, 'in game to pick them'), findsNothing);
    });

    testWidgets('that the launcher will ask, until it has', (tester) async {
      await tester.runAsync(() => rig.place(signature: ''));
      await pump(tester);
      expectLine(_asks);
      rig.list();
      await reread(tester);
      expectLine(null);
    });

    testWidgets('one line at a time, the most urgent', (tester) async {
      await tester.runAsync(() => rig.place(signature: '', version: '6.8.0'));
      await pump(tester);
      expectLine(_asks);
      expect(button(_id, 'Update'), findsOneWidget);

      // A download that fails is said before what the launcher will ask.
      await press(tester, button(_id, 'Update'));
      await jobEnds(tester);
      expectLine(_notUpdated);
      expect(button(_id, 'Try again'), findsOneWidget);

      // A game that won't start is said before that.
      rig.file(reShadeLibrary).deleteSync();
      await reread(tester);
      expectLine(_gone);
      expect(enabled(tester, button(_id, 'Repair')), isTrue);
      expect(button(_id, 'Try again'), findsNothing);
      expect(button(_id, 'Update'), findsNothing);
      expect(cards(container), isEmpty);
    });

    for (final uiKept in [true, false]) {
      testWidgets(
        '${uiKept ? 'Update' : 'nothing'} for a newer list of the UI, which is ${uiKept ? '' : 'not '}in use',
        (tester) async {
          await tester.runAsync(() => rig.place(uiKept: uiKept));
          rig.serveListPage(fileId: 1700000);
          await tester.runAsync(
            () => container
                .read(addonPagesProvider.notifier)
                .read(AddonId.reShade),
          );
          await pump(tester);
          expect(button(_id, 'Update'), uiKept ? findsOneWidget : findsNothing);
          expectLine(null);
          expect(
            inCard(_id, find.byType(GbThumbnail)),
            findsNothing,
            reason: 'the page is not that of ReShade',
          );
        },
      );
    }

    testWidgets('a list that is not supported, which can be reported', (
      tester,
    ) async {
      await tester.runAsync(() => rig.place(uiKept: true));
      rig.serveListPage(fileName: 'uifix_new.rar');
      await tester.runAsync(
        () => container.read(addonPagesProvider.notifier).read(AddonId.reShade),
      );
      await pump(tester);
      expect(button(_id, 'Update'), findsNothing);
      expectLine(_uiListRefused);
      await press(tester, button(_id, 'Report on GitHub'));
      await settleIo(tester);
      expect(opened.single, contains('uifix_new.rar'));
    });

    testWidgets('its switch waits while one of its settings downloads', (
      tester,
    ) async {
      await tester.runAsync(() => rig.place());
      await pump(tester);
      container.read(addonWorkProvider.notifier).state = {
        _id: (kind: AddonWorkKind.downloading, progress: 0.4),
      };
      await tester.pump();
      expect(tester.widget<ZenithSwitch>(toggle(_id)).onChanged, isNull);
      expect(text(_id, 'Saving…'), findsOneWidget);
      container.read(addonWorkProvider.notifier).state = {};
    });

    testWidgets('that its record can not be read, and offers nothing', (
      tester,
    ) async {
      File(rig.library.reShade.path).writeAsStringSync('{');
      await pump(tester);
      expectLine('reshade.json couldn\'t be read or saved');
      for (final control in [button(_id, 'Install'), toggle(_id), more(_id)]) {
        expect(control, findsNothing);
      }
    });

    testWidgets('all of it in Ukrainian', (tester) async {
      final loc = ukrainian;
      await tester.runAsync(() => rig.place(signature: ''));
      await pump(tester, locale: loc.locale);
      expectLine(loc.t('addons.reshade_asks'));
      rig.file(reShadeLibrary).deleteSync();
      await reread(tester);
      expectLine(loc.t('addons.reshade_file_gone'));
      expect(button(_id, loc.t('addons.repair')), findsOneWidget);
      Directory(rig.folder).deleteSync(recursive: true);
      rig.writeSettings();
      await reread(tester);
      expectLine(loc.t('addons.reshade_risk'));
    });
  });

  group('without its file', () {
    testWidgets('it can be turned off, and Update puts the file back', (
      tester,
    ) async {
      await tester.runAsync(rig.place);
      rig.file(reShadeLibrary).deleteSync();
      await pump(tester);
      expectLine(_gone);

      await press(tester, toggle(_id));
      await jobEnds(tester);
      expect(isOn(tester), isFalse);
      expect((await tester.runAsync(rig.libraries))!.enabled, isFalse);
      expectLine(null);
      expect(button(_id, 'Repair'), findsNothing);

      // On would keep the game from starting.
      await press(tester, toggle(_id));
      final card = await theCard(tester);
      expect(isOn(tester), isFalse);
      expect(card.title, "Couldn't turn on ReShade");
      expect(card.body, contains('A virus scanner may have removed it.'));
      expect(card.body, contains('Press Update'));
      await closeCards(tester, container);

      rig.serve();
      await press(tester, button(_id, 'Update'));
      await jobEnds(
        tester,
        each: () => expect(text(_id, 'Repairing'), findsNothing),
      );
      expect(rig.file(reShadeLibrary).existsSync(), isTrue);
      expect(isOn(tester), isFalse);
      expect(button(_id, 'Update'), findsNothing);
    });

    testWidgets('a Repair whose file is taken again says so', (tester) async {
      await tester.runAsync(rig.place);
      rig.file(reShadeLibrary).deleteSync();
      container = rig.container([
        addonPagesProvider.overrideWith(_CheckedPages.new),
        rig.scanned(),
      ]);
      container.read(modsPathProvider.notifier).state = rig.library.mods.path;
      await pump(tester);
      rig.serve();
      await press(tester, button(_id, 'Repair'));
      final card = await theCard(tester);
      expect(card.title, "Couldn't repair ReShade");
      expect(card.body, contains('A virus scanner may have removed it.'));
      expect(card.body, contains('Allow ReShade there'));
      expectLine(_gone);
      expect(button(_id, 'Repair'), findsOneWidget);
      await closeCards(tester, container);
    });

    testWidgets('Repair puts it back', (tester) async {
      await tester.runAsync(rig.place);
      rig.file(reShadeLibrary).deleteSync();
      await pump(tester);
      final settings = rig.settings;

      // The first try has no connection, and the card has no room to say so.
      await press(tester, button(_id, 'Repair'));
      final card = await theCard(tester);
      expect(card.title, "Couldn't repair ReShade");
      expect(card.body, _notInstalledYet);
      expectLine(_gone);

      rig.serve();
      final said = <String>{};
      await press(tester, find.text('Try again'));
      await until(
        tester,
        () => rig.file(reShadeLibrary).existsSync() && idle(container),
        'it is repaired',
        each: () {
          for (final work in ['Repairing', 'Updating']) {
            if (text(_id, work).evaluate().isNotEmpty) said.add(work);
          }
        },
      );
      await settleIo(tester);
      expect(said, {'Repairing'});
      expectLine(null);
      expect(isOn(tester), isTrue);
      expect(rig.settings, settings, reason: 'the launcher asks nothing');
      expect(rig.file('Presets/Mine.ini').existsSync(), isTrue);
      await closeCards(tester, container);
    });
  });

  group('Update with filters kept off the UI', () {
    /// The card of a ReShade with a newer list on its page.
    Future<void> offered(WidgetTester tester) async {
      await tester.runAsync(() => rig.place(uiKept: true));
      rig.serveListPage(fileId: 1700000);
      await tester.runAsync(
        () => container.read(addonPagesProvider.notifier).read(_id),
      );
      await pump(tester);
    }

    testWidgets('says that the list could not be fetched, and tries again', (
      tester,
    ) async {
      await offered(tester);
      rig.http.enqueueError(
        ReShadeRig.listPage,
        const SocketException('no route'),
      );
      rig.serve(keepUi: true);
      await press(tester, button(_id, 'Update'));
      await jobEnds(tester);
      expectLine(_notUpdated);
      expect(button(_id, 'Update'), findsNothing);
      expect(cards(container), isEmpty);

      rig
        ..serveList(fileId: 1700000)
        ..serve(keepUi: true);
      await press(tester, button(_id, 'Try again'));
      await jobEnds(tester);
      expectLine(null);
      for (final label in ['Try again', 'Update']) {
        expect(button(_id, label), findsNothing);
      }
      expect(cards(container), isEmpty);
    });

    testWidgets('says that the list has another shape, for a report', (
      tester,
    ) async {
      await offered(tester);
      rig
        ..serveList(fileId: 1700000, shaders: null)
        ..serve(keepUi: true);
      await press(tester, button(_id, 'Update'));
      await jobEnds(tester);
      expectLine(_uiListRefused);
      expect(button(_id, 'Report on GitHub'), findsOneWidget);
      expect(button(_id, 'Update'), findsNothing);
      expect(cards(container), isEmpty);
    });

    testWidgets('names the file that a virus scanner took', (tester) async {
      await tester.runAsync(() => rig.place(uiKept: true));
      rig
        ..file(restLibrary).deleteSync()
        ..scannerLooksAt = restLibrary;
      container = rig.container([
        addonPagesProvider.overrideWith(_CheckedPages.new),
        rig.scanned(),
      ]);
      container.read(modsPathProvider.notifier).state = rig.library.mods.path;
      await pump(tester);
      expectLine(null);
      rig
        ..serveList()
        ..serve(keepUi: true);
      await press(tester, button(_id, 'Update'));
      final card = await theCard(tester);
      expect(card.title, "Couldn't update ReShade");
      expect(card.body, contains(restLibrary));
      expect(card.body, contains('Allow it there'));
      expect(button(_id, 'Update'), findsOneWidget);
      await closeCards(tester, container);
    });
  });

  group('a job', () {
    testWidgets('installs it on, and says what the launcher will ask', (
      tester,
    ) async {
      await pump(tester);
      await press(tester, button(_id, 'Install'));
      await jobEnds(tester);
      expectLine(_notInstalledYet);

      rig.serve();
      await press(tester, button(_id, 'Try again'));
      await jobEnds(
        tester,
        each: () {
          if (idle(container)) return;
          expect(text(_id, 'Installing'), findsOneWidget);
          expect(toggle(_id), findsNothing);
        },
      );
      expect(isOn(tester), isTrue);
      expectLine(_asks);
      expect(cards(container), isEmpty);
    });

    testWidgets('switches it, and keeps what the launcher signed', (
      tester,
    ) async {
      await tester.runAsync(rig.place);
      await pump(tester);
      final settings = rig.settings;
      await press(tester, toggle(_id));
      await jobEnds(tester);
      expect(isOn(tester), isFalse);
      await press(tester, toggle(_id));
      await jobEnds(tester);
      expect(isOn(tester), isTrue);
      expect(rig.settings, settings);
      expect(cards(container), isEmpty);
    });

    testWidgets('uninstalls it, and leaves Install', (tester) async {
      await tester.runAsync(rig.place);
      await pump(tester);
      await choose(tester, 'Uninstall');
      await until(
        tester,
        () => button(_id, 'Install').evaluate().isNotEmpty,
        'it is gone',
      );
      expect(rig.library.trash.names, ['ReShade']);
      expect((await tester.runAsync(rig.libraries))!, untouchedLibraries);
      expect(cards(container), isEmpty);
    });

    testWidgets('that the trash refuses can delete it for good', (
      tester,
    ) async {
      rig.library.trash.answer = TrashResult.unavailable;
      await tester.runAsync(rig.place);
      await pump(tester);
      await choose(tester, 'Uninstall');
      final card = await theCard(tester);
      expect(card.title, "Couldn't uninstall ReShade");
      expect(card.body, startsWith('ReShade is still where it was.'));
      expect(isOn(tester), isFalse, reason: 'the launcher lists it no more');

      await press(tester, find.text('Delete for good…'));
      await settleIo(tester);
      expect(find.text('Delete ReShade for good?'), findsOneWidget);
      await press(tester, find.text('Delete for good'));
      await until(
        tester,
        () => button(_id, 'Install').evaluate().isNotEmpty,
        'it is gone',
      );
      expect(Directory(rig.folder).existsSync(), isFalse);
      await closeCards(tester, container);
    });
  });

  group('a failure says what to do:', () {
    const close = 'Close the game and the XXMI Launcher first';

    testWidgets('an install while the launcher runs', (tester) async {
      rig.launcherRuns = () => true;
      await pump(tester);
      await press(tester, button(_id, 'Install'));
      final card = await theCard(tester);
      expect(card.title, "Couldn't install ReShade");
      expect(card.body, contains(close));
      expect(button(_id, 'Install'), findsOneWidget);
      await closeCards(tester, container);
    });

    testWidgets('a switch while the launcher or the game runs', (tester) async {
      await tester.runAsync(rig.place);
      await pump(tester);
      final settings = rig.settings;
      rig.launcherRuns = () => true;
      await press(tester, toggle(_id));
      final off = await theCard(tester);
      expect(off.title, "Couldn't turn off ReShade");
      expect(off.body, contains(close));
      expect(isOn(tester), isTrue, reason: 'it stays as it was');
      expect(rig.settings, settings);
      await closeCards(tester, container);

      rig.launcherRuns = () => false;
      await press(tester, toggle(_id));
      await jobEnds(tester);
      rig.gameRuns = true;
      await press(tester, toggle(_id));
      final on = await theCard(tester);
      expect(on.title, "Couldn't turn on ReShade");
      expect(on.body, contains(close));
      expect(isOn(tester), isFalse, reason: 'it stays as it was');
      await closeCards(tester, container);
    });

    testWidgets('no launcher for this ZZMI', (tester) async {
      launcherSettingsIn(rig.launcher).deleteSync();
      await pump(tester);
      await press(tester, button(_id, 'Install'));
      final card = await theCard(tester);
      expect(card.body, contains('loads through the XXMI Launcher'));
      expect(card.body, contains('starting it once is enough'));
      expect(card.body, isNot(contains('by hand')));
      expect(
        card.body,
        contains(
          'Otherwise check the ZZMI folder and the launcher in Settings.',
        ),
      );
      expect(actionsOf(card), ['Open Settings']);
      await closeCards(tester, container);
    });

    testWidgets('an uninstall without its launcher names the folder', (
      tester,
    ) async {
      await tester.runAsync(rig.place);
      launcherSettingsIn(rig.launcher).deleteSync();
      await pump(tester);
      await choose(tester, 'Uninstall');
      final card = await theCard(tester);
      expect(card.title, "Couldn't uninstall ReShade");
      expect(card.body, contains('loads through the XXMI Launcher'));
      expect(card.body, contains('delete the folder ZZMI/ReShade by hand'));
      expect(Directory(rig.folder).existsSync(), isTrue);
      await closeCards(tester, container);
    });

    testWidgets('a launcher that is too old', (tester) async {
      rig.writeSettings(version: '2.4.0');
      await pump(tester);
      await press(tester, button(_id, 'Install'));
      expect(
        (await theCard(tester)).body,
        contains('needs XXMI Launcher 2.4.1 or newer'),
      );
      await closeCards(tester, container);
    });

    testWidgets('another ReShade, named by its line or its place', (
      tester,
    ) async {
      const line = r'C:\tools\ReShade64.dll';
      rig.writeSettings(
        libraries: const LauncherLibraries(
          list: line,
          signature: 'signed',
          enabled: true,
          mode: 'HOOK',
        ),
      );
      await pump(tester);
      await press(tester, button(_id, 'Install'));
      final listed = await theCard(tester);
      expect(
        listed.body,
        "The XXMI Launcher already has another ReShade: $line. Zenith doesn't touch it. "
        'Remove that line from Inject Libraries under Advanced Settings, then try again.',
      );
      await closeCards(tester, container);

      rig.writeSettings();
      rig.file(reShadeIni)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('mine');
      await press(tester, button(_id, 'Install'));
      expect(
        (await theCard(tester)).body,
        "There is already a ReShade that Zenith didn't install: ${rig.folder}. Zenith doesn't touch it. "
        'Move it away, then try again.',
      );
      expect(rig.file(reShadeIni).readAsStringSync(), 'mine');
      await closeCards(tester, container);
    });
  });

  testWidgets('a download that is another file can be tried again', (
    tester,
  ) async {
    rig.sha256Of = '0' * 64;
    container = rig.container([
      addonPagesProvider.overrideWith(_CheckedPages.new),
    ]);
    container.read(modsPathProvider.notifier).state = rig.library.mods.path;
    await pump(tester);
    rig.serve();
    await press(tester, button(_id, 'Install'));
    final card = await theCard(tester);
    expect(card.body, contains("isn't the file that Zenith expects"));
    expect(card.body, contains("wasn't used"));
    expect(actionsOf(card), contains('Try again'));

    final asked = rig.downloads.transport.requests.length;
    await press(tester, find.text('Try again'));
    await until(
      tester,
      () => rig.downloads.transport.requests.length > asked,
      'it downloads again',
    );
    await jobEnds(tester);
    await closeCards(tester, container);
  });

  testWidgets('a loadout and Vanilla leave it as it is', (tester) async {
    await tester.runAsync(() async {
      await rig.place();
      for (final name in ['HUD', 'Frames']) {
        rig.library.write(name, '$name.ini', '[TextureOverrideBody]\n');
      }
      await rig.library.service.getModsInfo();
      await rig.library.service.activateMod('HUD');
    });
    await read(tester);
    final settings = rig.settings;
    late Loadout target;
    late Future<bool> applying;
    await pumpLocalized(
      tester,
      Builder(
        builder: (context) => FilledButton(
          onPressed: () => applying = applyLoadout(context, container, target),
          child: const Text('Apply'),
        ),
      ),
      container: container,
    );
    bool linked(String mod) =>
        Link(p.join(rig.library.saveMods.path, mod)).existsSync();
    for (final (loadout, on) in [
      (
        Loadout(
          id: 'raid',
          name: 'Raid',
          entries: [
            LoadoutEntry(
              uid: rig.library.uidOf('Frames')!,
              name: 'Frames',
              characterId: 'cat_ui',
            ),
          ],
          savedAt: DateTime.utc(2026, 12, 1),
        ),
        ['Frames'],
      ),
      (Loadout.vanilla('Vanilla'), <String>[]),
    ]) {
      target = loadout;
      await tester.runAsync(() async {
        await tester.tap(find.text('Apply'));
        await applying;
      });
      await tester.pumpAndSettle();
      expect([
        for (final mod in ['HUD', 'Frames'])
          if (linked(mod)) mod,
      ], on);
      expect(rig.settings, settings);
      final state = await tester.runAsync(
        () => readListened(container, reShadeProvider.future),
      );
      expect(state!.on, isTrue);
    }
    await closeCards(tester, container);
  });
}
