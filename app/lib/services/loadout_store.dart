import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import '../models/loadout.dart';
import '../utils/path_helper.dart';
import '../utils/replace_file.dart';
import '../utils/serial_queue.dart';
import 'log/logger.dart';

final _log = Logger('loadouts');

/// What [LoadoutStore.read] found.
sealed class LoadoutsRead {
  const LoadoutsRead();
}

/// The stored loadouts, Vanilla never among them. A missing file reads as none.
class LoadoutsReadOk extends LoadoutsRead {
  const LoadoutsReadOk(this.loadouts);
  final List<Loadout> loadouts;
}

/// The file is there and cannot be read: truncated, a value of the wrong type, or a `schema_version` other than 1.
/// The store refuses every write until a read succeeds, so the loadouts in it are never replaced.
class LoadoutsUnreadable extends LoadoutsRead {
  const LoadoutsUnreadable(this.error);
  final Object error;
}

/// `<appData>/loadouts.json`, kept apart from `config.json` so a bad value in one can never cost the other.
///
/// Reads and writes run one at a time, in the order they were called.
class LoadoutStore {
  LoadoutStore({this._path});

  static const int schemaVersion = 1;

  final String? _path;
  final SerialQueue _queue = SerialQueue();
  bool _lastReadUnreadable = false;

  /// Set by [refuseDefaultPathInTests].
  static bool _refuseDefaultPath = false;

  /// Makes a store with no path throw when it reads or writes, so no test reaches the developer's own `<appData>/loadouts.json`.
  /// `test/flutter_test_config.dart` calls it for the whole suite.
  @visibleForTesting
  static void refuseDefaultPathInTests() => _refuseDefaultPath = true;

  /// Throws in tests when no path was given, see [refuseDefaultPathInTests].
  String get path {
    if (_path case final path?) return path;
    if (_refuseDefaultPath) {
      throw StateError(
        'LoadoutStore reached the real <appData>/loadouts.json from a test. '
        'Override it with loadoutStoreProvider.overrideWithValue(LoadoutStore(path: …)) over a temp directory.',
      );
    }
    return p.join(PathHelper.getAppDataPath(), 'loadouts.json');
  }

  Future<LoadoutsRead> read() => _queue.run(() async {
        // Outside the try, so a path refused in tests fails the read rather than reading as unreadable.
        final file = File(path);
        try {
          if (!await file.exists()) {
            _lastReadUnreadable = false;
            return const LoadoutsReadOk([]);
          }
          final loadouts = _decode(jsonDecode(await file.readAsString()));
          _lastReadUnreadable = false;
          return LoadoutsReadOk(loadouts);
        } on Object catch (error) {
          _lastReadUnreadable = true;
          _log.warning('loadouts unreadable', error: error, fields: {'path': path});
          return LoadoutsUnreadable(error);
        }
      });

  /// Writes [loadouts], leaving Vanilla out, through [writeFileReplacing], so a write that fails part-way leaves the previous file whole.
  /// Returns false without writing when the last [read] found the file unreadable.
  Future<bool> write(List<Loadout> loadouts) => _queue.run(() async {
        if (_lastReadUnreadable) {
          _log.warning('loadouts not written, the file is unreadable', fields: {'path': path});
          return false;
        }
        final file = File(path);
        try {
          final json = {
            'schema_version': schemaVersion,
            'loadouts': [
              for (final loadout in loadouts)
                if (!loadout.isVanilla) _encode(loadout),
            ],
          };
          await file.parent.create(recursive: true);
          await writeFileReplacing(file, const JsonEncoder.withIndent('  ').convert(json));
          return true;
        } catch (error) {
          _log.warning('loadouts not written', error: error, fields: {'path': path});
          return false;
        }
      });

  static Map<String, Object?> _encode(Loadout loadout) => {
        'id': loadout.id,
        'name': loadout.name,
        'saved_at': loadout.savedAt.toUtc().toIso8601String(),
        'entries': [for (final entry in loadout.entries) entry.toJson()],
      };

  /// Throws on anything but the shape [write] produces, except that an entry with no `uid` is dropped.
  static List<Loadout> _decode(Object? json) {
    final root = json as Map<String, Object?>;
    final version = root['schema_version'] as int;
    if (version != schemaVersion) {
      throw FormatException('loadouts.json has a schema_version this app does not read', version);
    }
    return [for (final loadout in root['loadouts'] as List<Object?>) _decodeLoadout(loadout as Map<String, Object?>)];
  }

  static Loadout _decodeLoadout(Map<String, Object?> json) => Loadout(
        id: json['id'] as String,
        name: json['name'] as String,
        savedAt: DateTime.parse(json['saved_at'] as String).toUtc(),
        entries: [
          for (final entry in json['entries'] as List<Object?>)
            if ((entry as Map<String, Object?>)['uid'] != null) LoadoutEntry.fromJson(entry),
        ],
      );
}
