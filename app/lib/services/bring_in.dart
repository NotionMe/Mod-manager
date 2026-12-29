/// The types of first run's Bring in mods you already have (`docs/first-run.md` §6). The moves themselves are
/// `ModManagerService.bringInMods`.
library;

import '../utils/directory_size.dart';
import '../utils/zzz_characters.dart';
import 'import_review.dart' show forbiddenModNameCharacter, isInvalidModName;
import 'windows_names.dart';
import 'platform_service.dart' show FolderMoveFailure, isTemporaryLinkName;
import 'shader_fixes/zzmi_layout.dart' show isSkippedByZzmi;

/// A real folder in ZZMI's Mods folder that can be brought into the library.
class BringInCandidate {
  const BringInCandidate({required this.name, required this.path, required this.isOff, this.character});

  /// The folder's name in the Mods folder.
  final String name;
  final String path;

  /// Whether its name starts with `DISABLED` in any case, which ZZMI doesn't load.
  final bool isOff;

  /// The character an import would file it under, from its name in the library.
  final CharacterDetection? character;

  /// The name it takes in the library before a clash with a name already there is resolved.
  String get libraryName => libraryNameFor(name);
}

/// What happened to one folder.
enum BringInStatus {
  /// Moved, and on again under its library name.
  movedOn,

  /// Moved, and off as it was.
  movedOff,

  /// Moved, but turning it on was refused or failed: it is in the library, off.
  enableRefused,

  /// Still in the Mods folder: moving it failed.
  notMoved,

  /// Still in the Mods folder: Stop, or closing the app, came before it.
  notStarted,
}

/// Why a folder stayed in the Mods folder.
enum BringInFailure {
  /// A file in it is in use, such as by the running game on Windows.
  inUse,

  /// The system refused to move it.
  denied,

  /// The library's drive hasn't room for a copy.
  noSpace,

  /// It holds links, which a copy to another drive can't make again.
  holdsLinks,

  /// It is gone from the Mods folder, or is no longer a real folder.
  gone,

  /// The copy to another drive failed; it was removed.
  copyFailed,

  /// The original couldn't be set aside and the copy couldn't be removed: the mod is still in the Mods folder, and a
  /// copy of it, off, is in the library under [BringInOutcome.libraryName].
  copyLeft,

  /// Anything else.
  failed,
}

/// Why a moved folder is off when it was on.
enum BringInEnableRefusal {
  /// Its shader files would replace files the app did not place (`ShaderPlacementRefused`).
  shaderFiles,

  /// Its link leads to a network folder and only a symlink can, which the system refused (`NetworkLinkRefused`).
  networkLink,

  /// The link could not be made.
  linkFailed,

  /// Anything else went wrong while turning it on.
  failed,
}

/// The result for one folder, in the order the folders were given.
class BringInOutcome {
  const BringInOutcome(
    this.candidate,
    this.status, {
    this.libraryName,
    this.failure,
    this.enableRefusal,
    this.error,
  });

  final BringInCandidate candidate;
  final BringInStatus status;

  /// The folder's name in the library, when [moved] or when a copy was left there ([BringInFailure.copyLeft]).
  final String? libraryName;

  /// For [BringInStatus.notMoved].
  final BringInFailure? failure;

  /// For [BringInStatus.enableRefused].
  final BringInEnableRefusal? enableRefusal;

  /// The exception behind a failure or a refusal, when there is one: a `ShaderPlacementRefused` says which files.
  final Object? error;

  /// Whether the folder is in the library now.
  bool get moved =>
      status == BringInStatus.movedOn || status == BringInStatus.movedOff || status == BringInStatus.enableRefused;
}

/// Called before each folder is moved, with how many are done out of [total].
typedef BringInStarted = void Function(int done, int total, BringInCandidate candidate);

/// Called after each folder, with how many are done out of [total].
typedef BringInProgress = void Function(int done, int total, BringInOutcome outcome);

final RegExp _disabledPrefix = RegExp(r'^disabled[\s._-]*', caseSensitive: false);
final RegExp _hiddenStart = RegExp(r'^[\s._]+');
final RegExp _dotEnd = RegExp(r'[\s.]+$');

/// The name a Mods folder entry named [name] takes in the library: a name the library shows and ZZMI loads. Leading
/// `DISABLED`s go, each with the spaces, dots, `_` and `-` after it; characters a mod name can't have become spaces,
/// and leading dots and `__`, which hide a folder from the library, go, as do dots at the end. A name Windows keeps for
/// a device gets a `_` in front. `Mod` when nothing is left.
String libraryNameFor(String name) {
  var clean = name.trim();
  while (isSkippedByZzmi(clean) || isInvalidModName(clean)) {
    clean = clean
        .replaceFirst(_disabledPrefix, '')
        .replaceAll(forbiddenModNameCharacter, ' ')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .replaceFirst(_hiddenStart, '')
        .replaceFirst(_dotEnd, '')
        .trim();
    if (isWindowsDeviceName(clean)) clean = '_$clean';
  }
  return clean.isEmpty ? 'Mod' : clean;
}

/// The start of the hidden name a copy to another drive is made under in the library before it is renamed into place.
const String bringInCopyPrefix = '.zenith-bringing-in.';

/// How many numbers a clash tries before the folder is left where it is.
const int bringInNameLimit = 1000;

/// Whether a Mods folder entry named [name] is listed at all: not hidden and not one of the app's own leftovers.
bool isBringInName(String name) => !name.startsWith('.') && !isTemporaryLinkName(name);

/// How [failure], a rename's, is reported.
BringInFailure bringInFailureOf(FolderMoveFailure failure) => switch (failure) {
      FolderMoveFailure.inUse => BringInFailure.inUse,
      FolderMoveFailure.denied => BringInFailure.denied,
      FolderMoveFailure.gone => BringInFailure.gone,
      FolderMoveFailure.crossDevice || FolderMoveFailure.other => BringInFailure.failed,
    };

/// The size in bytes of each of [candidates], in their order, each as soon as it is measured: the shared walk of
/// `directory_size.dart`, one folder at a time off this isolate. A folder that can't be read whole gives the bytes
/// that could be read.
Stream<(BringInCandidate, int)> measureBringInCandidates(List<BringInCandidate> candidates) async* {
  for (final candidate in candidates) {
    yield (candidate, (await measureDirectory(candidate.path)).bytes);
  }
}
