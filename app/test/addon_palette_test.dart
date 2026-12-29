import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenith/models/addon.dart';
import 'package:zenith/screens/addons/addon_clash_dialog.dart';
import 'package:zenith/screens/components/palette/command_palette.dart';
import 'package:zenith/screens/components/palette/command_palette_host.dart';
import 'package:zenith/screens/components/palette/palette_rows.dart';
import 'package:zenith/services/addons/addon_catalog.dart';
import 'package:zenith/services/palette_search.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/addons_page_rig.dart';
import 'support/all_mods_harness.dart' show loadTableFonts;
import 'support/localized_harness.dart';
import 'support/reshade_rig.dart';

const _rabbit = AddonId.rabbitFx;
const _censor = AddonId.censorRemover;

/// The addons in the command palette, over a real library.
void main() {
  late AddonsPageRig addons;

  setUp(() async => addons = await AddonsPageRig.create());

  Future<void> pump(
    WidgetTester tester,
    ProviderContainer container, {
    Locale locale = const Locale('en'),
  }) async {
    await loadTableFonts(tester);
    await pumpLocalized(
      tester,
      const CommandPaletteHost(child: Center(child: Text('the page'))),
      container: container,
      locale: locale,
      settle: false,
    );
    container.read(commandPaletteRequestProvider.notifier).state++;
    await tester.pump();
    await settleIo(tester);
    expectBuilt(CommandPalette);
  }

  Future<void> type(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextField), query);
    await settleIo(tester);
  }

  Finder rowOf(AddonId id) => find.byWidgetPredicate(
    (w) =>
        w is PaletteEntryRow &&
        switch (w.entry) {
          AddonEntry(id: final it) => it == id,
          _ => false,
        },
  );
  Finder inRow(AddonId id, String text) => find.descendant(
    of: rowOf(id),
    matching: find.textContaining(text, findRichText: true),
  );
  final hint = find.text('Turn on or off');

  Future<void> key(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.runAsync(() async {
      await tester.sendKeyEvent(key);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await settleIo(tester);
  }

  /// Moves the current row onto the addon's, by arrow key.
  Future<void> reach(WidgetTester tester, AddonId id) async {
    for (var i = 0; i < 20; i++) {
      await key(tester, LogicalKeyboardKey.arrowDown);
      if (tester.widget<PaletteEntryRow>(rowOf(id)).current) return;
    }
    fail('no arrow key reaches the row');
  }

  bool isOn(ProviderContainer container, AddonId id) =>
      container.read(addonModsProvider)[id]!.isActive;

  testWidgets('each is found by the names a user types, installed or not', (
    tester,
  ) async {
    final container = await addons.open(tester);
    await pump(tester, container);
    for (final (query, id) in [
      ('RabbitFX', _rabbit),
      ('rabbitfx', _rabbit),
      ('rabbit fx', _rabbit),
      ('fx', _rabbit),
      ('shader cache', _rabbit),
      ('remove censoring', _rabbit),
      ('remover', _censor),
      ('hideuid', AddonId.hideUid),
      ('photos', AddonId.hideUid),
      ('network status', AddonId.hideUid),
      ('agent viewer', AddonId.agentViewer),
      ('green screen', AddonId.agentViewer),
      ('rotation speed', AddonId.agentViewer),
      ('universal', AddonId.universalHideUi),
      ('reshade', AddonId.reShade),
      ('outlines', _censor),
    ]) {
      await type(tester, query);
      for (final other in AddonId.values) {
        expect(
          rowOf(other),
          other == id ? findsOneWidget : findsNothing,
          reason: '$query, ${other.name}',
        );
      }
    }
    expect(
      inRow(_censor, 'No outlines'),
      findsOneWidget,
      reason: 'the row says what matched',
    );
    expect(inRow(_censor, 'Not installed'), findsOneWidget);
  });

  testWidgets('censor finds both, the one it names first', (tester) async {
    final container = await addons.open(tester);
    await pump(tester, container);
    await type(tester, 'censor');
    expect(
      tester.getTopLeft(rowOf(_censor)).dy,
      lessThan(tester.getTopLeft(rowOf(_rabbit)).dy),
    );
    expect(inRow(_rabbit, 'Remove censoring'), findsOneWidget);
  });

  testWidgets('a word they share finds every one of them', (tester) async {
    final container = await addons.open(tester);
    await pump(tester, container);
    // RabbitFX, Censor Remover, the Rotation speed of Agent Viewer, and ReShade.
    await type(tester, 'r');
    expect(
      find.byWidgetPredicate(
        (w) => w is PaletteEntryRow && w.entry is AddonEntry,
      ),
      findsNWidgets(4),
    );
  });

  testWidgets('is found by the English name of its setting in Ukrainian', (
    tester,
  ) async {
    final container = await addons.open(tester);
    await pump(tester, container, locale: const Locale('uk'));
    for (final (query, id) in [
      ('outlines', _censor),
      ('контурів', _censor),
      ('shader cache', _rabbit),
      ('кеш', _rabbit),
      ('remove censoring', _rabbit),
      ('цензуру', _rabbit),
      ('network status', AddonId.hideUid),
      ('кутку', AddonId.hideUid),
      ('green screen', AddonId.agentViewer),
      ('обертання', AddonId.agentViewer),
    ]) {
      await type(tester, query);
      expect(rowOf(id), findsOneWidget, reason: query);
    }
  });

  testWidgets('Enter opens its card', (tester) async {
    final container = await addons.open(tester);
    await pump(tester, container);
    await type(tester, 'rabbit');
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.byType(CommandPalette), findsNothing);
    expect(container.read(destinationProvider), AppDestination.addons);
    expect(container.read(addonInViewProvider), _rabbit);
  });

  testWidgets('shows whether it is on and has an update', (tester) async {
    final container = await addons.open(
      tester,
      installed: {_rabbit},
      on: {_rabbit},
      fileIds: {_rabbit: 10},
    );
    await pump(tester, container);
    await type(tester, 'rabbit');
    expect(inRow(_rabbit, 'Active'), findsOneWidget);
    expect(inRow(_rabbit, 'Update'), findsOneWidget);
    expect(inRow(_rabbit, 'Not installed'), findsNothing);
  });

  testWidgets('Space after an arrow key is its switch', (tester) async {
    final container = await addons.open(tester, installed: {_rabbit});
    await pump(tester, container);
    await type(tester, 'rabbit');
    expect(hint, findsNothing);
    await reach(tester, _rabbit);
    expect(hint, findsOneWidget);
    await key(tester, LogicalKeyboardKey.space);
    expect(isOn(container, _rabbit), isTrue);
    expect(find.byType(CommandPalette), findsOneWidget);
    await key(tester, LogicalKeyboardKey.space);
    expect(isOn(container, _rabbit), isFalse);
    await closeCards(tester, container);
  });

  testWidgets('Space asks over the palette when the other addon is on', (
    tester,
  ) async {
    final container = await addons.open(
      tester,
      installed: {_rabbit, _censor},
      on: {_censor},
    );
    await pump(tester, container);
    await type(tester, 'rabbit');
    await reach(tester, _rabbit);
    await key(tester, LogicalKeyboardKey.space);
    expect(find.byType(AddonClashDialog), findsOneWidget);
    await press(
      tester,
      find.descendant(
        of: find.byType(AddonClashDialog),
        matching: find.byType(FilledButton),
      ),
    );
    await settleIo(tester);
    expect(isOn(container, _rabbit), isTrue);
    expect(isOn(container, _censor), isFalse);
    expect(find.byType(CommandPalette), findsOneWidget);
    await closeCards(tester, container);
  });

  testWidgets('while a job runs on it Space does nothing and is not offered', (
    tester,
  ) async {
    final container = await addons.open(tester, installed: {_rabbit});
    await pump(tester, container);
    await type(tester, 'rabbit');
    await reach(tester, _rabbit);
    container.read(addonWorkProvider.notifier).state = {
      _rabbit: (kind: AddonWorkKind.updating, progress: null),
    };
    await tester.pump();
    expect(hint, findsNothing);
    expect(
      tester
          .widget<PaletteRow>(
            find.descendant(
              of: rowOf(_rabbit),
              matching: find.byType(PaletteRow),
            ),
          )
          .semanticActions,
      isNull,
    );
    await key(tester, LogicalKeyboardKey.space);
    expect(isOn(container, _rabbit), isFalse);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'rabbit',
    );
  });

  testWidgets('Space is not its switch while it is not installed', (
    tester,
  ) async {
    final container = await addons.open(tester);
    await pump(tester, container);
    await type(tester, 'rabbit');
    await reach(tester, _rabbit);
    expect(hint, findsNothing);
  });

  testWidgets('a copy that was not moved keeps its row among the mods', (
    tester,
  ) async {
    final container = await addons.open(tester, copies: {_rabbit});
    await pump(tester, container);
    await type(tester, 'rabbit');
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is PaletteEntryRow &&
            w.entry == ModEntry(modId: addonCatalog[_rabbit]!.folderName),
      ),
      findsOneWidget,
    );
    expect(rowOf(_rabbit), findsOneWidget);
    expect(inRow(_rabbit, 'Not installed'), findsNothing);
  });

  group('ReShade', () {
    const id = AddonId.reShade;
    late ReShadeRig rig;
    late ProviderContainer container;

    setUp(() async {
      rig = await ReShadeRig.create();
      container = rig.container();
    });

    Future<void> open(WidgetTester tester) async {
      await tester.runAsync(() async {
        await container.read(libraryProvider.future);
        await container.read(reShadeProvider.future);
      });
      await pump(tester, container);
      await type(tester, 'reshade');
      await reach(tester, id);
    }

    testWidgets('is there before it is installed, without a switch', (
      tester,
    ) async {
      await open(tester);
      expect(inRow(id, 'Not installed'), findsOneWidget);
      expect(hint, findsNothing);
      await key(tester, LogicalKeyboardKey.enter);
      expect(container.read(destinationProvider), AppDestination.addons);
      expect(container.read(addonInViewProvider), id);
    });

    testWidgets('has Space as its switch', (tester) async {
      await tester.runAsync(() => rig.place(version: '6.8.0'));
      await open(tester);
      expect(inRow(id, 'Not installed'), findsNothing);
      expect(inRow(id, 'Active'), findsOneWidget);
      expect(inRow(id, 'Update'), findsOneWidget);
      expect(hint, findsOneWidget);

      for (final on in [false, true]) {
        await key(tester, LogicalKeyboardKey.space);
        await until(
          tester,
          () => container.read(reShadeProvider).value!.on == on,
          'it is ${on ? 'on' : 'off'}',
        );
        await settleIo(tester);
        expect(inRow(id, 'Active'), on ? findsOneWidget : findsNothing);
      }
      expect(find.byType(CommandPalette), findsOneWidget);
      expect(cards(container), isEmpty);
    });

    testWidgets('has no switch while a setting of it downloads', (
      tester,
    ) async {
      await tester.runAsync(rig.place);
      await open(tester);
      expect(hint, findsOneWidget);
      container.read(addonWorkProvider.notifier).state = {
        id: (kind: AddonWorkKind.downloading, progress: null),
      };
      await tester.pump();
      expect(hint, findsNothing);
      await key(tester, LogicalKeyboardKey.space);
      await settleIo(tester);
      expect(inRow(id, 'Active'), findsOneWidget);
      container.read(addonWorkProvider.notifier).state = {};
    });

    testWidgets('says why Space did nothing', (tester) async {
      await tester.runAsync(rig.place);
      rig.launcherRuns = () => true;
      await open(tester);
      await key(tester, LogicalKeyboardKey.space);
      await until(tester, () => cards(container).isNotEmpty, 'a card says so');
      expect(cards(container).single.title, "Couldn't turn off ReShade");
      expect(inRow(id, 'Active'), findsOneWidget);
      await closeCards(tester, container);
    });
  }, skip: !Platform.isLinux);

  testWidgets('the Addons page is among the pages', (tester) async {
    final container = await addons.open(tester);
    await pump(tester, container);
    final page = find.byWidgetPredicate(
      (w) =>
          w is PaletteEntryRow &&
          w.entry == const PageEntry(page: AppDestination.addons),
    );
    expect(page, findsOneWidget);
    final settings = find.byWidgetPredicate(
      (w) =>
          w is PaletteEntryRow &&
          w.entry == const PageEntry(page: AppDestination.settings),
    );
    expect(settings, findsOneWidget, reason: 'every page fits the group');
    await type(tester, 'addons');
    expect(page, findsOneWidget);
    await key(tester, LogicalKeyboardKey.enter);
    expect(container.read(destinationProvider), AppDestination.addons);
  });
}
