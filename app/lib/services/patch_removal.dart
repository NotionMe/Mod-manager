/// **Taking a patch back out of a folder**, decided before anything is touched.
///
/// Pure, and separate from the write for the reason `retention.dart` is: the
/// part worth testing is which files get which treatment, and that needs no
/// filesystem and no mod folder. The planner (`layer_moves.dart`, `planTakeOut`) decides each path; this is that plan
/// as the confirmation counts it. The applier plans again at the write, against the folder as it is then.
library;

import '../models/mod_download.dart';
import '../models/mod_origin.dart';
import 'folder_contents.dart';
import 'layer_moves.dart';

/// What removing one patch will do, file by file.
class PatchRemovalPlan {
  const PatchRemovalPlan({
    this.delete = const <String>[],
    this.restore = const <String>[],
    this.gone = const <String>[],
    this.unrecoverable = const <String>[],
    this.covered = const <String>[],
  });

  static const PatchRemovalPlan nothing = PatchRemovalPlan();

  /// The patch is on top there and nothing is under it, so they go.
  final List<String> delete;

  /// The patch is on top there, and the copy of the layer under it comes back.
  final List<String> restore;

  /// Recorded, and no longer in the folder.
  ///
  /// **Skipped, never restored.** The record says what the app wrote, so the
  /// user having deleted one since is an edit rather than damage. Named so the
  /// removal can say it did less than the record implies.
  final List<String> gone;

  /// The patch is on top there and **the copy under it is in no store**, so the file stays where it is.
  ///
  /// Deleting these would take the mod's file with the patch and leave a hole; leaving them keeps a patched file in a
  /// folder that no longer claims to be patched, which is the recoverable half of a bad choice — and the one the user
  /// is told about.
  final List<String> unrecoverable;

  /// A patch above this one records them too, so the file there is that patch's and stays; only this patch's copy
  /// leaves its store.
  final List<String> covered;

  bool get isEmpty =>
      delete.isEmpty && restore.isEmpty && gone.isEmpty && unrecoverable.isEmpty && covered.isEmpty;

  /// Whether performing this would change a file on disk.
  bool get touchesFiles => delete.isNotEmpty || restore.isNotEmpty;

  /// Whether the folder is left holding files the patch put there.
  bool get leavesPatchBehind => unrecoverable.isNotEmpty;
}

/// What removing [patch] from [origin] would do.
///
/// [onDisk] is the folder as it stands, so a recorded file that is gone is reported rather than acted on. [held] is
/// every `(uid, normalised path)` the stores hold, asked of them rather than read off the record. A layer the record
/// has not named yet is planned as if it had a uid of its own, which no store can hold a copy under.
///
/// Returns [PatchRemovalPlan.nothing] for a patch this folder does not record, the base, or one with no file registry:
/// a folder merged by hand has no way to tell the patch's files from the mod's, and guessing would delete the mod.
PatchRemovalPlan planPatchRemoval({
  required ModOrigin? origin,
  required ModDownload patch,
  required FolderContents onDisk,
  required Set<(String, String)> held,
}) {
  if (origin == null || patch.files.isEmpty) return PatchRemovalPlan.nothing;
  final index = _indexIn(origin, patch);
  if (index <= 0) return PatchRemovalPlan.nothing;
  final named = origin.withLayerUids();
  final facts = LayerFacts.of(named, held: held, onDisk: onDisk);
  if (facts == null) return PatchRemovalPlan.nothing;
  final plan = planTakeOut(facts, named.downloads[index].uid!);
  return PatchRemovalPlan(
    delete: [for (final move in plan.moves) if (move is Delete) move.path],
    restore: [for (final move in plan.moves) if (move is Raise) move.path],
    gone: plan.gone,
    unrecoverable: plan.unrecoverable,
    covered: plan.covered,
  );
}

/// [patch]'s layer in [origin]: the one with its uid, or, for a [patch] read before its layer was named, the patch
/// equal to it but for the uid. Never the bottom layer, which is what the folder *is*.
ModDownload? layerIn(ModOrigin origin, ModDownload patch) {
  final index = _indexIn(origin, patch);
  return index <= 0 ? null : origin.downloads[index];
}

int _indexIn(ModOrigin origin, ModDownload patch) {
  final downloads = origin.downloads;
  if (patch.uid case final uid?) return downloads.indexWhere((download) => download.uid == uid);
  return downloads.indexWhere((download) => download.withUid(null) == patch);
}

/// Every patch in this folder that can be taken out, topmost first, the order the menu lists them in.
///
/// Any patch with a file registry, wherever it sits and whether it has a page or was dragged in: each layer's version
/// of a shared file is kept under that layer, so taking out a patch under another changes nothing the upper one owns.
/// A layer with no file registry is excluded: it is recorded, it may be checked for updates, and it cannot be removed,
/// because nothing says which of the folder's files are its.
List<ModDownload> removablePatches(ModOrigin? origin) => [
      for (final patch in (origin?.patches ?? const <ModDownload>[]).reversed)
        if (patch.hasFileRecord) patch,
    ];
