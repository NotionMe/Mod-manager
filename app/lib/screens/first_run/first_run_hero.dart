import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:material_ui/material_ui.dart';

import '../../core/button_feedback.dart';
import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../components/character_tile.dart';
import '../components/detailed_logo.dart';
import '../components/settings/settings_widgets.dart';
import '../components/zenith_controls.dart';
import 'first_run_frame.dart';

/// The languages first run offers, each by the key that names it in itself.
const Map<String, String> firstRunLanguages = {'en': 'language_names.en', 'uk': 'language_names.uk'};

/// The fan of agents along the bottom, left to right: who, the card's turn in degrees, and how far down it sits.
const List<(String, double, double)> _fan = [
  ('anby', -9, 26),
  ('nicole', -6, 10),
  ('burnice', -3, 0),
  ('ellen', 0, -6),
  ('jane', 3, 0),
  ('miyabi', 6, 10),
  ('yanagi', 9, 26),
];

/// The board's `cubic-bezier(.34,1.56,.64,1)`, which overshoots and springs back: the cards' deal, and Get started's
/// lift and press.
const Curve _spring = Cubic(0.34, 1.56, 0.64, 1);

/// The screen first run opens on, the `OnboardingWelcome` board: the logo, ZENITH, the tagline, Get started and a fan
/// of agents, with the language select in a bar along the bottom (`docs/first-run.md` §2). It comes before the steps
/// and is not one of them. A language picked here applies at once; it is saved with the rest of the setup.
class FirstRunHero extends StatelessWidget {
  const FirstRunHero({
    super.key,
    required this.total,
    required this.language,
    required this.onLanguage,
    required this.onStart,
    this.dealIn = true,
  });

  /// How many steps follow.
  final int total;
  final String language;
  final ValueChanged<String> onLanguage;
  final VoidCallback onStart;

  /// Whether the cards deal in, or are in place from the start.
  final bool dealIn;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final type = ZenithType.of(context);

    final content = Column(
      spacing: 20,
      children: [
        const DetailedLogo(size: 120, drop: 18, blur: 40),
        Semantics(
          header: true,
          child: Text(loc.t('app.wordmark'), textAlign: TextAlign.center, style: type.heroTitle.copyWith(color: palette.text)),
        ),
        Text(
          loc.t('first_run.hero.tagline').toUpperCase(),
          textAlign: TextAlign.center,
          style: type.heroTagline.copyWith(color: palette.accent),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Text(
            loc.t('first_run.hero.sentence'),
            textAlign: TextAlign.center,
            style: type.heroLead.copyWith(color: palette.text2),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(
            spacing: 12,
            children: [
              _GetStarted(label: loc.t('first_run.hero.get_started'), onPressed: onStart),
              Text(
                loc.plural('first_run.hero.steps', total, params: {'count': '$total'}).toUpperCase(),
                textAlign: TextAlign.center,
                style: type.mono.copyWith(color: palette.text3),
              ),
            ],
          ),
        ),
      ],
    );

    return ColoredBox(
      color: palette.ground,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ClipRect(
              child: DottedGround(
                ground: ElementGround(palette.panel, palette.rowSelected, palette.outline),
                spacing: 12,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _Glow(color: palette.accent),
                    AtLeastViewport(
                      padding: const EdgeInsets.fromLTRB(56, 84, 56, 0),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          content,
                          Padding(padding: const EdgeInsets.only(top: 24), child: _Fan(dealIn: dealIn)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Container(
            height: 76,
            padding: const EdgeInsets.symmetric(horizontal: 32),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(
              color: palette.ground,
              border: Border(top: BorderSide(color: palette.divider)),
            ),
            child: SettingsSelect<String>(
              value: language,
              semanticLabel: loc.t('first_run.hero.language'),
              minWidth: 0,
              leading: Icons.language_rounded,
              options: [for (final MapEntry(key: code, value: name) in firstRunLanguages.entries) (code, loc.t(name))],
              onChanged: onLanguage,
            ),
          ),
        ],
      ),
    );
  }
}

/// The corner radius of the boards' large primary button.
const double _radius = 11;

/// The boards' large primary button: 48px high, 26px in on each side, its words at 14px.
ButtonStyle firstRunLargeButtonStyle(BuildContext context) => ButtonStyle(
  minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
  padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 26)),
  textStyle: WidgetStatePropertyAll(Theme.of(context).textTheme.titleSmall),
  shape: pressShape(RoundedRectangleBorder(borderRadius: BorderRadius.circular(_radius))),
);

