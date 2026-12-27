import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../utils/member_names.dart';
import '../../utils/zzz_characters.dart';
import '../shell/keycap.dart';
import 'character_tile.dart';

/// One option of a [MemberStepBox]: the value a pick answers, its word and its face.
typedef MemberStepOption<T> = ({T value, String label, Widget face});

/// A picker's member step, set under its search: [title] over a row of [options] as pills, the one equal to
/// [picked] in the chip's picked look, on the board's inset ground (`docs/agent-members.md` §9). Browse's character
/// picker and the install picker both show it while the agent they hold has members.
///
/// The step takes the keyboard as one stop: ← and → move the hot option, starting on the pick, and Enter or Space
/// picks it; while it has the keyboard its border takes the accent and its hint shows.
class MemberStepBox<T> extends StatefulWidget {
  const MemberStepBox({
    super.key,
    required this.title,
    required this.options,
    required this.picked,
    required this.onPick,
    this.focusNode,
    this.margin = EdgeInsets.zero,
    this.compact = false,
  });

  final String title;
  final List<MemberStepOption<T>> options;
  final T picked;
  final ValueChanged<T> onPick;
  final FocusNode? focusNode;
  final EdgeInsetsGeometry margin;

  /// Tighter padding and smaller pills, for the install picker's narrow popover; Browse's step keeps the board's.
  final bool compact;

  /// The whole agent's option, with the group mark, then each member's with their tile, in [agent]'s order. [whole]
  /// is the whole agent's value; [member] gives a member's, or null to leave the member out. [compact] sizes the
  /// tiles for a [MemberStepBox.compact] box.
  static List<MemberStepOption<T>> agentOptions<T>(
    BuildContext context,
    CharacterData agent, {
    required T whole,
    required T? Function(CharacterMember member) member,
    bool compact = false,
  }) {
    final initials = ZenithType.of(context).initialsSmall;
    final faceSize = _measures(compact).faceSize;
    Widget tile({CharacterMember? member, IconData? icon}) => CharacterTile(
      groupId: agent.id,
      member: member,
      icon: icon,
      size: faceSize,
      radius: faceSize / 2,
      initialsStyle: initials,
    );
    return [
      (value: whole, label: wholeAgentLabel(context.loc, agent.members.length), face: tile(icon: Icons.group_rounded)),
      for (final m in agent.members)
        if (member(m) case final value?) (value: value, label: m.name, face: tile(member: m)),
    ];
  }

  @override
  State<MemberStepBox<T>> createState() => _MemberStepBoxState<T>();
}

/// A step's measures: the box's padding, the gap under its title, the gap between its pills, and a pill's height,
/// face, padding and the gap between its face and its word.
typedef _Measures = ({
  EdgeInsets padding,
  double titleGap,
  double pillGap,
  double pillHeight,
  double faceSize,
  EdgeInsets pillPadding,
  double faceGap,
});

/// The board's measures, which Browse's step keeps.
const _Measures _boardMeasures = (
  padding: EdgeInsets.fromLTRB(12, 10, 12, 12),
  titleGap: 8,
  pillGap: 6,
  pillHeight: 32,
  faceSize: 22,
  pillPadding: EdgeInsets.fromLTRB(5, 0, 12, 0),
  faceGap: 7,
);

/// The tighter measures of a [MemberStepBox.compact] box.
const _Measures _compactMeasures = (
  padding: EdgeInsets.fromLTRB(10, 6, 10, 8),
  titleGap: 4,
  pillGap: 5,
  pillHeight: 26,
  faceSize: 18,
  pillPadding: EdgeInsets.fromLTRB(4, 0, 10, 0),
  faceGap: 5,
);

_Measures _measures(bool compact) => compact ? _compactMeasures : _boardMeasures;

/// Between the parts of the step's hint, the board's `.hint` gap.
const double _hintGap = 6;

/// A translated [sentence] as a row of its parts [_hintGap] apart, as the board lays out its hint: each `{name}` in
/// [parts] as its widget, and the words between them trimmed, in [style].
Widget _hintRow(String sentence, Map<String, Widget> parts, TextStyle style) => Row(
  mainAxisSize: MainAxisSize.min,
  spacing: _hintGap,
  children: [
    for (final span in placeholderSentence(sentence, {
      for (final MapEntry(:key, :value) in parts.entries) key: WidgetSpan(child: value),
    }))
      if (span is WidgetSpan)
        span.child
      else if ((span as TextSpan).text!.trim() case final words when words.isNotEmpty)
        Text(words, maxLines: 1, style: style),
  ],
);

