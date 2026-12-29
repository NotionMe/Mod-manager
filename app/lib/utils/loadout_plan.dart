import '../models/character_info.dart';
import '../models/loadout.dart';
import 'bulk_enable_plan.dart';
import 'categories.dart';
import 'member_clash.dart' show modsByIds;
import 'state_providers.dart' show modsToSwitchOff;
import 'zzz_characters.dart';

// What a loadout captures, what Apply changes, what the Loadouts page shows, and what Add to loadout does to a set.
// Every function here is pure; `docs/loadouts.md` owns the rules.
// `library` is always the library without its addons (`ordinaryModsProvider`).

/// What a save takes from [library], and the mods that are on that it can't take.
/// [onAfterWrite] answers whether a mod is on: a mod being written reads as it will be when its write ends.
/// A mod without a `uid` can't be stored.
/// Neither can a second copy that is on, since a uid an earlier mod that is on already took can stand for one folder only.
({List<LoadoutEntry> captured, List<ModInfo> leftOut}) _capture(
  List<ModInfo> library,
  bool Function(ModInfo mod) onAfterWrite,
) {
  final taken = <String>{};
  final captured = <LoadoutEntry>[], leftOut = <ModInfo>[];
  for (final mod in library) {
    if (!onAfterWrite(mod)) continue;
    if (mod.uid == null || !taken.add(mod.uid!)) {
      leftOut.add(mod);
    } else {
      captured.add(entryOf(mod));
    }
  }
  return (captured: captured, leftOut: leftOut);
}

/// The entry that stores [mod], which must have a `uid`.
LoadoutEntry entryOf(ModInfo mod) =>
    LoadoutEntry(uid: mod.uid!, name: mod.name, characterId: mod.characterId, characterMember: mod.characterMember);

/// One entry per mod that is on, in every group, Unassigned included, in library order.
/// [onAfterWrite] answers whether a mod is on: a mod being written reads as it will be when its write ends.
/// A mod without a `uid`, or a second copy of one that is on, is left out ([notCapturable] names it).
List<LoadoutEntry> captureWhatsOn(List<ModInfo> library, {required bool Function(ModInfo mod) onAfterWrite}) =>
    _capture(library, onAfterWrite).captured;

/// The mods that are on, by [captureWhatsOn]'s rule, that a save leaves out: what the save window names.
/// They are the mods without a `uid`, and every mod whose uid an earlier mod that is on already took.
List<ModInfo> notCapturable(List<ModInfo> library, {required bool Function(ModInfo mod) onAfterWrite}) =>
    _capture(library, onAfterWrite).leftOut;

/// [loadout] without the entries of [addonUids], the mods that are addons.
/// A mod can be saved in a loadout first and be made an addon later; loadouts and addons never touch each other.
Loadout withoutAddons(Loadout loadout, Set<String> addonUids) {
  if (!loadout.entries.any((entry) => addonUids.contains(entry.uid))) return loadout;
  return loadout.copyWith(
    entries: List.unmodifiable([for (final entry in loadout.entries) if (!addonUids.contains(entry.uid)) entry]),
  );
}

/// The library mod that stands for each of [entries] the library has, by uid.
/// Several folders share a uid when one was copied in a file manager.
/// Then the one whose folder is named as the entry was saved stands for it, otherwise the first in library order.
/// The other copies count as outside the set.
Map<String, ModInfo> standInsOf(List<LoadoutEntry> entries, List<ModInfo> library) {
  final copiesByUid = <String, List<ModInfo>>{};
  for (final mod in library) {
    if (mod.uid != null) (copiesByUid[mod.uid!] ??= []).add(mod);
  }
  final standIns = <String, ModInfo>{};
  for (final entry in entries) {
    final copies = copiesByUid[entry.uid];
    if (copies == null || standIns.containsKey(entry.uid)) continue;
    standIns[entry.uid] = copies.firstWhere((mod) => mod.id == entry.name, orElse: () => copies.first);
  }
  return standIns;
}

/// The folder ids of [loadout]'s mods in [library], and the entries no mod of [library] has.
({Set<String> ids, List<LoadoutEntry> missing}) _setIn(Loadout loadout, List<ModInfo> library) {
  final standIns = standInsOf(loadout.entries, library);
  return (
    ids: {for (final mod in standIns.values) mod.id},
    missing: [for (final entry in loadout.entries) if (!standIns.containsKey(entry.uid)) entry],
  );
}

/// [items] by the library group of the character id [characterIdOf] reads, each group in the order of [items].
Map<String, List<T>> _byGroup<T>(Iterable<T> items, String Function(T item) characterIdOf) {
  final groups = <String, List<T>>{};
  for (final item in items) {
    (groups[libraryGroupOf(characterIdOf(item))] ??= []).add(item);
  }
  return groups;
}

