import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';

/// A 30px square of [color] to pick, called [label] in its tooltip and by a screen reader. A null [onTap] disables it.
///
/// [outlined] is for a colour that can be close to the ground it stands on.
/// It then has a thin line around it, and a gap inside the border it has while it is [selected].
///
/// [gradient] is painted in place of [color], and [child] on top of either.
class SwatchButton extends StatelessWidget {
  const SwatchButton({
    super.key,
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
    this.outlined = false,
    this.gradient,
    this.child,
  });

  final String label;
  final Color color;
  final bool selected;
  final VoidCallback? onTap;
  final bool outlined;
  final Gradient? gradient;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final square = Container(
      width: 30,
      height: 30,
      padding: outlined && selected ? const EdgeInsets.all(2) : null,
      decoration: BoxDecoration(
        color: outlined ? null : color,
        gradient: gradient,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: selected ? palette.text : Colors.transparent,
          width: 2,
        ),
      ),
      child: outlined
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(selected ? 4 : 6),
                border: selected ? null : swatchLine(palette),
              ),
            )
          : child,
    );
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        excludeFromSemantics: true,
        // Inside the button, so what a screen reader gets can have the focus too.
        child: Semantics(
          button: true,
          enabled: onTap != null,
          selected: selected,
          label: label,
          onTap: onTap,
          child: onTap == null ? Opacity(opacity: 0.4, child: square) : square,
        ),
      ),
    );
  }
}

/// The thin line around a colour that can be close to the ground it stands on.
Border swatchLine(ZenithPalette palette) =>
    Border.all(color: palette.text.withValues(alpha: 0.4));
