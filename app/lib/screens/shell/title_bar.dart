import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart' show ResizeEdge;

import '../../core/app_window.dart';
import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../utils/dev_sandbox.dart';
import '../components/zenith_controls.dart';
import 'title_bar_search.dart';

/// The window's title bar, drawn by the app. See `docs/desktop-integration.md` §4.
///
/// Dragging it moves the window, a double-click maximises or restores, and a right-click opens the desktop's own
/// window menu, all around the search field when it is drawn. Edge resizing is the platform's: GTK draws a
/// resize border outside the window on Linux, and Windows keeps its own on every side. [_TopResizeEdge] adds to it.
class ZenithTitleBar extends StatelessWidget {
  const ZenithTitleBar({super.key, this.search = false});

  static const double height = 44;

  /// Whether the bar draws the search field that opens the command palette: on the main screen only, which is the
  /// one screen that hosts the palette.
  final bool search;

  /// A part of the bar that drags the window, maximises it on a double-click and opens the window menu on a
  /// right-click.
  Widget _drag([Widget? child]) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onPanStart: (_) => AppWindow.instance.startDragging(),
    onDoubleTap: AppWindow.instance.toggleMaximized,
    // On the press rather than the release: Wayland opens the menu only while a button is down.
    onSecondaryTapDown: (details) => AppWindow.instance.showMenu(details.globalPosition),
    child: child,
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: AppWindow.instance.maximized,
    builder: (context, maximized, _) => _bar(context, maximized),
  );

  Widget _bar(BuildContext context, bool maximized) {
    final palette = ZenithPalette.of(context);
    final loc = context.loc;

    // A Material of its own: the bar sits above the navigator, outside every page's Scaffold, and text with no
    // Material ancestor renders in Flutter's debug style.
    return Material(
      color: palette.chrome,
      child: Container(
        height: ZenithTitleBar.height,
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: palette.divider)),
        ),
        child: Stack(
          children: [
            LayoutBuilder(
              builder: (context, constraints) => Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (search) ...[
                    // The search field sits between drag areas and never inside one, or the double-click detector
                    // would hold its tap back until the double-tap timeout passed. The two equal areas centre it in
                    // the room left beside the wordmark and the window buttons.
                    _drag(
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 16),
                        child: SizedBox(width: 200, child: Align(alignment: Alignment.centerLeft, child: _Wordmark())),
                      ),
                    ),
                    Expanded(child: _drag()),
                    // The strips above and below the field drag too. The field sits 7px from the top, as the board
                    // snaps it: centred above the 1px bottom border it would sit on a half pixel and blur its border.
                    SizedBox(
                      width: titleBarSearchWidth(constraints.maxWidth),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(height: 7, child: _drag()),
                          const TitleBarSearchField(),
                          Expanded(child: _drag()),
                        ],
                      ),
                    ),
                    Expanded(child: _drag()),
                    SizedBox(width: 16, child: _drag()),
                  ] else
                    Expanded(
                      child: _drag(
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(padding: EdgeInsets.only(left: 16), child: _Wordmark()),
                        ),
                      ),
                    ),
                  _WindowButton(
                    label: loc.t('shell.window.minimize'),
                    glyph: _Glyph.minimize,
                    onPressed: AppWindow.instance.minimize,
                  ),
                  _WindowButton(
                    label: loc.t(maximized ? 'shell.window.restore' : 'shell.window.maximize'),
                    glyph: maximized ? _Glyph.restore : _Glyph.maximize,
                    onPressed: AppWindow.instance.toggleMaximized,
                  ),
                  _WindowButton(
                    label: loc.t('shell.window.close'),
                    glyph: _Glyph.close,
                    onPressed: AppWindow.instance.close,
                    isClose: true,
                  ),
                ],
              ),
            ),
            if (!maximized) const _TopResizeEdge(),
          ],
        ),
      ),
    );
  }
}

