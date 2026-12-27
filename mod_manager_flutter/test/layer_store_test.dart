import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/installed_file.dart';
import 'package:mod_manager_flutter/models/mod_download.dart';
import 'package:mod_manager_flutter/models/mod_origin.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/services/layer_store.dart';
import 'package:path/path.dart' as path;

/// **Each layer's own version of a shared file, kept in the mod folder under the layer's uid.**
///
/// Every stored file carries `.orig`, so the loader, which reads every `.ini` under the mod, never sees one. Copies
/// leave the file they copy in place, renames move it; each reports whether it worked.
void main() {
  const store = LayerStore();

  late Directory root;
  late Directory mod;

  setUp(() {
    root = Directory.systemTemp.createTempSync('layer_store_test_');
    mod = Directory(path.join(root.path, 'Ellen Swimsuit'))..createSync();
  });

  tearDown(() => root.deleteSync(recursive: true));

  void write(Directory dir, String relative, String contents) {
    final file = File(path.join(dir.path, relative));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(contents);
  }

  String? read(Directory dir, String relative) {
    final file = File(path.join(dir.path, relative));
    return file.existsSync() ? file.readAsStringSync() : null;
  }

  String layers(String uid, String relative) => '.zenith/layers/$uid/$relative.orig';

  void chmod(String mode, Directory dir) => Process.runSync('chmod', [mode, dir.path]);

  List<String> stored() {
    final dir = LayerStore.rootOf(mod);
    if (!dir.existsSync()) return const [];
    return [
      for (final entity in dir.listSync(recursive: true))
        if (entity is File) path.relative(entity.path, from: dir.path).replaceAll(r'\', '/'),
    ]..sort();
  }

  group('copies', () {
    test('keep copies the file on disk into the layer\'s store, suffixed, keeping its time', () async {
      write(mod, 'Textures/Body.dds', 'base');
      final time = DateTime(2024, 5, 6);
      File(path.join(mod.path, 'Textures/Body.dds')).setLastModifiedSync(time);

      expect(await store.keep(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'Textures/Body.dds'), isTrue);

      expect(stored(), ['aaaaaaaa/Textures/Body.dds.orig']);
      expect(read(mod, 'Textures/Body.dds'), 'base', reason: 'a copy leaves the disk alone');
      expect(File(path.join(mod.path, layers('aaaaaaaa', 'Textures/Body.dds'))).lastModifiedSync(), time);
    });

    test('keep replaces what the layer already held: the copy on disk is its current version', () async {
      write(mod, 'Ellen.ini', 'old');
      await store.keep(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'Ellen.ini');
      write(mod, 'Ellen.ini', 'edited');

      await store.keep(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'Ellen.ini');

      expect(read(mod, layers('aaaaaaaa', 'Ellen.ini')), 'edited');
    });

    test('keep of a path with nothing on disk keeps nothing', () async {
      expect(await store.keep(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'missing.dds'), isFalse);
      expect(stored(), isEmpty);
    });

    test('put copies an incoming file into the store, not onto disk', () async {
      final incoming = Directory(path.join(root.path, 'archive'))..createSync();
      write(incoming, 'Body.dds', 'patch v2');
      write(mod, 'Body.dds', 'patch above');

      await store.put(
          modFolder: mod, uid: 'aaaaaaaa', relativePath: 'Body.dds', source: File(path.join(incoming.path, 'Body.dds')));

      expect(read(mod, layers('aaaaaaaa', 'Body.dds')), 'patch v2');
      expect(read(mod, 'Body.dds'), 'patch above');
    });

    test('put throws when it can not, so the write it is part of is put back', () async {
      await expectLater(
        store.put(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'Body.dds', source: File(path.join(root.path, 'gone.dds'))),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  group('renames', () {
    test('stash moves the file on disk into the store, replacing what it held', () async {
      write(mod, 'Body.dds', 'top');
      write(mod, layers('bbbbbbbb', 'Body.dds'), 'stale');

      expect(await store.stash(modFolder: mod, uid: 'bbbbbbbb', relativePath: 'Body.dds'), isTrue);

      expect(read(mod, 'Body.dds'), isNull);
      expect(read(mod, layers('bbbbbbbb', 'Body.dds')), 'top');
    });

    test('raise moves the stored copy onto disk, and a stash then raise swaps two versions', () async {
      write(mod, 'Sub/Body.dds', 'p2');
      write(mod, layers('aaaaaaaa', 'Sub/Body.dds'), 'p1');

      expect(await store.stash(modFolder: mod, uid: 'bbbbbbbb', relativePath: 'Sub/Body.dds'), isTrue);
      expect(await store.raise(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'Sub/Body.dds'), isTrue);

      expect(read(mod, 'Sub/Body.dds'), 'p1');
      expect(stored(), ['bbbbbbbb/Sub/Body.dds.orig']);
    });

    test('raise over a file on disk replaces it, and the copy leaves the store with it', () async {
      write(mod, layers('aaaaaaaa', 'Body.dds'), 'base');
      write(mod, 'Body.dds', 'patch');

      expect(await store.raise(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'Body.dds'), isTrue);

      expect(read(mod, 'Body.dds'), 'base');
      expect(stored(), isEmpty);
    });

    test('raise of a copy the store does not hold fails and leaves the disk alone', () async {
      write(mod, 'Body.dds', 'top');
      expect(await store.raise(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'Body.dds'), isFalse);
      expect(read(mod, 'Body.dds'), 'top');
    });

    test('stash of a path with nothing on disk fails', () async {
      expect(await store.stash(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'Body.dds'), isFalse);
    });
  });

  group('a rename refused, so copied then deleted', () {
    // Refuses a rename between two directories, as one across devices is; a rename within one directory still works.
    final acrossDevices = LayerStore(rename: (source, target) async {
      if (path.dirname(source.path) != path.dirname(target)) {
        throw FileSystemException('cross-device link', source.path);
      }
      await source.rename(target);
    });
    final refusingAll = LayerStore(rename: (source, target) async {
      throw FileSystemException('in use', target);
    });

    List<String> everything() => [
          for (final entity in mod.listSync(recursive: true))
            if (entity is File) path.relative(entity.path, from: mod.path).replaceAll(r'\', '/'),
        ]..sort();

    test('the file moves whole, keeping its time, and nothing is left beside it', () async {
      write(mod, 'Body.dds', 'top');
      final time = DateTime(2024, 5, 6);
      File(path.join(mod.path, 'Body.dds')).setLastModifiedSync(time);

      expect(await acrossDevices.stash(modFolder: mod, uid: 'bbbbbbbb', relativePath: 'Body.dds'), isTrue);

      expect(everything(), [layers('bbbbbbbb', 'Body.dds')]);
      expect(File(path.join(mod.path, layers('bbbbbbbb', 'Body.dds'))).lastModifiedSync(), time);
    });

    test('a target that was there before the move is never deleted, and a failed copy never replaces it', () async {
      write(mod, layers('aaaaaaaa', 'Body.dds'), 'base');
      write(mod, 'Body.dds', 'patch');

      expect(await refusingAll.raise(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'Body.dds'), isFalse);

      expect(read(mod, 'Body.dds'), 'patch');
      expect(read(mod, layers('aaaaaaaa', 'Body.dds')), 'base');
      expect(everything(), [layers('aaaaaaaa', 'Body.dds'), 'Body.dds']);
    });

    test('a source that cannot be deleted takes back the target the move created: one file, not two', () async {
      write(mod, 'Sub/Body.dds', 'top');
      final sub = Directory(path.join(mod.path, 'Sub'));
      chmod('555', sub);
      addTearDown(() => chmod('755', sub));

      expect(await acrossDevices.stash(modFolder: mod, uid: 'bbbbbbbb', relativePath: 'Sub/Body.dds'), isFalse);

      expect(read(mod, 'Sub/Body.dds'), 'top');
      expect(stored(), isEmpty);
    }, skip: Platform.isWindows);

    test('a source that cannot be deleted leaves a target that was there replaced, and the move counts as done', () async {
      write(mod, layers('aaaaaaaa', 'Sub/Body.dds'), 'base');
      write(mod, 'Sub/Body.dds', 'patch');
      final storeSub = Directory(path.join(LayerStore.directoryFor(mod, 'aaaaaaaa').path, 'Sub'));
      chmod('555', storeSub);
      addTearDown(() => chmod('755', storeSub));

      expect(await acrossDevices.raise(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'Sub/Body.dds'), isTrue);

      expect(read(mod, 'Sub/Body.dds'), 'base');
      expect(read(mod, layers('aaaaaaaa', 'Sub/Body.dds')), 'base');
    }, skip: Platform.isWindows);
  });

  group('spelling', () {
    test('a stored copy is found whatever the case the record spells it in', () async {
      write(mod, layers('aaaaaaaa', 'Textures/Body.dds'), 'p1');

      expect(await store.raise(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'textures/body.dds'), isTrue);

      expect(stored(), isEmpty);
      final onDisk = mod.listSync(recursive: true).whereType<File>().map((f) => path.basename(f.path));
      expect(onDisk, contains('body.dds'), reason: 'the move names the file as the plan spelled it');
    });

    test('a copy kept in another spelling replaces the one held rather than adding a second', () async {
      write(mod, layers('aaaaaaaa', 'Textures/Body.dds'), 'old');
      write(mod, 'textures/body.dds', 'new');

      await store.keep(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'textures/body.dds');

      expect(stored(), ['aaaaaaaa/Textures/Body.dds.orig']);
      expect(read(mod, layers('aaaaaaaa', 'Textures/Body.dds')), 'new');
    });
  });

  group('removing', () {
    test('drop deletes one copy and the directories it leaves empty', () async {
      write(mod, layers('aaaaaaaa', 'Deep/Sub/Body.dds'), 'p1');
      write(mod, layers('bbbbbbbb', 'Body.dds'), 'p2');

      expect(await store.drop(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'Deep/Sub/Body.dds'), isTrue);

      expect(stored(), ['bbbbbbbb/Body.dds.orig']);
      expect(LayerStore.directoryFor(mod, 'aaaaaaaa').existsSync(), isFalse);
      expect(LayerStore.rootOf(mod).existsSync(), isTrue);
    });

    test('drop or rename of a copy the store does not hold is no failure', () async {
      expect(await store.drop(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'Body.dds'), isTrue);
      expect(await store.rename(modFolder: mod, uid: 'aaaaaaaa', from: 'Old/Body.dds', to: 'New/Body.dds'), isTrue);
      write(mod, layers('aaaaaaaa', 'Other.dds'), 'p1');
      expect(await store.drop(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'Body.dds'), isTrue);
      expect(stored(), ['aaaaaaaa/Other.dds.orig']);
    });

    test('drop or rename in a store that cannot be read fails', () async {
      write(mod, layers('aaaaaaaa', 'Body.dds'), 'p1');
      final dir = LayerStore.directoryFor(mod, 'aaaaaaaa');
      chmod('000', dir);
      addTearDown(() => chmod('755', dir));

      expect(await store.drop(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'Body.dds'), isFalse);
      expect(await store.rename(modFolder: mod, uid: 'aaaaaaaa', from: 'Body.dds', to: 'New/Body.dds'), isFalse);

      chmod('755', dir);
      expect(stored(), ['aaaaaaaa/Body.dds.orig']);
    }, skip: Platform.isWindows);

    test('rename moves a copy to the path a new layout gives it', () async {
      write(mod, layers('aaaaaaaa', 'Old/Body.dds'), 'p1');

      expect(await store.rename(modFolder: mod, uid: 'aaaaaaaa', from: 'Old/Body.dds', to: 'New/Body.dds'), isTrue);

      expect(stored(), ['aaaaaaaa/New/Body.dds.orig']);
    });

    test('discardLayer removes one layer\'s store, discardAll every store, the development builds\' included', () async {
      write(mod, layers('aaaaaaaa', 'a.dds'), '1');
      write(mod, layers('bbbbbbbb', 'b.dds'), '2');
      write(mod, '.zenith/replaced/605460/c.dds.orig', '3');
      write(mod, '.zenith/metadata.json', '{}');

      await store.discardLayer(mod, 'aaaaaaaa');
      expect(stored(), ['bbbbbbbb/b.dds.orig']);

      await store.discardAll(mod);
      expect(LayerStore.rootOf(mod).existsSync(), isFalse);
      expect(Directory(path.join(mod.path, '.zenith/replaced')).existsSync(), isFalse);
      expect(read(mod, '.zenith/metadata.json'), '{}');
    });
  });

  test('held lists every stored copy by uid and normalised path, and nothing else', () async {
    write(mod, layers('aaaaaaaa', 'Textures/Body.dds'), '1');
    write(mod, layers('bbbbbbbb', 'Ellen.ini'), '2');
    write(mod, '.zenith/layers/aaaaaaaa/stray.txt', 'not ours');
    write(mod, '.zenith/layers/loose.orig', 'no layer');

    expect(await store.held(mod), {('aaaaaaaa', 'textures/body.dds'), ('bbbbbbbb', 'ellen.ini')});
    expect(await store.held(Directory(path.join(root.path, 'none'))), isEmpty);
  });

  test('nothing in a store is named like a file the loader reads', () async {
    write(mod, 'Ellen.ini', '[Constants]');
    await store.keep(modFolder: mod, uid: 'aaaaaaaa', relativePath: 'Ellen.ini');
    expect(stored().where((p) => p.endsWith('.ini')), isEmpty);
  });

  group('matchTo', () {
    late Directory snapshot;

    setUp(() => snapshot = Directory(path.join(root.path, 'snapshot', 'files'))..createSync(recursive: true));

    test('deletes the copies the snapshot lacks, keeps the ones it has, and prunes what that empties', () async {
      write(mod, layers('aaaaaaaa', 'a.dds'), 'kept');
      write(mod, layers('aaaaaaaa', 'Sub/later.dds'), 'after the snapshot');
      write(mod, layers('cccccccc', 'c.dds'), 'a layer the snapshot never had');
      write(snapshot, layers('aaaaaaaa', 'a.dds'), 'kept');

      await store.matchTo(mod, snapshot);

      expect(stored(), ['aaaaaaaa/a.dds.orig']);
      expect(Directory(path.join(LayerStore.directoryFor(mod, 'aaaaaaaa').path, 'Sub')).existsSync(), isFalse);
      expect(LayerStore.directoryFor(mod, 'cccccccc').existsSync(), isFalse);
    });

    test('a snapshot with no stores leaves none, the development builds\' included', () async {
      write(mod, layers('aaaaaaaa', 'a.dds'), '1');
      write(mod, '.zenith/replaced/605460/a.dds.orig', '2');

      await store.matchTo(mod, snapshot);

      expect(LayerStore.rootOf(mod).existsSync(), isFalse);
      expect(Directory(path.join(mod.path, '.zenith/replaced')).existsSync(), isFalse);
    });

    test('a development build\'s store the snapshot holds stays', () async {
      write(mod, '.zenith/replaced/605460/a.dds.orig', '1');
      write(snapshot, '.zenith/replaced/605460/a.dds.orig', '1');

      await store.matchTo(mod, snapshot);

      expect(read(mod, '.zenith/replaced/605460/a.dds.orig'), '1');
    });
  });

  group('convertLegacyStores', () {
    ModOrigin origin(List<ModDownload> patches, {String? baseUid = 'aaaaaaaa'}) => ModOrigin(
          provenance: OriginProvenance.downloaded,
          downloads: [ModDownload(uid: baseUid, modId: 1), ...patches],
        );

    ModDownload patch(String uid, int? page, Map<String, InstalledFileRole> files) => ModDownload(
          role: DownloadRole.patch,
          uid: uid,
          modId: page,
          files: [for (final e in files.entries) InstalledFile(path: e.key, role: e.value)],
        );

    test('one patch recording the path, with the one entry under its page: the base\'s version, to the base', () {
      final conversion = convertLegacyStores(
        origin([patch('bbbbbbbb', 605460, {'Body.dds': InstalledFileRole.replaced})]),
        const [LegacyEntry(pageId: 605460, path: 'body.dds')],
      );
      expect(conversion.moves.single.entry, const LegacyEntry(pageId: 605460, path: 'body.dds'));
      expect(conversion.moves.single.uid, 'aaaaaaaa');
      expect(conversion.dropped, isEmpty);
    });

    test('the same where the patch says added is dropped: the base has no version to keep', () {
      final conversion = convertLegacyStores(
        origin([patch('bbbbbbbb', 605460, {'Body.dds': InstalledFileRole.added})]),
        const [LegacyEntry(pageId: 605460, path: 'Body.dds')],
      );
      expect(conversion.moves, isEmpty);
      expect(conversion.dropped.single.reason, LegacyDropReason.notReplaced);
    });

    test('an entry for a path no patch records is dropped', () {
      final conversion = convertLegacyStores(origin(const []), const [LegacyEntry(pageId: 605460, path: 'Body.dds')]);
      expect(conversion.dropped.single.reason, LegacyDropReason.uncovered);
    });

    test('two patches at a path, or an entry under a page the recording patch does not have, cannot be told', () {
      final twoPatches = convertLegacyStores(
        origin([
          patch('bbbbbbbb', 605460, {'Body.dds': InstalledFileRole.replaced}),
          patch('cccccccc', 700000, {'Body.dds': InstalledFileRole.replaced}),
        ]),
        const [LegacyEntry(pageId: 605460, path: 'Body.dds'), LegacyEntry(pageId: 700000, path: 'Body.dds')],
      );
      expect(twoPatches.moves, isEmpty);
      expect(twoPatches.dropped.map((d) => d.reason), everyElement(LegacyDropReason.cantTell));
      expect(twoPatches.dropped, hasLength(2));

      final otherPage = convertLegacyStores(
        origin([patch('bbbbbbbb', null, {'Body.dds': InstalledFileRole.replaced})]),
        const [LegacyEntry(pageId: 605460, path: 'Body.dds')],
      );
      expect(otherPage.dropped.single.reason, LegacyDropReason.cantTell);
    });

    test('nothing is decided while the base has no uid', () {
      final conversion = convertLegacyStores(
        origin([patch('bbbbbbbb', 605460, {'Body.dds': InstalledFileRole.replaced})], baseUid: null),
        const [LegacyEntry(pageId: 605460, path: 'Body.dds')],
      );
      expect(conversion.moves, isEmpty);
      expect(conversion.dropped, isEmpty);
    });
  });
}
