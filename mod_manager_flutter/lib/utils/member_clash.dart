import '../models/character_info.dart';
import 'categories.dart';
import 'zzz_characters.dart';

/// Whether [a] and [b] change something in common: the same group, and what they cover overlaps.
/// No member means every member of the agent; an agent without members has none, so its mods always overlap.
bool modsClash(ModInfo a, ModInfo b) {
  if (libraryGroupOf(a.characterId) != libraryGroupOf(b.characterId)) return false;
  final ma = a.characterMember, mb = b.characterMember;
  return ma == null || mb == null || ma == mb;
}

/// Whether [mod], one of the mods of [memberId]'s agent, changes that member: true when the mod is filed under
/// [memberId] or under no member. A stored member the agent doesn't list reads as none.
bool coversMember(ModInfo mod, String memberId) {
  final member = storedMember(mod.characterId, mod.characterMember);
  return member == null || member == memberId;
}

/// Whether turning [turningOn] on needs the popup: one of the mods of [library] it switches off, named by
/// [switchOff] as `modsToSwitchOff` names them, covers something else than it does.
bool switchOffAsks(ModInfo turningOn, Iterable<ModInfo> library, Set<String> switchOff) =>
    library.any((other) => switchOff.contains(other.id) && other.characterMember != turningOn.characterMember);

/// The mods of [library] whose ids are in [ids], in library order: what `modsToSwitchOff` names, as mods.
List<ModInfo> modsByIds(Iterable<ModInfo> library, Set<String> ids) => [
  for (final m in library) if (ids.contains(m.id)) m,
];

typedef MemberLook = ({CharacterMember member, List<ModInfo> now, List<ModInfo> after});

/// One row per member of [turningOn]'s agent, in roster order. [movedFrom] is the mod as it is before a move, which
/// counts in "now".
List<MemberLook> memberClashView(
  List<ModInfo> library,
  ModInfo turningOn,
  Set<String> switchOff, {
  ModInfo? movedFrom,
}) {
  final group = libraryGroupOf(turningOn.characterId);
  final on = [
    for (final mod in library)
      if (mod.isActive && mod.id != turningOn.id && libraryGroupOf(mod.characterId) == group) mod,
    ?movedFrom,
  ];
  return [
    for (final m in membersOf(turningOn.characterId))
      (
        member: m,
        now: [for (final mod in on) if (coversMember(mod, m.id)) mod],
        after: [
          for (final mod in on)
            if (coversMember(mod, m.id) && !switchOff.contains(mod.id) && mod.id != movedFrom?.id) mod,
          if (coversMember(turningOn, m.id)) turningOn,
        ],
      ),
  ];
}
