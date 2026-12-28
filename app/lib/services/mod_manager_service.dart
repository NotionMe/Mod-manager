import 'dart:io';
import 'package:path/path.dart' as path;
import '../models/character_info.dart';
import '../models/installed_file.dart';
import '../models/mod_origin.dart';
import 'keybind_reader.dart';
import 'layer_store.dart';
import '../models/mod_origin_seed.dart';
import '../models/keybind_info.dart';
import '../utils/dev_sandbox.dart';
import '../utils/directory_copy.dart';
import '../utils/directory_size.dart';
import '../utils/numbered_name.dart';
import '../utils/shipped_preview.dart';
import '../utils/zzz_characters.dart';
import 'backup/snapshot_service.dart';
import 'bring_in.dart';
import 'config_service.dart';
import 'gamebanana/remote_mod_metadata.dart';
import 'import_result.dart';
import 'import_review.dart' show isHiddenModName;
import 'ingest_origin_builder.dart';
import 'log/logger.dart';
import 'metadata_autofill.dart';
import 'mod_metadata_repository.dart';
import 'mod_metadata_service.dart';
import 'mod_uid.dart';
import 'origin_write.dart';
import 'platform_service.dart';
import 'platform_service_factory.dart';
import 'shader_fixes/shader_fixes_plan.dart';
import 'shader_fixes/shader_fixes_service.dart';
import 'shader_fixes/zzmi_layout.dart' show isSkippedByZzmi;
import 'ini_files_stamp.dart';
import 'ini_key_editor.dart';
import 'ini_parser_service.dart';
import 'space_shortfall.dart';
import 'writes_in_flight.dart';
import '../models/gamebanana/gamebanana.dart';
import '../models/layer_uid.dart';
import '../models/mod_download.dart';
import '../models/mod_ingest.dart';
import '../models/origin_enums.dart';
import '../utils/gamebanana_url.dart' show gameBananaSource;
import 'folder_contents.dart';
import 'ini_resources.dart' show normalizeIniPath;
import 'patch_over_base.dart';
import 'patch_record.dart' show withPatchShape;
import 'update_apply/update_applier.dart' show UpdatePreview, copyByLayout, placeFileOver, placementOverBase, spellingOver;
import 'update_apply/update_layout.dart' show ingestAfterUpdate;

/// Головний сервіс для керування модами через symbolic links
final Logger _log = Logger('mods');

/// Anything that changes the filesystem goes under one tag, whoever did it, so
/// "what did this app do to my folders" is a single filter.
final Logger _files = Logger('fileops');

/// A mod's parsed keybinds and the stamp of the `.ini` files they came from.
/// [settled] is [IniFilesStamp.settled] at the time of the parse.
typedef _CachedKeybinds = ({IniFilesStamp stamp, List<KeybindInfo> keys, bool settled});

/// A rename of a mod that is on, refused because ZZMI's Mods folder already has a [name] that is not the mod's own
/// link: a working link into another folder, a folder or a file. Nothing was changed.
class RenameRefused implements Exception {
  const RenameRefused(this.name);
  final String name;

  @override
  String toString() => 'the links folder already has a $name that is not this mod';
}

/// A rename whose folder could not be renamed, such as one holding a file another program has open on Windows.
/// Nothing was changed: the mod keeps its name, and its link if it was on.
class RenameFolderFailed implements Exception {
  const RenameFolderFailed(this.mod, this.error);
  final String mod;
  final Object error;

  @override
  String toString() => 'the folder of $mod could not be renamed: $error';
}

/// A rename of a mod that is on whose link under the new name [name] could not be made in ZZMI's Mods folder.
/// The folder is renamed back, so [mod] keeps its name and its link. When that fails too, [renamed] is true: the
/// mod is [name], and off.
class RenameLinkFailed implements Exception {
  const RenameLinkFailed(this.mod, this.name, {this.renamed = false});
  final String mod;
  final String name;
  final bool renamed;

  @override
  String toString() => 'the link of $mod under the name $name could not be made';
}

/// What [ModManagerService.deleteMod] did.
enum DeleteStatus {
  /// The folder is in the trash, or gone from the disk when it was deleted for good.
  deleted,

  /// The trash did not take the folder, which is where it was, with the mod on again if it was on. [DeleteOutcome.trash]
  /// says why.
  notTrashed,

  /// There was no such folder.
  missing,

  /// Something threw, and is in the log.
  failed,
}

class DeleteOutcome {
  const DeleteOutcome(this.status, {this.trash});

  const DeleteOutcome.notTrashed(TrashResult this.trash) : status = DeleteStatus.notTrashed;

  final DeleteStatus status;

  /// For [DeleteStatus.notTrashed], what the platform answered.
  final TrashResult? trash;

  bool get deleted => status == DeleteStatus.deleted;
}

/// How a Mod library overlaps ZZMI's Mods folder, where the links go. Any overlap refuses the library.
enum LibraryOverlap {
  /// The library is the links folder by its path: every link there would point at itself.
  same,

  /// The library is the links folder once links are resolved.
  leadsTo,

  /// The library is within the links folder, which ZZMI reads as a whole, so every mod in it loads, on or off. One
  /// below a folder whose name starts with `DISABLED`, in any case, or named so itself, is apart: ZZMI skips it.
  inside,

  /// The links folder is within the library, so it would read as a mod, and turning it on would make a loop.
  contains,
}

/// How [library] overlaps [links], or null when they are apart. Compared by path, and, when both exist, once links
/// are resolved, as a library path that is itself a link into ZZMI's Mods folder is.
Future<LibraryOverlap?> libraryOverlap(String library, String links, {PlatformService? platform}) async {
  final paths = platform ?? PlatformServiceFactory.getInstance();
  final direct = _overlapOf(library, links, paths);
  if (direct != null) return direct;
  try {
    if (!await Directory(library).exists() || !await Directory(links).exists()) return null;
    final resolved = _overlapOf(
      await Directory(library).resolveSymbolicLinks(),
      await Directory(links).resolveSymbolicLinks(),
      paths,
    );
    return resolved == LibraryOverlap.same ? LibraryOverlap.leadsTo : resolved;
  } on FileSystemException {
    return null;
  }
}

LibraryOverlap? _overlapOf(String library, String links, PlatformService paths) {
  if (paths.samePath(library, links)) return LibraryOverlap.same;
  // The platform's own path style, so Windows compares without case as samePath does.
  if (path.isWithin(links, library)) {
    // ZZMI skips a DISABLED folder at any depth, and all below it.
    final skipped = path.split(path.relative(library, from: links)).any(isSkippedByZzmi);
    return skipped ? null : LibraryOverlap.inside;
  }
  if (path.isWithin(library, links)) return LibraryOverlap.contains;
  return null;
}

/// Whether [a] and [b] are one folder: the same path, or, when both exist, the same folder once links are resolved,
/// as a library path that is itself a link to ZZMI's Mods folder is.
Future<bool> isSameFolder(String a, String b, {PlatformService? platform}) async {
  final paths = platform ?? PlatformServiceFactory.getInstance();
  if (paths.samePath(a, b)) return true;
  try {
    if (!await Directory(a).exists() || !await Directory(b).exists()) return false;
    return paths.samePath(await Directory(a).resolveSymbolicLinks(), await Directory(b).resolveSymbolicLinks());
  } on FileSystemException {
    return false;
  }
}

class ModManagerService {
  final ConfigService _configService;
  final PlatformService _platformService;
  final ModMetadataRepository _metadata;

  /// Builds origin blocks at ingest. Pure and injectable so the group/mode
  /// decisions are testable without a configured library.
  final IngestOriginBuilder _originBuilder = IngestOriginBuilder();

  /// Parsed keybinds per mod, keyed by the mod's full folder path so another
  /// library's same-named mod never shows these keys.
  ///
  /// Each entry holds the [IniFilesStamp] its keys were parsed under, and is
  /// used only while the folder's stamp is still equal to it and settled, so
  /// an `.ini` changed by anything (an editor, an update, a Restore) is parsed
  /// again on the next scan while an unchanged library costs a stat per file.
  final Map<String, _CachedKeybinds> _keybindCache = {};

  /// For each key read under way, the folders whose keys were dropped since it
  /// started. What it read of them may predate the write that dropped them, so
  /// it is not kept.
  final List<Set<String>> _droppedInReads = [];

  /// Only for `deleteMod`: a mod's saved versions go when the mod does.
  final SnapshotService _snapshots;
  final ModUid _uids;

  /// Copies a mod's `ShaderFixes/` into ZZMI's shader folder while it is enabled.
  final ShaderFixesService _shaderFixes;

  /// Free space on the volume an import is about to write to. Injectable
  /// because the real one spawns a `df`, and a test about refusing an import
  /// cannot fill a disk to ask the question.
  final Future<int?> Function(String path) _freeSpace;

  /// Moves a folder to the system trash. Injectable because a test must never reach the developer's real trash.
  final Future<TrashResult> Function(String path) _moveToTrash;

  /// Renames a folder, throwing a [FileSystemException] when it can't. Injectable so a test can make a move cross
  /// file systems.
  final Future<void> Function(String from, String to) _renameFolder;

  static Future<void> _renameDirectory(String from, String to) => Directory(from).rename(to);

  /// [snapshots] and [uids] are defaulted rather than required because they
  /// need no configuration — one reads the folder's own sidecar, the other is
  /// rooted in app-data. They are parameters at all so `deleteMod` can be
  /// tested without reaching the developer's real `<appData>/backups`. [platform] lets a test make links the way
  /// another platform does.
  ModManagerService(
    this._configService, {
    SnapshotService? snapshots,
    ModUid? uids,
    ShaderFixesService? shaderFixes,
    Future<int?> Function(String path)? freeSpace,
    Future<TrashResult> Function(String path)? moveToTrash,
    Future<void> Function(String from, String to)? renameFolder,
    PlatformService? platform,
  })  : _snapshots = snapshots ?? SnapshotService(),
        _renameFolder = renameFolder ?? _renameDirectory,
        _uids = uids ?? ModUid(),
        _shaderFixes = shaderFixes ?? ShaderFixesService(),
        _freeSpace =
            freeSpace ?? PlatformServiceFactory.getInstance().freeSpaceBytes,
        _moveToTrash = moveToTrash ?? (platform ?? PlatformServiceFactory.getInstance()).moveToTrash,
        _platformService = platform ?? PlatformServiceFactory.getInstance(),
        // modsPath is read through a closure, not captured by value: the user
        // can repoint the library in Settings at any time.
        _metadata = ModMetadataRepository(
          _configService,
          modsPath: () => _configService.modsPath,
        );

  String? get modsPath => _configService.modsPath;
  String? get saveModsPath => _configService.saveModsPath;

  Future<(bool, String)> validatePaths() async {
    final mods = modsPath;
    final saveMods = saveModsPath;

    if (mods == null || mods.isEmpty || saveMods == null || saveMods.isEmpty) {
      return (false, 'Шляхи не налаштовані. Будь ласка, налаштуйте їх у Налаштуваннях.');
    }

    final modsDir = Directory(mods);
    if (!await modsDir.exists()) {
      return (false, 'Папка з модами не існує: $mods');
    }

    final saveModsDir = Directory(saveMods);
    if (await saveModsDir.exists()) {
      final stat = await saveModsDir.stat();
      if (stat.type != FileSystemEntityType.directory) {
        return (false, 'Шлях для links існує але не є папкою: $saveMods');
      }
    }

    return (true, '');
  }

