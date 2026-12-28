import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/models/addon.dart';
import 'package:zenith/screens/addons/addon_card.dart';
import 'package:zenith/screens/addons/addon_setting_parts.dart';
import 'package:zenith/screens/addons/addon_settings_dialog.dart';
import 'package:zenith/screens/components/swatch_button.dart';
import 'package:zenith/screens/components/zenith_switch.dart';
import 'package:zenith/services/addons/addon_catalog.dart';
import 'package:zenith/services/addons/addon_jobs.dart';
import 'package:zenith/services/download/download_job.dart';
import 'package:zenith/services/download/download_queue.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/notifications.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/addon_archives.dart';
import 'support/addons_page_rig.dart';
import 'support/download_queue_rig.dart';
import 'support/localized_harness.dart';
import 'support/temp_library.dart';

const _rabbit = AddonId.rabbitFx;
const _censor = AddonId.censorRemover;
const _hideUid = AddonId.hideUid;
const _viewer = AddonId.agentViewer;

const _cacheFile = 'ShaderCacheSettings.ini';
const _outlinesIni = 'no-outlines.ini';

/// What the board says, which the app takes over word for word.
const _tooOld =
    'This copy of RabbitFX is too old for these settings. Update it to change them.';
const _cacheOff =
    'With the cache off, the game stutters whenever it meets a shader for the first time, every session.';
const _notDownloaded =
    'The download failed, so this is still off. Check your internet connection and try again.';
const _notSupported =
    'Zenith doesn’t support the newest file for this yet, so it can’t be turned on.';
const _running = 'The game is running. Press';

