import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/installed_file.dart';
import 'package:mod_manager_flutter/models/mod_download.dart';
import 'package:mod_manager_flutter/models/mod_metadata.dart';
import 'package:mod_manager_flutter/models/mod_origin.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/services/backup/snapshot_service.dart';
import 'package:mod_manager_flutter/services/layer_records.dart';
import 'package:mod_manager_flutter/services/layer_store.dart';
import 'package:mod_manager_flutter/services/mod_metadata_service.dart';
import 'package:mod_manager_flutter/services/origin_write.dart';
import 'package:mod_manager_flutter/services/patch_order.dart';
import 'package:mod_manager_flutter/screens/dialogs/resolve_origin_dialog.dart';
import 'package:mod_manager_flutter/services/update_apply/update_applier.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';
import 'package:path/path.dart' as p;

import 'support/temp_library.dart';
import 'support/test_container.dart';

class _Activation implements ModActivationPort {
  final List<String> calls = [];

  /// On until a write turns it off.
  bool active = true;

  @override
  Future<bool> isActive(String modName) async => active;

  @override
  Future<bool> activate(String modName) async {
    calls.add('on');
    active = true;
    return true;
  }

  @override
  Future<bool> deactivate(String modName) async {
    calls.add('off');
    active = false;
    return true;
  }
}

