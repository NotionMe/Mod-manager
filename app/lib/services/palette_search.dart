/// What the command palette finds for a query, and in what order (`docs/command-palette.md` §2, §3, §6). Pure: the
/// widget builds the inputs, names already localized, and draws the result.
library;

import 'package:flutter/foundation.dart';

import '../models/addon.dart' show AddonId;
import '../utils/mod_sorting.dart' show compareIgnoringCase;
import '../utils/zzz_characters.dart' show CharacterData;

/// A range of a text, end exclusive.
typedef PaletteSpan = ({int start, int end});

/// A query as typed: the words to match, lower-cased, and whether it asks for the global actions alone (`>`).
@immutable
class PaletteQuery {
  const PaletteQuery({required this.text, required this.words, required this.actionsOnly});

  factory PaletteQuery.parse(String raw) {
    final text = raw.trim();
    final actionsOnly = text.startsWith('>');
    final rest = actionsOnly ? text.substring(1) : text;
    return PaletteQuery(
      text: text,
      words: [for (final word in paletteWords(rest)) rest.substring(word.start, word.end).toLowerCase()],
      actionsOnly: actionsOnly,
    );
  }

  /// The query trimmed, `>` included.
  final String text;

  /// Split as a text is ([paletteWords]), so "[nsfw]" or "EllenMaid" finds what its words start.
  final List<String> words;
  final bool actionsOnly;

  /// Nothing typed: the palette shows its empty layout.
  bool get isEmpty => words.isEmpty && !actionsOnly;
}

final _letter = RegExp(r'\p{L}', unicode: true);
final _digit = RegExp(r'\p{N}', unicode: true);
final _upper = RegExp(r'\p{Lu}', unicode: true);
final _lower = RegExp(r'\p{Ll}', unicode: true);

bool _isDigit(String c) => _digit.hasMatch(c);
bool _isUpper(String c) => _upper.hasMatch(c);
bool _isLower(String c) => _lower.hasMatch(c);
bool _isLetter(String c) => _letter.hasMatch(c);

/// The words of [text]: runs of letters and digits, any other character ending one, split again where a lower-case
/// letter or a digit meets an upper-case letter, or a letter meets a digit, so `EllenMaidOutfit` is three words.
List<PaletteSpan> paletteWords(String text) {
  final words = <PaletteSpan>[];
  int? start;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (!_isLetter(c) && !_isDigit(c)) {
      if (start != null) words.add((start: start, end: i));
      start = null;
      continue;
    }
    if (start != null) {
      final prev = text[i - 1];
      final boundary =
          ((_isLower(prev) || _isDigit(prev)) && _isUpper(c)) ||
          (_isLetter(prev) && _isDigit(c)) ||
          (_isDigit(prev) && _isLetter(c));
      if (boundary) {
        words.add((start: start, end: i));
        start = i;
      }
    }
    start ??= i;
  }
  if (start != null) words.add((start: start, end: text.length));
  return words;
}

/// Where [word], lower-cased, matches [text]: tier 0 when it is the whole text, 1 when it starts the text's first
/// word, 2 when it starts a later word. Null when it matches nowhere a word starts. Case is ignored; accents are not
/// folded.
({int tier, PaletteSpan span})? matchWord(String text, String word) {
  if (word.isEmpty) return null;
  final lower = text.toLowerCase();
  // Lower-casing can change a text's length, which would put the spans off the text drawn.
  if (lower.length != text.length) return null;
  if (lower == word) return (tier: 0, span: (start: 0, end: text.length));
  for (final (index, w) in paletteWords(text).indexed) {
    if (lower.startsWith(word, w.start)) {
      return (tier: index == 0 ? 1 : 2, span: (start: w.start, end: w.start + word.length));
    }
  }
  return null;
}

/// The ranges of [text] that [words] match, each word at its best place, merged where they overlap or touch. Every
/// line a row draws goes through this.
List<PaletteSpan> paletteHighlights(String text, List<String> words) {
  final spans = [
    for (final word in words)
      if (matchWord(text, word.toLowerCase()) case final match?) match.span,
  ]..sort((a, b) => a.start.compareTo(b.start));
  final merged = <PaletteSpan>[];
  for (final span in spans) {
    if (merged.isNotEmpty && span.start <= merged.last.end) {
      final last = merged.removeLast();
      merged.add((start: last.start, end: span.end > last.end ? span.end : last.end));
    } else {
      merged.add(span);
    }
  }
  return merged;
}

