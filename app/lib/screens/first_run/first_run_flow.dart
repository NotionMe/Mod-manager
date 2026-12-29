import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../../core/constants.dart';
import '../../l10n/app_localizations.dart';
import '../../services/api_service.dart' show ApiService, OutsideDevSandbox;
import '../../services/bring_in.dart';
import '../../services/library_folder.dart';
import '../../services/log/logger.dart';
import '../../services/mod_manager_service.dart' show LibraryOverlap, ModManagerService, libraryOverlap;
import '../../services/platform_service.dart';
import '../../services/platform_service_factory.dart';
import '../../services/shader_fixes/zzmi_layout.dart';
import '../../services/wine_prefixes.dart';
import '../../services/zzmi_search.dart'
    show describeChosenZzmi, preselectedZzmiInstall, recommendedZzmiInstall, searchDevSandboxZzmi;
import '../../utils/dev_sandbox.dart';
import '../../utils/directory_size.dart';
import '../../utils/pick_folder.dart';
import '../../utils/relative_age.dart';
import '../../utils/relative_time.dart';
import '../../utils/zzz_characters.dart';
import '../components/settings/folders_section.dart' show FolderPicker;
import '../shell/launch_game.dart';
import 'first_run_setup.dart';

final Logger _log = Logger('app');

/// A development build's ZZMI search, in the sandbox's XXMI folder [xxmi].
typedef SandboxZzmiSearch = Future<List<ZzmiInstall>> Function({required String xxmi, required bool throughWine});

/// What first run reads from the system and asks the user for, each a seam a widget test replaces, so a test never
/// searches the developer's disk, opens a picker or writes their `config.json`.
class FirstRunSeams {
  FirstRunSeams({
    PlatformService? platform,
    this.pickFolder = pickFolderPath,
    this.pickLaunchFile = pickLaunchPath,
    this.searchSandbox = searchDevSandboxZzmi,
    this.describeChosen = describeChosenZzmi,
    this.suggestPrefix = suggestWinePrefix,
    this.launcherBeside = _launcherBeside,
    this.holdsProton = _holdsProton,
    this.prefixLayout = winePrefixLayoutOf,
    this.writers = FirstRunWriters.production,
    this.now = DateTime.now,
    this.systemLanguage = _systemLanguage,
    this.suggestLibrary = suggestedLibraryFolder,
    this.readLibrary = readLibraryFolder,
    this.measureFolder = _measureFolder,
    this.overlap = _overlap,
    this.fence = ApiService.refuseFolderOutsideSandbox,
    this.bringIn,
  }) : platform = platform ?? PlatformServiceFactory.getInstance();

  final PlatformService platform;
  final FolderPicker pickFolder;

  /// Picks the launcher file in Set up launching.
  final LaunchPathPicker pickLaunchFile;

  /// Where a development build looks for ZZMI, in place of the platform's search.
  final SandboxZzmiSearch searchSandbox;

  /// The card for a folder picked with Choose a different folder.
  final Future<ZzmiInstall> Function(String picked) describeChosen;

  final Future<PrefixSuggestion> Function(String zzmi, List<String> prefixes) suggestPrefix;

  /// The XXMI Launcher beside a ZZMI folder, or null when there is none.
  final Future<String?> Function(String zzmi) launcherBeside;

  /// Whether a folder holds a `proton` file.
  final Future<bool> Function(String folder) holdsProton;

  final Future<WinePrefixLayout> Function(String prefix) prefixLayout;
  final FirstRunWriters writers;
  final DateTime Function() now;

  /// The system's language code, which Welcome starts on when the app has it.
  final String Function() systemLanguage;

  /// The folder the library step suggests, for the home folder.
  final Future<String> Function(String home) suggestLibrary;

  /// What a folder offered as the library holds, or null when it isn't a folder.
  final Future<LibraryFolderContents?> Function(String folder) readLibrary;

  /// The size in bytes of a library from an earlier install.
  final Future<int> Function(String folder) measureFolder;

  /// How a library folder overlaps the Mods folder of a ZZMI folder, or null when they are apart.
  final Future<LibraryOverlap?> Function(String library, String zzmi) overlap;

  /// Throws [OutsideDevSandbox] when a development build is given a folder outside its sandbox.
  final Future<void> Function(String folder) fence;

  /// Bring in mods' reads and moves; null for the library's own service.
  final BringInSource? bringIn;
}