/// **Saving a new patch order moves the files it changes**, by renames and with no snapshot, and puts them back when
/// it can't finish (`docs/applying-updates.md` §5), over a real folder with its sidecar.
void main() {
  const baseUid = 'b0000001';
  const lowerUid = 'a0000001';
  const upperUid = 'a0000002';
  const opened = [baseUid, lowerUid, upperUid];
  final sidecars = ModMetadataService();

  late Directory tmp;
  late Directory folder;
  late _Activation activation;

  /// Renames whose source or target ends with one of these are refused, as a file another program holds would be.
  final refused = <String>{};

  /// Renames made while the mod was on, which the game could be holding the files of.
  var renamedWhileOn = 0;
  Future<void> rename(File source, String target) async {
    if (activation.active) renamedWhileOn++;
    if (refused.any((end) => source.path.endsWith(end) || target.endsWith(end))) {
      throw FileSystemException('held by another program', target);
    }
    await source.rename(target);
  }

  UpdateApplier applier() => UpdateApplier(
        snapshots: SnapshotService(rootPath: p.join(tmp.path, 'backups')),
        activation: activation,
        store: LayerStore(rename: rename),
      );

  ModDownload layer(String uid, int modId) => ModDownload(
        role: DownloadRole.patch,
        uid: uid,
        modId: modId,
        modIdConfidence: OriginConfidence.exact,
        files: const [
          InstalledFile(path: 'Ellen.ini', role: InstalledFileRole.replaced),
          InstalledFile(path: 'Textures/Body.dds', role: InstalledFileRole.replaced),
        ],
      );

  void write(Directory root, String relative, String contents) {
    final file = File(p.join(root.path, relative.replaceAll('/', p.separator)));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(contents);
  }

  String? read(String relative) {
    final file = File(p.join(folder.path, relative.replaceAll('/', p.separator)));
    return file.existsSync() ? file.readAsStringSync() : null;
  }

  String? kept(String uid, String relative) {
    final file = File(p.join(LayerStore.directoryFor(folder, uid).path, '$relative${LayerStore.suffix}'));
    return file.existsSync() ? file.readAsStringSync() : null;
  }

  File journal() => File(p.join(LayerStore.rootOf(folder).path, 'moving.json'));

  Future<List<String?>> recordedOrder() async =>
      [for (final download in (await sidecars.read(folder.path))!.origin!.downloads) download.uid];

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('zzz_patch_order_');
    folder = Directory(p.join(tmp.path, 'mods', 'Ellen'))..createSync(recursive: true);
    activation = _Activation();
    refused.clear();
    renamedWhileOn = 0;
    // The upper patch is on top: its files on disk, the lower one's in its store, the base's in the base's.
    write(folder, 'Ellen.ini', 'upper ini');
    write(folder, 'Textures/Body.dds', 'upper body');
    write(LayerStore.directoryFor(folder, lowerUid), 'Ellen.ini.orig', 'lower ini');
    write(LayerStore.directoryFor(folder, lowerUid), 'Textures/Body.dds.orig', 'lower body');
    write(LayerStore.directoryFor(folder, baseUid), 'Ellen.ini.orig', 'base ini');
    await sidecars.write(
      folder.path,
      const ModMetadata().withOrigin(ModOrigin(
        source: 'gamebanana',
        provenance: OriginProvenance.downloaded,
        downloads: [
          const ModDownload(uid: baseUid, modId: 100, modIdConfidence: OriginConfidence.exact),
          layer(lowerUid, 111),
          layer(upperUid, 222),
        ],
      )),
    );
  });

  tearDown(() async {
    expect(renamedWhileOn, 0, reason: 'every rename runs with the mod off');
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  /// The dialog's record write: the new order, against the sidecar as it is now.
  Future<OriginWriteResult> recordOrder(List<String> order) async {
    final metadata = (await sidecars.read(folder.path))!;
    final written = await sidecars.write(folder.path, metadata.withOrigin(metadata.origin!.withPatchOrder(order)));
    return written ? OriginWriteResult.written : OriginWriteResult.writeFailed;
  }

  Future<PatchOrderResult> save({
    List<String> order = const [upperUid, lowerUid],
    Future<OriginWriteResult> Function()? record,
    UpdateApplier? using,
  }) =>
      writePatchOrder(
        applier: using ?? applier(),
        modName: 'Ellen',
        modFolder: folder,
        opened: opened,
        order: order,
        record: record ?? () => recordOrder(order),
      );

  void expectAsBefore() {
    expect(read('Ellen.ini'), 'upper ini');
    expect(read('Textures/Body.dds'), 'upper body');
    expect(kept(lowerUid, 'Ellen.ini'), 'lower ini');
    expect(kept(lowerUid, 'Textures/Body.dds'), 'lower body');
    expect(kept(upperUid, 'Ellen.ini'), isNull);
    expect(kept(upperUid, 'Textures/Body.dds'), isNull);
  }

  test('the patch dragged on top has its files in the folder, the other its in its store, with no snapshot', () async {
    final result = await save();

    expect(result.outcome, PatchOrderOutcome.written);
    expect(read('Ellen.ini'), 'lower ini');
    expect(read('Textures/Body.dds'), 'lower body');
    expect(kept(upperUid, 'Ellen.ini'), 'upper ini');
    expect(kept(upperUid, 'Textures/Body.dds'), 'upper body');
    expect(kept(lowerUid, 'Ellen.ini'), isNull);
    expect(kept(baseUid, 'Ellen.ini'), 'base ini', reason: "the base's copy is no patch's to move");
    expect(await recordedOrder(), [baseUid, upperUid, lowerUid]);
    expect(journal().existsSync(), isFalse);
    expect(Directory(p.join(tmp.path, 'backups')).existsSync(), isFalse, reason: 'a reorder takes no snapshot');
    expect(activation.calls, ['off', 'on'], reason: 'turned off for the move and back on after');
  });

  test('a file that cannot be moved puts back the ones already moved and records nothing', () async {
    // The upper patch's Body.dds can't go into its store, after Ellen.ini has already swapped.
    refused.add(p.join(upperUid, 'Textures', 'Body.dds.orig'));

    final result = await save();

    expect(result.outcome, PatchOrderOutcome.failed);
    expectAsBefore();
    expect(await recordedOrder(), opened);
    expect(journal().existsSync(), isFalse);
    expect(activation.calls, ['off', 'on']);
  });

  test('a record that is not written puts every file back', () async {
    final result = await save(record: () async => OriginWriteResult.writeFailed);

    expect(result.outcome, PatchOrderOutcome.writeFailed);
    expectAsBefore();
    expect(await recordedOrder(), opened);
    expect(journal().existsSync(), isFalse);
  });

  test('a copy gone since the dialog opened is refused before anything moves', () async {
    File(p.join(LayerStore.directoryFor(folder, lowerUid).path, 'Textures', 'Body.dds.orig')).deleteSync();

    final result = await save();

    expect(result.outcome, PatchOrderOutcome.refused);
    expect(result.refusal!.uid, lowerUid);
    expect(result.refusal!.path, 'Textures/Body.dds');
    expect(result.refusal!.over, upperUid);
    expect(read('Ellen.ini'), 'upper ini');
    expect(kept(lowerUid, 'Ellen.ini'), 'lower ini');
    expect(await recordedOrder(), opened);
    expect(journal().existsSync(), isFalse);
    expect(activation.calls, isEmpty, reason: 'refused before the mod is turned off');
  });

  test('a folder whose layers changed since the dialog opened declines with nothing moved', () async {
    final result = writePatchOrder(
      applier: applier(),
      modName: 'Ellen',
      modFolder: folder,
      opened: const [baseUid, upperUid, lowerUid],
      order: const [upperUid, lowerUid],
      record: () => recordOrder(const [upperUid, lowerUid]),
    );

    expect((await result).outcome, PatchOrderOutcome.declined);
    expectAsBefore();
  });

  group('a reorder whose roll-back failed too', () {
    /// The lower patch's Body.dds can't come onto disk, and neither can the upper one's go back.
    Future<void> leaveHalfDone() async {
      refused.add(p.join('Textures', 'Body.dds'));
      final result = await save();
      expect(result.outcome, PatchOrderOutcome.partial);
      expect(result.notPutBack, 1);
      expect(journal().existsSync(), isTrue);
      expect(read('Textures/Body.dds'), isNull, reason: "both versions are in stores, the path's own file missing");
      expect(read('Ellen.ini'), 'upper ini', reason: 'the path that could be put back was');
      expect(await recordedOrder(), opened);
      expect(activation.calls, ['off'], reason: 'left off, so the game does not load the folder half moved');
      refused.clear();
      activation.calls.clear();
    }

    test('is finished by the next save, which then moves the files', () async {
      await leaveHalfDone();

      final result = await save();

      expect(result.outcome, PatchOrderOutcome.written);
      expect(read('Ellen.ini'), 'lower ini');
      expect(read('Textures/Body.dds'), 'lower body');
      expect(kept(upperUid, 'Textures/Body.dds'), 'upper body');
      expect(journal().existsSync(), isFalse);
      expect(activation.calls, ['on'], reason: 'it was on when the reorder started');
    });

    test('is finished by the next write that moves files, which turns the mod back on', () async {
      await leaveHalfDone();

      final removal = await applier().removePatch(modName: 'Ellen', modFolder: folder, patch: layer(upperUid, 222));

      expect(removal.success, isTrue);
      expect(journal().existsSync(), isFalse);
      expect(activation.calls, ['on']);
    });

    test('a retry that still stops part-way keeps the mod off, and the one that finishes it turns it on', () async {
      await leaveHalfDone();
      refused.add(p.join('Textures', 'Body.dds'));

      expect((await save()).outcome, PatchOrderOutcome.unfinished);
      expect(activation.calls, isEmpty);

      refused.clear();
      expect((await save()).outcome, PatchOrderOutcome.written);
      expect(activation.calls, ['on']);
    });

    test('is put back by the next write that moves files, before its own snapshot, with the mod turned off first',
        () async {
      await leaveHalfDone();
      // Turned back on by hand meanwhile.
      activation.active = true;

      // Taking the upper patch out: its Body.dds has to be back on disk first, so the lower one's can come up over it.
      final removal = await applier().removePatch(modName: 'Ellen', modFolder: folder, patch: layer(upperUid, 222));

      expect(removal.success, isTrue);
      expect(removal.failed, isEmpty);
      expect(journal().existsSync(), isFalse);
      expect(read('Ellen.ini'), 'lower ini');
      expect(read('Textures/Body.dds'), 'lower body');
      expect(activation.calls, ['off', 'on'], reason: 'off once, before the put-back, and on after the write');
    });

    test('stops the next write before it changes anything while it still cannot be put back, and says so', () async {
      await leaveHalfDone();
      activation.active = true;
      refused.add(p.join('Textures', 'Body.dds'));

      final removal = await applier().removePatch(modName: 'Ellen', modFolder: folder, patch: layer(upperUid, 222));

      expect(removal.success, isFalse);
      expect(removal.failure, UpdateApplyFailure.reorderLeft);
      expect(Directory(p.join(tmp.path, 'backups')).existsSync(), isFalse, reason: 'stopped before its snapshot');
      expect(journal().existsSync(), isTrue);
      expect(activation.active, isFalse, reason: 'left off with the folder half moved');
    });

    test('stops the next save with its own outcome while it still cannot be put back', () async {
      await leaveHalfDone();
      refused.add(p.join('Textures', 'Body.dds'));

      final result = await save();

      expect(result.outcome, PatchOrderOutcome.unfinished);
      expect(journal().existsSync(), isTrue);
      expect(await recordedOrder(), opened);
    });
  });

  test('a reorder that started with the mod off and stopped part-way leaves it off once finished', () async {
    activation.active = false;
    refused.add(p.join('Textures', 'Body.dds'));
    expect((await save()).outcome, PatchOrderOutcome.partial);
    refused.clear();

    expect((await save()).outcome, PatchOrderOutcome.written);

    expect(journal().existsSync(), isFalse);
    expect(activation.calls, isEmpty);
  });

  test('a record that throws with nothing to move is a failed write, and the mod a replay turned off comes back on',
      () async {
    // A finished reorder's journal, so the save turns the mod off to read it.
    expect(await const LayerStore().writeJournal(folder, const LayerJournal(pairs: [
      (path: 'Ellen.ini', from: lowerUid, to: upperUid),
    ])), isTrue);

    final result = await save(order: const [lowerUid, upperUid], record: () => throw const FileSystemException('locked'));

    expect(result.outcome, PatchOrderOutcome.writeFailed);
    expect(activation.calls, ['off', 'on']);
    expectAsBefore();
  });

  test('a sidecar that cannot be written after a journal was read turns the mod back on', () async {
    // The base has no uid, so the record has to be saved once the journal is dealt with, and the sidecar is read-only.
    final metadata = (await sidecars.read(folder.path))!;
    final origin = metadata.origin!;
    await sidecars.write(
      folder.path,
      metadata.withOrigin(origin.copyWith(downloads: [
        const ModDownload(modId: 100, modIdConfidence: OriginConfidence.exact),
        ...origin.patches,
      ])),
    );
    expect(await const LayerStore().writeJournal(folder, const LayerJournal(pairs: [
      (path: 'Ellen.ini', from: lowerUid, to: upperUid),
    ])), isTrue);
    Process.runSync('chmod', ['555', sidecars.metadataDir(folder.path)]);
    addTearDown(() => Process.runSync('chmod', ['755', sidecars.metadataDir(folder.path)]));

    final (:ready, :turnedOff, mended: _, broken: _) = await applier().readyLayers('Ellen', folder);

    expect(ready.failure, LayersNotReady.sidecar);
    expect(turnedOff, isFalse);
    expect(activation.calls, ['off', 'on']);
  });

  test('a journal that cannot be written moves nothing and turns the mod back on', () async {
    // A directory where the journal goes, so the file can't be written.
    Directory(journal().path).createSync(recursive: true);

    final result = await save();

    expect(result.outcome, PatchOrderOutcome.failed);
    expectAsBefore();
    expect(await recordedOrder(), opened);
    expect(activation.calls, ['off', 'on']);
  });

  test('a folder that cannot be read whole moves nothing and records nothing', () async {
    final locked = Directory(p.join(folder.path, 'Locked'))..createSync();
    Process.runSync('chmod', ['000', locked.path]);
    addTearDown(() => Process.runSync('chmod', ['755', locked.path]));

    final result = await save();

    expect(result.outcome, PatchOrderOutcome.unreadable);
    expectAsBefore();
    expect(await recordedOrder(), opened);
    expect(activation.calls, isEmpty);
  });

  test('a journal is decided pair by pair: a pair the record holds is left, another is put back', () async {
    // The record keeps the upper patch on top. Ellen.ini's pair says the same and is left; Body.dds's pair raised the
    // lower patch's file, which the record doesn't say, so it goes back.
    write(folder, 'Textures/Body.dds', 'lower body');
    write(LayerStore.directoryFor(folder, upperUid), 'Textures/Body.dds.orig', 'upper body');
    File(p.join(LayerStore.directoryFor(folder, lowerUid).path, 'Textures', 'Body.dds.orig')).deleteSync();
    expect(await const LayerStore().writeJournal(folder, const LayerJournal(pairs: [
      (path: 'Ellen.ini', from: lowerUid, to: upperUid),
      (path: 'Textures/Body.dds', from: upperUid, to: lowerUid),
    ])), isTrue);

    final (:ready, :turnedOff, mended: _, broken: _) = await applier().readyLayers('Ellen', folder);

    expect(ready.ok, isTrue);
    expect(turnedOff, isTrue, reason: 'off before the put-back');
    expect(journal().existsSync(), isFalse);
    expectAsBefore();
  });

  group('a raise or stash by copying that stopped before deleting its source', () {
    /// The journal of moving the lower patch on top at Ellen.ini, which the record doesn't hold.
    Future<void> journalled() async {
      expect(await const LayerStore().writeJournal(folder, const LayerJournal(pairs: [
        (path: 'Ellen.ini', from: upperUid, to: lowerUid),
      ])), isTrue);
    }

    test('a raise whose copy is in place is put back, the upper file on disk and no copy left twice', () async {
      // Stashed, then the lower patch's file copied onto disk with its stored copy still there.
      write(LayerStore.directoryFor(folder, upperUid), 'Ellen.ini.orig', 'upper ini');
      write(folder, 'Ellen.ini', 'lower ini');
      await journalled();

      expect((await applier().readyLayers('Ellen', folder)).ready.ok, isTrue);

      expect(journal().existsSync(), isFalse);
      expectAsBefore();
    });

    test('a stash whose copy is in the store keeps the file on disk and drops the copy', () async {
      write(LayerStore.directoryFor(folder, upperUid), 'Ellen.ini.orig', 'upper ini');
      await journalled();

      expect((await applier().readyLayers('Ellen', folder)).ready.ok, isTrue);

      expect(journal().existsSync(), isFalse);
      expectAsBefore();
    });
  });

  test('a journal whose pairs are already recorded is just removed, with the half-made copies beside it', () async {
    // A reorder that finished and was recorded, and whose journal stayed: the upper patch was moved on top.
    final journalled = LayerJournal(pairs: const [
      (path: 'Ellen.ini', from: lowerUid, to: upperUid),
      (path: 'Textures/Body.dds', from: lowerUid, to: upperUid),
    ]);
    expect(await const LayerStore().writeJournal(folder, journalled), isTrue);
    write(folder, 'Ellen.ini.zenith-moving', 'half a copy');

    final ready = await applier().layers.ready(folder);

    expect(ready.ok, isTrue);
    expect(journal().existsSync(), isFalse);
    expect(File(p.join(folder.path, 'Ellen.ini.zenith-moving')).existsSync(), isFalse);
    expectAsBefore();
  });

  test("a journal of a reorder that stopped before any move leaves the files and removes a copy's leftover", () async {
    final journalled = LayerJournal(pairs: const [
      (path: 'Ellen.ini', from: upperUid, to: lowerUid),
    ]);
    expect(await const LayerStore().writeJournal(folder, journalled), isTrue);
    write(LayerStore.directoryFor(folder, upperUid), 'Ellen.ini.orig.zenith-moving', 'half a copy');

    expect((await applier().layers.ready(folder)).ok, isTrue);

    expect(journal().existsSync(), isFalse);
    expect(File(p.join(LayerStore.directoryFor(folder, upperUid).path, 'Ellen.ini.orig.zenith-moving')).existsSync(),
        isFalse);
    expectAsBefore();
  });

  test('a journal cut short as it was written is dropped', () async {
    journal()
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{"pairs": [{"path": "Ell');

    expect((await applier().layers.ready(folder)).ok, isTrue);

    expect(journal().existsSync(), isFalse);
    expectAsBefore();
  });

  group("the tracking dialog's gateway, over a real library", () {
    late TempLibrary library;

    setUp(() async {
      library = await TempLibrary.create(prefix: 'zzz_patch_order_gateway_');
    });

    test('moves the files, records the order through the transform, and leaves the mod on', () async {
      final mod = library.createMod('Ellen');
      library.write('Ellen', 'Ellen.ini', 'upper ini');
      library.write('Ellen', 'Textures/Body.dds', 'upper body');
      write(LayerStore.directoryFor(mod, lowerUid), 'Ellen.ini.orig', 'lower ini');
      write(LayerStore.directoryFor(mod, lowerUid), 'Textures/Body.dds.orig', 'lower body');
      await library.writeOrigin(
        'Ellen',
        ModOrigin(
          source: 'gamebanana',
          provenance: OriginProvenance.downloaded,
          downloads: [
            const ModDownload(uid: baseUid, modId: 100, modIdConfidence: OriginConfidence.exact),
            layer(lowerUid, 111),
            layer(upperUid, 222),
          ],
        ),
      );
      expect(await library.service.activateMod('Ellen'), isTrue);
      final container = testContainer(overrides: library.overrides);
      addTearDown(container.dispose);
      final gateway = ResolveOriginGateway(container.read(modManagerServiceProvider.future), container: container);

      final result = await gateway.writeOrder(
        'Ellen',
        (current) => current?.withPatchOrder(const [upperUid, lowerUid]),
        opened: opened,
        order: const [upperUid, lowerUid],
      );

      expect(result.outcome, PatchOrderOutcome.written);
      expect(result.movedFiles, isTrue);
      expect(library.read('Ellen', 'Ellen.ini'), 'lower ini');
      expect(library.read('Ellen', 'Textures/Body.dds'), 'lower body');
      expect(library.originOf('Ellen')!.downloads.map((download) => download.uid), [baseUid, upperUid, lowerUid]);
      expect(library.snapshotsOf('Ellen'), isEmpty);
      expect(await library.service.isModActive('Ellen'), isTrue);
    });
  });
}
