/// **Which write installs an update into this folder.**
///
/// A mod folder is a stack of downloads, and a layer's **position** decides how
/// it is written:
///
/// ```
///   the bottom layer updated → write it by layout, then the layers above back on top
///   any layer above it      → place it over what is below, by basename
/// ```
///
/// **Layout belongs to the bottom.** It decides where files live, and everything
/// above is placed onto it. Replaying the folder's recorded layout for a *patch*
/// archive writes its files beside the ones they should replace — the `.ini` goes
/// on loading the base's, nothing errors, and the update appears to have done
/// nothing at all.
///
/// **The index is the answer**, and `indexOf` is the whole decision. A role held
/// *relative* to a companion record is the rejected alternative: the two shapes
/// a mixed folder comes in put the same download in different records depending
/// on install order, so the same folder answers differently depending on which
/// half arrived first. The stack has no such ambiguity.
///
/// Pure, so the decision can be tested without a download, a folder or a dialog.
library;

import '../../models/mod_download.dart';
import '../../models/mod_origin.dart';

enum UpdateWriteKind {
  /// The bottom layer. Written by layout, with everything above it set aside and
  /// placed back.
  base,

  /// A layer above the bottom. Placed over what the folder already holds.
  patch,

  /// Nothing here can be written: the verdict is about a mod this folder does
  /// not claim to hold, and writing it would overwrite one mod with another.
  none,
}

class UpdateWriteRoute {
  const UpdateWriteRoute({
    required this.kind,
    this.asCompanion = false,
    this.patchFiles = const <String>[],
    this.flattensPatch = false,
    this.samePageTwice = false,
  });

  static const UpdateWriteRoute refused =
      UpdateWriteRoute(kind: UpdateWriteKind.none);

  /// Refused because the key names two patches from one page, and nothing says which of them the file is for.
  static const UpdateWriteRoute twoPatchesOfPage =
      UpdateWriteRoute(kind: UpdateWriteKind.none, samePageTwice: true);

  final UpdateWriteKind kind;

  /// Set on [twoPatchesOfPage], so the refusal can say why.
  final bool samePageTwice;

  /// Whether the file belongs to a layer **above the bottom** rather than to
  /// what the folder is.
  ///
  /// Decides which layer the installed file id is recorded against; stamping a
  /// patch's file id onto the bottom claims the folder is that other mod.
  final bool asCompanion;

  /// The files to set aside and place back, for a [kind] of
  /// [UpdateWriteKind.base] — every layer above the one being written.
  final List<String> patchFiles;

  /// **The patch in this folder cannot be put back**, because nothing records
  /// which files are its — a folder merged by hand, or installed before that
  /// record existed.
  ///
  /// The write is still offered: the base update is usually what the user wants
  /// and the snapshot makes it reversible. But it must not happen without that
  /// sentence on screen, because the loss is otherwise invisible — the folder
  /// looks complete either way.
  final bool flattensPatch;
}

/// The route for a verdict about the layer [subject] names, against the folder
/// described by [origin].
///
/// Refused for a layer this folder does not record: writing it would overwrite
/// one mod with another. Refused too when [subject] names two patches from one
/// page ([ModOrigin.namesTwoLayers]): the file would be written into whichever
/// the key reached, the other one's update included.
UpdateWriteRoute updateWriteRoute({
  required ModOrigin? origin,
  required DownloadKey? subject,
}) {
  if (origin == null || subject == null) return UpdateWriteRoute.refused;
  final index = origin.indexOf(subject);
  if (index < 0) return UpdateWriteRoute.refused;
  if (origin.namesTwoLayers(subject)) return UpdateWriteRoute.twoPatchesOfPage;

  if (index > 0) {
    // A layer above the bottom is placed onto what is below it, wherever it sits in the stack. Nothing is set aside:
    // the layers under it stay where they are, and where a layer above records a path the new version goes into this
    // layer's own copy rather than onto disk (`UpdateApplier.applyPatchInto`).
    return const UpdateWriteRoute(
      kind: UpdateWriteKind.patch,
      asCompanion: true,
    );
  }

  // The bottom layer. Everything above it comes off, the layout is replayed,
  // and they go back on — see `UpdateApplier.applyBaseThenPatch`.
  final patchFiles = origin.ingest?.patchFiles ?? const <String>[];
  return UpdateWriteRoute(
    kind: UpdateWriteKind.base,
    patchFiles: patchFiles,
    // **A patch is recorded and its files are not.** The recorded list is what
    // the aside reads, so an empty one over a folder that holds a patch means
    // the write cannot put it back.
    flattensPatch: patchFiles.isEmpty && origin.patches.isNotEmpty,
  );
}
