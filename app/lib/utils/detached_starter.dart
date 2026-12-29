import 'dart:io';

import 'package:path/path.dart' as p;

/// Starts a program that outlives the app and is never waited on, such as the game's launcher.
///
/// A seam, like `ProcessProbe`: a test passes a recording fake to see the command without starting anything.
/// `ProcessProbe` itself doesn't fit, since it waits for the program and kills it on a timeout.
class DetachedStarter {
  const DetachedStarter();

  /// Sends what the program `$@` prints to the file `$0`, or nowhere when that can't be written. The shell becomes the
  /// program, so its process id is the program's. It appends to the emptied file, so an earlier launch that still
  /// prints adds lines rather than writing over them.
  static const String _logScript = r'if ( : > "$0" ) 2>/dev/null; then exec "$@" >> "$0" 2>&1; fi; exec "$@"';

  /// Returns the started program's process id. Throws a [ProcessException] when [executable] can't be run at all.
  ///
  /// [logFile] takes what the program prints, and starts empty. The program holds the file itself, so it can go on
  /// after the app has closed. It needs a POSIX shell.
  Future<int> start(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    Map<String, String> environment = const {},
    String? logFile,
  }) async {
    // The shell starts whatever the program is, so a missing one has to be found here.
    if (logFile != null && !await _canRun(executable)) {
      throw ProcessException(executable, arguments, 'No such file or directory', 2);
    }
    final process = await Process.start(
      logFile == null ? executable : 'sh',
      logFile == null ? arguments : ['-c', _logScript, logFile, executable, ...arguments],
      workingDirectory: workingDirectory,
      environment: environment,
      mode: ProcessStartMode.detached,
    );
    return process.pid;
  }

  static Future<bool> _canRun(String executable) async {
    final candidates = executable.contains('/')
        ? [executable]
        : [for (final folder in (Platform.environment['PATH'] ?? '').split(':')) p.join(folder, executable)];
    for (final candidate in candidates) {
      if (await isExecutableFile(candidate)) return true;
    }
    return false;
  }
}

/// Whether [path] is a file with any of the owner, group or other execute bits.
Future<bool> isExecutableFile(String path) async {
  final stat = await FileStat.stat(path);
  return stat.type == FileSystemEntityType.file && stat.mode & 0x49 != 0;
}
