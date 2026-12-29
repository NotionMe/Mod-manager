import 'dart:async';
import 'dart:io' show FileSystemException;

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/screens/first_run/first_run_flow.dart';
import 'package:zenith/screens/first_run/first_run_setup.dart';
import 'package:zenith/services/api_service.dart' show OutsideDevSandbox;
import 'package:zenith/services/bring_in.dart';
import 'package:zenith/services/library_folder.dart';
import 'package:zenith/services/mod_manager_service.dart' show LibraryOverlap;
import 'package:zenith/services/platform_service.dart';
import 'package:zenith/services/wine_prefixes.dart';
import 'package:zenith/utils/dev_sandbox.dart';
import 'package:zenith/utils/process_probe.dart';
import 'package:zenith/utils/zzz_characters.dart';

const int _gb = 1024 * 1024 * 1024;

/// [child] with reduced motion, so Welcome's wires hold still and `pumpAndSettle` returns.
Widget stillMotion(Widget child) => Builder(
  builder: (context) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child),
);

/// The system first run reads, held in memory: what the ZZMI search, the Proton scan, umu-run and the prefix scan find.
class FakeFirstRunPlatform implements PlatformService {
  FakeFirstRunPlatform({
    this.installs = const [],
    this.runners = const [],
    this.umuRun = '/usr/bin/umu-run',
    this.prefixes = const [],
    this.throughWine = true,
  });

  List<ZzmiInstall> installs;
  List<WineRunner> runners;
  String? umuRun;
  List<String> prefixes;
  final bool throughWine;
  final opened = <String>[];

  /// Whether the browser opens a link.
  bool opensLinks = true;

  int zzmiSearches = 0;
  int runnerScans = 0;
  int umuChecks = 0;

  /// Makes the ZZMI search, or the Proton scan, throw this.
  Object? searchFails;
  Object? scanFails;

  /// Holds the ZZMI search until it completes.
  Completer<void>? searchLater;

  /// Holds the umu-run lookup until it completes.
  Completer<String?>? umuLater;

  @override
  bool get launchesThroughWine => throughWine;

  @override
  String? get homeDirectoryPath => '/home/al';

  @override
  Future<List<ZzmiInstall>> findZzmiInstalls() async {
    zzmiSearches++;
    await searchLater?.future;
    if (searchFails case final error?) throw error;
    return installs;
  }

  @override
  Future<List<WineRunner>> findWineRunners() async {
    runnerScans++;
    if (scanFails case final error?) throw error;
    return runners;
  }

  @override
  Future<String?> findUmuRun() async {
    umuChecks++;
    if (umuLater case final later?) return later.future;
    return umuRun;
  }

  @override
  Future<List<String>> findWinePrefixes() async => prefixes;

  @override
  Future<bool> openUrlInBrowser(String url) async {
    opened.add(url);
    return opensLinks;
  }

  /// What every drive holds: 212 GB free of 931 GB, as the board draws it.
  DriveSpace? space = const DriveSpace(freeBytes: 212 * _gb, totalBytes: 931 * _gb);
  final spaceReads = <String>[];

  @override
  Future<DriveSpace?> driveSpaceOf(String forPath, {ProcessProbe? probe}) async {
    spaceReads.add(forPath);
    return space;
  }

  @override
  bool samePath(String a, String b) => a == b;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Every write first run makes, in order, as text.
class RecordedWrites {
  final calls = <String>[];

  /// Makes [checkLibrary] refuse with this.
  Object? refuseLibrary;

  /// Makes the language write throw this.
  Object? languageFails;

