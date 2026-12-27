/// The half of an update that writes to a mod folder, with no window in sight.
///
/// [writeUpdate] takes what `prepareUpdate` found and writes it.
/// A base is written into each folder: the mod is turned off if it was on, the old folder is saved as a snapshot, everything but the sidecar is deleted, the new files are copied, a recorded patch is put back, the mod is turned on again, old snapshots are pruned, and the new origin is recorded.
/// A patch layer is placed over what the folder holds without clearing it: snapshot, placement, the files the last version recorded and this one does not place taken out, the mod turned on again, snapshots pruned, the origin recorded.
/// Then the library and the update marks follow what reached the disk.
///
/// The order is the safety argument and lives in `UpdateApplier`; this is the bookkeeping around it.
/// It reads the app's container and never a widget's `ref`, which throws once the widget is gone: a write that landed has to reach the library and the marks whether or not anyone is still watching, and a throw between the copy and the record would leave a folder holding the new files under a record naming the old version.
library;

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../../models/character_info.dart';
import '../../models/gamebanana/gamebanana.dart';
import '../../models/installed_file.dart';
import '../../models/mod_download.dart';
import '../../models/mod_origin.dart';
import '../../models/origin_enums.dart';
import '../../utils/gamebanana_url.dart';
import '../../utils/state_providers.dart';
import '../download/download_job.dart';
import '../download/download_queue.dart';
import '../folder_contents.dart';
import '../mod_manager_service.dart';
import '../origin_write.dart';
import '../patch_placement.dart';
import '../patch_record.dart';
import '../update_check.dart';
import '../writes_in_flight.dart';
import 'update_applier.dart';
import 'update_layout.dart';
import 'update_prepare.dart';
import 'update_target.dart';
import 'update_undo.dart' show UpdateUndoRecord;

/// What a write did, for the caller to say.
class UpdateReport {
  const UpdateReport({
    required this.applied,
    required this.outcome,
    this.removedMarks = const <String, UpdateCheck>{},
    this.settledChecks = const <String, UpdateCheck>{},
    this.skipped = const <ModInfo>[],
    this.placed = const <String, AppliedUpdate>{},
    this.undo = const <String, UpdateUndoRecord>{},
    this.leftOut = const <String>[],
  });

  /// What the write did to each folder it attempted, in order.
  final List<AppliedUpdate> applied;

  /// The folders it did not attempt, because the caller's `skipWhen` said so at their turn.
  final List<ModInfo> skipped;

  /// What those add up to: whether the library changed, and which marks were settled.
  final GroupWriteOutcome outcome;

  /// The marks the write removed, by folder id, as they stood.
  final Map<String, UpdateCheck> removedMarks;

  /// What the session's check says in place of a removed mark ([verdictAfterTaking]), by folder id, for Undo to tell it from a later check's.
  final Map<String, UpdateCheck> settledChecks;

  /// The placements among [applied], by the folder id of the job's mod whose file each placed as a patch, into its own folder or another's.
  final Map<String, AppliedUpdate> placed;

  /// What Undo takes back for each mod of a run's job, by the folder id of the job's mod. Only a run's write stage fills it.
  final Map<String, UpdateUndoRecord> undo;

  /// The archive's top-level folders that no written folder took, by name.
  final List<String> leftOut;

  /// This report and the placement of [forMod]'s file after it, as a run's job that places a patch after its bases reports both.
  UpdateReport including(AppliedUpdate placement, {required String forMod}) =>
      copyWith(applied: [...applied, placement], placed: {...placed, forMod: placement});

