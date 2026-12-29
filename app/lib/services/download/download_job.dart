import 'dart:io';

import '../../models/gamebanana/gb_file.dart';
import '../../models/gamebanana/gb_mod.dart';
import '../update_apply/keybind_changes.dart';
import 'download_handle.dart';
import 'download_progress.dart';
import 'download_request.dart';
import 'update_job.dart';

/// Why a download was started, and therefore what happens when the bytes land.
///
/// The queue itself only moves bytes. **What happens afterwards is decided here**, once, at the moment the user presses the button —
/// never inferred later from which screen happens to be on top, because by then the screen that knew may be gone.
enum DownloadIntent {
  /// Import the archive into the library. Run by `DownloadQueueHost`, which outlives every screen, so switching tabs mid-transfer cannot lose it.
  install,

  /// Move the archive to the user's own Downloads folder and say so (`saveArchiveTo`). Nothing is installed.
  keepArchive,

  /// A caller is awaiting [DownloadQueue.completionOf] and owns everything from the bytes onwards —
  /// the base a dropped patch names (`fetchNamedBase`), written into that patch's folder rather than imported as a new one,
  /// or an addon's file (`AddonFetch`), which is checked and set up before it goes into the library.
  callerHandles,

  /// A job of an update run ([DownloadJob.update]): downloaded in a pool of its own,
  /// then unpacked and written by `DownloadQueueHost` in the unpack and install lanes (`docs/update-runs.md` §4.1).
  /// It never bypasses a cap.
  update,
}

/// A job that failed at the **install** half rather than the transfer.
///
/// Typed rather than a bare string so the panel can tell the two apart, which decides both what the row says and what it offers.
/// An archive that arrived intact and then would not unpack is not a download failure:
/// reporting it as one hides the actual cause, and the retry that a download failure earns would re-fetch two hundred megabytes to hit the same `7z` error.
///
/// Carries the message the install already produced — `extractFailureMessage` and friends have worked out what went wrong and where the archive was left,
/// and that is worth far more on the row than a generic sentence. A named base that failed after its bytes landed carries its own write's headline.
class InstallFailure {
  const InstallFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Where a job is in its life.
///
/// Longer than [DownloadState] because a transfer is only half of what a job does:
/// [downloaded] is the handover point where the queue is finished and the host has not started, and it is a real state rather than a fleeting one — the host installs strictly one at a time.
///
/// There is no cancelled state: a cancelled job, one the user said Don't install to, and an update the user declined leave the list.
enum DownloadJobState {
  /// Admitted, waiting for a slot.
  queued,

  /// Holding a connection.
  running,

  /// Stopped by the user with its partial kept, holding no slot until resumed.
  paused,

  /// Bytes are on disk; waiting for the host to install or report.
  downloaded,

  /// The install stopped at a question for the user and freed the install slot. See [DownloadJob.wait].
  waiting,

  /// The host is unpacking and importing it.
  installing,

  /// An update past its download ([DownloadJob.updateStep] says where).
  /// For a named base's download (`fetchNamedBase`, `writeFetchedBase`), the flow is unpacking, asking or writing, and ends it.
  /// For an addon's file (`AddonFetch`), its job is unpacking, checking or writing it, and ends it.
  /// For an update run's job, the host is unpacking it, it is unpacked and waits for the install lane, or the host is writing it.
  updating,

  /// Finished, whatever the intent asked for.
  done,

  /// Stopped by an error, at either half.
  failed;

  /// Whether this job still holds a network connection. Only these count against the concurrency cap —
  /// an install is disk and CPU, and blocking a download behind one would idle the network for no reason.
  bool get holdsConnection => this == running;

  /// Whether the queue is done with it. Terminal jobs stay in the list so the panel can show what happened; nothing but the user clears them.
  bool get isTerminal => this == done || this == failed;

  /// Whether it is still going to do something, a paused or a waiting job included.
  bool get isActive => !isTerminal;
}

/// The questions an install can stop at, in the order the install tests them (`docs/downloads.md` §10).
enum InstallQuestion {
  /// The archive is encrypted. Asked before the unpack.
  password,

  /// The archive is byte-identical to one already installed.
  alreadyInstalled,

  /// More than one folder came out of the archive.
  severalFolders,

  /// A planned mod looks like a patch for another mod.
  patch,
}

/// What a waiting job's row says about its question.
class InstallWait {
  const InstallWait(
    this.question, {
    this.folderCount = 0,
    this.installedAs = const <String>[],
    this.passwordFailed = false,
    this.patchRefused = false,
  });