  FirstRunWriters get writers => FirstRunWriters(
    checkLibrary: (library, zzmi) async {
      calls.add('check $library $zzmi');
      if (refuseLibrary case final refusal?) throw refusal;
    },
    makeLibrary: (library) async => calls.add('make $library'),
    language: (language) async {
      if (languageFails case final error?) throw error;
      calls.add('language $language');
    },
    paths: ({required modsPath, required zzmiPath}) async => calls.add('paths $modsPath $zzmiPath'),
    launchSetting: (setting, value) async => calls.add('${setting.name} $value'),
    useUmu: (useUmu) async => calls.add('umu $useUmu'),
  );
}

ZzmiInstall zzmiInstall(
  String path, {
  ZzmiInstallKind kind = ZzmiInstallKind.xxmiLauncher,
  bool hasD3dx = true,
  ZzmiModsFolder modsFolder = ZzmiModsFolder.hasMods,
  int modCount = 12,
  DateTime? lastUsed,
}) => ZzmiInstall(
  path: path,
  kind: kind,
  hasD3dx: hasD3dx,
  modsFolder: modsFolder,
  modCount: modsFolder == ZzmiModsFolder.hasMods ? modCount : 0,
  lastUsed: lastUsed,
);

WineRunner protonBuild(String name, {WineRunnerSource source = WineRunnerSource.steam, String? release}) => WineRunner(
  path: '/home/al/.steam/root/compatibilitytools.d/$name/proton',
  name: name,
  kind: WineRunnerKind.proton,
  source: source,
  release: release,
);

/// A folder in ZZMI's Mods folder named [name], detected and marked off as the service would.
BringInCandidate bringInCandidate(String name) => BringInCandidate(
  name: name,
  path: '/home/al/Games/XXMI Launcher/ZZMI/Mods/$name',
  isOff: name.toLowerCase().startsWith('disabled'),
  character: detectCharacter(libraryNameFor(name)),
);

/// Bring in mods held in memory: [found] is what the Mods folder holds, sizes arrive when [measure] is called, and
/// with [hold] each move waits for [next].
class FakeBringIn {
  FakeBringIn({List<String> found = const [], this.hold = false, Map<String, BringInOutcome Function(BringInCandidate)>? outcomes})
    // By name, ignoring case, as the service lists them.
    : candidates = [for (final name in found) bringInCandidate(name)]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
      outcomes = outcomes ?? {};

  /// [candidates] as given, in their order.
  FakeBringIn.of(this.candidates, {this.hold = false}) : outcomes = {};

  final List<BringInCandidate> candidates;
  final bool hold;

  /// How a folder of a name comes out; moved, on or off as it was, by default.
  final Map<String, BringInOutcome Function(BringInCandidate)> outcomes;

  final _measuring = <StreamController<(BringInCandidate, int)>>[];
  Completer<void>? _step;
  int lists = 0;

  /// How many of the next lists throw.
  int failLists = 0;

  /// Holds each list until it completes.
  Completer<void>? listLater;

  /// What each run was asked to move, by folder name.
  final runs = <List<String>>[];

  /// Gives the folder named [name] its size.
  void measure(String name, int bytes) =>
      _measuring.last.add((candidates.firstWhere((c) => c.name == name), bytes));

  /// Lets the folder being moved finish.
  void next() {
    if (_step case final step? when !step.isCompleted) step.complete();
  }

