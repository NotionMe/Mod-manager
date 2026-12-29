/// What a download job of [DownloadIntent.update] carries, and what each of its stages can come to (`docs/update-runs.md` §11).
///
/// Typed values only: what a reason is called on screen belongs to the surface that shows it.
library;

import '../../models/gamebanana/gb_file.dart';
import '../../models/mod_download.dart';
import '../space_shortfall.dart';
import '../update_apply/update_applier.dart' show BrokenMod, UpdateWriteStep, WriteStop;
import 'download_exceptions.dart';
import 'download_job.dart';

/// Whether a job writes a newer file or the installed one again.
enum UpdateKind { update, reinstall }

/// One mod an update job writes: its folder, and the layer of it the file is for.
class UpdateMod {
  const UpdateMod({
    required this.modId,
    required this.layer,
    this.name,
    this.uid,
    this.heldFileId,
    this.heldDismissedUntil,
    this.dismissUpTo,
  });

  /// The mod's folder id.
  final String modId;

  /// The mod's name when the job was made, for a card about a mod no longer in the library.
  final String? name;

  /// The layer the file belongs to: the folder's own mod, or a patch over it.
  /// Always the layer's own key, so two presses for one layer compare equal ([sameLayerAs]).
  final DownloadKey layer;

  /// The mod's uid when the job was made, so a folder renamed meanwhile is told apart from one that is gone.
  final String? uid;

  /// The file id the layer's record named when the job was made, so a layer written by something else meanwhile is told apart.
  final int? heldFileId;

  /// The dismissal the layer's record held when the job was made, so only an Ignore written or raised since is read as one.
  final DateTime? heldDismissedUntil;

  /// What Ignore would have written for the check the press was made from (`UpdateCheck.dismissableUpTo`):
  /// the dismissal a patch put on top of this mod records on its layer, so nothing the check listed is offered again.
  final DateTime? dismissUpTo;

  bool sameLayerAs(UpdateMod other) => modId == other.modId && layer == other.layer;

  /// Whether the file is for a patch over the folder rather than the folder's own mod.
  bool get isPatchLayer => layer.role == DownloadRole.patch;
}

/// What an update job is for. The picked file is the job's own `file`.
class UpdateTask {
  const UpdateTask({required this.mods, this.published = const <GbFile>[], this.kind = UpdateKind.update});

  /// The mod the job is for first, then the other picked mods of the same archive, written in this order.
  /// Never empty on a job, since `DownloadQueue.enqueueUpdates` adds no job without a mod.
  final List<UpdateMod> mods;

  /// Every file the check found newer, so a pick below the newest records the rest as passed over.
  final List<GbFile> published;

  final UpdateKind kind;

  bool get isReinstall => kind == UpdateKind.reinstall;

  UpdateMod get primary => mods.first;

  /// The folders the job writes.
  Set<String> get folders => {for (final mod in mods) mod.modId};

  /// The job's mod in the folder [modId], or null.
  UpdateMod? modIn(String modId) {
    for (final mod in mods) {
      if (mod.modId == modId) return mod;
    }
    return null;
  }

  UpdateTask withMods(List<UpdateMod> mods) => UpdateTask(mods: mods, published: published, kind: kind);
}

/// One file of a press, for `DownloadQueue.enqueueUpdates`: the file and the mods it is written into.
class UpdateEnqueue {
  const UpdateEnqueue({required this.file, required this.subject, required this.task, this.characterId});

  final GbFile file;

  /// What the job is of, for its row: a mod name.
  final String subject;
  final UpdateTask task;

  /// Whose portrait leads the job's row and card.
  final String? characterId;
}

/// Why one file of a press added no job (`docs/update-runs.md` §9).
enum UpdateNotAdded {
  /// Every layer it names is already in a job of the run that has not ended.
  inRun,

  /// Another download holds its file and it cannot join that download (`joinsUpdateJob`).
  fileHeld,

  /// Its mod is no longer in the library.
  notInLibrary,
}

