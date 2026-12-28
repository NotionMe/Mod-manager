import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show immutable;
import 'package:path/path.dart' as p;

import '../../../utils/dev_sandbox.dart';
import '../../../utils/json_edit.dart';
import '../../../utils/replace_file.dart';
import '../../log/logger.dart';
import '../../shader_fixes/zzmi_layout.dart';
import '../../zzmi_search.dart';

final Logger _files = Logger('fileops');

/// The four values that decide which libraries the launcher loads into the game.
@immutable
class LauncherLibraries {
  const LauncherLibraries({
    required this.list,
    required this.signature,
    required this.enabled,
    required this.mode,
  });

  /// `extra_libraries`: one path a line, joined with `\n`.
  /// A relative one starts at the launcher's folder, and the launcher refuses to start the game when a file isn't there.
  final String list;

  /// `extra_libraries_signature`: the launcher's own, over [list].
  /// Without a valid one it asks whether to Keep or Reset the list. Zenith never makes one.
  final String signature;

  /// `extra_libraries_enabled`.
  final bool enabled;

  /// `xxmi_dll_inject_mode`: `HOOK`, `DIRECT` or `SKIP`.
  final String mode;

  @override
  bool operator ==(Object other) =>
      other is LauncherLibraries &&
      other.list == list &&
      other.signature == signature &&
      other.enabled == enabled &&
      other.mode == mode;

  @override
  int get hashCode => Object.hash(list, signature, enabled, mode);

  @override
  String toString() =>
      'LauncherLibraries(${jsonEncode(list)}, signature: ${jsonEncode(signature)}, enabled: $enabled, mode: $mode)';
}

/// The settings file of the XXMI Launcher that a ZZMI folder belongs to, as it was when [of] read it.
class LauncherConfig {
  const LauncherConfig._({
    required this.path,
    required this.version,
    required this.importerFolder,
    required this.gameFolder,
    required this.libraries,
  });

  final String path;

  /// The launcher's own version, such as `2.5.0`, or null when it isn't there.
  final String? version;

  /// ZZMI's folder as the launcher has it, such as `ZZMI/`. The lines of the list start with it.
  final String importerFolder;

  /// The game's folder on this machine, or null when it isn't set or can't be reached.
  final String? gameFolder;

  final LauncherLibraries libraries;

  /// The settings of the launcher chosen in Settings, [launchTarget], or else of the one in the folder above [zzmiPath].
  /// That is the order in which Launch game takes them.
  /// Null when neither is there, has settings that can be read, and uses [zzmiPath] as its ZZMI.
  /// In a development build, a file outside the sandbox isn't opened and counts as not there.
  ///
  /// [winePrefix] is the one chosen in Settings, or empty. With [throughWine], Windows paths are read through its drive letters.
  static Future<LauncherConfig?> of(
    String zzmiPath, {
    required String launchTarget,
    required String winePrefix,
    required bool throughWine,
  }) async {
    for (final exe in [launchTarget, xxmiLauncherBeside(zzmiPath)]) {
      final folder = p.dirname(p.dirname(p.dirname(exe)));
      // The chosen file can also be a script or a shortcut, which has no settings.
      if (!p.equals(xxmiLauncherIn(folder), exe)) continue;
      final file = File(xxmiConfigIn(folder));
      if (DevSandbox.isActive && !await DevSandbox.contains(file.path)) {
        continue;
      }
      if (!await File(exe).exists()) continue;
      final used = await xxmiImporterFolder(
        folder,
        throughWine: throughWine,
        winePrefix: winePrefix,
      );
      if (!await _sameFolder(used, zzmiPath)) continue;
      final config = await _read(
        file,
        (written) => xxmiFolderHere(
          folder,
          written,
          throughWine: throughWine,
          winePrefix: winePrefix,
        ),
      );
      if (config != null) return config;
    }
    return null;
  }

