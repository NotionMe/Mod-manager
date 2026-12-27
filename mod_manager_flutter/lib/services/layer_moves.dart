/// **Which files move where when the layer on top at a path changes**, decided before anything is touched.
///
/// One rule says where every version of a shared file is: for every path a patch records, the topmost layer recording
/// it has its version on disk, and every other layer recording it has its version in its own store
/// (`.zenith/layers/<uid>/<path>.orig`). The base counts as recording a path when a patch there says
/// `replaced`. A reorder, a Take out and a placement each change which layer is on top somewhere, and the plans here are
/// the moves that keep the rule true. Pure, so it is tested without a folder; `LayerStore` performs the moves.
///
/// Rules every plan follows:
///
/// - **A path not on disk is left alone** and named in [LayerMovePlan.gone]: the user deleting a file is an edit.
/// - **Keeps and stashes come before raises and writes; deletes, then drops, come last.** A failure part-way then
///   leaves a file where it was rather than a hole. A reorder goes path by path, a stash then its raise, since each
///   path is independent and its pair is what a roll-back undoes.
/// - **A copy coming back onto disk is one [Raise]**, so it leaves its store only once it is in place, and a failed
///   one is still held.
/// - **A move needing a copy no store holds is never invented.** A reorder that would raise one is refused; a Take out
///   leaves the file as the patch made it and names it in [LayerMovePlan.unrecoverable].
library;

import '../models/installed_file.dart';
import '../models/layer_uid.dart';
import '../models/mod_download.dart';
import '../models/mod_origin.dart';
import 'folder_contents.dart';
import 'ini_resources.dart';

/// One layer as the planner sees it.
class LayerView {
  const LayerView({
    required this.uid,
    required this.isBase,
    this.files = const <String, InstalledFile>{},
  });

  /// [download] at the bottom of the stack or not, or null when it has no uid yet.
  static LayerView? of(ModDownload download, {required bool isBase}) {
    final uid = download.uid;
    if (uid == null) return null;
    return LayerView(
      uid: uid,
      isBase: isBase,
      files: {for (final file in download.files) normalizeIniPath(file.path): file},
    );
  }

  final String uid;
  final bool isBase;

  /// The layer's record, keyed by normalised path; each entry keeps the record's spelling and role.
  final Map<String, InstalledFile> files;
}

/// The copies a folder's stores hold and the folder as it stands, read whole (`LayerStore.readFolder`).
typedef LayerFolder = ({Set<(String, String)> held, FolderContents onDisk});

/// The stack and the folder a plan is made against.
class LayerFacts {
  const LayerFacts({
    required this.stack,
    this.held = const <(String, String)>{},
    this.onDisk = FolderContents.empty,
  });

  /// The facts for [origin], or null when a layer has no uid yet, which only a record nothing has named can have.
  static LayerFacts? of(
    ModOrigin origin, {
    Set<(String, String)> held = const <(String, String)>{},
    FolderContents onDisk = FolderContents.empty,
  }) {
    final stack = <LayerView>[];
    for (var i = 0; i < origin.downloads.length; i++) {
      final view = LayerView.of(origin.downloads[i], isBase: i == 0);
      if (view == null) return null;
      stack.add(view);
    }
    return LayerFacts(stack: stack, held: held, onDisk: onDisk);
  }

  /// [of], with [folder] as read.
  static LayerFacts? ofFolder(ModOrigin origin, LayerFolder folder) =>
      of(origin, held: folder.held, onDisk: folder.onDisk);

  /// Bottom first; index 0 is the base.
  final List<LayerView> stack;

  /// Every `(uid, normalised path)` a store holds a copy of, as the stores say rather than as the record claims.
  final Set<(String, String)> held;

  /// The folder as it stands.
  final FolderContents onDisk;

  bool holds(String uid, String key) => held.contains((uid, key));

  int indexOf(String uid) => stack.indexWhere((layer) => layer.uid == uid);
}

/// One step of a plan. [path] is spelled as on disk where the file is there, else as the record spells it.
sealed class LayerMove {
  const LayerMove(this.path, [this.uid]);

  final String path;

  /// Whose store the move reads or writes; null for a move on the disk alone.
  final String? uid;

  @override
  bool operator ==(Object other) =>
      other is LayerMove && other.runtimeType == runtimeType && other.uid == uid && other.path == path;