  Future<List<String>> scanMods() async {
    try {
      final (valid, _) = await validatePaths();
      if (!valid) return [];

      final modsDir = Directory(modsPath!);
      if (!await modsDir.exists()) return [];

      final fenced = DevSandbox.isActive;
      final libraryInside = fenced && await DevSandbox.contains(modsDir.path);

      final mods = <String>[];
      await for (final entity in modsDir.list()) {
        if (entity is Directory) {
          final name = path.basename(entity.path);
          if (isHiddenModName(name)) continue;
          // A link out of the sandbox would let an update or a delete reach a folder outside it. A folder that isn't a
          // link is inside whenever the library is, so only links are asked about: each ask takes about 9 ms.
          if (fenced &&
              (!libraryInside || FileSystemEntity.isLinkSync(entity.path)) &&
              !await DevSandbox.contains(entity.path)) {
            _log.warning('mod folder outside the development sandbox skipped',
                fields: {'folder': entity.path, 'sandbox': DevSandbox.rootPath});
            continue;
          }
          mods.add(name);
        }
      }

      return mods;
    } catch (e) {
      return [];
    }
  }

  /// Whether the library's first read has swept the hidden copies a closed bring-in left.
  bool _copiesSwept = false;

  /// Whether [bringInMods] runs, whose copy in progress has the hidden name the sweep removes.
  bool _bringingIn = false;

  Future<List<ModInfo>> getModsInfo() async {
    if (!_copiesSwept && !_bringingIn) {
      _copiesSwept = true;
      await _removeBringInCopies(unlessBringingIn: true);
    }
    try {
      final modNames = await scanMods();
      final modsInfo = <ModInfo>[];
      final favoriteSet = _configService.favoriteMods.toSet();

      // Links whose mod folder is missing are left alone: the folder may be on
      // a drive that is not mounted, and the mod is active again once it returns.

      // Resolve every mod concurrently — each mod's work (link stat, sidecar
      // read, image existence checks) is independent I/O, so a serial loop
      // over N mods was the main cost of the post-action rescan.
      modsInfo.addAll(
        await Future.wait(
          modNames.map((modName) => _buildModInfo(modName, favoriteSet)),
        ),
      );

      // **After the scan, which is what makes it decidable.** Every mod has
      // been read by here, so the legacy image dir can be judged against what
      // actually exists rather than against a name.
      await _metadata.sweepLegacyImages(modNames);

      return modsInfo;
    } catch (e) {
      return [];
    }
  }

  /// Builds a single [ModInfo] from disk (active state, metadata sidecar,
  /// gallery/preview image). Factored out of [getModsInfo] so the whole set can
  /// be resolved with `Future.wait`.
  Future<ModInfo> _buildModInfo(String modName, Set<String> favoriteSet) async {
    final isActive = await isModActive(modName);
    final modFolder = path.join(modsPath!, modName);

    // Load the in-folder metadata sidecar, migrating legacy storage
    // (config char tag + app-data image) into it on first encounter.
    final metadata = await _metadata.loadOrMigrate(modName, modFolder);

    // Resolve the gallery to absolute paths, dropping any that no longer
    // exist. Fall back to a shipped preview image (Preview.png, etc.).
    final images = <String>[];
    for (final rel in metadata.images) {
      final abs = path.join(modFolder, rel);
      if (await File(abs).exists()) images.add(abs);
    }
    if (images.isEmpty) {
      final preview = await _findModImage(modName);
      if (preview != null) images.add(preview);
    }

    final characterId = canonicalCharacterId(
      (metadata.characterId != null && metadata.characterId!.isNotEmpty)
          ? metadata.characterId!
          : (_configService.modCharacterTags[modName] ?? unknownCharacterId),
    );

    return ModInfo(
      id: modName,
      name: modName,
      characterId: characterId,
      characterMember: storedMember(characterId, metadata.characterMember),
      isActive: isActive,
      imagePath: images.isNotEmpty ? images.first : null,
      description: metadata.description,
      author: metadata.author,
      tags: metadata.tags,
      images: images,
      isFavorite: favoriteSet.contains(modName),
      // The sidecar was already read and parsed above, so carrying the origin
      // block into the runtime view costs nothing. It is read-only there: the
      // save path rebuilds the sidecar from the copy on disk, never from here.
      origin: metadata.origin,
      // Same rules, and it is what "does this mod have saved versions?" is
      // answered by — one readdir of `<appData>/backups` compared against this,
      // rather than a sidecar read per right-click.
      uid: metadata.uid,
    );
  }

  /// Persists editable metadata for a mod into its in-folder sidecar.
  /// The rules live in [ModMetadataRepository]; this is the public entry point.
  Future<bool> saveModMetadata(ModInfo mod) => _metadata.save(mod);

  /// Sets a mod's character assignment in the in-folder sidecar (rename-safe),
  /// and mirrors it into config.json for backward compatibility.
  /// Without [member] the mod is filed under the whole agent.
  Future<bool> setModCharacter(String modName, String characterId, {String? member}) =>
      _metadata.setCharacter(modName, characterId, member: member);

  /// Fills the blanks in freshly-installed mods' metadata from the mod page they
  /// came from. Rules and I/O both live in [ModMetadataRepository]; this is the
  /// public entry point, like [saveModMetadata].
  ///
  /// A folder it could not write joins [takeOriginWriteFailures] rather than
  /// getting a report of its own. Both writes target the same sidecar, so the
  /// usual case is that both fail and one message covers them — and a second
  /// card naming the same read-only folder is the noise this avoids.
  Future<RemoteMetadataFill> applyRemoteMetadata(
    Iterable<String> modNames,
    RemoteModMetadata remote,
  ) async {
    final fill = await _metadata.applyRemoteMetadata(modNames, remote);
    _originWriteFailures.addAll(fill.unwritable);
    return fill;
  }

  /// Amends an existing mod's origin block — the resolve dialog's write path.
  /// Rules and re-read-before-write both live in [ModMetadataRepository].
  Future<OriginWriteResult> updateModOrigin(
    String modName,
    ModOrigin? Function(ModOrigin? current) update,
  ) =>
      _metadata.updateOrigin(modName, update);

  /// A mod's origin block as it is on disk now, rather than as the last scan found it.
  Future<ModOrigin?> readModOrigin(String modName) =>
      _metadata.readOrigin(modName);

  /// The oldest file mtime inside a mod folder, as an install-date proxy for a
  /// mod that has no recorded install date. See [ModMetadataRepository].
  Future<DateTime?> installDateProxy(String modName) =>
      _metadata.installDateProxy(modName);

  ModMetadataService get metadataService => _metadata.service;

  /// Whether the link named after [modName] points at the mod's own folder in the library. A link of that name into
  /// any other folder, or one whose target is gone, reads as off (`docs/library-screen.md` §10).
  Future<bool> isModActive(String modName) async {
    try {
      final links = saveModsPath;
      final library = modsPath;
      if (links == null || library == null) return false;

      final linkPath = path.join(links, modName);
      // Follows the link, so a link whose target is gone reads as not found.
      if (await FileSystemEntity.type(linkPath) == FileSystemEntityType.notFound) return false;
      final target = await _platformService.readModLinkTarget(linkPath);
      if (target == null) return false;

      // The same folder may be reached another way, such as a library path that is itself a link.
      return await isSameFolder(target, path.join(library, modName), platform: _platformService);
    } catch (e) {
      return false;
    }
  }

  Future<bool> activateMod(String modName) async {
    try {
      final (valid, _) = await validatePaths();
      if (!valid) return false;

      final srcPath = path.join(modsPath!, modName);
      final dstPath = path.join(saveModsPath!, modName);

      final srcDir = Directory(srcPath);
      if (!await srcDir.exists()) return false;

      final saveModsDir = Directory(saveModsPath!);
      if (!await saveModsDir.exists()) {
        await saveModsDir.create(recursive: true);
      }

      // The copy whose link this one replaces, such as one in a library the links still point into. Its shader files
      // are taken out once this mod is on, so only one copy's load, unless another link still keeps it on.
      final other = await _otherCopyAt(dstPath, srcPath);
      final freeable = other != null && other.stillOnThrough == null;

      // Shader files go in before the link, so a refusal leaves the mod off.
      String? shaderUid;
      ShaderPlacementResult? shaderFiles;
      List<ShaderEntry>? freed;
      if (await ShaderFixesService.shaderPartOf(srcPath) != null) {
        final uid = await _uids.ensure(srcDir);
        if (uid == null) {
          _log.error('could not activate, no identity for its shader files',
              fields: {'mod': modName});
          return false;
        }
        shaderUid = uid;
        Future<ShaderPlacementResult> place() =>
            // A copy that fails partway lets go of what it took hold of before it throws.
            _shaderFixes.place(modDir: srcPath, uid: uid, mod: modName, saveModsPath: saveModsPath!);
        try {
          shaderFiles = await place();
        } on ShaderPlacementRefused catch (refusal) {
          if (other == null) rethrow;
          if (!freeable) throw refusal.stillOnThrough(other.uid, other.stillOnThrough!);
          // The other copy's files may be what is in the way. Throws the refusal that remains without them, before
          // anything changes; otherwise they go first and come back if this mod does not come on.
          await _shaderFixes.check(
              modDir: srcPath, uid: uid, mod: modName, saveModsPath: saveModsPath!, freeing: other.uid);
          var taken = const <ShaderEntry>[];
          try {
            freed = taken = await _shaderFixes.free(uid: other.uid, mod: modName);
            _log.info('other copy shader files taken out to make room',
                fields: {'mod': modName, 'uid': uid, 'copy': other.folder, 'copyUid': other.uid, 'files': taken.length});
            shaderFiles = await place();
          } catch (_) {
            await _restoreShaderFiles(other, modName, taken);
            rethrow;
          }
        }
      }

      // A link already of that name, such as one whose folder is on an unplugged drive, is replaced in one step, so
      // a link that can't be made leaves it as it was.
      NetworkLinkRefused? networkRefusal;
      bool success;
      try {
        success = await _platformService.createModLink(srcPath, dstPath);
      } on NetworkLinkRefused catch (refusal) {
        networkRefusal = refusal;
        success = false;
      }
      if (!success) {
        // The platform service already logged why; this says which mod the
        // user was trying to switch on when it happened.
        _log.error('could not activate', fields: {'mod': modName});
        if (shaderUid != null && shaderFiles != null) {
          await _shaderFixes.undo(uid: shaderUid, mod: modName, placed: shaderFiles);
        }
        if (freed != null) await _restoreShaderFiles(other!, modName, freed);
        // Thrown once the shader files are back, so the caller can say why.
        if (networkRefusal != null) throw networkRefusal;
        return false;
      }

      await _configService.addActiveMod(modName);
      if (shaderFiles != null) {
        if (shaderFiles.copied > 0 || freed != null) ShaderFixesService.announce(modName);
        if (shaderFiles.adopted > 0) ShaderFixesService.announceAdopted(modName, shaderFiles.adopted);
      }
      if (freeable && freed == null) {
        try {
          await _shaderFixes.remove(uid: other.uid, mod: modName);
        } catch (error, stack) {
          // The mod is on, and the other copy's files stay held in the record for its next disable.
          _log.warning('other copy shader files not taken out',
              error: error, stack: stack, fields: {'mod': modName, 'copy': other.folder, 'copyUid': other.uid});
        }
      }

      return true;
    } on ShaderPlacementRefused catch (refusal) {
      _logRefusal(modName, refusal);
      rethrow;
    } on NetworkLinkRefused {
      rethrow;
    } catch (error, stack) {
      _log.error('could not activate',
          error: error, stack: stack, fields: {'mod': modName});
      return false;
    }
  }

