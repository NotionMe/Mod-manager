/// Make this a patch for…, from the menu entry to the writes (`docs/applying-updates.md`, Making an installed mod a
/// patch): the window, then one of its two answers.
///
/// Put it into a mod you already have ([putPatchInto]) places the mod's files into the picked mod as a patch layer and
/// trashes the mod's folder only once that write landed and was recorded. Install the mod it patches ([combineWithBase])
/// downloads the picked file in the named base's wait window and writes it under the mod's own files, in the same
/// folder. Both read everything again at the press, and neither writes on a check that failed.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/layer_uid.dart';
import '../../models/mod_download.dart';
import '../../services/api_service.dart';
import '../../services/backup/snapshot_service.dart';
import '../../services/download/download_queue.dart';
import '../../services/folder_contents.dart';
import '../../services/gamebanana/file_selection.dart';
import '../../services/library_file_index.dart';
import '../../services/log/confirmations.dart';
import '../../services/log/logger.dart';
import '../../services/make_patch_plan.dart';
import '../../services/mod_manager_service.dart';
import '../../services/mod_uid.dart';
import '../../services/origin_write.dart';
import '../../services/patch_destination_ranking.dart';
import '../../services/patch_refusal.dart';
import '../../services/platform_service.dart' show TrashResult;
import '../../services/update_apply/update_applier.dart';
import '../../services/update_apply/update_prepare.dart';
import '../../services/update_apply/update_write.dart';
import '../../utils/notification_actions.dart';
import '../../utils/addon_providers.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import 'delete_mod_dialog.dart' show askDeleteForGood;
import 'make_patch_modal.dart';
import 'named_base_flow.dart';
import 'restore_snapshot_flow.dart';
import 'update_failure_message.dart';

final _log = Logger('patch.make');

/// Deletes a mod's folder to the trash, or for good; production is [ApiService.deleteMod].
typedef MakePatchDelete = Future<DeleteOutcome> Function(String modId, {bool deleteSnapshots, bool forGood});

/// Opens Make this a patch for… on [mod] and carries out the answer. Returns true when a write ran, so the caller reads
/// the library again; the writes read it through the app's container themselves.
Future<bool> makePatchFlow(BuildContext context, WidgetRef ref, {required ModInfo mod}) async {
  final loc = context.loc;
  final notify = context.notify;
  final container = ProviderScope.containerOf(context, listen: false);
  final navigator = Navigator.of(context, rootNavigator: true);

  final mods = await container.read(modManagerServiceProvider.future);
  final modsPath = mods.modsPath;
  if (modsPath == null || modsPath.isEmpty) {
    notify.error(
      loc.t('marketplace.install_missing_path_title'),
      body: loc.t('marketplace.install_missing_path_body'),
      actions: [openSettingsAction(loc, container)],
    );
    return false;
  }
  final folder = Directory(path.join(modsPath, mod.id));
  // Null for a walk that could not finish: every pick is then refused, rather than placing a part of the folder.
  final contents = await readWholeFolderContents(folder);
  final library = await container.read(libraryProvider.future);
  final ordinary = ordinaryModsIn(library, knownAddons(container.read(addonsProvider)));
  final others = [for (final other in ordinary) if (other.id != mod.id) other];
  final ranks = rankDestinations(
    fingerprint: destinationFingerprint(contents ?? FolderContents.empty),
    libraryFiles: await readLibraryFileNames(modIds: [for (final other in others) other.id], modsPath: modsPath),
  );
  if (!context.mounted) return false;

  final answer = await showMakePatchModal(
    context,
    MakePatchQuestion(
      mod: mod,
      fileCount: contents?.files.length ?? 0,
      library: others,
      ranks: ranks,
      check: (target) => checkMakePatchTarget(contents, target, modsPath: modsPath),
    ),
  );
  logConfirmation('patch.make', accepted: answer != null, subject: mod.id, fields: {
    if (answer case PutInto(:final target)) 'into': target.id,
    if (answer case CombineWithBase(:final modId, :final file)) ...{'base_mod': modId, 'base_file': file.idRow},
  });
  switch (answer) {
    case null:
      return false;
    case PutInto(:final target):
      await putPatchInto(container, loc, notify, mod: mod, target: target, navigator: navigator);
      return true;
    case final CombineWithBase base:
      if (!context.mounted) return false;
      await combineWithBase(context, ref, mod: mod, base: base);
      return true;
  }
}

