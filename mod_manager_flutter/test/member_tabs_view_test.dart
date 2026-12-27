import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/core/button_feedback.dart' show KeyboardFocusRing;
import 'package:mod_manager_flutter/core/palette.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/screens/components/character_tile.dart';
import 'package:mod_manager_flutter/screens/components/member_tabs_bar.dart';
import 'package:mod_manager_flutter/screens/components/mod_card_widget.dart';
import 'package:mod_manager_flutter/screens/components/mods_toolbar.dart';
import 'package:mod_manager_flutter/screens/components/zenith_controls.dart' show AccentDiamond, DashedBox;
import 'package:mod_manager_flutter/screens/components/zenith_switch.dart';
import 'package:mod_manager_flutter/screens/dialogs/member_clash_modal.dart';
import 'package:mod_manager_flutter/utils/member_tabs.dart';
import 'package:mod_manager_flutter/utils/notifications.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';
import 'package:mod_manager_flutter/utils/zzz_characters.dart';
import 'package:path/path.dart' as p;

import 'support/held_write.dart';
import 'support/link_fails_under.dart';
import 'support/localized_harness.dart';
import 'support/mods_screen_harness.dart';
import 'support/temp_library.dart';

/// The Library page of an agent with members: the tile row, the sections on Everything, the whole tab's note, the
/// drop card's copy per tab and the switch that asks first (`docs/library-screen.md` §18).
void main() {
  late TempLibrary temp;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_member_tabs_');
  });

  ModInfo sun(String name, {String? member, bool on = false}) =>
      ModInfo(id: name, name: name, characterId: 'sunbringer', characterMember: member, isActive: on);

  // The Members board's small library: Battle Maid and Dracie Hoodie on.
  final small = [
    sun('Gala Night'),
    sun('Summer Trio'),
    sun('Knight Armor Recolor'),
    sun('Battle Maid', member: 'eldreda', on: true),
    sun('Long Hair Edit', member: 'eldreda'),
    sun('Red Ribbon', member: 'eldreda'),
    sun('Formal Coat', member: 'lindverne'),
    sun('Dracie Hoodie', member: 'dracaene', on: true),
    sun('Twin Tails', member: 'dracaene'),
  ];

  Finder tile(MemberTab tab) => find.byKey(ValueKey(tab));
  Finder inTile(MemberTab tab, Finder matching) => find.descendant(of: tile(tab), matching: matching);
  Finder section(MemberTab tab) => find.byKey(ValueKey(('section', tab)));

  Future<ProviderContainer> pumpSunbringer(WidgetTester tester, List<ModInfo> mods, {Size? size}) =>
      pumpModsScreen(tester, temp, mods, selected: 'sunbringer', surfaceSize: size ?? const Size(1200, 800));

  testWidgets('an agent with members shows Everything, All three and each of them, with counts', (tester) async {
    await pumpSunbringer(tester, small);

    final expected = {
      const MemberTab.everything(): ('Everything', '9'),
      const MemberTab.whole(): ('All three', '3'),
      const MemberTab.member('eldreda'): ('Eldreda', '3'),
      const MemberTab.member('lindverne'): ('Lindverne', '1'),
      const MemberTab.member('dracaene'): ('Dracaene', '2'),
    };
    for (final MapEntry(key: tab, value: (name, count)) in expected.entries) {
      expect(inTile(tab, find.text(name)), findsOneWidget, reason: name);
      expect(inTile(tab, find.text(count)), findsOneWidget, reason: '$name holds $count');
    }
    // In the board's order, left to right.
    final lefts = [for (final tab in expected.keys) tester.getTopLeft(tile(tab)).dx];
    expect(lefts, [...lefts]..sort());
  });

  testWidgets('each tile says what that member wears now', (tester) async {
    await pumpSunbringer(tester, small);

    expect(inTile(const MemberTab.everything(), find.text('2 active')), findsOneWidget);
    expect(inTile(const MemberTab.whole(), find.text('None active')), findsOneWidget);
    expect(inTile(const MemberTab.member('eldreda'), find.text('Battle Maid')), findsOneWidget);
    expect(inTile(const MemberTab.member('eldreda'), find.byType(AccentDiamond)), findsOneWidget, reason: 'the ◆');
    expect(inTile(const MemberTab.member('lindverne'), find.text('Default look')), findsOneWidget);
    expect(inTile(const MemberTab.member('lindverne'), find.byType(AccentDiamond)), findsNothing);
    expect(inTile(const MemberTab.member('dracaene'), find.text('Dracie Hoodie')), findsOneWidget);
    expect(inTile(const MemberTab.member('dracaene'), find.byType(AccentDiamond)), findsOneWidget);
    expect(find.byTooltip('Battle Maid'), findsOneWidget, reason: "a member's own mod is named alone");
  });

  testWidgets('turning on a mod for all three updates every tile', (tester) async {
    final container = await pumpSunbringer(tester, small);

    container.read(libraryProvider.notifier).put([
      for (final mod in small) mod.copyWith(isActive: mod.id == 'Gala Night'),
    ]);
    await tester.pumpAndSettle();

    for (final tab in const [
      MemberTab.whole(),
      MemberTab.member('eldreda'),
      MemberTab.member('lindverne'),
      MemberTab.member('dracaene'),
    ]) {
      expect(inTile(tab, find.text('Gala Night')), findsOneWidget, reason: '$tab');
    }
    expect(inTile(const MemberTab.everything(), find.text('1 active')), findsOneWidget);
    expect(find.byTooltip('Gala Night, for all three'), findsOneWidget);
    expect(find.byTooltip('Gala Night, a mod for all three'), findsNWidgets(3));
  });

  testWidgets('a member wearing two mods names the first and counts the rest', (tester) async {
    final container = await pumpSunbringer(tester, small);
    container.read(oneAtATimeProvider.notifier).state = {'sunbringer': false};
    container.read(libraryProvider.notifier).put([
      for (final mod in small) mod.copyWith(isActive: mod.isActive || mod.id == 'Gala Night'),
    ]);
    await tester.pumpAndSettle();

    expect(inTile(const MemberTab.member('eldreda'), find.text('Battle Maid +1')), findsOneWidget);
    expect(inTile(const MemberTab.member('lindverne'), find.text('Gala Night')), findsOneWidget);
  });

  testWidgets('the tile row stays pinned as the grid scrolls', (tester) async {
    final many = [for (var i = 0; i < 60; i++) sun('Eldreda ${'$i'.padLeft(2, '0')}', member: 'eldreda')];
    await pumpSunbringer(tester, many);
    final everything = inTile(const MemberTab.everything(), find.text('Everything'));
    final before = tester.getTopLeft(everything).dy;
    Color lineUnderBar() {
      final box = tester.widget<DecoratedBox>(
        find.ancestor(of: find.byType(MemberTabsBar), matching: find.byType(DecoratedBox)).first,
      );
      return ((box.decoration as BoxDecoration).border! as Border).bottom.color;
    }

    // With the wheel: a press on a card would pick the card up rather than scroll.
    Future<void> wheel(double dy) async {
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(pointer.hover(tester.getCenter(pageScrollable())));
      await tester.sendEventToBinding(pointer.scroll(Offset(0, dy)));
      await tester.pumpAndSettle();
    }

    expect(lineUnderBar(), Colors.transparent, reason: 'nothing is under the bar yet');

    await wheel(3000);
    final pinned = tester.getTopLeft(everything).dy;
    expect(pinned, lessThan(before), reason: 'the header scrolled away above it');
    expect(everything.hitTestable(), findsOneWidget);
    final palette = ZenithPalette.of(tester.element(find.byType(MemberTabsBar)));
    expect(lineUnderBar(), palette.divider, reason: 'the cards slide under a line');

    final scrolled = pagePosition(tester).pixels;
    await wheel(1000);
    expect(pagePosition(tester).pixels, greaterThan(scrolled));
    expect(tester.getTopLeft(everything).dy, pinned);
    expect(everything.hitTestable(), findsOneWidget);
    await tester.tap(tile(const MemberTab.member('eldreda')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Everything shows a section per group, the whole agent first, and leaves out empty ones',
      (tester) async {
    final noLindverne = [for (final mod in small) if (mod.characterMember != 'lindverne') mod];
    await pumpSunbringer(tester, noLindverne, size: const Size(1200, 3000));

    final order = const [MemberTab.whole(), MemberTab.member('eldreda'), MemberTab.member('dracaene')];
    for (final tab in order) {
      expect(section(tab), findsOneWidget, reason: '$tab');
    }
    expect(section(const MemberTab.member('lindverne')), findsNothing);
    final tops = [for (final tab in order) tester.getTopLeft(section(tab)).dy];
    expect(tops, [...tops]..sort());

    expect(
      find.descendant(of: section(const MemberTab.whole()), matching: find.text('All three')),
      findsOneWidget,
    );
    expect(find.text('3 mods · each one changes Eldreda, Lindverne and Dracaene'), findsOneWidget);
    expect(find.descendant(of: section(const MemberTab.member('dracaene')), matching: find.text('2 mods')),
        findsOneWidget);
    expect(find.byTooltip('Find mods for all three'), findsOneWidget);
    expect(find.byTooltip('Find mods for Eldreda'), findsOneWidget);

    // Each section's cards sit under its own title.
    final battle = tester.getTopLeft(cardOf('Battle Maid')).dy;
    expect(battle, greaterThan(tops[1]));
    expect(battle, lessThan(tops[2]));
  });

  testWidgets("Everything's sections follow the chips, leaving out a group the filter empties", (tester) async {
    final container = await pumpSunbringer(tester, small, size: const Size(1200, 3000));
    container.read(modGridFilterProvider.notifier).state = ModGridFilter.active;
    await tester.pumpAndSettle();

    expect(section(const MemberTab.whole()), findsNothing, reason: 'none of its mods is on');
    expect(section(const MemberTab.member('eldreda')), findsOneWidget);
    expect(find.descendant(of: section(const MemberTab.member('eldreda')), matching: find.text('1 mod')),
        findsOneWidget);
  });

  testWidgets('the whole tab says what each mod there changes', (tester) async {
    await pumpSunbringer(tester, small);
    const note = 'Each mod here changes Eldreda, Lindverne and Dracaene.';
    expect(find.text(note), findsNothing, reason: 'Everything says it in its section instead');

    await tester.tap(tile(const MemberTab.whole()));
    await tester.pumpAndSettle();

    expect(find.text(note), findsOneWidget);
    expect(section(const MemberTab.whole()), findsNothing, reason: 'one group, no titles');
    expect(cardOf('Gala Night'), findsOneWidget);
    expect(cardOf('Battle Maid'), findsNothing);
  });

  testWidgets('the drop card says where a drop lands on each tab', (tester) async {
    final container = await pumpSunbringer(tester, small, size: const Size(1200, 3000));
    container.read(characterPickedByUserProvider.notifier).state = true;
    await tester.pumpAndSettle();

    expect(find.text('Drop it on one of them above, or here to let its name decide.'), findsOneWidget);

    await tester.tap(tile(const MemberTab.whole()));
    await tester.pumpAndSettle();
    expect(find.text("Dropped here, it's added for all three."), findsOneWidget);

    await tester.tap(tile(const MemberTab.member('eldreda')));
    await tester.pumpAndSettle();
    expect(find.text("Dropped here, it's added for Eldreda."), findsOneWidget);
  });

  testWidgets('a tab with no mods shows the drop card rather than "no results"', (tester) async {
    final noLindverne = [for (final mod in small) if (mod.characterMember != 'lindverne') mod];
    final container = await pumpSunbringer(tester, noLindverne);
    container.read(characterPickedByUserProvider.notifier).state = true;

    await tester.tap(tile(const MemberTab.member('lindverne')));
    await tester.pumpAndSettle();
    expect(find.text('No mods here with this filter'), findsNothing);
    expect(find.text("Dropped here, it's added for Lindverne."), findsOneWidget);

    // A chip on an empty tab still shows where a drop lands, as on a character with no mods.
    container.read(modGridFilterProvider.notifier).state = ModGridFilter.active;
    await tester.pumpAndSettle();
    expect(find.text('No mods here with this filter'), findsNothing);
    expect(find.text("Dropped here, it's added for Lindverne."), findsOneWidget);
  });

  testWidgets('a card whose turn-on would ask says so on its switch', (tester) async {
    await pumpSunbringer(tester, small, size: const Size(1200, 3000));
    const asks = 'Asks first: this turns off mods of the others';
    Finder switchTip(String id) => find.ancestor(
          of: find.descendant(of: cardOf(id), matching: find.byType(ZenithSwitch)),
          matching: find.byTooltip(asks),
        );

    // Battle Maid and Dracie Hoodie are on: a mod for all three would turn them off.
    expect(switchTip('Gala Night'), findsOneWidget);
    // Inside Eldreda, the mod it turns off is in view.
    expect(switchTip('Long Hair Edit'), findsNothing);
    expect(switchTip('Battle Maid'), findsNothing, reason: 'it is on');
  });

  testWidgets("One at a time's tooltip says each of them wears one mod", (tester) async {
    await pumpSunbringer(tester, small);
    expect(
      find.descendant(
        of: find.byType(ModsToolbar),
        matching: find.byTooltip('Each of them wears one mod at a time. A mod for all three counts for each of them.'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a tile is picked by Enter once Tab reaches it, and by a screen reader pressing it', (tester) async {
    final handle = tester.ensureSemantics();
    final container = await pumpSunbringer(tester, small);

    bool focusIn(MemberTab tab) {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused == null) return false;
      final tileElement = tile(tab).evaluate().single;
      var inside = false;
      focused.visitAncestorElements((e) {
        inside = e == tileElement;
        return !inside;
      });
      return inside;
    }

    const eldreda = MemberTab.member('eldreda');
    for (var i = 0; i < 60 && !focusIn(eldreda); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(focusIn(eldreda), isTrue, reason: "Tab reaches Eldreda's tile");
    expect(inTile(eldreda, find.byType(KeyboardFocusRing)), findsOneWidget, reason: 'the focus ring');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(currentMemberTabProvider), eldreda);

    tester.semantics.tap(find.semantics.byLabel('Lindverne, 1 mod, default look'));
    await tester.pumpAndSettle();
    expect(container.read(currentMemberTabProvider), const MemberTab.member('lindverne'));
    handle.dispose();
  });

  group('moving a mod (docs/agent-members.md §6.2)', () {
    const eldreda = MemberTab.member('eldreda');
    const lindverne = MemberTab.member('lindverne');
    const dracaene = MemberTab.member('dracaene');

    /// The Library on Sunbringer's Eldreda tab, over [mods], with the game running when [gameRunning].
    Future<ProviderContainer> pumpEldreda(WidgetTester tester, List<ModInfo> mods, {bool gameRunning = false}) async {
      final container = await pumpModsScreen(
        tester,
        temp,
        mods,
        selected: 'sunbringer',
        surfaceSize: const Size(1200, 800),
        services: [...temp.overrides, isGameRunningProvider.overrideWithValue(() async => gameRunning)],
      );
      pickMemberTab(container, 'sunbringer', eldreda);
      await tester.pumpAndSettle();
      return container;
    }

    /// [mods] on disk with their members in their sidecars, those that are on linked.
    Future<void> install(WidgetTester tester, List<ModInfo> mods) async {
      for (final m in mods) {
        temp.createMod(m.id);
        temp.write(m.id, '${m.id}.ini', '[TextureOverrideBody]\n');
        await tester.runAsync(() async {
          await temp.service.setModCharacter(m.id, 'sunbringer', member: m.characterMember);
          if (m.isActive) await temp.service.activateMod(m.id);
        });
      }
    }

    /// Presses [id]'s card with the mouse and moves it over [target], the button still down.
    Future<TestGesture> holdOver(WidgetTester tester, String id, Finder target) async {
      final gesture = await tester.startGesture(tester.getCenter(cardOf(id)), kind: PointerDeviceKind.mouse);
      await gesture.moveTo(tester.getCenter(target));
      await tester.pump();
      return gesture;
    }

    /// Lets go, in the real zone, so the move's reads and writes complete ([tapWithIo]).
    Future<void> drop(WidgetTester tester, TestGesture gesture) async {
      await tester.runAsync(() async {
        await gesture.up();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await settleIo(tester);
      await tester.pumpAndSettle();
    }

    Map<String, dynamic> sidecar(String id) =>
        jsonDecode(File(p.join(temp.modFolder(id).path, '.zzz-mod-manager', 'metadata.json')).readAsStringSync())
            as Map<String, dynamic>;
    bool linked(String id) => Link(p.join(temp.saveMods.path, id)).existsSync();
    ModInfo current(ProviderContainer container, String id) => container.read(modsProvider).firstWhere((m) => m.id == id);

    testWidgets('dragging a card onto a tile moves it, and Cancel in the popup leaves it where it was', (tester) async {
      final mods = [
        sun('Battle Maid', member: 'eldreda', on: true),
        sun('Long Hair Edit', member: 'eldreda'),
        sun('Dracie Hoodie', member: 'dracaene', on: true),
      ];
      await install(tester, mods);
      final container = await pumpEldreda(tester, mods);

      // A mod that is off moves with nothing asked.
      await drop(tester, await holdOver(tester, 'Long Hair Edit', tile(lindverne)));
      expect(find.byType(MemberClashModal), findsNothing);
      expect(current(container, 'Long Hair Edit').characterMember, 'lindverne');
      expect(sidecar('Long Hair Edit')['character_member'], 'lindverne');
      expect(cardOf('Long Hair Edit'), findsNothing, reason: "it left Eldreda's tab");

      // Battle Maid on, moved to all three, would turn off Dracie Hoodie: it asks.
      await drop(tester, await holdOver(tester, 'Battle Maid', tile(const MemberTab.whole())));
      expect(find.text('Move Battle Maid?'), findsOneWidget);
      await tapWithIo(tester, find.text('Cancel'));

      expect(find.byType(MemberClashModal), findsNothing);
      expect(current(container, 'Battle Maid').characterMember, 'eldreda');
      expect(sidecar('Battle Maid')['character_member'], 'eldreda');
      expect([linked('Battle Maid'), linked('Dracie Hoodie')], [true, true], reason: 'Cancel changes nothing');

      // Confirmed, it moves and the member mod goes off.
      await drop(tester, await holdOver(tester, 'Battle Maid', tile(const MemberTab.whole())));
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, 'Move Battle Maid'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await settleIo(tester);
      await tester.pumpAndSettle();

      expect(current(container, 'Battle Maid').characterMember, isNull);
      expect(sidecar('Battle Maid').containsKey('character_member'), isFalse);
      expect([linked('Battle Maid'), linked('Dracie Hoodie')], [true, false]);
      expect(current(container, 'Dracie Hoodie').isActive, isFalse);
    });

    testWidgets("the card left in the grid while dragged draws its dashed border over the card's fill",
        (tester) async {
      final boundary = GlobalKey();
      await pumpLocalized(
        tester,
        Center(
          child: RepaintBoundary(
            key: boundary,
            child: SizedBox(width: 240, height: 260, child: ModCardWidget(mod: sun('Battle Maid'), dragged: true)),
          ),
        ),
      );
      final palette = ZenithPalette.of(tester.element(find.byType(ModCardWidget)));

      final edges = (await tester.runAsync(() async {
        final image = await (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        Color at(int x, int y) {
          final i = (y * image.width + x) * 4;
          return Color.fromARGB(bytes.getUint8(i + 3), bytes.getUint8(i), bytes.getUint8(i + 1), bytes.getUint8(i + 2));
        }

        return (
          left: {for (var y = 40; y < 200; y++) at(0, y)},
          top: {for (var x = 40; x < 200; x++) at(x, 0)},
        );
      }))!;

      expect(edges.left, contains(palette.check), reason: 'the dashes show on the left edge');
      expect(edges.left, contains(palette.card), reason: 'between the dashes, the card');
      expect(edges.top, contains(palette.check));
    });

    /// Confirms the popup's "Move Battle Maid", in the real zone.
    Future<void> confirmMove(WidgetTester tester) async {
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, 'Move Battle Maid'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await settleIo(tester);
      await tester.pumpAndSettle();
    }

    testWidgets("a move whose switch-off fails says the mod wasn't moved, and leaves it where it was", (tester) async {
      temp = (await tester.runAsync(
        () => TempLibrary.create(prefix: 'zzz_member_unlink_', platform: UnlinkFailsUnder('Dracie Hoodie')),
      ))!;
      final mods = [
        sun('Battle Maid', member: 'eldreda', on: true),
        sun('Dracie Hoodie', member: 'dracaene', on: true),
      ];
      await install(tester, mods);
      final container = await pumpEldreda(tester, mods);

      await drop(tester, await holdOver(tester, 'Battle Maid', tile(const MemberTab.whole())));
      await confirmMove(tester);

      final card = container.read(notificationsProvider).single;
      expect(card.kind, NotificationKind.error);
      expect(card.title, 'Mod not moved');
      expect(card.body, 'Battle Maid');
      expect(current(container, 'Battle Maid').characterMember, 'eldreda');
      expect(sidecar('Battle Maid')['character_member'], 'eldreda');
      expect([linked('Battle Maid'), linked('Dracie Hoodie')], [true, true]);
    });

    testWidgets('a move dropped while a bulk action runs waits for it to end, then moves', (tester) async {
      final mods = [sun('Long Hair Edit', member: 'eldreda')];
      await install(tester, mods);
      final container = await pumpEldreda(tester, mods);
      container.read(allModsBulkRunningProvider.notifier).state = true;

      await drop(tester, await holdOver(tester, 'Long Hair Edit', tile(lindverne)));
      expect(current(container, 'Long Hair Edit').characterMember, 'eldreda', reason: 'the bulk action still runs');
      expect(sidecar('Long Hair Edit')['character_member'], 'eldreda');

      await tester.runAsync(() async {
        container.read(allModsBulkRunningProvider.notifier).state = false;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await settleIo(tester);
      await tester.pumpAndSettle();

      expect(current(container, 'Long Hair Edit').characterMember, 'lindverne');
      expect(sidecar('Long Hair Edit')['character_member'], 'lindverne');
      expect(container.read(libraryTogglesProvider), 0);
    });

    testWidgets('a move confirmed while a write began on its mod waits for the write, then asks again',
        (tester) async {
      final mods = [
        sun('Battle Maid', member: 'eldreda', on: true),
        sun('Dracie Hoodie', member: 'dracaene', on: true),
      ];
      await install(tester, mods);
      final container = await pumpEldreda(tester, mods);

      await drop(tester, await holdOver(tester, 'Battle Maid', tile(const MemberTab.whole())));
      expect(find.text('Move Battle Maid?'), findsOneWidget);
      late HeldWrite write;
      await tester.runAsync(() async => write = holdWrite(container, 'Battle Maid'));
      await tester.pump();
      await confirmMove(tester);

      expect(current(container, 'Battle Maid').characterMember, 'eldreda', reason: 'nothing moves during the write');
      expect(sidecar('Battle Maid')['character_member'], 'eldreda');
      expect(linked('Dracie Hoodie'), isTrue, reason: 'nothing is switched off before the move lands');

      await tester.runAsync(() async {
        await write.release();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(find.text('Move Battle Maid?'), findsOneWidget, reason: 'it asks again, on the library as it is now');

      await confirmMove(tester);
      expect(current(container, 'Battle Maid').characterMember, isNull);
      expect(linked('Dracie Hoodie'), isFalse);
      expect(container.read(libraryTogglesProvider), 0);
    });

    testWidgets('with the game running, a move that switched mods off says to press F10, with no Undo',
        (tester) async {
      final mods = [
        sun('Battle Maid', member: 'eldreda', on: true),
        sun('Long Hair Edit', member: 'eldreda'),
        sun('Dracie Hoodie', member: 'dracaene', on: true),
      ];
      await install(tester, mods);
      final container = await pumpEldreda(tester, mods, gameRunning: true);

      // Off, it switches nothing off: no reminder.
      await drop(tester, await holdOver(tester, 'Long Hair Edit', tile(lindverne)));
      expect(container.read(notificationsProvider), isEmpty);

      await drop(tester, await holdOver(tester, 'Battle Maid', tile(const MemberTab.whole())));
      await confirmMove(tester);

      final card = container.read(notificationsProvider).single;
      expect(card.title, 'Battle Maid is on');
      expect(card.keycap, 'F10');
      expect(card.actions, isEmpty);
    });

    testWidgets('a move to a member whose own mod is off switches nothing off and says nothing', (tester) async {
      final mods = [sun('Battle Maid', member: 'eldreda', on: true)];
      await install(tester, mods);
      final container = await pumpEldreda(tester, mods, gameRunning: true);

      await drop(tester, await holdOver(tester, 'Battle Maid', tile(lindverne)));

      expect(current(container, 'Battle Maid').characterMember, 'lindverne');
      expect(linked('Battle Maid'), isTrue);
      expect(container.read(notificationsProvider), isEmpty);
    });

    testWidgets('the other tiles get a dashed outline while a card drags, Everything and the own group do not',
        (tester) async {
      await pumpEldreda(tester, small);

      final gesture = await holdOver(tester, 'Battle Maid', tile(lindverne));

      for (final tab in const [MemberTab.whole(), dracaene]) {
        expect(inTile(tab, find.byType(DashedBox)), findsOneWidget, reason: '$tab');
      }
      for (final tab in const [MemberTab.everything(), eldreda]) {
        expect(inTile(tab, find.byType(DashedBox)), findsNothing, reason: '$tab');
      }
      expect(inTile(lindverne, find.text('Move it here')), findsOneWidget, reason: 'the tile under the pointer');
      expect(inTile(lindverne, find.byType(DashedBox)), findsNothing, reason: 'it fills instead');
      expect(find.text('Drop it on one of them, or on another character in the list.'), findsOneWidget);
      expect(find.text('from Eldreda'), findsOneWidget, reason: 'the slip under the pointer');
      final left = find.ancestor(of: find.byType(ModCardWidget), matching: find.byType(Opacity));
      expect(tester.widget<Opacity>(left.first).opacity, 0.35, reason: 'the card left in the grid fades');
      expect(tester.widget<ModCardWidget>(find.descendant(of: left.first, matching: find.byType(ModCardWidget))).dragged,
          isTrue);

      // Let go over Everything, which takes nothing: the drag ends with nothing moved.
      await gesture.moveTo(tester.getCenter(tile(const MemberTab.everything())));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byType(DashedBox).evaluate().where((e) => e.findAncestorWidgetOfExactType<MemberTabsBar>() != null),
          isEmpty);
      expect(find.text('Drop it on one of them, or on another character in the list.'), findsNothing);
    });
  });

  group('the bar alone', () {
    // A made-up agent with five members, which the roster can't produce.
    const five = CharacterData(
      id: 'sunbringer',
      briefName: 'Quintet',
      attribute: AgentAttribute.fire,
      members: [
        CharacterMember(id: 'm1', name: 'Aster'),
        CharacterMember(id: 'm2', name: 'Briar'),
        CharacterMember(id: 'm3', name: 'Cedar'),
        CharacterMember(id: 'm4', name: 'Dahlia'),
        CharacterMember(id: 'm5', name: 'Elm'),
      ],
    );

    Future<void> pumpBar(WidgetTester tester, CharacterData agent, List<MemberTile> tiles, {double width = 888}) async {
      await pumpLocalized(
        tester,
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, child: MemberTabsBar(agent: agent)),
        ),
        overrides: [
          memberTilesProvider.overrideWithValue(tiles),
          currentMemberTabProvider.overrideWithValue(const MemberTab.everything()),
        ],
      );
      expectBuilt(MemberTabsBar);
    }

    MemberTile empty(MemberTab tab, int count) => (tab: tab, count: count, wearing: const [], hasUpdate: false);

    testWidgets('a five-member agent shows seven tiles', (tester) async {
      await pumpBar(tester, five, [
        empty(const MemberTab.everything(), 15),
        empty(const MemberTab.whole(), 5),
        for (final m in five.members) empty(MemberTab.member(m.id), 2),
      ]);

      expect(find.byType(MemberTabTile), findsNWidgets(7));
      expect(inTile(const MemberTab.whole(), find.text('All five')), findsOneWidget);
      for (final m in five.members) {
        expect(inTile(MemberTab.member(m.id), find.text(m.name)), findsOneWidget);
        expect(inTile(MemberTab.member(m.id), find.text(m.label)), findsOneWidget, reason: 'its initials tile');
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets("the tile row's tiles paint at the board's size", (tester) async {
      final sunbringer = characterById('sunbringer')!;
      // Wide enough for one row in the test font, whose glyphs are wider than Geist's: the board's 888px with it.
      const width = 960.0;
      await pumpBar(tester, sunbringer, [
        empty(const MemberTab.everything(), 9),
        empty(const MemberTab.whole(), 3),
        for (final m in sunbringer.members) empty(MemberTab.member(m.id), 2),
      ], width: width);

      final everything = tester.getRect(tile(const MemberTab.everything()));
      final members = [for (final m in sunbringer.members) tester.getRect(tile(MemberTab.member(m.id)))];
      final whole = tester.getRect(tile(const MemberTab.whole()));
      // 28px in from the page's edge and 14 down, 58 tall, 8 apart, in one row.
      expect(everything.topLeft, const Offset(28, 14));
      for (final rect in [everything, whole, ...members]) {
        expect(rect.height, 58);
        expect(rect.top, 14);
      }
      expect(whole.left - everything.right, 8);
      expect(members.last.right, width - 28);
      // The others share what Everything leaves, each at least the board's basis.
      expect(whole.width, moreOrLessEquals(members.first.width));
      expect(whole.width, greaterThanOrEqualTo(MemberTabsBar.minTileWidth));
      expect(everything.width + 4 * whole.width + 4 * 8, moreOrLessEquals(width - 56));
      // The width the row packs Everything at is the width it paints at.
      final measured = tester
          .widget<MemberTabTile>(tile(const MemberTab.everything()))
          .naturalWidth(tester.element(tile(const MemberTab.everything())));
      expect(measured - everything.width, inInclusiveRange(0, 1));

      for (final face in tester.widgetList<CharacterTile>(find.byType(CharacterTile))) {
        expect(face.size, 34);
        expect(face.radius, 9);
      }
      final faces = find.byType(CharacterTile);
      expect(faces, findsNWidgets(5));
      for (var i = 0; i < 5; i++) {
        expect(tester.getSize(faces.at(i)), const Size(34, 34));
      }
    });

    testWidgets('a row too narrow for every tile wraps them onto another line', (tester) async {
      await pumpBar(tester, five, [
        empty(const MemberTab.everything(), 15),
        empty(const MemberTab.whole(), 5),
        for (final m in five.members) empty(MemberTab.member(m.id), 2),
      ]);

      final tiles = find.byType(MemberTabTile);
      final tops = {for (var i = 0; i < 7; i++) tester.getTopLeft(tiles.at(i)).dy};
      expect(tops.length, 2, reason: 'seven tiles of at least 150px take more than 832px');
      expect(tester.takeException(), isNull);
    });

    testWidgets("a line packs Everything at its own width, so no other tile gets narrower than the basis",
        (tester) async {
      final sunbringer = characterById('sunbringer')!;
      final tiles = [
        empty(const MemberTab.everything(), 77),
        empty(const MemberTab.whole(), 10),
        for (final m in sunbringer.members) empty(MemberTab.member(m.id), 40),
      ];
      // Across the band where a line fits four tiles at the basis but not beside Everything's real width.
      for (var width = 820.0; width <= 980; width += 8) {
        await pumpBar(tester, sunbringer, tiles, width: width);
        for (final tab in [const MemberTab.whole(), for (final m in sunbringer.members) MemberTab.member(m.id)]) {
          expect(tester.getSize(tile(tab)).width, greaterThanOrEqualTo(MemberTabsBar.minTileWidth),
              reason: '$tab at $width');
        }
      }
    });

    testWidgets('a tile reads to a screen reader as a button, worded as the board words it', (tester) async {
      final handle = tester.ensureSemantics();
      final sunbringer = characterById('sunbringer')!;
      ModInfo worn(String name) => ModInfo(id: name, name: name, characterId: 'sunbringer', isActive: true);
      await pumpBar(tester, sunbringer, [
        (tab: const MemberTab.everything(), count: 77, wearing: [worn('Gala Night')], hasUpdate: false),
        (tab: const MemberTab.whole(), count: 10, wearing: [worn('Gala Night')], hasUpdate: false),
        (tab: const MemberTab.member('eldreda'), count: 40, wearing: [worn('Battle Maid')], hasUpdate: false),
        empty(const MemberTab.member('lindverne'), 15),
        (tab: const MemberTab.member('dracaene'), count: 12, wearing: [worn('A'), worn('B')], hasUpdate: false),
      ], width: 1200);

      for (final label in [
        'Everything, 77 mods, 1 active',
        'All three, 10 mods, Gala Night is on',
        'Eldreda, 40 mods, wears Battle Maid',
        'Lindverne, 15 mods, default look',
        'Dracaene, 12 mods, wears A and B',
      ]) {
        expect(
          tester.getSemantics(find.bySemanticsLabel(label)),
          isSemantics(label: label, isButton: true, hasTapAction: true),
        );
      }
      handle.dispose();
    });

    testWidgets('the whole tile with nothing on reads "none active"', (tester) async {
      final handle = tester.ensureSemantics();
      final sunbringer = characterById('sunbringer')!;
      await pumpBar(tester, sunbringer, [
        empty(const MemberTab.everything(), 0),
        empty(const MemberTab.whole(), 1),
        for (final m in sunbringer.members) empty(MemberTab.member(m.id), 0),
      ], width: 1200);

      expect(find.bySemanticsLabel('All three, 1 mod, none active'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a tile with an update shows the amber dot', (tester) async {
      await pumpBar(tester, five, [
        empty(const MemberTab.everything(), 15),
        (tab: const MemberTab.whole(), count: 5, wearing: const [], hasUpdate: true),
        for (final m in five.members) empty(MemberTab.member(m.id), 2),
      ]);

      expect(inTile(const MemberTab.whole(), find.byTooltip('Update available')), findsOneWidget);
      expect(inTile(const MemberTab.member('m1'), find.byTooltip('Update available')), findsNothing);
    });
  });
}
