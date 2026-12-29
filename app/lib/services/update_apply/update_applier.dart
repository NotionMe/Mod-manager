import 'dart:io';

import 'package:path/path.dart' as path;

import '../../core/constants.dart';
import '../../models/installed_file.dart';
import '../../models/keybind_info.dart';
import '../../models/layer_uid.dart';
import '../../models/mod_download.dart';
import '../../models/mod_ingest.dart';
import '../../models/mod_origin.dart';
import '../../models/origin_enums.dart';
import '../../utils/directory_copy.dart';
import '../backup/snapshot_service.dart';
import '../folder_contents.dart';
import '../import_source.dart';
import '../layer_moves.dart';
import '../layer_records.dart';
import '../layer_store.dart';
import '../log/logger.dart';
import '../mod_metadata_service.dart';
import '../mod_uid.dart';
import '../origin_write.dart';
import '../patch_removal.dart';
import '../ini_parser_service.dart';
import '../ini_resources.dart';
import '../patch_detection.dart';
import '../patch_placement.dart';
import '../platform_service.dart';
import '../platform_service_factory.dart';
import '../space_shortfall.dart';
import 'dropped_files.dart';
import 'keybind_changes.dart';
import 'update_layout.dart';

/// Writing a newer download over an installed mod.
///
/// **Extract to temp, sanity-check, snapshot, wipe the folder, write the new version.**
/// Everything in the folder except the sidecar is deleted before the copy, so what is left afterwards is the new version and nothing of the old one:
/// no renamed `.ini` loading beside its successor, no shader the author dropped still applied, and nothing decided about which files were whose.
/// A patch recorded on top is the one thing put back, from the snapshot, onto the new base's layout.
/// The folder itself is never moved or replaced, so its name, its active link and its `config.json` keys survive by construction,
/// and a half-finished extraction never reaches the install.
/// Deactivation is for open file handles only: the game's loader keeps them on Windows and the copy fails against them.
///
/// The decisions are all in pure units next door: [planUpdateLayout], [assessPatchShape], and for a patch layer's own update [planDroppedFiles].
/// This file does the I/O and the ordering.
/// One tag with a `phase` field, rather than a tag per phase: the five places this can fail are five stages of one operation,
/// and a reader wants them together.
final Logger _log = Logger('update.apply');
final Logger _files = Logger('fileops');

class UpdateApplier {
  UpdateApplier({
    required this.snapshots,
    required this.activation,
    this.store = const LayerStore(),
    LayerRecords? layers,
    ModUid? uids,
    ModMetadataService? sidecars,
    this.staysOff,
  })  : uids = uids ?? ModUid(),
        sidecars = sidecars ?? ModMetadataService(),
        layers = layers ?? LayerRecords(store: store);

  final SnapshotService snapshots;
  final ModActivationPort activation;

  /// Whether a mod is to stay off when its write ends, so [UpdateWriteStep.linking] is not reported for a turn-on the activation will not make.
  /// The same answer the activation port gives its `leaveOff`.
  final bool Function(String modName)? staysOff;

  /// Tells [onStep] about [step].
  /// A callback that throws is logged and ignored: a write that has already turned the mod off must reach its re-activation whatever the caller's progress does.
  void _report(void Function(UpdateWriteStep step)? onStep, UpdateWriteStep step) {
    try {
      onStep?.call(step);
    } catch (e) {
      _log.warning('a step callback threw', error: e, fields: {'step': step.name});
    }
  }

  /// Turns the mod back on when it [wasActive], and reports [UpdateWriteStep.linking] first unless it is to stay off.
  /// A write that failed puts the mod back the same way, so the step is reported there too.
  /// False when the mod was off, stays off, or the turn-on was refused.
  Future<bool> _reactivate(
    String modName, {
    required bool wasActive,
    required void Function(UpdateWriteStep step)? onStep,
  }) async {
    if (!wasActive) return false;
    if (!(staysOff?.call(modName) ?? false)) _report(onStep, UpdateWriteStep.linking);
    return activation.activate(modName);
  }

  /// [LayerRecords.ready] for a write about to change [modFolder]'s files, and whether the mod was turned off for it.
  ///
  /// A reorder's journal means files to put back first, and the game holds a mod's files open on Windows, so the mod is
  /// turned off before that as before any write. When they still can't be put back it stays off, since the folder is
  /// part in one order and part in the other; a sidecar that can't be written turns it back on. A caller given
  /// `turnedOff` turns the mod back on at its end as if it had turned it off itself. A finished journal of a reorder
  /// that started with the mod on, which that reorder left off, counts as turned off here, so it comes back on too.
  ///
  /// A mod an earlier write left broken gets its old files back first, so no write starts from, or saves, a half-written
  /// folder. `mended` says that happened, since what the caller read of the folder before is then out of date. When it
  /// can't, `broken` is the result to give.
  Future<({LayersReady ready, bool turnedOff, bool mended, UpdateApplyResult? broken})> readyLayers(
    String modName,
    Directory modFolder, {
    bool underPatch = false,
  }) async {
    final broken = await _brokenState(modFolder);
    var wasOn = false;
    if (broken != null) {
      final active = await activation.isActive(modName);
      if (active) await activation.deactivate(modName);
      wasOn = active || broken.wasOn;
      if (await _finishRollBack((snapshot: broken.snapshot, wasOn: wasOn), modName, modFolder) case final failed?) {
        return (ready: const LayersReady.failed(LayersNotReady.broken), turnedOff: false, mended: false, broken: failed);
      }
    }
    final mended = broken != null;
    final journalOff = !wasOn && await store.hasJournal(modFolder) && await activation.isActive(modName);
    if (journalOff) await activation.deactivate(modName);
    final turnedOff = wasOn || journalOff;
    final ready = await layers.ready(modFolder, underPatch: underPatch);
    final leftOff = ready.turnBackOn && !turnedOff && !await activation.isActive(modName);
    if (ready.failure == LayersNotReady.sidecar && (turnedOff || leftOff)) {
      await activation.activate(modName);
      return (ready: ready, turnedOff: false, mended: mended, broken: null);
    }
    if (ready.failure == LayersNotReady.reorderLeft && turnedOff) {
      _log.warning('mod left off, a reorder that stopped part-way could not be finished', fields: {'mod': modName});
    }
    return (ready: ready, turnedOff: turnedOff || leftOff, mended: mended, broken: null);
  }

  /// The failure a write reports when [LayerRecords.ready] stopped it. A record that cannot be brought into line is a
  /// sidecar that cannot be written, so no snapshot could be filed either.
  static UpdateApplyFailure _notReady(LayersNotReady failure) => switch (failure) {
        LayersNotReady.sidecar => UpdateApplyFailure.snapshot,
        LayersNotReady.reorderLeft => UpdateApplyFailure.reorderLeft,
        LayersNotReady.broken => UpdateApplyFailure.copy,
      };

  /// The failure of a write whose record could not be saved afterwards, or null. Asked before the mod is turned off or
  /// any file changes: files under a record naming another version would be offered the same update again, and a patch's
  /// could not be taken out right.
  Future<UpdateApplyResult?> _recordBlocked(Directory modFolder) async {
    final blocked = await sidecars.checkWritable(modFolder.path);
    if (blocked == null) return null;
    return UpdateApplyResult.failed(
      blocked.diskFull ? UpdateApplyFailure.diskFull : UpdateApplyFailure.recordBlocked,
      error: '${blocked.error}',
    );
  }

  /// Reads and writes the folder's own sidecar, for [_recordBlocked].
  final ModMetadataService sidecars;

  /// The mod folder's identity, which is what its snapshots are filed under.
  ///
  /// A field for the same reason [store] is: the one place that decides where a
  /// mod's history lives stays [ModUid] rather than being spelled out here. It
  /// reads and writes the folder's own sidecar and needs no config, so it is a
  /// default rather than an injected dependency.
  final ModUid uids;

  /// Each layer's own version of the files it shares with another, kept inside the mod folder.
  ///
  /// A field so the one place that decides where those copies live stays [LayerStore] rather than being spelled out
  /// here, and a seam for a test that refuses its renames.
  final LayerStore store;

  /// The record every write that moves files plans against, made ready before its snapshot, as [uids] is.
  final LayerRecords layers;

  final IniParserService _iniParser = IniParserService();