  /// The same report with the fields given; a changed [applied] changes the outcome it adds up to, its last entry being a placement.
  UpdateReport copyWith({
    List<AppliedUpdate>? applied,
    Map<String, UpdateCheck>? removedMarks,
    Map<String, UpdateCheck>? settledChecks,
    Map<String, AppliedUpdate>? placed,
    Map<String, UpdateUndoRecord>? undo,
    List<String>? leftOut,
  }) =>
      UpdateReport(
        applied: applied ?? this.applied,
        skipped: skipped,
        removedMarks: removedMarks ?? this.removedMarks,
        settledChecks: settledChecks ?? this.settledChecks,
        outcome: applied == null ? outcome : _withPlacement(outcome, applied),
        placed: placed ?? this.placed,
        undo: undo ?? this.undo,
        leftOut: leftOut ?? this.leftOut,
      );

  /// What the write did for the job's mod [modId]: its file's placement, else its own folder's write,
  /// the first of that folder's since a job's bases are written before its placements.
  AppliedUpdate? writeFor(String modId) =>
      placed[modId] ??
      applied.where((entry) => entry.mod.id == modId && !placed.values.any((p) => identical(p, entry))).firstOrNull;
}

/// The report of an update job's write, once it has one.
extension UpdateReportOf on DownloadJob {
  UpdateReport? get updateReport => switch (report) {
        final UpdateReport report => report,
        _ => null,
      };
}

/// What [before] adds up to with a layer's placement after it, the last of [all]:
/// the library changed when the placement landed or failed part-way.
GroupWriteOutcome _withPlacement(GroupWriteOutcome before, List<AppliedUpdate> all) {
  final result = all.last.result;
  return GroupWriteOutcome(
    settledMarks: before.settledMarks,
    changed: before.changed || result.success || result.failure == UpdateApplyFailure.copy,
  );
}

/// A base going in under a folder whose record names none (`docs/applying-updates.md` §6): `uid`, which its kept files
/// are filed under and the record inserts it with, made by the caller against the folder's record, and `template`, the
/// layer it is recorded from (the page's name). It applies to the mod's own folder only, never to one of the archive's
/// other mods, and the write refuses it, with nothing changed, unless the record read at the write holds at most one
/// layer. That layer may be from the base's own page.
typedef BaseUnder = ({String uid, ModDownload template});

/// Writes what [prepared] found.
///
/// A base ([PreparedFolders]) is written into [targets], the folders the caller chose, and nothing is chosen for it: the primary is one of the targets only when the caller passes it.
/// An empty [targets], or one holding a target that cannot proceed (a layout that cannot be reconciled, a folder the group refused), is an [ArgumentError] and nothing is written.
/// The base is written sequentially, and a failure does not stop the rest: each folder is its own mod with its own snapshot and copy, so one that fails leaves the others correctly updated.
/// A patch ([PreparedPatch]) is placed into the one folder and ignores [targets], so pass an empty list.
///
/// [onStep] is told which part of each folder's write is starting ([UpdateWriteStep]).
///
/// [skipWhen] is asked about each folder immediately before its write starts;
/// a folder it answers true for is not written and is listed in [UpdateReport.skipped].
/// It lets a caller with nobody watching leave a folder that something else started writing meanwhile.
///
/// A reinstall ([UpdateRequest.reinstall]) keeps the dismissal the layer holds, since the same file written again passes nothing over.
/// Its job carries no published list either, so nothing it writes, a patch it places included, records a dismissal of its own.
///
/// [baseUnder] writes a base under the mod's own folder's stack, for a folder whose record names none ([BaseUnder]); a patch ignores it.
Future<UpdateReport> writeUpdate(
  ProviderContainer container,
  UpdatePrepared prepared, {
  required List<UpdateTarget> targets,
  void Function(ModInfo mod, UpdateWriteStep step)? onStep,
  bool Function(ModInfo mod)? skipWhen,
  BaseUnder? baseUnder,
}) => switch (prepared) {
  final PreparedFolders folders => _writeFolders(
    container,
    folders,
    targets: targets,
    onStep: onStep,
    skipWhen: skipWhen,
    baseUnder: baseUnder,
  ),
  // The prune and the record are part of the write, so closing the app waits for them too.
  final PreparedPatch patch => WritesInFlight.shared.track(
      () => _writePatch(container, patch, onStep: onStep, skipWhen: skipWhen),
    ),
};

