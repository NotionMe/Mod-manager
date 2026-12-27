import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../utils/zzz_characters.dart';
import '../components/character_tile.dart';
import '../components/zenith_controls.dart';
import '../components/zenith_switch.dart';
import 'first_run_frame.dart';

/// The demo's example mods: the key of its name, and the character it is for.
const List<(String, String)> _demoMods = [
  ('first_run.welcome.mod_maid', 'ellen'),
  ('first_run.welcome.mod_office', 'jane'),
  ('first_run.welcome.mod_kimono', 'miyabi'),
];

/// "Also in Zenith": each card's icon, and the keys of its title and sentence.
const List<(IconData, String, String)> _features = [
  (Icons.explore_outlined, 'first_run.welcome.browse_title', 'first_run.welcome.browse'),
  (Icons.sync_rounded, 'first_run.welcome.updates_title', 'first_run.welcome.updates'),
  (Icons.download_rounded, 'first_run.welcome.drop_title', 'first_run.welcome.drop'),
  (Icons.layers_outlined, 'first_run.welcome.patches_title', 'first_run.welcome.patches'),
  (Icons.extension_outlined, 'first_run.welcome.addons_title', 'first_run.welcome.addons'),
  (Icons.search_rounded, 'first_run.welcome.palette_title', 'first_run.welcome.palette'),
];

/// Step 1, the `OnboardingIntro` board: a live demo of what a switch does, then what else the app does
/// (`docs/first-run.md` §2). The demo reads and writes nothing. Back returns to the opening screen.
class WelcomeStep extends StatefulWidget {
  const WelcomeStep({super.key, required this.total, required this.onBack, required this.onContinue});

  final int total;
  final VoidCallback onBack;
  final VoidCallback onContinue;

  @override
  State<WelcomeStep> createState() => _WelcomeStepState();
}

class _WelcomeStepState extends State<WelcomeStep> {
  final List<bool> _on = [true, false, true];

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final count = _on.where((on) => on).length;
    final caption = switch (count) {
      0 => loc.t('first_run.welcome.all_off'),
      3 => loc.t('first_run.welcome.all_on'),
      _ => loc.t('first_run.welcome.some_on', params: {'count': '$count'}),
    };
    return FirstRunPage(
      step: 1,
      total: widget.total,
      title: loc.t('first_run.welcome.title'),
      lead: loc.t('first_run.welcome.lead'),
      compact: true,
      padding: const EdgeInsets.fromLTRB(64, 36, 64, 28),
      width: 680,
      gap: 18,
      footerGap: 22,
      body: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: LayoutBuilder(
                builder: (context, constraints) => _DemoRow(
                  narrow: constraints.maxWidth < _demoNarrow,
                  source: _ColumnLabel(icon: Icons.folder_outlined, label: loc.t('first_run.welcome.library_label')),
                  wire: const SizedBox.shrink(),
                  target: _ColumnLabel(icon: Icons.link_rounded, label: loc.t('first_run.welcome.game_label')),
                ),
              ),
            ),
            for (var i = 0; i < _demoMods.length; i++)
              _DemoMod(
                name: loc.t(_demoMods[i].$1),
                characterId: _demoMods[i].$2,
                on: _on[i],
                onChanged: (value) => setState(() => _on[i] = value),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Semantics(
                liveRegion: true,
                child: Text(caption, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text3)),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Semantics(
                header: true,
                child: Text(
                  loc.t('first_run.welcome.also').toUpperCase(),
                  style: ZenithType.of(context).caps.copyWith(color: palette.text3),
                ),
              ),
              const _FeatureGrid(),
            ],
          ),
        ),
      ],
      footer: FirstRunFooter(
        onBack: widget.onBack,
        continueLabel: loc.t('first_run.welcome.set_it_up'),
        onContinue: widget.onContinue,
      ),
    );
  }
}

/// The six feature cards, three to a row, or two or one when the page is narrow, every card in a row as tall as the
/// tallest.
class _FeatureGrid extends StatelessWidget {
  const _FeatureGrid();

  static const double _gap = 10;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth >= 560 ? 3 : (constraints.maxWidth >= 360 ? 2 : 1);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: _gap,
        children: [
          for (var start = 0; start < _features.length; start += columns)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: _gap,
                children: [
                  for (var i = start; i < start + columns; i++)
                    Expanded(child: i < _features.length ? FeatureCard(feature: _features[i]) : const SizedBox()),
                ],
              ),
            ),
        ],
      );
    },
  );
}

/// One of "Also in Zenith": an icon on a tile tinted with the accent, a title and a sentence.
class FeatureCard extends StatelessWidget {
  const FeatureCard({super.key, required this.feature});

  final (IconData, String, String) feature;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final (icon, title, sentence) = feature;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.featureCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Container(
            width: 30,
            height: 30,
            margin: const EdgeInsets.only(bottom: 4),
            decoration: BoxDecoration(
              color: Color.lerp(palette.featureIcon, palette.accent, .14),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 16, color: palette.accent),
          ),
          Text(loc.t(title), style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.text)),
          Text(loc.t(sentence), style: text.bodySmall?.copyWith(height: 1.45, color: palette.text3)),
        ],
      ),
    );
  }
}

/// The width under which the demo's wire is shorter and its cards leave out the portraits, so the mods' names keep room.
const double _demoNarrow = 480;

/// The demo's three columns: the library card, the 72px wire between (36px when narrow), and what the game loads.
class _DemoRow extends StatelessWidget {
  const _DemoRow({required this.source, required this.wire, required this.target, this.narrow = false});

