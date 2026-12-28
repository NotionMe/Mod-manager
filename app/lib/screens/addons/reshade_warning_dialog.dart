import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../components/character_tile.dart';
import '../components/zenith_dialog.dart';
import 'addon_clash_dialog.dart' show addonGround;

/// Warns about the build of ReShade that keeps filters off the UI, over its settings window.
/// True on Use it anyway, false on Cancel and Escape.
Future<bool> askReShadeAddonBuild(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => const ReShadeWarningDialog(),
    ) ??
    false;

/// The question of [askReShadeAddonBuild].
class ReShadeWarningDialog extends StatelessWidget {
  const ReShadeWarningDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    return IgnoreHeldSpace(
      child: ZenithDialog.compact(
        alert: true,
        width: 480,
        leading: GroundTile(
          ground: addonGround(palette, AddonId.reShade),
          width: 56,
          height: 40,
          radius: 8,
          bordered: true,
        ),
        title: loc.t('addons.reshade_warning.title'),
        body: Text(
          loc.t('addons.reshade_warning.body'),
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: palette.textProse, height: 1.6),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(loc.t('addons.reshade_warning.use')),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(loc.t('addons.reshade_warning.cancel')),
          ),
        ],
      ),
    );
  }
}
