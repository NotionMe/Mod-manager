import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/log/logger.dart';
import '../services/platform_service.dart';
import 'state_providers.dart';

final _log = Logger('launch');

/// Whether the game is running, as Launch game shows it.
enum GameState {
  closed,

  /// Launch game was pressed and the game isn't there yet.
  starting,
  running,
}

/// How a launch went wrong after the launcher had started.
enum LaunchEnd {
  /// The game was there, and gone again within [GameWatch.settled].
  closedEarly,

  /// Everything the launch started has stopped without a game.
  neverOpened,
}

/// A launch that [GameWatch] reports: how it ended, and the launch itself.
typedef EndedLaunch = ({LaunchEnd end, LaunchRequest request, LaunchResult result});

/// Follows the game, whoever started it, and the last Launch game until its game has settled.
///
/// Every answer comes from [look], which `GameWatchHost` calls over and over. See `docs/launch-game.md`.
class GameWatch extends Notifier<GameState> {
  /// How long Launch game waits for the game before it can be pressed again. The launcher may be asking something.
  static const Duration patience = Duration(minutes: 1);

  /// How long a game has to run to count as started well.
  static const Duration settled = Duration(seconds: 10);

  _Launch? _launch;

  @override
  GameState build() => GameState.closed;

  /// Whether the next [look] should come soon: the game is awaited, or may be about to close again.
  bool get isUrgent => state == GameState.starting || _launch?.seenAt != null;

  /// Launch game has started the launcher.
  void launched(LaunchRequest request, LaunchResult result, {DateTime? now}) {
    _launch = _Launch(request, result, now ?? DateTime.now());
    if (state == GameState.closed) state = GameState.starting;
  }

  /// Looks for the game once, and returns the launch to report when it has just gone wrong.
  Future<EndedLaunch?> look({DateTime? now}) async {
    final launch = _launch;
    // Asked before looking for the game, so a game that opened in between is found.
    final over = launch?.seenAt == null && (await launch?.result.ended?.call() ?? false);
    final running = await ref.read(isGameRunningProvider)();
    // A launch that came in meanwhile is for the next look.
    if (!ref.mounted || !identical(launch, _launch)) return null;
    final at = now ?? DateTime.now();

    if (running) {
      if (state != GameState.running) _log.info('game is running');
      state = GameState.running;
      if (launch != null && at.difference(launch.seenAt ??= at) >= settled) _launch = null;
      return null;
    }

    if (state == GameState.running) _log.info('game closed');
    if (launch?.seenAt != null) return _end(launch!, LaunchEnd.closedEarly);
    if (launch != null && over) return _end(launch, LaunchEnd.neverOpened);
    if (launch == null || at.difference(launch.startedAt) >= patience) state = GameState.closed;
    return null;
  }

  EndedLaunch _end(_Launch launch, LaunchEnd end) {
    _launch = null;
    state = GameState.closed;
    _log.warning('launch went wrong', fields: {'end': end.name, 'log': launch.request.logFile});
    return (end: end, request: launch.request, result: launch.result);
  }
}

class _Launch {
  _Launch(this.request, this.result, this.startedAt);

  final LaunchRequest request;
  final LaunchResult result;
  final DateTime startedAt;

  /// When its game was first seen.
  DateTime? seenAt;
}