/// [entries] by library group: the group of the library mod that stands for an entry, otherwise the character it was saved under.
Map<String, List<LoadoutEntry>> entriesByGroup(List<LoadoutEntry> entries, List<ModInfo> library) {
  final standIns = standInsOf(entries, library);
  return _byGroup(entries, (LoadoutEntry e) => standIns[e.uid]?.characterId ?? e.characterId);
}

/// What applying a loadout changes. A mod of the set that is already on is in no list.
class LoadoutApplyPlan {
  const LoadoutApplyPlan({
    required this.turnOff,
    required this.turnOn,
    required this.missing,
    required this.writingOn,
    required this.writingOff,
  });

  /// The mods outside the set that are on and not being written.
  final List<ModInfo> turnOff;

  /// The mods of the set that are off and not being written.
  final List<ModInfo> turnOn;

  /// The entries no mod of the library has, which Apply skips and names.
  final List<LoadoutEntry> missing;

  /// The mods of the set that are being written and will be off when their write ends, which Apply skips and names.
  final List<ModInfo> writingOn;

  /// The mods outside the set that are being written, which Apply hands to their write to leave off.
  final List<ModInfo> writingOff;
}

/// Plans making [loadout]'s set the whole setup of [library].
/// [writing] holds the folder ids (`ModInfo.id`) being written.
/// [onAfterWrite] answers whether a mod being written will be on when its write ends.
/// One at a time plays no part: Apply puts back what was saved (`docs/loadouts.md` §5.2).
///
/// A write turns its mod off while it runs and back on as it ends, so a mod being written may read off.
/// So a mod outside the set that is being written goes to `writingOff` whatever it reads, as `modsToSwitchOff` counts it.
/// A mod of the set that is being written goes to `writingOn` only when its write leaves it off.
LoadoutApplyPlan planApply(
  Loadout loadout,
  List<ModInfo> library, {
  required Set<String> writing,
  required bool Function(ModInfo mod) onAfterWrite,
}) {
  final set = _setIn(loadout, library);
  final turnOff = <ModInfo>[], turnOn = <ModInfo>[], writingOn = <ModInfo>[], writingOff = <ModInfo>[];
  for (final mod in library) {
    final beingWritten = writing.contains(mod.id);
    if (set.ids.contains(mod.id)) {
      if (beingWritten) {
        if (!onAfterWrite(mod)) writingOn.add(mod);
      } else if (!mod.isActive) {
        turnOn.add(mod);
      }
    } else if (beingWritten) {
      writingOff.add(mod);
    } else if (mod.isActive) {
      turnOff.add(mod);
    }
  }
  return LoadoutApplyPlan(
    turnOff: turnOff,
    turnOn: turnOn,
    missing: set.missing,
    writingOn: writingOn,
    writingOff: writingOff,
  );
}

/// Whether the mods that are on are exactly [loadout]'s mods that [library] has: a missing mod doesn't count.
bool isApplied(Loadout loadout, List<ModInfo> library) {
  final ids = _setIn(loadout, library).ids;
  return library.every((mod) => mod.isActive == ids.contains(mod.id));
}

/// One character's or category's row on a loadout's page.
class LoadoutGroupRow {
  const LoadoutGroupRow({required this.groupId, required this.lines});

  final String groupId;
  final List<LoadoutMemberLine> lines;

  /// Whether Apply turns a mod of this row on or off; a missing mod is no change.
  bool get changes => lines.any((line) => line.turnsOn.isNotEmpty || line.turnsOff.isNotEmpty);
}

/// The mods of one line of a row: the whole agent, one member, or a group without members.
class LoadoutMemberLine {
  const LoadoutMemberLine({
    required this.member,
    required this.stays,
    required this.turnsOn,
    required this.turnsOff,
    required this.missing,
  });

  /// The member's id, or null for the whole agent and for every group without members.
  final String? member;

  /// The mods of the set that are on.
  final List<ModInfo> stays;

  /// The mods of the set that are off.
  final List<ModInfo> turnsOn;

  /// The mods outside the set that are on.
  final List<ModInfo> turnsOff;

  /// The entries of the set no mod of the library has, by the character and member they were saved under.
  final List<LoadoutEntry> missing;
}

