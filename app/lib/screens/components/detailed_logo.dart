import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';

/// The detailed logo, as the canvas's heroes draw it, with a drop shadow [drop] px down and [blur] px of CSS blur in
/// [ZenithPalette.downloadsShadow]. The title bar's mark is the small one.
class DetailedLogo extends StatelessWidget {
  const DetailedLogo({super.key, required this.size, this.drop = 14, this.blur = 32, this.semanticLabel});

  static const String asset = 'assets/brand/logo-detailed.png';

  final double size;
  final double drop;
  final double blur;

  /// Read by a screen reader; null leaves the logo out, as decoration.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    Image mark({String? label}) => Image.asset(
      asset,
      width: size,
      height: size,
      filterQuality: FilterQuality.medium,
      semanticLabel: label,
      excludeFromSemantics: label == null,
    );
    // A CSS blur radius is twice the Gaussian's sigma.
    final sigma = blur / 2;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          ExcludeSemantics(
            child: Transform.translate(
              offset: Offset(0, drop),
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.decal),
                child: ColorFiltered(
                  colorFilter: ColorFilter.mode(palette.downloadsShadow, BlendMode.srcIn),
                  child: mark(),
                ),
              ),
            ),
          ),
          mark(label: semanticLabel),
        ],
      ),
    );
  }
}
