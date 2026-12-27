import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/loadout.dart';
import 'package:mod_manager_flutter/services/loadout_store.dart';
import 'package:mod_manager_flutter/utils/loadout_plan.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/test_container.dart';

/// A store whose writes can be made to fail.
class _FailingStore extends LoadoutStore {
  _FailingStore({super.path});

  bool failWrites = false;

  @override
  Future<bool> write(List<Loadout> loadouts) => failWrites ? Future.value(false) : super.write(loadouts);
}

/// The loadouts state: every change goes through the store, and nothing is written over a file that can't be read.
void main() {
  late Directory temp;
  late String path;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('zzz_loadouts_notifier_');
    path = p.join(temp.path, 'loadouts.json');
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  ProviderContainer containerWith(LoadoutStore store) {
    final container = testContainer(overrides: [loadoutStoreProvider.overrideWithValue(store)]);
    addTearDown(container.dispose);
    return container;
  }

  ProviderContainer containerAt(String storePath) => containerWith(LoadoutStore(path: storePath));

  LoadoutEntry entry(String uid, {String characterId = 'ellen', String? member}) =>
      LoadoutEntry(uid: uid, name: uid, characterId: characterId, characterMember: member);

  /// A mod whose name, folder and uid are all [id].
  ModInfo mod(String id, {String characterId = 'ellen', String? member}) =>
      ModInfo(id: id, name: id, characterId: characterId, characterMember: member, isActive: false, uid: id);

  List<Loadout> stateOf(ProviderContainer container) =>
      (container.read(loadoutsProvider).requireValue as LoadoutsReadOk).loadouts;

  Future<List<Loadout>> onDisk() async => ((await LoadoutStore(path: path).read()) as LoadoutsReadOk).loadouts;

  Set<String> uidsOf(List<LoadoutEntry> entries) => {for (final e in entries) e.uid};

  Future<String> create(ProviderContainer container, String name, List<LoadoutEntry> entries) async {
    final created = await container.read(loadoutsProvider.notifier).create(name, entries);
    expect(created.result, LoadoutWriteResult.saved);
    return created.id!;
  }

  test('create then read back', () async {
    final container = containerAt(path);
    await container.read(loadoutsProvider.future);
    final entries = [entry('a'), entry('m', characterId: 'sunbringer', member: 'eldreda')];

    final created = await container.read(loadoutsProvider.notifier).create('  Summer  ', entries);
    entries.add(entry('later'));

    expect(created.result, LoadoutWriteResult.saved);
    expect(created.id, isNotNull);
    expect(stateOf(container).single.id, created.id);
    expect(stateOf(container).single.entries.map((e) => e.uid), ['a', 'm']);
    final stored = (await onDisk()).single;
    expect(stored.id, created.id);
    expect(stored.name, 'Summer');
    expect(stored.entries.map((e) => e.uid), ['a', 'm']);
    expect(stored.entries.last.characterMember, 'eldreda');
  });

  test('a taken name is refused, ignoring case', () async {
    final container = containerAt(path);
    final notifier = container.read(loadoutsProvider.notifier);
    final summer = await create(container, 'Summer', [entry('a')]);
    final winter = await create(container, 'Winter', [entry('b')]);

    expect((await notifier.create(' summer ', [entry('c')])).result, LoadoutWriteResult.nameTaken);
    expect(await notifier.rename(winter, 'SUMMER'), LoadoutWriteResult.nameTaken);
    final taken = await notifier.duplicate(summer, 'winter');
    expect(taken.result, LoadoutWriteResult.nameTaken);
    expect(taken.id, isNull);
    expect((await onDisk()).map((l) => l.name), ['Summer', 'Winter']);

    expect(await notifier.rename(summer, 'SUMMER'), LoadoutWriteResult.saved);
    expect((await onDisk()).map((l) => l.name), ['SUMMER', 'Winter']);
  });

  test('an empty name is refused', () async {
    final container = containerAt(path);
    final notifier = container.read(loadoutsProvider.notifier);

    expect((await notifier.create('   ', [entry('a')])).result, LoadoutWriteResult.nameEmpty);
    expect(File(path).existsSync(), isFalse);

    final summer = await create(container, 'Summer', [entry('a')]);
    expect(await notifier.rename(summer, ''), LoadoutWriteResult.nameEmpty);
    expect((await notifier.duplicate(summer, ' ')).result, LoadoutWriteResult.nameEmpty);
    expect((await onDisk()).map((l) => l.name), ['Summer']);
  });

  test('rename keeps the set, duplicate copies it under a new id, delete removes it', () async {
    final container = containerAt(path);
    final notifier = container.read(loadoutsProvider.notifier);
    final summer = await create(container, 'Summer', [entry('a'), entry('b')]);

    expect(await notifier.rename(summer, ' Beach '), LoadoutWriteResult.saved);
    final copy = await notifier.duplicate(summer, 'Beach 2');
    expect(copy.result, LoadoutWriteResult.saved);

    var stored = await onDisk();
    expect(stored.map((l) => l.name), ['Beach', 'Beach 2']);
    expect(stored[0].id, summer);
    expect(stored[1].id, isNot(summer));
    expect(copy.id, stored[1].id, reason: 'duplicate answers the copy’s id');
    expect(stored.map((l) => uidsOf(l.entries)), [
      {'a', 'b'},
      {'a', 'b'},
    ]);

    expect(await notifier.delete(summer), LoadoutWriteResult.saved);
    stored = await onDisk();
    expect(stored.map((l) => l.name), ['Beach 2']);
    expect(stateOf(container).map((l) => l.name), ['Beach 2']);
  });

  test('a loadout that is not stored, Vanilla included, is never written', () async {
    final container = containerAt(path);
    final notifier = container.read(loadoutsProvider.notifier);
    await create(container, 'Summer', [entry('a')]);

    expect((await notifier.saveInto(Loadout.vanillaId, [entry('b')])).result, LoadoutWriteResult.failed);
    expect(await notifier.rename(Loadout.vanillaId, 'Nothing'), LoadoutWriteResult.failed);
    expect(await notifier.delete('gone'), LoadoutWriteResult.failed);
    expect((await onDisk()).map((l) => l.name), ['Summer']);
  });

  test('saveInto keeps the old set for undo, and undo writes it back', () async {
    final container = containerAt(path);
    final notifier = container.read(loadoutsProvider.notifier);
    final summer = await create(container, 'Summer', [entry('a'), entry('b')]);
    final savedAt = stateOf(container).single.savedAt;

    final saved = await notifier.saveInto(summer, [entry('c')]);

    expect(saved.result, LoadoutWriteResult.saved);
    final token = saved.undoToken!;
    expect(uidsOf((await onDisk()).single.entries), {'c'});
    expect(uidsOf(notifier.undoFor(summer, token)!), {'a', 'b'});

    expect(await notifier.undo(summer, token), LoadoutWriteResult.saved);

    final stored = (await onDisk()).single;
    expect(uidsOf(stored.entries), {'a', 'b'});
    expect(stored.savedAt, savedAt);
    expect(notifier.undoFor(summer, token), isNull);
    expect(await notifier.undo(summer, token), LoadoutWriteResult.nothingToUndo);
  });

  test('a save or a take-out that changes nothing writes nothing and keeps no undo', () async {
    final container = containerAt(path);
    final notifier = container.read(loadoutsProvider.notifier);
    final summer = await create(container, 'Summer', [entry('a')]);
    final before = File(path).readAsStringSync();

    final saved = await notifier.saveInto(summer, [entry('a')]);
    final takenOut = await notifier.removeGroup(summer, 'sunbringer', [mod('a')]);

    expect(saved.result, LoadoutWriteResult.saved);
    expect(saved.undoToken, isNull);
    expect(takenOut.result, LoadoutWriteResult.saved);
    expect(takenOut.undoToken, isNull);
    expect(File(path).readAsStringSync(), before);
  });

  test('saveInto compares the set by uid, ignoring order', () async {
    final container = containerAt(path);
    final notifier = container.read(loadoutsProvider.notifier);
    final summer = await create(container, 'Summer', [entry('a'), entry('b')]);
    final before = File(path).readAsStringSync();

    final reordered = await notifier.saveInto(summer, [entry('b'), entry('a')]);

    expect(reordered.result, LoadoutWriteResult.saved);
    expect(reordered.undoToken, isNull, reason: 'the same mods in another order change nothing');
    expect(File(path).readAsStringSync(), before);

    final swapped = await notifier.saveInto(summer, [entry('b'), entry('c')]);
    expect(swapped.undoToken, isNotNull, reason: 'a different uid is a change');

    final refiled = await notifier.saveInto(summer, [entry('c', characterId: 'burnice'), entry('b')]);
    expect(refiled.undoToken, isNotNull, reason: "a uid's stored fields changing is a change");
    expect(uidsOf(stateOf(container).single.entries), {'b', 'c'});
  });

  test('the undo goes with forgetUndo, addMods and delete, and stays through a rename', () async {
    final container = containerAt(path);
    final notifier = container.read(loadoutsProvider.notifier);
    final summer = await create(container, 'Summer', [entry('a')]);
    final winter = await create(container, 'Winter', [entry('b')]);
    final autumn = await create(container, 'Autumn', [entry('e')]);

    final summerToken = (await notifier.saveInto(summer, [entry('c')])).undoToken!;
    final winterToken = (await notifier.saveInto(winter, [entry('d')])).undoToken!;
    final autumnToken = (await notifier.saveInto(autumn, [entry('f')])).undoToken!;

    await notifier.forgetUndo(summer, summerToken);
    expect(notifier.undoFor(summer, summerToken), isNull);

    expect(await notifier.rename(winter, 'Snow'), LoadoutWriteResult.saved);
    expect(uidsOf(notifier.undoFor(winter, winterToken)!), {'b'});

    final plan = AddToLoadoutPlan(
      added: [mod('g')],
      removed: const [],
      leftOutClash: const {},
      leftOutMembers: const [],
      noUid: const [],
    );
    expect(await notifier.addMods(winter, plan), LoadoutWriteResult.saved);
    expect(notifier.undoFor(winter, winterToken), isNull);

    expect(await notifier.delete(autumn), LoadoutWriteResult.saved);
    expect(notifier.undoFor(autumn, autumnToken), isNull);
  });

  test('an older card\'s Undo, or its going, leaves a later change\'s Undo alone', () async {
    final container = containerAt(path);
    final notifier = container.read(loadoutsProvider.notifier);
    final summer = await create(container, 'Summer', [
      entry('ellen-swim'),
      entry('lycaon-suit', characterId: 'lycaon'),
      entry('nicole-witch', characterId: 'nicole'),
    ]);
    final library = [mod('ellen-swim'), mod('lycaon-suit', characterId: 'lycaon'), mod('nicole-witch', characterId: 'nicole')];

    final ellen = (await notifier.removeGroup(summer, 'ellen', library)).undoToken!;
    final lycaon = (await notifier.removeGroup(summer, 'lycaon', library)).undoToken!;
    expect(lycaon, isNot(ellen));

    await notifier.forgetUndo(summer, ellen);
    expect(await notifier.undo(summer, ellen), LoadoutWriteResult.nothingToUndo);
    expect(uidsOf((await onDisk()).single.entries), {'nicole-witch'});
    expect(uidsOf(notifier.undoFor(summer, lycaon)!), {'lycaon-suit', 'nicole-witch'});

    expect(await notifier.undo(summer, lycaon), LoadoutWriteResult.saved);
    expect(uidsOf((await onDisk()).single.entries), {'lycaon-suit', 'nicole-witch'});
  });

  test('an Undo pressed as its card goes still writes the set back', () async {
    final container = containerAt(path);
    final notifier = container.read(loadoutsProvider.notifier);
    final summer = await create(container, 'Summer', [entry('a')]);
    final token = (await notifier.saveInto(summer, [entry('b')])).undoToken!;

    // A card's Undo and its going run in one call when animations are off.
    final undone = notifier.undo(summer, token);
    final forgotten = notifier.forgetUndo(summer, token);

    expect(await undone, LoadoutWriteResult.saved);
    await forgotten;
    expect(uidsOf((await onDisk()).single.entries), {'a'});
    expect(notifier.undoFor(summer, token), isNull);
  });

  test('removeGroup takes out every mod of that group, members included', () async {
    final container = containerAt(path);
    final notifier = container.read(loadoutsProvider.notifier);
    final summer = await create(container, 'Summer', [
      entry('ellen-swim'),
      entry('sun-agent', characterId: 'sunbringer'),
      entry('sun-maid', characterId: 'sunbringer', member: 'eldreda'),
      // Not in the library: its stored character decides.
      entry('sun-gone', characterId: 'sunbringer', member: 'lindverne'),
      // Refiled under Sunbringer since saving: the library decides.
      entry('moved-in'),
      // Refiled under Ellen since saving.
      entry('moved-out', characterId: 'sunbringer'),
    ]);
    final library = [
      mod('ellen-swim'),
      mod('sun-agent', characterId: 'sunbringer'),
      mod('sun-maid', characterId: 'sunbringer', member: 'eldreda'),
      mod('moved-in', characterId: 'sunbringer'),
      mod('moved-out'),
    ];

    final takenOut = await notifier.removeGroup(summer, 'sunbringer', library);

    expect(takenOut.result, LoadoutWriteResult.saved);
    expect(uidsOf((await onDisk()).single.entries), {'ellen-swim', 'moved-out'});
    expect(notifier.undoFor(summer, takenOut.undoToken!)!.length, 6);

    expect(await notifier.undo(summer, takenOut.undoToken!), LoadoutWriteResult.saved);
    expect((await onDisk()).single.entries.length, 6);
  });

  test('addMods applies the plan\'s added and removed', () async {
    final container = containerAt(path);
    final notifier = container.read(loadoutsProvider.notifier);
    final summer = await create(container, 'Summer', [entry('old'), entry('keep')]);
    final plan = AddToLoadoutPlan(
      added: [mod('new', characterId: 'sunbringer', member: 'eldreda')],
      removed: [entry('old')],
      leftOutClash: {
        'ellen': [mod('clash')],
      },
      leftOutMembers: [mod('member')],
      noUid: [mod('nouid')],
    );

    expect(await notifier.addMods(summer, plan), LoadoutWriteResult.saved);

    final stored = (await onDisk()).single;
    expect(stored.entries.map((e) => e.uid), ['keep', 'new']);
    final added = stored.entries.last;
    expect(added.name, 'new');
    expect(added.characterId, 'sunbringer');
    expect(added.characterMember, 'eldreda');
  });

  test('nothing is written while the file is unreadable', () async {
    File(path).writeAsStringSync('{"schema_version": 1, "loadouts": [');
    final container = containerAt(path);
    final notifier = container.read(loadoutsProvider.notifier);

    expect(await container.read(loadoutsProvider.future), isA<LoadoutsUnreadable>());
    expect((await notifier.create('Summer', [entry('a')])).result, LoadoutWriteResult.unreadable);
    expect((await notifier.saveInto('x', [entry('a')])).result, LoadoutWriteResult.unreadable);
    expect(await notifier.rename('x', 'Winter'), LoadoutWriteResult.unreadable);
    expect((await notifier.duplicate('x', 'Winter')).result, LoadoutWriteResult.unreadable);
    expect(await notifier.delete('x'), LoadoutWriteResult.unreadable);
    expect((await notifier.removeGroup('x', 'ellen', [mod('a')])).result, LoadoutWriteResult.unreadable);
    expect(
      await notifier.addMods(
        'x',
        AddToLoadoutPlan(added: [mod('a')], removed: const [], leftOutClash: const {}, leftOutMembers: const [], noUid: const []),
      ),
      LoadoutWriteResult.unreadable,
    );
    expect(await notifier.undo('x', 1), LoadoutWriteResult.unreadable);

    expect(File(path).readAsStringSync(), '{"schema_version": 1, "loadouts": [');
  });

  test('a write that fails leaves the state and the undo as they were', () async {
    final store = _FailingStore(path: path);
    final container = containerWith(store);
    final notifier = container.read(loadoutsProvider.notifier);
    final summer = await create(container, 'Summer', [entry('a')]);
    final token = (await notifier.saveInto(summer, [entry('b')])).undoToken!;
    store.failWrites = true;

    final saved = await notifier.saveInto(summer, [entry('c')]);
    final created = await notifier.create('Winter', [entry('d')]);

    expect(saved.result, LoadoutWriteResult.failed);
    expect(saved.undoToken, isNull);
    expect(created.result, LoadoutWriteResult.failed);
    expect(created.id, isNull);
    expect(uidsOf(notifier.undoFor(summer, token)!), {'a'});
    expect(stateOf(container).map((l) => l.name), ['Summer']);
    expect(uidsOf(stateOf(container).single.entries), {'b'});
  });

  test('changes made together all land', () async {
    final container = containerAt(path);
    final notifier = container.read(loadoutsProvider.notifier);

    final results = await Future.wait([
      notifier.create('Summer', [entry('a')]),
      notifier.create('Winter', [entry('b')]),
      notifier.create('summer', [entry('c')]),
    ]);

    expect(results.map((r) => r.result), [LoadoutWriteResult.saved, LoadoutWriteResult.saved, LoadoutWriteResult.nameTaken]);
    expect((await onDisk()).map((l) => l.name), ['Summer', 'Winter']);
  });
}
