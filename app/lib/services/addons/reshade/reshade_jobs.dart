/// The jobs on ReShade: install, turn on or off, update, repair, change its settings and uninstall. None of them asks anything.
///
/// ReShade isn't a mod. Its files are in `ZZMI/ReShade`, and it is on while the XXMI Launcher's settings list it.
/// None of them runs while the launcher or the game does: the launcher would write its old settings back,
/// and ReShade's files are in use. Only its settings can change while the launcher is open, which has no part in them.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../models/addon.dart';
import '../../../utils/addon_providers.dart';
import '../../../utils/replace_file.dart';
import '../../../utils/state_providers.dart';
import '../../api_service.dart';
import '../../log/logger.dart';
import '../../mod_manager_service.dart' show DeleteOutcome, DeleteStatus;
import '../../platform_service_factory.dart';
import '../../wine_runners.dart' show compareNatural;
import '../../writes_in_flight.dart';
import '../addon_outcome.dart';
import '../addon_work.dart';
import 'launcher_config.dart';
import 'reshade_fetch.dart';
import 'reshade_files.dart';
import 'reshade_ini.dart';
import 'reshade_store.dart';
import 'ui_list.dart';

final Logger _log = Logger('addons');

/// The first version of the XXMI Launcher where the way ZZMI is loaded (`xxmi_dll_inject_mode`) is a setting of its own.
const oldestReShadeLauncher = '2.4.1';

/// Installs ReShade and turns it on.
///
/// Everything is made in a folder of its own first. When a later step fails, what was done is taken back.
/// An install after the player deleted the folder keeps the filters off the UI if they were before.
Future<AddonOutcome> installReShade(ProviderContainer container) =>
    _job(container, AddonWorkKind.installing, (setup, onProgress) async {
      final was = setup.record;
      if (was != null && await setup.folder.exists()) {
        return const AddonCancelled();
      }
      await _requireClosed(container);
      final launcher = await setup.launcher();
      await _requireRoom(launcher, setup);

      return _withFetch(container, setup, onProgress, (fetch, workshop) async {
        final (:list, :kept) = await _newestList(fetch, was);
        final (:made, :ui) = await _make(fetch, workshop, list);
        await _requireClosed(container);
        await _requireFiles(made, ui?.files);
        var record = ReShadeRecord(
          version: reShadeVersion,
          original: was?.original ?? launcher.libraries,
          ui: ui,
        );
        return WritesInFlight.shared.track(() async {
          await made.rename(setup.folder.path);
          try {
            await _changeLauncher(
              container,
              setup,
              _listed(setup),
              first: (now) async {
                // The player may have changed them during the download.
                if (was == null) record = record.withOriginal(now);
                await _record(container, setup, record);
              },
            );
          } catch (_) {
            await _takeBack(container, setup, record);
            rethrow;
          }
          return AddonDone(turnedOn: const AddonIsOn(), uiListKept: kept);
        });
      });
    });

/// Deletes the folder and the record of an install that failed.
///
/// When the folder can't be deleted, [record] stays with it: ReShade is then installed and off, and can be uninstalled.
/// Without a record, Zenith would take it for somebody else's ReShade.
Future<void> _takeBack(
  ProviderContainer container,
  _Setup setup,
  ReShadeRecord record,
) async {
  var records = setup.records;
  try {
    await setup.folder.delete(recursive: true);
  } on FileSystemException catch (e) {
    _log.error(
      'addon folder not deleted',
      error: e,
      fields: {'folder': setup.folder.path},
    );
    records = {...records, setup.key: record};
  }
  if (!await container.read(reShadeStoreProvider).write(records)) {
    _log.warning('addon record not put back', fields: {'addon': 'reshade'});
  }
}

/// Turns ReShade on or off, which takes effect at the next start of the game.
Future<AddonOutcome> switchReShade(
  ProviderContainer container, {
  required bool on,
}) => _job(container, AddonWorkKind.saving, (setup, _) async {
  final record = setup.record;
  if (record == null) return const AddonCancelled();
  await WritesInFlight.shared.track(
    () => _changeLauncher(
      container,
      setup,
      on ? _listed(setup) : _unlisted(record, forGood: false),
    ),
  );
  return const AddonDone();
});

