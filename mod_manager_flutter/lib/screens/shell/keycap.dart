import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

import '../../core/palette.dart';
import '../../core/type_scale.dart';

/// A key drawn as a keycap, such as F10 or Ctrl.
class Keycap extends StatelessWidget {
  const Keycap(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: palette.raised,
        borderRadius: BorderRadius.circular(5),
        border: Border(
          top: BorderSide(color: palette.edge),
          left: BorderSide(color: palette.edge),
          right: BorderSide(color: palette.edge),
          bottom: BorderSide(color: palette.edge, width: 2),
        ),
      ),
      child: Text(label, style: ZenithType.of(context).monoSmall.copyWith(color: palette.textProse)),
    );
  }
}

/// A combination's keycaps on one line in the width it is given. A combination too wide for it is clipped under a
/// fade at its end, so the keycaps never overflow; one that fits has no fade.
class KeycapLine extends StatelessWidget {
  const KeycapLine(this.caps, {super.key});

  final List<String> caps;

  @override
  Widget build(BuildContext context) => _TrailingFade(
    child: Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [for (final cap in caps) Keycap(cap)]),
  );
}

class _TrailingFade extends SingleChildRenderObjectWidget {
  const _TrailingFade({super.child});

  @override
  RenderTrailingFade createRenderObject(BuildContext context) => RenderTrailingFade();
}

/// Lays its child out at the child's own width and takes the width it is given; when the child is wider, it is clipped
/// and fades out over the last [fadeWidth] pixels.
class RenderTrailingFade extends RenderProxyBox {
  static const double fadeWidth = 24;

  bool _fades = false;

  /// Whether the child is wider than this box, and so fades at its end.
  bool get fades => _fades;

  @override
  bool get alwaysNeedsCompositing => child != null && _fades;

  @override
  ShaderMaskLayer? get layer => super.layer as ShaderMaskLayer?;

  BoxConstraints _childConstraints(BoxConstraints constraints) =>
      constraints.copyWith(minWidth: 0, maxWidth: double.infinity);

  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.smallest;
    return constraints.constrain(child.getDryLayout(_childConstraints(constraints)));
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(_childConstraints(constraints), parentUsesSize: true);
    size = constraints.constrain(child.size);
    final fades = child.size.width > size.width;
    if (fades != _fades) {
      _fades = fades;
      markNeedsCompositingBitsUpdate();
    }
  }

  final _clip = LayerHandle<ClipRectLayer>();

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || !_fades) {
      layer = null;
      _clip.layer = null;
      super.paint(context, offset);
      return;
    }
    final width = size.width;
    final start = width <= 0 ? 0.0 : ((width - fadeWidth) / width).clamp(0.0, 1.0);
    layer ??= ShaderMaskLayer();
    layer!
      ..shader = LinearGradient(
        colors: const [Colors.black, Colors.transparent],
        stops: [start, 1],
      ).createShader(Offset.zero & size)
      ..maskRect = offset & size
      ..blendMode = BlendMode.dstIn;
    context.pushLayer(
      layer!,
      (context, offset) => _clip.layer = context.pushClipRect(
        needsCompositing,
        offset,
        Offset.zero & size,
        super.paint,
        oldLayer: _clip.layer,
      ),
      offset,
    );
  }
}

/// A translated sentence with a keycap where its `{key}` placeholder is, as spans for a `Text.rich`.
///
/// The placeholder rather than two halves, so each language puts the key where its own word order wants it.
List<InlineSpan> keycapSentence(BuildContext context, String sentence, String key) =>
    placeholderSentence(sentence, {'key': WidgetSpan(alignment: PlaceholderAlignment.middle, child: Keycap(key))});

/// A translated [sentence] with each `{name}` in [spans] replaced by its span, as spans for a `Text.rich`: a file
/// name in mono, a keycap. A placeholder [spans] has no entry for stays as written.
List<InlineSpan> placeholderSentence(String sentence, Map<String, InlineSpan> spans) {
  final result = <InlineSpan>[];
  var rest = sentence;
  while (rest.isNotEmpty) {
    final next = RegExp(r'\{(\w+)\}').allMatches(rest).where((m) => spans.containsKey(m.group(1))).firstOrNull;
    if (next == null) {
      result.add(TextSpan(text: rest));
      break;
    }
    if (next.start > 0) result.add(TextSpan(text: rest.substring(0, next.start)));
    result.add(spans[next.group(1)]!);
    rest = rest.substring(next.end);
  }
  return result;
}
