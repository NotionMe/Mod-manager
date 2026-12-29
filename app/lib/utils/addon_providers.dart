import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:path/path.dart' as p;

import '../models/addon.dart';
import '../models/character_info.dart';
import '../models/gamebanana/gb_mod.dart';
import '../services/addons/addon_catalog.dart';
import '../services/addons/addon_store.dart';
import '../services/addons/reshade/launcher_config.dart';
import '../services/addons/reshade/reshade_files.dart';
import '../services/addons/reshade/reshade_ini.dart';
import '../services/addons/reshade/reshade_store.dart';
import '../services/platform_service_factory.dart';
import '../services/wine_runners.dart' show compareNatural;
import 'read_listened.dart';
import 'serial_queue.dart';
import 'state_providers.dart';

/// The one store of `addons.json` for the app's lifetime, so its refusal to write over an unreadable file holds.
/// Tests override it with one at a temporary path.
final addonStoreProvider = Provider<AddonStore>((ref) => AddonStore());

/// What Zenith remembers about addons, changed only through [AddonsNotifier.change].
/// It fails with [AddonsUnreadable] while the file can't be read.
final addonsProvider = AsyncNotifierProvider<AddonsNotifier, AddonsData>(
  AddonsNotifier.new,
);

/// `addons.json` is there and can't be read, so nobody knows which mods are addons.
class AddonsUnreadable implements Exception {
  const AddonsUnreadable();
}

class AddonsNotifier extends AsyncNotifier<AddonsData> {
  final SerialQueue _queue = SerialQueue();

  @override
  Future<AddonsData> build() async =>
      await ref.watch(addonStoreProvider).read() ??
      (throw const AddonsUnreadable());

  /// Writes what [change] makes of the record, once every change before it has ended.
  /// Answers false, with nothing changed, when the file can't be read or written.
  Future<bool> change(AddonsData Function(AddonsData was) change) =>
      _queue.run(() async {
        final AddonsData next;
        try {
          next = change(await future);
        } on AddonsUnreadable {
          return false;
        }
        if (!await ref.read(addonStoreProvider).write(next)) return false;
        state = AsyncData(next);
        return true;
      });
}

/// The record in [read], a value of [addonsProvider]: no addons until the file is read, and while it can't be.
AddonsData knownAddons(AsyncValue<AddonsData> read) =>
    read.value ?? const AddonsData();

/// The addons that are in the library now, each with its mod.
final addonModsProvider = Provider<Map<AddonId, ModInfo>>(
  (ref) => addonModsIn(
    ref.watch(modsProvider),
    knownAddons(ref.watch(addonsProvider)),
  ),
);

/// The library without its addons: what a screen reads that shows, counts, switches or updates mods.
/// Until `addons.json` is read, and while it can't be, an addon is in it like any other mod.
final ordinaryModsProvider = Provider<List<ModInfo>>(
  (ref) => ordinaryModsIn(
    ref.watch(modsProvider),
    knownAddons(ref.watch(addonsProvider)),
  ),
);

/// The addon whose folder is [modId], or null for an ordinary mod.
AddonId? addonOfMod(ProviderContainer container, String modId) {
  for (final MapEntry(key: id, value: mod)
      in container.read(addonModsProvider).entries) {
    if (mod.id == modId) return id;
  }
  return null;
}

/// [addonModsProvider] for a [library] and [addons] in hand.
Map<AddonId, ModInfo> addonModsIn(List<ModInfo> library, AddonsData addons) => {
  for (final MapEntry(key: id, value: record) in addons.installed.entries)
    id: ?_modOf(record, library),
};

/// [ordinaryModsProvider] for a [library] and [addons] in hand.
List<ModInfo> ordinaryModsIn(List<ModInfo> library, AddonsData addons) {
  final folders = {
    for (final mod in addonModsIn(library, addons).values) mod.id,
  };
  if (folders.isEmpty) return library;
  return [
    for (final mod in library)
      if (!folders.contains(mod.id)) mod,
  ];
}

