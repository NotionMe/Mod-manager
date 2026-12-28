import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../services/addons/addon_catalog.dart';
import '../../services/addons/addon_switch.dart';
import '../../utils/addon_providers.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../components/mod_switch_press.dart';
import 'addon_clash_dialog.dart';

/// Turns the addon [id] on or off, and does nothing when it already is, or isn't in the library.
///
/// Turning one on while the other is on asks which of the two stays on, over [askOver].
/// With no [askOver], or one that is gone, nothing happens then.
///
/// It takes its turn among the presses of the mods' switches, and waits for a write of the addon's folder as they do.
Future<void> pressAddonSwitch(
  ProviderContainer container,
  NotificationCenter notify,
  AppLocalizations loc,
  AddonId id, {
  required bool turnOn,
  BuildContext? askOver,
}) async {
  final modId = container.read(addonModsProvider)[id]?.id;
  if (modId == null) return;

  Future<bool> press() async {
    // One can start while the press waits for another addon's switch.
    if (container.read(modWritesInProgressProvider).contains(modId)) {
      return false;
    }
    final mod = container.read(addonModsProvider)[id];
    if (mod == null || mod.isActive == turnOn) return true;

    var switchOff = const <String>{};
    if (turnOn) {
      // Looked at before the question, since answering it would turn the other addon off for nothing.
      if (await folderInTheWay(mod.id) case final path?) {
        reportFolderInTheWay(notify, loc, id, path);
        return true;
      }
      switchOff = {
        for (final other in await addonClash(container, id)) other.id,
      };
      if (switchOff.isNotEmpty) {
        if (askOver == null || !askOver.mounted) return true;
        final writesBefore = container.read(modWritesStartedProvider)[mod.id];
        if (!await askAddonClash(askOver, id)) return true;
        if (writeBeganSince(container, mod.id, writesBefore)) return false;
      }
    }
    await switchAndReport(
      container,
      notify,
      loc,
      // The folder can have any name, and the page shows the addon's own.
      mod.copyWith(name: addonCatalog[id]!.name),
      turnOn: turnOn,
      switchOff: switchOff,
      // Censor Remover's shader files need a restart of the game, which has a notice of its own.
      // It is one of the two in every clash, so a press that turns another addon off always switches it.
      remindsF10: id != AddonId.censorRemover && switchOff.isEmpty,
      undo: () => unawaited(
        pressAddonSwitch(
          container,
          notify,
          loc,
          id,
          turnOn: !turnOn,
          askOver: askOver,
        ),
      ),
    );
    return true;
  }

  await container
      .read(libraryTogglesProvider.notifier)
      .run(modId, () => container.read(addonSwitchQueue).run(press));
}

/// Says that the addon [id] stays off because of the folder at [path], which has the place of its link in ZZMI's `Mods`.
void reportFolderInTheWay(
  NotificationCenter notify,
  AppLocalizations loc,
  AddonId id,
  String path,
) {
  final params = {'name': addonCatalog[id]!.name, 'path': path};
  notify.error(
    loc.t('addons.folder_in_the_way_title', params: params),
    body: loc.t('addons.folder_in_the_way_body', params: params),
    actions: [openFolderAction(loc, notify, path)],
  );
}
