import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

import '../core/constants.dart';
import '../models/installed_file.dart';
import '../models/mod_origin.dart';
import '../utils/directory_copy.dart';
import 'folder_contents.dart';
import 'ini_resources.dart';
import 'layer_moves.dart';
import 'log/logger.dart';

final Logger _log = Logger('patch.store');
final Logger _files = Logger('fileops');

/// **Each layer's own version of the files it shares with another layer**, kept in the mod folder under the layer's uid:
///
/// ```
/// <mod>/.zzz-mod-manager/layers/<layer uid>/Textures/Body.dds.orig
/// ```
///
/// Which version belongs where is `layer_moves.dart`'s rule; this performs its moves. In the folder because the
/// filesystem is then the bookkeeping, and suffixed because the loader reads every `.ini` under the mod's tree
/// (`docs/applying-updates.md` §5). Copies ([keep], [put]) leave the file they copy in place; renames ([stash], [raise],
/// [rename]) need no free space, and [raise] replaces the file on disk with the stored copy. Every operation reports
/// whether it worked rather than throwing.
///
/// A stored copy is found case-insensitively, since the loader compares paths that way and a record's spelling can
/// differ from the one the copy was stored under.
///
/// A reorder's journal ([LayerJournal]) sits beside the stores as `layers/moving.json`.
class LayerStore {
  /// [_rename] is the one rename every move tries first, a seam for a test that refuses it.
  const LayerStore({this._rename = _renameFile});

  final Future<void> Function(File source, String target) _rename;

  static const String suffix = '.orig';

  /// A copy on its way to a move's target, renamed over it once whole.
  static const String _partSuffix = '.zenith-moving';

  static const String _dirName = 'layers';

  /// The reorder's journal, beside the stores; no uid can be this name.
  static const String _journalName = 'moving.json';

  /// The store of development builds, keyed by the patch that displaced a file. Only [convertLegacy], [discardAll] and [matchTo] touch it.
  static const String _legacyDirName = 'replaced';

  /// Whether [relativePath], relative to a mod folder, is in the stores.
  static bool holds(String relativePath) => [_dirName, _legacyDirName]
      .any((dir) => relativePath.toLowerCase().startsWith('${AppConstants.modMetadataDirName}/$dir/'.toLowerCase()));

  static Directory rootOf(Directory modFolder) =>
      Directory(path.join(modFolder.path, AppConstants.modMetadataDirName, _dirName));

  static Directory directoryFor(Directory modFolder, String uid) => Directory(path.join(rootOf(modFolder).path, uid));

  /// Copies the file on disk at [relativePath] into [uid]'s store, replacing what it held.
  Future<bool> keep({required Directory modFolder, required String uid, required String relativePath}) =>
      _copy('keep', _live(modFolder, relativePath), () => _target(modFolder, uid, relativePath), uid, relativePath);

  /// Copies [source], an incoming file, into [uid]'s store at [relativePath], replacing what it held. A copy that fails throws.
  Future<void> put({
    required Directory modFolder,
    required String uid,
    required String relativePath,
    required File source,
  }) async {
    final to = await _target(modFolder, uid, relativePath);
    await to.parent.create(recursive: true);
    await copyKeepingTime(source, to.path);
    _files.debug('copied a layer\'s file', fields: {'op': 'put', 'layer': uid, 'from': source.path, 'to': to.path});
  }

  /// Renames the file on disk at [relativePath] into [uid]'s store, replacing what it held.
  Future<bool> stash({required Directory modFolder, required String uid, required String relativePath}) =>
      _move('stash', _live(modFolder, relativePath), () => _target(modFolder, uid, relativePath), uid, relativePath);

  /// Renames [uid]'s stored copy of [relativePath] onto disk, replacing the file there. The copy leaves the store only
  /// once it is in place.
  Future<bool> raise({required Directory modFolder, required String uid, required String relativePath}) async {
    final stored = (await _lookUp('raise', modFolder, uid, relativePath)).file;
    if (stored == null) return false;
    return _move('raise', stored, () async => _live(modFolder, relativePath), uid, relativePath);
  }

