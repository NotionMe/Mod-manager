import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/core/palette.dart';
import 'package:mod_manager_flutter/screens/shell/keycap.dart';
import 'package:mod_manager_flutter/screens/shell/title_bar.dart';
import 'package:mod_manager_flutter/screens/shell/title_bar_search.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/fake_app_window.dart';
import 'support/localized_harness.dart';
import 'support/test_container.dart';

/// The title bar's search field (`docs/command-palette.md` §1, `docs/desktop-integration.md` §4): its width and
/// place, that a press opens the palette at once, and that the window still drags, maximises and opens its menu on
/// both sides of it.
void main() {
  late FakeAppWindow window;

  setUp(() => window = FakeAppWindow());

  Future<ProviderContainer> pumpBar(WidgetTester tester, {bool search = true, double width = 1440}) async {
    final container = testContainer();
    addTearDown(container.dispose);
    await pumpLocalized(
      tester,
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [ZenithTitleBar(search: search)]),
      container: container,
      surfaceSize: Size(width, 600),
    );
    expectBuilt(ZenithTitleBar);
    return container;
  }

  Finder field() => find.byType(TitleBarSearchField);

  test('the field is 440 wide, or 40% of the bar less its left inset when that is narrower', () {
    expect(titleBarSearchWidth(1440), 440);
    expect(titleBarSearchWidth(1000), closeTo(393.6, 1e-9));
    expect(titleBarSearchWidth(800), closeTo(313.6, 1e-9));
  });

  testWidgets('at 1440 the field is 440 wide and centred in the room beside the wordmark and the buttons', (
    tester,
  ) async {
    await pumpBar(tester);

    final rect = tester.getRect(field());
    expect(rect.width, 440);
    expect(rect.height, TitleBarSearchField.height);
    // Not the window's centre, 720: the room left between the wordmark's block and the window buttons.
    expect(rect.center.dx, 759);
    // On a whole pixel, 7 from the top, as the board's render has it.
    expect(rect.top, 7);
  });

  testWidgets('a press raises the palette request at once, with no wait for a double-click', (tester) async {
    final container = await pumpBar(tester);

    await tester.tap(field());
    // A detector with a double-tap above the field would hold this tap for kDoubleTapTimeout.
    await tester.pump(Duration.zero);
    expect(container.read(commandPaletteRequestProvider), 1);

    await tester.pump(kDoubleTapTimeout);
    await tester.tap(field());
    await tester.pump(Duration.zero);
    expect(container.read(commandPaletteRequestProvider), 2, reason: 'a second press raises it again, to close it');
    expect(window.calls, isNot(contains('maximize')), reason: 'two presses on the field are not a double-click on the bar');
  });

  for (final side in ['left', 'right']) {
    testWidgets('the window drags, maximises and opens its menu on the $side of the field', (tester) async {
      await pumpBar(tester);
      final rect = tester.getRect(field());
      final spot = Offset(side == 'left' ? rect.left - 40 : rect.right + 40, ZenithTitleBar.height / 2);

      await tester.tapAt(spot);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(spot);
      await tester.pumpAndSettle();
      expect(window.calls, contains('maximize'));

      final press = await tester.startGesture(spot, buttons: kSecondaryButton);
      await tester.pump(const Duration(milliseconds: 150));
      expect(window.calls, contains('showMenu'), reason: 'Wayland opens the menu only while the button is down');
      await press.up();
      await tester.pumpAndSettle();

      await tester.dragFrom(spot, const Offset(60, 0));
      await tester.pumpAndSettle();
      expect(window.calls, contains('startDragging'));
    });
  }

  // Above the field, maximised: the top resize strip is gone then, so these pixels are the bar's own.
  for (final (y, isMaximized) in [(3.0, true), (40.0, false)]) {
    testWidgets('the strip at y $y over the field double-clicks and opens the window menu', (tester) async {
      window.maximized.value = isMaximized;
      final container = await pumpBar(tester);
      final spot = Offset(tester.getCenter(field()).dx, y);

      await tester.tapAt(spot);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(spot);
      await tester.pumpAndSettle();
      expect(window.calls, contains(isMaximized ? 'unmaximize' : 'maximize'));

      await tester.tapAt(spot, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(window.calls, contains('showMenu'));
      expect(container.read(commandPaletteRequestProvider), 0, reason: 'the strip is not the field');

      // The field itself still answers at once.
      await tester.tap(field());
      await tester.pump(Duration.zero);
      expect(container.read(commandPaletteRequestProvider), 1);
    });
  }

  testWidgets("a screen reader's activate opens the palette", (tester) async {
    final semantics = tester.ensureSemantics();
    final container = await pumpBar(tester);

    final node = tester.getSemantics(field());
    expect(node.label, 'Search mods, characters and actions');
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    tester.semantics.tap(find.semantics.byLabel('Search mods, characters and actions'));
    await tester.pump();
    expect(container.read(commandPaletteRequestProvider), 1);
    semantics.dispose();
  });

  testWidgets("a screen reader's activate presses the window buttons", (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpBar(tester);

    for (final (label, method) in [('Minimize', 'minimize'), ('Maximize', 'maximize'), ('Close', 'close')]) {
      window.calls.clear();
      tester.semantics.tap(find.semantics.byLabel(label));
      await tester.pump();
      expect(window.calls, contains(method), reason: label);
    }
    semantics.dispose();
  });

  testWidgets('first run and the loading spinner draw no field', (tester) async {
    await pumpBar(tester, search: false);
    expect(field(), findsNothing);
    expect(find.text('Search mods, characters and actions'), findsNothing);
  });

  testWidgets('its text is the quiet grey, the text colour under the pointer, with the Ctrl K keycap', (tester) async {
    await pumpBar(tester);
    final palette = ZenithPalette.of(tester.element(field()));
    Color textColour() => tester.widget<Text>(find.text('Search mods, characters and actions')).style!.color!;
    Color iconColour() => tester.widget<Icon>(find.descendant(of: field(), matching: find.byType(Icon))).color!;

    expect(textColour(), palette.text3);
    expect(iconColour(), palette.text3);
    expect(find.descendant(of: field(), matching: find.widgetWithText(Keycap, 'Ctrl K')), findsOneWidget);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(field()));
    await tester.pumpAndSettle();

    expect(textColour(), palette.text);
    expect(iconColour(), palette.text);
  });
}
