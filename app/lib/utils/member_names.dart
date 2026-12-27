import '../l10n/app_localizations.dart';
import '../models/character_info.dart';
import 'categories.dart';
import 'state_providers.dart' show LibraryGroupCounts;
import 'zzz_characters.dart';

/// The name the character list and a character's header show for [groupId].
String libraryGroupName(String groupId, AppLocalizations loc) {
  if (groupId == unknownCharacterId) return loc.t('library.list.unassigned');
  return characterById(groupId)?.fullName ?? categoryDisplayName(groupId, loc);
}

/// The count line under a row of the character list, which the command palette's character rows show too: "No mods
/// yet", "3 mods" or "3 mods · 1 active".
String libraryGroupMeta(AppLocalizations loc, LibraryGroupCounts counts) {
  if (counts.mods == 0) return loc.t('library.list.no_mods');
  final mods = loc.plural('library.list.mods', counts.mods, params: {'count': '${counts.mods}'});
  if (counts.active == 0) return mods;
  return '$mods · ${loc.t('library.list.active_count', params: {'count': '${counts.active}'})}';
}

/// The word for every member of an agent with [count] members: "Both", "All three", "All four", "All five", then
/// "All {count}". [inline] is the same word inside a sentence ("all three"). The word itself changes with the
/// number, so this is a switch over keys rather than a plural form.
String wholeAgentLabel(AppLocalizations loc, int count, {bool inline = false}) {
  final key = switch (count) {
    2 => inline ? 'common.members.whole_inline_two' : 'common.members.whole_two',
    3 => inline ? 'common.members.whole_inline_three' : 'common.members.whole_three',
    4 => inline ? 'common.members.whole_inline_four' : 'common.members.whole_four',
    5 => inline ? 'common.members.whole_inline_five' : 'common.members.whole_five',
    _ => inline ? 'common.members.whole_inline_many' : 'common.members.whole_many',
  };
  return loc.t(key, params: {'count': '$count'});
}

/// Every one of [names] in one phrase: "A", "A and B", "A, B and C".
String namesList(AppLocalizations loc, List<String> names) {
  if (names.length < 2) return names.join();
  return loc.t(
    'common.list_and',
    params: {'list': names.sublist(0, names.length - 1).join(', '), 'last': names.last},
  );
}

/// Every member of [agent] in one phrase, in roster order: "Eldreda, Lindverne and Dracaene".
String memberNames(AppLocalizations loc, CharacterData agent) =>
    namesList(loc, [for (final m in agent.members) m.name]);

/// What a mod filed under [characterId] and [member] is called wherever its character is named: "Sunbringer ·
/// Eldreda", "Sunbringer · all three" for no member or one the agent doesn't list, or the character list's name
/// alone for an agent without members, a category or Unassigned.
String filingName(AppLocalizations loc, String characterId, String? member) {
  final (:character, member: who) = filingParts(loc, characterId, member);
  return '$character$who';
}

/// [filingName] in two, for a cell that draws them apart: the character list's name, then what follows it
/// (" · Eldreda"), empty for a character without members.
({String character, String member}) filingParts(AppLocalizations loc, String characterId, String? member) {
  final group = libraryGroupOf(characterId);
  final name = libraryGroupName(group, loc);
  if (membersOf(group).isEmpty) return (character: name, member: '');
  final who = filingWho(loc, group, member);
  return (character: name, member: loc.t('common.members.filing_member', params: {'who': who}));
}

/// Who of an agent with members a mod filed under [characterId] and [member] is for: the member's name, or the word
/// for all of them ("all three") for no member or one the agent doesn't list.
String filingWho(AppLocalizations loc, String characterId, String? member) {
  final group = libraryGroupOf(characterId);
  return memberOf(group, member)?.name ?? wholeAgentLabel(loc, membersOf(group).length, inline: true);
}

/// [filingName] of [mod].
String modCharacterName(ModInfo mod, AppLocalizations loc) => filingName(loc, mod.characterId, mod.characterMember);
