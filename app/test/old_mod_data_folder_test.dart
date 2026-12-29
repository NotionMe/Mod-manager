import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/core/constants.dart';
import 'package:zenith/models/mod_metadata.dart';
import 'package:zenith/services/backup/snapshot_service.dart';
import 'package:zenith/services/cover_thumbnail.dart';
import 'package:zenith/services/folder_contents.dart';
import 'package:zenith/services/library_folder.dart';
import 'package:zenith/services/mod_metadata_service.dart';
import 'package:path/path.dart' as p;

import 'support/temp_library.dart';

/// `<mod>/.zzz-mod-manager/`, what 2.x called the folder with a mod's data, becomes `<mod>/.zenith/`.
void main() {
  const old = '.zzz-mod-manager';
  const now = '.zenith';
  final service = ModMetadataService();
  final cannotLock = Platform.isWindows || Process.runSync('id', ['-u']).stdout.toString().trim() == '0'
      ? 'needs a folder this user can\'t open'
      : false;

  /// A sidecar as 2.2.2 wrote it, with an imported cover and the mod's own preview.
  String sidecar({String description = 'A winter coat', String? uid}) => jsonEncode({
        'schema_version': 1,
        'uid': ?uid,
        'description': description,
        'character_id': 'ellen',
        'images': ['$old/images/01.png', 'Preview.png'],
      });

  late TempLibrary temp;
  setUp(() async => temp = await TempLibrary.create());

  void oldMod(String name, {String? uid}) {
    temp.write(name, 'mod.ini', '[Constants]');
    temp.write(name, 'Preview.png', 'preview');
    temp.write(name, '$old/metadata.json', sidecar(uid: uid));
    temp.write(name, '$old/images/01.png', 'cover');
    temp.write(name, '$old/thumbnails/01.png', 'small');
  }

  /// Makes [folder] refuse a rename inside it until the test ends.
  void lock(Directory folder) {
    Process.runSync('chmod', ['555', folder.path]);
    addTearDown(() => Process.runSync('chmod', ['755', folder.path]));
  }

  test('both names are the app\'s own folder, in any letter case', () {
    expect(AppConstants.modMetadataDirName, now);
    for (final name in [now, old, '.ZENITH', '.ZZZ-Mod-Manager']) {
      expect(AppConstants.isModMetadataDir(name), isTrue, reason: name);
    }
    expect(AppConstants.isModMetadataDir('.zenith2'), isFalse);
  });

  group('a library scan', () {
    test('renames the folder and keeps everything in it', () async {
      oldMod('Winter Maid', uid: 'abc');
      final mod = (await temp.service.getModsInfo()).single;

      expect(temp.has('Winter Maid', old), isFalse);
      expect(Directory(p.join(temp.modFolder('Winter Maid').path, old)).existsSync(), isFalse);
      expect(mod.description, 'A winter coat');
      expect(mod.characterId, 'ellen');
      expect(mod.uid, 'abc');
      expect(mod.images.map((i) => p.relative(i, from: temp.modFolder('Winter Maid').path)),
          ['$now/images/01.png', 'Preview.png']);
      expect(coverFileFor(mod.images.first)?.path, endsWith('$now/thumbnails/01.png'));
    });

    test('runs again without changing anything', () async {
      oldMod('Winter Maid', uid: 'abc');
      await temp.service.getModsInfo();
      final again = (await temp.service.getModsInfo()).single;
      expect(again.images, hasLength(2));
      expect(again.uid, 'abc');
    });

    test('of a folder that can\'t be written reads the old one, pictures included', () async {
      oldMod('Winter Maid', uid: 'abc');
      lock(temp.modFolder('Winter Maid'));
      final mod = (await temp.service.getModsInfo()).single;

      expect(mod.description, 'A winter coat');
      expect(mod.characterId, 'ellen');
      expect(mod.images.first, endsWith('$old/images/01.png'));
      expect(coverFileFor(mod.images.first)?.path, endsWith('$old/thumbnails/01.png'));
    }, skip: Platform.isWindows ? 'chmod' : false);

    test('of a library with a folder that can\'t be opened still lists every mod', () async {
      for (final name in ['Ellen', 'Locked', 'Miyabi']) {
        oldMod(name);
      }
      final locked = temp.modFolder('Locked');
      Process.runSync('chmod', ['000', locked.path]);
      addTearDown(() => Process.runSync('chmod', ['755', locked.path]));

      final mods = await temp.service.getModsInfo();

      expect(mods.map((mod) => mod.id), unorderedEquals(['Ellen', 'Locked', 'Miyabi']));
      expect(mods.firstWhere((mod) => mod.id == 'Ellen').description, 'A winter coat');
    }, skip: cannotLock);

    test('leaves the old folder alone where a new one already has the data', () async {
      oldMod('Winter Maid', uid: 'abc');
      temp.write('Winter Maid', '$now/metadata.json', jsonEncode({'uid': 'new', 'description': 'Newer'}));
      final mod = (await temp.service.getModsInfo()).single;
      expect(mod.description, 'Newer');
      expect(temp.has('Winter Maid', '$old/metadata.json'), isTrue);
    });
  });

  group('a write', () {
    test('renames the folder first, so there is never a second one', () async {
      oldMod('Winter Maid', uid: 'abc');
      final folder = temp.modFolder('Winter Maid').path;
      final read = await service.read(folder);
      expect(await service.write(folder, read!.copyWith(uid: 'def')), isTrue);
      expect(Directory(p.join(folder, old)).existsSync(), isFalse);
      expect(File(p.join(folder, now, 'images', '01.png')).existsSync(), isTrue);
      final json = jsonDecode(temp.read('Winter Maid', '$now/metadata.json')!) as Map<String, dynamic>;
      expect(json['images'], ['$now/images/01.png', 'Preview.png']);
    });

    test('fails when the folder can\'t be renamed', () async {
      oldMod('Winter Maid', uid: 'abc');
      final folder = temp.modFolder('Winter Maid');
      lock(folder);
      expect(await service.write(folder.path, const ModMetadata(description: 'x')), isFalse);
      expect(await service.checkWritable(folder.path), isNotNull);
      expect(await service.addImageBytes(folder.path, [1, 2, 3], extension: 'gif'), isNull);
      expect(Directory(p.join(folder.path, now)).existsSync(), isFalse);
      expect((await service.read(folder.path))?.description, 'A winter coat');
    }, skip: Platform.isWindows ? 'chmod' : false);

    test('a new picture goes beside the old ones, under the next number', () async {
      oldMod('Winter Maid', uid: 'abc');
      expect(await service.addImageBytes(temp.modFolder('Winter Maid').path, [1, 2, 3], extension: 'gif'),
          p.join(now, 'images', '02.gif'));
    });
  });

  test('an earlier library is recognised before anything is renamed', () async {
    oldMod('Winter Maid', uid: 'abc');
    final contents = await readLibraryFolder(temp.mods.path);
    expect(contents!.recordedMods, 1);
    expect(contents.characterIds, ['ellen']);
    expect(temp.has('Winter Maid', '$old/metadata.json'), isTrue, reason: 'it only reads');
  });

  test('a shared folder with the old name inside is imported with its description and without its layers', () async {
    final shared = Directory(p.join(temp.root.path, 'shared', 'Winter Maid'))..createSync(recursive: true);
    void put(String relative, String text) =>
        File(p.join(shared.path, relative))..createSync(recursive: true)..writeAsStringSync(text);
    put('mod.ini', '[Constants]');
    put('$old/metadata.json', sidecar(uid: 'theirs'));
    put('$old/images/01.png', 'cover');
    put('$old/layers/aaaaaaaa/mod.ini.orig', 'kept');

    await temp.service.importMods([shared.path]);

    final folder = temp.modFolder('Winter Maid').path;
    final read = await service.read(folder);
    expect(read!.description, 'A winter coat');
    expect(read.uid, isNot('theirs'));
    expect(read.images.first, '$now/images/01.png');
    expect(Directory(p.join(folder, old)).existsSync(), isFalse);
    expect(Directory(p.join(folder, now, 'layers')).existsSync(), isFalse);
  });

  test('an import copies under the mod\'s lock, so a scan can\'t rename a half-copied folder', () async {
    final source = Directory(p.join(temp.root.path, 'shared', 'Winter Maid'));
    File(p.join(source.path, 'mod.ini'))
      ..createSync(recursive: true)
      ..writeAsStringSync('[Constants]');
    File(p.join(source.path, old, 'metadata.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync(sidecar());
    final target = temp.modFolder('Winter Maid');

    final held = Completer<void>();
    final holding = lockSidecar(target.path, () => held.future);
    final importing = temp.service.importMods([source.path]);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(target.existsSync(), isFalse);

    held.complete();
    await holding;
    expect((await importing).failure, isNull);
    expect(File(p.join(target.path, now, 'metadata.json')).existsSync(), isTrue);
    expect(Directory(p.join(target.path, old)).existsSync(), isFalse);
  });

  test('neither name counts as the mod\'s own files, so an update never takes one from an archive', () async {
    for (final dir in [old, now]) {
      temp.write('Archive', '$dir/metadata.json', '{}');
    }
    temp.write('Archive', 'mod.ini', '[Constants]');
    final contents = await readFolderContents(temp.modFolder('Archive'));
    expect(contents.files, {'mod.ini'});
  });

  test('a saved version from before the rename restores into the renamed folder', () async {
    oldMod('Winter Maid', uid: 'abc');
    temp.write('Winter Maid', '$old/layers/aaaaaaaa/mod.ini.orig', 'base');
    final folder = temp.modFolder('Winter Maid');
    // Copied as 2.x's folder stood, so the saved version has the old name inside.
    await temp.snapshots.take(modName: 'Winter Maid', modUid: 'abc', modFolder: folder, reason: SnapshotReason.beforeUpdate);
    await temp.service.getModsInfo();
    temp.write('Winter Maid', '$now/metadata.json', jsonEncode({'uid': 'abc', 'description': 'After the update'}));

    final snapshot = (await temp.snapshots.list('abc')).single;
    expect((await service.read(p.join(snapshot.directory.path, 'files')))?.description, 'A winter coat');
    expect(await temp.snapshots.restoreInto(snapshot, folder), isNull);

    expect(Directory(p.join(folder.path, old)).existsSync(), isFalse);
    expect((await service.read(folder.path))?.description, 'A winter coat');
    expect(temp.read('Winter Maid', '$now/layers/aaaaaaaa/mod.ini.orig'), 'base');
  });
}
