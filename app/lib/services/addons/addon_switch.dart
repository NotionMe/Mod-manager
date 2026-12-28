import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../models/addon.dart';
import '../../models/character_info.dart';
import '../../utils/addon_providers.dart';
import '../../utils/serial_queue.dart';
import '../../utils/state_providers.dart';
import '../api_service.dart';
import '../log/logger.dart';
import '../platform_service.dart' show NetworkLinkRefused;
import '../shader_fixes/shader_fixes_service.dart';
import 'addon_catalog.dart';
import 'addon_outcome.dart';

final Logger _log = Logger('addons');

/// Every switch of an addon runs through this one queue, and reads [addonClash] inside it.
/// Two at the same time could otherwise both find the other one off, and leave both on.
final addonSwitchQueue = Provider<SerialQueue>((ref) => SerialQueue());

/// The mods that have to go off before the addon [turningOn] goes on: the other addon when it is on.
/// One that is being written counts as on when it will be on again afterwards.
List<ModInfo> addonClash(ProviderContainer container, AddonId turningOn) {
  final other = container.read(
    addonModsProvider,
  )[addonCatalog[turningOn]!.clashesWith];
  return [if (other != null && onAfterWrite(container, other)) other];
}

/// Turns the addon [id] on after its install, unless the other one is on. Then nothing changes.
///
/// One that can't be turned on stays off. A refusal over its shader files gets its own card, as after an update.
Future<AddonTurnedOn> turnOnInstalled(
  ProviderContainer container,
  AddonId id,
) => container.read(addonSwitchQueue).run(() async {
  final mod = container.read(addonModsProvider)[id];
  if (mod == null) {
    _log.warning('addon left off, not in the library', fields: {'mod': id.key});
    return const AddonNotTurnedOn(AddonNotOnReason.other);
  }
  if (mod.isActive) return const AddonIsOn();
  if (addonClash(container, id).isNotEmpty) {
    return AddonOffBecauseOf(addonCatalog[id]!.clashesWith);
  }
  try {
    if (!await ApiService.enableMod(mod.id)) {
      final reason = await _folderInTheWay(mod.id)
          ? AddonNotOnReason.folderInTheWay
          : AddonNotOnReason.other;
      _log.warning(
        'addon left off',
        fields: {'mod': mod.id, 'reason': reason.name},
      );
      return AddonNotTurnedOn(reason);
    }
  } catch (e) {
    _log.warning('addon left off', error: e, fields: {'mod': mod.id});
    if (e is ShaderPlacementRefused) ShaderFixesService.reportUnattended(e);
    return AddonNotTurnedOn(switch (e) {
      ShaderPlacementRefused() => AddonNotOnReason.shaderFiles,
      NetworkLinkRefused() => AddonNotOnReason.networkFolder,
      _ => AddonNotOnReason.other,
    });
  }
  container.read(libraryProvider.notifier).put([
    for (final other in container.read(modsProvider))
      other.id == mod.id ? other.copyWith(isActive: true) : other,
  ]);
  return const AddonIsOn();
});

/// Whether a real folder, not a link, has the place of [mod]'s link in ZZMI's `Mods`.
Future<bool> _folderInTheWay(String mod) async {
  final links = (await ApiService.getConfig())['save_mods_path'] ?? '';
  return await FileSystemEntity.type(p.join(links, mod), followLinks: false) ==
      FileSystemEntityType.directory;
}
