import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../services/addons/addon_settings.dart';
import '../../utils/addon_providers.dart';
import '../../utils/notification_actions.dart';
import '../shell/keycap.dart' show keycapSentence;
import 'addon_job_press.dart';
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
                work[AddonId.censorRemover]?.kind == AddonWorkKind.downloading,
          ),
        );
    final press = AddonJobPress.of(context, urlOpener: urlOpener);
    void set(bool on) => unawaited(press.setOutlinesGone(on: on));
    return DownloadedSetting(
      label: loc.t('addons.set.no_outlines'),
      about: SettingAbout(
        keycapSentence(context, loc.t('addons.set.no_outlines_about'), '9'),
      ),
      value: on,
      canSet: canSet,
      downloading: downloading,
      note: canSet && !on ? loc.t('addons.set.no_outlines_download') : null,
      onChanged: set,
      onRetry: () => set(true),
      onReport: (refused) => unawaited(press.reportNoOutlines(refused)),
    );
  }
}