  /// Deletes [uid]'s stored copy of [relativePath]. True when none is left, a copy that was never there included; false
  /// when it could not be deleted or the store could not be read.
  Future<bool> drop({required Directory modFolder, required String uid, required String relativePath}) async {
    final found = await _lookUp('drop', modFolder, uid, relativePath);
    if (!found.read) return false;
    final stored = found.file;
    if (stored == null) return true;
    try {
      await stored.delete();
      _files.debug('dropped a stored copy', fields: {'layer': uid, 'file': stored.path});
      await _pruneUp(stored.parent, directoryFor(modFolder, uid));
      return true;
    } catch (e) {
      _log.warning('could not drop a stored copy', error: e, fields: {'layer': uid, 'file': relativePath});
      return false;
    }
  }

  /// Moves [uid]'s stored copy of [from] to [to], for a path a new layout moved. True when it moved or there was none
  /// to move; false when it could not be moved or the store could not be read.
  Future<bool> rename({
    required Directory modFolder,
    required String uid,
    required String from,
    required String to,
  }) async {
    final found = await _lookUp('rename', modFolder, uid, from);
    if (!found.read) return false;
    final stored = found.file;
    if (stored == null) return true;
    final moved = await _move('rename', stored, () => _target(modFolder, uid, to), uid, to);
    if (moved) await _pruneUp(stored.parent, directoryFor(modFolder, uid));
    return moved;
  }

  /// Puts [relativePath] back to [was]'s version after a reorder that set out to raise [now]'s over it, from whichever
  /// state the reorder left it in: not started (nothing to do), [was]'s file stashed (it is raised back), or both moves
  /// done ([now]'s file goes back into its store first). Also removes a half-made copy either move's copy fallback
  /// left. False when a move it needs fails.
  ///
  /// The copy fallback can stop after its target is whole and before its source is deleted, so a file on disk with
  /// both copies held is told apart by its bytes: the same as [now]'s copy is a raise that finished, the same as
  /// [was]'s a stash that never left the disk.
  Future<bool> putBack({
    required Directory modFolder,
    required String relativePath,
    required String was,
    required String now,
  }) async {
    await removeHalfMadeCopies(modFolder, relativePath, [was, now]);
    final live = _live(modFolder, relativePath);
    final nowCopy = await _lookUp('put back', modFolder, now, relativePath);
    final wasCopy = await _lookUp('put back', modFolder, was, relativePath);
    if (!nowCopy.read || !wasCopy.read) return false;
    final onDisk = await live.exists();
    if (nowCopy.file case final nowFile? when onDisk) {
      final wasFile = wasCopy.file;
      if (wasFile == null) return true;
      try {
        if (!await sameContents(live, nowFile)) {
          if (await sameContents(live, wasFile)) {
            return await drop(modFolder: modFolder, uid: was, relativePath: relativePath);
          }
          _log.warning('a reorder left a file that matches neither stored copy',
              fields: {'mod': modFolder.path, 'file': relativePath, 'was': was, 'now': now});
          return true;
        }
      } catch (e) {
        _log.warning('could not compare a file with its stored copies', error: e, fields: {'file': relativePath});
        return false;
      }
    }
    if (wasCopy.file == null) {
      // Nothing to bring back, so the file on disk stays rather than leave a hole.
      _log.warning('a reorder left a path with no copy to put back',
          fields: {'mod': modFolder.path, 'file': relativePath, 'layer': was});
      return true;
    }
    if (onDisk && !await stash(modFolder: modFolder, uid: now, relativePath: relativePath)) return false;
    return raise(modFolder: modFolder, uid: was, relativePath: relativePath);
  }