/// What one file of a press came to: the job it is in, or why it added none.
typedef UpdatePressed = ({DownloadJob? job, UpdateNotAdded? notAdded});

/// What an update stage keeps that holds an unpack in the temp folder.
/// It is the one place the queue learns what to delete when the job ends, through `ArchiveService.deleteExtraction`.
abstract interface class HoldsUnpack {
  List<String> get unpackedFolders;
}

/// Which mod of a writing update job is being written, and the part of its write that has started (`docs/update-runs.md` §2).
class UpdateWriting {
  const UpdateWriting(this.modId, this.step);

  final String modId;
  final UpdateWriteStep step;
}

/// The questions an update job can stop at (`docs/update-runs.md` §6).
enum UpdateQuestionKind {
  /// The archive is locked.
  password,

  /// Which of the archive's folders is this mod: the layout is unknown or changed.
  folders,

  /// The download is shaped like a patch, and is never written by the wipe.
  patchShaped,

  /// The folder holds a patch nothing records, which the write would take with the old version.
  unrecordedPatch,
}

/// The question a waiting update job stopped at.
class UpdateWait {
  const UpdateWait(this.question, {this.modId, this.passwordFailed = false, this.asking = 0});

  final UpdateQuestionKind question;

  /// The folder id of the mod the question is about, so only that mod's row asks it and Skip leaves the job's other mods going.
  /// Null for a question about the archive itself, the password.
  final String? modId;

  /// The password given last did not open the archive.
  final bool passwordFailed;

  /// Which time the queue stopped a job at a question, numbered by the queue,
  /// so an answer given in a window opened for an earlier one is refused (`DownloadQueue.answerUpdate`).
  final int asking;

  UpdateWait asAsking(int asking) =>
      UpdateWait(question, modId: modId, passwordFailed: passwordFailed, asking: asking);
}

/// What the user answered about one mod of an update job (`docs/update-runs.md` §6). A Skip is no answer: it is that mod's result ([UpdateModResult.skipped]) while the job goes on.
/// Kept with the job's unpack, so the next preview of it, the write's included, does not ask again.
sealed class UpdateModAnswer {
  const UpdateModAnswer();
}

/// Update anyway, at the unrecorded-patch question: the write takes the patch with the old version, and the saved copy keeps it.
final class UpdateAnyway extends UpdateModAnswer {
  const UpdateAnyway();
}

/// An answer to the patch question: the file goes on top of the folder [intoModId] as a patch layer, by placement and never by the wipe.
/// The mod's own folder for "Put it on top", another mod's for "Add it to a different mod you have".
final class PlaceAsPatch extends UpdateModAnswer {
  const PlaceAsPatch(this.intoModId);

  final String intoModId;
}

/// Why an update job failed after its bytes landed. A transfer failure is the download's own exception instead.
enum UpdateFailureKind {
  /// Not enough free space at the unpack or for the snapshot. Halts the run.
  noSpace,

  /// The snapshot could not be taken, so nothing was written. Halts the run.
  snapshotFailed,

  /// The write broke and the old files are all back. Halts the run unless what broke it is the mod's own ([WriteStop.isShared]).
  rolledBack,

  /// The write broke and some old files could not be put back, so the mod is left off. Halts the run.
  writtenPartway,

  /// The write stage stopped with an error and how far it got is not known. Halts the run.
  writeInterrupted,

  /// The archive could not be unpacked. It is kept.
  unpackFailed,

  /// The archive holds no mod folder.
  nothingToInstall,

  /// The unpacked folders were gone or could not be read at the write, so nothing was written.
  unpackGone,

  /// The file cannot be written into this folder.
  /// Its layout cannot be reconciled, the group refused the folder, the archive's preview did not find it, or the folder's record names nothing the file belongs to.
  refused,

  /// The file is for a patch, and two patches from its page are in the folder, so which one it updates is not known.
  twoPatchesOfPage,

  /// A reorder of the folder's patches that stopped part-way earlier still could not be finished, so nothing was
  /// written and the mod is left off.
  reorderLeft,

