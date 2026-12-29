import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/button_feedback.dart';
import '../../core/button_working.dart';
import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../services/api_service.dart' show OutsideDevSandbox;
import '../components/detailed_logo.dart';
import '../components/zenith_controls.dart';
import '../shell/keycap.dart' show placeholderSentence;

/// The steps of first run, in order. Set up launching is there only where the game is started through Wine
/// (`docs/first-run.md` §1).
enum FirstRunStep {
  welcome('first_run.steps.welcome'),
  findZzmi('first_run.steps.find_zzmi'),
  launching('first_run.steps.launching'),
  library('first_run.steps.library'),
  bringIn('first_run.steps.bring_in');

  const FirstRunStep(this.labelKey);

  final String labelKey;

  /// The steps on a platform, Set up launching only with [launchesThroughWine].
  static List<FirstRunStep> stepsFor({required bool launchesThroughWine}) => [
    for (final step in values)
      if (step != launching || launchesThroughWine) step,
  ];
}

/// The window's width below which the left panel is hidden and the step takes the whole width.
const double firstRunPanelBreakpoint = 900;

/// First run's two halves, as the `Onboarding` boards draw them: the panel with the logo and the step list on the
/// left, and [child], the current step's page, on the right. The panel and the page share the width as the boards'
/// flex does, 420 and 520 px growing 1 to 1.3.
class FirstRunFrame extends StatelessWidget {
  const FirstRunFrame({
    super.key,
    required this.steps,
    required this.current,
    required this.child,
    this.finished = false,
  });

  final List<FirstRunStep> steps;
  final FirstRunStep current;
  final Widget child;

  /// Ticks every step, the current one included, once the setup is done.
  final bool finished;

  static const double _panelBasis = 420;
  static const double _pageBasis = 520;
  static const double _panelGrow = 1;
  static const double _pageGrow = 1.3;

  /// The panel's width in a window [width] wide.
  static double panelWidth(double width) {
    final extra = width - _panelBasis - _pageBasis;
    if (extra >= 0) return _panelBasis + extra * _panelGrow / (_panelGrow + _pageGrow);
    return _panelBasis + extra * _panelBasis / (_panelBasis + _pageBasis);
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return ColoredBox(
      color: palette.ground,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < firstRunPanelBreakpoint) return child;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: panelWidth(constraints.maxWidth),
                child: _SetupPanel(steps: steps, current: current, finished: finished),
              ),
              Expanded(child: child),
            ],
          );
        },
      ),
    );
  }
}

class _SetupPanel extends StatelessWidget {
  const _SetupPanel({required this.steps, required this.current, required this.finished});

  final List<FirstRunStep> steps;
  final FirstRunStep current;
  final bool finished;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final loc = context.loc;
    // The first step's panel is the `OnboardingIntro` board's: a smaller logo and title, and three facts.
    final intro = current == FirstRunStep.welcome;
    final title = loc.t('first_run.panel.title').toUpperCase();
    final Widget top;
    if (intro) {
      top = ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 6),
              child: DetailedLogo(size: 96, drop: 18, blur: 40),
            ),
            Text(title, style: ZenithType.of(context).introTitle.copyWith(color: palette.text)),
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (big, line) in const [
                    ('first_run.welcome.fact_copied_title', 'first_run.welcome.fact_copied'),
                    ('first_run.welcome.fact_squad_title', 'first_run.welcome.fact_squad'),
                    ('first_run.welcome.fact_lock_in_title', 'first_run.welcome.fact_lock_in'),
                  ])
                    _PanelFact(big: loc.t(big), line: loc.t(line)),
                ],
              ),
            ),
          ],
        ),
      );
    } else {
      top = ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 18,
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: DetailedLogo(size: 132, drop: 18, blur: 40),
            ),
            Text(title, style: text.displayLarge?.copyWith(color: palette.text)),
            Text(
              loc.t('first_run.panel.body'),
              style: text.bodyLarge?.copyWith(color: palette.text2, height: 1.6),
            ),
          ],
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(right: BorderSide(color: palette.divider)),
      ),
      child: DottedGround(
        ground: ElementGround(palette.panel, palette.rowSelected, palette.outline),
        spacing: 12,
        child: AtLeastViewport(
          padding: intro ? const EdgeInsets.fromLTRB(56, 60, 56, 52) : const EdgeInsets.fromLTRB(56, 72, 56, 56),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: intro ? 36 : 40,
            children: [
              top,
              _StepList(steps: steps, current: current, finished: finished),
            ],
          ),
        ),
      ),
    );
  }
}

/// One of the first step's facts: a large accent line over a sentence, under a hairline.
class _PanelFact extends StatelessWidget {
  const _PanelFact({required this.big, required this.line});

  final String big;
  final String line;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: palette.divider))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(big, style: ZenithType.of(context).panelTitle.copyWith(height: 1.45, color: palette.accent)),
          Text(line, style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.5, color: palette.text2)),
        ],
      ),
    );
  }
}

