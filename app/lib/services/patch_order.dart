/// Saving a new order of a mod's patches from the tracking dialog: where two patches with files change the same path,
/// the one on top is the one in the folder, so the save moves those files before it writes the record
/// (`docs/origin-tracking.md` §10, `docs/applying-updates.md` §5).
library;

import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;

import '../models/mod_download.dart';
import '../models/mod_origin.dart';
import 'layer_moves.dart';
import 'layer_records.dart';
import 'log/confirmations.dart';
import 'log/logger.dart';
import 'origin_write.dart';
import 'update_apply/update_applier.dart';

final Logger _log = Logger('update.apply');

/// How a save of the patch order ended.
enum PatchOrderOutcome {
  written,

  /// The folder's layers are not the ones the dialog opened on, or the record's transform declined: nothing moved.
  declined,

  folderMissing,

  /// A copy the new order needs is in no store: nothing moved. [PatchOrderResult.refusal] says which.
  refused,

  /// A file could not be moved, or the journal could not be written first, and the folder is as it was.
  failed,

  /// The record could not be written, before any file moved or after every one moved back, and the folder is as it was.
  writeFailed,

  /// Some files could not be put back. The journal stays, so the next save or store-touching write finishes it, and
  /// the mod stays off until then.
  partial,

  /// A reorder that stopped part-way earlier still could not be finished: nothing else moved and the mod stays off.
  unfinished,

  /// The folder or the stores could not be read whole, so nothing moved.
  unreadable,
}

class PatchOrderResult {
  const PatchOrderResult(this.outcome, {this.refusal, this.notPutBack = 0, this.movedFiles = false});

  final PatchOrderOutcome outcome;
  final LayerRefusal? refusal;

  /// With [PatchOrderOutcome.partial], how many files were left as the reorder had them.
  final int notPutBack;

  /// Whether any file was renamed, put back or not, so the caller reads the mod's keys and the library again.
  final bool movedFiles;

  bool get ok => outcome == PatchOrderOutcome.written;
}

/// The uids of [origin]'s patches with a list of their files, bottom first: what a reorder can move.
List<String> filePatchOrder(ModOrigin? origin) => [
      for (final patch in origin?.patches ?? const <ModDownload>[])
        if (patch.hasFileRecord && patch.uid != null) patch.uid!,
    ];

/// Saves [order], the uids of the patches with files in their new order, bottom first, into [modFolder]'s mod.
///
/// [opened] is the uid of every layer of the stack the dialog opened on; a record with other layers declines with
/// nothing moved. The record and the stores are read now, after `LayerRecords.ready` has finished any reorder left
/// part-way, and planned with `planReorder`: a refusal moves nothing, no moves write the record alone, and otherwise
/// [UpdateApplier.moveLayers] moves the files and writes the record through [record], the dialog's transform. Pressing
/// Save is the consent, logged here once the plan is not refused.
Future<PatchOrderResult> writePatchOrder({
  required UpdateApplier applier,
  required String modName,
  required Directory modFolder,
  required List<String> opened,
  required List<String> order,
  required Future<OriginWriteResult> Function() record,
}) async {
  if (!await modFolder.exists()) return const PatchOrderResult(PatchOrderOutcome.folderMissing);
  // Files a reorder left part-way are put back first, so the library and the keys are read again whatever follows.
  final journal = await applier.store.hasJournal(modFolder);
  final (:ready, :turnedOff, :mended, broken: _) = await applier.readyLayers(modName, modFolder);
  final leftover = journal || mended || ready.failure == LayersNotReady.broken;
  Future<PatchOrderResult> stop(PatchOrderOutcome outcome, {LayerRefusal? refusal}) async {
    if (turnedOff) await applier.activation.activate(modName);
    return PatchOrderResult(outcome, refusal: refusal, movedFiles: leftover);
  }

  switch (ready.failure) {
    case LayersNotReady.reorderLeft || LayersNotReady.broken:
      return PatchOrderResult(PatchOrderOutcome.unfinished, movedFiles: leftover);
    case LayersNotReady.sidecar:
      return PatchOrderResult(PatchOrderOutcome.writeFailed, movedFiles: leftover);
    case null:
      break;
  }
  final origin = ready.origin;
  final uids = [for (final download in origin?.downloads ?? const <ModDownload>[]) download.uid];
  if (origin == null || !listEquals(uids, opened)) return stop(PatchOrderOutcome.declined);
  final read = await applier.store.readFolder(modFolder);
  if (read == null) return stop(PatchOrderOutcome.unreadable);
  final facts = LayerFacts.ofFolder(origin, read);
  if (facts == null) return stop(PatchOrderOutcome.declined);
  final plan = planReorder(facts, order);
  if (plan.isRefused) return stop(PatchOrderOutcome.refused, refusal: plan.refused.first);
  final paths = [for (final swap in plan.swaps) ...swap.paths];
  logConfirmation('patch.reorder', accepted: true, subject: modName, fields: {'order': order, 'moves': paths.length});

  if (paths.isEmpty) {
    OriginWriteResult written;
    try {
      written = await record();
    } catch (e) {
      _log.warning('the record of a reorder could not be written', error: e, fields: {'mod': modName});
      written = OriginWriteResult.writeFailed;
    }
    if (turnedOff) await applier.activation.activate(modName);
    return PatchOrderResult(_recordOutcome(written), movedFiles: leftover);
  }
  final moved = await applier.moveLayers(
    modName: modName,
    modFolder: modFolder,
    plan: plan,
    record: record,
    turnedOff: turnedOff,
  );
  if (moved.notPutBack > 0) {
    return PatchOrderResult(PatchOrderOutcome.partial, notPutBack: moved.notPutBack, movedFiles: true);
  }
  if (moved.moveFailed) return const PatchOrderResult(PatchOrderOutcome.failed, movedFiles: true);
  return PatchOrderResult(_recordOutcome(moved.record!), movedFiles: true);
}

PatchOrderOutcome _recordOutcome(OriginWriteResult written) => switch (written) {
      OriginWriteResult.written => PatchOrderOutcome.written,
      OriginWriteResult.declined => PatchOrderOutcome.declined,
      OriginWriteResult.folderMissing => PatchOrderOutcome.folderMissing,
      OriginWriteResult.writeFailed => PatchOrderOutcome.writeFailed,
    };
