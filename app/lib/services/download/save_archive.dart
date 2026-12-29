import 'dart:io';

import 'package:path/path.dart' as p;

import 'download_paths.dart';

/// Moves the finished download [archive] into [folder] as [name], for the user to keep, and returns it there.
///
/// Never overwrites: a [name] already taken becomes `name (2).rar`, as a browser does it ([DownloadPaths.resolveCollision]).
/// The folder is made when it is missing. Another disk can't be renamed onto, so the file is copied there under a
/// `.part` name and takes its own once it is whole.
///
/// Throws a [FileSystemException] when the folder can't be written to or has no room, with [archive] left where it was.
Future<File> saveArchiveTo(File archive, String folder, {required String name}) async {
  final directory = Directory(folder);
  await directory.create(recursive: true);
  final paths = DownloadPaths(directory);
  final target = await paths.resolveCollision(name);
  try {
    return await archive.rename(target.path);
  } on FileSystemException {
    // Copied below: a rename across disks is refused on both platforms.
  }

  final part = await paths.resolveCollision('${p.basename(target.path)}${DownloadPaths.partSuffix}');
  try {
    await archive.copy(part.path);
    final saved = await part.rename(target.path);
    // The copy is whole, so a source that won't go is only a leftover, which the next launch's sweep takes.
    try {
      await archive.delete();
    } on FileSystemException catch (_) {}
    return saved;
  } catch (_) {
    try {
      if (await part.exists()) await part.delete();
    } on FileSystemException catch (_) {}
    rethrow;
  }
}

/// What the folder a file was saved in is called in a sentence: its own name, or the whole path for a drive's root.
String savedFolderName(String folder) {
  final name = p.basename(folder);
  return name.isEmpty ? folder : name;
}