/// The steps, numbered without gaps, a tick on those behind the current one. Not pressable: Back is the way back.
class _StepList extends StatelessWidget {
  const _StepList({required this.steps, required this.current, required this.finished});

  final List<FirstRunStep> steps;
  final FirstRunStep current;
  final bool finished;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final at = finished ? steps.length : steps.indexOf(current);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 14,
      children: [
        for (var i = 0; i < steps.length; i++)
          Semantics(
            selected: i == at,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 14,
              children: [
                _StepNumber(number: i + 1, done: i < at, current: i == at),
                Text(
                  context.loc.t(steps[i].labelKey),
                  style: text.bodyMedium?.copyWith(
                    color: i == at ? palette.text : (i < at ? palette.text2 : palette.text3),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The 28px box of a step: its number, filled with the accent on the current step, a tick in the accent once done.
class _StepNumber extends StatelessWidget {
  const _StepNumber({required this.number, required this.done, required this.current});

  final int number;
  final bool done;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final mono = ZenithType.of(context).mono;
    return Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: current ? palette.accent : (done ? palette.raised : null),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: current ? palette.accent : palette.fieldBorder),
      ),
      child: done
          ? Icon(Icons.check_rounded, size: 14, color: palette.accent)
          : Text(
              '$number',
              style: mono.copyWith(
                height: 1,
                color: current ? palette.onAccent : palette.text3,
                fontWeight: current ? FontWeight.w600 : null,
              ),
            ),
    );
  }
}

/// The right side of a step: "STEP n OF total", the heading, the sentence under it, the step's [body], and the
/// [footer] under a hairline. The content is centred in the height and 620px wide at most, as the boards draw it.
/// [compact] is Set up launching's tighter spacing, which fits its five rows in the board's 900px. [top] and [gap]
/// are a board's own padding above the content and space between its parts. A null [step] leaves the "STEP n OF"
/// line out, and [above] sits over the heading, which [large] sets a size up, as All set draws it. [padding] and
/// [width] replace the page's own, and [footerGap] puts space above the footer's hairline, for a board that draws
/// them otherwise.
class FirstRunPage extends StatelessWidget {
  const FirstRunPage({
    super.key,
    required this.step,
    required this.total,
    required this.title,
    required this.body,
    required this.footer,
    this.lead,
    this.leadSpans = const {},
    this.compact = false,
    this.top,
    this.gap,
    this.above,
    this.large = false,
    this.padding,
    this.width = 620,
    this.footerGap = 0,
  });

  final int? step;
  final int total;
  final String title;
  final String? lead;

  /// What goes where [lead] has a `{name}`, such as a link.
  final Map<String, InlineSpan> leadSpans;
  final List<Widget> body;
  final Widget footer;
  final bool compact;
  final double? top;
  final double? gap;
  final Widget? above;
  final bool large;
  final EdgeInsets? padding;
  final double width;
  final double footerGap;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final own = padding ??
        (compact ? const EdgeInsets.fromLTRB(64, 32, 64, 32) : const EdgeInsets.fromLTRB(64, 56, 64, 40));
    return Padding(
      padding: top == null ? own : own.copyWith(top: top),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = math.min(this.width, constraints.maxWidth);
          final heading = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              if (step != null)
                Text(
                  context.loc.t('first_run.step_of', params: {'current': '$step', 'total': '$total'}),
                  style: ZenithType.of(context).mono.copyWith(color: palette.text3),
                ),
              Semantics(
                header: true,
                child: Text(
                  title,
                  // The board's heading keeps the page's 1.45 line.
                  style: (large ? text.displayMedium : text.displaySmall)
                      ?.copyWith(fontWeight: FontWeight.w700, height: 1.45, color: palette.text),
                ),
              ),
              if (lead != null)
                Text.rich(
                  TextSpan(children: placeholderSentence(lead!, leadSpans)),
                  style: firstRunLeadStyle(context),
                ),
            ],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: AtLeastViewport(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: width,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: gap ?? (compact ? 18 : 22),
                          children: [?above, heading, ...body],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(height: footerGap),
              Container(
                width: width,
                padding: EdgeInsets.only(top: compact ? 22 : 24),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: palette.divider)),
                ),
                child: footer,
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The frame of a radio card on a step (the boards' `.opt`): 16px by 18px inside, its border and ground leaning to
/// the accent while [selected], and red while [refused] (the library board's `.opt.bad`). A screen reader reads it as
/// one radio, or one button with [button], named [semanticsLabel].
///
/// Not `ChoiceCard`: a step's card holds lines of its own under the title, such as a path in mono and ticked facts,
/// and has the refused look.
class FirstRunOption extends StatelessWidget {
  const FirstRunOption({
    super.key,
    required this.selected,
    required this.onTap,
    required this.semanticsLabel,
    required this.child,
    this.refused = false,
    this.button = false,
  });

  final bool selected;
  final bool refused;
  final bool button;
  final VoidCallback onTap;
  final String semanticsLabel;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final Color fill;
    final Color border;
    if (refused) {
      fill = palette.refused.background;
      border = palette.refused.border!;
    } else if (selected) {
      fill = pickedCardFill(palette, palette.card);
      border = pickedFileBorder(palette);
    } else {
      fill = palette.card;
      border = palette.line;
    }
    // A node of its own, or the group's label and every card's merge into one.
    return Semantics(
      container: true,
      inMutuallyExclusiveGroup: !button,
      checked: button ? null : selected,
      button: button,
      label: semanticsLabel,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: fill,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: palette.rowHover,
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16), child: child),
        ),
      ),
    );
  }
}

