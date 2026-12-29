import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/core/app_window.dart';
import 'package:zenith/main.dart';
import 'package:zenith/screens/components/rescan_on_focus.dart';
import 'package:zenith/screens/shell/back_and_forward.dart';
import 'package:zenith/screens/shell/status_bar.dart';
import 'package:zenith/utils/state_providers.dart';
import 'package:window_manager/window_manager.dart';

import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// Returning to the window reads the library again, so a mod added or an `.ini` edited outside the app shows up.
void main() {
  testWidgets('the window regaining focus rescans the library', (tester) async {
    final container = testContainer(overrides: [libraryOf(const [])]);
    addTearDown(container.dispose);
    await pumpLocalized(tester, const RescanOnWindowFocus(), container: container);
    final before = container.read(libraryScansProvider);

    AppWindow.instance.handleEvent(const WindowFocusedEvent(windowId: 1));
    await tester.pump();

    expect(container.read(libraryScansProvider), before + 1);
  });

  testWidgets('the app mounts it, and going back and forward, beside the status bar, above the pages', (tester) async {
    final temp = await tester.runAsync(() => TempLibrary.create(prefix: 'zzz_rescan_on_focus_'));
    final container = testContainer(
      overrides: [libraryOf(const []), appUpdateCheckOnLaunchProvider.overrideWith((ref) => false), ...temp!.overrides],
    );
    addTearDown(container.dispose);
    await pumpLocalized(tester, const MainScreen(), container: container, settle: false);
    await tester.pump();

    expect(find.byType(AppStatusBar), findsOneWidget);
    expect(find.byType(RescanOnWindowFocus), findsOneWidget);
    expect(find.byType(BackAndForward), findsOneWidget);
  });
}
