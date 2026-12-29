import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../../l10n/app_localizations.dart';
import '../../models/mod_origin_seed.dart';
import '../../services/import_result.dart';
import '../../services/import_review.dart';
import '../../services/ingest_origin_builder.dart';
import '../../services/log/logger.dart';
import '../../services/mod_manager_service.dart' show ModManagerService;
import '../../services/update_apply/local_update.dart';
import '../../services/update_apply/mod_activation_port.dart';
import '../../services/update_apply/update_applier.dart';
import '../../services/writes_in_flight.dart';
import '../../utils/addon_providers.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../../utils/zzz_characters.dart';
import '../components/import_failure_message.dart';
import 'member_move_flow.dart';
import 'restore_snapshot_flow.dart' show restoreBrokenAction;
import 'update_failure_message.dart';

final Logger _log = Logger('update.apply');

/// Of [rows], those the review let through whose name is an addon's by now, because the addon was installed or moved while a window of the import was open.
List<ImportRow> rowsNowAddons(ProviderContainer container, List<ImportRow> rows) {
  final addons = {for (final mod in container.read(addonModsProvider).values) mod.id.toLowerCase()};
  return [
    for (final row in rows)
      if (addons.contains((row.existing?.id ?? row.finalName).toLowerCase())) row,
  ];
}

/// The card for a row left out after the review because [name] is an addon.
NotificationLines addonLeftOutLines(AppLocalizations loc, String name) => NotificationLines(
      loc.t('mods.import.addon_left_out_title'),
      loc.t('mods.import.addon_note', params: {'name': name}),
      kind: NotificationKind.error,
    );

/// Writes the dropped folders of the rows set to Update it into the mods they matched, one after another
/// (`docs/importing-mods.md` §5). Answers the names of the mods that were updated, a card for each that was not, and the
/// dropped folders of those, whose archives stay for another try.
///
/// Reads providers through [container], since the write goes on with [context] gone. A failure does not stop the rest: each mod
/// has its own snapshot and its own copy.
///
/// Whether a mod is busy or an addon is read again right before its write, not only when the review opened: a row whose
/// mod is being written or has become an addon is skipped and named, and the files it would have written are not imported.
///
/// A row that moves a mod to another member of its agent asks over [context] when the move needs it; with [context]
/// null or gone by then, the mod keeps its member.
Future<({List<String> updated, List<NotificationLines> failures, Set<String> failedFolders})> updateFromDropped({
  required ProviderContainer container,
  required AppLocalizations loc,
  required ModManagerService service,
  required String? modsPath,
  required List<ImportRow> rows,
  required Map<String, ModOriginSeed> originSeeds,
  BuildContext? context,
}) async {
  final updated = <String>[];
  final failures = <NotificationLines>[];
  final failedFolders = {for (final row in rows) ...row.item.sources};
  if (rows.isEmpty) return (updated: updated, failures: failures, failedFolders: failedFolders);
  if (modsPath == null) {
    failures.add(importFailureMessage(loc, ImportFailure.libraryNotConfigured, container: container));
    return (updated: updated, failures: failures, failedFolders: failedFolders);
  }

  final snapshots = container.read(snapshotServiceProvider);
  final applier = UpdateApplier(
    snapshots: snapshots,
    activation: ModManagerActivationPort(service, leaveOff: (m) => leftOffAfterWrite(container, m)),
  );
  for (final row in rows) {
    final target = row.existing!.id;
    final mod = container.read(modsProvider).where((m) => m.id == target).firstOrNull;
    if (mod == null) {
      _log.warning('a mod to update is gone', fields: {'mod': target});
      failures.add(
        NotificationLines(
          loc.t('mods.update_apply.mod_missing_title'),
          loc.t('mods.update_apply.mod_missing', params: {'mod': target}),
          kind: NotificationKind.error,
        ),
      );
      continue;
    }
    if (addonOfMod(container, mod.id) != null) {
      failures.add(addonLeftOutLines(loc, mod.id));
      continue;
    }
    // Only a character or member the user changed in the row: a guess never moves a mod.
    final character = row.character;
    final member = row.member?.member;
    final combined = row.item.kind == ImportSourceKind.combined;
    final seed = combined
        ? IngestOriginBuilder.combineSeeds(row.item.sources.map((folder) => originSeeds[folder]))
        : originSeeds[row.item.sources.single] ?? ModOriginSeed.importedFolder;
    // Nothing between this read and `whileWritingMod` awaits, so no other write can slip in.
    if (container.read(modWritesInProgressProvider).contains(mod.id)) {
      _log.warning('a mod to update is being written', fields: {'mod': mod.id});
      failures.add(
        NotificationLines(
          loc.t('mods.import.update_skipped_title'),
          loc.t('mods.import.update_skipped_body', params: {'mod': mod.name}),
          kind: NotificationKind.error,
        ),
      );
      continue;
    }
    // The prune is part of the write, so closing the app waits for it too.
    final outcome = await WritesInFlight.shared.track(() async {
      final outcome = await whileWritingMod(
        container,
        mod.id,
        kind: ModWriteKind.update,
        () => applyLocalUpdate(
          applier: applier,
          amend: service.updateModOrigin,
          readOrigin: service.readModOrigin,
          mod: mod,
          modsPath: modsPath,
          folders: {for (final folder in row.item.sources) folder: combined ? path.basename(folder) : ''},
          seed: seed,
        ),
      );
      // Whether the write landed or not: a failed copy may have changed the folder part-way.
      service.invalidateKeybinds(mod.id);
      if (outcome.write.snapshot != null) {
        container.invalidate(modBackupsProvider);
        await snapshots.prune();
      }
      // A move to another agent switches nothing, as a card dropped on its row does.
      if (outcome.success && character != null && character != mod.characterId) {
        await service.setModCharacter(mod.id, character, member: member);
      }
      return outcome;
    });
    if (!outcome.success) {
      final notify = container.read(notificationsProvider.notifier);
      failures.add(updateFailureMessage(loc, outcome.write, mod.name, notify,
          restore: restoreBrokenAction(container, loc, notify, outcome.write.brokenMod(mod.id))));
      continue;
    }
    // The record still names the old file, so the update check's verdict stays true of it.
    if (outcome.record?.ok != true) {
      failures.add(notRecordedMessage(loc, mod.name, container.read(notificationsProvider.notifier), characterId: mod.characterId));
      continue;
    }
    // A move inside its agent is turning it on there when it is on, asking first where that needs it; the update has
    // landed whatever the answer.
    if (character == mod.characterId &&
        storedMember(character, member) != storedMember(mod.characterId, mod.characterMember)) {
      await runMemberMove(
        context != null && context.mounted ? context : null,
        container,
        container.read(notificationsProvider.notifier),
        loc,
        mod,
        member,
      );
    }
    // A verdict names the folder's layers and its file, and both just changed.
    forgetUpdateCheck(container, mod.id);
    updated.add(mod.name);
    failedFolders.removeAll(row.item.sources);
  }
  return (updated: updated, failures: failures, failedFolders: failedFolders);
}
