/// The addons that are in the library as ordinary mods, and a second RabbitFX beside the addon.
library;

import 'dart:io';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../models/addon.dart';
import '../../models/character_info.dart';
import '../../models/gamebanana/gb_file.dart';
import '../../models/gamebanana/gb_mod.dart';
import '../../utils/addon_providers.dart';
import '../../utils/mod_sorting.dart';
import '../../utils/read_listened.dart';
import '../../utils/serial_queue.dart';
import '../../utils/state_providers.dart';
import '../gamebanana/file_selection.dart' show fileWithId;
import '../ini_parser_service.dart';
import '../log/logger.dart';
import '../patch_detection.dart' show isGameAsset;
import '../shader_fixes/zzmi_layout.dart' show isSkippedByZzmi;
import 'addon_catalog.dart';
import 'addon_folder.dart' show matchesAddonShape;
import 'ini_lines.dart';

final Logger _log = Logger('addons');

/// An addon that is in the library as an ordinary mod, for `moveCopy` to make the addon.
/// [noOutlines] is a separate No Outlines mod, which goes into Censor Remover with it.
typedef AddonCopy = ({AddonId id, ModInfo mod, ModInfo? noOutlines});

/// The copy to move of each addon that isn't installed: the one that is on, else the newest.
///
/// Follows the library and the addons' pages, and never asks for a page itself.
/// Until a page is there, a mod whose record has only the id of its file or the MD5 of its archive isn't recognised by it.
/// Without `addons.json` nothing is a copy, since nobody knows then what is an addon already.
final addonCopiesProvider = FutureProvider<Map<AddonId, AddonCopy>>((
  ref,
) async {
  final (:copies, :noOutlines) = await ref.watch(_allCopiesProvider.future);
  return {
    for (final MapEntry(key: id, value: mods) in copies.entries)
      id: (
        id: id,
        mod: _toMove(mods)!,
        noOutlines: id == AddonId.censorRemover ? _toMove(noOutlines) : null,
      ),
  };
});

/// The copies that the banner on the Addons page offers to move, in the page's order.
/// None after [hideAddonBanner], until the library has a copy that wasn't there then.
final addonBannerProvider = Provider<List<AddonCopy>>((ref) {
  final hidden = knownAddons(ref.watch(addonsProvider)).bannerHiddenFor;
  final uids = _uidsOf(ref.watch(_allCopiesProvider).value);
  final copies = ref.watch(addonCopiesProvider).value ?? const {};
  if (hidden.containsAll(uids)) return const [];
  return [for (final id in AddonId.values) ?copies[id]];
});

/// Hides the banner for the copies that are in the library now, as its Not now does.
/// False when that can't be saved.
Future<bool> hideAddonBanner(ProviderContainer container) async {
  final all = await readListened(container, _allCopiesProvider.future);
  return container
      .read(addonsProvider.notifier)
      .change((was) => was.copyWith(bannerHiddenFor: _uidsOf(all)));
}

/// Every copy of each addon that isn't installed, and every separate No Outlines mod.
typedef _AllCopies = ({
  Map<AddonId, List<ModInfo>> copies,
  List<ModInfo> noOutlines,
});

final _allCopiesProvider = FutureProvider<_AllCopies>((ref) async {
  if (!ref.watch(addonsProvider).hasValue) {
    return (
      copies: const <AddonId, List<ModInfo>>{},
      noOutlines: const <ModInfo>[],
    );
  }
  final installed = ref.watch(addonModsProvider);
  final mods = ref.watch(ordinaryModsProvider);
  final pages = ref.watch(addonPagesProvider);

  final missing = [
    for (final spec in addonCatalog.values)
      if (!installed.containsKey(spec.id)) spec,
  ];
  bool? recorded(AddonSpec spec, ModInfo mod) => _isFileOf(
    mod,
    spec.modId,
    pages.of(spec.id).page,
    ({required name, required description}) =>
        isAddonFile(spec.id, name: name, description: description),
  );
  // Many mods have shader fixes, so without a page Censor Remover's shape says nothing.
  bool folderTells(AddonSpec spec, ModInfo mod) =>
      recorded(spec, mod) == null &&
      (spec.namespace != null || mod.origin?.base?.modId == spec.modId);
  final byFolder = await _byTheirFolders(ref, [
    for (final mod in mods)
      if (missing.any((spec) => folderTells(spec, mod))) mod,
  ]);
  final copies = {
    for (final spec in missing)
      spec.id: [
        for (final mod in mods)
          if (recorded(spec, mod) ??
              folderTells(spec, mod) &&
                  (byFolder[mod.id]?.contains(spec.id) ?? false))
            mod,
      ],
  }..removeWhere((_, found) => found.isEmpty);
  final censorRemover = addonCatalog[AddonId.censorRemover]!;
  return (
    copies: copies,
    noOutlines: [
      for (final mod in mods)
        if (_isFileOf(
              mod,
              censorRemover.modId,
              pages.of(censorRemover.id).page,
              isNoOutlinesFile,
            ) ??
            false)
          mod,
    ],
  );
});

