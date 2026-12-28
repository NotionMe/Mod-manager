/// What is in `ZZMI/ReShade`, the folder that ReShade and everything of it is in.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../utils/directory_copy.dart';
import '../../log/logger.dart';
import 'reshade_ini.dart';
import 'ui_list.dart';

final Logger _files = Logger('fileops');

/// The version this Zenith installs, once it was tried.
/// The size and checksum of its download are in `reShadeSourcesProvider`, and change with it.
const reShadeVersion = '6.9.1';

/// ReShade itself. With this ending it keeps its own files in its own folder, and not next to the game.
const reShadeLibrary = 'ReShade64.asi';

const reShadeIni = 'ReShade.ini';

Directory reShadeFolder(String zzmiPath) =>
    Directory(p.join(zzmiPath, 'ReShade'));

/// The add-on that keeps filters off the UI. Only ReShade's add-on build loads it, from the folder it is in itself.
const restLibrary = 'ReshadeEffectShaderToggler.addon64';

/// ReShade as it was downloaded: its 64-bit library, and the folder of each collection of filters.
/// [rest] is the folder of REST, null when the filters may cover the UI.
typedef ReShadeParts = ({
  File library,
  List<Directory> filters,
  Directory? rest,
});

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

/// Adds to [into] what keeps filters off the UI: [rest], REST as it was downloaded, set up for [shaders].
/// Gives the path of each file in there, with `/` in it. REST's library is one of them even when a virus scanner took it from [rest].
Future<List<String>> addUiKeeper(
  Directory into,
  Directory rest,
  List<int> shaders,
) async {
  final placed = <String>[];
  Future<File> place(String path) async {
    placed.add(path);
    return await File(p.join(into.path, path)).create(recursive: true);
  }

  final library = File(p.join(rest.path, restLibrary));
  if (await library.exists()) {
    await library.copy((await place(restLibrary)).path);
  } else {
    placed.add(restLibrary);
  }
  await (await place(restSettings)).writeAsString(restIni(shaders));
  await for (final filter in Directory(p.join(rest.path, 'Shaders')).list()) {
    if (filter is! File) continue;
    final to = await place(
      'reshade-shaders/Shaders/${p.basename(filter.path)}',
    );
    await filter.copy(to.path);
  }
  return placed;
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

/// The menu opens with [reShadeFirstKey], and ReShade's tutorial counts as done.
final _settings = [
  '[GENERAL]',
  r'EffectSearchPaths=.\reshade-shaders\Shaders\**',
  r'TextureSearchPaths=.\reshade-shaders\Textures\**',
  r'PresetPath=.\Presets\Default.ini',
  r'IntermediateCachePath=.\Cache',
  '',
  '[INPUT]',
  'KeyOverlay=$reShadeFirstKey',
  '',
  '[OVERLAY]',
  'TutorialProgress=4',
  '',
].join('\r\n');

/// Puts back what [placeReShade] replaced. A file that can't be put back is logged.
typedef UndoPlacing = Future<void> Function();

/// Moves every file of [from] to its place in [folder], and the file that was there to [replaced].
/// With [replacing], only the files it names replace one that is there, and the others are only placed where there is none.
/// The files [gone] go to [replaced] too. Everything else in [folder] stays.
/// Both name a file by its path in [folder], with `/` in it. All three folders have to be on one drive.
///
/// Throws a [FileSystemException] when a file can't be moved. [folder] is then left as it was.
Future<UndoPlacing> placeReShade(
  Directory from,
  Directory folder, {
  required Directory replaced,
  Iterable<String>? replacing,
  Iterable<String> gone = const [],
}) async {
  final done = <({String path, String? old})>[];
  final mayReplace = replacing?.map(p.normalize).toSet();

  /// Moves what is at [relative] in [folder] to [replaced], and says whether there was a file.
  Future<bool> putAside(String relative) async {
    final file = File(p.join(folder.path, relative));
    if (!await file.exists()) return false;
    final old = p.join(replaced.path, relative);
    await Directory(p.dirname(old)).create(recursive: true);
    await file.rename(old);
    done.add((path: file.path, old: old));
    return true;
  }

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
      if (mayReplace != null &&
          !mayReplace.contains(relative) &&
          await File(path).exists()) {
        continue;
      }
      await Directory(p.dirname(path)).create(recursive: true);
      final replaces = await putAside(relative);
      await entity.rename(path);
      if (!replaces) done.add((path: path, old: null));
    }
    for (final relative in gone) {
      await putAside(relative);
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
