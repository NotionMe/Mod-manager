import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/palette.dart';
import '../../../l10n/app_localizations.dart';
import '../../../models/addon.dart';
import '../../../services/addons/addon_catalog.dart';
import '../../../services/addons/addon_presence.dart';
import '../../../services/installed_mods_index.dart';
import '../../../utils/addon_providers.dart';

/// What the user has of a mod in Browse.
///
/// [addon] is the addon that the page is of, null for any other mod.
/// With [inAddons] it is installed there, and [addonUpdate] is whether it has an update.
/// [folders] are its mods in the library.
typedef MarketplaceOwned = ({
  AddonId? addon,
  bool inAddons,
  bool addonUpdate,
  List<String> folders,
});

/// What the user has of mod [modId], with [library] the index of the mods that came from GameBanana.
///
/// For an addon's page only the addon counts, not a demo or a fixer from the same page.
MarketplaceOwned watchMarketplaceOwned(
  WidgetRef ref,
  InstalledModsIndex library,
  int modId,
) => watchOwnedAs(ref, modId, library.installsOfMod(modId));

/// [watchMarketplaceOwned] with the page's mods in the library, [installedAs], in hand.
MarketplaceOwned watchOwnedAs(
  WidgetRef ref,
  int modId,
  List<String> installedAs,
) {
  final addon = addonOfPage(modId);
  if (addon == null) {
    return (
      addon: null,
      inAddons: false,
      addonUpdate: false,
      folders: installedAs,
    );
  }
  final state = ref.watch(addonStateProvider(addon));
  return (
    addon: addon,
    inAddons: state.presence == AddonPresence.installed,
    addonUpdate: state.hasUpdate,
    folders: [?state.ordinaryMod],
  );
}

extension MarketplaceOwnedAny on MarketplaceOwned {
  /// Whether Browse calls the mod installed.
  bool get any => inAddons || folders.isNotEmpty;
}

/// The box on an addon's page that leads to the Addons page, where Install is for any other mod.
class GbAddonBox extends ConsumerWidget {
  const GbAddonBox({super.key, required this.id});

  final AddonId id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final state = ref.watch(addonStateProvider(id));
    final missing = switch (state.presence) {
      AddonPresence.unknown || AddonPresence.notInstalled => true,
      AddonPresence.ordinaryMod || AddonPresence.installed => false,
    };
    final body = loc.t(switch (state.presence) {
      AddonPresence.unknown || AddonPresence.notInstalled => switch (id) {
        AddonId.rabbitFx => 'marketplace.addon.install_rabbitfx',
        AddonId.censorRemover => 'marketplace.addon.install_censor_remover',
        AddonId.hideUid => 'marketplace.addon.install_hideuid',
        AddonId.agentViewer => 'marketplace.addon.install_agent_viewer',
        AddonId.universalHideUi =>
          'marketplace.addon.install_universal_hide_ui',
        AddonId.reShade => notAMod(id),
      },
      AddonPresence.ordinaryMod => 'marketplace.addon.ordinary_mod',
      AddonPresence.installed =>
        state.hasUpdate
            ? 'marketplace.addon.installed_update'
            : addonHasSettings(id)
            ? 'marketplace.addon.installed'
            : 'marketplace.addon.installed_no_settings',
    });
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Color.lerp(palette.field, palette.accent, .06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: Color.lerp(palette.outline, palette.accent, .4)!,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Row(
            spacing: 10,
            children: [
              Icon(Icons.extension_outlined, size: 16, color: palette.accent),
              Expanded(
                child: Text(
                  loc.t('marketplace.addon.title'),
                  style: text.bodyMedium?.copyWith(
                    color: palette.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          Text(
            body,
            style: text.bodyMedium?.copyWith(
              color: palette.textProse,
              height: 1.6,
            ),
          ),
          SizedBox(
            height: 44,
            child: FilledButton(
              style: ButtonStyle(
                textStyle: WidgetStatePropertyAll(text.titleSmall),
              ),
              onPressed: () => openAddon(
                ProviderScope.containerOf(context, listen: false),
                id,
              ),
              child: Text(loc.t('marketplace.addon.open')),
            ),
          ),
          if (missing)
            Text(
              loc.t('marketplace.addon.not_ordinary'),
              style: text.bodySmall?.copyWith(color: palette.text3),
            ),
        ],
      ),
    );
  }
}