  @override
  int get hashCode => Object.hash(runtimeType, uid, path);

  @override
  String toString() => '$runtimeType(${uid == null ? '' : '$uid, '}$path)';
}

/// Copy the file on disk into [uid]'s store, replacing what it held.
final class Keep extends LayerMove {
  const Keep(String uid, String path) : super(path, uid);
}

/// Rename the file on disk into [uid]'s store.
final class Stash extends LayerMove {
  const Stash(String uid, String path) : super(path, uid);
}

/// Rename [uid]'s stored copy onto disk, replacing any file there.
final class Raise extends LayerMove {
  const Raise(String uid, String path) : super(path, uid);
}

/// Write the incoming file into [uid]'s store rather than over the disk, since a layer above records the path.
final class Put extends LayerMove {
  const Put(String uid, String path) : super(path, uid);
}

/// Write the incoming file onto disk.
final class Write extends LayerMove {
  const Write(super.path);
}

/// Delete the file on disk.
final class Delete extends LayerMove {
  const Delete(super.path);
}

/// Delete [uid]'s stored copy.
final class Drop extends LayerMove {
  const Drop(String uid, String path) : super(path, uid);
}

/// A reorder that cannot run: [uid]'s copy of [path] is in no store, so it cannot go on top of [over].
class LayerRefusal {
  const LayerRefusal({required this.uid, required this.path, required this.over});

  final String uid;
  final String path;
  final String over;

  @override
  bool operator ==(Object other) =>
      other is LayerRefusal && other.uid == uid && other.path == path && other.over == over;

  @override
  int get hashCode => Object.hash(uid, path, over);

  @override
  String toString() => 'LayerRefusal($uid over $over at $path)';
}

/// The paths where a reorder puts [now]'s version in place of [was]'s, for the dialog's line.
class LayerSwap {
  const LayerSwap({required this.now, required this.was, required this.paths});

  final String now;
  final String was;
  final List<String> paths;
}

/// What one write will move, in order, and what it leaves alone.
class LayerMovePlan {
  const LayerMovePlan({
    this.moves = const <LayerMove>[],
    this.refused = const <LayerRefusal>[],
    this.unrecoverable = const <String>[],
    this.covered = const <String>[],
    this.gone = const <String>[],
    this.swaps = const <LayerSwap>[],
  });

  static const LayerMovePlan nothing = LayerMovePlan();

  final List<LayerMove> moves;

  /// Reorder only. Any entry means the reorder must not start.
  final List<LayerRefusal> refused;

  /// Paths where the layer was on top and the copy under it is in no store, so the file stays as the layer left it.
  final List<String> unrecoverable;

  /// Paths a layer above also records: the file there is that layer's and stays.
  final List<String> covered;

  /// Recorded paths no longer in the folder, left alone.
  final List<String> gone;

  /// Reorder only: the moved paths grouped by the pair of layers they swap.
  final List<LayerSwap> swaps;

  bool get isRefused => refused.isNotEmpty;
}

/// The uids of the layers recording [path], bottom first.
List<String> ownersAt(List<LayerView> stack, String path) {
  final key = normalizeIniPath(path);
  final replacedByPatch = stack.any(
    (layer) => !layer.isBase && layer.files[key]?.role == InstalledFileRole.replaced,
  );
  return [
    for (final layer in stack)
      if (layer.isBase ? replacedByPatch : layer.files.containsKey(key)) layer.uid,
  ];
}

/// The role a layer newly placed at [path] records: that of the lowest patch already recording it, so every layer at
/// a path agrees; with none, whether the path was [occupied].
InstalledFileRole roleAt(List<LayerView> stack, String path, {required bool occupied}) {
  final key = normalizeIniPath(path);
  for (final layer in stack) {
    if (layer.isBase) continue;
    if (layer.files[key] case final file?) return file.role;
  }
  return occupied ? InstalledFileRole.replaced : InstalledFileRole.added;
}

