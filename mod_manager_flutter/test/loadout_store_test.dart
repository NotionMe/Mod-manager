import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:mod_manager_flutter/models/loadout.dart';
import 'package:mod_manager_flutter/services/loadout_store.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/test_container.dart';

void main() {
  late Directory temp;
  late LoadoutStore store;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('zzz_loadouts_');
    store = LoadoutStore(path: p.join(temp.path, 'loadouts.json'));
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  final summer = Loadout(
    id: Loadout.newId(),
    name: 'Summer',
    entries: const [
      LoadoutEntry(uid: 'a1', name: 'Ellen Swimsuit', characterId: 'ellen'),
      LoadoutEntry(uid: 'b2', name: 'Sunbringer Beach', characterId: 'sunbringer', characterMember: 'sunbringer_b'),
    ],
    savedAt: DateTime.utc(2026, 7, 1, 12, 30),
  );
  final halloween = Loadout(
    id: Loadout.newId(),
    name: 'Halloween',
    entries: const [LoadoutEntry(uid: 'c3', name: 'Nicole Witch', characterId: 'nicole')],
    savedAt: DateTime.utc(2026, 10, 31, 20),
  );

  test('a missing file reads as no loadouts', () async {
    final read = await store.read();

    expect(read, isA<LoadoutsReadOk>());
    expect((read as LoadoutsReadOk).loadouts, isEmpty);
  });

  test('what is written reads back', () async {
    expect(await store.write([summer, halloween]), isTrue);

    final read = await store.read();
    expect(read, isA<LoadoutsReadOk>());
    final loadouts = (read as LoadoutsReadOk).loadouts;
    expect(loadouts.map((l) => l.name), ['Summer', 'Halloween']);
    expect(loadouts.map((l) => l.id), [summer.id, halloween.id]);
    expect(loadouts.map((l) => l.savedAt), [summer.savedAt, halloween.savedAt]);
    expect(loadouts[0].uids, {'a1', 'b2'});
    expect(loadouts[1].uids, {'c3'});
    expect(loadouts[0].entries.map((e) => e.characterMember), [null, 'sunbringer_b']);
    expect(loadouts[0].entries.map((e) => e.name), ['Ellen Swimsuit', 'Sunbringer Beach']);
    expect(loadouts[0].entries.map((e) => e.characterId), ['ellen', 'sunbringer']);
  });

  test('the file carries schema_version 1', () async {
    await store.write([summer]);

    final json = jsonDecode(File(store.path).readAsStringSync()) as Map<String, Object?>;
    expect(json['schema_version'], 1);
  });

  test('a write leaves no temporary file', () async {
    await store.write([summer]);

    expect(File(store.path).existsSync(), isTrue);
    expect(File('${store.path}.tmp').existsSync(), isFalse);
  });

  test('an unreadable file is never written over', () async {
    const truncated = '{"schema_version": 1, "loadouts": [{"id": 3';
    File(store.path).writeAsStringSync(truncated);
    final before = File(store.path).readAsBytesSync();

    expect(await store.read(), isA<LoadoutsUnreadable>());
    expect(await store.write([summer]), isFalse);
    expect(File(store.path).readAsBytesSync(), before);
  });

  test('a newer schema reads as unreadable', () async {
    File(store.path).writeAsStringSync('{"schema_version": 2, "loadouts": []}');

    expect(await store.read(), isA<LoadoutsUnreadable>());
  });

  test('a schema_version below 1 reads as unreadable', () async {
    File(store.path).writeAsStringSync('{"schema_version": 0, "loadouts": []}');

    expect(await store.read(), isA<LoadoutsUnreadable>());
  });

  test('a write that fails part-way returns false and leaves no temporary file', () async {
    // A folder where the file goes makes the rename fail after the temporary file is written.
    Directory(store.path).createSync();

    expect(await store.write([summer]), isFalse);
    expect(File('${store.path}.tmp').existsSync(), isFalse);
    expect(Directory(store.path).existsSync(), isTrue);
  });

  test('a good read after an unreadable one lets writes through again', () async {
    File(store.path).writeAsStringSync('{"schema_version": 1, "loadouts": [');
    expect(await store.read(), isA<LoadoutsUnreadable>());
    expect(await store.write([summer]), isFalse);

    File(store.path).writeAsStringSync('{"schema_version": 1, "loadouts": []}');
    expect(await store.read(), isA<LoadoutsReadOk>());
    expect(await store.write([summer]), isTrue);

    final read = await store.read();
    expect((read as LoadoutsReadOk).loadouts.single.id, summer.id);
  });

  test('a value of the wrong type reads as unreadable', () async {
    File(store.path).writeAsStringSync(
      '{"schema_version": 1, "loadouts": [{"id": 3, "name": "Summer", "saved_at": "2026-07-01T12:30:00.000Z", "entries": []}]}',
    );

    expect(await store.read(), isA<LoadoutsUnreadable>());
    expect(await store.write([summer]), isFalse);
  });

  test('an entry with no uid is dropped', () async {
    File(store.path).writeAsStringSync(jsonEncode({
      'schema_version': 1,
      'loadouts': [
        {
          'id': 'abc',
          'name': 'Summer',
          'saved_at': '2026-07-01T12:30:00.000Z',
          'entries': [
            {'name': 'No uid', 'character_id': 'ellen'},
            {'uid': 'a1', 'name': 'Ellen Swimsuit', 'character_id': 'ellen'},
          ],
        },
      ],
    }));

    final read = await store.read();
    expect(read, isA<LoadoutsReadOk>());
    expect((read as LoadoutsReadOk).loadouts.single.uids, {'a1'});
  });

  test('Vanilla is never written', () async {
    await store.write([Loadout.vanilla('Vanilla'), summer]);

    final json = jsonDecode(File(store.path).readAsStringSync()) as Map<String, Object?>;
    final loadouts = json['loadouts'] as List;
    expect(loadouts, hasLength(1));
    expect((loadouts.single as Map)['id'], summer.id);
    expect((loadouts.single as Map)['name'], 'Summer');
  });

  test("in tests the default path is refused, and the provider's read fails with how to give it a temp store", () async {
    final container = testContainer();
    addTearDown(container.dispose);
    final defaultStore = container.read(loadoutStoreProvider);

    await expectLater(
      container.read(loadoutsProvider.future),
      throwsA(isA<StateError>().having((e) => e.message, 'message', contains('loadoutStoreProvider.overrideWithValue'))),
    );
    expect(container.read(loadoutsProvider).hasError, isTrue);
    expect(await defaultStore.write([summer]).then((_) => 'written', onError: (Object e) => '$e'),
        contains('loadoutStoreProvider.overrideWithValue'));
  });
}
