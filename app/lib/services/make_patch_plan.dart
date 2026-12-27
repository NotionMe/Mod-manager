/// Make this a patch for…'s rules that need no disk (`docs/applying-updates.md`, Making an installed mod a patch):
/// which mods offer it, and the layer a mod becomes when it is put into another.
library;

import '../models/mod_download.dart';
import '../models/mod_origin.dart';
import '../models/origin_enums.dart';
import 'download/download_job.dart';
import 'download/queue_policy.dart';
import 'folder_contents.dart';
import 'patch_refusal.dart';

/// Whether a mod whose record is [origin] offers Make this a patch for…: its folder records at most one download. A
/// folder with no record, an ordinary mod and a patch with nothing named under it do; a folder already holding a mod
/// and a patch is two downloads, and making it a patch of a third would take its stack apart.
bool canMakePatch(ModOrigin? origin) => (origin?.downloads.length ?? 0) <= 1;

/// Whether Make this a patch for… waits for the folder [modId]: another write is [writing] it, or an update job of
/// [jobs] that has not ended writes it, which would find its layer moved under a patch, or its folder gone.
bool makePatchWaitsFor(String modId, {required bool writing, required List<DownloadJob> jobs}) =>
    writing || folderInRun(jobs, modId);

/// Why the mod's own folder, read as [contents], can't be made a patch either way; null when it can. [contents] is null
/// for a walk that could not finish ([readWholeFolderContents]), whose files are not known, and a folder holding only
/// its sidecar has none: a layer of either would record nothing, and the first answer would then trash the folder.
PatchRefusal? ownFolderRefusal(FolderContents? contents) => switch (contents) {
      null => PatchRefusal.unreadablePatch,
      FolderContents(:final files) when files.isEmpty => PatchRefusal.emptyPatch,
      _ => null,
    };

/// Whether the mod a record describes is followed on GameBanana as a layer: it has a page and is not marked Local.
bool tracksAsLayer(ModOrigin? origin) =>
    origin?.base?.modId != null && origin?.tracking != OriginTracking.off;

/// The layer the mod [origin] describes becomes on top of another mod, its uid and files left to the write.
///
/// The mod's own download record when it has a page and is not Local, so its page, file, version, confidences and
/// dismissal carry over and its update check moves with it. Otherwise a layer with no page, named as the mod was
/// recorded or else as its folder [folderName]: tracking is the folder's own switch, so a Local mod's page would be
/// checked once it sat in a folder that is not Local.
ModDownload patchLayerOf(ModOrigin? origin, {required String folderName}) {
  final base = origin?.base;
  if (base == null || !tracksAsLayer(origin)) return ModDownload(name: base?.name ?? folderName);
  return ModDownload(
    modId: base.modId,
    modIdConfidence: base.modIdConfidence,
    name: base.name,
    fileId: base.fileId,
    version: base.version,
    versionLabel: base.versionLabel,
    fileName: base.fileName,
    fileUploadedAt: base.fileUploadedAt,
    versionConfidence: base.versionConfidence,
    archiveMd5: base.archiveMd5,
    baselineRemoteDate: base.baselineRemoteDate,
    updatesDismissedUntil: base.updatesDismissedUntil,
  );
}