  /// Everything that can be known **before** anything is written.
  ///
  /// Deliberately a separate step: the user is shown a patch warning and a layout mismatch *before* consenting,
  /// and neither can be raised after the wipe has started.
  Future<UpdatePreview> preview({
    required Directory modFolder,
    required List<String> incomingFolders,
    ModIngest? ingest,
  }) async {
    final byName = {
      for (final folder in incomingFolders) path.basename(folder): folder,
    };
    final layout = planUpdateLayout(
      ingest: ingest,
      incomingFolders: byName.keys.toList(),
    );
    if (!layout.canProceed) {
      return UpdatePreview(layout: layout, sources: const {});
    }
    return _previewOf(layout, byName);
  }

  /// The preview of folders the user **dropped**, where nothing is replayed: the mapping is what the review settled.
  ///
  /// [folders] maps each source folder to the subfolder of the mod it goes into, empty for the mod folder itself.
  /// One folder is the mod; several combined into one mod each take a subfolder named after them, as a combined
  /// install lays them (`docs/importing-mods.md` §5).
  ///
  /// Folders with the same name, dropped from different places, each keep their files: the later ones take a free
  /// `Name (2)`, `Name (3)`, as the source and as the subfolder.
  Future<UpdatePreview> previewDropped(Map<String, String> folders) {
    final sourceNames = <String>{};
    final subfolders = <String>{};
    String free(Set<String> taken, String name) {
      var candidate = name;
      for (var n = 2; !taken.add(candidate.toLowerCase()); n++) {
        candidate = '$name ($n)';
      }
      return candidate;
    }

    final byName = <String, String>{};
    final mappings = <UpdateFolderMapping>[];
    for (final entry in folders.entries) {
      final source = free(sourceNames, path.basename(entry.key));
      byName[source] = entry.key;
      mappings.add(
        UpdateFolderMapping(source: source, targetSubPath: entry.value.isEmpty ? '' : free(subfolders, entry.value)),
      );
    }
    return _previewOf(UpdateLayout(mappings: mappings), byName);
  }

  Future<UpdatePreview> _previewOf(UpdateLayout layout, Map<String, String> byName) async {
    // What the download would lay down, expressed relative to the **mod folder
    // root** — so a combined install's subfolder prefixes are applied once,
    // here, and every rule downstream compares like with like.
    var incoming = FolderContents.empty;
    final sources = <UpdateFolderMapping, String>{};
    for (final mapping in layout.mappings) {
      final source = byName[mapping.source]!;
      sources[mapping] = source;
      final contents = await readFolderContents(Directory(source));
      incoming = incoming.merge(contents.underPrefix(mapping.targetSubPath));
    }

    return UpdatePreview(
      layout: layout,
      sources: sources,
      incoming: incoming,
      // Does the *download* stand on its own? A patch-shaped one proves the
      // folder it is going into is mixed, which is the only signal available for
      // that with no recorded file list and no extra request.
      patch: assessPatchShape(
        references: incoming.references,
        files: incoming.files,
        directories: incoming.directories,
        hasIni: incoming.hasIni,
      ),
    );
  }

  /// Carries out an update the user has consented to.
  ///
  /// Order is the design: deactivate (handles), snapshot (the only way back), wipe, copy, reactivate.
  /// A failure at any step past the snapshot leaves a folder the user can roll back, which is the whole reason the snapshot is unconditional.
  Future<UpdateApplyResult> apply({
    required String modName,
    required Directory modFolder,
    required UpdatePreview preview,
    String? previousVersion,
    String? previousVersionLabel,
    void Function(UpdateWriteStep step)? onStep,
  }) =>
      _write(
        modName: modName,
        modFolder: modFolder,
        preview: preview,
        previousVersion: previousVersion,
        previousVersionLabel: previousVersionLabel,
        patchFiles: const <String>[],
        onStep: onStep,
      );

  /// Writes a new **base** into a folder that also holds a patch, in the order
  /// that makes the patch survive it: **base first, then the patch back on top.**
  ///
  /// The same operation as [apply] — deactivate, snapshot, wipe, copy, reactivate
  /// — with one step after the copy, and it is the same method underneath so the
  /// two can never come to disagree about the order.
  ///
  /// **Why the patch goes back by placement rather than by path.** The base
  /// decides where files live. A patch shipping `Body.dds` at its root, put
  /// back into a mod that keeps `Textures/Body.dds`, leaves both — and the
  /// `.ini` loads the base's. Nothing is missing, nothing errors, the folder
  /// looks complete and the patch does nothing. So the patch's files are placed
  /// back by basename (`patch_placement.dart`).
  ///
  /// **The snapshot is the aside.** The wipe takes the patch's files with
  /// everything else, and they are read back from the full copy taken before
  /// anything was touched rather than from a second temporary place that could
  /// itself be lost.
  ///
  /// [patchFiles] is the folder's recorded patch paths (`ingest.patch_files`), in
  /// on-disk spelling. Empty means nothing is known to be the patch, and this
  /// degrades to exactly [apply] — the caller is the one that has to have told the
  /// user that.
  /// The layers' stores follow the put-back ([_putPatchBack]), read from the record as it is on disk at the write.
  /// [baseUnder] is the uid of a base going in under a folder whose record names none (`docs/applying-updates.md` §6), the one the record written after the files gives it.
  /// It is decided once, from the record read here: one of more than one layer already has its base and is refused ([UpdateApplyFailure.baseUnderRefused]) with nothing changed, and a write that goes ahead says so in [UpdateApplyResult.baseUnder].
  /// A one-layer folder whose layer is of the base's page goes ahead: that layer becomes the patch above the base, two layers of one page (`docs/origin-tracking.md` §10).
  /// Null for a base the record already holds.
  /// [onStep] is told which part of the write is starting, see [UpdateWriteStep].
  Future<UpdateApplyResult> applyBaseThenPatch({
    required String modName,
    required Directory modFolder,
    required UpdatePreview preview,
    required Iterable<String> patchFiles,
    String? previousVersion,
    String? previousVersionLabel,
    String? baseUnder,
    void Function(UpdateWriteStep step)? onStep,
  }) =>
      _write(
        modName: modName,
        modFolder: modFolder,
        preview: preview,
        previousVersion: previousVersion,
        previousVersionLabel: previousVersionLabel,
        patchFiles: patchFiles,
        baseUnder: baseUnder,
        onStep: onStep,
      );

