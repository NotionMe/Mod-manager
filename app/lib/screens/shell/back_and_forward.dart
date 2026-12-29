import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/character_info.dart';
import '../../utils/addon_providers.dart' show ordinaryModsProvider;
import '../../utils/marketplace_providers.dart';
import '../../utils/place_history.dart';
import '../../utils/state_providers.dart';

/// Goes back and forward through the places the user has been, for Alt+Left, Alt+Right and the mouse's side buttons,
/// and closes the page on top for Escape (`docs/navigation.md`).
class BackAndForward extends ConsumerStatefulWidget {
  const BackAndForward({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<BackAndForward> createState() => _BackAndForwardState();
}

class _BackAndForwardState extends ConsumerState<BackAndForward> {
  late final PlaceHistory _history = PlaceHistory(_place());
  bool _recording = false;

  @override
  void initState() {
    super.initState();
    _history;
    ref.listenManual(destinationProvider, (_, _) => _record());
    ref.listenManual(openModPageProvider, (_, _) => _record());
    ref.listenManual(marketplaceRoutesProvider, (_, _) => _record());
    ref.listenManual(selectedCharacterIdProvider, (_, _) => _record());
    // A late handler sees only a key nothing focused has taken, so a dialog, a menu or a text field keeps its own
    // Escape and arrows. It also sees a key pressed while nothing on the page has focus, which a `Focus` around the
    // page would miss.
    FocusManager.instance.addLateKeyEventHandler(_onUnclaimedKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeLateKeyEventHandler(_onUnclaimedKey);
    super.dispose();
  }

  Place _place() => Place(
    ref.read(destinationProvider),
    modPage: ref.read(openModPageProvider),
    browsePages: ref.read(marketplaceRoutesProvider),
    characterId: ref.read(selectedCharacterIdProvider),
    characterPicked: ref.read(characterPickedByUserProvider),
  );

  /// Once the press that changed something is done: a jump sets the character, the page and the destination one after
  /// the other, and only where it ends is a place.
  void _record() {
    if (_recording) return;
    _recording = true;
    scheduleMicrotask(() {
      _recording = false;
      if (mounted) _history.record(_place());
    });
  }

  /// Whether the pages have the keys and the side buttons: no dialog, panel or menu is over them.
  bool get _onTop {
    if (!mounted || !(ModalRoute.isCurrentOf(context) ?? true)) return false;
    // An open menu holds the focus (`EscapableMenuAnchor`).
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null) return true;
    return !(MenuController.maybeOf(focused)?.isOpen ?? false) &&
        focused.getInheritedWidgetOfExactType<HoldsBackAndForward>() == null;
  }

  /// The mod whose page [request] is, under the name its folder has now. Null when it is gone.
  ModInfo? _modOf(ModPageRequest request) {
    bool isIt(ModInfo mod) =>
        mod.uid == request.pageKey ||
        (mod.id == request.modId && (mod.uid == null || request.pageKey == request.modId));
    return ref.read(ordinaryModsProvider).where(isIt).firstOrNull;
  }

  bool _step({required bool forward}) {
    if (!_onTop) return false;
    final place = _history.step(
      forward: forward,
      exists: (place) => place.modPage == null || _modOf(place.modPage!) != null,
    );
    if (place == null) return false;
    if (isLibraryView(place.destination)) {
      ref.read(selectedCharacterIdProvider.notifier).state = place.characterId;
      ref.read(characterPickedByUserProvider.notifier).state = place.characterPicked;
      final request = place.modPage;
      if (request == null) {
        ref.read(openModPageProvider.notifier).state = null;
      } else {
        final id = _modOf(request)!.id;
        ref.read(selectedModIdProvider.notifier).state = id;
        ref.read(openModPageProvider.notifier).state = ModPageRequest(id, tab: request.tab, pageKey: request.pageKey);
      }
    } else if (place.destination == AppDestination.browse) {
      ref.read(marketplaceRoutesProvider.notifier).state = place.browsePages;
    }
    ref.read(destinationProvider.notifier).state = place.destination;
    return true;
  }

  /// Closes the page on top, as the arrow on it does.
  bool _closePage() {
    if (!_onTop) return false;
    final destination = ref.read(destinationProvider);
    if (destination == AppDestination.browse && ref.read(marketplaceRoutesProvider).isNotEmpty) {
      ref.read(marketplaceRoutesProvider.notifier).back();
      return true;
    }
    if (isLibraryView(destination) && ref.read(openModPageProvider) != null) {
      ref.read(openModPageProvider.notifier).state = null;
      return true;
    }
    return false;
  }

  KeyEventResult _onUnclaimedKey(KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed || keyboard.isMetaPressed) return KeyEventResult.ignored;
    final alt = keyboard.isAltPressed && !keyboard.isShiftPressed;
    final handled = switch (event.logicalKey) {
      LogicalKeyboardKey.escape when !keyboard.isAltPressed => _closePage(),
      LogicalKeyboardKey.arrowLeft when alt => _step(forward: false),
      LogicalKeyboardKey.arrowRight when alt => _step(forward: true),
      _ => false,
    };
    return handled ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  void _onPointerDown(PointerDownEvent event) {
    if (event.buttons & kBackMouseButton != 0) {
      _step(forward: false);
    } else if (event.buttons & kForwardMouseButton != 0) {
      _step(forward: true);
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    // Translucent, so the side buttons work over empty space as well.
    behavior: HitTestBehavior.translucent,
    onPointerDown: _onPointerDown,
    child: widget.child,
  );
}

/// Around a popover that is no route and no menu: while the focus is in it, going back and forward waits.
class HoldsBackAndForward extends InheritedWidget {
  const HoldsBackAndForward({super.key, required super.child});

  @override
  bool updateShouldNotify(HoldsBackAndForward oldWidget) => false;
}