/// The moves that put the patches named in [order] in that order, bottom first.
///
/// [order] is read by [orderPatches], as [ModOrigin.withPatchOrder] reads it: the named patches take the places they
/// hold now, in the new order, and any other layer stays where it is. At each path whose top changes, the old top's file
/// is stashed and the new top's raised; one whose new top's copy is in no store refuses the whole reorder.
LayerMovePlan planReorder(LayerFacts facts, List<String> order) {
  final after = orderPatches(facts.stack, (layer) => layer.uid, order);
  final moves = <LayerMove>[];
  final refused = <LayerRefusal>[];
  final gone = <String>[];
  final swaps = <(String, String), List<String>>{};
  for (final key in _patchPaths(facts.stack)) {
    final was = ownersAt(facts.stack, key).last;
    final now = ownersAt(after, key).last;
    if (was == now) continue;
    final path = _spelled(facts, key);
    if (!facts.onDisk.files.contains(key)) {
      gone.add(path);
    } else if (!facts.holds(now, key)) {
      refused.add(LayerRefusal(uid: now, path: path, over: was));
    } else {
      moves
        ..add(Stash(was, path))
        ..add(Raise(now, path));
      swaps.putIfAbsent((now, was), () => <String>[]).add(path);
    }
  }
  return LayerMovePlan(
    moves: moves,
    refused: refused,
    gone: gone,
    swaps: [
      for (final MapEntry(key: (now, was), value: paths) in swaps.entries)
        LayerSwap(now: now, was: was, paths: paths),
    ],
  );
}

/// The moves that take the patch [uid] out, wherever it sits.
///
/// Where it is on top, the copy of the layer under it is raised out of that layer's store, or the file is deleted when
/// no layer is under it. Where a layer above records the path, nothing on disk changes. The patch's own store is
/// not in the moves: it goes whole after them (`LayerStore.discardUnnamed`). The base is never taken out, so
/// it, or a uid not in the stack, plans nothing.
LayerMovePlan planTakeOut(LayerFacts facts, String uid) {
  final index = facts.indexOf(uid);
  if (index <= 0) return LayerMovePlan.nothing;
  final out = _TakeOut(facts);
  for (final key in facts.stack[index].files.keys) {
    out.path(uid, key);
  }
  return out.plan();
}

/// The moves that place [incoming] as layer [uid]'s files: a new layer on top when [uid] is not in the stack, else that
/// layer's own update in its place.
///
/// An incoming path a layer above records goes into [uid]'s store ([Put]); any other goes onto disk ([Write]), keeping
/// the file there under its owner first when the path is new to [uid]. Its owner is the topmost layer recording it, or
/// the base when none does. [dropped] are paths [uid] records and the new version does not place, after the caller's own
/// refusals; each comes out as a Take out of that one path would take it, and where a layer above records it, [uid]'s
/// own copy leaves its store.
///
/// A path already on disk is spelled as the folder spells it, so a write in another case replaces that file rather than
/// adding a second beside it, and a new file's folders that exist are spelled as the folder spells them, so it lands
/// in that folder rather than in a second one the loader would not find it in on Linux. The caller matches each move to
/// its incoming file by normalised path.
LayerMovePlan planPlacement(
  LayerFacts facts,
  String uid,
  List<String> incoming, {
  List<String> dropped = const <String>[],
}) {
  final index = facts.indexOf(uid);
  final above = index < 0 ? const <LayerView>[] : facts.stack.sublist(index + 1);
  final own = index < 0 ? null : facts.stack[index];
  final keeps = <LayerMove>[];
  final writes = <LayerMove>[];
  for (final path in incoming) {
    final key = normalizeIniPath(path);
    final spelled = facts.onDisk.actualPaths[key] ?? _inFoldersOnDisk(facts.onDisk, path);
    if (above.any((layer) => layer.files.containsKey(key))) {
      writes.add(Put(uid, spelled));
      continue;
    }
    if (facts.onDisk.files.contains(key) && !(own?.files.containsKey(key) ?? false)) {
      final owner = _ownerOnDisk(facts.stack, key);
      if (owner != null && owner != uid) keeps.add(Keep(owner, spelled));
    }
    writes.add(Write(spelled));
  }
  // The layer stays, so its own copy of a covered path leaves its store here rather than with the whole store.
  final out = _TakeOut(facts, dropOwnCovered: true);
  if (own != null) {
    for (final path in dropped) {
      final key = normalizeIniPath(path);
      if (own.files.containsKey(key)) out.path(uid, key);
    }
  }
  final takeOut = out.plan();
  return LayerMovePlan(
    moves: [...keeps, ...writes, ...takeOut.moves],
    unrecoverable: takeOut.unrecoverable,
    covered: takeOut.covered,
    gone: takeOut.gone,
  );
}