/// A row of the Library's character list: an agent, a built-in category or Unassigned.
@immutable
class PaletteCharacter {
  const PaletteCharacter({
    required this.groupId,
    required this.name,
    required this.shortName,
    required this.ownTerms,
    required this.memberTerms,
    required this.isAgent,
    required this.order,
    required this.mods,
    required this.active,
  });

  /// An agent of the roster, at [order] in the character list.
  factory PaletteCharacter.fromCharacter(CharacterData character, {required int order, int mods = 0, int active = 0}) =>
      PaletteCharacter(
        groupId: character.id,
        name: character.fullName,
        shortName: character.displayName,
        ownTerms: character.nameTerms,
        memberTerms: [for (final member in character.members) ...member.detectionTerms],
        isAgent: true,
        order: order,
        mods: mods,
        active: active,
      );

  final String groupId;

  /// The name the list shows ("Ellen Joe").
  final String name;

  /// The name an action says ("Ellen").
  final String shortName;

  /// The agent's own names and aliases.
  final List<String> ownTerms;

  /// Every member's name and aliases.
  final List<String> memberTerms;

  /// An agent of the roster, not a category or Unassigned.
  final bool isAgent;

  /// Its place in the character list.
  final int order;

  final int mods;
  final int active;
}

@immutable
class PaletteMod {
  const PaletteMod({
    required this.id,
    required this.name,
    required this.line,
    required this.groupId,
    required this.tags,
    required this.active,
    required this.hasUpdate,
    required this.favorite,
  });

  final String id;
  final String name;

  /// The character it is filed under, as the Library names it ("Sunbringer · Eldreda").
  final String line;

  /// The character list's row it is under.
  final String groupId;
  final List<String> tags;
  final bool active;
  final bool hasUpdate;
  final bool favorite;
}

/// One of the addons, which are found whether they are installed or not.
@immutable
class PaletteAddon {
  const PaletteAddon({required this.id, required this.name, this.settings = const []});

  final AddonId id;
  final String name;

  /// What its settings are called, for a user who knows it by one of them.
  final List<String> settings;
}

@immutable
class PaletteTag {
  const PaletteTag({required this.tag, required this.count});

  final String tag;

  /// How many mods carry it.
  final int count;
}

/// A page of the sidebar, or a Settings section.
@immutable
class PalettePageItem {
  const PalettePageItem({required this.page, required this.label, this.sectionLabel});

  /// What Enter goes to, the widget's own key.
  final Object page;
  final String label;

  /// A Settings section's own name. A section is matched on its whole [label] ("Settings · Storage") and listed only
  /// when a word of the query matches this, so "settings" doesn't list every section.
  final String? sectionLabel;
}

enum PaletteActionKind {
  turnOnFor,
  findOnGameBanana,
  turnOffFor,
  checkAll,
  updateMods,
  launchGame,
  showFavorites,
  showAttention;

  /// Acts on the library, so it is absent before the library's first read.
  bool get needsLibrary => this != findOnGameBanana && this != launchGame;
}

/// A global action that can run now, with its sentence.
@immutable
class PaletteGlobalAction {
  const PaletteGlobalAction({required this.kind, required this.label});

  final PaletteActionKind kind;
  final String label;
}

/// A row of the palette. Equal entries are the same row, which is how the current row survives a new list.
@immutable
sealed class PaletteEntry {
  const PaletteEntry();
}

final class CharacterEntry extends PaletteEntry {
  const CharacterEntry({required this.groupId, this.viaMemberOnly = false});

  final String groupId;

  /// Any one word of the query matched it only through a member's name or alias ("eldreda", or "sunbringer
  /// eldreda"), so the query names a member and the row offers no action.
  final bool viaMemberOnly;

  @override
  bool operator ==(Object other) =>
      other is CharacterEntry && other.groupId == groupId && other.viaMemberOnly == viaMemberOnly;

  @override
  int get hashCode => Object.hash(groupId, viaMemberOnly);
}

