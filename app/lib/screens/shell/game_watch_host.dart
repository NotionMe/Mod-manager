import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../utils/game_watch.dart';
import '../../utils/state_providers.dart';
import 'launch_game.dart';

/// Looks for the game for as long as the app runs, so Launch game knows whether it is open, and reports a launch
/// whose game closed at once or never came. Draws nothing; `MainScreen` mounts it.
class GameWatchHost extends ConsumerStatefulWidget {
  const GameWatchHost({super.key});

  static const Duration interval = Duration(seconds: 5);
  static const Duration urgentInterval = Duration(seconds: 1);

  @override
  ConsumerState<GameWatchHost> createState() => _GameWatchHostState();
}

class _GameWatchHostState extends ConsumerState<GameWatchHost> {
  Timer? _next;
  bool _looking = false;

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  @override
  void dispose() {
    _next?.cancel();
    super.dispose();
  }

  Future<void> _look() async {
    if (_looking) return;
    _looking = true;
    _next?.cancel();
    final watch = ref.read(gameWatchProvider.notifier);
    try {
      final ended = await watch.look();
      if (ended != null && mounted) unawaited(reportEndedLaunch(context, ended));
    } finally {
      _looking = false;
    }
    if (mounted) _next = Timer(watch.isUrgent ? GameWatchHost.urgentInterval : GameWatchHost.interval, _look);
  }

  @override
  Widget build(BuildContext context) {
    // A press doesn't wait out the slow interval.
    ref.listen(gameWatchProvider, (_, state) {
      if (state == GameState.starting) unawaited(_look());
    });
    return const SizedBox.shrink();
  }
}
