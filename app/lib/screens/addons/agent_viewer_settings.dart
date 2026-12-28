import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/button_feedback.dart';
import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../services/addons/addon_settings.dart';
import '../../utils/short_number.dart';
import '../components/swatch_button.dart';
import '../components/zenith_controls.dart';
import '../shell/keycap.dart' show keycapSentence;
import 'addon_job_press.dart';
import 'addon_setting_parts.dart';

/// The keys that turn Agent Viewer's green screen on and off in game.
const _greenScreenKeys = 'Ctrl G';

/// What the author of Agent Viewer chose.
const _authors = AddonSettings();

/// Agent Viewer's settings, in its settings window.
/// In a version that Zenith can't set up, they show what the author chose.
class AgentViewerSettings extends StatelessWidget {
  const AgentViewerSettings({
    super.key,
    required this.now,
    required this.canSet,
  });

  /// What is on disk, null when it can't be read.
  final AddonSettingsNow? now;

  /// Whether the controls can be used.
  final bool canSet;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final settings = switch (now) {
      (fits: true, :final settings, removesCensoring: _) => settings,
      _ => _authors,
    };
    final press = AddonJobPress.of(context);
    Future<void> set(AddonSettings Function(AddonSettings now) change) =>
        press.setConfig(AddonId.agentViewer, change);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: addonSettingGap,
      children: [
        _GreenScreen(
          colour: settings.greenScreen,
          onChanged: canSet
              ? (colour) => set((now) => now.copyWith(greenScreen: colour))
              : null,
        ),
        _Speed(
          label: loc.t('addons.set.move_speed'),
          about: loc.t('addons.set.move_speed_about'),
          resetLabel: loc.t('addons.set.move_speed_reset'),
          speed: settings.moveSpeed,
          authors: _authors.moveSpeed,
          onChanged: canSet
              ? (speed) => set((now) => now.copyWith(moveSpeed: speed))
              : null,
        ),
        _Speed(
          label: loc.t('addons.set.turn_speed'),
          about: loc.t('addons.set.turn_speed_about'),
          resetLabel: loc.t('addons.set.turn_speed_reset'),
          speed: settings.turnSpeed,
          authors: _authors.turnSpeed,
          onChanged: canSet
              ? (speed) => set((now) => now.copyWith(turnSpeed: speed))
              : null,
        ),
      ],
    );
  }
}

/// The colour of the green screen, as 0xRRGGBB: five to pick from, and a field for any other.
class _GreenScreen extends StatelessWidget {
  const _GreenScreen({required this.colour, required this.onChanged});

  final int colour;

  /// Ends once the colour is saved, or couldn't be. Null while it can't be changed.
  final Future<void> Function(int colour)? onChanged;

  static const _swatches = [
    (0x22FF00, 'addons.set.swatch_green'),
    (0x0000FF, 'addons.set.swatch_blue'),
    (0xFF00FF, 'addons.set.swatch_magenta'),
    (0x000000, 'addons.set.swatch_black'),
    (0xFFFFFF, 'addons.set.swatch_white'),
  ];

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final onChanged = this.onChanged;
    return SettingCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          SettingText(
            label: loc.t('addons.set.green_screen'),
            lines: [
              SettingAbout(
                keycapSentence(
                  context,
                  loc.t('addons.set.green_screen_about'),
                  _greenScreenKeys,
                ),
              ),
            ],
          ),
          Row(
            spacing: 16,
            children: [
              KeyboardFocusRing(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    for (final (swatch, name) in _swatches)
                      SwatchButton(
                        label: loc.t(name),
                        color: _opaque(swatch),
                        selected: swatch == colour,
                        outlined: true,
                        onTap: onChanged == null
                            ? null
                            : () => unawaited(onChanged(swatch)),
                      ),
                  ],
                ),
              ),
              _ColourField(colour: colour, onChanged: onChanged),
            ],
          ),
        ],
      ),
    );
  }
}

Color _opaque(int colour) => Color(colour).withValues(alpha: 1);

/// The colour as a code that can be typed over: read on Enter, and when the field loses the focus.
class _ColourField extends ConsumerStatefulWidget {
  const _ColourField({required this.colour, required this.onChanged});

  final int colour;
  final Future<void> Function(int colour)? onChanged;

  @override
  ConsumerState<_ColourField> createState() => _ColourFieldState();
}

class _ColourFieldState extends ConsumerState<_ColourField> {
  late final _text = TextEditingController(text: _codeOf(widget.colour));
  late final _focus = FocusNode()..addListener(_onFocus);

  static String _codeOf(int colour) =>
      '#${colour.toRadixString(16).padLeft(6, '0').toUpperCase()}';

  /// The colour that [code] is, as #RRGGBB or #RGB, with or without the #. Null when it is none.
  static int? _colourOf(String code) {
    final digits = RegExp(
      r'^#?([0-9a-f]{3}|[0-9a-f]{6})$',
      caseSensitive: false,
    ).firstMatch(code)?[1];
    if (digits == null) return null;
    return int.parse(
      digits.length == 6
          ? digits
          : [for (final digit in digits.split('')) digit * 2].join(),
      radix: 16,
    );
  }

