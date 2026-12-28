/// The jobs on an addon: install, move a copy here, update, go back a version, uninstall and change a setting.
/// None of them asks anything.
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
import '../../models/mod_origin_seed.dart';
import '../../models/origin_enums.dart';
import '../../utils/addon_providers.dart';
import '../../utils/gamebanana_url.dart' show gameBananaSource;
import '../../utils/numbered_name.dart';
import '../../utils/read_listened.dart';
import '../../utils/serial_queue.dart';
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
import 'addon_copies.dart';
import 'addon_fetch.dart';
import 'addon_folder.dart';
import 'addon_outcome.dart';
import 'addon_settings.dart';
import 'addon_switch.dart';
import 'addon_versions.dart';
import 'd3dx_user_ini.dart';
import 'ini_lines.dart';

export 'addon_outcome.dart' hide AddonStop;

final Logger _log = Logger('addons');

/// Installs the addon [id] and turns it on, unless the addon it clashes with is on.
/// One whose folder is gone gets the settings it had.
/// While the library has a copy of it nothing is installed, since that copy is to be moved with [moveCopy].
Future<AddonOutcome> installAddon(ProviderContainer container, AddonId id) =>
    _job(container, id, AddonWorkKind.installing, (setup, fetch) async {
      if (container.read(addonModsProvider)[id] != null) {
        return const AddonCancelled();
      }
      final settings =
          setup.addons.installed[id]?.settings ?? const AddonSettings();
      final page = await fetch.page();
      // Asked once the page is there, which an older record of a copy needs.
      final copies = await readListened(container, addonCopiesProvider.future);
      if (copies.containsKey(id)) return const AddonCancelled();
      final fetched = await fetch.addon(page, settings);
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
      // Agent Viewer's are the poses the player saved, which an install doesn't undo.
      if (id != AddonId.agentViewer) {
        await _dropSavedValues(container, id, setup.zzmiPath);
      }
      return AddonDone(turnedOn: await turnOnInstalled(container, id));
    });

/// Makes [copy] the addon, with its settings put in. Its folder stays where it is, and on or off as it was.
/// When that leaves RabbitFX and Censor Remover both on, Censor Remover goes off ([keepRabbitFxOn]).
///
/// A failure before it is recorded leaves the ordinary mod as it was. Nothing that is left to do after that can undo the move.
Future<AddonOutcome> moveCopy(
  ProviderContainer container,
  AddonCopy copy,
) => _job(container, copy.id, AddonWorkKind.moving, (setup, _) async {
  late AddonOutcome outcome;
  // In its turn among the switches, so none is pressed meanwhile, and after a write of the folder that is running.
  await container.read(libraryTogglesProvider.notifier).run(
    copy.mod.id,
    () async {
      // One write, so closing the app waits for the steps after the record too.
      outcome = await WritesInFlight.shared.track(
        () => _move(container, copy, setup.modsPath),
      );
      return true;
    },
  );
  await container.read(libraryProvider.notifier).rescan();
  return outcome;
});

