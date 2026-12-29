import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../services/addons/addon_settings.dart';
import '../components/zenith_controls.dart';
import '../components/zenith_switch.dart';
import 'addon_job_press.dart';
import 'addon_setting_parts.dart';

/// HideUID's settings, in its settings window. In a version that Zenith can't set up, every switch is off.
class HideUidSettings extends StatelessWidget {
  const HideUidSettings({super.key, required this.now, required this.canSet});

  /// What is on disk, null when it can't be read.
  final AddonSettingsNow? now;

  /// Whether the controls can be used.
  final bool canSet;

  static const _parts = [
    (HideUidPart.corner, 'addons.set.hide_corner'),
    (HideUidPart.profile, 'addons.set.hide_profile'),
    (HideUidPart.photo, 'addons.set.hide_photo'),
    (HideUidPart.photoName, 'addons.set.hide_photo_name'),
    (HideUidPart.interKnot, 'addons.set.hide_inter_knot'),
    (HideUidPart.network, 'addons.set.hide_network'),
  ];

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final name = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: ZenithPalette.of(context).text);
    final hides = switch (now) {
      (fits: true, :final settings, removesCensoring: _) => settings.hides,
      _ => const <HideUidPart>{},
    };
    final press = AddonJobPress.of(context);
    ValueChanged<bool>? set(HideUidPart part) => canSet
        ? (on) => unawaited(
            press.setConfig(
              AddonId.hideUid,
              (now) => now.copyWith(
                hides: on ? {...now.hides, part} : now.hides.difference({part}),
              ),
            ),
          )
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: addonSettingGap,
      children: [
        SettingCard(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 4,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Semantics(
                  header: true,
                  child: CapsLabel(loc.t('addons.set.hide')),
                ),
              ),
              for (final (part, label) in _parts)
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 30),
                  child: Row(
                    spacing: 16,
                    children: [
                      Expanded(child: Text(loc.t(label), style: name)),
                      ZenithSwitch(
                        value: hides.contains(part),
                        semanticLabel: loc.t(label),
                        onChanged: set(part),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        SwitchSetting(
          label: loc.t('addons.set.hide_after_f6'),
          value: hides.contains(HideUidPart.afterF6),
          onChanged: set(HideUidPart.afterF6),
          lines: [
            SettingAbout([
              TextSpan(text: loc.t('addons.set.hide_after_f6_about')),
            ]),
          ],
        ),
      ],
    );
  }
}