  /// False when the mod is not on. A link of its name into another folder is not its own, so it is left in place.
  Future<bool> deactivateMod(String modName) async {
    try {
      if (saveModsPath == null) return false;

      final linkPath = path.join(saveModsPath!, modName);
      if (!await isModActive(modName)) return false;

      // Використовуємо platformService для видалення link
      final success = await _platformService.removeModLink(linkPath);
      if (!success) {
        _log.error('could not deactivate', fields: {'mod': modName});
        return false;
      }

      await _configService.removeActiveMod(modName);

      await _removeShaderFiles(modName);

      return true;
    } catch (error, stack) {
      _log.error('could not deactivate',
          error: error, stack: stack, fields: {'mod': modName});
      return false;
    }
  }

  /// The other copy of a mod whose link [linkPath] holds: a folder other than [modDir] with an identity of its own.
  /// The identity is read from the folder, or, for one that can't be read, such as one on an unplugged drive, found
  /// by the folder path the shader record keeps. Null for no link, the mod's own, a copy with the same identity,
  /// such as a duplicated folder, since its holds are this mod's too, or one whose identity is found neither way.
  ///
  /// [stillOnThrough] names another working link in the links folder that leads to that copy, which keeps it on
  /// after this link is replaced, so its files are not taken out.
  Future<_OtherCopy?> _otherCopyAt(String linkPath, String modDir) async {
    final target = await _platformService.readModLinkTarget(linkPath);
    if (target == null || _platformService.samePath(target, modDir)) return null;
    try {
      final uid = await _uids.read(Directory(target)) ??
          await _shaderFixes.holderFrom(target, samePath: _platformService.samePath);
      if (uid == null || uid == await _uids.read(Directory(modDir))) return null;
      // Every working link's identity is read, so only for a copy with files to take out.
      final stillOnThrough = await _shaderFixes.holdsAny(uid) ? await _otherLinkTo(uid, target, except: linkPath) : null;
      return (folder: target, uid: uid, stillOnThrough: stillOnThrough);
    } catch (error) {
      _log.warning('could not read the identity of the copy the link points at', error: error, fields: {'link': linkPath});
      return null;
    }
  }

  /// The name of a working link in the links folder, other than [except], that leads to [folder] or to another
  /// folder with the identity [uid], such as one made by hand. Null when there is none.
  Future<String?> _otherLinkTo(String uid, String folder, {required String except}) async {
    final links = saveModsPath;
    if (links == null) return null;
    await for (final entry in Directory(links).list(followLinks: false)) {
      if (_platformService.samePath(entry.path, except) || isTemporaryLinkName(path.basename(entry.path))) continue;
      try {
        final target = await _platformService.readModLinkTarget(entry.path);
        if (target == null) continue;
        // Follows the link, so one whose target is gone reads as not found.
        if (await FileSystemEntity.type(entry.path) == FileSystemEntityType.notFound) continue;
        if (_platformService.samePath(target, folder) || await _uids.read(Directory(target)) == uid) {
          return path.basename(entry.path);
        }
      } catch (error) {
        _log.warning('could not read a link in the links folder', error: error, fields: {'link': entry.path});
      }
    }
    return null;
  }

  /// Puts back the shader files of [other] that [freed] took out to make room for a mod that then did not come on,
  /// every one that can be, and reports those that could not.
  Future<void> _restoreShaderFiles(_OtherCopy other, String modName, List<ShaderEntry> freed) async {
    try {
      final missing = await _shaderFixes.restore(
          modDir: other.folder, uid: other.uid, mod: modName, saveModsPath: saveModsPath!, freed: freed);
      if (missing.isEmpty) return;
      _log.error('other copy shader files not all put back',
          fields: {'mod': modName, 'copy': other.folder, 'copyUid': other.uid, 'files': missing.length});
      ShaderFixesService.reportShortfall(ShaderRestoreShortfall(modName, other.folder, missing));
    } catch (error, stack) {
      _log.error('other copy shader files not put back',
          error: error, stack: stack, fields: {'mod': modName, 'copy': other.folder, 'copyUid': other.uid});
      if (freed.isNotEmpty) {
        ShaderFixesService.reportShortfall(ShaderRestoreShortfall(modName, other.folder, [for (final e in freed) e.path]));
      }
    }
  }

  /// Records the shader files placed from the folder [from] as placed from [to], after the folder moved, and returns
  /// the uids it moved; with [only], just those. Never throws: a stale path only means a copy on an unplugged drive is
  /// not recognised later.
  Future<List<String>> _repointShaderSource(String from, String to, {Iterable<String>? only}) async {
    try {
      return await _shaderFixes.repoint(from: from, to: to, samePath: _platformService.samePath, only: only);
    } catch (error) {
      _log.warning('shader record not updated for the moved folder', error: error, fields: {'from': from, 'to': to});
      return const [];
    }
  }

  void _logRefusal(String modName, ShaderPlacementRefused refusal) => _log.warning('shader files refused', fields: {
        'mod': modName,
        'conflicts': refusal.conflicts.length,
        if (refusal.stillOn != null) 'stillOnThrough': refusal.stillOn!.link,
      });

  /// Takes out the shader files the mod placed. A mod whose folder is gone has
  /// no readable identity, so its files stay until the folder returns.
  Future<void> _removeShaderFiles(String modName) async {
    final mods = modsPath;
    if (mods == null) return;
    final uid = await _uids.read(Directory(path.join(mods, modName)));
    if (uid == null) return;
    await _shaderFixes.remove(uid: uid, mod: modName);
  }

  /// Throws [ShaderPlacementRefused] when enabling [modName] would be refused for
  /// its shader files, and changes nothing either way. Asked before One at a time
  /// turns the character's other mods off. The files of the copy whose link the
  /// enable replaces count as free, since the enable takes them out, unless
  /// another link still keeps that copy on.
  Future<void> checkActivation(String modName) async {
    final mods = modsPath;
    final save = saveModsPath;
    if (mods == null || save == null) return;
    final modDir = path.join(mods, modName);
    if (await ShaderFixesService.shaderPartOf(modDir) == null) return;
    final other = await _otherCopyAt(path.join(save, modName), modDir);
    try {
      await _shaderFixes.check(
        modDir: modDir,
        uid: await _uids.read(Directory(modDir)),
        mod: modName,
        saveModsPath: save,
        freeing: other?.stillOnThrough == null ? other?.uid : null,
      );
    } on ShaderPlacementRefused catch (refusal) {
      final reported = other?.stillOnThrough == null ? refusal : refusal.stillOnThrough(other!.uid, other.stillOnThrough!);
      _logRefusal(modName, reported);
      throw reported;
    }
  }

  /// Points the links into the library at [oldRoot] at the library at [newRoot], after the library folder changed
  /// (`docs/configuration.md`). Returns the names of the mods it could not re-point.
  ///
  /// A link is re-pointed when its target is exactly `<oldRoot>/<its own name>`, live or dead, and
  /// `<newRoot>/<name>` is a folder. A link into the old folder for a mod the new library lacks is left alone. A mod
  /// that fails is logged and returned, and the others still follow. Nothing is re-pointed when [newRoot] overlaps
  /// the links folder ([libraryOverlap]). A mod whose link was refused for leading to a network folder
  /// ([NetworkLinkRefused]) is also added to [networkRefused], so the caller can say why.
  Future<List<String>> relinkLibrary(String oldRoot, String newRoot, {Set<String>? networkRefused}) async {
    final links = saveModsPath;
    if (links == null || links.isEmpty) return const [];
    if (_platformService.samePath(oldRoot, newRoot)) return const [];
    final overlap = await libraryOverlap(newRoot, links, platform: _platformService);
    if (overlap != null) {
      _log.warning('library overlaps the links folder, nothing relinked',
          fields: {'library': newRoot, 'links': links, 'overlap': overlap.name});
      return const [];
    }

    final List<FileSystemEntity> entries;
    try {
      entries = await Directory(links).list(followLinks: false).toList();
    } on PathNotFoundException {
      return const [];
    } catch (error) {
      _log.warning('could not list the links folder', error: error, fields: {'folder': links});
      return const [];
    }

    var relinked = 0;
    final failed = <String>[];
    for (final entry in entries) {
      final name = path.basename(entry.path);
      if (name.startsWith('.') || isTemporaryLinkName(name)) continue;
      try {
        final target = await _platformService.readModLinkTarget(entry.path);
        if (target == null || !_platformService.samePath(target, path.join(oldRoot, name))) continue;
        final folder = path.join(newRoot, name);
        if (!await Directory(folder).exists()) continue;
        if (await _relink(name, entry.path, from: target, to: folder, links: links)) {
          relinked++;
        } else {
          failed.add(name);
        }
      } on NetworkLinkRefused {
        // The platform service logged it; the link is as it was.
        failed.add(name);
        networkRefused?.add(name);
      } catch (error) {
        _log.warning('could not relink', error: error, fields: {'mod': name});
        failed.add(name);
      }
    }
    _log.info('library relinked', fields: {'from': oldRoot, 'to': newRoot, 'relinked': relinked, 'failed': failed.length});
    return failed;
  }