Future<UpdateReport> _writeFolders(
  ProviderContainer container,
  PreparedFolders prepared, {
  required List<UpdateTarget> targets,
  required void Function(ModInfo mod, UpdateWriteStep step)? onStep,
  required bool Function(ModInfo mod)? skipWhen,
  required BaseUnder? baseUnder,
}) async {
  if (targets.isEmpty) throw ArgumentError.value(targets, 'targets', 'a base is written into at least one folder');
  if (targets.any((target) => !target.canProceed)) {
    throw ArgumentError.value(targets, 'targets', 'a folder that cannot proceed is not written');
  }
  final request = prepared.request;

  final applied = <AppliedUpdate>[];
  final skipped = <ModInfo>[];
  await _writeAll(
    applied: applied,
    skipped: skipped,
    skipWhen: skipWhen,
    container: container,
    services: prepared.services,
    // Every member takes the same file off the same list, so a pick below the newest is the same passed-over release for each of them.
    dismissUntil: request.reinstall ? null : dismissalAfterTaking(request.file, request.published),
    keepDismissal: request.reinstall,
    kind: request.reinstall ? ModWriteKind.reinstall : ModWriteKind.update,
    targets: targets,
    modsPath: request.modsPath,
    remoteModId: request.remoteModId,
    file: request.file,
    archiveMd5: prepared.unpacked.archiveMd5,
    asCompanion: request.asCompanion,
    primary: prepared.primary,
    baseUnder: baseUnder,
    onStep: onStep,
  );

  final outcome = summariseGroupWrite(applied, reinstall: request.reinstall);

  container.invalidate(modBackupsProvider);
  container.invalidate(libraryProvider);

  // Only what this write settled loses its mark: a folder not written still has its update to take, one whose write failed needs its mark more than before, and a repair takes nothing (`summariseGroupWrite`).
  final notifier = container.read(modUpdateChecksProvider.notifier);
  final removed = {
    for (final id in outcome.settledMarks)
      id: ?notifier.state[id],
  };
  final settled = <String, UpdateCheck>{};
  for (final MapEntry(key: id, value: mark) in removed.entries) {
    final check = await _checkAfterWrite(prepared.services.mods, id, mark, layer: DownloadKey.base(request.remoteModId), file: request.file);
    if (check != null) settled[id] = check;
  }
  notifier.state = {
    ...{...notifier.state}..removeWhere((id, _) => outcome.settledMarks.contains(id)),
    ...settled,
  };

  return UpdateReport(applied: applied, outcome: outcome, removedMarks: removed, settledChecks: settled, skipped: skipped);
}

/// What the folder [modId]'s check says now that [file] was written over its [layer], from [mark] and the record on disk, or null to drop it ([verdictAfterTaking]).
Future<UpdateCheck?> _checkAfterWrite(
  ModManagerService mods,
  String modId,
  UpdateCheck mark, {
  required DownloadKey layer,
  required GbFile file,
}) async {
  final origin = await mods.readModOrigin(modId);
  return origin == null ? null : verdictAfterTaking(mark, layer: layer, taken: file, origin: origin);
}

