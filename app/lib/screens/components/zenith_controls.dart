import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/button_feedback.dart';
import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';

/// The design's 30px button, for toolbars and panel headers. Merged over whichever button it styles, so a
/// `TextButton` stays ghost and an `OutlinedButton` stays secondary.
ButtonStyle smallButtonStyle(BuildContext context, {bool iconOnly = false}) => ButtonStyle(
  minimumSize: WidgetStatePropertyAll(Size(iconOnly ? 30 : 0, 30)),
  fixedSize: iconOnly ? const WidgetStatePropertyAll(Size(30, 30)) : null,
  padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: iconOnly ? 0 : 10)),
  textStyle: WidgetStatePropertyAll(Theme.of(context).textTheme.labelMedium),
  shape: pressShape(RoundedRectangleBorder(borderRadius: BorderRadius.circular(7))),
);

/// A picked row's ground: [ground], the field by default, with 7% of the accent (the boards' `.file.on` and `.row.on`).
Color pickedRowFill(ZenithPalette palette, [Color? ground]) => Color.lerp(ground ?? palette.field, palette.accent, .07)!;

/// A picked compact card's ground: [ground] with 6% of the accent, a shade less than a row's.
Color pickedCardFill(ZenithPalette palette, Color ground) => Color.lerp(ground, palette.accent, .06)!;

/// A picked choice card's or row's border in the question windows: [line] 55% of the way to the accent.
Color pickedChoiceBorder(ZenithPalette palette, Color line) => Color.lerp(line, palette.accent, .55)!;

/// A picked file row's border: the line 60% of the way to the accent (the boards' `.file.on`).
Color pickedFileBorder(ZenithPalette palette) => Color.lerp(palette.line, palette.accent, .6)!;

/// A destructive button's look over a `FilledButton`: [ZenithPalette.red] with its ink text. Hover and press come
/// from the button feedback layer, so the overlay stays off.
ButtonStyle dangerButtonStyle(BuildContext context) {
  final palette = ZenithPalette.of(context);
  return FilledButton.styleFrom(
    backgroundColor: palette.red,
    foregroundColor: palette.onRed,
    overlayColor: Colors.transparent,
  );
}

/// A few words in a row, one picked: the theme and mature-content choices in Settings, and Import's "Update it" or
/// "Keep both". [dense] is the 28px form a dialog row carries beside its own text.
///
/// With [leading], each word follows a small picture, the picked one is outlined in the accent, and the words wrap
/// onto further rows rather than squeeze: the Changes row of Edit info and Import (`MemberChoice`).
class ZenithSegments<T> extends StatelessWidget {
  const ZenithSegments({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.dense = false,
    this.semanticLabel,
    this.leading,
    this.needsChoice = false,
  });

  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  final bool dense;

  /// What the group is a choice of, for a screen reader.
  final String? semanticLabel;

  /// The picture before each option's word.
  final Widget Function(T option)? leading;

