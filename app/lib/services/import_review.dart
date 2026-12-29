/// The decisions of the import review: what each mod about to be created is called and filed under, which of them
/// meet a mod the library already has, and whether the import may go ahead.
///
/// Pure, so every rule can be pinned with no dialog and no library on disk (`docs/importing-mods.md` §2 to §4).
library;

import '../models/character_info.dart';
import '../models/mod_origin.dart';
import '../utils/member_tabs.dart';
import '../utils/numbered_name.dart';
import '../utils/zzz_characters.dart';
import 'windows_names.dart';

/// What a mod of an agent with members changes: one member, or with a null [member] the whole agent. A null
/// `MemberAnswer?` is no answer yet.
typedef MemberAnswer = ({String? member});

/// What the user does with a row whose name is a mod the library already has.
enum OnClash {
  /// Write the dropped files into the existing mod (`docs/importing-mods.md` §5).
  update,

  /// Install the dropped mod beside it, under the first free `Name (2)`.
  keepBoth,
}

/// Why a name cannot be used.
enum NameProblem {
  empty,

  /// The rename rules ([isInvalidModName]).
  invalid,

  /// Another row ends up in the same folder.
  twin,
}

/// A mod the library already has, as far as the review needs to know it.
class ExistingMod {
  const ExistingMod({
    required this.id,
    required this.characterId,
    this.characterMember,
    this.installedAt,
    this.busy = false,
    this.flattensPatch = false,
    this.isPatch = false,
    this.isAddon = false,
  });

  /// Builds one from the library's mod. [busy] is whether its folder is being written right now,
  /// [isPatch] whether that folder reads as a patch (`scanPlannedMods`), and [isAddon] whether the mod is an addon.
  factory ExistingMod.of(ModInfo mod, {required bool busy, bool isPatch = false, bool isAddon = false}) => ExistingMod(
    id: mod.id,
    characterId: mod.characterId,
    characterMember: mod.characterMember,
    installedAt: mod.origin?.installedAt,
    busy: busy,
    flattensPatch: _flattensPatch(mod.origin),
    isPatch: isPatch,
    isAddon: isAddon,
  );

  /// The mod's folder name.
  final String id;
  final String characterId;

  /// The member it is stored under, null for the whole agent.
  final String? characterMember;

  /// Null for a mod no record says when it came.
  final DateTime? installedAt;

  /// Its folder is being written, so it cannot be updated now.
  final bool busy;

  /// A patch is recorded on it and nothing records which files are the patch's, so an update cannot put it back.
  final bool flattensPatch;

  /// Its folder holds a patch and nothing under it, so a dropped patch of its name is a new version of it.
  final bool isPatch;

  /// It is an addon, which only the Addons page installs and updates.
  final bool isAddon;

  static bool _flattensPatch(ModOrigin? origin) =>
      origin != null && origin.patches.isNotEmpty && (origin.ingest?.patchFiles ?? const <String>[]).isEmpty;
}

/// One mod the import will create, as the user sees it and edits it.
class ImportItem {
  const ImportItem({
    required this.id,
    required this.sources,
    required this.label,
    required this.kind,
    required this.name,
    this.bytes,
    this.guessedCharacter,
    this.guessedMember,
    this.memberTerm,
    this.pickedCharacter,
    this.pickedMember,
    this.choice = OnClash.update,
    this.isPatch = false,
  });

  /// A key that stays the same while the row is edited.
  final String id;

  /// The folders that make the mod: one, or several that are combined into it.
  final List<String> sources;

  /// The archive's file name, or the folder's name.
  final String label;
  final ImportSourceKind kind;
  final int? bytes;

  /// What the mod is called, as typed.
  final String name;

  /// What the app brings to the row: the character the user dropped on, else the guess from the names. Null is no
  /// answer, and the row asks.
  final String? guessedCharacter;

  /// What the app brings for what [guessedCharacter] changes, when it lists members ([guessImport]).
  final MemberAnswer? guessedMember;

  /// The word in the name that gave [guessedMember] ("Dracie"), null when the name is not why.
  final String? memberTerm;

  /// What the user chose in the row, which beats everything else.
  final String? pickedCharacter;

  /// What the user chose in the row's Changes, which beats everything else.
  final MemberAnswer? pickedMember;

  /// Used only while [name] is a mod the library has.
  final OnClash choice;

  /// Its files read as a patch (`scanPlannedMods`), so it can't stand in for a whole mod.
  final bool isPatch;

  /// [clearPick] forgets the user's character and member choice, which a change of [choice] does: the character an
  /// update keeps is the existing mod's, and the user has not yet said otherwise. A new [pickedCharacter] forgets the
  /// member picked for the one before.
  ImportItem copyWith({
    String? name,
    String? pickedCharacter,
    MemberAnswer? pickedMember,
    OnClash? choice,
    bool clearPick = false,
  }) => ImportItem(
    id: id,
    sources: sources,
    label: label,
    kind: kind,
    name: name ?? this.name,
    bytes: bytes,
    guessedCharacter: guessedCharacter,
    guessedMember: guessedMember,
    memberTerm: memberTerm,
    pickedCharacter: clearPick ? null : pickedCharacter ?? this.pickedCharacter,
    pickedMember: clearPick ? null : pickedMember ?? (pickedCharacter != null ? null : this.pickedMember),
    choice: choice ?? this.choice,
    isPatch: isPatch,
  );
}

