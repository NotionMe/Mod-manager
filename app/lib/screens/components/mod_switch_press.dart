import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../services/api_service.dart';
import '../../services/platform_service.dart' show NetworkLinkRefused;
import '../../services/shader_fixes/shader_fixes_service.dart';
import '../../utils/addon_providers.dart';
import '../../utils/f10_reminder.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../dialogs/member_clash_modal.dart';
import 'network_link_notice.dart';
import 'shader_fixes_notices.dart';

/// Turns [mod] on or off. Turning one on under a character whose One at a time switch is on turns the
/// character's mods that clash with it off first, asking first when one of them covers other members of an agent
/// than it does (`docs/library-screen.md` §10).
///
/// Presses run in turn, each on the library the one before left ([LibraryToggles]), and none is dropped. A press on
/// a mod whose folder an update, install or restore is writing waits for that write. A press asks for the opposite
/// of what its switch showed, so pressing again before the first press lands asks for the same thing twice rather
/// than undoing it.
///
/// [askOver] is the context the member clash popup opens over; with none, or one that is gone, a press that needs
/// the popup does nothing. [reload] shows what is really on after a failure, a rescan of the library unless given.
Future<void> pressModSwitch(
  ProviderContainer container,
  NotificationCenter notify,
  AppLocalizations loc,
  ModInfo mod, {
  BuildContext? askOver,
  Future<void> Function()? reload,
}) => setModOn(container, notify, loc, mod.id, turnOn: !mod.isActive, askOver: askOver, reload: reload);

/// [pressModSwitch] with the state named: turns the mod [modId] on when [turnOn], off otherwise, and does nothing
/// when it already is.
Future<void> setModOn(
  ProviderContainer container,
  NotificationCenter notify,
  AppLocalizations loc,
  String modId, {
  required bool turnOn,
  BuildContext? askOver,
  Future<void> Function()? reload,
}) async {
  // The switches are greyed out while a bulk action runs, so only a call from outside them gets here then.
  if (container.read(allModsBulkRunningProvider)) return;
  final press = _SwitchPress(container, notify, loc, askOver, reload);
  await container.read(libraryTogglesProvider.notifier).run(modId, () => press.run(modId, turnOn: turnOn));
}

class _SwitchPress {
  _SwitchPress(this.container, this.notify, this.loc, this.askOver, this._reload);

  final ProviderContainer container;
  final NotificationCenter notify;
  final AppLocalizations loc;
  final BuildContext? askOver;
  final Future<void> Function()? _reload;

  Future<void> reload() => _reload?.call() ?? container.read(libraryProvider.notifier).rescan();

  /// One press, on the library as it is when its turn comes. Reads the app's [container] rather than a widget's
  /// ref, so a press still lands, and says so if it fails, after the page is gone. False when a write began on the
  /// mod while the popup was open, so the press runs again after it ([LibraryToggles.run]).
  Future<bool> run(String modId, {required bool turnOn}) async {
    final mod = container.read(modsProvider).where((m) => m.id == modId).firstOrNull;
    // Gone, or already as asked: a press before this one got there first.
    if (mod == null || mod.isActive == turnOn) return true;

    try {
      final library = container.read(ordinaryModsProvider);
      final switchOff = switchOffFor(container, library, mod);
      // Turning off a mod another of an agent's members wears asks first. With the page gone, the press does nothing.
      if (turnOn) {
        switch (await askMemberClash(askOver, library, mod, switchOff)) {
          case MemberClashAnswer.noClash || MemberClashAnswer.confirmed:
            break;
          case MemberClashAnswer.declined || MemberClashAnswer.cannotAsk:
            return true;
          case MemberClashAnswer.writeBegan:
            return false;
        }
      }
      final failedTitle = loc.t(turnOn ? 'library.card.enable_failed_title' : 'library.card.disable_failed_title');
      final done = turnOn
          // A mod being written is turned off at once all the same, and its write leaves it off.
          ? await ApiService.enableMod(
              mod.id,
              switchOff: switchOff,
              whileWritten: (other) => turnOffDuringWrite(container, other),
            )
          : await ApiService.disableMod(mod.id);
      if (!done) {
        notify.error(failedTitle, body: mod.name, characterId: mod.characterId);
        await reload();
        return true;
      }

      // Flip the flags in the library rather than rescanning: the toggle is one
      // link, plus the set of mods the enable just turned off.
      final allMods = container.read(libraryProvider).value;
      if (allMods != null) {
        container.read(libraryProvider.notifier).put([
          for (final candidate in allMods)
            if (candidate.id == mod.id)
              candidate.copyWith(isActive: turnOn)
            else if (switchOff.contains(candidate.id))
              candidate.copyWith(isActive: false)
            else
              candidate,
        ]);
      }
      // Undo presses the switch again, in the presses' own queue so it lands after any press still waiting.
      unawaited(
        remindF10(
          container,
          notify,
          loc,
          mod,
          turnedOn: turnOn,
          switchedOthersOff: switchOff.isNotEmpty,
          undo: () => unawaited(
            container.read(libraryTogglesProvider.notifier).run(mod.id, () => run(mod.id, turnOn: !turnOn)),
          ),
        ),
      );
    } on ShaderPlacementRefused catch (refusal) {
      reportShaderRefusal(loc, notify, refusal, characterId: mod.characterId, container: container);
      // The dry run passed and the enable was still refused, possibly after
      // the character's other mods were turned off: the cards must show that.
      await reload();
    } on NetworkLinkRefused {
      reportNetworkLinkRefused(loc, notify, [mod.name], characterId: mod.characterId);
      await reload();
    } catch (e) {
      final title = loc.t('mods.errors.generic_title');
      final library = container.read(modsPathProvider);
      notify.error(title, body: e.toString(), characterId: mod.characterId, actions: [
        if (library.isNotEmpty) openFolderAction(loc, notify, path.join(library, mod.id)),
        copyDetailsAction(loc, notify, title: title, body: e.toString()),
      ]);
      await reload();
    }
    return true;
  }
}