ModInfo? _toMove(List<ModInfo> copies) {
  final newestFirst = sortedByInstallDate(copies);
  return newestFirst.where((mod) => mod.isActive).firstOrNull ??
      newestFirst.firstOrNull;
}

Set<String> _uidsOf(_AllCopies? all) => {
  for (final mods in all?.copies.values ?? const <List<ModInfo>>[])
    for (final mod in mods) ?mod.uid,
};

/// Whether [mod] was installed from a file of the page [modId] that [fits], as far as its record tells.
///
/// The page's file with the MD5 of the mod's archive decides it when the record has no confirmed file.
/// Null when the record doesn't tell. While [page] isn't there, a confirmed file that is only recorded by its id is taken for another one.
bool? _isFileOf(
  ModInfo mod,
  int modId,
  GbMod? page,
  bool Function({required String? name, required String? description}) fits,
) {
  final base = mod.origin?.base;
  if (base == null) return null;
  if (base.modId != null && base.modId != modId) return false;
  bool fitsAs(GbFile file) =>
      fits(name: file.file, description: file.description);

  final fileId = base.fileId;
  if (fileId != null &&
      base.modIdConfidence.isConfirmed &&
      base.versionConfidence.isConfirmed) {
    if (fits(name: base.fileName, description: base.versionLabel)) return true;
    if (base.fileName != null && base.versionLabel != null) return false;
    if (page == null) return false;
    if (fileWithId(page.allFiles, fileId) case final file?) return fitsAs(file);
  }
  final md5 = base.archiveMd5?.toLowerCase();
  if (md5 == null) return null;
  for (final file in page?.allFiles ?? const <GbFile>[]) {
    if (file.md5Checksum?.toLowerCase() == md5) return fitsAs(file);
  }
  return null;
}

/// The addons that the folder of each of [mods] is itself, by the mod's id.
/// A folder isn't read again until its files change.
Future<Map<String, Set<AddonId>>> _byTheirFolders(
  Ref ref,
  List<ModInfo> mods,
) async {
  if (mods.isEmpty) return const {};
  final search = ref.watch(_searchProvider);
  final find = ref.watch(addonFinderProvider);
  final service = await ref.watch(modManagerServiceProvider.future);

  return search.queue.run(() async {
    final library = service.modsPath;
    // A later search waits behind this one, and answers with what is there now.
    if (!ref.mounted || library == null) return const {};

    final folders = {for (final mod in mods) p.join(library, mod.id): mod};
    search.known.removeWhere(
      (folder, known) =>
          folders[folder] == null ||
          _contentsOf(folders[folder]!) != known.contents,
    );
    final looks = await search.look(find, [
      for (final folder in folders.keys)
        if (!search.known.containsKey(folder)) folder,
    ]);
    for (final MapEntry(key: folder, value: look) in looks.entries) {
      if (look.error != null) continue;
      search.known[folder] = (
        contents: _contentsOf(folders[folder]!),
        alone: look.alone,
      );
    }
    return {
      for (final MapEntry(key: folder, value: mod) in folders.entries)
        mod.id: search.known[folder]?.alone ?? looks[folder]!.alone,
    };
  });
}

/// A RabbitFX that the game loads besides the addon.
/// [folder] is the mod's folder in the library, or the one that was put in ZZMI's `Mods` by hand. Then [modId] is null.
typedef OtherRabbitFx = ({String name, String folder, String? modId});

/// Every other RabbitFX there is while the addon is on, and none while it is off.
///
/// Looked for again when what is on changes, when a mod's files do, and after a scan of the library.
/// The last one runs when the window gets focus back, so what was changed by hand meanwhile shows.
/// A mod without one isn't read again until its files change.
final otherRabbitFxProvider = FutureProvider<List<OtherRabbitFx>>((ref) async {
  final addon = ref.watch(
    addonModsProvider.select((addons) {
      final mod = addons[AddonId.rabbitFx];
      return mod != null && mod.isActive ? mod.id : null;
    }),
  );
  if (addon == null) return const [];
  ref.watch(libraryScansProvider);
  ref.watch(
    modsProvider.select(
      (mods) => Object.hashAll([
        for (final mod in mods)
          if (mod.isActive) _contentsOf(mod),
      ]),
    ),
  );
  final on = [
    for (final mod in ref.read(modsProvider))
      if (mod.isActive && mod.id != addon && !isSkippedByZzmi(mod.id)) mod,
  ];
  final search = ref.watch(_searchProvider);
  final find = ref.watch(addonFinderProvider);
  final service = await ref.watch(modManagerServiceProvider.future);

  return search.queue.run(() async {
    final library = service.modsPath;
    // A later search waits behind this one, and answers with what is on now.
    if (!ref.mounted || library == null) return const [];

    final mods = {for (final mod in on) p.join(library, mod.id): mod};
    search.without.removeWhere(
      (folder, contents) =>
          mods[folder] == null || _contentsOf(mods[folder]!) != contents,
    );
    final folders = [
      for (final folder in mods.keys)
        if (!search.without.containsKey(folder)) folder,
      ...await _foldersByHand(service.foldersPutByHand),
    ];
    final looks = await search.look(find, folders);

    final found = <OtherRabbitFx>[];
    for (final folder in folders) {
      final mod = mods[folder];
      final look = looks[folder]!;
      if (look.found.contains(AddonId.rabbitFx)) {
        found.add((
          name: mod?.name ?? p.basename(folder),
          folder: folder,
          modId: mod?.id,
        ));
      } else if (look.error == null && mod != null) {
        search.without[folder] = _contentsOf(mod);
      }
    }
    return found;
  });
});

