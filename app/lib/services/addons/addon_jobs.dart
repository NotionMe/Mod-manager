/// The jobs on an addon: install, update, go back a version and uninstall. None of them asks anything.
///
/// A download is unpacked, checked and given its settings before the library changes (`addon_fetch.dart`).
/// Then the app's own import or update writes it, which undoes a write that fails.
/// They run on the app's container, so they go on when the page is left.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../models/addon.dart';
import '../../models/character_info.dart';
import '../../models/gamebanana/gb_file.dart';
import '../../models/mod_origin_seed.dart';
import '../../models/origin_enums.dart';
import '../../utils/addon_providers.dart';
import '../../utils/gamebanana_url.dart' show gameBananaSource;
import '../../utils/numbered_name.dart';
import '../../utils/state_providers.dart';
import '../../utils/zzz_characters.dart' show unknownCharacterId;
import '../api_service.dart';
import '../backup/snapshot_service.dart';
import '../download/download_job.dart' show UpdateStep;
import '../import_result.dart';
import '../log/logger.dart';
import '../mod_manager_service.dart';
import '../mod_rollback.dart';
import '../mod_uid.dart';
import '../update_apply/update_applier.dart';
import '../update_apply/update_prepare.dart';
import '../update_apply/update_write.dart';
import '../writes_in_flight.dart';
import 'addon_catalog.dart';
import 'addon_fetch.dart';
import 'addon_folder.dart';
import 'addon_outcome.dart';
import 'addon_switch.dart';
import 'd3dx_user_ini.dart';
import 'ini_lines.dart';

export 'addon_outcome.dart' hide AddonStop;

final Logger _log = Logger('addons');

/// Installs the addon [id] and turns it on, unless the other addon is on.
/// One whose folder is gone gets the settings it had.
Future<AddonOutcome> installAddon(ProviderContainer container, AddonId id) =>
    _job(container, id, AddonWorkKind.installing, (setup, fetch) async {
      if (container.read(addonModsProvider)[id] != null) {
        return const AddonCancelled();
      }
      final settings =
          setup.addons.installed[id]?.settings ?? const AddonSettings();
      final fetched = await fetch.addon(settings);
      await applyAddonSettings(
        id,
        fetched.folder,
        settings,
        noOutlinesIni: fetched.noOutlinesIni,
      );

      // The record is part of the write, so closing the app waits for it too.
      final folder = await WritesInFlight.shared.track(
        () => _importRecorded(container, id, fetched, settings, setup.modsPath),
      );
      fetch.written(folder);
      await container.read(libraryProvider.notifier).rescan();
      await _dropSavedValues(container, id, setup.zzmiPath);
      return AddonDone(turnedOn: await turnOnInstalled(container, id));
    });

/// Writes the newest version over the installed one, which is saved first, and leaves it on or off as it was.
Future<AddonOutcome> updateAddon(ProviderContainer container, AddonId id) =>
    _job(container, id, AddonWorkKind.updating, (setup, fetch) async {
      final mod = container.read(addonModsProvider)[id];
      if (mod == null) return const AddonCancelled();
      final settings = setup.addons.installed[id]!.settings;
      final fetched = await fetch.addon(settings);
      final request = UpdateRequest(
        mod: mod,
        modsPath: setup.modsPath,
        remoteModId: addonCatalog[id]!.modId,
        file: fetched.file,
      );
      await applyAddonSettings(
        id,
        fetched.folder,
        settings,
        censorDefault: await _censorOf(id, request.modFolder, setup.zzmiPath),
        noOutlinesIni: fetched.noOutlinesIni,
      );

      fetch.step(UpdateStep.writing);
      final prepared = await prepareUpdate(
        container,
        request,
        foldersAnswer: FoldersAnswer(
          unpacked: fetched.unpacked,
          folders: [fetched.folder.path],
        ),
      );
      // Its questions don't matter here: they ask whether the archive is the right one, and its shape has answered that.
      if (prepared is! PreparedFolders || !prepared.primary.canProceed) {
        return AddonFailed(
          AddonFailure.write,
          UpdateApplyResult.failed(UpdateApplyFailure.layout),
        );
      }
      final UpdateApplyResult result;
      try {
        final report = await writeUpdate(
          container,
          prepared,
          targets: [prepared.primary],
        );
        result = report.applied.single.result;
      } catch (_) {
        // The folder may have changed before it threw.
        container.invalidate(libraryProvider);
        rethrow;
      } finally {
        await libraryReadEnded(container);
      }
      if (!result.success) return AddonFailed(AddonFailure.write, result);
      fetch.written(mod.id);
      return const AddonDone();
    });

