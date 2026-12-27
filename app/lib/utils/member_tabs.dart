import 'package:flutter/foundation.dart';

import '../models/character_info.dart';
import '../services/update_check.dart';
import 'member_clash.dart';
import 'zzz_characters.dart';

/// Which of an agent's mods a member tab shows.
enum MemberTabKind { everything, whole, member }

/// One tile of an agent with members (`docs/agent-members.md` §7): Everything, the whole agent, or one member.
@immutable
class MemberTab {
  const MemberTab.everything() : kind = MemberTabKind.everything, member = null;
  const MemberTab.whole() : kind = MemberTabKind.whole, member = null;
  const MemberTab.member(String id) : kind = MemberTabKind.member, member = id;

  /// The tab that shows [mod] on its own: its member's, or the whole agent's for no member or one its agent doesn't
  /// list.
  factory MemberTab.of(ModInfo mod) => switch (_member(mod)) {
    final id? => MemberTab.member(id),
    null => const MemberTab.whole(),
  };

  final MemberTabKind kind;

  /// The member's id, for [MemberTabKind.member] only.
  final String? member;

  /// Whether this tab shows [mod]: Everything all of them, the whole agent those with no member, a member its own.
  /// A stored member the agent doesn't list reads as none.
  bool shows(ModInfo mod) => switch (kind) {
    MemberTabKind.everything => true,
    MemberTabKind.whole => _member(mod) == null,
    MemberTabKind.member => _member(mod) == member,
  };

  static String? _member(ModInfo mod) => storedMember(mod.characterId, mod.characterMember);

  @override
  bool operator ==(Object other) => other is MemberTab && other.kind == kind && other.member == member;

  @override
  int get hashCode => Object.hash(kind, member);

  @override
  String toString() => kind == MemberTabKind.member ? 'MemberTab.member($member)' : 'MemberTab.${kind.name}()';
}

/// What a tile shows: its tab, how many mods it holds, the mods on that it wears, and whether one has an update.
typedef MemberTile = ({MemberTab tab, int count, List<ModInfo> wearing, bool hasUpdate});

/// The mods of [agentMods] that are on and that [tab]'s tile names: Everything and the whole agent those it shows, a
/// member the ones that cover it ([coversMember]), its own before the whole agent's.
List<ModInfo> wearing(MemberTab tab, List<ModInfo> agentMods) {
  final on = [for (final mod in agentMods) if (mod.isActive) mod];
  final member = tab.member;
  if (member == null) return [for (final mod in on) if (tab.shows(mod)) mod];
  return [
    for (final mod in on) if (tab.shows(mod)) mod,
    for (final mod in on) if (coversMember(mod, member) && !tab.shows(mod)) mod,
  ];
}

/// The tiles of an agent with [members] over its mods [agentMods]: Everything, the whole agent, then each member in
/// [members]' order. Empty without members.
List<MemberTile> memberTiles(List<ModInfo> agentMods, List<CharacterMember> members, Map<String, UpdateCheck> checks) {
  if (members.isEmpty) return const [];
  MemberTile tile(MemberTab tab) {
    final shown = agentMods.where(tab.shows);
    return (
      tab: tab,
      count: shown.length,
      wearing: wearing(tab, agentMods),
      hasUpdate: shown.any((mod) => checks[mod.id]?.hasUpdate ?? false),
    );
  }

  return [
    tile(const MemberTab.everything()),
    tile(const MemberTab.whole()),
    for (final member in members) tile(MemberTab.member(member.id)),
  ];
}