/// What a search found in one folder.
///
/// [found] is every addon in it, and [alone] each that the folder is itself, not another mod that has it inside.
/// [error] is why the folder, or a file in it, can't be read.
typedef AddonLook = ({Set<AddonId> found, Set<AddonId> alone, String? error});

/// Looks in each of the folders it is given, and answers in their order.
typedef AddonFinder = Future<List<AddonLook>> Function(List<String> folders);

/// [lookForAddons], which a test can put another in place of.
final addonFinderProvider = Provider<AddonFinder>((ref) => lookForAddons);

/// Looks in each of [folders] for the namespaces of the addons, in every `.ini` that ZZMI loads, and for the shape of Censor Remover.
/// Runs off the UI thread, one folder at a time, so a slow drive isn't kept busy.
Future<List<AddonLook>> lookForAddons(List<String> folders) => Isolate.run(
  () async => [for (final folder in folders) await _lookForAddons(folder)],
);

final _byNamespace = {
  for (final spec in addonCatalog.values)
    if (spec.namespace case final namespace?) namespace.toLowerCase(): spec.id,
};

Future<AddonLook> _lookForAddons(String folder) async {
  // The folder that holds each addon.
  final homes = <AddonId, String>{};
  final alone = <AddonId>{};
  String? error;
  try {
    if (await matchesAddonShape(AddonId.censorRemover, Directory(folder))) {
      alone.add(AddonId.censorRemover);
    }
    final inis = await IniParserService.listLoadedIniFiles(folder);
    for (final ini in inis) {
      try {
        final namespace = (await iniNamespace(File(ini)))?.toLowerCase();
        if (_byNamespace[namespace] case final id?) {
          homes.putIfAbsent(id, () => p.dirname(ini));
        }
      } on FileSystemException catch (e) {
        error ??= '$e';
      }
    }
    // Two addons in one folder make it neither of them, since an update of one would delete the other.
    if (homes.entries.singleOrNull
        case MapEntry(key: final id, value: final home)
        // Another mod has its own `.ini` beside the addon's folder, or its own models and textures.
        when inis.every((other) => p.isWithin(home, other)) &&
            // Universal Hide UI is one loose file, so any other `.ini` is another mod's.
            (id != AddonId.universalHideUi || inis.length == 1) &&
            !await _hasGameAssets(folder)) {
      alone.add(id);
    }
  } on FileSystemException catch (e) {
    error ??= '$e';
  }
  return (found: {...homes.keys, ...alone}, alone: alone, error: error);
}

Future<bool> _hasGameAssets(String folder) => Directory(folder)
    .list(recursive: true)
    .any((entity) => entity is File && isGameAsset(entity.path.toLowerCase()));

/// One search runs at a time, so a mod that is switched during a long one doesn't start a second beside it.
final _searchProvider = Provider<_Search>((ref) => _Search());

class _Search {
  final queue = SerialQueue();

  /// The folders of mods that are on and have no RabbitFX, each with its [_contentsOf] at the time.
  final without = <String, int>{};

  /// The folders whose record doesn't say what they are, and the addons that each is itself.
  /// Each has its [_contentsOf] at the time.
  final known = <String, ({int contents, Set<AddonId> alone})>{};

  /// The folders already logged as unreadable.
  final _logged = <String>{};

  /// What [find] sees in each of [folders]. One that can't be read is logged once.
  Future<Map<String, AddonLook>> look(
    AddonFinder find,
    List<String> folders,
  ) async {
    if (folders.isEmpty) return const {};
    final looks = Map.fromIterables(folders, await find(folders));
    for (final MapEntry(key: folder, value: look) in looks.entries) {
      if (look.error == null || !_logged.add(folder)) continue;
      _log.warning(
        'folder not searched for an addon',
        error: look.error,
        fields: {'folder': folder},
      );
    }
    return looks;
  }
}

/// Changes when the files of [mod] may have: with its downloads, and with the keys of its `.ini` files.
int _contentsOf(ModInfo mod) =>
    Object.hash(mod.id, mod.origin, Object.hashAll(mod.keybinds ?? const []));

/// The folders put in ZZMI's `Mods` by hand that the game loads. None when `Mods` can't be read, which [list] logs.
Future<List<String>> _foldersByHand(
  Future<List<String>> Function() list,
) async {
  try {
    return [
      for (final folder in await list())
        if (!isSkippedByZzmi(p.basename(folder))) folder,
    ];
  } on FileSystemException {
    return const [];
  }
}
