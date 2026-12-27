@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/services/library_folder.dart';
import 'package:mod_manager_flutter/services/platform_service.dart';
import 'package:mod_manager_flutter/services/platform_service_linux.dart';
import 'package:mod_manager_flutter/utils/process_probe.dart';
import 'package:path/path.dart' as p;

/// First run's library step (`docs/first-run.md` §5): the suggested folder, a library from an earlier install, and the
/// drive's space.
void main() {
  late Directory home;

  setUp(() {
    home = Directory.systemTemp.createTempSync('zzz_library_folder_');
    addTearDown(() => home.deleteSync(recursive: true));
  });

  String inHome(String relative) => p.join(home.path, relative);

  group('the suggested folder', () {
    test('is ZZZ Mods in the home folder, whether or not it exists yet', () async {
      expect(await suggestedLibraryFolder(home.path), inHome('ZZZ Mods'));
      Directory(inHome('ZZZ Mods')).createSync();
      expect(await suggestedLibraryFolder(home.path), inHome('ZZZ Mods'));
    });

    test('takes a number while the name is a file', () async {
      File(inHome('ZZZ Mods')).writeAsStringSync('');
      File(inHome('ZZZ Mods (2)')).writeAsStringSync('');
      expect(await suggestedLibraryFolder(home.path), inHome('ZZZ Mods (3)'));
    });

    test('takes a number while the name is a broken link, and not while it is a link to a folder', () async {
      Link(inHome('ZZZ Mods')).createSync(inHome('gone'));
      expect(await suggestedLibraryFolder(home.path), inHome('ZZZ Mods (2)'));
      Directory(inHome('gone')).createSync();
      expect(await suggestedLibraryFolder(home.path), inHome('ZZZ Mods'));
    });
  });

  group('what a folder holds', () {
    /// A mod folder named [name], with the app's record filing it under [character] when [recorded].
    void mod(String name, {bool recorded = true, String? character}) {
      final folder = Directory(inHome('lib/$name'))..createSync(recursive: true);
      if (!recorded) return;
      File(p.join(folder.path, '.zenith', 'metadata.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({'character_id': ?character}));
    }

    test('a library from an earlier install: its mods, and its characters most mods first', () async {
      mod('Ellen Maid', character: 'ellen');
      mod('Ellen Swimsuit', character: 'ellen');
      mod('Jane Coat', character: 'jane');
      mod('Clean UI', character: 'cat_ui');
      mod('Untagged');
      mod('Dropped by hand', recorded: false);
      mod('.hidden');
      mod('__hidden');
      File(inHome('lib/readme.txt')).writeAsStringSync('');

      final contents = (await readLibraryFolder(inHome('lib')))!;

      expect(contents.isEarlierLibrary, isTrue);
      expect(contents.folderCount, 6);
      expect(contents.recordedMods, 5);
      expect(contents.characterIds, ['ellen', 'cat_ui', 'jane']);
    });

    test('a folder without records is no earlier library, and says what it holds', () async {
      mod('Something', recorded: false);
      Directory(inHome('empty')).createSync();

      final some = (await readLibraryFolder(inHome('lib')))!;
      expect((some.isEarlierLibrary, some.folderCount), (false, 1));
      final empty = (await readLibraryFolder(inHome('empty')))!;
      expect((empty.isEarlierLibrary, empty.folderCount), (false, 0));
      expect(await readLibraryFolder(inHome('missing')), isNull);
    });
  });

  group("the drive's space", () {
    test('is read for the nearest folder that exists', () async {
      final probe = _DfProbe();
      final space = await LinuxPlatformService().driveSpaceOf(inHome('ZZZ Mods/not yet'), probe: probe);

      expect(probe.paths, [home.path]);
      expect((space!.freeBytes, space.totalBytes), (212 * 1024, 931 * 1024));
    });

    test('nearest existing folder walks up to one that is there', () async {
      expect(await nearestExistingFolder(inHome('a/b/c')), home.path);
      File(inHome('file')).writeAsStringSync('');
      expect(await nearestExistingFolder(inHome('file')), home.path);
    });
  });
}

/// A `df` that answers 931 KiB of size and 212 KiB available, and records the path it was asked about.
class _DfProbe extends ProcessProbe {
  final paths = <String>[];

  @override
  Future<ProbeResult?> run(String executable, List<String> arguments, {Duration? timeout}) async {
    paths.add(arguments.last);
    return const ProbeResult(
      exitCode: 0,
      stdout: 'Filesystem     1024-blocks      Used Available Capacity Mounted on\n'
          '/dev/sda1              931       719       212      78% /\n',
      stderr: '',
    );
  }
}