/// Puts ReShade in place again, at the version of this Zenith, with the filters that come with it ([_place]).
/// The player's settings, presets and own filters stay. With [repair] it is Repair, for files that are missing.
/// While the filters are kept off the UI, it also brings the newest list of the UI.
Future<AddonOutcome> updateReShade(
  ProviderContainer container, {
  bool repair = false,
}) => _job(
  container,
  repair ? AddonWorkKind.repairing : AddonWorkKind.updating,
  (setup, onProgress) async {
    final record = setup.record;
    if (record == null) return const AddonCancelled();
    await _requireClosed(container);

    return _withFetch(container, setup, onProgress, (fetch, workshop) async {
      final (:list, :kept) = await _newestList(fetch, record);
      final next = await _make(fetch, workshop, list, inUse: setup.folder);
      await _requireClosed(container);
      await _place(container, setup, record, next, workshop, whole: false);
      return AddonDone(uiListKept: kept);
    });
  },
);

/// Keeps the filters off the game's UI, or lets them cover it again, from the next start of the game.
///
/// It is an update that leaves out or adds what is only there for this: the build of ReShade that loads add-ons, and REST.
/// The launcher may be open, since its settings stay as they are.
/// When a file that it needs is gone before or right after it was placed, everything stays as it was.
Future<AddonOutcome> setFiltersOffUi(
  ProviderContainer container, {
  required bool on,
}) => _job(container, AddonWorkKind.downloading, (setup, onProgress) async {
  final record = setup.record;
  if (record == null || (record.ui != null) == on) {
    return const AddonCancelled();
  }
  await _requireGameClosed(container);

  return _withFetch(container, setup, onProgress, (fetch, workshop) async {
    final list = on ? await fetch.uiList() : null;
    final next = await _make(fetch, workshop, list, inUse: setup.folder);
    await _requireGameClosed(container);
    await _place(container, setup, record, next, workshop, whole: true);
    _log.info('filters kept off the UI', fields: {'on': on});
    return const AddonDone();
  });
});

/// The list of the game's UI for a ReShade that goes in place again: null when [record] has filters cover the UI.
///
/// When the newest one can't be had, it is the one from before, and `kept` is why.
/// ReShade has to go in place anyway, since without its file the game doesn't start.
Future<({UiList? list, AddonOutcome? kept})> _newestList(
  ReShadeFetch fetch,
  ReShadeRecord? record,
) async {
  final was = record?.ui?.list;
  if (was == null) return (list: null, kept: null);
  try {
    return (list: await fetch.uiList(), kept: null);
  } on AddonStop catch (stop) {
    _log.warning(
      'newest UI list not used',
      fields: {
        'kept': was.file,
        'why': switch (stop.outcome) {
          AddonFailed(:final why) => why.name,
          _ => 'unsupported',
        },
      },
    );
    return (list: was, kept: stop.outcome);
  }
}

/// Downloads ReShade and makes its folder in [workshop], with what keeps filters off the UI when there is a [list] of it.
/// The settings are those of a first start, or what [inUse] lacks of them ([addReShadeSettings]).
Future<({Directory made, ReShadeUi? ui})> _make(
  ReShadeFetch fetch,
  Directory workshop,
  UiList? list, {
  Directory? inUse,
}) async {
  final parts = await fetch.parts(keepUi: list != null);
  final made = Directory(p.join(workshop.path, 'new'));
  await buildReShade(made, parts);
  await addReShadeSettings(made, inUse: inUse);
  if (list == null) return (made: made, ui: null);
  final files = await addUiKeeper(made, parts.rest!, list.shaders);
  return (made: made, ui: (list: list, files: files));
}

/// Puts what [_make] made over ReShade's files, and into the record, which is [was] until then.
/// Files that only kept filters off the UI go when they aren't needed anymore.
/// The filters that come with ReShade only replace those in place when [was] is another version of it.
/// Otherwise one that is there stays, since it can be the player's own, such as another `lut.png`.
/// When any of it fails, everything is as it was.
///
/// A virus scanner can take a file out of [next], or right after it was placed. Without ReShade itself in [next], nothing is placed.
/// For the rest, [whole] says what then happens:
/// - true takes everything back, so the setting never says on or off while its files say something else;
/// - false leaves what did get there. ReShade without REST only has filters over the UI, while without ReShade the game doesn't start.
///   The job still ends as failed, and the card offers to put back what is gone.
Future<void> _place(
  ProviderContainer container,
  _Setup setup,
  ReShadeRecord was,
  ({Directory made, ReShadeUi? ui}) next,
  Directory workshop, {
  required bool whole,
}) async {
  Future<void> check() =>
      _requireFiles(setup.folder, [if (next.ui != null) restLibrary]);

  await _requireFiles(next.made, whole ? next.ui?.files : null);
  final old = was.ui?.files ?? const [];
  final files = next.ui?.files ?? const [];
  for (final path in files) {
    final file = File(p.join(setup.folder.path, path));
    if (old.contains(path) || !await file.exists()) continue;
    throw AddonStop(AddonFailed(AddonFailure.fileInTheWay, file.path));
  }
  await WritesInFlight.shared.track(() async {
    final undo = await placeReShade(
      next.made,
      setup.folder,
      replaced: Directory(p.join(workshop.path, 'old')),
      replacing: was.version == reShadeVersion
          ? [reShadeLibrary, ...files]
          : null,
      gone: [
        for (final path in old)
          if (!files.contains(path)) path,
      ],
    );
    var recorded = false;
    try {
      await _record(
        container,
        setup,
        ReShadeRecord(
          version: reShadeVersion,
          original: was.original,
          ui: next.ui,
        ),
      );
      recorded = true;
      if (whole) await check();
    } catch (_) {
      await undo();
      if (recorded) await _record(container, setup, was);
      rethrow;
    }
  });
  if (!whole) await check();
}