class _MemberStepBoxState<T> extends State<MemberStepBox<T>> {
  FocusNode? _ownFocus;
  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode(debugLabel: 'member step'));

  bool _focused = false;

  /// The option ← and → have moved to, as an index into the options; null starts on the pick.
  int? _hot;

  @override
  void didUpdateWidget(MemberStepBox<T> old) {
    super.didUpdateWidget(old);
    if (old.picked != widget.picked ||
        old.title != widget.title ||
        !listEquals([for (final o in old.options) o.label], [for (final o in widget.options) o.label])) {
      _hot = null;
    }
  }

  @override
  void dispose() {
    _ownFocus?.dispose();
    super.dispose();
  }

  /// ← and → move the hot option round the options, which starts on [picked]; Enter or Space picks it. Reads [_hot]
  /// rather than a build's copy, since several keys can land before the next build.
  KeyEventResult _onKey(KeyEvent event, int picked) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final options = widget.options;
    final key = event.logicalKey;
    final hot = (_hot ?? picked).clamp(0, options.length - 1);
    if (key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.arrowLeft) {
      final step = key == LogicalKeyboardKey.arrowRight ? 1 : -1;
      setState(() => _hot = (hot + step) % options.length);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter || key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) widget.onPick(options[hot].value);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final options = widget.options;
    final picked = math.max(0, options.indexWhere((o) => o.value == widget.picked));
    final hot = (_hot ?? picked).clamp(0, options.length - 1);
    final measures = _measures(widget.compact);

    final hint = _hintRow(
      loc.t('marketplace.picker_members_hint'),
      {
        'arrows': const Row(mainAxisSize: MainAxisSize.min, spacing: _hintGap, children: [Keycap('←'), Keycap('→')]),
        // The board sets the Enter key a step further from the word before it.
        'enter': const Padding(padding: EdgeInsets.only(left: 4), child: Keycap('Enter')),
      },
      textTheme.labelSmall!.copyWith(color: palette.text3, fontWeight: FontWeight.w400, letterSpacing: 0),
    );

    return Focus(
      focusNode: _focus,
      onFocusChange: (focused) => setState(() => _focused = focused),
      onKeyEvent: (_, event) => _onKey(event, picked),
      child: Semantics(
        container: true,
        role: ui.SemanticsRole.radioGroup,
        label: widget.title,
        child: Container(
          margin: widget.margin,
          padding: measures.padding,
          decoration: BoxDecoration(
            color: palette.inset,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _focused ? palette.accent : Color.lerp(palette.insetLine, palette.accent, 0.3)!),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: measures.titleGap,
            children: [
              SizedBox(
                height: 20,
                child: Row(
                  spacing: 12,
                  children: [
                    Expanded(
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelMedium!.copyWith(color: palette.text3),
                      ),
                    ),
                    if (_focused) hint,
                  ],
                ),
              ),
              Wrap(
                spacing: measures.pillGap,
                runSpacing: measures.pillGap,
                children: [
                  for (var i = 0; i < options.length; i++)
                    _MemberOption(
                      label: options[i].label,
                      face: options[i].face,
                      compact: widget.compact,
                      selected: i == picked,
                      hot: _focused && i == hot,
                      onPressed: () => widget.onPick(options[i].value),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One option of [MemberStepBox]: a 32px pill with a round face and a name, 26px and in smaller type when [compact],
/// in the chip's picked look when it is the pick, and ringed in the accent while the keyboard is on it.
class _MemberOption extends StatefulWidget {
  const _MemberOption({
    required this.label,
    required this.face,
    required this.compact,
    required this.selected,
    required this.hot,
    required this.onPressed,
  });

  final String label;
  final Widget face;
  final bool compact;
  final bool selected;
  final bool hot;
  final VoidCallback onPressed;

  @override
  State<_MemberOption> createState() => _MemberOptionState();
}

class _MemberOptionState extends State<_MemberOption> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final selected = widget.selected;
    final measures = _measures(widget.compact);
    // The compact pill's word is a step smaller, at the board pill's weight.
    final style = widget.compact
        ? text.labelSmall!.copyWith(fontWeight: FontWeight.w500, letterSpacing: 0)
        : text.labelMedium!;
    const pill = BorderRadius.all(Radius.circular(999));
    final pillBox = Container(
      height: measures.pillHeight,
      padding: measures.pillPadding,
      decoration: BoxDecoration(
        color: selected ? palette.selected.background : palette.chip,
        borderRadius: pill,
        border: Border.all(
          color: selected ? palette.selected.border! : (_hovered ? palette.edge : palette.line),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: measures.faceGap,
        children: [
          ClipOval(child: SizedBox.square(dimension: measures.faceSize, child: widget.face)),
          Text(
            widget.label,
            maxLines: 1,
            style: style.copyWith(
              color: selected ? palette.selected.foreground : (_hovered ? palette.text : palette.textProse),
            ),
          ),
        ],
      ),
    );

    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      selected: selected,
      button: true,
      label: widget.label,
      excludeSemantics: true,
      onTap: widget.onPressed,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          // The ring 2px outside the pill, as an outline with an offset.
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              pillBox,
              if (widget.hot)
                Positioned(
                  left: -4,
                  top: -4,
                  right: -4,
                  bottom: -4,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: pill,
                        border: Border.all(color: palette.accent, width: 2),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
