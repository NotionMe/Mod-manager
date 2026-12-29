import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/core/palette.dart';
import 'package:zenith/main.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/gamebanana/gamebanana.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/screens/components/downloads_panel.dart';
import 'package:zenith/screens/components/palette/command_palette.dart';
import 'package:zenith/screens/components/palette/command_palette_host.dart';
import 'package:zenith/screens/components/palette/palette_rows.dart';
import 'package:zenith/screens/components/zenith_controls.dart';
import 'package:zenith/screens/components/zenith_menu.dart';
import 'package:zenith/screens/dialogs/member_clash_modal.dart';
import 'package:zenith/screens/dialogs/update_modal.dart';
import 'package:zenith/screens/shell/keycap.dart';
import 'package:zenith/services/palette_search.dart';
import 'package:zenith/services/platform_service.dart';
import 'package:zenith/services/update_check.dart';
import 'package:zenith/utils/marketplace_providers.dart';
import 'package:zenith/utils/state_providers.dart';
import 'package:path/path.dart' as p;

import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/origin_shorthand.dart';
import 'support/palette_harness.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// The command palette on Ctrl K (`docs/command-palette.md`): when it opens, what it draws, its keys, and that each
/// result runs the code its own button runs.
void main() {
  ModInfo mod(
    String name, {
    String characterId = 'ellen',
    String? member,
    bool active = false,
    List<String> tags = const [],
    int? modId,
  }) => ModInfo(
    id: name,
    name: name,
    characterId: characterId,
    characterMember: member,
    isActive: active,
    tags: tags,
    origin: modId == null
        ? null
        : originFixture(
            modId: modId,
            modIdConfidence: OriginConfidence.exact,
            fileId: 1,
            versionConfidence: OriginConfidence.exact,
          ),
  );

  UpdateCheck withFile(int modId) => UpdateCheck(
    outcome: UpdateOutcome.updateAvailable,
    newerFiles: [GbFile(idRow: 2, file: 'f2.zip', dateAdded: DateTime.utc(2026, 10, 1))],
    subject: DownloadKey.base(modId),
  );

  /// The board's library: Ellen's four mods, Winter Maid Uniform on, Shark Hoodie Recolor with an update.
  List<ModInfo> board() => [
    mod('Winter Maid Uniform', active: true, tags: ['Outfit']),
    mod('Shark Hoodie Recolor', modId: 100),
    mod('Classic Long Skirt'),
    mod('Beach Day'),
  ];

  Future<ProviderContainer> pumpBoard(WidgetTester tester, {List<Override> overrides = const []}) async {
    final container = await pumpPaletteHost(tester, board(), overrides: overrides);
    container.read(modUpdateChecksProvider.notifier).state = {'Shark Hoodie Recolor': withFile(100)};
    await tester.pumpAndSettle();
    return container;
  }

  Finder palette() => find.byType(CommandPalette);

  /// The rows in the order drawn, by their title.
  List<String> rowTitles(WidgetTester tester) => [
    for (final row in tester.widgetList<PaletteRow>(find.byType(PaletteRow))) row.title.toPlainText(),
  ];

  PaletteRow currentRow(WidgetTester tester) =>
      tester.widgetList<PaletteRow>(find.byType(PaletteRow)).singleWhere((row) => row.current);

  Future<void> down(WidgetTester tester, [int times = 1]) async {
    for (var i = 0; i < times; i++) {
      await pressInPalette(tester, LogicalKeyboardKey.arrowDown);
    }
  }

  group('opening', () {
    testWidgets('Ctrl K opens it and closes it; Escape closes it', (tester) async {
      await pumpBoard(tester);
      expect(palette(), findsNothing);

      expect(await pressCtrlK(tester), isTrue);
      expectBuilt(CommandPalette);
      expect(await pressCtrlK(tester), isTrue);
      expect(palette(), findsNothing, reason: 'Ctrl K closes it whatever is typed');

      await openPalette(tester);
      await typeInPalette(tester, 'ell');
      await pressInPalette(tester, LogicalKeyboardKey.escape);
      expect(palette(), findsNothing, reason: 'Escape closes it rather than clearing the query');
    });

    testWidgets('a raise of the request opens it and closes it, as Ctrl K does', (tester) async {
      final container = await pumpBoard(tester);

      container.read(commandPaletteRequestProvider.notifier).state++;
      await tester.pumpAndSettle();
      expectBuilt(CommandPalette);

      container.read(commandPaletteRequestProvider.notifier).state++;
      await tester.pumpAndSettle();
      expect(palette(), findsNothing);
    });

    testWidgets('a held Ctrl K opens it once', (tester) async {
      await pumpBoard(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
      await tester.pump();
      expect(await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyK), isFalse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expectBuilt(CommandPalette);
    });

    testWidgets('it does not open over a dialog, the right-click menu or the Downloads panel', (tester) async {
      await pumpPaletteHost(
        tester,
        board(),
        page: Builder(
          builder: (context) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: () => showDialog<void>(context: context, builder: (_) => const Dialog(child: Text('a dialog'))),
                child: const Text('dialog'),
              ),
              TextButton(
                onPressed: () => showZenithMenu(
                  context,
                  title: 'menu',
                  position: const Offset(100, 100),
                  items: [ZenithMenuEntry(label: 'an entry', icon: Icons.check, onSelected: () {})],
                ),
                child: const Text('menu'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context, rootNavigator: true).push(DownloadsPanelRoute(context)),
                child: const Text('downloads'),
              ),
            ],
          ),
        ),
      );

      for (final (opener, over) in [('dialog', 'a dialog'), ('menu', 'an entry'), ('downloads', null)]) {
        await tester.tap(find.text(opener));
        await tester.pumpAndSettle();
        if (over != null) expect(find.text(over), findsOneWidget);
        expect(await pressCtrlK(tester), isFalse, reason: 'over $opener, Ctrl K is not the palette\'s');
        expect(palette(), findsNothing, reason: 'over $opener');
        Navigator.of(tester.element(find.byType(CommandPaletteHost)), rootNavigator: true).popUntil((r) => r.isFirst);
        await tester.pumpAndSettle();
      }
    });

    testWidgets('with the member clash popup over it, Ctrl K leaves both open, and Cancel changes nothing', (
      tester,
    ) async {
      final temp = await tester.runAsync(() => TempLibrary.create(prefix: 'zzz_palette_clash_'));
      for (final name in ['Battle Maid', 'Gala Night']) {
        temp!.createMod(name);
        temp.write(name, '$name.ini', '[TextureOverrideBody]\nps-t0 = R\n');
      }
      final container = await pumpPaletteHost(tester, [
        mod('Battle Maid', characterId: 'sunbringer', member: 'eldreda', active: true),
        mod('Gala Night', characterId: 'sunbringer'),
      ], overrides: temp!.overrides);
      await openPalette(tester);
      await typeInPalette(tester, 'gala');
      await down(tester);
      expect(await pressInPalette(tester, LogicalKeyboardKey.space), isTrue);
      expectBuilt(MemberClashModal);

      expect(await pressCtrlK(tester), isFalse);
      expect(find.byType(MemberClashModal), findsOneWidget);
      expectBuilt(CommandPalette);

      await tester.tap(find.text('Cancel'));
      await settleIo(tester);
      expect(find.byType(MemberClashModal), findsNothing);
      expectBuilt(CommandPalette);
      final mods = {for (final m in container.read(modsProvider)) m.id: m.isActive};
      expect(mods, {'Battle Maid': true, 'Gala Night': false});
      expect(Link(p.join(temp.saveMods.path, 'Gala Night')).existsSync(), isFalse);
    });
  });

  group('the board', () {
    testWidgets('"ell" draws the board\'s frame', (tester) async {
      await pumpBoard(tester);
      await openPalette(tester);
      await typeInPalette(tester, 'ell');
      final colors = ZenithPalette.of(tester.element(palette()));

      expect(find.text('CHARACTERS'), findsOneWidget);
      expect(find.text('MODS'), findsOneWidget);
      expect(find.text('ACTIONS'), findsOneWidget);
      expect(rowTitles(tester), [
        'Ellen Joe',
        'Winter Maid Uniform',
        'Shark Hoodie Recolor',
        'Beach Day',
        'Classic Long Skirt',
        'Turn on Shark Hoodie Recolor for Ellen',
        'Find Ellen Joe mods on GameBanana',
        'Turn off every mod for Ellen',
      ]);

      // The current row: filled and ringed, naming Enter.
      final current = find.byWidgetPredicate((w) => w is PaletteRow && w.current);
      final box = tester.widget<Container>(find.descendant(of: current, matching: find.byType(Container)).first);
      expect((box.decoration! as BoxDecoration).color, colors.commandCurrent);
      expect(((box.foregroundDecoration! as BoxDecoration).border! as Border).top.color, colors.fieldBorder);
      expect(find.descendant(of: current, matching: find.text('Open')), findsOneWidget);
      expect(find.descendant(of: current, matching: find.widgetWithText(Keycap, 'Enter')), findsOneWidget);

      final active = tester.widget<ZenithBadge>(find.widgetWithText(ZenithBadge, 'Active'));
      expect(active.tone.background, colors.badgeOn.background);
      final update = tester.widget<ZenithBadge>(find.widgetWithText(ZenithBadge, 'Update'));
      expect(update.tone.background, colors.badgeUpdate.background);
      // The row's semantics leave out its children, so its label names the badges.
      String label(String title) =>
          tester.widgetList<PaletteRow>(find.byType(PaletteRow)).singleWhere((r) => r.title.toPlainText() == title).semanticLabel;
      expect(label('Winter Maid Uniform'), 'Winter Maid Uniform, Ellen Joe, Active');
      expect(label('Shark Hoodie Recolor'), 'Shark Hoodie Recolor, Ellen Joe, Update');

      // "Ell" in the accent at 600 in every line that has it: the name, four character lines, three sentences.
      var marked = 0;
      for (final text in tester.widgetList<RichText>(find.descendant(of: palette(), matching: find.byType(RichText)))) {
        text.text.visitChildren((span) {
          if (span is TextSpan &&
              span.text == 'Ell' &&
              span.style?.color == colors.accent &&
              span.style?.fontWeight == FontWeight.w600) {
            marked++;
          }
          return true;
        });
      }
      expect(marked, 8);

      expect(find.text('Move'), findsOneWidget);
      expect(find.text('Open'), findsNWidgets(2), reason: 'the current row and the footer');
      expect(find.text('Turn on or off'), findsNothing, reason: 'Space acts only after an arrow key');
      expect(find.widgetWithText(Keycap, 'Esc'), findsOneWidget);
    });

    testWidgets('Down from the last row lands on the first, Up from the first on the last', (tester) async {
      await pumpBoard(tester);
      await openPalette(tester);
      await typeInPalette(tester, 'ell');

      await pressInPalette(tester, LogicalKeyboardKey.arrowUp);
      expect(currentRow(tester).title.toPlainText(), 'Turn off every mod for Ellen');
      expect(find.text('Run'), findsNWidgets(2), reason: 'Enter runs an action, on the row and in the footer');
      await down(tester);
      expect(currentRow(tester).title.toPlainText(), 'Ellen Joe');
      await down(tester);
      expect(currentRow(tester).title.toPlainText(), 'Winter Maid Uniform', reason: 'the group label is skipped');
    });

    testWidgets('a click on the Esc keycap, a group label or the footer leaves the keys with the field', (
      tester,
    ) async {
      await pumpBoard(tester);
      await openPalette(tester);
      await typeInPalette(tester, 'ell');

      final expected = ['Winter Maid Uniform', 'Shark Hoodie Recolor', 'Beach Day'];
      final targets = [
        find.descendant(of: palette(), matching: find.widgetWithText(Keycap, 'Esc')),
        find.text('MODS'),
        find.text('Move'),
      ];
      for (final (i, target) in targets.indexed) {
        await tester.tapAt(tester.getCenter(target), kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expectBuilt(CommandPalette);
        expect(await pressInPalette(tester, LogicalKeyboardKey.arrowDown), isTrue);
        expect(currentRow(tester).title.toPlainText(), expected[i]);
      }
    });

    testWidgets('after the query changes, the current row is still in view', (tester) async {
      await pumpPaletteHost(tester, [
        for (var i = 10; i < 30; i++) mod('Alpha $i', tags: ['Alpha']),
      ]);
      await openPalette(tester);
      await typeInPalette(tester, 'a');
      // Up to the last row, at the foot of a long list; "al" no longer lists it, so the first row is current.
      await pressInPalette(tester, LogicalKeyboardKey.arrowUp);
      await typeInPalette(tester, 'al');
      final view = tester.getRect(find.descendant(of: palette(), matching: find.byType(SingleChildScrollView)));
      final row = tester.getRect(find.byWidgetPredicate((w) => w is PaletteRow && w.current));
      expect(view.top <= row.top && row.bottom <= view.bottom, isTrue, reason: 'the current row $row is out of $view');
    });

    testWidgets('a typed change starts on the first row, even when the current entry is still listed', (tester) async {
      await pumpPaletteHost(tester, [
        ModInfo(id: 'Beach Day', name: 'Beach Day', characterId: 'ellen', isActive: false, isFavorite: true),
        mod('Winter Maid Uniform', active: true),
      ]);
      await openPalette(tester);
      expect(currentRow(tester).title.toPlainText(), 'Beach Day', reason: 'the favourite heads the empty list');

      await typeInPalette(tester, 'ell');
      expect(currentRow(tester).title.toPlainText(), 'Ellen Joe');
    });

    testWidgets('Down to Launch game, then ">", lands on the first action with Space back in the field', (tester) async {
      await pumpBoard(tester);
      await openPalette(tester);
      for (var i = 0; i < 30 && currentRow(tester).title.toPlainText() != 'Launch game'; i++) {
        await pressInPalette(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(currentRow(tester).title.toPlainText(), 'Launch game');

      await typeInPalette(tester, '>');
      final first = tester.widgetList<PaletteRow>(find.byType(PaletteRow)).first;
      expect(first.current, isTrue, reason: 'the first action, not Launch game further down');
      expect(first.title.toPlainText(), isNot('Launch game'));
    });

    testWidgets('a library change that drops the current mod moves to the first row and gives Space back', (
      tester,
    ) async {
      final mods = [mod('Beach Ball', characterId: 'cat_misc'), mod('Beach Day', characterId: 'cat_misc')];
      final container = await pumpPaletteHost(tester, mods);
      await openPalette(tester);
      await typeInPalette(tester, 'beach');
      await pressInPalette(tester, LogicalKeyboardKey.arrowDown);
      expect(currentRow(tester).title.toPlainText(), 'Beach Day');
      expect(find.text('Turn on or off'), findsOneWidget, reason: 'Space is armed on the mod Down reached');

      container.read(libraryProvider.notifier).put([mods.first]);
      await tester.pumpAndSettle();
      expectBuilt(CommandPalette);

      expect(currentRow(tester).title.toPlainText(), 'Beach Ball');
      expect(find.text('Turn on or off'), findsNothing, reason: 'no arrow key reached Beach Ball');
      expect(await pressInPalette(tester, LogicalKeyboardKey.space), isFalse, reason: 'Space is the field\'s again');
    });

    testWidgets('a library change that keeps the current mod keeps it and the arrow-key state', (tester) async {
      final mods = [mod('Beach Ball', characterId: 'cat_misc'), mod('Beach Day', characterId: 'cat_misc')];
      final container = await pumpPaletteHost(tester, mods);
      await openPalette(tester);
      await typeInPalette(tester, 'beach');
      await pressInPalette(tester, LogicalKeyboardKey.arrowDown);

      container.read(libraryProvider.notifier).put([...mods, mod('Beach Umbrella', characterId: 'cat_misc')]);
      await tester.pumpAndSettle();

      expect(currentRow(tester).title.toPlainText(), 'Beach Day');
      expect(find.text('Turn on or off'), findsOneWidget);
    });
  });

  group('Space', () {
    late TempLibrary temp;

    Future<ProviderContainer> pumpOnDisk(WidgetTester tester, List<ModInfo> mods) async {
      temp = (await tester.runAsync(() => TempLibrary.create(prefix: 'zzz_palette_space_')))!;
      for (final m in mods) {
        temp.createMod(m.name);
        temp.write(m.name, '${m.name}.ini', '[TextureOverrideBody]\nps-t0 = R\n');
        if (m.isActive) Link(p.join(temp.saveMods.path, m.name)).createSync(temp.modFolder(m.name).path);
      }
      final container = await pumpPaletteHost(tester, mods, overrides: temp.overrides);
      container.read(modUpdateChecksProvider.notifier).state = {'Shark Hoodie Recolor': withFile(100)};
      await tester.pumpAndSettle();
      return container;
    }

    bool linked(String name) => Link(p.join(temp.saveMods.path, name)).existsSync();
    bool isOn(ProviderContainer container, String id) => container.read(modsProvider).firstWhere((m) => m.id == id).isActive;

    Future<bool> space(WidgetTester tester) async {
      late bool handled;
      await tester.runAsync(() async {
        handled = await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      return handled;
    }

    testWidgets('types until an arrow key reaches a mod row; then turns it on and off and the palette stays', (
      tester,
    ) async {
      final mods = board()..[0] = mod('Winter Maid Uniform', tags: ['Outfit']);
      final container = await pumpOnDisk(tester, mods);
      await openPalette(tester);
      await typeInPalette(tester, 'ell');

      expect(await space(tester), isFalse, reason: 'before an arrow key, Space is the field\'s');
      await down(tester, 2);
      expect(currentRow(tester).title.toPlainText(), 'Beach Day');
      expect(find.text('Turn on or off'), findsOneWidget);

      expect(await space(tester), isTrue);
      expect(linked('Beach Day'), isTrue);
      expect(isOn(container, 'Beach Day'), isTrue);
      expectBuilt(CommandPalette);

      expect(await space(tester), isTrue);
      expect(linked('Beach Day'), isFalse, reason: 'pressed again on the mod as it is now, it turns off');
      expect(isOn(container, 'Beach Day'), isFalse);

      await typeInPalette(tester, 'ell ');
      expect(await space(tester), isFalse, reason: 'typing gives Space back to the field');
      expect(find.text('Turn on or off'), findsNothing);
    });

    testWidgets('does nothing while a bulk action runs: no toggle, nothing typed, the list still in hand', (
      tester,
    ) async {
      final container = await pumpOnDisk(tester, board());
      await openPalette(tester);
      await typeInPalette(tester, 'ell');
      await down(tester, 2);
      container.read(allModsBulkRunningProvider.notifier).state = true;
      await tester.pumpAndSettle();

      expect(find.text('Turn on or off'), findsNothing);
      expect(await space(tester), isTrue, reason: 'taken, so the field does not type it');
      expect(linked('Shark Hoodie Recolor'), isFalse);
      final field = tester.widget<TextField>(find.descendant(of: palette(), matching: find.byType(TextField)));
      expect(field.controller!.text, 'ell');

      container.read(allModsBulkRunningProvider.notifier).state = false;
      await tester.pumpAndSettle();
      expect(currentRow(tester).title.toPlainText(), 'Shark Hoodie Recolor');
      expect(find.text('Turn on or off'), findsOneWidget, reason: 'the arrow key\'s hold on the list outlived it');
    });

    testWidgets('held down over the member clash popup, it acts once: a repeat does not press Cancel', (tester) async {
      final container = await pumpOnDisk(tester, [
        mod('Battle Maid', characterId: 'sunbringer', member: 'eldreda', active: true),
        mod('Gala Night', characterId: 'sunbringer'),
      ]);
      await openPalette(tester);
      await typeInPalette(tester, 'gala');
      await down(tester);
      await tester.runAsync(() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expectBuilt(MemberClashModal);

      await tester.runAsync(() async {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(find.byType(MemberClashModal), findsOneWidget, reason: 'the held key\'s repeats leave the popup open');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.byType(MemberClashModal), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await settleIo(tester);
      expect(isOn(container, 'Gala Night'), isFalse);
      expect(linked('Battle Maid'), isTrue);
    });

    testWidgets('a toggle moves the Active badge and no row; Turn on after it leaves the mod on', (tester) async {
      final container = await pumpOnDisk(tester, board());
      await openPalette(tester);
      await typeInPalette(tester, 'ell');
      final before = rowTitles(tester);
      await down(tester, 2);
      expect(currentRow(tester).title.toPlainText(), 'Shark Hoodie Recolor');

      await space(tester);
      expect(isOn(container, 'Shark Hoodie Recolor'), isTrue);
      expect(rowTitles(tester), before, reason: 'turning a mod on never reorders the rows');
      expect(currentRow(tester).title.toPlainText(), 'Shark Hoodie Recolor');
      final shark = find.ancestor(of: find.text('Shark Hoodie Recolor'), matching: find.byType(PaletteRow));
      expect(find.descendant(of: shark, matching: find.widgetWithText(ZenithBadge, 'Active')), findsOneWidget);

      await down(tester, 3);
      expect(currentRow(tester).title.toPlainText(), 'Turn on Shark Hoodie Recolor for Ellen');
      await tester.runAsync(() async {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(palette(), findsNothing);
      expect(isOn(container, 'Shark Hoodie Recolor'), isTrue, reason: 'Turn on names the state, so it stays on');
      expect(linked('Shark Hoodie Recolor'), isTrue);
    });
  });

  group('Turn off every mod', () {
    testWidgets('turns off exactly Ellen\'s mods that are on, and nothing while a switch press is in flight', (
      tester,
    ) async {
      final temp = (await tester.runAsync(() => TempLibrary.create(prefix: 'zzz_palette_off_')))!;
      final mods = [...board(), mod('Anby Jacket', characterId: 'anby', active: true)];
      for (final m in mods) {
        temp.createMod(m.name);
        temp.write(m.name, '${m.name}.ini', '[TextureOverrideBody]\nps-t0 = R\n');
      }
      await tester.runAsync(() async {
        for (final m in mods.where((m) => m.isActive)) {
          Link(p.join(temp.saveMods.path, m.name)).createSync(temp.modFolder(m.name).path);
        }
      });
      final container = await pumpPaletteHost(tester, mods, overrides: temp.overrides);
      bool linked(String name) => Link(p.join(temp.saveMods.path, name)).existsSync();

      Future<void> runTurnOff() async {
        await openPalette(tester);
        await typeInPalette(tester, 'ell');
        await pressInPalette(tester, LogicalKeyboardKey.arrowUp);
        expect(currentRow(tester).title.toPlainText(), 'Turn off every mod for Ellen');
      }

      // A switch press that starts after the list was made refuses it.
      await runTurnOff();
      final held = Completer<bool>();
      final press = container.read(libraryTogglesProvider.notifier).run('Anby Jacket', () => held.future);
      await tester.runAsync(() async {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(linked('Winter Maid Uniform'), isTrue);
      held.complete(true);
      await tester.runAsync(() => press);

      await runTurnOff();
      await tester.runAsync(() async {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        for (var i = 0; i < 200 && container.read(allModsBulkRunningProvider); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await settleIo(tester);
      expect(linked('Winter Maid Uniform'), isFalse);
      expect(linked('Anby Jacket'), isTrue, reason: 'only the mods of the character the query names');
    });

    testWidgets('leaves on a mod of the character turned on since the list was made, which was never a row', (
      tester,
    ) async {
      final temp = (await tester.runAsync(() => TempLibrary.create(prefix: 'zzz_palette_off_rows_')))!;
      // Nine of Ellen's mods: the Mods group shows eight, and Coat H, last by name, is not one of them.
      final mods = [
        mod('Winter Maid Uniform', active: true),
        for (final letter in ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H']) mod('Coat $letter'),
      ];
      for (final m in mods) {
        temp.createMod(m.name);
        temp.write(m.name, '${m.name}.ini', '[TextureOverrideBody]\nps-t0 = R\n');
      }
      Link(p.join(temp.saveMods.path, 'Winter Maid Uniform')).createSync(temp.modFolder('Winter Maid Uniform').path);
      final container = await pumpPaletteHost(tester, mods, overrides: temp.overrides);
      bool linked(String name) => Link(p.join(temp.saveMods.path, name)).existsSync();

      await openPalette(tester);
      await typeInPalette(tester, 'ell');
      expect(rowTitles(tester), isNot(contains('Coat H')));
      await pressInPalette(tester, LogicalKeyboardKey.arrowUp);
      expect(currentRow(tester).title.toPlainText(), 'Turn off every mod for Ellen');

      // Coat H goes on from elsewhere while the palette is open.
      Link(p.join(temp.saveMods.path, 'Coat H')).createSync(temp.modFolder('Coat H').path);
      container.read(libraryProvider.notifier).put([
        for (final m in mods) m.id == 'Coat H' ? m.copyWith(isActive: true) : m,
      ]);
      await tester.pumpAndSettle();
      expect(currentRow(tester).title.toPlainText(), 'Turn off every mod for Ellen');

      await tester.runAsync(() async {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        for (var i = 0; i < 200 && container.read(allModsBulkRunningProvider); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await settleIo(tester);
      expect(linked('Winter Maid Uniform'), isFalse, reason: 'a row with its Active badge');
      expect(linked('Coat H'), isTrue, reason: 'never a row, so out of sight');
    });
  });

  group('Enter', () {
    Future<ProviderContainer> enterOn(WidgetTester tester, String query, {int downs = 0, ProviderContainer? on}) async {
      final container = on ?? await pumpBoard(tester);
      await openPalette(tester);
      await typeInPalette(tester, query);
      await down(tester, downs);
      await pressInPalette(tester, LogicalKeyboardKey.enter);
      expect(palette(), findsNothing, reason: 'the palette closes before a result runs');
      return container;
    }

    testWidgets('on a character, the Characters view on that row, as the user\'s own pick', (tester) async {
      final container = await pumpBoard(tester);
      container.read(openModPageProvider.notifier).state = const ModPageRequest('Beach Day', pageKey: 'Beach Day');
      container.read(destinationProvider.notifier).state = AppDestination.loadouts;
      await enterOn(tester, 'ell', on: container);

      expect(container.read(selectedCharacterIdProvider), 'ellen');
      expect(container.read(characterPickedByUserProvider), isTrue);
      expect(container.read(openModPageProvider), isNull);
      expect(container.read(destinationProvider), AppDestination.characters);
    });

    testWidgets('on a mod, its page: over Characters from Browse, over All mods from All mods', (tester) async {
      final container = await pumpBoard(tester);
      container.read(destinationProvider.notifier).state = AppDestination.browse;
      await enterOn(tester, 'winter', on: container);
      expect(container.read(destinationProvider), AppDestination.characters);
      expect(container.read(openModPageProvider)?.modId, 'Winter Maid Uniform');
      expect(container.read(selectedModIdProvider), 'Winter Maid Uniform');

      container.read(openModPageProvider.notifier).state = null;
      container.read(destinationProvider.notifier).state = AppDestination.allMods;
      await enterOn(tester, 'beach', on: container);
      expect(container.read(destinationProvider), AppDestination.allMods);
      expect(container.read(openModPageProvider)?.modId, 'Beach Day');
    });

    testWidgets('on a tag, All mods narrowed to it, on All with no search', (tester) async {
      final container = await pumpBoard(tester);
      container.read(allModsFilterProvider.notifier).state = AllModsFilter.active;
      container.read(allModsSearchProvider.notifier).state = 'maid';
      await enterOn(tester, 'outfit', downs: 1, on: container);

      expect(container.read(allModsTagProvider), 'Outfit');
      expect(container.read(allModsFilterProvider), AllModsFilter.all);
      expect(container.read(allModsSearchProvider), '');
      expect(container.read(destinationProvider), AppDestination.allMods);
    });

    testWidgets('on a page, the sidebar\'s own rule; Downloads opens its panel; a section opens Settings on it', (
      tester,
    ) async {
      final container = await enterOn(tester, 'loadouts');
      expect(container.read(destinationProvider), AppDestination.loadouts);

      await enterOn(tester, 'downloads', on: container);
      expect(container.read(downloadsPanelRequestProvider), 1);

      await enterOn(tester, 'storage', on: container);
      expect(container.read(destinationProvider), AppDestination.settings);
      expect(container.read(settingsSectionProvider), SettingsSection.storage);
    });

    testWidgets('Find Ellen Joe mods on GameBanana goes to Browse with no search text', (tester) async {
      final container = await pumpBoard(
        tester,
        overrides: [characterSkinsTreeProvider.overrideWith((ref) async => CharacterSkinsTree.empty)],
      );
      container.read(marketplaceQueryProvider.notifier).state = const MarketplaceQuery(text: 'maid');
      await enterOn(tester, 'ell', downs: 6, on: container);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();

      expect(container.read(destinationProvider), AppDestination.browse);
      expect(container.read(marketplaceQueryProvider).text, '');
    });

    testWidgets('Check all for updates reaches the check once, and is not listed while a check runs', (tester) async {
      var fetches = 0;
      final container = await pumpPaletteHost(
        tester,
        board(),
        updateFetcher: (ids) async {
          fetches++;
          return const <GbMod>[];
        },
      );
      container.read(libraryCheckRunningProvider.notifier).state = true;
      await openPalette(tester);
      await typeInPalette(tester, '>check');
      expect(find.text('Check all for updates'), findsNothing);
      await pressInPalette(tester, LogicalKeyboardKey.escape);

      container.read(libraryCheckRunningProvider.notifier).state = false;
      await enterOn(tester, '>check', on: container);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(fetches, 1);
    });

    testWidgets('Update N mods opens the list of mods to update', (tester) async {
      final container = await pumpBoard(tester);
      await openPalette(tester);
      await typeInPalette(tester, '>update');
      expect(find.text('Update 1 mod'), findsOneWidget);
      await pressInPalette(tester, LogicalKeyboardKey.enter);

      expect(container.read(updateModalOpenProvider), isTrue);
      expect(find.byType(UpdateModal), findsOneWidget);
    });

    testWidgets('with nothing found, the one row searches GameBanana for the query', (tester) async {
      final container = await pumpBoard(tester);
      container.read(marketplaceQueryProvider.notifier).state = const MarketplaceQuery(typeId: 7);
      await openPalette(tester);
      await typeInPalette(tester, 'zzqx');

      expect(find.text('No results for “zzqx”'), findsOneWidget);
      expect(find.text("Try a character, a mod's name, a tag or an action."), findsOneWidget);
      expect(currentRow(tester).title.toPlainText(), 'Search GameBanana for “zzqx”');
      await pressInPalette(tester, LogicalKeyboardKey.enter);

      expect(container.read(marketplaceQueryProvider).text, 'zzqx');
      expect(container.read(marketplaceQueryProvider).typeId, 7, reason: 'the chips stay as they were');
      expect(container.read(marketplaceSearchSetProvider), 1, reason: "Browse's box is told to show it");
      expect(container.read(destinationProvider), AppDestination.browse);
    });
  });

  group('modes and locales', () {
    testWidgets('">" lists only the global actions and says so in the footer', (tester) async {
      await pumpBoard(tester);
      await openPalette(tester);
      await typeInPalette(tester, '>');

      expect(find.text('Actions only'), findsOneWidget);
      expect(find.text('CHARACTERS'), findsNothing);
      expect(find.text('PAGES'), findsNothing);
      for (final row in tester.widgetList<PaletteEntryRow>(find.byType(PaletteEntryRow))) {
        expect(row.entry, isA<ActionEntry>().having((a) => a.groupId, 'groupId', isNull));
      }
      expect(rowTitles(tester), contains('Launch game'));

      await typeInPalette(tester, '>zzqx');
      expect(find.text('No action matches “zzqx”'), findsOneWidget);
      expect(find.byType(PaletteRow), findsNothing, reason: 'no Search GameBanana row in ">" mode');
    });

    testWidgets('Launch game is listed only while the game is closed', (tester) async {
      final container = await pumpBoard(tester);
      container
          .read(gameWatchProvider.notifier)
          .launched(
            const LaunchRequest(executable: '/games/XXMI Launcher.exe', arguments: ''),
            const LaunchResult(LaunchOutcome.started),
          );
      await openPalette(tester);
      await typeInPalette(tester, '>');
      expect(rowTitles(tester), isNotEmpty);
      expect(rowTitles(tester), isNot(contains('Launch game')));
    });

    testWidgets('in Ukrainian it matches a page by its own label and counts 21 mods as "21 мод"', (tester) async {
      final mods = [for (var i = 0; i < 21; i++) mod('Ellen $i', active: i == 0)];
      await pumpPaletteHost(tester, mods, locale: const Locale('uk'));
      await openPalette(tester);

      await typeInPalette(tester, 'набори');
      expect(rowTitles(tester), ['Набори']);

      await typeInPalette(tester, 'ell');
      expect(find.textContaining('21 мод · 1 увімкнено'), findsOneWidget);
    });

    testWidgets('builds on paper', (tester) async {
      await pumpPaletteHost(tester, board(), brightness: Brightness.light);
      await openPalette(tester);
      await typeInPalette(tester, 'ell');
      final colors = ZenithPalette.of(tester.element(palette()));
      final box = tester.widget<Container>(
        find.descendant(of: find.byWidgetPredicate((w) => w is PaletteRow && w.current), matching: find.byType(Container)).first,
      );
      expect((box.decoration! as BoxDecoration).color, colors.commandCurrent);
      expect(colors.commandCurrent, isNot(ZenithPalette.dark(AccentChoice.violet).commandCurrent));
    });
  });

  testWidgets('the main screen hosts it: Ctrl K opens it there', (tester) async {
    final temp = await tester.runAsync(() => TempLibrary.create(prefix: 'zzz_palette_main_'));
    final container = testContainer(
      overrides: [libraryOf(const []), appUpdateCheckOnLaunchProvider.overrideWith((ref) => false), ...temp!.overrides],
    );
    addTearDown(container.dispose);
    await pumpLocalized(tester, const MainScreen(), container: container, settle: false);
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expectBuilt(CommandPalette);
  });
}