/// Has ReShade open its menu with [combo], a combination of `key_combo.dart`, from the next start of the game.
/// Nothing is done for one that ReShade can't have ([reShadeKeyOf]).
/// When ReShade's settings are gone, those of a first start come back with it.
///
/// Nothing changes while the game runs ([AddonFailure.gameRunning]), since ReShade writes the file itself then.
Future<AddonOutcome> setReShadeKey(
  ProviderContainer container,
  String combo,
) => _job(container, AddonWorkKind.saving, (setup, _) async {
  final key = reShadeKeyOf(combo);
  if (setup.record == null || key == null) return const AddonCancelled();
  // Asked before the read: a game that closes in between has written newer settings by then.
  await _requireGameClosed(container);
  // A file that ReShade makes itself doesn't name the folders with the filters.
  await WritesInFlight.shared.track(
    () => addReShadeSettings(setup.folder, inUse: setup.folder),
  );
  final ini = File(p.join(setup.folder.path, reShadeIni));
  final was = await ini.readAsString(encoding: latin1);
  final next = withReShadeMenuKey(was, key);
  if (next != was) {
    await WritesInFlight.shared.track(
      () => writeBytesReplacing(ini, latin1.encode(next)),
    );
    _log.info("ReShade's menu key changed", fields: {'key': key});
  }
  return const AddonDone();
});

/// How [uninstallReShade] ended.
sealed class ReShadeUninstall {
  const ReShadeUninstall();
}

/// The launcher's settings are as they were before, and [outcome] is what became of the folder.
/// When that is still there, ReShade is installed and off.
class ReShadeUninstalled extends ReShadeUninstall {
  const ReShadeUninstalled(this.outcome);

  final DeleteOutcome outcome;
}

/// The launcher's settings couldn't be changed, so everything is as it was.
class ReShadeNotUninstalled extends ReShadeUninstall {
  const ReShadeNotUninstalled(this.failed);

  final AddonFailed failed;
}

/// Gives the launcher its own settings back, and then moves ReShade's folder to the trash, with the player's presets in it.
/// [forGood] deletes the folder from the disk instead, for a trash that can't take it.
///
/// Null when another job on ReShade is running: then nothing is done.
Future<ReShadeUninstall?> uninstallReShade(
  ProviderContainer container, {
  bool forGood = false,
}) => _working(container, AddonWorkKind.uninstalling, (_) async {
  try {
    final setup = await _setUp(container);
    final record = setup.record;
    if (record == null) {
      return const ReShadeUninstalled(DeleteOutcome(DeleteStatus.missing));
    }
    return await WritesInFlight.shared.track(() async {
      await _changeLauncher(container, setup, _unlisted(record, forGood: true));
      final outcome = await _delete(container, setup.folder, forGood: forGood);
      if (outcome.deleted) {
        final others = {...setup.records}..remove(setup.key);
        if (!await container.read(reShadeStoreProvider).write(others)) {
          _log.warning(
            'addon record not removed',
            fields: {'addon': 'reshade'},
          );
        }
      }
      return ReShadeUninstalled(outcome);
    });
  } catch (e, stack) {
    // Only a fetch is ever cancelled.
    return ReShadeNotUninstalled(
      addonJobStopped(AddonId.reShade, AddonWorkKind.uninstalling, e, stack)
          as AddonFailed,
    );
  }
});

