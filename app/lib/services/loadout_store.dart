import 'package:flutter/foundation.dart' show visibleForTesting;

import '../models/loadout.dart';
import 'guarded_json_store.dart';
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
class LoadoutStore extends GuardedJsonStore<List<Loadout>> {
  LoadoutStore({String? path}) : super(path);

  /// Set by [refuseDefaultPathInTests].
  static bool _refuseDefaultPath = false;

  /// Makes a store with no path throw when it reads or writes, so no test reaches the developer's own `<appData>/loadouts.json`.
  /// `test/flutter_test_config.dart` calls it for the whole suite.
  @visibleForTesting
  static void refuseDefaultPathInTests() => _refuseDefaultPath = true;

  @override
  String get fileName => 'loadouts.json';

  @override
  String get providerName => 'loadoutStoreProvider';

  @override
  Logger get log => _log;

  @override
  bool get refusesDefaultPath => _refuseDefaultPath;

  @override
  List<Loadout> get empty => const [];

  Future<LoadoutsRead> read() async => switch (await readFile()) {
        (data: final loadouts?, error: _) => LoadoutsReadOk(loadouts),
        (data: _, :final error) => LoadoutsUnreadable(error!),
      };

  /// Vanilla is left out.
  @override
  Map<String, Object?> encode(List<Loadout> data) => {
        'loadouts': [
          for (final loadout in data)
            if (!loadout.isVanilla) _encode(loadout),
        ],
      };

  /// Throws on anything but the shape [encode] produces, except that an entry with no `uid` is dropped.
  @override
  List<Loadout> decode(Map<String, Object?> json) =>
      [for (final loadout in json['loadouts'] as List<Object?>) _decodeLoadout(loadout as Map<String, Object?>)];

  static Map<String, Object?> _encode(Loadout loadout) => {
        'id': loadout.id,
        'name': loadout.name,
        'saved_at': loadout.savedAt.toUtc().toIso8601String(),
        'entries': [for (final entry in loadout.entries) entry.toJson()],
      };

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