  final InstallQuestion question;

  /// How many folders came out of the archive, for [InstallQuestion.severalFolders].
  final int folderCount;

  /// The library mods the identical archive was installed as, for [InstallQuestion.alreadyInstalled].
  final List<String> installedAs;

  /// The password given last did not open the archive, for [InstallQuestion.password].
  final bool passwordFailed;

  /// The patch question is asked again because the finish could not carry out its answer, for [InstallQuestion.patch].
  final bool patchRefused;
}

/// What a finished job came to, for the panel's Finished line.
enum JobOutcome {
  /// New mod folders went into the library ([DownloadJob.installed]).
  installed,

  /// An update run's job wrote a newer file over an installed mod.
  updated,

  /// An update run's job of the kind `UpdateKind.reinstall` wrote the installed file over the mod again.
  reinstalled,

  /// The mod a patch patches was written as the bottom of a new folder with the patch over it (`ModManagerService.importPatchOverBase`), or under a folder that exists (`writeFetchedBase`).
  baseInstalled,

  /// An addon's file was installed or written over the installed version, or is in its folder as one of its settings.
  addonInstalled,

  /// The archive is in the user's Downloads folder ([DownloadJob.archive]).
  saved,

  /// An install that put nothing in, such as one whose folders were all in the library already. The row says the result's headline ([DownloadJob.headline]).
  nothingInstalled,

  /// A patch-shaped file was placed on top of a mod, by an update run or by an install that made no new mod ([DownloadJob.installed]).
  patchAdded,

  /// An update run wrote nothing: the user skipped it at a question, or its folder could not be written at its turn ([DownloadJob.skipReason]).
  /// The row stays.
  skipped,

  /// An update run's write was undone. The row stays.
  undone,
}

/// The step an update download is on, while it is [DownloadJobState.updating].
enum UpdateStep {
  /// Unpacking the file and reading the folder it goes into.
  unpacking,

  /// A named base's download waits for the user to answer the archive's password or its folders.
  asking,

  /// An update run's job is unpacked and previewed, and waits for the install lane.
  unpacked,

  /// Writing the file over the mod, the old one kept as a snapshot.
  writing,
}

/// The step an install is on, while it is [DownloadJobState.installing].
enum InstallStage {
  /// Unpacking the archive and testing for the questions it may raise.
  unpacking,

  /// Importing the folders into the library, after every question has an answer.
  installing,
}

/// One download the app has been asked to make, and what became of it.
///
/// Immutable: the queue replaces jobs rather than mutating them, so a widget holding an old one renders an old frame instead of a half-updated object.
class DownloadJob {
  const DownloadJob({
    required this.seq,
    required this.request,
    required this.intent,
    required this.subject,
    required this.file,
    this.mod,
    this.characterId,
    this.characterMember,
    this.turnOn = false,
    this.state = DownloadJobState.queued,
    this.progress,
    this.error,
    this.result,
    this.resumed = false,
    this.wait,
    this.unpacked = const <String>[],
    this.prepared,
    this.password,
    this.updateStep,
    this.installStage,
    this.outcome,
    this.installed = const <String>[],
    this.filedUnder,
    this.headline,
    this.hotkeys = const <KeybindChange>[],
    this.finishedAt,
    this.update,
    this.updateWait,
    this.waited = false,
    this.deferred = false,
    this.stalled = false,
    this.stopOnSettle = false,
    this.skipReason,
    this.halt,
    this.report,
    this.modResults = const <UpdateModResult>[],
    this.writing,
  });

  /// Monotonic per session. Both the identity (a `Map` key, a `ValueKey`) and the order — the queue is first-in-first-out and this is what says so.
  final int seq;

  final DownloadRequest request;
  final DownloadIntent intent;

  /// What the download is *of*, for the panel and any notification. A mod name,
  /// never a filename: `remielleswimlite.rar` is not what the user asked for.
  final String subject;

  final GbFile file;

  /// The mod page the file came from. Required to install (it carries the character, the description and the gallery the import fills from);
  /// absent for [DownloadIntent.callerHandles], which needs none of it.
  final GbMod? mod;