  /// Deletes the `.zenith-moving` copies a crash in [_copyThenDelete] can leave beside [relativePath] on disk and in
  /// [owners]' stores.
  Future<void> removeHalfMadeCopies(Directory modFolder, String relativePath, List<String> owners) async {
    final targets = <File>[
      _live(modFolder, relativePath),
      for (final uid in owners) ...[
        _exact(modFolder, uid, relativePath),
        ?(await _lookUp('put back', modFolder, uid, relativePath)).file,
      ],
    ];
    for (final target in targets) {
      final part = File('${target.path}$_partSuffix');
      try {
        if (!await part.exists()) continue;
        await part.delete();
        _files.debug('removed a half-made copy', fields: {'file': part.path});
      } catch (e) {
        _log.warning('could not remove a half-made copy', error: e, fields: {'file': part.path});
      }
    }
  }

  static File _journalOf(Directory modFolder) => File(path.join(rootOf(modFolder).path, _journalName));

  /// Whether a reorder left a journal in [modFolder]. False when that can't be told; the journal is then read, and
  /// fails, inside the write.
  Future<bool> hasJournal(Directory modFolder) async {
    try {
      return await _journalOf(modFolder).exists();
    } catch (_) {
      return false;
    }
  }

  /// Writes [journal] for a reorder about to start. False when it could not be written, and then nothing may move.
  Future<bool> writeJournal(Directory modFolder, LayerJournal journal) async {
    final file = _journalOf(modFolder);
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(journal.toJson()), flush: true);
      _files.debug('wrote the reorder journal', fields: {'file': file.path, 'paths': journal.pairs.length});
      return true;
    } catch (e) {
      _log.warning('could not write the reorder journal', error: e, fields: {'mod': modFolder.path});
      return false;
    }
  }

  /// The journal a reorder left, or null when there is none. One that cannot be parsed was cut short as it was written,
  /// before anything moved, so it reads as none and is deleted. Throws when the file is there and cannot be read.
  Future<LayerJournal?> readJournal(Directory modFolder) async {
    final file = _journalOf(modFolder);
    if (!await file.exists()) return null;
    final text = await file.readAsString();
    try {
      return LayerJournal.fromJson(jsonDecode(text) as Map<String, dynamic>);
    } catch (e) {
      _log.warning('dropped a reorder journal that could not be parsed', error: e, fields: {'file': file.path});
      await deleteJournal(modFolder);
      return null;
    }
  }

  /// Deletes the journal. True when none is left.
  Future<bool> deleteJournal(Directory modFolder) async {
    final file = _journalOf(modFolder);
    try {
      if (!await file.exists()) return true;
      await file.delete();
      _files.debug('removed the reorder journal', fields: {'file': file.path});
      return true;
    } catch (e) {
      _log.warning('could not remove the reorder journal', error: e, fields: {'file': file.path});
      return false;
    }
  }

  /// Removes [uid]'s whole store.
  Future<void> discardLayer(Directory modFolder, String uid) => _deleteTree(directoryFor(modFolder, uid), uid);

  /// Removes every store whose uid is not in [named], the uids of the layers the record keeps.
  Future<void> discardUnnamed(Directory modFolder, Set<String> named) async {
    final root = rootOf(modFolder);
    try {
      if (!await root.exists()) return;
      await for (final entity in root.list(followLinks: false)) {
        final uid = path.basename(entity.path);
        if (entity is Directory && !named.contains(uid)) await _deleteTree(entity, uid);
      }
    } catch (e) {
      _log.warning('could not list the stores', error: e, fields: {'mod': modFolder.path});
    }
  }

  /// Removes every store in the folder, the development builds' `replaced/` included: for a folder just taken in,
  /// whose stores nothing in its fresh record accounts for.
  Future<void> discardAll(Directory modFolder) async {
    await _deleteTree(rootOf(modFolder), null);
    await _deleteTree(legacyRootOf(modFolder), null);
  }

  /// Every `(uid, normalised path)` a store holds a copy of. Empty when there is no store or it cannot be read.
  Future<Set<(String, String)>> held(Directory modFolder) async => await _heldOrNull(modFolder) ?? <(String, String)>{};

  /// [held], or null when the stores cannot be read.
  Future<Set<(String, String)>?> _heldOrNull(Directory modFolder) async {
    try {
      return {
        for (final copy in await _copiesIn(rootOf(modFolder))) (copy.owner, normalizeIniPath(copy.relative)),
      };
    } catch (e) {
      _log.warning('could not list the stored copies', error: e, fields: {'mod': modFolder.path});
      return null;
    }
  }

  /// What every plan of [modFolder] is made against (`LayerFacts`): the copies the stores hold and the folder as it
  /// stands. Null when either could not be read whole, since a file left unlisted would read as deleted and a copy left
  /// unlisted as lost.
  Future<LayerFolder?> readFolder(Directory modFolder) async {
    final copies = await _heldOrNull(modFolder);
    if (copies == null) return null;
    final onDisk = await readWholeFolderContents(modFolder);
    if (onDisk == null) {
      _log.warning('could not list the files of a mod folder', fields: {'mod': modFolder.path});
      return null;
    }
    return (held: copies, onDisk: onDisk);
  }

  /// Every `<owner>/<relative>.orig` under [root]: the owner directory's name, the path without the suffix, and the file.
  static Future<List<({String owner, String relative, File file})>> _copiesIn(Directory root) async {
    if (!await root.exists()) return const [];
    return [
      await for (final entity in root.list(recursive: true, followLinks: false))
        if (entity is File && entity.path.endsWith(suffix))
          if (path.split(path.relative(entity.path, from: root.path)) case [final owner, ...final rest] when rest.isNotEmpty)
            (owner: owner, relative: _withoutSuffix(rest.join('/')), file: entity),
    ];
  }

  static String _withoutSuffix(String relative) => relative.substring(0, relative.length - suffix.length);

  /// Deletes every file under `layers/` and `replaced/` that [snapshotFiles], a snapshot's copy of this folder, lacks,
  /// and the directories that leaves empty. After a restore has copied the snapshot back, so the stores match the
  /// record it brought.
  Future<void> matchTo(Directory modFolder, Directory snapshotFiles) async {
    for (final dir in [_dirName, _legacyDirName]) {
      final live = Directory(path.join(modFolder.path, AppConstants.modMetadataDirName, dir));
      final kept = Directory(path.join(snapshotFiles.path, AppConstants.modMetadataDirName, dir));
      try {
        if (!await live.exists()) continue;
        if (!await kept.exists()) {
          await _deleteTree(live, null);
          continue;
        }
        await for (final entity in live.list(recursive: true, followLinks: false)) {
          if (entity is! File) continue;
          final relative = path.relative(entity.path, from: live.path);
          if (await File(path.join(kept.path, relative)).exists()) continue;
          await entity.delete();
          _files.debug('removed a stored copy the snapshot lacks', fields: {'file': entity.path});
        }
        await _pruneEmpty(live);
      } catch (e) {
        _log.warning('could not match the stored copies to a snapshot', error: e, fields: {'mod': modFolder.path});
      }
    }
  }

  /// Moves a development build's `replaced/<page id>/` entries into the stores [origin]'s layers name, as
  /// [convertLegacyStores] maps them, deletes the rest, and removes `replaced/` once nothing is left in it.
  ///
  /// [origin] must already have its uids and base-relative roles. An entry whose target is already held is deleted, so
  /// a run that stops part-way is finished by the next. Nothing happens while the base has no uid.
  Future<void> convertLegacy(Directory modFolder, ModOrigin origin) async {
    final root = legacyRootOf(modFolder);
    try {
      if (origin.base?.uid == null || !await root.exists()) return;
      final files = <LegacyEntry, File>{
        for (final copy in await _copiesIn(root))
          if (int.tryParse(copy.owner) case final pageId?) LegacyEntry(pageId: pageId, path: copy.relative): copy.file,
      };
      final conversion = convertLegacyStores(origin, files.keys.toList());
      for (final (:entry, :uid) in conversion.moves) {
        final source = files[entry]!;
        if (await _find(modFolder, uid, entry.path) != null) {
          await _deleteLegacy(source, entry, 'already held');
        } else {
          await _move('convert', source, () async => _exact(modFolder, uid, entry.path), uid, entry.path);
        }
      }
      for (final (:entry, :reason) in conversion.dropped) {
        if (reason == LegacyDropReason.cantTell) {
          _log.warning('dropped a stored copy no layer can be told to own',
              fields: {'mod': modFolder.path, 'page': entry.pageId, 'file': entry.path});
        }
        await _deleteLegacy(files[entry]!, entry, reason.name);
      }
      await _pruneEmpty(root);
    } catch (e) {
      _log.warning('could not convert the development build\'s stored copies', error: e, fields: {'mod': modFolder.path});
    }
  }

  static Future<void> _deleteLegacy(File file, LegacyEntry entry, String reason) async {
    try {
      await file.delete();
      _files.debug('dropped a development build\'s stored copy', fields: {'file': file.path, 'reason': reason});
    } catch (e) {
      _log.warning('could not drop a development build\'s stored copy', error: e, fields: {'file': file.path});
    }
  }

  /// Where a development build kept its stores.
  static Directory legacyRootOf(Directory modFolder) =>
      Directory(path.join(modFolder.path, AppConstants.modMetadataDirName, _legacyDirName));

  static File _live(Directory modFolder, String relativePath) =>
      File(path.joinAll([modFolder.path, ...relativePath.split('/')]));

  static File _exact(Directory modFolder, String uid, String relativePath) =>
      File(path.joinAll([directoryFor(modFolder, uid).path, ...relativePath.split('/')]) + suffix);

  /// Where a copy of [relativePath] goes: over the one held in another spelling, else at [relativePath]'s.
  static Future<File> _target(Directory modFolder, String uid, String relativePath) async =>
      await _find(modFolder, uid, relativePath) ?? _exact(modFolder, uid, relativePath);

  /// [uid]'s stored copy of [relativePath] in whatever spelling it has, or null when there is none. Throws when the
  /// store cannot be read, so a caller can tell "not there" from "could not look".
  static Future<File?> _find(Directory modFolder, String uid, String relativePath) async {
    final exact = _exact(modFolder, uid, relativePath);
    if (await exact.exists()) return exact;
    final segments = '$relativePath$suffix'.split('/');
    var dir = directoryFor(modFolder, uid);
    for (var i = 0; i < segments.length; i++) {
      if (!await dir.exists()) return null;
      final want = segments[i].toLowerCase();
      final last = i == segments.length - 1;
      FileSystemEntity? match;
      await for (final entity in dir.list(followLinks: false)) {
        if (path.basename(entity.path).toLowerCase() != want) continue;
        if (last ? entity is File : entity is Directory) {
          match = entity;
          break;
        }
      }
      if (match == null) return null;
      if (last) return match as File;
      dir = match as Directory;
    }
    return null;
  }

  /// [_find], with [read] false when the store could not be read.
  static Future<({bool read, File? file})> _lookUp(String op, Directory modFolder, String uid, String relativePath) async {
    try {
      return (read: true, file: await _find(modFolder, uid, relativePath));
    } catch (e) {
      _log.warning('could not look for a stored copy', error: e, fields: {'op': op, 'layer': uid, 'file': relativePath});
      return (read: false, file: null);
    }
  }

  static Future<bool> _copy(
    String op,
    File source,
    Future<File> Function() target,
    String uid,
    String relativePath,
  ) async {
    try {
      if (!await source.exists()) return false;
      final to = await target();
      await to.parent.create(recursive: true);
      await copyKeepingTime(source, to.path);
      _files.debug('copied a layer\'s file', fields: {'op': op, 'layer': uid, 'from': source.path, 'to': to.path});
      return true;
    } catch (e) {
      _log.warning('could not copy a layer\'s file', error: e, fields: {'op': op, 'layer': uid, 'file': relativePath});
      return false;
    }
  }

  static Future<void> _renameFile(File source, String target) async {
    await source.rename(target);
  }

  /// Renames [source] to [target], or copies then deletes where a rename is refused (another device).
  Future<bool> _move(String op, File source, Future<File> Function() target, String uid, String relativePath) async {
    final File to;
    try {
      if (!await source.exists()) return false;
      to = await target();
      await to.parent.create(recursive: true);
    } catch (e) {
      _log.warning('could not move a layer\'s file', error: e, fields: {'op': op, 'layer': uid, 'file': relativePath});
      return false;
    }
    try {
      await _rename(source, to.path);
      _files.debug('moved a layer\'s file', fields: {'op': op, 'layer': uid, 'from': source.path, 'to': to.path});
      return true;
    } on FileSystemException catch (renameError) {
      return _copyThenDelete(op, source, to, uid, relativePath, renameError);
    }
  }

  /// The fallback of [_move]: copies [source] beside [target], renames the copy over it, then deletes [source].
  ///
  /// A partial copy never replaces [target], and on failure only what this move created is deleted: the copy, or a
  /// [target] that was not there before. A [target] that was there and has been replaced counts as moved even when
  /// [source] could not be deleted: the old [target] is gone, so undoing the move would lose its file, and the leftover
  /// [source] is a duplicate of what [target] now holds.
  Future<bool> _copyThenDelete(
    String op,
    File source,
    File target,
    String uid,
    String relativePath,
    FileSystemException renameError,
  ) async {
    final part = File('${target.path}$_partSuffix');
    var existed = true;
    var placed = false;
    try {
      existed = await target.exists();
      await copyKeepingTime(source, part.path);
      await _rename(part, target.path);
      placed = true;
      await source.delete();
      _files.debug('moved a layer\'s file by copying',
          fields: {'op': op, 'layer': uid, 'from': source.path, 'to': target.path});
      return true;
    } catch (e) {
      if (placed && existed) {
        _log.warning('moved a layer\'s file, but could not delete its source',
            error: e, fields: {'op': op, 'layer': uid, 'file': relativePath});
        return true;
      }
      try {
        if (!placed) {
          if (await part.exists()) await part.delete();
        } else if (!existed) {
          await target.delete();
        }
      } catch (_) {}
      _log.warning('could not move a layer\'s file',
          error: e, fields: {'op': op, 'layer': uid, 'file': relativePath, 'rename': '$renameError'});
      return false;
    }
  }

  static Future<void> _deleteTree(Directory dir, String? uid) async {
    try {
      if (!await dir.exists()) return;
      await dir.delete(recursive: true);
      _files.debug('removed stored copies', fields: {'dir': dir.path, 'layer': ?uid});
    } catch (e) {
      _log.warning('could not remove stored copies', error: e, fields: {'dir': dir.path});
    }
  }

  /// Removes [dir] and its parents while they are empty, stopping above [top].
  static Future<void> _pruneUp(Directory dir, Directory top) async {
    var current = dir;
    try {
      while (path.isWithin(top.path, current.path) || path.equals(top.path, current.path)) {
        if (!await current.exists() || !await current.list().isEmpty) return;
        await current.delete();
        if (path.equals(top.path, current.path)) return;
        current = current.parent;
      }
    } catch (_) {
      // An empty directory left behind costs nothing.
    }
  }

  /// Removes every empty directory under [root], [root] included.
  static Future<void> _pruneEmpty(Directory root) async {
    final dirs = <Directory>[
      await for (final entity in root.list(recursive: true, followLinks: false))
        if (entity is Directory) entity,
    ]..sort((a, b) => b.path.length.compareTo(a.path.length));
    for (final dir in [...dirs, root]) {
      if (await dir.list().isEmpty) await dir.delete();
    }
  }
}

