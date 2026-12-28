import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../utils/dev_sandbox.dart';
import 'log/logger.dart';
import 'platform_service.dart' show isTemporaryLinkName;
import 'shader_fixes/zzmi_layout.dart';
import 'wine_prefixes.dart';

final Logger _log = Logger('app');

/// What kind of install a ZZMI folder belongs to, which is a card's title in first run.
enum ZzmiInstallKind { xxmiLauncher, twintail, standalone, chosen }

/// What ZZMI's Mods folder holds.
enum ZzmiModsFolder { hasMods, empty, missing }

/// A ZZMI folder first run offers (`docs/first-run.md` §3).
class ZzmiInstall {
  const ZzmiInstall({
    required this.path,
    required this.kind,
    required this.hasD3dx,
    required this.modsFolder,
    required this.modCount,
    this.lastUsed,
  });

  /// The ZZMI folder as `resolveZzmiFolder` gives it, or as picked for a chosen folder it doesn't accept. This is
  /// what is stored as the ZZMI folder.
  final String path;

  final ZzmiInstallKind kind;

  /// Whether `d3dx.ini` is in [path]. Always true for a found install; a chosen folder may lack it.
  final bool hasD3dx;

  final ZzmiModsFolder modsFolder;

  /// The folders and links directly in the Mods folder; 0 unless [modsFolder] is [ZzmiModsFolder.hasMods].
  final int modCount;

  /// When the install was last used, by the XXMI Launcher's log or the standalone ZZMI's `d3d11_log.txt`, or null
  /// with no record.
  final DateTime? lastUsed;
}

/// Where to look for ZZMI, as each platform knows it.
class ZzmiSearchPlaces {
  const ZzmiSearchPlaces({required this.installFolders, required this.twintailFolders, this.throughWine = false});

  /// Folders that may be an XXMI Launcher folder or hold a standalone ZZMI.
  final List<String> installFolders;

  /// Twintail Launcher's data folders, which keep a ZZMI of their own at `extras/xxmi/zzmi`.
  final List<String> twintailFolders;

  /// Whether XXMI runs under Wine here, so a Windows path in its config is mapped through its prefix's drive letters.
  final bool throughWine;
}

/// The places Linux looks: `~/Games/XXMI Launcher`, `~/XXMI Launcher`, and in every prefix of [prefixes] its
/// `drive_c/XXMI*` and `drive_c/users/*/AppData/Roaming/XXMI Launcher`; Twintail's native and Flatpak data folders.
Future<ZzmiSearchPlaces> linuxZzmiPlaces({required String home, required List<String> prefixes}) async {
  final folders = [p.join(home, 'Games', 'XXMI Launcher'), p.join(home, 'XXMI Launcher')];
  for (final prefix in prefixes) {
    final driveC = p.join(prefix, 'drive_c');
    for (final child in await expandGlob(driveC, ['*'])) {
      if (p.basename(child).toLowerCase().startsWith('xxmi')) folders.add(child);
    }
    folders.addAll(await expandGlob(p.join(driveC, 'users'), ['*', 'AppData', 'Roaming', 'XXMI Launcher']));
  }
  return ZzmiSearchPlaces(installFolders: folders, twintailFolders: twintailDataFoldersIn(home), throughWine: true);
}

/// The places Windows looks: `%APPDATA%\XXMI Launcher`, XXMI's quick install, and Twintail's data folder beside it.
ZzmiSearchPlaces windowsZzmiPlaces({required String appData}) => ZzmiSearchPlaces(
      installFolders: [p.join(appData, 'XXMI Launcher')],
      twintailFolders: [p.join(appData, 'twintaillauncher')],
    );

/// The one place a development build looks: the sandbox's own XXMI folder [xxmi].
ZzmiSearchPlaces devSandboxZzmiPlaces({required String xxmi, required bool throughWine}) =>
    ZzmiSearchPlaces(installFolders: [xxmi], twintailFolders: const [], throughWine: throughWine);

/// The ZZMI installs in the sandbox's XXMI folder [xxmi], without any whose ZZMI folder resolves outside the sandbox,
/// as it does when [xxmi] is a link or its config points elsewhere. Nothing outside the sandbox is opened or listed.
Future<List<ZzmiInstall>> searchDevSandboxZzmi({required String xxmi, required bool throughWine}) async {
  Future<bool> inside(String zzmi) async {
    if (await DevSandbox.contains(zzmi)) return true;
    _log.warning('zzmi install outside the development sandbox skipped',
        fields: {'zzmi': zzmi, 'sandbox': DevSandbox.rootPath});
    return false;
  }

  if (!await inside(xxmi)) return const [];
  return searchZzmiInstalls(devSandboxZzmiPlaces(xxmi: xxmi, throughWine: throughWine), accept: inside);
}