  /// Drawn in the amber "needs a choice" look, while none of [options] is [value] and one has to be.
  final bool needsChoice;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final leading = this.leading;
    Widget segment(T option, String text) => _Segment(
      label: text,
      selected: option == value,
      dense: dense,
      leading: leading?.call(option),
      onTap: () => onChanged(option),
    );
    // The canvas's `.seg`: a 9px pill on the ground with 3px inside it, and the picked word on a 7px chip.
    return Semantics(
      container: true,
      role: ui.SemanticsRole.radioGroup,
      label: semanticLabel,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: needsChoice ? palette.needsPick.background : palette.ground,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: needsChoice ? palette.needsPick.border! : palette.outline),
        ),
        child: leading != null
            ? Wrap(spacing: 2, runSpacing: 2, children: [for (final (option, text) in options) segment(option, text)])
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [for (final (option, text) in options) Flexible(child: segment(option, text))],
              ),
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({required this.label, required this.selected, required this.dense, required this.onTap, this.leading});

  final String label;
  final bool selected;
  final bool dense;
  final VoidCallback onTap;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final leading = this.leading;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(7),
      side: leading != null && selected
          ? BorderSide(color: pickedChoiceBorder(palette, palette.fieldBorder))
          : BorderSide.none,
    );
    final word = Text(
      label,
      textAlign: TextAlign.center,
      style: (dense || leading != null ? text.labelMedium : text.labelLarge)?.copyWith(
        color: selected ? palette.text : palette.text2,
      ),
    );
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: KeyboardFocusRing(
        shape: shape,
        child: Material(
          color: selected ? palette.hover : Colors.transparent,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            hoverColor: palette.hover.withValues(alpha: selected ? 0 : 0.5),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: dense ? 28 : 30),
              child: leading != null
                  // The board's `.seg button` with its tile: 5px before the tile, 7px to the word, 12px after.
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(5, 0, 12, 0),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 7,
                        children: [
                          leading,
                          Flexible(child: word),
                        ],
                      ),
                    )
                  : Padding(
                      padding: EdgeInsets.symmetric(horizontal: dense ? 12 : 14),
                      child: Center(widthFactor: 1, heightFactor: 1, child: word),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A label over a group of rows, upper-cased in the caps role: [ZenithPalette.text3] unless [color] is given, and
/// the role's line height unless [height] is.
class CapsLabel extends StatelessWidget {
  const CapsLabel(this.text, {super.key, this.color, this.height});

  final String text;
  final Color? color;
  final double? height;

  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    style: ZenithType.of(context).caps.copyWith(color: color ?? ZenithPalette.of(context).text3, height: height),
  );
}

/// A 28px filter chip, with an optional count after its label. Selected takes [ZenithPalette.selected].
class ZenithChip extends StatelessWidget {
  const ZenithChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
    this.countColor,
    this.trailing,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  /// The count's own colour, such as blue for a count of mods that ask for something.
  final Color? countColor;

  /// After the label: a chevron for a chip that opens a menu, or an × that does something of its own.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final foreground = selected ? palette.selected.foreground : palette.text2;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? palette.selected.background : palette.chip,
        shape: StadiumBorder(side: BorderSide(color: selected ? palette.selected.border! : palette.line)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          hoverColor: palette.rowHover,
          onTap: onTap,
          child: SizedBox(
            height: 28,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  Text(label, style: text.labelMedium?.copyWith(color: foreground)),
                  if (count != null)
                    Text(
                      '$count',
                      style: ZenithType.of(context).monoSmall.copyWith(
                        color: countColor ?? foreground.withValues(alpha: 0.8),
                      ),
                    ),
                  if (trailing case final trailing?)
                    IconTheme.merge(data: IconThemeData(color: foreground, size: 13), child: trailing),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A short upright rule in a row of [ZenithChip]s, parting one filter's chip from another's, such as Browse's
/// character chip from its type chips.
class ZenithChipDivider extends StatelessWidget {
  const ZenithChipDivider({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: SizedBox(width: 1, height: 20, child: ColoredBox(color: ZenithPalette.of(context).line)),
  );
}

/// A 22px status badge in one of the palette's pairs: [ZenithPalette.badgeOn], `badgeUpdate`, `badgeInfo`,
/// `badgeNeutral`, `badgeMissing`, or an element tile.
class ZenithBadge extends StatelessWidget {
  const ZenithBadge({
    super.key,
    required this.label,
    required this.tone,
    this.tooltip,
    this.onTap,
    this.minWidth,
    this.small = false,
  });

  final String label;
  final TonePair tone;
  final String? tooltip;
  final VoidCallback? onTap;

  /// Widens a short label, centred, so badges stacked in a column line up. A longer label still hugs its text.
  final double? minWidth;

  /// 20px with tighter sides, as a badge set inline with a dialog's subtitle is drawn.
  final bool small;

  @override
  Widget build(BuildContext context) {
    Widget badge = Container(
      height: small ? 20 : 22,
      constraints: minWidth == null ? null : BoxConstraints(minWidth: minWidth!),
      padding: EdgeInsets.symmetric(horizontal: small ? 7 : 8),
      decoration: BoxDecoration(
        color: tone.background,
        borderRadius: BorderRadius.circular(6),
        border: tone.border == null ? null : Border.all(color: tone.border!),
      ),
      // A row so the badge hugs its label wherever it is placed, and the label is centred in its height. Given less
      // room than its label takes, the label cuts short.
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: tone.foreground),
            ),
          ),
        ],
      ),
    );
    if (onTap case final press?) {
      badge = _PressableBadge(label: label, onTap: press, child: badge);
    }
    if (tooltip != null) badge = Tooltip(message: tooltip, child: badge);
    return badge;
  }
}