/// A folder that is gone already counts as deleted.
Future<DeleteOutcome> _delete(
  ProviderContainer container,
  Directory folder, {
  required bool forGood,
}) async {
  if (!await folder.exists()) return const DeleteOutcome(DeleteStatus.deleted);
  final mods = await container.read(modManagerServiceProvider.future);
  try {
    return await mods.deleteFolder(folder, forGood: forGood);
  } on FileSystemException catch (e) {
    _log.error(
      'addon folder not deleted',
      error: e,
      fields: {'folder': folder.path},
    );
    return const DeleteOutcome(DeleteStatus.failed);
  }
}

/// What every job needs, read before it does anything.
class _Setup {
  const _Setup({
    required this.folder,
    required this.key,
    required this.records,
    required this.launcher,
  });

  final Directory folder;

  /// The ZZMI folder's key in [records].
  final String key;
  final ReShadeRecords records;

  /// Reads the settings of the launcher that [folder] belongs to, as they are now.
  /// Taken once, so a ZZMI folder chosen in Settings during the job doesn't lead to another launcher.
  final Future<LauncherConfig> Function() launcher;

  /// Null while Zenith hasn't installed ReShade here.
  ReShadeRecord? get record => records[key];
}

Future<_Setup> _setUp(ProviderContainer container) async {
  final zzmiPath = container.read(zzmiPathProvider);
  if (zzmiPath.isEmpty) {
    throw const AddonStop(AddonFailed(AddonFailure.library));
  }
  final folder = reShadeFolder(zzmiPath);
  final readLauncher = container.read(launcherConfigProvider);
  try {
    await ApiService.refuseFolderOutsideSandbox(folder.path);
  } catch (e) {
    throw AddonStop(AddonFailed(AddonFailure.library, e));
  }
  final records = await container.read(reShadeStoreProvider).read();
  if (records == null) {
    throw const AddonStop(AddonFailed(AddonFailure.record));
  }
  return _Setup(
    folder: folder,
    key: await reShadeRecordKey(zzmiPath),
    records: records,
    launcher: () async =>
        await readLauncher() ??
        (throw const AddonStop(AddonFailed(AddonFailure.noLauncher))),
  );
}

/// Runs [body] as the job on ReShade, with what it needs read first.
Future<AddonOutcome> _job(
  ProviderContainer container,
  AddonWorkKind kind,
  Future<AddonOutcome> Function(
    _Setup setup,
    void Function(double? progress) onProgress,
  )
  body,
) async =>
    await _working<AddonOutcome>(container, kind, (onProgress) async {
      try {
        return await body(await _setUp(container), onProgress);
      } catch (e, stack) {
        return addonJobStopped(AddonId.reShade, kind, e, stack);
      }
    }) ??
    const AddonCancelled();

/// [runAddonWork] for ReShade, whose state is read from the disk again afterwards.
Future<T?> _working<T extends Object>(
  ProviderContainer container,
  AddonWorkKind kind,
  Future<T> Function(void Function(double? progress) onProgress) body,
) => runAddonWork(container, AddonId.reShade, kind, (onProgress) async {
  try {
    return await body(onProgress);
  } finally {
    container.invalidate(reShadeProvider);
  }
}, readAfter: [reShadeProvider.future]);

/// Runs [body] with the downloads of the job, and with a folder for it to make things in.
/// That is beside ReShade's own, so what is made there only has to be renamed. Both are deleted afterwards.
Future<T> _withFetch<T>(
  ProviderContainer container,
  _Setup setup,
  void Function(double? progress) onProgress,
  Future<T> Function(ReShadeFetch fetch, Directory workshop) body,
) async {
  final fetch = ReShadeFetch(container, onProgress: onProgress);
  final workshop = Directory(
    p.join(p.dirname(setup.folder.path), '.zenith-reshade'),
  );
  try {
    // Zenith may have been closed during the job before this one.
    await _clear(workshop);
    return await body(fetch, workshop);
  } finally {
    await fetch.end();
    await _clear(workshop);
  }
}

Future<void> _clear(Directory workshop) async {
  try {
    if (await workshop.exists()) await workshop.delete(recursive: true);
  } on FileSystemException catch (e) {
    _log.warning(
      'folder of a job not deleted',
      error: e,
      fields: {'folder': workshop.path},
    );
  }
}

Future<void> _record(
  ProviderContainer container,
  _Setup setup,
  ReShadeRecord record,
) async {
  final recorded = await container.read(reShadeStoreProvider).write({
    ...setup.records,
    setup.key: record,
  });
  if (!recorded) throw const AddonStop(AddonFailed(AddonFailure.record));
}