  /// Points the link at [linkPath] from [from] at [to], a copy of mod [name] in the new library.
  ///
  /// A copy with another identity than the old one, or with an old one that can't be read, places its shader files
  /// as enabling does, first, so a refusal leaves the link as it was. Once the link follows, the old copy's shader
  /// files are taken out as turning it off would, when its identity is known and differs, and no other link still
  /// leads to it. An old copy that can't be read, such as one on an unplugged drive, is known by the folder path the
  /// shader record keeps. A copy with the same identity is the same mod moved, and its files are already in place.
  Future<bool> _relink(String name, String linkPath, {required String from, required String to, required String links}) async {
    final previous = await _uids.read(Directory(from)) ??
        await _shaderFixes.holderFrom(from, samePath: _platformService.samePath);
    final current = await _uids.read(Directory(to));
    final moved = previous != null && current == previous;

    String? shaderUid;
    ShaderPlacementResult? shaderFiles;
    if (!moved && await ShaderFixesService.shaderPartOf(to) != null) {
      shaderUid = await _uids.ensure(Directory(to));
      if (shaderUid == null) {
        _log.error('could not relink, no identity for its shader files', fields: {'mod': name});
        return false;
      }
      try {
        // A copy that fails partway lets go of what it took hold of before it throws.
        shaderFiles = await _shaderFixes.place(modDir: to, uid: shaderUid, mod: name, saveModsPath: links);
      } on ShaderPlacementRefused catch (refusal) {
        _log.warning('link left as it was, shader files refused', error: refusal, fields: {'mod': name});
        return false;
      } catch (error, stack) {
        _log.error('could not relink', error: error, stack: stack, fields: {'mod': name});
        return false;
      }
    }

    NetworkLinkRefused? networkRefusal;
    bool replaced;
    try {
      replaced = await _platformService.replaceModLink(linkPath, to);
    } on NetworkLinkRefused catch (refusal) {
      networkRefusal = refusal;
      replaced = false;
    }
    if (!replaced) {
      if (shaderUid != null && shaderFiles != null) {
        await _shaderFixes.undo(uid: shaderUid, mod: name, placed: shaderFiles);
      }
      // Thrown once the shader files are back, so the caller can say why.
      if (networkRefusal != null) throw networkRefusal;
      return false;
    }
    if (shaderFiles != null) {
      if (shaderFiles.copied > 0) ShaderFixesService.announce(name);
      if (shaderFiles.adopted > 0) ShaderFixesService.announceAdopted(name, shaderFiles.adopted);
    }
    try {
      if (moved) {
        await _repointShaderSource(from, to);
      } else if (previous != null && await _shaderFixes.holdsAny(previous)) {
        final stillOnThrough = await _otherLinkTo(previous, from, except: linkPath);
        if (stillOnThrough == null) {
          await _shaderFixes.remove(uid: previous, mod: name);
        } else {
          _log.info('old copy shader files kept, another link still leads to it',
              fields: {'mod': name, 'copy': from, 'copyUid': previous, 'link': stillOnThrough});
        }
      }
    } catch (error, stack) {
      // The link has followed, so the relink stands, and the old copy's files stay held in the record.
      _log.warning('old copy shader files not taken out',
          error: error, stack: stack, fields: {'mod': name, 'copy': from, 'copyUid': previous});
    }
    return true;
  }

  /// Renames a mod's folder and migrates everything keyed to its name: the
  /// active symlink (if active) and the per-mod config (active/favorite/note/tag).
  /// The in-folder metadata travels with the folder, so it needs no migration.
  /// Returns false on collision or any failure.
  ///
  /// For a mod that is on, a dead link of the new name in ZZMI's Mods folder is replaced, and the shader files of the
  /// copy it led to are taken out as turning the mod on over it would. Anything else of that name that is not the
  /// mod's own link throws [RenameRefused] before anything changes. A folder that can't be renamed throws
  /// [RenameFolderFailed], and the mod is as it was, its link included. A link that can't be made under the new name
  /// renames the folder back and throws [RenameLinkFailed]; when the folder can't be renamed back either, the mod is
  /// left off under its new name with its shader files taken out.
  Future<bool> renameMod(String oldName, String newName) async {
    try {
      if (modsPath == null) return false;
      if (newName == oldName) return true;

      final oldDir = Directory(path.join(modsPath!, oldName));
      if (!await oldDir.exists()) return false;

      final newPath = path.join(modsPath!, newName);
      if (await FileSystemEntity.type(newPath) !=
          FileSystemEntityType.notFound) {
        return false; // a file/folder with the new name already exists
      }

      // No mod is on without a links folder, so [links] is set wherever it is used.
      final links = saveModsPath ?? '';
      final newLink = path.join(links, newName);
      final wasActive = await isModActive(oldName);
      if (wasActive) await _checkLinkNameFree(newLink, mod: oldName);
      // The copy a dead link of the new name leads to, whose shader files go once this mod's link replaces it, as
      // turning a mod on over it does.
      final other = wasActive ? await _otherCopyAt(newLink, oldDir.path) : null;

      // The folder first, so one that can't be renamed, such as one holding a file open on Windows, leaves the link.
      try {
        await oldDir.rename(newPath);
      } on FileSystemException catch (error) {
        _files.warning('rename failed, the folder could not be renamed', error: error, fields: {'mod': oldName});
        throw RenameFolderFailed(oldName, error);
      }
      final repointed = await _repointShaderSource(oldDir.path, newPath);

      var leftOff = false;
      if (wasActive) {
        // A dead link of the new name is replaced, and the line logged says where it pointed. One that can't be
        // made is left as it was.
        if (!await _linkOrFalse(newPath, newLink)) {
          // Renaming the folder back makes the old link live again, so the mod is as it was.
          try {
            await Directory(newPath).rename(oldDir.path);
          } on FileSystemException catch (error) {
            _files.error('renamed mod left off, its link could not be made and its folder not renamed back',
                error: error, fields: {'mod': newName});
            leftOff = true;
          }
          if (!leftOff) {
            await _repointShaderSource(newPath, oldDir.path, only: repointed);
            _files.warning('rename undone, the link could not be made', fields: {'mod': oldName, 'name': newName});
            throw RenameLinkFailed(oldName, newName);
          }
        } else if (other != null && other.stillOnThrough == null) {
          try {
            await _shaderFixes.remove(uid: other.uid, mod: newName);
          } catch (error, stack) {
            // The mod is on under its new name, and the other copy's files stay held in the record.
            _log.warning('other copy shader files not taken out',
                error: error, stack: stack, fields: {'mod': newName, 'copy': other.folder, 'copyUid': other.uid});
          }
        }
        // The old link points at a folder no longer there, and would turn on a mod given the old name later.
        await _platformService.removeModLink(path.join(links, oldName));
      }

      // The folder has moved, so the rename succeeded either way; what a failed write loses is the mod's state
      // under its new name after a restart (on/off, favourite, note), and that is worth a line.
      if (!await _configService.migrateModName(oldName, newName)) {
        _files.warning('renamed mod state not saved', fields: {'from': oldName, 'to': newName});
      }
      invalidateKeybinds(oldName);
      if (leftOff) {
        // Off with no link, so its shader files come out as turning it off would take them.
        await _configService.removeActiveMod(newName);
        try {
          await _removeShaderFiles(newName);
        } catch (error, stack) {
          _log.warning('renamed mod left off, its shader files not taken out',
              error: error, stack: stack, fields: {'mod': newName});
        }
        throw RenameLinkFailed(oldName, newName, renamed: true);
      }
      return true;
    } on RenameRefused {
      rethrow;
    } on RenameFolderFailed {
      rethrow;
    } on RenameLinkFailed {
      rethrow;
    } catch (error, stack) {
      _files.error('rename failed',
          error: error, stack: stack, fields: {'mod': oldName});
      return false;
    }
  }

  /// [PlatformService.createModLink], with a link refused for leading to a network folder read as not made.
  Future<bool> _linkOrFalse(String source, String linkPath) async {
    try {
      return await _platformService.createModLink(source, linkPath);
    } on NetworkLinkRefused {
      return false;
    }
  }

  /// Throws [RenameRefused] when [linkPath] holds a working link or anything else that is not a link into [mod]'s
  /// own folder. Nothing there, or a dead link, is free.
  Future<void> _checkLinkNameFree(String linkPath, {required String mod}) async {
    if (await FileSystemEntity.type(linkPath, followLinks: false) == FileSystemEntityType.notFound) return;
    final target = await _platformService.readModLinkTarget(linkPath);
    if (target != null) {
      // Follows the link, so a link whose target is gone reads as not found.
      if (await FileSystemEntity.type(linkPath) == FileSystemEntityType.notFound) return;
      if (_platformService.samePath(target, path.join(modsPath!, mod))) return;
    }
    _files.warning('rename refused, the link name is taken', fields: {'mod': mod, 'link': linkPath, 'target': target});
    throw RenameRefused(path.basename(linkPath));
  }

  /// Deletes a mod: moves its folder to the system trash, clears its config state (active/favorite/note/category),
  /// and deletes its saved versions when [deleteSnapshots] says so. [forGood] removes the folder from the disk
  /// instead, which is only asked for after the trash has said it is [TrashResult.unavailable]
  /// (`docs/deleting-mods.md`).
  ///
  /// **The uid is read before the folder is touched**: it lives in the sidecar inside the folder, so afterwards there is
  /// nowhere to read it from and the saved versions could be neither deleted nor claimed.
  ///
  /// **The folder moves before any setting is cleared.** A trash that refuses leaves the mod in the library with its
  /// favourite, note and character, and turned back on if it was on; nothing but the link and the shader files were
  /// touched, and both are put back.
  Future<DeleteOutcome> deleteMod(String modName, {bool deleteSnapshots = true, bool forGood = false}) async {
    var wasOn = false;
    Directory? modDir;
    try {
      if (modsPath == null) return const DeleteOutcome(DeleteStatus.failed);

      modDir = Directory(path.join(modsPath!, modName));
      if (!await modDir.exists()) return const DeleteOutcome(DeleteStatus.missing);

      final uid = await _uids.read(modDir);

      // Remove the active link first so we don't leave a dangling link in the game's mods folder once the source
      // folder is gone, and the game's loader lets go of the files.
      wasOn = saveModsPath != null && await isModActive(modName);
      if (wasOn) await _platformService.removeModLink(path.join(saveModsPath!, modName));
      if (uid != null) await _shaderFixes.remove(uid: uid, mod: modName, retryFailed: false);

      final outcome = await deleteFolder(modDir, forGood: forGood);
      if (!outcome.deleted) {
        if (wasOn) await _turnBackOn(modName);
        return outcome;
      }

      // The folder is gone, so nothing below can fail the delete: each step is logged and the rest still run. A mod
      // with no uid never had a saved version.
      await _afterDelete(modName, 'active', () => _configService.removeActiveMod(modName));
      await _afterDelete(modName, 'favourite', () => _configService.removeFavoriteMod(modName));
      await _afterDelete(modName, 'note', () => _configService.setModNote(modName, ''));
      await _afterDelete(modName, 'key labels', () => _configService.setModKeyLabels(modName, const {}));
      await _afterDelete(modName, 'character tag', () => _configService.removeModCharacterTag(modName));
      invalidateKeybinds(modName);
      if (deleteSnapshots && uid != null) {
        await _afterDelete(modName, 'saved versions', () => _snapshots.deleteGroup(uid));
      }
      return const DeleteOutcome(DeleteStatus.deleted);
    } catch (error, stack) {
      _files.error('delete failed', error: error, stack: stack, fields: {'mod': modName});
      if (wasOn && modDir != null && await modDir.exists()) await _turnBackOn(modName);
      return const DeleteOutcome(DeleteStatus.failed);
    }
  }

  /// Moves [folder] to the system trash, or deletes it from the disk [forGood]. Only the folder: a mod is deleted with [deleteMod].
  ///
  /// Throws a [FileSystemException] when it can't be deleted from the disk.
  Future<DeleteOutcome> deleteFolder(Directory folder, {bool forGood = false}) async {
    final name = path.basename(folder.path);
    if (forGood) {
      await folder.delete(recursive: true);
      _files.info('deleted for good', fields: {'folder': name});
      return const DeleteOutcome(DeleteStatus.deleted);
    }
    final trashed = await _moveToTrash(folder.path);
    if (trashed != TrashResult.trashed) {
      _files.warning('could not be moved to the trash', fields: {'folder': name, 'result': trashed.name});
      return DeleteOutcome.notTrashed(trashed);
    }
    _files.info('moved to the trash', fields: {'folder': name});
    return const DeleteOutcome(DeleteStatus.deleted);
  }

