import 'dart:io';

import 'package:path/path.dart' as p;

import 'log/logger.dart';

final Logger _log = Logger('platform');

enum WineRunnerKind { proton, wine }

/// Which tool installed a build. `system` is a distro package.
enum WineRunnerSource { steam, heroic, lutris, bottles, system }

/// A Wine or Proton build found on disk, offered in Settings › Launching › Proton. See `docs/launch-game.md`.
class WineRunner {
  const WineRunner({required this.path, required this.name, required this.kind, required this.source, this.release});

  /// The `proton` script, or the build's `bin/wine`. This is what `wine_runner` stores.
  final String path;

  /// The build's folder name, which is how Steam, Heroic and Lutris name it too: `dwproton-11.0-5`.
  final String name;

  final WineRunnerKind kind;

  final WineRunnerSource source;

  /// The release a Proton build says it is in its `version` file, such as `GE-Proton11-19` in a folder named
  /// `Proton-GE Latest`; null for a Wine build and for one without the file.
  final String? release;

  /// How a stored runner the scan didn't find is named: the build folder above `proton` or `bin/wine`. A system
  /// binary such as `/usr/bin/wine-staging` has no build folder, so it is named by the file itself.
  static String nameOf(String runner) {
    final parent = p.dirname(runner);
    if (p.basename(parent) != 'bin') return p.basename(parent);
    final build = p.dirname(parent);
    return _systemFolders.contains(build) ? p.basename(runner) : p.basename(build);
  }

  static const Set<String> _systemFolders = {'/', '/usr', '/usr/local'};

  /// Whether a stored runner is Proton: a file named `proton`. Any other file is a wine binary.
  static bool isProton(String runner) => p.basename(runner) == 'proton';
}

/// Every Wine and Proton build in the places Steam, Heroic, Lutris and Bottles install them, Proton first, each kind
/// in name order with numbers compared as numbers. A build reached by two paths, such as `~/.steam/root` and
/// `~/.local/share/Steam`, is listed once.
///
/// [systemDirs] holds the folders outside home that system packages install Proton into; a test passes none.
Future<List<WineRunner>> findWineRunners({
  required String home,
  List<String> systemDirs = const ['/usr/share/steam/compatibilitytools.d'],
}) async {
  String inHome(String relative) => p.join(home, relative);

  final steamRoots = steamRootsIn(home);
  final protonDirs = <(String, WineRunnerSource)>[
    for (final root in steamRoots) (p.join(root, 'compatibilitytools.d'), WineRunnerSource.steam),
    for (final dir in systemDirs) (dir, WineRunnerSource.system),
    (inHome('.config/heroic/tools/proton'), WineRunnerSource.heroic),
    (inHome('.var/app/com.heroicgameslauncher.hgl/config/heroic/tools/proton'), WineRunnerSource.heroic),
    (inHome('.local/share/lutris/runners/proton'), WineRunnerSource.lutris),
  ];
  // Flatpak Heroic downloads the same release builds as native Heroic, which run on the host. Bottles' Flatpak
  // runners are left out: they rely on libraries the Bottles runtime supplies, so they may not run on a bare host.
  final wineDirs = <(String, WineRunnerSource)>[
    (inHome('.config/heroic/tools/wine'), WineRunnerSource.heroic),
    (inHome('.var/app/com.heroicgameslauncher.hgl/config/heroic/tools/wine'), WineRunnerSource.heroic),
    (inHome('.local/share/lutris/runners/wine'), WineRunnerSource.lutris),
    (inHome('.local/share/bottles/runners'), WineRunnerSource.bottles),
  ];

  final found = <WineRunner>[];
  final seen = <String>{};

  Future<void> add(String file, String name, WineRunnerKind kind, WineRunnerSource source) async {
    try {
      if (!await File(file).exists()) return;
      // Resolved only to spot the same build twice; the path offered is the one found.
      if (!seen.add(await File(file).resolveSymbolicLinks())) return;
      final release = kind == WineRunnerKind.proton ? await readProtonRelease(p.dirname(file)) : null;
      found.add(WineRunner(path: file, name: name, kind: kind, source: source, release: release));
    } on FileSystemException {
      return;
    }
  }

  Future<List<Directory>> children(String dir) async {
    try {
      return await Directory(dir).list().where((e) => e is Directory || e is Link).map((e) => Directory(e.path)).toList();
    } on FileSystemException {
      return const [];
    }
  }

  for (final (dir, source) in protonDirs) {
    for (final build in await children(dir)) {
      await add(p.join(build.path, 'proton'), p.basename(build.path), WineRunnerKind.proton, source);
    }
  }
  // Valve's own Proton builds are apps in a Steam library, each library listed in `libraryfolders.vdf`.
  for (final root in steamRoots) {
    for (final library in await steamLibraries(root)) {
      for (final app in await children(p.join(library, 'steamapps', 'common'))) {
        final name = p.basename(app.path);
        if (name.startsWith('Proton')) {
          await add(p.join(app.path, 'proton'), name, WineRunnerKind.proton, WineRunnerSource.steam);
        }
      }
    }
  }
  for (final (dir, source) in wineDirs) {
    for (final build in await children(dir)) {
      await add(p.join(build.path, 'bin', 'wine'), p.basename(build.path), WineRunnerKind.wine, source);
    }
  }

  found.sort((a, b) => a.kind != b.kind ? a.kind.index - b.kind.index : compareNatural(a.name, b.name));
  _log.debug('wine runners found', fields: {'count': found.length});
  return found;
}