/// What the app brings to a row: the character, what it changes and the word that says so.
typedef ImportGuess = ({String? character, MemberAnswer? member, String? memberTerm});

/// The guess for a mod from [detected], its name's detection, and from where it was dropped: [droppedOn] the
/// character the user dropped it on, [tab] the tile of [page]'s agent it was let go over or the tab open on it.
///
/// A mod filed under [page], because it was dropped on it or its name finds it, starts on [tab]: the whole agent's for
/// the whole agent and a member's for that member, whatever the name says. On Everything, or with no tab, the name's
/// member when it names one, else no answer.
ImportGuess guessImport(CharacterDetection? detected, {String? droppedOn, String? page, MemberTab? tab}) {
  final character = droppedOn ?? detected?.characterId;
  if (character != null && character == page && tab != null && tab.kind != MemberTabKind.everything) {
    return (character: character, member: (member: tab.member), memberTerm: null);
  }
  final named = detected != null && detected.characterId == character ? detected.member : null;
  return named == null
      ? (character: character, member: null, memberTerm: null)
      : (character: character, member: (member: named), memberTerm: detected!.memberTerm);
}

enum ImportSourceKind { archive, folder, combined }

/// What the review concludes about one row.
class ImportRow {
  const ImportRow({
    required this.item,
    required this.finalName,
    required this.character,
    required this.choice,
    this.member,
    this.memberGuessed = false,
    this.existing,
    this.problem,
  });

  final ImportItem item;

  /// The folder the mod will be in: the typed name, the existing mod's own spelling when it is updated, or the first
  /// free `Name (2)` when both are kept.
  final String finalName;

  /// Where it will be filed, or null while the row still needs an answer.
  final String? character;

  /// What it changes of [character]: the whole agent for one without members, or null while the row still needs an
  /// answer.
  final MemberAnswer? member;

  /// [member] is the app's guess ([ImportItem.guessedMember]), not the user's pick or the updated mod's own.
  final bool memberGuessed;

  /// The answer in force: [OnClash.keepBoth] where the existing mod cannot be updated, or would be replaced by a patch.
  /// It means nothing on a row that is [leftOut].
  final OnClash choice;

  /// The mod the name matches, in the library.
  final ExistingMod? existing;
  final NameProblem? problem;

  bool get clashes => existing != null;
  bool get updates => clashes && choice == OnClash.update;

  /// Its name is an addon's, so nothing is made of it: it could only replace the addon or become a second copy of it.
  bool get leftOut => existing?.isAddon ?? false;
  bool get needsCharacter => character == null;

  /// [character] lists members and the row doesn't say which of them it changes.
  bool get needsMember => membersOf(character).isNotEmpty && member == null;

  /// It is a patch with the name of a whole mod: writing it as an update would leave that mod with the patch's files
  /// alone, so neither answer is offered and the patch question asks where it goes.
  bool get patchOfNamesake => _patchOfNamesake(item, existing);

  /// Update it is not offered because the existing mod's folder is being written.
  bool get updateBlocked => existing?.busy ?? false;
}

bool _patchOfNamesake(ImportItem item, ExistingMod? existing) =>
    item.isPatch && existing != null && !existing.isPatch && !existing.isAddon;

/// Why the primary button is off, in the order the rows are checked.
enum BlockedKind { character, member, name }

class Blocked {
  const Blocked(this.kind, this.name, this.more);

  final BlockedKind kind;

  /// The first row that stops the import.
  final String name;

  /// How many more rows stop it for the same reason.
  final int more;
}

/// The whole review, evaluated.
class ImportReview {
  const ImportReview(this.rows, this.blocked);

  final List<ImportRow> rows;
  final Blocked? blocked;

  /// The rows a mod is made of or updated from: all but those [ImportRow.leftOut].
  List<ImportRow> get importing => [for (final row in rows) if (!row.leftOut) row];

  bool get canImport => blocked == null && importing.isNotEmpty;
}

/// A character a mod's folder name can't have.
final RegExp forbiddenModNameCharacter = RegExp(r'[\\/<>:"|?*]');

/// Whether [name] breaks the rename rules: no `\ / < > : " | ? *`, no leading `.` or `__`, and a name Windows takes.
bool isInvalidModName(String name) =>
    forbiddenModNameCharacter.hasMatch(name) || isHiddenModName(name) || isRefusedByWindows(name);

/// Whether Windows refuses a folder [name] for its ending in a dot or being a device's, on every system: a library may
/// be shared with one.
bool isRefusedByWindows(String name) => name.endsWith('.') || isWindowsDeviceName(name);

/// Whether a folder named [name] in the library is left out of it: one starting with `.` or `__`.
bool isHiddenModName(String name) => name.startsWith('.') || name.startsWith('__');

