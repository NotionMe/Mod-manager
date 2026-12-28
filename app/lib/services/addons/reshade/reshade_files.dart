/// What is in `ZZMI/ReShade`, the folder that ReShade and everything of it is in.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../utils/directory_copy.dart';
import '../../log/logger.dart';
import '../ini_lines.dart';

final Logger _files = Logger('fileops');

/// The version this Zenith installs, once it was tried.
/// The size and checksum of its download are in `reShadeSourcesProvider`, and change with it.
const reShadeVersion = '6.9.1';

/// ReShade itself. With this ending it keeps its own files in its own folder, and not next to the game.
const reShadeLibrary = 'ReShade64.asi';

const reShadeIni = 'ReShade.ini';

Directory reShadeFolder(String zzmiPath) =>
    Directory(p.join(zzmiPath, 'ReShade'));

/// ReShade as it was downloaded: its 64-bit library, and the folder of each collection of filters.
typedef ReShadeParts = ({File library, List<Directory> filters});

/// Makes ReShade's folder in [into] out of [parts], with only what Zenith may replace in one that is in use.
Future<void> buildReShade(Directory into, ReShadeParts parts) async {
  await Directory(p.join(into.path, 'Cache')).create(recursive: true);
  await parts.library.copy(p.join(into.path, reShadeLibrary));
  for (final collection in parts.filters) {
    for (final part in ['Shaders', 'Textures']) {
      await copyDirectory(
        Directory(p.join(collection.path, part)),
        Directory(p.join(into.path, 'reshade-shaders', part)),
        // An example for people who write filters.
        skipRelative: (path) => p.basename(path) == 'Template.fx',
      );
    }
  }
}

/// Adds the settings of a first start to [into], and the empty preset that they name.
/// Nothing when the folder [inUse] has settings, and not the preset when it has that one.
Future<void> addReShadeSettings(Directory into, {Directory? inUse}) async {
  Future<bool> has(String path) async =>
      inUse != null && await File(p.join(inUse.path, path)).exists();
  if (await has(reShadeIni)) return;
  await File(p.join(into.path, reShadeIni)).writeAsString(_settings);
  final preset = p.join('Presets', 'Default.ini');
  if (await has(preset)) return;
  final file = File(p.join(into.path, preset));
  await file.parent.create();
  await file.writeAsString('Techniques=\r\nTechniqueSorting=\r\n');
}

/// The menu opens with F11, since many keyboards have no Home, and ReShade's tutorial counts as done.
final _settings = [
  '[GENERAL]',
  r'EffectSearchPaths=.\reshade-shaders\Shaders\**',
  r'TextureSearchPaths=.\reshade-shaders\Textures\**',
  r'PresetPath=.\Presets\Default.ini',
  r'IntermediateCachePath=.\Cache',
  '',
  '[INPUT]',
  'KeyOverlay=122,0,0,0',
  '',
  '[OVERLAY]',
  'TutorialProgress=4',
  '',
].join('\r\n');

/// The key that opens ReShade's menu, as [ini], the text of `ReShade.ini`, has it: `122,0,0,0`.
String? reShadeMenuKey(String ini) =>
    iniValue(ini, 'KeyOverlay', section: 'INPUT');

/// Puts back what [placeReShade] replaced. A file that can't be put back is logged.
typedef UndoPlacing = Future<void> Function();

/// Moves every file of [from] to its place in [folder], and the file that was there to [replaced].
/// Everything else in [folder] stays. All three have to be on one drive.
///
/// Throws a [FileSystemException] when a file can't be moved. [folder] is then left as it was.
Future<UndoPlacing> placeReShade(
  Directory from,
  Directory folder, {
  required Directory replaced,
}) async {
  final done = <({String path, String? old})>[];
  Future<void> undo() async {
    for (final (:path, :old) in done.reversed) {
      try {
        if (old != null) {
          await File(old).rename(path);
        } else {
          await File(path).delete();
        }
      } on FileSystemException catch (e) {
        _files.error(
          "ReShade's file not put back",
          error: e,
          fields: {'file': path},
        );
      }
    }
  }

  try {
    // Listed first, since the files are moved out of it on the way.
    for (final entity in await from.list(recursive: true).toList()) {
      final relative = p.relative(entity.path, from: from.path);
      final path = p.join(folder.path, relative);
      if (entity is! File) {
        await Directory(path).create(recursive: true);
        continue;
      }
      await Directory(p.dirname(path)).create(recursive: true);
      String? old;
      if (await File(path).exists()) {
        old = p.join(replaced.path, relative);
        await Directory(p.dirname(old)).create(recursive: true);
        await File(path).rename(old);
        done.add((path: path, old: old));
      }
      await entity.rename(path);
      if (old == null) done.add((path: path, old: null));
    }
  } catch (_) {
    await undo();
    rethrow;
  }
  _files.info(
    "ReShade's files replaced",
    fields: {'folder': folder.path, 'files': done.length},
  );
  return undo;
}
