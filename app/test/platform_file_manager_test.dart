import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/platform_service_linux.dart';
import 'package:zenith/services/platform_service_windows.dart';
import 'package:path/path.dart' as p;

/// Where the user's Downloads folder is, and showing a file in the file manager. The Windows calls are not yet run on
/// Windows; only what Explorer is given is checked here.
void main() {
  group('the Downloads folder on Linux', () {
    late Directory home;
    setUp(() async => home = await Directory.systemTemp.createTemp('user_dirs_test'));
    tearDown(() => home.delete(recursive: true));

    String? folder([Map<String, String> extra = const {}]) =>
        LinuxPlatformService(environment: {'HOME': home.path, ...extra}).getSystemDownloadsPath();

    test("is the one the desktop's own settings name", () async {
      final config = File(p.join(home.path, '.config', 'user-dirs.dirs'));
      await config.create(recursive: true);
      await config.writeAsString('# XDG_DOWNLOAD_DIR="/wrong"\nXDG_DOWNLOAD_DIR="\$HOME/Téléchargements"\n');

      expect(folder(), p.join(home.path, 'Téléchargements'));
    });

    test('is ~/Downloads when nothing names one, whether or not it exists', () {
      expect(folder(), p.join(home.path, 'Downloads'));
    });

    test('can be on another disk, and hold escaped characters', () {
      expect(downloadFolderOf('XDG_DOWNLOAD_DIR="/mnt/big disk/dl"', '/home/al'), '/mnt/big disk/dl');
      expect(downloadFolderOf(r'XDG_DOWNLOAD_DIR="$HOME/My \"dl\""', '/home/al'), '/home/al/My "dl"');
    });

    test('is not read from a line that names none', () {
      expect(downloadFolderOf('XDG_MUSIC_DIR="/m"', '/home/al'), isNull);
      expect(downloadFolderOf('XDG_DOWNLOAD_DIR="Downloads"', '/home/al'), isNull);
    });
  });

  group('showing a file on Linux', () {
    late Directory folder;
    late File file;
    late List<List<String>> calls;
    setUp(() async {
      calls = [];
      folder = await Directory.systemTemp.createTemp('show_file_test');
      file = await File(p.join(folder.path, 'Ellen, red.rar')).create();
    });
    tearDown(() => folder.delete(recursive: true));

    LinuxPlatformService service({int dbusExit = 0}) => LinuxPlatformService(runProcess: (exe, args) async {
          calls.add([exe, ...args]);
          return ProcessResult(1, exe == 'dbus-send' ? dbusExit : 0, '', '');
        });

    test('asks the file manager to select it, with a comma in its name escaped', () async {
      expect(await service().showFileInFileManager(file.path), isTrue);
      expect(calls.single.first, 'dbus-send');
      expect(calls.single, contains('array:string:file://${folder.path}/Ellen%2C%20red.rar'));
    });

    test('opens the folder when the file manager cannot select a file', () async {
      expect(await service(dbusExit: 1).showFileInFileManager(file.path), isTrue);
      expect(calls.last, ['xdg-open', folder.path]);
    });

    test('opens the folder when the file has been moved', () async {
      await file.delete();
      expect(await service().showFileInFileManager(file.path), isTrue);
      expect(calls, [
        ['xdg-open', folder.path],
      ]);
    });
  });

  test('Explorer is given the path in quotes, so a comma in it is no separator', () {
    expect(explorerSelectParameters(r'D:\My files\Ellen, red.rar'), r'/select,"D:\My files\Ellen, red.rar"');
  });
}