/// A number moving as a CSS transition does: a new target starts from wherever the value is, with the curve applied
/// to the progress, so a hover left halfway returns from where it got to.
class _Eased extends ChangeNotifier {
  _Eased(TickerProvider vsync) : _run = AnimationController(vsync: vsync, value: 1) {
    _run.addListener(notifyListeners);
  }

  final AnimationController _run;
  double _from = 0;
  double _to = 0;
  Curve _curve = Curves.linear;

  double get value => _from + (_to - _from) * _curve.transform(_run.value);

  /// Heads for [target] over [duration] on [curve]; a zero duration jumps there.
  void to(double target, Duration duration, Curve curve) {
    if (target == _to) return;
    _from = value;
    _to = target;
    _curve = curve;
    if (duration == Duration.zero) {
      _run.value = 1;
      notifyListeners();
    } else {
      _run.duration = duration;
      _run.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }
}

/// [shadow] grown from nothing by [t], as CSS grows a shadow from `none`: its colour, offset and blur all from zero.
BoxShadow _grown(BoxShadow shadow, double t) => BoxShadow(
  color: shadow.color.withValues(alpha: shadow.color.a * t),
  offset: shadow.offset * t,
  blurRadius: shadow.blurRadius * t,
);

/// Get started, the board's `.go`. Under the pointer it lifts 2px with the accent's shadow under it, a white sweep
/// crosses it and its arrow moves 3px right; pressed, it shrinks to 95% and springs back on release. That press is its
/// own, in place of the 97% every other button shrinks to; the overlay and the focus ring are the shared ones. With
/// reduced motion every change is instant and there is no sweep.
class _GetStarted extends StatefulWidget {
  const _GetStarted({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  State<_GetStarted> createState() => _GetStartedState();
}

class _GetStartedState extends State<_GetStarted> with TickerProviderStateMixin {
  static const double _liftBy = 2;
  static const double _arrowBy = 3;
  static const double _pressedScale = 0.95;
  static const Duration _transform = Duration(milliseconds: 350);
  static const Duration _pressIn = Duration(milliseconds: 80);
  static const Duration _shadowDuration = Duration(milliseconds: 250);
  static const Duration _arrowDuration = Duration(milliseconds: 250);
  static const Duration _sweepDuration = Duration(milliseconds: 700);

  final WidgetStatesController _states = WidgetStatesController();
  late final _Eased _lift = _Eased(this);
  late final _Eased _press = _Eased(this);
  late final _Eased _shadow = _Eased(this);
  late final _Eased _arrow = _Eased(this);
  late final AnimationController _sweep = AnimationController(vsync: this, duration: _sweepDuration);
  bool _down = false;
  bool _hovered = false;
  bool _still = false;

  @override
  void initState() {
    super.initState();
    _states.addListener(_follow);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    _follow();
  }

  @override
  void dispose() {
    _states.dispose();
    _lift.dispose();
    _press.dispose();
    _shadow.dispose();
    _arrow.dispose();
    _sweep.dispose();
    super.dispose();
  }

  // The press starts on the pointer's down, as every button's does (`ButtonFeedback`); a key shows it through the
  // button's pressed state.
  void _setDown(bool down) {
    if (_down == down) return;
    _down = down;
    _follow();
  }

  void _follow() {
    final hovered = _states.value.contains(WidgetState.hovered);
    final pressed = _down || _states.value.contains(WidgetState.pressed);
    if (hovered != _hovered) {
      _hovered = hovered;
      if (hovered && !_still) {
        _sweep.forward(from: 0);
      } else {
        _sweep.value = 0;
      }
    }
    Duration timed(Duration duration) => _still ? Duration.zero : duration;
    final transform = timed(pressed ? _pressIn : _transform);
    _lift.to(hovered && !pressed ? 1 : 0, transform, _spring);
    _press.to(pressed ? 1 : 0, transform, _spring);
    _shadow.to(hovered ? 1 : 0, timed(pressed ? _pressIn : _shadowDuration), Curves.ease);
    _arrow.to(hovered ? 1 : 0, timed(_arrowDuration), Curves.ease);
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final glow = BoxShadow(color: palette.accent.withValues(alpha: .4), offset: const Offset(0, 10), blurRadius: 30);
    return Listener(
      onPointerDown: (event) => _setDown(event.buttons & kPrimaryButton != 0),
      onPointerUp: (_) => _setDown(false),
      onPointerCancel: (_) => _setDown(false),
      child: AnimatedBuilder(
        animation: Listenable.merge([_lift, _press, _shadow]),
        builder: (context, button) {
          final scale = 1 - (1 - _pressedScale) * _press.value;
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.translationValues(0, -_liftBy * _lift.value, 0)..scaleByDouble(scale, scale, 1, 1),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(_radius),
                boxShadow: [if (_shadow.value > 0) _grown(glow, _shadow.value)],
              ),
              child: button,
            ),
          );
        },
        child: FilledButton.icon(
          statesController: _states,
          style: firstRunLargeButtonStyle(context).copyWith(
            backgroundBuilder: (context, states, child) => ButtonFeedback(
              states: states,
              press: false,
              child: Stack(
                fit: StackFit.passthrough,
                children: [
                  ?child,
                  // The button itself can't clip, as its focus ring sits outside its edge (`focusRingOr`), so
                  // the sweep is clipped to the button's shape here.
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(_radius),
                        child: CustomPaint(painter: _SweepPainter(_sweep)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          onPressed: widget.onPressed,
          iconAlignment: IconAlignment.end,
          icon: AnimatedBuilder(
            animation: _arrow,
            builder: (context, icon) => Transform.translate(offset: Offset(_arrowBy * _arrow.value, 0), child: icon),
            child: const Icon(Icons.chevron_right_rounded),
          ),
          label: Text(widget.label),
        ),
      ),
    );
  }
}

/// Get started's sweep, the board's `::after`: a band of white at 55% across a 105° gradient (clear to 30%, white at
/// 50%, clear from 70%), the button's size, moved from 120% of its width left of it to 120% right on `ease`,
/// clipped to the button's shape.
class _SweepPainter extends CustomPainter {
  _SweepPainter(this.sweep) : super(repaint: sweep);

  final Animation<double> sweep;

  static const double _from = -1.2;
  static const double _angle = 105 * math.pi / 180;

  @override
  void paint(Canvas canvas, Size size) {
    if (sweep.value == 0 || sweep.value == 1) return;
    final shift = _from + (-2 * _from) * Curves.ease.transform(sweep.value);
    final rect = (Offset.zero & size).shift(Offset(shift * size.width, 0));
    // CSS's gradient line: through the centre at the angle, as long as the box's extent along it.
    final along = Offset(math.sin(_angle), -math.cos(_angle));
    final half = (size.width * math.sin(_angle).abs() + size.height * math.cos(_angle).abs()) / 2;
    final paint = Paint()
      ..shader = ui.Gradient.linear(
        rect.center - along * half,
        rect.center + along * half,
        [Colors.white.withValues(alpha: 0), Colors.white.withValues(alpha: .55), Colors.white.withValues(alpha: 0)],
        [.3, .5, .7],
      );
    canvas.drawRect(rect, paint);
  }

  @override
  bool shouldRepaint(_SweepPainter old) => old.sweep != sweep;
}

/// The accent's glow behind the logo: an ellipse 900 by 620 around 40% of the way down, fading out to its edge.
class _Glow extends StatelessWidget {
  const _Glow({required this.color});

  final Color color;

  static const double _width = 900;
  static const double _height = 620;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Align(
      alignment: const Alignment(0, -0.2),
      child: OverflowBox(
        maxWidth: _width,
        maxHeight: _height,
        child: Transform.scale(
          scaleX: _width / _height,
          child: SizedBox.square(
            dimension: _height,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(colors: [color.withValues(alpha: .22), color.withValues(alpha: 0)]),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The seven agents' cards, overlapping and turned out like a hand of cards, fading out toward the bottom bar.
///
/// With [dealIn] they deal in once, left to right: each rises 160px into place as it fades in, over 0.8 s on
/// [_spring], 70 ms after the one before it and the first 150 ms in, and is not there before its turn. The card under
/// the pointer comes to the front. The fan is decoration: it is out of the semantics tree and the focus order, and
/// the pointer keeps its arrow over it.
class _Fan extends StatefulWidget {
  const _Fan({required this.dealIn});

  final bool dealIn;

  @override
  State<_Fan> createState() => _FanState();
}

class _FanState extends State<_Fan> with SingleTickerProviderStateMixin {
  static const double _cardWidth = 128;
  static const double _overlap = 24;
  static const double _height = 200;
  static const double _top = 44;
  static const Duration _dealDuration = Duration(milliseconds: 800);
  static const Duration _dealFirst = Duration(milliseconds: 150);
  static const Duration _dealStagger = Duration(milliseconds: 70);

  static final Duration _dealTotal = _dealFirst + _dealStagger * (_fan.length - 1) + _dealDuration;

  late final AnimationController _deal = AnimationController(vsync: this, duration: _dealTotal);
  bool _started = false;

  /// The card under the pointer, drawn over the others.
  String? _front;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.disableAnimationsOf(context);
    if (!_started) {
      _started = true;
      if (widget.dealIn && !still) {
        _deal.forward();
      } else {
        _deal.value = 1;
      }
    } else if (still && _deal.isAnimating) {
      _deal.value = 1;
    }
  }

  @override
  void dispose() {
    _deal.dispose();
    super.dispose();
  }

  /// Card [i]'s share of the deal: its delay, then its 0.8 s.
  Interval _turnOf(int i) {
    final total = _dealTotal.inMicroseconds;
    final start = (_dealFirst + _dealStagger * i).inMicroseconds;
    return Interval(start / total, (start + _dealDuration.inMicroseconds) / total, curve: _spring);
  }

  void _hover(String id, bool over) {
    if (over) {
      setState(() => _front = id);
    } else if (_front == id) {
      setState(() => _front = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    const step = _cardWidth - _overlap;
    final width = _cardWidth + (_fan.length - 1) * step;
    return ExcludeSemantics(
      child: SizedBox(
        height: _height,
        child: ClipRect(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.black, Colors.black, Colors.transparent],
              stops: [0, .6, 1],
            ).createShader(bounds),
            child: OverflowBox(
              maxWidth: width,
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: width,
                height: _height,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    for (final (i, (id, turn, down)) in _fan.indexed)
                      if (id != _front) _place(i, id, turn, down, step),
                    for (final (i, (id, turn, down)) in _fan.indexed)
                      if (id == _front) _place(i, id, turn, down, step),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _place(int i, String id, double turn, double down, double step) => Positioned(
    key: ValueKey(id),
    left: i * step,
    top: _top,
    child: _Card(
      id: id,
      turn: turn,
      down: down,
      deal: _deal,
      turnOfDeal: _turnOf(i),
      onHover: (over) => _hover(id, over),
    ),
  );
}

/// One card of [_Fan], where its deal has it. Under the pointer it lifts 14px along its turn over 0.6 s, brightens by
/// 12% and its shadow deepens with an accent glow. With reduced motion it does not lift, brightens over 0.2 s and
/// its shadow changes at once, as the board's reduced-motion rules have it.
class _Card extends StatefulWidget {
  const _Card({
    required this.id,
    required this.turn,
    required this.down,
    required this.deal,
    required this.turnOfDeal,
    required this.onHover,
  });

  final String id;

  /// The card's turn in degrees, and how far down it sits.
  final double turn;
  final double down;
  final Animation<double> deal;
  final Curve turnOfDeal;
  final ValueChanged<bool> onHover;

  @override
  State<_Card> createState() => _CardState();
}

class _CardState extends State<_Card> with TickerProviderStateMixin {
  static const double _width = 128;
  static const double _height = 190;
  static const double _border = 3;
  static const double _dealDrop = 160;
  static const double _liftBy = 14;
  static const double _brighter = 1.12;
  static const Duration _hover = Duration(milliseconds: 600);
  static const Duration _stillHover = Duration(milliseconds: 200);

  late final _Eased _lift = _Eased(this);
  late final _Eased _bright = _Eased(this);
  late final _Eased _shadow = _Eased(this);
  bool _over = false;
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    _follow();
  }

  @override
  void dispose() {
    _lift.dispose();
    _bright.dispose();
    _shadow.dispose();
    super.dispose();
  }

  void _setOver(bool over) {
    _over = over;
    widget.onHover(over);
    _follow();
  }

  void _follow() {
    final to = _over ? 1.0 : 0.0;
    if (_still) {
      _lift.to(0, Duration.zero, Curves.linear);
      _bright.to(to, _stillHover, Curves.ease);
      _shadow.to(to, Duration.zero, Curves.linear);
    } else {
      _lift.to(to, _hover, ButtonFeedback.curve);
      _bright.to(to, _hover, Curves.ease);
      _shadow.to(to, _hover, Curves.ease);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final rest = BoxShadow(color: palette.downloadsShadow, blurRadius: 40, offset: const Offset(0, 18));
    final hover = BoxShadow(color: Colors.black.withValues(alpha: .55), blurRadius: 50, offset: const Offset(0, 26));
    final glow = BoxShadow(color: palette.accent.withValues(alpha: .22), blurRadius: 40);
    final tile = CharacterTile(
      groupId: widget.id,
      size: _width - 2 * _border,
      height: _height - 2 * _border,
      radius: 16 - _border,
    );
    return AnimatedBuilder(
      animation: Listenable.merge([widget.deal, _lift, _bright, _shadow]),
      builder: (context, tile) {
        final dealt = widget.turnOfDeal.transform(widget.deal.value);
        final b = 1 + (_brighter - 1) * _bright.value;
        final s = _shadow.value;
        // The deal moves the card straight up, outside its turn, as CSS's `translate` sits outside `transform`.
        return Transform.translate(
          offset: Offset(0, _dealDrop * (1 - dealt)),
          child: Opacity(
            opacity: dealt.clamp(0, 1),
            child: Transform(
              alignment: Alignment.center,
              transform: Matrix4.rotationZ(widget.turn * math.pi / 180)..translateByDouble(0, widget.down, 0, 1),
              child: MouseRegion(
                onEnter: (_) => _setOver(true),
                onExit: (_) => _setOver(false),
                child: Transform.translate(
                  offset: Offset(0, -_liftBy * _lift.value),
                  child: ColorFiltered(
                    colorFilter: ColorFilter.matrix([
                      b, 0, 0, 0, 0, //
                      0, b, 0, 0, 0, //
                      0, 0, b, 0, 0, //
                      0, 0, 0, 1, 0, //
                    ]),
                    child: Container(
                      width: _width,
                      height: _height,
                      padding: const EdgeInsets.all(_border),
                      decoration: BoxDecoration(
                        color: palette.panel,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [BoxShadow.lerp(rest, hover, s)!, if (s > 0) _grown(glow, s)],
                      ),
                      child: tile,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      child: tile,
    );
  }
}
