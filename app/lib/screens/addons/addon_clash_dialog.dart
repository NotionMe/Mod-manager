import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../services/addons/addon_catalog.dart';
import '../components/character_tile.dart';
import '../components/zenith_dialog.dart';

/// Asks whether [turningOn] may go on in place of the addon it can't run together with, which it must have. False on Keep and Escape.
Future<bool> askAddonClash(BuildContext context, AddonId turningOn) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => AddonClashDialog(turningOn: turningOn),
    ) ??
    false;

/// The ground behind an addon's picture. Its outlined letters have one colour for every addon.
ElementGround addonGround(ZenithPalette palette, AddonId id) {
  final ground = switch (id) {
    AddonId.rabbitFx => palette.rabbitFxGround,
    AddonId.censorRemover => palette.groundFor(ElementTone.ice),
    AddonId.hideUid => palette.groundFor(ElementTone.fire),
    AddonId.agentViewer => palette.groundFor(ElementTone.electric),
    AddonId.universalHideUi => palette.groundFor(ElementTone.physical),
    AddonId.reShade => palette.reShadeGround,
  };
  return ElementGround(
    ground.background,
    ground.dot,
    palette.rabbitFxGround.stroke,
  );
}

/// The question of [askAddonClash], the only one an addon ever asks.
class AddonClashDialog extends StatelessWidget {
  const AddonClashDialog({super.key, required this.turningOn});

  final AddonId turningOn;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final spec = addonCatalog[turningOn]!;
    final names = {
      'name': spec.name,
      'other': addonCatalog[spec.clashesWith!]!.name,
    };

    return IgnoreHeldSpace(
      child: ZenithDialog.compact(
        alert: true,
        width: 540,
        leading: GroundTile(
          ground: addonGround(palette, turningOn),
          width: 56,
          height: 40,
          radius: 8,
          bordered: true,
        ),
        title: loc.t('addons.clash.title', params: names),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(
              loc.t('addons.clash.body', params: names),
              style: text.bodyMedium?.copyWith(
                color: palette.textProse,
                height: 1.6,
              ),
            ),
            Text(
              loc.t(
                turningOn == AddonId.rabbitFx
                    ? 'addons.clash.note_rabbitfx_on'
                    : 'addons.clash.note_rabbitfx_off',
              ),
              style: text.bodySmall?.copyWith(color: palette.text3),
            ),
          ],
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(loc.t('addons.clash.keep', params: names)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(loc.t('addons.clash.switch', params: names)),
          ),
        ],
      ),
    );
  }
}
