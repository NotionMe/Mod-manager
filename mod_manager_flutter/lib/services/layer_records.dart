import 'dart:io';

import '../models/mod_metadata.dart';
import '../models/mod_origin.dart';
import '../models/origin_enums.dart';
import 'layer_moves.dart';
import 'layer_store.dart';
import 'log/logger.dart';
import 'mod_metadata_service.dart';

final Logger _log = Logger('metadata');

/// **The record a write that moves files plans against**, made ready before the write's snapshot.
///
/// Every plan addresses layers by uid and reads roles as relative to the base (`layer_moves.dart`), so a record the
/// scan has not brought into line yet, or one a hand edit or an older build left, is brought into line here first and
/// saved. Built like `ModUid`, over the folder's own sidecar, and like it needs no library configured.
class LayerRecords {
  LayerRecords({ModMetadataService? service, this._store = const LayerStore()})
      : _sidecars = service ?? ModMetadataService();

  final ModMetadataService _sidecars;
  final LayerStore _store;

  /// [modFolder]'s origin as it is on disk now, with every layer named and every patch's roles relative to the base,
  /// saved when either changed.
  ///
  /// A journal a reorder left (`LayerStore.readJournal`) is dealt with first: each path whose new top the record
  /// already has above the old one is left as it is, every other is put back to the old top's version, and the journal
  /// goes once nothing is left to put back. [LayersReady.turnBackOn] then says whether the mod was on when that reorder
  /// started.
  ///
  /// [underPatch] is for a patch about to go on top: a folder with no layer gains an unnamed base first, so the files
  /// the patch writes over have a layer to be kept under. The origin is null for a folder with no origin block that
  /// needs none. A sidecar that could not be written, or a journal whose files could not be put back, stops the write
  /// before it changes anything, as a missing mod uid does.
  Future<LayersReady> ready(Directory modFolder, {bool underPatch = false}) async {
    try {
      return await lockSidecar(modFolder.path, () async {
        // Or the stores would go in a second folder beside the old one.
        if (!await _sidecars.adoptOldDir(modFolder.path)) return const LayersReady.failed(LayersNotReady.sidecar);
        final metadata = await _sidecars.read(modFolder.path);
        final current = metadata?.origin;
        final (:done, :turnBackOn) = await _finishReorder(modFolder, current);
        if (!done) return const LayersReady.failed(LayersNotReady.reorderLeft);
        final next = _inLine(current, underPatch: underPatch);
        if (next == null || identical(next, current)) return LayersReady(current, turnBackOn: turnBackOn);
        if (await _sidecars.write(modFolder.path, (metadata ?? const ModMetadata()).withOrigin(next))) {
          return LayersReady(next, turnBackOn: turnBackOn);
        }
        _log.warning('could not name the layers of a mod before a write', fields: {'mod': modFolder.path});
        return LayersReady.failed(LayersNotReady.sidecar, turnBackOn: turnBackOn);
      });
    } catch (e) {
      _log.warning('could not name the layers of a mod before a write', error: e, fields: {'mod': modFolder.path});
      return const LayersReady.failed(LayersNotReady.sidecar);
    }
  }

  /// Puts right what a reorder that stopped part-way left, by its journal. `done` when there was none or nothing is
  /// left to put back, and `turnBackOn` when a journal was finished and the mod was on when its reorder started.
  Future<({bool done, bool turnBackOn})> _finishReorder(Directory modFolder, ModOrigin? recorded) async {
    final LayerJournal? journal;
    try {
      journal = await _store.readJournal(modFolder);
    } catch (e) {
      _log.warning('could not read the journal of a reorder', error: e, fields: {'mod': modFolder.path});
      return (done: false, turnBackOn: false);
    }
    if (journal == null) return (done: true, turnBackOn: false);
    final uids = [for (final download in recorded?.downloads ?? const []) download.uid];
    var done = true;
    for (final pair in journal.pairs.reversed) {
      final (from, to) = (uids.indexOf(pair.from), uids.indexOf(pair.to));
      // The record says the new top is on top, so the move finished and was recorded.
      final recordedAsMoved = from >= 0 && to > from;
      if (recordedAsMoved) {
        await _store.removeHalfMadeCopies(modFolder, pair.path, [pair.from, pair.to]);
        continue;
      }
      if (!await _store.putBack(modFolder: modFolder, relativePath: pair.path, was: pair.from, now: pair.to)) {
        done = false;
      }
    }
    if (!done) {
      _log.warning('could not put back the files of a reorder that stopped part-way', fields: {'mod': modFolder.path});
      return (done: false, turnBackOn: false);
    }
    _log.info('finished a reorder that stopped part-way', fields: {'mod': modFolder.path, 'paths': journal.pairs.length});
    await _store.deleteJournal(modFolder);
    return (done: true, turnBackOn: journal.wasOn);
  }

  static ModOrigin? _inLine(ModOrigin? origin, {required bool underPatch}) {
    var next = origin;
    if (underPatch && (next == null || next.downloads.isEmpty)) {
      next = (next ?? const ModOrigin(provenance: OriginProvenance.importedFolder)).withBase((base) => base);
    }
    if (next == null) return null;
    return withLayersInLine(next);
  }
}

/// Why [LayerRecords.ready] stopped a write.
enum LayersNotReady {
  /// The sidecar could not be read or written.
  sidecar,

  /// A reorder that stopped part-way left files that still could not be put back.
  reorderLeft,

  /// A write left the mod broken and its old files still could not be put back.
  broken,
}

/// What [LayerRecords.ready] found: the record to plan against, or why the write stops.
class LayersReady {
  const LayersReady(this.origin, {this.turnBackOn = false}) : failure = null;

  const LayersReady.failed(LayersNotReady this.failure, {this.turnBackOn = false}) : origin = null;

  final ModOrigin? origin;
  final LayersNotReady? failure;

  /// A reorder's journal was finished here, and the mod was on when that reorder started.
  final bool turnBackOn;

  bool get ok => failure == null;
}