/// Writes the download into every folder in [targets], pruning snapshots after each folder rather than once at the end: several whole-folder snapshots can land together against the 5 GB budget, and each folder's own new snapshot is the one retention never prunes.
/// What it attempted goes into [applied], and the folders [skipWhen] left out into [skipped].
Future<void> _writeAll({
  required List<AppliedUpdate> applied,
  required List<ModInfo> skipped,
  required bool Function(ModInfo mod)? skipWhen,

  /// Where each folder is marked as being written, so a press on its switch waits.
  required ProviderContainer container,
  required UpdateServices services,

  /// What the dismissal becomes on every record written (`dismissalAfterTaking`), unless [keepDismissal] keeps the one each layer holds.
  required DateTime? dismissUntil,
  required bool keepDismissal,
  required ModWriteKind kind,
  required List<UpdateTarget> targets,
  required String modsPath,
  required int remoteModId,
  required GbFile file,
  required String? archiveMd5,
  required bool asCompanion,
  required UpdateTarget primary,

  /// The base going in under [primary]'s folder; the archive's other mods never take it.
  required BaseUnder? baseUnder,
  required void Function(ModInfo mod, UpdateWriteStep step)? onStep,
}) async {
  final (:mods, :snapshots, :applier) = services;
  for (final target in targets) {
    if (skipWhen?.call(target.mod) ?? false) {
      skipped.add(target.mod);
      continue;
    }
    final under = target.mod.id == primary.mod.id ? baseUnder : null;

    // The prune and the record are part of the folder's write, so closing the app waits for them too.
    await WritesInFlight.shared.track(() async {
      final (result, writesStarted) = await whileWritingModCounted(
        container,
        target.mod.id,
        kind: kind,
        () => applier.applyBaseThenPatch(
          modName: target.mod.id,
          modFolder: Directory(path.join(modsPath, target.mod.id)),
          preview: target.preview,
          patchFiles: target.patchFiles,
          previousVersion: target.mod.origin?.base?.version,
          previousVersionLabel: target.mod.origin?.base?.versionLabel,
          baseUnder: under?.uid,
          onStep: onStep == null ? null : (step) => onStep(target.mod, step),
        ),
      );
      applied.add(AppliedUpdate(mod: target.mod, result: result, writesStarted: writesStarted));
      // Whether the write landed or not, and before anything below can throw: a failed write may still have changed the folder, and a file written over one of the same size can keep its times on NTFS (`docs/library-screen.md` §12).
      mods.invalidateKeybinds(target.mod.id);
      if (result.success) container.read(downloadQueueProvider.notifier).markMended(target.mod.id);

      // Before the success check: a snapshot exists once the write got past its snapshot step, and a failed copy sends the user to the rollback menu, which is drawn from this cached set.
      // Pruning runs whenever one was taken, since a copy that failed part-way still added a whole folder to the budget.
      if (result.snapshot != null) {
        container.invalidate(modBackupsProvider);
        await snapshots.prune();
      }
      if (!result.success) return;

      final recorded = await _recordOrigin(
        mods: mods,
        mod: target.mod,
        remoteModId: remoteModId,
        dismissUntil: dismissUntil,
        keepDismissal: keepDismissal,
        file: file,
        archiveMd5: archiveMd5,
        layout: target.preview.layout,
        // Only ever the mod the user opened: a sibling's write is that folder's own bottom layer, since the group refuses any member whose stack says otherwise.
        asCompanion: asCompanion && target.mod.id == primary.mod.id,
        // Where the patch is now, since `applyBaseThenPatch` moves it onto the new base's layout.
        patchFiles: target.patchFiles.isEmpty ? null : result.patchFiles,
        files: result.writtenFiles,
        placedFrom: target.patchFiles.isEmpty ? null : result.placedFrom,
        // The write's own decision, made from the record it read: the files went under the stack only when it says so.
        baseUnder: result.baseUnder == null ? null : under,
      );
      applied.last = applied.last.withRecorded(recorded);
    });
  }
}

