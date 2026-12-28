import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import '../../guarded_json_store.dart';
import '../../log/logger.dart';
import 'launcher_config.dart';
import 'ui_list.dart';

final _log = Logger('addons');

/// What keeps the filters off the game's UI: the list of the UI's shaders, and the files that are only there for this.
/// Each file is a path in ReShade's folder with `/` in it. Zenith deletes these again, and no other.
typedef ReShadeUi = ({UiList list, List<String> files});

/// The ReShade that Zenith installed in one ZZMI folder.
class ReShadeRecord {
  const ReShadeRecord({required this.version, required this.original, this.ui});

  /// The version of ReShade, such as `6.9.1`.
  final String version;

  /// What the launcher's settings had before Zenith changed them for the first time.
  final LauncherLibraries original;

  /// Null while the filters also cover the game's UI.
  final ReShadeUi? ui;

  ReShadeRecord withOriginal(LauncherLibraries original) =>
      ReShadeRecord(version: version, original: original, ui: ui);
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
          'ui': switch (record.ui) {
            null => null,
            (:final list, :final files) => {
              'list_file': list.file,
              'shaders': list.shaders,
              'files': files,
            },
          },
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
      ui: switch (json['ui'] as Map<String, Object?>?) {
        null => null,
        final ui => (
          list: (
            file: ui['list_file'] as int,
            shaders: [...(ui['shaders'] as List<Object?>).cast<int>()],
          ),
          files: [...(ui['files'] as List<Object?>).cast<String>()],
        ),
      },
    );
  }
}