/// Whether [target] can take the mod's files [incoming], read from its folder now, and how many of them would be new
/// to it and how many would go over a file it has. [incoming] is null when the mod's folder could not be read whole,
/// and that, or a folder with no files, refuses every target.
Future<MakePatchTargetCheck> checkMakePatchTarget(FolderContents? incoming, ModInfo target, {required String modsPath}) async {
  if (ownFolderRefusal(incoming) case final reason?) {
    return (refused: PatchRefused(reason, target.name), added: 0, replacing: 0);
  }
  final folder = Directory(path.join(modsPath, target.id));
  final existing = await folder.exists() ? await readFolderContents(folder) : null;
  final checked = checkPatchPlacement(incoming: incoming!, existing: existing);
  if (checked.refusal case final reason?) return (refused: PatchRefused(reason, target.name), added: 0, replacing: 0);
  final placement = checked.placement!;
  final added = placement.unmatched.length;
  return (refused: null, added: added, replacing: placement.mapping.length - added);
}

/// Puts [mod] into [target] as a patch layer, then trashes [mod]'s folder with its saved versions kept, turned off
/// first (`docs/applying-updates.md`, Making an installed mod a patch). [target] is the mod as the window read it, its
/// uid the one the folder must still have.
///
/// Nothing is removed before [target]'s write has landed and its record was written: a refused snapshot, a copy that
/// stopped part-way and a record refused or thrown leave [mod] as it was. It reads [container], never a window's, and
/// [navigator] only to ask Delete for good… over the pages. [delete] is the trash delete.
Future<void> putPatchInto(
  ProviderContainer container,
  AppLocalizations loc,
  NotificationCenter notify, {
  required ModInfo mod,
  required ModInfo target,
  NavigatorState? navigator,
  MakePatchDelete? delete,
}) async {
  final deleteMod = delete ?? ApiService.deleteMod;
  final names = {'mod': mod.name, 'target': target.name};
  final line = loc.t('mods.make_patch.into_line', params: names);
  final card = notify.working(loc.t('mods.make_patch.putting_title'), body: line, characterId: target.characterId);
  var ended = false;
  void end(NotificationKind kind, String title, String body, {List<NotificationAction> actions = const [], bool stays = false}) {
    ended = true;
    card.update(kind: kind, title: title, body: body, actions: actions, stays: stays ? true : null);
  }

  void fail(String body) => end(NotificationKind.error, loc.t('mods.make_patch.failed_title'), body);

  try {
    await whileWritingMod(container, mod.id, kind: ModWriteKind.patchInstall, () async {
      final services = await updateServicesFor(container);
      final mods = services.mods;
      final modsPath = mods.modsPath ?? '';
      final modFolder = Directory(path.join(modsPath, mod.id));
      final targetFolder = Directory(path.join(modsPath, target.id));

      final reason = await _whyNotInto(container, mods, mod: mod, target: target, modsPath: modsPath);
      if (reason != null) return fail(loc.t(reason.key, params: reason.params));

      final layer = patchLayerOf(await mods.readModOrigin(mod.id), folderName: mod.name);
      final placed = await placePatchLayer(
        container,
        services,
        into: target,
        folder: targetFolder,
        source: modFolder,
        layer: layer,
      );
      forgetUpdateCheck(container, target.id);
      // Reading the keys again and pruning the snapshots change nothing the write did, so the flow goes on.
      if (placed.afterError case final failure?) {
        _log.warning('the steps after a mod was put into another failed',
            error: failure.error, stack: failure.stack, fields: {'mod': mod.id, 'into': target.id});
      }
      final result = placed.applied.result;
      final snapshot = result.snapshot;
      final restore = [if (snapshot != null) restoreAction(container, loc, notify, target, snapshot)];

      if (!result.success) {
        switch (result.failure) {
          case UpdateApplyFailure.modMissing:
            return fail(loc.t('mods.make_patch.reason_gone', params: {'mod': target.name}));
          default:
            final lines = updateFailureMessage(loc, result, target.name, notify,
                restore: restoreBrokenAction(container, loc, notify, result.brokenMod(target.id)));
            return end(NotificationKind.error, lines.title, lines.body, actions: lines.actions);
        }
      }
      if (placed.recordError != null || placed.recorded != OriginWriteResult.written) {
        _log.warning('a mod put into another was not recorded',
            error: placed.recordError?.error, fields: {'mod': mod.id, 'into': target.id, 'record': placed.recorded?.name});
        return end(NotificationKind.error, loc.t('mods.make_patch.not_recorded_title'), target.name,
            actions: [...restore, cantSaveGuideAction(loc, notify)]);
      }

      // Off first: a trash that refuses turns a mod that was on at the delete's start back on, and the target already
      // holds its files. One still on after it, its link not removed, is kept: the delete would turn it off the same
      // way and turn it back on when the trash refused.
      if (await mods.isModActive(mod.id)) {
        await mods.deactivateMod(mod.id);
        if (await mods.isModActive(mod.id)) {
          _log.warning('a mod put into another could not be turned off, so it was kept', fields: {'mod': mod.id, 'into': target.id});
          return end(
            NotificationKind.warning,
            loc.t('mods.make_patch.still_on_title'),
            loc.t('mods.make_patch.still_on_body', params: names),
            stays: true,
            actions: [openFolderAction(loc, notify, modFolder.path)],
          );
        }
      }
      final outcome = await deleteMod(mod.id, deleteSnapshots: false);
      container.invalidate(libraryProvider);
      if (outcome.deleted) {
        forgetDeletedMod(container, mod.id);
        forgetUpdateCheck(container, mod.id);
        return end(NotificationKind.done, loc.t('mods.make_patch.put_done_title'), line, actions: [
          NotificationAction(loc.t('downloads.show'), () => unawaited(showModInCharacters(container, target.id))),
        ]);
      }
      end(
        NotificationKind.warning,
        loc.t('mods.make_patch.trash_refused_title'),
        loc.t('mods.make_patch.trash_refused_body', params: names),
        stays: true,
        actions: [
          openFolderAction(loc, notify, modFolder.path),
          if (outcome.trash == TrashResult.unavailable && navigator != null)
            NotificationAction(loc.t('mods.delete.for_good'), () async {
              if (!navigator.mounted || !await askDeleteForGood(navigator.context, mod.name)) return;
              logConfirmation('mod.delete_for_good', accepted: true, subject: mod.id);
              final forGood = await deleteMod(mod.id, deleteSnapshots: false, forGood: true);
              container.invalidate(libraryProvider);
              if (forGood.deleted) {
                forgetDeletedMod(container, mod.id);
                forgetUpdateCheck(container, mod.id);
              } else {
                notify.error(loc.t('mods.snackbar.delete_failed_title'), body: mod.name, characterId: mod.characterId);
              }
            }),
        ],
      );
    });
  } catch (e, stack) {
    _log.warning('could not put a mod into another', error: e, stack: stack, fields: {'mod': mod.id, 'into': target.id});
    final title = loc.t('mods.make_patch.failed_title');
    end(NotificationKind.error, title, '$e', actions: [copyDetailsAction(loc, notify, title: title, body: '$e')]);
  } finally {
    if (!ended) card.dismiss();
  }
}

