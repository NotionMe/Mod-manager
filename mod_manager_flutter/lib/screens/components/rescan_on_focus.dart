import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_window.dart';
import '../../utils/state_providers.dart';

/// Reads the library again whenever the window regains focus, so a mod added or an `.ini` edited outside the app
/// shows up on return (`docs/library-screen.md` §12). A scan that finds nothing changed keeps the list it has, and
/// one already running is joined rather than doubled. Draws nothing; `MainScreen` mounts it for as long as it lives.
class RescanOnWindowFocus extends ConsumerStatefulWidget {
  const RescanOnWindowFocus({super.key});

  @override
  ConsumerState<RescanOnWindowFocus> createState() => _RescanOnWindowFocusState();
}

class _RescanOnWindowFocusState extends ConsumerState<RescanOnWindowFocus> {
  @override
  void initState() {
    super.initState();
    AppWindow.instance.focusGained.addListener(_rescan);
  }

  @override
  void dispose() {
    AppWindow.instance.focusGained.removeListener(_rescan);
    super.dispose();
  }

  void _rescan() => unawaited(ref.read(libraryProvider.notifier).rescan());

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
