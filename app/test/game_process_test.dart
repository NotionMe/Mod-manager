import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/platform_service.dart';
import 'package:zenith/services/platform_service_linux.dart';
import 'package:zenith/services/platform_service_windows.dart';

/// What counts as the game running: a process of `ZenlessZoneZero.exe`, and nothing that merely says `zzz` or names
/// the file in passing.
void main() {
  group('a process on Linux', () {
    test('is the game when its program, or the file Wine was given, is ZenlessZoneZero.exe', () {
      expect(commandRuns('Z:\\home\\al\\Games\\ZenlessZoneZero Game\\ZenlessZoneZero.exe\u0000-popupwindow', gameProgram), isTrue);
      expect(commandRuns('C:\\Games\\ZenlessZoneZero.exe\u0000', gameProgram), isTrue);
      expect(commandRuns('wine\u0000/home/al/Games/ZenlessZoneZero Game/ZenlessZoneZero.exe\u0000-popupwindow', gameProgram), isTrue);
      expect(commandRuns('Z:\\Games\\zenlesszonezero.EXE', gameProgram), isTrue, reason: 'the case is Windows\'s to choose');
    });

    test('is not the game when it only mentions the file', () {
      expect(commandRuns('less\u0000/home/al/ZenlessZoneZero.exe.log', gameProgram), isFalse);
      expect(commandRuns('grep\u0000ZenlessZoneZero.exe\u0000/proc', gameProgram), isFalse);
      expect(commandRuns('nano\u0000/home/al/Games/notes about ZenlessZoneZero.exe.txt', gameProgram), isFalse);
      expect(commandRuns('/usr/bin/code\u0000--goto\u0000/x/ZenlessZoneZero.exe:1', gameProgram), isFalse);
    });

    test('is not the game when it is the app or anything else with zzz in its name', () {
      expect(commandRuns('/opt/zenith/zenith\u0000', gameProgram), isFalse);
      expect(commandRuns('/home/al/zzz-tools/zzz\u0000', gameProgram), isFalse);
      expect(commandRuns('/home/al/Games/zzz-prefix/umu-run\u0000', gameProgram), isFalse);
      expect(commandRuns('', gameProgram), isFalse);
    });
  });

  group('the processes on Linux', () {
    late Directory proc;
    setUp(() => proc = Directory.systemTemp.createTempSync('zenith_proc_'));
    tearDown(() => proc.deleteSync(recursive: true));

    void process(String name, String? cmdline) {
      final folder = Directory('${proc.path}/$name')..createSync();
      if (cmdline != null) File('${folder.path}/cmdline').writeAsStringSync(cmdline);
    }

    test('have the game among them, past one that has just ended', () {
      process('1', '/sbin/init\u0000');
      process('20', null);
      process('300', 'Z:\\Games\\ZenlessZoneZero.exe\u0000');
      expect(gameRunsSync(proc.path), isTrue);
    });

    test('are without it, also when a folder that is no process names it', () {
      process('1', '/sbin/init\u0000');
      process('self', 'Z:\\Games\\ZenlessZoneZero.exe\u0000');
      expect(gameRunsSync(proc.path), isFalse);
    });
  });

  group('tasklist on Windows', () {
    test('has a row for the game', () {
      expect(tasklistShows('\r\nZenlessZoneZero.exe          14882 Console   1  7,102,340 K\r\n', gameProgram), isTrue);
    });

    test('has none when nothing matches, in any language', () {
      expect(tasklistShows('INFO: No tasks are running which match the specified criteria.', gameProgram), isFalse);
      expect(tasklistShows('ІНФОРМАЦІЯ: немає запущених завдань, що відповідають вказаним критеріям.', gameProgram), isFalse);
      expect(tasklistShows('', gameProgram), isFalse);
    });
  });

  group('the XXMI Launcher', () {
    test('is a process of its file, and not of the game', () {
      const launcher = 'Z:\\home\\al\\XXMI Launcher\\Resources\\Bin\\XXMI Launcher.exe';
      expect(commandRuns('$launcher\u0000--nogui', launcherProgram), isTrue);
      expect(commandRuns('wine\u0000/home/al/XXMI/Resources/Bin/XXMI Launcher.exe\u0000', launcherProgram), isTrue);
      expect(commandRuns('XXMI Launcher.exe\u0000--nogui', launcherProgram), isTrue);
      expect(commandRuns('/usr/bin/wine64\u0000XXMI Launcher.exe\u0000--nogui', launcherProgram), isTrue);
      expect(commandRuns('pgrep\u0000XXMI Launcher.exe', launcherProgram), isFalse);
      expect(commandRuns('Z:\\Games\\ZenlessZoneZero.exe\u0000', launcherProgram), isFalse);
      expect(commandRuns('kate\u0000/home/al/XXMI/XXMI Launcher Config.json', launcherProgram), isFalse);
      expect(commandRuns('$launcher\u0000--xxmi\u0000ZZMI', gameProgram), isFalse);
    });

    test('is found among the processes on Linux', () {
      final proc = Directory.systemTemp.createTempSync('zenith_proc_');
      addTearDown(() => proc.deleteSync(recursive: true));
      File('${proc.path}/7/cmdline')
        ..createSync(recursive: true)
        ..writeAsStringSync('Z:\\XXMI\\Resources\\Bin\\XXMI Launcher.exe\u0000');
      expect(programRunsSync(proc.path, launcherProgram), isTrue);
      expect(programRunsSync(proc.path, gameProgram), isFalse);
    });

    test('has a row of its own in tasklist', () {
      const row = '\r\nXXMI Launcher.exe            9120 Console   1    142,340 K\r\n';
      expect(tasklistShows(row, launcherProgram), isTrue);
      expect(tasklistShows(row, gameProgram), isFalse);
      expect(tasklistShows('INFO: No tasks are running which match the specified criteria.', launcherProgram), isFalse);
    });

    test('is not guessed at when the look fails', () async {
      expect(() => programRunsSync('/nowhere/proc', launcherProgram), throwsA(isA<FileSystemException>()));
      // Linux has no tasklist, so the look fails here as it would on a Windows that refuses it.
      final windows = WindowsPlatformService();
      await expectLater(windows.isLauncherRunning(), throwsA(isA<ProcessException>()));
      expect(await windows.isGameRunning(), isFalse);
    }, testOn: 'linux');
  });
}
