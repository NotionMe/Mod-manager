import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/installed_file.dart';
import 'package:mod_manager_flutter/models/mod_download.dart';
import 'package:mod_manager_flutter/models/mod_metadata.dart';
import 'package:mod_manager_flutter/models/mod_origin.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/services/backup/snapshot_service.dart';
import 'package:mod_manager_flutter/services/layer_store.dart';
import 'package:mod_manager_flutter/services/mod_metadata_service.dart';
import 'package:mod_manager_flutter/services/update_apply/update_applier.dart';
import 'package:path/path.dart' as p;

/// **Taking a patch back out of a folder**, end to end over a real directory.
///
/// `patch_removal_test.dart` covers which files get which treatment; this is the
/// write. The properties worth pinning are the ones a user would find out about
/// the hard way: the version under each file comes back, the patch's own go, and the
/// snapshot exists before any of it happens.
class _FakeActivation implements ModActivationPort {
  final Set<String> active = {};
  final List<String> log = [];

  @override
  Future<bool> isActive(String modName) async => active.contains(modName);

  @override
  Future<bool> activate(String modName) async {
    log.add('activate:$modName');
    return active.add(modName);
  }

  @override
  Future<bool> deactivate(String modName) async {
    log.add('deactivate:$modName');
    return active.remove(modName);
  }
}

/// Stands in for a full disk or a read-only app-data directory.
class _RefusingSnapshots extends SnapshotService {
  _RefusingSnapshots({required super.rootPath});

  @override
  Future<SnapshotAttempt> take({
    required String modName,
    required String modUid,
    required Directory modFolder,
    required SnapshotReason reason,
    String? version,
    String? versionLabel,
    DateTime? now,
  }) async =>
      const SnapshotAttempt.failed();
}