  Future<UpdateApplyResult> _write({
    required String modName,
    required Directory modFolder,
    required UpdatePreview preview,
    required Iterable<String> patchFiles,
    String? previousVersion,
    String? previousVersionLabel,
    String? baseUnder,
    void Function(UpdateWriteStep step)? onStep,
  }) async {
    if (!preview.layout.canProceed) {
      return UpdateApplyResult.failed(UpdateApplyFailure.layout);
    }
    if (!await modFolder.exists()) {
      return UpdateApplyResult.failed(UpdateApplyFailure.modMissing);
    }
    // Before anything else, since a broken mod's repair changes the folder too.
    for (final source in preview.sources.values) {
      if (await foldersOverlap(source, modFolder.path)) return UpdateApplyResult.failed(UpdateApplyFailure.sourceInMod);
    }
    if (await _recordBlocked(modFolder) case final blocked?) return blocked;
    final (:ready, :turnedOff, mended: _, :broken) = await readyLayers(modName, modFolder);
    if (broken != null) return broken;
    if (ready.failure case final failure?) return UpdateApplyResult.failed(_notReady(failure));

    // The one decision both the put-back and the record after the files follow. A deeper stack already has its base,
    // so the base's files would be kept under a uid no layer is given. One layer of the base's page is not that base:
    // the caller refused the very file it holds, and the record inserts the base under it as a layer of its own.
    final origin = ready.origin;
    if (baseUnder != null && origin != null && origin.downloads.length > 1) {
      await _reactivate(modName, wasActive: turnedOff, onStep: onStep);
      return UpdateApplyResult.failed(UpdateApplyFailure.baseUnderRefused);
    }
    final under = baseUnder;

    // **Resolved before the folder is touched at all**, because a placement that
    // cannot be settled has to stop this *now*: past the wipe below there is a
    // folder with the patch gone and nowhere to put it back. Judged against what
    // the copy lays down and nothing else, since that is all the folder will
    // hold by then.
    final recorded = patchFiles.toList();
    final placement = placementOverBase(preview, recorded);
    if (placement.needsChoice) {
      await _reactivate(modName, wasActive: turnedOff, onStep: onStep);
      return UpdateApplyResult.failed(UpdateApplyFailure.layout);
    }

    final wasActive = turnedOff || await activation.isActive(modName);
    if (wasActive && !turnedOff) await activation.deactivate(modName);

    _report(onStep, UpdateWriteStep.savingSnapshot);
    final attempt = await _snapshot(
      modName: modName,
      modFolder: modFolder,
      reason: SnapshotReason.beforeUpdate,
      version: previousVersion,
      versionLabel: previousVersionLabel,
    );
    final snapshot = attempt.snapshot;
    if (snapshot == null) {
      // No snapshot, no write. There is no other way back from an overwrite, so
      // proceeding here would trade a recoverable failure for an unrecoverable
      // one.
      await _reactivate(modName, wasActive: wasActive, onStep: onStep);
      return UpdateApplyResult.failed(UpdateApplyFailure.snapshot, snapshotNoRoom: attempt.noRoom);
    }
    await store.discardUnnamed(modFolder, _uidsOf(ready.origin));

    // Read *before* the copy: after it, the folder's keybinds are the new
    // version's. This is the whole of what survived the rejected "re-apply the
    // user's .ini edits" idea — a read-only record of what the keys were, with
    // no matching, no conflict logic and no write path.
    final keybindsBefore = await _keybindsIn(
      Directory(path.join(snapshot.directory.path, 'files')),
      modName,
    );

    // Read once before the wipe: it is what names the patch's files as they are
    // spelled on disk, and what the old files are counted against afterwards.
    final before = await readFolderContents(modFolder);
    final aside = _findPatch(before, recorded);

    final written = <InstalledFile>[];
    final Map<String, InstalledFile> placedFrom;
    _report(onStep, UpdateWriteStep.replacingFiles);
    try {
      await _wipe(modFolder);
      _log.info('cleared the folder for the new version',
          fields: {'mod': modName, 'files': before.files.length});
      written.addAll(await copyByLayout(preview, modFolder));
      placedFrom = await _putPatchBack(
        modFolder: modFolder,
        snapshot: snapshot,
        aside: aside,
        placement: placement,
        origin: ready.origin,
        baseUnder: under,
      );
    } catch (e) {
      return _rollBack(modName, modFolder, snapshot, wasActive: wasActive, onStep: onStep, error: e);
    }
    final placed = placedFrom.values.toList();
    final reactivated = await _reactivate(modName, wasActive: wasActive, onStep: onStep);

    // What the wipe took that nothing wrote again: a report, not a decision.
    // The patch's files count as kept under the path they *left*, since where
    // they came back is the new layout's business, not the old version's.
    final kept = {
      for (final file in written) normalizeIniPath(file.path),
      ...aside.taken.keys,
    };
    final droppedFiles = [
      for (final file in before.files)
        if (!kept.contains(file)) before.onDisk(file),
    ];

    return UpdateApplyResult(
      snapshot: snapshot,
      filesWritten: written.length + placed.length,
      writtenFiles: written,
      droppedFiles: droppedFiles,
      patchFiles: [for (final file in placed) file.path],
      placedPatchFiles: placed,
      placedFrom: placedFrom,
      missingPatchFiles: aside.missing,
      // A **diff**, computed after the copy. Reporting every keybind the mod
      // used to have is unreadable and appears whether anything moved or not;
      // reporting only what differs makes the section self-explanatory, and
      // makes it vanish in the common case where the author changed nothing.
      keybindChanges: keybindChanges(
        before: keybindsBefore,
        after: await _keybindsIn(modFolder, modName),
      ),
      reactivated: reactivated,
      baseUnder: under,
    );
  }

  /// Puts [modFolder] back to [snapshot], taken just before the write that broke with [error], and says how that went.
  ///
  /// With every old file back the mod is on or off as it was ([UpdateApplyFailure.rolledBack]). Otherwise it stays off,
  /// since the game would load part of each version ([UpdateApplyFailure.copy]).
  Future<UpdateApplyResult> _rollBack(
    String modName,
    Directory modFolder,
    ModSnapshot snapshot, {
    required bool wasActive,
    required void Function(UpdateWriteStep step)? onStep,
    required Object error,
  }) async {
    _log.error('write failed, putting the old files back', error: error, fields: {'mod': modName});
    if (await _finishRollBack((snapshot: snapshot, wasOn: wasActive), modName, modFolder) case final failed?) return failed;
    _log.info('old files put back', fields: {'mod': modName});
    // The folder is the snapshot again. Kept, each failed try would push an older version out of the ones kept.
    await snapshots.delete(snapshot);
    return UpdateApplyResult.failed(
      UpdateApplyFailure.rolledBack,
      error: '$error',
      stop: writeStopOf(error),
      reactivated: await _reactivate(modName, wasActive: wasActive, onStep: onStep),
    );
  }

  /// Puts the old files of a mod left [broken] back, the mod being off. Null when they are, else the failure to give: the
  /// folder is remembered as broken, for the next Restore or write to finish.
  Future<UpdateApplyResult?> _finishRollBack(BrokenState broken, String modName, Directory modFolder) async {
    final (:snapshot, :wasOn) = broken;
    final error = await snapshots.putBack(snapshot, modFolder);
    if (error == null) {
      await snapshots.clearBroken(snapshot);
      return null;
    }
    _log.error('old files not all put back, the mod is left off', error: error, fields: {'mod': modName});
    await snapshots.markBroken(snapshot, modFolder, wasOn: wasOn);
    return UpdateApplyResult.failed(
      UpdateApplyFailure.copy,
      snapshot: snapshot,
      error: '$error',
      stop: writeStopOf(error),
    );
  }

  /// [SnapshotService.brokenState] of the mod now in [modFolder].
  Future<BrokenState?> _brokenState(Directory modFolder) async {
    final uid = await uids.read(modFolder);
    return uid == null ? null : snapshots.brokenState(uid, modFolder);
  }

  /// Which of the recorded patch files the folder holds, spelled as they are on
  /// disk, which is where to read them back from inside the snapshot.
  ///
  /// A recorded file that is no longer there is **named, not restored** — the
  /// record says what the app wrote, and the user having deleted one since is
  /// an edit rather than damage.
  _PatchAside _findPatch(FolderContents before, List<String> patchFiles) {
    if (patchFiles.isEmpty) return const _PatchAside();
    final taken = <String, String>{};
    final missing = <String>[];
    for (final recorded in patchFiles) {
      final key = normalizeIniPath(recorded);
      if (before.files.contains(key)) {
        taken[key] = before.onDisk(key);
      } else {
        missing.add(recorded);
      }
    }
    return _PatchAside(taken: taken, missing: missing);
  }

  /// Deletes everything in the folder except the sidecar.
  ///
  /// **Nothing is decided here**, which is the point: the old version, a file
  /// the user merged in by hand and a patch the record names all go, and the
  /// snapshot taken just before is what holds them. The folder itself stays, so
  /// its name, its active link and its `config.json` keys are never in question.
  Future<void> _wipe(Directory modFolder) async {
    final entries = await modFolder.list(followLinks: false).toList();
    for (final entity in entries) {
      if (_isSidecar(path.basename(entity.path))) continue;
      await entity.delete(recursive: true);
    }
  }

  /// Copies the patch back out of the snapshot, onto the base's layout.
  ///
  /// Returns where each file now is, sized and marked, for the caller to record
  /// — the paths are frequently not the ones it started from. A file that can't go back throws, and the whole write is
  /// put back: a mod with half its patch is not the version the user had, nor the one they asked for.
  ///
  /// **The stores follow the new base** (`docs/applying-updates.md` §6). Only the base's store is emptied, since it
  /// held the old base's files, which the snapshot has; where the new base wrote a file at a path a patch records, that
  /// file is renamed into the base's store before the patch's goes back over it, so a Take out later gives back the
  /// version of the mod that is in the folder now. Each patch's own copies stay: they do not depend on the base. Where
  /// the new layout moves a path, the copies other patches hold of it follow, and where the patch's file was already
  /// gone, they go. Each path's role is set against the new base, the same for every layer recording it.
  ///
  /// With [baseUnder], the base goes in under the whole stack: its files are kept under that uid, every layer recorded
  /// counts as a patch above it, and no store is emptied, since none is the new base's yet and the bottom layer's
  /// belongs to what becomes a patch.
  Future<Map<String, InstalledFile>> _putPatchBack({
    required Directory modFolder,
    required ModSnapshot snapshot,
    required _PatchAside aside,
    required PatchPlacement placement,
    required ModOrigin? origin,
    required String? baseUnder,
  }) async {
    final stack = origin == null ? const <LayerView>[] : LayerFacts.of(origin)?.stack ?? const <LayerView>[];
    final base = baseUnder ?? (stack.isEmpty ? null : stack.first.uid);
    if (baseUnder == null && base != null) await store.discardLayer(modFolder, base);
    if (aside.taken.isEmpty && aside.missing.isEmpty) {
      return const <String, InstalledFile>{};
    }

    // The patches recording [key], bottom first; the last is the one whose file is put back.
    List<String> recordersOf(String key) => [
          for (final layer in baseUnder == null ? stack.skip(1) : stack)
            if (layer.files.containsKey(key)) layer.uid,
        ];

    final source = Directory(path.join(snapshot.directory.path, 'files'));
    final after = await readFolderContents(modFolder);
    final placed = <String, InstalledFile>{};
    for (final entry in aside.taken.entries) {
      final target = placement.mapping[entry.key] ?? entry.key;
      final onDisk = spellingOver(after, target, entry.value);
      // The new base may not ship the file this patch replaced in the old one, which is what the role answers.
      final over = await placeFileOver(
        store: store,
        modFolder: modFolder,
        source: File(path.join(source.path, entry.value)),
        onDisk: onDisk,
        keepUnder: base,
      );
      placed[entry.key] = over.file;
      if (onDisk != entry.value) {
        final recorders = recordersOf(entry.key);
        for (final uid in recorders.take(recorders.isEmpty ? 0 : recorders.length - 1)) {
          await store.rename(modFolder: modFolder, uid: uid, from: entry.value, to: onDisk);
        }
      }
    }
    // No patch's file is at these paths any more, so no layer's copy of one is wanted.
    for (final missing in aside.missing) {
      for (final uid in recordersOf(normalizeIniPath(missing))) {
        await store.drop(modFolder: modFolder, uid: uid, relativePath: missing);
      }
    }
    return placed;
  }