Future<UpdateReport> _writePatch(
  ProviderContainer container,
  PreparedPatch prepared, {
  required void Function(ModInfo mod, UpdateWriteStep step)? onStep,
  required bool Function(ModInfo mod)? skipWhen,
}) async {
  final request = prepared.request;
  final mod = request.mod;
  final layer = request.layer;

  final services = await updateServicesFor(container);
  if (skipWhen?.call(mod) ?? false) {
    return UpdateReport(
      applied: const [],
      outcome: const GroupWriteOutcome(settledMarks: <String>{}, changed: false),
      skipped: [mod],
    );
  }
  final kind = request.reinstall ? ModWriteKind.reinstall : ModWriteKind.update;
  final (result, writesStarted) = await whileWritingModCounted(container, mod.id, kind: kind, () => _placeLayer(
    services.applier,
    mod: mod,
    folder: request.modFolder,
    source: prepared.source,
    incoming: prepared.incoming,
    existing: prepared.existing,
    placement: prepared.placement,
    layer: layer,
    onStep: onStep,
  ));
  await _afterPlacement(container, services, mod.id, result);

  var applied = [AppliedUpdate(mod: mod, result: result, writesStarted: writesStarted)];
  final outcome = _withPlacement(const GroupWriteOutcome(settledMarks: <String>{}, changed: false), applied);
  if (!result.success) {
    if (outcome.changed) container.invalidate(libraryProvider);
    return _withVerdictSettled(container, services.mods, UpdateReport(applied: applied, outcome: outcome), request);
  }
  final mods = services.mods;

  // One write for whichever layer this was, found by its key.
  // `ingest` is not refreshed from this archive's layout: the folder's shape belongs to its bottom layer and this archive's folder names describe a patch.
  final recorded = await mods.updateModOrigin(mod.id, (current) {
    if (current == null) return null;
    final updated = withDownloadUpdatedTo(
      current,
      layer: layer,
      file: request.file,
      archiveMd5: prepared.unpacked.archiveMd5,
      // This version's files replace the last one's: the paths move whenever the two authors' layouts differ.
      files: result.writtenFiles,
      updatesDismissedUntil: dismissalAfterTaking(request.file, request.published),
    );
    if (updated == null) return null;
    // The folder's own facts only when what the folder is was written: a patch arriving on top does not re-date it.
    if (current.indexOf(layer) != 0) return updated;
    return updated.copyWith(
      source: gameBananaSource,
      provenance: OriginProvenance.downloaded,
      installedAt: DateTime.now(),
    );
  });

  applied = [applied.single.withRecorded(recorded)];

  // Pruning already ran with the snapshot, and the keys were dropped with the write, above.
  container.invalidate(modBackupsProvider);
  container.invalidate(libraryProvider);

  return _withVerdictSettled(container, mods, UpdateReport(applied: applied, outcome: outcome), request);
}

/// [report] with the session verdict of the folder [modId] dropped: the verdict names the folder's layers, and a write of a patch layer changed them.
/// With [keep] it is kept in the report as the mark the write removed, as a base write keeps its own.
UpdateReport withVerdictForgotten(ProviderContainer container, UpdateReport report, String modId, {bool keep = true}) {
  final mark = container.read(modUpdateChecksProvider)[modId];
  forgetUpdateCheck(container, modId);
  if (!keep || mark == null) return report;
  return report.copyWith(removedMarks: {...report.removedMarks, modId: mark});
}

/// [report] once the patch file of [request] was written over its own layer: the folder's verdict says what is known now, or is dropped when that can't be told.
/// It stays as it was after a write that changed nothing, one whose record was not saved, and a reinstall.
Future<UpdateReport> _withVerdictSettled(
  ProviderContainer container,
  ModManagerService mods,
  UpdateReport report,
  UpdateRequest request,
) async {
  if (!report.outcome.changed || request.reinstall || report.applied.single.notRecorded) return report;
  final modId = request.mod.id;
  final forgotten = withVerdictForgotten(container, report, modId);
  final mark = forgotten.removedMarks[modId];
  if (mark == null) return forgotten;
  final check = await _checkAfterWrite(mods, modId, mark, layer: request.layer, file: request.file);
  if (check == null) return forgotten;
  final checks = container.read(modUpdateChecksProvider.notifier);
  checks.state = {...checks.state, modId: check};
  return forgotten.copyWith(settledChecks: {...forgotten.settledChecks, modId: check});
}

