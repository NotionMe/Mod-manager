import '../../l10n/app_localizations.dart';
import '../../services/update_apply/update_applier.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';

/// What a write that did not land says, by how it failed: the snapshot, a mod gone, a write that broke and was put back or could not be, a reorder left part-way,
/// a folder that could not be read, a mod that is an addon by now, a folder whose record already has the base meant to go under it, new files that are the mod's own,
/// or a layout that could not be settled. A sidecar that can't be saved and a full drive carry How to fix it on [notify]. [mod] is the mod's name.
/// [restore] is Restore for a mod left broken (`restoreBrokenAction`).
NotificationLines updateFailureMessage(
  AppLocalizations loc,
  UpdateApplyResult result,
  String mod,
  NotificationCenter notify, {
  NotificationAction? restore,
}) =>
    switch (result.failure) {
      UpdateApplyFailure.snapshot => NotificationLines(
          loc.t('mods.update_apply.snapshot_failed_title'),
          loc.t('mods.update_apply.snapshot_failed', params: {'mod': mod}),
          kind: NotificationKind.error,
          actions: [if (result.snapshotNoRoom != null) cantSaveGuideAction(loc, notify)],
        ),
      UpdateApplyFailure.modMissing => NotificationLines(
          loc.t('mods.update_apply.mod_missing_title'),
          loc.t('mods.update_apply.mod_missing', params: {'mod': mod}),
          kind: NotificationKind.error,
        ),
      UpdateApplyFailure.rolledBack => NotificationLines(
          loc.t('mods.update_apply.rolled_back_title'),
          loc.t('mods.update_apply.rolled_back_${(result.stop ?? WriteStop.unknown).name}', params: {'mod': mod}),
          kind: NotificationKind.error,
          actions: [_wayOn(loc, notify, result, loc.t('mods.update_apply.rolled_back_title'))],
        ),
      UpdateApplyFailure.copy => NotificationLines(
          loc.t('mods.update_apply.left_broken_title', params: {'mod': mod}),
          loc.t('mods.update_apply.left_broken_${(result.stop ?? WriteStop.unknown).name}'),
          kind: NotificationKind.error,
          actions: [?restore, _wayOn(loc, notify, result, loc.t('mods.update_apply.left_broken_title', params: {'mod': mod}))],
        ),
      UpdateApplyFailure.reorderLeft => NotificationLines(
          loc.t('mods.update_apply.reorder_left_title'),
          loc.t('mods.update_apply.reorder_left', params: {'mod': mod}),
          kind: NotificationKind.error,
        ),
      UpdateApplyFailure.unreadable => NotificationLines(
          loc.t('mods.update_apply.unreadable_title'),
          loc.t('mods.update_apply.unreadable', params: {'mod': mod}),
          kind: NotificationKind.error,
        ),
      UpdateApplyFailure.recordBlocked => NotificationLines(
          loc.t('mods.update_apply.record_blocked_title'),
          loc.t('mods.update_apply.record_blocked', params: {'mod': mod}),
          kind: NotificationKind.error,
          actions: [cantSaveGuideAction(loc, notify)],
        ),
      UpdateApplyFailure.diskFull => NotificationLines(
          loc.t('mods.update_apply.disk_full_title'),
          loc.t('mods.update_apply.disk_full', params: {'mod': mod}),
          kind: NotificationKind.error,
          actions: [cantSaveGuideAction(loc, notify)],
        ),
      UpdateApplyFailure.nowAddon => NotificationLines(
          loc.t('mods.update_apply.now_addon_title'),
          loc.t('mods.update_apply.now_addon', params: {'mod': mod}),
          kind: NotificationKind.error,
        ),
      UpdateApplyFailure.baseUnderRefused => NotificationLines(
          loc.t('mods.update_apply.base_under_refused_title'),
          loc.t('mods.update_apply.base_under_refused', params: {'mod': mod}),
          kind: NotificationKind.error,
        ),
      UpdateApplyFailure.sourceInMod => NotificationLines(
          loc.t('mods.update_apply.source_in_mod_title'),
          loc.t('mods.update_apply.source_in_mod', params: {'mod': mod}),
          kind: NotificationKind.error,
        ),
      _ => NotificationLines(
          loc.t('mods.update_apply.layout_failed_title'),
          loc.t('mods.update_apply.layout_failed', params: {'mod': mod}),
          kind: NotificationKind.error,
        ),
    };

/// How to fix it for a cause the user can clear, else the system's own words to copy.
NotificationAction _wayOn(AppLocalizations loc, NotificationCenter notify, UpdateApplyResult result, String title) =>
    switch (result.stop) {
      WriteStop.full || WriteStop.blocked => cantSaveGuideAction(loc, notify),
      WriteStop.unknown || null => copyDetailsAction(loc, notify, title: title, body: result.error ?? title),
    };

/// What a write says whose files are in [mod] and whose record could not be saved.
NotificationLines notRecordedMessage(AppLocalizations loc, String mod, NotificationCenter notify, {String? characterId}) =>
    NotificationLines(
      loc.t('mods.update_apply.not_recorded_title'),
      loc.t('mods.update_apply.not_recorded', params: {'mod': mod}),
      kind: NotificationKind.error,
      characterId: characterId,
      actions: [cantSaveGuideAction(loc, notify)],
    );
