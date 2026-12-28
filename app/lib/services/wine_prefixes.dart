import 'dart:io';

import 'package:path/path.dart' as p;

import 'log/logger.dart';
import 'wine_runners.dart';

final Logger _log = Logger('platform');

/// Every Wine prefix in the places Steam, Heroic, umu, Bottles, Lutris and Twintail Launcher make them, each as the
/// folder holding `drive_c`, listed once by its resolved path. Read only, and bounded to fixed globs: nothing is
/// searched recursively (`docs/first-run.md` §3, Where it looks).
Future<List<String>> findWinePrefixes({required String home}) async {
  String inHome(String relative) => p.join(home, relative);

  // Each pattern is a fixed folder and the levels of children below it to take, `*` for any.
  final patterns = <(String, List<String>)>[
    for (final root in steamRootsIn(home))
      for (final library in await steamLibraries(root)) (p.join(library, 'steamapps', 'compatdata'), ['*', 'pfx']),
    (inHome('Games/Heroic/Prefixes'), ['*', '*']),
    (inHome('Games/umu'), ['*']),
    (inHome('.local/share/bottles/bottles'), ['*']),
    (inHome('.var/app/com.usebottles.bottles/data/bottles/bottles'), ['*']),
    (inHome('Games'), ['*']),
    for (final data in twintailDataFoldersIn(home)) (p.join(data, 'compatibility', 'prefixes'), ['*', 'pfx']),
  ];

  final found = <String>[];
  final seen = <String>{};
  for (final (root, levels) in patterns) {
    for (final folder in await expandGlob(root, levels)) {
      final prefix = await winePrefixIn(folder);
      if (prefix == null) continue;
      try {
        if (!seen.add(await Directory(prefix).resolveSymbolicLinks())) continue;
      } on FileSystemException {
        continue;
      }
      found.add(prefix);
    }
  }
  _log.debug('wine prefixes found', fields: {'count': found.length});
  return found;
}

/// Twintail Launcher's data folders under [home], native and Flatpak.
List<String> twintailDataFoldersIn(String home) => [
      p.join(home, '.local/share/twintaillauncher'),
      p.join(home, '.var/app/app.twintaillauncher.ttl/data/twintaillauncher'),
    ];

/// The folders below [root] that [levels] reach, each level a child's exact name or `*` for every child folder.
/// Links to folders count as folders. Empty when [root] can't be listed.
Future<List<String>> expandGlob(String root, List<String> levels) async {
  var current = [root];
  for (final level in levels) {
    final next = <String>[];
    for (final folder in current) {
      if (level != '*') {
        if (await FileSystemEntity.isDirectory(p.join(folder, level))) next.add(p.join(folder, level));
        continue;
      }
      try {
        await for (final entry in Directory(folder).list(followLinks: false)) {
          if (await FileSystemEntity.isDirectory(entry.path)) next.add(entry.path);
        }
      } on FileSystemException {
        // Not there, or not readable: nothing below it.
      }
    }
    next.sort();
    current = next;
  }
  return current;
}

/// [folder] when it holds `drive_c`, its `pfx` child when only that does, and null otherwise.
Future<String?> winePrefixIn(String folder) async => switch (await winePrefixLayoutOf(folder)) {
      WinePrefixLayout.compatData || WinePrefixLayout.plain => folder,
      WinePrefixLayout.protonOnly => p.join(folder, 'pfx'),
      WinePrefixLayout.missing || WinePrefixLayout.unset => null,
    };

/// How a Wine prefix folder is laid out, for Settings' warnings under it and for the prefixes first run looks in.
enum WinePrefixLayout {
  /// No prefix chosen: the runner's own default.
  unset,

  /// `drive_c` both at the top and under `pfx`, because `pfx` links back to the folder, as umu makes it in every
  /// prefix it runs in, Heroic's for Proton games included. Every runner finds the same prefix here.
  compatData,

  /// `drive_c` only under a real `pfx/`, as Steam makes it, and Heroic with UMU off. Proton finds the prefix there,
  /// but plain Wine would build a new prefix at the top of the folder.
  protonOnly,