/// [loadout]'s page: a row per group holding a mod of the set, and a row per group outside it whose mods go off.
///
/// Both lists are in `libraryGroupIds` order.
/// A group's and a member's mods come from the library, so a mod refiled since saving shows under its new character.
/// A missing entry shows under the character it was saved under.
/// In `inLoadout`, an agent with members has a line for the whole agent and one per member, in roster order.
/// Every other row has one line, its `member` null.
/// A row of `outside` holds every mod on in `turnsOff`.
({List<LoadoutGroupRow> inLoadout, List<LoadoutGroupRow> outside}) loadoutRows(Loadout loadout, List<ModInfo> library) {
  final set = _setIn(loadout, library);
  final modsByGroup = _byGroup(library, (ModInfo mod) => mod.characterId);
  final missingByGroup = _byGroup(set.missing, (LoadoutEntry entry) => entry.characterId);
  final inLoadout = <LoadoutGroupRow>[], outside = <LoadoutGroupRow>[];
  for (final group in libraryGroupIds) {
    final mods = modsByGroup[group] ?? const <ModInfo>[];
    final gone = missingByGroup[group] ?? const <LoadoutEntry>[];
    if (gone.isNotEmpty || mods.any((mod) => set.ids.contains(mod.id))) {
      final members = membersOf(group);
      if (members.isEmpty) {
        inLoadout.add(LoadoutGroupRow(groupId: group, lines: [_line(null, mods, gone, set.ids)]));
        continue;
      }
      inLoadout.add(
        LoadoutGroupRow(
          groupId: group,
          lines: [
            for (final member in [null, for (final m in members) m.id])
              _line(
                member,
                [for (final mod in mods) if (storedMember(mod.characterId, mod.characterMember) == member) mod],
                [for (final entry in gone) if (storedMember(entry.characterId, entry.characterMember) == member) entry],
                set.ids,
              ),
          ],
        ),
      );
    } else if (mods.any((mod) => mod.isActive)) {
      outside.add(LoadoutGroupRow(groupId: group, lines: [_line(null, mods, const [], set.ids)]));
    }
  }
  return (inLoadout: inLoadout, outside: outside);
}

LoadoutMemberLine _line(String? member, List<ModInfo> mods, List<LoadoutEntry> missing, Set<String> setIds) =>
    LoadoutMemberLine(
      member: member,
      stays: [for (final mod in mods) if (mod.isActive && setIds.contains(mod.id)) mod],
      turnsOn: [for (final mod in mods) if (!mod.isActive && setIds.contains(mod.id)) mod],
      turnsOff: [for (final mod in mods) if (mod.isActive && !setIds.contains(mod.id)) mod],
      missing: missing,
    );

/// The header of [loadout]'s page, over both lists of [loadoutRows].
/// It counts the mods Apply turns on and off, and the groups with at least one of them; missing mods count in none.
({int on, int off, int characters}) applyCounts(Loadout loadout, List<ModInfo> library) {
  final rows = loadoutRows(loadout, library);
  var on = 0, off = 0, characters = 0;
  for (final row in [...rows.inLoadout, ...rows.outside]) {
    final rowOn = row.lines.fold(0, (sum, line) => sum + line.turnsOn.length);
    final rowOff = row.lines.fold(0, (sum, line) => sum + line.turnsOff.length);
    on += rowOn;
    off += rowOff;
    if (rowOn + rowOff > 0) characters++;
  }
  return (on: on, off: off, characters: characters);
}

/// What a save changes in a loadout's set, per group.
class LoadoutSaveDiff {
  const LoadoutSaveDiff({required this.changed, required this.unchanged});

  /// Each group whose mods in the set change, in `libraryGroupIds` order, with the mods that enter it and the entries that leave it.
  /// Each entry that leaves comes with the library mod that stands for it, or null when no mod of the library has its uid.
  final List<({String groupId, List<ModInfo> savedIn, List<({LoadoutEntry entry, ModInfo? mod})> leftOut})> changed;

  /// The groups both in the set and in what is saved, with the same mods.
  final int unchanged;
}

