/// Where the files of an import or an update may not come from: the library itself, and the mod they go into.
library;

import 'dart:io';

import 'package:path/path.dart' as path;

import 'platform_service.dart';
import 'platform_service_factory.dart';

/// Whether [a] and [b] are one folder or one of them holds the other, by path or with links followed. False when they differ by path and one of them is gone or can't be read.
Future<bool> foldersOverlap(String a, String b, {PlatformService? platform}) async {
  final paths = platform ?? PlatformServiceFactory.getInstance();
  bool overlap(String a, String b) => _isInOrIs(a, b, paths) || _isInOrIs(b, a, paths);
  if (overlap(a, b)) return true;
  final real = await resolvedFolders(a, b);
  return real != null && overlap(real.$1, real.$2);
}

/// Whether [folder] is the library's own: it overlaps [library] ([foldersOverlap]), or one of its direct entries is a link into it, as in ZZMI's Mods folder.
///
/// False when the disk can't say. [folder] can still be a mod's own then, which the write into that mod refuses (`UpdateApplyFailure.sourceInMod`).
Future<bool> isFromLibrary(String folder, String library, {PlatformService? platform}) async {
  final paths = platform ?? PlatformServiceFactory.getInstance();
  if (await foldersOverlap(folder, library, platform: paths)) return true;
  try {
    await for (final entry in Directory(folder).list(followLinks: false)) {
      if (!await paths.isModLink(entry.path)) continue;
      final real = await resolvedFolders(entry.path, library);
      if (real != null && _isInOrIs(real.$1, real.$2, paths)) return true;
    }
  } on FileSystemException {
    return false;
  }
  return false;
}

/// `isWithin` follows the platform's own path style, so Windows compares without case as `samePath` does.
bool _isInOrIs(String folder, String root, PlatformService paths) =>
    paths.samePath(folder, root) || path.isWithin(root, folder);
