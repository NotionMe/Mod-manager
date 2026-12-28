@TestOn('linux')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/models/addon.dart';
import 'package:zenith/screens/addons/addon_settings_dialog.dart';
import 'package:zenith/screens/addons/addons_screen.dart';
import 'package:zenith/screens/addons/reshade_warning_dialog.dart';
import 'package:zenith/screens/components/key_combo_button.dart';
import 'package:zenith/screens/components/zenith_switch.dart';
import 'package:zenith/screens/shell/keycap.dart';
import 'package:zenith/services/addons/addon_outcome.dart';
import 'package:zenith/services/addons/reshade/reshade_files.dart';
import 'package:zenith/services/addons/reshade/reshade_jobs.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/addons_page_rig.dart';
import 'support/all_mods_harness.dart' show loadDisplayFont, loadTableFonts;
import 'support/localized_harness.dart';
import 'support/reshade_rig.dart';

const _id = AddonId.reShade;
const _closeGame = 'Close the game to change this.';
const _offUi = 'Keep filters off the UI';
const _notDownloaded =
    'The download failed, so this is still off. Check your internet connection and try again.';
const _notSupported =
    'Zenith doesn’t support the newest file for this yet, so it can’t be turned on.';

/// Settings as ReShade writes them, with text around the key that isn't UTF-8.
const _ini =
    '[GENERAL]\r\nPresetPath=.\\Presets\\caf\u00E9.ini\r\n\r\n[INPUT]\r\nKeyFPS=0,0,0,0\r\nKeyOverlay=122,0,0,0\r\nKeyReload=0,0,0,0\r\n\r\n[OVERLAY]\r\nTutorialProgress=4\r\n';

/// The pages of the five mods, as if they were read a moment ago.
class _CheckedPages extends AddonPagesNotifier {
  @override
  AddonPages build() => AddonPages(checkedAt: DateTime.now());
}