/// The mod with [record]'s uid. A folder copied in a file manager has it too, and then the recorded name decides.
ModInfo? _modOf(AddonRecord record, List<ModInfo> library) {
  final copies = library.where((mod) => mod.uid == record.uid);
  return copies.where((mod) => mod.id == record.folder).firstOrNull ??
      copies.firstOrNull;
}

/// What a job on an addon is doing.
enum AddonWorkKind {
  installing,
  updating,

  /// Putting back a file of ReShade without which the game doesn't start.
  repairing,
  restoring,
  uninstalling,
  moving,

  /// Changing a setting, other than [downloading].
  saving,

  /// Changing a setting that something has to be downloaded for.
  downloading;

  bool get isSetting => this == saving || this == downloading;
}

/// [progress] is the share of the download that is in, null while nothing is downloading or its size isn't known.
typedef AddonWork = ({AddonWorkKind kind, double? progress});

/// The job running on each addon. There is one at a time, and a press while it runs does nothing.
/// Only a change of the settings in `Config.ini` waits for the one before it.
final addonWorkProvider = StateProvider<Map<AddonId, AddonWork>>(
  (ref) => const {},
);

/// Whether the switch of [id] can be pressed during [work].
/// A press during a change of its settings waits for that. During any other job its card has no switch.
/// Nothing waits for a job on ReShade, so while one of its settings downloads there is nothing to press.
bool addonSwitchIsLive(Map<AddonId, AddonWork> work, AddonId id) =>
    switch (work[id]?.kind) {
      null => true,
      AddonWorkKind.downloading => id != AddonId.reShade,
      final kind => kind.isSetting,
    };

/// Why the last job of an addon came to nothing, for its card or its settings window to say.
sealed class AddonTrouble {
  const AddonTrouble();
}

/// The page or the file couldn't be fetched, and nothing changed.
class AddonNotDownloaded extends AddonTrouble {
  const AddonNotDownloaded();
}

/// Zenith doesn't know this version. [files] are what a report names.
/// With [noOutlines] it is only the file of the No Outlines setting that it doesn't know.
/// For ReShade it is always the list of the game's UI.
class AddonRefused extends AddonTrouble {
  const AddonRefused(this.files, {required this.noOutlines});

  final List<String> files;
  final bool noOutlines;
}

/// What each card says went wrong, until the addon's next job.
/// Changing a setting leaves it there, except a refusal of No Outlines, which goes once that setting is changed.
///
/// Here rather than on the page, which is gone while the user looks at another one.
final addonTroubleProvider = StateProvider<Map<AddonId, AddonTrouble>>(
  (ref) => const {},
);

/// The addon whose settings window is open.
final addonSettingsOpenProvider = StateProvider<AddonId?>((ref) => null);

/// Why the last press in the open settings window on a setting that downloads something didn't turn it on.
/// A window has one such setting at most. Without the window a card in the corner says it.
final settingTroubleProvider = StateProvider<AddonTrouble?>((ref) => null);

/// The addon whose card the Addons page has to scroll to. The page sets it back to null once it did.
final addonInViewProvider = StateProvider<AddonId?>((ref) => null);

/// Opens the Addons page, with the card of [id] in view when it is given.
void openAddon(ProviderContainer container, AddonId? id) {
  container.read(addonInViewProvider.notifier).state = id;
  container.read(destinationProvider.notifier).state = AppDestination.addons;
}

/// Whether the mod library and the ZZMI folder are chosen, which every job on an addon needs.
final addonFoldersSetProvider = Provider<bool>(
  (ref) =>
      ref.watch(modsPathProvider).isNotEmpty &&
      ref.watch(zzmiPathProvider).isNotEmpty,
);

/// Whether Check all for updates has anything to ask for: a mod that can be checked, or an addon.
/// Not before `addons.json` is read, since an addon still counts as an ordinary mod then.
final canCheckLibraryProvider = Provider<bool>((ref) {
  final reading = ref.watch(
    addonsProvider.select((read) => read.isLoading && !read.hasValue),
  );
  if (reading) return false;
  return ref.watch(bulkUpdateCheckPlanProvider).hasWork ||
      ref.watch(addonModsProvider).isNotEmpty ||
      ref.watch(reShadeKeepsUiProvider);
});

