import 'package:flutter/foundation.dart';

import '../models/gamebanana/gb_category.dart';
import '../services/gamebanana/remote_mod_metadata.dart';
import 'zzz_characters.dart';

/// The roster agent each Character Skins category name maps to, worked out once per name: the mapping runs a pattern
/// per roster term, and Browse asks for every card and every tile of its character picker on each build.
final Map<String?, CharacterData?> _agentOfCategory = {};

/// How many category names have been mapped since the last [resetCategoryAgents], for the test that holds the mapping
/// to one per name.
@visibleForTesting
int get categoryAgentLookups => _lookups;
int _lookups = 0;

@visibleForTesting
void resetCategoryAgents() {
  _agentOfCategory.clear();
  _lookups = 0;
}

/// The roster agent the Character Skins category called [name] is for, mapped as an install maps it
/// ([RemoteModMetadata.characterIdForCategory]), or null. A member's category maps to its agent.
CharacterData? agentOfCategory(String? name) => _agentOfCategory.putIfAbsent(name, () {
  _lookups++;
  final id = RemoteModMetadata.characterIdForCategory(name);
  return id == null ? null : characterById(id);
});

/// The name Browse shows for the category called [name] of a mod of type [typeId]: a known agent's is the Library's,
/// any other is GameBanana's own. So is a member's ("Eldreda Sunbringer"), which would read as the whole agent.
String? shownCategoryName(String? name, {int? typeId = kCharacterSkinsCategoryId}) {
  if (typeId != kCharacterSkinsCategoryId) return name;
  final agent = agentOfCategory(name);
  return agent == null || memberNamedIn(agent.members, name) != null ? name : agent.fullName;
}
