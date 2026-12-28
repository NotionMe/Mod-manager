import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../services/api_service.dart';
import '../../services/log/confirmations.dart';
import '../../services/log/logger.dart';
import '../../services/mod_manager_service.dart' show DeleteStatus;
import '../../services/platform_service.dart' show NetworkLinkRefused;
import '../../services/shader_fixes/shader_fixes_service.dart';
import '../../utils/addon_providers.dart';
import '../../utils/bulk_enable_plan.dart';
import '../../utils/byte_format.dart';
import '../../utils/member_clash.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../components/zenith_controls.dart';
import '../components/zenith_dialog.dart';
import '../dialogs/delete_mod_dialog.dart';
import 'bulk_report.dart';

final Logger _log = Logger('mods');

/// Turns [selected] on, each through `ApiService.enableMod` as the switch does, so a character's other mods go off
/// under One at a time. Reports only what didn't happen: the table shows what did.
///
/// Reads the app's [container] rather than a widget's `ref`, so leaving the page mid-run still rescans.
Future<void> bulkEnable(BuildContext context, ProviderContainer container, List<ModInfo> selected) async {
  final loc = context.loc;
  final notify = context.notify;
  // Kept up to date between enables, so the second mod of a category sees the first as on.
  var library = container.read(ordinaryModsProvider);
  final plan = planBulkEnable(
    selected,
    library,
    container.read(oneAtATimeProvider),
    agentsDefault: container.read(oneAtATimeDefaultProvider),
  );
  _log.info('bulk enable', fields: {
    'mods': plan.enable.length,
    'left_off': plan.leftOff.values.fold<int>(0, (sum, mods) => sum + mods.length),
    'left_off_characters': plan.leftOff.length,
    'asks_first': plan.asksFirst.length,
  });

  final asksFirst = [...plan.asksFirst];
  final failed = <ModInfo>[];
  final refused = <(ModInfo, ShaderPlacementRefused)>[];
  final onNetwork = <ModInfo>[];
  final writing = <ModInfo>[];
  final card = bulkWorking(loc, notify, 'library.all.enabling', plan.enable);
  var ended = false;
  try {
    for (final (i, mod) in plan.enable.indexed) {
      try {
        if (isBeingWritten(container, mod)) {
          writing.add(mod);
          continue;
        }
        final switchOff = switchOffFor(container, library, mod);
        // A mod being written counts here, which the plan could not see.
        if (switchOffAsks(mod, library, switchOff)) {
          asksFirst.add(mod);
          continue;
        }
        bool done;
        try {
          // A mod being written is turned off at once all the same, and its write leaves it off.
          done = await ApiService.enableMod(
            mod.id,
            switchOff: switchOff,
            whileWritten: (other) => turnOffDuringWrite(container, other),
          );
        } on ShaderPlacementRefused catch (refusal) {
          // Reported with its reason, as the switch reports it: which shader files are taken, and by whom.
          refused.add((mod, refusal));
          continue;
        } on NetworkLinkRefused {
          onNetwork.add(mod);
          continue;
        } catch (e, stack) {
          _log.warning('bulk enable failed', error: e, stack: stack, fields: {'mod': mod.id});
          done = false;
        }
        if (!done) {
          failed.add(mod);
          continue;
        }
        library = [
          for (final m in library)
            if (m.id == mod.id)
              m.copyWith(isActive: true)
            else if (switchOff.contains(m.id))
              m.copyWith(isActive: false)
            else
              m,
        ];
      } finally {
        card?.update(progress: (i + 1) / plan.enable.length);
      }
    }
    await container.read(libraryProvider.notifier).rescan();

    reportEnableRefusals(loc, notify, container, refused: refused, onNetwork: onNetwork);
    reportLeftOff(
      loc,
      notify,
      title: loc.t('library.all.enable_left_off_title'),
      clashKey: 'library.all.enable_left_off_body',
      othersWearKey: 'library.all.enable_left_off_others',
      clash: plan.leftOff,
      othersWear: asksFirst,
    );
    reportSkippedWhileWriting(loc, notify, writing);
    endBulk(loc, notify, card, titleKey: 'library.all.enable_failed_title', failed: failed);
    ended = true;
  } finally {
    if (!ended) card?.dismiss();
  }
}

