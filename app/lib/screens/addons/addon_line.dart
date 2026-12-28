import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../components/zenith_controls.dart';

enum AddonLineTone { amber, red, calm }

/// An icon, a sentence and sometimes a link after it.
class AddonLine extends StatelessWidget {
  const AddonLine(this.tone, this.message, {super.key, this.link, this.onLink});

  final AddonLineTone tone;
  final String message;
  final String? link;
  final VoidCallback? onLink;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final (ink, accent, linkInk) = switch (tone) {
      AddonLineTone.amber => (
        palette.attention.foreground,
        palette.attentionTile.foreground,
        palette.attentionTile.foreground,
      ),
      AddonLineTone.red => (
        palette.noteMissing.foreground,
        palette.badgeMissing.foreground,
        palette.badgeMissing.foreground,
      ),
      AddonLineTone.calm => (palette.text3, palette.text3, palette.textProse),
    };
    final style = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: ink, height: 1.5);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            tone == AddonLineTone.calm
                ? Icons.info_outline_rounded
                : Icons.warning_amber_rounded,
            size: 14,
            color: accent,
          ),
        ),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: link == null ? message : '$message '),
                if (link != null)
                  WidgetSpan(
                    alignment: PlaceholderAlignment.baseline,
                    baseline: TextBaseline.alphabetic,
                    child: ZenithLink(
                      link!,
                      onTap: onLink!,
                      style: style?.copyWith(
                        color: linkInk,
                        decoration: TextDecoration.underline,
                        decorationColor: linkInk,
                      ),
                    ),
                  ),
              ],
            ),
            style: style,
          ),
        ),
      ],
    );
  }
}
