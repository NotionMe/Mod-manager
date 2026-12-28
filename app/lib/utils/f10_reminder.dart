import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/app_localizations.dart';
import '../models/character_info.dart';
import 'notification_actions.dart';
import 'notifications.dart';
import 'state_providers.dart';

/// Says to press F10 after [mod] was turned on or off, when the reminder is on in Settings and the game is running:
/// the game only picks the change up then. [undo] puts it back, offered unless [switchedOthersOff], since pressing
/// back after the character's other mods were turned off would leave none of them on. Undo stands still while a
/// bulk action runs, as the switches do. Answers whether it said so.
Future<bool> remindF10(
  ProviderContainer container,
  NotificationCenter notify,
  AppLocalizations loc,
  ModInfo mod, {
  required bool turnedOn,
  required bool switchedOthersOff,
  void Function()? undo,
}) async {
  if (!container.read(remindF10Provider)) return false;
  if (!await container.read(isGameRunningProvider)()) return false;
  notify.note(
    loc.t(turnedOn ? 'notifications.f10.on_title' : 'notifications.f10.off_title', params: {'name': mod.name}),
    body: loc.t('notifications.f10.body'),
    keycap: 'F10',
    characterId: mod.characterId,
    actions: [
      if (!switchedOthersOff && undo != null)
        undoAction(loc, () {
          if (container.read(allModsBulkRunningProvider)) return;
          undo();
        }),
    ],
  );
  return true;
}
