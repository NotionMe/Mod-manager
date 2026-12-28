import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../models/addon.dart';
import '../../utils/addon_providers.dart';
import '../../utils/state_providers.dart';
import 'addon_folder.dart';
import 'addon_versions.dart';
import 'd3dx_user_ini.dart';

/// The settings of an installed addon as the game will find them.
///
/// [fits] is false for a version whose settings Zenith can't change.
/// [removesCensoring] is RabbitFX's own setting, which the game keeps.
typedef AddonSettingsNow = ({
  bool fits,
  AddonSettings settings,
  bool removesCensoring,
});

/// What is on disk for the settings of an addon, null when it isn't in the library.
/// It isn't what Zenith recorded: the player can change it in game, and the files by hand.
///
/// Read again after every scan, which the window getting focus starts too, and when the game starts or closes.
/// Fails with a [FileSystemException] when a file can't be read.
final addonSettingsProvider = FutureProvider.autoDispose
    .family<AddonSettingsNow?, AddonId>((ref, id) async {
      ref.watch(libraryScansProvider);
      ref.watch(gameWatchProvider);
      final zzmiPath = ref.watch(zzmiPathProvider);
      final modId = ref.watch(
        addonModsProvider.select((addons) => addons[id]?.id),
      );
      final service = ref.watch(modManagerServiceProvider.future);
      final fits = ref.watch(addonFitsProvider(id).future);
      final library = (await service).modsPath;
      if (modId == null || library == null) return null;

      final folder = Directory(p.join(library, modId));
      final censor = id == AddonId.rabbitFx
          ? await censorValue(folder, d3dxUserIni(zzmiPath))
          : null;
      return (
        fits: await fits,
        settings: await settingsInFolder(id, folder),
        removesCensoring: (num.tryParse(censor ?? '') ?? 0) != 0,
      );
    });