/// Writes the newest version over the installed one, which is saved first, and leaves it on or off as it was.
Future<AddonOutcome> updateAddon(ProviderContainer container, AddonId id) =>
    _job(container, id, AddonWorkKind.updating, (setup, fetch) async {
      final mod = container.read(addonModsProvider)[id];
      if (mod == null) return const AddonCancelled();
      final settings = setup.addons.installed[id]!.settings;
      final fetched = await fetch.addon(await fetch.page(), settings);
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
      fetch.written(mod.id, hotkeys: result.keybindChanges);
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
  final previous = await readListened(
    container,
    previousAddonProvider(id).future,
  );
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

/// Puts [saved] back, the version that was saved before a write that left the addon's folder broken.
/// It has the settings it was saved with, which are the ones the addon has.
Future<AddonOutcome> mendAddon(
  ProviderContainer container,
  AddonId id,
  ModSnapshot saved,
) => _job(container, id, AddonWorkKind.restoring, (setup, _) async {
  final mod = container.read(addonModsProvider)[id];
  if (mod == null) return const AddonCancelled();
  final restored = await restoreSnapshotFiles(
    container,
    mod: mod,
    snapshot: saved,
  );
  // A restore that failed may still have changed the folder.
  await container.read(libraryProvider.notifier).rescan();
  return restored.success
      ? const AddonDone()
      : AddonFailed(AddonFailure.write, restored);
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

/// Turns RabbitFX's shader cache on or off.
Future<AddonOutcome> setShaderCache(ProviderContainer container, bool on) {
  const id = AddonId.rabbitFx;
  final settings = AddonSettings(shaderCache: on);
  return _job(
    container,
    id,
    AddonWorkKind.saving,
    (setup, _) => _save(
      container,
      id,
      setup,
      put: (folder) => applyAddonSettings(id, folder, settings),
      finish: (_) => _recordSettings(container, id, settings),
    ),
  );
}

/// Turns RabbitFX's Remove censoring on or off: the value it starts with, and the one the game saved over that.
/// Nothing changes while the game runs ([AddonFailure.gameRunning]).
Future<AddonOutcome> setRemoveCensoring(ProviderContainer container, bool on) {
  const id = AddonId.rabbitFx;
  final value = on ? '1' : '0';
  return _job(
    container,
    id,
    AddonWorkKind.saving,
    (setup, _) => _save(
      container,
      id,
      setup,
      put: (folder) => setCensorDefault(folder, value),
      finish: (_) async {
        final written = await editD3dxUserIni(
          container,
          setup.zzmiPath,
          (text) => withIniValue(text, savedCensorVariable, value) ?? text,
        );
        if (!written) {
          throw const AddonStop(AddonFailed(AddonFailure.gameRunning));
        }
      },
    ),
  );
}

/// Turns Censor Remover's No Outlines on, which downloads its file, or off.
Future<AddonOutcome> setNoOutlines(ProviderContainer container, bool on) {
  const id = AddonId.censorRemover;
  final settings = AddonSettings(noOutlines: on);
  final kind = on ? AddonWorkKind.turningOn : AddonWorkKind.saving;
  return _job(container, id, kind, (setup, fetch) async {
    final ini = on ? await fetch.noOutlinesIni(await fetch.page()) : null;
    return _save(
      container,
      id,
      setup,
      put: (folder) =>
          applyAddonSettings(id, folder, settings, noOutlinesIni: ini),
      finish: (mod) async {
        // The player may have switched it off in game, which the game saved.
        // While the game runs that stays, and the same key switches it on.
        if (on) {
          await editD3dxUserIni(
            container,
            setup.zzmiPath,
            (text) => withIniValue(text, _savedOutlines, '1') ?? text,
          );
        }
        await _recordSettings(container, id, settings);
        fetch.written(mod.id);
      },
    );
  });
}

/// Changes settings of HideUID or Agent Viewer that are lines in its `Config.ini`. [change] gets what the folder has now.
///
/// It waits for the change before it, so of several switches pressed quickly none is lost.
/// The library isn't scanned again: that can take long, and nothing it reads has changed.
Future<AddonOutcome> setConfigSettings(
  ProviderContainer container,
  AddonId id,
  AddonSettings Function(AddonSettings now) change,
) => container
    .read(_configChanges(id))
    .run(
      () => _job(container, id, AddonWorkKind.saving, settingsOnly: true, (
        setup,
        _,
      ) {
        late AddonSettings settings;
        return _save(
          container,
          id,
          setup,
          rescans: false,
          put: (folder) async {
            settings = change(await settingsInFolder(id, folder));
            return applyAddonSettings(id, folder, settings);
          },
          finish: (_) => _recordSettings(container, id, settings),
        );
      }),
    );

final _configChanges = Provider.family<SerialQueue, AddonId>(
  (ref, _) => SerialQueue(),
);

typedef _Setup = ({AddonsData addons, String modsPath, String zzmiPath});

/// Runs [body] as the job of [id], with what it needs read first, and ends its downloads however it ends.
/// [settingsOnly] is for one that changes nothing the addon's card shows ([_settled]).
Future<AddonOutcome> _job(
  ProviderContainer container,
  AddonId id,
  AddonWorkKind kind,
  Future<AddonOutcome> Function(_Setup setup, AddonFetch fetch) body, {
  bool settingsOnly = false,
}) async =>
    await _working(container, id, kind, settingsOnly: settingsOnly, (
      onProgress,
    ) async {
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
  Future<T> Function(void Function(double? progress) onProgress) body, {
  bool settingsOnly = false,
}) async {
  final work = container.read(addonWorkProvider.notifier);
  if (work.state.containsKey(id)) return null;
  void show(double? progress) =>
      work.state = {...work.state, id: (kind: kind, progress: progress)};
  show(null);
  try {
    return await body(show);
  } finally {
    await _settled(container, id, settingsOnly: settingsOnly);
    work.state = {...work.state}..remove(id);
  }
}

/// Waits until everything the addon's card reads has followed the job.
/// Until then the card would offer an Install or an Update that no longer applies.
///
/// With [settingsOnly] it waits for the settings alone, since the copies can take long to read in a big library.
Future<void> _settled(
  ProviderContainer container,
  AddonId id, {
  required bool settingsOnly,
}) async {
  for (final read in [
    if (!settingsOnly) ...[
      addonCopiesProvider.future,
      addonFitsProvider(id).future,
      previousAddonProvider(id).future,
    ],
    addonSettingsProvider(id).future,
  ]) {
    try {
      await readListened<Object?>(container, read);
    } catch (e) {
      _log.warning(
        'addon not read again after a job',
        error: e,
        fields: {'addon': id.key},
      );
    }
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

/// Changes a setting of the addon [id]: [put] changes its folder, and [finish] what is kept elsewhere.
/// When [finish] throws the folder is put back, so a setting is changed everywhere or nowhere.
/// [rescans] is whether the library is read again afterwards.
Future<AddonOutcome> _save(
  ProviderContainer container,
  AddonId id,
  _Setup setup, {
  required Future<UndoSettings> Function(Directory folder) put,
  required Future<void> Function(ModInfo mod) finish,
  bool rescans = true,
}) async {
  final mod = container.read(addonModsProvider)[id];
  if (mod == null) return const AddonCancelled();
  try {
    await whileWritingMod(container, mod.id, () async {
      final undo = await put(Directory(p.join(setup.modsPath, mod.id)));
      try {
        await finish(mod);
      } catch (_) {
        await undo();
        rethrow;
      }
    });
  } finally {
    // Read again before the library is, which takes longer.
    container.invalidate(addonSettingsProvider(id));
    if (rescans) await container.read(libraryProvider.notifier).rescan();
  }
  return const AddonDone();
}

Future<void> _recordSettings(
  ProviderContainer container,
  AddonId id,
  AddonSettings settings,
) async {
  final recorded = await container
      .read(addonsProvider.notifier)
      .change(
        (was) =>
            was.withInstalled(id, was.installed[id]!.withSettings(settings)),
      );
  if (!recorded) throw const AddonStop(AddonFailed(AddonFailure.record));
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
        (was) => was
            .withInstalled(
              id,
              AddonRecord(uid: uid, folder: name, settings: settings),
            )
            .copyWith(refused: {...was.refused}..remove(id)),
      );
  if (!recorded) await undo(AddonFailure.record);
  return name;
}

Future<AddonOutcome> _move(
  ProviderContainer container,
  AddonCopy pressed,
  String modsPath,
) async {
  final id = pressed.id;
  // As it is now, since the press may have waited.
  final copy = (await readListened(container, addonCopiesProvider.future))[id];
  if (copy == null || copy.mod.id != pressed.mod.id) {
    return const AddonCancelled();
  }
  final AddonCopy(:mod, :noOutlines) = copy;
  final noOutlinesTaken = await whileWritingMod(
    container,
    mod.id,
    () => _recordCopy(container, copy, modsPath),
  );
  forgetDeletedMod(container, mod.id);

  // Only now, with its file in Censor Remover's folder and the choice recorded.
  final trashed = noOutlinesTaken
      ? await _trashNoOutlines(container, noOutlines!)
      : null;
  await keepRabbitFxOn(container, id);
  return AddonDone(
    notTrashed: trashed == null || trashed.deleted
        ? null
        : (mod: noOutlines!, outcome: trashed),
  );
}

/// Saves a version of [copy], gives it its settings and records it as the addon.
/// Whatever fails is taken back before it is thrown.
///
/// True when the separate No Outlines mod has become the setting, so that it can go.
Future<bool> _recordCopy(
  ProviderContainer container,
  AddonCopy copy,
  String modsPath,
) async {
  final AddonCopy(:id, :mod, :noOutlines) = copy;
  final folder = Directory(p.join(modsPath, mod.id));
  final uid = await ModUid().ensure(folder);
  if (uid == null) throw const AddonStop(AddonFailed(AddonFailure.write));

  final snapshots = container.read(snapshotServiceProvider);
  final base = mod.origin?.base;
  final attempt = await snapshots.take(
    modName: mod.id,
    modUid: uid,
    modFolder: folder,
    reason: SnapshotReason.beforeUpdate,
    version: base?.version,
    versionLabel: base?.versionLabel,
  );
  final saved = attempt.snapshot;
  if (saved == null) {
    throw AddonStop(
      AddonFailed(
        AddonFailure.write,
        UpdateApplyResult.failed(
          UpdateApplyFailure.snapshot,
          snapshotNoRoom: attempt.noRoom,
        ),
      ),
    );
  }

  final bool noOutlinesTaken;
  try {
    if (id == AddonId.rabbitFx) await returnShaderCacheFile(folder);
    final known = await matchesAddonShape(id, folder);
    if (!known) {
      // Its files stay as they are until it is updated, which puts the settings in.
      if (await snapshots.putBack(saved, folder) case final error?) {
        throw AddonStop(AddonFailed(AddonFailure.write, error));
      }
    }
    final noOutlinesIni = known && noOutlines != null
        ? await noOutlinesIniIn(Directory(p.join(modsPath, noOutlines.id)))
        : null;
    noOutlinesTaken = noOutlinesIni != null;
    final turnedOn = noOutlinesTaken && noOutlines!.isActive;

    // The shader cache isn't read off the folder: RabbitFX ships with it off, so off is no sign of a choice.
    final there = await settingsInFolder(id, folder);
    final settings = there.copyWith(
      shaderCache: true,
      noOutlines: turnedOn || there.noOutlines,
    );
    if (known) {
      await applyAddonSettings(
        id,
        folder,
        settings,
        noOutlinesIni: turnedOn ? noOutlinesIni : null,
      );
    }
    final recorded = await container
        .read(addonsProvider.notifier)
        .change(
          (was) => was.withInstalled(
            id,
            AddonRecord(uid: uid, folder: mod.id, settings: settings),
          ),
        );
    if (!recorded) {
      throw const AddonStop(AddonFailed(AddonFailure.record));
    }
  } catch (_) {
    // When not all of it can be put back, the saved version stays as the way back.
    if (await snapshots.putBack(saved, folder) == null) {
      await snapshots.delete(saved);
    }
    rethrow;
  } finally {
    container.invalidate(modBackupsProvider);
  }
  await snapshots.prune();
  return noOutlinesTaken;
}

/// Moves the mod whose file Censor Remover has now to the trash, and keeps its saved versions.
/// One that the trash refuses stays off, since the game would load the file twice.
Future<DeleteOutcome> _trashNoOutlines(
  ProviderContainer container,
  ModInfo mod,
) async {
  // Off first: a delete that fails turns a mod that was on back on.
  final mods = await container.read(modManagerServiceProvider.future);
  if (await mods.isModActive(mod.id) && !await mods.deactivateMod(mod.id)) {
    _log.warning(
      'No Outlines left beside Censor Remover, it can not be turned off',
      fields: {'mod': mod.id},
    );
    return const DeleteOutcome(DeleteStatus.failed);
  }
  final outcome = await ApiService.deleteMod(mod.id, deleteSnapshots: false);
  if (outcome.deleted) forgetDeletedMod(container, mod.id);
  return outcome;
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

/// The namespace of the No Outlines file, which the game saves its value under.
const _noOutlinesNamespace = 'no-outlines';
const _savedOutlines = '\$\\$_noOutlinesNamespace\\enable';

/// Drops what the game saved for the addon [id], so that an install starts as the author ships it.
/// While the game runs, or when it fails, the lines stay until the next install or uninstall.
Future<void> _dropSavedValues(
  ProviderContainer container,
  AddonId id,
  String zzmiPath,
) async {
  final namespace = switch (id) {
    AddonId.rabbitFx || AddonId.agentViewer => addonCatalog[id]!.namespace!,
    // Censor Remover saves nothing itself, only its No Outlines setting does.
    AddonId.censorRemover => _noOutlinesNamespace,
    AddonId.hideUid || AddonId.universalHideUi => null,
  };
  if (namespace == null) return;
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