class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 10,
      children: [
        Image.asset(
          palette.brightness == Brightness.dark
              ? 'assets/brand/logo-mark-on-dark.png'
              : 'assets/brand/logo-mark-on-light.png',
          width: 26,
          height: 26,
          filterQuality: FilterQuality.medium,
        ),
        Text(context.loc.t('app.wordmark'), style: ZenithType.of(context).wordmark.copyWith(color: palette.text)),
        // Inside the drag area like the wordmark, and with no press of its own, so it keeps the arrow pointer.
        if (DevSandbox.isActive)
          ZenithBadge(
            label: context.loc.t('shell.dev_mark'),
            tone: palette.badgeInfo,
            tooltip: context.loc.t('shell.dev_mark_tooltip', params: {'folder': DevSandbox.rootPath}),
            small: true,
          ),
      ],
    );
  }
}

class _WindowButton extends StatefulWidget {
  const _WindowButton({
    required this.label,
    required this.glyph,
    required this.onPressed,
    this.isClose = false,
  });

  static const double width = 46;

  final String label;
  final _Glyph glyph;
  final VoidCallback onPressed;
  final bool isClose;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final background = !_hovered
        ? Colors.transparent
        : (widget.isClose ? palette.windowClose : palette.raised);
    final foreground = !_hovered ? palette.text2 : (widget.isClose ? Colors.white : palette.text);

    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      // The detector's own tap is excluded with the rest of the subtree.
      onTap: widget.onPressed,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onPressed,
          child: Container(
            width: _WindowButton.width,
            height: ZenithTitleBar.height,
            color: background,
            alignment: Alignment.center,
            child: CustomPaint(size: const Size.square(16), painter: _GlyphPainter(widget.glyph, foreground)),
          ),
        ),
      ),
    );
  }
}

enum _Glyph { minimize, maximize, restore, close }

/// The window buttons' line drawings, on the design's 24-unit icon grid with its 1.8 stroke. Material's icons are
/// filled shapes and read heavier.
class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.glyph, this.color);

  final _Glyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    RRect box(double left, double top, double side) =>
        RRect.fromLTRBR(left, top, left + side, top + side, const Radius.circular(1.5));

    switch (glyph) {
      case _Glyph.minimize:
        canvas.drawLine(const Offset(6, 12), const Offset(18, 12), paint);
      case _Glyph.maximize:
        canvas.drawRRect(box(6, 6, 12), paint);
      case _Glyph.restore:
        // A smaller square in front, and the corner of the one behind it.
        canvas.drawRRect(box(6, 9, 9), paint);
        canvas.drawPath(
          Path()
            ..moveTo(9, 9)
            ..lineTo(9, 7.5)
            ..arcToPoint(const Offset(10.5, 6), radius: const Radius.circular(1.5))
            ..lineTo(16.5, 6)
            ..arcToPoint(const Offset(18, 7.5), radius: const Radius.circular(1.5))
            ..lineTo(18, 13.5)
            ..arcToPoint(const Offset(16.5, 15), radius: const Radius.circular(1.5))
            ..lineTo(15, 15),
          paint,
        );
      case _Glyph.close:
        canvas.drawLine(const Offset(7, 7), const Offset(17, 17), paint);
        canvas.drawLine(const Offset(17, 7), const Offset(7, 17), paint);
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.glyph != glyph || old.color != color;
}

/// A strip along the top edge that resizes the window, on Linux next to GTK's border outside it. Windows' own border
/// lies over this strip and takes the press first.
///
/// It stops at the window buttons, so on Linux the top pixels of Close close the window. The top-right corner is
/// left to the native border on the right.
class _TopResizeEdge extends StatelessWidget {
  const _TopResizeEdge();

  static const double _thickness = 4;
  static const double _corner = 12;

  @override
  Widget build(BuildContext context) {
    Widget edge(ResizeEdge resize, MouseCursor cursor) => MouseRegion(
      cursor: cursor,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => AppWindow.instance.startResizing(resize),
      ),
    );

    return Positioned(
      left: 0,
      right: 3 * _WindowButton.width,
      top: 0,
      height: _thickness,
      child: Row(
        children: [
          SizedBox(width: _corner, child: edge(ResizeEdge.topLeft, SystemMouseCursors.resizeUpLeft)),
          Expanded(child: edge(ResizeEdge.top, SystemMouseCursors.resizeUp)),
        ],
      ),
    );
  }
}
