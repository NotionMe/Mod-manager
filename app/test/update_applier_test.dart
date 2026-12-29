import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/core/constants.dart';
import 'package:zenith/models/mod_ingest.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/services/backup/snapshot_service.dart';
import 'package:zenith/services/folder_contents.dart';
import 'package:zenith/services/mod_uid.dart';
import 'package:zenith/services/patch_placement.dart';
import 'package:zenith/services/update_apply/update_applier.dart';
import 'package:zenith/services/update_apply/update_layout.dart';
import 'package:path/path.dart' as p;

/// Real directories, not mocks. The whole point of the update is what it does
/// to files on disk, and a fake filesystem would be asserting the fake's
/// semantics rather than `File.copy`'s and `Directory.delete`'s.
void main() {
  late Directory tmp;
  late Directory mods;
  late Directory extracts;
  late SnapshotService snapshots;
  late _FakeActivation activation;
  late UpdateApplier applier;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('zzz_update_apply_test_');
    mods = Directory(p.join(tmp.path, 'mods'))..createSync(recursive: true);
    extracts = Directory(p.join(tmp.path, 'extract'))
      ..createSync(recursive: true);
    snapshots = SnapshotService(rootPath: p.join(tmp.path, 'backups'));
    activation = _FakeActivation();
    applier = UpdateApplier(snapshots: snapshots, activation: activation);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  void write(Directory root, String relative, String contents) {
    final file = File(p.join(root.path, relative.replaceAll('/', p.separator)));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(contents);
  }

  String? read(Directory root, String relative) {
    final file = File(p.join(root.path, relative.replaceAll('/', p.separator)));
    return file.existsSync() ? file.readAsStringSync() : null;
  }

  /// The mod's own files in [root] by the name each has on disk, with their text.
  Map<String, String> filesOf(Directory root) => {
        for (final file in root.listSync(recursive: true).whereType<File>())
          if (p.relative(file.path, from: root.path).replaceAll(r'\', '/') case final name
              when !name.startsWith('${AppConstants.modMetadataDirName}/'))
            name: file.readAsStringSync(),
      };

  Directory modFolder(String name) =>
      Directory(p.join(mods.path, name))..createSync(recursive: true);

  Directory incoming(String name) =>
      Directory(p.join(extracts.path, name))..createSync(recursive: true);

  Future<UpdateApplyResult> run(
    String modName,
    Directory folder,
    List<Directory> sources, {
    ModIngest? ingest,
  }) async {
    final preview = await applier.preview(
      modFolder: folder,
      incomingFolders: sources.map((d) => d.path).toList(),
      ingest: ingest,
    );
    return applier.apply(
      modName: modName,
      modFolder: folder,
      preview: preview,
    );
  }

  test('everything in the folder goes with the old version', () async {
    // The folder is wiped before the copy, so `hand_merged.dds` goes with the old version: the folder ends up holding the new version and nothing else.
    // The snapshot is the way back.
    final mod = modFolder('Ellen');
    write(mod, 'ellen.ini', 'filename = Body.dds');
    write(mod, 'Body.dds', 'v1');
    write(mod, 'hand_merged.dds', 'somebody else');

    final source = incoming('Ellen v2');
    write(source, 'ellen.ini', 'filename = Body.dds');
    write(source, 'Body.dds', 'v2');

    final result = await run('Ellen', mod, [source]);

    expect(result.success, isTrue);
    expect(read(mod, 'Body.dds'), 'v2');
    expect(read(mod, 'hand_merged.dds'), isNull);
    expect(result.droppedFiles, ['hand_merged.dds']);
  });

  test('the folder keeps its own name even when the archive renamed its own',
      () async {
    final mod = modFolder('My Ellen Skin');
    write(mod, 'ellen.ini', 'filename = Body.dds');
    write(mod, 'Body.dds', 'v1');

    final source = incoming('Ellen v2 FINAL');
    write(source, 'ellen.ini', 'filename = Body.dds');
    write(source, 'Body.dds', 'v2');

    expect((await run('My Ellen Skin', mod, [source])).success, isTrue);
    expect(Directory(p.join(mods.path, 'My Ellen Skin')).existsSync(), isTrue);
    expect(Directory(p.join(mods.path, 'Ellen v2 FINAL')).existsSync(), isFalse);
  });

  test("a mod and an archive that both have the old data folder: the user's data stays, the archive's is left out", () async {
    final mod = modFolder('Ellen');
    write(mod, 'ellen.ini', 'filename = Body.dds');
    write(mod, 'Body.dds', 'v1');
    write(mod, '${AppConstants.oldModMetadataDirName}/metadata.json', '{"description":"mine"}');
    write(mod, '${AppConstants.oldModMetadataDirName}/images/cover.png', 'my cover');

    final source = incoming('Ellen');
    write(source, 'ellen.ini', 'filename = Body.dds');
    write(source, 'Body.dds', 'v2');
    write(source, '${AppConstants.oldModMetadataDirName}/metadata.json', '{"description":"a stranger"}');
    write(source, '${AppConstants.oldModMetadataDirName}/images/theirs.png', 'their cover');

    expect((await run('Ellen', mod, [source])).success, isTrue);

    final kept = Directory(p.join(mod.path, AppConstants.modMetadataDirName));
    expect(File(p.join(mod.path, 'Body.dds')).readAsStringSync(), 'v2');
    expect(File(p.join(kept.path, 'metadata.json')).readAsStringSync(), contains('mine'));
    expect(File(p.join(kept.path, 'images', 'cover.png')).readAsStringSync(), 'my cover');
    expect(File(p.join(kept.path, 'images', 'theirs.png')).existsSync(), isFalse);
    expect(Directory(p.join(mod.path, AppConstants.oldModMetadataDirName)).existsSync(), isFalse);
  });

  test("the archive's own sidecar never overwrites the user's", () async {
    final mod = modFolder('Ellen');
    write(mod, 'ellen.ini', 'filename = Body.dds');
    write(mod, 'Body.dds', 'v1');
    write(
      mod,
      '${AppConstants.modMetadataDirName}/metadata.json',
      '{"description":"mine"}',
    );

    final source = incoming('Ellen');
    write(source, 'ellen.ini', 'filename = Body.dds');
    write(source, 'Body.dds', 'v2');
    write(
      source,
      '${AppConstants.modMetadataDirName}/metadata.json',
      '{"description":"a stranger"}',
    );

    expect((await run('Ellen', mod, [source])).success, isTrue);
    final sidecar =
        read(mod, '${AppConstants.modMetadataDirName}/metadata.json')!;
    expect(sidecar, contains('mine'));
    expect(sidecar, isNot(contains('a stranger')),
        reason: "the archive's copy must not reach the folder");
    // Not asserted as an exact string: the update gives the folder its identity
    // on the way past, so the sidecar it leaves is the user's plus a uid.
    expect(sidecar, contains('"uid"'));
  });

  test('a renamed upstream .ini goes with the old version', () async {
    // Left in place it would load beside its successor, doubling the mod's hotkeys.
    final mod = modFolder('Ellen');
    write(mod, 'ellen.ini', 'filename = Body.dds');
    write(mod, 'Body.dds', 'v1');

    final source = incoming('Ellen');
    write(source, 'ellen_v2.ini', 'filename = Body.dds');
    write(source, 'Body.dds', 'v2');

    final result = await run('Ellen', mod, [source]);
    expect(result.droppedFiles, ['ellen.ini']);
    expect(read(mod, 'ellen.ini'), isNull);
    expect(read(mod, 'ellen_v2.ini'), isNotNull);
  });

  test('an old .ini is deleted under its real, mixed-case name', () async {
    // Mod authors ship `Ellen.ini`, `Miyabi.ini`, `MasterNico.ini`, and comparison is normalised because 3DMigoto is case-insensitive.
    // A lower-cased path reaching `File` opens nothing on Linux, so nothing would be deleted and nothing reported.
    final mod = modFolder('Ellen');
    write(mod, 'Ellen.ini', 'filename = Body.dds');
    write(mod, 'Body.dds', 'v1');

    final source = incoming('Ellen');
    write(source, 'Ellen_v2.ini', 'filename = Body.dds');
    write(source, 'Body.dds', 'v2');

    final result = await run('Ellen', mod, [source]);

    expect(result.droppedFiles, ['Ellen.ini'],
        reason: 'reported under the name the user actually has');
    expect(read(mod, 'Ellen.ini'), isNull);
    expect(read(mod, 'Ellen_v2.ini'), isNotNull);
  });

  test('an incoming patch is reported before anything is written', () async {
    final mod = modFolder('Ellen');
    write(mod, 'ellen.ini', 'filename = Body.dds');
    write(mod, 'Body.dds', 'v1');

    final source = incoming('Ellen fix');
    write(source, 'ellen.ini', 'filename = Body.dds\nfilename = Hair.dds');

    final preview = await applier.preview(
      modFolder: mod,
      incomingFolders: [source.path],
    );
    expect(preview.incomingIsPatch, isTrue);
    expect(preview.patch.missing, ['body.dds', 'hair.dds']);
  });

  test('the mod is deactivated for the copy and put back afterwards', () async {
    final mod = modFolder('Ellen');
    write(mod, 'ellen.ini', 'filename = Body.dds');
    write(mod, 'Body.dds', 'v1');
    activation.active.add('Ellen');

    final source = incoming('Ellen');
    write(source, 'ellen.ini', 'filename = Body.dds');
    write(source, 'Body.dds', 'v2');

    final result = await run('Ellen', mod, [source]);
    expect(result.reactivated, isTrue);
    expect(activation.log, ['deactivate:Ellen', 'activate:Ellen']);
    expect(activation.active, contains('Ellen'));
  });

  test('an inactive mod is never activated as a side effect', () async {
    final mod = modFolder('Ellen');
    write(mod, 'ellen.ini', 'filename = Body.dds');

    final source = incoming('Ellen');
    write(source, 'ellen.ini', 'filename = Body.dds');

    expect((await run('Ellen', mod, [source])).reactivated, isFalse);
    expect(activation.log, isEmpty);
  });

  test('a snapshot is taken before the write and holds the old files', () async {
    final mod = modFolder('Ellen');
    write(mod, 'ellen.ini', 'filename = Body.dds');
    write(mod, 'Body.dds', 'v1');

    final source = incoming('Ellen');
    write(source, 'ellen.ini', 'filename = Body.dds');
    write(source, 'Body.dds', 'v2');

    final result = await run('Ellen', mod, [source]);
    final snapshot = result.snapshot!;
    expect(
      read(Directory(p.join(snapshot.directory.path, 'files')), 'Body.dds'),
      'v1',
    );
    expect(snapshot.reason, SnapshotReason.beforeUpdate);
    // Found by the folder's identity, which the update assigned on its way
    // past — not by its name, which is what a rename would take away.
    expect((await snapshots.list(snapshot.modUid)).length, 1);
    expect(snapshot.modName, 'Ellen', reason: 'what it was called at the time');
  });

  test('a snapshot survives the rename the app never sees', () async {
    // **The reason the store is keyed by uid at all.** Renaming a folder in a
    // file manager runs no hook, so a group named after the folder would be
    // stranded here — unreachable from "Restore a previous version…" *and*
    // exempt from pruning, because retention protects each group's newest
    // entry forever.
    final mod = modFolder('Ellen');
    write(mod, 'ellen.ini', 'filename = Body.dds');
    write(mod, 'Body.dds', 'v1');
    final source = incoming('Ellen');
    write(source, 'ellen.ini', 'filename = Body.dds');
    write(source, 'Body.dds', 'v2');

    final taken = (await run('Ellen', mod, [source])).snapshot!;

    // No rename call, no migration, nothing told: the folder simply moves.
    final renamed = Directory(p.join(mods.path, 'Ellen but better'));
    mod.renameSync(renamed.path);

    final uid = await ModUid().read(renamed);
    expect(uid, taken.modUid, reason: 'the identity travelled with the folder');
    expect((await snapshots.list(uid)).length, 1);
    expect(
      read(Directory(p.join(taken.directory.path, 'files')), 'Body.dds'),
      'v1',
      reason: 'and the way back is still the old files',
    );
  });

  test('a rename does not split one mod into two histories', () async {
    // The pruning half of the same property. Two name-groups each keep a
    // newest entry forever, so a mod renamed between updates would quietly
    // become exempt from the budget twice over.
    final mod = modFolder('Ellen');
    write(mod, 'ellen.ini', 'filename = Body.dds');
    write(mod, 'Body.dds', 'v1');
    final source = incoming('Ellen');
    write(source, 'ellen.ini', 'filename = Body.dds');
    write(source, 'Body.dds', 'v2');
    final first = (await run('Ellen', mod, [source])).snapshot!;

    final renamed = Directory(p.join(mods.path, 'Ellen but better'));
    mod.renameSync(renamed.path);
    final second = (await run('Ellen but better', renamed, [source])).snapshot!;

    expect(second.modUid, first.modUid);
    expect((await snapshots.listAll()).length, 2);
    expect((await snapshots.uidsWithSnapshots()), {first.modUid},
        reason: 'one mod, one group, whatever it has been called');
  });

  test('nothing is written when the snapshot cannot be taken', () async {
    // No snapshot, no write: there is no other way back from an overwrite, so
    // proceeding trades a recoverable failure for an unrecoverable one.
    final mod = modFolder('Ellen');
    write(mod, 'Body.dds', 'v1');
    final source = incoming('Ellen');
    write(source, 'Body.dds', 'v2');

    final blocked = UpdateApplier(
      snapshots: _RefusingSnapshots(rootPath: p.join(tmp.path, 'nope')),
      activation: activation,
    );
    final preview = await blocked.preview(
      modFolder: mod,
      incomingFolders: [source.path],
    );
    final result = await blocked.apply(
      modName: 'Ellen',
      modFolder: mod,
      preview: preview,
    );

    expect(result.success, isFalse);
    expect(result.failure, UpdateApplyFailure.snapshot);
    expect(read(mod, 'Body.dds'), 'v1');
  });

  group('a write that breaks', () {
    /// Every file under [folder] by its path, with what it holds and its time. The mod's data is left out: saving it once
    /// more before the write is how the applier knows it can.
    Map<String, (String, DateTime)> contentsOf(Directory folder) => {
          for (final file in folder.listSync(recursive: true).whereType<File>())
            if (p.basename(file.path) != 'metadata.json')
              p.relative(file.path, from: folder.path): (file.readAsStringSync(), file.lastModifiedSync()),
        };

    void lock(FileSystemEntity entity) {
      Process.runSync('chmod', ['000', entity.path]);
      addTearDown(() => Process.runSync('chmod', ['700', entity.path]));
    }

    /// Ellen, on, with a file two folders deep, a layer's kept file, and times a copy of today would lose.
    Future<Directory> ellen() async {
      final mod = modFolder('Ellen');
      write(mod, 'ellen.ini', 'filename = Body.dds');
      write(mod, 'Body.dds', 'v1');
      write(mod, 'Same.dds', 'same in both');
      write(mod, 'Old/Deep/Hat.dds', 'v1 hat');
      write(mod, '${AppConstants.modMetadataDirName}/layers/abc/Body.dds', 'kept under a patch');
      await applier.uids.ensure(mod);
      for (final file in mod.listSync(recursive: true).whereType<File>()) {
        file.setLastModifiedSync(DateTime(2024, 5, 6, 7, 8, 10));
      }
      activation.active.add('Ellen');
      return mod;
    }

    /// The new version, whose last file can't be read, so the copy breaks with the others in place.
    Directory brokenUpdate() {
      final source = incoming('Ellen v2');
      write(source, 'ellen.ini', 'filename = Body.dds');
      write(source, 'Body.dds', 'v2');
      write(source, 'Same.dds', 'same in both');
      write(source, 'New/Scarf.dds', 'v2 scarf');
      write(source, 'Unreadable.dds', 'v2');
      lock(File(p.join(source.path, 'Unreadable.dds')));
      return source;
    }

    Future<UpdateApplyResult> update(Directory mod, Directory source, {void Function()? afterSnapshot}) async =>
        applier.apply(
          modName: 'Ellen',
          modFolder: mod,
          preview: await applier.preview(modFolder: mod, incomingFolders: [source.path]),
          onStep: (step) {
            if (step == UpdateWriteStep.replacingFiles) afterSnapshot?.call();
          },
        );

    /// The saved copy's Body.dds can't be read, so the rollback can't put it back.
    File savedBody() => Directory(p.join(tmp.path, 'backups'))
        .listSync(recursive: true)
        .whereType<File>()
        .singleWhere((f) => p.basename(f.path) == 'Body.dds' && !f.path.contains(AppConstants.modMetadataDirName));

    test('leaves the mod exactly as it was, still on, and keeps no saved copy of it', () async {
      final mod = await ellen();
      final before = contentsOf(mod);

      final result = await update(mod, brokenUpdate());

      expect(result.failure, UpdateApplyFailure.rolledBack);
      expect(result.stop, WriteStop.blocked);
      expect(contentsOf(mod), before);
      expect(Directory(p.join(mod.path, 'New')).existsSync(), isFalse);
      expect(activation.active, {'Ellen'});
      expect(result.brokenMod('Ellen'), isNull);
      expect(await snapshots.listAll(), isEmpty, reason: 'it is the folder again, and would push an older version out');
    });

    test('of a patch leaves the mod and the kept files of its layers exactly as they were', () async {
      final mod = await ellen();
      final before = contentsOf(mod);
      final source = incoming('patch');
      write(source, 'Body.dds', 'patched');
      write(source, 'Extra.dds', 'patch');
      final contents = await readFolderContents(source);
      final existing = await readFolderContents(mod);
      lock(File(p.join(source.path, 'Extra.dds')));

      final result = await applier.applyPatchInto(
        modName: 'Ellen',
        modFolder: mod,
        source: source,
        incoming: contents,
        existing: existing,
        placement: resolvePatchPlacement(incoming: contents.files, target: existing.files),
      );

      expect(result.failure, UpdateApplyFailure.rolledBack);
      expect(contentsOf(mod), before);
      expect(activation.active, {'Ellen'});
    });

    test('and can not be put back leaves the mod off, with the rest of its files back and the saved copy kept', () async {
      final mod = await ellen();

      final result = await update(mod, brokenUpdate(), afterSnapshot: () => lock(savedBody()));

      expect(result.failure, UpdateApplyFailure.copy);
      expect(result.stop, WriteStop.blocked);
      expect(activation.active, isEmpty);
      expect(read(mod, 'Body.dds'), isNull);
      expect(read(mod, 'Old/Deep/Hat.dds'), 'v1 hat');
      expect(read(mod, 'New/Scarf.dds'), isNull);
      expect(result.brokenMod('Ellen'), isNotNull);
      expect(await snapshots.listAll(), hasLength(1));
    });

    test('is finished by Restore once what stopped it is gone, however often it was pressed before', () async {
      final mod = await ellen();
      final before = contentsOf(mod);
      late File saved;
      final result = await update(mod, brokenUpdate(), afterSnapshot: () => lock(saved = savedBody()));
      final broken = result.brokenMod('Ellen')!;
      Future<UpdateApplyResult> restore() =>
          applier.restore(modName: 'Ellen', modFolder: mod, snapshot: broken.snapshot);

      for (var press = 0; press < 3; press++) {
        final failed = await restore();
        expect((failed.success, failed.stop), (false, WriteStop.blocked));
        expect(activation.active, isEmpty);
      }
      expect(await snapshots.listAll(), hasLength(1), reason: 'copies of the broken folder would push the good one out');
      Process.runSync('chmod', ['600', saved.path]);

      expect((await restore()).success, isTrue);
      expect(contentsOf(mod), before);
      expect(activation.active, {'Ellen'});
    });

    /// Ellen left broken on purpose: her saved Body.dds is locked, and [unlock] frees it.
    Future<({Directory mod, ModSnapshot snapshot, void Function() unlock})> brokenEllen() async {
      final mod = await ellen();
      late File saved;
      final result = await update(mod, brokenUpdate(), afterSnapshot: () => lock(saved = savedBody()));
      expect(result.failure, UpdateApplyFailure.copy);
      return (mod: mod, snapshot: result.snapshot!, unlock: () => Process.runSync('chmod', ['600', saved.path]));
    }

    /// The applier as the next start of the app makes it, which only knows what is on disk.
    UpdateApplier restarted() =>
        UpdateApplier(snapshots: SnapshotService(rootPath: p.join(tmp.path, 'backups')), activation: activation);

    test('is still known as broken after a restart: History saves no copy of it and turns it on again', () async {
      final broken = await brokenEllen();
      final after = restarted();

      expect((await after.restore(modName: 'Ellen', modFolder: broken.mod, snapshot: broken.snapshot)).success, isFalse);
      expect(await snapshots.listAll(), hasLength(1));
      broken.unlock();
      final restored = await after.restore(modName: 'Ellen', modFolder: broken.mod, snapshot: broken.snapshot);

      expect(restored.success, isTrue);
      expect(read(broken.mod, 'Body.dds'), 'v1');
      expect(activation.active, {'Ellen'});
      expect(await snapshots.listAll(), hasLength(1));
    });

    test('and has a file of the user since is restored with a copy that holds it', () async {
      final broken = await brokenEllen();
      write(broken.mod, 'Mine.ini', 'mine');
      broken.unlock();

      final restored = await applier.restore(modName: 'Ellen', modFolder: broken.mod, snapshot: broken.snapshot);

      expect(restored.success, isTrue);
      expect(read(broken.mod, 'Mine.ini'), isNull);
      expect(read(Directory(p.join(restored.snapshot!.directory.path, 'files')), 'Mine.ini'), 'mine');
    });

    test('is restored to an older version with no copy of the broken one', () async {
      final mod = await ellen();
      final older = (await snapshots.take(
              modName: 'Ellen', modUid: (await applier.uids.read(mod))!, modFolder: mod, reason: SnapshotReason.beforeUpdate))
          .snapshot!;
      write(mod, 'Body.dds', 'v1.5');
      // The newest saved Body.dds is the one to lock.
      final result = await update(mod, brokenUpdate(),
          afterSnapshot: () => lock(Directory(p.join(tmp.path, 'backups'))
              .listSync(recursive: true)
              .whereType<File>()
              .singleWhere((f) => p.basename(f.path) == 'Body.dds' && f.readAsStringSync() == 'v1.5')));
      expect(result.failure, UpdateApplyFailure.copy);

      final restored = await applier.restore(modName: 'Ellen', modFolder: mod, snapshot: older);

      expect((restored.success, restored.snapshot), (true, null));
      expect(read(mod, 'Body.dds'), 'v1');
      expect(activation.active, {'Ellen'});
      expect(await snapshots.listAll(), hasLength(2));
    });

    test('is put back before the next update, so that one replaces the good version and turns the mod on', () async {
      final broken = await brokenEllen();
      final good = incoming('Ellen v3');
      write(good, 'ellen.ini', 'filename = Body.dds');
      write(good, 'Body.dds', 'v3');

      final blocked = await update(broken.mod, good);
      expect((blocked.failure, blocked.stop), (UpdateApplyFailure.copy, WriteStop.blocked));
      expect(blocked.brokenMod('Ellen')!.snapshot.id, broken.snapshot.id);
      expect(await snapshots.listAll(), hasLength(1));
      broken.unlock();
      final result = await update(broken.mod, good);

      expect(result.success, isTrue);
      expect(read(broken.mod, 'Body.dds'), 'v3');
      expect(activation.active, {'Ellen'});
      expect(read(Directory(p.join(result.snapshot!.directory.path, 'files')), 'Body.dds'), 'v1');
    });

    test('is put back before a patch goes in, which is placed over the good version', () async {
      final broken = await brokenEllen();
      broken.unlock();
      final source = incoming('patch');
      write(source, 'Hat.dds', 'patched hat');
      final contents = await readFolderContents(source);
      // Read while broken, as the install's window did.
      final existing = await readFolderContents(broken.mod);

      final result = await applier.applyPatchInto(
        modName: 'Ellen',
        modFolder: broken.mod,
        source: source,
        incoming: contents,
        existing: existing,
        placement: resolvePatchPlacement(incoming: contents.files, target: existing.files),
      );

      expect(result.success, isTrue);
      expect(read(broken.mod, 'Body.dds'), 'v1');
      expect(read(broken.mod, 'Old/Deep/Hat.dds'), 'patched hat');
      expect(activation.active, {'Ellen'});
    });

    test('says a full drive from any other cause', () {
      expect(writeStopOf(const FileSystemException('', '', OSError('', 28))), WriteStop.full);
      expect(writeStopOf(const FileSystemException('', '', OSError('', 13))), WriteStop.blocked);
      expect(writeStopOf(const FileSystemException('', '', OSError('', 5))), WriteStop.unknown);
      expect(writeStopOf(StateError('')), WriteStop.unknown);
    });
  }, skip: Platform.isLinux ? null : 'files are locked with chmod');

  group('putting files back (SnapshotService.putBack)', () {
    late Directory mod;
    late ModSnapshot saved;
    final old = DateTime(2024, 5, 6, 7, 8, 10);

    setUp(() async {
      mod = modFolder('Ellen');
      write(mod, 'Body.dds', 'v1');
      write(mod, 'Hat/Top.dds', 'v1 hat');
      for (final file in mod.listSync(recursive: true).whereType<File>()) {
        file.setLastModifiedSync(old);
      }
      saved = (await snapshots.take(
              modName: 'Ellen', modUid: 'u1', modFolder: mod, reason: SnapshotReason.beforeUpdate))
          .snapshot!;
    });

    test('the new files go before the old ones come: one can be where an old folder was', () async {
      Directory(p.join(mod.path, 'Hat')).deleteSync(recursive: true);
      write(mod, 'Hat', 'a file now');

      expect(await snapshots.putBack(saved, mod), isNull);
      expect(read(mod, 'Hat/Top.dds'), 'v1 hat');
    });

    test('a file with the same bytes and another time gets its old time back', () async {
      File(p.join(mod.path, 'Body.dds')).setLastModifiedSync(DateTime(2026));

      expect(await snapshots.putBack(saved, mod), isNull);
      expect(File(p.join(mod.path, 'Body.dds')).lastModifiedSync(), old);
    });

    test('an old file another program holds is left alone, and is no reason to call the mod broken', () async {
      final held = File(p.join(mod.path, 'Hat', 'Top.dds'));
      Process.runSync('chmod', ['000', held.path]);
      Process.runSync('chmod', ['500', held.parent.path]);
      addTearDown(() => Process.runSync('chmod', ['-R', '700', mod.path]));
      write(mod, 'Body.dds', 'v2');

      expect(await snapshots.putBack(saved, mod), isNull);
      expect(read(mod, 'Body.dds'), 'v1');
      expect(held.existsSync(), isTrue);
    });
  }, skip: Platform.isLinux ? null : 'files are locked with chmod');

  test('a combined install writes each folder back into its subfolder', () async {
    final mod = modFolder('Ellen Pack');
    write(mod, 'Skin/skin.ini', 'filename = Body.dds');
    write(mod, 'Skin/Body.dds', 'v1');
    write(mod, 'Dep/dep.dds', 'v1');

    final skin = incoming('Skin');
    write(skin, 'skin.ini', 'filename = Body.dds');
    write(skin, 'Body.dds', 'v2');
    final dep = incoming('Dep');
    write(dep, 'dep.dds', 'v2');

    final result = await run(
      'Ellen Pack',
      mod,
      [skin, dep],
      ingest: const ModIngest(
        mode: IngestMode.combined,
        folders: ['Skin', 'Dep'],
      ),
    );

    expect(result.success, isTrue);
    expect(read(mod, 'Skin/Body.dds'), 'v2');
    expect(read(mod, 'Dep/dep.dds'), 'v2');
  });

  test('a layout the user picked is previewed like a recorded one', () async {
    // The stop is the same as below; the flow then asks, and previews again with the answer.
    final mod = modFolder('Ellen');
    write(mod, 'ellen.ini', 'x = 1');
    final a = incoming('Ellen');
    write(a, 'ellen.ini', 'x = 2');
    final b = incoming('Wings');
    write(b, 'wings.dds', 'x');

    final stopped =
        await applier.preview(modFolder: mod, incomingFolders: [a.path, b.path]);
    expect(stopped.layout.problem, UpdateLayoutProblem.layoutUnknown);

    final picked = await applier.preview(
      modFolder: mod,
      incomingFolders: [a.path, b.path],
      ingest: ingestFromPick(['Ellen', 'Wings']),
    );
    expect(picked.canProceed, isTrue);
    expect(picked.layout.mappings.map((m) => m.targetSubPath),
        unorderedEquals(['Ellen', 'Wings']));
    expect(picked.incoming.files, {'ellen/ellen.ini', 'wings/wings.dds'});
  });

  test('an unreplayable layout refuses rather than guessing', () async {
    final mod = modFolder('Ellen');
    write(mod, 'ellen.ini', 'x = 1');
    final a = incoming('Ellen');
    write(a, 'ellen.ini', 'x = 2');
    final b = incoming('previews');
    write(b, 'shot.png', 'x');

    final preview =
        await applier.preview(modFolder: mod, incomingFolders: [a.path, b.path]);
    expect(preview.canProceed, isFalse);

    final result = await applier.apply(
      modName: 'Ellen',
      modFolder: mod,
      preview: preview,
    );
    expect(result.failure, UpdateApplyFailure.layout);
    expect(read(mod, 'ellen.ini'), 'x = 1');
  });

  group("files that come from the mod's own folder", () {
    late Directory mod;

    setUp(() {
      mod = modFolder('Ellen');
      write(mod, 'ellen.ini', 'filename = Body.dds');
      write(mod, 'Textures/Body.dds', 'v1');
      activation.active.add('Ellen');
    });

    /// Writes [folders] into the mod as an Update it does, and expects a refusal that touched nothing.
    Future<void> expectRefused(Map<String, String> folders) async {
      final before = filesOf(mods);
      final steps = <UpdateWriteStep>[];

      final result = await applier.applyBaseThenPatch(
        modName: 'Ellen',
        modFolder: mod,
        preview: await applier.previewDropped(folders),
        patchFiles: const [],
        onStep: steps.add,
      );

      expect(result.failure, UpdateApplyFailure.sourceInMod);
      expect(result.snapshot, isNull);
      expect(filesOf(mods), before);
      expect(await snapshots.listAll(), isEmpty);
      expect(activation.log, isEmpty);
      expect(steps, isEmpty);
    }

    test('are refused for the folder itself, one in it and one that holds it', () async {
      await expectRefused({mod.path: ''});
      await expectRefused({p.join(mod.path, 'Textures'): ''});
      await expectRefused({mods.path: ''});
    });

    test('are refused through a link', () async {
      final link = Link(p.join(tmp.path, 'link'))..createSync(mod.path);
      await expectRefused({link.path: ''});
      await expectRefused({p.join(link.path, 'Textures'): ''});
    });

    test('are refused when only one of several folders is from there', () async {
      final other = incoming('Hair');
      write(other, 'hair.ini', 'x = 1');
      await expectRefused({other.path: 'Hair', p.join(mod.path, 'Textures'): 'Textures'});
    });

    test('are refused for an update by layout too', () async {
      final result = await run('Ellen', mod, [mod]);

      expect(result.failure, UpdateApplyFailure.sourceInMod);
      expect(read(mod, 'Textures/Body.dds'), 'v1');
      expect(activation.log, isEmpty);
    });
  });

  test('a hotkey the new version moved is reported as before → after',
      () async {
    final mod = modFolder('Ellen');
    write(mod, 'ellen.ini', '[KeySkin]\nkey = F7\ntype = cycle');
    final source = incoming('Ellen');
    write(source, 'ellen.ini', '[KeySkin]\nkey = F9\ntype = cycle');

    final result = await run('Ellen', mod, [source]);
    final change = result.keybindChanges.single;
    expect(change.displayName, 'Skin');
    expect(change.before, 'F7');
    expect(change.after, 'F9');
  });

  test('a hotkey the new version left alone is not reported at all', () async {
    // The reason this is a diff and not an inventory: a list that appears after
    // every update, changed or not, is a list people learn to skip.
    final mod = modFolder('Ellen');
    write(mod, 'ellen.ini', '[KeySkin]\nkey = F7\ntype = cycle');
    final source = incoming('Ellen');
    write(source, 'ellen.ini', '[KeySkin]\nkey = F7\ntype = cycle\nx = 1');

    final result = await run('Ellen', mod, [source]);
    expect(result.keybindChanges, isEmpty);
  });

  group('rollback', () {
    test('puts the old files back and snapshots the current state first',
        () async {
      final mod = modFolder('Ellen');
      write(mod, 'ellen.ini', 'filename = Body.dds');
      write(mod, 'Body.dds', 'v1');

      final source = incoming('Ellen');
      write(source, 'ellen.ini', 'filename = Body.dds');
      write(source, 'Body.dds', 'v2');
      final applied = await run('Ellen', mod, [source]);
      expect(read(mod, 'Body.dds'), 'v2');

      final restored = await applier.restore(
        modName: 'Ellen',
        modFolder: mod,
        snapshot: applied.snapshot!,
      );

      expect(restored.success, isTrue);
      expect(read(mod, 'Body.dds'), 'v1');
      expect(restored.snapshot!.reason, SnapshotReason.beforeRestore);
      // Both in one group, because both are of the same mod — the rollback did
      // not restore an older sidecar over the folder's identity and start a
      // second history under a new one.
      expect(restored.snapshot!.modUid, applied.snapshot!.modUid);
      expect((await snapshots.list(applied.snapshot!.modUid)).length, 2);
    });

    test('the folder keeps its identity through a rollback', () async {
      // **The way this feature could eat itself.** A snapshot is a complete
      // copy of the folder, sidecar included, and a restore overwrites with the
      // same semantics — so a sidecar restored over the live one takes the
      // folder's identity with it. Every snapshot in this store was taken after
      // its folder had a uid, which is what makes the restored one carry the
      // same identity rather than none.
      final mod = modFolder('Ellen');
      write(mod, 'ellen.ini', 'filename = Body.dds');
      write(mod, 'Body.dds', 'v1');

      final source = incoming('Ellen');
      write(source, 'ellen.ini', 'filename = Body.dds');
      write(source, 'Body.dds', 'v2');
      final applied = await run('Ellen', mod, [source]);
      final uid = await ModUid().read(mod);
      expect(uid, applied.snapshot!.modUid);

      await applier.restore(
        modName: 'Ellen',
        modFolder: mod,
        snapshot: applied.snapshot!,
      );

      expect(await ModUid().read(mod), uid,
          reason: 'a rollback that dropped this would strand every saved '
              'version of the mod at the moment of recovery');
      expect((await snapshots.list(uid)).length, 2);
    });

    test('removes what the newer version added, in reverse', () async {
      final mod = modFolder('Ellen');
      write(mod, 'ellen.ini', 'filename = Body.dds');
      write(mod, 'Body.dds', 'v1');

      final source = incoming('Ellen');
      write(source, 'ellen_v2.ini', 'filename = Body.dds');
      write(source, 'Body.dds', 'v2');
      write(source, 'Textures/Glow.dds', 'new');
      final applied = await run('Ellen', mod, [source]);
      expect(read(mod, 'ellen.ini'), isNull);

      final restored = await applier.restore(
        modName: 'Ellen',
        modFolder: mod,
        snapshot: applied.snapshot!,
      );
      expect(read(mod, 'ellen.ini'), isNotNull);
      expect(read(mod, 'ellen_v2.ini'), isNull);
      expect(read(mod, 'Textures/Glow.dds'), isNull);
      expect(Directory(p.join(mod.path, 'Textures')).existsSync(), isFalse,
          reason: 'a folder only the newer version used goes with its file');
      expect(restored.droppedFiles, unorderedEquals(['ellen_v2.ini', 'Textures/Glow.dds']));
    });

    test('removes a file the newer version renamed only in letter case', () async {
      final mod = modFolder('Ellen');
      write(mod, 'Ellen.ini', 'v1');
      write(mod, 'Textures/Body.dds', 'v1');

      final source = incoming('Ellen');
      write(source, 'ellen.ini', 'v2');
      write(source, 'textures/Body.dds', 'v2');
      final applied = await run('Ellen', mod, [source]);

      final restored = await applier.restore(modName: 'Ellen', modFolder: mod, snapshot: applied.snapshot!);

      expect(filesOf(mod), {'Ellen.ini': 'v1', 'Textures/Body.dds': 'v1'}, reason: 'the game loads both spellings');
      expect(Directory(p.join(mod.path, 'textures')).existsSync(), isFalse);
      expect(restored.droppedFiles, unorderedEquals(['ellen.ini', 'textures/Body.dds']));
    }, skip: Platform.isWindows ? 'needs a disk that tells letter case apart' : null);

    test('removes every spelling the saved version does not have, and keeps each one it does', () async {
      final mod = modFolder('Ellen');
      write(mod, 'Ellen.ini', 'v1');
      write(mod, 'ELLEN.ini', 'v1 too');
      final uid = (await ModUid().ensure(mod))!;
      final saved = (await snapshots.take(
              modName: 'Ellen', modUid: uid, modFolder: mod, reason: SnapshotReason.beforeUpdate))
          .snapshot!;
      write(mod, 'ellen.ini', 'v2');
      write(mod, 'eLLen.ini', 'v2 too');

      await applier.restore(modName: 'Ellen', modFolder: mod, snapshot: saved);

      expect(filesOf(mod), {'Ellen.ini': 'v1', 'ELLEN.ini': 'v1 too'});
    }, skip: Platform.isWindows ? 'needs a disk that tells letter case apart' : null);

    test('keeps the restored file where both spellings are one file', () async {
      final mod = modFolder('Ellen');
      write(mod, 'Ellen.ini', 'v1');
      final uid = (await ModUid().ensure(mod))!;
      final saved = (await snapshots.take(
              modName: 'Ellen', modUid: uid, modFolder: mod, reason: SnapshotReason.beforeUpdate))
          .snapshot!;
      // A hard link stands in for a disk that ignores letter case: two names, one file.
      expect((await Process.run('ln', ['Ellen.ini', 'ellen.ini'], workingDirectory: mod.path)).exitCode, 0);

      final restored = await applier.restore(modName: 'Ellen', modFolder: mod, snapshot: saved);

      expect(restored.droppedFiles, isEmpty);
      expect(read(mod, 'Ellen.ini'), 'v1');
      expect(read(mod, 'ellen.ini'), 'v1');
    }, skip: Platform.isWindows ? 'needs a disk that tells letter case apart' : null);
  });

  group('retention', () {
    test('prune leaves the newest and removes what the policy names', () async {
      final mod = modFolder('Ellen');
      write(mod, 'Body.dds', 'v1');
      for (var i = 0; i < 5; i++) {
        await snapshots.take(
          modName: 'Ellen',
          modUid: 'ellen-uid',
          modFolder: mod,
          reason: SnapshotReason.beforeUpdate,
          now: DateTime.now().subtract(Duration(days: 200 - i)),
        );
      }
      expect((await snapshots.list('ellen-uid')).length, 5);

      final plan = await snapshots.prune();
      expect(plan.prune.length, 2);
      expect((await snapshots.list('ellen-uid')).length, 3);
    });
  });

  /// A **patch** written into a mod folder that already works.
  ///
  /// The same operation as an update and the same order, because it carries the
  /// same risk. What differs is only the copy: individual files, each where the
  /// target already keeps that name.
  group('applyPatchInto', () {
    /// Resolves and applies in one go, the way the install flow does.
    Future<UpdateApplyResult> applyPatch(
      String modName,
      Directory folder,
      Directory source,
    ) async {
      final incomingContents = await readFolderContents(source);
      final existing = await readFolderContents(folder);
      return applier.applyPatchInto(
        modName: modName,
        modFolder: folder,
        source: source,
        incoming: incomingContents,
        existing: existing,
        placement: resolvePatchPlacement(
          incoming: incomingContents.files,
          target: existing.files,
        ),
      );
    }

    test('a bare file replaces the one the target keeps in a subfolder',
        () async {
      // The failure this exists to prevent is silent: written at the root, the
      // file lands beside the mod, every reference still resolves to the
      // original, and nothing changes in the game with no error anywhere.
      final folder = modFolder('Ellen');
      write(folder, 'ellen.ini', '[TextureOverride]\nfilename = tex/body.dds');
      write(folder, 'tex/body.dds', 'original');

      final source = incoming('patch');
      write(source, 'body.dds', 'patched');

      final result = await applyPatch('Ellen', folder, source);

      expect(result.success, isTrue);
      expect(read(folder, 'tex/body.dds'), 'patched');
      expect(
        read(folder, 'body.dds'),
        isNull,
        reason: 'a copy at the root would be a file nothing reads',
      );
    });

    test('the wrapper is never nested inside the target', () async {
      // A rootless archive is wrapped in a folder named after the archive. Copy
      // that folder in and the patch does not apply *and* there are two live
      // `.ini` files, because a `filename` resolves beside its own `.ini`.
      final folder = modFolder('Ellen');
      write(folder, 'ellen.ini', 'x');
      write(folder, 'body.dds', 'original');

      final source = incoming('Ellen No Blur v2');
      write(source, 'body.dds', 'patched');

      await applyPatch('Ellen', folder, source);

      expect(read(folder, 'body.dds'), 'patched');
      expect(
        Directory(p.join(folder.path, 'Ellen No Blur v2')).existsSync(),
        isFalse,
      );
    });

    test('a file the target does not have is added where it sits', () async {
      final folder = modFolder('Ellen');
      write(folder, 'ellen.ini', 'x');

      final source = incoming('patch');
      write(source, 'extra/glow.dds', 'new');

      final result = await applyPatch('Ellen', folder, source);

      expect(result.success, isTrue);
      expect(read(folder, 'extra/glow.dds'), 'new');
    });

    test('nothing is written without a snapshot', () async {
      // The same trade an update refuses to make: there is no other way back
      // from an overwrite, so proceeding would turn a recoverable failure into
      // an unrecoverable one.
      final refusing = UpdateApplier(
        snapshots: _RefusingSnapshots(rootPath: p.join(tmp.path, 'backups')),
        activation: activation,
      );
      final folder = modFolder('Ellen');
      write(folder, 'body.dds', 'original');
      final source = incoming('patch');
      write(source, 'body.dds', 'patched');

      final contents = await readFolderContents(source);
      final existing = await readFolderContents(folder);
      final result = await refusing.applyPatchInto(
        modName: 'Ellen',
        modFolder: folder,
        source: source,
        incoming: contents,
        existing: existing,
        placement: resolvePatchPlacement(
          incoming: contents.files,
          target: existing.files,
        ),
      );

      expect(result.success, isFalse);
      expect(result.failure, UpdateApplyFailure.snapshot);
      expect(read(folder, 'body.dds'), 'original');
    });

    test('the folder can be rolled back to before the patch', () async {
      // What the snapshot is *for*. A patch applied to the wrong mod is one
      // click from undone.
      final folder = modFolder('Ellen');
      write(folder, 'body.dds', 'original');
      final source = incoming('patch');
      write(source, 'body.dds', 'patched');

      final result = await applyPatch('Ellen', folder, source);
      expect(read(folder, 'body.dds'), 'patched');

      await applier.restore(
        modName: 'Ellen',
        modFolder: folder,
        snapshot: result.snapshot!,
      );
      expect(read(folder, 'body.dds'), 'original');
    });

    test('an unsettled placement writes nothing at all', () async {
      // Two variant subfolders holding the same name. Picking would be a guess
      // about which variant the user runs, invisible once written — so the
      // caller has to ask first, and passing the question through unanswered
      // must not be a way round that.
      final folder = modFolder('Ellen');
      write(folder, 'sfw/body.dds', 'sfw original');
      write(folder, 'nsfw/body.dds', 'nsfw original');
      final source = incoming('patch');
      write(source, 'body.dds', 'patched');

      final result = await applyPatch('Ellen', folder, source);

      expect(result.success, isFalse);
      expect(read(folder, 'sfw/body.dds'), 'sfw original');
      expect(read(folder, 'nsfw/body.dds'), 'nsfw original');
    });

    test('an active mod is deactivated and switched back on', () async {
      // For open file handles, never for link integrity — the same reason the
      // update path does it.
      final folder = modFolder('Ellen');
      write(folder, 'body.dds', 'original');
      final source = incoming('patch');
      write(source, 'body.dds', 'patched');
      activation.active.add('Ellen');

      final result = await applyPatch('Ellen', folder, source);

      expect(result.reactivated, isTrue);
      expect(activation.log, ['deactivate:Ellen', 'activate:Ellen']);
    });

    test('our own sidecar is never copied into the target', () async {
      // An archive can arrive carrying one. Copying it over would replace the
      // target's own description, gallery and — worse — its origin block.
      final folder = modFolder('Ellen');
      write(folder, 'body.dds', 'original');
      final source = incoming('patch');
      write(source, 'body.dds', 'patched');
      write(source, '${AppConstants.modMetadataDirName}/metadata.json',
          '{"description":"a stranger"}');

      await applyPatch('Ellen', folder, source);

      // A sidecar is there, and it is **ours**: the write gave the folder its
      // identity before snapshotting it. What must never arrive is the
      // archive's content.
      final sidecar =
          read(folder, '${AppConstants.modMetadataDirName}/metadata.json')!;
      expect(sidecar, isNot(contains('a stranger')));
      expect(sidecar, contains('"uid"'));
    });
  });
}

class _FakeActivation implements ModActivationPort {
  final Set<String> active = {};
  final List<String> log = [];

  @override
  Future<bool> isActive(String modName) async => active.contains(modName);

  @override
  Future<bool> activate(String modName) async {
    log.add('activate:$modName');
    active.add(modName);
    return true;
  }

  @override
  Future<bool> deactivate(String modName) async {
    log.add('deactivate:$modName');
    active.remove(modName);
    return true;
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
