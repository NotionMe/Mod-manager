import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RendererBinding;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/core/app_theme.dart';
import 'package:mod_manager_flutter/core/button_feedback.dart' show ButtonFocusRing;
import 'package:mod_manager_flutter/core/palette.dart';
import 'package:mod_manager_flutter/l10n/app_localizations.dart';
import 'package:mod_manager_flutter/main.dart' show AppHome, CloseWaitsForWrites;
import 'package:mod_manager_flutter/screens/components/character_tile.dart';
import 'package:mod_manager_flutter/screens/components/progress_track.dart';
import 'package:mod_manager_flutter/screens/components/zenith_switch.dart';
import 'package:mod_manager_flutter/screens/first_run/first_run_flow.dart';
import 'package:mod_manager_flutter/screens/first_run/first_run_frame.dart';
import 'package:mod_manager_flutter/screens/first_run/first_run_hero.dart';
import 'package:mod_manager_flutter/screens/first_run/first_run_screen.dart';
import 'package:mod_manager_flutter/screens/components/settings/settings_widgets.dart' show SettingsSelect;
import 'package:mod_manager_flutter/screens/first_run/library_step.dart';
import 'package:mod_manager_flutter/screens/first_run/welcome_step.dart';
import 'package:mod_manager_flutter/services/bring_in.dart';
import 'package:mod_manager_flutter/services/library_folder.dart';
import 'package:mod_manager_flutter/services/api_service.dart' show LibraryOverlapsLinksFolder;
import 'package:mod_manager_flutter/services/mod_manager_service.dart' show LibraryOverlap;
import 'package:mod_manager_flutter/utils/dev_sandbox.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/all_mods_harness.dart' show loadDisplayFont, loadTableFonts;
import 'support/fake_first_run.dart';
import 'support/localized_harness.dart';
import 'support/test_container.dart';

