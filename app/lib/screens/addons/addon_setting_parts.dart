import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../utils/addon_providers.dart';
import '../components/zenith_controls.dart';
import '../components/zenith_switch.dart';
import 'addon_line.dart';

/// Between two cards of a settings window.
const addonSettingGap = 12.0;

/// One setting: its name, what it does and how it stands, and its switch.
class SwitchSetting extends StatelessWidget {
  const SwitchSetting({
    super.key,
    required this.label,
    required this.lines,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final List<Widget> lines;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => SettingCard(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 16,
      children: [
        Expanded(
          child: SettingText(label: label, lines: lines),
        ),
        ZenithSwitch(value: value, semanticLabel: label, onChanged: onChanged),
      ],
    ),
  );
}

/// A [SwitchSetting] that downloads something when it is turned on.
/// It says how that goes, and why it last came to nothing ([settingTroubleProvider]).
class DownloadedSetting extends ConsumerWidget {
  const DownloadedSetting({
    super.key,
    required this.label,
    required this.about,
    required this.value,
    required this.canSet,
    required this.downloading,
    required this.onChanged,
    required this.onRetry,
    required this.onReport,
    this.note,
  });

  final String label;
  final Widget about;
  final bool value;

  /// Whether anything keeps it from being changed, other than its own download.
  final bool canSet;
  final bool downloading;
  final ValueChanged<bool> onChanged;

  /// Turns it on after a download that failed.
  final VoidCallback onRetry;

  /// Reports a file that Zenith doesn't support.
  final void Function(AddonRefused refused) onReport;

  /// What to say about how it stands when there is nothing about a download.
  final String? note;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final trouble = value || downloading || !canSet
        ? null
        : ref.watch(settingTroubleProvider);
    // Read out by a screen reader, since it changes while the focus is elsewhere.
    Widget said(Widget child) => Semantics(liveRegion: true, child: child);
    Widget button(Widget child) =>
        Padding(padding: const EdgeInsets.only(top: 5), child: child);

    return SwitchSetting(
      label: label,
      value: value,
      onChanged: canSet && !downloading && trouble is! AddonRefused
          ? onChanged
          : null,
      lines: [
        about,
        if (downloading)
          said(
            SettingAbout([
              TextSpan(text: loc.t('addons.set.downloading')),
            ], strong: true),
          )
        else
          ...switch (trouble) {
            null => [
              if (note case final note?)
                SettingAbout([TextSpan(text: note)], strong: true),
            ],
            AddonNotDownloaded() => [
              said(
                AddonLine(
                  AddonLineTone.red,
                  loc.t('addons.set.not_downloaded'),
                ),
              ),
              button(
                OutlinedButton.icon(
                  style: smallButtonStyle(context),
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(loc.t('notifications.actions.retry')),
                ),
              ),
            ],
            AddonRefused() => [
              said(
                AddonLine(
                  AddonLineTone.amber,
                  loc.t('addons.set.not_supported'),
                ),
              ),
              button(
                OutlinedButton(
                  style: smallButtonStyle(context),
                  onPressed: () => onReport(trouble),
                  child: Text(loc.t('addons.report')),
                ),
              ),
            ],
          },
      ],
    );
  }
}

/// The box of one setting, or of several that belong together.
class SettingCard extends StatelessWidget {
  const SettingCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
  });

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.outline),
      ),
      child: child,
    );
  }
}

/// A setting's name, with [lines] under it.
class SettingText extends StatelessWidget {
  const SettingText({super.key, required this.label, required this.lines});

  final String label;
  final List<Widget> lines;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 3,
    children: [
      Text(
        label,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: ZenithPalette.of(context).text,
          fontWeight: FontWeight.w600,
        ),
      ),
      ...lines,
    ],
  );
}

/// A sentence under a setting's name. [strong] is for how it stands now.
class SettingAbout extends StatelessWidget {
  const SettingAbout(this.spans, {super.key, this.strong = false});

  final List<InlineSpan> spans;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Text.rich(
      TextSpan(children: spans),
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: strong ? palette.text2 : palette.text3,
        height: 1.55,
      ),
    );
  }
}