  /// Writes a **patch** into a mod folder that already works.
  ///
  /// The same operation as [apply] and deliberately the same order — deactivate,
  /// snapshot, copy, reactivate — because it carries the same risk: it writes
  /// over a live folder and the snapshot is the only way back. What differs is
  /// only the copy. An update replaces whole folders by layout; a patch replaces
  /// **individual files, each where the target already keeps that name**
  /// (`patch_placement.dart`), because the two downloads are by different
  /// authors and nothing makes their layouts agree.
  ///
  /// [placement] must be settled — a caller passing one that still
  /// [PatchPlacement.needsChoice] gets nothing written, since the alternative is
  /// guessing which of two variant subfolders the user runs.
  ///
  /// The **wrapper problem solves itself here**: what is copied is the contents
  /// of [source], never [source] itself, so an extraction folder invented for a
  /// rootless archive cannot end up nested inside the target — which would leave
  /// a second live `.ini` whose paths resolve beside itself.
  /// [layer] names the layer this is an **update** to, which keeps its uid and its place; null puts the files on top as
  /// a new layer, with a uid of its own ([UpdateApplyResult.layerUid]), whatever page it is from. Each file goes where
  /// the planner puts it (`planPlacement`): into the layer's own store where a layer above records the path, else onto
  /// disk, the file there first kept under the layer it belongs to. What the layer recorded and the new version does not
  /// place comes out the way Take out takes it, except a file the new version's `.ini` still names, and what stays is
  /// kept in [UpdateApplyResult.writtenFiles], the layer's whole new record.
  /// [onStep] is told which part of the write is starting, see [UpdateWriteStep].
  Future<UpdateApplyResult> applyPatchInto({
    required String modName,
    required Directory modFolder,
    required Directory source,
    required FolderContents incoming,
    required FolderContents existing,
    required PatchPlacement placement,
    DownloadKey? layer,
    void Function(UpdateWriteStep step)? onStep,
  }) async {
    if (placement.needsChoice) {
      return UpdateApplyResult.failed(UpdateApplyFailure.layout);
    }
    if (!await modFolder.exists()) {
      return UpdateApplyResult.failed(UpdateApplyFailure.modMissing);
    }
    if (await _recordBlocked(modFolder) case final blocked?) return blocked;
    // A new layer needs one under it to keep what it writes over under, so a folder with none gains an unnamed base.
    final (:ready, :turnedOff, :mended, :broken) = await readyLayers(modName, modFolder, underPatch: layer == null);
    if (broken != null) return broken;
    if (ready.failure case final failure?) return UpdateApplyResult.failed(_notReady(failure));
    final origin = ready.origin ?? const ModOrigin(provenance: OriginProvenance.importedFolder);
    final own = layer == null ? null : origin.downloadOf(layer);
    // An update to a layer the record no longer has, or one its key cannot tell from another patch of its page, writes
    // nothing: guessing would put the new version over another layer's files.
    if (layer != null && (own?.uid == null || origin.namesTwoLayers(layer))) {
      await _reactivate(modName, wasActive: turnedOff, onStep: onStep);
      return UpdateApplyResult.failed(UpdateApplyFailure.layout, error: 'the layer to update is not one layer of the record');
    }
    if (mended) {
      existing = await readFolderContents(modFolder);
      placement = resolvePatchPlacement(
        incoming: incoming.files,
        target: existing.files,
        own: {for (final file in own?.files ?? const <InstalledFile>[]) normalizeIniPath(file.path)},
      );
      if (placement.needsChoice) {
        await _reactivate(modName, wasActive: turnedOff, onStep: onStep);
        return UpdateApplyResult.failed(UpdateApplyFailure.layout);
      }
    }
    final uid = own?.uid ?? newLayerUid({for (final download in origin.downloads) ?download.uid});

    final wasActive = turnedOff || await activation.isActive(modName);
    if (wasActive && !turnedOff) await activation.deactivate(modName);

    _report(onStep, UpdateWriteStep.savingSnapshot);
    final attempt = await _snapshot(
      modName: modName,
      modFolder: modFolder,
      reason: SnapshotReason.beforeUpdate,
    );
    final snapshot = attempt.snapshot;
    if (snapshot == null) {
      // No snapshot, no write — the same trade [apply] refuses to make.
      await _reactivate(modName, wasActive: wasActive, onStep: onStep);
      return UpdateApplyResult.failed(UpdateApplyFailure.snapshot, snapshotNoRoom: attempt.noRoom);
    }

    final keybindsBefore = await _keybindsIn(
      Directory(path.join(snapshot.directory.path, 'files')),
      modName,
    );

    await store.discardUnnamed(modFolder, _uidsOf(origin)..add(uid));
    final read = await store.readFolder(modFolder);
    if (read == null) {
      await _reactivate(modName, wasActive: wasActive, onStep: onStep);
      return UpdateApplyResult.failed(UpdateApplyFailure.unreadable, snapshot: snapshot);
    }
    final onDisk = read.onDisk;
    final facts = LayerFacts.ofFolder(origin, read) ?? LayerFacts(stack: const [], onDisk: onDisk);
    // Each incoming file by the normalised path it goes to, read from its spelling in the archive.
    final sources = <String, String>{};
    final targets = <String>[];
    for (final entry in placement.mapping.entries) {
      if (_isSidecar(entry.key)) continue;
      // Real on-disk spelling on both sides. The placement is computed over
      // normalised paths so that a case-insensitive loader's `Body.dds` and
      // `body.dds` are one file; the copy needs what is actually there.
      final from = incoming.actualPaths[entry.key] ?? entry.key;
      // **A file that replaces nothing keeps the name its author gave it.**
      // The normalised key is lower-cased, so falling back to it would write
      // `glow.dds` where the archive shipped `Glow.dds`, and record that as
      // the on-disk name every removal afterwards works from.
      final to = existing.actualPaths[entry.value] ?? (entry.value == entry.key ? from : entry.value);
      sources[normalizeIniPath(to)] = from;
      targets.add(to);
    }
    // **Worked out from the record and the placement, not from the folder.**
    final dropped = planDroppedFiles(
      recorded: own?.files ?? const <InstalledFile>[],
      incoming: sources.keys.toSet(),
      onDisk: onDisk.files,
      // Lifted onto the folder's layout, because the patch's `.ini` names paths
      // in the *patch author's* layout and the placement is what reconciles the
      // two.
      incomingReferences: {
        for (final reference in incoming.references.paths)
          placement.mapping[reference] ?? reference,
      },
    );
    final plan = planPlacement(facts, uid, targets, dropped: dropped.takeOut);

    final placed = <InstalledFile>[];
    final restored = <String>[];
    final deleted = <String>[];
    // Dropped paths whose file is still the layer's: they stay in its record.
    final stays = <String>{
      for (final path in [...dropped.stillNeeded, ...plan.unrecoverable]) normalizeIniPath(path),
    };
    _report(onStep, UpdateWriteStep.replacingFiles);
    try {
      for (final move in plan.moves) {
        final relative = move.path;
        final key = normalizeIniPath(relative);
        switch (move) {
          // Best-effort: a copy that could not be kept loses the cheap way back, not the write, and every plan asks
          // the stores what they hold rather than trusting the record.
          case Keep():
            await store.keep(modFolder: modFolder, uid: move.uid!, relativePath: relative);
          case Put():
            final from = File(path.join(source.path, sources[key]!));
            await store.put(modFolder: modFolder, uid: move.uid!, relativePath: relative, source: from);
            placed.add(InstalledFile(path: relative, bytes: await _fileSize(from), role: _roleAt(facts, key)));
          case Write():
            final target = File(path.join(modFolder.path, relative));
            await target.parent.create(recursive: true);
            final copied = await copyKeepingTime(File(path.join(source.path, sources[key]!)), target.path);
            placed.add(InstalledFile(path: relative, bytes: await _fileSize(copied), role: _roleAt(facts, key)));
          case Raise():
            if (await store.raise(modFolder: modFolder, uid: move.uid!, relativePath: relative)) {
              restored.add(relative);
            } else {
              stays.add(key);
            }
          case Delete():
            if (await _deleteFile(modFolder, relative)) {
              deleted.add(relative);
            } else {
              stays.add(key);
            }
          case Drop():
            await store.drop(modFolder: modFolder, uid: move.uid!, relativePath: relative);
          case Stash():
            break;
        }
      }
    } catch (e) {
      return _rollBack(modName, modFolder, snapshot, wasActive: wasActive, onStep: onStep, error: e);
    }

    await _pruneEmptyParents(modFolder, _parentsOf(deleted));

    final reactivated = await _reactivate(modName, wasActive: wasActive, onStep: onStep);

    return UpdateApplyResult(
      snapshot: snapshot,
      filesWritten: placed.length,
      droppedFiles: deleted,
      restoredFiles: restored,
      // Where the patch now is, for the caller to record — the paths are the
      // *target's*, not the ones the archive shipped, and that is the point.
      patchFiles: [for (final file in placed) file.path],
      // A dropped path left in place stays recorded, so the folder never holds a file no layer accounts for.
      writtenFiles: [
        ...placed,
        for (final file in own?.files ?? const <InstalledFile>[])
          if (stays.contains(normalizeIniPath(file.path))) file,
      ],
      layerUid: uid,
      keybindChanges: keybindChanges(
        before: keybindsBefore,
        after: await _keybindsIn(modFolder, modName),
      ),
      reactivated: reactivated,
    );
  }