  static Future<LauncherConfig?> _read(
    File file,
    Future<String?> Function(String written) folderHere,
  ) async {
    final Object? json;
    try {
      json = jsonDecode(await file.readAsString());
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
    if (json case {
      'Importers': {'ZZMI': {'Importer': final Map<String, Object?> importer}},
    }) {
      final folder = _text(importer['importer_folder']);
      final game = _text(importer['game_folder']);
      final gameHere = p.windows.isAbsolute(game)
          ? await folderHere(game)
          : null;
      return LauncherConfig._(
        path: file.path,
        version: switch (json) {
          {
            'Packages': {
              'packages': {
                'Launcher': {'deployed_version': final String version},
              },
            },
          }
              when version.isNotEmpty =>
            version,
          _ => null,
        },
        importerFolder: folder.isEmpty ? 'ZZMI/' : folder,
        gameFolder: gameHere != null && await Directory(gameHere).exists()
            ? gameHere
            : null,
        // An older launcher lacks some of these. What it does without them is what a new one has as its default.
        libraries: LauncherLibraries(
          list: switch (importer[_list]) {
            final String list => list,
            _ => '',
          },
          signature: _text(importer[_signature]),
          enabled: importer[_enabled] == true,
          mode: switch (importer[_mode]) {
            final String mode => mode,
            _ => 'HOOK',
          },
        ),
      );
    }
    return null;
  }

  /// Puts [libraries] in the file as it is now, and leaves every other byte as it was.
  ///
  /// Only while the launcher and the game are closed: the launcher writes the whole file from memory, and the change would be lost.
  /// Throws a [FileSystemException] or a [FormatException] when the file can't be read or written, or lacks one of the values.
  Future<void> write(LauncherLibraries libraries) async {
    // The rename would put a file in the place of a link.
    final file = File(await File(path).resolveSymbolicLinks());
    final was = await file.readAsString();
    jsonDecode(was);
    var text = was;
    for (final MapEntry(:key, :value) in {
      _list: libraries.list,
      _signature: libraries.signature,
      _enabled: libraries.enabled,
      _mode: libraries.mode,
    }.entries) {
      text =
          withJsonValue(text, ['Importers', 'ZZMI', 'Importer', key], value) ??
          (throw FormatException("the launcher's settings have no $key"));
    }
    if (text == was) return;
    await writeFileReplacing(file, text);
    _files.info(
      "launcher's libraries changed",
      fields: {
        'file': path,
        'enabled': libraries.enabled,
        'mode': libraries.mode,
      },
    );
  }
}

const _list = 'extra_libraries';
const _signature = 'extra_libraries_signature';
const _enabled = 'extra_libraries_enabled';
const _mode = 'xxmi_dll_inject_mode';

/// The mode ReShade was tried in: the launcher writes the libraries into the game's process when that starts.
const _reShadeMode = 'DIRECT';

/// [was] with ReShade in the list, on.
/// The player's own lines follow after it. A list that has all of this already keeps its signature.
LauncherLibraries withReShade(
  LauncherLibraries was, {
  required String importerFolder,
  required bool throughWine,
}) {
  final ours = _ourLines(importerFolder);
  final lines = [if (throughWine) ours.compiler, ours.reShade, ours.loader];
  final keys = lines.map(_key).toSet();
  lines.addAll(_lines(was.list).where((line) => !keys.contains(_key(line))));
  final list = _sameLines(lines, _lines(was.list))
      ? was.list
      : lines.join('\n');
  return LauncherLibraries(
    list: list,
    signature: list == was.list ? was.signature : '',
    enabled: true,
    mode: _reShadeMode,
  );
}

/// [now] with ReShade off, or with [forGood] out of the list. [original] is what was there before Zenith changed it.
///
/// When only Zenith's lines are listed and the launcher signed them, off leaves the list and only disables it.
/// So on again brings no new warning. An unsigned list goes, since the launcher asks about it even while it is off.
/// Otherwise the original values come back, except for what the player changed since: a line they added or removed, and another mode.
/// An empty list is what the launcher's Reset leaves, and doesn't count as lines the player removed.
LauncherLibraries withoutReShade(
  LauncherLibraries now,
  LauncherLibraries original, {
  required String importerFolder,
  required bool forGood,
}) {
  final ours = _ourLines(importerFolder);
  final ourKeys = {ours.compiler, ours.reShade, ours.loader}.map(_key).toSet();
  final nowLines = _lines(now.list);
  final nowKeys = nowLines.map(_key).toSet();
  final originalLines = _lines(original.list);
  final originalKeys = originalLines.map(_key).toSet();

  final kept = originalLines.where(
    (line) => nowLines.isEmpty || nowKeys.contains(_key(line)),
  );
  final added = nowLines.where(
    (line) =>
        !ourKeys.contains(_key(line)) && !originalKeys.contains(_key(line)),
  );
  final players = [...kept, ...added];
  final mode = now.mode == _reShadeMode ? original.mode : now.mode;

  if (players.isEmpty && !forGood && now.signature.isNotEmpty) {
    return LauncherLibraries(
      list: now.list,
      signature: now.signature,
      enabled: false,
      mode: mode,
    );
  }
  final list = _sameLines(players, originalLines)
      ? original.list
      : players.join('\n');
  return LauncherLibraries(
    list: list,
    signature: list == original.list
        ? original.signature
        : (list == now.list ? now.signature : ''),
    // A line added while ReShade was on was loaded, also when the list was off before.
    enabled: added.isEmpty ? original.enabled : now.enabled,
    mode: mode,
  );
}

/// Whether the launcher loads ReShade: its file is in the list, and the list is on.
bool listsReShade(LauncherLibraries now, {required String importerFolder}) {
  final reShade = _key(_ourLines(importerFolder).reShade);
  return now.enabled && _lines(now.list).any((line) => _key(line) == reShade);
}

/// The first line in [now] that is a ReShade by its file name, whether the list is on or not. Null when there is none.
/// Zenith's own line doesn't count while it has ReShade [installed].
String? otherReShadeLine(
  LauncherLibraries now, {
  required String importerFolder,
  required bool installed,
}) {
  final ours = _key(_ourLines(importerFolder).reShade);
  return _lines(now.list)
      .where(
        (line) =>
            p.windows.basename(line.trim()).toLowerCase().contains('reshade') &&
            !(installed && _key(line) == ours),
      )
      .firstOrNull;
}

/// Zenith's lines, in the order they load in. The compiler is ZZMI's own, for ReShade's filters, and is only listed under Wine.
({String compiler, String reShade, String loader}) _ourLines(
  String importerFolder,
) {
  final slash = importerFolder.contains(r'\') ? r'\' : '/';
  final folder = importerFolder.endsWith('/') || importerFolder.endsWith(r'\')
      ? importerFolder
      : '$importerFolder$slash';
  return (
    compiler: '${folder}d3dcompiler_47.dll',
    reShade: '${folder}ReShade${slash}ReShade64.asi',
    loader: '${folder}d3d11.dll',
  );
}

/// The paths in [list]. The launcher skips an empty line.
List<String> _lines(String list) => [
  for (final line in list.split('\n'))
    if (line.trim().isNotEmpty) line,
];

/// [line] in the one spelling that all spellings of its path share on Windows.
String _key(String line) => p.windows.normalize(line.trim()).toLowerCase();

bool _sameLines(List<String> a, List<String> b) =>
    a.length == b.length &&
    Iterable<int>.generate(a.length).every((i) => _key(a[i]) == _key(b[i]));

String _text(Object? value) => value is String ? value.trim() : '';

/// Whether [a] and [b] are one folder once links are followed. False when one of them isn't there.
Future<bool> _sameFolder(String a, String b) async {
  try {
    return p.equals(
      await Directory(a).resolveSymbolicLinks(),
      await Directory(b).resolveSymbolicLinks(),
    );
  } on FileSystemException {
    return false;
  }
}
