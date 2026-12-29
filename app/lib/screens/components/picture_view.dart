import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/button_feedback.dart';
import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';

/// One picture of the big view: [image] at full size, and [standIn], a smaller copy already loaded, shown until
/// [image] is.
typedef ViewedPicture = ({ImageProvider image, ImageProvider? standIn});

/// A mod's main picture, which a press opens in the big view.
class OpensPictureView extends StatelessWidget {
  const OpensPictureView({
    super.key,
    required this.pictures,
    required this.index,
    required this.onShown,
    required this.child,
  });

  final List<ViewedPicture> pictures;

  /// The picture [child] shows, which the big view starts on.
  final int index;

  /// Called with each picture the big view goes to, so the page behind it shows the same one.
  final ValueChanged<int> onShown;
  final Widget child;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.zoomIn,
    child: GestureDetector(
      onTap: () => showPictureView(context, pictures: pictures, start: index, onShown: onShown),
      child: child,
    ),
  );
}

/// Opens [pictures] in the big view, on [start].
void showPictureView(
  BuildContext context, {
  required List<ViewedPicture> pictures,
  required int start,
  required ValueChanged<int> onShown,
}) {
  unawaited(
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: ZenithPalette.of(context).overlay,
      transitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (_, _, _) => PictureView(pictures: pictures, start: start, onShown: onShown),
    ),
  );
}

/// The big view: one picture whole, as large as fits.
///
/// The side buttons and the arrow keys go through [pictures], the last on to the first. The mouse wheel zooms, and
/// each picture starts unzoomed. Escape, the × and a press on the empty space close it; a press on the picture does
/// nothing, so zooming and panning never close it by accident.
class PictureView extends StatefulWidget {
  const PictureView({super.key, required this.pictures, required this.start, required this.onShown});

  final List<ViewedPicture> pictures;
  final int start;
  final ValueChanged<int> onShown;

  @override
  State<PictureView> createState() => _PictureViewState();
}

class _PictureViewState extends State<PictureView> {
  late int _index = widget.start;

  bool get _several => widget.pictures.length > 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadBeside();
  }

  /// Loads the pictures either side, so the next press shows its picture at once.
  void _loadBeside() {
    if (!_several) return;
    for (final step in const [1, -1]) {
      final picture = widget.pictures[(_index + step) % widget.pictures.length];
      // A picture that fails to load says so when it is shown.
      unawaited(precacheImage(picture.image, context, onError: (_, _) {}));
    }
  }

  void _go(int step) {
    if (!_several) return;
    setState(() => _index = (_index + step) % widget.pictures.length);
    _loadBeside();
    widget.onShown(_index);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (event is KeyUpEvent || keyboard.isAltPressed || keyboard.isControlPressed || keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      _ => null,
    };
    if (step == null) return KeyEventResult.ignored;
    _go(step);
    return KeyEventResult.handled;
  }

  void _close() => Navigator.of(context).pop();

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final picture = widget.pictures[_index];
    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _close,
              child: InteractiveViewer(
                // A new viewer for each picture, which starts it unzoomed.
                key: ValueKey(_index),
                maxScale: 5,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: _several ? _Edge.width : 48, vertical: 48),
                  child: Semantics(
                    image: true,
                    label: loc.t(
                      'picture_view.position',
                      params: {'index': '${_index + 1}', 'total': '${widget.pictures.length}'},
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (picture.standIn case final standIn?) _Fitted(standIn, broken: const SizedBox.shrink()),
                        _Fitted(
                          picture.image,
                          broken: picture.standIn == null
                              ? SizedBox(
                                  width: 320,
                                  height: 180,
                                  child: Icon(Icons.broken_image_outlined, color: palette.onArtwork),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (_several) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: _Edge(forward: false, onPressed: () => _go(-1)),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: _Edge(forward: true, onPressed: () => _go(1)),
              ),
              Positioned(
                left: 26,
                top: 20,
                child: ExcludeSemantics(child: PictureCounter(_index, of: widget.pictures.length)),
              ),
            ],
            Positioned(
              right: 26,
              top: 16,
              child: IconButton(
                style: _onArtworkStyle(palette, 36),
                tooltip: loc.t('common.close'),
                onPressed: _close,
                icon: const Icon(Icons.close_rounded),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// [image] whole and as large as the space allows. Only the picture itself takes a press, not the space around it.
class _Fitted extends StatelessWidget {
  const _Fitted(this.image, {required this.broken});

  final ImageProvider image;
  final Widget broken;

  @override
  Widget build(BuildContext context) => FittedBox(
    child: GestureDetector(
      onTap: () {},
      child: Image(image: image, excludeFromSemantics: true, errorBuilder: (_, _, _) => broken),
    ),
  );
}

/// A side of the big view, pressable over its whole height so a near miss of the button doesn't close the view.
class _Edge extends StatefulWidget {
  const _Edge({required this.forward, required this.onPressed});

  static const double width = 96;

  final bool forward;
  final VoidCallback onPressed;

  @override
  State<_Edge> createState() => _EdgeState();
}

class _EdgeState extends State<_Edge> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: widget.onPressed,
      child: SizedBox(
        width: _Edge.width,
        height: double.infinity,
        child: Center(
          child: PictureArrow(forward: widget.forward, onPressed: widget.onPressed, size: 44, lit: _hovered),
        ),
      ),
    ),
  );
}

/// A button to the next or the previous picture, drawn over artwork whatever the theme. [lit] draws it as hovered.
class PictureArrow extends StatelessWidget {
  const PictureArrow({super.key, required this.forward, required this.onPressed, this.size = 36, this.lit = false});

  final bool forward;
  final VoidCallback onPressed;
  final double size;
  final bool lit;

  @override
  Widget build(BuildContext context) => IconButton(
    style: _onArtworkStyle(ZenithPalette.of(context), size, lit: lit),
    tooltip: context.loc.t(forward ? 'picture_view.next' : 'picture_view.previous'),
    onPressed: onPressed,
    icon: Icon(forward ? Icons.chevron_right_rounded : Icons.chevron_left_rounded),
  );
}

/// "2 / 9" on a picture, for the picture at [index].
class PictureCounter extends StatelessWidget {
  const PictureCounter(this.index, {super.key, required this.of});

  final int index;
  final int of;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return IgnorePointer(
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: palette.artworkBadge,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: palette.artworkLine),
        ),
        child: Center(
          widthFactor: 1,
          child: Text('${index + 1} / $of', style: ZenithType.of(context).mono.copyWith(color: palette.onArtwork)),
        ),
      ),
    );
  }
}

ButtonStyle _onArtworkStyle(ZenithPalette palette, double size, {bool lit = false}) =>
    IconButton.styleFrom(
      backgroundColor: lit ? palette.artworkBadge : palette.artworkScrim,
      foregroundColor: lit ? palette.artworkTitle : palette.onArtwork,
      fixedSize: Size.square(size),
      minimumSize: Size.square(size),
      // No ink, so the theme's press is drawn and shrinks the frame too.
      overlayColor: Colors.transparent,
    ).copyWith(
      shape: pressShape(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(size > 40 ? 10 : 8),
          side: BorderSide(color: palette.control),
        ),
      ),
    );