/// Why a press can't go ahead: a l10n key and its names.
typedef _Why = ({String key, Map<String, String> params});

/// [refused] for the mod [patch], as a [_Why].
_Why _refusedWhy(PatchRefused refused, ModInfo patch) =>
    (key: refused.messageKey, params: {'patch': patch.name, 'mod': refused.mod, 'file': refused.file ?? ''});

/// Why [mod]'s folder [folder] can't be written by Make this a patch for… now, read from the disk; null when it can.
/// The press checks every folder it writes with it: the folder is there, nothing else is writing it and no update job
/// that has not ended writes it ([makePatchWaitsFor]), it hasn't become an addon, it is still the folder the window showed (its uid), and, with
/// [oneLayer], it still records at most one download ([canMakePatch]), which the mod being made a patch must and the
/// mod it goes into need not. [ownMarks] are the flow's own marks on the folder.
Future<_Why?> _whyNotFolder(
  ProviderContainer container,
  ModManagerService mods,
  ModInfo mod,
  Directory folder, {
  int ownMarks = 0,
  bool oneLayer = true,
}) async {
  _Why why(String key) => (key: key, params: {'mod': mod.name});

  if (!await folder.exists()) return why('mods.make_patch.reason_gone');
  final writing = modWritesRunning(container, mod.id) > ownMarks;
  if (makePatchWaitsFor(mod.id, writing: writing, jobs: container.read(downloadQueueProvider))) {
    return why('mods.make_patch.reason_busy');
  }
  if (addonOfMod(container, mod.id) != null) return why('mods.update_apply.now_addon');
  if (mod.uid case final uid? when await ModUid().read(folder) != uid) return why('mods.make_patch.reason_changed');
  if (oneLayer && !canMakePatch(await mods.readModOrigin(mod.id))) return why('mods.make_patch.reason_layers');
  return null;
}

