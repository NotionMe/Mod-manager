import 'dart:io';
import 'package:path/path.dart' as path;
import '../models/character_info.dart';
import '../models/mod_metadata.dart';
import '../models/mod_origin.dart';
import '../utils/path_helper.dart';
import '../utils/shipped_preview.dart';
import '../utils/zzz_characters.dart';
import 'gamebanana/remote_mod_metadata.dart';
import 'http/image_fetcher.dart';
import 'layer_moves.dart';
import 'layer_store.dart';
import 'log/logger.dart';
import 'metadata_autofill.dart';
import 'mod_metadata_service.dart';
import 'mod_uid.dart';
import 'origin_backfill.dart';
import 'origin_write.dart';
import 'writes_in_flight.dart';

/// The slice of `ConfigService` this repository needs: the legacy per-mod
/// character tag mirror in `config.json`.
///
/// Declared as a role rather than taking the whole `ConfigService` because that
/// class writes to the real `<appData>/config.json` on construction and on
/// every setter. A test that passed the real thing would overwrite the
/// developer's own library paths, active mods and favourites.
abstract class ModCharacterTagStore {
  Map<String, String> get modCharacterTags;
  Future<bool> setModCharacterTag(String modId, String characterId);
  Future<bool> removeModCharacterTag(String modId);
}

/// Metadata persistence for a mod library: the policy layer between the raw
/// sidecar I/O of [ModMetadataService] and the rest of [ModManagerService].
///
/// The split is by *responsibility*, not size:
///
/// - [ModMetadataService] knows where a sidecar lives and how to read/write it.
///   It has no opinions and no other collaborators.
/// - **This class** owns the rules — legacy migration, what "no character"
///   means on disk, which image paths are storable, recording the origin block
///   and backfilling it offline.
/// - `ModManagerService` assembles a `ModInfo` from this plus link state and
///   config, and does everything else about mods.
///
/// Everything it depends on is injected, so the rules are testable without a
/// configured library: pass a temp dir through [modsPath] and the whole class
/// works against real files with no app state. That matters because the pieces
/// most likely to be quietly wrong — the `source_url` → `mod_id` parse, the
/// confidence tiers — reach disk through [loadOrMigrate], and they need tests
/// that don't require a running app. The decisions themselves live one level
/// further out still, in [OriginBackfill], which needs no filesystem at all.
final Logger _log = Logger('metadata');

class ModMetadataRepository {
  final ModCharacterTagStore _tagStore;
  final ModMetadataService _service;
  final String? Function() _modsPath;
  final String Function() _legacyImagesPath;
  final OriginBackfill _backfill;

  /// Gives a mod that predates identities one, on the scan — see
  /// [loadOrMigrate].
  final ModUid _uids;

  /// Mods whose scan-time origin backfill could not be written, drained by the
  /// UI once it has reported them.
  ///
  /// Refilled by every scan, so the warning repeats while the problem lasts —
  /// the mod cannot be checked for updates until the folder is writable, and a
  /// once-per-session notice would make a permanent problem look transient.
  final Set<String> _backfillWriteFailures = {};

  List<String> takeBackfillWriteFailures() {
    final failures = _backfillWriteFailures.toList()..sort();
    _backfillWriteFailures.clear();
    return failures;
  }

  ModMetadataRepository(
    this._tagStore, {
    required this._modsPath,
    ModMetadataService? service,
    String Function()? legacyImagesPath,
    OriginBackfill? backfill,
    this._imageFetcher,
    ModUid? uids,
  })  : _uids = uids ?? ModUid(service: service),
        _service = service ?? ModMetadataService(),
        _legacyImagesPath = legacyImagesPath ?? PathHelper.getModImagesPath,
        _backfill = backfill ?? const OriginBackfill();

  /// Fetches preview images for [applyRemoteMetadata]. Built on first use so a
  /// repository that never autofills — every test of the rules above, and every
  /// launch of a user who doesn't open the marketplace — opens no http client.
  ImageFetcher? _imageFetcher;
  ImageFetcher get _fetcher => _imageFetcher ??= HttpImageFetcher();

