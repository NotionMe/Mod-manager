import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/screens/components/zenith_dialog.dart';
import 'package:mod_manager_flutter/screens/shell/app_frame.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/localized_harness.dart';
import 'support/test_container.dart';

/// While closing waits for a write, the app takes no press or key, and says why once the wait is noticeable.
void main() {
  testWidgets('presses and keys stop at once, and the window that says why comes after half a second', (tester) async {
    final container = testContainer();
    addTearDown(container.dispose);
    var presses = 0;
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await pumpLocalized(
      tester,
      AppFrame(
        search: true,
        child: Scaffold(
          body: Center(
            child: FilledButton(focusNode: focus, onPressed: () => presses++, child: const Text('Update')),
          ),
        ),
      ),
      container: container,
      surfaceSize: const Size(1000, 640),
    );
    focus.requestFocus();
    await tester.tap(find.text('Update'));
    expect(presses, 1);

    container.read(appClosingProvider.notifier).state = true;
    await tester.pump();
    expect(find.byType(ZenithDialog), findsNothing, reason: 'a short wait shows nothing');
    await tester.tap(find.text('Update'), warnIfMissed: false);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(presses, 1);

    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Finishing up'), findsOneWidget);
    expect(find.text("Zenith is still writing mod files. It closes by itself when that's done."), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.tapAt(const Offset(20, 600));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Finishing up'), findsOneWidget, reason: 'nothing dismisses it');
    expect(tester.takeException(), isNull);
  });
}
