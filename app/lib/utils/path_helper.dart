import 'dart:io';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as path;

import '../core/constants.dart';
import '../services/log/log_rotation.dart' show launchLogName;
import 'dev_sandbox.dart';

/// Helper class to get correct paths for assets depending on the environment
class PathHelper {
  static String? _modImagesPath;
  static String? _appDataPath;

  /// Points the app-data folder, and the legacy images under it, at [directory], so a test that scans a library
  /// cannot reach the developer's real `<appData>/mod_images`, which a scan sweeps.
  @visibleForTesting
  static void useAppDataForTests(String directory) {
    _appDataPath = directory;
    _modImagesPath = path.join(directory, 'mod_images');
  }

  /// Forgets what [useAppDataForTests] set, so the next ask works the real location out again.
  @visibleForTesting
  static void resetForTests() {
    _appDataPath = null;
    _modImagesPath = null;
  }

  /// The app-data folder: [appDataPathFor] for this build and this machine, unless [useAppDataForTests] set one.
  static String getAppDataPath() => _appDataPath ??=
      appDataPathFor(dev: DevSandbox.isActive, windows: Platform.isWindows, env: Platform.environment);

  /// Moves the app data 2.x kept in `zzz-mod-manager` to the folder this version uses, or uses the old folder for this
  /// run when it can't be moved, so the app never starts as if it were new (`docs/migrations.md`).
  ///
  /// Called once, by `main`, before anything asks for [getAppDataPath]. It isn't part of that getter, so a test that
  /// asks for a path can't move the developer's own data. A development build has no old folder.
  ///
  /// Returns what stopped the move, for the log, which doesn't exist yet at that point.
  static Object? moveOldAppData() {
    if (DevSandbox.isActive) return null;
    try {
      final env = Platform.environment;
      final settled = settleAppData(
        current: appDataPathFor(dev: false, windows: Platform.isWindows, env: env),
        old: path.join(_dataHome(windows: Platform.isWindows, env: env), oldAppDataName),
      );
      _appDataPath = settled.path;
      return settled.error;
    } catch (e) {
      return e;
    }
  }

  /// What the app-data folder was called up to 2.2.2.
  static const String oldAppDataName = 'zzz-mod-manager';

  /// The app-data folder to use, once [old] has been moved to [current] where there is something to move.
  ///
  /// [current] is in use once it has a `config.json`, and [old] is then left alone. An empty or foreign folder of that
  /// name doesn't count.
  @visibleForTesting
  static ({String path, Object? error}) settleAppData({required String current, required String old}) {
    if (File(path.join(current, AppConstants.configFileName)).existsSync() || !Directory(old).existsSync()) {
      return (path: current, error: null);
    }
    try {
      Directory(old).renameSync(current);
      return (path: current, error: null);
    } on FileSystemException catch (e) {
      return (path: old, error: e);
    }
  }

  /// Where a development build keeps everything: `$XDG_DATA_HOME/zenith-dev` (default `~/.local/share/zenith-dev`)
  /// on Linux, `%APPDATA%\zenith-dev` on Windows. Ask `DevSandbox.rootPath`, which a test can move.
  static String getDevSandboxPath() => _devSandboxPathFor(windows: Platform.isWindows, env: Platform.environment);

  /// The app-data folder a build of this kind would use with [env] as its environment.
  ///
  ///   Release, Linux:     `$XDG_DATA_HOME/zenith`, default `~/.local/share/zenith`
  ///   Release, Windows:   `%APPDATA%\zenith`
  ///   Development:        `<sandbox root>/app-data`, the root as in [getDevSandboxPath]
  @visibleForTesting
  static String appDataPathFor({required bool dev, required bool windows, required Map<String, String> env}) {
    final context = windows ? path.windows : path.posix;
    return dev
        ? context.join(_devSandboxPathFor(windows: windows, env: env), 'app-data')
        : context.join(_dataHome(windows: windows, env: env), 'zenith');
  }