/// Evaluates [items] against [library].
///
/// **A clash is library-wide and ignores letter case**: the library is flat, so a folder of that name exists whatever
/// character it is filed under. Where the filesystem tells `Foo` and `foo` apart and the library has both, the exact
/// spelling is the match, and a name spelled a third way matches neither. The final names are settled in two passes,
/// so a row that keeps both takes the first `Name (n)` that no folder and no other row has.
ImportReview evaluateImport(List<ImportItem> items, Iterable<ExistingMod> library) {
  final exact = {for (final mod in library) mod.id: mod};
  final folded = <String, List<ExistingMod>>{};
  for (final mod in exact.values) {
    folded.putIfAbsent(mod.id.toLowerCase(), () => []).add(mod);
  }
  final taken = folded.keys.toSet();
  ExistingMod? matching(String name) {
    final same = folded[name.toLowerCase()];
    if (same == null) return null;
    return exact[name] ?? (same.length == 1 ? same.single : null);
  }

  final names = <String>[for (final item in items) item.name.trim()];

  final existing = <ExistingMod?>[];
  final choices = <OnClash>[];
  for (var i = 0; i < items.length; i++) {
    final mod = names[i].isEmpty ? null : matching(names[i]);
    existing.add(mod);
    choices.add(
      mod == null || mod.busy || mod.isAddon || _patchOfNamesake(items[i], mod) ? OnClash.keepBoth : items[i].choice,
    );
  }

  // Pass one: everything that keeps its own name.
  final finals = List<String>.filled(items.length, '');
  final claimed = <String, int>{};
  for (var i = 0; i < items.length; i++) {
    final mod = existing[i];
    if (mod != null && choices[i] == OnClash.keepBoth) continue;
    finals[i] = mod?.id ?? names[i];
    if (finals[i].isNotEmpty) claimed.update(finals[i].toLowerCase(), (n) => n + 1, ifAbsent: () => 1);
  }
  // Pass two: the rows that keep both take a free name. One left out makes no folder, so it takes none.
  for (var i = 0; i < items.length; i++) {
    if (existing[i] == null || choices[i] != OnClash.keepBoth) continue;
    if (existing[i]!.isAddon) {
      finals[i] = existing[i]!.id;
      continue;
    }
    finals[i] = numberedNames(names[i])
        .firstWhere((name) => !taken.contains(name.toLowerCase()) && !claimed.containsKey(name.toLowerCase()));
    claimed[finals[i].toLowerCase()] = 1;
  }

  final rows = <ImportRow>[];
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    final mod = existing[i];
    NameProblem? problem;
    if (names[i].isEmpty) {
      problem = NameProblem.empty;
    } else if (mod?.isAddon ?? false) {
      problem = null;
    } else if (isInvalidModName(names[i]) && !(mod != null && choices[i] == OnClash.update)) {
      // An update goes into the folder that is there, whatever its name.
      problem = NameProblem.invalid;
    } else if ((claimed[finals[i].toLowerCase()] ?? 0) > 1) {
      problem = NameProblem.twin;
    }
    // A patch of a mod's name starts where that mod is filed, as an update of it does.
    final namesake = mod != null && (choices[i] == OnClash.update || _patchOfNamesake(item, mod)) ? mod : null;
    final character = item.pickedCharacter ?? namesake?.characterId ?? item.guessedCharacter;
    final (member, guessed) = _member(item, character, namesake);
    rows.add(
      ImportRow(
        item: item,
        finalName: finals[i],
        character: character,
        member: member,
        memberGuessed: guessed,
        choice: choices[i],
        existing: mod,
        problem: problem,
      ),
    );
  }

  return ImportReview(rows, _blocked([for (final row in rows) if (!row.leftOut) row]));
}

/// What a row filed under [character] changes: the user's pick, else the member of the mod it [updates] or is a patch of when that
/// stays under its agent, else the guess while [character] is the guessed one, else no answer. The flag is whether
/// the answer is the guess.
(MemberAnswer?, bool) _member(ImportItem item, String? character, ExistingMod? updates) {
  if (membersOf(character).isEmpty) return ((member: null), false);
  if (item.pickedMember case final picked?) return ((member: storedMember(character, picked.member)), false);
  if (updates != null && updates.characterId == character) {
    return ((member: storedMember(character, updates.characterMember)), false);
  }
  if (character != item.guessedCharacter || item.guessedMember == null) return (null, false);
  return (item.guessedMember, true);
}

Blocked? _blocked(List<ImportRow> rows) {
  String shown(ImportRow row) => row.item.name.trim().isEmpty ? row.item.label : row.item.name.trim();

  final needing = [for (final row in rows) if (row.needsCharacter) row];
  if (needing.isNotEmpty) return Blocked(BlockedKind.character, shown(needing.first), needing.length - 1);
  final open = [for (final row in rows) if (row.needsMember) row];
  if (open.isNotEmpty) return Blocked(BlockedKind.member, shown(open.first), open.length - 1);
  final bad = [for (final row in rows) if (row.problem != null) row];
  if (bad.isNotEmpty) return Blocked(BlockedKind.name, shown(bad.first), bad.length - 1);
  return null;
}
