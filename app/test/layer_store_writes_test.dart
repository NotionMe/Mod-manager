import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/installed_file.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_metadata.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/services/backup/snapshot_service.dart';
import 'package:zenith/services/folder_contents.dart';
import 'package:zenith/services/layer_moves.dart' show LayerFolder;
import 'package:zenith/services/layer_store.dart';
import 'package:zenith/services/mod_metadata_service.dart';
import 'package:zenith/services/patch_placement.dart';
import 'package:zenith/services/update_apply/update_applier.dart';
import 'package:path/path.dart' as p;

class _NoActivation implements ModActivationPort {
  @override
  Future<bool> isActive(String modName) async => false;

  @override
  Future<bool> activate(String modName) async => true;

  @override
  Future<bool> deactivate(String modName) async => true;
}

/// On until a write turns it off, recording each turn.
class _RecordedActivation implements ModActivationPort {
  final List<String> calls = [];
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

/// A store whose read of the folder and the stores fails, as one a file locked after the snapshot would.
class _UnreadableStore extends LayerStore {
  const _UnreadableStore();

  @override
  Future<LayerFolder?> readFolder(Directory modFolder) async => null;
}

/// A store that can't write the copies [failsFor] is about, as on a drive that fills up.
class _FailingStore extends LayerStore {
  const _FailingStore({this.stash_ = false, this.put_ = false});

  final bool stash_;
  final bool put_;

  static const _full = FileSystemException('full', '', OSError('No space left on device', 28));

  @override
  Future<bool> stash({required Directory modFolder, required String uid, required String relativePath}) => stash_
      ? throw _full
      : super.stash(modFolder: modFolder, uid: uid, relativePath: relativePath);

  @override
  Future<void> put({
    required Directory modFolder,
    required String uid,
    required String relativePath,
    required File source,
  }) =>
      put_ ? throw _full : super.put(modFolder: modFolder, uid: uid, relativePath: relativePath, source: source);
}

/// Takes snapshots that lose [lost] from their files right after they are taken.
class _LosingSnapshots extends SnapshotService {
  _LosingSnapshots(String rootPath, this.lost) : super(rootPath: rootPath);

  final String lost;

