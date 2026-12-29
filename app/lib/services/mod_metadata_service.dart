import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as path;
import '../core/constants.dart';
import '../models/mod_metadata.dart';
import '../utils/replace_file.dart';
import 'cover_thumbnail.dart';
import 'log/logger.dart';
import 'platform_service.dart';
import 'platform_service_factory.dart';

final Logger _log = Logger('metadata');

/// The last queued read-then-write per folder, see [lockSidecar].
final Map<String, Future<void>> _sidecarQueue = {};

/// Runs [body] once every earlier [lockSidecar] call for [modFolder] has finished.
///
/// **Every read-then-write of a sidecar goes through this**, because the write puts back the whole file it read:
/// two writers that interleave (a check saving a page title while the user saves Edit info) leave only the later
/// one's changes. Per folder, so writes to different mods still run side by side. Not re-entrant: a body that locks
/// its own folder again never runs.
Future<T> lockSidecar<T>(String modFolder, Future<T> Function() body) {
  final key = path.normalize(modFolder);
  final result = (_sidecarQueue[key] ?? Future<void>.value()).then((_) => body());
  final done = result.then<void>((_) {}, onError: (Object _) {});
  _sidecarQueue[key] = done;
  unawaited(done.whenComplete(() {
    if (identical(_sidecarQueue[key], done)) _sidecarQueue.remove(key);
  }));
  return result;
}

/// What keeps a sidecar from being saved ([ModMetadataService.checkWritable]).
typedef SidecarBlocked = ({bool diskFull, FileSystemException error});

/// Reads and writes the per-mod metadata sidecar stored inside each mod folder
/// at `<mod>/.zenith/metadata.json`. All paths are based off the mod
/// folder so the metadata (and its images) travel with the mod.
class ModMetadataService {
  /// `<mod>/.zenith`
  String metadataDir(String modFolderPath) =>
      path.join(modFolderPath, AppConstants.modMetadataDirName);

  /// `<mod>/.zenith/metadata.json`
  String metadataFile(String modFolderPath) =>
      path.join(metadataDir(modFolderPath), AppConstants.modMetadataFileName);

  /// `<mod>/.zenith/images`
  String imagesDir(String modFolderPath) =>
      path.join(metadataDir(modFolderPath), AppConstants.modMetadataImagesDirName);

  /// `<mod>/.zenith/thumbnails` — the card-sized copy of each image
  /// in [imagesDir], under the same name. See `cover_thumbnail.dart`.
  String thumbnailsDir(String modFolderPath) => path.join(
        metadataDir(modFolderPath),
        AppConstants.modMetadataThumbnailsDirName,
      );

  Directory _oldDir(String modFolderPath) =>
      Directory(path.join(modFolderPath, AppConstants.oldModMetadataDirName));

  /// Whether this folder still has its data under the old name ([AppConstants.oldModMetadataDirName]). False for a
  /// folder that can't be opened, where `exists` throws: one such folder must not fail the scan of the whole library.
  Future<bool> hasOldDir(String modFolderPath) async {
    try {
      return await _oldDir(modFolderPath).exists();
    } on FileSystemException {
      return false;
    }
  }

  /// Gives a mod's data its current name: `.zzz-mod-manager/` becomes `.zenith/`. Whether the folder is ready to be
  /// written, which it isn't when the rename is refused.
  ///
  /// One rename, so a stop halfway leaves the old folder or the new one, and never half of each. The image paths
  /// inside are [read]'s to translate. A folder that already has a sidecar under the new name keeps it, and its old
  /// folder is left as it is.
  Future<bool> adoptOldDir(String modFolderPath) async {
    try {
      await _adoptOldDirOrThrow(modFolderPath);
      return true;
    } catch (e) {
      _log.warning('could not rename a mod\'s data folder', error: e, fields: {'mod': modFolderPath});
      return false;
    }
  }

  Future<void> _adoptOldDirOrThrow(String modFolderPath) async {
    final old = _oldDir(modFolderPath);
    if (!await old.exists() || await Directory(metadataDir(modFolderPath)).exists()) return;
    await old.rename(metadataDir(modFolderPath));
    _log.info('renamed a mod\'s data folder', fields: {'mod': modFolderPath});
  }