  /// One cleanup step after the folder has gone. A step that returns false or throws is logged and never fails the
  /// delete: what it leaves behind is wasted space or a stale entry, not a mod that is still there.
  Future<void> _afterDelete(String modName, String step, Future<bool> Function() run) async {
    try {
      if (!await run()) _files.warning('cleanup after a delete did not finish', fields: {'mod': modName, 'step': step});
    } catch (error, stack) {
      _files.warning('cleanup after a delete failed', error: error, stack: stack, fields: {'mod': modName, 'step': step});
    }
  }

  /// Puts a mod that a delete turned off back on. A mod that cannot be turned on stays off and is logged.
  Future<void> _turnBackOn(String modName) async {
    try {
      if (!await activateMod(modName)) _files.warning('could not be turned back on', fields: {'mod': modName});
    } catch (error, stack) {
      _files.warning('could not be turned back on', error: error, stack: stack, fields: {'mod': modName});
    }
  }

  /// Opens a mod's folder in the system file manager. Returns false if the mod
  /// folder is missing or the file manager could not be launched.
  Future<bool> openModFolder(String modName) async {
    if (modsPath == null) return false;
    final modDir = Directory(path.join(modsPath!, modName));
    if (!await modDir.exists()) return false;
    return await _platformService.openFolderInFileManager(modDir.path);
  }

  /// The author-shipped preview image (`Preview.png`, …) for a mod, if any.
  ///
  /// Shared with the marketplace metadata autofill through
  /// [findShippedPreview] — both need the same answer, and the autofill needs it
  /// so a remote gallery never displaces an author's own preview.
  Future<String?> _findModImage(String modName) async {
    try {
      return await findShippedPreview(path.join(modsPath!, modName));
    } catch (e) {
      return null;
    }
  }

  /// Імпортує нові моди з вказаних папок
  /// Повертає список імпортованих модів та їх автоматично визначених тегів персонажів.
  ///
  /// [detectionHints] зіставляє шлях вихідної папки з додатковою назвою для
  /// визначення персонажа (зазвичай — ім'я архіву, з якого розпаковано папку).
  /// Часто персонаж є в імені .zip/.rar, а не у внутрішній папці (або навпаки),
  /// тож скануємо обидві назви.
  /// [originSeeds] maps a **source folder path** to what the caller knew about
  /// where it came from, in the same shape as [detectionHints] and for the same
  /// reason: one call can mix folders from several archives with folders the
  /// user dragged in, so provenance has to be per-folder rather than per-call.
  /// [knownCharacters] maps a source folder path to a character the caller was
  /// **told**, rather than one to guess at — in practice the mod page's own
  /// category. It replaces name detection for that folder instead of feeding
  /// it: guessing from a name is what this exists to avoid, and the two
  /// genuinely disagree (a Zhao skin named "Zhao Nicole" reads as Nicole,
  /// because the longest matching term wins). Same map shape as the two above,
  /// for the same reason. An unassigned value is told too: the folder is filed
  /// under Unassigned, and only a folder with no entry has its name read.
  /// [knownMembers] maps a source folder path to the member it was told, and is read only for a folder in
  /// [knownCharacters]: a folder in [knownCharacters] with no entry in [knownMembers] is filed under the whole agent.
  /// A folder whose name is read gets the member the name names.
  /// [targetNames] maps a source folder path to the mod folder name to install it as, in place of the source folder's own name.
  /// [itemOf] maps a source folder path to the archive or folder it was dropped as, for a call that mixes several:
  /// only mods from the same one are recorded as siblings. Null treats every folder as coming from one download.
  /// Counted in [WritesInFlight.shared] while it runs, so closing the app waits for the copy.
  Future<ImportResult> importMods(
    List<String> folderPaths, {
    Map<String, String>? detectionHints,
    Map<String, ModOriginSeed>? originSeeds,
    Map<String, String>? knownCharacters,
    Map<String, String?>? knownMembers,
    Map<String, String>? targetNames,
    Map<String, String>? itemOf,
  }) =>
      WritesInFlight.shared.track(() => _importMods(
            folderPaths,
            detectionHints: detectionHints,
            originSeeds: originSeeds,
            knownCharacters: knownCharacters,
            knownMembers: knownMembers,
            targetNames: targetNames,
            itemOf: itemOf,
          ));

  Future<ImportResult> _importMods(
    List<String> folderPaths, {
    Map<String, String>? detectionHints,
    Map<String, ModOriginSeed>? originSeeds,
    Map<String, String>? knownCharacters,
    Map<String, String?>? knownMembers,
    Map<String, String>? targetNames,
    Map<String, String>? itemOf,
  }) async {
    try {
      final (valid, _) = await validatePaths();
      if (!valid) {
        return const ImportResult.failed(ImportFailure.libraryNotConfigured);
      }

      // Only the folders that will actually be copied: one the library already
      // has is skipped below, so counting it would refuse an import over space
      // nothing was going to use.
      final toCopy = <String>[];
      for (final folderPath in folderPaths) {
        if (!await Directory(folderPath).exists()) continue;
        final target = Directory(path.join(modsPath!, targetNames?[folderPath] ?? path.basename(folderPath)));
        if (await target.exists()) continue;
        toCopy.add(folderPath);
      }
      final shortfall = await _spaceShortfall(toCopy);
      if (shortfall != null) return ImportResult.noSpace(shortfall);

      final importedMods = <String>[];
      final autoTags = <String, String>{};
      // Kept so the origin pass below can name the folder each mod came out of.
      final sourceOf = <String, String>{};
      // And what the copy actually laid down, which only the copy knows.
      final writtenBy = <String, List<InstalledFile>>{};
      final modsDir = Directory(modsPath!);

      if (!await modsDir.exists()) {
        await modsDir.create(recursive: true);
      }

      for (final folderPath in folderPaths) {
        final sourceDir = Directory(folderPath);
        if (!await sourceDir.exists()) continue;

        final modName = targetNames?[folderPath] ?? path.basename(folderPath);
        final targetPath = path.join(modsPath!, modName);
        final targetDir = Directory(targetPath);

        // Якщо мод вже існує, пропускаємо
        if (await targetDir.exists()) {
          continue;
        }

        // Locked, so a scan can't rename the old data folder while it is still being copied.
        writtenBy[modName] = await lockSidecar(targetPath, () => copyDirectory(sourceDir, targetDir));
        importedMods.add(modName);
        sourceOf[modName] = folderPath;
        await _recordTakenIn(
          targetDir,
          modName,
          autoTags,
          hint: detectionHints?[folderPath],
          knownCharacter: knownCharacters?[folderPath],
          knownMember: knownMembers?[folderPath],
        );
      }

      // After the copy loop, deliberately: duplicates are skipped above, so
      // generating a group id up front would leave a stale group-of-one behind
      // whenever N-1 folders already existed.
      String itemOfMod(String modName) => itemOf?[sourceOf[modName]] ?? '';
      final perItem = <String, int>{};
      for (final modName in importedMods) {
        perItem.update(itemOfMod(modName), (n) => n + 1, ifAbsent: () => 1);
      }
      final groups = {for (final entry in perItem.entries) entry.key: _originBuilder.siblingGroupFor(entry.value)};
      for (final modName in importedMods) {
        final seed = originSeeds?[sourceOf[modName]];
        if (seed == null) continue;
        await _recordOrigin(
          modName,
          _originBuilder.separate(
            seed: seed,
            sourceFolder: sourceOf[modName]!,
            siblingGroup: groups[itemOfMod(modName)],
            files: writtenBy[modName] ?? const <InstalledFile>[],
          ),
        );
      }

      return ImportResult(imported: importedMods, autoTags: autoTags);
    } catch (e) {
      _log.error('import failed', error: e);
      return const ImportResult.failed(ImportFailure.copyFailed);
    }
  }

  /// The record every folder newly taken into the library gets, by an import or by first run's bring in: its
  /// layer stores dropped, a fresh uid, and its character filed ([_fileImported]) into [autoTags].
  Future<void> _recordTakenIn(
    Directory targetDir,
    String modName,
    Map<String, String> autoTags, {
    String? hint,
    String? knownCharacter,
    String? knownMember,
  }) async {
    // Before anything looks in it: a shared folder can bring its data under the old name.
    await lockSidecar(targetDir.path, () => _metadata.service.adoptOldDir(targetDir.path));
    // The inbound origin block is dropped, so any layer's kept copies that came with the folder are bytes nothing can explain.
    await const LayerStore().discardAll(targetDir);
    // **An identity from the moment the folder exists**, whatever created
    // it: a folder dragged off a disk has no origin seed and so never
    // reaches the origin write, and a mod installed and updated in
    // one session must not wait for a scan to be identifiable. A copied
    // sidecar's uid is not inherited — `discardAll` above is the same
    // rule for the same reason, and the inbound block is dropped too.
    await _uids.assign(targetDir);
    // The character goes into the sidecar (and the config mirror) now, so it is a lasting category that survives a
    // rename rather than a guess made on every display.
    await _fileImported(modName, autoTags, hint: hint, knownCharacter: knownCharacter, knownMember: knownMember);
  }

  /// The real folders directly in ZZMI's Mods folder that first run offers to bring into the library: not hidden,
  /// not a link and not one of the app's own leftovers (`docs/first-run.md` §6). Sorted by name, ignoring case.
  /// Empty when the Mods folder is not set or doesn't exist; a Mods folder that can't be read throws its
  /// [FileSystemException], so the step says so rather than finding nothing.
  Future<List<BringInCandidate>> listBringInCandidates() async {
    await _removeBringInCopies();
    final found = [
      for (final folder in await foldersPutByHand())
        BringInCandidate(
          name: path.basename(folder),
          path: folder,
          isOff: isSkippedByZzmi(path.basename(folder)),
          character: guessCharacter(libraryNameFor(path.basename(folder))),
        ),
    ];
    found.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return found;
  }

  /// The paths of the real folders directly in ZZMI's Mods folder: not hidden, not a link and not one of the app's
  /// own leftovers. Empty when the Mods folder is not set or doesn't exist. One that can't be read throws its
  /// [FileSystemException].
  Future<List<String>> foldersPutByHand() async {
    final links = saveModsPath;
    if (links == null || links.isEmpty) return const [];
    final found = <String>[];
    try {
      await for (final entry in Directory(links).list(followLinks: false)) {
        final name = path.basename(entry.path);
        if (entry is! Directory || !isBringInName(name)) continue;
        if (await _platformService.isModLink(entry.path)) continue;
        found.add(entry.path);
      }
    } on PathNotFoundException {
      return const [];
    } on FileSystemException catch (error) {
      _log.warning('could not list the links folder', error: error, fields: {'folder': links});
      rethrow;
    }
    return found;
  }