String _systemLanguage() => PlatformDispatcher.instance.locale.languageCode;

Future<int> _measureFolder(String folder) async => (await measureDirectory(folder)).bytes;

Future<LibraryOverlap?> _overlap(String library, String zzmi) => libraryOverlap(library, linksFolderIn(zzmi));

/// What Bring in mods reads and does, from ZZMI's Mods folder into the library (`docs/first-run.md` §6).
class BringInSource {
  const BringInSource({required this.list, required this.bringIn, this.measure = measureBringInCandidates});

  /// The service's own: `listBringInCandidates`, `bringInMods` and the shared walk.
  factory BringInSource.of(Future<ModManagerService> service) => BringInSource(
    list: () async => (await service).listBringInCandidates(),
    bringIn: (candidates, {onStart, onProgress, shouldStop}) async => (await service).bringInMods(
      candidates,
      onStart: onStart,
      onProgress: onProgress,
      shouldStop: shouldStop,
    ),
  );

  final Future<List<BringInCandidate>> Function() list;
  final Future<List<BringInOutcome>> Function(
    List<BringInCandidate> candidates, {
    BringInStarted? onStart,
    BringInProgress? onProgress,
    bool Function()? shouldStop,
  }) bringIn;
  final Stream<(BringInCandidate, int)> Function(List<BringInCandidate> candidates) measure;
}

Future<String?> _launcherBeside(String zzmi) async {
  final exe = xxmiLauncherBeside(zzmi);
  return await File(exe).exists() ? exe : null;
}

Future<bool> _holdsProton(String folder) => File(p.join(folder, 'proton')).exists();

/// When something last happened, as a card's line reads it after "Used by the launcher" or "The game last ran here":
/// "2 hours ago" within the month, and "in March" (with the year when it isn't this one) before that.
String whenLabel(AppLocalizations loc, DateTime time, DateTime now) {
  final unit = relativeAge(time, now: now).unit;
  if (unit != RelativeUnit.months && unit != RelativeUnit.years) return relativeAgeLabel(loc, time, now);
  final month = loc.t(_monthKeys[time.month - 1]);
  return time.year == now.year
      ? loc.t('first_run.months.in_month', params: {'month': month})
      : loc.t('first_run.months.in_month_year', params: {'month': month, 'year': '${time.year}'});
}

const List<String> _monthKeys = [
  'first_run.months.month_1',
  'first_run.months.month_2',
  'first_run.months.month_3',
  'first_run.months.month_4',
  'first_run.months.month_5',
  'first_run.months.month_6',
  'first_run.months.month_7',
  'first_run.months.month_8',
  'first_run.months.month_9',
  'first_run.months.month_10',
  'first_run.months.month_11',
  'first_run.months.month_12',
];

/// A [ChangeNotifier] that stays quiet once disposed, since a search can finish after the setup has closed.
///
/// A folder picker runs beside the window (on Linux a process of its own), so the user can leave the step while it
/// is open. [leave] marks that, and a pick that lands afterwards is dropped rather than changing an answer behind
/// their back.
abstract class _StepModel extends ChangeNotifier {
  bool _disposed = false;
  int _visit = 0;

  void changed() {
    if (!_disposed) notifyListeners();
  }

  /// The user left the step: a picker still open answers into nothing.
  void leave() => _visit++;

