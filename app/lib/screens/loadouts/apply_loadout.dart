import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/loadout.dart';
import '../../services/api_service.dart';
import '../../services/log/logger.dart';
import '../../services/platform_service.dart' show NetworkLinkRefused;
import '../../services/shader_fixes/shader_fixes_service.dart';
import '../../utils/addon_providers.dart';
import '../../utils/loadout_plan.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../all_mods/bulk_report.dart';

final _log = Logger('loadouts');

/// Makes [loadout]'s set the whole setup, as a bulk action (`docs/loadouts.md` §5), and answers true.
/// Answers false without doing anything while another bulk action runs or a switch press is in flight.
///
/// Every mod that goes off is turned off before any goes on, and the set's mods go on with no One at a time.
/// An addon is never switched, so it waits until the app knows which mods are addons, and switches nothing when that can't be read.
/// Reports only what didn't happen.
/// Reads the app's [container] rather than a widget's `ref`, so leaving the page mid-run still reports and rescans.
Future<bool> applyLoadout(BuildContext context, ProviderContainer container, Loadout loadout) {
  final loc = context.loc;
  final notify = context.notify;
  return runBulkAction(container, () => _apply(loc, notify, container, loadout));
}

Future<void> _apply(AppLocalizations loc, NotificationCenter notify, ProviderContainer container, Loadout loadout) async {
  // A read that failed is tried again, so the press works once the file is mended.
  if (container.read(addonsProvider).hasError) container.invalidate(addonsProvider);
  final Set<String> addonUids;
  try {
    addonUids = (await container.read(addonsProvider.future)).uids;
  } on AddonsUnreadable {
    notify.error(
      loc.t('loadouts.apply_addons_unreadable_title'),
      body: loc.t('loadouts.apply_addons_unreadable_body', params: {'file': container.read(addonStoreProvider).path}),
    );
    return;
  }
  final plan = planApply(
    withoutAddons(loadout, addonUids),
    container.read(ordinaryModsProvider),
    writing: container.read(modWritesInProgressProvider),
    onAfterWrite: (mod) => onAfterWrite(container, mod),
  );
  final switches = [...plan.turnOff, ...plan.turnOn];
  final failed = <ModInfo>[];
  final refused = <(ModInfo, ShaderPlacementRefused)>[];
  final onNetwork = <ModInfo>[];
  final writingOn = [...plan.writingOn];
  final writingOff = [...plan.writingOff];
  var on = 0, off = 0;
  final card = bulkWorking(loc, notify, 'loadouts.applying', switches, params: {'loadout': loadout.name});
  var ended = false;
  try {
    // A write turns its mod back on as it ends unless the mod is marked to stay off; its link is taken out now too.
    // The write may already have taken the link out, so a failed disable is only logged here.
    // A mod that still reads on once its write has ended is named as a failure after the rescan.
    Future<void> handToWrite(ModInfo mod) async {
      final marked = turnOffDuringWrite(container, mod.id);
      Object? error;
      StackTrace? stack;
      var done = false;
      try {
        done = await ApiService.disableMod(mod.id);
      } catch (e, s) {
        error = e;
        stack = s;
      }
      if (!done) {
        _log.warning('loadout left a mod being written to its write', error: error, stack: stack, fields: {
          'mod': mod.id,
          'marked': marked,
        });
      }
    }

    for (final mod in plan.writingOff) {
      await handToWrite(mod);
    }
    for (final (i, mod) in switches.indexed) {
      final turningOn = i >= plan.turnOff.length;
      try {
        // A write that started after the press is treated as the plan treats one already running.
        if (isBeingWritten(container, mod)) {
          if (turningOn) {
            writingOn.add(mod);
          } else {
            writingOff.add(mod);
            await handToWrite(mod);
          }
          continue;
        }
        bool done;
        try {
          done = turningOn ? await ApiService.enableMod(mod.id) : await ApiService.disableMod(mod.id);
        } on ShaderPlacementRefused catch (refusal) {
          refused.add((mod, refusal));
          continue;
        } on NetworkLinkRefused {
          onNetwork.add(mod);
          continue;
        } catch (e, stack) {
          _log.warning('loadout switch failed', error: e, stack: stack, fields: {'mod': mod.id, 'on': turningOn});
          done = false;
        }
        if (!done) {
          failed.add(mod);
        } else if (turningOn) {
          on++;
        } else {
          off++;
        }
      } finally {
        card?.update(progress: (i + 1) / switches.length);
      }
    }
    final missing = plan.missing;
    _log.info('loadout applied', fields: {
      'loadout': loadout.name,
      'loadout_id': loadout.id,
      'on': on,
      'off': off,
      'missing': missing.length,
      'writing': writingOn.length + writingOff.length,
      'refused': refused.length + onNetwork.length,
      'failed': failed.length,
    });
    await container.read(libraryProvider.notifier).rescan();

    final stillOn = {
      for (final mod in container.read(ordinaryModsProvider))
        if (mod.isActive) mod.id,
    };
    failed.addAll([
      for (final mod in writingOff)
        if (stillOn.contains(mod.id) && !isBeingWritten(container, mod)) mod,
    ]);
    reportEnableRefusals(loc, notify, container, refused: refused, onNetwork: onNetwork);
    if (missing.isNotEmpty) {
      notify.warning(
        loc.t('loadouts.apply_missing_title'),
        body: loc.plural('loadouts.apply_missing_body', missing.length, params: {
          'count': '${missing.length}',
          'names': missing.map((e) => e.name).join(', '),
        }),
        characterId: missing.length == 1 ? missing.single.characterId : null,
      );
    }
    reportSkippedWhileWriting(loc, notify, writingOn);
    endBulk(loc, notify, card, titleKey: 'loadouts.apply_failed_title', failed: failed);
    ended = true;
  } finally {
    if (!ended) card?.dismiss();
  }
}
