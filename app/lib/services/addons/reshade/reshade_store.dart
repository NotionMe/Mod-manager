import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import '../../guarded_json_store.dart';
import '../../log/logger.dart';
import 'launcher_config.dart';

final _log = Logger('addons');

/// The ReShade that Zenith installed in one ZZMI folder.
class ReShadeRecord {
  const ReShadeRecord({
    required this.version,
    required this.original,
    this.uiKept = false,
    this.uiListFile,
  });

  /// The version of ReShade, such as `6.9.1`.
  final String version;

  /// What the launcher's settings had before Zenith changed them for the first time.
  final LauncherLibraries original;

  /// Whether the filters are kept off the game's UI.
  final bool uiKept;

  /// The GameBanana file with the list of the UI's shaders, null without one.
  final int? uiListFile;

  ReShadeRecord withVersion(String version) => _with(version: version);

  ReShadeRecord withOriginal(LauncherLibraries original) =>
      _with(original: original);

  ReShadeRecord _with({String? version, LauncherLibraries? original}) =>
      ReShadeRecord(
        version: version ?? this.version,
        original: original ?? this.original,
        uiKept: uiKept,
        uiListFile: uiListFile,
      );
}

/// The records of all ZZMI folders, by [reShadeRecordKey].
typedef ReShadeRecords = Map<String, ReShadeRecord>;

/// [zzmiPath] as [ReShadeRecords] has it: without links, so every way to the folder leads to its one record.
Future<String> reShadeRecordKey(String zzmiPath) async {
  try {
    return await Directory(zzmiPath).resolveSymbolicLinks();
  } on FileSystemException {
    return p.normalize(zzmiPath);
  }
}

/// `<appData>/reshade.json`: where Zenith installed ReShade, and what the launcher's settings had before.
class ReShadeStore extends GuardedJsonStore<ReShadeRecords> {
  ReShadeStore({String? path}) : super(path);

  static bool _refuseDefaultPath = false;

  /// Makes a store with no path throw when it reads or writes, so no test reaches the developer's own `<appData>/reshade.json`.
  /// `test/flutter_test_config.dart` calls it for the whole suite.
  @visibleForTesting
  static void refuseDefaultPathInTests() => _refuseDefaultPath = true;

  @override
  String get fileName => 'reshade.json';

  @override
  String get providerName => 'reShadeStoreProvider';

  @override
  Logger get log => _log;

  @override
  bool get refusesDefaultPath => _refuseDefaultPath;

  @override
  ReShadeRecords get empty => const {};

  /// The stored records, or null when the file is there and can't be read. A missing file reads as none.
  Future<ReShadeRecords?> read() async => (await readFile()).data;

  @override
  Map<String, Object?> encode(ReShadeRecords data) => {
    'installed': {
      for (final MapEntry(key: zzmi, value: record) in data.entries)
        zzmi: {
          'version': record.version,
          'original': {
            'list': record.original.list,
            'signature': record.original.signature,
            'enabled': record.original.enabled,
            'mode': record.original.mode,
          },
          'ui_kept': record.uiKept,
          'ui_list_file': record.uiListFile,
        },
    },
  };

  @override
  ReShadeRecords decode(Map<String, Object?> json) => {
    for (final MapEntry(key: zzmi, :value)
        in (json['installed'] as Map<String, Object?>).entries)
      zzmi: _record(value as Map<String, Object?>),
  };

  static ReShadeRecord _record(Map<String, Object?> json) {
    final original = json['original'] as Map<String, Object?>;
    return ReShadeRecord(
      version: json['version'] as String,
      original: LauncherLibraries(
        list: original['list'] as String,
        signature: original['signature'] as String,
        enabled: original['enabled'] as bool,
        mode: original['mode'] as String,
      ),
      uiKept: json['ui_kept'] as bool,
      uiListFile: json['ui_list_file'] as int?,
    );
  }
}