  BringInSource get source => BringInSource(
    list: () async {
      lists++;
      await listLater?.future;
      if (failLists > 0) {
        failLists--;
        throw const FileSystemException('Mods folder not readable');
      }
      return candidates;
    },
    measure: (list) {
      final controller = StreamController<(BringInCandidate, int)>();
      _measuring.add(controller);
      return controller.stream;
    },
    bringIn: (list, {onStart, onProgress, shouldStop}) async {
      runs.add([for (final c in list) c.name]);
      final done = <BringInOutcome>[];
      for (final candidate in list) {
        if (shouldStop?.call() ?? false) break;
        onStart?.call(done.length, list.length, candidate);
        if (hold) await (_step = Completer<void>()).future;
        final outcome = outcomes[candidate.name]?.call(candidate) ??
            BringInOutcome(
              candidate,
              candidate.isOff ? BringInStatus.movedOff : BringInStatus.movedOn,
              libraryName: candidate.libraryName,
            );
        done.add(outcome);
        onProgress?.call(done.length, list.length, outcome);
      }
      return [
        ...done,
        for (final candidate in list.skip(done.length)) BringInOutcome(candidate, BringInStatus.notStarted),
      ];
    },
  );
}

/// The clock every first-run test reads: 6 December 2026, 15:00.
final DateTime firstRunNow = DateTime(2026, 12, 6, 15);

/// Seams over [platform] that never touch the disk: [picks] answers the folder picker in turn, [chosen] describes a
/// picked ZZMI folder, and the launcher beside ZZMI is [launcher]. The library step suggests `/home/al/ZZZ Mods`;
/// [folders] says what a folder holds (none for a folder not made yet), [overlaps] which overlap ZZMI's Mods folder.
/// [pickFolder] replaces [picks] when a test holds the picker open, [launcherFor] replaces [launcher] when the
/// launcher depends on the ZZMI folder, and [suggestionLater] holds the prefix suggestion until it completes.
/// [reads] gets a line for every folder the library step and Find ZZMI's picked card read. The fence follows
/// [DevSandbox] by the paths' text alone, so it reads nothing either. A development build's ZZMI search is
/// [searchSandbox], or [platform]'s installs without one.
FirstRunSeams fakeSeams(
  FakeFirstRunPlatform platform, {
  RecordedWrites? writes,
  List<String?> picks = const [],
  List<String?> filePicks = const [],
  ZzmiInstall Function(String picked)? chosen,
  String? launcher = '/home/al/Games/XXMI Launcher/Resources/Bin/XXMI Launcher.exe',
  PrefixSuggestion suggestion = PrefixSuggestion.none,
  Set<String> protonFolders = const {},
  WinePrefixLayout layout = WinePrefixLayout.compatData,
  String systemLanguage = 'en',
  Map<String, LibraryFolderContents> folders = const {},
  Map<String, int> folderBytes = const {},
  Map<String, LibraryOverlap> overlaps = const {},
  FakeBringIn? bringIn,
  Future<String?> Function()? pickFolder,
  Future<String?> Function(String zzmi)? launcherFor,
  Completer<PrefixSuggestion>? suggestionLater,
  List<String>? reads,
  SandboxZzmiSearch? searchSandbox,
}) {
  final folderAnswers = [...picks];
  final fileAnswers = [...filePicks];
  return FirstRunSeams(
    platform: platform,
    pickFolder: (_) async => pickFolder != null ? pickFolder() : (folderAnswers.isEmpty ? null : folderAnswers.removeAt(0)),
    pickLaunchFile: (_, _) async => fileAnswers.isEmpty ? null : fileAnswers.removeAt(0),
    searchSandbox: searchSandbox ?? ({required xxmi, required throughWine}) => platform.findZzmiInstalls(),
    describeChosen: (picked) async {
      reads?.add('describe $picked');
      final describe =
          chosen ?? (path) => zzmiInstall(path, kind: ZzmiInstallKind.chosen, modsFolder: ZzmiModsFolder.missing);
      return describe(picked);
    },
    suggestPrefix: (_, _) => suggestionLater?.future ?? Future.value(suggestion),
    launcherBeside: launcherFor ?? (_) async => launcher,
    holdsProton: (folder) async => protonFolders.contains(folder),
    prefixLayout: (_) async => layout,
    writers: (writes ?? RecordedWrites()).writers,
    now: () => firstRunNow,
    systemLanguage: () => systemLanguage,
    suggestLibrary: (home) async {
      reads?.add('suggest $home');
      return '$home/ZZZ Mods';
    },
    readLibrary: (folder) async {
      reads?.add('read $folder');
      return folders[folder];
    },
    measureFolder: (folder) async {
      reads?.add('measure $folder');
      return folderBytes[folder] ?? 0;
    },
    overlap: (library, _) async {
      reads?.add('overlap $library');
      return overlaps[library];
    },
    fence: (folder) async {
      final root = DevSandbox.rootPath;
      if (DevSandbox.isActive && !isWithinRoot(p.normalize(folder), root, p.posix)) {
        throw OutsideDevSandbox(folder, root);
      }
    },
    bringIn: (bringIn ?? FakeBringIn()).source,
  );
}