  /// The folder or its layers' stores could not be read whole at the write, so nothing was written.
  unreadable,

  /// The mod's sidecar is held open or may not be changed, so nothing was written.
  recordBlocked,

  /// The new files are in and the sidecar could not be saved, so it names the old version. Halts the run.
  notRecorded,

  /// Anything else before the write. Nothing was written.
  other,
}

class UpdateFailure {
  const UpdateFailure(this.kind, {this.shortfall, this.cause, this.into, this.stop, this.broken});

  final UpdateFailureKind kind;

  /// What the refused step needed and found, for [UpdateFailureKind.noSpace].
  final SpaceShortfall? shortfall;

  /// What went wrong underneath, for the log and a Copy details.
  final Object? cause;

  /// What broke the write, for [UpdateFailureKind.rolledBack] and [UpdateFailureKind.writtenPartway].
  final WriteStop? stop;

  /// What Restore puts back, for [UpdateFailureKind.writtenPartway].
  final BrokenMod? broken;

  /// The name of the other mod the files were for, for a patch whose write there broke or was not recorded.
  final String? into;

  /// This failure once its [broken] mod has its old files back.
  UpdateFailure mended() => UpdateFailure(UpdateFailureKind.rolledBack, cause: cause, stop: stop, into: into);

  bool get haltsRun => switch (kind) {
        UpdateFailureKind.noSpace ||
        UpdateFailureKind.snapshotFailed ||
        UpdateFailureKind.writtenPartway ||
        UpdateFailureKind.writeInterrupted ||
        UpdateFailureKind.notRecorded =>
          true,
        UpdateFailureKind.rolledBack => stop?.isShared ?? true,
        _ => false,
      };

  @override
  String toString() => 'UpdateFailure(${kind.name}${cause == null ? '' : ': $cause'})';
}

/// Whether [error], a failed update job's, is one every later job of the run would share.
/// That is the disk being full or not taking the writes (`docs/update-runs.md` §4.4 item 5).
bool haltsUpdateRun(Object? error) => switch (error) {
      UpdateFailure(:final haltsRun) => haltsRun,
      InsufficientSpaceException() || DownloadWriteException() => true,
      _ => false,
    };

/// Whether [error], a failed update job's, is the user's to clear, and `docs/cant-save-a-mod.md` says how.
bool hasCantSaveGuide(Object? error) => switch (error) {
      UpdateFailure(kind: UpdateFailureKind.noSpace || UpdateFailureKind.recordBlocked || UpdateFailureKind.notRecorded) => true,
      UpdateFailure(stop: WriteStop.full || WriteStop.blocked) => true,
      InsufficientSpaceException() || DownloadWriteException() => true,
      _ => false,
    };

/// Why an update job, or one mod of it, wrote nothing and ended without failing.
enum UpdateSkipReason {
  /// Skip, at a question.
  skippedByUser,

  /// The folder was being written by something else at the write: a restore, Edit info, a patch.
  beingWritten,

  /// The folder is no longer in the library.
  modGone,

  /// The folder was renamed while the job waited.
  folderRenamed,

  /// The job's archive was not written, because the mod it was asked for first was skipped.
  sharedFileNotWritten,

  /// The update was ignored while the job waited: the verdict or the sidecar dismisses the picked file.
  ignoredMeanwhile,

  /// The layer was written by something else while the job waited, and its update mark is gone.
  /// [UpdateModResult.alongWith] names the mod of the run's job that wrote it, when one did.
  alreadyUpdated,

  /// The file looked like a patch and the user put it into another mod; [UpdateModResult.patchedInto] names it.
  /// This mod keeps its update mark.
  patchAddedElsewhere,

  /// The file was to go as a patch into a folder that an earlier placement of the same job put its patch into, or that an earlier write of the job left part-way.
  /// Nothing was written; [UpdateModResult.alongWith] names the folder, [UpdateModResult.changedBy] the write that changed it,
  /// and this mod keeps its update mark (`docs/update-runs.md` §6).
  changedByThisUpdate,

