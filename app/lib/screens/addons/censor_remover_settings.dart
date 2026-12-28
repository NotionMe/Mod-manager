import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../services/addons/addon_settings.dart';
import '../../utils/addon_providers.dart';
import '../../utils/notification_actions.dart';
import '../components/zenith_controls.dart';
import '../shell/keycap.dart' show keycapSentence;
import 'addon_job_press.dart';
import 'addon_line.dart';
import 'addon_setting_parts.dart';

/// Censor Remover's No outlines, in its settings window.
class CensorRemoverSettings extends ConsumerWidget {
  const CensorRemoverSettings({
    super.key,
    required this.now,
    required this.canSet,
    this.urlOpener,
  });

  /// What is on disk, null when it can't be read.
  final AddonSettingsNow? now;

  /// Whether the controls can be used.
  final bool canSet;

  /// Opens Report on GitHub's link. Injected only by tests.
  final NotificationUrlOpener? urlOpener;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final on = now?.settings.noOutlines ?? false;
    // Until the file is there, which is before the job ends.
    final downloading =
        !on &&
        ref.watch(
          addonWorkProvider.select(
            (work) =>
                work[AddonId.censorRemover]?.kind == AddonWorkKind.turningOn,
          ),
        );
    final trouble = on || downloading
        ? null
        : ref.watch(noOutlinesTroubleProvider);
    final press = AddonJobPress.of(context, urlOpener: urlOpener);
    void set(bool on) => unawaited(press.setOutlinesGone(on: on));
    // Read out by a screen reader, since it changes while the focus is elsewhere.
    Widget said(Widget child) => Semantics(liveRegion: true, child: child);
    Widget button(Widget child) =>
        Padding(padding: const EdgeInsets.only(top: 5), child: child);

    return SwitchSetting(
      label: loc.t('addons.set.no_outlines'),
      value: on,
      onChanged: canSet && !downloading && trouble is! AddonRefused
          ? set
          : null,
      lines: [
        SettingAbout(
          keycapSentence(context, loc.t('addons.set.no_outlines_about'), '9'),
        ),
        if (downloading)
          said(
            SettingAbout([
              TextSpan(text: loc.t('addons.set.no_outlines_downloading')),
            ], strong: true),
          )
        else
          ...switch (trouble) {
            _ when !canSet => const [],
            null when on => const [],
            null => [
              SettingAbout([
                TextSpan(text: loc.t('addons.set.no_outlines_download')),
              ], strong: true),
            ],
            AddonNotDownloaded() => [
              said(
                AddonLine(
                  AddonLineTone.red,
                  loc.t('addons.set.no_outlines_not_downloaded'),
                ),
              ),
              button(
                OutlinedButton.icon(
                  style: smallButtonStyle(context),
                  onPressed: () => set(true),
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(loc.t('notifications.actions.retry')),
                ),
              ),
            ],
            AddonRefused() => [
              said(
                AddonLine(
                  AddonLineTone.amber,
                  loc.t('addons.set.no_outlines_not_supported'),
                ),
              ),
              button(
                OutlinedButton(
                  style: smallButtonStyle(context),
                  onPressed: () => unawaited(press.reportNoOutlines(trouble)),
                  child: Text(loc.t('addons.report')),
                ),
              ),
            ],
          },
      ],
    );
  }
}
