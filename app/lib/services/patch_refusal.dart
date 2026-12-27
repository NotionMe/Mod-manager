/// Why a patch can't go where it was answered to go, and the one check that says so (`docs/origin-tracking.md` §10).
///
/// A refusal installs nothing: the patch question is asked again with the reason on the refused answer.
library;

import 'folder_contents.dart';
import 'patch_placement.dart';

/// Why a patch could not be written into the mod that was chosen for it.
///
/// Told apart because they call for different things from the user.
enum PatchRefusal {
  /// Nothing in the patch matches anything in the target — almost certainly the
  /// wrong mod. A snapshot is not a reason to find out the expensive way.
  wrongMod,

  /// The target holds its own files **twice** (`sfw/body.dds` beside
  /// `nsfw/body.dds`). No install path creates that shape: the import picker
  /// settles separate-or-combined before anything is copied. So it was
  /// assembled by hand outside that flow, and a patch written blind into a
  /// folder that is already wrong makes it worse rather than better — the
  /// folder is what needs sorting out, not this install.
  brokenMod,

  /// The chosen folder is not there any more.
  goneMod,

  /// The base file named for a new mod holds the patch's files twice, so the patch has no one place to go over it.
  brokenBase,

  /// The base file named for a new mod gives no folder that can be written as the mod, so there is nothing for the
  /// patch to go over.
  unusableBase,

  /// The patch is a library mod whose folder could not be read whole (Make this a patch for…), so its files are not
  /// known and nothing of it can be placed.
  unreadablePatch,

  /// The patch is a library mod whose folder holds no files of its own (Make this a patch for…): a layer of it would
  /// record nothing, and its folder would still go to the trash.
  emptyPatch,
}

/// One refused answer, with the names its sentence needs.
class PatchRefused {
  const PatchRefused(this.reason, this.mod, {this.file});

  final PatchRefusal reason;

  /// The mod the patch was answered to go into, or the named base's page, as the user knows it.
  final String mod;

  /// The base's file name, for [PatchRefusal.brokenBase] and [PatchRefusal.unusableBase].
  final String? file;

  /// The l10n key of the sentence that says why, which takes `{patch}`, `{mod}` and, for a base, `{file}`.
  String get messageKey => switch (reason) {
        PatchRefusal.wrongMod => 'mods.patch_refusal.wrong_mod',
        PatchRefusal.brokenMod => 'mods.patch_refusal.broken_mod',
        PatchRefusal.goneMod => 'mods.patch_refusal.gone_mod',
        PatchRefusal.brokenBase => 'mods.patch_refusal.broken_base',
        PatchRefusal.unusableBase => 'mods.patch_refusal.unusable_base',
        PatchRefusal.unreadablePatch => 'mods.patch_refusal.unreadable_patch',
        PatchRefusal.emptyPatch => 'mods.patch_refusal.empty_patch',
      };
}

/// Whether a patch of [incoming] can go into a folder of [existing], null when it can; [existing] is null for a folder
/// that is not there.
PatchRefusal? patchRefusalFor({required FolderContents incoming, required FolderContents? existing}) =>
    checkPatchPlacement(incoming: incoming, existing: existing).refusal;

/// [patchRefusalFor], with the placement it resolved: exactly one of the two is set, the placement when the patch can
/// go into [existing].
({PatchRefusal? refusal, PatchPlacement? placement}) checkPatchPlacement({
  required FolderContents incoming,
  required FolderContents? existing,
}) {
  if (existing == null) return (refusal: PatchRefusal.goneMod, placement: null);
  final placement = resolvePatchPlacement(incoming: incoming.files, target: existing.files);
  if (placement.needsChoice) return (refusal: PatchRefusal.brokenMod, placement: null);
  if (placement.matchedNothing) return (refusal: PatchRefusal.wrongMod, placement: null);
  return (refusal: null, placement: placement);
}