  /// The character an install files every new mod under, as the mod page showed it when the button was pressed: the GameBanana category's,
  /// the one the user picked over it, or Unassigned (`unknownCharacterId`) for a page that names none, which the import honours rather than reading the folder names.
  /// Null would leave the import to read them, and no Browse install carries null. Also whose portrait leads the panel row and any notification.
  final String? characterId;

  /// The member of [characterId]'s agent the install files every new mod under, fixed at the press like the character:
  /// the GameBanana category's or the one the user picked with Change, and null for the whole agent.
  final String? characterMember;

  /// Whether an install turns its new mods on once they are in the library, the mod page's Turn on after installing.
  final bool turnOn;

  final DownloadJobState state;

  /// The last transfer snapshot. Null until the first one arrives, and kept after the transfer so a finished row can still show the size.
  final DownloadProgress? progress;

  /// Why it failed, when it did.
  final Object? error;

  /// What the transfer produced, from [DownloadJobState.downloaded] onwards.
  ///
  /// The whole result rather than just the file, because the install needs the in-stream md5 that came with it —
  /// free during the download and **unrecoverable** afterwards, since the archive is deleted once unpacked.
  final DownloadResult? result;

  /// Resumed from a pause and not started since, which puts it first of the queued jobs.
  final bool resumed;

  /// The question a [DownloadJobState.waiting] job stopped at.
  final InstallWait? wait;

  /// The folders the install unpacked into the system temp folder and holds until it ends. Empty before the unpack and while the archive waits for its password.
  final List<String> unpacked;

  /// What the install kept between its runs: the unpack's results and the answers so far.
  /// Owned by the install flow (`PreparedInstall` in `install_archive_flow.dart`), which is why it is opaque here: the queue only carries it.
  /// An update job keeps its stage's unpack here ([HoldsUnpack]).
  final Object? prepared;

  /// The password the user gave, held in memory until the unpack it was given for, and never written anywhere.
  final String? password;

  /// The step an update download is on, while [DownloadJobState.updating].
  final UpdateStep? updateStep;

  /// The step an install is on, while [DownloadJobState.installing].
  final InstallStage? installStage;

  /// What a finished job came to.
  final JobOutcome? outcome;

  /// The mod folders an install created or put a patch into, or an update wrote, by name.
  final List<String> installed;

  /// The character the install filed its mods under, Unknown included, which is where to look for them.
  final String? filedUnder;

  /// The result's headline, for an install that put nothing in.
  final String? headline;

  /// The hotkeys that an update of an addon changed. Those of an update run's job are in its [report].
  final List<KeybindChange> hotkeys;

  /// When it finished, for the Finished line's relative time.
  final DateTime? finishedAt;

  /// What a [DownloadIntent.update] job writes.
  final UpdateTask? update;

  /// The question a waiting update job stopped at.
  final UpdateWait? updateWait;

  /// The job has waited on a question and been answered ([hasWaited]).
  final bool waited;

  /// Sent to the end of the line: an update job whose transfer stalled, or one tried again.
  final bool deferred;

  /// The update job's transfer has stalled once since it was last asked for; a second stall fails it.
  final bool stalled;

  /// Cancel all was pressed while the update job was unpacking or writing: what the stage comes to ends the job,
  /// and a result that would keep it going drops it instead.
  final bool stopOnSettle;

  /// Why an update job ended as [JobOutcome.skipped].
  final UpdateSkipReason? skipReason;

  /// The halt holding this update job back, until Continue or Cancel all.
  final UpdateHalt? halt;

  /// What an update job's write did, opaque here (`UpdateReport`).
  final Object? report;

  /// What an ended update job came to for each of its mods, in the order of [UpdateTask.mods].
  /// Before it ends, the mods skipped at their questions while the job goes on.
  final List<UpdateModResult> modResults;

  /// The mod an update job is writing and the part of its write that has started, while [UpdateStep.writing].
  /// Null until the write reports its first step.
  final UpdateWriting? writing;

  /// The archive at its final name, once the transfer is done. For a job that ended as [JobOutcome.saved], where it was saved.
  File? get archive => result?.file;

  bool get isTerminal => state.isTerminal;

  /// A job of an update run.
  bool get isUpdate => intent == DownloadIntent.update;

  /// An update run's job that writes the installed file again ([UpdateKind.reinstall]).
  bool get isReinstall => update?.isReinstall ?? false;

  /// Whether it has waited on a question and been answered, which puts it ahead of the jobs that have not.
  /// An install keeps its answers in [prepared] only once it has waited; an update job holds its unpack there anyway.
  bool get hasWaited => waited || password != null || (!isUpdate && prepared != null);