  /// The role a layer placed at [key] records: that of the patches already there, else whether a file was.
  static InstalledFileRole _roleAt(LayerFacts facts, String key) =>
      roleAt(facts.stack, key, occupied: facts.onDisk.files.contains(key));

  /// Deletes one file of the mod; false when it is there and could not be deleted.
  Future<bool> _deleteFile(Directory modFolder, String relative) async {
    try {
      final file = File(path.joinAll([modFolder.path, ...relative.split('/')]));
      if (await file.exists()) await file.delete();
      _files.debug('deleted a layer\'s file', fields: {'mod': modFolder.path, 'file': relative});
      return true;
    } catch (e) {
      _log.warning('could not remove a layer\'s file', error: e, fields: {'file': relative, 'phase': 'remove'});
      return false;
    }
  }

  /// **Takes a patch back out**, putting the mod's own files back under it.
  ///
  /// The same order as every other write in this file — deactivate, snapshot,
  /// change, reactivate — and for the same reason: it writes over a folder the
  /// user is using, so **no snapshot means no write**. The patch store is the
  /// cheap, permanent route back; the snapshot is what covers this operation
  /// itself going wrong halfway.
  ///
  /// It plans against the record and the stores as they are once the snapshot is taken (`planTakeOut`), so what
  /// changed since the confirmation was worked out is planned for, and a recorded file that is gone is left alone.
  /// [patch] is found in that record by its uid.
  ///
  /// **Copies come back before anything is deleted.** Both orders leave the same folder when every step works; this
  /// one is better when they do not, because a copy that could not come back leaves the patch's file in place —
  /// recoverable — while a delete that runs first and a copy that then fails to come back leaves a hole. A copy comes
  /// back by a rename out of its store, so one that fails is still held.
  ///
  /// The patch's store goes after the moves, with any other store no layer of the record names, whatever failed: a copy
  /// that could not come back is still in the lower layer's store. A patch the record no longer has is refused before
  /// the snapshot ([PatchRemovalResult.layerGone]). The registry is the **caller's** to rewrite: this owns the files,
  /// not the sidecar.
  Future<PatchRemovalResult> removePatch({
    required String modName,
    required Directory modFolder,
    required ModDownload patch,
  }) async {
    if (!await modFolder.exists()) {
      return const PatchRemovalResult(failure: UpdateApplyFailure.modMissing);
    }
    // The patch leaves the record after its files, so a record that can't be saved stops it before any is moved.
    if (await _recordBlocked(modFolder) case final blocked?) return PatchRemovalResult(failure: blocked.failure);
    final (:ready, :turnedOff, mended: _, broken: _) = await readyLayers(modName, modFolder);
    if (ready.failure case final failure?) return PatchRemovalResult(failure: _notReady(failure));
    final origin = ready.origin;
    final uid = origin == null ? null : layerIn(origin, patch)?.uid;
    if (origin == null || uid == null) {
      if (turnedOff) await activation.activate(modName);
      return const PatchRemovalResult.layerGone();
    }

    final wasActive = turnedOff || await activation.isActive(modName);
    if (wasActive && !turnedOff) await activation.deactivate(modName);

    final attempt = await _snapshot(
      modName: modName,
      modFolder: modFolder,
      reason: SnapshotReason.beforePatchRemoval,
    );
    final snapshot = attempt.snapshot;
    if (snapshot == null) {
      if (wasActive) await activation.activate(modName);
      return PatchRemovalResult(failure: UpdateApplyFailure.snapshot, snapshotNoRoom: attempt.noRoom);
    }

    final restored = <String>[];
    final deleted = <String>[];
    final failed = <String>[];

    final read = await store.readFolder(modFolder);
    if (read == null) {
      if (wasActive) await activation.activate(modName);
      return PatchRemovalResult(failure: UpdateApplyFailure.unreadable, snapshot: snapshot);
    }
    final facts = LayerFacts.ofFolder(origin, read);
    final plan = facts == null ? LayerMovePlan.nothing : planTakeOut(facts, uid);
    for (final move in plan.moves) {
      final relative = move.path;
      switch (move) {
        case Raise():
          final ok = await store.raise(modFolder: modFolder, uid: move.uid!, relativePath: relative);
          (ok ? restored : failed).add(relative);
        case Delete():
          (await _deleteFile(modFolder, relative) ? deleted : failed).add(relative);
        case Keep() || Stash() || Put() || Write() || Drop():
          break;
      }
    }
    await _pruneEmptyParents(modFolder, _parentsOf(deleted));

    // The record goes whatever failed, and a copy that could not come back is still in the lower layer's store, so the
    // patch's own store has nothing left to give.
    await store.discardUnnamed(modFolder, _uidsOf(origin)..remove(uid));

    final reactivated = wasActive && await activation.activate(modName);

    return PatchRemovalResult(
      snapshot: snapshot,
      restored: restored,
      deleted: deleted,
      failed: failed,
      reactivated: reactivated,
    );
  }

  /// **Moves the files of a reorder**, [plan] from `planReorder`, then writes the record through [record].
  ///
  /// The one write here with no snapshot: each path's old top's file is renamed into its store and the new top's renamed
  /// out of its store, so nothing is destroyed and dragging back undoes it (`docs/applying-updates.md` §5). The mod is
  /// turned off for it and back on after, [turnedOff] when [readyLayers] already did. A journal written before the first
  /// rename says what is moving; a rename that fails, or a record that is not written, puts back every path already
  /// moved, and the journal goes once the record is written or everything is back. A path that could not be put back
  /// leaves the journal for the next write's `LayerRecords.ready`, and the mod off until that write finishes it and turns
  /// the mod back on if it was on.
  Future<LayerMoveResult> moveLayers({
    required String modName,
    required Directory modFolder,
    required LayerMovePlan plan,
    required Future<OriginWriteResult> Function() record,
    bool turnedOff = false,
  }) async {
    final pairs = [
      for (final swap in plan.swaps)
        for (final path in swap.paths) (path: path, from: swap.was, to: swap.now),
    ];
    final wasActive = turnedOff || await activation.isActive(modName);
    if (wasActive && !turnedOff) await activation.deactivate(modName);

    if (!await store.writeJournal(modFolder, LayerJournal(pairs: pairs, wasOn: wasActive))) {
      await _reactivate(modName, wasActive: wasActive, onStep: null);
      return const LayerMoveResult(moveFailed: true);
    }

    final moved = <({String path, String from, String to})>[];
    var failed = false;
    for (final pair in pairs) {
      if (!await store.stash(modFolder: modFolder, uid: pair.from, relativePath: pair.path)) {
        failed = true;
        break;
      }
      // Stashed and not yet raised is a state `putBack` undoes too, so the pair counts from here.
      moved.add(pair);
      if (!await store.raise(modFolder: modFolder, uid: pair.to, relativePath: pair.path)) {
        failed = true;
        break;
      }
    }

    OriginWriteResult? written;
    if (!failed) {
      try {
        written = await record();
      } catch (e) {
        _log.warning('the record of a reorder could not be written', error: e, fields: {'mod': modName});
        written = OriginWriteResult.writeFailed;
      }
    }
    var notPutBack = 0;
    if (failed || written != OriginWriteResult.written) {
      for (final pair in moved.reversed) {
        if (!await store.putBack(modFolder: modFolder, relativePath: pair.path, was: pair.from, now: pair.to)) {
          notPutBack++;
        }
      }
    }
    if (notPutBack > 0) {
      // Left off: the game would load the folder part in one order and part in the other.
      _log.warning('a reorder stopped part-way and left files it could not put back, the mod is left off',
          fields: {'mod': modName, 'files': notPutBack});
      return LayerMoveResult(record: written, moveFailed: failed, notPutBack: notPutBack);
    }
    await store.deleteJournal(modFolder);
    await _reactivate(modName, wasActive: wasActive, onStep: null);
    return LayerMoveResult(record: written, moveFailed: failed);
  }

