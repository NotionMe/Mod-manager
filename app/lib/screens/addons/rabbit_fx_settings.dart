import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../services/addons/addon_jobs.dart';
import '../../services/addons/addon_settings.dart';
import '../../utils/game_watch.dart' show GameState;
import '../../utils/state_providers.dart';
import '../shell/keycap.dart' show keycapSentence;
import 'addon_job_press.dart';
import 'addon_setting_parts.dart';

/// RabbitFX's settings, in its settings window.
class RabbitFxSettings extends ConsumerWidget {
  const RabbitFxSettings({super.key, required this.now, required this.canSet});

  /// What is on disk, null when it can't be read.
  final AddonSettingsNow? now;

  /// Whether the controls can be used.
  final bool canSet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final small = Theme.of(context).textTheme.bodySmall;
    final running = ref.watch(gameWatchProvider) == GameState.running;
    final cached = now?.settings.shaderCache ?? false;
    final press = AddonJobPress.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: addonSettingGap,
      children: [
        SwitchSetting(
          label: loc.t('addons.set.shader_cache'),
          value: cached,
          onChanged: canSet
              ? (on) => unawaited(press.setRabbitFx(setShaderCache, on: on))
              : null,
          lines: [
            SettingAbout([
              TextSpan(text: loc.t('addons.set.shader_cache_about')),
            ]),
            if (canSet)
              SettingAbout([
                TextSpan(text: loc.t('addons.set.shader_cache_by_zenith')),
              ], strong: true),
          ],
        ),
        if (canSet && !cached)
          Text(
            loc.t('addons.set.shader_cache_off'),
            style: small?.copyWith(color: palette.attentionTile.foreground),
          ),
        SwitchSetting(
          label: loc.t('addons.set.remove_censoring'),
          value: now?.removesCensoring ?? false,
          onChanged: canSet && !running
              ? (on) => unawaited(press.setRabbitFx(setRemoveCensoring, on: on))
              : null,
          lines: [
            SettingAbout([
              TextSpan(text: loc.t('addons.set.remove_censoring_about')),
              if (canSet && !running) ...[
                const TextSpan(text: ' '),
                ...keycapSentence(
                  context,
                  loc.t('addons.set.remove_censoring_key'),
                  removeCensoringKey,
                ),
              ],
            ]),
            if (canSet && running)
              SettingAbout(
                keycapSentence(
                  context,
                  loc.t('addons.set.game_running'),
                  removeCensoringKey,
                ),
                strong: true,
              ),
          ],
        ),
      ],
    );
  }
}