/// Turns [selected] off. Reports only a failure.
Future<void> bulkDisable(BuildContext context, ProviderContainer container, List<ModInfo> selected) async {
  final loc = context.loc;
  final notify = context.notify;
  final on = selected.where((m) => m.isActive).toList();
  _log.info('bulk disable', fields: {'mods': on.length});
  final failed = <ModInfo>[];
  final writing = <ModInfo>[];
  final card = bulkWorking(loc, notify, 'library.all.disabling', on);
  var ended = false;
  try {
    for (final (i, mod) in on.indexed) {
      if (isBeingWritten(container, mod)) {
        writing.add(mod);
      } else {
        bool done;
        try {
          done = await ApiService.disableMod(mod.id);
        } catch (e, stack) {
          _log.warning('bulk disable failed', error: e, stack: stack, fields: {'mod': mod.id});
          done = false;
        }
        if (!done) failed.add(mod);
      }
      card?.update(progress: (i + 1) / on.length);
    }
    await container.read(libraryProvider.notifier).rescan();
    reportSkippedWhileWriting(loc, notify, writing);
    endBulk(loc, notify, card, titleKey: 'library.all.disable_failed_title', failed: failed);
    ended = true;
  } finally {
    if (!ended) card?.dismiss();
  }
}

/// Asks, then moves [selected] to the system trash, with their saved versions when the user says so, each as the
/// single delete does it. Returns whether it went ahead.
///
/// A mod the trash could not take stays as it was and is named once in one notification. Delete for good is only
/// offered for a single mod (`docs/deleting-mods.md` §6).
Future<bool> bulkDelete(BuildContext context, ProviderContainer container, List<ModInfo> selected) async {
  if (selected.isEmpty) return false;
  final loc = context.loc;
  final notify = context.notify;
  final snapshots = container.read(snapshotServiceProvider);
  var saved = 0;
  var savedBytes = 0;
  for (final mod in selected) {
    final versions = await snapshots.list(mod.uid);
    saved += versions.length;
    savedBytes += versions.fold<int>(0, (sum, snapshot) => sum + snapshot.sizeBytes);
  }
  if (!context.mounted) return false;
  final sizes = container.read(librarySizesProvider).value;
  // No total until every ticked mod is measured: a mod left out would make "N in all" too small.
  final total = sizes == null || selected.any((m) => !sizes.containsKey(m.id))
      ? null
      : selected.fold<int>(0, (sum, m) => sum + sizes[m.id]!);

  final choice = await showDialog<DeleteChoice>(
    context: context,
    builder: (_) => _BulkDeleteDialog(mods: selected, savedVersions: saved, savedBytes: savedBytes, totalBytes: total),
  );
  if (choice == null) return false;

  final failed = <ModInfo>[];
  final notTrashed = <ModInfo>[];
  final writing = <ModInfo>[];
  final card = bulkWorking(loc, notify, 'library.all.deleting', selected);
  var ended = false;
  try {
    for (final (i, mod) in selected.indexed) {
      if (isBeingWritten(container, mod)) {
        writing.add(mod);
      } else {
        logConfirmation('mod.delete', accepted: true, subject: mod.id);
        try {
          final outcome = await ApiService.deleteMod(mod.id, deleteSnapshots: choice.deleteSnapshots);
          switch (outcome.status) {
            case DeleteStatus.deleted:
              break;
            case DeleteStatus.notTrashed:
              notTrashed.add(mod);
            case DeleteStatus.missing || DeleteStatus.failed:
              failed.add(mod);
          }
        } catch (e, stack) {
          _log.warning('bulk delete failed', error: e, stack: stack, fields: {'mod': mod.id});
          failed.add(mod);
        }
      }
      card?.update(progress: (i + 1) / selected.length);
    }
    final deleted = {
      for (final mod in selected)
        if (!failed.contains(mod) && !notTrashed.contains(mod) && !writing.contains(mod)) mod.id,
    };
    final selectedMod = container.read(selectedModIdProvider.notifier);
    if (deleted.contains(selectedMod.state)) selectedMod.state = null;
    final selection = container.read(allModsSelectionProvider.notifier);
    selection.state = selection.state.difference(deleted);
    container.invalidate(modBackupsProvider);
    await container.read(libraryProvider.notifier).rescan();

    reportSkippedWhileWriting(loc, notify, writing);
    // One result for every refusal: the card names the mods the trash refused as the trash's own error, and any other
    // failure under the plain "couldn't delete" title.
    endBulk(
      loc,
      notify,
      card,
      titleKey: failed.isEmpty ? 'mods.delete.trash_failed_many_title' : 'library.all.delete_failed_title',
      failed: [for (final mod in selected) if (failed.contains(mod) || notTrashed.contains(mod)) mod],
      actions: (title, body) => [
        if (notTrashed.isNotEmpty) copyDetailsAction(loc, notify, title: title, body: body),
      ],
    );
    ended = true;
  } finally {
    if (!ended) card?.dismiss();
  }
  return true;
}