/// Stops a change of ReShade's settings while the game runs.
Future<void> _requireGameClosed(ProviderContainer container) async {
  if (await container.read(isGameRunningProvider)()) {
    throw const AddonStop(AddonFailed(AddonFailure.gameRunning));
  }
}

/// Stops the job while the launcher or the game runs, and when nobody can tell whether the launcher does.
Future<void> _requireClosed(ProviderContainer container) async {
  try {
    if (!await container.read(isGameRunningProvider)() &&
        !await container.read(isLauncherRunningProvider)()) {
      return;
    }
  } catch (e) {
    throw AddonStop(AddonFailed(AddonFailure.launcherOpen, e));
  }
  throw const AddonStop(AddonFailed(AddonFailure.launcherOpen));
}

/// Writes what [change] makes of the launcher's settings.
/// They are read right before that, so nothing the player changed during a download is lost.
/// [first] gets what they have now, and runs before the write.
Future<void> _changeLauncher(
  ProviderContainer container,
  _Setup setup,
  FutureOr<LauncherLibraries> Function(LauncherConfig now) change, {
  Future<void> Function(LauncherLibraries now)? first,
}) async {
  // Asked before the read: a launcher that closes in between has written newer settings by then.
  await _requireClosed(container);
  final now = await setup.launcher();
  await first?.call(now.libraries);
  await now.write(await change(now));
}

/// ReShade on the list, unless its file is missing: the launcher refuses to start the game then.
/// A virus scanner can take the file right after an install put it there.
Future<LauncherLibraries> Function(LauncherConfig now) _listed(_Setup setup) =>
    (now) async {
      await _requireFiles(setup.folder);
      return withReShade(
        now.libraries,
        importerFolder: now.importerFolder,
        throughWine: PlatformServiceFactory.getInstance().launchesThroughWine,
      );
    };

/// Stops the job when ReShade's own file isn't in [folder], or one of [uiFiles], which keep the filters off the UI.
Future<void> _requireFiles(Directory folder, [List<String>? uiFiles]) async {
  final library = File(p.join(folder.path, reShadeLibrary));
  if (!await library.exists()) {
    throw AddonStop(
      AddonFailed(
        AddonFailure.fileGone,
        FileSystemException('ReShade is missing', library.path),
      ),
    );
  }
  for (final path in uiFiles ?? const <String>[]) {
    final file = File(p.join(folder.path, path));
    if (await file.exists()) continue;
    throw AddonStop(AddonFailed(AddonFailure.uiFileGone, file.path));
  }
}

LauncherLibraries Function(LauncherConfig now) _unlisted(
  ReShadeRecord record, {
  required bool forGood,
}) =>
    (now) => withoutReShade(
      now.libraries,
      record.original,
      importerFolder: now.importerFolder,
      forGood: forGood,
    );

/// Stops an install when [launcher] is too old for ReShade, or when there is a ReShade that Zenith didn't install.
Future<void> _requireRoom(LauncherConfig launcher, _Setup setup) async {
  final version = launcher.version;
  if (version == null || compareNatural(version, oldestReShadeLauncher) < 0) {
    throw AddonStop(AddonFailed(AddonFailure.launcherTooOld, version));
  }
  final line = otherReShadeLine(
    launcher.libraries,
    importerFolder: launcher.importerFolder,
    installed: setup.record != null,
  );
  if (line != null) {
    throw AddonStop(AddonFailed(AddonFailure.reShadeListed, line));
  }
  final folder = setup.folder.path;
  final other =
      (await FileSystemEntity.type(folder, followLinks: false) !=
              FileSystemEntityType.notFound
          ? folder
          : null) ??
      await _reShadeBesideGame(launcher.gameFolder);
  if (other != null) {
    throw AddonStop(AddonFailed(AddonFailure.otherReShade, other));
  }
}

/// The names that ReShade's own installer gives it, for a game such as this one.
const _besideGame = {'reshade64.dll', 'dxgi.dll', 'd3d11.dll'};

/// The file in [gameFolder] that is a ReShade: other programs use the same names, and only ReShade has its author's in it.
Future<String?> _reShadeBesideGame(String? gameFolder) async {
  if (gameFolder == null) return null;
  await for (final entity in Directory(gameFolder).list()) {
    if (entity is File &&
        _besideGame.contains(p.basename(entity.path).toLowerCase()) &&
        latin1.decode(await entity.readAsBytes()).contains('crosire')) {
      return entity.path;
    }
  }
  return null;
}
