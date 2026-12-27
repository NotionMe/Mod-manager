import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/core/app_window.dart';
import 'package:window_manager/window_manager.dart' show ResizeEdge;

/// Stands in for the app's window until the test ends, and keeps the names of the methods called on it, in order.
class FakeAppWindow extends AppWindow {
  FakeAppWindow() {
    final real = AppWindow.instance;
    AppWindow.instance = this;
    addTearDown(() => AppWindow.instance = real);
  }

  final List<String> calls = [];

  @override
  void minimize() => calls.add('minimize');

  @override
  void maximize() => calls.add('maximize');

  @override
  void unmaximize() => calls.add('unmaximize');

  @override
  void close() => calls.add('close');

  @override
  void startDragging() => calls.add('startDragging');

  @override
  void startResizing(ResizeEdge edge) => calls.add('startResizing ${edge.name}');

  @override
  void showMenu(Offset position) => calls.add('showMenu');
}