final class ModEntry extends PaletteEntry {
  const ModEntry({required this.modId, this.tagShown});

  final String modId;

  /// The tag the row names after its character, when a word of the query matched only a tag.
  final String? tagShown;

  @override
  bool operator ==(Object other) => other is ModEntry && other.modId == modId && other.tagShown == tagShown;

  @override
  int get hashCode => Object.hash(modId, tagShown);
}

final class AddonEntry extends PaletteEntry {
  const AddonEntry({required this.id, this.settingShown});

  final AddonId id;

  /// The setting the row names, when a word of the query matched only that.
  final String? settingShown;

  @override
  bool operator ==(Object other) => other is AddonEntry && other.id == id && other.settingShown == settingShown;

  @override
  int get hashCode => Object.hash(id, settingShown);
}

final class TagEntry extends PaletteEntry {
  const TagEntry({required this.tag, required this.count});

  final String tag;
  final int count;

  @override
  bool operator ==(Object other) => other is TagEntry && other.tag == tag;

  @override
  int get hashCode => tag.hashCode;
}

final class PageEntry extends PaletteEntry {
  const PageEntry({required this.page});

  final Object page;

  @override
  bool operator ==(Object other) => other is PageEntry && other.page == page;

  @override
  int get hashCode => page.hashCode;
}

final class ActionEntry extends PaletteEntry {
  const ActionEntry({required this.kind, this.groupId, this.modId, this.shownModIds = const []});

  final PaletteActionKind kind;

  /// The character a contextual action is for.
  final String? groupId;

  /// The mod Turn on names.
  final String? modId;

  /// The character's mods that are rows of the Mods group, the only ones "Turn off every mod" may turn off.
  final List<String> shownModIds;

  @override
  bool operator ==(Object other) =>
      other is ActionEntry &&
      other.kind == kind &&
      other.groupId == groupId &&
      other.modId == modId &&
      listEquals(other.shownModIds, shownModIds);

  @override
  int get hashCode => Object.hash(kind, groupId, modId, Object.hashAll(shownModIds));

  @override
  String toString() => 'ActionEntry($kind, $groupId, $modId)';
}

/// The palette's groups, in the order they are drawn. Favorites is the empty query's.
enum PaletteGroup {
  favorites(3),
  characters(5),
  mods(8),
  addons(5),
  tags(3),
  pages(8),
  actions(8);

  const PaletteGroup(this.cap);

  /// The most rows it shows.
  final int cap;
}

@immutable
class PaletteResults {
  const PaletteResults({required this.groups, required this.noResults, required this.actionsOnly});

  /// The groups with rows, in drawing order.
  final List<({PaletteGroup group, List<PaletteEntry> entries})> groups;

  /// Something was typed and nothing matched it.
  final bool noResults;
  final bool actionsOnly;

  /// Whether the palette offers "Search GameBanana for …": nothing matched, and the query is not `>` mode's.
  bool get searchGameBanana => noResults && !actionsOnly;
}

/// How well a query's words match an entry's fields: the sum over the words of `fieldRank * 3 + tier`, each word at
/// its best field, lower first. [fields] are in rank order, each a list of texts. Null when a word matches nothing.
({int score, List<int> fieldOf})? _score(List<String> words, List<List<String>> fields) {
  var score = 0;
  final fieldOf = <int>[];
  for (final word in words) {
    int? best;
    int? bestField;
    for (var rank = 0; rank < fields.length; rank++) {
      for (final text in fields[rank]) {
        final match = matchWord(text, word);
        if (match == null) continue;
        final value = rank * 3 + match.tier;
        if (best == null || value < best) {
          best = value;
          bestField = rank;
        }
      }
    }
    if (best == null) return null;
    score += best;
    fieldOf.add(bestField!);
  }
  return (score: score, fieldOf: fieldOf);
}

int _first(bool a, bool b) => a == b ? 0 : (a ? -1 : 1);

/// Mods that are on, then those with an update, then favourites, then A to Z.
int _modOrder(PaletteMod a, PaletteMod b) {
  for (final (x, y) in [(a.active, b.active), (a.hasUpdate, b.hasUpdate), (a.favorite, b.favorite)]) {
    final order = _first(x, y);
    if (order != 0) return order;
  }
  return compareIgnoringCase(a.name, b.name);
}