  /// The sidecar as it is on disk, under either name, and the name of the folder it is in. Null when there is none.
  Future<({File file, String dirName})?> _sidecarOf(String modFolderPath) async {
    for (final dirName in [AppConstants.modMetadataDirName, AppConstants.oldModMetadataDirName]) {
      final file = File(path.join(modFolderPath, dirName, AppConstants.modMetadataFileName));
      if (await file.exists()) return (file: file, dirName: dirName);
    }
    return null;
  }

  /// Whether this folder has a sidecar at all, without parsing it.
  ///
  /// One that cannot be parsed counts too, although [read] answers null for it and the next scan replaces it.
  Future<bool> hasSidecar(String modFolderPath) async => await _sidecarOf(modFolderPath) != null;

  /// Reads the sidecar. Returns null if it doesn't exist or can't be parsed.
  ///
  /// One under the old name is read too, for a folder that can't be written and so can't be renamed. An imported
  /// image's path always names the folder the sidecar is in, whichever name was written.
  Future<ModMetadata?> read(String modFolderPath) async {
    try {
      final found = await _sidecarOf(modFolderPath);
      if (found == null) return null;
      final decoded = jsonDecode(await found.file.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      final metadata = ModMetadata.fromJson(decoded);
      return _withImagesIn(found.dirName, metadata);
    } catch (e) {
      // Recoverable: the mod still works, it just loses its description and
      // tags until the sidecar is rewritten.
      _log.warning('could not read a sidecar',
          error: e, fields: {'mod': modFolderPath});
      return null;
    }
  }

  /// [metadata] with every imported image's path naming [dirName].
  static ModMetadata _withImagesIn(String dirName, ModMetadata metadata) =>
      metadata.copyWith(images: [for (final image in metadata.images) _imageIn(dirName, image)]);

  static String _imageIn(String dirName, String image) {
    final parts = image.split(RegExp(r'[\\/]'));
    final managed = parts.length > 1 && AppConstants.isModMetadataDir(parts.first) && parts.first != dirName;
    return managed ? path.joinAll([dirName, ...parts.skip(1)]) : image;
  }

  /// Writes the sidecar (creating the `.zenith` dir if needed).
  /// Best-effort: returns false instead of throwing (e.g. read-only folder).
  Future<bool> write(String modFolderPath, ModMetadata metadata) async {
    try {
      // Never recreate a mod folder that no longer exists — e.g. it was renamed
      // out from under a still-open edit dialog. `create(recursive: true)` below
      // would otherwise materialize the vanished folder holding only this
      // sidecar (the "ghost folder" bug).
      if (!await Directory(modFolderPath).exists()) return false;
      if (!await adoptOldDir(modFolderPath)) return false;
      final dir = Directory(metadataDir(modFolderPath));
      if (!await dir.exists()) await dir.create(recursive: true);
      final file = File(metadataFile(modFolderPath));
      final json = const JsonEncoder.withIndent('  ').convert(_withImagesIn(AppConstants.modMetadataDirName, metadata).toJson());
      await _replace(file, utf8.encode(json));
      return true;
    } catch (e) {
      // An edit the user made is now lost, which is an error rather than a
      // warning however quietly it returns false.
      _log.error('could not write a sidecar',
          error: e, fields: {'mod': modFolderPath});
      return false;
    }
  }

  /// Why [write] could not save this folder's sidecar now, or null when it could.
  ///
  /// Found by replacing the file with its own bytes, the way [write] does, so a file held open, a missing permission and
  /// a full disk all show before a caller changes the mod's files. A folder with no sidecar gets a file written beside
  /// where it goes, and deleted.
  Future<SidecarBlocked?> checkWritable(String modFolderPath) => lockSidecar(modFolderPath, () async {
        try {
          if (!await Directory(modFolderPath).exists()) return null;
          await _adoptOldDirOrThrow(modFolderPath);
          await Directory(metadataDir(modFolderPath)).create(recursive: true);
          final file = File(metadataFile(modFolderPath));
          if (await file.exists()) {
            await _replace(file, await file.readAsBytes());
          } else {
            final probe = File('${file.path}.tmp');
            await probe.writeAsString('{}', flush: true);
            await probe.delete();
          }
          return null;
        } on FileSystemException catch (e) {
          _log.warning('a sidecar cannot be saved', error: e, fields: {'mod': modFolderPath});
          return (diskFull: PlatformServiceFactory.getInstance().isDiskFull(e), error: e);
        }
      });

  /// Writes [bytes] over [file], and once more after a moment when something holds it open: on Windows a virus scanner,
  /// or the app's own scan reading it, blocks the replace only briefly.
  Future<void> _replace(File file, List<int> bytes) async {
    try {
      await writeBytesReplacing(file, bytes);
    } on FileSystemException catch (e) {
      if (PlatformServiceFactory.getInstance().moveFailureOf(e) != FolderMoveFailure.inUse) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await writeBytesReplacing(file, bytes);
    }
  }

  /// Copies/writes [bytes] into the mod's images dir under the next free
  /// `NN.<ext>` name and returns the path **relative to the mod folder root**
  /// (suitable for storing in [ModMetadata.images]). Returns null on failure.
  ///
  /// A still image wider than a card also gets its thumbnail written beside it.
  /// That half is best-effort: the image is the user's, the thumbnail is
  /// ours, and a cover that imported but has no small copy just loads the slow
  /// way.
  Future<String?> addImageBytes(
    String modFolderPath,
    List<int> bytes, {
    String extension = 'png',
  }) async {
    try {
      // Don't recreate a vanished mod folder (see write()).
      if (!await Directory(modFolderPath).exists()) return null;
      if (!await adoptOldDir(modFolderPath)) return null;
      final dir = Directory(imagesDir(modFolderPath));
      if (!await dir.exists()) await dir.create(recursive: true);

      final fileName = '${_nextImageIndex(dir).toString().padLeft(2, '0')}.$extension';
      final dest = File(path.join(dir.path, fileName));
      await dest.writeAsBytes(bytes);
      if (wantsThumbnail(extension)) {
        await _writeThumbnail(dest.path, bytes);
      }
      return path.relative(dest.path, from: modFolderPath);
    } catch (e) {
      _log.error('could not save an image',
          error: e, fields: {'mod': modFolderPath});
      return null;
    }
  }

  Future<void> _writeThumbnail(String imagePath, List<int> bytes) async {
    final target = thumbnailPathFor(imagePath);
    if (target == null) return;
    try {
      final encoded = await encodeThumbnail(
        bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
      );
      if (encoded == null) return;
      final file = File(target);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(encoded);
    } catch (e) {
      _log.warning('could not write a thumbnail',
          error: e, fields: {'image': imagePath});
    }
  }

  /// Deletes an image this app imported, together with its thumbnail.
  ///
  /// Only a file inside [imagesDir] is touched: a shipped `Preview.png` is the
  /// mod author's, and taking it out of the gallery must not delete it. A file
  /// already gone is not a failure.
  Future<void> removeManagedImage(
    String modFolderPath,
    String absolutePath,
  ) async {
    if (!path.isWithin(imagesDir(modFolderPath), absolutePath)) return;
    for (final candidate in [absolutePath, thumbnailPathFor(absolutePath)]) {
      if (candidate == null) continue;
      try {
        final file = File(candidate);
        if (await file.exists()) await file.delete();
      } catch (e) {
        _log.warning('could not delete an image',
            error: e, fields: {'file': candidate});
      }
    }
  }

  /// Copies an existing image file into the mod's images dir, returning the
  /// path relative to the mod folder root. Returns null on failure.
  Future<String?> importImageFile(String modFolderPath, String sourcePath) async {
    try {
      // Don't recreate a vanished mod folder (see write()).
      if (!await Directory(modFolderPath).exists()) return null;
      final source = File(sourcePath);
      if (!await source.exists()) return null;
      final bytes = await source.readAsBytes();
      var ext = path.extension(sourcePath).replaceFirst('.', '').toLowerCase();
      if (ext.isEmpty) ext = 'png';
      return await addImageBytes(modFolderPath, bytes, extension: ext);
    } catch (e) {
      _log.error('could not import an image',
          error: e, fields: {'mod': modFolderPath});
      return null;
    }
  }

  int _nextImageIndex(Directory imagesDir) {
    var max = 0;
    for (final entity in imagesDir.listSync()) {
      if (entity is File) {
        final base = path.basenameWithoutExtension(entity.path);
        final n = int.tryParse(base);
        if (n != null && n > max) max = n;
      }
    }
    return max + 1;
  }
}