  final Widget source;
  final Widget wire;
  final Widget target;
  final bool narrow;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: source),
      SizedBox(width: narrow ? 36 : 72, child: wire),
      Expanded(child: target),
    ],
  );
}

class _ColumnLabel extends StatelessWidget {
  const _ColumnLabel({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final color = ZenithPalette.of(context).text3;
    return Row(
      spacing: 6,
      children: [
        Icon(icon, size: 14, color: color),
        Flexible(child: Text(label.toUpperCase(), style: ZenithType.of(context).caps.copyWith(color: color))),
      ],
    );
  }
}

/// One example mod: its card with a switch, the wire, and the link the game loads or the empty place it skips.
class _DemoMod extends StatelessWidget {
  const _DemoMod({required this.name, required this.characterId, required this.on, required this.onChanged});

  final String name;
  final String characterId;
  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) => _build(context, narrow: constraints.maxWidth < _demoNarrow));

  Widget _build(BuildContext context, {required bool narrow}) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final mono = ZenithType.of(context).monoSmall;
    final onBorder = Color.lerp(palette.line, palette.accent, .45)!;
    final title = text.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.text);

    final source = Container(
      height: 54,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: on ? onBorder : palette.line),
      ),
      child: Row(
        spacing: 12,
        children: [
          if (!narrow) CharacterTile(groupId: characterId, size: 34, radius: 9),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: title),
                Text(
                  characterById(characterId)?.fullName ?? characterId,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(color: palette.text3),
                ),
              ],
            ),
          ),
          ZenithSwitch(
            value: on,
            semanticLabel: loc.t(on ? 'first_run.welcome.turn_off' : 'first_run.welcome.turn_on', params: {'mod': name}),
            onChanged: onChanged,
          ),
        ],
      ),
    );

    final Widget target;
    if (on) {
      target = Container(
        height: 54,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: pickedRowFill(palette, palette.card),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: onBorder),
        ),
        child: Row(
          spacing: 10,
          children: [
            Icon(Icons.link_rounded, size: 16, color: palette.accent),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: title),
                  Text(
                    loc.t('first_run.welcome.link'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: mono.copyWith(color: palette.text3, height: 1.45),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    } else {
      target = DashedBox.outline(
        color: palette.line,
        child: Container(
          height: 54,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.centerLeft,
          child: Text(
            loc.t('first_run.welcome.skipped'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: text.bodySmall?.copyWith(color: palette.faint),
          ),
        ),
      );
    }

    return _DemoRow(source: source, wire: DemoWire(on: on), target: target, narrow: narrow);
  }
}

/// The wire between a demo mod and what the game loads: a dashed accent line flowing toward the game while [on], a
/// grey one while off, with a dot at each end. Still with reduced motion.
class DemoWire extends StatefulWidget {
  const DemoWire({super.key, required this.on});

  final bool on;

  @override
  State<DemoWire> createState() => _DemoWireState();
}

class _DemoWireState extends State<DemoWire> with SingleTickerProviderStateMixin {
  late final AnimationController _flow = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _follow();
  }

  @override
  void didUpdateWidget(DemoWire oldWidget) {
    super.didUpdateWidget(oldWidget);
    _follow();
  }

  void _follow() {
    final moving = widget.on && !MediaQuery.disableAnimationsOf(context);
    if (moving && !_flow.isAnimating) {
      _flow.repeat();
    } else if (!moving && _flow.isAnimating) {
      _flow.stop();
    }
  }

  @override
  void dispose() {
    _flow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return CustomPaint(
      size: const Size(72, 54),
      painter: DemoWirePainter(
        on: widget.on,
        flow: _flow,
        line: widget.on ? palette.accent : palette.hover,
        dot: widget.on ? palette.accent : palette.line,
      ),
    );
  }
}

/// Paints [DemoWire]: a 2px line from 6px in on each side, dashed 7 on and 4 off while [on], moved along by [flow].
class DemoWirePainter extends CustomPainter {
  DemoWirePainter({required this.on, required this.flow, required this.line, required this.dot}) : super(repaint: flow);

  final bool on;
  final Animation<double> flow;
  final Color line;
  final Color dot;

  static const double _inset = 6;
  static const double _dash = 7;
  static const double _gap = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final start = _inset;
    final end = size.width - _inset;
    final stroke = Paint()
      ..color = line
      ..strokeWidth = 2;
    if (on) {
      canvas.save();
      canvas.clipRect(Rect.fromLTRB(start, y - 1, end, y + 1));
      const period = _dash + _gap;
      // The board moves its pattern 22px, two periods, every 0.7 s.
      final shift = flow.value * period * 2 % period;
      for (var x = start - period + shift; x < end; x += period) {
        canvas.drawRect(Rect.fromLTWH(x, y - 1, _dash, 2), stroke);
      }
      canvas.restore();
    } else {
      canvas.drawRect(Rect.fromLTRB(start, y - 1, end, y + 1), stroke);
    }
    final fill = Paint()..color = dot;
    if (on) {
      final glow = Paint()
        ..color = dot
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
      canvas.drawCircle(Offset(start, y), 4, glow);
      canvas.drawCircle(Offset(end, y), 4, glow);
    }
    canvas.drawCircle(Offset(start, y), 4, fill);
    canvas.drawCircle(Offset(end, y), 4, fill);
  }

  @override
  bool shouldRepaint(DemoWirePainter old) => old.on != on || old.line != line || old.dot != dot;
}