  /// `drive_c` and no `pfx`, as plain Wine and Lutris make it, and Heroic for a Wine game. Proton started directly
  /// would build a new prefix in a `pfx/` inside it.
  plain,

  /// Neither: not a prefix.
  missing,
}

/// How [prefix] is laid out; [WinePrefixLayout.unset] when it is empty.
Future<WinePrefixLayout> winePrefixLayoutOf(String prefix) async {
  if (prefix.isEmpty) return WinePrefixLayout.unset;
  final top = await FileSystemEntity.isDirectory(p.join(prefix, 'drive_c'));
  if (await FileSystemEntity.isDirectory(p.join(prefix, 'pfx', 'drive_c'))) {
    return top ? WinePrefixLayout.compatData : WinePrefixLayout.protonOnly;
  }
  return top ? WinePrefixLayout.plain : WinePrefixLayout.missing;
}

/// The prefix [inside] sits in, as the folder holding the last `drive_c` in its path, found by walking up the path
/// itself; null when it has no `drive_c`. Nothing is read from disk.
String? prefixHolding(String inside) {
  final parts = p.split(p.normalize(inside));
  final driveC = parts.lastIndexOf('drive_c');
  return driveC > 0 ? p.joinAll(parts.take(driveC)) : null;
}

/// Why a prefix is suggested, so the step can word its note.
enum PrefixReason {
  /// The chosen ZZMI folder sits inside it.
  holdsZzmi,

  /// The game's `Player.log` in it changed last, at [PrefixSuggestion.gameLastRan].
  gameRanHere,

  /// Nothing to suggest.
  none,
}

/// The Wine prefix the launching step fills in (`docs/first-run.md` §4, Wine prefix).
class PrefixSuggestion {
  const PrefixSuggestion(this.path, this.reason, {this.gameLastRan});

  static const PrefixSuggestion none = PrefixSuggestion(null, PrefixReason.none);

  /// The folder to store as `wine_prefix`, or null for [PrefixReason.none].
  final String? path;
  final PrefixReason reason;

  /// For [PrefixReason.gameRanHere], when the game's `Player.log` last changed.
  final DateTime? gameLastRan;
}

/// The prefix to suggest for [zzmiFolder], among [prefixes] (each the folder holding `drive_c`, as
/// [findWinePrefixes] lists them):
///
/// 1. the one [zzmiFolder] sits in, found by walking up from it to a `drive_c`;
/// 2. otherwise the one whose `drive_c/users/*/AppData/LocalLow/miHoYo/ZenlessZoneZero/Player.log` changed last;
/// 3. otherwise none.
///
/// A prefix whose `drive_c` is inside a `pfx` folder is suggested as the folder above `pfx`, the layout umu and
/// Proton started directly both take.
Future<PrefixSuggestion> suggestWinePrefix(String zzmiFolder, List<String> prefixes) async {
  final holding = prefixHolding(zzmiFolder);
  if (holding != null) return PrefixSuggestion(_asSuggested(holding), PrefixReason.holdsZzmi);

  String? newest;
  DateTime? newestTime;
  for (final prefix in prefixes) {
    final time = await _gameLastRanIn(prefix);
    if (time == null) continue;
    if (newestTime == null || time.isAfter(newestTime)) {
      newest = prefix;
      newestTime = time;
    }
  }
  if (newest != null) return PrefixSuggestion(_asSuggested(newest), PrefixReason.gameRanHere, gameLastRan: newestTime);
  return PrefixSuggestion.none;
}

String _asSuggested(String prefix) => p.basename(prefix) == 'pfx' ? p.dirname(prefix) : prefix;

/// When the game last wrote its `Player.log` in [prefix], for any Windows user in it, or null when it never ran there.
Future<DateTime?> _gameLastRanIn(String prefix) async {
  DateTime? newest;
  for (final user in await expandGlob(p.join(prefix, 'drive_c', 'users'), ['*'])) {
    final log = File(p.join(user, 'AppData', 'LocalLow', 'miHoYo', 'ZenlessZoneZero', 'Player.log'));
    try {
      final time = await log.lastModified();
      if (newest == null || time.isAfter(newest)) newest = time;
    } on FileSystemException {
      continue;
    }
  }
  return newest;
}