  /// Puts a snapshot back over the mod folder.
  ///
  /// It **snapshots first**, so a rollback is itself undoable — a user who rolls
  /// back the wrong mod, or discovers the old version was the broken one, is one
  /// click from where they were. Files the folder holds and the snapshot does not are removed after the copy,
  /// so what is left is the saved version and nothing of the newer one.
  /// The sidecar comes back with the copy, so the record matches the restored files.
  ///
  /// A mod a write left broken is restored with no safety copy: the half-written folder is worth nothing. Its own
  /// snapshot finishes the rollback as it began. It is turned on again when it was on before that write. A restore that
  /// breaks leaves the mod broken in the same way, its safety copy being what it goes back to.
  Future<UpdateApplyResult> restore({
    required String modName,
    required Directory modFolder,
    required ModSnapshot snapshot,
  }) async {
    // Before the safety copy, so a refused restore takes none and prunes nothing.
    if (!await snapshots.isWhole(snapshot)) return UpdateApplyResult.failed(UpdateApplyFailure.copy);

    final wasActive = await activation.isActive(modName);
    if (wasActive) await activation.deactivate(modName);
    final broken = await _brokenState(modFolder);
    final turnOn = wasActive || (broken?.wasOn ?? false);
    final keptOff = turnOn && (staysOff?.call(modName) ?? false);

    if (broken != null && broken.snapshot.id == snapshot.id) {
      if (await _finishRollBack((snapshot: snapshot, wasOn: turnOn), modName, modFolder) case final failed?) return failed;
      final restored = await readFolderContents(modFolder);
      return UpdateApplyResult(
        snapshot: null,
        filesWritten: restored.files.length,
        keybindChanges: const [],
        reactivated: turnOn && await activation.activate(modName),
        keptOff: keptOff,
      );
    }

    ModSnapshot? safety;
    if (broken == null) {
      final attempt = await _snapshot(modName: modName, modFolder: modFolder, reason: SnapshotReason.beforeRestore);
      safety = attempt.snapshot;
      if (safety == null) {
        if (wasActive) await activation.activate(modName);
        return UpdateApplyResult.failed(UpdateApplyFailure.snapshot, snapshotNoRoom: attempt.noRoom);
      }
    }

    final saved = Directory(path.join(snapshot.directory.path, 'files'));
    final restoring = await readFolderContents(saved);

    if (await snapshots.restoreInto(snapshot, modFolder) case final error?) {
      // Broken from here on, and left off. The next try saves no copy of the half-restored folder, which could push out
      // the version it restores.
      await snapshots.markBroken(broken?.snapshot ?? safety!, modFolder, wasOn: turnOn);
      return UpdateApplyResult.failed(
        UpdateApplyFailure.copy,
        snapshot: safety,
        error: '$error',
        stop: writeStopOf(error),
      );
    }

    // The record came back with the copy, so the stores are made to name exactly what it names.
    await store.matchTo(modFolder, saved);
    final droppedFiles = await _removeDropped(modFolder: modFolder, saved: saved, restored: restoring);

    if (broken != null) await snapshots.clearBroken(broken.snapshot);
    final reactivated = turnOn && await activation.activate(modName);

    return UpdateApplyResult(
      snapshot: safety,
      keptOff: keptOff,
      filesWritten: restoring.files.length,
      droppedFiles: droppedFiles,
      keybindChanges: const [],
      reactivated: reactivated,
    );
  }

  /// Takes a snapshot, filed under the folder's **own identity** rather than
  /// its name — so a rename, in the app or in a file manager, leaves every
  /// rollback point reachable.
  ///
  /// **No identity, no snapshot, and therefore no write.** The uid is assigned here if the folder has never needed one, so a missing uid is a sidecar that cannot be written — a folder the copy about to follow would fail on anyway.
  /// The alternative is putting a snapshot somewhere nothing can ever find again, which is not a way back at all.
  Future<SnapshotAttempt> _snapshot({
    required String modName,
    required Directory modFolder,
    required SnapshotReason reason,
    String? version,
    String? versionLabel,
  }) async {
    final uid = await uids.ensure(modFolder);
    if (uid == null) return const SnapshotAttempt.failed();
    return snapshots.take(
      modName: modName,
      modUid: uid,
      modFolder: modFolder,
      reason: reason,
      version: version,
      versionLabel: versionLabel,
    );
  }

