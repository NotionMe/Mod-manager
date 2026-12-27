import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/loadout.dart';
import 'package:zenith/utils/categories.dart';
import 'package:zenith/utils/loadout_plan.dart';

/// What a loadout captures, what Apply changes, what its page shows, and what Add to loadout does to its set.
void main() {
  /// A mod whose name, folder and uid are all [id], unless [noUid].
  ModInfo mod(String id, {String characterId = 'ellen', String? member, bool on = false, bool noUid = false}) =>
      ModInfo(
        id: id,
        name: id,
        characterId: characterId,
        characterMember: member,
        isActive: on,
        uid: noUid ? null : id,
      );

  /// A loadout holding [uids], each stored under [characters]' entry for it or Ellen, with [members]' member.
  Loadout loadout(
    List<String> uids, {
    Map<String, String> characters = const {},
    Map<String, String> members = const {},
  }) =>
      Loadout(
        id: 'summer',
        name: 'Summer',
        entries: [
          for (final uid in uids)
            LoadoutEntry(
              uid: uid,
              name: uid,
              characterId: characters[uid] ?? 'ellen',
              characterMember: members[uid],
            ),
        ],
        savedAt: DateTime.utc(2026, 7, 1),
      );

  List<String> ids(Iterable<ModInfo> mods) => [for (final m in mods) m.id];
  bool isActive(ModInfo m) => m.isActive;

  group('capture', () {
    test('capture takes every mod that is on, categories and Unassigned included', () {
      final library = [
        mod('a', on: true),
        mod('hud', characterId: 'cat_ui', on: true),
        mod('x', characterId: 'unknown', on: true),
        mod('b'),
      ];

      final captured = captureWhatsOn(library, onAfterWrite: isActive);

      expect({for (final e in captured) e.uid}, {'a', 'hud', 'x'});
      final hud = captured.firstWhere((e) => e.uid == 'hud');
      expect(hud.name, 'hud');
      expect(hud.characterId, 'cat_ui');
    });

    test('capture skips a mod without a uid and notCapturable names it', () {
      final library = [mod('a', on: true), mod('loose', on: true, noUid: true), mod('idle', noUid: true)];

      expect([for (final e in captureWhatsOn(library, onAfterWrite: isActive)) e.uid], ['a']);
      expect(ids(notCapturable(library, onAfterWrite: isActive)), ['loose']);
    });

    test('a second copy that is on is left out and notCapturable names it', () {
      // A uid stands for one folder, so the file-manager copy of a mod that is on can't be saved beside it.
      final library = [
        ModInfo(id: 'Swim', name: 'Swim', characterId: 'ellen', isActive: true, uid: 'u1'),
        ModInfo(id: 'Swim (copy)', name: 'Swim (copy)', characterId: 'ellen', isActive: true, uid: 'u1'),
        ModInfo(id: 'Swim (old)', name: 'Swim (old)', characterId: 'ellen', isActive: false, uid: 'u1'),
      ];

      expect([for (final e in captureWhatsOn(library, onAfterWrite: isActive)) e.name], ['Swim']);
      expect(ids(notCapturable(library, onAfterWrite: isActive)), ['Swim (copy)']);
    });

    test('capture keeps a mod being written that its write turns back on', () {
      final library = [mod('a'), mod('b')];

      final captured = captureWhatsOn(library, onAfterWrite: (m) => m.id == 'a' || m.isActive);

      expect([for (final e in captured) e.uid], ['a']);
    });

    test('capture stores the member a mod is filed under', () {
      final library = [mod('maid', characterId: 'sunbringer', member: 'eldreda', on: true)];

      final entry = captureWhatsOn(library, onAfterWrite: isActive).single;

      expect(entry.characterId, 'sunbringer');
      expect(entry.characterMember, 'eldreda');
    });
  });

  group('apply', () {
    test('apply turns off everything outside the set and on everything in it', () {
      final library = [mod('a'), mod('b', on: true), mod('hud', characterId: 'cat_ui', on: true)];

      final plan = planApply(loadout(['a']), library, writing: const {}, onAfterWrite: isActive);

      expect(ids(plan.turnOn), ['a']);
      expect(ids(plan.turnOff), ['b', 'hud']);
      expect(plan.missing, isEmpty);
      expect(plan.writingOn, isEmpty);
      expect(plan.writingOff, isEmpty);
    });

    test('apply leaves a set mod that is already on alone', () {
      final library = [mod('a', on: true), mod('b')];

      final plan = planApply(loadout(['a']), library, writing: const {}, onAfterWrite: isActive);

      expect(plan.turnOn, isEmpty);
      expect(plan.turnOff, isEmpty);
    });

    test('apply ignores One at a time', () {
      // The planner has no One at a time input at all: two mods of one character saved together go on together.
      final library = [mod('a'), mod('b')];

      final plan = planApply(loadout(['a', 'b']), library, writing: const {}, onAfterWrite: isActive);

      expect(ids(plan.turnOn), ['a', 'b']);
      expect(plan.turnOff, isEmpty);
    });

    test('a missing mod is listed, not applied', () {
      final library = [mod('a')];

      final plan = planApply(loadout(['a', 'gone']), library, writing: const {}, onAfterWrite: isActive);

      expect(plan.missing.single.uid, 'gone');
      expect(ids(plan.turnOn), ['a']);
    });

    test('a mod being written goes to writingOn or writingOff', () {
      final library = [mod('a'), mod('b', on: true), mod('c')];

      final plan = planApply(loadout(['a']), library, writing: const {'a', 'b'}, onAfterWrite: isActive);

      expect(ids(plan.writingOff), ['b']);
      expect(ids(plan.writingOn), ['a']);
      expect(plan.turnOff, isEmpty);
      expect(plan.turnOn, isEmpty);
    });

    test('a mod being written outside the set is handed to its write even while it reads off', () {
      // A write turns its mod off while it runs and back on as it ends, so reading off mid-write proves nothing.
      final library = [mod('b')];

      final plan = planApply(loadout(const []), library, writing: const {'b'}, onAfterWrite: isActive);

      expect(ids(plan.writingOff), ['b']);
      expect(plan.turnOff, isEmpty);
    });

    test('a set mod whose write turns it back on is in no list', () {
      // `a` was on as its write started, so it reads off now and is on again when the write ends.
      final library = [mod('a'), mod('c')];

      final plan = planApply(
        loadout(['a', 'c']),
        library,
        writing: const {'a', 'c'},
        onAfterWrite: (m) => m.id == 'a',
      );

      expect(ids(plan.writingOn), ['c']);
      expect(plan.turnOn, isEmpty);
      expect(plan.writingOff, isEmpty);
    });

    group('two folders with one uid', () {
      // A folder copied in a file manager keeps its uid: one copy stands for the entry, the others are outside.
      ModInfo copy(String id, {bool on = false}) =>
          ModInfo(id: id, name: id, characterId: 'ellen', isActive: on, uid: 'u1');
      Loadout saved(String name) => Loadout(
        id: 'summer',
        name: 'Summer',
        entries: [LoadoutEntry(uid: 'u1', name: name, characterId: 'ellen')],
        savedAt: DateTime.utc(2026, 7, 1),
      );

      test('apply turns on the copy named as saved and off the other', () {
        final library = [copy('Swim (copy)', on: true), copy('Swim')];

        final plan = planApply(saved('Swim'), library, writing: const {}, onAfterWrite: isActive);

        expect(ids(plan.turnOn), ['Swim']);
        expect(ids(plan.turnOff), ['Swim (copy)']);
      });

      test('with no copy named as saved, the first in library order stands for it', () {
        final library = [copy('Swim A'), copy('Swim B', on: true)];

        final plan = planApply(saved('Swim'), library, writing: const {}, onAfterWrite: isActive);

        expect(ids(plan.turnOn), ['Swim A']);
        expect(ids(plan.turnOff), ['Swim B']);
      });

      test('isApplied and the rows follow the same copy', () {
        final both = [copy('Swim', on: true), copy('Swim (copy)', on: true)];
        final one = [copy('Swim', on: true), copy('Swim (copy)')];

        expect(isApplied(saved('Swim'), both), isFalse);
        expect(isApplied(saved('Swim'), one), isTrue);
        final line = loadoutRows(saved('Swim'), both).inLoadout.single.lines.single;
        expect(ids(line.stays), ['Swim']);
        expect(ids(line.turnsOff), ['Swim (copy)']);
      });
    });

    test('finds a mod by uid after a rename', () {
      final renamed = Loadout(
        id: 'summer',
        name: 'Summer',
        entries: const [LoadoutEntry(uid: 'u1', name: 'Old', characterId: 'ellen')],
        savedAt: DateTime.utc(2026, 7, 1),
      );
      final library = [ModInfo(id: 'New', name: 'New', characterId: 'ellen', isActive: false, uid: 'u1')];

      final plan = planApply(renamed, library, writing: const {}, onAfterWrite: isActive);

      expect(plan.turnOn.single.id, 'New');
      expect(plan.missing, isEmpty);
    });

    test('Vanilla turns everything off', () {
      final library = [
        mod('a', on: true),
        mod('b'),
        mod('hud', characterId: 'cat_ui', on: true),
        mod('loose', on: true, noUid: true),
      ];

      final plan = planApply(Loadout.vanilla('Vanilla'), library, writing: const {}, onAfterWrite: isActive);

      expect(ids(plan.turnOff), ['a', 'hud', 'loose']);
      expect(plan.turnOn, isEmpty);
    });

    test('isApplied ignores missing mods', () {
      final summer = loadout(['a', 'gone']);

      expect(isApplied(summer, [mod('a', on: true), mod('b')]), isTrue);
      expect(isApplied(summer, [mod('a', on: true), mod('b', on: true)]), isFalse);
      expect(isApplied(summer, [mod('a'), mod('b')]), isFalse);
    });

    test('Vanilla reads applied when nothing is on', () {
      expect(isApplied(Loadout.vanilla('Vanilla'), [mod('a'), mod('b')]), isTrue);
      expect(isApplied(Loadout.vanilla('Vanilla'), [mod('a', on: true)]), isFalse);
    });
  });

  group('rows', () {
    test('rows put a character with no set mod outside', () {
      final library = [mod('a'), mod('p', characterId: 'burnice', on: true)];

      final rows = loadoutRows(loadout(['a']), library);

      expect(rows.inLoadout.single.groupId, 'ellen');
      expect(ids(rows.inLoadout.single.lines.single.turnsOn), ['a']);
      expect(rows.outside.single.groupId, 'burnice');
      expect(rows.outside.single.lines.single.member, isNull);
      expect(ids(rows.outside.single.lines.single.turnsOff), ['p']);
    });

    test('a character with nothing on and nothing in the set has no row', () {
      final rows = loadoutRows(loadout(['a']), [mod('a', on: true), mod('p', characterId: 'burnice')]);

      expect([for (final r in rows.inLoadout) r.groupId], ['ellen']);
      expect(rows.outside, isEmpty);
    });

    test('an agent with members gets a line per member', () {
      final library = [
        mod('trio', characterId: 'sunbringer'),
        mod('maid', characterId: 'sunbringer', member: 'eldreda', on: true),
      ];

      final rows = loadoutRows(loadout(['trio'], characters: {'trio': 'sunbringer'}), library);

      final row = rows.inLoadout.single;
      expect(row.groupId, 'sunbringer');
      expect([for (final l in row.lines) l.member], [null, 'eldreda', 'lindverne', 'dracaene']);
      expect(ids(row.lines[0].turnsOn), ['trio']);
      expect(ids(row.lines[1].turnsOff), ['maid']);
      expect(rows.outside, isEmpty);
    });

    test('a line sorts its mods into stays, turns on and turns off', () {
      final library = [mod('a', on: true), mod('b'), mod('c', on: true)];

      final line = loadoutRows(loadout(['a', 'b']), library).inLoadout.single.lines.single;

      expect(ids(line.stays), ['a']);
      expect(ids(line.turnsOn), ['b']);
      expect(ids(line.turnsOff), ['c']);
    });

    test('a missing mod shows under its stored character, and a present one under the library\'s', () {
      // `moved` was saved under Ellen and refiled under Miyabi since; `gone` is not in the library.
      final library = [mod('moved', characterId: 'miyabi')];
      final summer = loadout(['moved', 'gone'], characters: {'gone': 'burnice'});

      final rows = loadoutRows(summer, library);

      expect([for (final r in rows.inLoadout) r.groupId]..sort(), ['burnice', 'miyabi']);
      final burnice = rows.inLoadout.firstWhere((r) => r.groupId == 'burnice');
      expect(burnice.lines.single.missing.single.uid, 'gone');
      final miyabi = rows.inLoadout.firstWhere((r) => r.groupId == 'miyabi');
      expect(ids(miyabi.lines.single.turnsOn), ['moved']);
    });

    test('rows follow the character list order', () {
      final library = [
        mod('hud', characterId: 'cat_ui', on: true),
        mod('p', characterId: 'burnice'),
        mod('a'),
        mod('x', characterId: 'unknown', on: true),
      ];

      final rows = loadoutRows(loadout(['hud', 'p', 'a', 'x']), library);

      final order = libraryGroupIds;
      final groups = [for (final r in rows.inLoadout) r.groupId];
      expect(groups, [for (final g in order) if (groups.contains(g)) g]);
      expect(groups.toSet(), {'cat_ui', 'burnice', 'ellen', 'unknown'});
    });

    test('counts add up across both lists', () {
      final library = [mod('a'), mod('b', on: true), mod('p', characterId: 'burnice', on: true)];

      expect(applyCounts(loadout(['a']), library), (on: 1, off: 2, characters: 2));
    });

    test('counts leave out characters with nothing to change and missing mods', () {
      final library = [mod('a', on: true), mod('m', characterId: 'miyabi')];

      expect(applyCounts(loadout(['a', 'm', 'gone']), library), (on: 1, off: 0, characters: 1));
    });
  });

  group('save diff', () {
    test('save diff lists what enters and leaves per group', () {
      final library = [
        mod('a'),
        mod('b', on: true),
        mod('hud', characterId: 'cat_ui', on: true),
        mod('m', characterId: 'miyabi', on: true),
        mod('p', characterId: 'burnice', on: true),
      ];
      final summer = loadout(['a', 'hud', 'm'], characters: {'hud': 'cat_ui', 'm': 'miyabi'});
      final captured = captureWhatsOn(library, onAfterWrite: isActive);

      final diff = diffSave(summer, captured, library);

      final byGroup = {for (final c in diff.changed) c.groupId: c};
      expect(byGroup.keys.toSet(), {'ellen', 'burnice'});
      expect(ids(byGroup['ellen']!.savedIn), ['b']);
      expect([for (final e in byGroup['ellen']!.leftOut) e.entry.uid], ['a']);
      expect(ids(byGroup['burnice']!.savedIn), ['p']);
      expect(byGroup['burnice']!.leftOut, isEmpty);
      expect(diff.unchanged, 2);
      final groups = [for (final c in diff.changed) c.groupId];
      expect(groups, [for (final g in libraryGroupIds) if (groups.contains(g)) g]);
    });

    test('a group the save empties lists what leaves it', () {
      // `lost` is not in the library, so it leaves under the character it was saved under.
      final library = [mod('a')];
      final summer = loadout(['a', 'lost'], characters: {'lost': 'burnice'});

      final diff = diffSave(summer, const [], library);

      final byGroup = {for (final c in diff.changed) c.groupId: c};
      expect([for (final e in byGroup['ellen']!.leftOut) e.entry.uid], ['a']);
      expect([for (final e in byGroup['burnice']!.leftOut) e.entry.uid], ['lost']);
      expect(diff.unchanged, 0);
    });

    test('swapping in a copy of a saved folder reads as a change', () {
      // Summer saved `Swim`; now its file-manager copy, which shares the uid, is on instead.
      final library = [
        ModInfo(id: 'Swim', name: 'Swim', characterId: 'ellen', isActive: false, uid: 'u1'),
        ModInfo(id: 'Swim (copy)', name: 'Swim (copy)', characterId: 'ellen', isActive: true, uid: 'u1'),
      ];
      final summer = Loadout(
        id: 'summer',
        name: 'Summer',
        entries: const [LoadoutEntry(uid: 'u1', name: 'Swim', characterId: 'ellen')],
        savedAt: DateTime.utc(2026, 7, 1),
      );

      final diff = diffSave(summer, captureWhatsOn(library, onAfterWrite: isActive), library);

      final ellen = diff.changed.single;
      expect(ellen.groupId, 'ellen');
      expect(ids(ellen.savedIn), ['Swim (copy)']);
      expect(ellen.leftOut.single.entry.name, 'Swim');
      expect(ellen.leftOut.single.mod?.id, 'Swim', reason: 'the folder named as saved stands for the entry');
      expect(diff.unchanged, 0);
    });

    test('a left-out entry carries the library mod that stands for it, or none when it is gone', () {
      // `a` was renamed and refiled under Jane since Summer was saved; `lost` is not in the library.
      final library = [
        ModInfo(id: 'a', name: 'Lab Coat', characterId: 'jane', characterMember: null, isActive: false, uid: 'a'),
      ];
      final summer = loadout(['a', 'lost'], characters: {'lost': 'burnice'});

      final diff = diffSave(summer, const [], library);

      final byGroup = {for (final c in diff.changed) c.groupId: c};
      final jane = byGroup['jane']!.leftOut.single;
      expect((jane.entry.name, jane.mod?.name), ('a', 'Lab Coat'));
      final lost = byGroup['burnice']!.leftOut.single;
      expect(lost.entry.uid, 'lost');
      expect(lost.mod, isNull);
    });

    test('a folder renamed outside the app reads as unchanged', () {
      final library = [ModInfo(id: 'New', name: 'New', characterId: 'ellen', isActive: true, uid: 'u1')];
      final summer = Loadout(
        id: 'summer',
        name: 'Summer',
        entries: const [LoadoutEntry(uid: 'u1', name: 'Old', characterId: 'ellen')],
        savedAt: DateTime.utc(2026, 7, 1),
      );

      final diff = diffSave(summer, captureWhatsOn(library, onAfterWrite: isActive), library);

      expect(diff.changed, isEmpty);
      expect(diff.unchanged, 1);
    });

    test('saving a new loadout lists every captured group as saved in', () {
      final library = [mod('a', on: true), mod('hud', characterId: 'cat_ui', on: true)];
      final captured = captureWhatsOn(library, onAfterWrite: isActive);

      final diff = diffSave(null, captured, library);

      final byGroup = {for (final c in diff.changed) c.groupId: c};
      expect(ids(byGroup['ellen']!.savedIn), ['a']);
      expect(ids(byGroup['cat_ui']!.savedIn), ['hud']);
      expect(diff.changed.every((c) => c.leftOut.isEmpty), isTrue);
      expect(diff.unchanged, 0);
    });
  });

  group('add to loadout', () {
    AddToLoadoutPlan add(Loadout target, List<ModInfo> ticked, List<ModInfo> library, Map<String, bool> oneAtATime) =>
        planAddToLoadout(target, ticked, library, oneAtATime, agentsDefault: true);

    test('adding under One at a time swaps the clashing set mod out', () {
      final beach = mod('beach'), swim = mod('swim');

      final plan = add(loadout(['beach']), [swim], [beach, swim], const {'ellen': true});

      expect(ids(plan.added), ['swim']);
      expect(plan.removed.single.uid, 'beach');
      expect(plan.leftOutClash, isEmpty);
      expect(plan.leftOutMembers, isEmpty);
    });

    test('the set stands in for what is on, not the library', () {
      // `beach` is on in the game but not in the set, and `old` is in the set but off: only `old` is swapped out.
      final beach = mod('beach', on: true), old = mod('old'), swim = mod('swim');

      final plan = add(loadout(['old']), [swim], [beach, old, swim], const {'ellen': true});

      expect(ids(plan.added), ['swim']);
      expect([for (final e in plan.removed) e.uid], ['old']);
    });

    test('two ticked copies of one folder are added once, the copy first in the library', () {
      // Copied in a file manager, so both folders hold one uid; without One at a time they don't clash.
      final copy = ModInfo(id: 'swim (copy)', name: 'swim (copy)', characterId: 'ellen', isActive: false, uid: 'swim');
      final swim = mod('swim');

      final plan = add(loadout(const []), [copy, swim], [swim, copy], const {'ellen': false});

      expect(ids(plan.added), ['swim']);
    });

    test('a copy left out does not keep a later copy out, and only what is added swaps mods out', () {
      // `swim` clashes with `suit`, so both stay out; its copy, refiled under Burnice, goes in and swaps `coat` out.
      final swim = mod('swim'), suit = mod('suit'), coat = mod('coat', characterId: 'burnice');
      final copy = ModInfo(id: 'swim (copy)', name: 'swim (copy)', characterId: 'burnice', isActive: false, uid: 'swim');

      final plan = add(
        loadout(['coat'], characters: {'coat': 'burnice'}),
        [swim, suit, copy],
        [swim, suit, copy, coat],
        const {'ellen': true, 'burnice': true},
      );

      expect(ids(plan.added), ['swim (copy)']);
      expect([for (final e in plan.removed) e.uid], ['coat']);
      expect(ids(plan.leftOutClash['ellen']!), ['swim', 'suit']);
    });

    test('a swap-out lands in removed only for a mod that is added', () {
      // Both copies go through, so only the first in library order is added, and only its clash with `beach` swaps.
      final beach = mod('beach'), coat = mod('coat', characterId: 'burnice');
      final copy = ModInfo(id: 'swim (copy)', name: 'swim (copy)', characterId: 'burnice', isActive: false, uid: 'swim');
      final swim = mod('swim');

      final plan = add(
        loadout(['beach', 'coat'], characters: {'coat': 'burnice'}),
        [copy, swim],
        [beach, swim, copy, coat],
        const {'ellen': true, 'burnice': true},
      );

      expect(ids(plan.added), ['swim']);
      expect([for (final e in plan.removed) e.uid], ['beach']);
    });

    test('two ticked mods that clash are both left out', () {
      final swim = mod('swim'), suit = mod('suit');

      final plan = add(loadout(const []), [swim, suit], [swim, suit], const {'ellen': true});

      expect(plan.added, isEmpty);
      expect(plan.leftOutClash.keys, ['ellen']);
      expect(ids(plan.leftOutClash['ellen']!), ['swim', 'suit']);
      expect(plan.removed, isEmpty);
    });

    test('a whole-agent mod over a member mod is left out', () {
      final maid = mod('maid', characterId: 'sunbringer', member: 'eldreda');
      final trio = mod('trio', characterId: 'sunbringer');
      final summer = loadout(['maid'], characters: {'maid': 'sunbringer'}, members: {'maid': 'eldreda'});

      final plan = add(summer, [trio], [maid, trio], const {'sunbringer': true});

      expect(ids(plan.leftOutMembers), ['trio']);
      expect(plan.added, isEmpty);
      expect(plan.removed, isEmpty);
    });

    test('adding with One at a time off just adds', () {
      final beach = mod('beach'), swim = mod('swim');

      final plan = add(loadout(['beach']), [swim], [beach, swim], const {'ellen': false});

      expect(ids(plan.added), ['swim']);
      expect(plan.removed, isEmpty);
    });

    test('a ticked mod already in the set is in no list', () {
      final beach = mod('beach');

      final plan = add(loadout(['beach']), [beach], [beach], const {'ellen': true});

      expect(plan.added, isEmpty);
      expect(plan.removed, isEmpty);
      expect(plan.leftOutClash, isEmpty);
      expect(plan.leftOutMembers, isEmpty);
      expect(plan.noUid, isEmpty);
    });

    test('a ticked mod without a uid is named in noUid only', () {
      final loose = mod('loose', noUid: true);

      final plan = add(loadout(const []), [loose], [loose], const {'ellen': true});

      expect(ids(plan.noUid), ['loose']);
      expect(plan.added, isEmpty);
      expect(plan.leftOutClash, isEmpty);
      expect(plan.leftOutMembers, isEmpty);
    });

    test('a ticked mod that clashes with a ticked mod already in the set is left out, and the set is unchanged', () {
      final beach = mod('beach'), swim = mod('swim');

      final plan = add(loadout(['beach']), [beach, swim], [beach, swim], const {'ellen': true});

      expect(plan.added, isEmpty);
      expect(plan.removed, isEmpty);
      expect(plan.leftOutClash.keys, ['ellen']);
      expect(ids(plan.leftOutClash['ellen']!), ['swim']);
    });

    test('the added mods are the ticked ones as the library has them', () {
      // `swim` is on in the game; the plan hands back that mod, not a copy read as off.
      final swim = mod('swim', on: true);

      final plan = add(loadout(const []), [swim], [swim], const {'ellen': true});

      expect(identical(plan.added.single, swim), isTrue);
    });
  });
}