/// What saving [captured] into [into] changes, with each mod's group read from [library].
/// An entry of [into] no mod of the library has counts under the character it was saved under.
/// Entries are compared by the folder that stands for them, so swapping in a copy of a saved folder is a change, and a folder renamed outside the app is not.
/// With [into] null, a new loadout, every captured group is listed with all its mods saved in.
LoadoutSaveDiff diffSave(Loadout? into, List<LoadoutEntry> captured, List<ModInfo> library) {
  final before = into?.entries ?? const <LoadoutEntry>[];
  final capturedMods = standInsOf(captured, library);
  final beforeMods = standInsOf(before, library);
  final beforeIds = {for (final mod in beforeMods.values) mod.id};
  final capturedIds = {for (final mod in capturedMods.values) mod.id};
  final capturedByGroup = entriesByGroup(captured, library);
  final beforeByGroup = entriesByGroup(before, library);
  final changed = <({String groupId, List<ModInfo> savedIn, List<({LoadoutEntry entry, ModInfo? mod})> leftOut})>[];
  var unchanged = 0;
  for (final group in libraryGroupIds) {
    final groupCaptured = capturedByGroup[group] ?? const <LoadoutEntry>[];
    final groupBefore = beforeByGroup[group] ?? const <LoadoutEntry>[];
    final savedIn = [
      for (final entry in groupCaptured)
        if (capturedMods[entry.uid] case final mod? when !beforeIds.contains(mod.id)) mod,
    ];
    final leftOut = [
      for (final entry in groupBefore)
        if (beforeMods[entry.uid] case final mod when !capturedIds.contains(mod?.id)) (entry: entry, mod: mod),
    ];
    if (savedIn.isNotEmpty || leftOut.isNotEmpty) {
      changed.add((groupId: group, savedIn: savedIn, leftOut: leftOut));
    } else if (groupBefore.isNotEmpty && groupCaptured.isNotEmpty) {
      unchanged++;
    }
  }
  return LoadoutSaveDiff(changed: changed, unchanged: unchanged);
}

/// What Add to loadout does to a loadout's set.
class AddToLoadoutPlan {
  const AddToLoadoutPlan({
    required this.added,
    required this.removed,
    required this.leftOutClash,
    required this.leftOutMembers,
    required this.noUid,
  });

  /// The ticked mods that enter the set.
  final List<ModInfo> added;

  /// The entries that leave the set because a mod in [added] clashes with them under One at a time.
  final List<LoadoutEntry> removed;

  /// The ticked mods left out because they clash with another ticked mod under One at a time, by group id.
  /// The other ticked mod may be one already in the set, which stays.
  final Map<String, List<ModInfo>> leftOutClash;

  /// The ticked mods left out because adding them would take out a mod that covers other members.
  final List<ModInfo> leftOutMembers;

  /// The ticked mods without a `uid`, which a loadout can't hold.
  final List<ModInfo> noUid;
}

/// Plans adding [ticked] to [loadout] by bulk Enable's rules, with the set standing in for what is on (`docs/loadouts.md` §6).
/// Each mod of [library] reads on exactly when it stands for one of the set's entries.
/// A ticked mod already in the set is in no list, and it still counts as ticked when two ticked mods clash.
AddToLoadoutPlan planAddToLoadout(
  Loadout loadout,
  List<ModInfo> ticked,
  List<ModInfo> library,
  Map<String, bool> oneAtATime, {
  required bool agentsDefault,
}) {
  final uids = loadout.uids;
  final setIds = _setIn(loadout, library).ids;
  final asSet = [for (final mod in library) mod.copyWith(isActive: setIds.contains(mod.id))];
  final candidates = [
    for (final mod in ticked)
      if (mod.uid != null) mod.copyWith(isActive: false),
  ];
  final plan = planBulkEnable(candidates, asSet, oneAtATime, agentsDefault: agentsDefault);
  final original = {for (final mod in ticked) mod.id: mod};
  List<ModInfo> newOnes(List<ModInfo> mods) => [
    for (final mod in mods)
      if (!uids.contains(mod.uid)) original[mod.id]!,
  ];
  // A set holds a uid once, so of the copies of one folder that the plan turns on, only the first in library order goes in.
  final enabled = newOnes(plan.enable);
  final enabledIds = {for (final mod in enabled) mod.id};
  final copyFor = <String, String>{};
  for (final mod in [...library, ...enabled]) {
    if (mod.uid != null && enabledIds.contains(mod.id)) copyFor.putIfAbsent(mod.uid!, () => mod.id);
  }
  final added = [for (final mod in enabled) if (copyFor[mod.uid] == mod.id) mod];
  final addedIds = {for (final mod in added) mod.id};

  // Only a mod that goes in swaps the set's mods out.
  final switchedOff = <String>{
    for (final mod in plan.enable)
      if (addedIds.contains(mod.id)) ...modsToSwitchOff(asSet, mod, oneAtATime, agentsDefault: agentsDefault),
  };
  final removedUids = {for (final mod in modsByIds(asSet, switchedOff)) mod.uid};
  return AddToLoadoutPlan(
    added: added,
    removed: [for (final entry in loadout.entries) if (removedUids.contains(entry.uid)) entry],
    leftOutClash: {
      for (final MapEntry(:key, :value) in plan.leftOff.entries)
        if (newOnes(value) case final left when left.isNotEmpty) key: left,
    },
    leftOutMembers: newOnes(plan.asksFirst),
    noUid: [for (final mod in ticked) if (mod.uid == null) mod],
  );
}