  /// Runs [pick] and returns what it picked, or null when the step was left before it answered.
  Future<T?> _pickHere<T>(Future<T?> Function() pick) async {
    final visit = _visit;
    final picked = await pick();
    return visit == _visit && !_disposed ? picked : null;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Choose a different folder in a development build: a folder outside the sandbox is refused before anything reads
/// it, and never joins the list.
mixin _FencedPick on _StepModel {
  OutsideDevSandbox? _refusal;

  /// Why the last folder picked here was refused, until the next pick or selection.
  OutsideDevSandbox? get refusal => _refusal;

  /// Runs [seams]' picker, under [title], and fence. Returns the folder picked, or null when nothing was, the folder was
  /// refused, or the step was left before it answered.
  Future<String?> _pickInsideSandbox(FirstRunSeams seams, String title) async {
    final pick = await _pickHere<(String, OutsideDevSandbox?)>(() async {
      final picked = await seams.pickFolder(title);
      if (picked == null) return null;
      try {
        await seams.fence(picked);
        return (picked, null);
      } on OutsideDevSandbox catch (refusal) {
        return (picked, refusal);
      }
    });
    if (pick == null) return null;
    final (picked, refusal) = pick;
    _refusal = refusal;
    if (refusal == null) return picked;
    changed();
    return null;
  }
}

/// Find ZZMI's answers, kept by the setup so Back keeps them (`docs/first-run.md` §3).
class FindZzmiModel extends _StepModel with _FencedPick {
  FindZzmiModel(this._seams);

  final FirstRunSeams _seams;
  bool _started = false;
  List<ZzmiInstall>? _found;
  final List<ZzmiInstall> _picked = [];
  ZzmiInstall? _chosen;

  /// The cards, the found installs first and then any folder picked; null while the search runs.
  List<ZzmiInstall>? get installs => switch (_found) {
    final found? => [...found, ..._picked],
    null => null,
  };

  /// How many installs the search found, which picks the sentence under the heading.
  int get foundCount => _found?.length ?? 0;

  int? get recommended => recommendedZzmiInstall(_found ?? const []);
  int? get selected => switch (installs?.indexWhere((i) => identical(i, _chosen))) {
    null || -1 => null,
    final index => index,
  };
  ZzmiInstall? get chosen => _chosen;

  /// Whether Continue can be pressed: an install is selected and no search is running.
  bool get canContinue => selected != null;

  /// Runs the search the first time the step opens.
  Future<void> search() async {
    if (!_started) await searchAgain();
  }

  /// Runs the search, unless one is already running. Picked folders and the selection are kept.
  Future<void> searchAgain() async {
    if (_started && _found == null) return;
    _started = true;
    _found = null;
    changed();
    List<ZzmiInstall> found;
    try {
      found = DevSandbox.isActive
          ? await _seams.searchSandbox(xxmi: DevSandbox.xxmiPath, throughWine: _seams.platform.launchesThroughWine)
          : await _seams.platform.findZzmiInstalls();
    } catch (error, stack) {
      // Nothing found is a way on: Choose a different folder.
      _log.warning('zzmi search failed', error: error, stack: stack);
      found = const [];
    }
    _found = found;
    _picked.removeWhere((i) => _at(i.path, found) != null);
    final kept = _chosen == null ? null : _at(_chosen!.path, installs!);
    final preselected = preselectedZzmiInstall(found);
    _chosen = kept ?? (preselected == null ? null : found[preselected]);
    changed();
  }

  /// The install of [list] at [path].
  ZzmiInstall? _at(String path, List<ZzmiInstall> list) =>
      list.where((i) => _seams.platform.samePath(i.path, path)).firstOrNull;

  void select(int index) {
    _chosen = installs![index];
    _refusal = null;
    changed();
  }

  /// Choose a different folder: the pick joins the list as its own card, selected, or selects the card it already has.
  Future<void> chooseFolder(String title) async {
    final install = await _pickHere(() async {
      final picked = await _pickInsideSandbox(_seams, title);
      return picked == null ? null : _seams.describeChosen(picked);
    });
    if (install == null) return;
    final listed = _at(install.path, [...?_found, ..._picked]);
    if (listed == null) _picked.add(install);
    _chosen = listed ?? install;
    changed();
  }
}

/// Set up launching's answers, kept by the setup so Back keeps them (`docs/first-run.md` §4). What it finds is looked
/// for again when the ZZMI folder changes; what the user picked stays.
class LaunchModel extends _StepModel {
  LaunchModel(this._seams);

  final FirstRunSeams _seams;
  String? _zzmi;

  // The launcher.
  bool _launcherRead = false;
  String? _launcherBeside;
  String? _launcherPicked;

  // Proton.
  ProtonChoices? _choices;
  final List<WineRunner> _picked = [];
  String? _runner;
  WineRunner? _kept;
  bool othersOpen = false;

  // umu-launcher.
  bool _umuRead = false;
  String? _umuRun;
  bool _useUmu = true;

  // The prefix.
  List<String>? _prefixes;
  PrefixSuggestion? _suggestion;
  String? _prefixPicked;
  WinePrefixLayout? _layout;
  String? _layoutOf;

  /// The arguments as typed; stored only when they differ from the default.
  final TextEditingController arguments = TextEditingController(text: AppConstants.defaultLaunchArguments);
  bool argumentsOpen = false;

  bool get launcherRead => _launcherRead;
  String? get launcherBeside => _launcherBeside;
  String? get launcherPicked => _launcherPicked;
  String? get launcher => _launcherPicked ?? _launcherBeside;

  /// The Proton builds found, or null while the scan runs.
  ProtonChoices? get choices => _choices;

  /// The builds with a row above the fold: the newest of each family, an older or other one that was selected, which
  /// has its row under its family while [othersOpen], and any folder picked.
  List<WineRunner> get shownProtons => [...?_choices?.newest, if (!othersOpen) ?_kept, ..._picked];

  /// How many builds are folded away.
  int get hiddenProtons {
    final others = (_choices?.others ?? const []).fold(0, (count, group) => count + group.$2.length);
    return !othersOpen && _kept != null ? others - 1 : others;
  }

  bool isPicked(WineRunner runner) => _picked.contains(runner);
  String? get runner => _runner;

  bool get umuRead => _umuRead;
  bool get umuFound => _umuRun != null;

  /// What the switch shows: off and fixed while umu-run is missing.
  bool get useUmu => umuFound && _useUmu;

  /// Null until the suggestion is read.
  PrefixSuggestion? get suggestion => _suggestion;
  String? get prefixPicked => _prefixPicked;
  String? get prefix => _prefixPicked ?? _suggestion?.path;

  /// The layout of [prefix], or null while it is read.
  WinePrefixLayout? get layout => _layoutOf == prefix ? _layout : null;

  /// A build is selected, and the umu-run lookup and the prefix suggestion have answered, so what Continue keeps is
  /// what the step shows.
  bool get canContinue => _runner != null && _umuRead && _suggestion != null;

  /// Opens the step for [zzmi]: scans for Proton and umu-run the first time, and reads the launcher and the prefix
  /// whenever the ZZMI folder is another.
  Future<void> openFor(String zzmi) async {
    final first = _choices == null && !_scanning;
    final futures = <Future<void>>[
      if (first) scanProtons(),
      if (first) checkUmu(),
    ];
    if (zzmi != _zzmi) futures.add(_readFor(zzmi));
    await Future.wait(futures);
  }

  Future<void> _readFor(String zzmi) async {
    _zzmi = zzmi;
    _launcherRead = false;
    _launcherBeside = null;
    _suggestion = null;
    changed();
    String? beside;
    try {
      beside = await _seams.launcherBeside(zzmi);
    } catch (error, stack) {
      _log.warning('launcher beside zzmi not read', error: error, stack: stack);
    }
    if (_zzmi != zzmi) return;
    _launcherBeside = beside;
    _launcherRead = true;
    changed();
    PrefixSuggestion suggestion;
    try {
      final prefixes = _prefixes ??= await _seams.platform.findWinePrefixes();
      suggestion = await _seams.suggestPrefix(zzmi, prefixes);
    } catch (error, stack) {
      // No suggestion asks the user to choose the prefix, as finding none does.
      _log.warning('wine prefix not suggested', error: error, stack: stack);
      suggestion = PrefixSuggestion.none;
    }
    if (_zzmi != zzmi) return;
    _suggestion = suggestion;
    changed();
    await _readLayout();
  }

  bool _scanning = false;

  /// Looks for Proton builds, which Check again does again. Wine builds are left out: a Wine setup is chosen in
  /// Settings. A scan that fails finds none, which shows No Proton found with Check again.
  Future<void> scanProtons() async {
    _scanning = true;
    _choices = null;
    _kept = null;
    changed();
    List<WineRunner> found;
    try {
      found = await _seams.platform.findWineRunners();
    } catch (error, stack) {
      _log.warning('proton scan failed', error: error, stack: stack);
      found = const [];
    }
    _scanning = false;
    final choices = _choices = ProtonChoices.of(found);
    if (![...choices.all, ..._picked].any((r) => r.path == _runner)) {
      _runner = (choices.newest.firstOrNull ?? _picked.firstOrNull)?.path;
    }
    changed();
  }

  Future<void> checkUmu() async {
    try {
      _umuRun = await _seams.platform.findUmuRun();
    } catch (error, stack) {
      // Read as missing, which offers Check again.
      _log.warning('umu-run lookup failed', error: error, stack: stack);
      _umuRun = null;
    }
    _umuRead = true;
    changed();
  }

  void selectRunner(String path) {
    _runner = path;
    for (final (_, builds) in _choices?.others ?? const <(ProtonFamily?, List<WineRunner>)>[]) {
      _kept = builds.where((r) => r.path == path).firstOrNull ?? _kept;
    }
    changed();
  }

  /// "Choose a Proton folder instead": a folder holding a `proton` file joins the list, selected. Returns a picked
  /// folder that holds none, and null otherwise.
  Future<String?> chooseProtonFolder(String title) async {
    final visit = _visit;
    final folder = await _pickHere(() => _seams.pickFolder(title));
    if (folder == null) return null;
    final holds = await _seams.holdsProton(folder);
    if (visit != _visit || _disposed) return null;
    if (!holds) return folder;
    final path = p.join(folder, 'proton');
    if (![...?_choices?.all, ..._picked].any((r) => r.path == path)) {
      _picked.add(WineRunner(path: path, name: p.basename(folder), kind: WineRunnerKind.proton, source: WineRunnerSource.system));
    }
    selectRunner(path);
    return null;
  }

  void setUseUmu(bool value) {
    _useUmu = value;
    changed();
  }

  Future<void> pickLauncher(BuildContext context) async {
    final picked = await _pickHere(() => _seams.pickLaunchFile(context, LaunchSetting.target));
    if (picked == null) return;
    _launcherPicked = picked;
    changed();
  }

  Future<void> pickPrefix(String title) async {
    final picked = await _pickHere(() => _seams.pickFolder(title));
    if (picked == null) return;
    _prefixPicked = p.normalize(picked);
    changed();
    await _readLayout();
  }

  Future<void> _readLayout() async {
    final shown = prefix;
    if (shown == null) return;
    final layout = await _seams.prefixLayout(shown);
    if (prefix != shown) return;
    _layout = layout;
    _layoutOf = shown;
    changed();
  }

  void toggleOthers() {
    othersOpen = !othersOpen;
    changed();
  }

  void toggleArguments() {
    argumentsOpen = !argumentsOpen;
    changed();
  }

  /// What Continue keeps. Only call it while a build is selected.
  LaunchAnswers answers() => LaunchAnswers(
    launchTarget: _launcherPicked,
    runner: _runner!,
    useUmu: useUmu,
    prefix: prefix,
    arguments: arguments.text == AppConstants.defaultLaunchArguments ? null : arguments.text,
  );

  @override
  void dispose() {
    arguments.dispose();
    super.dispose();
  }
}

/// One folder on the library step: the suggested one or one the user chose, and what was read about it.
class LibraryChoice {
  LibraryChoice(this.path, {this.suggested = false});

  final String path;
  final bool suggested;

  /// Whether [contents] has been read; null contents once read means it isn't a folder yet.
  bool read = false;
  LibraryFolderContents? contents;

  /// The size of a library from an earlier install, once measured.
  int? bytes;

  /// How it overlaps ZZMI's Mods folder, or null when it doesn't.
  LibraryOverlap? overlap;

  bool get isEarlierLibrary => contents?.isEarlierLibrary ?? false;
}

/// Pick a library folder's answers, kept by the setup so Back keeps them (`docs/first-run.md` §5). The overlap with
/// ZZMI's Mods folder is read again when the ZZMI folder changes.
class LibraryModel extends _StepModel with _FencedPick {
  LibraryModel(this._seams);

  final FirstRunSeams _seams;
  final List<LibraryChoice> _choices = [];
  LibraryChoice? _chosen;
  bool _opened = false;
  String? _zzmi;
  DriveSpace? _space;
  String? _spaceOf;

  /// The cards, the suggested folder first, then the folders chosen.
  List<LibraryChoice> get choices => List.unmodifiable(_choices);
  LibraryChoice? get chosen => _chosen;
  LibraryChoice? get suggested => _choices.where((c) => c.suggested).firstOrNull;

  /// The free space of the selected folder's drive, once read.
  DriveSpace? get space => _spaceOf != null && _spaceOf == _chosen?.path ? _space : null;

  bool get canContinue => _chosen != null && _chosen!.overlap == null;

  /// Opens the step for [zzmi]: suggests a folder the first time, reads every card's overlap whenever the ZZMI
  /// folder is another, and on a return reads again what each folder holds, since an earlier Continue may have made
  /// one.
  Future<void> openFor(String zzmi) async {
    final futures = <Future<void>>[];
    if (zzmi != _zzmi) {
      _zzmi = zzmi;
      futures.addAll(_choices.map(_readOverlap));
    }
    if (!_opened) {
      _opened = true;
      futures.add(_suggest());
    } else {
      futures.addAll(_choices.map(_describe));
    }
    await Future.wait(futures);
  }

  /// The home folder's suggestion, or in a development build the sandbox's library, so nothing outside it is read.
  Future<void> _suggest() async {
    final String folder;
    if (DevSandbox.isActive) {
      folder = DevSandbox.libraryPath;
    } else {
      final home = _seams.platform.homeDirectoryPath;
      if (home == null || home.isEmpty) return;
      folder = await _seams.suggestLibrary(home);
    }
    final choice = LibraryChoice(folder, suggested: true);
    _choices.insert(0, choice);
    _chosen ??= choice;
    changed();
    await Future.wait([_describe(choice), _readOverlap(choice), _readSpace()]);
  }

  void select(LibraryChoice choice) {
    _chosen = choice;
    _refusal = null;
    changed();
    _readSpace();
  }

  /// Choose a different folder: the pick joins the list as its own card, selected, or selects the card it already has.
  Future<void> chooseFolder(String title) async {
    final picked = await _pickInsideSandbox(_seams, title);
    if (picked == null) return;
    final path = p.normalize(picked);
    final existing = _choices.where((c) => _seams.platform.samePath(c.path, path)).firstOrNull;
    if (existing != null) {
      select(existing);
      return;
    }
    final choice = LibraryChoice(path);
    _choices.add(choice);
    _chosen = choice;
    changed();
    await Future.wait([_describe(choice), _readOverlap(choice), _readSpace()]);
  }

  Future<void> _describe(LibraryChoice choice) async {
    choice.contents = await _seams.readLibrary(choice.path);
    choice.read = true;
    changed();
    if (!choice.isEarlierLibrary || choice.bytes != null) return;
    choice.bytes = await _seams.measureFolder(choice.path);
    changed();
  }

  Future<void> _readOverlap(LibraryChoice choice) async {
    final zzmi = _zzmi;
    if (zzmi == null) return;
    final overlap = await _seams.overlap(choice.path, zzmi);
    if (zzmi != _zzmi) return;
    choice.overlap = overlap;
    changed();
  }

  Future<void> _readSpace() async {
    final path = _chosen?.path;
    if (path == null) return;
    final space = await _seams.platform.driveSpaceOf(path);
    if (_chosen?.path != path) return;
    _space = space;
    _spaceOf = path;
    changed();
  }
}

/// Where Bring in mods is. [listFailed]: the Mods folder couldn't be listed.
enum BringInPhase { listing, listFailed, picking, moving, done }

/// The mods of one character on Bring in mods, or of none for [characterId] null ("Not sure whose").
class BringInGroup {
  const BringInGroup(this.characterId, this.candidates);

  final String? characterId;
  final List<BringInCandidate> candidates;
}

/// Bring in mods you already have (`docs/first-run.md` §6): the folders found, which are ticked, their sizes as they
/// are measured, and the moves.
class BringInModel extends _StepModel {
  BringInModel(this._source);

  final BringInSource _source;
  BringInPhase _phase = BringInPhase.listing;
  List<BringInGroup> _groups = const [];
  final Set<String> _unticked = {};
  final Map<String, int> _sizes = {};
  StreamSubscription<(BringInCandidate, int)>? _measuring;

  List<BringInCandidate> _moving = const [];
  int _done = 0;
  BringInCandidate? _current;
  final Map<String, BringInOutcome> _outcomes = {};
  bool _stop = false;
  List<BringInOutcome> _result = const [];

  BringInPhase get phase => _phase;

  /// The folders found, by character, characters in name order and "Not sure whose" last.
  List<BringInGroup> get groups => _groups;
  List<BringInCandidate> get candidates => [for (final group in _groups) ...group.candidates];

  bool isTicked(BringInCandidate candidate) => !_unticked.contains(candidate.path);
  int get pickedCount => candidates.where(isTicked).length;
  bool get allTicked => candidates.every(isTicked);

  /// A folder's size in bytes, or null until it is measured.
  int? sizeOf(BringInCandidate candidate) => _sizes[candidate.path];

  /// The size of the ticked folders, or null until every one of them is measured.
  int? get pickedBytes {
    var total = 0;
    for (final candidate in candidates.where(isTicked)) {
      final size = _sizes[candidate.path];
      if (size == null) return null;
      total += size;
    }
    return total;
  }

  /// The folders being moved, in order.
  List<BringInCandidate> get moving => _moving;
  int get done => _done;
  BringInCandidate? get current => _current;
  BringInOutcome? outcomeOf(BringInCandidate candidate) => _outcomes[candidate.path];
  bool get stopping => _stop;

  /// Every folder's outcome once the moves are over, in the order they were moved.
  List<BringInOutcome> get result => _result;

  /// Which listing is the newest; an older one's answer is dropped.
  int _listing = 0;

  bool get _started => _phase == BringInPhase.moving || _phase == BringInPhase.done;

  /// Lists the Mods folder each time the step opens before the moves, keeping what was unticked and measured. The
  /// step shows the listing until it answers, so an earlier list, perhaps of another ZZMI folder, can't be brought
  /// in meanwhile. A list that answers after the moves began, after a newer list, or once the setup closed changes
  /// nothing.
  Future<void> open() async {
    if (_started) return;
    final listing = ++_listing;
    if (_phase != BringInPhase.listing) {
      _phase = BringInPhase.listing;
      changed();
    }
    bool stale() => listing != _listing || _started || _disposed;
    final List<BringInCandidate> found;
    try {
      found = await _source.list();
    } catch (error, stack) {
      _log.warning('mods folder not listed', error: error, stack: stack);
      if (stale()) return;
      _phase = BringInPhase.listFailed;
      changed();
      return;
    }
    if (stale()) return;
    _groups = _group(found);
    _phase = BringInPhase.picking;
    changed();
    _measure();
  }

  static List<BringInGroup> _group(List<BringInCandidate> found) {
    final byCharacter = <String?, List<BringInCandidate>>{};
    for (final candidate in found) {
      byCharacter.putIfAbsent(candidate.character?.characterId, () => []).add(candidate);
    }
    String name(String id) => characterById(id)?.fullName ?? id;
    final ids = byCharacter.keys.whereType<String>().toList()
      ..sort((a, b) => name(a).toLowerCase().compareTo(name(b).toLowerCase()));
    return [
      for (final id in ids) BringInGroup(id, byCharacter[id]!),
      if (byCharacter[null] case final unknown?) BringInGroup(null, unknown),
    ];
  }

  /// Measures the folders not measured yet, one at a time, after the list shows.
  void _measure() {
    _measuring?.cancel();
    final missing = [for (final candidate in candidates) if (!_sizes.containsKey(candidate.path)) candidate];
    if (missing.isEmpty) return;
    _measuring = _source.measure(missing).listen((measured) {
      _sizes[measured.$1.path] = measured.$2;
      changed();
    });
  }

  void toggle(BringInCandidate candidate) {
    if (!_unticked.remove(candidate.path)) _unticked.add(candidate.path);
    changed();
  }

  /// Tick all, or Untick all while every folder is ticked.
  void toggleAll() {
    if (allTicked) {
      _unticked.addAll(candidates.map((c) => c.path));
    } else {
      _unticked.clear();
    }
    changed();
  }

  /// Moves the ticked folders, group by group, until they are done or Stop. Runs only from the newest list, and
  /// only once.
  Future<void> bringIn() async {
    if (_phase != BringInPhase.picking) return;
    // A folder is not measured while it moves.
    unawaited(_measuring?.cancel());
    _measuring = null;
    final picked = candidates.where(isTicked).toList();
    _moving = picked;
    _done = 0;
    _stop = false;
    _phase = BringInPhase.moving;
    changed();
    try {
      _result = await _source.bringIn(
        picked,
        onStart: (done, total, candidate) {
          _done = done;
          _current = candidate;
          changed();
        },
        onProgress: (done, total, outcome) {
          _done = done;
          _outcomes[outcome.candidate.path] = outcome;
          changed();
        },
        shouldStop: () => _stop,
      );
    } catch (error, stack) {
      _log.warning('bringing in mods stopped', error: error, stack: stack);
      _result = [
        for (final candidate in picked)
          _outcomes[candidate.path] ??
              BringInOutcome(candidate, BringInStatus.notMoved, failure: BringInFailure.failed, error: error),
      ];
    }
    _current = null;
    _phase = BringInPhase.done;
    changed();
  }

  /// Stop after this one: the folder being moved finishes, and no more are.
  void stop() {
    _stop = true;
    changed();
  }

  @override
  void dispose() {
    _measuring?.cancel();
    super.dispose();
  }
}