/// What a reorder is about to move, written before its first rename (`layers/moving.json`), so the next write in the
/// folder can finish putting the files back when the reorder could not.
class LayerJournal {
  const LayerJournal({required this.pairs, this.wasOn = false});

  factory LayerJournal.fromJson(Map<String, dynamic> json) => LayerJournal(
        pairs: [
          for (final pair in json['pairs'] as List)
            (
              path: (pair as Map<String, dynamic>)['path'] as String,
              from: pair['from'] as String,
              to: pair['to'] as String,
            ),
        ],
        wasOn: json['was_on'] == true,
      );

  /// Each path whose top changes, spelled as on disk, from the layer on top before to the one on top after.
  final List<({String path, String from, String to})> pairs;

  /// Whether the mod was on when the reorder started, so the write that finishes it turns the mod back on.
  final bool wasOn;

  Map<String, dynamic> toJson() => {
        'pairs': [
          for (final pair in pairs) {'path': pair.path, 'from': pair.from, 'to': pair.to},
        ],
        'was_on': wasOn,
      };
}

/// One stored copy in a development build's `replaced/<page id>/<path>.orig`.
class LegacyEntry {
  const LegacyEntry({required this.pageId, required this.path});

  final int pageId;

  /// Relative to the page's directory, without the suffix.
  final String path;

