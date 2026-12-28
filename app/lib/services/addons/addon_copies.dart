/// Finding a second RabbitFX. Two of them at once crash the game.
library;

import 'dart:io';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../models/addon.dart';
import '../../models/character_info.dart';
import '../../utils/addon_providers.dart';
import '../../utils/serial_queue.dart';
import '../../utils/state_providers.dart';
import '../ini_parser_service.dart';
import '../log/logger.dart';
import '../shader_fixes/zzmi_layout.dart' show isSkippedByZzmi;
import 'addon_catalog.dart';
import 'ini_lines.dart';

final Logger _log = Logger('addons');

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
  final find = ref.watch(rabbitFxFinderProvider);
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
    final looks = folders.isEmpty
        ? const <RabbitFxLook>[]
        : await find(folders);

    final found = <OtherRabbitFx>[];
    for (final (i, folder) in folders.indexed) {
      final mod = mods[folder];
      if (looks[i].found) {
        found.add((
          name: mod?.name ?? p.basename(folder),
          folder: folder,
          modId: mod?.id,
        ));
      } else if (looks[i].error case final error?) {
        if (search.logged.add(folder)) {
          _log.warning(
            'folder not searched for a second RabbitFX',
            error: error,
            fields: {'folder': folder},
          );
        }
      } else if (mod != null) {
        search.without[folder] = _contentsOf(mod);
      }
    }
    return found;
  });
});

/// What a search found in one folder. [error] is why the folder, or a file in it, can't be read.
typedef RabbitFxLook = ({bool found, String? error});

/// Looks in each of the folders it is given, and answers in their order.
typedef RabbitFxFinder = Future<List<RabbitFxLook>> Function(
  List<String> folders,
);

/// [lookForRabbitFx], which a test can put another in place of.
final rabbitFxFinderProvider = Provider<RabbitFxFinder>(
  (ref) => lookForRabbitFx,
);

/// Looks in each of [folders] for an `.ini` that ZZMI loads and that declares RabbitFX's namespace.
/// Runs off the UI thread, one folder at a time, so a slow drive isn't kept busy.
Future<List<RabbitFxLook>> lookForRabbitFx(List<String> folders) => Isolate.run(
  () async => [for (final folder in folders) await _look(folder)],
);

Future<RabbitFxLook> _look(String folder) async {
  final namespace = addonCatalog[AddonId.rabbitFx]!.namespace!.toLowerCase();
  String? error;
  try {
    for (final ini in await IniParserService.listLoadedIniFiles(folder)) {
      try {
        if ((await iniNamespace(File(ini)))?.toLowerCase() == namespace) {
          return (found: true, error: null);
        }
      } on FileSystemException catch (e) {
        error ??= '$e';
      }
    }
  } on FileSystemException catch (e) {
    error = '$e';
  }
  return (found: false, error: error);
}

/// One search runs at a time, so a mod that is switched during a long one doesn't start a second beside it.
final _searchProvider = Provider<_Search>((ref) => _Search());

class _Search {
  final queue = SerialQueue();

  /// The folders of mods that are on and have no RabbitFX, each with its [_contentsOf] at the time.
  final without = <String, int>{};

  /// The folders already logged as unreadable.
  final logged = <String>{};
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
