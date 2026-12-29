import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/button_feedback.dart';
import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../services/key_combo.dart';
import '../shell/keycap.dart';

/// A button that shows a key combination as keycaps, and records a new one once it is pressed (`docs/key-editing.md` §3).
///
/// Whoever shows it keeps [recording]. Escape, a press elsewhere and losing the focus end it with [onCancel].
class KeyComboButton extends StatefulWidget {
  const KeyComboButton({
    super.key,
    required this.combo,
    required this.semanticLabel,
    required this.recording,
    required this.onStart,
    required this.onCancel,
    required this.onRecorded,
    this.was,
    this.accepts,
  });

  /// The combination as `key_combo.dart` spells it. An empty one shows no keycap.
  final String combo;

  /// The combination that "was …" names after the keycaps, null for none.
  final String? was;

  /// What a screen reader calls it now, which differs while it records.
  final String semanticLabel;

  final bool recording;

  /// Null for a button that can't be pressed.
  final VoidCallback? onStart;
  final VoidCallback onCancel;
  final ValueChanged<String> onRecorded;

  /// Whether a recorded combination can be used. One that can't is refused in the button, as a key without a name is.
  final bool Function(String combo)? accepts;

  @override
  State<KeyComboButton> createState() => _KeyComboButtonState();
}

class _KeyComboButtonState extends State<KeyComboButton> {
  final FocusNode _focus = FocusNode(debugLabel: 'keys button');
  bool _unsupported = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _start() {
    widget.onStart?.call();
    setState(() => _unsupported = false);
    _focus.requestFocus();
  }

  /// Everything but Escape is the combination, or part of it, so nothing reaches the dialog while recording.
  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (!widget.recording) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) widget.onCancel();
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent || isModifierKey(event.logicalKey)) {
      return KeyEventResult.handled;
    }
    final keyboard = HardwareKeyboard.instance;
    final combo = recordCombo(
      key: event.logicalKey,
      physical: event.physicalKey,
      ctrl: keyboard.isControlPressed,
      alt: keyboard.isAltPressed,
      shift: keyboard.isShiftPressed,
      windows: keyboard.isMetaPressed,
      previous: widget.combo,
    );
    if (combo == null || !(widget.accepts?.call(combo) ?? true)) {
      setState(() => _unsupported = true);
    } else {
      setState(() => _unsupported = false);
      widget.onRecorded(combo);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final loc = context.loc;
    final text = Theme.of(context).textTheme;
    final recording = widget.recording;
    final accent = palette.accent;
    final was = recording ? null : widget.was;
    final start = widget.onStart == null ? null : _start;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: BorderSide(color: recording ? accent : palette.fieldBorder),
    );
    // On ink the recording text is the accent lifted towards white, and on paper the accent itself.
    final onField = Theme.of(context).brightness == Brightness.dark
        ? palette.accentOnInk
        : accent;
    return TapRegion(
      onTapOutside: recording ? (_) => widget.onCancel() : null,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _key,
        onFocusChange: (focused) {
          if (!focused && recording) widget.onCancel();
        },
        child: Semantics(
          button: true,
          enabled: start == null ? false : null,
          label: widget.semanticLabel,
          excludeSemantics: true,
          onTap: start,
          child: Opacity(
            opacity: start == null ? 0.45 : 1,
            child: KeyboardFocusRing(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              child: Material(
                color: recording
                    ? Color.lerp(palette.field, accent, 0.08)
                    : palette.field,
                shape: shape,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  focusNode: _focus,
                  onTap: start,
                  hoverColor: palette.hover.withValues(alpha: 0.4),
                  child: SizedBox(
                    height: 36,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: LayoutBuilder(
                        builder: (context, field) => Row(
                          spacing: 4,
                          children: [
                            if (recording) ...[
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: accent,
                                  shape: BoxShape.circle,
                                ),
                                child: const SizedBox(width: 8, height: 8),
                              ),
                              Expanded(
                                child: _unsupported
                                    ? Text(
                                        loc.t('mods.edit.keys_unsupported'),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: text.labelSmall?.copyWith(
                                          fontWeight: FontWeight.w400,
                                          color: palette.redText,
                                        ),
                                      )
                                    : Text(
                                        loc.t('mods.edit.keys_recording'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: text.bodyMedium?.copyWith(
                                          color: onField,
                                        ),
                                      ),
                              ),
                            ] else ...[
                              Expanded(
                                child: KeycapLine(keyCaps(widget.combo, loc.t)),
                              ),
                              // At most half the field, so the keycaps keep the rest.
                              if (was != null)
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: field.maxWidth / 2,
                                  ),
                                  child: Text(
                                    loc.t(
                                      'mods.edit.keys_was',
                                      params: {'keys': keyCaps(was, loc.t).join(' ')},
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: text.labelSmall?.copyWith(
                                      fontWeight: FontWeight.w400,
                                      color: palette.text3,
                                    ),
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