/// Places [source] over [mod]'s [folder] as the layer [layer], or as a new layer on top when it is null
/// ([UpdateApplier.applyPatchInto]).
Future<UpdateApplyResult> _placeLayer(
  UpdateApplier applier, {
  required ModInfo mod,
  required Directory folder,
  required Directory source,
  required FolderContents incoming,
  required FolderContents existing,
  required PatchPlacement placement,
  required DownloadKey? layer,
  required void Function(ModInfo mod, UpdateWriteStep step)? onStep,
}) =>
    applier.applyPatchInto(
      modName: mod.id,
      modFolder: folder,
      source: source,
      incoming: incoming,
      existing: existing,
      placement: placement,
      layer: layer,
      onStep: onStep == null ? null : (step) => onStep(mod, step),
    );

/// After a layer's placement, landed or not, since one that failed may still have changed the folder:
/// its in-game keys are read again, and the snapshots pruned when one was taken, as a placement that failed part-way still added a whole folder to the budget (`docs/applying-updates.md` §5).
Future<void> _afterPlacement(ProviderContainer container, UpdateServices services, String modId, UpdateApplyResult result) async {
  services.mods.invalidateKeybinds(modId);
  if (result.success) container.read(downloadQueueProvider.notifier).markMended(modId);
  if (result.snapshot != null) {
    container.invalidate(modBackupsProvider);
    await services.snapshots.prune();
  }
}

/// The archive folders a preview's layout maps onto the mod, and whether a patch can be placed from them.
extension UpdatePreviewSources on UpdatePreview {
  /// Each folder once, however many of the layout's mappings come from it.
  List<String> get sourceFolders => sources.values.toSet().toList();

  /// A patch is placed from exactly one folder ([placeUpdateAsPatch]).
  bool get placeableAsPatch => sourceFolders.length == 1;
}

/// Places a patch-shaped download for [target]'s mod over the folder [into] as a patch layer, by placement and never by the wipe (`docs/update-runs.md` §6).
///
/// The folder is turned off if it was on and snapshotted, each file goes where the folder keeps the same name, the files it replaces are kept so the patch can be taken out again,
/// and the layer is recorded on top at `exact` with the file's page and id, as a patch installed into a mod is (`docs/origin-tracking.md` §10).
/// A patch from the same page already on the folder stays, and this one goes on top of it as a layer of its own.
/// [into] is marked as being written for the whole of it, the record included. The write is [placePatchLayer]'s.
///
/// [dismissBase] is given when the patch goes on top of the folder of the mod the update was for:
/// it records on that mod's layer the dismissal Ignore writes for the check the press was made from ([UpdateMod.dismissUpTo]), so the same files are not offered again.
///
/// Refused as a layout failure, with nothing written, when the layout maps more than one of the archive's folders onto the mod,
/// or the placement finds nothing in the folder to match or two places for a file.
Future<AppliedUpdate> placeUpdateAsPatch(
  ProviderContainer container,
  PreparedFolders prepared, {
  required UpdateTarget target,
  required ModInfo into,
  ({DownloadKey layer, DateTime until})? dismissBase,
  void Function(ModInfo mod, UpdateWriteStep step)? onStep,
}) =>
    WritesInFlight.shared.track(() async {
      final request = prepared.request;
      final file = request.file;

      if (!target.preview.placeableAsPatch) {
        return AppliedUpdate(mod: into, result: UpdateApplyResult.failed(UpdateApplyFailure.layout));
      }
      final patch = PatchIdentity(
        modId: request.remoteModId,
        name: target.mod.origin?.downloads.where((d) => d.modId == request.remoteModId).firstOrNull?.name,
        file: file,
        archiveMd5: prepared.unpacked.archiveMd5,
      );
      final placed = await placePatchLayer(
        container,
        prepared.services,
        into: into,
        folder: Directory(path.join(request.modsPath, into.id)),
        source: Directory(target.preview.sourceFolders.single),
        // A pick below the newest listed records the rest as passed over, as every write of a layer does.
        layer: patch.layer.copyWith(updatesDismissedUntil: dismissalAfterTaking(file, request.published)),
        dismissBase: dismissBase,
        onStep: onStep,
      );
      // A record that was not saved is the run's to report; one that threw, or a throw from what follows the write, stops the run's
      // write here.
      if (placed.recordError ?? placed.afterError case final error?) Error.throwWithStackTrace(error.error, error.stack);
      return placed.applied;
    });