  /// Moves [candidates] from ZZMI's Mods folder into the library, one at a time, and turns on again each that was
  /// on, without One at a time (`docs/first-run.md` §6). Returns an outcome for every candidate, in their order.
  ///
  /// [onStart] is told before each folder and [onProgress] after it. Before each folder, [shouldStop] is asked, and
  /// whether the app is closing ([WritesInFlight.closing]): once either says so, no more folders are moved, and the
  /// ones left are [BringInStatus.notStarted], still in the Mods folder as they were. The folder being moved always
  /// finishes. Counted in [WritesInFlight.shared], as an import is.
  Future<List<BringInOutcome>> bringInMods(
    List<BringInCandidate> candidates, {
    BringInStarted? onStart,
    BringInProgress? onProgress,
    bool Function()? shouldStop,
  }) =>
      WritesInFlight.shared.track(() async {
        _bringingIn = true;
        try {
          return await _bringInAll(candidates, onStart, onProgress, shouldStop);
        } finally {
          _bringingIn = false;
        }
      });

  Future<List<BringInOutcome>> _bringInAll(
    List<BringInCandidate> candidates,
    BringInStarted? onStart,
    BringInProgress? onProgress,
    bool Function()? shouldStop,
  ) async {
    final outcomes = <BringInOutcome>[];
    await _removeBringInCopies();
    final (valid, _) = await validatePaths();
    final autoTags = <String, String>{};
    for (final candidate in candidates) {
      if (WritesInFlight.shared.closing || (shouldStop?.call() ?? false)) break;
      onStart?.call(outcomes.length, candidates.length, candidate);
      final BringInOutcome outcome;
      if (valid) {
        outcome = await _bringIn(candidate, autoTags);
      } else {
        _files.warning('mod not brought in',
            fields: {'from': candidate.path, 'to': modsPath, 'reason': 'folders not set up'});
        outcome = BringInOutcome(candidate, BringInStatus.notMoved, failure: BringInFailure.failed);
      }
      outcomes.add(outcome);
      onProgress?.call(outcomes.length, candidates.length, outcome);
    }
    final started = outcomes.length;
    outcomes.addAll([
      for (final candidate in candidates.skip(started)) BringInOutcome(candidate, BringInStatus.notStarted),
    ]);
    _log.info('mods brought in', fields: {
      'on': outcomes.where((o) => o.status == BringInStatus.movedOn).length,
      'off': outcomes.where((o) => o.status == BringInStatus.movedOff).length,
      'refused': outcomes.where((o) => o.status == BringInStatus.enableRefused).length,
      'stayed': outcomes.where((o) => o.status == BringInStatus.notMoved).length,
      'not started': candidates.length - started,
    });
    return outcomes;
  }

  Future<BringInOutcome> _bringIn(BringInCandidate candidate, Map<String, String> autoTags) async {
    final library = modsPath!;
    final source = candidate.path;
    var target = path.join(library, candidate.libraryName);
    BringInOutcome stayed(BringInFailure failure,
        {Object? error, String? libraryName}) {
      _files.warning('mod not brought in', error: error, fields: {'from': source, 'to': target, 'reason': failure.name});
      return BringInOutcome(candidate, BringInStatus.notMoved,
          failure: failure,
          error: error,
          libraryName: libraryName);
    }

    late final String name;
    var how = 'rename';
    try {
      if (await FileSystemEntity.type(source, followLinks: false) != FileSystemEntityType.directory ||
          await _platformService.isModLink(source)) {
        return stayed(BringInFailure.gone);
      }
      final free = await _freeBringInName(candidate, library);
      if (free == null) return stayed(BringInFailure.failed);
      name = free;
      target = path.join(library, name);

      try {
        await _renameFolder(source, target);
      } on FileSystemException catch (error) {
        final kind = _platformService.moveFailureOf(error);
        if (kind != FolderMoveFailure.crossDevice) return stayed(bringInFailureOf(kind), error: error);
        how = 'copy';
        final failed = await _copyAcross(candidate, target, stayed);
        if (failed != null) return failed;
      }
    } catch (error) {
      return stayed(BringInFailure.failed, error: error);
    }
    _files.info('mod brought in', fields: {'from': source, 'to': target, 'how': how});
    return _turnOnBroughtIn(candidate, name, target, autoTags);
  }

  /// Deletes the hidden copies ([bringInCopyPrefix]) a bring-in closed during a copy left in the library: folders
  /// directly in it whose name starts with exactly that prefix, each logged. The original of each is still in the
  /// Mods folder, so nothing is lost. Run when the bring-in list is read, before a bring-in, and on the library's
  /// first read ([getModsInfo]) unless a bring-in is running; with [unlessBringingIn], one that starts meanwhile
  /// stops the sweep, since its copy has such a name.
  Future<void> _removeBringInCopies({bool unlessBringingIn = false}) async {
    final library = modsPath;
    if (library == null || library.isEmpty) return;
    final leftovers = <Directory>[];
    try {
      await for (final entry in Directory(library).list(followLinks: false)) {
        if (entry is Directory && path.basename(entry.path).startsWith(bringInCopyPrefix)) leftovers.add(entry);
      }
    } on FileSystemException {
      return;
    }
    for (final leftover in leftovers) {
      if (unlessBringingIn && _bringingIn) return;
      try {
        await leftover.delete(recursive: true);
        _files.info('unfinished copy removed', fields: {'path': leftover.path});
      } on FileSystemException catch (error) {
        _files.warning('unfinished copy not removed', error: error, fields: {'path': leftover.path});
      }
    }
  }

  /// A name for [candidate] in [library] that neither the library nor the Mods folder has, compared without letter
  /// case as an import compares names, so the link made for it never takes the place of another entry there. The
  /// candidate's own folder doesn't count. Null when [bringInNameLimit] numbers are all taken.
  Future<String?> _freeBringInName(BringInCandidate candidate, String library) async {
    final taken = <String>{};
    for (final folder in [library, saveModsPath!]) {
      try {
        await for (final entry in Directory(folder).list(followLinks: false)) {
          if (_platformService.samePath(entry.path, candidate.path)) continue;
          taken.add(path.basename(entry.path).toLowerCase());
        }
      } on PathNotFoundException {
        continue;
      }
    }
    return firstFreeName(candidate.libraryName, (name) async => taken.contains(name.toLowerCase()),
        limit: bringInNameLimit);
  }

  /// Records [name], a folder just brought into the library at [target], and turns it on again when it was on. From
  /// here on the folder is in the library whatever fails: a failure leaves it off, never reported as not moved.
  Future<BringInOutcome> _turnOnBroughtIn(
    BringInCandidate candidate,
    String name,
    String target,
    Map<String, String> autoTags,
  ) async {
    try {
      await _recordTakenIn(Directory(target), name, autoTags);
    } catch (error, stack) {
      _log.warning('brought-in mod not recorded',
          error: error, stack: stack, fields: {'mod': name, 'from': candidate.path, 'to': target});
    }
    if (candidate.isOff) return BringInOutcome(candidate, BringInStatus.movedOff, libraryName: name);

    BringInOutcome refused(BringInEnableRefusal why, [Object? error]) {
      _log.warning('brought-in mod left off',
          error: error, fields: {'from': candidate.path, 'to': target, 'reason': why.name});
      return BringInOutcome(candidate, BringInStatus.enableRefused, libraryName: name, enableRefusal: why, error: error);
    }

    try {
      await checkActivation(name);
      if (await activateMod(name)) return BringInOutcome(candidate, BringInStatus.movedOn, libraryName: name);
      return refused(BringInEnableRefusal.linkFailed);
    } on ShaderPlacementRefused catch (refusal) {
      return refused(BringInEnableRefusal.shaderFiles, refusal);
    } on NetworkLinkRefused catch (refusal) {
      return refused(BringInEnableRefusal.networkLink, refusal);
    } catch (error) {
      return refused(BringInEnableRefusal.failed, error);
    }
  }

  /// Copies [candidate] to [target] on another file system, or returns why it stayed. At no moment is the mod in
  /// neither place under a name ZZMI or the library reads:
  ///
  /// 1. a folder holding links is refused, since a copy doesn't make them again, and so is one the library's drive
  ///    has no room for;
  /// 2. the copy is made under a hidden name in the library and renamed into place. The original still loads from
  ///    the Mods folder, and the library has the mod off;
  /// 3. the original is renamed aside in the Mods folder under the app's temporary prefix, which ZZMI doesn't load.
  ///    When that fails the copy is removed and the original stays as it was; when the original is gone the copy is
  ///    kept as the mod, and when the copy can't be removed the mod is in both places, the library's copy off;
  /// 4. the original is deleted. When that fails it stays aside, logged.
  Future<BringInOutcome?> _copyAcross(
    BringInCandidate candidate,
    String target,
    BringInOutcome Function(BringInFailure failure,
            {Object? error, String? libraryName})
        stayed,
  ) async {
    final source = candidate.path;
    if (await _holdsLinks(source)) return stayed(BringInFailure.holdsLinks);
    if (await _spaceShortfall([source]) != null) return stayed(BringInFailure.noSpace);

    /// Whether [folder] is gone afterwards.
    Future<bool> remove(String folder) async {
      try {
        if (await Directory(folder).exists()) await Directory(folder).delete(recursive: true);
        return true;
      } catch (error) {
        _files.warning('copy left behind', error: error, fields: {'path': folder, 'from': source});
        return false;
      }
    }

    final copy = path.join(path.dirname(target), '$bringInCopyPrefix${path.basename(target)}');
    try {
      await remove(copy);
      await copyDirectory(Directory(source), Directory(copy));
    } catch (error) {
      await remove(copy);
      return stayed(BringInFailure.copyFailed, error: error);
    }
    try {
      await _renameFolder(copy, target);
    } on FileSystemException catch (error) {
      await remove(copy);
      return stayed(BringInFailure.failed, error: error);
    }

    final aside = await firstFreeName(
      path.join(path.dirname(source), '${temporaryLinkPrefix}bring-in.${candidate.name}'),
      (name) async => await FileSystemEntity.type(name, followLinks: false) != FileSystemEntityType.notFound,
      limit: bringInNameLimit,
    );
    try {
      if (aside == null) throw FileSystemException('no free name to set the original aside', source);
      await _renameFolder(source, aside);
    } on FileSystemException catch (error) {
      final kind = _platformService.moveFailureOf(error);
      if (kind == FolderMoveFailure.gone) {
        // The original went while it was copied, so the copy is the mod now.
        _files.warning('original gone before it was set aside', error: error, fields: {'from': source, 'to': target});
        return null;
      }
      if (!await remove(target)) {
        return stayed(BringInFailure.copyLeft, error: error, libraryName: path.basename(target));
      }
      return stayed(bringInFailureOf(kind), error: error);
    }
    try {
      await Directory(aside).delete(recursive: true);
    } catch (error) {
      // The mod is in the library; what is left of the original carries a name ZZMI skips.
      _files.warning('original not deleted', error: error, fields: {'path': aside, 'to': target});
    }
    return null;
  }

