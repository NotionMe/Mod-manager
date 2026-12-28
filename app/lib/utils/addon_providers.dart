import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../models/addon.dart';
import '../models/character_info.dart';
import '../models/gamebanana/gb_mod.dart';
import '../services/addons/addon_catalog.dart';
import '../services/addons/addon_store.dart';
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
  restoring,
  uninstalling,
  moving,

  /// Changing a setting, other than [turningOn].
  saving,

  /// Turning on a setting that has to be downloaded first.
  turningOn;

  bool get isSetting => this == saving || this == turningOn;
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
bool addonSwitchIsLive(Map<AddonId, AddonWork> work, AddonId id) =>
    work[id]?.kind.isSetting ?? true;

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

/// Why the last press on No Outlines in the open settings window didn't turn it on.
/// Without that window a card in the corner says it.
final noOutlinesTroubleProvider = StateProvider<AddonTrouble?>((ref) => null);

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
      ref.watch(addonModsProvider).isNotEmpty;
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

  /// Reads every addon's page. Each shows as soon as it is there, and one that fails leaves the others alone.
  /// [force] asks GameBanana again for a page that was read a moment ago.
  Future<void> refresh({bool force = false}) async {
    final answered = await Future.wait([
      for (final id in AddonId.values)
        _read(id, force: force).then((_) => true, onError: (Object _) => false),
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
          .modProfile(addonCatalog[id]!.modId, refresh: force);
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