  /// A reinstall's layer records another file than when Reinstall was pressed: a restore or an update landed meanwhile,
  /// and writing the pressed file would undo it.
  fileChanged,

  /// The mod became an addon while the job waited, and an addon is updated on the Addons page.
  nowAddon,

  /// The file was to go as a patch into a mod that has become an addon; [UpdateModResult.alongWith] names it.
  /// This mod keeps its update mark.
  patchIntoAddon,
}

/// How one mod of an ended update job came out.
enum UpdateModEnd { written, skipped, refused, failed }

/// Why Undo is not offered on a mod's finished row, or why a press of it did nothing (`docs/update-runs.md` §8).
enum UpdateUndoProblem {
  /// The job wrote nothing of this mod that Undo could take back, or it is undone already, or it is no longer in the list.
  nothingToUndo,

  /// The snapshots of the folder have not been read yet, or are being read again.
  unknown,

  /// Something is writing the folder now.
  beingWritten,

  /// The folder is no longer in the library under its id, or holds another mod: renamed or deleted.
  folderGone,

  /// Something wrote the folder after the job did: its write counter moved, or a newer snapshot of it exists.
  writtenSince,

  /// The snapshot the job's write took is no longer kept.
  snapshotGone,

  /// The folder, its record or its snapshots could not be read before anything was written, so nothing was changed.
  notRead,

  /// The folder as it is could not be saved as a snapshot first, so nothing was changed.
  notSaved,

  /// The patch's files were no longer in the folder and its record could not be removed: no file was moved.
  recordNotRemoved,

  /// The patch's files were taken out and its record could not be saved, so the folder still lists the patch.
  recordKept,

  /// The restore or the Take out stopped part-way, so the folder is not as it was.
  partWay,

  /// A reorder of the folder's patches that stopped part-way earlier still could not be finished, so nothing was
  /// changed and the mod is left off.
  reorderLeft,
}

/// What an ended update job came to for one of its mods.
class UpdateModResult {
  const UpdateModResult(
    this.mod,
    this.end, {
    this.skipReason,
    this.failure,
    this.alongWith,
    this.changedBy,
    this.patchedInto,
    this.undone = false,
    this.undoProblem,
  });

  const UpdateModResult.written(this.mod, {this.patchedInto})
      : end = UpdateModEnd.written,
        skipReason = null,
        failure = null,
        alongWith = null,
        changedBy = null,
        undone = false,
        undoProblem = null;

  const UpdateModResult.skipped(this.mod, UpdateSkipReason this.skipReason, {this.alongWith, this.changedBy, this.patchedInto})
      : end = UpdateModEnd.skipped,
        failure = null,
        undone = false,
        undoProblem = null;

  final UpdateMod mod;
  final UpdateModEnd end;

  /// Why it was skipped, for [UpdateModEnd.skipped].
  final UpdateSkipReason? skipReason;

  /// Why it was refused or failed.
  final UpdateFailure? failure;

  /// For [UpdateSkipReason.alreadyUpdated]: the folder id of the mod whose job wrote this one, or null.
  /// For [UpdateSkipReason.changedByThisUpdate] and [UpdateSkipReason.patchIntoAddon]: the folder id of the mod the file was going into.
  final String? alongWith;

  /// For [UpdateSkipReason.changedByThisUpdate]: the folder id of the job's mod whose write changed that folder,
  /// and whether that write left it part-way.
  final ({String modId, bool partWay})? changedBy;

  /// The folder id the file was placed into as a patch layer: the mod's own for "Patch added",
  /// another mod's for [UpdateSkipReason.patchAddedElsewhere]. Null for a write by the wipe.
  final String? patchedInto;

  /// Undo took this mod's write back.
  final bool undone;

  /// Why the last press of Undo did nothing, shown as "Couldn't undo" until a press works.
  final UpdateUndoProblem? undoProblem;

