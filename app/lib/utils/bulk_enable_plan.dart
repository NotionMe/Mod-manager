import '../models/character_info.dart';
import 'categories.dart';
import 'member_clash.dart';
import 'state_providers.dart';

/// What a bulk Enable turns on, and what it leaves off.
class BulkEnablePlan {
  const BulkEnablePlan({required this.enable, required this.leftOff, this.asksFirst = const []});

  final List<ModInfo> enable;

  /// The mods left off because they clash with another ticked mod under One at a time, by group id.
  /// Which one to keep is the user's choice, never the app's (`docs/library-screen.md` §10).
  final Map<String, List<ModInfo>> leftOff;

  /// The mods left off because turning them on would switch off a mod that covers something else, which a press asks about first (`docs/agent-members.md` §6.2).
  final List<ModInfo> asksFirst;
}

/// Plans turning [selected] on against [library]. A mod already on is left as it is.
BulkEnablePlan planBulkEnable(
  List<ModInfo> selected,
  List<ModInfo> library,
  Map<String, bool> oneAtATime, {
  required bool agentsDefault,
}) {
  final off = selected.where((m) => !m.isActive).toList();
  bool clashesWithTicked(ModInfo mod) =>
      isOneAtATime(oneAtATime, libraryGroupOf(mod.characterId), agentsDefault: agentsDefault) &&
      off.any((other) => other.id != mod.id && modsClash(other, mod));
  final leftOff = <String, List<ModInfo>>{};
  final enable = <ModInfo>[];
  final asksFirst = <ModInfo>[];
  for (final mod in off) {
    if (clashesWithTicked(mod)) {
      (leftOff[libraryGroupOf(mod.characterId)] ??= []).add(mod);
    } else if (switchOffAsks(mod, library, modsToSwitchOff(library, mod, oneAtATime, agentsDefault: agentsDefault))) {
      asksFirst.add(mod);
    } else {
      enable.add(mod);
    }
  }
  return BulkEnablePlan(enable: enable, leftOff: leftOff, asksFirst: asksFirst);
}
