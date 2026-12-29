import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/platform_service.dart';
import 'package:zenith/utils/game_watch.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/test_container.dart';

void main() {
  late ProviderContainer container;
  late bool running;
  late bool over;
  final start = DateTime(2026, 12, 27, 20);
  const request = LaunchRequest(executable: '/games/XXMI Launcher.exe', arguments: '--nogui --xxmi ZZMI');

  setUp(() {
    running = false;
    over = false;
    container = testContainer(overrides: [isGameRunningProvider.overrideWithValue(() async => running)]);
    addTearDown(container.dispose);
  });

  GameWatch watch() => container.read(gameWatchProvider.notifier);
  GameState state() => container.read(gameStateProvider);
  Future<EndedLaunch?> lookAt(int seconds) => watch().look(now: start.add(Duration(seconds: seconds)));
  void press({bool tellsWhenOver = true}) => watch().launched(
    request,
    LaunchResult(LaunchOutcome.started, ended: tellsWhenOver ? () async => over : null),
    now: start,
  );

  test('a game started outside the app reads as running until it closes, however short it ran', () async {
    expect(state(), GameState.closed);
    running = true;
    expect(await lookAt(0), isNull);
    expect(state(), GameState.running);
    running = false;
    expect(await lookAt(1), isNull, reason: 'only a launch of the app is reported');
    expect(state(), GameState.closed);
  });

  test('a press reads as starting, then as running, then as closed', () async {
    press();
    expect(state(), GameState.starting);
    expect(await lookAt(5), isNull);
    expect(state(), GameState.starting);
    running = true;
    await lookAt(8);
    expect(state(), GameState.running);
    await lookAt(18);
    running = false;
    expect(await lookAt(19), isNull, reason: 'it had run for ten seconds');
    expect(state(), GameState.closed);
  });

  test('a game gone within ten seconds is reported once', () async {
    press();
    running = true;
    await lookAt(8);
    running = false;
    expect((await lookAt(10))?.end, LaunchEnd.closedEarly);
    expect(state(), GameState.closed);
    expect(await lookAt(11), isNull);
  });

  test('a launch that is over without a game is reported once', () async {
    press();
    over = true;
    expect((await lookAt(6))?.end, LaunchEnd.neverOpened);
    expect(state(), GameState.closed);
    expect(await lookAt(7), isNull);
  });

  test('a launch that is over while its game runs on is no failure', () async {
    press();
    over = true;
    running = true;
    expect(await lookAt(6), isNull);
    expect(state(), GameState.running);
  });

  test('with no game after a minute it can be pressed again, and says nothing', () async {
    press(tellsWhenOver: false);
    await lookAt(59);
    expect(state(), GameState.starting);
    expect(await lookAt(60), isNull);
    expect(state(), GameState.closed);
  });

  test('a launch that is over without a game after the minute is still reported once', () async {
    press();
    expect(await lookAt(60), isNull);
    expect(state(), GameState.closed);
    over = true;
    expect((await lookAt(200))?.end, LaunchEnd.neverOpened);
    expect(await lookAt(205), isNull);
  });

  test('a game that comes after the minute still counts as this launch', () async {
    press();
    await lookAt(60);
    running = true;
    await lookAt(200);
    expect(state(), GameState.running);
    running = false;
    expect((await lookAt(202))?.end, LaunchEnd.closedEarly);
  });

  test('a press during a look is not undone by its older answer', () async {
    final look = lookAt(0);
    press();
    await look;
    expect(state(), GameState.starting);
  });
}