/// The addons' pages on GameBanana, as they were last read this session.
final addonPagesProvider = NotifierProvider<AddonPagesNotifier, AddonPages>(
  AddonPagesNotifier.new,
);

/// One addon's page and why the last try to read it failed. After a failure the page from before stays.
typedef AddonPage = ({GbMod? page, Object? error});

class AddonPages {
  const AddonPages({this._byAddon = const {}, this.checkedAt});

  final Map<AddonId, AddonPage> _byAddon;

  /// When a refresh last got an answer, null before one has.
  final DateTime? checkedAt;

  AddonPage of(AddonId id) => _byAddon[id] ?? (page: null, error: null);
}

class AddonPagesNotifier extends Notifier<AddonPages> {
  @override
  AddonPages build() => const AddonPages();

  /// Reads every mod's page, and the one with ReShade's list of the UI while that is in use.
  /// Each shows as soon as it is there, and one that fails leaves the others alone.
  /// [force] asks GameBanana again for a page that was read a moment ago.
  Future<void> refresh({bool force = false}) async {
    Future<bool> answers(AddonId id) =>
        _read(id, force: force).then((_) => true, onError: (Object _) => false);
    final answered = await Future.wait([
      for (final id in AddonId.mods) answers(id),
      readReShadeKeepsUi(ref.container)
          .then((kept) => kept ? answers(AddonId.reShade) : false),
    ]);
    if (!ref.mounted || !answered.contains(true)) return;
    state = AddonPages(byAddon: state._byAddon, checkedAt: DateTime.now());
  }

  /// The page of [id] as it is now, for a job that is about to download from it. Throws when it can't be read.
  Future<GbMod> read(AddonId id) => _read(id, force: true);

  Future<GbMod> _read(AddonId id, {required bool force}) async {
    try {
      final page = await ref
          .read(gameBananaClientProvider)
          .modProfile(addonPageId(id), refresh: force);
      _show(id, (page: page, error: null));
      return page;
    } catch (e) {
      _show(id, (page: state.of(id).page, error: e));
      rethrow;
    }
  }

  void _show(AddonId id, AddonPage page) {
    if (!ref.mounted) return;
    state = AddonPages(
      byAddon: {...state._byAddon, id: page},
      checkedAt: state.checkedAt,
    );
  }
}

/// The one store of `reshade.json` for the app's lifetime, as [addonStoreProvider] is of `addons.json`.
/// Tests override it with one at a temporary path.
final reShadeStoreProvider = Provider<ReShadeStore>((ref) => ReShadeStore());

/// Reads the settings of the XXMI Launcher that the ZZMI folder in Settings belongs to ([LauncherConfig.of]).
/// Every call reads the file again, since the launcher writes it too.
final launcherConfigProvider = Provider<Future<LauncherConfig?> Function()>((
  ref,
) {
  final zzmiPath = ref.watch(zzmiPathProvider);
  final launchTarget = ref.watch(launchTargetProvider);
  final winePrefix = ref.watch(winePrefixProvider);
  return () => LauncherConfig.of(
    zzmiPath,
    launchTarget: launchTarget,
    winePrefix: winePrefix,
    throughWine: PlatformServiceFactory.getInstance().launchesThroughWine,
  );
});

/// `reshade.json` is there and can't be read, so nobody knows whether Zenith installed ReShade.
class ReShadeUnreadable implements Exception {
  const ReShadeUnreadable();
}

/// What the disk says about the ReShade that Zenith installed in the ZZMI folder. Everything is false without one.
class ReShadeState {
  const ReShadeState({
    this.installed = false,
    this.on = false,
    this.fileMissing = false,
    this.launcherWillAsk = false,
    this.hasUpdate = false,
    this.uiListFile,
    this.menuKey,
  });

  /// False as well once its folder is gone, unless the launcher still lists it.
  final bool installed;

  /// Whether the launcher loads it, which the player can also change in the launcher.
  final bool on;