/// Why [mod] can't go into [target] now, read from the disk inside the flow's mark; null when it can.
Future<_Why?> _whyNotInto(
  ProviderContainer container,
  ModManagerService mods, {
  required ModInfo mod,
  required ModInfo target,
  required String modsPath,
}) async {
  _Why why(String key) => (key: key, params: {'mod': mod.name, 'target': target.name});
  final modFolder = Directory(path.join(modsPath, mod.id));
  final targetFolder = Directory(path.join(modsPath, target.id));

  // This flow's own mark is one of the mod's.
  final folders = await _whyNotFolder(container, mods, mod, modFolder, ownMarks: 1) ??
      await _whyNotFolder(container, mods, target, targetFolder, oneLayer: false);
  if (folders != null) return folders;
  final own = (await mods.readModOrigin(mod.id))?.base;
  final targetOrigin = await mods.readModOrigin(target.id);
  if (targetOrigin?.needsBase ?? false) return why('mods.make_patch.reason_needs_base');
  if (targetOrigin?.holdsFile(own?.modId, own?.fileId) ?? false) return why('mods.make_patch.reason_holds_mod');
  final checked = await checkMakePatchTarget(await readWholeFolderContents(modFolder), target, modsPath: modsPath);
  if (checked.refused case final refused?) return _refusedWhy(refused, mod);
  return null;
}

