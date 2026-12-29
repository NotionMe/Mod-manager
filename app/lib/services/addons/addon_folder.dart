import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:path/path.dart' as p;

import '../../models/addon.dart';
import '../../utils/replace_file.dart';
import '../log/logger.dart';
import '../shader_fixes/shader_fixes_service.dart';
import '../shader_fixes/zzmi_layout.dart' show isShaderReplacementName;
import 'addon_catalog.dart';
import 'addon_config_ini.dart';
import 'ini_lines.dart';

final Logger _files = Logger('fileops');

const _rabbitFxIni = 'RabbitFX.ini';
const _shaderCacheIni = 'ShaderCacheSettings.ini';
const _noOutlinesIni = 'no-outlines.ini';

/// Where both HideUID and Agent Viewer keep their settings.
const _configIni = 'Config.ini';

/// The variable that removes the censoring, in `RabbitFX.ini`.
const _censor = r'$censor';

/// Its line. Only a `persist` variable is saved by the game, which the setting relies on.
final _savedCensor = RegExp(
  r'^[ \t]*(persist[ \t]+global|global[ \t]+persist)[ \t]+\$censor[ \t]*=',
  multiLine: true,
  caseSensitive: false,
);

/// Whether [folder], which must exist, holds what Zenith needs of addon [id].
/// When it doesn't, the author changed the addon and this version isn't supported.
///
/// Throws a [FileSystemException] when something in [folder] can't be read, since that says nothing about the version.
Future<bool> matchesAddonShape(AddonId id, Directory folder) async {
  switch (id) {
    case AddonId.rabbitFx:
      final text = await _ownIni(id, folder, _rabbitFxIni);
      if (text == null || await _shippedShaderCache(folder) == null) {
        return false;
      }
      return _savedCensor.hasMatch(text) && iniValue(text, _censor) != null;
    case AddonId.censorRemover:
      final shaders = await ShaderFixesService.shaderPartOf(folder.path);
      if (shaders == null) return false;
      return shaders
          .list(followLinks: false)
          .any(
            (entity) =>
                entity is File &&
                isShaderReplacementName(p.basename(entity.path)),
          );
    case AddonId.hideUid:
      final text = await _ownIni(id, folder, _configIni);
      return text != null &&
          hiddenParts(text) != null &&
          withHiddenParts(text, {...HideUidPart.values}) != null &&
          withHiddenParts(text, {}) != null;
    case AddonId.agentViewer:
      final text = await _ownIni(id, folder, _configIni);
      return text != null &&
          viewerSettings(text) != null &&
          await _fileIn(folder, 'KeyBindings.ini') != null;
    case AddonId.universalHideUi:
      return await _ownIni(id, folder, 'universal_hide_ui.ini') != null;
    case AddonId.reShade:
      return notAMod(id);
  }
}

/// The text of [name] in [folder], when it declares the namespace of the addon [id].
Future<String?> _ownIni(AddonId id, Directory folder, String name) async {
  final ini = await _fileIn(folder, name);
  if (ini == null) return null;
  final namespace = await iniNamespace(ini);
  return namespace?.toLowerCase() == addonCatalog[id]!.namespace!.toLowerCase()
      ? ini.readAsString(encoding: latin1)
      : null;
}

/// Puts a copy of RabbitFX's shader cache file back in the `DISABLED` folder it ships in,
/// when the user moved it out of there and it is only in [folder] itself.
/// Without it, [matchesAddonShape] takes RabbitFX for a version that Zenith doesn't know.
///
/// Throws a [FileSystemException] when it can't be read or written.
Future<void> returnShaderCacheFile(Directory folder) async {
  if (await _shippedShaderCache(folder) != null) return;
  final moved = await _fileIn(folder, _shaderCacheIni);
  if (moved == null) return;
  final disabled =
      await _disabledIn(folder) ??
      await Directory(p.join(folder.path, 'DISABLED')).create();
  final file = File(p.join(disabled.path, _shaderCacheIni));
  await writeBytesReplacing(file, await moved.readAsBytes());
  _files.info('shader cache file put back', fields: {'file': file.path});
}