/// [origin] as every plan reads it: each layer named ([ModOrigin.withLayerUids]) and roles base-relative
/// ([withBaseRelativeRoles]). The same object when neither changes anything, so a caller can tell whether to save.
ModOrigin withLayersInLine(ModOrigin origin) => withBaseRelativeRoles(origin.withLayerUids());

/// [origin] with base-relative roles: every patch recording a path takes the role of the lowest patch recording it.
///
/// `replaced` then means the base has a version of the path, whichever patch went on first. Safe on a record no
/// reorder has touched, since the lowest patch at a path was placed directly over the base. The same object when no
/// role changes.
ModOrigin withBaseRelativeRoles(ModOrigin origin) {
  final lowest = <String, InstalledFileRole>{};
  for (final patch in origin.patches) {
    for (final file in patch.files) {
      lowest.putIfAbsent(normalizeIniPath(file.path), () => file.role);
    }
  }
  InstalledFileRole roleOf(InstalledFile file) => lowest[normalizeIniPath(file.path)]!;
  bool agrees(ModDownload patch) => patch.files.every((file) => roleOf(file) == file.role);
  if (origin.patches.every(agrees)) return origin;
  return origin.copyWith(downloads: [
    origin.downloads.first,
    for (final patch in origin.patches)
      if (agrees(patch))
        patch
      else
        patch.copyWith(files: [
          for (final file in patch.files) InstalledFile(path: file.path, bytes: file.bytes, role: roleOf(file)),
        ]),
  ]);
}

/// Collects a Take out path by path, then orders its moves: raises, deletes, drops.
class _TakeOut {
  _TakeOut(this.facts, {this.dropOwnCovered = false});

  final LayerFacts facts;
  final bool dropOwnCovered;
  final List<LayerMove> _raises = [];
  final List<LayerMove> _deletes = [];
  final List<LayerMove> _drops = [];
  final List<String> _unrecoverable = [];
  final List<String> _covered = [];
  final List<String> _gone = [];

  void path(String uid, String key) {
    final path = _spelled(facts, key);
    if (!facts.onDisk.files.contains(key)) {
      _gone.add(path);
      return;
    }
    final owners = ownersAt(facts.stack, key);
    // -1 for the base when no patch replaces its file; with no owner at all nothing is under it, and the file is deleted.
    final at = owners.indexOf(uid);
    if (at < owners.length - 1) {
      _covered.add(path);
      if (dropOwnCovered && facts.holds(uid, key)) _drops.add(Drop(uid, path));
    } else if (at <= 0) {
      _deletes.add(Delete(path));
    } else if (facts.holds(owners[at - 1], key)) {
      _raises.add(Raise(owners[at - 1], path));
    } else {
      _unrecoverable.add(path);
    }
  }

  LayerMovePlan plan() => LayerMovePlan(
        moves: [..._raises, ..._deletes, ..._drops],
        unrecoverable: _unrecoverable,
        covered: _covered,
        gone: _gone,
      );
}

/// Whose version the file on disk at [key] is: the topmost layer recording it, else the base.
String? _ownerOnDisk(List<LayerView> stack, String key) {
  final owners = ownersAt(stack, key);
  if (owners.isNotEmpty) return owners.last;
  return stack.isEmpty ? null : stack.first.uid;
}

/// Every path a patch records, normalised, in stack and record order.
Iterable<String> _patchPaths(List<LayerView> stack) {
  final seen = <String>{};
  return [
    for (final layer in stack)
      if (!layer.isBase)
        for (final key in layer.files.keys)
          if (seen.add(key)) key,
  ];
}

/// [path], a file not on disk, with its longest leading folder that is on disk spelled as the disk spells it.
String _inFoldersOnDisk(FolderContents onDisk, String path) {
  final segments = path.split('/');
  for (var i = segments.length - 1; i > 0; i--) {
    final folder = onDisk.actualPaths[normalizeIniPath(segments.take(i).join('/'))];
    if (folder != null) return [folder, ...segments.skip(i)].join('/');
  }
  return path;
}

/// [key] as spelled on disk, else as the topmost layer recording it spells it.
String _spelled(LayerFacts facts, String key) {
  if (facts.onDisk.actualPaths[key] case final onDisk?) return onDisk;
  for (final layer in facts.stack.reversed) {
    if (layer.files[key] case final file?) return file.path;
  }
  return key;
}