/// The confirmation for deleting several mods: how many, which, how much, and whether their saved versions go too.
class _BulkDeleteDialog extends StatefulWidget {
  const _BulkDeleteDialog({
    required this.mods,
    required this.savedVersions,
    required this.savedBytes,
    required this.totalBytes,
  });

  final List<ModInfo> mods;
  final int savedVersions;
  final int savedBytes;
  final int? totalBytes;

  /// Names listed before the rest are counted.
  static const _listed = 6;

  @override
  State<_BulkDeleteDialog> createState() => _BulkDeleteDialogState();
}

class _BulkDeleteDialogState extends State<_BulkDeleteDialog> {
  bool _deleteSnapshots = true;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final mods = widget.mods;
    final totalBytes = widget.totalBytes;
    final count = mods.length;
    final active = mods.where((m) => m.isActive).length;
    final rest = count - _BulkDeleteDialog._listed;

    return ZenithDialog.compact(
      alert: true,
      width: 480,
      title: loc.plural('library.all.delete_title', count, params: {'count': '$count'}),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              for (final mod in mods.take(_BulkDeleteDialog._listed))
                Text(mod.name, style: text.bodyMedium?.copyWith(color: palette.text, fontWeight: FontWeight.w600)),
              if (rest > 0)
                Text(
                  loc.plural('library.all.delete_more', rest, params: {'count': '$rest'}),
                  style: text.bodySmall?.copyWith(color: palette.text3),
                ),
            ],
          ),
          Text(
            // "Its folder" or "their folders" is about one mod or several, not a plural form: Ukrainian's singular
            // form also covers 21 mods.
            loc.t(
              switch ((count == 1, totalBytes == null)) {
                (true, true) => 'library.all.delete_body_one',
                (true, false) => 'library.all.delete_body_one_size',
                (false, true) => 'library.all.delete_body',
                (false, false) => 'library.all.delete_body_size',
              },
              params: {if (totalBytes != null) 'size': formatBytes(totalBytes)},
            ),
            style: text.bodyMedium?.copyWith(color: palette.textProse, height: 1.6),
          ),
          // "It" for one mod and "them" for several, as the folder line above.
          if (active > 0)
            Text(
              count == 1
                  ? loc.t('library.all.delete_active_one')
                  : loc.plural('library.all.delete_active', active, params: {'count': '$active'}),
              style: text.bodyMedium?.copyWith(color: palette.textProse, height: 1.6),
            ),
          if (widget.savedVersions > 0)
            DeleteSnapshotsBox(
              label: loc.plural(
                count == 1 ? 'mods.delete.snapshots' : 'library.all.snapshots',
                widget.savedVersions,
                params: {'count': '${widget.savedVersions}'},
              ),
              bytes: widget.savedBytes,
              value: _deleteSnapshots,
              onChanged: (value) => setState(() => _deleteSnapshots = value),
            ),
        ],
      ),
      actions: [
        TextButton(autofocus: true, onPressed: () => Navigator.pop(context), child: Text(loc.t('mods.dialog.cancel'))),
        FilledButton.icon(
          style: dangerButtonStyle(context),
          onPressed: () => Navigator.pop(context, DeleteChoice(deleteSnapshots: _deleteSnapshots)),
          icon: const Icon(Icons.delete_outline_rounded),
          label: Text(loc.plural('library.all.delete_confirm', count, params: {'count': '$count'})),
        ),
      ],
    );
  }
}
