@TestOn('linux')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/services/bring_in.dart';
import 'package:mod_manager_flutter/services/import_review.dart' show isInvalidModName;
import 'package:mod_manager_flutter/services/platform_service.dart' show temporaryLinkPrefix;
import 'package:mod_manager_flutter/services/shader_fixes/shader_fixes_service.dart';
import 'package:mod_manager_flutter/services/shader_fixes/zzmi_layout.dart' show isSkippedByZzmi;
import 'package:mod_manager_flutter/services/writes_in_flight.dart';
import 'package:mod_manager_flutter/utils/numbered_name.dart';
import 'package:path/path.dart' as p;

import 'support/temp_library.dart';

/// First run's Bring in mods you already have (`docs/first-run.md` §6): the real folders in ZZMI's Mods folder move
/// into the library and keep loading as before.
void main() {
  group('names', () {
    test('every leading DISABLED goes, with the separators after it, in any case', () {
      expect(libraryNameFor('DISABLED_Ellen Maid'), 'Ellen Maid');
      expect(libraryNameFor('disabled Ellen Maid'), 'Ellen Maid');
      expect(libraryNameFor('Disabled-Ellen Maid'), 'Ellen Maid');
      expect(libraryNameFor('DISABLED - Ellen'), 'Ellen');
      expect(libraryNameFor('DISABLED_DISABLED_x'), 'x');
      expect(libraryNameFor('disabled_Disabled Ellen'), 'Ellen');
      expect(libraryNameFor('Ellen Maid'), 'Ellen Maid');
      expect(libraryNameFor('_Ellen'), '_Ellen', reason: 'one underscore hides nothing');
    });

    test('a name the library would hide or refuse is cleaned, and an empty one is Mod', () {
      expect(libraryNameFor('__Ellen'), 'Ellen');
      expect(libraryNameFor('DISABLED.Ellen'), 'Ellen');
      expect(libraryNameFor('DISABLED___x'), 'x');
      expect(libraryNameFor('DISABLED__Ellen'), 'Ellen');
      expect(libraryNameFor('Ellen: Maid?'), 'Ellen Maid');
      expect(libraryNameFor('DISABLED'), 'Mod');
      expect(libraryNameFor('DISABLED_'), 'Mod');
      expect(libraryNameFor('__'), 'Mod');
      expect(libraryNameFor('Ellen. .'), 'Ellen');
      expect(libraryNameFor('...'), 'Mod');
      expect(libraryNameFor('CON'), '_CON');
      expect(libraryNameFor('DISABLED_nul.old.'), '_nul.old');
      for (final name in ['__Ellen', 'DISABLED.Ellen', 'DISABLED___x', 'DISABLED', 'a<b>c', '.x', 'x.', 'CON', '__CON.', 'DISABLED aux', 'com1:']) {
        expect(isInvalidModName(libraryNameFor(name)), isFalse, reason: name);
        expect(isSkippedByZzmi(libraryNameFor(name)), isFalse, reason: name);
      }
    });

    test('off is a name starting with DISABLED in any case', () {
      expect(isSkippedByZzmi('DISABLED_x'), isTrue);
      expect(isSkippedByZzmi('disabledx'), isTrue);
      expect(isSkippedByZzmi('x DISABLED'), isFalse);
    });

    test('a taken name gets (2), (3) and on, within a limit', () async {
      final taken = {'Ellen', 'Ellen (2)'};
      expect(await firstFreeName('Ellen', (n) async => taken.contains(n)), 'Ellen (3)');
      expect(await firstFreeName('Lycaon', (n) async => taken.contains(n)), 'Lycaon');
      expect(await firstFreeName('Ellen', (n) async => true, limit: 5), isNull);
    });
  });

  group('with a library', () {
    late TempLibrary temp;

    Future<void> setUpLibrary({
      Future<void> Function(String from, String to)? renameFolder,
      Future<int?> Function(String path)? freeSpace,
      ShaderFixesService? shaderFixes,
    }) async {
      temp = await TempLibrary.create(
        prefix: 'zzz_bring_in_',
        renameFolder: renameFolder,
        freeSpace: freeSpace,
        shaderFixes: shaderFixes,
      );
    }

    List<String> namesIn(Directory folder) => [for (final e in folder.listSync()) p.basename(e.path)]..sort();

    String inMods(String name) => p.join(temp.saveMods.path, name);

    /// A mod put into ZZMI's Mods folder by hand.
    void handPlaced(String name, {Map<String, String> files = const {}}) {
      final folder = Directory(inMods(name))..createSync(recursive: true);
      File(p.join(folder.path, 'mod.ini')).writeAsStringSync('[TextureOverrideBody]\n');
      for (final MapEntry(:key, :value) in files.entries) {
        File(p.join(folder.path, key))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(value);
      }
    }

    bool linkedTo(String linkName, String modName) =>
        FileSystemEntity.isLinkSync(inMods(linkName)) &&
        Link(inMods(linkName)).targetSync() == temp.modFolder(modName).path;

    /// A rename that fails as a move to another drive does whenever the folder changes parent folder.
    Future<void> acrossDrives(String from, String to) async {
      if (p.dirname(from) != p.dirname(to)) {
        throw FileSystemException('Rename failed', from, const OSError('Invalid cross-device link', 18));
      }
      await Directory(from).rename(to);
    }

    test('lists real folders only, each with whether it is off and its character', () async {
      await setUpLibrary();
      handPlaced('Ellen Maid');
      handPlaced('DISABLED_Lycaon Suit');
      handPlaced('.hidden');
      handPlaced('DISABLED.zenith.relink.Old');
      File(inMods('readme.txt')).writeAsStringSync('loose');
      temp.createMod('Linked');
      Link(inMods('Linked')).createSync(temp.modFolder('Linked').path);

      final listed = await temp.service.listBringInCandidates();
      expect([for (final c in listed) (c.name, c.isOff, c.libraryName, c.character?.characterId)], [
        ('DISABLED_Lycaon Suit', true, 'Lycaon Suit', 'lycaon'),
        ('Ellen Maid', false, 'Ellen Maid', 'ellen'),
      ]);
    });

    test('a folder that was on moves, is linked under its library name and gets the record an import writes', () async {
      await setUpLibrary();
      handPlaced('Ellen Maid');
      final candidates = await temp.service.listBringInCandidates();

      final outcomes = await temp.service.bringInMods(candidates);

      expect(outcomes.single.status, BringInStatus.movedOn);
      expect(outcomes.single.libraryName, 'Ellen Maid');
      expect(temp.has('Ellen Maid', 'mod.ini'), isTrue);
      expect(linkedTo('Ellen Maid', 'Ellen Maid'), isTrue);
      expect(temp.config.activeMods, ['Ellen Maid']);
      expect(temp.uidOf('Ellen Maid'), isNotNull);
      expect(temp.config.modCharacterTags['Ellen Maid'], 'ellen');
    });

    test('a folder that was off moves under its name without DISABLED and stays off', () async {
      await setUpLibrary();
      handPlaced('DISABLED_Ellen Maid');

      final outcomes = await temp.service.bringInMods(await temp.service.listBringInCandidates());

      expect(outcomes.single.status, BringInStatus.movedOff);
      expect(outcomes.single.libraryName, 'Ellen Maid');
      expect(temp.has('Ellen Maid', 'mod.ini'), isTrue);
      expect(Directory(inMods('DISABLED_Ellen Maid')).existsSync(), isFalse);
      expect(FileSystemEntity.typeSync(inMods('Ellen Maid'), followLinks: false), FileSystemEntityType.notFound);
      expect(temp.config.activeMods, isEmpty);
      expect(temp.uidOf('Ellen Maid'), isNotNull);
    });

    test('names the library or the Mods folder already has get a number', () async {
      await setUpLibrary();
      temp.createMod('Ellen Maid');
      handPlaced('DISABLED_Ellen Maid');
      handPlaced('Ellen Maid (2)');
      handPlaced('Ellen Maid');

      final outcomes = await temp.service.bringInMods(await temp.service.listBringInCandidates());

      expect([for (final o in outcomes) (o.candidate.name, o.libraryName, o.status)], [
        ('DISABLED_Ellen Maid', 'Ellen Maid (3)', BringInStatus.movedOff),
        ('Ellen Maid', 'Ellen Maid (4)', BringInStatus.movedOn),
        ('Ellen Maid (2)', 'Ellen Maid (2)', BringInStatus.movedOn),
      ]);
      expect(linkedTo('Ellen Maid (4)', 'Ellen Maid (4)'), isTrue);
      expect(linkedTo('Ellen Maid (2)', 'Ellen Maid (2)'), isTrue);
    });

    test('a refused enable leaves the mod in the library, off, with the reason', () async {
      await setUpLibrary();
      // Shader files, and no d3dx.ini beside the Mods folder to say where they would go.
      handPlaced('Jiggle', files: {'ShaderFixes/abc123-ps_replace.txt': 'shader'});

      final outcome = (await temp.service.bringInMods(await temp.service.listBringInCandidates())).single;

      expect(outcome.status, BringInStatus.enableRefused);
      expect(outcome.enableRefusal, BringInEnableRefusal.shaderFiles);
      expect(outcome.error, isA<ShaderPlacementRefused>());
      expect(temp.has('Jiggle', 'mod.ini'), isTrue);
      expect(FileSystemEntity.typeSync(inMods('Jiggle'), followLinks: false), FileSystemEntityType.notFound);
    });

    test('across drives the folder is copied, then the original deleted', () async {
      await setUpLibrary(renameFolder: acrossDrives);
      handPlaced('Ellen Maid', files: {'Textures/body.dds': 'pixels'});
      final progress = <(int, int, int)>[];

      final outcomes = await temp.service.bringInMods(
        await temp.service.listBringInCandidates(),
        onProgress: (done, total, _) => progress.add((done, total, WritesInFlight.shared.count)),
      );

      expect(outcomes.single.status, BringInStatus.movedOn);
      expect(temp.read('Ellen Maid', 'Textures/body.dds'), 'pixels');
      expect(linkedTo('Ellen Maid', 'Ellen Maid'), isTrue);
      expect(temp.saveMods.listSync().map((e) => p.basename(e.path)), ['Ellen Maid'], reason: 'no original left aside');
      expect(temp.mods.listSync().map((e) => p.basename(e.path)), ['Ellen Maid'], reason: 'no copy left under its hidden name');
      expect(progress, [(1, 1, 1)], reason: 'counted as a write in flight while it runs');
    });

    test('a copy that fails is removed and the original stays where it was', () async {
      await setUpLibrary(renameFolder: acrossDrives);
      handPlaced('Ellen Maid', files: {'locked.dds': 'pixels'});
      final locked = p.join(inMods('Ellen Maid'), 'locked.dds');
      Process.runSync('chmod', ['000', locked]);
      addTearDown(() => Process.runSync('chmod', ['644', locked]));

      final outcome = (await temp.service.bringInMods(await temp.service.listBringInCandidates())).single;

      expect(outcome.status, BringInStatus.notMoved);
      expect(outcome.failure, BringInFailure.copyFailed);
      expect(File(p.join(inMods('Ellen Maid'), 'mod.ini')).existsSync(), isTrue);
      expect(temp.mods.listSync(), isEmpty);
    });

    test('a copy the library has no room for is not started', () async {
      await setUpLibrary(renameFolder: acrossDrives, freeSpace: (_) async => 1);
      handPlaced('Ellen Maid');

      final outcome = (await temp.service.bringInMods(await temp.service.listBringInCandidates())).single;

      expect(outcome.failure, BringInFailure.noSpace);
      expect(Directory(inMods('Ellen Maid')).existsSync(), isTrue);
      expect(temp.mods.listSync(), isEmpty);
    });

    test('a folder in use stays, and the others still move', () async {
      await setUpLibrary(renameFolder: (from, to) async {
        if (p.basename(from) == 'Ellen Maid') {
          throw FileSystemException('Rename failed', from, const OSError('Device or resource busy', 16));
        }
        await Directory(from).rename(to);
      });
      handPlaced('Ellen Maid');
      handPlaced('Lycaon Suit');

      final outcomes = await temp.service.bringInMods(await temp.service.listBringInCandidates());

      expect([for (final o in outcomes) (o.status, o.failure)], [
        (BringInStatus.notMoved, BringInFailure.inUse),
        (BringInStatus.movedOn, null),
      ]);
      expect(Directory(inMods('Ellen Maid')).existsSync(), isTrue);
      expect(FileSystemEntity.isLinkSync(inMods('Ellen Maid')), isFalse);
    });

    test('a folder whose name the library would hide comes in under a name it shows', () async {
      await setUpLibrary();
      handPlaced('__Ellen');
      handPlaced('DISABLED.Lycaon');
      handPlaced('DISABLED___Jane');

      final outcomes = await temp.service.bringInMods(await temp.service.listBringInCandidates());

      expect({for (final o in outcomes) o.candidate.name: (o.libraryName, o.status)}, {
        '__Ellen': ('Ellen', BringInStatus.movedOn),
        'DISABLED.Lycaon': ('Lycaon', BringInStatus.movedOff),
        'DISABLED___Jane': ('Jane', BringInStatus.movedOff),
      });
      expect((await temp.service.scanMods())..sort(), ['Ellen', 'Jane', 'Lycaon']);
      expect(linkedTo('Ellen', 'Ellen'), isTrue);
    });

    test('a name taken in another letter case gets a number, as an import reads names', () async {
      await setUpLibrary();
      temp.createMod('ellen maid');
      handPlaced('Ellen Maid');

      final outcome = (await temp.service.bringInMods(await temp.service.listBringInCandidates())).single;

      expect(outcome.libraryName, 'Ellen Maid (2)');
      expect(linkedTo('Ellen Maid (2)', 'Ellen Maid (2)'), isTrue);
    });

    test('a folder gone before its rename is reported gone', () async {
      await setUpLibrary(renameFolder: (from, to) async {
        throw FileSystemException('Rename failed', from, const OSError('No such file or directory', 2));
      });
      handPlaced('Ellen Maid');

      final outcome = (await temp.service.bringInMods(await temp.service.listBringInCandidates())).single;

      expect((outcome.status, outcome.failure), (BringInStatus.notMoved, BringInFailure.gone));
    });

    test('a folder holding a link is not copied to another drive, and stays as it was', () async {
      await setUpLibrary(renameFolder: acrossDrives);
      handPlaced('Ellen Maid', files: {'Textures/body.dds': 'pixels'});
      Link(p.join(inMods('Ellen Maid'), 'Textures', 'shared')).createSync(temp.root.path);

      final outcome = (await temp.service.bringInMods(await temp.service.listBringInCandidates())).single;

      expect((outcome.status, outcome.failure), (BringInStatus.notMoved, BringInFailure.holdsLinks));
      expect(FileSystemEntity.isLinkSync(p.join(inMods('Ellen Maid'), 'Textures', 'shared')), isTrue);
      expect(temp.mods.listSync(), isEmpty);
    });

    test('a folder holding a link still moves within one drive, link and all', () async {
      await setUpLibrary();
      handPlaced('Ellen Maid');
      Link(p.join(inMods('Ellen Maid'), 'shared')).createSync(temp.root.path);

      final outcome = (await temp.service.bringInMods(await temp.service.listBringInCandidates())).single;

      expect(outcome.status, BringInStatus.movedOn);
      expect(FileSystemEntity.isLinkSync(p.join(temp.modFolder('Ellen Maid').path, 'shared')), isTrue);
    });

    test('a copy that cannot be renamed into place is removed and the original stays', () async {
      await setUpLibrary(renameFolder: (from, to) async {
        if (p.basename(from).startsWith('.zenith-bringing-in.')) {
          throw FileSystemException('Rename failed', from, const OSError('Permission denied', 13));
        }
        await acrossDrives(from, to);
      });
      handPlaced('Ellen Maid');

      final outcome = (await temp.service.bringInMods(await temp.service.listBringInCandidates())).single;

      expect((outcome.status, outcome.failure), (BringInStatus.notMoved, BringInFailure.failed));
      expect(namesIn(temp.saveMods), ['Ellen Maid']);
      expect(File(p.join(inMods('Ellen Maid'), 'mod.ini')).existsSync(), isTrue);
      expect(temp.mods.listSync(), isEmpty);
    });

    test('an original that cannot be set aside stays as it was, and the copy is removed from the library', () async {
      await setUpLibrary(renameFolder: (from, to) async {
        if (p.basename(to).startsWith(temporaryLinkPrefix)) {
          throw FileSystemException('Rename failed', from, const OSError('Device or resource busy', 16));
        }
        await acrossDrives(from, to);
      });
      handPlaced('Ellen Maid');

      final outcome = (await temp.service.bringInMods(await temp.service.listBringInCandidates())).single;

      expect((outcome.status, outcome.failure), (BringInStatus.notMoved, BringInFailure.inUse));
      expect(namesIn(temp.saveMods), ['Ellen Maid']);
      expect(FileSystemEntity.isLinkSync(inMods('Ellen Maid')), isFalse);
      expect(temp.mods.listSync(), isEmpty);
    });

    test('an original gone before it is set aside leaves the copy as the mod, moved', () async {
      await setUpLibrary(renameFolder: (from, to) async {
        if (p.basename(to).startsWith(temporaryLinkPrefix)) {
          Directory(from).deleteSync(recursive: true);
          throw FileSystemException('Rename failed', from, const OSError('No such file or directory', 2));
        }
        await acrossDrives(from, to);
      });
      handPlaced('Ellen Maid');

      final outcome = (await temp.service.bringInMods(await temp.service.listBringInCandidates())).single;

      expect(outcome.status, BringInStatus.movedOn);
      expect(temp.has('Ellen Maid', 'mod.ini'), isTrue);
      expect(linkedTo('Ellen Maid', 'Ellen Maid'), isTrue);
    });

    test('a copy that cannot be removed after the original stayed is reported as in both places', () async {
      await setUpLibrary(renameFolder: (from, to) async {
        if (p.basename(to).startsWith(temporaryLinkPrefix)) {
          // The copy can't be removed either: its folder refuses writes.
          Process.runSync('chmod', ['a-w', temp.modFolder('Ellen Maid').path]);
          throw FileSystemException('Rename failed', from, const OSError('Device or resource busy', 16));
        }
        await acrossDrives(from, to);
      });
      addTearDown(() => Process.runSync('chmod', ['-R', 'u+w', temp.mods.path]));
      handPlaced('Ellen Maid', files: {'Textures/body.dds': 'pixels'});

      final outcome = (await temp.service.bringInMods(await temp.service.listBringInCandidates())).single;

      expect((outcome.status, outcome.failure), (BringInStatus.notMoved, BringInFailure.copyLeft));
      expect(outcome.libraryName, 'Ellen Maid');
      expect(Directory(inMods('Ellen Maid')).existsSync(), isTrue);
      expect(FileSystemEntity.isLinkSync(inMods('Ellen Maid')), isFalse);
      expect(temp.has('Ellen Maid', 'mod.ini'), isTrue);
    });

    test('a copy a closed run left hidden in the library is removed when the list is read', () async {
      await setUpLibrary();
      handPlaced('Ellen Maid');
      Directory(p.join(temp.mods.path, '${bringInCopyPrefix}Ellen Maid', 'half')).createSync(recursive: true);

      await temp.service.listBringInCandidates();

      expect(namesIn(temp.mods), isEmpty);
      expect(Directory(inMods('Ellen Maid')).existsSync(), isTrue);
    });

    test("such a copy is removed on the library's first read too, and nothing else is", () async {
      await setUpLibrary();
      temp.createMod('Jane Office');
      Directory(p.join(temp.mods.path, '${bringInCopyPrefix}Ellen Maid', 'half')).createSync(recursive: true);
      File(p.join(temp.mods.path, '${bringInCopyPrefix}note')).writeAsStringSync('a file, not a copy');
      Directory(p.join(temp.mods.path, '.zenith-other')).createSync();

      final mods = await temp.service.getModsInfo();

      expect([for (final mod in mods) mod.name], ['Jane Office']);
      expect(namesIn(temp.mods), ['${bringInCopyPrefix}note', '.zenith-other', 'Jane Office']);
    });

    test("a Mods folder that can't be read throws, and a missing one lists nothing", () async {
      await setUpLibrary();
      handPlaced('Ellen Maid');
      Process.runSync('chmod', ['a-r', temp.saveMods.path]);
      addTearDown(() => Process.runSync('chmod', ['u+r', temp.saveMods.path]));
      await expectLater(temp.service.listBringInCandidates(), throwsA(isA<FileSystemException>()));

      Process.runSync('chmod', ['u+r', temp.saveMods.path]);
      temp.saveMods.deleteSync(recursive: true);
      expect(await temp.service.listBringInCandidates(), isEmpty);
    });

    test("an original set aside by an earlier run doesn't stop the next one", () async {
      await setUpLibrary(renameFolder: acrossDrives);
      handPlaced('Ellen Maid');
      handPlaced('${temporaryLinkPrefix}bring-in.Ellen Maid');

      final outcome = (await temp.service.bringInMods(await temp.service.listBringInCandidates())).single;

      expect(outcome.status, BringInStatus.movedOn);
      expect(namesIn(temp.saveMods), ['${temporaryLinkPrefix}bring-in.Ellen Maid', 'Ellen Maid']);
      expect(linkedTo('Ellen Maid', 'Ellen Maid'), isTrue);
    });

    test('turning on that throws leaves the mod in the library, off, under its name', () async {
      await setUpLibrary(shaderFixes: _ThrowingShaderFixes(p.join(Directory.systemTemp.path, 'unused.json')));
      handPlaced('Jiggle', files: {'ShaderFixes/abc123-ps_replace.txt': 'shader'});

      final outcome = (await temp.service.bringInMods(await temp.service.listBringInCandidates())).single;

      expect(outcome.status, BringInStatus.enableRefused);
      expect(outcome.enableRefusal, BringInEnableRefusal.failed);
      expect(outcome.libraryName, 'Jiggle');
      expect(outcome.moved, isTrue);
      expect(temp.has('Jiggle', 'mod.ini'), isTrue);
    });

    test('each mod is announced before it moves, and reported after', () async {
      await setUpLibrary();
      handPlaced('Ellen Maid');
      handPlaced('Lycaon Suit');
      final events = <String>[];

      await temp.service.bringInMods(
        await temp.service.listBringInCandidates(),
        onStart: (done, total, candidate) => events.add('start $done/$total ${candidate.name}'),
        onProgress: (done, total, outcome) => events.add('done $done/$total ${outcome.candidate.name}'),
      );

      expect(events, [
        'start 0/2 Ellen Maid',
        'done 1/2 Ellen Maid',
        'start 1/2 Lycaon Suit',
        'done 2/2 Lycaon Suit',
      ]);
    });

    test('Stop finishes the mod being moved and leaves the rest where they are', () async {
      await setUpLibrary();
      handPlaced('Ellen Maid');
      handPlaced('Lycaon Suit');
      handPlaced('Miyabi Kimono');
      var stop = false;

      final outcomes = await temp.service.bringInMods(
        await temp.service.listBringInCandidates(),
        onProgress: (done, _, _) => stop = true,
        shouldStop: () => stop,
      );

      expect([for (final o in outcomes) (o.candidate.name, o.status)], [
        ('Ellen Maid', BringInStatus.movedOn),
        ('Lycaon Suit', BringInStatus.notStarted),
        ('Miyabi Kimono', BringInStatus.notStarted),
      ]);
      expect(outcomes.where((o) => o.moved), hasLength(1));
      expect(Directory(inMods('Lycaon Suit')).existsSync(), isTrue);
      expect(FileSystemEntity.isLinkSync(inMods('Lycaon Suit')), isFalse);
    });

    test('closing the app moves no more mods', () async {
      await setUpLibrary();
      addTearDown(WritesInFlight.shared.reopenForTests);
      handPlaced('Ellen Maid');
      handPlaced('Lycaon Suit');

      final outcomes = await temp.service.bringInMods(
        await temp.service.listBringInCandidates(),
        onProgress: (_, _, _) => WritesInFlight.shared.close(),
      );

      expect([for (final o in outcomes) o.status], [BringInStatus.movedOn, BringInStatus.notStarted]);
      expect(Directory(inMods('Lycaon Suit')).existsSync(), isTrue);
    });

    test('sizes come one folder at a time', () async {
      await setUpLibrary();
      handPlaced('Ellen Maid', files: {'Textures/body.dds': 'pixels'});
      handPlaced('Lycaon Suit');
      final candidates = await temp.service.listBringInCandidates();

      final sizes = await measureBringInCandidates(candidates).toList();

      expect([for (final (c, bytes) in sizes) (c.name, bytes)], [
        ('Ellen Maid', '[TextureOverrideBody]\n'.length + 'pixels'.length),
        ('Lycaon Suit', '[TextureOverrideBody]\n'.length),
      ]);
    });
  });
}

/// A shader service whose check fails with something other than a refusal.
class _ThrowingShaderFixes extends ShaderFixesService {
  _ThrowingShaderFixes(String recordPath) : super(recordPath: recordPath);

  @override
  Future<void> check({
    required String modDir,
    required String? uid,
    required String mod,
    required String saveModsPath,
    String? freeing,
  }) =>
      throw StateError('the shader record could not be read');
}
