import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/screens/shell/app_frame.dart';
import 'package:mod_manager_flutter/screens/shell/title_bar.dart';
import 'package:mod_manager_flutter/utils/dev_sandbox.dart';

import 'support/fake_app_window.dart';
import 'support/localized_harness.dart';

/// The DEV mark beside the wordmark: a development build shows it with the sandbox folder in its tooltip, a release
/// build never does, and the bar still drags the window from it.
void main() {
  late FakeAppWindow window;

  setUp(() => window = FakeAppWindow());

  Future<void> pumpBar(WidgetTester tester, {bool search = true}) async {
    await pumpLocalized(
      tester,
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [ZenithTitleBar(search: search)]),
      surfaceSize: const Size(1440, 600),
    );
    expectBuilt(ZenithTitleBar);
  }

  for (final search in [true, false]) {
    testWidgets('a development build shows DEV with the sandbox folder in its tooltip (search: $search)', (
      tester,
    ) async {
      DevSandbox.overrideForTests(active: true, root: '/r');
      await pumpBar(tester, search: search);

      expect(find.text('DEV'), findsOneWidget);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.text('DEV')));
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('Development build. Its data is in /r.'), findsOneWidget);
      // Decorative: it keeps the arrow, since a pointer would promise a click.
      expect(RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1), SystemMouseCursors.basic);
    });
  }

  testWidgets('the mark builds where the app mounts the bar, above the navigator, and its tooltip shows', (
    tester,
  ) async {
    DevSandbox.overrideForTests(active: true, root: '/r');
    await pumpLocalized(
      tester,
      const SizedBox.shrink(),
      surfaceSize: const Size(1440, 600),
      builder: (context, child) => AppFrame(search: false, child: child!),
    );
    expectBuilt(ZenithTitleBar);
    expect(tester.takeException(), isNull);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.text('DEV')));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Development build. Its data is in /r.'), findsOneWidget);
  });

  testWidgets('a release build shows no DEV', (tester) async {
    DevSandbox.overrideForTests(active: false, root: '/r');
    await pumpBar(tester);

    expect(find.text('DEV'), findsNothing);
  });

  testWidgets('a drag that starts on the mark moves the window', (tester) async {
    DevSandbox.overrideForTests(active: true, root: '/r');
    await pumpBar(tester);

    await tester.dragFrom(tester.getCenter(find.text('DEV')), const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(window.calls, contains('startDragging'));
  });
}
