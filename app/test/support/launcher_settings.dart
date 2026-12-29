import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:zenith/services/addons/reshade/launcher_config.dart';
import 'package:zenith/services/shader_fixes/zzmi_layout.dart';

/// The libraries of a launcher where nobody changed them.
const untouchedLibraries = LauncherLibraries(
  list: '',
  signature: '',
  enabled: false,
  mode: 'HOOK',
);

/// The settings file of the launcher in [folder].
File launcherSettingsIn(String folder) =>
    File(p.join(folder, 'XXMI Launcher Config.json'));

/// Settings with the shape of the launcher's own, and as it writes them.
String launcherSettings({
  String version = '2.5.0',
  String importerFolder = 'ZZMI/',
  String gameFolder = '',
  LauncherLibraries libraries = untouchedLibraries,
}) {
  Map<String, Object?> importer(String folder, LauncherLibraries own) => {
    'Importer': {
      'importer_folder': folder,
      'game_folder': gameFolder,
      'xxmi_dll_inject_mode': own.mode,
      'extra_libraries_enabled': own.enabled,
      'extra_libraries': own.list,
      'extra_libraries_signature': own.signature,
      'launch_count': 3,
    },
    'Migoto': {'unsafe_mode': false},
  };
  return const JsonEncoder.withIndent('    ')
      .convert({
        'Launcher': {'active_importer': 'ZZMI', 'theme': 'Ігри'},
        'Packages': {
          'packages': {
            'Launcher': {'deployed_version': version},
            'ZZMI': {'deployed_version': '1.4.0'},
          },
        },
        'Importers': {
          'GIMI': importer('GIMI/', untouchedLibraries),
          'ZZMI': importer(importerFolder, libraries),
        },
      })
      .replaceAll('Ігри', r'\u0406\u0433\u0440\u0438')
      .replaceAll('\n', '\r\n');
}

/// A launcher in [folder] with its settings, and a `ZZMI/` in it.
void writeLauncher(String folder, String settings) {
  Directory(p.join(folder, 'ZZMI')).createSync(recursive: true);
  File(xxmiLauncherIn(folder)).createSync(recursive: true);
  launcherSettingsIn(folder).writeAsStringSync(settings);
}
