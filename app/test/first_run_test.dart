import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/core/palette.dart';
import 'package:zenith/l10n/app_localizations.dart';
import 'package:zenith/screens/components/zenith_controls.dart';
import 'package:zenith/screens/components/zenith_switch.dart';
import 'package:zenith/screens/first_run/find_zzmi_step.dart';
import 'package:zenith/screens/first_run/first_run_flow.dart';
import 'package:zenith/screens/first_run/first_run_frame.dart';
import 'package:zenith/screens/first_run/first_run_screen.dart';
import 'package:zenith/screens/first_run/first_run_setup.dart';
import 'package:zenith/screens/first_run/launch_step.dart';
import 'package:zenith/services/api_service.dart';
import 'package:zenith/services/mod_manager_service.dart' show LibraryOverlap;
import 'package:zenith/services/platform_service.dart';
import 'package:zenith/services/wine_prefixes.dart';
import 'package:zenith/utils/dev_sandbox.dart';

import 'support/all_mods_harness.dart' show loadDisplayFont, loadTableFonts;
import 'support/fake_first_run.dart';
import 'support/localized_harness.dart';

void main() {
  const zzmiPath = '/home/al/Games/XXMI Launcher/ZZMI';
  final launcherInstall = zzmiInstall(zzmiPath, lastUsed: firstRunNow.subtract(const Duration(hours: 2)));
  final standalone = zzmiInstall(
    '/mnt/games/ZZMI-old',
    kind: ZzmiInstallKind.standalone,
    modsFolder: ZzmiModsFolder.empty,
    lastUsed: DateTime(2026, 3, 14),
  );
  final builds = [
    protonBuild('GE-Proton10-15'),
    protonBuild('Proton 9.0'),
    protonBuild('dwproton-11.0-5'),
    protonBuild('proton-cachyos-10.0-20250911'),
  ];

  var completed = 0;
  setUp(() => completed = 0);

  Future<void> pumpSetup(
    WidgetTester tester,
    FirstRunSeams seams, {
    Size size = const Size(1440, 900),
    ProviderContainer? container,
  }) async {
    // The app's fonts, so the footer and the cards are measured as the app draws them.
    await loadTableFonts(tester);
    await loadDisplayFont(tester);
    await pumpLocalized(
      tester,
      stillMotion(FirstRunScreen(onComplete: () => completed++, seams: seams)),
      surfaceSize: size,
      container: container,
    );
    expectBuilt(FirstRunScreen);
    // Past the opening screen, to step 1.
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
  }

  Finder continueButton() => find.byType(FilledButton);
  bool continueEnabled(WidgetTester tester) => tester.widget<FilledButton>(continueButton()).onPressed != null;

  Future<void> pressContinue(WidgetTester tester) async {
    await tester.tap(continueButton());
    await tester.pumpAndSettle();
  }

  Future<void> pressText(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  /// Find ZZMI's sentence when nothing was found, with a stand-in where each link is.
  const foundNone =
      "We didn't find ZZMI in the usual places. Choose its folder, or install it with the \uFFFC and \uFFFC.";
  const launcherReleases = 'https://github.com/SpectrumQT/XXMI-Launcher/releases/latest';

  Finder link(String label) => find.widgetWithText(ZenithLink, label);

  ZzmiInstallCard card(WidgetTester tester, int index) => tester.widget<ZzmiInstallCard>(find.byType(ZzmiInstallCard).at(index));

  group('Find ZZMI', () {
    testWidgets('a card is read out with its facts, since its children are not', (tester) async {
      await pumpSetup(tester, fakeSeams(FakeFirstRunPlatform(installs: [standalone, launcherInstall])));
      await pressContinue(tester);
      expect(
        find.bySemanticsLabel(
          'XXMI Launcher, Recommended, ~/Games/XXMI Launcher/ZZMI, d3dx.ini found, Mods folder has 12 mods in it, '
          'Used by the launcher 2 hours ago',
        ),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel(RegExp(r'^Standalone ZZMI, .*Mods folder is empty, Last used in March$')), findsOneWidget);
    });

    testWidgets('two installs: the sentence counts them, and the newest is Recommended and selected', (tester) async {
      await pumpSetup(tester, fakeSeams(FakeFirstRunPlatform(installs: [standalone, launcherInstall])));
      await pressContinue(tester);

      expect(find.text('STEP 2 OF 5'), findsOneWidget);
      expect(
        find.text('We looked in the usual places and found 2 installs. Pick the one the game actually loads.'),
        findsOneWidget,
      );
      expect(card(tester, 0).selected, isFalse);
      expect(card(tester, 1).selected, isTrue);
      expect(card(tester, 1).recommended, isTrue);
      expect(
        find.descendant(of: find.byType(ZzmiInstallCard).at(1), matching: find.text('Recommended')),
        findsOneWidget,
      );
      expect(continueEnabled(tester), isTrue);

      // The selected card ticks its facts; the other gives them in one grey line.
      expect(find.text('Mods folder has 12 mods in it'), findsOneWidget);
      expect(find.text('Used by the launcher 2 hours ago'), findsOneWidget);
      expect(find.text('Mods folder is empty · last used in March'), findsOneWidget);
      expect(find.text('~/Games/XXMI Launcher/ZZMI'), findsOneWidget);

      // The selected card's ground and border lean to the accent.
      final palette = ZenithPalette.of(tester.element(find.byType(ZzmiInstallCard).first));
      Material frameOf(int index) => tester.widget<Material>(
        find.descendant(of: find.byType(ZzmiInstallCard).at(index), matching: find.byType(Material)).first,
      );
      expect(frameOf(1).color, pickedCardFill(palette, palette.card));
      expect((frameOf(1).shape! as RoundedRectangleBorder).side.color, pickedFileBorder(palette));
      expect(frameOf(0).color, palette.card);
      expect((frameOf(0).shape! as RoundedRectangleBorder).side.color, palette.line);
      expect(tester.getSize(continueButton()).height, 40);
    });

    testWidgets('one install is selected, without Recommended', (tester) async {
      await pumpSetup(tester, fakeSeams(FakeFirstRunPlatform(installs: [launcherInstall])));
      await pressContinue(tester);

      expect(find.text("We found ZZMI here. Check it's the one the game loads."), findsOneWidget);
      expect(card(tester, 0).selected, isTrue);
      expect(find.byType(ZenithLink), findsNothing);
      expect(find.text('Recommended'), findsNothing);
      expect(continueEnabled(tester), isTrue);
    });

    testWidgets('two installs with no time: nothing recommended or selected, and Continue waits', (tester) async {
      await pumpSetup(
        tester,
        fakeSeams(FakeFirstRunPlatform(installs: [zzmiInstall('/a/ZZMI'), zzmiInstall('/b/ZZMI')])),
      );
      await pressContinue(tester);

      expect(find.text('Recommended'), findsNothing);
      expect(card(tester, 0).selected || card(tester, 1).selected, isFalse);
      expect(continueEnabled(tester), isFalse);
      await tester.tap(find.byType(ZzmiInstallCard).at(1));
      await tester.pumpAndSettle();
      expect(card(tester, 1).selected, isTrue);
      expect(continueEnabled(tester), isTrue);
    });

    testWidgets('none found: Choose a different folder adds a selected Chosen folder card', (tester) async {
      await pumpSetup(tester, fakeSeams(FakeFirstRunPlatform(), picks: ['/games/ZZMI']));
      await pressContinue(tester);

      expect(find.text(foundNone), findsOneWidget);
      expect(find.byType(ZzmiInstallCard), findsNothing);
      expect(continueEnabled(tester), isFalse);

      await pressText(tester, 'Choose a different folder');
      expect(find.byType(ZzmiInstallCard), findsOneWidget);
      expect(find.text('Chosen folder'), findsOneWidget);
      expect(card(tester, 0).selected, isTrue);
      expect(find.text('No Mods folder yet'), findsOneWidget);
      expect(continueEnabled(tester), isTrue);
      expect(find.text(foundNone), findsOneWidget, reason: 'the search itself still found nothing');
    });

    testWidgets('none found: the sentence links to the XXMI Launcher, and says when the link did not open', (tester) async {
      final platform = FakeFirstRunPlatform();
      await pumpSetup(tester, fakeSeams(platform));
      await pressContinue(tester);

      expect(find.byType(ZenithLink), findsNWidgets(2));
      expect(find.byType(ChooseFolderCard), findsOneWidget);
      final palette = ZenithPalette.of(tester.element(find.byType(FindZzmiStep)));
      for (final label in ['XXMI Launcher', 'check again']) {
        final style = tester.widget<Text>(find.descendant(of: link(label), matching: find.byType(Text))).style!;
        expect(style.color, palette.link);
        expect(style.decoration, TextDecoration.underline);
      }

      await pressText(tester, 'XXMI Launcher');
      expect(platform.opened, [launcherReleases]);
      expect(find.text("Couldn't open the link"), findsNothing);

      platform.opensLinks = false;
      await pressText(tester, 'XXMI Launcher');
      expect(find.text("Couldn't open the link"), findsOneWidget);
      expect(find.text(launcherReleases), findsOneWidget);
    });

    testWidgets('none found: check again finds an install made since, selected, and Continue goes on', (tester) async {
      final platform = FakeFirstRunPlatform();
      await pumpSetup(tester, fakeSeams(platform));
      await pressContinue(tester);
      expect(continueEnabled(tester), isFalse);

      platform
        ..installs = [launcherInstall]
        ..searchLater = Completer<void>();
      await tester.tap(find.text('check again'));
      await tester.pump();
      expect(find.byType(FirstRunWorking), findsOneWidget);
      expect(find.byType(ZenithLink), findsNothing);

      platform.searchLater!.complete();
      await tester.pumpAndSettle();
      expect(platform.zzmiSearches, 2);
      expect(find.text("We found ZZMI here. Check it's the one the game loads."), findsOneWidget);
      expect(find.byType(ZenithLink), findsNothing);
      expect(card(tester, 0).selected, isTrue);
      await pressContinue(tester);
      expect(find.byType(LaunchStep), findsOneWidget);
    });

    testWidgets('none found: both links work with the keyboard', (tester) async {
      final platform = FakeFirstRunPlatform();
      await pumpSetup(tester, fakeSeams(platform));
      await pressContinue(tester);

      Future<void> tabTo(String label) async {
        bool focused() =>
            FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<ZenithLink>()?.label == label;
        for (var i = 0; i < 12 && !focused(); i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }
        expect(focused(), isTrue, reason: 'Tab reaches "$label"');
      }

      await tabTo('XXMI Launcher');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(platform.opened, [launcherReleases]);

      platform.installs = [launcherInstall];
      await tabTo('check again');
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(card(tester, 0).selected, isTrue);
    });

    testWidgets('check again keeps a folder picked by hand, selected and listed once', (tester) async {
      final platform = FakeFirstRunPlatform();
      await pumpSetup(tester, fakeSeams(platform, picks: ['/games/ZZMI']));
      await pressContinue(tester);
      await pressText(tester, 'Choose a different folder');

      await pressText(tester, 'check again');
      expect(find.byType(ZzmiInstallCard), findsOneWidget);
      expect(card(tester, 0).selected, isTrue);

      platform.installs = [launcherInstall, zzmiInstall('/games/ZZMI')];
      await pressText(tester, 'check again');
      expect(find.byType(ZzmiInstallCard), findsNWidgets(2));
      expect(card(tester, 1).install.path, '/games/ZZMI');
      expect(card(tester, 1).selected, isTrue);
      expect(continueEnabled(tester), isTrue);
    });

    testWidgets("a chosen folder without d3dx.ini warns, as Settings does, and doesn't block Continue", (tester) async {
      await pumpSetup(
        tester,
        fakeSeams(
          FakeFirstRunPlatform(installs: [launcherInstall]),
          picks: ['/games/not-zzmi'],
          chosen: (picked) => zzmiInstall(picked, kind: ZzmiInstallKind.chosen, hasD3dx: false),
        ),
      );
      await pressContinue(tester);
      await pressText(tester, 'Choose a different folder');

      expect(card(tester, 1).selected, isTrue);
      const warning = "No d3dx.ini in this folder, so it doesn't look like ZZMI. Shader fixes can't be installed.";
      expect(find.text(warning), findsOneWidget);
      expect(find.text('d3dx.ini found'), findsNothing);
      final palette = ZenithPalette.of(tester.element(find.text(warning)));
      expect(tester.widget<Text>(find.text(warning)).style?.color, palette.needsPick.foreground);
      expect(continueEnabled(tester), isTrue);
    });

    testWidgets('the same folder picked again selects its card rather than adding one', (tester) async {
      await pumpSetup(
        tester,
        fakeSeams(FakeFirstRunPlatform(installs: [launcherInstall, standalone]), picks: [zzmiPath]),
      );
      await pressContinue(tester);
      await tester.tap(find.byType(ZzmiInstallCard).at(1));
      await tester.pumpAndSettle();
      await pressText(tester, 'Choose a different folder');

      expect(find.byType(ZzmiInstallCard), findsNWidgets(2));
      expect(card(tester, 0).selected, isTrue);
    });

    group('in a development build', () {
      const root = '/dev/zenith-dev';
      setUp(() => DevSandbox.overrideForTests(active: true, root: root));

      testWidgets("the search looks only in the sandbox's XXMI folder", (tester) async {
        final searched = <(String, bool)>[];
        await pumpSetup(
          tester,
          fakeSeams(
            FakeFirstRunPlatform(installs: [launcherInstall]),
            searchSandbox: ({required xxmi, required throughWine}) async {
              searched.add((xxmi, throughWine));
              return [zzmiInstall('$root/XXMI/ZZMI')];
            },
          ),
        );
        await pressContinue(tester);

        expect(searched, [('$root/XXMI', true)]);
        expect(find.byType(ZzmiInstallCard), findsOneWidget);
        expect(card(tester, 0).install.path, '$root/XXMI/ZZMI');
      });

      testWidgets('a folder picked outside the sandbox is refused here, unread, and joins no list', (tester) async {
        final reads = <String>[];
        final picks = ['/games/ZZMI', '$root/XXMI/ZZMI'];
        await pumpSetup(tester, fakeSeams(FakeFirstRunPlatform(), picks: picks, reads: reads));
        await pressContinue(tester);
        await pressText(tester, 'Choose a different folder');

        const refusal = 'Development builds only use folders inside $root. /games/ZZMI is outside it.';
        expect(find.text(refusal), findsOneWidget);
        expect(find.byType(ZzmiInstallCard), findsNothing);
        expect(reads, isEmpty);
        expect(continueEnabled(tester), isFalse);

        // A folder inside it is taken, and the refusal goes.
        await pressText(tester, 'Choose a different folder');
        expect(find.byType(ZzmiInstallCard), findsOneWidget);
        expect(card(tester, 0).selected, isTrue);
        expect(reads, ['describe $root/XXMI/ZZMI']);
        expect(find.text(refusal), findsNothing);
        expect(continueEnabled(tester), isTrue);
      });
    });
  });

  group('Set up launching', () {
    Future<FakeFirstRunPlatform> openLaunch(
      WidgetTester tester, {
      List<WineRunner>? runners,
      String? umu = '/usr/bin/umu-run',
      PrefixSuggestion suggestion = PrefixSuggestion.none,
      String? launcher = '/home/al/Games/XXMI Launcher/Resources/Bin/XXMI Launcher.exe',
      WinePrefixLayout layout = WinePrefixLayout.compatData,
      List<String?> picks = const [],
      Set<String> protonFolders = const {},
    }) async {
      final platform = FakeFirstRunPlatform(installs: [launcherInstall], runners: runners ?? builds, umuRun: umu);
      await pumpSetup(
        tester,
        fakeSeams(
          platform,
          suggestion: suggestion,
          launcher: launcher,
          layout: layout,
          picks: picks,
          protonFolders: protonFolders,
        ),
      );
      await pressContinue(tester);
      await pressContinue(tester);
      expect(find.text('How should the game start?'), findsOneWidget);
      return platform;
    }

    ProtonRow row(WidgetTester tester, String name) => tester.widget<ProtonRow>(find.widgetWithText(ProtonRow, name));

    testWidgets('everything found: the newest build of each family, the newest of all selected, the launcher beside ZZMI', (tester) async {
      await openLaunch(tester);

      expect(find.text('STEP 3 OF 5'), findsOneWidget);
      final names = [for (final r in tester.widgetList<ProtonRow>(find.byType(ProtonRow))) r.runner.name];
      expect(names, ['dwproton-11.0-5', 'GE-Proton10-15', 'proton-cachyos-10.0-20250911']);
      expect(row(tester, 'dwproton-11.0-5').selected, isTrue);
      expect(find.text('Recommended'), findsOneWidget);
      expect(row(tester, 'dwproton-11.0-5').recommended, isTrue);
      expect(find.text('Show 1 older or other build'), findsOneWidget);
      expect(find.text('DWProton'), findsOneWidget);

      expect(find.text('~/Games/XXMI Launcher/Resources/Bin/XXMI Launcher.exe'), findsOneWidget);
      expect(find.text('Found next to your ZZMI folder'), findsOneWidget);

      final umu = tester.widget<ZenithSwitch>(find.byType(ZenithSwitch));
      expect(umu.value, isTrue);
      expect(umu.onChanged, isNotNull);
      expect(find.text('umu-run is installed'), findsOneWidget);
      expect(continueEnabled(tester), isTrue);

      // The selected row's ground is the accent washed 8% into the card.
      final palette = ZenithPalette.of(tester.element(find.byType(ProtonRow).first));
      Material groundOf(String name) =>
          tester.widget<Material>(find.descendant(of: find.widgetWithText(ProtonRow, name), matching: find.byType(Material)).first);
      expect(groundOf('dwproton-11.0-5').color, palette.rowPicked);
      expect(groundOf('GE-Proton10-15').color, Colors.transparent);
    });

    testWidgets('older and other builds fold out under their family, and a picked one keeps its row', (tester) async {
      await openLaunch(
        tester,
        runners: [
          protonBuild('GE-Proton10-34'),
          protonBuild('GE-Proton11-14', source: WineRunnerSource.heroic),
          protonBuild('Proton 10.0'),
          protonBuild('Proton-GE Latest', release: 'GE-Proton11-19'),
        ],
      );
      List<String> names() => [for (final r in tester.widgetList<ProtonRow>(find.byType(ProtonRow))) r.runner.name];
      Finder inRow(String name, String text) =>
          find.descendant(of: find.widgetWithText(ProtonRow, name), matching: find.text(text));

      expect(names(), ['Proton-GE Latest']);
      expect(row(tester, 'Proton-GE Latest').selected, isTrue);
      expect(inRow('Proton-GE Latest', 'GE-Proton11-19'), findsOneWidget);

      await pressText(tester, 'Show 3 older and other builds');
      expect(names(), ['Proton-GE Latest', 'GE-Proton11-14', 'GE-Proton10-34', 'Proton 10.0']);
      expect(find.text('PROTON-GE'), findsOneWidget);
      expect(find.text('OTHER'), findsOneWidget);
      expect(find.text('DWPROTON'), findsNothing);
      expect(inRow('GE-Proton11-14', 'Heroic'), findsOneWidget);
      expect(find.text('Recommended'), findsOneWidget);

      await pressText(tester, 'GE-Proton10-34');
      await pressText(tester, 'Hide older and other builds');
      expect(names(), ['Proton-GE Latest', 'GE-Proton10-34']);
      expect(row(tester, 'GE-Proton10-34').selected, isTrue);
      expect(inRow('GE-Proton10-34', 'Proton-GE'), findsOneWidget);
      expect(find.text('Show 2 older and other builds'), findsOneWidget);

      await pressText(tester, 'Proton-GE Latest');
      expect(names(), ['Proton-GE Latest', 'GE-Proton10-34'], reason: 'the way back stays in view');
    });

    testWidgets('without any of the three families, the newest build is selected and nothing is recommended', (tester) async {
      await openLaunch(tester, runners: [protonBuild('Proton 9.0'), protonBuild('Proton 10.0')]);
      expect(row(tester, 'Proton 10.0').selected, isTrue);
      expect(find.byType(ProtonRow), findsOneWidget);
      expect(find.text('Recommended'), findsNothing);
      expect(continueEnabled(tester), isTrue);
    });

    testWidgets('no XXMI Launcher beside ZZMI says so in amber', (tester) async {
      await openLaunch(tester, launcher: null);
      const missing = 'No XXMI Launcher next to your ZZMI folder';
      expect(find.text(missing), findsOneWidget);
      final palette = ZenithPalette.of(tester.element(find.text(missing)));
      expect(tester.widget<Text>(find.text(missing)).style?.color, palette.needsPick.foreground);
    });

    testWidgets('no Proton: the amber card, Continue off, Check again and the links', (tester) async {
      final platform = await openLaunch(tester, runners: const []);

      expect(find.byType(NoProtonCard), findsOneWidget);
      expect(find.text('No Proton found'), findsOneWidget);
      expect(continueEnabled(tester), isFalse);
      final palette = ZenithPalette.of(tester.element(find.byType(NoProtonCard)));
      final box = tester.widget<Container>(
        find.descendant(of: find.byType(NoProtonCard), matching: find.byType(Container)).first,
      );
      final decoration = box.decoration! as BoxDecoration;
      expect(decoration.color, palette.needsPick.background);
      expect(tester.widget<Text>(find.text('No Proton found')).style?.color, palette.warnTitle);

      await pressText(tester, 'Proton-GE');
      expect(platform.opened, ['https://github.com/GloriousEggroll/proton-ge-custom/releases']);

      platform.runners = [protonBuild('GE-Proton10-15')];
      await tester.tap(find.descendant(of: find.byType(NoProtonCard), matching: find.text('Check again')));
      await tester.pumpAndSettle();
      expect(platform.runnerScans, 2);
      expect(find.byType(NoProtonCard), findsNothing);
      expect(row(tester, 'GE-Proton10-15').selected, isTrue);
      expect(continueEnabled(tester), isTrue);
    });

    testWidgets('Skip goes on to the library while Continue is off', (tester) async {
      await openLaunch(tester, runners: const []);
      await pressText(tester, 'Skip, do it in Settings later');
      expect(find.text('Where should your mods live?'), findsOneWidget);
      expect(find.text('STEP 4 OF 5'), findsOneWidget);
    });

    testWidgets('umu-run missing: the switch is off and disabled, and Check again looks again', (tester) async {
      final platform = await openLaunch(tester, umu: null);

      final umu = tester.widget<ZenithSwitch>(find.byType(ZenithSwitch));
      expect(umu.value, isFalse);
      expect(umu.onChanged, isNull);
      expect(find.text("umu-run isn't installed"), findsOneWidget);
      expect(find.text('umu-run is installed'), findsNothing);

      platform.umuRun = '/usr/bin/umu-run';
      await pressText(tester, 'Check again');
      expect(platform.umuChecks, 2);
      expect(tester.widget<ZenithSwitch>(find.byType(ZenithSwitch)).value, isTrue);
      expect(tester.widget<ZenithSwitch>(find.byType(ZenithSwitch)).onChanged, isNotNull);
    });

    testWidgets("the prefix note follows why it's suggested", (tester) async {
      await openLaunch(tester, suggestion: const PrefixSuggestion('/home/al/Games/XXMI', PrefixReason.holdsZzmi));
      expect(find.text('~/Games/XXMI'), findsOneWidget);
      expect(find.text('The prefix your ZZMI folder is in'), findsOneWidget);
    });

    testWidgets('a prefix the game last ran in says when', (tester) async {
      await openLaunch(
        tester,
        suggestion: PrefixSuggestion(
          '/home/al/Games/umu/zzz',
          PrefixReason.gameRanHere,
          gameLastRan: firstRunNow.subtract(const Duration(days: 3)),
        ),
      );
      expect(find.text('The game last ran here 3 days ago'), findsOneWidget);
    });

    testWidgets('no prefix to suggest asks for one in amber; a picked one without drive_c warns', (tester) async {
      await openLaunch(tester, layout: WinePrefixLayout.missing, picks: ['/home/al/not-a-prefix']);
      const none = "Choose the prefix the game runs in. A new one doesn't have the game.";
      expect(find.text(none), findsOneWidget);
      final palette = ZenithPalette.of(tester.element(find.text(none)));
      expect(tester.widget<Text>(find.text(none)).style?.color, palette.needsPick.foreground);
      expect(continueEnabled(tester), isTrue);

      await tester.tap(find.text('Change').last);
      await tester.pumpAndSettle();
      expect(find.text('~/not-a-prefix'), findsOneWidget);
      expect(find.text(none), findsNothing);
      expect(find.text("This folder doesn't look like a Wine prefix: it has no drive_c."), findsOneWidget);
    });

    testWidgets('a picked folder without a proton file is refused; one with it joins the list selected', (tester) async {
      await openLaunch(tester, picks: ['/opt/empty', '/opt/My-Proton'], protonFolders: {'/opt/My-Proton'});
      await pressText(tester, 'Choose a Proton folder instead');
      expect(find.text('That folder has no proton file'), findsOneWidget);
      expect(find.byType(ProtonRow), findsNWidgets(3));

      await pressText(tester, 'Choose a Proton folder instead');
      expect(row(tester, 'My-Proton').selected, isTrue);
      expect(find.descendant(of: find.widgetWithText(ProtonRow, 'My-Proton'), matching: find.text('Chosen folder')), findsOneWidget);
    });

    testWidgets('a picked folder of a build that is folded away selects that build and gives it a row', (tester) async {
      final older = protonBuild('GE-Proton10-34');
      final folder = older.path.substring(0, older.path.length - '/proton'.length);
      await openLaunch(
        tester,
        runners: [protonBuild('GE-Proton11-14'), older, protonBuild('Proton 10.0')],
        picks: [folder],
        protonFolders: {folder},
      );
      expect(find.text('Show 2 older and other builds'), findsOneWidget);

      await pressText(tester, 'Choose a Proton folder instead');
      expect(row(tester, 'GE-Proton10-34').selected, isTrue);
      expect(find.byType(ProtonRow), findsNWidgets(2));

      await pressText(tester, 'Show 1 older or other build');
      expect(find.widgetWithText(ProtonRow, 'GE-Proton10-34'), findsOneWidget, reason: 'listed once');
    });
  });

  testWidgets('Back keeps every answer', (tester) async {
    await pumpSetup(tester, fakeSeams(FakeFirstRunPlatform(installs: [launcherInstall, standalone], runners: builds)));
    await pressContinue(tester);
    await tester.tap(find.byType(ZzmiInstallCard).at(1));
    await tester.pumpAndSettle();
    await pressContinue(tester);

    await pressText(tester, 'Show 1 older or other build');
    await tester.ensureVisible(find.widgetWithText(ProtonRow, 'Proton 9.0'));
    await tester.tap(find.widgetWithText(ProtonRow, 'Proton 9.0'));
    await tester.ensureVisible(find.byType(ZenithSwitch));
    await tester.tap(find.byType(ZenithSwitch));
    await tester.pumpAndSettle();
    await pressText(tester, 'Back');
    expect(card(tester, 1).selected, isTrue);
    await pressText(tester, 'Back');
    expect(find.text('Here’s what you’re getting'), findsOneWidget);

    await pressContinue(tester);
    expect(card(tester, 1).selected, isTrue);
    await pressContinue(tester);
    expect(tester.widget<ProtonRow>(find.widgetWithText(ProtonRow, 'Proton 9.0')).selected, isTrue);
    expect(tester.widget<ZenithSwitch>(find.byType(ZenithSwitch)).value, isFalse);
  });

  group('the write at the library step', () {
    Future<RecordedWrites> walkToLibrary(
      WidgetTester tester, {
      bool skipLaunch = false,
      List<String?> filePicks = const [],
      void Function(WidgetTester tester)? onLaunch,
      PrefixSuggestion suggestion = const PrefixSuggestion('/home/al/Games/umu/zzz', PrefixReason.holdsZzmi),
    }) async {
      final writes = RecordedWrites();
      await pumpSetup(
        tester,
        fakeSeams(
          FakeFirstRunPlatform(installs: [launcherInstall], runners: builds),
          writes: writes,
          filePicks: filePicks,
          suggestion: suggestion,
        ),
      );
      await pressContinue(tester);
      await pressContinue(tester);
      onLaunch?.call(tester);
      await tester.pumpAndSettle();
      if (skipLaunch) {
        await pressText(tester, 'Skip, do it in Settings later');
      } else {
        await pressContinue(tester);
      }
      expect(find.text('Where should your mods live?'), findsOneWidget);
      expect(writes.calls, isEmpty, reason: 'nothing is written before the library step');
      return writes;
    }

    const runner = '/home/al/.steam/root/compatibilitytools.d/dwproton-11.0-5/proton';

    testWidgets('writes in order, and an untouched launcher and arguments store their defaults', (tester) async {
      final writes = await walkToLibrary(tester);
      await pressContinue(tester);

      expect(writes.calls, [
        'check /home/al/ZZZ Mods $zzmiPath',
        'make /home/al/ZZZ Mods',
        'paths /home/al/ZZZ Mods $zzmiPath',
        'language en',
        'target null',
        'arguments null',
        'runner $runner',
        'umu true',
        'prefix /home/al/Games/umu/zzz',
      ]);
      expect(find.text('Bring in mods you already have'), findsWidgets);
      await pressText(tester, 'Finish');
      expect(completed, 1);
    });

    testWidgets('a picked launcher and edited arguments are stored', (tester) async {
      final writes = await walkToLibrary(tester, filePicks: ['/opt/XXMI/XXMI Launcher.exe']);
      await pressText(tester, 'Back');
      await tester.tap(find.text('Change').first);
      await tester.pumpAndSettle();
      await pressText(tester, 'Launch arguments');
      await tester.enterText(find.byType(TextField), '--xxmi ZZMI');
      await pressContinue(tester);
      await pressContinue(tester);

      expect(writes.calls, containsAllInOrder([
        'paths /home/al/ZZZ Mods $zzmiPath',
        'target /opt/XXMI/XXMI Launcher.exe',
        'arguments --xxmi ZZMI',
        'runner $runner',
      ]));
    });

    testWidgets('Skip stores every launching setting at its default', (tester) async {
      final writes = await walkToLibrary(tester, skipLaunch: true);
      await pressContinue(tester);
      expect(writes.calls.skip(4), ['target null', 'arguments null', 'runner null', 'umu true', 'prefix null']);
    });

    testWidgets('a second Continue after Back and Skip puts back the defaults the first one changed', (tester) async {
      final writes = await walkToLibrary(tester);
      await pressContinue(tester);
      expect(writes.calls, contains('runner $runner'));
      await pressText(tester, 'Back');
      await pressText(tester, 'Back');
      await pressText(tester, 'Skip, do it in Settings later');
      writes.calls.clear();
      await pressContinue(tester);

      expect(writes.calls, [
        'check /home/al/ZZZ Mods $zzmiPath',
        'make /home/al/ZZZ Mods',
        'paths /home/al/ZZZ Mods $zzmiPath',
        'language en',
        'target null',
        'arguments null',
        'runner null',
        'umu true',
        'prefix null',
      ]);
    });

    testWidgets('no prefix to suggest stores the default', (tester) async {
      final writes = await walkToLibrary(tester, suggestion: PrefixSuggestion.none);
      await pressContinue(tester);
      expect(writes.calls.last, 'prefix null');
    });

    testWidgets('a refused library writes nothing and says why under the folder', (tester) async {
      final writes = await walkToLibrary(tester);
      writes.refuseLibrary = const LibraryOverlapsLinksFolder('/home/al/ZZZ Mods', LibraryOverlap.inside);
      await pressContinue(tester);

      expect(writes.calls, ['check /home/al/ZZZ Mods $zzmiPath']);
      expect(find.text('Where should your mods live?'), findsOneWidget);
      expect(
        find.text(
          "The mods in /home/al/ZZZ Mods are within ZZMI's Mods folder, so ZZMI loads every one of them, on or off. "
          'Move your mods to a folder of their own and pick that one.',
        ),
        findsOneWidget,
      );
      expect(find.text('Bring in mods you already have'), findsOneWidget, reason: 'only the step list names it');
    });

    testWidgets('a folder outside the development sandbox writes nothing and says why under the folder', (tester) async {
      final writes = await walkToLibrary(tester);
      writes.refuseLibrary = const OutsideDevSandbox('/home/al/ZZZ Mods', '/home/al/.local/share/zenith-dev');
      await pressContinue(tester);

      expect(writes.calls, ['check /home/al/ZZZ Mods $zzmiPath']);
      expect(find.text('Where should your mods live?'), findsOneWidget);
      expect(
        find.text(
          'Development builds only use folders inside /home/al/.local/share/zenith-dev. /home/al/ZZZ Mods is outside it.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a library check that fails for another reason than an overlap says it, and saves nothing', (tester) async {
      final writes = await walkToLibrary(tester);
      writes.refuseLibrary = StateError('too many levels of symbolic links');
      await pressContinue(tester);

      expect(writes.calls, ['check /home/al/ZZZ Mods $zzmiPath']);
      expect(find.text("The library folder /home/al/ZZZ Mods couldn't be checked or made. Nothing was saved."), findsOneWidget);
    });

    testWidgets('a write that fails says which part was not saved, with the error behind Copy details', (tester) async {
      final writes = await walkToLibrary(tester);
      writes.languageFails = StateError('config.json is read-only');
      await pressContinue(tester);

      expect(find.text("Couldn't save the setup"), findsOneWidget);
      expect(find.text("The ZZMI folder and the library are saved, but the language couldn't be."), findsOneWidget);
      expect(find.textContaining('read-only'), findsNothing);
      expect(find.text('Copy details'), findsOneWidget);
      expect(find.text('Where should your mods live?'), findsOneWidget);
    });
  });

  group('answers that come late or not at all', () {
    testWidgets('a ZZMI search that fails leaves Choose a different folder', (tester) async {
      await pumpSetup(tester, fakeSeams(FakeFirstRunPlatform()..searchFails = StateError('search failed')));
      await pressContinue(tester);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(ChooseFolderCard), findsOneWidget);
    });

    test('a second ZZMI search waits for the first, and a folder picked meanwhile stays selected', () async {
      final platform = FakeFirstRunPlatform();
      final model = FindZzmiModel(fakeSeams(platform, picks: ['/games/ZZMI']));
      await model.search();

      platform
        ..installs = [launcherInstall]
        ..searchLater = Completer<void>();
      final searching = model.searchAgain();
      await model.searchAgain();
      expect(platform.zzmiSearches, 2);

      await model.chooseFolder('ZZMI folder');
      expect(model.installs, isNull, reason: 'the search still runs');
      platform.searchLater!.complete();
      await searching;
      expect([for (final install in model.installs!) install.path], [zzmiPath, '/games/ZZMI']);
      expect(model.selected, 1);
      expect(model.chosen!.path, '/games/ZZMI');
      model.dispose();
    });

    testWidgets('a ZZMI search left with Back shows its result on the return', (tester) async {
      final platform = FakeFirstRunPlatform();
      await pumpSetup(tester, fakeSeams(platform));
      await pressContinue(tester);
      platform
        ..installs = [launcherInstall]
        ..searchLater = Completer<void>();
      await tester.tap(find.text('check again'));
      await tester.pump();
      expect(continueEnabled(tester), isFalse);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      platform.searchLater!.complete();
      await tester.pumpAndSettle();

      await pressContinue(tester);
      expect(platform.zzmiSearches, 2);
      expect(card(tester, 0).selected, isTrue);
    });

    test('a ZZMI search that answers after the setup closed changes nothing', () async {
      final platform = FakeFirstRunPlatform();
      final model = FindZzmiModel(fakeSeams(platform));
      await model.search();
      platform.searchLater = Completer<void>();
      final searching = model.searchAgain();
      model.dispose();
      platform.searchLater!.complete();
      await searching;
    });

    testWidgets('a Proton scan that fails shows No Proton found with Check again', (tester) async {
      final platform = FakeFirstRunPlatform(installs: [launcherInstall], runners: builds)..scanFails = StateError('scan failed');
      await pumpSetup(tester, fakeSeams(platform));
      await pressContinue(tester);
      await pressContinue(tester);
      expect(find.text('No Proton found'), findsOneWidget);
      expect(continueEnabled(tester), isFalse);

      platform.scanFails = null;
      await pressText(tester, 'Check again');
      expect(find.text('No Proton found'), findsNothing);
      expect(continueEnabled(tester), isTrue);
    });

    test('Continue on Set up launching waits for the umu-run lookup and the prefix suggestion', () async {
      final platform = FakeFirstRunPlatform(runners: builds)..umuLater = Completer<String?>();
      final suggestion = Completer<PrefixSuggestion>();
      final model = LaunchModel(fakeSeams(platform, suggestionLater: suggestion));
      final opening = model.openFor(zzmiPath);
      await Future<void>.delayed(Duration.zero);
      expect(model.runner, isNotNull);
      expect(model.canContinue, isFalse);

      platform.umuLater!.complete('/usr/bin/umu-run');
      await Future<void>.delayed(Duration.zero);
      expect(model.canContinue, isFalse, reason: 'the prefix suggestion has not answered');

      suggestion.complete(PrefixSuggestion.none);
      await opening;
      expect(model.canContinue, isTrue);
      model.dispose();
    });

    test('another ZZMI folder forgets the launcher found beside the first', () async {
      final second = Completer<String?>();
      final model = LaunchModel(
        fakeSeams(
          FakeFirstRunPlatform(runners: builds),
          launcherFor: (zzmi) => zzmi == zzmiPath ? Future.value('$zzmiPath/../Resources/Bin/XXMI Launcher.exe') : second.future,
        ),
      );
      await model.openFor(zzmiPath);
      expect(model.launcherBeside, isNotNull);

      final opening = model.openFor('/mnt/games/ZZMI-old');
      expect(model.launcherBeside, isNull);
      expect(model.launcherRead, isFalse);
      second.complete(null);
      await opening;
      expect(model.launcherRead, isTrue);
      expect(model.launcher, isNull);
      model.dispose();
    });
  });

  testWidgets('writeFirstRunSetup writes the folders, then the language, then launching', (tester) async {
    final writes = RecordedWrites();
    await writeFirstRunSetup(
      const FirstRunSetup(
        language: 'uk',
        zzmiPath: '/z',
        libraryPath: '/l',
        launch: LaunchAnswers(runner: '/p/proton', useUmu: false, launchTarget: '/x.exe', arguments: '--a', prefix: '/pfx'),
      ),
      writes.writers,
    );
    expect(writes.calls, [
      'check /l /z',
      'make /l',
      'paths /l /z',
      'language uk',
      'target /x.exe',
      'arguments --a',
      'runner /p/proton',
      'umu false',
      'prefix /pfx',
    ]);
  });

  group('Windows', () {
    testWidgets('has no Set up launching: four steps, and Find ZZMI goes on to the library', (tester) async {
      final writes = RecordedWrites();
      await pumpSetup(
        tester,
        fakeSeams(FakeFirstRunPlatform(installs: [launcherInstall], throughWine: false), writes: writes),
      );
      expect(find.text('STEP 1 OF 4'), findsOneWidget);
      expect(find.text('Set up launching'), findsNothing);
      await pressContinue(tester);
      expect(find.text('STEP 2 OF 4'), findsOneWidget);
      await pressContinue(tester);
      expect(find.text('Where should your mods live?'), findsOneWidget);
      expect(find.text('STEP 3 OF 4'), findsOneWidget);

      await pressText(tester, 'Back');
      expect(find.text('Where is ZZMI?'), findsOneWidget);
      await pressContinue(tester);
      await pressContinue(tester);
      expect(writes.calls.last, 'language en', reason: 'Windows stores no launching settings');
    });
  });

  group('the frame', () {
    testWidgets('the panel takes the boards share of the width, and the step list ticks what is behind', (tester) async {
      await pumpSetup(tester, fakeSeams(FakeFirstRunPlatform(installs: [launcherInstall], runners: builds)));
      await pressContinue(tester);
      expect(FirstRunFrame.panelWidth(1440), closeTo(637.4, 0.1));
      expect(find.text('SET UP IN\nABOUT A MINUTE'), findsOneWidget);
      expect(find.text('Set up launching'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsWidgets);
      expect(tester.getTopLeft(find.text('STEP 2 OF 5')).dx, closeTo(637.4 + 64, 0.5));
    });

    testWidgets('below 900px the panel is hidden', (tester) async {
      await pumpSetup(tester, fakeSeams(FakeFirstRunPlatform(installs: [launcherInstall])), size: const Size(880, 700));
      expect(find.text('SET UP IN\nABOUT A MINUTE'), findsNothing);
      expect(find.text('Here’s what you’re getting'), findsOneWidget);
    });
  });

  testWidgets('a time within the month reads as how long ago, an older one as its month', (tester) async {
    final en = AppLocalizations(const Locale('en'));
    final uk = AppLocalizations(const Locale('uk'));
    await tester.runAsync(() => Future.wait([en.load(), uk.load()]));
    expect(whenLabel(en, firstRunNow.subtract(const Duration(days: 3)), firstRunNow), '3 days ago');
    expect(whenLabel(en, DateTime(2026, 3, 14), firstRunNow), 'in March');
    expect(whenLabel(en, DateTime(2025, 11, 2), firstRunNow), 'in November 2025');
    expect(whenLabel(uk, DateTime(2026, 3, 14), firstRunNow), 'у березні');
  });
}