void main() {
  const baseUid = 'b0000001';
  const patchUid = 'a0000001';
  const store = LayerStore();

  late Directory tmp;
  late Directory folder;
  late SnapshotService snapshots;
  late _FakeActivation activation;
  late UpdateApplier applier;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('zzz_remove_patch_');
    folder = Directory(p.join(tmp.path, 'mods', 'Ellen Swimsuit'))..createSync(recursive: true);
    snapshots = SnapshotService(rootPath: p.join(tmp.path, 'backups'));
    activation = _FakeActivation();
    applier = UpdateApplier(snapshots: snapshots, activation: activation);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  void write(String relative, String contents) {
    final file = File(p.join(folder.path, relative.replaceAll('/', p.separator)));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(contents);
  }

  String? read(String relative) {
    final file = File(p.join(folder.path, relative.replaceAll('/', p.separator)));
    return file.existsSync() ? file.readAsStringSync() : null;
  }

  Future<void> record(ModOrigin origin) => ModMetadataService().write(folder.path, const ModMetadata().withOrigin(origin));

  ModOrigin stack(List<ModDownload> patches) => ModOrigin(
        source: 'gamebanana',
        provenance: OriginProvenance.downloaded,
        downloads: [
          const ModDownload(uid: baseUid, modId: 585282, modIdConfidence: OriginConfidence.exact),
          ...patches,
        ],
      );

  const thePatch = ModDownload(
    role: DownloadRole.patch,
    uid: patchUid,
    modId: 605460,
    modIdConfidence: OriginConfidence.exact,
    versionConfidence: OriginConfidence.exact,
    files: [
      InstalledFile(path: 'Textures/Body.dds', role: InstalledFileRole.replaced),
      InstalledFile(path: 'patch.ini', role: InstalledFileRole.added),
    ],
  );

  /// A folder holding the mod plus a patch the app installed into it: the patch replaced `Textures/Body.dds`, whose
  /// mod version is kept under the mod's layer, and added `patch.ini`.
  Future<void> patched() async {
    write('ellen.ini', 'the mod');
    write('Textures/Body.dds', "the mod's body");
    await store.keep(modFolder: folder, uid: baseUid, relativePath: 'Textures/Body.dds');
    write('Textures/Body.dds', "the patch's body");
    write('patch.ini', 'the patch');
    await record(stack([thePatch]));
  }

  Future<PatchRemovalResult> remove([ModDownload patch = thePatch]) =>
      applier.removePatch(modName: 'Ellen Swimsuit', modFolder: folder, patch: patch);

  test("a record that can't be saved stops it before anything moves", () async {
    await patched();
    activation.active.add('Ellen Swimsuit');
    final sidecar = p.join(folder.path, '.zenith');
    Process.runSync('chmod', ['555', sidecar]);
    addTearDown(() => Process.runSync('chmod', ['755', sidecar]));

    final result = await remove();

    expect(result.failure, UpdateApplyFailure.recordBlocked);
    expect(result.snapshot, isNull);
    expect(read('Textures/Body.dds'), "the patch's body");
    expect(read('patch.ini'), 'the patch');
    expect(activation.log, isEmpty);
  }, skip: Platform.isWindows);

  test('the mod comes back and the patch goes', () async {
    await patched();

    final result = await remove();

    expect(result.success, isTrue);
    expect(read('Textures/Body.dds'), "the mod's body");
    expect(read('patch.ini'), isNull);
    expect(read('ellen.ini'), 'the mod', reason: 'a file neither download claimed is untouched');
    expect(result.restored, ['Textures/Body.dds']);
    expect(result.deleted, ['patch.ini']);
    expect(result.failed, isEmpty);
  });

  test('the copy that came back leaves its store, and the patch has none left', () async {
    await patched();

    await remove();

    expect(await store.held(folder), isEmpty);
    expect(LayerStore.directoryFor(folder, patchUid).existsSync(), isFalse);
  });

  test('a snapshot is taken before anything changes', () async {
    await patched();

    final result = await remove();

    expect(result.snapshot, isNotNull);
    // Its own reason, so a rollback list does not call this an update.
    expect(result.snapshot!.reason, SnapshotReason.beforePatchRemoval);
    final saved = File(p.join(result.snapshot!.directory.path, 'files', 'Textures', 'Body.dds'));
    expect(saved.readAsStringSync(), "the patch's body", reason: 'the folder as it was, patch and all');
  });

  test('no snapshot means no write at all', () async {
    // Proceeding would swap a recoverable failure for an unrecoverable one.
    applier = UpdateApplier(
      snapshots: _RefusingSnapshots(rootPath: p.join(tmp.path, 'backups')),
      activation: activation,
    );
    await patched();

    final result = await remove();

    expect(result.success, isFalse);
    expect(result.failure, UpdateApplyFailure.snapshot);
    expect(read('patch.ini'), 'the patch', reason: 'nothing was removed');
    expect(read('Textures/Body.dds'), "the patch's body");
    expect(await store.held(folder), {(baseUid, 'textures/body.dds')}, reason: 'and the way back is still there');
  });

  test('an active mod is switched off for the write and back on after', () async {
    // For open file handles: the game's loader holds them on Windows and the copy fails against them.
    activation.active.add('Ellen Swimsuit');
    await patched();

    final result = await remove();

    expect(activation.log, ['deactivate:Ellen Swimsuit', 'activate:Ellen Swimsuit']);
    expect(result.reactivated, isTrue);
    expect(activation.active, contains('Ellen Swimsuit'));
  });

  test('a mod that was off stays off', () async {
    await patched();

    final result = await remove();

    expect(activation.log, isEmpty);
    expect(result.reactivated, isFalse);
  });

  test('a file with no copy kept under it is left alone, not deleted', () async {
    // Deleting it would take the mod's file with the patch and leave a hole.
    write('Textures/Body.dds', "the patch's body");
    const patch = ModDownload(
      role: DownloadRole.patch,
      uid: patchUid,
      modId: 605460,
      files: [InstalledFile(path: 'Textures/Body.dds', role: InstalledFileRole.replaced)],
    );
    await record(stack([patch]));

    final result = await remove(patch);

    expect(result.success, isTrue);
    expect(read('Textures/Body.dds'), "the patch's body");
    expect(result.restored, isEmpty);
    expect(result.deleted, isEmpty);
  });

  test('a copy that cannot come back stays held, the patch file stays, and the removal says so', () async {
    await patched();
    // Every rename refused, the copy fallback's included: a file held open by another program.
    applier = UpdateApplier(
      snapshots: snapshots,
      activation: activation,
      store: LayerStore(rename: (source, target) async => throw FileSystemException('held open', source.path)),
    );

    final result = await remove();

    expect(result.success, isTrue);
    expect(result.failed, ['Textures/Body.dds']);
    expect(read('Textures/Body.dds'), "the patch's body", reason: 'no hole where the file was');
    expect(await store.held(folder), contains((baseUid, 'textures/body.dds')), reason: 'a retry can still bring it up');
    expect(result.deleted, ['patch.ini']);
  });

  test('a gone mod folder changes nothing and says so', () async {
    await patched();
    await folder.delete(recursive: true);

    final result = await remove();

    expect(result.success, isFalse);
    expect(result.failure, UpdateApplyFailure.modMissing);
    expect(result.snapshot, isNull);
  });

  test('two patches are removed one at a time', () async {
    // Taking one out must leave the other working.
    write('Textures/Body.dds', "the mod's body");
    await store.keep(modFolder: folder, uid: baseUid, relativePath: 'Textures/Body.dds');
    write('Textures/Body.dds', 'patch A');
    write('b_patch.ini', 'patch B');
    const a = ModDownload(
      role: DownloadRole.patch,
      uid: patchUid,
      modId: 605460,
      files: [InstalledFile(path: 'Textures/Body.dds', role: InstalledFileRole.replaced)],
    );
    const b = ModDownload(
      role: DownloadRole.patch,
      uid: 'a0000002',
      modId: 611203,
      files: [InstalledFile(path: 'b_patch.ini', role: InstalledFileRole.added)],
    );
    await record(stack([a, b]));

    await remove(a);

    expect(read('Textures/Body.dds'), "the mod's body");
    expect(read('b_patch.ini'), 'patch B', reason: 'the other patch survives');
  });

  group('two patches sharing a path', () {
    const lower = ModDownload(
      role: DownloadRole.patch,
      uid: patchUid,
      modId: 605460,
      files: [InstalledFile(path: 'Body.dds', role: InstalledFileRole.replaced)],
    );
    // A second patch from the same page, on top of the first.
    const upper = ModDownload(
      role: DownloadRole.patch,
      uid: 'a0000002',
      modId: 605460,
      files: [InstalledFile(path: 'Body.dds', role: InstalledFileRole.replaced)],
    );

    Future<void> twoPatches() async {
      write('Body.dds', 'the upper patch');
      Directory(p.join(LayerStore.directoryFor(folder, baseUid).path)).createSync(recursive: true);
      File(p.join(LayerStore.directoryFor(folder, baseUid).path, 'Body.dds${LayerStore.suffix}')).writeAsStringSync('the mod');
      Directory(p.join(LayerStore.directoryFor(folder, patchUid).path)).createSync(recursive: true);
      File(p.join(LayerStore.directoryFor(folder, patchUid).path, 'Body.dds${LayerStore.suffix}'))
          .writeAsStringSync('the lower patch');
      await record(stack([lower, upper]));
    }

    test('the top out first: the lower patch comes up, then the mod', () async {
      await twoPatches();

      await remove(upper);
      expect(read('Body.dds'), 'the lower patch');
      await record(stack([lower]));
      await remove(lower);
      expect(read('Body.dds'), 'the mod');
      expect(await store.held(folder), isEmpty);
    });

    test('the lower out first: the top stays on disk and the lower copy goes, then the mod comes back', () async {
      await twoPatches();

      final first = await remove(lower);
      expect(first.restored, isEmpty);
      expect(first.deleted, isEmpty);
      expect(read('Body.dds'), 'the upper patch');
      expect(await store.held(folder), {(baseUid, 'body.dds')});

      await record(stack([upper]));
      await remove(upper);
      expect(read('Body.dds'), 'the mod');
    });
  });
}