/// Every ZZMI install in [places], each listed once by its resolved path, in the order found. Read only. With
/// [accept], a ZZMI folder it refuses is dropped before anything in it is opened or listed.
Future<List<ZzmiInstall>> searchZzmiInstalls(
  ZzmiSearchPlaces places, {
  Future<bool> Function(String zzmi)? accept,
}) async {
  final found = <ZzmiInstall>[];
  final seen = <String>{};

  Future<void> add(String? folder, ZzmiInstallKind kind, Future<DateTime?> Function(String zzmi) lastUsed) async {
    if (folder == null) return;
    final zzmi = await resolveZzmiFolder(folder);
    if (zzmi == null) return;
    if (accept != null && !await accept(zzmi)) return;
    try {
      if (!seen.add(await Directory(zzmi).resolveSymbolicLinks())) return;
    } on FileSystemException {
      return;
    }
    found.add(await describeZzmiFolder(zzmi, kind, lastUsed: await lastUsed(zzmi)));
  }

  for (final folder in places.installFolders) {
    if (await File(xxmiLauncherIn(folder)).exists()) {
      await add(
        await xxmiImporterFolder(folder, throughWine: places.throughWine),
        ZzmiInstallKind.xxmiLauncher,
        (_) => xxmiLastLaunch(folder),
      );
    } else if (await File(p.join(folder, '3DMigoto Loader.exe')).exists()) {
      await add(folder, ZzmiInstallKind.standalone, standaloneLastUsed);
    }
  }
  for (final data in places.twintailFolders) {
    final zzmi = p.join(data, 'extras', 'xxmi', 'zzmi');
    if (await Directory(zzmi).exists()) await add(zzmi, ZzmiInstallKind.twintail, (_) async => null);
  }
  _log.info('zzmi installs found', fields: {'count': found.length, 'kinds': [for (final i in found) i.kind.name]});
  return found;
}

/// The install first run shows for [zzmiFolder], with [kind] and [lastUsed] as the caller found them.
Future<ZzmiInstall> describeZzmiFolder(String zzmiFolder, ZzmiInstallKind kind, {DateTime? lastUsed}) async {
  final count = await _modsIn(linksFolderIn(zzmiFolder));
  return ZzmiInstall(
    path: zzmiFolder,
    kind: kind,
    hasD3dx: await File(p.join(zzmiFolder, 'd3dx.ini')).exists(),
    modsFolder: count == null ? ZzmiModsFolder.missing : (count == 0 ? ZzmiModsFolder.empty : ZzmiModsFolder.hasMods),
    modCount: count ?? 0,
    lastUsed: lastUsed,
  );
}

/// A folder the user picked with Choose a different folder, resolved as Settings resolves it and kept as picked when
/// `resolveZzmiFolder` doesn't accept it. Its last use is read the way a found install's is.
Future<ZzmiInstall> describeChosenZzmi(String picked) async {
  final zzmi = await resolveZzmiFolder(picked) ?? p.normalize(picked);
  final DateTime? lastUsed;
  if (await File(xxmiLauncherBeside(zzmi)).exists()) {
    lastUsed = await xxmiLastLaunch(p.dirname(zzmi));
  } else if (await File(p.join(zzmi, '3DMigoto Loader.exe')).exists()) {
    lastUsed = await standaloneLastUsed(zzmi);
  } else {
    lastUsed = null;
  }
  return describeZzmiFolder(zzmi, ZzmiInstallKind.chosen, lastUsed: lastUsed);
}

/// The folders and links directly in [linksFolder], or null when it doesn't exist. The app's own temporary names and
/// hidden entries are not counted.
Future<int?> _modsIn(String linksFolder) async {
  if (!await Directory(linksFolder).exists()) return null;
  var count = 0;
  try {
    await for (final entry in Directory(linksFolder).list(followLinks: false)) {
      final name = p.basename(entry.path);
      if (name.startsWith('.') || isTemporaryLinkName(name)) continue;
      if (entry is Directory || entry is Link) count++;
    }
  } on FileSystemException {
    return 0;
  }
  return count;
}

/// The install first run recommends among [installs]: the one used most recently, when there are two or more and at
/// least one has a time. Null otherwise.
int? recommendedZzmiInstall(List<ZzmiInstall> installs) {
  if (installs.length < 2) return null;
  int? best;
  for (var i = 0; i < installs.length; i++) {
    final time = installs[i].lastUsed;
    if (time == null) continue;
    if (best == null || time.isAfter(installs[best].lastUsed!)) best = i;
  }
  return best;
}

/// The install the step opens with selected: the recommended one, or the only one; null when the user has to pick.
int? preselectedZzmiInstall(List<ZzmiInstall> installs) =>
    installs.length == 1 ? 0 : recommendedZzmiInstall(installs);

/// The ZZMI folder the XXMI Launcher in [launcherFolder] uses: `Importers › ZZMI › Importer › importer_folder` in its
/// `XXMI Launcher Config.json`, relative to [launcherFolder] unless absolute, and `ZZMI/` when the config is missing,
/// unreadable or doesn't say.
///
/// With [throughWine], a Windows path is mapped as [xxmiFolderHere] does it; one that can't be mapped falls back to `ZZMI/`.
Future<String> xxmiImporterFolder(String launcherFolder, {required bool throughWine, String winePrefix = ''}) async {
  final fallback = p.join(launcherFolder, 'ZZMI');
  final String? configured;
  try {
    final json = jsonDecode(await File(xxmiConfigIn(launcherFolder)).readAsString());
    configured = switch (json) {
      {'Importers': {'ZZMI': {'Importer': {'importer_folder': final String folder}}}} => folder.trim(),
      _ => null,
    };
  } on FileSystemException {
    return fallback;
  } on FormatException {
    return fallback;
  }
  if (configured == null || configured.isEmpty) return fallback;

  return await xxmiFolderHere(launcherFolder, configured, throughWine: throughWine, winePrefix: winePrefix) ?? fallback;
}