/// Puts the previous version back ([previousVersionOf]), with the settings as they are now.
/// The version it replaces is saved, as for any restore.
Future<AddonOutcome> restoreAddon(
  ProviderContainer container,
  AddonId id,
) => _job(container, id, AddonWorkKind.restoring, (setup, _) async {
  final mod = container.read(addonModsProvider)[id];
  if (mod == null) return const AddonCancelled();
  final previous = await _previousVersion(container, mod);
  if (previous == null) return const AddonCancelled();

  final settings = setup.addons.installed[id]!.settings;
  final folder = Directory(p.join(setup.modsPath, mod.id));
  final censor = await _censorOf(id, folder, setup.zzmiPath);
  final kept = await Directory.systemTemp.createTemp('zenith_addon_');
  try {
    // An older version was saved without No Outlines when that was off then.
    final noOutlines = await (await noOutlinesIniIn(folder))
        ?.copy(p.join(kept.path, 'no-outlines.ini'));
    return await whileWritingMod(
      container,
      mod.id,
      kind: ModWriteKind.restore,
      () => _restoreWithSettings(
        container,
        mod,
        previous,
        settle: () async {
          // An older version of another shape comes back as it was saved.
          if (!await matchesAddonShape(id, folder)) return;
          await applyAddonSettings(
            id,
            folder,
            settings,
            censorDefault: censor,
            noOutlinesIni: noOutlines,
          );
        },
      ),
    );
  } finally {
    forgetUpdateCheck(container, mod.id);
    await container.read(libraryProvider.notifier).rescan();
    await kept.delete(recursive: true);
  }
});

/// Moves the addon's folder to the trash, and forgets its saved versions, its settings and what the game saved for it.
/// [forGood] deletes the folder from the disk instead, for a trash that can't take it.
///
/// Null when another job of this addon is running: then nothing is done.
Future<DeleteOutcome?> uninstallAddon(
  ProviderContainer container,
  AddonId id, {
  bool forGood = false,
}) => _working(container, id, AddonWorkKind.uninstalling, (_) async {
  final mod = container.read(addonModsProvider)[id];
  if (mod == null) return const DeleteOutcome(DeleteStatus.missing);
  return WritesInFlight.shared.track(() async {
    // In the switches' queue, so none of them links a folder that is going away.
    final outcome = await container
        .read(addonSwitchQueue)
        .run(() => ApiService.deleteMod(mod.id, forGood: forGood));
    if (!outcome.deleted) return outcome;

    // Off the list before the record goes, or it would show as an ordinary mod in between.
    container.read(libraryProvider.notifier).put([
      for (final other in container.read(modsProvider))
        if (other.id != mod.id) other,
    ]);
    container.invalidate(modBackupsProvider);
    final forgotten = await container
        .read(addonsProvider.notifier)
        .change(
          (was) => was.copyWith(installed: {...was.installed}..remove(id)),
        );
    if (!forgotten) {
      _log.warning('addon record not removed', fields: {'addon': id.key});
    }
    final zzmiPath = (await ApiService.getConfig())['zzmi_path'] ?? '';
    if (zzmiPath.isNotEmpty) await _dropSavedValues(container, id, zzmiPath);
    return outcome;
  });
});

/// The version Go back puts in place: the newest saved one whose file is older than the installed one.
/// Going back saves the version it replaces, so without that rule a second press would go forward again.
///
/// Null when the installed file isn't known, since nothing then says which saved ones are older.
ModSnapshot? previousVersionOf(
  int? installedFileId,
  List<(ModSnapshot, int? fileId)> saved,
) {
  if (installedFileId == null) return null;
  ModSnapshot? newest;
  for (final (snapshot, fileId) in saved) {
    if (fileId == null || fileId >= installedFileId) continue;
    if (newest == null || snapshot.takenAt.isAfter(newest.takenAt)) {
      newest = snapshot;
    }
  }
  return newest;
}

