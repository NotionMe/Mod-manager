import 'dart:io';

import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/services/download/download_handle.dart';
import 'package:zenith/services/download/download_job.dart';
import 'package:zenith/services/download/download_progress.dart';
import 'package:zenith/services/download/download_request.dart';
import 'package:zenith/services/download/update_job.dart';
import 'package:zenith/services/update_apply/update_applier.dart' show UpdateWriteStep;
import 'package:zenith/services/update_apply/update_write.dart' show UpdateReport;

const int mb = 1024 * 1024;

/// An update run's job number [seq], as a test needs it.
///
/// It writes [mods], by default the base of the folder `mod<seq>`.
/// Its file is listed at [size] bytes.
/// A job past its download carries [archive], by default a file that does not exist.
/// [characterId] is the character the press named, as `DownloadQueue.enqueueUpdates` sets it.
DownloadJob updateJob(
  int seq, {
  DownloadJobState state = DownloadJobState.queued,
  String? characterId,
  UpdateStep? step,
  int size = 10,
  List<UpdateMod>? mods,
  UpdateKind kind = UpdateKind.update,
  File? archive,
  bool waited = false,
  bool deferred = false,
  UpdateHalt? halt,
  Object? error,
}) {
  final landed = state != DownloadJobState.queued && state != DownloadJobState.running;
  return DownloadJob(
    seq: seq,
    request: DownloadRequest(url: Uri.parse('https://gamebanana.com/dl/$seq'), expectedSize: size),
    intent: DownloadIntent.update,
    subject: 'mod $seq',
    file: GbFile(idRow: seq, file: 'mod$seq.zip', filesize: size, downloadUrl: 'https://gamebanana.com/dl/$seq'),
    characterId: characterId,
    state: state,
    updateStep: step,
    result: landed
        ? DownloadResult(file: archive ?? File('/nonexistent/update$seq.zip'), totalBytes: size)
        : null,
    update: UpdateTask(mods: mods ?? [baseOf('mod$seq', seq)], kind: kind),
    waited: waited,
    deferred: deferred,
    halt: halt,
    error: error,
  );
}

/// [updateJob] in its transfer, [received] of [size] bytes in.
DownloadJob downloadingJob(int seq, {int size = 233 * mb, int received = 79 * mb, double? rate = 4.1 * mb}) =>
    updateJob(seq, state: DownloadJobState.running, size: size).copyWith(
      progress: DownloadProgress(
        state: DownloadState.downloading,
        received: received,
        total: size,
        bytesPerSecond: rate,
      ),
    );

/// [updateJob] being written, at [step] once the write has reported one.
DownloadJob writingJob(int seq, UpdateWriteStep? step) {
  final job = updateJob(seq, state: DownloadJobState.updating, step: UpdateStep.writing);
  return step == null ? job : job.withWriting(UpdateWriting('mod$seq', step));
}

/// [updateJob] waiting on the question [wait].
DownloadJob askingJob(int seq, UpdateWait wait, {Object? prepared}) =>
    updateJob(seq, state: DownloadJobState.waiting).copyWith(prepared: prepared).withUpdateWait(wait);

/// [updateJob] failed with [error].
DownloadJob failedJob(int seq, Object error) => updateJob(seq, state: DownloadJobState.failed, error: error);

/// [updateJob] ended with its mod updated.
DownloadJob writtenJob(int seq, {UpdateReport? report}) => updateJob(seq, state: DownloadJobState.done).copyWith(
      outcome: JobOutcome.updated,
      report: report,
      modResults: [UpdateModResult.written(baseOf('mod$seq', seq))],
    );

/// [updateJob] ended with its mod skipped by the user.
DownloadJob skippedJob(int seq) => updateJob(seq, state: DownloadJobState.done).copyWith(
      outcome: JobOutcome.skipped,
      skipReason: UpdateSkipReason.skippedByUser,
      modResults: [UpdateModResult.skipped(baseOf('mod$seq', seq), UpdateSkipReason.skippedByUser)],
    );

/// [updateJob] ended with its mod reinstalled.
DownloadJob reinstalledJob(int seq) => updateJob(seq, state: DownloadJobState.done, kind: UpdateKind.reinstall)
    .copyWith(outcome: JobOutcome.reinstalled, modResults: [UpdateModResult.written(baseOf('mod$seq', seq))]);

/// The base layer of the folder [modId], whose mod page is [remoteId], picked while its record named [heldFileId],
/// from a check whose Ignore would have dismissed up to [dismissUpTo].
UpdateMod baseOf(String modId, int remoteId, {int? heldFileId, String? name, DateTime? dismissUpTo}) =>
    UpdateMod(modId: modId, layer: DownloadKey.base(remoteId), heldFileId: heldFileId, name: name, dismissUpTo: dismissUpTo);

/// A patch layer of the folder [modId], whose mod page is [remoteId], picked while its record named [heldFileId].
UpdateMod patchOf(String modId, int remoteId, {int? heldFileId}) =>
    UpdateMod(modId: modId, layer: DownloadKey.patch(remoteId), heldFileId: heldFileId);