/// Welcome, Pick a library folder and Bring in mods you already have, from the side the user sees, and the app opening
/// the setup on first run.
void main() {
  const zzmiPath = '/home/al/Games/XXMI Launcher/ZZMI';
  const library = '/home/al/ZZZ Mods';
  final install = zzmiInstall(zzmiPath, lastUsed: firstRunNow.subtract(const Duration(hours: 2)));
  final builds = [protonBuild('GE-Proton10-15'), protonBuild('dwproton-11.0-5')];

  var completed = 0;
  setUp(() => completed = 0);

  /// The setup at step 1, or on its opening screen with [hero]. [still] false lets it move; [settle] false stops on
  /// its first frame.
  Future<void> pumpSetup(
    WidgetTester tester,
    FirstRunSeams seams, {
    ProviderContainer? container,
    bool hero = false,
    bool still = true,
    bool settle = true,
    Size size = const Size(1440, 900),
  }) async {
    await loadTableFonts(tester);
    await loadDisplayFont(tester);
    final screen = FirstRunScreen(onComplete: () => completed++, seams: seams);
    await pumpLocalized(
      tester,
      still ? stillMotion(screen) : screen,
      surfaceSize: size,
      container: container,
      settle: settle,
    );
    expectBuilt(FirstRunScreen);
    if (hero) return;
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
  }

  Finder primary() => find.byType(FilledButton);
  bool primaryEnabled(WidgetTester tester) => tester.widget<FilledButton>(primary()).onPressed != null;
  String primaryLabel(WidgetTester tester) =>
      tester.widgetList<Text>(find.descendant(of: primary(), matching: find.byType(Text))).first.data!;

  Future<void> press(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> pressText(WidgetTester tester, String text) => press(tester, find.text(text));

  /// Welcome, Find ZZMI and on Linux Set up launching, continued past.
  Future<void> toLibrary(WidgetTester tester, {bool linux = false}) async {
    await press(tester, primary());
    await press(tester, primary());
    if (linux) await press(tester, primary());
    expect(find.text('Where should your mods live?'), findsOneWidget);
  }

  FakeFirstRunPlatform windows() => FakeFirstRunPlatform(installs: [install], throughWine: false);

  ZenithPalette palette(WidgetTester tester) => ZenithPalette.of(tester.element(find.byType(FirstRunScreen)));

  group('the opening screen', () {
    testWidgets('comes first, with no step list, and counts the steps that follow', (tester) async {
      await pumpSetup(tester, fakeSeams(windows()), hero: true);
      expect(find.byType(FirstRunHero), findsOneWidget);
      expect(find.byType(FirstRunFrame), findsNothing, reason: 'not a step: no panel and no step list');
      expect(find.text('ZENITH'), findsOneWidget);
      expect(find.text('DRESS UP NEW ERIDU.'), findsOneWidget);
      expect(
        find.text(
          'Every outfit you’ve ever downloaded, one switch away. Flip it on and it’s in the game; '
          'flip it off and it’s gone, files untouched.',
        ),
        findsOneWidget,
      );
      expect(find.text('4 STEPS · ABOUT A MINUTE'), findsOneWidget);
      expect(find.text('Back'), findsNothing);
      expect(
        tester.widgetList<CharacterTile>(find.byType(CharacterTile)).map((t) => t.groupId),
        ['anby', 'nicole', 'burnice', 'ellen', 'jane', 'miyabi', 'yanagi'],
      );
    });

    testWidgets('counts five steps on Linux', (tester) async {
      await pumpSetup(tester, fakeSeams(FakeFirstRunPlatform(installs: [install], runners: builds)), hero: true);
      expect(find.text('5 STEPS · ABOUT A MINUTE'), findsOneWidget);
      await pressText(tester, 'Get started');
      expect(find.text('STEP 1 OF 5'), findsOneWidget);
    });

    testWidgets('Get started goes to step 1, and its Back comes back here', (tester) async {
      await pumpSetup(tester, fakeSeams(windows()), hero: true);
      await pressText(tester, 'Get started');
      expect(find.text('Here’s what you’re getting'), findsOneWidget);
      expect(find.byType(FirstRunHero), findsNothing);

      await pressText(tester, 'Back');
      expect(find.byType(FirstRunHero), findsOneWidget);
      expect(find.text('DRESS UP NEW ERIDU.'), findsOneWidget);
    });
  });

  group('the opening screen moving', () {
    const agents = ['anby', 'nicole', 'burnice', 'ellen', 'jane', 'miyabi', 'yanagi'];
    Finder card(String id) => find.byWidgetPredicate((w) => w is CharacterTile && w.groupId == id);
    double opacityOf(WidgetTester tester, String id) =>
        tester.widget<Opacity>(find.ancestor(of: card(id), matching: find.byType(Opacity)).first).opacity;
    Offset at(WidgetTester tester, String id) => tester.getTopLeft(card(id));
    Finder getStarted() => find.byWidgetPredicate((w) => w is FilledButton);

    Future<TestGesture> mouseAt(WidgetTester tester, Offset location) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: location);
      addTearDown(mouse.removePointer);
      return mouse;
    }

    testWidgets('the cards deal in left to right, each rising 160px into place, and only the first time', (tester) async {
      await pumpSetup(tester, fakeSeams(windows()), hero: true, still: false, settle: false);
      await tester.pump();
      final start = {for (final id in agents) id: at(tester, id)};
      for (final id in agents) {
        expect(opacityOf(tester, id), 0, reason: '$id waits for its turn unseen');
      }

      // Anby's turn starts at 150 ms, Yanagi's at 570 ms.
      await tester.pump(const Duration(milliseconds: 400));
      expect(opacityOf(tester, 'anby'), greaterThan(0));
      expect(at(tester, 'anby').dy, lessThan(start['anby']!.dy));
      expect(opacityOf(tester, 'yanagi'), 0);
      expect(at(tester, 'yanagi'), start['yanagi']);

      // The last card's 0.8 s ends at 1370 ms.
      await tester.pump(const Duration(milliseconds: 970));
      final placed = {for (final id in agents) id: at(tester, id)};
      for (final id in agents) {
        expect(opacityOf(tester, id), 1);
        expect(placed[id]!.dx, moreOrLessEquals(start[id]!.dx));
        expect(start[id]!.dy - placed[id]!.dy, moreOrLessEquals(160), reason: '$id rises straight up, whatever its turn');
      }
      // An animation ends on the first frame past its duration.
      await tester.pump(const Duration(milliseconds: 1));
      expect(tester.binding.transientCallbackCount, 0, reason: 'nothing moves once the cards are dealt');

      // Step 1's wires flow for as long as it shows, so it is pumped rather than settled.
      await tester.tap(find.text('Get started'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Back'));
      await tester.pump();
      for (final id in agents) {
        expect(opacityOf(tester, id), 1, reason: 'Back from step 1 finds the cards already dealt');
        expect(at(tester, id), placed[id]);
      }
      await tester.pumpAndSettle();
    });

    testWidgets('a card under the pointer comes to the front and lifts 14px, and the pointer keeps its arrow', (
      tester,
    ) async {
      await pumpSetup(tester, fakeSeams(windows()), hero: true, still: false);
      final rest = at(tester, 'ellen');
      final mouse = await mouseAt(tester, Offset.zero);
      await mouse.moveTo(tester.getCenter(card('ellen')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(at(tester, 'ellen').dy, moreOrLessEquals(rest.dy - 14));
      expect(at(tester, 'ellen').dx, moreOrLessEquals(rest.dx));
      final fan = tester.widget<Stack>(find.ancestor(of: card('ellen'), matching: find.byType(Stack)).first);
      expect(fan.children.last.key, const ValueKey('ellen'), reason: 'the hovered card is drawn over its neighbours');
      expect(RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1), SystemMouseCursors.basic);

      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(at(tester, 'ellen').dy, moreOrLessEquals(rest.dy));
    });

    testWidgets('Get started lifts 2px under the pointer and shrinks to 95% while pressed', (tester) async {
      await pumpSetup(tester, fakeSeams(windows()), hero: true, still: false);
      final rest = tester.getRect(getStarted());
      final mouse = await mouseAt(tester, Offset.zero);
      await mouse.moveTo(rest.center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final hovered = tester.getRect(getStarted());
      expect(hovered.top, moreOrLessEquals(rest.top - 2));
      expect(hovered.size, rest.size);

      await mouse.down(rest.center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final pressed = tester.getRect(getStarted());
      expect(pressed.width, moreOrLessEquals(rest.width * .95));
      expect(pressed.center.dy, moreOrLessEquals(rest.center.dy), reason: 'the press drops the lift');

      await mouse.up();
      // Step 1's wires flow for as long as it shows, so it is pumped rather than settled.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(FirstRunHero), findsNothing);
      expect(find.text('Here’s what you’re getting'), findsOneWidget);
    });

    testWidgets('Get started shows the focus ring under the keyboard, and Enter presses it', (tester) async {
      await pumpSetup(tester, fakeSeams(windows()), hero: true);
      bool focused() =>
          FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<FilledButton>() != null;
      for (var i = 0; i < 6 && !focused(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(focused(), isTrue);
      await tester.pump();
      expect(find.byType(ButtonFocusRing), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Here’s what you’re getting'), findsOneWidget);
    });

    testWidgets('with reduced motion the cards are in place at once, and a card under the pointer only brightens', (
      tester,
    ) async {
      await pumpSetup(tester, fakeSeams(windows()), hero: true, settle: false);
      await tester.pump();
      final placed = {for (final id in agents) id: at(tester, id)};
      for (final id in agents) {
        expect(opacityOf(tester, id), 1);
      }
      await tester.pumpAndSettle();
      for (final id in agents) {
        expect(at(tester, id), placed[id], reason: '$id is not dealt in');
      }

      final mouse = await mouseAt(tester, Offset.zero);
      await mouse.moveTo(tester.getCenter(card('ellen')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(at(tester, 'ellen'), placed['ellen'], reason: 'no lift');
      final filter =
          tester.widget<ColorFiltered>(find.ancestor(of: card('ellen'), matching: find.byType(ColorFiltered)).first);
      expect(filter.colorFilter, const ColorFilter.matrix([1.12, 0, 0, 0, 0, 0, 1.12, 0, 0, 0, 0, 0, 1.12, 0, 0, 0, 0, 0, 1, 0]));

      // Get started moves at once.
      final rest = tester.getRect(getStarted());
      await mouse.moveTo(rest.center);
      await tester.pump();
      expect(tester.getRect(getStarted()).top, moreOrLessEquals(rest.top - 2));
      await tester.pumpAndSettle();
    });
  });

  group('Welcome', () {
    testWidgets('step 1: the demo, then the six features, Back and Set it up', (tester) async {
      await pumpSetup(tester, fakeSeams(windows()));
      expect(find.text('Here’s what you’re getting'), findsOneWidget);
      expect(find.text('Your mods live in one library, and the game only sees the ones you switch on. Try it:'), findsOneWidget);
      expect(find.text('STEP 1 OF 4'), findsOneWidget);
      expect(find.text('Back'), findsOneWidget);
      expect(primaryLabel(tester), 'Set it up');
      expect(find.text('ALSO IN ZENITH'), findsOneWidget);
      expect(find.byType(FeatureCard), findsNWidgets(6));
      for (final title in [
        'Browse GameBanana',
        'Updates, found for you',
        'Drop to install',
        'Patches that stick',
        'Addons, handled',
        'Everything in Ctrl K',
      ]) {
        expect(find.text(title), findsOneWidget);
      }
      // The panel's facts, in place of the other steps' paragraph.
      for (final fact in ['0 bytes copied', '1 click, whole squad', 'No lock-in']) {
        expect(find.text(fact), findsOneWidget);
      }
      expect(find.byType(SettingsSelect<String>), findsNothing, reason: 'the language is chosen on the opening screen');

      await press(tester, primary());
      expect(find.text('Where is ZZMI?'), findsOneWidget);
    });

    testWidgets('the features go to two columns, then one, as the page narrows', (tester) async {
      await pumpSetup(tester, fakeSeams(windows()), size: const Size(920, 900));
      final tops = [for (var i = 0; i < 3; i++) tester.getTopLeft(find.byType(FeatureCard).at(i)).dy];
      expect(tops[0], tops[1]);
      expect(tops[2], greaterThan(tops[0]), reason: 'two to a row at 920px');
      expect(tester.takeException(), isNull);
    });

    testWidgets('the demo: switches move the wires and the caption, with the roster names', (tester) async {
      await pumpSetup(tester, fakeSeams(windows()));
      for (final name in ['Ellen Joe', 'Jane Doe', 'Hoshimi Miyabi']) {
        expect(find.text(name), findsOneWidget);
      }
      expect(
        tester.widgetList<CharacterTile>(find.byType(CharacterTile)).map((t) => t.groupId),
        ['ellen', 'jane', 'miyabi'],
      );

      // Maid Uniform and Winter Kimono on, Office Look off, as the board opens.
      expect(find.text('2 of 3 on. Turning a mod off only removes its link; the mod itself never moves.'), findsOneWidget);
      expect(find.text('link to your library'), findsNWidgets(2));
      expect(find.text('Nothing here, so the game skips it'), findsOneWidget);
      List<DemoWirePainter> wires() => [
        for (final paint in tester.widgetList<CustomPaint>(find.descendant(of: find.byType(DemoWire), matching: find.byType(CustomPaint))))
          paint.painter! as DemoWirePainter,
      ];
      final colours = palette(tester);
      expect(wires().map((w) => w.on), [true, false, true]);
      expect(wires().map((w) => w.line), [colours.accent, colours.hover, colours.accent]);

      await press(tester, find.byType(ZenithSwitch).at(1));
      expect(find.text('All on: the game loads all three through links. Nothing was copied.'), findsOneWidget);
      expect(wires().every((w) => w.on), isTrue);
      expect(find.text('Nothing here, so the game skips it'), findsNothing);

      for (var i = 0; i < 3; i++) {
        await press(tester, find.byType(ZenithSwitch).at(i));
      }
      expect(
        find.text('All off: the game loads none of them, and all three are still in your library.'),
        findsOneWidget,
      );
      expect(find.text('Nothing here, so the game skips it'), findsNWidgets(3));
      expect(wires().map((w) => w.dot), everyElement(colours.line));
    });

    testWidgets('the wires flow unless motion is reduced', (tester) async {
      await loadTableFonts(tester);
      await pumpLocalized(
        tester,
        const SizedBox(width: 72, height: 62, child: DemoWire(on: true)),
        settle: false,
      );
      final painter = tester.widget<CustomPaint>(find.descendant(of: find.byType(DemoWire), matching: find.byType(CustomPaint))).painter! as DemoWirePainter;
      final before = painter.flow.value;
      await tester.pump(const Duration(milliseconds: 200));
      expect(painter.flow.value, isNot(before));
    });

    testWidgets('a language picked applies to the setup at once, and the system language is the first', (tester) async {
      final en = AppLocalizations(const Locale('en'));
      final uk = AppLocalizations(const Locale('uk'));
      await tester.runAsync(() => Future.wait([en.load(), uk.load()]));
      await loadTableFonts(tester);
      await loadDisplayFont(tester);
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final container = testContainer();
      addTearDown(container.dispose);

      Future<void> mount(String system) async {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: Consumer(
              builder: (context, ref, _) => MaterialApp(
                locale: ref.watch(localeProvider),
                supportedLocales: const [Locale('en'), Locale('uk')],
                localizationsDelegates: [
                  _Both(en, uk),
                  ...GlobalMaterialLocalizations.delegates,
                ],
                theme: buildAppTheme(brightness: Brightness.dark, accent: AccentChoice.violet),
                home: stillMotion(
                  FirstRunScreen(
                    key: ValueKey(system),
                    onComplete: () {},
                    seams: fakeSeams(windows(), systemLanguage: system),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await mount('de');
      expect(find.text('DRESS UP NEW ERIDU.'), findsOneWidget, reason: 'a language the app lacks keeps English');
      await press(tester, find.text('English'));
      await press(tester, find.text('Українська').last);
      expect(container.read(localeProvider).languageCode, 'uk');
      expect(find.text('ПРИЧЕПУРІТЬ НЬЮ-ЕРІДУ.'), findsOneWidget);
      expect(find.text('Почати'), findsOneWidget);
      expect(find.text('4 КРОКИ · БЛИЗЬКО ХВИЛИНИ'), findsOneWidget);

      // Back from step 1 keeps the language picked.
      await press(tester, find.text('Почати'));
      expect(find.text('Ось що ви отримаєте'), findsOneWidget);
      await press(tester, find.text('Назад'));
      expect(find.text('ПРИЧЕПУРІТЬ НЬЮ-ЕРІДУ.'), findsOneWidget);
      expect(container.read(localeProvider).languageCode, 'uk');

      container.read(localeProvider.notifier).state = const Locale('en');
      await mount('uk');
      expect(container.read(localeProvider).languageCode, 'uk');
      expect(find.text('ПРИЧЕПУРІТЬ НЬЮ-ЕРІДУ.'), findsOneWidget);
    });
  });

  group('Pick a library folder', () {
    testWidgets('a card is read out with its facts and its drive, since its children are not', (tester) async {
      await pumpSetup(tester, fakeSeams(windows()));
      await toLibrary(tester);
      expect(
        find.bySemanticsLabel(
          'ZZZ Mods, Suggested, ~/ZZZ Mods, A new folder in your home folder. Zenith makes it when you continue., '
          '212 GB free of 931 GB on this drive',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a new folder is suggested, with its drive and the map of the two folders', (tester) async {
      final platform = windows();
      final writes = RecordedWrites();
      await pumpSetup(tester, fakeSeams(platform, writes: writes));
      await toLibrary(tester);

      expect(find.text('This is the real home of your mods. ZZMI only ever gets links to the ones you turn on.'), findsOneWidget);
      final card = tester.widget<LibraryCard>(find.byType(LibraryCard));
      expect(card.selected, isTrue);
      expect(find.descendant(of: find.byType(LibraryCard), matching: find.text('ZZZ Mods')), findsOneWidget);
      expect(find.text('Suggested'), findsOneWidget);
      expect(find.text('A new folder in your home folder. Zenith makes it when you continue.'), findsOneWidget);
      expect(find.text('212 GB free of 931 GB on this drive'), findsOneWidget);
      expect(platform.spaceReads, contains(library));
      final used = tester.widget<FractionallySizedBox>(find.byKey(const ValueKey('library-space-used')));
      expect(used.widthFactor, closeTo(1 - 212 / 931, 0.001), reason: 'the meter shows what is used, 77%');

      expect(find.text('~/ZZZ Mods'), findsNWidgets(2), reason: 'on the card and on the map');
      expect(find.text('~/Games/XXMI Launcher/ZZMI/Mods'), findsOneWidget);
      expect(find.text('Every mod you have, each in its own folder'), findsOneWidget);
      expect(find.text('LINKS TO THE MODS YOU TURN ON'), findsOneWidget);
      expect(
        find.text('Mods can be large, so a drive with room to spare is best. You can change it later in Settings.'),
        findsOneWidget,
      );
      expect(primaryLabel(tester), 'Continue');

      await press(tester, primary());
      expect(writes.calls, ['check $library $zzmiPath', 'make $library', 'paths $library $zzmiPath', 'language en']);
    });

    testWidgets('on a return the suggested folder is read again, so one Continue made says it is empty', (tester) async {
      final folders = <String, LibraryFolderContents>{};
      await pumpSetup(tester, fakeSeams(windows(), folders: folders));
      await toLibrary(tester);
      expect(find.text('A new folder in your home folder. Zenith makes it when you continue.'), findsOneWidget);
      await press(tester, primary());
      folders[library] = const LibraryFolderContents(folderCount: 0, recordedMods: 0, characterIds: []);
      await pressText(tester, 'Back');

      expect(find.text('Empty folder'), findsOneWidget);
      expect(find.text('A new folder in your home folder. Zenith makes it when you continue.'), findsNothing);
    });

    testWidgets('a chosen library from an earlier install gets the Your library badge too', (tester) async {
      const earlier = '/data/Old Library';
      await pumpSetup(
        tester,
        fakeSeams(
          windows(),
          picks: [earlier],
          folders: {earlier: const LibraryFolderContents(folderCount: 4, recordedMods: 4, characterIds: ['ellen'])},
        ),
      );
      await toLibrary(tester);
      await pressText(tester, 'Choose a different folder');

      final chosen = find.byType(LibraryCard).at(1);
      expect(find.descendant(of: chosen, matching: find.text('Your library')), findsOneWidget);
      expect(find.text('Suggested'), findsOneWidget, reason: 'the suggested card keeps its own badge');
      expect(primaryLabel(tester), 'Use this library');
    });

    testWidgets('a folder picked after leaving the step changes nothing', (tester) async {
      final writes = RecordedWrites();
      final pick = Completer<String?>();
      await pumpSetup(tester, fakeSeams(windows(), writes: writes, pickFolder: () => pick.future));
      await toLibrary(tester);
      await tester.tap(find.text('Choose a different folder'));
      await tester.pump();
      await press(tester, primary());
      pick.complete('/data/Late');
      await tester.pumpAndSettle();
      await pressText(tester, 'Back');

      expect(find.byType(LibraryCard), findsOneWidget);
      expect(writes.calls, contains('paths $library $zzmiPath'));
    });

    testWidgets('an error under the folder goes once another folder is selected', (tester) async {
      final writes = RecordedWrites()
        ..refuseLibrary = const LibraryOverlapsLinksFolder(library, LibraryOverlap.inside);
      await pumpSetup(tester, fakeSeams(windows(), writes: writes, picks: ['/data/Elsewhere']));
      await toLibrary(tester);
      await press(tester, primary());
      expect(find.textContaining('are within ZZMI'), findsOneWidget);

      await pressText(tester, 'Choose a different folder');
      expect(find.textContaining('are within ZZMI'), findsNothing);
    });

    testWidgets('a library from an earlier install is offered as it is, with Use this library', (tester) async {
      const ids = ['ellen', 'jane', 'miyabi', 'nicole', 'yanagi', 'burnice', 'cat_ui'];
      await pumpSetup(
        tester,
        fakeSeams(
          windows(),
          folders: {
            library: const LibraryFolderContents(folderCount: 61, recordedMods: 58, characterIds: ids),
          },
          folderBytes: {library: (7.9 * 1024 * 1024 * 1024).round()},
        ),
      );
      await toLibrary(tester);

      expect(
        find.text('Your home folder already has a Zenith library in it. Keep using it, or start a new one somewhere else.'),
        findsOneWidget,
      );
      expect(find.text('Your library'), findsOneWidget);
      expect(find.text('Suggested'), findsNothing);
      expect(find.text('A Zenith library from an earlier install'), findsOneWidget);
      expect(find.text('61 mods for 7 characters · 7.9 GB'), findsOneWidget);
      expect(find.text('Zenith picks it up as it is, notes and update tracking included.'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          RegExp(
            r'^ZZZ Mods, Your library, ~/ZZZ Mods, A Zenith library from an earlier install, '
            r'61 mods for 7 characters · 7\.9 GB, Zenith picks it up as it is, notes and update tracking included\., '
            r'212 GB free',
          ),
        ),
        findsOneWidget,
      );
      final portraits = tester.widgetList<CharacterTile>(
        find.descendant(of: find.byType(LibraryCard), matching: find.byType(CharacterTile)),
      );
      expect(portraits.map((t) => t.groupId), ['ellen', 'jane', 'miyabi', 'nicole', 'yanagi'], reason: 'five, with portraits');
      expect(primaryLabel(tester), 'Use this library');
    });

    testWidgets("a folder inside ZZMI's Mods folder is red, blocks Continue, and the suggested one works", (tester) async {
      const inside = '$zzmiPath/Mods/Library';
      await pumpSetup(
        tester,
        fakeSeams(windows(), picks: [inside], overlaps: {inside: LibraryOverlap.inside}),
      );
      await toLibrary(tester);
      await pressText(tester, 'Choose a different folder');

      final cards = find.byType(LibraryCard);
      expect(tester.widget<LibraryCard>(cards.at(1)).selected, isTrue);
      expect(find.text("This folder is inside ZZMI's Mods folder"), findsOneWidget);
      final option = tester.widget<FirstRunOption>(find.descendant(of: cards.at(1), matching: find.byType(FirstRunOption)));
      expect(option.refused, isTrue);
      final ground = tester.widget<Material>(
        find.descendant(of: find.byWidget(option), matching: find.byType(Material)).first,
      );
      expect(ground.color, palette(tester).refused.background);

      expect(find.byType(RefusedFolderMap), findsOneWidget);
      expect(find.byType(FolderMap), findsNothing);
      expect(find.text('The game loads everything in here'), findsOneWidget);
      expect(find.text('Mods/Library'), findsOneWidget);
      final why = tester.widget<Text>(find.text('So the game would load every mod in it, on or off'));
      expect(why.style?.color, palette(tester).refusedMap.foreground);
      expect(find.text('Pick a folder outside ZZMI. The suggested one above works.'), findsOneWidget);
      expect(primaryEnabled(tester), isFalse);

      await press(tester, cards.at(0));
      expect(find.byType(FolderMap), findsOneWidget);
      expect(primaryEnabled(tester), isTrue);
    });

    testWidgets('a chosen folder joins the list selected, says what it holds, and is the one written', (tester) async {
      final writes = RecordedWrites();
      await pumpSetup(
        tester,
        fakeSeams(
          windows(),
          writes: writes,
          picks: ['/data/Mod Library', library],
          folders: {'/data/Mod Library': const LibraryFolderContents(folderCount: 3, recordedMods: 0, characterIds: [])},
        ),
      );
      await toLibrary(tester);
      await pressText(tester, 'Choose a different folder');
      expect(find.byType(LibraryCard), findsNWidgets(2));
      expect(find.text('Mod Library'), findsOneWidget);
      expect(find.text('Has 3 folders in it'), findsOneWidget);
      expect(tester.widget<LibraryCard>(find.byType(LibraryCard).at(1)).selected, isTrue);

      // The suggested folder picked again selects its card.
      await pressText(tester, 'Choose a different folder');
      expect(find.byType(LibraryCard), findsNWidgets(2));
      expect(tester.widget<LibraryCard>(find.byType(LibraryCard).at(0)).selected, isTrue);

      await press(tester, find.byType(LibraryCard).at(1));
      await press(tester, primary());
      expect(writes.calls, contains('paths /data/Mod Library $zzmiPath'));
    });

    group('in a development build', () {
      const root = '/dev/zenith-dev';
      const sandboxLibrary = '$root/library';
      setUp(() => DevSandbox.overrideForTests(active: true, root: root));

      testWidgets("the sandbox's library is suggested, and the home folder's suggestion is never read", (tester) async {
        final platform = windows();
        final reads = <String>[];
        await pumpSetup(tester, fakeSeams(platform, reads: reads));
        await toLibrary(tester);

        expect(find.text('Suggested'), findsOneWidget);
        expect(tester.widget<LibraryCard>(find.byType(LibraryCard)).choice.path, sandboxLibrary);
        expect(reads, unorderedEquals(['read $sandboxLibrary', 'overlap $sandboxLibrary']));
        expect(platform.spaceReads, [sandboxLibrary]);
      });

      testWidgets('a library picked outside the sandbox is refused here, unread, and joins no list', (tester) async {
        final platform = windows();
        final reads = <String>[];
        await pumpSetup(tester, fakeSeams(platform, reads: reads, picks: ['/data/Mod Library', '$root/library-2']));
        await toLibrary(tester);
        reads.clear();
        platform.spaceReads.clear();
        await pressText(tester, 'Choose a different folder');

        const refusal = 'Development builds only use folders inside $root. /data/Mod Library is outside it.';
        expect(find.text(refusal), findsOneWidget);
        expect(find.byType(LibraryCard), findsOneWidget);
        expect(tester.widget<LibraryCard>(find.byType(LibraryCard)).selected, isTrue, reason: 'the suggestion stays');
        expect(reads, isEmpty);
        expect(platform.spaceReads, isEmpty);

        // A folder inside it joins the list selected, and the refusal goes.
        await pressText(tester, 'Choose a different folder');
        expect(find.byType(LibraryCard), findsNWidgets(2));
        expect(tester.widget<LibraryCard>(find.byType(LibraryCard).at(1)).selected, isTrue);
        expect(reads, unorderedEquals(['read $root/library-2', 'overlap $root/library-2']));
        expect(find.text(refusal), findsNothing);
      });
    });

    testWidgets("a release build suggests the home folder's library and takes a folder picked anywhere", (tester) async {
      final reads = <String>[];
      await pumpSetup(tester, fakeSeams(windows(), reads: reads, picks: ['/data/Mod Library']));
      await toLibrary(tester);
      expect(reads, unorderedEquals(['suggest /home/al', 'read $library', 'overlap $library']));

      await pressText(tester, 'Choose a different folder');
      expect(find.byType(LibraryCard), findsNWidgets(2));
      expect(find.textContaining('Development builds'), findsNothing);
    });
  });

  group('Bring in mods you already have', () {
    const found = [
      'Ellen Maid Uniform',
      'DISABLED_Ellen Beach Day',
      'Miyabi Winter Kimono',
      'JaneOffice',
      'BetterUI',
      'DISABLED_old_backup',
    ];

    Future<FakeBringIn> toBringIn(WidgetTester tester, {FakeBringIn? fake, bool linux = false}) async {
      final bringIn = fake ?? FakeBringIn(found: found);
      final platform = linux ? FakeFirstRunPlatform(installs: [install], runners: builds) : windows();
      await pumpSetup(tester, fakeSeams(platform, bringIn: bringIn));
      await toLibrary(tester, linux: linux);
      await press(tester, primary());
      return bringIn;
    }

    testWidgets('groups the folders by character, Not sure whose last, by the names they get', (tester) async {
      await toBringIn(tester);
      expect(find.text('Bring in your mods'), findsOneWidget);
      expect(find.text('STEP 4 OF 4'), findsOneWidget);
      expect(
        find.text(
          "ZZMI's Mods folder already has 6 mods. Zenith moves them into your library and sorts them by character. "
          'The game keeps loading the same ones as before.',
        ),
        findsOneWidget,
      );
      final names = ['Ellen Joe', 'Hoshimi Miyabi', 'Jane Doe', 'Not sure whose'];
      final tops = [for (final name in names) tester.getTopLeft(find.text(name))];
      expect(tops[0].dy, tops[1].dy, reason: 'two columns');
      expect(tops[1].dx, greaterThan(tops[0].dx));
      expect(tops[2].dy, greaterThan(tops[0].dy));
      expect(tops[3].dy, tops[2].dy);
      expect(tops[3].dx, greaterThan(tops[2].dx), reason: 'Not sure whose comes last');
      expect(find.text('2 mods'), findsOneWidget);
      expect(find.text('Goes into Other'), findsOneWidget);
      expect(find.text('Ellen Beach Day'), findsOneWidget, reason: 'DISABLED_ goes from the name it gets');
      expect(find.text('old_backup'), findsOneWidget);
      expect(find.text('On'), findsNWidgets(4));
      expect(find.text('Off'), findsNWidgets(2));
    });

    testWidgets('sizes arrive after the list, and the total once every ticked folder has one', (tester) async {
      final fake = await toBringIn(tester);
      expect(find.text('…'), findsNWidgets(6));
      expect(find.textContaining('6 of 6'), findsOneWidget);
      expect(find.textContaining('·'), findsNothing);

      const mb = 1024 * 1024;
      for (final (i, name) in found.indexed) {
        fake.measure(name, (i + 1) * 10 * mb);
      }
      await tester.pumpAndSettle();
      expect(find.text('…'), findsNothing);
      expect(find.text('10.0 MB'), findsOneWidget);
      expect(find.text('60.0 MB'), findsOneWidget);
      expect(find.textContaining('6 of 6 picked · 210 MB'), findsOneWidget);
    });

    testWidgets('Untick all, Tick all and one row: the count, the size and the button follow', (tester) async {
      final fake = await toBringIn(tester);
      for (final name in found) {
        fake.measure(name, 1024 * 1024);
      }
      await tester.pumpAndSettle();
      expect(primaryLabel(tester), 'Bring in 6 mods');

      await pressText(tester, 'Untick all');
      expect(find.textContaining('0 of 6 picked'), findsOneWidget);
      expect(find.text('Tick all'), findsOneWidget);
      expect(primaryEnabled(tester), isFalse);
      final struck = tester.widget<Text>(find.text('JaneOffice'));
      expect(struck.style?.decoration, TextDecoration.lineThrough);

      await pressText(tester, 'JaneOffice');
      expect(find.textContaining('1 of 6 picked · 1.0 MB'), findsOneWidget);
      expect(primaryLabel(tester), 'Bring in 1 mod');

      await pressText(tester, 'Tick all');
      expect(find.textContaining('6 of 6 picked · 6.0 MB'), findsOneWidget);
    });

    testWidgets('Skip finishes without moving anything', (tester) async {
      final fake = await toBringIn(tester);
      await pressText(tester, 'Skip, leave them in ZZMI');
      expect(completed, 1);
      expect(fake.runs, isEmpty);
    });

    testWidgets('Bring in moves them group by group, and Stop leaves the rest named on All set', (tester) async {
      final fake = await toBringIn(tester, fake: FakeBringIn(found: found, hold: true));
      await tester.tap(primary());
      await tester.pump();
      await tester.pump();

      expect(find.text('Bringing in your mods'), findsOneWidget);
      expect(find.text('Back'), findsNothing);
      expect(primaryLabel(tester), 'Bringing in…');
      expect(primaryEnabled(tester), isFalse);
      expect(fake.runs.single, [
        'DISABLED_Ellen Beach Day',
        'Ellen Maid Uniform',
        'Miyabi Winter Kimono',
        'JaneOffice',
        'BetterUI',
        'DISABLED_old_backup',
      ]);
      expect(find.textContaining('Moving Ellen Beach Day for Ellen Joe'), findsOneWidget);
      expect(find.text('1 OF 6'), findsOneWidget);
      expect(tester.widget<ProgressTrack>(find.byType(ProgressTrack)).value, closeTo(0.5 / 6, 0.001));

      fake.next();
      await tester.pump();
      await tester.pump();
      expect(find.text('2 OF 6'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsWidgets);

      await tester.tap(find.text('Stop after this one'));
      await tester.pump();
      fake.next();
      await tester.pumpAndSettle();

      expect(find.text("You're all set"), findsOneWidget);
      expect(
        find.text('2 mods are in your library, sorted by character. 1 of them are on, the same ones the game loaded before.'),
        findsOneWidget,
      );
      for (final name in ['Miyabi Winter Kimono', 'JaneOffice', 'BetterUI', 'DISABLED_old_backup']) {
        expect(find.text("$name stayed in ZZMI's Mods folder: you stopped before it was moved."), findsOneWidget);
      }
    });

    testWidgets('All set counts by character, names each failure, and sums up the setup', (tester) async {
      BringInOutcome stayed(BringInCandidate c) =>
          BringInOutcome(c, BringInStatus.notMoved, failure: BringInFailure.inUse);
      BringInOutcome linked(BringInCandidate c) =>
          BringInOutcome(c, BringInStatus.notMoved, failure: BringInFailure.holdsLinks);
      BringInOutcome refused(BringInCandidate c) => BringInOutcome(
        c,
        BringInStatus.enableRefused,
        libraryName: c.libraryName,
        enableRefusal: BringInEnableRefusal.shaderFiles,
      );
      final fake = FakeBringIn(
        found: found,
        outcomes: {'Ellen Maid Uniform': stayed, 'JaneOffice': linked, 'BetterUI': refused},
      );
      await toBringIn(tester, fake: fake, linux: true);
      await press(tester, primary());

      expect(find.text("You're all set"), findsOneWidget);
      expect(find.text('STEP 5 OF 5'), findsNothing);
      expect(
        find.text('4 mods are in your library, sorted by character. 1 of them are on, the same ones the game loaded before.'),
        findsOneWidget,
      );
      expect(find.text("Ellen Maid Uniform stayed in ZZMI's Mods folder: a file in it is in use."), findsOneWidget);
      expect(
        find.text("JaneOffice stayed in ZZMI's Mods folder: it has links in it, which can't be copied to another drive."),
        findsOneWidget,
      );
      expect(find.text('BetterUI is in your library, off: turning it on was refused.'), findsOneWidget);
      final warning = tester.widget<Text>(find.text('BetterUI is in your library, off: turning it on was refused.'));
      expect(warning.style?.color, palette(tester).needsPick.foreground);

      // Ellen's beach outfit and Miyabi's kimono, then Other for the two with no character.
      expect(find.bySemanticsLabel('Ellen Joe, 1'), findsOneWidget);
      expect(find.bySemanticsLabel('Hoshimi Miyabi, 1'), findsOneWidget);
      expect(find.bySemanticsLabel('Other, 2'), findsOneWidget);

      expect(find.text('~/ZZZ Mods'), findsOneWidget);
      expect(find.text('~/Games/XXMI Launcher/ZZMI'), findsOneWidget);
      expect(find.text('Launching'), findsOneWidget);
      expect(find.text('dwproton-11.0-5 · umu-launcher'), findsOneWidget);
      expect(find.text('Back'), findsNothing);
      expect(find.byIcon(Icons.check_rounded), findsNWidgets(6), reason: 'every step is ticked, and the ring');

      await pressText(tester, 'Open my library');
      expect(completed, 1);
      await pressText(tester, 'Open my library');
      expect(completed, 1, reason: 'a second press completes nothing more');
    });

    testWidgets('Windows has no Launching row', (tester) async {
      await toBringIn(tester);
      await press(tester, primary());
      expect(find.text("You're all set"), findsOneWidget);
      expect(find.text('Launching'), findsNothing);
    });

    testWidgets('nothing to bring in: the two ways to get mods, Back and Finish', (tester) async {
      final fake = await toBringIn(tester, fake: FakeBringIn());
      expect(find.text('Nothing to bring in'), findsOneWidget);
      expect(
        find.text("ZZMI's Mods folder is empty, so there's nothing to move. Your library is ready for your first mod."),
        findsOneWidget,
      );
      expect(find.text('Two ways to get mods'), findsOneWidget);
      expect(primaryLabel(tester), 'Finish');

      await pressText(tester, 'Back');
      expect(find.text('Where should your mods live?'), findsOneWidget);
      await press(tester, primary());
      expect(fake.lists, 2, reason: 'the Mods folder is listed again');
      await press(tester, primary());
      expect(completed, 1);
    });

    testWidgets('a Mods folder that can\'t be read offers Try again, Back and Finish', (tester) async {
      final fake = FakeBringIn(found: found)..failLists = 1;
      await toBringIn(tester, fake: fake);
      expect(
        find.text("ZZMI's Mods folder couldn't be read, so nothing can be brought in now. The mods in it still load as before."),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Back'), findsOneWidget);
      expect(primaryLabel(tester), 'Finish');

      await pressText(tester, 'Try again');
      expect(fake.lists, 2);
      expect(find.text('Bring in your mods'), findsOneWidget);
    });

    testWidgets('Skip is there while the Mods folder is read', (tester) async {
      final fake = FakeBringIn(found: found)..listLater = Completer<void>();
      await pumpSetup(tester, fakeSeams(windows(), bringIn: fake));
      await toLibrary(tester);
      await tester.tap(primary());
      await tester.pump();
      await tester.pump();
      expect(find.text("Looking in ZZMI's Mods folder…"), findsOneWidget);
      await tester.tap(find.text('Skip, leave them in ZZMI'));
      expect(completed, 1);
      fake.listLater!.complete();
      await tester.pumpAndSettle();
    });

    group('the model', () {
      BringInOutcome moved(BringInCandidate c) => BringInOutcome(c, BringInStatus.movedOn, libraryName: c.libraryName);

      test('a return shows the listing until the new list answers, and Bring in moves only that list, once', () async {
        final lists = <Completer<List<BringInCandidate>>>[];
        final hold = Completer<void>();
        final runs = <List<String>>[];
        final model = BringInModel(
          BringInSource(
            list: () => (lists..add(Completer())).last.future,
            measure: (_) => const Stream.empty(),
            bringIn: (list, {onStart, onProgress, shouldStop}) async {
              runs.add([for (final c in list) c.name]);
              await hold.future;
              return [for (final c in list) moved(c)];
            },
          ),
        );
        unawaited(model.open());
        lists[0].complete([bringInCandidate('Ellen Maid Uniform')]);
        await Future<void>.delayed(Duration.zero);
        expect(model.phase, BringInPhase.picking);

        // Back and Continue list the folder again, perhaps another ZZMI's: the old list can't be brought in meanwhile.
        unawaited(model.open());
        expect(model.phase, BringInPhase.listing);
        await model.bringIn();
        expect(runs, isEmpty);

        lists[1].complete([bringInCandidate('JaneOffice')]);
        await Future<void>.delayed(Duration.zero);
        expect(model.phase, BringInPhase.picking);
        final moving = model.bringIn();
        await model.bringIn();
        await model.open();
        expect(lists, hasLength(2), reason: 'no list once the moves began');
        expect(model.phase, BringInPhase.moving);

        hold.complete();
        await moving;
        expect(model.phase, BringInPhase.done);
        expect(runs, [['JaneOffice']]);
        model.dispose();
      });

      test('a list that answers after the setup closed measures nothing', () async {
        final list = Completer<List<BringInCandidate>>();
        var measured = 0;
        final model = BringInModel(
          BringInSource(
            list: () => list.future,
            measure: (_) {
              measured++;
              return const Stream.empty();
            },
            bringIn: (list, {onStart, onProgress, shouldStop}) async => const [],
          ),
        );
        final opening = model.open();
        model.dispose();
        list.complete([bringInCandidate('JaneOffice')]);
        await opening;
        expect(measured, 0);
        expect(model.phase, BringInPhase.listing);
      });

      test('an older list that answers after a newer one is dropped', () async {
        final lists = <Completer<List<BringInCandidate>>>[];
        final model = BringInModel(
          BringInSource(
            list: () => (lists..add(Completer())).last.future,
            measure: (_) => const Stream.empty(),
            bringIn: (list, {onStart, onProgress, shouldStop}) async => [for (final c in list) moved(c)],
          ),
        );
        final first = model.open();
        final second = model.open();
        lists[1].complete([bringInCandidate('JaneOffice')]);
        await second;
        lists[0].complete([bringInCandidate('Ellen Maid Uniform')]);
        await first;
        expect(model.candidates.single.name, 'JaneOffice');
        model.dispose();
      });
    });
  });

  group('the app', () {
    testWidgets('opens the setup on first run, and its last step completes it', (tester) async {
      var done = 0;
      await loadTableFonts(tester);
      await loadDisplayFont(tester);
      await pumpLocalized(
        tester,
        stillMotion(
          AppHome(
            loading: false,
            firstRun: true,
            onFirstRunComplete: () => done++,
            firstRunSeams: fakeSeams(windows()),
          ),
        ),
        surfaceSize: const Size(1440, 900),
      );
      expectBuilt(FirstRunScreen);
      expect(
        find.ancestor(of: find.byType(FirstRunScreen), matching: find.byType(CloseWaitsForWrites)),
        findsOneWidget,
        reason: 'closing the window waits for a move in progress during first run too',
      );
      expect(find.text('DRESS UP NEW ERIDU.'), findsOneWidget);
      await press(tester, primary());
      await toLibrary(tester);
      await press(tester, primary());
      await pressText(tester, 'Finish');
      expect(done, 1);
    });

    testWidgets('shows a spinner while the settings load', (tester) async {
      await pumpLocalized(
        tester,
        AppHome(loading: true, firstRun: true, onFirstRunComplete: () {}),
        settle: false,
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(FirstRunScreen), findsNothing);
    });
  });
}

/// Both languages loaded up front, so a language picked renders at once.
class _Both extends LocalizationsDelegate<AppLocalizations> {
  const _Both(this.en, this.uk);

  final AppLocalizations en;
  final AppLocalizations uk;

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(locale.languageCode == 'uk' ? uk : en);

  @override
  bool shouldReload(_Both old) => false;
}
