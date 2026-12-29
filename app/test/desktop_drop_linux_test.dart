import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// **A file dragged from Dolphin arrives with its path.** Dolphin offers a dropped file as its address and as a one-time key, and closes the key when the mouse is let go.
/// desktop_drop 0.8.1 to 0.8.4 take the key, so every such drop comes in empty.
///
/// No test here can do a real drag, so this looks for the key in the package's own code. When it fails on a newer desktop_drop, drag a file from Dolphin into the app before changing it.
void main() {
  test('desktop_drop does not ask for the one-time key on Linux', () {
    final config = File('.dart_tool/package_config.json');
    final packages = (jsonDecode(config.readAsStringSync()) as Map<String, dynamic>)['packages'] as List<dynamic>;
    final root = packages.firstWhere((package) => package['name'] == 'desktop_drop')['rootUri'] as String;
    final native = Directory.fromUri(config.absolute.uri.resolve('$root/linux/'));
    final sources = [
      for (final entry in native.listSync(recursive: true))
        if (entry is File && entry.path.endsWith('.cc')) entry.readAsStringSync(),
    ];

    expect(sources.join(), contains('gtk_drag_dest'), reason: 'the code that takes the drop is what is read');
    expect(sources.join(), isNot(contains('application/vnd.portal.filetransfer')));
  });
}