  @override
  bool operator ==(Object other) => other is LegacyEntry && other.pageId == pageId && other.path == path;

  @override
  int get hashCode => Object.hash(pageId, path);

  @override
  String toString() => 'LegacyEntry($pageId, $path)';
}

enum LegacyDropReason {
  /// No patch records the path any more.
  uncovered,

  /// The one patch recording it says `added`, so the base has no version of it to keep.
  notReplaced,

  /// Two patches record the path, or the entry is under a page no single patch recording it has: after a base update
  /// one store held the new base's copies of every patch's paths and another the old base's, and nothing in the folder
  /// says which.
  cantTell,
}

/// Where each development-build store entry goes in the layer stores.
class LegacyConversion {
  const LegacyConversion({this.moves = const [], this.dropped = const []});

  /// Entries that are the base's version, each with the uid of the store it goes to.
  final List<({LegacyEntry entry, String uid})> moves;

  final List<({LegacyEntry entry, LegacyDropReason reason})> dropped;
}

/// Maps a development build's `replaced/<page id>/` [entries] onto [origin]'s layers.
///
/// Only one case can be placed for certain: exactly one patch records the path and the only entry for it is under that
/// patch's page. That entry is what was under the patch, the base's version, and moves to the base's store when the
/// patch says `replaced`. Every other entry is dropped with its reason. Nothing at all is decided while the base has no
/// uid, which only a record the scan has not yet named can have.
LegacyConversion convertLegacyStores(ModOrigin origin, List<LegacyEntry> entries) {
  final baseUid = origin.base?.uid;
  if (baseUid == null) return const LegacyConversion();
  final byPath = <String, List<LegacyEntry>>{};
  for (final entry in entries) {
    byPath.putIfAbsent(normalizeIniPath(entry.path), () => []).add(entry);
  }
  final moves = <({LegacyEntry entry, String uid})>[];
  final dropped = <({LegacyEntry entry, LegacyDropReason reason})>[];
  for (final MapEntry(key: key, value: atPath) in byPath.entries) {
    final recording = [
      for (final patch in origin.patches)
        for (final file in patch.files)
          if (normalizeIniPath(file.path) == key) (patch: patch, role: file.role),
    ];
    if (recording.isEmpty) {
      dropped.addAll([for (final entry in atPath) (entry: entry, reason: LegacyDropReason.uncovered)]);
    } else if (recording.length == 1 && atPath.length == 1 && atPath.single.pageId == recording.single.patch.modId) {
      if (recording.single.role == InstalledFileRole.replaced) {
        moves.add((entry: atPath.single, uid: baseUid));
      } else {
        dropped.add((entry: atPath.single, reason: LegacyDropReason.notReplaced));
      }
    } else {
      dropped.addAll([for (final entry in atPath) (entry: entry, reason: LegacyDropReason.cantTell)]);
    }
  }
  return LegacyConversion(moves: moves, dropped: dropped);
}