/// Whether [picked], the file to install off the addon's page, is another one than [installed] has.
/// It is when nothing says which file that is. The same file uploaded again isn't.
bool addonHasUpdate(ModInfo installed, GbFile? picked) {
  if (picked == null) return false;
  final base = installed.origin?.base;
  if (base?.fileId == picked.idRow) return false;
  final md5 = base?.archiveMd5;
  return md5 == null || md5.toLowerCase() != picked.md5Checksum?.toLowerCase();
}

typedef _Setup = ({AddonsData addons, String modsPath, String zzmiPath});

/// Runs [body] as the job of [id], with what it needs read first, and ends its downloads however it ends.
Future<AddonOutcome> _job(
  ProviderContainer container,
  AddonId id,
  AddonWorkKind kind,
  Future<AddonOutcome> Function(_Setup setup, AddonFetch fetch) body,
) async =>
    await _working(container, id, kind, (onProgress) async {
      final fetch = AddonFetch(container, id, onProgress: onProgress);
      try {
        return await body(await _setUp(container), fetch);
      } on AddonStop catch (stop) {
        if (stop.outcome case AddonFailed(:final why, :final error)) {
          _log.warning(
            'addon job failed',
            error: error,
            fields: {'addon': id.key, 'job': kind.name, 'why': why.name},
          );
        }
        return stop.outcome;
      } catch (e, stack) {
        _log.error(
          'addon job failed',
          error: e,
          stack: stack,
          fields: {'addon': id.key, 'job': kind.name},
        );
        return AddonFailed(AddonFailure.write, e);
      } finally {
        await fetch.end();
      }
    }) ??
    const AddonCancelled();

/// Runs [body] while [addonWorkProvider] says so. Null, with nothing run, when the addon has a job already.
Future<T?> _working<T extends Object>(
  ProviderContainer container,
  AddonId id,
  AddonWorkKind kind,
  Future<T> Function(void Function(double? progress) onProgress) body,
) async {
  final work = container.read(addonWorkProvider.notifier);
  if (work.state.containsKey(id)) return null;
  void show(double? progress) =>
      work.state = {...work.state, id: (kind: kind, progress: progress)};
  show(null);
  try {
    return await body(show);
  } finally {
    work.state = {...work.state}..remove(id);
  }
}

/// Reads what every job needs before anything is downloaded.
Future<_Setup> _setUp(ProviderContainer container) async {
  final AddonsData addons;
  try {
    addons = await container.read(addonsProvider.future);
  } catch (e) {
    throw AddonStop(AddonFailed(AddonFailure.record, e));
  }
  final config = await ApiService.getConfig();
  final modsPath = config['mods_path'] ?? '';
  final zzmiPath = config['zzmi_path'] ?? '';
  if (modsPath.isEmpty ||
      zzmiPath.isEmpty ||
      !await Directory(modsPath).exists()) {
    throw const AddonStop(AddonFailed(AddonFailure.library));
  }
  try {
    await container.read(libraryProvider.future);
  } catch (e) {
    throw AddonStop(AddonFailed(AddonFailure.library, e));
  }
  return (addons: addons, modsPath: modsPath, zzmiPath: zzmiPath);
}

/// Copies the unpacked addon into the library and records it, and answers with its folder's name.
/// When either fails the copy goes again, so the library never holds an addon nobody knows is one.
Future<String> _importRecorded(
  ProviderContainer container,
  AddonId id,
  FetchedAddon fetched,
  AddonSettings settings,
  String modsPath,
) async {
  final spec = addonCatalog[id]!;
  final name = await _freeName(modsPath, spec.folderName);
  final source = fetched.folder.path;
  final mods = await container.read(modManagerServiceProvider.future);

  // Only for the folder made here. The import leaves one that is there already alone, and says so without a failure.
  Future<Never> undo(AddonFailure why, [Object? error]) async {
    await mods.deleteMod(name, forGood: true);
    throw AddonStop(AddonFailed(why, error));
  }

  final result = await mods.importMods(
    [source],
    originSeeds: {
      source: ModOriginSeed(
        provenance: OriginProvenance.downloaded,
        archiveMd5: fetched.unpacked.archiveMd5,
        source: gameBananaSource,
        modId: spec.modId,
        modIdConfidence: OriginConfidence.exact,
        name: fetched.page.name,
        file: fetched.file,
        versionConfidence: OriginConfidence.exact,
      ),
    },
    knownCharacters: {source: unknownCharacterId},
    targetNames: {source: name},
  );
  if (result.imported.isEmpty) {
    // Only a failed copy leaves a folder that this import made.
    if (result.failure == ImportFailure.copyFailed) {
      await undo(AddonFailure.write, result);
    }
    throw AddonStop(AddonFailed(AddonFailure.write, result));
  }

  final uid = await ModUid().read(Directory(p.join(modsPath, name)));
  if (uid == null) await undo(AddonFailure.write);
  final recorded = await container
      .read(addonsProvider.notifier)
      .change(
        (was) => was.copyWith(
          installed: {
            ...was.installed,
            id: AddonRecord(uid: uid, folder: name, settings: settings),
          },
          refused: {...was.refused}..remove(id),
        ),
      );
  if (!recorded) await undo(AddonFailure.record);
  return name;
}

