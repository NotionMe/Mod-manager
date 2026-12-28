import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/addon.dart';
import '../models/character_info.dart';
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