/// The empty query's favourites: those that are on, then A to Z.
int _favoriteOrder(PaletteMod a, PaletteMod b) {
  final on = _first(a.active, b.active);
  return on != 0 ? on : compareIgnoringCase(a.name, b.name);
}

/// The palette's rows for [query] (`docs/command-palette.md` §2, §3, §6). [actions] are the global actions that can
/// run now. Before the library's first read ([libraryRead] false) mods and tags are not listed, nor any action on
/// the library. [bulkRunning] is a bulk action under way; [bulkBlocked] also a switch press still landing.
PaletteResults paletteResults({
  required PaletteQuery query,
  required List<PaletteCharacter> characters,
  required List<PaletteMod> mods,
  required List<PaletteAddon> addons,
  required List<PaletteTag> tags,
  required List<PalettePageItem> pages,
  required List<PaletteGlobalAction> actions,
  required bool libraryRead,
  required bool bulkRunning,
  required bool bulkBlocked,
}) {
  final words = query.words;
  final globals = [
    for (final action in actions)
      if (libraryRead || !action.kind.needsLibrary) action,
  ];
  final groups = <({PaletteGroup group, List<PaletteEntry> entries})>[];
  void add(PaletteGroup group, List<PaletteEntry> entries) {
    if (entries.isNotEmpty) groups.add((group: group, entries: entries.take(group.cap).toList()));
  }

  List<PaletteEntry> globalRows() {
    final ranked = <({PaletteGlobalAction action, int score, int index})>[];
    for (final (index, action) in globals.indexed) {
      final match = _score(words, [
        [action.label],
      ]);
      if (match != null) ranked.add((action: action, score: match.score, index: index));
    }
    ranked.sort((a, b) => a.score != b.score ? a.score.compareTo(b.score) : a.index.compareTo(b.index));
    return [for (final r in ranked) ActionEntry(kind: r.action.kind)];
  }

  if (query.actionsOnly) {
    add(PaletteGroup.actions, globalRows());
    return PaletteResults(groups: groups, noResults: groups.isEmpty, actionsOnly: true);
  }

  if (query.isEmpty) {
    final favorites = libraryRead
        ? (mods.where((m) => m.favorite).toList()..sort(_favoriteOrder))
        : const <PaletteMod>[];
    add(PaletteGroup.favorites, [for (final mod in favorites) ModEntry(modId: mod.id)]);
    add(PaletteGroup.pages, [
      for (final page in pages)
        if (page.sectionLabel == null) PageEntry(page: page.page),
    ]);
    add(PaletteGroup.actions, globalRows());
    return PaletteResults(groups: groups, noResults: false, actionsOnly: false);
  }

  // Characters: the name, then the agent's own names, then its members'.
  final foundCharacters = <({PaletteCharacter character, int score, bool viaMember})>[];
  for (final character in characters) {
    final match = _score(words, [
      [character.name],
      character.ownTerms,
      character.memberTerms,
    ]);
    if (match == null) continue;
    foundCharacters.add((character: character, score: match.score, viaMember: match.fieldOf.contains(2)));
  }
  foundCharacters.sort((a, b) {
    if (a.score != b.score) return a.score.compareTo(b.score);
    final withMods = _first(a.character.mods > 0, b.character.mods > 0);
    return withMods != 0 ? withMods : a.character.order.compareTo(b.character.order);
  });
  add(PaletteGroup.characters, [
    for (final found in foundCharacters) CharacterEntry(groupId: found.character.groupId, viaMemberOnly: found.viaMember),
  ]);

  // Mods: the name, then the character's line, then the tags.
  final foundMods = <({PaletteMod mod, int score, String? tagShown})>[];
  if (libraryRead) {
    for (final mod in mods) {
      final match = _score(words, [
        [mod.name],
        [mod.line],
        mod.tags,
      ]);
      if (match == null) continue;
      String? tagShown;
      // The tag the word matches best, so "maid" names "Maid" rather than "Maid Outfit".
      for (final (index, field) in match.fieldOf.indexed) {
        if (field != 2) continue;
        int? best;
        for (final tag in mod.tags) {
          final tier = matchWord(tag, words[index])?.tier;
          if (tier != null && (best == null || tier < best)) (best, tagShown) = (tier, tag);
        }
        break;
      }
      foundMods.add((mod: mod, score: match.score, tagShown: tagShown));
    }
  }
  foundMods.sort((a, b) => a.score != b.score ? a.score.compareTo(b.score) : _modOrder(a.mod, b.mod));
  final modRows = foundMods.take(PaletteGroup.mods.cap).toList();
  add(PaletteGroup.mods, [for (final found in modRows) ModEntry(modId: found.mod.id, tagShown: found.tagShown)]);

  final foundAddons = <({AddonEntry entry, int score})>[];
  for (final addon in addons) {
    final match = _score(words, [
      [addon.name],
      addon.settings,
    ]);
    if (match == null) continue;
    final bySetting = match.fieldOf.indexOf(1);
    foundAddons.add((
      entry: AddonEntry(
        id: addon.id,
        settingShown: bySetting < 0
            ? null
            : addon.settings.where((name) => matchWord(name, words[bySetting]) != null).first,
      ),
      score: match.score,
    ));
  }
  foundAddons.sort((a, b) => a.score != b.score ? a.score.compareTo(b.score) : a.entry.id.index - b.entry.id.index);
  add(PaletteGroup.addons, [for (final found in foundAddons) found.entry]);

  if (libraryRead) {
    final foundTags = <({PaletteTag tag, int score})>[];
    for (final tag in tags) {
      final match = _score(words, [
        [tag.tag],
      ]);
      if (match != null) foundTags.add((tag: tag, score: match.score));
    }
    foundTags.sort((a, b) {
      if (a.score != b.score) return a.score.compareTo(b.score);
      if (a.tag.count != b.tag.count) return b.tag.count.compareTo(a.tag.count);
      return compareIgnoringCase(a.tag.tag, b.tag.tag);
    });
    add(PaletteGroup.tags, [for (final found in foundTags) TagEntry(tag: found.tag.tag, count: found.tag.count)]);
  }

  final foundPages = <({PalettePageItem page, int score, int index})>[];
  for (final (index, page) in pages.indexed) {
    // A section is listed only when the query names it, so "settings" alone lists the Settings page, not each section.
    if (page.sectionLabel case final section?) {
      if (!words.any((word) => matchWord(section, word) != null)) continue;
    }
    final match = _score(words, [
      [page.label],
    ]);
    if (match != null) foundPages.add((page: page, score: match.score, index: index));
  }
  foundPages.sort((a, b) => a.score != b.score ? a.score.compareTo(b.score) : a.index.compareTo(b.index));
  add(PaletteGroup.pages, [for (final found in foundPages) PageEntry(page: found.page.page)]);

  // The actions of the one character the query names, by its own name or alias, before the global ones.
  final contextual = <PaletteEntry>[];
  if (foundCharacters.length == 1 && !foundCharacters.single.viaMember) {
    final character = foundCharacters.single.character;
    final id = character.groupId;
    if (libraryRead && !bulkRunning) {
      final off = modRows.where((found) => found.mod.groupId == id && !found.mod.active).firstOrNull;
      if (off != null) contextual.add(ActionEntry(kind: PaletteActionKind.turnOnFor, groupId: id, modId: off.mod.id));
    }
    if (character.isAgent) contextual.add(ActionEntry(kind: PaletteActionKind.findOnGameBanana, groupId: id));
    if (libraryRead && !bulkRunning && !bulkBlocked) {
      final on = {
        for (final mod in mods)
          if (mod.groupId == id && mod.active) mod.id,
      };
      final shown = [
        for (final found in modRows)
          if (found.mod.groupId == id) found.mod.id,
      ];
      if (on.isNotEmpty && shown.toSet().containsAll(on)) {
        contextual.add(ActionEntry(kind: PaletteActionKind.turnOffFor, groupId: id, shownModIds: shown));
      }
    }
  }
  add(PaletteGroup.actions, [...contextual, ...globalRows()]);

  return PaletteResults(groups: groups, noResults: groups.isEmpty, actionsOnly: false);
}