/// The settings file of the XXMI Launcher in [launcherFolder].
String xxmiConfigIn(String launcherFolder) => p.join(launcherFolder, 'XXMI Launcher Config.json');

/// [written], a folder in the settings of the XXMI Launcher in [launcherFolder], as a path on this machine.
/// A relative one starts at [launcherFolder].
///
/// With [throughWine], a Windows path (`C:/XXMI/ZZMI`, `Z:\home\…`) is mapped through the drive letters of [winePrefix], the prefix the launcher runs in.
/// When that is empty or no prefix, it is the one [launcherFolder] sits in. Null without either, or when the letter isn't there.
Future<String?> xxmiFolderHere(
  String launcherFolder,
  String written, {
  required bool throughWine,
  String winePrefix = '',
}) async {
  if (throughWine && _windowsDrive.hasMatch(written)) {
    final prefix = await winePrefixIn(winePrefix) ?? prefixHolding(launcherFolder);
    return prefix == null ? null : _throughDriveLetter(prefix, written);
  }
  final folder = throughWine ? written.replaceAll(r'\', '/') : written;
  return p.normalize(p.isAbsolute(folder) ? folder : p.join(launcherFolder, folder));
}

final RegExp _windowsDrive = RegExp(r'^([A-Za-z]):(?:[\\/]|$)');

/// [windowsPath] as a path on this machine, through `dosdevices/<letter>:` of [prefix], or null when the letter isn't a link there.
Future<String?> _throughDriveLetter(String prefix, String windowsPath) async {
  final dosdevices = p.join(prefix, 'dosdevices');
  final letter = _windowsDrive.firstMatch(windowsPath)!.group(1)!.toLowerCase();
  final String target;
  try {
    target = await Link(p.join(dosdevices, '$letter:')).target();
  } on FileSystemException {
    return null;
  }
  final root = p.isAbsolute(target) ? target : p.join(dosdevices, target);
  final rest = windowsPath.substring(2).split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty);
  return p.normalize(p.joinAll([root, ...rest]));
}

/// When the XXMI Launcher in [launcherFolder] last started ZZMI, by its `XXMI Launcher Log.txt`
/// ([lastZzmiLaunchIn]), or null with no log or no such line.
Future<DateTime?> xxmiLastLaunch(String launcherFolder) async {
  try {
    final bytes = await File(p.join(launcherFolder, 'XXMI Launcher Log.txt')).readAsBytes();
    return lastZzmiLaunchIn(utf8.decode(bytes, allowMalformed: true));
  } on FileSystemException {
    return null;
  }
}

/// The importers XXMI's own log reader knows, in its order: a `Loaded package:` line switches to the first it names.
const List<String> _xxmiPackages = ['GIMI', 'SRMI', 'WWMI', 'ZZMI', 'HIMI', 'EFMI'];

final RegExp _logTime = RegExp(r'^(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2}):(\d{2}),(\d{3})');

/// The local time of the last `ApplicationEvents.Launch()` line while ZZMI is the active package in [log], the XXMI
/// Launcher's log, or null when there is none.
///
/// Read as XXMI's own `get_launch_counters_from_log` reads it: lines are stripped, a line holding `Loaded package:`
/// makes the first importer it names the active one, and a launch is a line ending in `ApplicationEvents.Launch()`.
/// Each line starts with the logging module's local `YYYY-MM-DD HH:MM:SS,mmm`; a launch line without one is skipped.
DateTime? lastZzmiLaunchIn(String log) {
  String? active;
  DateTime? last;
  for (final raw in log.split('\n')) {
    final line = raw.trim();
    if (line.contains('Loaded package:')) {
      final package = _xxmiPackages.where(line.contains).firstOrNull;
      if (package != null) {
        active = package;
        continue;
      }
    }
    if (active != 'ZZMI' || !line.endsWith('ApplicationEvents.Launch()')) continue;
    final time = _logTime.firstMatch(line);
    if (time == null) continue;
    final v = [for (var i = 1; i <= 7; i++) int.parse(time.group(i)!)];
    last = DateTime(v[0], v[1], v[2], v[3], v[4], v[5], v[6]);
  }
  return last;
}

/// When the standalone ZZMI in [zzmiFolder] last ran: its `d3d11_log.txt`'s modification time, written on every run
/// since its `d3dx.ini` turns logging on. Null when there is no log.
Future<DateTime?> standaloneLastUsed(String zzmiFolder) async {
  try {
    return await File(p.join(zzmiFolder, 'd3d11_log.txt')).lastModified();
  } on FileSystemException {
    return null;
  }
}