/// A badge that is a button to the keyboard and a screen reader too, not only to the pointer, with an accent ring
/// while it has keyboard focus.
class _PressableBadge extends StatefulWidget {
  const _PressableBadge({required this.label, required this.onTap, required this.child});

  final String label;
  final VoidCallback onTap;
  final Widget child;

  @override
  State<_PressableBadge> createState() => _PressableBadgeState();
}

class _PressableBadgeState extends State<_PressableBadge> {
  bool _focused = false;

  // The semantics inside the focus widget, so the node keeps its focusable flag.
  @override
  Widget build(BuildContext context) => FocusableActionDetector(
    mouseCursor: SystemMouseCursors.click,
    onShowFocusHighlight: (focused) => setState(() => _focused = focused),
    actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap())},
    child: Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: GestureDetector(
        onTap: widget.onTap,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: _focused ? Border.all(color: ZenithPalette.of(context).accent, width: 2) : null,
          ),
          child: widget.child,
        ),
      ),
    ),
  );
}

/// Text that does something when pressed, in [style] (the link colour by default), turning the text colour under the
/// pointer as the design's links do. Reachable with Tab and pressed with Enter or Space, with the badge's accent ring
/// while it has keyboard focus.
class ZenithLink extends StatefulWidget {
  const ZenithLink(this.label, {super.key, required this.onTap, this.style, this.maxLines, this.strutStyle});

  final String label;
  final VoidCallback onTap;
  final TextStyle? style;

  /// Cuts the label to this many lines with an ellipsis, for a link in a box of fixed height.
  final int? maxLines;

  /// The label's line height, for a box of fixed height that a fallback font's taller line must not outgrow.
  final StrutStyle? strutStyle;

  @override
  State<ZenithLink> createState() => _ZenithLinkState();
}

class _ZenithLinkState extends State<ZenithLink> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final style = widget.style ?? TextStyle(color: palette.link);
    // The semantics inside the focus widget, so the node keeps its focusable flag.
    return FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      onShowFocusHighlight: (focused) => setState(() => _focused = focused),
      onShowHoverHighlight: (hovered) => setState(() => _hovered = hovered),
      actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap())},
      child: Semantics(
        link: true,
        label: widget.label,
        excludeSemantics: true,
        onTap: widget.onTap,
        child: GestureDetector(
          onTap: widget.onTap,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              border: _focused ? Border.all(color: palette.accent, width: 2) : null,
            ),
            child: Text(
              widget.label,
              maxLines: widget.maxLines,
              overflow: widget.maxLines == null ? null : TextOverflow.ellipsis,
              strutStyle: widget.strutStyle,
              style: _hovered ? style.copyWith(color: palette.text) : style,
            ),
          ),
        ),
      ),
    );
  }
}

/// An underlined [ZenithLink] in [color], as a span for a sentence in [style].
InlineSpan linkSpan(String label, {required VoidCallback onTap, required TextStyle? style, required Color color}) =>
    WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: ZenithLink(
        label,
        onTap: onTap,
        style: style?.copyWith(color: color, decoration: TextDecoration.underline, decorationColor: color),
      ),
    );