  /// The raw sidecar I/O layer. Exposed because the edit dialog imports gallery
  /// images directly through it.
  ModMetadataService get service => _service;

  /// Reads a mod's sidecar, or null when it has none / can't be parsed.
  Future<ModMetadata?> read(String modFolder) => _service.read(modFolder);

  /// A mod's origin block as it is on disk now, or null when it has none or no library is configured.
  Future<ModOrigin?> readOrigin(String modName) async {
    final modFolder = _folderOf(modName);
    if (modFolder == null) return null;
    return (await _service.read(modFolder))?.origin;
  }

  /// Absolute path of a mod folder, or null when no library is configured.
  String? _folderOf(String modName) {
    final root = _modsPath();
    return root == null ? null : path.join(root, modName);
  }

  /// Loads a mod's metadata sidecar, bringing it up to date on the way past.
  ///
  /// **The identity comes first, and it is the one piece of catch-up common to
  /// both branches below.** A mod installed by this build is given one at
  /// ingest; a library that predates that gets one here, one write per mod and
  /// then never again. It has to be the whole library rather than the mods that
  /// happen to need it, because what needs it is a *later* event — the first
  /// snapshot, taken long after any rename that would have stranded it.
  ///
  /// Two further pieces of catch-up work hang off this, and they are
  /// **siblings on opposite branches** rather than one pipeline:
  ///
  /// - A mod that *has* a sidecar may still predate the origin block, but it
  ///   does carry a `source_url` — so it goes to [OriginBackfill].
  /// - A mod that has *no* sidecar has no `source_url` either (the field only
  ///   exists in the file that's missing), so there is nothing to backfill; what
  ///   it may have is pre-sidecar storage — a character tag in config.json, an
  ///   image in the app-data `mod_images/` dir — which the legacy migration
  ///   below pulls into the mod folder and writes once.
  ///
  /// Reading that as one migration chained after another is the trap: the
  /// backfill would sit on a branch where `source_url` is null by construction
  /// and never fire at all.
  ///
  /// Best-effort on both paths: if the folder can't be written, the resolved
  /// values still come back in memory so the app works against a read-only
  /// library.
  Future<ModMetadata> loadOrMigrate(String modName, String modFolder) async {
    if (await _service.hasOldDir(modFolder)) {
      await lockSidecar(modFolder, () => _service.adoptOldDir(modFolder));
    }
    var existing = await _service.read(modFolder);

    // **Idempotent and offline**, the two properties every migration here has
    // to have: a mod that already has one is a read and nothing more, and this
    // needs no network on a path that runs at every launch. A folder that
    // cannot be written keeps working without one — it simply has no saved
    // versions, which is true rather than approximate.
    if (existing != null && existing.uid == null) {
      final uid = await _uids.assign(Directory(modFolder));
      if (uid != null) existing = existing.copyWith(uid: uid);
    }

    if (existing != null) {
      return _nameLayers(modFolder, await _backfillOrigin(modName, modFolder, existing));
    }

    // No sidecar yet — gather legacy data to migrate. config.json may hold the
    // runtime "unknown" placeholder; that means "untagged", so it migrates to
    // absence rather than being copied onto disk as a real character.
    final legacyChar = storedCharacterId(_tagStore.modCharacterTags[modName]);
    String? migratedImageRel;
    try {
      final legacyImage = File(path.join(_legacyImagesPath(), '$modName.png'));
      if (await legacyImage.exists()) {
        migratedImageRel = await _service.importImageFile(modFolder, legacyImage.path);
      }
    } catch (e) {
      // Ignore: app-data image is optional.
    }

    final migrated = ModMetadata(
      characterId: legacyChar,
      images: migratedImageRel != null ? [migratedImageRel] : const [],
    );

    // **The identity goes in the same write as the legacy data**, so a folder
    // with nothing to migrate is still identified without a second pass over
    // it. That does mean every mod folder now gets a sidecar, where the rule
    // used to be "only when there is something to preserve" — deliberately: an
    // identity *is* something to preserve, and a folder that waits for its
    // first snapshot to get one is a folder whose history a rename in the
    // meantime would have stranded.
    final identified = migrated.copyWith(uid: ModUid.newUid());
    // Read again under the lock: a sidecar written since the read above is another writer's, and is kept.
    final landed = await lockSidecar(modFolder, () async {
      if (await _service.read(modFolder) case final written?) return written;
      return await _service.write(modFolder, identified) ? identified : null;
    });
    if (landed != null && !identical(landed, identified)) return landed;
    if (landed != null) {
      // **Only now**, and only on a write that landed. A migration is not done
      // until the sidecar naming the copy is on disk: delete the source before
      // that and a failed write loses the image entirely, since the copy inside
      // the folder is referenced by nothing and read by nothing.
      if (migratedImageRel != null) await _dropLegacyImage(modName);
      return identified;
    }

    // Unwritable, so the values still come back in memory — without the
    // identity, because nothing could be filed under one that is not on disk.
    return migrated;
  }