/// Installs [base]'s file under [mod]'s own files, in the same folder: the named base's fetch in its wait window, a
/// check that the mod's files can go over it, then its write with a uid made for it before the write
/// (`docs/applying-updates.md`, Making an installed mod a patch). The folder keeps its name, place and on or off state.
Future<void> combineWithBase(
  BuildContext context,
  WidgetRef ref, {
  required ModInfo mod,
  required CombineWithBase base,
}) async {
  final loc = context.loc;
  final notify = context.notify;
  final container = ProviderScope.containerOf(context, listen: false);
  void fail(String body) => notify.error(loc.t('mods.make_patch.failed_title'), body: body, characterId: mod.characterId);

  final mods = await container.read(modManagerServiceProvider.future);
  final folder = Directory(path.join(mods.modsPath ?? '', mod.id));
  final baseName = base.name ?? base.page?.name ?? '#${base.modId}';

  if (await _whyNotFolder(container, mods, mod, folder) case final why?) return fail(loc.t(why.key, params: why.params));
  final own = (await mods.readModOrigin(mod.id))?.base;
  if (own?.modId == base.modId && own?.fileId == base.file.idRow) {
    return fail(loc.t('mods.make_patch.reason_own_file', params: {'mod': mod.name, 'file': fileDisplayName(base.file)}));
  }

  // Files only, in their on-disk spelling: a directory would read to the aside as a missing patch file. A folder that
  // could not be read whole, or holds no files, has no patch to put back over the base.
  final contents = await readWholeFolderContents(folder);
  if (ownFolderRefusal(contents) case final reason?) {
    final why = _refusedWhy(PatchRefused(reason, mod.name), mod);
    return fail(loc.t(why.key, params: why.params));
  }
  final patchFiles = [for (final file in contents!.files) contents.actualPaths[file] ?? file];
  if (!context.mounted) return;

  // No origin: the folder's recorded layout is the mod's own archive's, and replayed against the base's it would pick
  // the wrong folders.
  final fetch = await fetchNamedBase(
    context,
    ref,
    mod: ModInfo(id: mod.id, name: mod.name, characterId: mod.characterId, isActive: mod.isActive),
    remoteModId: base.modId,
    file: base.file,
    patchFiles: patchFiles,
  );
  if (fetch is! FetchedBase) return;

  if (placementOverBase(fetch.ready.primary.preview, patchFiles).needsChoice) {
    final title = loc.t('mods.make_patch.failed_title');
    await fetch.end(UpdateFailed(title));
    final why = _refusedWhy(PatchRefused(PatchRefusal.brokenBase, baseName, file: fileDisplayName(base.file)), mod);
    notify.error(title, body: loc.t(why.key, params: why.params), characterId: mod.characterId);
    return;
  }

  // Against the record as it is now, read once more after the download.
  final current = await mods.readModOrigin(mod.id);
  final uid = newLayerUid({for (final layer in current?.downloads ?? const <ModDownload>[]) ?layer.uid});
  final outcome = await writeFetchedBase(
    container,
    loc,
    notify,
    fetch,
    baseUnder: (uid: uid, template: ModDownload(name: base.page?.name ?? base.name)),
  );
  final lines = {'mod': mod.name, 'base': baseName};
  switch (outcome) {
    case NamedBaseWritten(:final snapshot):
      forgetUpdateCheck(container, mod.id);
      notify.done(
        loc.t('mods.make_patch.base_done_title'),
        body: loc.t('mods.make_patch.base_line', params: lines),
        characterId: mod.characterId,
        actions: [if (snapshot != null) undoAction(loc, () => unawaited(_undo(container, loc, notify, mod, snapshot)))],
      );
    case NamedBaseNotRecorded(:final snapshot):
      forgetUpdateCheck(container, mod.id);
      notify.error(
        loc.t('mods.make_patch.base_not_recorded_title'),
        body: mod.name,
        characterId: mod.characterId,
        actions: [
          if (snapshot != null) restoreAction(container, loc, notify, mod, snapshot),
          cantSaveGuideAction(loc, notify),
        ],
      );
    case NamedBaseRefused() || NamedBaseFailed():
      // Its own card has said why.
      break;
  }
}

/// The Done card's Undo after the mod it patches went in underneath: the snapshot taken before brings back the files
/// and the one-layer record together.
Future<void> _undo(ProviderContainer container, AppLocalizations loc, NotificationCenter notify, ModInfo mod, ModSnapshot snapshot) =>
    undoSnapshotWrite(
      container,
      loc,
      notify,
      mod: mod,
      snapshot: snapshot,
      wording: UndoWording(
        working: loc.t('mods.make_patch.undoing_title'),
        done: loc.t('mods.make_patch.undone_title'),
        failed: loc.t('mods.make_patch.undo_failed_title'),
        gone: loc.t('mods.make_patch.snapshot_gone'),
        missing: loc.t('mods.backups.undo_missing'),
        body: mod.name,
      ),
    );
