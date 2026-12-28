import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/addon.dart';
import '../../utils/addon_providers.dart';
import '../../utils/state_providers.dart';
import 'addon_catalog.dart';
import 'addon_copies.dart';
import 'addon_versions.dart';

/// Whether the user has an addon, as the places outside the Addons page say it.
enum AddonPresence {
  /// The library or the record of the addons isn't read, so nothing is claimed.
  unknown,
  notInstalled,

  /// It is in the library as an ordinary mod, which the Addons page offers to move.
  ordinaryMod,
  installed,
}

/// [hasUpdate] is whether the Addons page offers an update for it, only while it is installed.
/// [ordinaryMod] is the folder of the copy that the page offers to move, for [AddonPresence.ordinaryMod].
typedef AddonState = ({
  AddonPresence presence,
  bool hasUpdate,
  String? ordinaryMod,
});

final addonStateProvider = Provider.autoDispose.family<AddonState, AddonId>((
  ref,
  id,
) {
  AddonState state(
    AddonPresence presence, {
    bool hasUpdate = false,
    String? ordinaryMod,
  }) => (presence: presence, hasUpdate: hasUpdate, ordinaryMod: ordinaryMod);

  if (id == AddonId.reShade) {
    return switch (ref.watch(reShadeProvider).value) {
      null => state(AddonPresence.unknown),
      ReShadeState(installed: false) => state(AddonPresence.notInstalled),
      ReShadeState(:final fileMissing) => state(
        AddonPresence.installed,
        // With its file missing the page offers Repair instead.
        hasUpdate: !fileMissing && ref.watch(reShadeHasUpdateProvider),
      ),
    };
  }

  if (ref.watch(addonModsProvider.select((addons) => addons.containsKey(id)))) {
    return state(
      AddonPresence.installed,
      hasUpdate: ref.watch(addonUpdateProvider(id)) != null,
    );
  }
  final recordRead = ref.watch(addonsProvider.select((read) => read.hasValue));
  final copies = ref.watch(addonCopiesProvider).value;
  if (recordRead && copies != null) {
    final copy = copies[id]?.mod.id;
    return copy == null
        ? state(AddonPresence.notInstalled)
        : state(AddonPresence.ordinaryMod, ordinaryMod: copy);
  }
  // Until then a mod from its page may be the addon, and isn't called missing.
  final fromPage = ref
      .watch(installedModsIndexProvider)
      .value
      ?.installsOfMod(addonCatalog[id]!.modId)
      .firstOrNull;
  return fromPage == null
      ? state(AddonPresence.unknown)
      : state(AddonPresence.ordinaryMod, ordinaryMod: fromPage);
});