  /// Gives every layer of the stack a uid and every patch base-relative roles, and saves that, for a record written
  /// before layers had them; then converts a development build's `replaced/` stores onto those uids.
  ///
  /// After the backfill, so a base it derived is named in the same pass. Read again under the lock, so an edit
  /// saved meanwhile is kept. A folder that cannot be written keeps its layers unnamed, in memory too: a uid that
  /// is not on disk would be a different one on the next scan. The conversion runs outside the lock and only when
  /// `replaced/` is there, one `stat` per mod per scan.
  Future<ModMetadata> _nameLayers(String modFolder, ModMetadata existing) async {
    final named = await _namedLayers(modFolder, existing);
    if (named.origin case final origin?) {
      if (await LayerStore.legacyRootOf(Directory(modFolder)).exists()) {
        await const LayerStore().convertLegacy(Directory(modFolder), origin);
      }
    }
    return named;
  }

  Future<ModMetadata> _namedLayers(String modFolder, ModMetadata existing) async {
    final origin = existing.origin;
    if (origin == null || identical(withLayersInLine(origin), origin)) return existing;
    try {
      return await lockSidecar(modFolder, () async {
        final fresh = await _service.read(modFolder) ?? existing;
        final stack = fresh.origin;
        if (stack == null) return existing;
        final named = withLayersInLine(stack);
        if (identical(named, stack)) return fresh;
        final updated = fresh.withOrigin(named);
        if (await _service.write(modFolder, updated)) return updated;
        _log.warning('could not name the layers of a mod', fields: {'folder': modFolder});
        return existing;
      });
    } catch (e) {
      _log.warning('could not name the layers of a mod', error: e, fields: {'folder': modFolder});
      return existing;
    }
  }

  /// Removes one mod's image from the legacy app-data directory, now that the
  /// mod folder holds it.
  Future<void> _dropLegacyImage(String modName) async {
    try {
      final legacy = File(path.join(_legacyImagesPath(), '$modName.png'));
      if (await legacy.exists()) await legacy.delete();
    } catch (e) {
      // Wasted bytes, not a failed migration: the sidecar naming the copy is
      // already written, so the mod is fine and the sweep will get this later.
      _log.debug('could not remove a migrated legacy image',
          fields: {'mod': modName, 'reason': '$e'});
    }
  }