  /// Deletes the files of [modFolder] that [saved], the snapshot just copied over it, does not have, and the
  /// directories that held nothing else. [restored] is the walk of [saved].
  ///
  /// Files are told apart by their names on disk: one that differs from a saved file only in letter case is a leftover
  /// too, and the game would load both. On a disk that ignores case the two names are one file, the restored one, which
  /// stays.
  ///
  /// A path that cannot be deleted is logged and skipped: failing the restore over a leftover would be worse.
  Future<List<String>> _removeDropped({
    required Directory modFolder,
    required Directory saved,
    required FolderContents restored,
  }) async {
    final removed = <String>[];
    try {
      for (final entity in await modFolder.list(recursive: true, followLinks: false).toList()) {
        if (entity is! File) continue;
        final onDisk = path.relative(entity.path, from: modFolder.path);
        final relative = onDisk.replaceAll(r'\', '/');
        if (_isSidecar(relative)) continue;
        try {
          if (await File(path.join(saved.path, onDisk)).exists()) continue;
          final sameName = restored.actualPaths[normalizeIniPath(relative)];
          if (sameName != null && await FileSystemEntity.identical(entity.path, path.join(modFolder.path, sameName))) {
            continue;
          }
          await entity.delete();
          removed.add(relative);
        } catch (e) {
          _log.warning('could not remove a file the restored version does not have',
              error: e, fields: {'file': relative, 'phase': 'remove'});
        }
      }
    } catch (e) {
      _log.warning('could not look for files the restored version does not have',
          error: e, fields: {'dir': modFolder.path, 'phase': 'remove'});
    }
    await _pruneEmptyParents(modFolder, _parentsOf(removed));
    return removed;
  }

  /// The folders [paths], mod-folder-relative files, are in; the mod folder itself is not one.
  static Set<String> _parentsOf(Iterable<String> paths) => {
        for (final relative in paths)
          if (relative.contains('/')) relative.substring(0, relative.lastIndexOf('/')),
      };

  /// The uids of [origin]'s layers: the stores a write keeps.
  static Set<String> _uidsOf(ModOrigin? origin) => {
        for (final download in origin?.downloads ?? const <ModDownload>[]) ?download.uid,
      };

  /// Removes a directory a removal has just emptied, and its parents up to — but
  /// never including — the mod folder.
  ///
  /// The visible half of the removal: a version that dropped its whole
  /// `ShaderFixes/` otherwise leaves the folder behind, and a user looking at
  /// the mod cannot tell it is empty. **Only directories a removed file was in**,
  /// and only while they are empty, so nothing the user put there is at risk and
  /// an empty directory the app never touched is left alone.
  Future<void> _pruneEmptyParents(
    Directory modFolder,
    Set<String> parents,
  ) async {
    for (final parent in parents) {
      var segments = parent.split('/');
      while (segments.isNotEmpty) {
        final dir = Directory(path.joinAll([modFolder.path, ...segments]));
        try {
          if (!await dir.exists()) break;
          if (!await dir.list(followLinks: false).isEmpty) break;
          await dir.delete();
        } catch (e) {
          _log.debug('could not remove an emptied directory',
              fields: {'dir': segments.join('/'), 'reason': '$e'});
          break;
        }
        segments = segments.sublist(0, segments.length - 1);
      }
    }
  }

  Future<List<KeybindInfo>> _keybindsIn(Directory dir, String modName) async {
    try {
      final parsed = await _iniParser.parseCharacterDirectory(modName, dir.path);
      return parsed?.keybinds ?? const [];
    } catch (_) {
      return const [];
    }
  }
}

/// Zero rather than throwing: a size that could not be read is a weaker record of a file that copied successfully, and
/// failing the write over it would trade a working install for a missing one.
Future<int> _fileSize(File file) async {
  try {
    return await file.length();
  } catch (_) {
    return 0;
  }
}

/// The path a patch file going to [target] is written at over the folder [over]: the spelling the folder already has
/// for it, so it lands over that file whatever the case, or [arrived], the spelling it came in, where the folder has
/// none. [target] is a comparison key, lower-cased, so it is never a spelling itself.
String spellingOver(FolderContents over, String target, String arrived) =>
    over.files.contains(target) ? over.onDisk(target) : arrived;

/// Copies [source] to [onDisk] in [modFolder], keeping its times, with the file already there first kept in
/// [keepUnder]'s store in [store]. The role is `replaced` where a file was there and `added` where none was, and `kept`
/// says whether the file there went into the store. A copy that throws puts the kept file back and rethrows.
///
/// The one per-file step of a patch going over a base, for a base update's put-back and an install's new folder.
Future<({InstalledFile file, bool kept})> placeFileOver({
  required LayerStore store,
  required Directory modFolder,
  required File source,
  required String onDisk,
  required String? keepUnder,
}) async {
  final destination = File(path.join(modFolder.path, onDisk));
  // Asked before the copy: it is what sets the role.
  final occupied = await destination.exists();
  var kept = false;
  try {
    if (occupied && keepUnder != null) {
      kept = await store.stash(modFolder: modFolder, uid: keepUnder, relativePath: onDisk);
    }
    await destination.parent.create(recursive: true);
    final copied = await copyKeepingTime(source, destination.path);
    return (
      file: InstalledFile(
        path: onDisk,
        bytes: await _fileSize(copied),
        role: occupied ? InstalledFileRole.replaced : InstalledFileRole.added,
      ),
      kept: kept,
    );
  } catch (_) {
    if (kept) await store.raise(modFolder: modFolder, uid: keepUnder!, relativePath: onDisk);
    rethrow;
  }
}

/// Where a patch's recorded files go over the base [preview] lays down: by basename, each where the base keeps a file of
/// that name (`patch_placement.dart`). Nothing when [patchFiles] is empty.
///
/// The one check, so a caller that asks before a write and the write itself cannot disagree: a placement that
/// [PatchPlacement.needsChoice] is refused by both.
PatchPlacement placementOverBase(UpdatePreview preview, Iterable<String> patchFiles) {
  final recorded = patchFiles.toList();
  if (recorded.isEmpty) return PatchPlacement.nothing;
  return resolvePatchPlacement(
    incoming: {for (final file in recorded) normalizeIniPath(file)},
    target: preview.incoming.files,
  );
}

/// Copies what [preview] maps onto the mod into [modFolder] by its layout, the sidecar left out, and returns what it
/// wrote relative to the mod folder's root. Throws on a copy that fails, which may have written part of it.
Future<List<InstalledFile>> copyByLayout(UpdatePreview preview, Directory modFolder) async {
  final written = <InstalledFile>[];
  for (final mapping in preview.layout.mappings) {
    final source = preview.sources[mapping]!;
    final target = mapping.isRoot ? modFolder : Directory(path.join(modFolder.path, mapping.targetSubPath));
    written.addAll(installedFilesUnderPrefix(
      await copyDirectory(Directory(source), target, skipRelative: _isSidecar),
      // Lifted to the mod root here rather than at the far end: a combined install's mappings each land in their own
      // subfolder, and a record relative to one of those names a file the folder does not have.
      mapping.isRoot ? '' : mapping.targetSubPath,
    ));
  }
  return written;
}

/// `.zenith/` is **ours, and the archive's copy of it is a stranger's.**
///
/// The sidecar holds the description, the user's imported gallery, the tags and
/// the origin block that decides which mod page this mod is checked against. A
/// download can legitimately carry one the moment anybody shares a folder they
/// managed with this app, so an unfiltered copy silently swaps a user's metadata
/// for someone else's. The *install* path handles the same hazard differently —
/// it keeps a stranger's description and images on purpose and replaces only
/// their origin block — but there is nothing here we want from the archive, so
/// this excludes rather than merges.
bool _isSidecar(String relativePath) => AppConstants.isModMetadataDir(relativePath.split('/').first);

/// Everything an update's preview finds out before it writes anything.
class UpdatePreview {
  const UpdatePreview({
    required this.layout,
    required this.sources,
    this.incoming = FolderContents.empty,
    this.patch = PatchAssessment.none,
  });

  final UpdateLayout layout;

  /// Each mapping's absolute source directory in the extracted archive.
  final Map<UpdateFolderMapping, String> sources;

  /// What the download would lay down, mod-folder-relative.
  final FolderContents incoming;

  final PatchAssessment patch;

  bool get canProceed => layout.canProceed;

  /// The download expects files it does not carry, so the folder it is going
  /// into holds more than one download and only part of it is being replaced.
  bool get incomingIsPatch => patch.looksLikePatch;
}

/// The part of a write that is starting, reported to the applier's `onStep` in this order.
///
/// A write has no progress to report, so these are the only things that can be said about it: the three parts that take time, and the last of them only for a mod that was on.
enum UpdateWriteStep {
  /// Saving the folder as it is now, the way back.
  savingSnapshot,

  /// Clearing the folder and writing the new files into it, a recorded patch put back included.
  replacingFiles,

  /// Turning the mod on again, which a write that failed also does.
  /// Not reported for a mod that was off, nor for one that stays off because another was turned on meanwhile.
  /// A turn-on that is refused after it starts is still reported, since the attempt happened.
  linking,
}

/// What broke a write, as far as the user can do something about it.
enum WriteStop {
  full,

  /// A file is open in another program or may not be changed.
  blocked,

  unknown;

  /// Whether the next mod's write would likely meet it too.
  bool get isShared => this != blocked;
}

WriteStop writeStopOf(Object error) {
  if (error is! FileSystemException) return WriteStop.unknown;
  final platform = PlatformServiceFactory.getInstance();
  if (platform.isDiskFull(error)) return WriteStop.full;
  return switch (platform.moveFailureOf(error)) {
    FolderMoveFailure.inUse || FolderMoveFailure.denied => WriteStop.blocked,
    _ => WriteStop.unknown,
  };
}

enum UpdateApplyFailure {
  /// The archive's layout could not be reconciled with the install.
  layout,

  /// The mod folder is gone.
  modMissing,

  /// The snapshot could not be taken, so nothing was written.
  snapshot,

  /// The write broke and the old files are all back, the mod on or off as it was.
  rolledBack,

  /// The write broke and some old files could not be put back, so the mod is left off. The snapshot is the recovery.
  copy,

  /// A reorder of the patches that stopped part-way earlier left files that still could not be put back, so nothing
  /// was written and the mod is left off.
  reorderLeft,

  /// The folder or its layers' stores could not be read whole, so nothing was written.
  unreadable,

  /// A base meant to go in under the folder's stack found a record that already has its base, more than one layer, so
  /// nothing was written.
  baseUnderRefused,

  /// The mod's sidecar can't be saved: something holds it open, or it may not be changed. Found before anything was
  /// written ([UpdateApplyResult.error] has the system's words).
  recordBlocked,

  /// The sidecar can't be saved because the drive is full. Found before anything was written.
  diskFull,

  /// The mod has become an addon since the write was asked for, so nothing was written.
  nowAddon,

  /// The new files come from the mod's own folder or from one that holds it, which the wipe would empty, so nothing was written.
  sourceInMod,
}

/// The patch's files, out of the folder and safe in the snapshot.
///
/// [taken] maps the comparison key to the spelling it had on disk, which is both
/// where to read it back from inside the snapshot and what to call it if the base
/// turns out not to have that file at all.
class _PatchAside {
  const _PatchAside({
    this.taken = const <String, String>{},
    this.missing = const <String>[],
  });

