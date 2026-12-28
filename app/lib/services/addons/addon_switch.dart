import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../models/addon.dart';
import '../../models/character_info.dart';
import '../../utils/addon_providers.dart';
import '../../utils/read_listened.dart';
import '../../utils/serial_queue.dart';
import '../../utils/state_providers.dart';
import '../api_service.dart';
import '../log/logger.dart';
import '../platform_service.dart' show NetworkLinkRefused;
import '../shader_fixes/shader_fixes_service.dart';
import 'addon_catalog.dart';
import 'addon_copies.dart';
import 'addon_outcome.dart';

final Logger _log = Logger('addons');

/// Every switch of an addon runs through this one queue, and reads [addonClash] inside it.
/// Two at the same time could otherwise both find the other one off, and leave both on.
final addonSwitchQueue = Provider<SerialQueue>((ref) => SerialQueue());

/// The mods that have to go off before the addon [turningOn] goes on: the one it clashes with, when that is on.
/// A copy of it that is still an ordinary mod counts too.
/// One that is being written counts as on when it will be on again afterwards.
Future<List<ModInfo>> addonClash(
  ProviderContainer container,
  AddonId turningOn,
) async {
  final id = addonCatalog[turningOn]!.clashesWith;
  if (id == null) return const [];
  // The copies first: one that is moved meanwhile is an addon by the time those are read.
  final copies = await readListened(container, addonCopiesProvider.future);
  final other = container.read(addonModsProvider)[id] ?? copies[id]?.mod;
  return [if (other != null && onAfterWrite(container, other)) other];
}

/// Turns Censor Remover off when the addon [moved] and the one it clashes with are both on.
/// RabbitFX stays on since other mods need it, whichever of the two was moved.
Future<void> keepRabbitFxOn(ProviderContainer container, AddonId moved) =>
    container.read(addonSwitchQueue).run(() async {
      final mod = container.read(addonModsProvider)[moved];
      if (mod == null || !onAfterWrite(container, mod)) return;
      final others = await addonClash(container, moved);
      if (others.isEmpty) return;
      final off = {
        for (final censorRemover
            in moved == AddonId.censorRemover ? [mod] : others)
          censorRemover.id,
      };
      if (!await ApiService.switchOffMods(
        off,
        whileWritten: (mod) => turnOffDuringWrite(container, mod),
      )) {
        _log.warning(
          'RabbitFX and Censor Remover both left on',
          fields: {'mods': off},
        );
        return;
      }
      container
          .read(libraryProvider.notifier)
          .put(withModsSwitched(container.read(modsProvider), off: off));
    });

/// Turns the addon [id] on after its install, unless the one it clashes with is on. Then nothing changes.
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
  if ((await addonClash(container, id)).isNotEmpty) {
    return AddonOffBecauseOf(addonCatalog[id]!.clashesWith!);
  }
  try {
    if (!await ApiService.enableMod(mod.id)) {
      final reason = await folderInTheWay(mod.id) != null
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
  container
      .read(libraryProvider.notifier)
      .put(withModsSwitched(container.read(modsProvider), on: {mod.id}));
  return const AddonIsOn();
});

/// The real folder, not a link, that has the place of [mod]'s link in ZZMI's `Mods`, or null when none has.
Future<String?> folderInTheWay(String mod) async {
  final links = (await ApiService.getConfig())['save_mods_path'] ?? '';
  final path = p.join(links, mod);
  return await FileSystemEntity.type(path, followLinks: false) ==
          FileSystemEntityType.directory
      ? path
      : null;
}