/// The file that is the No Outlines setting, in [folder]: its own download, or Censor Remover with the setting on.
/// Null when it isn't there.
Future<File?> noOutlinesIniIn(Directory folder) =>
    _fileIn(folder, _noOutlinesIni);

/// The variable of [_censor] in `d3dx_user.ini`, where the game saves it.
final savedCensorVariable =
    '\$\\${addonCatalog[AddonId.rabbitFx]!.namespace!}\\censor';

/// Puts back the files that a change of an addon's settings wrote. A file that can't be written is logged.
typedef UndoSettings = Future<void> Function();

/// Puts [settings] into [folder], the folder of addon [id]. What is already right isn't written again.
///
/// [censorDefault] is the value RabbitFX's `$censor` starts with; without it that line stays as it is.
/// [noOutlinesIni] is the file to turn No Outlines on with; without it the one in [folder] stays.
///
/// Throws a [FileSystemException] when a write fails or a file or line it needs isn't there.
/// [folder] is then left as it was.
Future<UndoSettings> applyAddonSettings(
  AddonId id,
  Directory folder,
  AddonSettings settings, {
  String? censorDefault,
  File? noOutlinesIni,
}) async {
  final changes = switch (id) {
    AddonId.rabbitFx => [
      await _shaderCacheChange(folder, on: settings.shaderCache),
      if (censorDefault != null) await _censorChange(folder, censorDefault),
    ],
    AddonId.censorRemover => [
      await _noOutlinesChange(
        folder,
        on: settings.noOutlines,
        from: noOutlinesIni,
      ),
    ],
    AddonId.hideUid => [
      await _iniChange(
        folder,
        _configIni,
        (text) => withHiddenParts(text, settings.hides),
      ),
    ],
    AddonId.agentViewer => [
      await _iniChange(
        folder,
        _configIni,
        (text) => withViewerSettings(
          text,
          greenScreen: settings.greenScreen,
          moveSpeed: settings.moveSpeed,
          turnSpeed: settings.turnSpeed,
        ),
      ),
    ],
    AddonId.universalHideUi => <_Change>[],
    AddonId.reShade => notAMod(id),
  };
  return _write(changes);
}

/// Changes only the value RabbitFX's `$censor` starts with, in its [folder].
///
/// Throws a [FileSystemException] as [applyAddonSettings] does.
Future<UndoSettings> setCensorDefault(Directory folder, String value) async =>
    _write([await _censorChange(folder, value)]);

/// The settings [folder], the folder of addon [id], has now.
/// Of a version that keeps them in another way, they are the defaults.
Future<AddonSettings> settingsInFolder(AddonId id, Directory folder) async =>
    switch (id) {
      AddonId.rabbitFx => AddonSettings(
        shaderCache: await _fileIn(folder, _shaderCacheIni) != null,
      ),
      AddonId.censorRemover => AddonSettings(
        noOutlines: await noOutlinesIniIn(folder) != null,
      ),
      AddonId.hideUid => switch (hiddenParts(await _configOf(folder))) {
        final hides? => AddonSettings(hides: hides),
        null => const AddonSettings(),
      },
      AddonId.agentViewer => switch (viewerSettings(await _configOf(folder))) {
        (:final greenScreen, :final moveSpeed, :final turnSpeed) =>
          AddonSettings(
            greenScreen: greenScreen,
            moveSpeed: moveSpeed,
            turnSpeed: turnSpeed,
          ),
        null => const AddonSettings(),
      },
      AddonId.universalHideUi => const AddonSettings(),
      AddonId.reShade => notAMod(id),
    };

/// The text of `Config.ini` in [folder], or one folder deeper, as an archive unpacked by hand leaves it.
/// Empty when it isn't there.
Future<String> _configOf(Directory folder) async {
  final inside = [
    folder,
    await for (final entity in folder.list(followLinks: false))
      if (entity is Directory) entity,
  ];
  for (final directory in inside) {
    if (await _fileIn(directory, _configIni) case final ini?) {
      return ini.readAsString(encoding: latin1);
    }
  }
  return '';
}