  /// Deletes every file in `<appData>/mod_images/` that nothing can reach.
  ///
  /// **The legacy directory has exactly one reader** — the migration in
  /// [loadOrMigrate], on the branch taken only when a mod has no sidecar. So a
  /// file there is reachable if and only if the mod it names still exists *and*
  /// still has no sidecar. Everything else is dead weight:
  ///
  /// - the mod was renamed or deleted, so no scan will ever look for that name
  ///   again (the reason this accumulates at all: the store is keyed by folder
  ///   name and a rename is not an event this app sees);
  /// - or the mod has a sidecar, so the migration branch is never taken for it
  ///   and its images come from the sidecar or a shipped preview.
  ///
  /// Measured on a real library before this existed: 17 files, **33 MB**, and
  /// not one of them named a mod that still existed. It ran once per install
  /// forever, because nothing deleted the source it had copied.
  ///
  /// [modNames] is the scan that has just finished, so this is decided against
  /// what is on disk rather than against a stale list. Returns how many files
  /// went, for a caller that wants to say so.
  Future<int> sweepLegacyImages(Iterable<String> modNames) async {
    final dir = Directory(_legacyImagesPath());
    if (!await dir.exists()) return 0;
    final live = modNames.toSet();
    var removed = 0;
    var bytes = 0;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final modName = path.basenameWithoutExtension(entity.path);
        if (live.contains(modName) &&
            !await _service.hasSidecar(_folderOf(modName)!)) {
          continue; // still the only copy of this mod's image
        }
        try {
          bytes += await entity.length();
          await entity.delete();
          removed++;
        } catch (e) {
          _log.debug('could not remove an unreachable legacy image',
              fields: {'file': path.basename(entity.path), 'reason': '$e'});
        }
      }
    } catch (e) {
      _log.warning('could not sweep the legacy image directory', error: e);
      return removed;
    }
    // One line for the whole sweep, not one per file: it is a bulk cleanup, and
    // after the first run there is nothing left for it to do.
    if (removed > 0) {
      _log.info('removed legacy images nothing could reach',
          fields: {'files': removed, 'bytes': bytes});
    }
    return removed;
  }

  /// Derives an origin block for an already-sidecar'd mod that predates one,
  /// and persists it. Returns the metadata to use either way.
  ///
  /// Writes **only** when something was actually derived, which is what keeps
  /// this off the hot path: an untracked mod costs one string parse per scan
  /// and no I/O, and a mod that has been backfilled once no longer qualifies,
  /// so the folder walk never runs for it again.
  /// [modName] rides along only so a failure is reported by the name the user
  /// knows the mod by rather than its full path.
  Future<ModMetadata> _backfillOrigin(
    String modName,
    String modFolder,
    ModMetadata existing,
  ) async {
    try {
      final modId = OriginBackfill.recoverableModId(existing);
      if (modId == null) return existing;

      final installedAt = await _backfill.probeInstallDate(modFolder);

      // Re-read before writing, and re-check the decision against what came
      // back. The probe above walks the whole mod folder, and that await is a
      // window the rest of the app runs inside: a scan is kicked off after
      // every toggle and rename, so the user confirming the edit dialog can
      // land a `save()` mid-walk. Writing back the copy read *before* the walk
      // would then quietly revert their description and tags — the one class of
      // damage this file exists to prevent. Contributing only the machine-owned
      // key to whatever is on disk now costs one extra read, once per mod.
      return await lockSidecar(modFolder, () async {
        final fresh = await _service.read(modFolder) ?? existing;
        if (OriginBackfill.recoverableModId(fresh) != modId) return fresh;

        final updated = fresh.withOrigin(
          OriginBackfill.merge(
            existing: fresh.origin,
            modId: modId,
            installedAt: installedAt,
          ),
        );

        // Best-effort: an unwritable folder still yields the derived identity in
        // memory, and loses it on restart. Retried on every scan rather than
        // suppressed — a successful write stops the mod qualifying above, so only
        // failing mods pay the walk, measured at 0.51 ms each.
        if (!await _service.write(modFolder, updated)) {
          _backfillWriteFailures.add(modName);
          // The base's uid stays as it is on disk: one minted for a write that did not land would differ next scan.
          final unsaved = updated.origin!;
          return updated.withOrigin(unsaved.copyWith(downloads: [
            unsaved.downloads.first.withUid(fresh.origin?.base?.uid),
            ...unsaved.patches,
          ]));
        }
        return updated;
      });
    } catch (e) {
      _log.warning('origin backfill failed',
          error: e, fields: {'folder': modFolder});
      return existing;
    }
  }

  /// Persists editable metadata for a mod into its in-folder sidecar. Image
  /// paths on [mod] that live inside the mod folder are stored relative; paths
  /// outside it are ignored (use [ModMetadataService.importImageFile] first).
  Future<bool> save(ModInfo mod) async {
    try {
      final modFolder = _folderOf(mod.id);
      if (modFolder == null) return false;

      final relImages = <String>[];
      for (final abs in mod.images) {
        final rel = path.relative(abs, from: modFolder);
        if (!rel.startsWith('..') && !path.isAbsolute(rel)) relImages.add(rel);
      }

      // Replace the user-editable fields wholesale so emptied fields (e.g. a
      // cleared description) are actually removed, rather than copyWith keeping
      // the old value. ModInfo carries every user-editable field, so this is a
      // full save — while replaceUserFields carries the machine-owned ones
      // (schema_version, origin) and any unknown keys over from the copy on
      // disk.
      return await lockSidecar(modFolder, () async {
        final existing = await _service.read(modFolder);
        String? orNull(String? v) => (v == null || v.isEmpty) ? null : v;
        final metadata = (existing ?? const ModMetadata()).replaceUserFields(
          description: orNull(mod.description),
          author: orNull(mod.author),
          tags: mod.tags,
          characterId: mod.characterId, // normalised by replaceUserFields
          characterMember: mod.characterMember,
          images: relImages,
        );
        return await _service.write(modFolder, metadata);
      });
    } catch (e) {
      _log.error('could not save a sidecar', error: e, fields: {'mod': mod.id});
      return false;
    }
  }

  /// Records where a freshly-ingested mod came from.
  ///
  /// **Replaces any origin block that arrived inside the copied folder, by
  /// construction.** `_copyDirectory` copies a source folder's
  /// `.zenith/` wholesale, so a mod folder passed around on Discord
  /// arrives carrying *someone else's* origin block — a claim about a remote
  /// file that we never made, sitting on the field the update check trusts.
  /// Because this method never reads or merges the inbound block, and
  /// [ModMetadata.withOrigin] replaces the field outright, there is no branch
  /// where a stranger's block can survive — and so no heuristic to get wrong.
  ///
  /// The user-facing fields (description, tags, images) are deliberately kept:
  /// those travelling with a shared folder is the entire point of a sidecar.
  ///
  /// Returns false when the mod folder is missing or unwritable. Callers should
  /// surface that once rather than silently retrying: nothing re-attempts *this*
  /// write, and the scan-time backfill is no substitute for it — that path only
  /// ever recovers identity from a `source_url`, so a mod whose origin failed to
  /// persist here loses its provenance, ingest shape and archive hash for good.
  Future<bool> recordOrigin(String modName, ModOrigin origin) async {
    try {
      final modFolder = _folderOf(modName);
      if (modFolder == null) return false;
      return await lockSidecar(modFolder, () async {
        final existing = await _service.read(modFolder) ?? const ModMetadata();
        return await _service.write(modFolder, existing.withOrigin(origin));
      });
    } catch (e) {
      _log.error('could not record an origin',
          error: e, fields: {'mod': modName});
      return false;
    }
  }

  /// Applies a resolved origin decision to a mod that already exists.
  ///
  /// The counterpart of [recordOrigin]: that one *replaces* the block because
  /// the mod is being created and any inbound block is a stranger's claim, while
  /// this one **amends** it, so everything the resolve dialog isn't deciding
  /// about — the archive hash, the ingest shape, the provenance — survives.
  ///
  /// [update] receives the block **freshly read from disk**, not the one the
  /// dialog was opened with. The dialog is long-lived by nature: it fetches a
  /// mod page and waits for a human, and a scan is kicked off after every toggle
  /// and rename, so the sidecar can be rewritten inside that window — the same
  /// hazard the backfill and the autofill re-read for, and the same fix.
  /// Returning **null from [update] abandons the write**, which is how a
  /// decision that no longer makes sense against what came back (the folder was
  /// rebound to a different mod meanwhile) declines to clobber it.
  ///
  /// Callers surface anything but [OriginWriteResult.written] rather than retrying:
  /// nothing re-attempts this write, and the scan-time backfill is no substitute,
  /// since it only ever recovers identity from a `source_url` at a weaker confidence than anything decided here.
  Future<OriginWriteResult> updateOrigin(
    String modName,
    ModOrigin? Function(ModOrigin? current) update,
  ) async {
    try {
      final modFolder = _folderOf(modName);
      if (modFolder == null || !await Directory(modFolder).exists()) {
        return OriginWriteResult.folderMissing;
      }
      return await lockSidecar(modFolder, () async {
        final existing = await _service.read(modFolder) ?? const ModMetadata();
        final next = update(existing.origin);
        if (next == null) return OriginWriteResult.declined;
        final written = await _service.write(modFolder, existing.withOrigin(next));
        return written ? OriginWriteResult.written : OriginWriteResult.writeFailed;
      });
    } catch (e) {
      _log.error('could not update an origin',
          error: e, fields: {'mod': modName});
      return OriginWriteResult.writeFailed;
    }
  }

  /// The install-date proxy for a mod folder — the oldest file inside it.
  ///
  /// Exposed because the resolve dialog needs it for a mod that has **no origin
  /// block at all**: the offline backfill only probes a folder it can recover an
  /// identity for, so a mod that never had a `source_url` has no `installed_at`
  /// to rank files against or to use as an "assume current" baseline.
  ///
  /// Remember what the number is worth before building on it. For a mod imported
  /// through the app it lands at roughly import time, because extraction writes
  /// fresh files. For one placed in the library by hand (`cp -p`, the user's own
  /// 7-Zip run, a synced folder) the author's build timestamps survive and it
  /// can read *years* early — which is why the **per-mod resolve dialog** clamps
  /// its "assume current" baseline against the mod's own creation date. The
  /// bulk action cannot: it makes no requests, so it has no creation date to
  /// clamp to and writes an unclamped baseline on purpose, leaving the clamp to
  /// the update check that fetches the mod page anyway.
  Future<DateTime?> installDateProxy(String modName) async {
    final modFolder = _folderOf(modName);
    if (modFolder == null) return null;
    try {
      return await _backfill.probeInstallDate(modFolder);
    } catch (e) {
      _log.debug('could not read an install date',
          fields: {'mod': modName, 'reason': '$e'});
      return null;
    }
  }

  /// Fills the blanks in freshly-installed mods' sidecars from the mod page they
  /// came from — description, tags, character and gallery.
  ///
  /// Every decision about *whether* a field may be written lives in
  /// [planMetadataAutofill], which fills absence and never displaces; this method
  /// is the I/O around it. Best-effort throughout: a mod arrives installed and
  /// working, so nothing here may turn a successful install into a failure.
  ///
  /// [modNames] is a list because one archive can install as several mods, and
  /// they all came from the same page. **Each image is fetched once and written
  /// into every folder that wants it** — five sibling folders must not mean five
  /// downloads of the same screenshot.
  Future<RemoteMetadataFill> applyRemoteMetadata(
    Iterable<String> modNames,
    RemoteModMetadata remote,
  ) async {
    if (remote.isEmpty) return const RemoteMetadataFill();

    // Pass 1: plan, so nothing is fetched for a mod that has a gallery already.
    final targets = <String, ({String folder, String? preview})>{};
    final wanted = <Uri>{};
    for (final modName in modNames) {
      try {
        final folder = _folderOf(modName);
        if (folder == null) continue;
        // Up front, not left to the write to reject: a mod renamed or deleted
        // out from under us would otherwise download a whole gallery before the
        // ghost-folder guard turned the write away.
        if (!await Directory(folder).exists()) continue;
        final shipped = await findShippedPreview(folder);
        final preview =
            shipped == null ? null : path.relative(shipped, from: folder);
        final plan = planMetadataAutofill(
          existing: await _service.read(folder) ?? const ModMetadata(),
          remote: remote,
          shippedPreview: preview,
        );
        if (plan.isEmpty) continue;
        targets[modName] = (folder: folder, preview: preview);
        wanted.addAll(plan.imageUrls);
      } catch (e) {
        _log.warning('autofill planning failed',
            error: e, fields: {'mod': modName});
      }
    }
    if (targets.isEmpty) return const RemoteMetadataFill();

    // Pass 2: fetch. Concurrent rather than serial — these are latency-bound
    // few-hundred-KB GETs, and a serial walk would multiply one unlucky node's
    // timeout by the length of the gallery.
    //
    // Each fetch is guarded here rather than trusted to guard itself, which makes
    // this method's best-effort promise structural instead of dependent on one
    // implementation's discipline: [ImageFetcher] is an injected interface whose
    // "returns null on failure" contract is only a doc comment, and `Future.wait`
    // rejects on the *first* error while discarding every other result — so a
    // single throwing fetch would cost the whole gallery and escape the install.
    final ordered = wanted.toList();
    final fetched = await Future.wait(ordered.map((url) async {
      try {
        return await _fetcher.fetch(url);
      } catch (e) {
        _log.debug('image fetch failed', fields: {'url': url, 'reason': '$e'});
        return null;
      }
    }));
    final bytes = <Uri, List<int>>{};
    for (var i = 0; i < ordered.length; i++) {
      final data = fetched[i];
      if (data != null && data.isNotEmpty) bytes[ordered[i]] = data;
    }

    // Pass 3: write.
    final characterTags = <String, String>{};
    final unwritable = <String>[];
    var descriptions = 0;
    var tagSets = 0;
    var images = 0;

    for (final entry in targets.entries) {
      final modName = entry.key;
      final folder = entry.value.folder;
      try {
        // The sidecar write is counted as a write in flight, so closing the app waits for it; the fetch above is not.
        final filled = await WritesInFlight.shared.track(
          () => lockSidecar(folder, () => _fillOne(folder, remote, entry.value.preview, bytes)),
        );
        if (filled == null) continue;
        final (:plan, :storedImages, :written) = filled;
        if (!written) {
          unwritable.add(modName);
          _log.warning('could not autofill', fields: {'mod': modName});
          continue;
        }

        // Counted after the write, not before: these numbers are reported to the
        // user, so they have to describe what is on disk.
        if (plan.description != null) descriptions++;
        if (plan.tags != null) tagSets++;
        images += storedImages;
        if (plan.characterId case final characterId?) {
          characterTags[modName] = characterId;
          // Keep the legacy config.json mirror in step, exactly as
          // setCharacter() does — otherwise the two disagree for this one path.
          await _tagStore.setModCharacterTag(modName, characterId);
        }
      } catch (e) {
        _log.warning('autofill failed', error: e, fields: {'mod': modName});
      }
    }

    return RemoteMetadataFill(
      characterTags: characterTags,
      descriptions: descriptions,
      tagSets: tagSets,
      images: images,
      unwritable: unwritable,
    );
  }

  /// [applyRemoteMetadata]'s write for one folder, run under [lockSidecar]. Null when there is nothing to write.
  Future<({MetadataAutofillPlan plan, int storedImages, bool written})?> _fillOne(
    String folder,
    RemoteModMetadata remote,
    String? shippedPreview,
    Map<Uri, List<int>> bytes,
  ) async {
    // Re-read and re-decide against what is on disk *now*. The fetch above
    // is a network await, and a scan is kicked off after every toggle and
    // rename, so a `save()` can land inside that window — the same hazard
    // the origin backfill re-reads for, and the same fix.
    final fresh = await _service.read(folder) ?? const ModMetadata();
    final plan = planMetadataAutofill(
      existing: fresh,
      remote: remote,
      shippedPreview: shippedPreview,
    );
    if (plan.isEmpty) return null;

    var galleryImages = fresh.images;
    var storedImages = 0;
    if (plan.imageUrls.isNotEmpty) {
      final stored = <String>[
        ?plan.shippedPreview,
      ];
      for (final url in plan.imageUrls) {
        final data = bytes[url];
        if (data == null) continue;
        final rel = await _service.addImageBytes(
          folder,
          data,
          extension: _imageExtension(url),
        );
        if (rel == null) continue;
        stored.add(rel);
        storedImages++;
      }
      // Only take the new list when something remote actually landed:
      // otherwise this would write a lone `Preview.png` entry that the scan
      // already resolves by itself.
      if (storedImages > 0) galleryImages = stored;
    }

    // Nothing survived — every image the plan wanted failed to arrive, and
    // it wanted nothing else. Writing here would leave an *empty* sidecar in
    // a folder that had none, breaking the don't-litter rule for no gain.
    if (plan.description == null &&
        plan.tags == null &&
        plan.author == null &&
        plan.characterId == null &&
        storedImages == 0) {
      return null;
    }

    final metadata = fresh.replaceUserFields(
      description: plan.description ?? fresh.description,
      author: plan.author ?? fresh.author,
      tags: plan.tags ?? fresh.tags,
      characterId: plan.characterId ?? fresh.characterId,
      characterMember: plan.characterId != null ? plan.characterMember : fresh.characterMember,
      images: galleryImages,
    );
    final written = await _service.write(folder, metadata);
    return (plan: plan, storedImages: storedImages, written: written);
  }

  /// The stored file's extension, from the remote url.
  ///
  /// GameBanana serves `.jpg` for almost everything, but the extension decides
  /// how the file is decoded later, so it is read rather than assumed. Anything
  /// that isn't a short alphanumeric suffix falls back to `png`, which is what
  /// [ModMetadataService.addImageBytes] defaults to.
  static String _imageExtension(Uri url) {
    final ext = path.extension(url.path).replaceFirst('.', '').toLowerCase();
    return RegExp(r'^[a-z0-9]{1,5}$').hasMatch(ext) ? ext : 'png';
  }

  /// Sets a mod's character assignment in the in-folder sidecar (rename-safe),
  /// and mirrors it into config.json for backward compatibility.
  ///
  /// [member] is stored only when [characterId]'s agent lists it; leaving it out files the mod under the whole agent,
  /// so a retag never keeps a member from before. The config.json mirror holds the character only.
  Future<bool> setCharacter(String modName, String characterId, {String? member}) async {
    try {
      // "No character" is absence, never the placeholder — the edit dialog
      // hands us that verbatim for untagged mods. replaceUserFields normalises
      // the sidecar side; config.json needs it done explicitly.
      final canonical = storedCharacterId(characterId);

      // Keep the legacy config copy in sync so older code paths still work.
      if (canonical == null) {
        await _tagStore.removeModCharacterTag(modName);
      } else {
        await _tagStore.setModCharacterTag(modName, canonical);
      }

      final modFolder = _folderOf(modName);
      if (modFolder == null) return false;
      return await lockSidecar(modFolder, () async {
        final existing = await _service.read(modFolder) ?? const ModMetadata();

        // copyWith can't express clearing — copyWith(characterId: null) is a
        // no-op — so go through replaceUserFields, which can actually clear.
        return await _service.write(
          modFolder,
          existing.replaceUserFields(
            description: existing.description,
            author: existing.author,
            tags: existing.tags,
            characterId: canonical,
            characterMember: member,
            images: existing.images,
          ),
        );
      });
    } catch (e) {
      _log.error('could not set the character',
          error: e, fields: {'mod': modName});
      return false;
    }
  }
}