  /// An empty `XDG_DATA_HOME` counts as unset here, as it does in `tools/dev-setup.sh`, so the root is never a
  /// relative folder inside the checkout.
  static String _devSandboxPathFor({required bool windows, required Map<String, String> env}) {
    final dataHomeEnv = env['XDG_DATA_HOME'] == '' ? ({...env}..remove('XDG_DATA_HOME')) : env;
    return (windows ? path.windows : path.posix).join(_dataHome(windows: windows, env: dataHomeEnv), 'zenith-dev');
  }

  /// The folder per-user app data goes in: `%APPDATA%` on Windows, the XDG data home on Linux.
  static String _dataHome({required bool windows, required Map<String, String> env}) {
    if (windows) {
      final appData = env['APPDATA'];
      if (appData != null) return appData;
      final userProfile = env['USERPROFILE'];
      if (userProfile == null) throw Exception('Cannot find Windows user directory');
      return path.windows.join(userProfile, 'AppData', 'Roaming');
    }
    final homeDir = env['HOME'];
    if (homeDir == null) throw Exception('Cannot find Linux home directory');
    return env['XDG_DATA_HOME'] ?? path.posix.join(homeDir, '.local', 'share');
  }

  /// **Legacy**, and read by exactly one thing: the migration that pulls a
  /// pre-sidecar image into the mod folder it belongs to
  /// (`ModMetadataRepository.loadOrMigrate`). Never written to.
  ///
  ///   Windows:      `%APPDATA%\zenith\mod_images`
  ///   Linux:        `~/.local/share/zenith/mod_images`
  ///   Development:  `<sandbox root>/app-data/mod_images`
  ///
  /// The directory empties itself as mods migrate — the source is deleted once
  /// the sidecar naming the copy is written, and `sweepLegacyImages` clears
  /// what no mod can reach. Nothing recreates it.
  static String getModImagesPath() {
    if (_modImagesPath != null) {
      return _modImagesPath!;
    }

    try {
      _modImagesPath = path.join(getAppDataPath(), 'mod_images');
    } catch (e) {
      // Fallback for development (relative to current directory)
      final possiblePaths = [
        path.join(Directory.current.path, '..', 'assets', 'mod_images'),
        path.join(Directory.current.path, 'assets', 'mod_images'),
        path.join(Directory.current.path, '..', '..', 'assets', 'mod_images'),
      ];

      for (final possiblePath in possiblePaths) {
        final dir = Directory(possiblePath);
        if (dir.existsSync()) {
          _modImagesPath = possiblePath;
          return _modImagesPath!;
        }
      }
      
      // Last resort fallback
      _modImagesPath = path.join(Directory.current.path, '..', 'assets', 'mod_images');
    }

    return _modImagesPath!;
  }

  /// Where downloaded mod archives land.
  ///
  ///   Windows:      `%APPDATA%\zenith\downloads`
  ///   Linux:        `~/.local/share/zenith/downloads`
  ///   Development:  `<sandbox root>/app-data/downloads`
  ///
  /// Every incoming archive goes here regardless of how it arrived, and is
  /// deleted once it has been extracted successfully — the archive is a
  /// throwaway intermediate, not something the user is meant to manage. Not
  /// user-configurable; add a config key only if it's actually asked for.
  static String getDownloadsPath() => path.join(getAppDataPath(), 'downloads');

  /// Where this run's log file is written, alongside the last six.
  ///
  ///   Windows:      `%APPDATA%\zenith\logs`
  ///   Linux:        `~/.local/share/zenith/logs`
  ///   Development:  `<sandbox root>/app-data/logs`
  ///
  /// A directory of its own rather than a single file beside `config.json`,
  /// because the user is invited to open it: "the log from the run where it
  /// broke" has to be one file they can pick out and attach, and the folder is
  /// what the Settings button opens.
  static String getLogsPath() => path.join(getAppDataPath(), 'logs');

  /// What the last Launch game printed. See `docs/launch-game.md`.
  static String getLaunchLogPath() => path.join(getLogsPath(), launchLogName);

  /// Ensure the downloads directory exists.
  static Future<void> ensureDownloadsDirectoryExists() async {
    final dir = Directory(getDownloadsPath());
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
  }

  /// Reset cached paths (useful for testing)
  static void resetCache() {
    _modImagesPath = null;
    _appDataPath = null;
  }
}