  /// Whether it still waits on the update question numbered [asking] ([UpdateWait.asking]), the one an answer or a window is for.
  bool waitsOnUpdate(int asking) => state == DownloadJobState.waiting && updateWait?.asking == asking;

  /// Whether Cancel can stop it here and now.
  /// An install or an update between its unpack and its write has no safe stopping point,
  /// except an update job that is unpacked and waits for the install lane: it has left the unpack and not reached the write.
  bool get cancellable => switch (state) {
        DownloadJobState.queued ||
        DownloadJobState.running ||
        DownloadJobState.paused ||
        DownloadJobState.downloaded ||
        DownloadJobState.waiting =>
          true,
        DownloadJobState.updating => isUpdate && updateStep == UpdateStep.unpacked,
        DownloadJobState.installing || DownloadJobState.done || DownloadJobState.failed => false,
      };

  /// What an update job came to for the mod [modId]: once the job has ended,
  /// and before that only for a mod skipped at its question while the job goes on. Null otherwise, or when the job has no such mod.
  UpdateModResult? resultFor(String modId) {
    for (final result in modResults) {
      if (result.mod.modId == modId) return result;
    }
    return null;
  }

  /// Never blocked by the concurrency cap.
  ///
  /// A [DownloadIntent.callerHandles] job is the one the user is watching a wait window for, the base a dropped patch names, asked for a moment ago.
  /// Parked behind two background transfers, that window would say "waiting for a slot" until a download it has nothing to do with ended.
  /// An addon's file, asked for by a press on its card, is only a few hundred kilobytes, so it doesn't wait either.
  /// It still *counts* against the cap, so the next background job waits for it.
  bool get bypassesCap => intent == DownloadIntent.callerHandles;

  /// Whether the user can pause it: a background transfer. A named base's download runs behind its own window, which has Cancel, and an update run and an addon have Cancel and no Pause.
  bool get pausable =>
      state == DownloadJobState.running &&
      intent != DownloadIntent.callerHandles &&
      intent != DownloadIntent.update;

  DownloadJob copyWith({
    DownloadJobState? state,
    DownloadProgress? progress,
    Object? error,
    DownloadResult? result,
    bool? resumed,
    InstallWait? wait,
    List<String>? unpacked,
    Object? prepared,
    UpdateStep? updateStep,
    InstallStage? installStage,
    JobOutcome? outcome,
    List<String>? installed,
    String? filedUnder,
    String? headline,
    List<KeybindChange>? hotkeys,
    DateTime? finishedAt,
    UpdateTask? update,
    bool? waited,
    bool? stopOnSettle,
    UpdateSkipReason? skipReason,
    Object? report,
    List<UpdateModResult>? modResults,
  }) =>
      _rebuild(
        state: state,
        progress: progress,
        error: error,
        result: result,
        resumed: resumed,
        wait: wait == null ? null : (wait,),
        unpacked: unpacked,
        prepared: prepared,
        updateStep: updateStep,
        installStage: installStage,
        outcome: outcome,
        installed: installed,
        filedUnder: filedUnder,
        headline: headline,
        hotkeys: hotkeys,
        finishedAt: finishedAt,
        update: update,
        waited: waited,
        stopOnSettle: stopOnSettle,
        skipReason: skipReason,
        report: report,
        modResults: modResults,
      );

  /// The same job with its question and its password set as given, both of which `copyWith` cannot clear:
  /// a job leaving the wait drops its question, and a password goes once the unpack it was given for has run.
  DownloadJob withWait(InstallWait? wait, {String? password}) => _rebuild(wait: (wait,), password: (password,));

  /// [withWait] for an update job's question.
  DownloadJob withUpdateWait(UpdateWait? wait, {String? password}) => _rebuild(updateWait: (wait,), password: (password,));

  /// The same job out of its wait, an install's or an update's, holding [password] for the unpack it was given for.
  DownloadJob withNoQuestion({String? password}) => _rebuild(wait: (null,), updateWait: (null,), password: (password,));

  /// The same job filed under [characterId] and [characterMember].
  DownloadJob withFiling(String? characterId, String? characterMember) =>
      _rebuild(characterId: (characterId,), characterMember: (characterMember,));

  /// The same job held back by [halt], or let go when it is null.
  DownloadJob withHalt(UpdateHalt? halt) => _rebuild(halt: (halt,));