  /// The file went on top of this mod's own folder as a patch.
  bool get patchAdded => end == UpdateModEnd.written && patchedInto == mod.modId;

  /// The job wrote a folder for this mod, which Undo could take back: its own, or the one its file went into as a patch.
  bool get hasWrite => end == UpdateModEnd.written || patchedInto != null;

  /// The file went into another mod's folder as a patch, which is this mod's skip.
  bool get patchedElsewhere => patchedInto != null && patchedInto != mod.modId;

  /// The same failed result, for [failure].
  UpdateModResult withFailure(UpdateFailure failure) => UpdateModResult(mod, end, failure: failure);

  /// The same result, undone, or with the reason a press of Undo did nothing.
  UpdateModResult withUndo({bool undone = false, UpdateUndoProblem? problem}) => UpdateModResult(
        mod,
        end,
        skipReason: skipReason,
        failure: failure,
        alongWith: alongWith,
        changedBy: changedBy,
        patchedInto: patchedInto,
        undone: undone,
        undoProblem: problem,
      );
}

/// A run stopped by a failure every later job would share.
/// Set on every job of the run that has not ended, taken off a job when it ends, and cleared from every job by Continue or Cancel all.
/// A job tried again takes the run's halt as it is then.
class UpdateHalt {
  const UpdateHalt({required this.cause, required this.bySeq, this.modId, this.modName});

  /// The failure that stopped it: an [UpdateFailure], or a transfer's own exception.
  final Object cause;

  /// The job it happened to.
  final int bySeq;

  /// The folder id of the mod whose failure it is: the one whose write failed or was being written when the write threw,
  /// or the job's first for a transfer or an unpack.
  final String? modId;

  /// That mod's name when the job was made, for when the library no longer has it.
  final String? modName;
}

/// What an update job's stage came to, told to `DownloadQueue.settleUpdate`.
sealed class UpdateStageResult {
  const UpdateStageResult();
}

/// The unpack and preview are done and nothing has to be asked: the job waits for the install lane.
final class UpdateStageReady extends UpdateStageResult {
  const UpdateStageReady({this.prepared});

  /// What the stage keeps until the write, opaque to the queue but for the unpack it holds ([HoldsUnpack]).
  final Object? prepared;
}

/// Only the user can answer [wait].
/// The job leaves the unpack and install lanes and keeps its place under the lookahead.
final class UpdateStageAsks extends UpdateStageResult {
  const UpdateStageAsks(this.wait, {this.prepared});

  final UpdateWait wait;
  final Object? prepared;
}

/// The write ended with [outcome]: at least one mod written and none failed.
/// [results] says what came of each mod; left empty, every mod of the job was written.
final class UpdateStageWritten extends UpdateStageResult {
  const UpdateStageWritten(this.outcome, {this.results = const <UpdateModResult>[], this.report});

  final JobOutcome outcome;
  final List<UpdateModResult> results;

  /// What the write did, opaque to the queue (`UpdateReport`).
  final Object? report;
}

/// None of the job's mods was written and nothing failed.
/// [results] says what came of each mod.
/// A mod it leaves out is skipped for [reason] when it is the job's first, and as [UpdateSkipReason.sharedFileNotWritten] otherwise.
final class UpdateStageSkipped extends UpdateStageResult {
  const UpdateStageSkipped(this.reason, {this.results = const <UpdateModResult>[], this.report});

  final UpdateSkipReason reason;
  final List<UpdateModResult> results;

  /// What a write did all the same, opaque to the queue (`UpdateReport`): a patch put into another mod, which is this job's mod's skip.
  final Object? report;
}

/// [failure] is the job's: the one that matters most when several mods failed.
/// [results] says what came of each mod; a mod it leaves out failed for [failure].
final class UpdateStageFailed extends UpdateStageResult {
  const UpdateStageFailed(this.failure, {this.results = const <UpdateModResult>[], this.report});

  final UpdateFailure failure;
  final List<UpdateModResult> results;

  /// What a write did before it failed, when it got that far.
  final Object? report;
}