/// RabbitFX's `$censor` as the game will use it: what it saved in [d3dxUserIni], else the default in [rabbitFx].
/// Null when neither has it.
Future<String?> censorValue(Directory rabbitFx, File d3dxUserIni) async {
  if (await d3dxUserIni.exists()) {
    final saved = iniValue(
      await d3dxUserIni.readAsString(encoding: latin1),
      savedCensorVariable,
    );
    if (saved != null) return saved;
  }
  final ini = await _fileIn(rabbitFx, _rabbitFxIni);
  if (ini == null) return null;
  return iniValue(await ini.readAsString(encoding: latin1), _censor);
}

/// One file before and after a change. Null bytes mean there is no file.
typedef _Change = ({File file, List<int>? before, List<int>? after});

Future<_Change> _shaderCacheChange(Directory folder, {required bool on}) async {
  final shipped = on ? await _shippedShaderCache(folder) : null;
  if (on && shipped == null) {
    throw FileSystemException('no $_shaderCacheIni to turn on', folder.path);
  }
  return _changeOf(folder, _shaderCacheIni, await shipped?.readAsBytes());
}

Future<_Change> _noOutlinesChange(
  Directory folder, {
  required bool on,
  required File? from,
}) async {
  final source = on ? from ?? await noOutlinesIniIn(folder) : null;
  if (on && source == null) {
    throw FileSystemException('no $_noOutlinesIni to turn on', folder.path);
  }
  return _changeOf(folder, _noOutlinesIni, await source?.readAsBytes());
}

Future<_Change> _censorChange(Directory folder, String value) => _iniChange(
  folder,
  _rabbitFxIni,
  (text) => withIniValue(text, _censor, value),
);

/// What [edit] makes of the file [name] in [folder]. It answers null when a line it needs isn't there.
Future<_Change> _iniChange(
  Directory folder,
  String name,
  String? Function(String text) edit,
) async {
  final ini = await _fileIn(folder, name);
  final before = await ini?.readAsBytes();
  final text = before == null ? null : edit(latin1.decode(before));
  if (ini == null || text == null) {
    throw FileSystemException('$name has no line for a setting', folder.path);
  }
  return (file: ini, before: before, after: latin1.encode(text));
}

Future<_Change> _changeOf(
  Directory folder,
  String name,
  List<int>? after,
) async {
  final there = await _fileIn(folder, name);
  return (
    file: there ?? File(p.join(folder.path, name)),
    before: await there?.readAsBytes(),
    after: after,
  );
}

/// Makes the [changes] that change something, or puts back the ones made and rethrows.
Future<UndoSettings> _write(List<_Change> changes) async {
  final made = <_Change>[];
  Future<void> undo() async {
    for (final change in made.reversed) {
      try {
        await _put(change.file, change.before);
      } on FileSystemException catch (e) {
        _files.error(
          'addon setting not put back',
          error: e,
          fields: {'file': change.file.path},
        );
      }
    }
  }

  try {
    for (final change in changes) {
      if (listEquals(change.before, change.after)) continue;
      await _put(change.file, change.after);
      made.add(change);
    }
  } catch (_) {
    await undo();
    rethrow;
  }
  for (final change in made) {
    _files.info(
      'addon setting written',
      fields: {'file': change.file.path, 'removed': change.after == null},
    );
  }
  return undo;
}

Future<void> _put(File file, List<int>? bytes) async {
  if (bytes == null) {
    await file.delete();
  } else {
    await writeBytesReplacing(file, bytes);
  }
}

/// The shader cache file as RabbitFX ships it, in a folder ZZMI doesn't load.
Future<File?> _shippedShaderCache(Directory folder) async {
  final disabled = await _disabledIn(folder);
  return disabled == null ? null : _fileIn(disabled, _shaderCacheIni);
}

Future<Directory?> _disabledIn(Directory folder) async {
  await for (final entity in folder.list(followLinks: false)) {
    if (entity is Directory &&
        p.basename(entity.path).toLowerCase() == 'disabled') {
      return entity;
    }
  }
  return null;
}

/// The file [name] directly in [folder], in any capitals, since Windows and Wine find a file whatever its capitals.
Future<File?> _fileIn(Directory folder, String name) async {
  await for (final entity in folder.list(followLinks: false)) {
    if (entity is File &&
        p.basename(entity.path).toLowerCase() == name.toLowerCase()) {
      return entity;
    }
  }
  return null;
}
