import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../services/log/logger.dart';
import '../../utils/addon_providers.dart';
import '../../utils/f10_reminder.dart';
import '../../utils/member_moves.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../../utils/zzz_characters.dart';
import 'member_clash_modal.dart';

final Logger _log = Logger('mods');

/// The ask step of a move: [askMemberClash] for [move] over [library], with the popup asking "Move". Its answer says
/// whether to go on, and a write begun on the mod while it was open sends the move back to wait for that write.
Future<MemberClashAnswer> confirmMemberMove(BuildContext? context, List<ModInfo> library, MemberMove move) =>
    askMemberClash(context, library, move.moved, move.switchOff, movedFrom: move.from);

/// Moves [mod] to [toMember] of its agent, null for the whole agent: what dropping its card on a member tile, or
/// picking a row of its own agent's drop menu, does (`docs/library-screen.md` §18).
///
/// Runs as a press of the mod's switch does, in its turn of [libraryTogglesProvider] and on the library as it is
/// then: a mod that is on is turned on where it lands, asking first when that turns off a mod another member wears,
/// and Cancel leaves it where it was. A move dropped while a bulk action of the All mods table runs waits for it to
/// end, since that action plans on its own copy of the library and never sees the move. With the page gone, a move
/// that would ask does nothing.
Future<void> moveMod(BuildContext context, ProviderContainer container, ModInfo mod, String? toMember) =>
    runMemberMove(context, container, context.notify, context.loc, mod, toMember);

/// [moveMod] for a flow that may outlive the page it asks over, such as an import's Update it: with [context] null or
/// gone by the time the move would ask, the mod stays where it is.
Future<void> runMemberMove(
  BuildContext? context,
  ProviderContainer container,
  NotificationCenter notify,
  AppLocalizations loc,
  ModInfo mod,
  String? toMember,
) async {
  await bulkActionEnded(container);
  await container
      .read(libraryTogglesProvider.notifier)
      .run(mod.id, () => _move(context, container, notify, loc, mod.id, toMember));
}

/// One turn of [moveMod]. False when a write began on the mod while the popup was open, so the move runs again after
/// it ([LibraryToggles.run]).
Future<bool> _move(
  BuildContext? context,
  ProviderContainer container,
  NotificationCenter notify,
  AppLocalizations loc,
  String modId,
  String? toMember,
) async {
  final mod = container.read(modsProvider).where((m) => m.id == modId).firstOrNull;
  // Gone, or already there: a move before this one got there first.
  if (mod == null || storedMember(mod.characterId, toMember) == storedMember(mod.characterId, mod.characterMember)) {
    return true;
  }
  final (move, answer) = await planAndAskMemberMove(
    context != null && context.mounted ? context : null,
    container,
    mod,
    toMember,
  );
  switch (answer) {
    case MemberClashAnswer.noClash || MemberClashAnswer.confirmed:
      break;
    case MemberClashAnswer.declined || MemberClashAnswer.cannotAsk:
      return true;
    case MemberClashAnswer.writeBegan:
      return false;
  }
  if (move.switchOff.isNotEmpty && !await applyMemberMoveSwitchOff(container, notify, loc, move)) return true;

  var moved = false;
  try {
    moved = await retagMod(container, mod.id, mod.characterId, member: move.moved.characterMember);
  } catch (error) {
    _log.warning('mod not moved to another member', error: error, fields: {'mod': mod.id});
  }
  if (!moved) {
    notify.error(loc.t('library.card.retag_failed_title'), body: mod.name, characterId: mod.characterId);
    await container.read(libraryProvider.notifier).rescan();
    return true;
  }

  putMemberMove(container, notify, loc, move);
  return true;
}

/// Plans moving [mod] to [toMember] of its agent on the library as it is now, and asks when that needs it
/// ([confirmMemberMove]). Run in the mod's turn of [libraryTogglesProvider], so the plan holds until the move is
/// written. With [context] null or gone, a move that would ask answers [MemberClashAnswer.cannotAsk].
Future<(MemberMove, MemberClashAnswer)> planAndAskMemberMove(
  BuildContext? context,
  ProviderContainer container,
  ModInfo mod,
  String? toMember,
) async {
  final library = container.read(ordinaryModsProvider);
  final move = planMemberMove(
    library,
    mod,
    toMember,
    container.read(oneAtATimeProvider),
    beingWritten: container.read(modWritesInProgressProvider),
    agentsDefault: container.read(oneAtATimeDefaultProvider),
  );
  return (move, await confirmMemberMove(context, library, move));
}

/// Puts a written [move] into the library, before the next turn plans on it: the mod at its new member, and the mods
/// it turned off. A move that turned others off has changed what is on, and has no Undo, so it reminds about F10.
void putMemberMove(ProviderContainer container, NotificationCenter notify, AppLocalizations loc, MemberMove move) {
  // The move is one sidecar field, plus the mods it turned off.
  final allMods = container.read(libraryProvider).value;
  if (allMods != null) {
    container.read(libraryProvider.notifier).put([
      for (final candidate in allMods)
        if (candidate.id == move.from.id)
          candidate.copyWith(
            characterMember: move.moved.characterMember,
            clearCharacterMember: move.moved.characterMember == null,
          )
        else if (move.switchOff.contains(candidate.id))
          candidate.copyWith(isActive: false)
        else
          candidate,
    ]);
  }
  if (move.switchOff.isNotEmpty) {
    unawaited(remindF10(container, notify, loc, move.moved, turnedOn: true, switchedOthersOff: true));
  }
}
