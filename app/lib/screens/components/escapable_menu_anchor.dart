import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// A [MenuAnchor] whose open menu takes Escape, however it was opened.
///
/// A click focuses nothing, so a menu opened by one would leave Escape to whatever is under it: on a creator's page,
/// going back a page with the menu still open. Opened by a click, it moves focus to a node around the button, under
/// the anchor's own dismiss action, rather than to the button itself, which would draw its focus ring. Opened from
/// the keyboard, focus is on the button already, under the same action, and stays there.
class EscapableMenuAnchor extends StatefulWidget {
  const EscapableMenuAnchor({
    super.key,
    this.style,
    this.alignmentOffset,
    required this.menuChildren,
    required this.builder,
  });

  final MenuStyle? style;
  final Offset? alignmentOffset;
  final List<Widget> menuChildren;
  final MenuAnchorChildBuilder builder;

  @override
  State<EscapableMenuAnchor> createState() => _EscapableMenuAnchorState();
}

class _EscapableMenuAnchorState extends State<EscapableMenuAnchor> {
  final FocusNode _anchorFocus = FocusNode(debugLabel: 'menu anchor', skipTraversal: true);
  final MenuController _controller = MenuController();

  /// The open menu's focus scope, taken from a probe in its first row.
  FocusScopeNode? _menuScope;

  @override
  void dispose() {
    _anchorFocus.dispose();
    super.dispose();
  }

  /// A click-open: a keyboard open finds focus on the button already, and keeps it there with its ring.
  void _onOpen() {
    if (!_anchorFocus.hasFocus) _anchorFocus.requestFocus();
  }

  /// Arrow Down and Arrow Up go into the open menu, to its first and last item. Without this the arrow moves focus to
  /// whatever is below or above the button, on the page behind the menu. Every other key, and these two while the menu
  /// is closed, is left to the page: a disabled `Actions` entry would swallow them.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || !_controller.isOpen) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isShiftPressed || keyboard.isAltPressed || keyboard.isControlPressed || keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final first = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown => true,
      LogicalKeyboardKey.arrowUp => false,
      _ => null,
    };
    // The scope of the menu opened last time is gone, and this one's is not built until the next frame.
    final scope = _menuScope;
    final context = scope?.context;
    if (first == null || scope == null || context == null || !context.mounted) return KeyEventResult.ignored;
    final policy = FocusTraversalGroup.maybeOf(context) ?? ReadingOrderTraversalPolicy();
    final item = first
        ? policy.findFirstFocus(scope, ignoreCurrentFocus: true)
        : policy.findLastFocus(scope, ignoreCurrentFocus: true);
    item?.requestFocus();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => MenuAnchor(
    controller: _controller,
    onOpen: _onOpen,
    style: widget.style,
    alignmentOffset: widget.alignmentOffset,
    menuChildren: [
      Builder(
        builder: (context) {
          _menuScope = FocusScope.of(context);
          return const SizedBox.shrink();
        },
      ),
      ...widget.menuChildren,
    ],
    builder: (context, controller, child) =>
        Focus(focusNode: _anchorFocus, onKeyEvent: _onKey, child: widget.builder(context, controller, child)),
  );
}
