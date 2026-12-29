import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/button_working.dart';
import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/mod_download.dart';
import '../../services/log/confirmations.dart';
import '../../services/log/logger.dart';
import '../../services/mod_rollback.dart';
import '../../services/patch_removal.dart';
import '../../services/update_apply/update_applier.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import 'restore_snapshot_flow.dart';

final Logger _log = Logger('patch.store');

/// **Taking a patch out of a mod folder**, from the question to the write.
///
/// The order is the design and it is the same one every other write in this app
/// runs: work out what would happen against the folder as it stands, say it,
/// ask, snapshot, then change anything.
///
/// **The plan is computed before the confirmation, not after.** The counts on
/// screen are the actual plan — not an estimate read off the record — so a
/// recorded file the user deleted themselves is already excluded from what they
/// are agreeing to.
///
/// Returns true when the folder changed, so the caller rescans: the card's
/// status slot is drawn from `ModInfo.origin`, which only a scan refreshes.
///
/// **The app's container, not a screen's `ref`.** From the History tab of the
/// mod's page nothing holds the user on the page while files move, so what
/// reached the disk has to reach the library and the snapshot list after they
/// have left; a `ref` dies with its widget. The outcome is reported either way.
///
/// [work] shows the write on the button that asked, after the question.
Future<bool> removePatchFlow(
  BuildContext context, {
  required ModInfo mod,
  required ModDownload patch,
  required String patchName,
  WorkSpan work = noWorkSpan,
}) async {
  final loc = context.loc;
  final notify = context.notify;
  final container = ProviderScope.containerOf(context, listen: false);
  // The layer by its uid, and its page when it has one: a dragged patch has none.
  final logged = {'patch': patch.uid, 'page': ?patch.modId};

  final PatchRemoval? removal;
  try {
    removal = await preparePatchRemoval(container, mod: mod, patch: patch);
  } catch (e) {
    _log.warning('patch removal not planned', error: e, fields: {'mod': mod.id});
    if (context.mounted) {
      notify.error(loc.t('mods.remove_patch.failed_title'),
          body: loc.t('mods.remove_patch.failed_unreadable'), characterId: mod.characterId);
    }
    return false;
  }
  if (removal == null) return false;
  final plan = removal.plan;

  if (!context.mounted) return false;

  // Nothing to do, and saying so beats a confirmation that would change
  // nothing. The record still goes, because the folder demonstrably does not
  // hold this patch any more.
  if (!removal.touchesFolder) {
    final removed = await forgetPatchRecord(container, removal);
    if (!context.mounted) return removed;
    if (removed) {
      notify.note(loc.t('mods.remove_patch.already_gone_title'), body: patchName, characterId: mod.characterId);
    } else {
      notify.error(loc.t('mods.remove_patch.failed_title'), body: patchName, characterId: mod.characterId);
    }
    return removed;
  }

  final accepted = await showRemovePatchConfirmation(
    context,
    modName: mod.name,
    patchName: patchName,
    plan: plan,
  );
  logConfirmation(
    'patch.remove',
    accepted: accepted,
    subject: mod.name,
    fields: {...logged, 'files': plan.delete.length},
  );
  if (!accepted || !context.mounted) return false;

  final card = notify.working(
    loc.t('mods.remove_patch.taking_out_title'),
    body: patchName,
    characterId: mod.characterId,
  );
  var ended = false;
  try {
    final result = await writePatchRemoval(container, removal, work: work);

    // Taken out or forgotten by another write since the question: nothing was done.
    if (result.layerGone) {
      card.update(kind: NotificationKind.note, title: loc.t('mods.remove_patch.already_gone_title'));
      ended = true;
      return false;
    }
    if (!result.success) {
      card.update(
        kind: NotificationKind.error,
        title: loc.t('mods.remove_patch.failed_title'),
        body: switch (result.failure!) {
          UpdateApplyFailure.snapshot =>
            loc.t('mods.remove_patch.failed_snapshot'),
          UpdateApplyFailure.modMissing =>
            loc.t('mods.remove_patch.failed_missing'),
          UpdateApplyFailure.reorderLeft => loc.t('mods.remove_patch.failed_reorder_left'),
          UpdateApplyFailure.copy => loc.t('mods.remove_patch.failed_broken'),
          UpdateApplyFailure.unreadable => loc.t('mods.remove_patch.failed_unreadable'),
          UpdateApplyFailure.recordBlocked => loc.t('mods.update_apply.record_blocked', params: {'mod': mod.name}),
          UpdateApplyFailure.diskFull => loc.t('mods.update_apply.disk_full', params: {'mod': mod.name}),
          _ => mod.name,
        },
        actions: [
          if (result.failure == UpdateApplyFailure.recordBlocked || result.failure == UpdateApplyFailure.diskFull)
            cantSaveGuideAction(loc, notify),
        ],
      );
      ended = true;
      return false;
    }

    // The snapshot holds the sidecar as it was, so putting it back brings the patch's record back with its files.
    // Offered on the partial result too: its body already says restoring the previous version undoes it.
    final snapshot = result.snapshot;
    final undo = [
      if (snapshot != null)
        undoAction(
          loc,
          () => unawaited(undoSnapshotWrite(
            container,
            loc,
            notify,
            mod: mod,
            snapshot: snapshot,
            wording: UndoWording(
              working: loc.t('mods.remove_patch.putting_back_title'),
              done: loc.t('mods.remove_patch.put_back_title'),
              failed: loc.t('mods.remove_patch.put_back_failed_title'),
              gone: loc.t('mods.remove_patch.put_back_gone'),
              missing: loc.t('mods.remove_patch.failed_missing'),
              body: patchName,
            ),
          )),
        ),
    ];
    if (!result.recordWritten) {
      card.update(
        kind: NotificationKind.warning,
        title: loc.t('mods.remove_patch.record_kept_title'),
        body: loc.t('mods.remove_patch.record_kept_body'),
        actions: undo,
      );
    } else if (result.failed.isEmpty) {
      card.update(
        kind: NotificationKind.done,
        title: loc.t('mods.remove_patch.done_title'),
        actions: undo,
      );
    } else {
      card.update(
        kind: NotificationKind.warning,
        title: loc.t('mods.remove_patch.partial_title'),
        body: _counted(
            loc, 'mods.remove_patch.partial_body', result.failed.length),
        actions: undo,
      );
    }
    ended = true;
    return true;
  } finally {
    if (!ended) card.dismiss();
  }
}

