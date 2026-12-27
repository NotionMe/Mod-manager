import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/core/app_window.dart';
import 'package:window_manager/window_manager.dart';

class _Request extends Fake implements EventRequest {
  bool cancelled = false;

  @override
  bool cancel() => cancelled = true;
}

/// What the app makes of the window's events (`docs/desktop-integration.md` §4).
void main() {
  test('the focus coming back is told, each time', () {
    final window = AppWindow();
    var gained = 0;
    window.focusGained.addListener(() => gained++);

    window.handleEvent(const WindowFocusedEvent(windowId: 1));
    window.handleEvent(const WindowBlurredEvent(windowId: 1));
    window.handleEvent(const WindowFocusedEvent(windowId: 1));

    expect(gained, 2);
  });

  test('maximised follows the desktop, not only the app\'s own button', () {
    final window = AppWindow();

    window.handleEvent(const WindowMaximizedEvent(windowId: 1));
    expect(window.maximized.value, isTrue);

    window.handleEvent(const WindowRestoredEvent(windowId: 1));
    expect(window.maximized.value, isFalse);
  });

  test('a close is refused, and handed to what it waits for', () {
    final window = AppWindow();
    final request = _Request();
    var asked = 0;
    window.onCloseRequested = () => asked++;

    window.handleEvent(WindowCloseRequestedEvent(windowId: 1, request: request));

    expect(asked, 1);
    expect(request.cancelled, isTrue, reason: 'otherwise the window goes before the writes end');
  });

  test('with nothing to wait for, a close goes through', () {
    final request = _Request();

    AppWindow().handleEvent(WindowCloseRequestedEvent(windowId: 1, request: request));

    expect(request.cancelled, isFalse);
  });
}
