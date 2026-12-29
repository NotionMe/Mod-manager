import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/keyboard_focus.dart';
import '../../utils/state_providers.dart';
import '../components/notification_overlay.dart';
import 'closing_cover.dart';
import 'title_bar.dart';

/// What `MaterialApp.builder` puts around every page: the title bar on top, notifications over the navigator, and the
/// keyboard focus ring.
///
/// The title bar sits above every page, the first-run screen and the loading spinner included, since nothing else can
/// move the window. Being above the navigator, it is also above the navigator's overlay, so the frame brings an
/// overlay of its own for the title bar's tooltips, the DEV mark's among them. It covers the whole window, so a
/// tooltip is not clipped to the bar.
///
/// Notifications are hosted **above the navigator**, so they are visible over a modal dialog. A large share of them
/// are raised from one (rename, delete, keybinds, the whole update flow), and the `ScaffoldMessenger` bars they
/// replaced were drawn inside the `Scaffold`, behind the barrier, where the user never saw them.
///
/// The focus ring follows the keyboard: a click hides it, a key brings it back.
class AppFrame extends ConsumerWidget {
  const AppFrame({super.key, required this.search, required this.child});

  /// Whether the title bar shows its search field: only where the main screen is shown, the one screen that hosts the
  /// palette.
  final bool search;

  /// The navigator.
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return KeyboardFocusHighlight(
      child: Overlay.wrap(
        child: Column(
          children: [
            ZenithTitleBar(search: search && !ref.watch(appClosingProvider)),
            Expanded(child: ClosingCover(child: NotificationHost(child: child))),
          ],
        ),
      ),
    );
  }
}