/// The last card of a list of folders: a folder icon and [label], which opens the folder picker.
class ChooseFolderCard extends StatelessWidget {
  const ChooseFolderCard({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return FirstRunOption(
      selected: false,
      button: true,
      semanticsLabel: label,
      onTap: onTap,
      child: Row(
        spacing: 14,
        children: [
          Icon(Icons.folder_outlined, size: 16, color: palette.text2),
          Expanded(
            child: Text(label, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: palette.textProse)),
          ),
        ],
      ),
    );
  }
}

/// Why a folder picked on a step was refused, in the red of the library step's other errors.
class OutsideSandboxText extends StatelessWidget {
  const OutsideSandboxText(this.refusal, {super.key});

  final OutsideDevSandbox refusal;

  @override
  Widget build(BuildContext context) {
    return Text(
      context.loc.t(refusal.bodyKey, params: refusal.bodyParams),
      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: ZenithPalette.of(context).redText),
    );
  }
}

/// The sentence under a step's heading.
TextStyle? firstRunLeadStyle(BuildContext context) =>
    Theme.of(context).textTheme.bodyLarge?.copyWith(color: ZenithPalette.of(context).text2);

/// The grey 12px line of a step's notes.
TextStyle? firstRunNoteStyle(BuildContext context) =>
    Theme.of(context).textTheme.bodySmall?.copyWith(color: ZenithPalette.of(context).text3);

/// A spinner and a grey [label], while a step looks for something.
class FirstRunWorking extends StatelessWidget {
  const FirstRunWorking(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      spacing: 10,
      children: [
        SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 2, color: ZenithPalette.of(context).accent),
        ),
        Flexible(child: Text(label, style: firstRunNoteStyle(context))),
      ],
    );
  }
}

/// [child] at least as tall as the space it is given, so its column can centre or spread its children, and scrolling
/// once it is taller.
class AtLeastViewport extends StatelessWidget {
  const AtLeastViewport({super.key, required this.child, this.padding = EdgeInsets.zero});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      padding: padding,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: math.max(0, constraints.maxHeight - padding.vertical)),
        child: child,
      ),
    ),
  );
}

/// The boards' 40px footer button, over whichever button it styles.
ButtonStyle firstRunButtonStyle() => ButtonStyle(
  minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
  padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 18)),
  shape: pressShape(RoundedRectangleBorder(borderRadius: BorderRadius.circular(9))),
);

/// A step's footer: Back on the left, and on the right [skip] when the step has one and the primary button, which
/// waits while [onContinue] is null. A null [onBack] leaves Back out. [primaryIcon] false drops the primary button's
/// chevron, as "Bringing in…" has none. With
/// [waits], the primary button runs [onWork], an action that waits on disk, and shows it working.
class FirstRunFooter extends StatelessWidget {
  const FirstRunFooter({
    super.key,
    required this.onBack,
    required this.onContinue,
    this.waits = false,
    this.onWork,
    this.continueLabel,
    this.skip,
    this.primaryIcon = true,
  });

  final VoidCallback? onBack;
  final VoidCallback? onContinue;
  final bool waits;
  final WorkingCallback? onWork;

  /// The primary button's words, Continue by default.
  final String? continueLabel;

  final Widget? skip;
  final bool primaryIcon;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final style = firstRunButtonStyle();
    final label = Text(continueLabel ?? loc.t('first_run.continue'));
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        if (onBack != null)
          TextButton.icon(
            style: style,
            onPressed: onBack,
            icon: const Icon(Icons.chevron_left_rounded),
            label: Text(loc.t('first_run.back')),
          ),
        // Skip drops above the primary button rather than squeezing it when the two don't fit.
        Expanded(
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              ?skip,
              if (waits)
                WorkingAction(
                  onPressed: onWork,
                  builder: (context, onPressed) => FilledButton.icon(
                    style: style,
                    onPressed: onPressed,
                    iconAlignment: IconAlignment.end,
                    icon: const WorkingIcon(Icon(Icons.chevron_right_rounded)),
                    label: label,
                  ),
                )
              else if (primaryIcon)
                FilledButton.icon(
                  style: style,
                  onPressed: onContinue,
                  iconAlignment: IconAlignment.end,
                  icon: const Icon(Icons.chevron_right_rounded),
                  label: label,
                )
              else
                FilledButton(style: style, onPressed: onContinue, child: label),
            ],
          ),
        ),
      ],
    );
  }
}