  @override
  Future<SnapshotAttempt> take({
    required String modName,
    required String modUid,
    required Directory modFolder,
    required SnapshotReason reason,
    String? version,
    String? versionLabel,
    DateTime? now,
  }) async {
    final attempt = await super.take(
      modName: modName,
      modUid: modUid,
      modFolder: modFolder,
      reason: reason,
      version: version,
      versionLabel: versionLabel,
      now: now,
    );
    File(p.join(attempt.snapshot!.directory.path, 'files', lost)).deleteSync();
    return attempt;
  }
}

/// **Every write keeps each layer's own version of a shared file under that layer** (`docs/applying-updates.md` §5),
/// over a real folder with its sidecar: a base update under two patches, a lower patch's own update, a new file's
/// folder spelling, and a restore.
void main() {
  const baseUid = 'b0000001';
  const lowerUid = 'a0000001';
  const upperUid = 'a0000002';
  const store = LayerStore();

  late Directory tmp;
  late Directory folder;
  late SnapshotService snapshots;
  late UpdateApplier applier;
  final sidecars = ModMetadataService();

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('zzz_layer_writes_');
    folder = Directory(p.join(tmp.path, 'mods', 'Ellen'))..createSync(recursive: true);
    snapshots = SnapshotService(rootPath: p.join(tmp.path, 'backups'));
    applier = UpdateApplier(snapshots: snapshots, activation: _NoActivation());
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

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

  void keep(String uid, String relative, String contents) =>
      write(LayerStore.directoryFor(folder, uid), '$relative${LayerStore.suffix}', contents);

  Directory incoming(String name, Map<String, String> files) {
    final root = Directory(p.join(tmp.path, 'extract', name))..createSync(recursive: true);
    for (final entry in files.entries) {
      write(root, entry.key, entry.value);
    }
    return root;
  }

  ModDownload layer(String uid, int modId, List<String> paths) => ModDownload(
        role: DownloadRole.patch,
        uid: uid,
        modId: modId,
        modIdConfidence: OriginConfidence.exact,
        files: [for (final path in paths) InstalledFile(path: path, role: InstalledFileRole.replaced)],
      );

  Future<void> record(List<ModDownload> patches) => sidecars.write(
        folder.path,
        const ModMetadata().withOrigin(ModOrigin(
          source: 'gamebanana',
          provenance: OriginProvenance.downloaded,
          downloads: [
            const ModDownload(uid: baseUid, modId: 100, modIdConfidence: OriginConfidence.exact),
            ...patches,
          ],
        )),
      );

  Future<UpdateApplyResult> baseUpdate(Map<String, String> files, List<String> patchFiles) async {
    final preview = await applier.preview(modFolder: folder, incomingFolders: [incoming('base v2', files).path]);
    return applier.applyBaseThenPatch(modName: 'Ellen', modFolder: folder, preview: preview, patchFiles: patchFiles);
  }

  Future<UpdateApplyResult> placePatch(Map<String, String> files, {DownloadKey? layer}) async {
    final source = incoming('patch', files);
    final incomingFiles = await readFolderContents(source);
    final existing = await readFolderContents(folder);
    return applier.applyPatchInto(
      modName: 'Ellen',
      modFolder: folder,
      source: source,
      incoming: incomingFiles,
      existing: existing,
      placement: resolvePatchPlacement(incoming: incomingFiles.files, target: existing.files),
      layer: layer,
    );
  }

  Future<PatchRemovalResult> takeOut(ModDownload patch) =>
      applier.removePatch(modName: 'Ellen', modFolder: folder, patch: patch);

  /// Every snapshot taken so far, of any mod.
  int snapshotCount() {
    final root = Directory(p.join(tmp.path, 'backups'));
    if (!root.existsSync()) return 0;
    return root.listSync(recursive: true).where((entity) => p.basename(entity.path) == 'manifest.json').length;
  }

  group('two patches sharing a path, through a base update', () {
    final lower = layer(lowerUid, 111, ['Body.dds']);
    final upper = layer(upperUid, 222, ['Body.dds']);

    Future<void> updated() async {
      write(folder, 'ellen.ini', 'v1 ini');
      write(folder, 'Body.dds', 'upper');
      keep(baseUid, 'Body.dds', 'v1 body');
      keep(lowerUid, 'Body.dds', 'lower');
      await record([lower, upper]);

      final result = await baseUpdate({'ellen.ini': 'v2 ini', 'Body.dds': 'v2 body'}, ['Body.dds']);
      expect(result.success, isTrue);
    }

    test('the top patch stays on disk, the new version is kept under the base, the lower patch keeps its own', () async {
      await updated();

      expect(read('Body.dds'), 'upper');
      expect(kept(baseUid, 'Body.dds'), 'v2 body', reason: 'the old version is in the snapshot, not the store');
      expect(kept(lowerUid, 'Body.dds'), 'lower');
    });

    test('top out first: the lower patch comes up, then the new version', () async {
      await updated();

      await takeOut(upper);
      expect(read('Body.dds'), 'lower');
      await record([lower]);
      await takeOut(lower);
      expect(read('Body.dds'), 'v2 body');
    });

    test('lower out first: the top stays, then the new version comes up', () async {
      await updated();

      await takeOut(lower);
      expect(read('Body.dds'), 'upper');
      expect(kept(lowerUid, 'Body.dds'), isNull);
      await record([upper]);
      await takeOut(upper);
      expect(read('Body.dds'), 'v2 body');
    });

    test("a moved path's copies under other layers move with it", () async {
      write(folder, 'ellen.ini', 'v1 ini');
      write(folder, 'Body.dds', 'upper');
      keep(lowerUid, 'Body.dds', 'lower');
      await record([lower, upper]);

      // The new version keeps the texture in a subfolder, so the patch goes back there.
      final result = await baseUpdate({'ellen.ini': 'v2 ini', 'Textures/Body.dds': 'v2 body'}, ['Body.dds']);

      expect(result.success, isTrue);
      expect(read('Textures/Body.dds'), 'upper');
      expect(kept(lowerUid, 'Textures/Body.dds'), 'lower');
      expect(kept(lowerUid, 'Body.dds'), isNull);
    });
  });

  test("a key edit in the top patch's .ini survives a base update and a Take out of the patch under it", () async {
    // Both patches and the new version write ellen.ini; the user rebound a key in the top patch's.
    const edited = '[KeySwap]\n;zenith: key = F7\nkey = F9\n';
    write(folder, 'ellen.ini', edited);
    keep(baseUid, 'ellen.ini', 'v1 ini');
    keep(lowerUid, 'ellen.ini', 'lower ini');
    await record([layer(lowerUid, 111, ['ellen.ini']), layer(upperUid, 222, ['ellen.ini'])]);

    final result = await baseUpdate({'ellen.ini': 'v2 ini', 'Body.dds': 'v2 body'}, ['ellen.ini']);

    expect(result.success, isTrue);
    expect(read('ellen.ini'), edited, reason: 'the file on disk is what comes back');
    expect(kept(baseUid, 'ellen.ini'), 'v2 ini');
    expect(kept(lowerUid, 'ellen.ini'), 'lower ini');

    await takeOut(layer(lowerUid, 111, ['ellen.ini']));
    expect(read('ellen.ini'), edited, reason: "the lower patch's copy never goes over the top patch's file");
  });

  test("a patch file that can't go back over the new version fails the whole update, never half a patch", () async {
    write(folder, 'ellen.ini', 'v1 ini');
    write(folder, 'Body.dds', 'patch body');
    await record([layer(upperUid, 222, ['Body.dds'])]);
    // The snapshot loses the patch's file right after it is taken, so copying it back fails.
    applier = UpdateApplier(
      snapshots: _LosingSnapshots(p.join(tmp.path, 'backups'), 'Body.dds'),
      activation: _NoActivation(),
    );

    final result = await baseUpdate({'ellen.ini': 'v2 ini', 'Body.dds': 'v2 body'}, ['Body.dds']);

    expect(result.success, isFalse);
    expect(read('ellen.ini'), 'v1 ini');
    // The saved copy itself is what lost it here, so the file can't come back either.
    expect(result.failure, anyOf(UpdateApplyFailure.rolledBack, UpdateApplyFailure.copy));
  });

  test('a write that breaks while putting a patch back over the new version is put back whole, the mod on again', () async {
    write(folder, 'ellen.ini', 'v1 ini');
    write(folder, 'Body.dds', 'patch body');
    await record([layer(upperUid, 222, ['Body.dds'])]);
    final activation = _RecordedActivation();
    applier = UpdateApplier(snapshots: snapshots, activation: activation, store: const _FailingStore(stash_: true));

    final result = await baseUpdate({'ellen.ini': 'v2 ini', 'Body.dds': 'v2 body'}, ['Body.dds']);

    expect((result.failure, result.stop), (UpdateApplyFailure.rolledBack, WriteStop.full));
    expect((read('ellen.ini'), read('Body.dds')), ('v1 ini', 'patch body'));
    expect(activation.active, isTrue);
  });

  test("a lower patch's update whose file can't be kept under the top patch is put back whole", () async {
    write(folder, 'Fix.ini', 'fix v1');
    write(folder, 'Body.dds', 'upper');
    keep(lowerUid, 'Body.dds', 'lower v1');
    await record([layer(lowerUid, 111, ['Body.dds', 'Fix.ini']), layer(upperUid, 222, ['Body.dds'])]);
    applier = UpdateApplier(snapshots: snapshots, activation: _NoActivation(), store: const _FailingStore(put_: true));

    final result = await placePatch({'Fix.ini': 'fix v2', 'Body.dds': 'lower v2'}, layer: const DownloadKey.patch(111));

    expect((result.failure, result.stop), (UpdateApplyFailure.rolledBack, WriteStop.full));
    expect((read('Fix.ini'), read('Body.dds'), kept(lowerUid, 'Body.dds')), ('fix v1', 'upper', 'lower v1'));
  });

  test("a patch's own update keeps a dropped path it cannot take out in its record", () async {
    // The patch replaced the mod's Body.dds and nothing kept the mod's version, so its file stays and stays its.
    write(folder, 'Body.dds', 'patch body');
    write(folder, 'Fix.ini', 'fix v1');
    await record([layer(upperUid, 222, ['Body.dds', 'Fix.ini'])]);

    final result = await placePatch({'Fix.ini': 'fix v2'}, layer: const DownloadKey.patch(222));

    expect(result.success, isTrue);
    expect(read('Body.dds'), 'patch body');
    expect(result.writtenFiles.map((file) => file.path), containsAll(['Fix.ini', 'Body.dds']));
  });

  group('two patches from one page', () {
    test("an update of either is refused, and nothing is written", () async {
      write(folder, 'Body.dds', 'upper');
      write(folder, 'Hair.dds', 'lower hair');
      keep(baseUid, 'Body.dds', 'the mod');
      await record([layer(lowerUid, 700, ['Hair.dds']), layer(upperUid, 700, ['Body.dds'])]);

      final result = await placePatch({'Body.dds': 'upper v2'}, layer: const DownloadKey.patch(700));

      expect(result.success, isFalse);
      expect(result.snapshot, isNull, reason: 'refused before the snapshot');
      expect(read('Body.dds'), 'upper');
      expect(read('Hair.dds'), 'lower hair');
    });

    test('an update of a layer the record no longer has is refused rather than put on top', () async {
      write(folder, 'Body.dds', 'the mod');
      await record(const []);

      final result = await placePatch({'Body.dds': 'v2'}, layer: const DownloadKey.patch(700));

      expect(result.success, isFalse);
      expect(read('Body.dds'), 'the mod');
    });
  });

  group('the stores of layers the record does not name', () {
    test("a Take out drops the patch's store even when a file could not come back", () async {
      write(folder, 'Body.dds', 'upper');
      keep(lowerUid, 'Body.dds', 'lower');
      keep(upperUid, 'Hair.dds', "the patch's own copy");
      await record([layer(lowerUid, 111, ['Body.dds']), layer(upperUid, 222, ['Body.dds'])]);
      // Every rename refused, and the copy fallback's too, so the lower patch's copy cannot come up.
      applier = UpdateApplier(
        snapshots: snapshots,
        activation: _NoActivation(),
        store: LayerStore(rename: (_, _) async => throw const FileSystemException('refused')),
      );

      final result = await takeOut(layer(upperUid, 222, ['Body.dds']));

      expect(result.success, isTrue);
      expect(result.failed, ['Body.dds']);
      expect(read('Body.dds'), 'upper');
      expect(kept(lowerUid, 'Body.dds'), 'lower', reason: 'the copy that did not come back is still held');
      expect(LayerStore.directoryFor(folder, upperUid).existsSync(), isFalse);
    });

    test('a patch placed on top drops a store no layer names, and keeps the others', () async {
      write(folder, 'Body.dds', 'the mod');
      await record(const []);
      keep('deadbeef', 'Body.dds', 'left by a patch whose record went');

      final result = await placePatch({'Body.dds': 'patch'});

      expect(result.success, isTrue);
      expect(LayerStore.directoryFor(folder, 'deadbeef').existsSync(), isFalse);
      expect(kept(baseUid, 'Body.dds'), 'the mod');
    });
  });

  test('a Take out of a patch the record no longer has does nothing and takes no snapshot', () async {
    write(folder, 'Body.dds', 'patch');
    await record(const []);

    final result = await takeOut(layer(upperUid, 222, ['Body.dds']));

    expect(result.layerGone, isTrue);
    expect(result.snapshot, isNull);
    expect(snapshotCount(), 0);
    expect(read('Body.dds'), 'patch');
  });

  test("a lower patch's own update leaves the disk to the patch above and fills its own store", () async {
    write(folder, 'Body.dds', 'upper');
    keep(baseUid, 'Body.dds', 'the mod');
    keep(lowerUid, 'Body.dds', 'lower');
    await record([layer(lowerUid, 111, ['Body.dds']), layer(upperUid, 222, ['Body.dds'])]);

    final result = await placePatch({'Body.dds': 'lower v2'}, layer: const DownloadKey.patch(111));

    expect(result.success, isTrue);
    expect(result.layerUid, lowerUid);
    expect(read('Body.dds'), 'upper');
    expect(kept(lowerUid, 'Body.dds'), 'lower v2');
    expect(kept(baseUid, 'Body.dds'), 'the mod');
  });

  test('a new file under a folder the mod spells in another case lands in that folder', () async {
    write(folder, 'Textures/Body.dds', 'the mod');
    await record(const []);

    final result = await placePatch({'textures/Glow.dds': 'glow'});

    expect(result.success, isTrue);
    expect(read('Textures/Glow.dds'), 'glow');
    expect(Directory(p.join(folder.path, 'textures')).existsSync(), isFalse, reason: 'no second folder beside it');
  });

  group('a restore', () {
    Future<ModSnapshot> saved() async {
      write(folder, 'Body.dds', 'patch');
      keep(baseUid, 'Body.dds', 'the mod');
      await record([layer(upperUid, 222, ['Body.dds'])]);
      final attempt = await snapshots.take(
        modName: 'Ellen',
        modUid: 'ellen-uid',
        modFolder: folder,
        reason: SnapshotReason.beforeUpdate,
      );
      return attempt.snapshot!;
    }

    test("leaves the folder's stores as the snapshot had them", () async {
      final snapshot = await saved();
      // Since then: the base's copy came back and another layer kept one.
      File(p.join(LayerStore.directoryFor(folder, baseUid).path, 'Body.dds${LayerStore.suffix}')).deleteSync();
      keep(lowerUid, 'Hair.dds', 'stray');

      final result = await applier.restore(modName: 'Ellen', modFolder: folder, snapshot: snapshot);

      expect(result.success, isTrue);
      expect(await store.held(folder), {(baseUid, 'body.dds')});
      expect(kept(baseUid, 'Body.dds'), 'the mod');
    });

    test('refuses a snapshot without its manifest, changes nothing and takes no snapshot of its own', () async {
      final snapshot = await saved();
      File(p.join(snapshot.directory.path, 'manifest.json')).deleteSync();
      write(folder, 'Body.dds', 'newer');

      final result = await applier.restore(modName: 'Ellen', modFolder: folder, snapshot: snapshot);

      expect(result.success, isFalse);
      expect(result.snapshot, isNull);
      expect(snapshotCount(), 0, reason: 'a refused restore spends no retention slot');
      expect(read('Body.dds'), 'newer');
      expect(await store.held(folder), {(baseUid, 'body.dds')});
    });
  });

  group('a folder that cannot be read whole after the snapshot', () {
    final lower = layer(lowerUid, 111, ['Body.dds']);
    late _RecordedActivation activation;

    setUp(() async {
      write(folder, 'Body.dds', 'lower');
      keep(baseUid, 'Body.dds', 'base');
      await record([lower]);
      activation = _RecordedActivation();
      applier = UpdateApplier(snapshots: snapshots, activation: activation, store: const _UnreadableStore());
    });

    test('stops a patch placement with nothing written, its snapshot kept and the mod back on', () async {
      final result = await placePatch({'Body.dds': 'new'});

      expect(result.failure, UpdateApplyFailure.unreadable);
      expect(result.snapshot, isNotNull);
      expect(snapshotCount(), 1);
      expect(read('Body.dds'), 'lower');
      expect(kept(baseUid, 'Body.dds'), 'base');
      expect(activation.calls, ['off', 'on']);
    });

    test('stops a Take out with nothing changed, its snapshot kept and the mod back on', () async {
      final result = await takeOut(lower);

      expect(result.failure, UpdateApplyFailure.unreadable);
      expect(result.snapshot, isNotNull);
      expect(snapshotCount(), 1);
      expect(read('Body.dds'), 'lower');
      expect(kept(baseUid, 'Body.dds'), 'base');
      expect(activation.calls, ['off', 'on']);
    });
  });
}
