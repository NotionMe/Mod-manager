/// One mod folder an update is about to be written into.
///
/// A download can land in several folders at once — the members of a sibling group, one archive that installed as several mods ([`sibling_group.dart`](sibling_group.dart)) —
/// and every one of them needs its own preview, its own patch handling and its own result.
/// This is what the preparation, the write and the run's stages pass around, so none of them has to hold three parallel lists.
///
/// **The write parameters are per folder and not per download.**
/// Two members of one archive can hold different patches over the same mod, so `patchFiles` comes from each folder's own recorded stack.
library;

import '../../models/character_info.dart';
import '../origin_write.dart';
import 'sibling_group.dart';
import 'update_applier.dart';

class UpdateTarget {
  const UpdateTarget({
    required this.mod,
    required this.preview,
    this.patchFiles = const <String>[],
    this.flattensPatch = false,
    this.refusal,
  });

  final ModInfo mod;
  final UpdatePreview preview;

  /// This folder's recorded patch paths, set aside and placed back on top —
  /// see `UpdateWriteRoute.patchFiles`.
  final List<String> patchFiles;

  /// This folder holds a patch that **cannot be put back**, because nothing records which files are its.
  final bool flattensPatch;

  /// Why the group refuses this folder even though its own preview is fine.
  ///
  /// Only ever [SiblingRefusal.sourceCollision], and only for the mod the user pressed the button on: every other refusal is decided before a preview is taken.
  /// A collision is invisible from one folder — it needs two — so this is the one refusal a preview cannot carry itself.
  final SiblingRefusal? refusal;

  /// Whether this folder can be written at all. A member whose layout cannot be reconciled is refused with the reason.
  bool get canProceed => refusal == null && preview.canProceed;
}

/// What the write did to one folder.
///
/// Carried per folder rather than folded into a total, because a group write is **not all-or-nothing**:
/// each folder has its own snapshot and its own copy, so one failing leaves the others correctly updated. A single number could not say which.
class AppliedUpdate {
  const AppliedUpdate({required this.mod, required this.result, this.newLayer = false, this.writesStarted, this.recorded});

  final ModInfo mod;
  final UpdateApplyResult result;

  /// A patch placed as a new layer above the folder's own, which Take out removes whole by its uid ([UpdateApplyResult.layerUid]).
  /// False for a write by the wipe and for a patch layer's own new version.
  final bool newLayer;

  /// The folder's write counter as this write started, its own count included (`whileWritingModCounted`).
  /// Null when another write was running on the folder then, or when this one never started.
  final int? writesStarted;

  /// How the record after the write went, null when none was attempted because the write did not land.
  final OriginWriteResult? recorded;

  /// The new files are in the folder and its record still names what was there before.
  bool get notRecorded => result.success && recorded != null && !recorded!.ok;

  AppliedUpdate withRecorded(OriginWriteResult recorded) =>
      AppliedUpdate(mod: mod, result: result, newLayer: newLayer, writesStarted: writesStarted, recorded: recorded);
}

/// What a write into one or more folders adds up to.
///
/// What a caller asks after the write is about **what happened**, never how many folders were attempted (`applied.length`):
/// the two differ whenever a folder is left out at its turn or fails, and both are ordinary.
class GroupWriteOutcome {
  const GroupWriteOutcome({
    required this.settledMarks,
    required this.changed,
  });

  /// The folder ids whose "update available" mark this write settled, and nothing else may be cleared.
  ///
  /// **Empty for a repair**, which writes the version already installed: what the check found is still outstanding, so clearing its mark would lose the finding rather than take it.
  /// The user picked "Reinstall this version…" to get working files back and would watch the badge and the toolbar's count disappear with nothing having been updated.
  /// A write whose record was not saved settles nothing either: the record still names the old version.
  final Set<String> settledMarks;

  /// Whether any folder on disk is different, so the caller rescans. A failed *copy* still moved files; every other failure left its folder alone.
  final bool changed;
}

/// [reinstall] is the one thing about the *intent* this needs, and it lives here rather than at the call site so the rule sits with the tests that pin it.
GroupWriteOutcome summariseGroupWrite(
  List<AppliedUpdate> applied, {
  bool reinstall = false,
}) {
  return GroupWriteOutcome(
    settledMarks: reinstall
        ? const <String>{}
        : {
            for (final entry in applied)
              if (entry.result.success && !entry.notRecorded) entry.mod.id,
          },
    changed: applied.any((entry) =>
        entry.result.success ||
        entry.result.failure == UpdateApplyFailure.copy),
  );
}