/// [ground]'s background with a grid of dots, behind [child]: a character's header, a cover with no image.
class DottedGround extends StatelessWidget {
  const DottedGround({super.key, required this.ground, this.spacing = 9, this.child});

  final ElementGround ground;
  final double spacing;
  final Widget? child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _DotsPainter(ground.background, ground.dot, spacing),
    child: child,
  );
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.background, this.dot, this.spacing);

  final Color background;
  final Color dot;
  final double spacing;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = background);
    final points = <Offset>[
      for (var y = spacing / 2; y < size.height; y += spacing)
        for (var x = spacing / 2; x < size.width; x += spacing) Offset(x, y),
    ];
    canvas.drawPoints(
      ui.PointMode.points,
      points,
      Paint()
        ..color = dot
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_DotsPainter old) => old.background != background || old.dot != dot || old.spacing != spacing;
}

/// Initials drawn as an outline, slanted, faintly over a dotted ground.
class OutlinedInitials extends StatelessWidget {
  const OutlinedInitials(this.text, {super.key, required this.style, required this.color});

  final String text;
  final TextStyle style;
  final Color color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Transform(
      transform: Matrix4.skewX(-8 * math.pi / 180),
      alignment: Alignment.center,
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        style: style.copyWith(
          foreground: Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = color,
        ),
      ),
    ),
  );
}

/// The boards' `.dia`: an 8px accent square turned 45°, marking a mod that is on or worn.
class AccentDiamond extends StatelessWidget {
  const AccentDiamond({super.key});

  /// The width it takes in a row: turning it doesn't change its layout.
  static const double size = 8;

  @override
  Widget build(BuildContext context) => Transform.rotate(
    angle: math.pi / 4,
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: ZenithPalette.of(context).accent,
        borderRadius: BorderRadius.circular(2),
      ),
    ),
  );
}

/// The character list's amber dot, saying one of the mods has an update.
class UpdateDot extends StatelessWidget {
  const UpdateDot({super.key});

  static const double size = 8;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: context.loc.t('library.list.update_dot'),
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: ZenithPalette.of(context).amber, shape: BoxShape.circle),
    ),
  );
}

/// A rounded box with a dashed border, the design's drop zone, and with short dashes a hint on a row.
class DashedBox extends StatelessWidget {
  const DashedBox({
    super.key,
    required this.color,
    required this.child,
    this.radius = 12,
    this.width = 1.5,
    this.dash = 6,
    this.gap = 4,
    this.foreground = false,
  });

  /// The boards' `border: 1px dashed`: a 1px outline of short dashes, such as a drop target's while a card drags.
  const DashedBox.outline({
    super.key,
    required this.color,
    required this.child,
    this.radius = 12,
    this.foreground = false,
  }) : width = 1,
       dash = 3,
       gap = 3;

  final Color color;
  final double radius;
  final double width;
  final double dash;
  final double gap;

  /// Paints the dashes over [child] rather than behind it, for a child that fills its whole box.
  final bool foreground;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final painter = _DashedBorderPainter(color, radius, width, dash, gap);
    return CustomPaint(
      painter: foreground ? null : painter,
      foregroundPainter: foreground ? painter : null,
      child: child,
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  _DashedBorderPainter(this.color, this.radius, this.width, this.dash, this.gap);

  final Color color;
  final double radius;
  final double width;
  final double dash;
  final double gap;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(width / 2);
    final path = Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
    final paint = Paint()
      ..color = color
      ..strokeWidth = width
      ..style = PaintingStyle.stroke;
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += dash + gap) {
        canvas.drawPath(metric.extractPath(d, d + dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) =>
      old.color != color || old.radius != radius || old.width != width || old.dash != dash || old.gap != gap;
}
