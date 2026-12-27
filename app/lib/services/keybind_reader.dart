/// Reading the in-game keys of many mod folders at once, on a worker isolate.
///
/// Listing every file of a library and cutting its `.ini` files into lines is work for the processor, and on the
/// UI isolate a library of a few hundred mods holds the window for it.
library;

import 'dart:isolate';

import '../models/keybind_info.dart';
import 'ini_files_stamp.dart';
import 'ini_parser_service.dart';
import 'log/log_format.dart';
import 'log/log_level.dart';
import 'log/log_record.dart';
import 'log/log_sinks.dart';
import 'log/logger.dart';

/// A mod folder to read. [known] is the stamp its keys are already held under, or null when they must be parsed.
typedef KeybindRequest = ({String folder, IniFilesStamp? known});

/// What reading one folder came to. [keys] is null when the keys already held still stand: the files match
/// [KeybindRequest.known], or the folder can't be read. [stamp] is what [keys] may be kept under, null when a file
/// changed while they were parsed.
typedef KeybindRead = ({List<KeybindInfo>? keys, IniFilesStamp? stamp});

/// The keys of each of [requests], in their order.
///
/// What the worker logs is logged here, with the time it happened there, since a worker has no log of its own
/// (`docs/logging.md` §8).
Future<List<KeybindRead>> readKeybinds(List<KeybindRequest> requests) async {
  if (requests.isEmpty) return const [];
  final result = await _onWorker(requests, {...IniFilesStamp.warnedFolders});
  IniFilesStamp.warnedFolders.addAll(result.warned);
  result.records.forEach(Log.router.add);
  return result.reads;
}

typedef _WorkerResult = ({List<KeybindRead> reads, List<LogRecord> records, Set<String> warned});

/// Apart from [readKeybinds] so the closure sent to the worker holds nothing but these two.
Future<_WorkerResult> _onWorker(List<KeybindRequest> requests, Set<String> warned) => Isolate.run(() async {
      final log = _CollectingSink();
      Log.install(LogRouter(sinks: [log]));
      IniFilesStamp.warnedFolders.addAll(warned);
      final reads = await Future.wait(requests.map(_read));
      return (reads: reads, records: log.records, warned: IniFilesStamp.warnedFolders);
    });

/// The folder is listed once: the parse reads the files the stamp found.
Future<KeybindRead> _read(KeybindRequest request) async {
  try {
    final before = await IniFilesStamp.take(request.folder);
    if (before == null || (request.known?.matches(before) ?? false)) return (keys: null, stamp: null);

    final keys = await IniParserService().parseIniFiles(before.paths, modFolder: request.folder);

    // An `.ini` added meanwhile is not in either stamp, and the next read's listing finds it.
    final after = await before.restat();
    return (keys: keys, stamp: after != null && before.matches(after) ? before : null);
  } catch (_) {
    return (keys: null, stamp: null);
  }
}

/// Holds the worker's log records for [readKeybinds] to log on the caller's isolate.
class _CollectingSink extends LogSink {
  final records = <LogRecord>[];

  @override
  LogFormat get format => LogFormat.file;

  @override
  LogLevel get threshold => LogLevel.debug;

  @override
  void write(LogRecord record, String line) => records.add(record);
}
