@TestOn('linux')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/platform_service.dart';
import 'package:zenith/services/platform_service_linux.dart';
import 'package:zenith/utils/detached_starter.dart';
import 'package:zenith/utils/process_probe.dart';
import 'package:path/path.dart' as p;

/// What Linux starts for each kind of file, seen through a starter that records instead of starting.
void main() {
  late Directory dir;
  late _RecordingStarter starter;
  late _RecordingProbe probe;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('launch_game_');
    addTearDown(() => dir.delete(recursive: true));
    starter = _RecordingStarter();
    probe = _RecordingProbe();
  });

  File write(String name, {bool executable = false, String contents = 'MZ'}) {
    final file = File(p.join(dir.path, name))..writeAsStringSync(contents);
    if (executable) Process.runSync('chmod', ['+x', file.path]);
    return file;
  }

  Future<LaunchResult> launch(
    String path, {
    String arguments = '--nogui --xxmi ZZMI',
    String runner = '',
    String prefix = '',
    bool useUmu = false,
    String? logFile,
  }) => LinuxPlatformService(environment: {'HOME': dir.path}).launchGame(
    LaunchRequest(
      executable: path,
      arguments: arguments,
      runner: runner,
      prefix: prefix,
      useUmu: useUmu,
      logFile: logFile,
    ),
    starter: starter,
    probe: probe,
  );

  test('a file that is gone is reported as gone', () async {
    expect((await launch(p.join(dir.path, 'XXMI Launcher.exe'))).outcome, LaunchOutcome.notFound);
    expect(starter.calls, isEmpty);
  });

  test("the XXMI Launcher runs under wine from its own folder, with the arguments", () async {
    final exe = write('XXMI Launcher.exe');
    expect((await launch(exe.path)).outcome, LaunchOutcome.started);

    final call = starter.calls.first;
    expect(call.executable, 'wine');
    expect(call.arguments, [exe.path, '--nogui', '--xxmi', 'ZZMI']);
    expect(call.workingDirectory, dir.path);
  });

  test('a runner file that is gone is named, and nothing starts', () async {
    final exe = write('XXMI Launcher.exe');
    final missing = p.join(dir.path, 'proton');
    final result = await launch(exe.path, runner: missing);

    expect(result.outcome, LaunchOutcome.runnerMissing);
    expect(result.program, missing);
    expect(starter.calls, isEmpty);
  });

  test('a runner that cannot be run, such as umu-run not installed, is named, and no lock starts', () async {
    final exe = write('XXMI Launcher.exe');
    final proton = write('proton', executable: true);
    starter.missing = {'umu-run'};
    final result = await launch(exe.path, runner: proton.path, useUmu: true);

    expect(result.outcome, LaunchOutcome.runnerMissing);
    expect(result.program, 'umu-run');
    expect(starter.calls, isEmpty);
  });

  test('Proton started directly runs the proton script in the prefix', () async {
    final exe = write('XXMI Launcher.exe');
    final proton = write('proton', executable: true);
    expect((await launch(exe.path, runner: proton.path, prefix: '/prefixes/HoyoPlay')).outcome, LaunchOutcome.started);

    final call = starter.calls.first;
    expect(call.executable, proton.path);
    expect(call.arguments.take(2), ['waitforexitandrun', exe.path]);
    expect(call.environment['STEAM_COMPAT_DATA_PATH'], '/prefixes/HoyoPlay');
  });

  test('Proton started directly without a prefix asks for one, and nothing starts', () async {
    final exe = write('XXMI Launcher.exe');
    final proton = write('proton', executable: true);
    expect((await launch(exe.path, runner: proton.path)).outcome, LaunchOutcome.prefixRequired);
    expect(starter.calls, isEmpty);
  });

  test('an executable script runs directly with the arguments and no Wine', () async {
    final script = write('start.sh', executable: true);
    expect((await launch(script.path, arguments: '-a "b c"')).outcome, LaunchOutcome.started);

    final call = starter.calls.first;
    expect(call.executable, script.path);
    expect(call.arguments, ['-a', 'b c']);
    expect(call.environment, isEmpty);
  });

  test('a shortcut or Windows script is refused even with an execute bit, as on an NTFS mount', () async {
    for (final name in ['Game.desktop', 'start.BAT', 'Game.lnk']) {
      final file = write(name, executable: true);
      expect((await file.stat()).mode & 0x49, isNot(0), reason: '$name has its execute bit');
      expect((await launch(file.path)).outcome, LaunchOutcome.unsupported, reason: name);
    }
    expect(starter.calls, isEmpty);
  });

  test('a script without the execute bit is refused rather than guessed at', () async {
    expect((await launch(write('start.sh').path)).outcome, LaunchOutcome.unsupported);
  });

  test('the real starter reports a program that is not there as a ProcessException', () async {
    // What runnerMissing rests on: a detached start of a missing program throws instead of failing silently.
    await expectLater(
      const DetachedStarter().start('zenith-no-such-program', const [], workingDirectory: dir.path),
      throwsA(isA<ProcessException>()),
    );
  });

  test("the real starter returns the started program's own process id, not that of the fork that detaches it", () async {
    // What the screen locks rest on: they watch this id until the runner exits.
    final pid = await const DetachedStarter().start('sleep', const ['5'], workingDirectory: dir.path);
    addTearDown(() => Process.killPid(pid));
    expect(File('/proc/$pid/comm').readAsStringSync().trim(), 'sleep');
  });

  group('the launch log', () {
    const real = DetachedStarter();
    late String log;
    setUp(() => log = p.join(dir.path, 'game_launch.log'));

    Future<void> gone(int pid) async {
      while (Directory('/proc/$pid').existsSync()) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    test('goes to the launcher and not to the screen locks', () async {
      await launch(write('XXMI Launcher.exe').path, logFile: log);
      expect(starter.logFiles, [log, null, null, null]);
    });

    test('takes what the program prints, both ways, in place of the last launch', () async {
      File(log).writeAsStringSync('from the last launch, which was longer than this one');
      final script = write('start.sh', executable: true, contents: '#!/bin/sh\necho "out \$1"\necho err >&2\n');
      await gone(await real.start(script.path, const [r'a "b" $c'], workingDirectory: dir.path, logFile: log));
      expect(File(log).readAsStringSync(), 'out a "b" \$c\nerr\n');
    });

    test('an earlier launch that still prints adds to it', () async {
      final script = write('start.sh', executable: true, contents: '#!/bin/sh\necho a longer first line\nsleep 0.4\necho three\n');
      final first = await real.start(script.path, const [], workingDirectory: dir.path, logFile: log);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await gone(await real.start('echo', const ['two'], workingDirectory: dir.path, logFile: log));
      await gone(first);
      expect(File(log).readAsStringSync(), 'two\nthree\n');
    });

    test("Wine leaves out its fixme lines, unless the user has set what it prints; Proton is left alone", () async {
      final exe = write('XXMI Launcher.exe');
      await launch(exe.path);
      expect(starter.calls.first.environment['WINEDEBUG'], 'fixme-all');

      starter.calls.clear();
      final set = LinuxPlatformService(environment: {'HOME': dir.path, 'WINEDEBUG': '+all'});
      await set.launchGame(LaunchRequest(executable: exe.path, arguments: ''), starter: starter, probe: probe);
      expect(starter.calls.first.environment, isNot(contains('WINEDEBUG')));

      starter.calls.clear();
      await launch(exe.path, runner: write('proton', executable: true).path, prefix: '/prefixes/HoyoPlay');
      expect(starter.calls.first.environment, isNot(contains('WINEDEBUG')));
    });

    test("the process id is the program's own", () async {
      final pid = await real.start('sleep', const ['5'], workingDirectory: dir.path, logFile: log);
      addTearDown(() => Process.killPid(pid));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(File('/proc/$pid/comm').readAsStringSync().trim(), 'sleep');
    });

    test('a log that cannot be written does not stop the program', () async {
      final script = write('start.sh', executable: true, contents: '#!/bin/sh\ntouch started\n');
      final nowhere = p.join(dir.path, 'missing', 'game_launch.log');
      await gone(await real.start(script.path, const [], workingDirectory: dir.path, logFile: nowhere));
      expect(File(p.join(dir.path, 'started')).existsSync(), isTrue);
    });

    test('a program that is not there still throws', () async {
      for (final missing in ['zenith-no-such-program', p.join(dir.path, 'missing')]) {
        await expectLater(
          real.start(missing, const [], workingDirectory: dir.path, logFile: log),
          throwsA(isA<ProcessException>()),
        );
      }
    });
  });

  group('whether a launch is over', () {
    // Wine exits while XXMI updates itself, and the locks go on waiting for the prefix.
    test('it is once the runner and every screen lock have exited, not before', () async {
      final programs = ['wine', 'systemd-inhibit', 'gnome-session-inhibit', 'kde-inhibit'];
      final processes = {for (final name in programs) name: await Process.start('sleep', const ['30'])};
      addTearDown(() {
        for (final process in processes.values) {
          process.kill();
        }
      });
      starter.pids = processes.map((name, process) => MapEntry(name, process.pid));
      final result = await launch(write('XXMI Launcher.exe').path);
      for (final name in programs) {
        expect(await result.ended!(), isFalse, reason: 'before $name exits');
        processes[name]!.kill();
        await processes[name]!.exitCode;
      }
      expect(await result.ended!(), isTrue);
    });

    test('a script gives no answer, since it may exit before the game comes', () async {
      expect((await launch(write('start.sh', executable: true).path)).ended, isNull);
    });
  });

  group('keeping the screen awake', () {
    // The game is the first call, pid 1000; every call after it is a lock holder.
    List<_Call> locks() => starter.calls.skip(1).toList();

    List<String> watching(String server) => ['sh', '-c', LinuxPlatformService.awakeScript, 'sh', '1000', server];

    // The watcher a lock holder runs: its last six arguments.
    List<String> watcher(_Call lock) => lock.arguments.sublist(lock.arguments.length - 6);

    test("logind's idle lock, GNOME's idle lock and the freedesktop power and screen locks start beside the game", () async {
      final exe = write('XXMI Launcher.exe');
      await launch(exe.path);

      expect(locks().map((call) => call.executable), ['systemd-inhibit', 'gnome-session-inhibit', 'kde-inhibit']);
      expect(locks()[0].arguments, containsAllInOrder(['--what=idle', '--who=Zenith', '--why=Playing Zenless Zone Zero']));
      expect(locks()[1].arguments, containsAllInOrder(['--inhibit', 'idle']));
      expect(locks()[2].arguments, containsAllInOrder(['--power', '--screenSaver']));
    });

    test("under wine each lock waits for the game's runner, then for the prefix's wineserver", () async {
      final exe = write('XXMI Launcher.exe');
      await launch(exe.path, prefix: '/prefixes/zzz');

      for (final lock in locks()) {
        expect(watcher(lock), watching('wineserver'), reason: lock.executable);
        expect(lock.environment, {'WINEPREFIX': '/prefixes/zzz'}, reason: lock.executable);
        expect(lock.workingDirectory, dir.path, reason: lock.executable);
      }
    });

    test('a wine build waits on the wineserver beside it', () async {
      final exe = write('XXMI Launcher.exe');
      final wine = write('wine', executable: true);
      await launch(exe.path, runner: wine.path);

      expect(watcher(locks().first), watching(p.join(dir.path, 'wineserver')));
      expect(locks().first.environment, isEmpty);
    });

    test("Proton started directly waits on its own wineserver, in the prefix's pfx folder", () async {
      final exe = write('XXMI Launcher.exe');
      final proton = write('proton', executable: true);
      await launch(exe.path, runner: proton.path, prefix: '/prefixes/HoyoPlay');

      expect(watcher(locks().first), watching(p.join(dir.path, 'files', 'bin', 'wineserver')));
      expect(locks().first.environment, {'WINEPREFIX': '/prefixes/HoyoPlay/pfx'});
    });

    test('umu-run lasts as long as the game, so there is no wineserver to wait on', () async {
      final exe = write('XXMI Launcher.exe');
      final proton = write('proton', executable: true);
      await launch(exe.path, runner: proton.path, prefix: '/prefixes/HoyoPlay', useUmu: true);

      expect(locks(), hasLength(3));
      expect(watcher(locks().first), watching(''));
      expect(locks().first.environment, isEmpty);
    });

    test('a script gets the locks too, waiting only for the script', () async {
      final script = write('start.sh', executable: true);
      await launch(script.path);

      expect(locks(), hasLength(3));
      expect(watcher(locks().first), watching(''));
    });

    test('with no lock holder installed the game still starts', () async {
      final exe = write('XXMI Launcher.exe');
      starter.missing = {for (final lock in LinuxPlatformService.awakeLocks) lock.first};

      expect((await launch(exe.path)).outcome, LaunchOutcome.started);
      expect(starter.calls.single.executable, 'wine');
    });

    group('the watcher', () {
      late String called;

      // A wineserver that writes down its arguments.
      setUp(() {
        called = p.join(dir.path, 'called');
        write('wineserver', executable: true, contents: '#!/bin/sh\necho "\$@" > "$called"\n');
      });

      Future<int> exitedPid() async {
        final exited = await Process.start('true', const []);
        await exited.exitCode;
        return exited.pid;
      }

      Future<ProcessResult> watch(int pid, String server, {Map<String, String>? environment}) =>
          Process.run('sh', ['-c', LinuxPlatformService.awakeScript, 'sh', '$pid', server], environment: environment);

      test('runs the wineserver with -w once the runner has exited', () async {
        final result = await watch(await exitedPid(), p.join(dir.path, 'wineserver'));

        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(File(called).readAsStringSync().trim(), '-w');
      });

      test('waits while the runner runs', () async {
        // Up to one 5-second poll.
        final runner = await Process.start('sleep', const ['30']);
        addTearDown(runner.kill);
        final watcher = watch(runner.pid, p.join(dir.path, 'wineserver'));

        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(File(called).existsSync(), isFalse);

        runner.kill();
        await runner.exitCode;
        expect((await watcher).exitCode, 0);
        expect(File(called).readAsStringSync().trim(), '-w');
      });

      test('falls back to the wineserver on PATH when the one given is no file, as for a wrapper script', () async {
        final result = await watch(
          await exitedPid(),
          p.join(dir.path, 'bin', 'wineserver'),
          environment: {'PATH': '${dir.path}:${Platform.environment['PATH']}'},
        );

        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(File(called).readAsStringSync().trim(), '-w');
      });

      test('ends once the runner has exited when there is no wineserver', () async {
        final result = await watch(await exitedPid(), '');

        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(File(called).existsSync(), isFalse);
      });
    });
  });

  group("the DNS check inside umu-run's container", () {
    const manifest11 = '"manifest"\n{\n  "version" "2"\n  "commandline" "/proton %verb%"\n'
        '  "require_tool_appid" "4183110"\n  "use_sessions" "1"\n  "compatmanager_layer_name" "proton"\n}\n';
    const manifest10 = '"manifest"\n{\n  "require_tool_appid" "1628350"\n}\n';
    const answered = ProbeResult(exitCode: 0, stdout: '3.173.161.41    sdk.hoyoverse.com\n', stderr: '');

    String entryPoint(String runtime) => p.join(dir.path, '.local', 'share', 'umu', runtime, '_v2-entry-point');

    // A Proton build beside its manifest, and the runtime it asks for, as umu leaves them.
    File proton({String manifest = manifest11, String? runtime = 'steamrt4'}) {
      final proton = write('proton', executable: true);
      write('toolmanifest.vdf', contents: manifest);
      if (runtime != null) {
        File(entryPoint(runtime))
          ..createSync(recursive: true)
          ..writeAsStringSync('#!/bin/sh\n');
      }
      return proton;
    }

    test("a Proton build's manifest names the runtime folder umu runs it in", () {
      expect(LinuxPlatformService.umuRuntimeFolder(manifest11), 'steamrt4');
      expect(LinuxPlatformService.umuRuntimeFolder(manifest10), 'steamrt3');
    });

    test('an appid umu does not know, or none, names no runtime', () {
      expect(LinuxPlatformService.umuRuntimeFolder('"manifest"\n{\n  "require_tool_appid" "999"\n}\n'), isNull);
      expect(LinuxPlatformService.umuRuntimeFolder('"manifest"\n{\n  "commandline" "/proton %verb%"\n}\n'), isNull);
    });

    test("umu's data folder follows UMU_FOLDERS_PATH, then XDG_DATA_HOME, then the home folder", () {
      expect(LinuxPlatformService.umuDataPath({'HOME': '/home/al'}), '/home/al/.local/share/umu');
      expect(LinuxPlatformService.umuDataPath({'HOME': '/home/al', 'XDG_DATA_HOME': ''}), '/home/al/.local/share/umu');
      expect(LinuxPlatformService.umuDataPath({'HOME': '/home/al', 'XDG_DATA_HOME': '/data'}), '/data/umu');
      expect(
        LinuxPlatformService.umuDataPath({'HOME': '/home/al', 'XDG_DATA_HOME': '/data', 'UMU_FOLDERS_PATH': '/f'}),
        '/f/umu',
      );
      expect(LinuxPlatformService.umuDataPath(const {}), isNull);
    });

    test('the check runs getent inside the runtime through its entry point', () {
      final command = LinuxPlatformService.containerDnsCommand('/home/al/.local/share/umu/steamrt4');
      expect(command.executable, '/home/al/.local/share/umu/steamrt4/_v2-entry-point');
      expect(command.arguments, ['--verb=waitforexitandrun', '--', 'getent', 'hosts', 'sdk.hoyoverse.com']);
    });

    test('an address is a working lookup; no name or no answer in time is a failed one; anything else is no verdict', () {
      bool? verdict(int exitCode, {String stdout = '', bool timedOut = false}) => LinuxPlatformService
          .containerDnsVerdict(ProbeResult(exitCode: exitCode, stdout: stdout, stderr: '', timedOut: timedOut));

      expect(verdict(0, stdout: answered.stdout), isTrue);
      expect(verdict(2), isFalse);
      expect(verdict(-9, timedOut: true), isFalse);
      expect(verdict(1), isNull);
      expect(verdict(0), isNull);
      expect(LinuxPlatformService.containerDnsVerdict(null), isNull, reason: 'the container could not start');
    });

    test('a launch through umu-run checks beside the game and hands over the verdict', () async {
      final exe = write('XXMI Launcher.exe');
      probe.answer = const ProbeResult(exitCode: 2, stdout: '', stderr: '');
      final result = await launch(exe.path, runner: proton().path, useUmu: true);

      expect(result.outcome, LaunchOutcome.started);
      expect(starter.calls.first.executable, 'umu-run');
      expect(await result.containerDns, isFalse);
      expect(probe.calls.single.executable, entryPoint('steamrt4'));
      expect(probe.calls.single.arguments.last, LinuxPlatformService.containerDnsHost);
      expect(probe.calls.single.timeout, LinuxPlatformService.containerDnsTimeout);
    });

    test('a Proton 10 build is checked in its own runtime', () async {
      final exe = write('XXMI Launcher.exe');
      final result = await launch(exe.path, runner: proton(manifest: manifest10, runtime: 'steamrt3').path, useUmu: true);

      expect(await result.containerDns, isTrue);
      expect(probe.calls.single.executable, entryPoint('steamrt3'));
    });

    test('a runtime umu has not downloaded yet, or a build with no manifest, is not checked', () async {
      final exe = write('XXMI Launcher.exe');
      final noRuntime = await launch(exe.path, runner: proton(runtime: null).path, useUmu: true);
      expect(await noRuntime.containerDns, isNull);

      File(p.join(dir.path, 'toolmanifest.vdf')).deleteSync();
      final noManifest = await launch(exe.path, runner: p.join(dir.path, 'proton'), useUmu: true);
      expect(await noManifest.containerDns, isNull);
      expect(probe.calls, isEmpty);
    });

    test('wine, Proton started directly and a script are never checked', () async {
      final exe = write('XXMI Launcher.exe');
      final build = proton();
      final script = write('start.sh', executable: true);

      expect((await launch(exe.path)).containerDns, isNull);
      expect((await launch(exe.path, runner: build.path, prefix: '/prefixes/HoyoPlay')).containerDns, isNull);
      expect((await launch(script.path, useUmu: true)).containerDns, isNull);
      expect(probe.calls, isEmpty);
    });

    test('the real probe runs the entry point with the lookup, and a name not found is a failed lookup', () async {
      final called = p.join(dir.path, 'called');
      final runtime = p.join(dir.path, 'umu', 'steamrt4');
      final command = LinuxPlatformService.containerDnsCommand(runtime);
      File(command.executable)
        ..createSync(recursive: true)
        ..writeAsStringSync('#!/bin/sh\necho "\$@" > "$called"\nexit 2\n');
      Process.runSync('chmod', ['+x', command.executable]);
      write('toolmanifest.vdf', contents: manifest11);

      final verdict = await LinuxPlatformService.containerDnsWorks(
        p.join(dir.path, 'proton'),
        probe: const ProcessProbe(),
        environment: {'HOME': '/nowhere', 'UMU_FOLDERS_PATH': dir.path},
      );

      expect(verdict, isFalse);
      expect(File(called).readAsStringSync().trim(), '--verb=waitforexitandrun -- getent hosts sdk.hoyoverse.com');
    });
  });
}