  @override
  void didUpdateWidget(_ColourField old) {
    super.didUpdateWidget(old);
    if (old.colour != widget.colour) _text.text = _codeOf(widget.colour);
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
    final colour = _colourOf(typed);
    if (colour != null && colour != widget.colour) {
      await widget.onChanged?.call(colour);
      if (!mounted || _text.text != typed) return;
    }
    // As it is on disk now, which this widget may not have been given yet.
    final now = ref.read(addonSettingsProvider(AddonId.agentViewer)).value;
    _text.text = _codeOf(now?.settings.greenScreen ?? widget.colour);
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final enabled = widget.onChanged != null;
    final theme = Theme.of(context).inputDecorationTheme;
    InputBorder? rounded(InputBorder? border) => border is OutlineInputBorder
        ? border.copyWith(borderRadius: BorderRadius.circular(7))
        : border;
    const height = 30.0;
    final style = ZenithType.of(context).mono.copyWith(color: palette.text);
    final around = (height - style.fontSize! * style.height!) / 2;
    final field = SizedBox(
      width: 112,
      height: height,
      child: Semantics(
        label: context.loc.t('addons.set.green_screen_code'),
        child: TextField(
          controller: _text,
          focusNode: _focus,
          enabled: enabled,
          // Keeps the focus, which Enter would take from the field.
          onEditingComplete: () => unawaited(_read()),
          inputFormatters: [
            FilteringTextInputFormatter.deny(RegExp(r'\s')),
            LengthLimitingTextInputFormatter(7),
          ],
          style: style,
          decoration: InputDecoration(
            constraints: const BoxConstraints(),
            // What is left of the height around one line, which the border goes around.
            contentPadding: EdgeInsets.fromLTRB(0, around, 10, around),
            prefixIconConstraints: const BoxConstraints(),
            prefixIcon: Padding(
              // The field itself adds the other 4 before its text.
              padding: const EdgeInsets.only(left: 10, right: 4),
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: _opaque(widget.colour),
                  borderRadius: BorderRadius.circular(4),
                  border: swatchLine(palette),
                ),
              ),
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

/// A speed, shown as how many times the author's own it is.
class _Speed extends StatefulWidget {
  const _Speed({
    required this.label,
    required this.about,
    required this.resetLabel,
    required this.speed,
    required this.authors,
    required this.onChanged,
  });

  final String label;
  final String about;
  final String resetLabel;
  final double speed;
  final double authors;

  /// Ends once the speed is saved, or couldn't be. Null while it can't be changed.
  final Future<void> Function(double speed)? onChanged;

  @override
  State<_Speed> createState() => _SpeedState();
}

class _SpeedState extends State<_Speed> {
  static const _steps = [0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0, 4.0];

  final _slider = FocusNode();

  /// The step the slider was moved to, until that is on disk. Without it the slider would jump back in between.
  int? _moved;

  double get _times => widget.speed / widget.authors;

  /// The step nearest to what is on disk, which can be any number.
  int get _nearest {
    var nearest = 0;
    for (final (i, step) in _steps.indexed) {
      if ((step - _times).abs() < (_steps[nearest] - _times).abs()) nearest = i;
    }
    return nearest;
  }

  @override
  void dispose() {
    _slider.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final step = _moved;
    if (step == null) return;
    await widget.onChanged?.call(widget.authors * _steps[step]);
    if (mounted && _moved == step) setState(() => _moved = null);
  }

  void _reset() {
    // The button goes away, and the focus with it.
    _slider.requestFocus();
    setState(() => _moved = _steps.indexOf(1));
    unawaited(_save());
  }

  static String _said(double times) => '${shortNumber(times, decimals: 2)}×';

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final enabled = widget.onChanged != null;
    final step = _moved ?? _nearest;
    final times = _moved == null ? _times : _steps[step];
    final value = Text(
      _said(times),
      maxLines: 1,
      softWrap: false,
      textAlign: TextAlign.end,
      style: ZenithType.of(context).mono.copyWith(color: palette.textProse),
    );
    return SettingCard(
      child: Row(
        spacing: 16,
        children: [
          Expanded(
            child: SettingText(
              label: widget.label,
              lines: [
                SettingAbout([TextSpan(text: widget.about)]),
              ],
            ),
          ),
          // Keeps its place while there is nothing to reset, so the text beside it never moves.
          Visibility(
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            visible: _moved == null
                ? widget.speed != widget.authors
                : times != 1,
            child: TextButton(
              style: smallButtonStyle(context),
              onPressed: enabled ? _reset : null,
              child: Text(
                context.loc.t('addons.set.reset'),
                semanticsLabel: widget.resetLabel,
              ),
            ),
          ),
          KeyboardFocusRing(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4),
            ),
            child: SizedBox(
              width: 150,
              height: 22,
              child: Slider(
                focusNode: _slider,
                label: widget.label,
                semanticFormatterCallback: (at) =>
                    _said(at.round() == step ? times : _steps[at.round()]),
                max: _steps.length - 1,
                divisions: _steps.length - 1,
                value: step.toDouble(),
                // So the arrow keys go on from where the pointer left it.
                onChangeStart: (_) => _slider.requestFocus(),
                onChanged: enabled
                    ? (at) => setState(() => _moved = at.round())
                    : null,
                onChangeEnd: (_) => unawaited(_save()),
              ),
            ),
          ),
          SizedBox(
            width: 42,
            child: enabled ? value : Opacity(opacity: 0.4, child: value),
          ),
        ],
      ),
    );
  }
}