/// What [placePatchLayer] did: the write, and how its record went, null when none was attempted. [recordError] is a
/// record write that threw after the files landed, and [afterError] a throw from reading the keys again or pruning the
/// snapshots after the write, which changed nothing the write did.
typedef PlacedPatchLayer = ({
  AppliedUpdate applied,
  OriginWriteResult? recorded,
  ({Object error, StackTrace stack})? recordError,
  ({Object error, StackTrace stack})? afterError,
});

/// Places the files of [source] over the folder [folder] of [into] as a new patch layer recorded as [layer] on top,
/// by placement and never by the wipe: the folder turned off if it was on and snapshotted, each file put where the
/// folder keeps the same name or at its own path where it keeps none, the files it replaces kept under the new layer's
/// uid, the folder turned on again as it was, and [layer] recorded on top with that uid and the files placed.
/// [into] is marked as being written for the whole of it, the record included, and the library is read again after.
///
/// Refused, with nothing written, when the folder is gone ([UpdateApplyFailure.modMissing]) or the placement finds
/// nothing in the folder to match or two places for a file ([UpdateApplyFailure.layout]). [source]'s
/// `.zzz-mod-manager/` is never read as one of its files.
///
/// [dismissBase] records on the folder's base the dismissal Ignore writes, for a patch put on top of the mod an update
/// was for ([placeUpdateAsPatch]).
Future<PlacedPatchLayer> placePatchLayer(
  ProviderContainer container,
  UpdateServices services, {
  required ModInfo into,
  required Directory folder,
  required Directory source,
  required ModDownload layer,
  ({DownloadKey layer, DateTime until})? dismissBase,
  void Function(ModInfo mod, UpdateWriteStep step)? onStep,
}) async {
  PlacedPatchLayer failed(UpdateApplyFailure failure) => (
        applied: AppliedUpdate(mod: into, result: UpdateApplyResult.failed(failure)),
        recorded: null,
        recordError: null,
        afterError: null,
      );

  if (!await folder.exists()) return failed(UpdateApplyFailure.modMissing);
  final incoming = await readFolderContents(source);
  final existing = await readFolderContents(folder);
  final placement = resolvePatchPlacement(incoming: incoming.files, target: existing.files);
  // An empty read is also what an unreadable folder gives: placing nothing would record a layer with no files.
  if (incoming.files.isEmpty || placement.needsChoice || placement.matchedNothing) {
    return failed(UpdateApplyFailure.layout);
  }

  OriginWriteResult? recorded;
  ({Object error, StackTrace stack})? recordError;
  final (result, writesStarted) = await whileWritingModCounted(container, into.id, kind: ModWriteKind.patchInstall, () async {
    final applied = await _placeLayer(
      services.applier,
      mod: into,
      folder: folder,
      source: source,
      incoming: incoming,
      existing: existing,
      placement: placement,
      layer: null,
      onStep: onStep,
    );
    if (!applied.success) return applied;
    try {
      recorded = await services.mods.updateModOrigin(into.id, (current) {
        final next = withAppliedPatch(current, layer.copyWith(uid: applied.layerUid, files: applied.writtenFiles));
        return dismissBase == null ? next : next.withDismissal(subject: dismissBase.layer, until: dismissBase.until);
      });
    } catch (error, stack) {
      recordError = (error: error, stack: stack);
    }
    return applied;
  });

  ({Object error, StackTrace stack})? afterError;
  try {
    await _afterPlacement(container, services, into.id, result);
  } catch (error, stack) {
    afterError = (error: error, stack: stack);
  }
  container.invalidate(libraryProvider);
  // A new layer on top of the folder's, which Undo takes out by its uid; the applier gave a folder with no layer an
  // unnamed base for it to sit on.
  return (
    applied: AppliedUpdate(mod: into, result: result, newLayer: true, writesStarted: writesStarted, recorded: recorded),
    recorded: recorded,
    recordError: recordError,
    afterError: afterError,
  );
}