/// The settings of the addons, behind the gear on their cards.
void main() {
  late AddonsPageRig addons;
  late TempLibrary library;

  setUp(() async {
    addons = await AddonsPageRig.create();
    library = addons.library;
  });

  File userIni() => File(p.join(library.root.path, 'd3dx_user.ini'));

  /// Makes every write of [path] fail, since its temporary file can't be made. Undone by calling the answer.
  void Function() block(String path) {
    final inTheWay = Directory('$path.tmp')..createSync();
    return inTheWay.deleteSync;
  }

  String inFolder(AddonId id, String file) =>
      p.join(library.modFolder(addonCatalog[id]!.folderName).path, file);

  Future<void> windowOpens(WidgetTester tester) async {
    await until(
      tester,
      () => find.byType(AddonSettingsDialog).evaluate().isNotEmpty,
      'the window opens',
    );
    await settleIo(tester);
  }

  Future<void> openWindow(WidgetTester tester, AddonId id) async {
    await press(tester, gear(id));
    await windowOpens(tester);
  }

  Future<ProviderContainer> show(
    WidgetTester tester,
    AddonId id, {
    bool on = true,
    AddonSettings settings = const AddonSettings(),
    Map<AddonId, int> fileIds = const {},
    Locale locale = const Locale('en'),
  }) async {
    final container = await addons.open(
      tester,
      installed: {id},
      on: {if (on) id},
      settings: {id: settings},
      fileIds: fileIds,
    );
    await addons.pump(tester, container, locale: locale);
    await openWindow(tester, id);
    return container;
  }

  Finder inDialog(Finder what) =>
      find.descendant(of: find.byType(AddonSettingsDialog), matching: what);
  Finder line(String text) =>
      inDialog(find.textContaining(text, findRichText: true));
  Finder setting(String label) => inDialog(
    find.byWidgetPredicate(
      (w) => w is ZenithSwitch && w.semanticLabel == label,
    ),
  );
  bool isOn(WidgetTester tester, String label) =>
      tester.widget<ZenithSwitch>(setting(label)).value;
  bool canPress(WidgetTester tester, String label) =>
      tester.widget<ZenithSwitch>(setting(label)).onChanged != null;

  Future<void> flip(
    WidgetTester tester,
    ProviderContainer container,
    String label,
  ) async {
    await press(tester, setting(label));
    await until(tester, () => idle(container), 'the setting is saved');
    await tester.pump();
  }

  Future<AddonSettings> recorded(WidgetTester tester, AddonId id) async =>
      (await tester.runAsync(library.addons.read))!.installed[id]!.settings;

  Future<void> close(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleIo(tester);
    expect(find.byType(AddonSettingsDialog), findsNothing);
  }

  group('RabbitFX', () {
    /// RabbitFX as an install leaves it, with the shader cache on.
    void setUpFolder({String censor = '0'}) => addons.folderOf(
      _rabbit,
      files: {
        ...rabbitFxFiles(censor: censor),
        _cacheFile: rabbitFxFiles()['DISABLED/$_cacheFile']!,
      },
    );

    testWidgets('has the words of the design', (tester) async {
      setUpFolder();
      await show(tester, _rabbit);

      expect(inDialog(find.text('RabbitFX settings')), findsOneWidget);
      expect(inDialog(find.text('by caverabbit')), findsOneWidget);
      for (final words in [
        'RabbitFX rewrites each shader the first time the game uses it, which makes the game stutter. '
            'With the cache on it does this once and keeps the result, so later sessions run smoothly.',
        'Zenith turned this on when it set up RabbitFX. Recommended.',
        'Stops characters fading out when the camera gets close. In game, ',
        ' turns it on and off too. Press F10 after it to keep the change.',
        'Changes apply when you start the game, or when you press F10 in game.',
      ]) {
        expect(line(words), findsOneWidget);
      }
      expect(inDialog(find.text(r'\')), findsOneWidget);
      expect(isOn(tester, 'Shader cache'), isTrue);
      expect(isOn(tester, 'Remove censoring'), isFalse);
      expect(line(_cacheOff), findsNothing);
      expect(line(_running), findsNothing);

      await press(tester, inDialog(find.text('Done')));
      await settleIo(tester);
      expect(find.byType(AddonSettingsDialog), findsNothing);
    });

    testWidgets(
      'names Remove censoring in Ukrainian as the clash question does',
      (tester) async {
        setUpFolder();
        await show(tester, _rabbit, locale: const Locale('uk'));
        expect(setting('Прибрати цензуру'), findsOneWidget);
      },
    );

    for (final on in [true, false]) {
      testWidgets(
        'turns its shader cache off and on while it is ${on ? 'on' : 'off'}',
        (tester) async {
          setUpFolder();
          final container = await show(tester, _rabbit, on: on);

          await flip(tester, container, 'Shader cache');
          expect(library.has('RabbitFX', _cacheFile), isFalse);
          expect((await recorded(tester, _rabbit)).shaderCache, isFalse);
          expect(isOn(tester, 'Shader cache'), isFalse);
          expect(line(_cacheOff), findsOneWidget);

          await flip(tester, container, 'Shader cache');
          expect(
            library.read('RabbitFX', _cacheFile),
            library.read('RabbitFX', 'DISABLED/$_cacheFile'),
          );
          expect((await recorded(tester, _rabbit)).shaderCache, isTrue);
          expect(isOn(tester, 'Shader cache'), isTrue);
          expect(line(_cacheOff), findsNothing);
          expect(container.read(addonModsProvider)[_rabbit]!.isActive, on);
          expect(cards(container), isEmpty);
        },
      );
    }

    testWidgets('counts as being written while a setting is saved', (
      tester,
    ) async {
      setUpFolder();
      final container = await show(tester, _rabbit);
      final seen = <(Set<String>, {bool cached})>[];
      container.listen(
        modWritesInProgressProvider,
        (_, writing) => seen.add((
          writing.toSet(),
          cached: File(inFolder(_rabbit, _cacheFile)).existsSync(),
        )),
      );
      await flip(tester, container, 'Shader cache');
      expect(seen, hasLength(2));
      expect(seen.first.$1, {'RabbitFX'});
      expect(seen.first.cached, isTrue);
      expect(seen.last.$1, isEmpty);
      expect(seen.last.cached, isFalse);
    });

    testWidgets(
      'says so when a file can not be read',
      (tester) async {
        setUpFolder();
        userIni().writeAsStringSync('[Constants]\r\n');
        Process.runSync('chmod', ['000', userIni().path]);
        addTearDown(() => Process.runSync('chmod', ['644', userIni().path]));
        await show(tester, _rabbit);
        expect(line("A file couldn't be read or saved."), findsOneWidget);
        expect(canPress(tester, 'Shader cache'), isFalse);
        expect(canPress(tester, 'Remove censoring'), isFalse);
        expect(line(_tooOld), findsNothing);
      },
      skip: Platform.isWindows, // chmod is POSIX-only
    );

    testWidgets('keeps the shader cache when the choice can not be recorded', (
      tester,
    ) async {
      setUpFolder();
      File(
        inFolder(_rabbit, _cacheFile),
      ).writeAsStringSync('; my own\r\n[Rendering]\r\ncache_shaders = 1\r\n');
      final container = await show(tester, _rabbit);
      block(p.join(library.root.path, 'addons.json'));

      await flip(tester, container, 'Shader cache');
      expect(
        library.read('RabbitFX', _cacheFile),
        '; my own\r\n[Rendering]\r\ncache_shaders = 1\r\n',
      );
      expect(isOn(tester, 'Shader cache'), isTrue);
      expect((await recorded(tester, _rabbit)).shaderCache, isTrue);
      expect(
        cards(container).single.title,
        "Couldn't save the settings of RabbitFX",
      );
      await closeCards(tester, container);
    });

    testWidgets('keeps the choice when the file can not be written', (
      tester,
    ) async {
      final container = await show(
        tester,
        _rabbit,
        settings: const AddonSettings(shaderCache: false),
      );
      expect(isOn(tester, 'Shader cache'), isFalse);
      block(inFolder(_rabbit, _cacheFile));

      await flip(tester, container, 'Shader cache');
      expect(library.has('RabbitFX', _cacheFile), isFalse);
      expect(isOn(tester, 'Shader cache'), isFalse);
      expect((await recorded(tester, _rabbit)).shaderCache, isFalse);
      expect(cards(container).single.kind, NotificationKind.error);
      await closeCards(tester, container);
    });

    testWidgets('shows and changes what the game saved about the censoring', (
      tester,
    ) async {
      setUpFolder();
      const other = '[Constants]\r\n\$\\some\\mod = 2\r\n';
      userIni().writeAsStringSync('$other\$\\rabbitfx\\censor = 1\r\n');
      final container = await show(tester, _rabbit);
      final before = library.read('RabbitFX', 'RabbitFX.ini')!;
      expect(isOn(tester, 'Remove censoring'), isTrue);

      await flip(tester, container, 'Remove censoring');
      expect(isOn(tester, 'Remove censoring'), isFalse);
      expect(
        userIni().readAsStringSync(),
        '$other\$\\rabbitfx\\censor = 0\r\n',
      );
      expect(library.read('RabbitFX', 'RabbitFX.ini'), before);

      await flip(tester, container, 'Remove censoring');
      expect(isOn(tester, 'Remove censoring'), isTrue);
      expect(
        userIni().readAsStringSync(),
        '$other\$\\rabbitfx\\censor = 1\r\n',
      );
      expect(
        library.read('RabbitFX', 'RabbitFX.ini'),
        before.replaceFirst(r'$censor = 0', r'$censor = 1'),
      );
      // The other setting isn't touched.
      expect(library.has('RabbitFX', _cacheFile), isTrue);
      expect(cards(container), isEmpty);
    });

    testWidgets('changes only its own file when the game saved nothing', (
      tester,
    ) async {
      setUpFolder();
      userIni().writeAsStringSync('[Constants]\r\n');
      final container = await show(tester, _rabbit);
      await flip(tester, container, 'Remove censoring');
      expect(isOn(tester, 'Remove censoring'), isTrue);
      expect(userIni().readAsStringSync(), '[Constants]\r\n');
      expect(
        library.read('RabbitFX', 'RabbitFX.ini'),
        contains(r'$censor = 1'),
      );
    });

    testWidgets('keeps the censoring when the saved value can not be written', (
      tester,
    ) async {
      setUpFolder();
      userIni().writeAsStringSync(
        '[Constants]\r\n\$\\rabbitfx\\censor = 0\r\n',
      );
      final container = await show(tester, _rabbit);
      final before = library.read('RabbitFX', 'RabbitFX.ini');
      block(userIni().path);

      await flip(tester, container, 'Remove censoring');
      expect(library.read('RabbitFX', 'RabbitFX.ini'), before);
      expect(isOn(tester, 'Remove censoring'), isFalse);
      expect(
        cards(container).single.title,
        "Couldn't save the settings of RabbitFX",
      );
      await closeCards(tester, container);
    });

    testWidgets('leaves the censoring to the game while that runs', (
      tester,
    ) async {
      setUpFolder();
      userIni().writeAsStringSync(
        '[Constants]\r\n\$\\rabbitfx\\censor = 0\r\n',
      );
      final container = await show(tester, _rabbit);
      Future<void> look() async {
        await tester.runAsync(container.read(gameWatchProvider.notifier).look);
        await settleIo(tester);
        await settleIo(tester);
      }

      expect(canPress(tester, 'Remove censoring'), isTrue);
      addons.gameRuns = true;
      await look();
      expect(canPress(tester, 'Remove censoring'), isFalse);
      expect(line(_running), findsOneWidget);
      expect(line(' in game, then F10 to keep the change.'), findsOneWidget);
      expect(line('turns it on and off too'), findsNothing);
      expect(canPress(tester, 'Shader cache'), isTrue);

      // The player pressed the key and then F10, which saves it.
      userIni().writeAsStringSync(
        '[Constants]\r\n\$\\rabbitfx\\censor = 1\r\n',
      );
      addons.gameRuns = false;
      await look();
      expect(canPress(tester, 'Remove censoring'), isTrue);
      expect(isOn(tester, 'Remove censoring'), isTrue);
      expect(line(_running), findsNothing);
    });

    testWidgets('changes nothing when the game started a moment ago', (
      tester,
    ) async {
      setUpFolder();
      final container = await show(tester, _rabbit);
      final before = library.read('RabbitFX', 'RabbitFX.ini');
      addons.gameRuns = true;

      await flip(tester, container, 'Remove censoring');
      expect(library.read('RabbitFX', 'RabbitFX.ini'), before);
      expect(isOn(tester, 'Remove censoring'), isFalse);
      final card = cards(container).single;
      expect(card.body, startsWith(_running));
      expect(card.keycap, r'\');
      await closeCards(tester, container);
    });

    testWidgets('shows what was changed by hand', (tester) async {
      setUpFolder();
      final container = await show(tester, _rabbit);
      File(inFolder(_rabbit, _cacheFile)).deleteSync();
      // As when the window gets focus back.
      await tester.runAsync(container.read(libraryProvider.notifier).rescan);
      await settleIo(tester);
      await settleIo(tester);
      expect(isOn(tester, 'Shader cache'), isFalse);
      expect(line(_cacheOff), findsOneWidget);
    });

    testWidgets('of an older version can not be set up', (tester) async {
      addons.folderOf(
        _rabbit,
        files: rabbitFxFiles()..remove('DISABLED/$_cacheFile'),
      );
      await show(tester, _rabbit);
      expect(line(_tooOld), findsOneWidget);
      expect(canPress(tester, 'Shader cache'), isFalse);
      expect(canPress(tester, 'Remove censoring'), isFalse);
      for (final words in [
        'Zenith turned this on',
        _cacheOff,
        'turns it on and off too',
        'Changes apply',
      ]) {
        expect(line(words), findsNothing);
      }
    });

    testWidgets('can not be set up while it is being written', (tester) async {
      setUpFolder();
      final container = await show(tester, _rabbit);
      container.read(addonWorkProvider.notifier).state = {
        _rabbit: (kind: AddonWorkKind.updating, progress: null),
      };
      await tester.pump();
      expect(canPress(tester, 'Shader cache'), isFalse);
      expect(canPress(tester, 'Remove censoring'), isFalse);
      for (final set in [setShaderCache, setRemoveCensoring]) {
        expect(
          await tester.runAsync(() => set(container, false)),
          isA<AddonCancelled>(),
        );
      }
      expect(library.has('RabbitFX', _cacheFile), isTrue);
    });

    testWidgets('works with the keyboard alone', (tester) async {
      setUpFolder();
      final semantics = tester.ensureSemantics();
      final container = await addons.open(
        tester,
        installed: {_rabbit},
        on: {_rabbit},
      );
      await addons.pump(tester, container);
      // Check now, the switch and the gear.
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await windowOpens(tester);
      expect(find.bySemanticsLabel('Shader cache'), findsWidgets);
      // The close button is first.
      for (var i = 0; i < 2; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      }
      for (final on in [false, true]) {
        await tester.runAsync(
          () => tester.sendKeyEvent(LogicalKeyboardKey.space),
        );
        await until(tester, () => idle(container), 'the setting is saved');
        await tester.pump();
        expect(isOn(tester, 'Shader cache'), on);
      }
      await close(tester);
      // Back on the gear, so the same key opens it again.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await windowOpens(tester);
      semantics.dispose();
    });
  });

  group('No outlines', () {
    const label = 'No outlines';
    const saved = '\$\\no-outlines\\enable';

    void setUpFolder({bool outlines = false}) => addons.folderOf(
      _censor,
      files: {
        ...censorRemoverFiles(),
        if (outlines) _outlinesIni: noOutlinesFiles()[_outlinesIni]!,
      },
    );

    void serveOutlines() {
      addons.page(_censor);
      addons.serve(noOutlinesFile, noOutlinesFiles());
    }

    testWidgets('has the words of the design', (tester) async {
      await show(tester, _censor);
      expect(inDialog(find.text('Censor Remover settings')), findsOneWidget);
      expect(inDialog(find.text('by summersby')), findsOneWidget);
      for (final words in [
        'Removes the black outlines from playable characters. In game, ',
        ' turns them back on and off.',
        'Turning it on downloads a small extra file from the mod’s page.',
        'After a change here, press F10 in game. Turning Censor Remover on or off needs a game restart.',
      ]) {
        expect(line(words), findsOneWidget);
      }
      expect(inDialog(find.text('9')), findsOneWidget);
    });

    for (final on in [true, false]) {
      testWidgets(
        'turns on and off while Censor Remover is ${on ? 'on' : 'off'}',
        (tester) async {
          userIni().writeAsStringSync('[Constants]\r\n$saved = 0\r\n');
          final container = await show(tester, _censor, on: on);
          expect(isOn(tester, label), isFalse);

          serveOutlines();
          await press(tester, setting(label));
          await until(
            tester,
            () => idle(container),
            'it is turned on',
            each: () {
              if (isOn(tester, label)) {
                expect(library.has('Censor Remover', _outlinesIni), isTrue);
              }
            },
          );
          await tester.pump();
          expect(
            library.read('Censor Remover', _outlinesIni),
            noOutlinesFiles()[_outlinesIni],
          );
          expect(isOn(tester, label), isTrue);
          expect((await recorded(tester, _censor)).noOutlines, isTrue);
          expect(userIni().readAsStringSync(), '[Constants]\r\n$saved = 1\r\n');
          expect(line('Turning it on downloads'), findsNothing);
          expect(
            container.read(downloadQueueProvider).single.outcome,
            JobOutcome.addonInstalled,
          );

          void saysNoDownload() => expect(line('Downloading…'), findsNothing);
          await press(tester, setting(label));
          saysNoDownload();
          await until(
            tester,
            () => idle(container),
            'it is turned off',
            each: saysNoDownload,
          );
          await tester.pump();
          expect(library.has('Censor Remover', _outlinesIni), isFalse);
          expect(isOn(tester, label), isFalse);
          expect((await recorded(tester, _censor)).noOutlines, isFalse);
          expect(container.read(addonModsProvider)[_censor]!.isActive, on);
          // The window shows how it went.
          expect(cards(container), isEmpty);
        },
      );
    }

    testWidgets('turns on while the game runs, which keeps its own value', (
      tester,
    ) async {
      userIni().writeAsStringSync('[Constants]\r\n$saved = 0\r\n');
      final container = await show(tester, _censor);
      addons.gameRuns = true;
      serveOutlines();
      await flip(tester, container, label);
      expect(isOn(tester, label), isTrue);
      expect(userIni().readAsStringSync(), '[Constants]\r\n$saved = 0\r\n');
      expect(cards(container), isEmpty);
    });

    testWidgets('stays off when the choice can not be recorded', (
      tester,
    ) async {
      final container = await show(tester, _censor);
      block(p.join(library.root.path, 'addons.json'));
      serveOutlines();
      await flip(tester, container, label);
      expect(library.has('Censor Remover', _outlinesIni), isFalse);
      expect(isOn(tester, label), isFalse);
      expect(cards(container).single.kind, NotificationKind.error);
      await closeCards(tester, container);
    });

    testWidgets('that fails to download says so, and tries again', (
      tester,
    ) async {
      final container = await show(tester, _censor);
      addons.offline(_censor);
      await flip(tester, container, label);
      expect(isOn(tester, label), isFalse);
      expect(canPress(tester, label), isTrue);
      expect(line(_notDownloaded), findsOneWidget);
      expect(cards(container), isEmpty);

      addons.page(_censor);
      addons.rig.transport.enqueueError(
        DownloadQueueRig.urlFor(noOutlinesFile),
        const SocketException('gone'),
      );
      await press(tester, inDialog(find.text('Try again')));
      await until(tester, () => idle(container), 'it fails again');
      await tester.pump();
      expect(line(_notDownloaded), findsOneWidget);

      serveOutlines();
      await press(tester, inDialog(find.text('Try again')));
      await until(tester, () => idle(container), 'it is on');
      await tester.pump();
      expect(isOn(tester, label), isTrue);
      expect(line(_notDownloaded), findsNothing);
      // Nothing of it is on the card, whose update has nothing to do with it.
      expect(text(_censor, 'didn’t download'), findsNothing);
    });

    testWidgets('of a file Zenith does not know can not be turned on', (
      tester,
    ) async {
      final container = await show(tester, _censor, fileIds: {_censor: 10});
      addons.page(_censor);
      addons.serve(noOutlinesFile, {'Changed.ini': 'x'});
      await flip(tester, container, label);
      expect(isOn(tester, label), isFalse);
      expect(canPress(tester, label), isFalse);
      expect(line(_notSupported), findsOneWidget);
      expect(library.has('Censor Remover', _outlinesIni), isFalse);

      await press(tester, inDialog(find.text('Report on GitHub')));
      await settleIo(tester);
      final Uri(:queryParameters) = Uri.parse(addons.opened.single);
      expect(queryParameters['title'], contains('No Outlines'));
      expect(queryParameters['body'], contains('Changed.ini'));

      // Censor Remover itself can still be updated, since the setting is off.
      await close(tester);
      expect(button(_censor, 'Update'), findsOneWidget);

      // The next look at it may find a newer file.
      await openWindow(tester, _censor);
      expect(canPress(tester, label), isTrue);
      expect(line(_notSupported), findsNothing);
    });

    testWidgets('shows its download, also when the window is opened again', (
      tester,
    ) async {
      final container = await show(tester, _censor);
      addons.page(_censor);
      final bytes = addons.zipped(noOutlinesFiles());
      final download = addons.rig.controlled(noOutlinesFile);
      await press(tester, setting(label));
      await until(
        tester,
        () => container.read(downloadQueueProvider).isNotEmpty,
        'the download starts',
      );
      expect(line('Downloading…'), findsOneWidget);
      expect(isOn(tester, label), isFalse);
      expect(canPress(tester, label), isFalse);

      await close(tester);
      expect(text(_censor, 'Saving…'), findsOneWidget);
      expect(toggle(_censor), findsOneWidget);
      await openWindow(tester, _censor);
      expect(line('Downloading…'), findsOneWidget);
      expect(canPress(tester, label), isFalse);

      await tester.runAsync(() async {
        download.add(bytes);
        await download.close();
      });
      await until(tester, () => idle(container), 'it is on');
      await tester.pump();
      expect(isOn(tester, label), isTrue);
      expect(canPress(tester, label), isTrue);
      expect(cards(container), isEmpty);
    });

    testWidgets('that is cancelled in Downloads stays off with nothing said', (
      tester,
    ) async {
      final container = await show(tester, _censor);
      addons.page(_censor);
      addons.rig.controlled(noOutlinesFile);
      await press(tester, setting(label));
      await until(
        tester,
        () => container.read(downloadQueueProvider).isNotEmpty,
        'the download starts',
      );
      await tester.runAsync(
        () async => container
            .read(downloadQueueProvider.notifier)
            .cancel(container.read(downloadQueueProvider).single.seq),
      );
      await until(tester, () => idle(container), 'it ends');
      await tester.pump();
      expect(isOn(tester, label), isFalse);
      expect(canPress(tester, label), isTrue);
      expect(line(_notDownloaded), findsNothing);
      expect(cards(container), isEmpty);
    });

    /// Presses the switch and closes the window while the page is still being read.
    Future<void> pressAndLeave(WidgetTester tester) async {
      await tester.runAsync(() async {
        await tester.tap(setting(label));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      });
      await tester.pump();
    }

    testWidgets('that ends after the window closed says how', (tester) async {
      final container = await show(tester, _censor);
      addons.offline(_censor);
      await pressAndLeave(tester);
      await until(tester, () => cards(container).isNotEmpty, 'it fails');
      await settleIo(tester);
      expect(find.byType(AddonSettingsDialog), findsNothing);
      expect(find.text('No outlines is still off'), findsOneWidget);

      serveOutlines();
      await press(tester, find.text('Try again'));
      await until(
        tester,
        () => cards(container).any((c) => c.kind == NotificationKind.done),
        'it is on',
      );
      final done = cards(container).last;
      expect((done.title, done.body), ('No outlines is on', 'Censor Remover'));
      await closeCards(tester, container);

      // Nothing of the failure is left in the window.
      await openWindow(tester, _censor);
      expect(isOn(tester, label), isTrue);
      expect(line(_notDownloaded), findsNothing);
    });

    testWidgets('that ends after the window closed names F10 in game', (
      tester,
    ) async {
      final container = await show(tester, _censor);
      addons.gameRuns = true;
      serveOutlines();
      await pressAndLeave(tester);
      await until(tester, () => cards(container).isNotEmpty, 'it is on');
      final card = cards(container).single;
      expect((card.title, card.keycap), ('No outlines is on', 'F10'));
      await closeCards(tester, container);
    });

    testWidgets(
      'that is not supported after the window closed offers a report',
      (tester) async {
        final container = await show(tester, _censor);
        addons.page(_censor);
        addons.serve(noOutlinesFile, {'Changed.ini': 'x'});
        await pressAndLeave(tester);
        await until(tester, () => cards(container).isNotEmpty, 'it fails');
        expect(
          cards(container).single.actions.single.label,
          'Report on GitHub',
        );
        await closeCards(tester, container);
      },
    );

    for (final (turnsOff, how) in [
      (true, 'turned off'),
      (false, 'turned on again'),
    ]) {
      testWidgets('$how makes the card offer the update it held back', (
        tester,
      ) async {
        setUpFolder(outlines: true);
        final container = await show(
          tester,
          _censor,
          settings: const AddonSettings(noOutlines: true),
          fileIds: {_censor: 10},
        );
        container.read(addonTroubleProvider.notifier).state = {
          _censor: const AddonRefused(['no_outlines.zip'], noOutlines: true),
        };
        await tester.pump();
        expect(text(_censor, 'the newest No Outlines yet'), findsOneWidget);
        expect(button(_censor, 'Update'), findsNothing);

        if (!turnsOff) {
          File(inFolder(_censor, _outlinesIni)).deleteSync();
          await tester.runAsync(
            container.read(libraryProvider.notifier).rescan,
          );
          await settleIo(tester);
          serveOutlines();
        }
        await flip(tester, container, label);
        expect(isOn(tester, label), !turnsOff);
        expect(text(_censor, 'the newest No Outlines yet'), findsNothing);
        expect(button(_censor, 'Update'), findsOneWidget);
      });
    }

    testWidgets('that can not be turned off leaves the card as it was', (
      tester,
    ) async {
      setUpFolder(outlines: true);
      final container = await show(
        tester,
        _censor,
        settings: const AddonSettings(noOutlines: true),
        fileIds: {_censor: 10},
      );
      container.read(addonTroubleProvider.notifier).state = {
        _censor: const AddonRefused(['no_outlines.zip'], noOutlines: true),
      };
      final before = library.read('Censor Remover', _outlinesIni);
      block(p.join(library.root.path, 'addons.json'));
      await flip(tester, container, label);
      expect(library.read('Censor Remover', _outlinesIni), before);
      expect(isOn(tester, label), isTrue);
      expect(text(_censor, 'the newest No Outlines yet'), findsOneWidget);
      await closeCards(tester, container);
    });

    testWidgets('of a Censor Remover of another shape can not be set', (
      tester,
    ) async {
      addons.folderOf(_censor, files: {'README.txt': 'x'});
      await show(tester, _censor);
      expect(
        line('This copy of Censor Remover is too old for these settings.'),
        findsOneWidget,
      );
      expect(canPress(tester, label), isFalse);
      expect(line('Turning it on downloads'), findsNothing);
    });
  });

  String config(AddonId id) =>
      library.read(addonCatalog[id]!.folderName, 'Config.ini')!;

  /// Runs [action], which starts a write, and waits until everything it started is saved.
  Future<void> saves(
    WidgetTester tester,
    ProviderContainer container,
    Future<void> Function() action, {
    void Function()? each,
  }) async {
    await tester.runAsync(() async {
      await action();
      await Future<void>.delayed(const Duration(milliseconds: 5));
    });
    await until(
      tester,
      () => idle(container),
      'the setting is saved',
      each: each,
    );
    await tester.pump();
  }

  group('HideUID', () {
    const switches = {
      HideUidPart.corner: 'UID in the corner',
      HideUidPart.profile: 'UID on your profile',
      HideUidPart.photo: 'UID on photos',
      HideUidPart.photoName: 'Name on photos',
      HideUidPart.interKnot: 'UID in the Inter-Knot',
      HideUidPart.network: 'Network status bars',
      HideUidPart.afterF6: 'Keep hiding after F6',
    };
    Set<HideUidPart> shown(WidgetTester tester) => {
      for (final MapEntry(key: part, value: label) in switches.entries)
        if (isOn(tester, label)) part,
    };

    testWidgets('has the words of the design, and shows what the file has', (
      tester,
    ) async {
      addons.folderOf(
        _hideUid,
        files: hideUidFiles(hides: r'$profile | $photoName'),
      );
      await show(tester, _hideUid);

      for (final words in [
        'HideUID settings',
        'by Satan1c',
        'HIDE',
        'F6 turns your mods off in game. With this on, HideUID keeps working.',
        'Changes apply when you start the game, or when you press F10 in game.',
      ]) {
        expect(line(words), findsOneWidget, reason: words);
      }
      expect([
        for (final toggle in tester.widgetList<ZenithSwitch>(
          inDialog(find.byType(ZenithSwitch)),
        ))
          toggle.semanticLabel,
      ], switches.values);
      expect(shown(tester), {HideUidPart.profile, HideUidPart.photoName});
    });

    for (final running in [false, true]) {
      testWidgets(
        'changes each part ${running ? 'while the game runs' : 'with the game closed'}',
        (tester) async {
          addons.gameRuns = running;
          final container = await show(tester, _hideUid);
          await tester.runAsync(
            container.read(gameWatchProvider.notifier).look,
          );
          await settleIo(tester);
          final scans = container.read(libraryScansProvider);
          var hides = const AddonSettings().hides;
          expect(shown(tester), hides);

          for (final MapEntry(key: part, value: label) in switches.entries) {
            hides = hides.contains(part)
                ? hides.difference({part})
                : {...hides, part};
            await flip(tester, container, label);
            expect(shown(tester), hides, reason: label);
            expect((await recorded(tester, _hideUid)).hides, hides);
          }
          expect(
            config(_hideUid),
            hideUidFiles(
              hides: r'$all & ~($profile | $ping | $cornerUid | $photo | $interknot | $ignoreGlobalDisable)',
              version: '7.10',
            )['Config.ini'],
          );
          expect(container.read(libraryScansProvider), scans);
          expect(cards(container), isEmpty);
        },
      );
    }

    testWidgets('saves switches that are pressed right after each other', (
      tester,
    ) async {
      final container = await show(tester, _hideUid);
      await saves(
        tester,
        container,
        () async {
          await tester.tap(setting('UID in the corner'));
          await tester.tap(setting('Name on photos'));
          await tester.tap(setting('Keep hiding after F6'));
          await tester.tap(inDialog(find.text('Done')));
        },
        each: () {
          if (find.byType(AddonSettingsDialog).evaluate().isEmpty) return;
          for (final label in switches.values) {
            expect(canPress(tester, label), isTrue, reason: 'it flickered');
          }
          expect(toggle(_hideUid), findsOneWidget);
          expect(gear(_hideUid), findsOneWidget);
        },
      );
      await settleIo(tester);
      expect(find.byType(AddonSettingsDialog), findsNothing);
      const hides = {
        HideUidPart.profile,
        HideUidPart.network,
        HideUidPart.photo,
        HideUidPart.photoName,
        HideUidPart.interKnot,
      };
      expect((await recorded(tester, _hideUid)).hides, hides);
      expect(
        config(_hideUid),
        contains(r'= $all & ~($cornerUid | $ignoreGlobalDisable)'),
      );
      await openWindow(tester, _hideUid);
      expect(shown(tester), hides);
    });

    testWidgets('keeps its files and the record when a write fails', (
      tester,
    ) async {
      final container = await show(tester, _hideUid);
      final before = config(_hideUid);
      block(inFolder(_hideUid, 'Config.ini'));

      await flip(tester, container, 'UID in the corner');
      expect(config(_hideUid), before);
      expect(
        (await recorded(tester, _hideUid)).hides,
        const AddonSettings().hides,
      );
      expect(isOn(tester, 'UID in the corner'), isTrue);
      expect(
        cards(container).single.title,
        "Couldn't save the settings of HideUID",
      );
      await closeCards(tester, container);
    });

    testWidgets('of an older version can not be set up', (tester) async {
      addons.folderOf(_hideUid, files: oldHideUidFiles());
      await show(tester, _hideUid);
      expect(
        line(
          'This copy of HideUID is too old for these settings. Update it to change them.',
        ),
        findsOneWidget,
      );
      expect(shown(tester), isEmpty);
      for (final label in switches.values) {
        expect(canPress(tester, label), isFalse, reason: label);
      }
      expect(line('Changes apply'), findsNothing);
    });

    testWidgets('can not be set up while it is updated', (tester) async {
      final container = await show(tester, _hideUid);
      container.read(addonWorkProvider.notifier).state = {
        _hideUid: (kind: AddonWorkKind.updating, progress: null),
      };
      await tester.pump();
      for (final label in switches.values) {
        expect(canPress(tester, label), isFalse, reason: label);
      }
      expect(shown(tester), const AddonSettings().hides);
    });
  });

  group('Agent Viewer', () {
    const move = 'Movement speed';
    const turn = 'Rotation speed';
    const colours = {
      'Green': 0x22FF00,
      'Blue': 0x0000FF,
      'Magenta': 0xFF00FF,
      'Black': 0x000000,
      'White': 0xFFFFFF,
    };

    Finder swatch(String name) => inDialog(
      find.byWidgetPredicate((w) => w is SwatchButton && w.label == name),
    );
    Finder field() => inDialog(find.byType(TextField));
    Finder slider(String label) => inDialog(
      find.byWidgetPredicate((w) => w is Slider && w.label == label),
    );
    Finder inRow(String label, Finder what) => find.descendant(
      of: find.ancestor(of: slider(label), matching: find.byType(SettingCard)),
      matching: what,
    );
    Finder reset(String label) =>
        inRow(label, find.widgetWithText(TextButton, 'Reset')).hitTestable();

    String code(WidgetTester tester) =>
        tester.widget<TextField>(field()).controller!.text;
    double at(WidgetTester tester, String label) =>
        tester.widget<Slider>(slider(label)).value;
    List<String> picked(WidgetTester tester) => [
      for (final swatch in tester.widgetList<SwatchButton>(
        inDialog(find.byType(SwatchButton)),
      ))
        if (swatch.selected) swatch.label,
    ];

    /// The middle of a step of the slider.
    Offset stepOf(WidgetTester tester, String label, int step) {
      final box = tester.getRect(slider(label));
      return Offset(box.left + 7 + (box.width - 14) * step / 7, box.center.dy);
    }

    Map<String, String> files({
      (int, int, int) colour = (34, 255, 0),
      String moveSpeed = '0.3',
      String turnSpeed = '1.0',
    }) => agentViewerFiles(
      version: '7.10',
      colour: colour,
      moveSpeed: moveSpeed,
      turnSpeed: turnSpeed,
    );

    testWidgets('has the words of the design', (tester) async {
      await show(tester, _viewer);
      for (final words in [
        'Agent Viewer settings',
        'by HelpMeHelpYou',
        'Green screen colour',
        ' turns the green screen on and off.',
        move,
        'How fast an agent moves.',
        turn,
        'How fast an agent turns.',
        'Changes apply when you start the game, or when you press F10 in game.',
      ]) {
        expect(line(words), findsOneWidget, reason: words);
      }
      expect(inDialog(find.text('Ctrl G')), findsOneWidget);
      final typed = find.descendant(
        of: field(),
        matching: find.byType(EditableText),
      );
      expect(
        tester.getCenter(typed).dy,
        closeTo(tester.getCenter(swatch('Green')).dy, 0.5),
      );
      expect(inDialog(find.text('1×')), findsNWidgets(2));
      expect(picked(tester), ['Green']);
      expect(code(tester), '#22FF00');
      expect((at(tester, move), at(tester, turn)), (3, 3));
      expect(reset(move), findsNothing);
      expect(reset(turn), findsNothing);
    });

    testWidgets('writes the colour of a swatch, also while the game runs', (
      tester,
    ) async {
      addons.gameRuns = true;
      final container = await show(tester, _viewer);
      final scans = container.read(libraryScansProvider);
      for (final MapEntry(key: name, value: colour)
          in colours.entries.toList().reversed) {
        await saves(tester, container, () => tester.tap(swatch(name)));
        expect(picked(tester), [name]);
        expect(
          code(tester),
          '#${colour.toRadixString(16).padLeft(6, '0').toUpperCase()}',
        );
        expect(
          config(_viewer),
          files(
            colour: (colour >> 16, colour >> 8 & 0xFF, colour & 0xFF),
          )['Config.ini'],
        );
        expect((await recorded(tester, _viewer)).greenScreen, colour);
      }
      expect(container.read(libraryScansProvider), scans);
      expect(cards(container), isEmpty);
    });

    for (final leaves in [false, true]) {
      testWidgets(
        'reads a typed colour ${leaves ? 'when the field is left' : 'on Enter'}',
        (tester) async {
          final container = await show(tester, _viewer);
          final writes = <Object?>[];
          container.listen(
            modWritesStartedProvider,
            (_, now) => writes.add(now),
          );
          Future<void> type(String typed) async {
            await tester.enterText(field(), typed);
            await tester.pump();
            await saves(
              tester,
              container,
              () => leaves
                  ? tester.sendKeyEvent(LogicalKeyboardKey.tab)
                  : tester.testTextInput.receiveAction(TextInputAction.done),
            );
            expect(
              tester.widget<TextField>(field()).focusNode!.hasFocus,
              !leaves,
            );
          }

          for (final typed in ['#0a', 'green', '', '#22ff00', '2F0']) {
            await type(typed);
            expect(code(tester), '#22FF00', reason: typed);
            expect(picked(tester), ['Green']);
          }
          expect(writes, isEmpty);

          for (final (typed, colour, shown, name) in [
            ('#0af', (0, 170, 255), '#00AAFF', null),
            ('#0000ff', (0, 0, 255), '#0000FF', 'Blue'),
            (' 00aaFF', (0, 170, 255), '#00AAFF', null),
          ]) {
            await type(typed);
            expect(code(tester), shown, reason: typed);
            expect(picked(tester), [?name]);
            expect(config(_viewer), files(colour: colour)['Config.ini']);
            final (_, green, blue) = colour;
            expect(
              (await recorded(tester, _viewer)).greenScreen,
              green << 8 | blue,
            );
          }
          expect(writes, hasLength(3));
        },
      );
    }

    testWidgets('saves a typed colour when Done is pressed', (tester) async {
      final container = await show(tester, _viewer);
      await tester.enterText(field(), '#0af');
      await tester.pump();
      await saves(
        tester,
        container,
        () => tester.tap(inDialog(find.text('Done'))),
      );
      await settleIo(tester);
      expect(find.byType(AddonSettingsDialog), findsNothing);
      expect((await recorded(tester, _viewer)).greenScreen, 0x00AAFF);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('puts the colour back when it can not be written', (
      tester,
    ) async {
      final container = await show(tester, _viewer);
      block(inFolder(_viewer, 'Config.ini'));
      await tester.enterText(field(), '#0af');
      await tester.pump();
      await saves(
        tester,
        container,
        () => tester.testTextInput.receiveAction(TextInputAction.done),
      );
      expect(code(tester), '#22FF00');
      expect(config(_viewer), files()['Config.ini']);
      expect((await recorded(tester, _viewer)).greenScreen, 0x22FF00);
      expect(
        cards(container).single.title,
        "Couldn't save the settings of Agent Viewer",
      );
      await closeCards(tester, container);
    });

    for (final (label, author, written) in [
      (move, 0.3, '0.9'),
      (turn, 1.0, '3'),
    ]) {
      testWidgets('writes $label once, when the slider is let go', (
        tester,
      ) async {
        final container = await show(tester, _viewer);
        final file = File(inFolder(_viewer, 'Config.ini'));
        final before = file.readAsStringSync();
        final writes = <int>[];
        container.listen(
          modWritesStartedProvider,
          (_, now) => writes.add(now[addonCatalog[_viewer]!.folderName]!),
        );

        final finger = await tester.startGesture(stepOf(tester, label, 3));
        for (final step in [4, 5, 7, 6]) {
          await finger.moveTo(stepOf(tester, label, step));
          await tester.pump();
        }
        expect(at(tester, label), 6);
        expect(inRow(label, find.text('3×')), findsOneWidget);
        await settleIo(tester);
        expect(writes, isEmpty);
        expect(file.readAsStringSync(), before);

        // Looked at before the save can end. The finger lifts in runAsync, so the save runs on the real clock.
        await tester.runAsync(finger.up);
        await tester.pump();
        expect(at(tester, label), 6, reason: 'the slider jumped back');
        await saves(tester, container, () async {});
        expect(writes, hasLength(1));
        expect(at(tester, label), 6);
        expect(inRow(label, find.text('3×')), findsOneWidget);
        expect(
          file.readAsStringSync(),
          files(
            moveSpeed: label == move ? written : '0.3',
            turnSpeed: label == turn ? written : '1.0',
          )['Config.ini'],
        );
        final settings = await recorded(tester, _viewer);
        expect(
          label == move ? settings.moveSpeed : settings.turnSpeed,
          closeTo(author * 3, 1e-9),
        );

        // The author's value goes back, and the focus goes to the slider.
        tester.widget<Slider>(slider(label)).focusNode!.unfocus();
        await tester.pump();
        await saves(tester, container, () => tester.tap(reset(label)));
        expect(at(tester, label), 3);
        expect(reset(label), findsNothing);
        expect(
          tester.widget<Slider>(slider(label)).focusNode!.hasFocus,
          isTrue,
        );
        expect(
          file.readAsStringSync(),
          files(turnSpeed: label == turn ? '1' : '1.0')['Config.ini'],
        );
      });
    }

    testWidgets('shows a speed between two steps, and any other colour', (
      tester,
    ) async {
      addons.folderOf(
        _viewer,
        files: files(colour: (255, 138, 0), moveSpeed: '0.5', turnSpeed: '9'),
      );
      final container = await show(tester, _viewer);
      expect(inRow(move, find.text('1.67×')), findsOneWidget);
      expect(at(tester, move), 4);
      expect(inRow(turn, find.text('9×')), findsOneWidget);
      expect(at(tester, turn), 7);
      expect(picked(tester), isEmpty);
      expect(code(tester), '#FF8A00');

      // A press on the thumb that moves nothing leaves the value alone.
      await saves(
        tester,
        container,
        () => tester.tapAt(stepOf(tester, move, 4)),
      );
      expect(inRow(move, find.text('1.67×')), findsOneWidget);
      expect(config(_viewer), contains(r'$stepSizePos = 0.5'));

      // The text beside it keeps its room when Reset goes.
      final text = tester.getRect(inRow(move, find.byType(SettingText)));
      await saves(tester, container, () => tester.tap(reset(move)));
      expect(config(_viewer), contains(r'$stepSizePos = 0.3'));
      expect(reset(move), findsNothing);
      expect(tester.getRect(inRow(move, find.byType(SettingText))), text);
    });

    testWidgets('works with the keyboard and a screen reader', (tester) async {
      final semantics = tester.ensureSemantics();
      final container = await show(tester, _viewer);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Magenta')),
        isSemantics(
          label: 'Magenta',
          isButton: true,
          isEnabled: true,
          isSelected: false,
          isFocusable: true,
          hasTapAction: true,
        ),
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('Green')),
        isSemantics(label: 'Green', isSelected: true),
      );
      expect(
        find.bySemanticsLabel('Green screen colour as a code'),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel(move).last),
        isSemantics(
          label: move,
          isSlider: true,
          value: '1×',
          increasedValue: '1.5×',
          decreasedValue: '0.75×',
        ),
      );
      expect(find.bySemanticsLabel('Reset movement speed'), findsNothing);

      tester.widget<Slider>(slider(move)).focusNode!.requestFocus();
      await tester.pump();
      for (final (key, speed) in [
        (LogicalKeyboardKey.arrowRight, '0.45'),
        (LogicalKeyboardKey.arrowRight, '0.6'),
        (LogicalKeyboardKey.arrowLeft, '0.45'),
      ]) {
        await saves(tester, container, () => tester.sendKeyEvent(key));
        expect(config(_viewer), files(moveSpeed: speed)['Config.ini']);
      }
      expect(find.bySemanticsLabel('Reset movement speed'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('of another version can not be set up', (tester) async {
      addons.folderOf(
        _viewer,
        files: files(moveSpeed: '0.6')..remove('KeyBindings.ini'),
      );
      await show(tester, _viewer);
      expect(
        line(
          'This copy of Agent Viewer is too old for these settings. Update it to change them.',
        ),
        findsOneWidget,
      );
      expect(line('Changes apply'), findsNothing);
      expect(picked(tester), ['Green']);
      expect(inDialog(find.text('1×')), findsNWidgets(2));
      expect(reset(move), findsNothing);
      expect(tester.widget<TextField>(field()).enabled, isFalse);
      for (final name in colours.keys) {
        expect(tester.widget<SwatchButton>(swatch(name)).onTap, isNull);
      }
      for (final label in [move, turn]) {
        expect(tester.widget<Slider>(slider(label)).onChanged, isNull);
      }
    });
  });

  testWidgets('a held key opens one window', (tester) async {
    final container = await addons.open(tester, installed: {_rabbit});
    await addons.pump(tester, container);
    final open = tester
        .widget<IconButton>(find.byKey(AddonCard.gearKey))
        .onPressed!;
    open();
    open();
    await windowOpens(tester);
    expect(find.byType(AddonSettingsDialog), findsOneWidget);
  });
}
