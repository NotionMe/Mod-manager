import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The application id, spelled in several files that must agree.
///
/// Wayland desktops without `xdg-toplevel-icon-v1` match the window's app id to `<app id>.desktop` and take `Icon=` from there.
/// So the id, the desktop entry's **filename** and the installed icon's **filename** are one string. If any of them drifts, the window silently loses its icon and its name in the taskbar there.
/// Nothing about that failure shows up at build time, in the analyzer, or anywhere in the app, which is what this test is for.
///
/// See [`docs/desktop-integration.md`](../../docs/desktop-integration.md).
void main() {
  // Tests run from `app/`.
  final cmakeLists = File('linux/CMakeLists.txt');
  final packaging = Directory('linux/packaging');

  /// The one value everything else is checked against.
  String readAppId() {
    final match = RegExp(r'set\(APPLICATION_ID "([^"]+)"\)')
        .firstMatch(cmakeLists.readAsStringSync());
    expect(match, isNotNull,
        reason: 'APPLICATION_ID is missing from ${cmakeLists.path}');
    return match!.group(1)!;
  }

  test('the app id is a real one, not the Flutter placeholder', () {
    final id = readAppId();

    // `com.example.…` is what `flutter create` writes. It matches no desktop
    // entry anyone would install, so a build carrying it has no icon on a Wayland
    // desktop that goes by the entry.
    expect(id, isNot(startsWith('com.example.')));
    expect(id.split('.').length, greaterThanOrEqualTo(3),
        reason: 'an application id is reverse-DNS');
  });

  test('the desktop entry is named after the app id', () {
    final id = readAppId();
    final entry = File('${packaging.path}/$id.desktop');

    expect(entry.existsSync(), isTrue,
        reason: 'a desktop that goes by the entry looks up exactly "$id.desktop"');

    // Every `.desktop` in the folder should be that one: a leftover under the
    // old name would install alongside the right one and show up twice in the
    // application menu.
    final entries = packaging
        .listSync()
        .whereType<File>()
        .map((f) => f.uri.pathSegments.last)
        .where((n) => n.endsWith('.desktop'))
        .toList();
    expect(entries, equals(['$id.desktop']));
  });

  test('the entry points its icon and StartupWMClass at the app id', () {
    final id = readAppId();
    final lines = File('${packaging.path}/$id.desktop').readAsLinesSync();

    String? valueOf(String key) {
      final line = lines.firstWhere(
        (l) => l.startsWith('$key='),
        orElse: () => '',
      );
      if (line.length <= key.length) return null;
      return line.substring(key.length + 1).trim();
    }

    // A theme name rather than a path, so the compositor picks the size it
    // wants; it resolves against the icon installed under the same name.
    expect(valueOf('Icon'), id);
    expect(valueOf('StartupWMClass'), id);
  });

  test('the packaging installs it under the app id', () {
    final id = readAppId();

    // The portable tarball, whose installer writes the entry at run time
    // because `Exec=` has to name wherever the user extracted it.
    final installer =
        File('${packaging.path}/install-desktop-entry.sh').readAsStringSync();
    expect(installer, contains("APP_ID='$id'"));

    // And the build that puts both of those in the bundle, where the README tells the user to run it.
    final build = cmakeLists.readAsStringSync();
    expect(build, contains(r'install(FILES "packaging/${APPLICATION_ID}.desktop"'));
    expect(build, contains('install(PROGRAMS "packaging/install-desktop-entry.sh"'));
  });

  test('the window stays decorated behind the drawn title bar', () {
    // The app hides a GTK header bar rather than the decoration. An undecorated
    // window has no shadow and no edge to resize by, and on KDE Wayland KWin
    // adds a title bar of its own above the app's. It is silent at build time.
    final runner = File('linux/runner/my_application.cc').readAsStringSync();
    expect(runner, contains('gtk_window_set_titlebar(window, header_bar)'));
    expect(runner, isNot(contains('gtk_window_set_decorated(window, FALSE)')));
  });

  test('the runner sends its own icon on Wayland', () {
    // Without either of these the app builds and runs, but has no icon.
    expect(File('linux/runner/wayland_icon.cc').readAsStringSync(), contains('int wl_proxy_add_listener('));
    expect(File('linux/runner/my_application.cc').readAsStringSync(), contains('wayland_icon_attach(window, icon)'));
  });
}