/// [name], or the first number after it that no folder in the library has. Capitals don't make a name free.
Future<String> _freeName(String modsPath, String name) async {
  final taken = {
    await for (final entity in Directory(modsPath).list(followLinks: false))
      p.basename(entity.path).toLowerCase(),
  };
  // Endless with no limit, so never null.
  return (await firstFreeName(
    name,
    (name) async => taken.contains(name.toLowerCase()),
  ))!;
}

/// RabbitFX's `$censor` as the game uses it now, which a new version has to start with. Null for another addon.
Future<String?> _censorOf(
  AddonId id,
  Directory folder,
  String zzmiPath,
) async => id == AddonId.rabbitFx
    ? await censorValue(folder, d3dxUserIni(zzmiPath))
    : null;

/// Drops what the game saved for the addon [id], so that an install starts as the author ships it.
/// While the game runs, or when it fails, the lines stay until the next install.
Future<void> _dropSavedValues(
  ProviderContainer container,
  AddonId id,
  String zzmiPath,
) async {
  final namespace = switch (id) {
    AddonId.rabbitFx => addonCatalog[id]!.namespace!,
    // Censor Remover saves nothing itself, only its No Outlines setting does.
    AddonId.censorRemover => 'no-outlines',
  };
  try {
    await editD3dxUserIni(
      container,
      zzmiPath,
      (text) => withoutIniNamespace(text, namespace),
    );
  } catch (e) {
    _log.warning(
      'saved values not dropped',
      error: e,
      fields: {'addon': id.key},
    );
  }
}

Future<ModSnapshot?> _previousVersion(
  ProviderContainer container,
  ModInfo mod,
) async {
  final uid = mod.uid;
  if (uid == null) return null;
  // Listened to while it is read, since nothing else keeps it alive.
  final reading = container.listen(modSnapshotsProvider(uid).future, (_, _) {});
  try {
    return previousVersionOf(mod.origin?.base?.fileId, [
      for (final (:snapshot, :origin) in await reading.read())
        (snapshot, origin?.base?.fileId),
    ]);
  } finally {
    reading.close();
  }
}

/// Puts [mod] back to [previous], then runs [settle]. When that fails the restore is taken back too.
Future<AddonOutcome> _restoreWithSettings(
  ProviderContainer container,
  ModInfo mod,
  ModSnapshot previous, {
  required Future<void> Function() settle,
}) async {
  final restored = await restoreSnapshotFiles(
    container,
    mod: mod,
    snapshot: previous,
  );
  if (!restored.success) return AddonFailed(AddonFailure.write, restored);
  try {
    await settle();
    return const AddonDone();
  } catch (e) {
    _log.warning(
      'settings not applied to the version put back',
      error: e,
      fields: {'mod': mod.id},
    );
    final replaced = restored.snapshot;
    if (replaced == null) return AddonFailed(AddonFailure.write, e);
    final undone = await restoreSnapshotFiles(
      container,
      mod: mod,
      snapshot: replaced,
    );
    if (!undone.success) return AddonFailed(AddonFailure.write, undone);
    // Neither is a version the user had saved.
    final snapshots = container.read(snapshotServiceProvider);
    await snapshots.delete(replaced);
    if (undone.snapshot case final half?) await snapshots.delete(half);
    container.invalidate(modBackupsProvider);
    return AddonFailed(AddonFailure.write, e);
  }
}
