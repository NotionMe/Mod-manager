import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/core/app_window.dart';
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

  group('the size it opens with', () {
    const asked = Size(1400, 900);
    const minimum = Size(800, 500);
    Size open(Size? workArea) => sizeWithin(workArea, asked: asked, minimum: minimum);

    test('is the asked one on a screen with room for it', () {
      expect(open(const Size(1920, 1032)), asked);
      expect(open(asked), asked);
    });

    test('is at most the work area of a smaller screen, on each side', () {
      expect(open(const Size(1536, 816)), const Size(1400, 816), reason: '1080p at 125%');
      expect(open(const Size(1280, 672)), const Size(1280, 672), reason: '1080p at 150%');
      expect(open(const Size(1080, 1872)), const Size(1080, 900), reason: 'a screen on its side');
      expect(open(minimum), minimum);
    });

    test('is the asked one when the work area is missing or smaller than the minimum size', () {
      expect(open(null), asked);
      expect(open(Size.zero), asked);
      expect(open(const Size(799, 1000)), asked);
      expect(open(const Size(1000, 499)), asked);
    });
  });
}