/// What will happen, as counts.
///
/// **Counts, not a file list.** A patch is routinely a dozen textures and a
/// dialog listing them is unreadable; what a user needs before agreeing is how
/// many files leave, how many of their mod's come back, and whether anything is
/// left behind. The names are in the log if it ever matters.
///
/// Public so it can be mounted on its own: [removePatchFlow] reaches `ApiService`,
/// which lazily builds a `ConfigService` against the developer's **real**
/// `<appData>/config.json`, so a test that ran the flow to see this screen would
/// rewrite their library paths. It needs no seam of its own — it takes a decided
/// plan and returns an answer.
Future<bool> showRemovePatchConfirmation(
  BuildContext context, {
  required String modName,
  required String patchName,
  required PatchRemovalPlan plan,
}) async {
  final loc = context.loc;
  final answer = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(loc.t('mods.remove_patch.title')),
      content: SizedBox(
        width: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(loc.t('mods.remove_patch.body',
                params: {'patch': patchName, 'mod': modName})),
            const SizedBox(height: 12),
            if (plan.delete.isNotEmpty)
              _line(
                context,
                Icons.remove_circle_outline,
                _counted(loc, 'mods.remove_patch.deletes', plan.delete.length),
              ),
            if (plan.restore.isNotEmpty)
              _line(
                context,
                Icons.settings_backup_restore,
                _counted(
                    loc, 'mods.remove_patch.restores', plan.restore.length),
              ),
            // **The one loss on this screen**, so it is stated before the
            // answer rather than reported after it.
            if (plan.unrecoverable.isNotEmpty)
              _line(
                context,
                Icons.warning_amber_rounded,
                _counted(
                  loc,
                  'mods.remove_patch.unrecoverable',
                  plan.unrecoverable.length,
                ),
                emphasis: true,
              ),
            if (plan.covered.isNotEmpty)
              _line(
                context,
                Icons.layers_outlined,
                _counted(loc, 'mods.remove_patch.covered', plan.covered.length),
              ),
            if (plan.gone.isNotEmpty)
              _line(
                context,
                Icons.help_outline,
                _counted(loc, 'mods.remove_patch.gone', plan.gone.length),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(loc.t('mods.remove_patch.cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(loc.t('mods.remove_patch.confirm')),
        ),
      ],
    ),
  );
  return answer ?? false;
}

/// [loc.plural] chooses the form; the count still has to be handed to it.
///
/// Every one of these strings names its number, in both locales — a Ukrainian
/// `_single` is reached at 1, 21 and 31, so a form that left the count out would
/// read "one file" over twenty-one of them.
String _counted(AppLocalizations loc, String key, int count) =>
    loc.plural(key, count, params: {'count': '$count'});

Widget _line(
  BuildContext context,
  IconData icon,
  String text, {
  bool emphasis = false,
}) {
  final scheme = Theme.of(context).colorScheme;
  final colour = emphasis ? scheme.error : scheme.onSurfaceVariant;
  return Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: colour),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: colour),
          ),
        ),
      ],
    ),
  );
}