  final Map<String, String> taken;
  final List<String> missing;
}

/// A mod a write left broken and off ([UpdateApplyFailure.copy]), and the snapshot Restore puts back.
typedef BrokenMod = ({String modId, ModSnapshot snapshot});

class UpdateApplyResult {
  const UpdateApplyResult({
    required this.snapshot,
    required this.filesWritten,
    required this.keybindChanges,
    required this.reactivated,
    this.failure,
    this.error,
    this.writtenFiles = const <InstalledFile>[],
    this.droppedFiles = const <String>[],
    this.restoredFiles = const <String>[],
    this.placedPatchFiles = const <InstalledFile>[],
    this.placedFrom = const <String, InstalledFile>{},
    this.patchFiles = const <String>[],
    this.missingPatchFiles = const <String>[],
    this.keptOff = false,
    this.layerUid,
    this.snapshotNoRoom,
    this.baseUnder,
    this.stop,
  });

  factory UpdateApplyResult.failed(
    UpdateApplyFailure failure, {
    ModSnapshot? snapshot,
    String? error,
    SpaceShortfall? snapshotNoRoom,
    WriteStop? stop,
    bool reactivated = false,
  }) =>
      UpdateApplyResult(
        snapshot: snapshot,
        filesWritten: 0,
        keybindChanges: const [],
        reactivated: reactivated,
        failure: failure,
        error: error,
        snapshotNoRoom: snapshotNoRoom,
        stop: stop,
      );

  /// What broke the write, for [UpdateApplyFailure.rolledBack] and [UpdateApplyFailure.copy].
  final WriteStop? stop;

  /// Whether a restore left a mod off that was on, another mod of its character being on now ([UpdateApplier.staysOff]).
  final bool keptOff;

  /// The mod in the folder [modId] as this result left it, or null when it did not leave it broken.
  BrokenMod? brokenMod(String modId) => switch ((failure, snapshot)) {
        (UpdateApplyFailure.copy, final snapshot?) => (modId: modId, snapshot: snapshot),
        _ => null,
      };

  /// The snapshot taken before writing. Present even on a [UpdateApplyFailure.copy]
  /// — that is exactly when it matters.
  final ModSnapshot? snapshot;

  final int filesWritten;

  /// **What this write laid down**, mod-folder-relative and sized.
  ///
  /// The download's own files only. On [UpdateApplier.applyBaseThenPatch] that
  /// is the *base*, and the patch put back over it is [patchFiles] — two
  /// downloads, two records, which is the whole reason a folder holding both can
  /// be rebuilt at all.
  ///
  /// Empty from a build that could not report it, which is not the same as an
  /// empty folder: a caller carries the previous record forward rather than
  /// replacing it with nothing.
  final List<InstalledFile> writtenFiles;

  /// What was in the folder before and is not there now: the last version's
  /// files the new one no longer ships, and anything else the wipe took.
  ///
  /// On-disk spelling. A report of what happened, never an input to it.
  final List<String> droppedFiles;

  /// **The version under a patch's file, back where the patch had written over it** — paths the patch's new version
  /// has stopped touching. The bottom layer has nothing underneath it, so an update to it never puts anything back.
  final List<String> restoredFiles;

  /// The layer [UpdateApplier.applyPatchInto] wrote: the one it updated, or the uid it gave a new one, which the
  /// caller records it under.
  final String? layerUid;

  /// The keys this update moved or removed — **empty when it moved none**.
  ///
  /// Read-only and reported once. A shipped `.ini` that reverts a rebound key is
  /// accepted loss: re-applying it was considered and rejected, because there is
  /// no pristine baseline to diff the author's changes against and a wrong guess
  /// writes a broken `.ini` into the folder. Naming what moved costs two parses
  /// and no write path at all. See `keybind_changes.dart`.
  final List<KeybindChange> keybindChanges;

  final bool reactivated;
  final UpdateApplyFailure? failure;
  final String? error;

  /// Where the patch's files ended up, after [UpdateApplier.applyBaseThenPatch]
  /// placed them onto the new base's layout.
  ///
  /// **The caller records this**, because the paths are frequently not the ones
  /// it passed in — that relocation is the whole point of the operation — and a
  /// record still naming the old ones sends the next rebuild looking in the
  /// wrong place. On-disk spelling, which is what opens a file.
  final List<String> patchFiles;

  /// The same files as [patchFiles], sized and marked, for the registry that
  /// belongs to the **patch** rather than to the folder's own download.
  ///
  /// Two shapes of one answer, deliberately: the flat list is what an
  /// already-released build can still read out of `ingest.patch_files`, and this
  /// is what a removal acts on.
  final List<InstalledFile> placedPatchFiles;

  /// [placedPatchFiles] by the recorded path each came from (`normalizeIniPath`), so each patch of a folder holding
  /// several records only its own.
  final Map<String, InstalledFile> placedFrom;

  /// Recorded patch files that were not put back: not in the folder any more, or their copy failed, which leaves the
  /// new version's file at that path when it has one.
  ///
  /// A missing one is skipped rather than restored from the snapshot: the record says what the app
  /// wrote, and the user deleting one of those files afterwards is an edit, not
  /// corruption. Named so the caller can say what it could not put back.
  final List<String> missingPatchFiles;

  /// Set with [UpdateApplyFailure.snapshot] when the snapshot was refused for space, with both figures. Nothing was written.
  final SpaceShortfall? snapshotNoRoom;

  /// The uid the base's kept files went under when [UpdateApplier.applyBaseThenPatch] wrote it under the folder's stack,
  /// which the record after the files inserts it with. Null for every other write.
  final String? baseUnder;

  bool get success => failure == null;
}

/// What taking a patch out actually did.
///
/// Separate from [UpdateApplyResult] rather than another set of optional fields
/// on it: nothing here is a version, a file id or a keybind diff, and a result
/// type whose meaningful half depends on which method returned it is the kind
/// that gets read wrong.
class PatchRemovalResult {
  const PatchRemovalResult({
    this.snapshot,
    this.restored = const <String>[],
    this.deleted = const <String>[],
    this.failed = const <String>[],
    this.reactivated = false,
    this.failure,
    this.snapshotNoRoom,
    this.recordWritten = true,
    this.layerGone = false,
  });

  /// Refused because the record read at the write no longer has the patch: nothing was snapshotted or moved.
  const PatchRemovalResult.layerGone()
      : this(failure: UpdateApplyFailure.layout, layerGone: true);

  /// Taken before anything changed. Present even on a partial failure — that is
  /// exactly when it matters.
  final ModSnapshot? snapshot;

  /// The version under the patch's file, back where it was.
  final List<String> restored;

  /// The patch's own files, gone.
  final List<String> deleted;

  /// Files this could not bring back or could not delete. A copy that did not come back stays in its layer's store.
  final List<String> failed;

  /// False when the files were taken out and the record still lists the patch, because it could not be written.
  final bool recordWritten;

  /// See [PatchRemovalResult.layerGone].
  final bool layerGone;

  PatchRemovalResult withRecordWritten(bool written) => PatchRemovalResult(
        snapshot: snapshot,
        restored: restored,
        deleted: deleted,
        failed: failed,
        reactivated: reactivated,
        failure: failure,
        snapshotNoRoom: snapshotNoRoom,
        recordWritten: written,
        layerGone: layerGone,
      );

  final bool reactivated;

  /// Set when nothing was done at all. A per-file problem lands in [failed]
  /// instead: the folder did change, and the caller must not report otherwise.
  final UpdateApplyFailure? failure;

  /// Set with [UpdateApplyFailure.snapshot] when the snapshot was refused for space, with both figures.
  final SpaceShortfall? snapshotNoRoom;

  bool get success => failure == null;
}

/// What [UpdateApplier.moveLayers] did.
class LayerMoveResult {
  const LayerMoveResult({this.record, this.moveFailed = false, this.notPutBack = 0});

  /// How the record write ended, or null when every file did not move and it was not tried.
  final OriginWriteResult? record;

  /// A file could not be moved, or the journal could not be written first.
  final bool moveFailed;

  /// Paths left as the reorder had them because putting them back failed too; the journal stays for the next write,
  /// and the mod stays off.
  final int notPutBack;
}

/// The activation half of `ModManagerService`, narrowed to what an update needs.
///
/// A seam rather than a direct call, for the reason every other dialog-facing
/// seam in this app exists: `ApiService` lazily builds a `ConfigService` against
/// the developer's **real** `<appData>/config.json`, so a test that exercised
/// this applier would rewrite their library paths and active-mod list.
abstract class ModActivationPort {
  Future<bool> isActive(String modName);
  Future<bool> activate(String modName);
  Future<bool> deactivate(String modName);
}
