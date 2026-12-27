import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';

/// A rounded bar on the track colour: [value] filled in the accent, or a sweep when null, for work that reports no
/// fraction. [dimmed] for one not moving. [sweepColor] is the sweep's, the accent's by default.
///
/// The Downloads panel's row bar and the Updates page's mini bar.
class ProgressTrack extends StatelessWidget {
  const ProgressTrack({super.key, required this.value, required this.height, this.dimmed = false, this.sweepColor});

  final double? value;
  final double height;
  final bool dimmed;
  final Color? sweepColor;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final fill = palette.accent.withValues(alpha: dimmed ? 0.4 : 1);
    final value = this.value;
    return ClipRRect(
      borderRadius: BorderRadius.circular(99),
      child: SizedBox(
        height: height,
        child: ColoredBox(
          color: palette.track,
          child: value == null
              ? ProgressSweep(
                  color: sweepColor ?? palette.accent.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(99),
                )
              : Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: value.clamp(0.0, 1.0),
                    heightFactor: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(99)),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// A segment 35% of the bar's width crossing it every 1.4s, standing still under reduced motion.
class ProgressSweep extends StatefulWidget {
  const ProgressSweep({super.key, required this.color, this.borderRadius});

  final Color color;

  /// The segment's corners, square when null.
  final BorderRadius? borderRadius;

  @override
  State<ProgressSweep> createState() => _ProgressSweepState();
}

class _ProgressSweepState extends State<ProgressSweep> with SingleTickerProviderStateMixin {
  late final AnimationController _run =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _run.stop();
    } else if (!_run.isAnimating) {
      _run.repeat();
    }
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return LayoutBuilder(
      builder: (context, constraints) => AnimatedBuilder(
        animation: _run,
        builder: (context, _) {
          final width = constraints.maxWidth;
          final left = still ? 0.30 : -0.35 + 1.35 * _run.value;
          return Stack(
            children: [
              Positioned(
                left: left * width,
                top: 0,
                bottom: 0,
                width: 0.35 * width,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: widget.color, borderRadius: widget.borderRadius),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
