import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode, visibleForTesting;
import 'package:path/path.dart' as p;

import 'path_helper.dart';

/// The sandbox every non-release build runs in, so that development can't reach the user's own app data, library or
/// XXMI. The root holds `app-data/`, `library/` and `XXMI/`; release builds never use it.
class DevSandbox {
  static bool? _activeOverride;
  static String? _rootOverride;

  /// Whether this is a development build, which is any build but a release one. The only place that question is
  /// answered.
  static bool get isActive => _activeOverride ?? !kReleaseMode;

  /// Makes [isActive] answer [active], and moves the root to [root] when one is given.
  @visibleForTesting
  static void overrideForTests({required bool active, String? root}) {
    _activeOverride = active;
    _rootOverride = root;
  }

  /// Forgets what [overrideForTests] set.
  @visibleForTesting
  static void resetForTests() {
    _activeOverride = null;
    _rootOverride = null;
  }

  static String get rootPath => _rootOverride ?? PathHelper.getDevSandboxPath();

  static String get libraryPath => p.join(rootPath, 'library');

  static String get xxmiPath => p.join(rootPath, 'XXMI');

  /// Whether [path] is the root or inside it once symlinks are followed, on both sides.
  ///
  /// A path that doesn't exist yet is judged by its nearest existing ancestor, so a library folder first run is about
  /// to make passes.
  static Future<bool> contains(String path) async {
    final resolvedPath = await _resolve(p.absolute(path));
    final resolvedRoot = await _resolve(p.absolute(rootPath));
    if (resolvedPath == null || resolvedRoot == null) return false;
    return isWithinRoot(resolvedPath, resolvedRoot, p.context);
  }

  /// Makes `app-data/`, `library/` and `XXMI/` under the root where they are missing. Anything already there stays.
  static Future<void> ensureLayout() async {
    for (final folder in ['app-data', 'library', 'XXMI']) {
      await Directory(p.join(rootPath, folder)).create(recursive: true);
    }
  }

  /// [path] with every symlink the OS would follow resolved: the nearest existing ancestor through the OS, the rest
  /// appended. A broken link is followed by hand, since the OS can't, and a drive that comes back would make it live.
  /// Null when links loop.
  static Future<String?> _resolve(String path, [int depth = 0]) async {
    if (depth > 40) return null;
    var existing = path;
    final rest = <String>[];
    while (await FileSystemEntity.type(existing, followLinks: false) == FileSystemEntityType.notFound) {
      final parent = p.dirname(existing);
      if (parent == existing) return p.normalize(path);
      rest.insert(0, p.basename(existing));
      existing = parent;
    }

    final String resolved;
    if (await FileSystemEntity.type(existing) != FileSystemEntityType.notFound) {
      resolved = await File(existing).resolveSymbolicLinks();
    } else {
      final target = await Link(existing).target();
      final next = await _resolve(p.join(p.dirname(existing), target), depth + 1);
      if (next == null) return null;
      resolved = next;
    }
    final joined = p.normalize(p.joinAll([resolved, ...rest]));
    // A `..` in the missing tail was collapsed by text, so what it lands on can itself be a link.
    return rest.contains('..') ? _resolve(joined, depth + 1) : joined;
  }
}

/// Whether [resolvedPath] is [resolvedRoot] or below it. Both must already be absolute with symlinks resolved.
/// Case-folded under Windows, whose filesystem doesn't tell case apart.
bool isWithinRoot(String resolvedPath, String resolvedRoot, p.Context context) {
  var path = resolvedPath;
  var root = resolvedRoot;
  if (context.style == p.Style.windows) {
    path = path.toLowerCase();
    root = root.toLowerCase();
  }
  return context.equals(root, path) || context.isWithin(root, path);
}