typedef _Call = ({String executable, List<String> arguments, String workingDirectory, Map<String, String> environment});

class _RecordingStarter implements DetachedStarter {
  final calls = <_Call>[];
  final logFiles = <String?>[];

  /// The process id of each program, in place of a made-up one.
  Map<String, int> pids = {};

  /// Programs that throw as if not installed.
  Set<String> missing = {};

  @override
  Future<int> start(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    Map<String, String> environment = const {},
    String? logFile,
  }) async {
    logFiles.add(logFile);
    if (missing.contains(executable)) throw ProcessException(executable, arguments, 'No such file or directory', 2);
    final pid = pids[executable] ?? 1000 + calls.length;
    calls.add((executable: executable, arguments: arguments, workingDirectory: workingDirectory, environment: environment));
    return pid;
  }
}

class _RecordingProbe extends ProcessProbe {
  _RecordingProbe();

  final calls = <({String executable, List<String> arguments, Duration? timeout})>[];

  /// What every run answers; null as if the program couldn't be started.
  ProbeResult? answer = const ProbeResult(exitCode: 0, stdout: '3.173.161.41    sdk.hoyoverse.com\n', stderr: '');

  @override
  Future<ProbeResult?> run(String executable, List<String> arguments, {Duration? timeout}) async {
    calls.add((executable: executable, arguments: arguments, timeout: timeout));
    return answer;
  }
}