/// ReShade's settings window, over a real folder.
void main() {
  late ReShadeRig rig;
  late ProviderContainer container;
  late List<String> openedFolders;
  late List<String> openedUrls;

  File ini() => rig.file(reShadeIni);
  String written() => ini().readAsStringSync(encoding: latin1);
  void write(String text) => ini().writeAsStringSync(text, encoding: latin1);

  setUp(() async {
    rig = await ReShadeRig.create();
    await rig.place();
    write(_ini);
    openedFolders = [];
    openedUrls = [];
    container = rig.container([
      addonPagesProvider.overrideWith(_CheckedPages.new),
    ]);
    container.read(modsPathProvider.notifier).state = rig.library.mods.path;
  });

  Future<void> isRead(WidgetTester tester) => until(
    tester,
    () => !container.read(reShadeProvider).isLoading,
    'the disk is read',
  );

  Future<void> pumpPage(WidgetTester tester) async {
    await loadTableFonts(tester);
    await loadDisplayFont(tester);
    await tester.runAsync(() async {
      await container.read(libraryProvider.future);
      await container.read(addonsProvider.future);
      await container.read(reShadeProvider.future);
    });
    await pumpLocalized(
      tester,
      AddonsScreen(
        urlOpener: (url) async {
          openedUrls.add(url);
          return true;
        },
      ),
      container: container,
      settle: false,
    );
    expectBuilt(AddonsScreen);
    await isRead(tester);
    await settleIo(tester);
  }

  Future<void> windowOpens(WidgetTester tester) async {
    await until(
      tester,
      () => find.byType(AddonSettingsDialog).evaluate().isNotEmpty,
      'the window opens',
    );
    await settleIo(tester);
  }

  Future<void> open(WidgetTester tester) async {
    await pumpPage(tester);
    await press(tester, gear(_id));
    await windowOpens(tester);
  }

  Finder inDialog(Finder what) =>
      find.descendant(of: find.byType(AddonSettingsDialog), matching: what);
  Finder line(String text) => inDialog(find.text(text, findRichText: true));
  final keyButton = find.byType(KeyComboButton);

  List<String> caps(WidgetTester tester) => [
    for (final cap in tester.widgetList<Keycap>(
      find.descendant(of: keyButton, matching: find.byType(Keycap)),
    ))
      cap.label,
  ];
  bool canRecord(WidgetTester tester) =>
      tester.widget<KeyComboButton>(keyButton).onStart != null;
  bool records(WidgetTester tester) =>
      tester.widget<KeyComboButton>(keyButton).recording;

  Future<void> look(WidgetTester tester, {required bool gameRuns}) async {
    rig.gameRuns = gameRuns;
    await tester.runAsync(container.read(gameWatchProvider.notifier).look);
    await settleIo(tester);
    await isRead(tester);
    await settleIo(tester);
  }

  /// Presses [key] with [held] down, after a press on the button.
  Future<void> record(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    List<LogicalKeyboardKey> held = const [],
  }) async {
    await press(tester, keyButton);
    expect(records(tester), isTrue);
    await tester.runAsync(() async {
      for (final modifier in held) {
        await tester.sendKeyDownEvent(modifier);
      }
      await tester.sendKeyEvent(key);
      for (final modifier in held.reversed) {
        await tester.sendKeyUpEvent(modifier);
      }
    });
    await until(tester, () => idle(container), 'the key is saved');
    await settleIo(tester);
  }

  testWidgets('has the words of the design', (tester) async {
    await open(tester);
    for (final words in [
      'ReShade settings',
      'by crosire',
      'Menu key',
      'Opens ReShade’s menu in game, where you pick filters and presets.',
      _offUi,
      'Without this, filters cover menus and buttons too. After a game update it may stop working until the card shows Update.',
      'Filters',
      'Some presets need extra filters. Put those here.',
      'Presets',
      'Put presets you download here, and pick them in ReShade’s menu.',
      'All of ReShade’s files are in this folder. Uninstall removes it, your presets included.',
      'ZZMI/ReShade',
      'Changes apply when you start the game.',
      'Done',
    ]) {
      expect(line(words), findsOneWidget, reason: words);
    }
    expect(line('Open folder'), findsNWidgets(2));
    expect(line(_closeGame), findsNothing);
    expect(caps(tester), ['F11']);
  });

  testWidgets('shows the key the player set in ReShade, read when it opens', (
    tester,
  ) async {
    await pumpPage(tester);
    write(_ini.replaceFirst('122,0,0,0', '36,1,0,1'));
    await press(tester, gear(_id));
    await windowOpens(tester);
    expect(caps(tester), ['Ctrl', 'Alt', 'HOME']);
  });

  testWidgets('shows a key without a name as its number, until it is changed', (
    tester,
  ) async {
    write(_ini.replaceFirst('122,0,0,0', '255,0,1,0'));
    await open(tester);
    expect(caps(tester), ['Shift', '255']);
    expect(written(), contains('KeyOverlay=255,0,1,0'));

    await record(tester, LogicalKeyboardKey.home);
    expect(caps(tester), ['HOME']);
    expect(written(), _ini.replaceFirst('122,0,0,0', '36,0,0,0'));
  });

  testWidgets('a new key changes only its value', (tester) async {
    await open(tester);
    await record(
      tester,
      LogicalKeyboardKey.keyK,
      held: [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.shiftLeft],
    );
    expect(written(), _ini.replaceFirst('122,0,0,0', '75,1,1,0'));
    expect(caps(tester), ['Ctrl', 'Shift', 'K']);
    expect(cards(container), isEmpty);
    // The card behind it follows.
    expect(text(_id, 'Press Ctrl Shift K in game'), findsOneWidget);
  });

  testWidgets('an open launcher is no reason to refuse', (tester) async {
    rig.launcherRuns = () => true;
    await open(tester);
    await record(tester, LogicalKeyboardKey.home);
    expect(written(), contains('KeyOverlay=36,0,0,0'));
    expect(cards(container), isEmpty);
  });

  testWidgets('Escape cancels the recording, and closes nothing', (
    tester,
  ) async {
    await open(tester);
    await press(tester, keyButton);
    expect(inDialog(find.text('Press a key combo…')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleIo(tester);
    expect(records(tester), isFalse);
    expect(find.byType(AddonSettingsDialog), findsOneWidget);
    expect(written(), _ini);
  });

  testWidgets('a combination with the Windows key is refused in the field', (
    tester,
  ) async {
    await open(tester);
    await record(
      tester,
      LogicalKeyboardKey.keyK,
      held: [LogicalKeyboardKey.metaLeft],
    );
    expect(
      inDialog(find.text("That key can't be written to an .ini.")),
      findsOneWidget,
    );
    expect(records(tester), isTrue);
    expect(written(), _ini);
  });

  testWidgets('the key can not be changed while the game runs', (tester) async {
    await open(tester);
    await press(tester, keyButton);
    await look(tester, gameRuns: true);
    expect(canRecord(tester), isFalse);
    expect(records(tester), isFalse);
    // The switch says it too.
    expect(line(_closeGame), findsNWidgets(2));
    expect(caps(tester), ['F11']);
    await press(tester, keyButton);
    expect(records(tester), isFalse);

    // The player changed it in ReShade's own menu.
    write(_ini.replaceFirst('122,0,0,0', '36,0,0,0'));
    await look(tester, gameRuns: false);
    expect(canRecord(tester), isTrue);
    expect(records(tester), isFalse);
    expect(line(_closeGame), findsNothing);
    expect(caps(tester), ['HOME']);
  });

  testWidgets('a game that started a moment ago keeps the file as it is', (
    tester,
  ) async {
    await open(tester);
    rig.gameRuns = true;
    await record(tester, LogicalKeyboardKey.home);
    expect(written(), _ini);
    expect(caps(tester), ['F11']);
    final card = cards(container).single;
    expect(card.title, "Couldn't save the settings of ReShade");
    expect(card.body, _closeGame);
    expect(card.keycap, isNull);
    await closeCards(tester, container);
  });

  testWidgets(
    'a key without ReShade.ini puts the settings of a first start back',
    (tester) async {
      await open(tester);
      ini().deleteSync();
      await record(tester, LogicalKeyboardKey.home);
      final now = ini().readAsStringSync();
      expect(now, contains('KeyOverlay=36,0,0,0'));
      expect(now, contains(r'EffectSearchPaths=.\reshade-shaders\Shaders\**'));
      expect(cards(container), isEmpty);
    },
  );

  testWidgets('a key without the folder of ReShade fails', (tester) async {
    await open(tester);
    ini().parent.deleteSync(recursive: true);
    await record(tester, LogicalKeyboardKey.home);
    expect(ini().parent.existsSync(), isFalse);
    final card = cards(container).single;
    expect(card.title, "Couldn't save the settings of ReShade");
    expect(card.body, "A file couldn't be read or saved.");
    await closeCards(tester, container);
  });

  testWidgets('works with the keyboard and a screen reader', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    for (final label in [
      'Menu key: F11',
      'Open the filters folder',
      'Open the presets folder',
    ]) {
      expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
    }
    // Close is the first, and the key the second.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleIo(tester);
    expect(find.bySemanticsLabel('Recording the menu key'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('opens its two folders, and says when one is gone', (
    tester,
  ) async {
    rig
        .file(p.join('reshade-shaders', 'Shaders', 'LUT.fx'))
        .createSync(recursive: true);
    await pumpPage(tester);
    unawaited(
      showAddonSettings(
        tester.element(find.byType(AddonsScreen)),
        _id,
        folderOpener: (folder) async {
          openedFolders.add(folder);
          return true;
        },
      ),
    );
    await windowOpens(tester);
    final filters = p.join(rig.folder, 'reshade-shaders');
    final presets = p.join(rig.folder, 'Presets');
    final buttons = inDialog(find.text('Open folder'));
    await press(tester, buttons.first);
    await press(tester, buttons.last);
    await settleIo(tester);
    expect(openedFolders, [filters, presets]);
    expect(cards(container), isEmpty);

    Directory(presets).deleteSync(recursive: true);
    await press(tester, buttons.last);
    await until(tester, () => cards(container).isNotEmpty, 'it says so');
    expect(openedFolders, [filters, presets]);
    expect(cards(container).single.body, presets);
    await closeCards(tester, container);
  });

  group('keeping filters off the UI', () {
    final toggle = find.descendant(
      of: find.byType(AddonSettingsDialog),
      matching: find.byType(ZenithSwitch),
    );
    final warning = find.byType(ReShadeWarningDialog);
    bool isOn(WidgetTester tester) => tester.widget<ZenithSwitch>(toggle).value;
    bool canPress(WidgetTester tester) =>
        tester.widget<ZenithSwitch>(toggle).onChanged != null;

    Future<void> ends(WidgetTester tester) async {
      await until(tester, () => idle(container), 'the job ends');
      await settleIo(tester);
    }

    /// Presses the switch, and Use it anyway in the warning.
    Future<void> turnOn(WidgetTester tester) async {
      await press(tester, toggle);
      expect(warning, findsOneWidget);
      await press(tester, find.text('Use it anyway'));
      expect(warning, findsNothing);
    }

    testWidgets('the warning has the words of the design', (tester) async {
      final semantics = tester.ensureSemantics();
      await open(tester);
      expect(isOn(tester), isFalse);
      await press(tester, toggle);
      for (final words in [
        'Use ReShade’s add-on version?',
        'Keeping filters off the UI needs a version of ReShade that its author made for singleplayer games only. The author warns that it may cause bans. Nobody can promise that your account is safe.',
        'Use it anyway',
        'Cancel',
      ]) {
        expect(
          find.descendant(of: warning, matching: find.text(words)),
          findsOneWidget,
          reason: words,
        );
      }
      expect(find.byType(AddonSettingsDialog), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('Cancel, Enter and Escape change nothing', (tester) async {
      await open(tester);
      final before = rig.files();
      for (final leave in [
        () => press(tester, find.text('Cancel')),
        // Cancel has the focus.
        () => tester.sendKeyEvent(LogicalKeyboardKey.enter),
        () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
      ]) {
        await press(tester, toggle);
        expect(warning, findsOneWidget);
        await leave();
        await settleIo(tester);
        expect(warning, findsNothing);
        expect(find.byType(AddonSettingsDialog), findsOneWidget);
        expect(isOn(tester), isFalse);
        expect(idle(container), isTrue);
      }
      expect(rig.files(), before);
      expect(rig.http.requests, isEmpty);
    });

    testWidgets('Use it anyway turns it on, and off asks nothing', (
      tester,
    ) async {
      await open(tester);
      rig
        ..serveListPage(fileName: 'uifix11_ddfaa.zip')
        ..serve(keepUi: true);
      final list = rig.downloads.controlled(ReShadeRig.listFile);
      await turnOn(tester);
      await until(
        tester,
        () => rig.downloads.transport.requests.isNotEmpty,
        'the download starts',
      );
      await tester.pump();
      expect(line('Downloading…'), findsOneWidget);
      expect(isOn(tester), isFalse);
      expect(canPress(tester), isFalse);
      expect(canRecord(tester), isFalse, reason: 'its key would be lost');

      list.add(rig.listArchive());
      unawaited(list.close());
      await ends(tester);
      expect(isOn(tester), isTrue);
      expect(canPress(tester), isTrue);
      expect(canRecord(tester), isTrue);
      expect(line('Downloading…'), findsNothing);
      expect(rig.files()[reShadeLibrary], ReShadeRig.addonBuild);
      expect(cards(container), isEmpty, reason: 'the window shows it');

      rig.serve();
      await press(tester, toggle);
      expect(warning, findsNothing);
      await ends(tester);
      expect(isOn(tester), isFalse);
      expect(rig.files()[reShadeLibrary], 'crosire, new');
      expect(cards(container), isEmpty);
    });

    testWidgets('it can not be changed while the game runs', (tester) async {
      await open(tester);
      await look(tester, gameRuns: true);
      expect(canPress(tester), isFalse);
      expect(line(_closeGame), findsNWidgets(2));
      await look(tester, gameRuns: false);
      expect(canPress(tester), isTrue);
    });

    testWidgets('a failed download says so, and Try again asks nothing', (
      tester,
    ) async {
      await open(tester);
      rig.http.enqueueError(
        ReShadeRig.listPage,
        const SocketException('no route'),
      );
      await turnOn(tester);
      await ends(tester);
      expect(line(_notDownloaded), findsOneWidget);
      expect(isOn(tester), isFalse);
      expect(canPress(tester), isTrue);
      expect(cards(container), isEmpty);

      rig
        ..serveList()
        ..serve(keepUi: true);
      await press(tester, inDialog(find.text('Try again')));
      expect(warning, findsNothing);
      await ends(tester);
      expect(isOn(tester), isTrue);
      expect(line(_notDownloaded), findsNothing);
    });

    testWidgets('a file with another shape can be reported', (tester) async {
      await open(tester);
      rig.serveList(shaders: null);
      await turnOn(tester);
      await ends(tester);
      expect(line(_notSupported), findsOneWidget);
      expect(isOn(tester), isFalse);
      expect(canPress(tester), isFalse);
      await press(tester, inDialog(find.text('Report on GitHub')));
      await settleIo(tester);
      expect(openedUrls.single, contains('uifix11_ddfaa'));
      expect(openedUrls.single, contains('UI+list'));
      expect(openedUrls.single, contains('v1.1'));
    });

    testWidgets('turning it off that fails says so in the corner', (
      tester,
    ) async {
      await tester.runAsync(() => rig.place(uiKept: true));
      write(_ini);
      await open(tester);
      expect(isOn(tester), isTrue);
      await press(tester, toggle);
      await ends(tester);
      expect(isOn(tester), isTrue);
      final card = cards(container).single;
      expect(card.title, "Couldn't save the settings of ReShade");
      expect(
        card.body,
        'The download failed. Check your internet connection and try again.',
      );
      rig.serve();
      await tester.runAsync(() async => card.actions.single.onPressed());
      await ends(tester);
      expect(isOn(tester), isFalse);
      await closeCards(tester, container);
    });

    testWidgets('a window closed meanwhile leaves the end to the corner', (
      tester,
    ) async {
      await open(tester);
      final list = rig.downloads.controlled(ReShadeRig.listFile);
      rig.serveListPage(fileName: 'uifix11_ddfaa.zip');
      await turnOn(tester);
      await until(
        tester,
        () => rig.downloads.transport.requests.isNotEmpty,
        'the download starts',
      );
      await press(tester, line('Done'));
      await settleIo(tester);
      expect(find.byType(AddonSettingsDialog), findsNothing);
      list.addError(const SocketException('gone'));
      unawaited(list.close());
      await ends(tester);
      final failed = cards(container).single;
      expect(failed.title, '“$_offUi” is still off');

      rig
        ..serveList()
        ..serve(keepUi: true);
      await tester.runAsync(() async => failed.actions.single.onPressed());
      await ends(tester);
      expect(cards(container).last.title, '$_offUi is on');
      expect(rig.files()[reShadeLibrary], ReShadeRig.addonBuild);
      await closeCards(tester, container);
    });
  });

  test('a key ReShade can not have changes nothing', () async {
    await container.read(libraryProvider.future);
    expect(
      await setReShadeKey(container, 'windows VK_F11'),
      isA<AddonCancelled>(),
    );
    expect(written(), _ini);
  });

  test(
    'nothing is written into a ReShade that Zenith did not install',
    () async {
      File(rig.library.reShade.path).deleteSync();
      expect(await setReShadeKey(container, 'VK_HOME'), isA<AddonCancelled>());
      expect(written(), _ini);
    },
  );
}
