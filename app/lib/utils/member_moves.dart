import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/app_localizations.dart';
import '../models/character_info.dart';
import '../services/api_service.dart';
import '../services/log/logger.dart';
import 'member_clash.dart';
import 'notifications.dart';
import 'state_providers.dart';
import 'zzz_characters.dart';

final Logger _log = Logger('mods');

/// A move of [from] to another of its agent's members, or to the whole agent: [moved] is the mod where it lands,
/// [switchOff] the mods One at a time turns off there, and [asks] whether that needs the popup.
typedef MemberMove = ({ModInfo from, ModInfo moved, Set<String> switchOff, bool asks});

/// Plans moving [mod] of [library] to [toMember] of its agent, null for the whole agent; a member the agent doesn't
/// list reads as none. A mod that is on is turned on where it lands (`docs/agent-members.md` §6.2), so [switchOff]
/// is what turning it on there turns off; for a mod that is off it is empty.
MemberMove planMemberMove(
  List<ModInfo> library,
  ModInfo mod,
  String? toMember,
  Map<String, bool> oneAtATime, {
  Set<String> beingWritten = const {},
  required bool agentsDefault,
}) {
  final member = storedMember(mod.characterId, toMember);
  final moved = mod.copyWith(characterMember: member, clearCharacterMember: member == null);
  if (!mod.isActive) return (from: mod, moved: moved, switchOff: const {}, asks: false);
  // Asked as for the mod off, since a mod that is on switches nothing off.
  final switchOff = modsToSwitchOff(
    library,
    moved.copyWith(isActive: false),
    oneAtATime,
    beingWritten: beingWritten,
    agentsDefault: agentsDefault,
  );
  return (from: mod, moved: moved, switchOff: switchOff, asks: switchOffAsks(moved, library, switchOff));
}

/// Turns off [move]'s [MemberMove.switchOff], a mod being written through [turnOffDuringWrite] so its write leaves
/// it off. False when one could not be turned off, said as the move failing, the library read again to show what
/// is on.
Future<bool> applyMemberMoveSwitchOff(
  ProviderContainer container,
  NotificationCenter notify,
  AppLocalizations loc,
  MemberMove move,
) async {
  try {
    if (await ApiService.switchOffMods(move.switchOff, whileWritten: (id) => turnOffDuringWrite(container, id))) {
      return true;
    }
  } catch (error) {
    _log.warning('mods not turned off for a move', error: error, fields: {'mod': move.from.id});
  }
  return await _failed(container, notify, loc, move);
}

Future<bool> _failed(ProviderContainer container, NotificationCenter notify, AppLocalizations loc, MemberMove move) async {
  notify.error(loc.t('library.card.retag_failed_title'), body: move.moved.name, characterId: move.moved.characterId);
  await container.read(libraryProvider.notifier).rescan();
  return false;
}