/// Writes what the folder now is.
///
/// Both confidences reach `exact`, since the user picked this row of the mod's file list and the app wrote exactly that file id; the clearing rules live in [ModOrigin.updatedTo] and [ModDownload.updatedTo].
/// It is written against the identity that was written, because stamping a companion's file id onto the primary would claim the folder is that other mod.
/// `ingest` is refreshed from what happened, so a mod with no layout on record has one for its next update.
/// [files] is what this write laid down, the base, and [placedFrom] is where each patch ended up on top of it.
///
/// [baseUnder] is given only when the write put the base's files under the stack (`UpdateApplyResult.baseUnder`), which
/// it decided from the record it read. The base is then inserted under the stack with that uid (`withPatchShape`),
/// `patch_shaped` set, and the folder's `sibling_group` dropped: it named the archive of the download that is no longer
/// at the bottom, and a group update of that archive would otherwise write into this folder as a member. A folder with
/// no record gains a layer for its own download above the base.
/// Returns how the write went.
Future<OriginWriteResult> _recordOrigin({
  required ModManagerService mods,
  required ModInfo mod,
  required int remoteModId,
  required GbFile file,
  required String? archiveMd5,
  required UpdateLayout layout,
  required bool asCompanion,
  required List<String>? patchFiles,
  required DateTime? dismissUntil,
  required bool keepDismissal,
  List<InstalledFile>? files,
  Map<String, InstalledFile>? placedFrom,
  BaseUnder? baseUnder,
}) async {
  final now = DateTime.now();
  return mods.updateModOrigin(mod.id, (current) {
    var block = current ??
        const ModOrigin(provenance: OriginProvenance.downloaded);

    // The layer that was written, whether it is the bottom of the stack or one above it.
    ModDownload record(ModDownload download) => download.updatedTo(
          modId: remoteModId,
          file: file,
          archiveMd5: archiveMd5,
          files: files,
          updatesDismissedUntil: keepDismissal ? download.updatesDismissedUntil : dismissUntil,
        );
    // This write is always the bottom layer's (`applyBaseThenPatch`), whatever [asCompanion] says about the wording.
    final layer = DownloadKey.base(remoteModId);
    final written = block.downloadOf(layer);
    if (baseUnder != null) {
      // The page id first, so the update keeps the template's name.
      final base = record(baseUnder.template.copyWith(modId: remoteModId).withUid(baseUnder.uid));
      block = withPatchShape(block, base: base)!;
    } else {
      block = written == null
          // Not on record at all: the layer it wrote is what the folder now is.
          ? block.withBase(record)
          : block.withDownload(layer, record);
    }

    // The layers above moved onto the new base's layout, so their records are rewritten in the same write.
    if (placedFrom != null) block = withPlacedPatches(block, placedFrom);

    final ingest = ingestAfterUpdate(layout, block.ingest, patchFiles: patchFiles);
    block = block.copyWith(
      source: gameBananaSource,
      ingest: baseUnder != null ? ingest?.withoutSiblingGroup() : ingest,
    );

    // Only when what the folder is was written: a patch arriving on top does not re-date it.
    if (block.indexOf(layer) != 0) return withRebuiltPatchFiles(block);
    return withRebuiltPatchFiles(block.copyWith(
      provenance: OriginProvenance.downloaded,
      installedAt: now,
      // Observed, so the proxy flag goes: a flag saying the date was derived from file timestamps would make anything comparing dates distrust one it can rely on.
      installedAtIsProxy: false,
    ));
  });
}