  /// Whether a link sits anywhere below [folder]. No link is followed.
  Future<bool> _holdsLinks(String folder) async {
    final pending = [folder];
    while (pending.isNotEmpty) {
      await for (final entry in Directory(pending.removeLast()).list(followLinks: false)) {
        if (entry is Link) return true;
        if (entry is! Directory) continue;
        // A Windows junction may list as a folder.
        if (await _platformService.isModLink(entry.path)) return true;
        pending.add(entry.path);
      }
    }
    return false;
  }

  /// The shortfall when the library volume cannot hold [folderPaths], or null to carry on.
  ///
  /// **The size is measured rather than estimated**: the files are already on
  /// disk in the temp directory the archive was unpacked into, so this is a
  /// walk of what the copy is about to write, to the byte.
  ///
  /// Null covers three unknowns and all of them proceed — nothing to copy, a
  /// size that could not be read, a free space that could not be read. Refusing
  /// an install that would have fitted leaves the user with a mod they cannot
  /// install and nothing to clear.
  Future<SpaceShortfall?> _spaceShortfall(List<String> folderPaths) async {
    if (folderPaths.isEmpty) return null;

    var required = 0;
    for (final folderPath in folderPaths) {
      final size = await _bytesUnder(Directory(folderPath));
      if (size == null) return null;
      required += size;
    }
    if (required <= 0) return null;

    final shortfall = spaceShortfallOf(required: required, available: await _freeSpace(modsPath!));
    if (shortfall != null) {
      _log.warning('refused for space', fields: {
        'required': shortfall.requiredBytes,
        'available': shortfall.availableBytes,
        'folders': folderPaths.length,
      });
    }
    return shortfall;
  }

  /// Every byte under [directory], or null if any of it could not be read.
  ///
  /// **A partial answer is null here, not a smaller number.** This decides
  /// whether an import fits, so a total short by one unreadable folder would
  /// approve a copy that then fills the disk — and running out of space partway
  /// through is the failure the preflight exists to avoid. "I don't know" leaves
  /// the check to skip itself, which is the safe way to be wrong.
  Future<int?> _bytesUnder(Directory directory) async {
    final size = await measureDirectory(directory.path);
    if (size.complete) return size.bytes;
    _files.debug('could not size a folder',
        fields: {'path': directory.path, 'unreadable': size.unreadable});
    return null;
  }

  /// Mods whose origin block could not be written, drained by the UI.
  ///
  /// Draining is what makes the report happen **once**: nothing re-attempts the
  /// write, because origin is recorded at ingest and never during a scan, so a
  /// failure that stayed in this list would have no second chance to be shown.
  final List<String> _originWriteFailures = [];

  /// Deduplicated: the origin write and the autofill target the same sidecar,
  /// so one read-only folder lands here twice and must be named once.
  List<String> takeOriginWriteFailures() {
    final failures = _originWriteFailures.toSet().toList();
    _originWriteFailures.clear();
    return failures;
  }

  /// The same question for the **scan-time backfill**, which has its own
  /// failures because it writes from a different place. Rules and I/O live in
  /// [ModMetadataRepository]; this is the public entry point.
  List<String> takeBackfillWriteFailures() =>
      _metadata.takeBackfillWriteFailures();

  Future<void> _recordOrigin(String modName, ModOrigin origin) async {
    final ok = await _metadata.recordOrigin(modName, origin);
    if (!ok) {
      _log.warning('could not record where a mod came from',
          fields: {'mod': modName, 'mod_id': origin.base?.modId});
      _originWriteFailures.add(modName);
    }
  }

  /// Installs [folderPaths] as subfolders of a single new mod named [modName]
  /// (e.g. a mod plus a dependency folder that must sit beside it). The whole
  /// `<modName>` folder is what gets activated. Returns the same
  /// [ImportResult] as [importMods] so callers can share result handling.
  ///
  /// [origin] describes where the merged folders came from. Scalar rather than a map because this produces exactly one mod — and for the same reason it never carries a sibling group.
  /// [knownCharacter] is the same fact `importMods` takes per folder: a character the caller was told rather than one to guess at, Unassigned included, replacing name detection when it is set.
  /// [knownMember] goes with it, as `importMods`' `knownMembers` does, and is read only when [knownCharacter] is set.
  /// Counted in [WritesInFlight.shared], as [importMods] is.
  Future<ImportResult> importCombinedMod(
    List<String> folderPaths,
    String modName, {
    String? detectionHint,
    ModOriginSeed? origin,
    String? knownCharacter,
    String? knownMember,
  }) =>
      WritesInFlight.shared.track(() => _importCombinedMod(
            folderPaths,
            modName,
            detectionHint: detectionHint,
            origin: origin,
            knownCharacter: knownCharacter,
            knownMember: knownMember,
          ));

  Future<ImportResult> _importCombinedMod(
    List<String> folderPaths,
    String modName, {
    String? detectionHint,
    ModOriginSeed? origin,
    String? knownCharacter,
    String? knownMember,
  }) async {
    try {
      final (valid, _) = await validatePaths();
      if (!valid) {
        return const ImportResult.failed(ImportFailure.libraryNotConfigured);
      }

      final modsDir = Directory(modsPath!);
      if (!await modsDir.exists()) {
        await modsDir.create(recursive: true);
      }

      final targetPath = path.join(modsPath!, modName);
      final targetDir = Directory(targetPath);
      // Existing mod with this name — treat as a duplicate (nothing installed).
      if (await targetDir.exists()) {
        return const ImportResult.nothing();
      }

      // Before the folder is created, so a refusal leaves the library exactly
      // as it was.
      final shortfall = await _spaceShortfall(folderPaths);
      if (shortfall != null) return ImportResult.noSpace(shortfall);

      await targetDir.create(recursive: true);

      var copied = 0;
      final copiedFolders = <String>[];
      final written = <InstalledFile>[];
      for (final folderPath in folderPaths) {
        final sourceDir = Directory(folderPath);
        if (!await sourceDir.exists()) continue;
        final subFolder = path.basename(folderPath);
        written.addAll(installedFilesUnderPrefix(
          await copyDirectory(
            sourceDir,
            Directory(path.join(targetPath, subFolder)),
          ),
          // Each source lands in its own subfolder of the mod, so the copy's
          // paths are relative to that and have to be lifted to the mod root.
          subFolder,
        ));
        copiedFolders.add(folderPath);
        copied++;
      }
      // As above: whatever came with these folders, nothing now says what it is.
      await const LayerStore().discardAll(targetDir);

      // Nothing usable was copied — roll back the empty mod folder.
      if (copied == 0) {
        try {
          await targetDir.delete(recursive: true);
        } catch (_) {}
        return const ImportResult.failed(ImportFailure.nothingUsable);
      }

      if (origin != null) {
        await _recordOrigin(
          modName,
          _originBuilder.combined(
            seed: origin,
            sourceFolders: copiedFolders,
            files: written,
          ),
        );
      }

      final autoTags = <String, String>{};
      await _fileImported(
        modName,
        autoTags,
        hint: detectionHint,
        knownCharacter: knownCharacter,
        knownMember: knownMember,
      );

      return ImportResult(imported: [modName], autoTags: autoTags);
    } catch (e) {
      _log.error('combined import failed', error: e);
      return const ImportResult.failed(ImportFailure.copyFailed);
    }
  }

  /// Makes the new folder [modName] of a base with a patch on top: the base fetched for it ([base], its files by its
  /// layout), the patch's files ([patchSources], each source folder to the subfolder it lands in, as
  /// `PlannedMod.sources`) placed over it with each base file a patch file replaces kept in the base's layer store, and
  /// then one record of both (`docs/applying-updates.md`, An install makes its folder base first).
  ///
  /// [baseRecord] is the base as the user named it, recorded with [baseFile] and [baseMd5]; [patchLayer] is the
  /// patch's own layer, its files and uid filled in here. [hint], [knownCharacter] and [knownMember] file the
  /// character as `importMods` does.
  ///
  /// A name another folder has taken since it was picked is refused and that folder left alone, asked once at the start
  /// and again right before the folder is made; so is a write that would not fit. A write that fails part-way, the
  /// record included, removes the folder it made and only that one. Counted in
  /// [WritesInFlight.shared], as [importMods] is.
  Future<PatchOverBaseResult> importPatchOverBase(
    String modName, {
    required UpdatePreview base,
    required ModDownload baseRecord,
    required GbFile baseFile,
    required String? baseMd5,
    required Map<String, String> patchSources,
    required ModDownload patchLayer,
    String? hint,
    String? knownCharacter,
    String? knownMember,
  }) =>
      WritesInFlight.shared.track(() => _importPatchOverBase(
            modName,
            base: base,
            baseRecord: baseRecord,
            baseFile: baseFile,
            baseMd5: baseMd5,
            patchSources: patchSources,
            patchLayer: patchLayer,
            hint: hint,
            knownCharacter: knownCharacter,
            knownMember: knownMember,
          ));

  Future<PatchOverBaseResult> _importPatchOverBase(
    String modName, {
    required UpdatePreview base,
    required ModDownload baseRecord,
    required GbFile baseFile,
    required String? baseMd5,
    required Map<String, String> patchSources,
    required ModDownload patchLayer,
    String? hint,
    String? knownCharacter,
    String? knownMember,
  }) async {
    final (valid, _) = await validatePaths();
    if (!valid) return const PatchOverBaseFailed(error: 'the library folder is not set or not there');
    final targetDir = Directory(path.join(modsPath!, modName));
    if (await FileSystemEntity.type(targetDir.path, followLinks: false) != FileSystemEntityType.notFound) {
      _log.warning('a new folder for a patch was taken before it was made', fields: {'mod': modName});
      return const PatchOverBaseNameTaken();
    }
    if (await _spaceShortfall([...base.sources.values, ...patchSources.keys]) case final shortfall?) {
      return PatchOverBaseNoRoom(shortfall);
    }
    final baseModId = baseRecord.modId;
    if (baseModId == null) throw ArgumentError.value(baseRecord, 'baseRecord', 'names no mod page');

    var made = false;
    try {
      // Every patch file, by the key it is compared under, with its file in the unpack and the spelling it came in.
      final patch = <String, ({File source, String spelling})>{};
      for (final MapEntry(key: dir, value: prefix) in patchSources.entries) {
        final contents = await readWholeFolderContents(Directory(dir));
        if (contents == null) throw FileSystemException('could not read the patch', dir);
        for (final key in contents.files) {
          final spelling = contents.onDisk(key);
          final full = prefix.isEmpty ? spelling : '$prefix/$spelling';
          patch[normalizeIniPath(full)] = (source: File(path.join(dir, spelling)), spelling: full);
        }
      }
      final placement = placementOverBase(base, patch.keys);
      // The fetch's check refused a placement that needs a choice before this was called, so one here is a failure.
      if (placement.needsChoice) throw StateError('the patch has no single place over its base');

      // Both made before the folder, so nothing in it is ever filed under a uid the record does not name.
      final baseUid = newLayerUid(const {});
      final patchUid = newLayerUid({baseUid});
      // Asked again right before the folder is made, since reading the patch took time: a folder made meanwhile is
      // someone else's, refused and left alone.
      if (await FileSystemEntity.type(targetDir.path, followLinks: false) != FileSystemEntityType.notFound) {
        _log.warning('a new folder for a patch was taken before it was made', fields: {'mod': modName});
        return const PatchOverBaseNameTaken();
      }
      await targetDir.create();
      made = true;
      final written = await copyByLayout(base, targetDir);
      // Before the patch: it drops every layer store in the folder, and the patch's step fills the base's.
      await _recordTakenIn(targetDir, modName, {}, hint: hint, knownCharacter: knownCharacter, knownMember: knownMember);

      final after = await readFolderContents(targetDir);
      const store = LayerStore();
      final placed = <InstalledFile>[];
      for (final MapEntry(:key, value: file) in patch.entries) {
        final target = placement.mapping[key] ?? key;
        final over = await placeFileOver(
          store: store,
          modFolder: targetDir,
          source: file.source,
          onDisk: spellingOver(after, target, file.spelling),
          keepUnder: baseUid,
        );
        placed.add(over.file);
      }

      final origin = withPatchShape(
        ModOrigin(
          source: gameBananaSource,
          provenance: OriginProvenance.downloaded,
          installedAt: DateTime.now().toUtc(),
          ingest: ingestAfterUpdate(base.layout, const ModIngest()),
          downloads: [patchLayer.copyWith(uid: patchUid, files: placed)],
        ),
        base: baseRecord
            .withUid(baseUid)
            .updatedTo(modId: baseModId, file: baseFile, archiveMd5: baseMd5, files: written),
      );
      final recorded = await updateModOrigin(modName, (_) => origin);
      if (!recorded.ok) throw StateError('the record was not written: ${recorded.name}');

      _log.info('made a new folder of a base with a patch on top',
          fields: {'mod': modName, 'base_files': written.length, 'patch_files': placed.length});
      return PatchOverBaseMade(modName);
    } catch (e) {
      _log.error('could not make a new folder of a base with a patch on top', error: e, fields: {'mod': modName});
      final error = '$e';
      if (!made) return PatchOverBaseFailed(error: error);
      // Never linked and never snapshotted, so deleting it for good is the whole way back, the config keys the
      // character filing set included.
      final removal = await deleteMod(modName, forGood: true, deleteSnapshots: true);
      if (removal.status == DeleteStatus.deleted || removal.status == DeleteStatus.missing) {
        return PatchOverBaseFailed(error: error);
      }
      _log.error('could not remove a half-made folder', fields: {'mod': modName, 'status': removal.status.name});
      return PatchOverBaseFailed(leftBehind: true, error: error);
    }
  }