/// The release named in the Proton build [folder]'s `version` file, which holds a time and the release's name
/// (`1797275376 GE-Proton11-19`), or null when it can't be read.
Future<String?> readProtonRelease(String folder) async {
  try {
    final text = await File(p.join(folder, 'version')).readAsString();
    return RegExp(r'^\d+[ \t]+(\S+)').firstMatch(text)?.group(1);
  } on FileSystemException {
    return null;
  }
}

/// Steam's own data folders under [home], native and Flatpak. `~/.steam/root` is usually a link to the first.
List<String> steamRootsIn(String home) => [
      p.join(home, '.local/share/Steam'),
      p.join(home, '.steam/root'),
      p.join(home, '.steam/steam'),
      p.join(home, '.var/app/com.valvesoftware.Steam/.local/share/Steam'),
    ];

/// The library folders Steam lists in [steamRoot]'s `libraryfolders.vdf`, the root itself included.
Future<List<String>> steamLibraries(String steamRoot) async {
  final libraries = {steamRoot};
  try {
    final vdf = await File(p.join(steamRoot, 'steamapps', 'libraryfolders.vdf')).readAsString();
    for (final match in RegExp(r'"path"\s+"((?:[^"\\]|\\.)*)"').allMatches(vdf)) {
      libraries.add(match.group(1)!.replaceAll(r'\\', r'\'));
    }
  } on FileSystemException {
    // No Steam here, or no second library.
  }
  return libraries.toList();
}

/// Orders names the way a person reads versions: `GE-Proton8-28` before `GE-Proton10-34`, ignoring case.
int compareNatural(String a, String b) {
  final chunk = RegExp(r'\d+|\D+');
  final left = chunk.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
  final right = chunk.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
  for (var i = 0; i < left.length && i < right.length; i++) {
    final x = int.tryParse(left[i]);
    final y = int.tryParse(right[i]);
    final order = x != null && y != null ? x.compareTo(y) : left[i].compareTo(right[i]);
    if (order != 0) return order;
  }
  return left.length - right.length;
}

/// The Proton families first run and Settings recommend: they carry the game's umu-protonfixes entry and run ZZZ with
/// mods (`docs/first-run.md` §4, Which builds are shown). In the order they are listed.
enum ProtonFamily {
  protonGe(['ge-proton']),
  dwProton(['dwproton']),
  protonCachy(['proton-cachyos', 'cachyos-']);

  const ProtonFamily(this._prefixes);

  /// What a build's folder or release name starts with, in lower case.
  final List<String> _prefixes;

  /// The family a Proton build called [name], its folder or its release, belongs to, in any case; null for any other.
  static ProtonFamily? ofName(String name) {
    final lower = name.toLowerCase();
    for (final family in values) {
      if (family._prefixes.any(lower.startsWith)) return family;
    }
    return null;
  }
}

extension ProtonBuild on WineRunner {
  /// The family this build belongs to, by its folder's name or else its release's; null for a Wine build or any other
  /// Proton.
  ProtonFamily? get family => kind == WineRunnerKind.proton
      ? ProtonFamily.ofName(name) ?? (release == null ? null : ProtonFamily.ofName(release!))
      : null;

  /// [release] when the folder's name has no version in it, as `Proton-GE Latest` and `proton-cachyos-slr` don't.
  String? get releaseNotInName => _versionNumbers(name).isEmpty ? release : null;

  /// Empty for a release that starts with a date, as Proton Hotfix's `hotfix-20261207-2` does: it has no version, and
  /// the date would read as the highest one.
  List<int> get _version {
    final numbers = _versionNumbers(releaseNotInName ?? name);
    return numbers.isNotEmpty && numbers.first > 9999 ? const [] : numbers;
  }
}

/// The Proton builds found, sorted for a choice: the newest of each family, and the others by family.
class ProtonChoices {
  const ProtonChoices._({required this.newest, required this.others, required this.recommended});

  /// Sorts [builds], leaving out Wine builds.
  ///
  /// Builds are compared by the numbers in their name, or in their release when the name has none: `GE-Proton10-34` is
  /// 10, 34 and `dwproton-11.0-18-x86_64` is 11, 0, 18. Families number differently, so between them this is a rough
  /// order. Of two folders with one release, the one without a version in its name is first, since such a folder is
  /// kept up to date by what installed it.
  factory ProtonChoices.of(Iterable<WineRunner> builds) {
    final groups = <ProtonFamily?, List<WineRunner>>{
      for (final family in [...ProtonFamily.values, null])
        family: _newestFirst([
          for (final build in builds)
            if (build.kind == WineRunnerKind.proton && build.family == family) build,
        ]),
    };
    final best = _newestFirst([
      for (final family in ProtonFamily.values) ?groups[family]!.firstOrNull,
    ]).firstOrNull;
    final newest = best == null
        ? groups[null]!.take(1).toList()
        : [
            best,
            for (final family in ProtonFamily.values)
              if (family != best.family) ?groups[family]!.firstOrNull,
          ];
    return ProtonChoices._(
      newest: newest,
      others: [
        for (final MapEntry(key: family, value: group) in groups.entries)
          if (group.where((b) => !newest.contains(b)).toList() case final rest when rest.isNotEmpty) (family, rest),
      ],
      recommended: best,
    );
  }

  /// The newest build of each family, [recommended] first; without any, the newest other build.
  final List<WineRunner> newest;

  /// The builds not in [newest], newest first under their family; null holds the ones of no family, and is last.
  final List<(ProtonFamily?, List<WineRunner>)> others;

  /// The newest build of any family, or null when no family is installed.
  final WineRunner? recommended;

  /// Every build in the order shown.
  List<WineRunner> get all => [...newest, for (final (_, builds) in others) ...builds];
}

List<WineRunner> _newestFirst(List<WineRunner> builds) => builds..sort((a, b) {
  final byVersion = _compareVersions(b._version, a._version);
  if (byVersion != 0) return byVersion;
  final byRelease = (a.releaseNotInName == null ? 1 : 0) - (b.releaseNotInName == null ? 1 : 0);
  return byRelease != 0 ? byRelease : compareNatural(a.name, b.name);
});

List<int> _versionNumbers(String name) => [
      for (final match in RegExp(r'\d+').allMatches(name.replaceAll(RegExp(r'x86[-_]64(_v\d)?', caseSensitive: false), '')))
        int.tryParse(match.group(0)!) ?? 0,
    ];

int _compareVersions(List<int> a, List<int> b) {
  for (var i = 0; i < a.length && i < b.length; i++) {
    if (a[i] != b[i]) return a[i].compareTo(b[i]);
  }
  return a.length - b.length;
}
