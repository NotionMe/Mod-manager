import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../services/addons/addon_catalog.dart';
import '../../services/addons/addon_copies.dart';
import '../../utils/addon_providers.dart';
import '../../utils/member_names.dart' show namesList;
import '../components/zenith_controls.dart';
import 'addon_job_press.dart';

/// Offers to move the addons that are in the library as ordinary mods, all of them with one press.
class AddonAdoptBanner extends ConsumerWidget {
  const AddonAdoptBanner({super.key, required this.copies});

  final List<AddonCopy> copies;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final tile = palette.badgeInfo;
    final several = copies.length > 1;
    final names = [for (final copy in copies) addonCatalog[copy.id]!.name];

    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: loc.t('addons.adopt.region'),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: palette.infoGround,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: tile.border ?? palette.outline),
        ),
        child: Row(
          spacing: 16,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: tile.background,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(
                Icons.extension_outlined,
                size: 16,
                color: tile.foreground,
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    loc.plural(
                      'addons.adopt.title',
                      copies.length,
                      params: {'count': '${copies.length}'},
                    ),
                    style: text.bodyMedium?.copyWith(
                      color: palette.text,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    [
                      several
                          ? loc.t(
                              'addons.adopt.several',
                              params: {'names': namesList(loc, names)},
                            )
                          : loc.t(
                              'addons.adopt.one',
                              params: {'name': names.single},
                            ),
                      if (_censorRemoverGoesOff(ref))
                        loc.t('addons.adopt.censor_remover_off')
                      else
                        loc.t(
                          several
                              ? 'addons.adopt.several_as_is'
                              : 'addons.adopt.one_as_is',
                        ),
                    ].join(' '),
                    style: text.bodySmall?.copyWith(color: palette.text2),
                  ),
                ],
              ),
            ),
            TextButton(
              style: smallButtonStyle(context),
              onPressed: AddonJobPress.of(context).hideBanner,
              child: Text(loc.t('addons.adopt.not_now')),
            ),
            FilledButton(
              style: smallButtonStyle(context),
              onPressed: () => AddonJobPress.of(context).move(copies),
              child: Text(
                loc.t(
                  several
                      ? 'addons.adopt.move_several'
                      : 'addons.adopt.move_one',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Whether RabbitFX and Censor Remover would both be on after the move, counting one that is installed already.
  bool _censorRemoverGoesOff(WidgetRef ref) {
    final installed = ref.watch(addonModsProvider);
    return const [AddonId.rabbitFx, AddonId.censorRemover].every((id) {
      final mod =
          installed[id] ??
          copies.where((copy) => copy.id == id).firstOrNull?.mod;
      return mod?.isActive ?? false;
    });
  }
}