  /// Files a freshly imported [modName] and records its character in [autoTags]. A [knownCharacter], Unassigned
  /// included, is filed with [knownMember] and replaces detection; without one, the character and member come from
  /// the mod's name, then from [hint].
  Future<void> _fileImported(
    String modName,
    Map<String, String> autoTags, {
    String? hint,
    String? knownCharacter,
    String? knownMember,
  }) async {
    final String? characterId;
    final String? member;
    if (knownCharacter != null) {
      characterId = storedCharacterId(knownCharacter);
      member = knownMember;
    } else {
      final detected = _detectCharacterFromName(modName, extraNames: [if (hint != null && hint.isNotEmpty) hint]);
      characterId = detected?.characterId;
      member = detected?.member;
    }
    if (characterId == null) return;
    await setModCharacter(modName, characterId, member: member);
    autoTags[modName] = characterId;
  }

  /// The character, and the member, the app would file a mod under from its name, and from [hint] (the archive's
  /// name) when the name holds none. A guess for the import review to show, never a fact: the user confirms or changes
  /// it before anything is written.
  CharacterDetection? guessCharacter(String name, {String? hint}) =>
      _detectCharacterFromName(name, extraNames: [if (hint != null && hint.isNotEmpty) hint]);

  /// Визначає персонажа за назвами моду — спершу за назвою папки, далі за
  /// [extraNames] (зазвичай ім'я архіву). Раніше метод також сканував вміст
  /// .ini файлів та імена підпапок, але назви персонажів там не стандартизовані
  /// (випадкові коментарі, назви клавіш тощо), тож це давало хибні збіги —
  /// зокрема підрядок "norma" у "NormalMap" чіпляв Норму. Назви файлів/папок —
  /// найнадійніший сигнал, тому визначаємо лише за ними.
  /// The first name that finds a character gives the member too.
  CharacterDetection? _detectCharacterFromName(String modName, {List<String> extraNames = const []}) {
    for (final name in [modName, ...extraNames]) {
      final detected = detectCharacter(name);
      if (detected != null) return detected;
    }
    // Debug, not info: this fires for every untagged mod on every scan, and a
    // library with a dozen of them would otherwise bury the scan summary.
    _log.debug('no character detected', fields: {'mod': modName});
    return null;
  }

  /// Tags every untagged mod whose folder name names a character, and answers `folder name → (character id, member)`
  /// for each one it tagged.
  ///
  /// A name naming a member files the mod under that member, and one naming only the agent under the whole agent.
  /// [tag] writes each folder's tag in place of [setModCharacter], so a caller can mark the write.
  Future<Map<String, ({String characterId, String? member})>> autoTagAllMods({
    Future<bool> Function(String modName, String characterId, String? member)? tag,
  }) async {
    try {
      final modNames = await scanMods();
      final autoTags = <String, ({String characterId, String? member})>{};

      for (final modName in modNames) {
        // Skip mods that already have a character. The in-folder sidecar wins
        // (so a shared mod's tag isn't clobbered), then the legacy config tag.
        final modFolder = path.join(modsPath!, modName);
        final existingMeta = await _metadata.read(modFolder);
        final existingTag = (existingMeta?.characterId != null && existingMeta!.characterId!.isNotEmpty)
            ? existingMeta.characterId
            : _configService.modCharacterTags[modName];
        if (!isUnassignedCharacterId(existingTag)) {
          continue;
        }

        // Автоматично визначаємо тег з назви
        final detected = _detectCharacterFromName(modName);
        if (detected != null) {
          // Writes the in-folder sidecar and mirrors to config.json.
          if (tag != null) {
            await tag(modName, detected.characterId, detected.member);
          } else {
            await setModCharacter(modName, detected.characterId, member: detected.member);
          }
          autoTags[modName] = (characterId: detected.characterId, member: detected.member);
        }
      }

      return autoTags;
    } catch (e) {
      return {};
    }
  }

  /// The keybinds of the mod whose folder in the library is [modId].
  Future<List<KeybindInfo>?> getModKeybinds(String modId) async {
    try {
      return modsPath == null ? null : (await _keybindsOf([modId])).single;
    } catch (e) {
      return null;
    }
  }

  /// The keybinds of each mod folder of [modIds], in their order, read off the UI isolate by [readKeybinds].
  ///
  /// Parsed again unless the cached entry's stamp equals the folder's and is
  /// settled. A folder that cannot be read keeps its cached keys.
  Future<List<List<KeybindInfo>>> _keybindsOf(List<String> modIds) async {
    final folders = [for (final id in modIds) path.join(modsPath!, id)];
    final cached = [for (final folder in folders) _keybindCache[folder]];
    final dropped = <String>{};
    _droppedInReads.add(dropped);
    try {
      final reads = await readKeybinds([
        for (final (i, folder) in folders.indexed)
          (folder: folder, known: (cached[i]?.settled ?? false) ? cached[i]!.stamp : null),
      ]);
      return [
        for (final (i, read) in reads.indexed)
          if (read.keys case final keys?)
            _keepKeybinds(folders[i], keys, dropped.contains(folders[i]) ? null : read.stamp)
          else
            cached[i]?.keys ?? <KeybindInfo>[],
      ];
    } finally {
      _droppedInReads.remove(dropped);
    }
  }

  /// [keys], kept for the next read when there is a [stamp] to keep them under.
  List<KeybindInfo> _keepKeybinds(String folder, List<KeybindInfo> keys, IniFilesStamp? stamp) {
    if (stamp != null) _keybindCache[folder] = (stamp: stamp, keys: keys, settled: stamp.settled);
    return keys;
  }

  /// What each `.ini` ZZMI loads from the mod folder `modId` holds of the app's own key comments, by its path inside
  /// the folder with `/` separators. A file that cannot be read as UTF-8 is left out, and so is a folder that cannot
  /// be listed.
  Future<Map<String, IniKeyState>> inspectKeyFiles(String modId) async {
    final folder = _keyFolder(modId);
    if (folder == null) return {};
    final states = <String, IniKeyState>{};
    try {
      for (final full in await IniParserService.listLoadedIniFiles(folder)) {
        final relative = path.posix.joinAll(path.split(path.relative(full, from: folder)));
        if (await IniKeyFiles.inspect(full) case final state?) states[relative] = state;
      }
    } on FileSystemException {
      return states;
    }
    return states;
  }

  /// Writes [edits], by file (a path inside the mod folder with `/` separators), into the mod's `.ini` files and
  /// drops the mod's cached keys. The caller holds the mod in `whileWritingMod`.
  Future<List<IniFileWrite>> writeKeyFiles(String modId, Map<String, List<IniKeyEdit>> edits) async {
    final results = <IniFileWrite>[];
    final folder = _keyFolder(modId);
    try {
      for (final entry in edits.entries) {
        final full = folder == null ? null : _keyFile(folder, entry.key);
        results.add(
          full == null
              ? IniFileWrite(entry.key, IniWriteStatus.failed)
              : await IniKeyFiles.write(full, entry.key, entry.value),
        );
      }
    } finally {
      invalidateKeybinds(modId);
    }
    return results;
  }

  String? _keyFolder(String modId) => modsPath == null ? null : path.join(modsPath!, modId);

  /// [relative] below [folder], or null when it would leave it.
  String? _keyFile(String folder, String relative) {
    final full = path.normalize(path.joinAll([folder, ...relative.split('/')]));
    return path.isWithin(folder, full) ? full : null;
  }

  /// Drops a single mod's cached keybinds (call after editing its .ini).
  void invalidateKeybinds(String modId) {
    final library = modsPath;
    if (library == null) return;
    final folder = path.join(library, modId);
    _keybindCache.remove(folder);
    for (final dropped in _droppedInReads) {
      dropped.add(folder);
    }
  }

  /// Adds each mod's parsed keybinds to it, over the flat library list.
  ///
  /// Takes the flat list rather than the character groups because the grouping
  /// is not a partition — a mod appears under its character *and* under "all" —
  /// so a per-group walk parses and rebuilds the same folder several times to
  /// reach the same answer. Every mod here is distinct, so the parse count is
  /// the mod count.
  ///
  /// Returns the list unchanged if the parse fails: keybinds are something a
  /// card *shows*, and a library that renders without them beats no library.
  Future<List<ModInfo>> enrichModsWithKeybinds(List<ModInfo> mods) async {
    try {
      if (modsPath == null) return mods;
      final parsed = await _keybindsOf([for (final mod in mods) mod.id]);

      return [
        for (final (i, mod) in mods.indexed)
          parsed[i].isEmpty ? mod : mod.copyWith(keybinds: parsed[i]),
      ];
    } catch (e) {
      return mods;
    }
  }
}

/// Another copy of a mod, whose link of the mod's name an enable replaces ([ModManagerService.activateMod]).
typedef _OtherCopy = ({String folder, String uid, String? stillOnThrough});
