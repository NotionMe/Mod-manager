import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/utils/dev_sandbox.dart';
import 'package:mod_manager_flutter/utils/path_helper.dart';
import 'package:path/path.dart' as p;

/// The app data of 2.x, in `zzz-mod-manager`, becomes `zenith` at the first start.
void main() {
  late Directory home;
  late String current;
  late String old;

  setUp(() {
    home = Directory.systemTemp.createTempSync('zenith_old_app_data');
    addTearDown(() => home.deleteSync(recursive: true));
    current = p.join(home.path, 'zenith');
    old = p.join(home.path, PathHelper.oldAppDataName);
  });

  void write(String folder, String relative, String text) =>
      File(p.join(folder, relative))..createSync(recursive: true)..writeAsStringSync(text);
  String read(String folder, String relative) => File(p.join(folder, relative)).readAsStringSync();

  test('moves the whole folder', () {
    write(old, 'config.json', '{"language":"uk"}');
    write(old, 'backups/abc/1/files/mod.ini', 'saved');

    expect(PathHelper.settleAppData(current: current, old: old), (path: current, error: null));

    expect(read(current, 'config.json'), '{"language":"uk"}');
    expect(read(current, 'backups/abc/1/files/mod.ini'), 'saved');
    expect(Directory(old).existsSync(), isFalse);
  });

  test('uses the new folder on a first install', () {
    expect(PathHelper.settleAppData(current: current, old: old), (path: current, error: null));
    expect(Directory(current).existsSync(), isFalse, reason: 'it makes nothing');
  });

  test('leaves the old folder alone once the new one is in use', () {
    write(old, 'config.json', 'old');
    write(current, 'config.json', 'new');
    expect(PathHelper.settleAppData(current: current, old: old).path, current);
    expect(read(current, 'config.json'), 'new');
    expect(read(old, 'config.json'), 'old');
  });

  test('uses the old folder when it can\'t be moved, and moves it at a later start', () {
    write(old, 'config.json', 'mine');
    write(current, 'theirs.txt', 'another program\'s');

    final settled = PathHelper.settleAppData(current: current, old: old);
    expect(settled.path, old);
    expect(settled.error, isA<FileSystemException>());
    expect(read(old, 'config.json'), 'mine');
    expect(read(current, 'theirs.txt'), 'another program\'s');

    Directory(current).deleteSync(recursive: true);
    expect(PathHelper.settleAppData(current: current, old: old).path, current);
    expect(read(current, 'config.json'), 'mine');
  });

  test('a development build moves nothing', () {
    DevSandbox.overrideForTests(active: true, root: home.path);
    PathHelper.resetForTests();
    expect(PathHelper.moveOldAppData(), isNull);
    expect(PathHelper.getAppDataPath(), isNot(contains(PathHelper.oldAppDataName)));
  });
}
