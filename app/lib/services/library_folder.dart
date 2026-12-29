/// First run's library step (`docs/first-run.md` §5): the folder it suggests, and what a folder already holds.
/// A folder's size is the shared walk, `measureDirectory` in `directory_size.dart`.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import '../utils/numbered_name.dart';
import '../utils/zzz_characters.dart';
import 'import_review.dart' show isHiddenModName;
import 'mod_metadata_service.dart';

/// The suggested library folder's name, in the home folder.
const String suggestedLibraryName = 'ZZZ Mods';

/// `<home>/ZZZ Mods`, or `ZZZ Mods (2)` and on while the name is taken by anything but a folder. A folder of that
/// name, or a working link to one, is suggested as it is; a file or a broken link takes the name.
Future<String> suggestedLibraryFolder(String home) async {
  final free = await firstFreeName(p.join(home, suggestedLibraryName), (candidate) async {
    return switch (await FileSystemEntity.type(candidate, followLinks: false)) {
      FileSystemEntityType.notFound || FileSystemEntityType.directory => false,
      FileSystemEntityType.link => !await FileSystemEntity.isDirectory(candidate),
      _ => true,
    };
  });
  // Endless with no limit, so never null.
  return free!;
}

/// What a folder offered as the library holds.
class LibraryFolderContents {
  const LibraryFolderContents({required this.folderCount, required this.recordedMods, required this.characterIds});

  /// The folders directly in it, leaving out the names the library hides: every one is a mod once it is the library.
  final int folderCount;

  /// The folders with the app's record, `<mod>/.zenith/metadata.json`.
  final int recordedMods;

  /// The characters the recorded mods are filed under, each once, most mods first, then by id. Built-in categories
  /// (`cat_ui` and the rest) are included; untagged mods aren't.
  final List<String> characterIds;

  /// Whether it is a library from an earlier install: at least one mod has the app's record.
  bool get isEarlierLibrary => recordedMods > 0;
}

/// What [folder] holds, or null when it isn't a folder or can't be listed. Read only.
Future<LibraryFolderContents?> readLibraryFolder(String folder) async {
  if (!await FileSystemEntity.isDirectory(folder)) return null;
  final sidecars = ModMetadataService();
  var folders = 0;
  var recorded = 0;
  final perCharacter = <String, int>{};
  try {
    await for (final entry in Directory(folder).list()) {
      if (entry is! Directory || isHiddenModName(p.basename(entry.path))) continue;
      folders++;
      if (!await sidecars.hasSidecar(entry.path)) continue;
      recorded++;
      final character = (await sidecars.read(entry.path))?.characterId;
      if (!isUnassignedCharacterId(character)) perCharacter.update(character!, (n) => n + 1, ifAbsent: () => 1);
    }
  } on FileSystemException {
    return null;
  }
  final characters = perCharacter.keys.toList()
    ..sort((a, b) {
      final byCount = perCharacter[b]!.compareTo(perCharacter[a]!);
      return byCount != 0 ? byCount : a.compareTo(b);
    });
  return LibraryFolderContents(folderCount: folders, recordedMods: recorded, characterIds: characters);
}