  /// The launcher lists ReShade and its file isn't there, so the launcher refuses to start the game.
  final bool fileMissing;

  /// The list hasn't been signed yet, so the launcher asks at its next start whether to Keep it.
  final bool launcherWillAsk;

  /// This Zenith has a newer version, or a file is gone that an update puts back:
  /// ReShade's own while it is off, or REST's while the filters are kept off the UI.
  /// A newer list of the UI isn't in it, since that comes from a page: `reShadeHasUpdateProvider` has both.
  final bool hasUpdate;

  /// The GameBanana file with the list of the game's UI that is in use. Null while the filters cover the UI too.
  final int? uiListFile;

  /// Whether the filters are kept off the game's UI.
  bool get uiKept => uiListFile != null;

  /// The key of ReShade's menu as `ReShade.ini` has it, such as `122,0,0,0`. Null when it has none.
  final String? menuKey;

  /// [menuKey] as a combination to show ([shownReShadeKey]). Before an install it is the one that comes with that.
  String get menuCombo =>
      shownReShadeKey(installed ? menuKey : reShadeFirstKey);
}

/// [reShadeKeepsUiProvider] once ReShade's state is read.
Future<bool> readReShadeKeepsUi(ProviderContainer container) async {
  try {
    return (await readListened(container, reShadeProvider.future)).uiKept;
  } catch (_) {
    return false;
  }
}

/// Whether ReShade's filters are kept off the game's UI. False while nobody knows.
final reShadeKeepsUiProvider = Provider.autoDispose<bool>(
  (ref) =>
      ref.watch(reShadeProvider.select((read) => read.value?.uiKept ?? false)),
);

/// Whether the addon [id] is on. Null while it isn't installed, or nobody knows yet.
final addonOnProvider = Provider.autoDispose.family<bool?, AddonId>(
  (ref, id) => id == AddonId.reShade
      ? ref.watch(
          reShadeProvider.select(
            (read) => switch (read.value) {
              ReShadeState(installed: true, :final on) => on,
              _ => null,
            },
          ),
        )
      : ref.watch(addonModsProvider.select((addons) => addons[id]?.isActive)),
);

/// Read again after every job on ReShade, when the Addons page or ReShade's settings open, and when the game starts or closes.
/// Also with every scan of the library, which the window getting focus starts: the player may come from the launcher.
final reShadeProvider = AsyncNotifierProvider<ReShadeNotifier, ReShadeState>(
  ReShadeNotifier.new,
);

class ReShadeNotifier extends AsyncNotifier<ReShadeState> {
  @override
  Future<ReShadeState> build() async {
    ref.watch(libraryScansProvider);
    ref.watch(gameWatchProvider);
    final zzmiPath = ref.watch(zzmiPathProvider);
    final readLauncher = ref.watch(launcherConfigProvider);
    final store = ref.watch(reShadeStoreProvider);
    if (zzmiPath.isEmpty) return const ReShadeState();

    final records = await store.read() ?? (throw const ReShadeUnreadable());
    final record = records[await reShadeRecordKey(zzmiPath)];
    if (record == null) return const ReShadeState();

    final folder = reShadeFolder(zzmiPath);
    final launcher = await readLauncher();
    final on =
        launcher != null &&
        listsReShade(
          launcher.libraries,
          importerFolder: launcher.importerFolder,
        );
    if (!on && !await folder.exists()) return const ReShadeState();

    final missing = !await File(p.join(folder.path, reShadeLibrary)).exists();
    final ini = File(p.join(folder.path, reShadeIni));
    return ReShadeState(
      installed: true,
      on: on,
      fileMissing: on && missing,
      launcherWillAsk: on && launcher.libraries.signature.isEmpty,
      hasUpdate:
          compareNatural(record.version, reShadeVersion) < 0 ||
          (!on && missing) ||
          (record.ui != null &&
              !await File(p.join(folder.path, restLibrary)).exists()),
      uiListFile: record.ui?.list.file,
      menuKey: await ini.exists()
          ? reShadeMenuKey(await ini.readAsString(encoding: latin1))
          : null,
    );
  }
}
