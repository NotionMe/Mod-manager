import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/button_feedback.dart';
import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../utils/colour_code.dart';
import 'colour_field.dart';
import 'zenith_menu.dart';

/// Picks any colour, as 0xRRGGBB: a field of its strength and brightness, a bar of its hue, and its code.
///
/// The popover for the user's own accent. Every change goes to [onChanged] at once.
class ColourPicker extends StatefulWidget {
  const ColourPicker({super.key, required this.label, required this.initial, required this.onChanged});

  static const double width = 264;

  /// What a screen reader calls the popover.
  final String label;
  final int initial;
  final ValueChanged<int> onChanged;

  @override
  State<ColourPicker> createState() => _ColourPickerState();
}

class _ColourPickerState extends State<ColourPicker> {
  /// Kept beside [_colour], which has no hue of its own once it is grey or black.
  late HSVColor _at = HSVColor.fromColor(Color(widget.initial).withValues(alpha: 1));
  late int _colour = widget.initial;

  void _move(HSVColor at) => _set(at, at.toColor().toARGB32() & 0xFFFFFF);

  void _set(HSVColor at, int colour) {
    final changed = colour != _colour;
    setState(() {
      _at = at;
      _colour = colour;
    });
    if (changed) widget.onChanged(colour);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final picked = OwnAccent(_colour).color;
    final hue = HSVColor.fromAHSV(1, _at.hue, 1, 1).toColor();
    final shown = ZenithPalette.readable(picked, palette.brightness);
    final dark = palette.brightness == Brightness.dark;
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: widget.label,
      child: ZenithMenuSurface(
        width: ColourPicker.width,
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            _DragField(
              label: loc.t('settings.appearance.own_strength'),
              value: colourCode(_colour),
              height: 150,
              radius: 9,
              cursor: SystemMouseCursors.precise,
              autofocus: true,
              gradients: [
                LinearGradient(colors: [Colors.white, hue]),
                const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.black],
                ),
              ],
              handle: Offset(_at.saturation, 1 - _at.value),
              handleColor: picked,
              step: const Offset(0.02, 0.02),
              onMoved: (to) => _move(_at.withSaturation(to.dx).withValue(1 - to.dy)),
            ),
            _DragField(
              label: loc.t('settings.appearance.own_hue'),
              value: '${_at.hue.round()}°',
              height: 12,
              radius: 6,
              cursor: SystemMouseCursors.click,
              gradients: [
                LinearGradient(
                  colors: [for (var at = 0.0; at <= 360; at += 60) HSVColor.fromAHSV(1, at, 1, 1).toColor()],
                ),
              ],
              handle: Offset(_at.hue / _lastHue, 0.5),
              handleColor: hue,
              step: const Offset(1 / _lastHue, 0),
              onMoved: (to) => _move(_at.withHue(to.dx * _lastHue)),
            ),
            // The note stands beside the code: under it, it would change the popover's height and move it during a drag.
            Row(
              spacing: 10,
              children: [
                ColourField(
                  label: loc.t('settings.appearance.own_code'),
                  colour: _colour,
                  width: 112,
                  height: 32,
                  now: () => _colour,
                  onChanged: (colour) async => _set(HSVColor.fromColor(OwnAccent(colour).color), colour),
                ),
                if (shown != picked)
                  Expanded(
                    child: Tooltip(
                      message: loc.t(
                        dark ? 'settings.appearance.own_lighter_why' : 'settings.appearance.own_darker_why',
                      ),
                      child: Row(
                        spacing: 6,
                        children: [
                          ColourDot(shown),
                          Expanded(
                            child: Text(
                              loc.t(dark ? 'settings.appearance.own_lighter' : 'settings.appearance.own_darker'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text2),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// The end of the hue bar, just short of the 360 that is its start again.
  static const double _lastHue = 359;
}

/// A painted field with a round handle that follows the pointer and the arrow keys.
///
/// Places are shares of its size, 0 to 1 from the left and from the top.
class _DragField extends StatefulWidget {
  const _DragField({
    required this.label,
    required this.value,
    required this.height,
    required this.radius,
    required this.cursor,
    required this.gradients,
    required this.handle,
    required this.handleColor,
    required this.step,
    required this.onMoved,
    this.autofocus = false,
  });

  final String label;
  final String value;
  final double height;
  final double radius;
  final MouseCursor cursor;

  /// From the bottom one up.
  final List<Gradient> gradients;
  final Offset handle;
  final Color handleColor;

  /// How far an arrow key moves the handle. With no way down, Up and Down go along the bar.
  final Offset step;
  final ValueChanged<Offset> onMoved;
  final bool autofocus;

  @override
  State<_DragField> createState() => _DragFieldState();
}

class _DragFieldState extends State<_DragField> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _moveTo(Offset to) => widget.onMoved(Offset(to.dx.clamp(0.0, 1.0).toDouble(), to.dy.clamp(0.0, 1.0).toDouble()));

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final way = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => const Offset(-1, 0),
      LogicalKeyboardKey.arrowRight => const Offset(1, 0),
      LogicalKeyboardKey.arrowUp => widget.step.dy == 0 ? const Offset(1, 0) : const Offset(0, -1),
      LogicalKeyboardKey.arrowDown => widget.step.dy == 0 ? const Offset(-1, 0) : const Offset(0, 1),
      _ => null,
    };
    if (way == null) return KeyEventResult.ignored;
    if (event is! KeyUpEvent) _moveTo(widget.handle + way.scale(widget.step.dx, widget.step.dy));
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.radius);
    // On a bar the handle stops at the ends. On a field its middle reaches the edge.
    final handleSize = math.min(18.0, widget.height + 6);
    final inset = widget.step.dy == 0 ? handleSize / 2 : 0.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final along = constraints.maxWidth - 2 * inset;
        void at(Offset local) {
          _focus.requestFocus();
          // A code that was typed is read as its field loses the focus, which has to come before this press.
          FocusManager.instance.applyFocusChangesIfNeeded();
          _moveTo(Offset((local.dx - inset) / along, local.dy / widget.height));
        }

        return KeyboardFocusRing(
          shape: RoundedRectangleBorder(borderRadius: radius),
          child: Focus(
            focusNode: _focus,
            autofocus: widget.autofocus,
            onKeyEvent: _onKey,
            child: Semantics(
              slider: true,
              label: widget.label,
              value: widget.value,
              child: MouseRegion(
                cursor: widget.cursor,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onPanDown: (details) => at(details.localPosition),
                  onPanUpdate: (details) => at(details.localPosition),
                  child: SizedBox(
                    height: widget.height,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        for (final gradient in widget.gradients)
                          Positioned.fill(
                            child: DecoratedBox(
                              decoration: BoxDecoration(gradient: gradient, borderRadius: radius),
                            ),
                          ),
                        Positioned(
                          left: inset + widget.handle.dx * along - handleSize / 2,
                          top: widget.handle.dy * widget.height - handleSize / 2,
                          child: Container(
                            width: handleSize,
                            height: handleSize,
                            decoration: BoxDecoration(
                              color: widget.handleColor,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2),
                              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.45), spreadRadius: 1)],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
