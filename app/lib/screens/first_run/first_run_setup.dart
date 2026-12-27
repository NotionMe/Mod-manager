import 'dart:io';

import '../../services/api_service.dart';
import '../shell/launch_game.dart';

/// What Set up launching keeps (`docs/first-run.md` §4). Each field is a setting of Settings › Launching, and null is
/// that setting's default.
class LaunchAnswers {
  const LaunchAnswers({required this.runner, required this.useUmu, this.launchTarget, this.prefix, this.arguments});

  /// Every setting at its default: what Skip keeps, so a second Continue after Skip undoes what the first stored.
  static const LaunchAnswers defaults = LaunchAnswers(runner: null, useUmu: true);

  /// A launcher the user picked, stored as `launch_target`; null for the one beside ZZMI.
  final String? launchTarget;

  /// The Proton build's `proton` file.
  final String? runner;

  final bool useUmu;

  /// The Wine prefix, or null when none is suggested or picked.
  final String? prefix;

  /// Arguments the user edited; null when they were left at the default, so the default keeps following the app.
  final String? arguments;
}

/// Everything first run writes at the library step's Continue.
class FirstRunSetup {
  const FirstRunSetup({required this.language, required this.zzmiPath, required this.libraryPath, this.launch});

  final String language;
  final String zzmiPath;
  final String libraryPath;

  /// Null where the game isn't started through Wine; [LaunchAnswers.defaults] when Set up launching was skipped.
  final LaunchAnswers? launch;
}

/// The writes [writeFirstRunSetup] makes. Production is [FirstRunWriters.production]; a test passes its own, since
/// `ApiService` writes the developer's real `config.json`.
///
/// The settings' setters report a failed save only by a false they don't pass on, so a save that fails without
/// throwing isn't seen here.
class FirstRunWriters {
  const FirstRunWriters({
    required this.checkLibrary,
    required this.makeLibrary,
    required this.language,
    required this.paths,
    required this.launchSetting,
    required this.useUmu,
  });

  static const FirstRunWriters production = FirstRunWriters(
    checkLibrary: ApiService.refuseOverlappingLibrary,
    makeLibrary: _makeFolder,
    language: ApiService.setLanguage,
    paths: ApiService.setFirstRunPaths,
    launchSetting: writeLaunchSetting,
    useUmu: ApiService.setWineUseUmu,
  );

  /// Throws a [FolderRefused] when the library can't be used with the ZZMI folder, or a development build is given a folder outside its sandbox.
  final Future<void> Function(String library, String zzmi) checkLibrary;

  /// Makes the library folder when it doesn't exist.
  final Future<void> Function(String library) makeLibrary;

  final Future<void> Function(String language) language;

  /// Saves both paths, re-pointing no link (first run has no library before it), and without a second overlap check:
  /// [checkLibrary] made it.
  final Future<void> Function({required String modsPath, required String zzmiPath}) paths;

  final LaunchSettingWriter launchSetting;
  final Future<void> Function(bool useUmu) useUmu;
}

Future<void> _makeFolder(String folder) => Directory(folder).create(recursive: true);

/// The part of the setup a write failed in, which the error names.
enum FirstRunWritePart {
  /// Checking the library folder (a refusal is a [FolderRefused], not this), or making it.
  library,

  /// The ZZMI folder and the library.
  paths,

  language,

  /// The launching settings.
  launching,
}

/// A write of [part] that failed with [error]. Whatever came before [part] is saved.
class FirstRunWriteFailed implements Exception {
  const FirstRunWriteFailed(this.part, this.error);

  final FirstRunWritePart part;
  final Object error;

  @override
  String toString() => 'FirstRunWriteFailed(${part.name}): $error';
}

/// Writes [setup] in `docs/first-run.md` §1's order: the library is checked and made, then the ZZMI folder and the
/// library are saved, then the language, then the launching settings. Any save marks first run complete, so the
/// paths come first: a save that fails before them leaves first run to start again. Every launching setting is
/// written each time, its default included, so the settings end as the step was left.
///
/// Throws a [FolderRefused] when the library or the ZZMI folder is refused, and [FirstRunWriteFailed] for any other failure.
Future<void> writeFirstRunSetup(FirstRunSetup setup, FirstRunWriters writers) async {
  await _write(FirstRunWritePart.library, () async {
    await writers.checkLibrary(setup.libraryPath, setup.zzmiPath);
    await writers.makeLibrary(setup.libraryPath);
  });
  await _write(FirstRunWritePart.paths, () => writers.paths(modsPath: setup.libraryPath, zzmiPath: setup.zzmiPath));
  await _write(FirstRunWritePart.language, () => writers.language(setup.language));

  final launch = setup.launch;
  if (launch == null) return;
  await _write(FirstRunWritePart.launching, () async {
    await writers.launchSetting(LaunchSetting.target, launch.launchTarget);
    await writers.launchSetting(LaunchSetting.arguments, launch.arguments);
    await writers.launchSetting(LaunchSetting.runner, launch.runner);
    await writers.useUmu(launch.useUmu);
    await writers.launchSetting(LaunchSetting.prefix, launch.prefix);
  });
}

Future<void> _write(FirstRunWritePart part, Future<void> Function() write) async {
  try {
    await write();
  } on FolderRefused {
    rethrow;
  } catch (error) {
    throw FirstRunWriteFailed(part, error);
  }
}
