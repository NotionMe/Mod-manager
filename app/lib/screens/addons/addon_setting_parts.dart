import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../components/zenith_switch.dart';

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
