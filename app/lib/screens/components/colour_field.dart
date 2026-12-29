import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../utils/colour_code.dart';
import 'swatch_button.dart';

/// A colour, 0xRRGGBB, as a code that can be typed over: read on Enter, and when the field loses the focus.
/// What isn't a colour goes back to the one it was.
class ColourField extends StatefulWidget {
  const ColourField({
    super.key,
    required this.label,
    required this.colour,
    required this.onChanged,
    required this.height,
    this.width,
    this.now,
  });

  /// What a screen reader calls the field.
  final String label;
  final int colour;

  /// Ends once the colour is taken, or couldn't be. Null while it can't be changed.
  final Future<void> Function(int colour)? onChanged;

  final double height;

  /// Null for as wide as there is room.
  final double? width;

  /// The colour once [onChanged] has ended, for a caller that rebuilds the field later than that. Null for [colour].
  final int Function()? now;

  @override
  State<ColourField> createState() => _ColourFieldState();
}

class _ColourFieldState extends State<ColourField> {
  late final _text = TextEditingController(text: colourCode(widget.colour));
  late final _focus = FocusNode()..addListener(_onFocus);

  @override
  void didUpdateWidget(ColourField old) {
    super.didUpdateWidget(old);
    if (old.colour != widget.colour) _text.text = colourCode(widget.colour);
  }

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (!_focus.hasFocus) unawaited(_read());
  }

  Future<void> _read() async {
    final typed = _text.text;
    final colour = parseColourCode(typed);
    if (colour != null && colour != widget.colour) {
      await widget.onChanged?.call(colour);
      if (!mounted || _text.text != typed) return;
    }
    _text.text = colourCode(widget.now?.call() ?? widget.colour);
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final enabled = widget.onChanged != null;
    final theme = Theme.of(context).inputDecorationTheme;
    InputBorder? rounded(InputBorder? border) =>
        border is OutlineInputBorder ? border.copyWith(borderRadius: BorderRadius.circular(7)) : border;
    final style = ZenithType.of(context).mono.copyWith(color: palette.text);
    final around = (widget.height - style.fontSize! * style.height!) / 2;
    final field = SizedBox(
      width: widget.width,
      height: widget.height,
      child: Semantics(
        label: widget.label,
        child: TextField(
          controller: _text,
          focusNode: _focus,
          enabled: enabled,
          // Keeps the focus, which Enter would take from the field.
          onEditingComplete: () => unawaited(_read()),
          inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'\s')), LengthLimitingTextInputFormatter(7)],
          style: style,
          decoration: InputDecoration(
            constraints: const BoxConstraints(),
            // What is left of the height around one line, which the border goes around.
            contentPadding: EdgeInsets.fromLTRB(0, around, 10, around),
            prefixIconConstraints: const BoxConstraints(),
            prefixIcon: Padding(
              // The field itself adds the other 4 before its text.
              padding: const EdgeInsets.only(left: 10, right: 4),
              child: ColourDot(Color(widget.colour).withValues(alpha: 1)),
            ),
            enabledBorder: rounded(theme.enabledBorder),
            focusedBorder: rounded(theme.focusedBorder),
            disabledBorder: rounded(theme.enabledBorder),
          ),
        ),
      ),
    );
    return enabled ? field : Opacity(opacity: 0.4, child: field);
  }
}

/// A 14px square of [color] beside the words about it.
class ColourDot extends StatelessWidget {
  const ColourDot(this.color, {super.key});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 14,
    height: 14,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(4),
      border: swatchLine(ZenithPalette.of(context)),
    ),
  );
}
