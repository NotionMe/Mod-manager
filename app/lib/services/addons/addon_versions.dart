/// Which version of an addon there is to install, to update to and to go back to.
library;

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/constants.dart';
import '../../models/addon.dart';
import '../../models/character_info.dart';
import '../../models/gamebanana/gb_file.dart';
import '../../utils/addon_providers.dart';
import '../../utils/state_providers.dart';
import '../backup/snapshot_service.dart';
import 'addon_catalog.dart';
import 'addon_folder.dart';

/// Whether [picked], the file to install off the addon's page, is another one than [installed] has.
/// It is when nothing says which file that is. The same file uploaded again isn't.
bool addonHasUpdate(ModInfo installed, GbFile? picked) {
  if (picked == null) return false;
  final base = installed.origin?.base;
  if (base?.fileId == picked.idRow) return false;
  final md5 = base?.archiveMd5;
  return md5 == null || md5.toLowerCase() != picked.md5Checksum?.toLowerCase();
}

/// The version Go back puts in place: the newest saved one whose file is older than the installed one.
/// Going back saves the version it replaces, so without that rule a second press would go forward again.
/// A saved one whose file isn't known is older too, since the file is known of every version that the app wrote.
///
/// Null when the installed file isn't known, since nothing then says which saved ones are older.
ModSnapshot? previousVersionOf(
  int? installedFileId,
  List<(ModSnapshot, int? fileId)> saved,
) {
  if (installedFileId == null) return null;
  ModSnapshot? newest;
  for (final (snapshot, fileId) in saved) {
    if (fileId != null && fileId >= installedFileId) continue;
    if (newest == null || snapshot.takenAt.isAfter(newest.takenAt)) {
      newest = snapshot;
    }
  }
  return newest;
}

/// The file of an addon that its page offers now. For ReShade it is the list of the game's UI.
///
/// [supported] is false when the page has no file that fits, or its archive had another shape than this Zenith knows.
/// Until the page is read there is no file, and nothing is known against it.
typedef NewestAddon = ({GbFile? file, bool supported});

final newestAddonProvider = Provider.family<NewestAddon, AddonId>((ref, id) {
  final page = ref.watch(
    addonPagesProvider.select((pages) => pages.of(id).page),
  );
  if (page == null) return (file: null, supported: true);
  final file = pickAddonFile(id, page.currentFiles);
  final refused = knownAddons(ref.watch(addonsProvider)).refused[id];
  return (
    file: file,
    supported:
        file != null &&
        (refused?.fileId != file.idRow ||
            refused?.appVersion != AppConstants.appVersion),
  );
});

/// The file that Update writes over the installed addon, or null when there is no update to offer.
/// The newest version is one too while the folder doesn't have the shape Zenith needs for its settings.
final addonUpdateProvider = Provider.autoDispose.family<GbFile?, AddonId>((
  ref,
  id,
) {
  final mod = ref.watch(addonModsProvider.select((addons) => addons[id]));
  final (:file, :supported) = ref.watch(newestAddonProvider(id));
  if (mod == null || !supported) return null;
  final fits = ref.watch(addonFitsProvider(id)).value ?? true;
  return addonHasUpdate(mod, file) || !fits ? file : null;
});

/// Whether ReShade's card offers Update: for ReShade's files ([ReShadeState.hasUpdate]), and for a newer list of the game's UI while that is in use.
final reShadeHasUpdateProvider = Provider.autoDispose<bool>((ref) {
  final reShade = ref.watch(reShadeProvider).value;
  if (reShade == null) return false;
  if (reShade.hasUpdate) return true;
  if (!reShade.uiKept) return false;
  final (:file, :supported) = ref.watch(newestAddonProvider(AddonId.reShade));
  return supported && file != null && file.idRow != reShade.uiListFile;
});

/// Whether the folder of the installed addon has the shape Zenith knows. Looked at again after every scan.
/// A folder that can't be read counts as fitting, since that says nothing about its version.
///
/// It is kept while nothing shows it, so a card that comes back never starts without its Update.
final addonFitsProvider = FutureProvider.family<bool, AddonId>((ref, id) async {
  ref.watch(libraryScansProvider);
  final mod = ref.watch(addonModsProvider.select((addons) => addons[id]));
  if (mod == null) return true;
  final library = (await ref.watch(modManagerServiceProvider.future)).modsPath;
  if (library == null) return true;
  try {
    return await matchesAddonShape(id, Directory(p.join(library, mod.id)));
  } on FileSystemException {
    return true;
  }
});

/// The saved version Go back puts in place, or null when there is none ([previousVersionOf]).
/// Kept while nothing shows it, as [addonFitsProvider] is.
final previousAddonProvider = FutureProvider.family<ModSnapshot?, AddonId>((
  ref,
  id,
) async {
  final mod = ref.watch(addonModsProvider.select((addons) => addons[id]));
  final uid = mod?.uid;
  if (mod == null || uid == null) return null;
  final saved = await ref.watch(modSnapshotsProvider(uid).future);
  return previousVersionOf(mod.origin?.base?.fileId, [
    for (final (:snapshot, :origin) in saved) (snapshot, origin?.base?.fileId),
  ]);
});

/// What reading the addons' pages again came to: the installed ones with an update, and every one whose page failed.
/// ReShade is only among them while its filters are kept off the UI, since nothing is read for it otherwise.
/// [error] is why the first of those did.
typedef AddonCheck = ({
  List<AddonId> updates,
  List<AddonId> notChecked,
  Object? error,
});

/// Asks GameBanana for every addon's page again. It never throws.
/// The pages of the ones that aren't installed are read too, since they say which mods in the library are copies.
Future<AddonCheck> checkAddons(ProviderContainer container) async {
  await container.read(addonPagesProvider.notifier).refresh(force: true);
  final installed = container.read(addonModsProvider).keys.toList();
  final pages = container.read(addonPagesProvider);
  // The newest No Outlines may be another file by now, so its card offers the addon again.
  final trouble = container.read(addonTroubleProvider.notifier);
  trouble.state = {
    for (final MapEntry(key: id, value: left) in trouble.state.entries)
      if (left is! AddonRefused ||
          !left.noOutlines ||
          pages.of(id).error != null)
        id: left,
  };
  final updates = <AddonId>[];
  for (final id in installed) {
    if (pages.of(id).error != null) continue;
    final update = container.listen(addonUpdateProvider(id), (_, _) {});
    // An update can hang on the folder's shape, which is read first.
    await container.read(addonFitsProvider(id).future);
    if (update.read() != null) updates.add(id);
    update.close();
  }
  final read = [
    ...AddonId.mods,
    if (await readReShadeKeepsUi(container)) AddonId.reShade,
  ];
  if (read.contains(AddonId.reShade) &&
      pages.of(AddonId.reShade).error == null &&
      container.read(reShadeHasUpdateProvider)) {
    updates.add(AddonId.reShade);
  }
  final errors = {for (final id in read) id: ?pages.of(id).error};
  return (
    updates: updates,
    notChecked: errors.keys.toList(),
    error: errors.values.firstOrNull,
  );
}