  /// The same job with its write's step as given, or none.
  DownloadJob withWriting(UpdateWriting? writing) => _rebuild(writing: (writing,));

  /// The same job, asked for again by a new press: what happens once the bytes land is the new press's, everything about the transfer stays.
  DownloadJob pressedAgain({
    required DownloadIntent intent,
    required String subject,
    required GbMod? mod,
    required String? characterId,
    required String? characterMember,
    required bool turnOn,
  }) =>
      _rebuild(
        intent: intent,
        subject: subject,
        mod: (mod,),
        characterId: (characterId,),
        characterMember: (characterMember,),
        turnOn: turnOn,
      );

  /// Clears the transfer's outcome so the job can be tried again from scratch.
  ///
  /// Separate from [copyWith] rather than a nullable flag on it: `copyWith` cannot express "set this back to null" without a sentinel,
  /// and a retry that silently kept the previous error is exactly the bug that would look fixed.
  ///
  /// An update job keeps what it is for, and is held by [halt] and nothing else:
  /// the caller passes the run's current halt, or the job's own when it goes on in the same life.
  /// [deferred] sends it to the end of the line, and [stalled] says the stall that sent it there was its first.
  DownloadJob restarted({bool deferred = false, bool stalled = false, UpdateHalt? halt}) => DownloadJob(
        seq: seq,
        request: request,
        intent: intent,
        subject: subject,
        file: file,
        mod: mod,
        characterId: characterId,
        characterMember: characterMember,
        turnOn: turnOn,
        update: update,
        halt: halt,
        deferred: deferred,
        stalled: stalled,
      );

  /// Every field as it is, but for those given. One that can be set to null is given in a record of one, so `(null,)` clears it.
  DownloadJob _rebuild({
    DownloadIntent? intent,
    String? subject,
    (GbMod?,)? mod,
    (String?,)? characterId,
    (String?,)? characterMember,
    bool? turnOn,
    DownloadJobState? state,
    DownloadProgress? progress,
    Object? error,
    DownloadResult? result,
    bool? resumed,
    (InstallWait?,)? wait,
    List<String>? unpacked,
    Object? prepared,
    (String?,)? password,
    UpdateStep? updateStep,
    InstallStage? installStage,
    JobOutcome? outcome,
    List<String>? installed,
    String? filedUnder,
    String? headline,
    List<KeybindChange>? hotkeys,
    DateTime? finishedAt,
    UpdateTask? update,
    (UpdateWait?,)? updateWait,
    bool? waited,
    bool? stopOnSettle,
    UpdateSkipReason? skipReason,
    (UpdateHalt?,)? halt,
    Object? report,
    List<UpdateModResult>? modResults,
    (UpdateWriting?,)? writing,
  }) =>
      DownloadJob(
        seq: seq,
        request: request,
        intent: intent ?? this.intent,
        subject: subject ?? this.subject,
        file: file,
        mod: mod == null ? this.mod : mod.$1,
        characterId: characterId == null ? this.characterId : characterId.$1,
        characterMember: characterMember == null ? this.characterMember : characterMember.$1,
        turnOn: turnOn ?? this.turnOn,
        state: state ?? this.state,
        progress: progress ?? this.progress,
        error: error ?? this.error,
        result: result ?? this.result,
        resumed: resumed ?? this.resumed,
        wait: wait == null ? this.wait : wait.$1,
        unpacked: unpacked ?? this.unpacked,
        prepared: prepared ?? this.prepared,
        password: password == null ? this.password : password.$1,
        updateStep: updateStep ?? this.updateStep,
        installStage: installStage ?? this.installStage,
        outcome: outcome ?? this.outcome,
        installed: installed ?? this.installed,
        filedUnder: filedUnder ?? this.filedUnder,
        headline: headline ?? this.headline,
        hotkeys: hotkeys ?? this.hotkeys,
        finishedAt: finishedAt ?? this.finishedAt,
        update: update ?? this.update,
        updateWait: updateWait == null ? this.updateWait : updateWait.$1,
        waited: waited ?? this.waited,
        deferred: deferred,
        stalled: stalled,
        stopOnSettle: stopOnSettle ?? this.stopOnSettle,
        skipReason: skipReason ?? this.skipReason,
        halt: halt == null ? this.halt : halt.$1,
        report: report ?? this.report,
        modResults: modResults ?? this.modResults,
        writing: writing == null ? this.writing : writing.$1,
      );
}
