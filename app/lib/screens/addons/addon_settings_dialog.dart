import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../services/addons/addon_catalog.dart';
import '../../services/addons/addon_settings.dart';
import '../../utils/addon_providers.dart';
import '../../utils/notification_actions.dart';
import '../../utils/read_listened.dart';
import '../components/character_tile.dart';
import '../components/zenith_dialog.dart';
import 'addon_clash_dialog.dart' show addonGround;
import 'addon_line.dart';
import 'addon_setting_parts.dart';
import 'agent_viewer_settings.dart';
import 'censor_remover_settings.dart';
import 'hide_uid_settings.dart';
import 'rabbit_fx_settings.dart';

/// Opens the settings window of the addon [id], with what is on disk now. Does nothing while one is open.
///
/// [urlOpener] opens Report on GitHub's link. Injected only by tests.
Future<void> showAddonSettings(
  BuildContext context,
  AddonId id, {
  NotificationUrlOpener? urlOpener,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final open = container.read(addonSettingsOpenProvider.notifier);
  if (open.state != null) return;
  open.state = id;
  // Read first and kept, so no switch is seen moving to where it belongs.
  final settings = container.listen(addonSettingsProvider(id), (_, _) {});
  try {
    try {
      await readListened(container, addonSettingsProvider(id).future);
    } catch (_) {
      // The window says it.
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => AddonSettingsDialog(id: id, urlOpener: urlOpener),
    );
  } finally {
    settings.close();
    open.state = null;
    container.read(noOutlinesTroubleProvider.notifier).state = null;
  }
}

/// The settings of one addon, each saved as soon as it is changed.
///
/// A switch shows what is on disk ([addonSettingsProvider]), so it moves only once the change is there.
/// Closing the window stops nothing, since the jobs run on the app's container.
class AddonSettingsDialog extends ConsumerWidget {
  const AddonSettingsDialog({super.key, required this.id, this.urlOpener});

  final AddonId id;
  final NotificationUrlOpener? urlOpener;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final title = addonTitle(id);
    final name = {'name': title.name};
    final read = ref.watch(addonSettingsProvider(id));
    final now = read.value;
    final work = ref.watch(addonWorkProvider.select((work) => work[id]?.kind));
    final canSet = now != null && now.fits && (work == null || work.isSetting);

    return ZenithDialog.sectioned(
      width: 540,
      coverHeader: true,
      closeAlignsStart: false,
      headerPadding: const EdgeInsets.fromLTRB(24, 20, 24, 14),
      leading: GroundTile(
        ground: addonGround(palette, id),
        width: 56,
        height: 40,
        radius: 8,
        bordered: true,
      ),
      title: loc.t('addons.settings_label', params: name),
      subtitle: loc.t('addons.by', params: {'author': title.author}),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: addonSettingGap,
        children: [
          if (read.hasError)
            AddonLine(AddonLineTone.red, loc.t('addons.why.file'))
          else if (now != null && !now.fits)
            AddonLine(
              AddonLineTone.amber,
              loc.t('addons.set.too_old', params: name),
            ),
          ...switch (id) {
            AddonId.rabbitFx => [RabbitFxSettings(now: now, canSet: canSet)],
            AddonId.censorRemover => [
              CensorRemoverSettings(
                now: now,
                canSet: canSet,
                urlOpener: urlOpener,
              ),
            ],
            AddonId.hideUid => [HideUidSettings(now: now, canSet: canSet)],
            AddonId.agentViewer => [
              AgentViewerSettings(now: now, canSet: canSet),
            ],
            AddonId.universalHideUi => const <Widget>[],
            AddonId.reShade => notAMod(id),
          },
        ],
      ),
      footerStart: canSet
          // Leaves the button its place beside the text.
          ? ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Text(
                loc.t(
                  id == AddonId.censorRemover
                      ? 'addons.set.censor_remover_applies'
                      : 'addons.set.applies',
                ),
                style: text.bodySmall?.copyWith(color: palette.text3),
              ),
            )
          : null,
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(loc.t('addons.set.done')),
        ),
      ],
    );
  }
}
