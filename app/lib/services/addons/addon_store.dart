import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../models/addon.dart';
import '../guarded_json_store.dart';
import '../log/logger.dart';

final _log = Logger('addons');

/// `<appData>/addons.json`: which mods are addons, and what the user chose for them.
class AddonStore extends GuardedJsonStore<AddonsData> {
  AddonStore({String? path}) : super(path);

  static bool _refuseDefaultPath = false;

  /// Makes a store with no path throw when it reads or writes, so no test reaches the developer's own `<appData>/addons.json`.
  /// `test/flutter_test_config.dart` calls it for the whole suite.
  @visibleForTesting
  static void refuseDefaultPathInTests() => _refuseDefaultPath = true;

  @override
  String get fileName => 'addons.json';

  @override
  String get providerName => 'addonStoreProvider';

  @override
  Logger get log => _log;

  @override
  bool get refusesDefaultPath => _refuseDefaultPath;

  @override
  AddonsData get empty => const AddonsData();

  /// The stored record, or null when the file is there and can't be read. A missing file reads as no addons.
  Future<AddonsData?> read() async => (await readFile()).data;

  @override
  Map<String, Object?> encode(AddonsData data) => {
    'installed': {
      ...data.laterInstalled,
      for (final MapEntry(key: id, value: record) in data.installed.entries)
        id.key: {
          'uid': record.uid,
          'folder': record.folder,
          'settings': _settingsJson(record.settings),
        },
    },
    'banner_hidden_for': [...data.bannerHiddenFor],
    'refused': {
      ...data.laterRefused,
      for (final MapEntry(key: id, value: file) in data.refused.entries)
        id.key: {'file_id': file.fileId, 'app_version': file.appVersion},
    },
  };

  @override
  AddonsData decode(Map<String, Object?> json) => AddonsData(
    installed: _byAddon(
      json['installed'],
      (record) => AddonRecord(
        uid: record['uid'] as String,
        folder: record['folder'] as String,
        settings: _settings(record['settings'] as Map<String, Object?>),
      ),
    ),
    bannerHiddenFor: {
      for (final uid in json['banner_hidden_for'] as List<Object?>)
        uid as String,
    },
    refused: _byAddon(
      json['refused'],
      (file) => (
        fileId: file['file_id'] as int,
        appVersion: file['app_version'] as String,
      ),
      known: _all,
    ),
    laterInstalled: _unknown(json['installed'], _mods),
    laterRefused: _unknown(json['refused'], _all),
  );

  static final _mods = {for (final id in AddonId.mods) id.key: id};

  /// ReShade's list of the game's UI can be refused too.
  static final _all = {for (final id in AddonId.values) id.key: id};

  static Map<AddonId, V> _byAddon<V>(
    Object? json,
    V Function(Map<String, Object?> value) read, {
    Map<String, AddonId>? known,
  }) => {
    for (final MapEntry(:key, :value) in (json as Map<String, Object?>).entries)
      ?(known ?? _mods)[key]: read(value as Map<String, Object?>),
  };

  /// The entries of an addon this version doesn't know.
  static Map<String, Object?> _unknown(
    Object? json,
    Map<String, AddonId> known,
  ) => {
    for (final MapEntry(:key, :value) in (json as Map<String, Object?>).entries)
      if (!known.containsKey(key)) key: value,
  };

  static Map<String, Object?> _settingsJson(AddonSettings settings) => {
    'shader_cache': settings.shaderCache,
    'no_outlines': settings.noOutlines,
    'hides': [for (final part in settings.hides) part.name],
    'green_screen':
        '#${settings.greenScreen.toRadixString(16).padLeft(6, '0')}',
    'move_speed': settings.moveSpeed,
    'turn_speed': settings.turnSpeed,
  };

  /// A setting that isn't in the file has its default. A hidden part this version doesn't know is left out.
  static AddonSettings _settings(Map<String, Object?> json) {
    final parts = HideUidPart.values.asNameMap();
    final hides = json['hides'] as List<Object?>?;
    final greenScreen = json['green_screen'] as String?;
    return const AddonSettings().copyWith(
      shaderCache: json['shader_cache'] as bool?,
      noOutlines: json['no_outlines'] as bool?,
      hides: hides == null ? null : {for (final name in hides) ?parts[name]},
      greenScreen: greenScreen == null
          ? null
          : int.parse(greenScreen.substring(1), radix: 16),
      moveSpeed: (json['move_speed'] as num?)?.toDouble(),
      turnSpeed: (json['turn_speed'] as num?)?.toDouble(),
    );
  }
}
