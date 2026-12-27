import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/loadout.dart';
import 'package:zenith/services/loadout_store.dart';
import 'package:path/path.dart' as p;

// Mods, entries, loadouts and a temp `loadouts.json` for the loadout widget tests.

/// A mod whose folder, name and uid all follow [id]: the uid is `uid-<id>` unless [uid] is given, and none with [noUid].
ModInfo mod(String id, {String characterId = 'ellen', bool on = false, String? uid, bool noUid = false}) =>
    ModInfo(id: id, name: id, characterId: characterId, isActive: on, uid: noUid ? null : uid ?? 'uid-$id');

/// The entry that stores [mod] of the same [id].
LoadoutEntry entry(String id, {String characterId = 'ellen'}) =>
    LoadoutEntry(uid: 'uid-$id', name: id, characterId: characterId);

Loadout loadout(String id, String name, List<LoadoutEntry> entries) =>
    Loadout(id: id, name: name, entries: entries, savedAt: DateTime.utc(2026, 12, 1));

/// The path of a `loadouts.json` in a temp directory, seeded with [stored], or holding [raw] as written.
Future<String> storeWith(WidgetTester tester, {List<Loadout> stored = const [], String? raw}) async {
  final dir = Directory.systemTemp.createTempSync('zzz_loadouts_');
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  final path = p.join(dir.path, 'loadouts.json');
  if (raw != null) {
    File(path).writeAsStringSync(raw);
  } else {
    await tester.runAsync(() => LoadoutStore(path: path).write(stored));
  }
  return path;
}
