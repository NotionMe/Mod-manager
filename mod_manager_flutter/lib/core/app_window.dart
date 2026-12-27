import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

import '../services/log/logger.dart';

final _log = Logger('window');

/// The app's one window: what moves, sizes, watches and closes it. See `docs/desktop-integration.md` §4.
///
/// Until [open] has found the window every call does nothing, which is also how a widget test runs it. A test that
/// asks what was called puts a fake in [instance], and one that needs an event passes it to [handleEvent].
class AppWindow {
  static AppWindow instance = AppWindow();

  Window? _window;

  /// Whether the window fills the screen, whoever maximised it.
  final ValueNotifier<bool> maximized = ValueNotifier(false);

  final _FocusGained _focusGained = _FocusGained();

  /// Notifies each time the window gets the focus back.
  Listenable get focusGained => _focusGained;

  /// What a close waits for, whoever asked for it. While it is null the window closes at once.
  ///
  /// The close is refused and this runs instead, so it has to end the app itself.
  VoidCallback? onCloseRequested;

  /// Sizes the window and shows it, with the desktop's own title bar hidden when [hideTitleBar] is set.
  ///
  /// Linux leaves it unset, since the runner has hidden the bar already and `TitleBarStyle.hidden` there also takes
  /// away the edge outside the window that resizes it.
  void open({required Size size, required Size minimumSize, required bool hideTitleBar}) {
    final window = WindowManager.instance.getCurrent();
    if (window == null) {
      _log.error('window not found, it keeps the desktop\'s own title bar and size');
      return;
    }
    _window = window;
    window.addListener(handleEvent);
    // On Windows this drops the caption and keeps the border.
    if (hideTitleBar) window.titleBarStyle = TitleBarStyle.hidden;
    window.setSize(size.toNative(), false);
    window.minimumSize = minimumSize.toNative();
    window.center();
    window.show();
    window.focus();
    maximized.value = window.isMaximized;
  }

  @visibleForTesting
  void handleEvent(WindowEvent event) {
    switch (event) {
      case WindowFocusedEvent():
        _focusGained.notify();
      case WindowMaximizedEvent():
        maximized.value = true;
      // Also sent when a minimised window comes back, which may still be maximised.
      case WindowRestoredEvent():
        maximized.value = _window?.isMaximized ?? false;
      case WindowCloseRequestedEvent(:final request):
        final onClose = onCloseRequested;
        if (onClose == null) return;
        request.cancel();
        onClose();
      default:
    }
  }

  void minimize() => _window?.minimize();

  void maximize() => _window?.maximize();

  void unmaximize() => _window?.unmaximize();

  void toggleMaximized() => maximized.value ? unmaximize() : maximize();

  /// Asks the window to close, as the desktop does: [onCloseRequested] has its say.
  void close() => _window?.close();

  void hide() => _window?.hide();

  /// Hands the drag under way to the desktop, which moves the window until the button is released.
  void startDragging() => _window?.startDragging();

  /// Hands the drag under way to the desktop, which resizes the window by [edge] until the button is released.
  void startResizing(ResizeEdge edge) => _window?.startResizing(edge);

  /// Opens the desktop's window menu at [position], from the window's top left corner.
  void showMenu(Offset position) => _window?.showSystemMenu(position.toNative());
}

class _FocusGained extends ChangeNotifier {
  void notify() => notifyListeners();
}
