/// **What the patch version being replaced put in the folder that the new one
/// no longer ships**, decided before anything is written.
///
/// A patch is written file by file over a base that stays, so it cannot be
/// wiped the way a base update wipes the folder: taking the base with it is
/// the destruction the whole layer exists to avoid. A file the last patch
/// version placed under a name the new one does not use would therefore be
/// left exactly where it was, and keep working — a renamed patch `.ini` doubles
/// the mod's hotkeys, and a texture it stopped overriding stays overridden.
///
/// Nothing is inferred. Each download records the files it laid down ([InstalledFile]),
/// so the answer is a set difference: recorded last time, not shipped this time.
/// What then happens to each path is the planner's (`layer_moves.dart`, `planPlacement`'s `dropped`): it comes out
/// the way Take out takes it. This decides only which paths go to it.
///
/// Pure, the shape `retention.dart` and `patch_removal.dart` use: the part worth
/// testing is which file gets which treatment, and that needs no folder.
library;

import '../../models/installed_file.dart';
import '../ini_resources.dart';

/// Which recorded files the new version leaves out, and which of those stay.
class DroppedFiles {
  const DroppedFiles({
    this.takeOut = const <String>[],
    this.stillNeeded = const <String>[],
  });

  static const DroppedFiles nothing = DroppedFiles();

  /// The record names them and the new version has no file by that name, so they come out of the layer, as the
  /// record spells them. One no longer in the folder is the planner's to name as gone.
  final List<String> takeOut;

  /// **The new version's own `.ini` points at this path and the archive does
  /// not carry the file**, so the file already there is what will satisfy it.
  ///
  /// Real, and not rare: an author who replaced only one component ships a
  /// fraction of what their own `.ini` references (8 of 36 on one real mod).
  /// Removing this file would take a working mod and break it on the update that was supposed to improve it — the one outcome worse
  /// than a leftover, so the leftover wins. It stays in the layer's record, so the folder holds no file no layer accounts for.
  final List<String> stillNeeded;
}

/// What comes out of the layer from [recorded] once [incoming] is written.
///
/// [recorded] is the file list of **the download being replaced** — the same
/// layer the new archive is going into, never the folder as a whole. [incoming]
/// is every path the new version lays down, and [onDisk] the folder as it stands
/// now; both normalised, because the loader is case-insensitive and a record
/// written on Windows may not agree with the folder's spelling.
///
/// [incomingReferences] is every path the new version's own `.ini` files point
/// at. A recorded file it still names, that the archive does not carry and the folder still has, is kept: the mod is
/// about to ask the loader for it.
///
/// Returns [DroppedFiles.nothing] for an empty record: this never infers anything from the folder.
DroppedFiles planDroppedFiles({
  required List<InstalledFile> recorded,
  required Set<String> incoming,
  required Set<String> onDisk,
  Set<String> incomingReferences = const <String>{},
}) {
  if (recorded.isEmpty) return DroppedFiles.nothing;

  final takeOut = <String>[];
  final stillNeeded = <String>[];
  for (final file in recorded) {
    final key = normalizeIniPath(file.path);
    // The ordinary overwrite. The new version has this file, so the copy
    // replaces it and there is nothing to decide.
    if (incoming.contains(key)) continue;
    // Ahead of the take out, because a mod that loads is worth more than a tidy one.
    if (onDisk.contains(key) && incomingReferences.contains(key)) {
      stillNeeded.add(file.path);
    } else {
      takeOut.add(file.path);
    }
  }
  return DroppedFiles(takeOut: takeOut, stillNeeded: stillNeeded);
}
