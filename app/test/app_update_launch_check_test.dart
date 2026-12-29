import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/core/constants.dart';
import 'package:zenith/main.dart';
import 'package:zenith/screens/components/app_update_launch_check.dart';
import 'package:zenith/services/app_update_service.dart';
import 'package:zenith/utils/notifications.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/fake_http_transport.dart';
import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// The check for a new Zenith at the start: once, silent unless there is one, and never when it is switched off.
void main() {
  final latest = File('test/fixtures/github/latest_release.json').readAsStringSync();
  const releasePage = 'https://github.com/RalkeyOfficial/zenith/releases/tag/v2.2.2';

  late FakeHttpTransport transport;
  late ProviderContainer container;
  late List<String> opened;

  setUp(() {
    transport = FakeHttpTransport()..stub(AppUpdateService.latestReleaseUrl, body: latest);
    opened = [];
  });

  Future<void> start(
    WidgetTester tester, {
    String current = '2.2.1',
    bool? enabled,
    bool opens = true,
    AppUpdateResult? known,
    Locale locale = const Locale('en'),
  }) async {
    container = testContainer(
      overrides: [
        appUpdateServiceProvider.overrideWithValue(AppUpdateService(transport: transport, currentVersion: current)),
      ],
    );
    addTearDown(container.dispose);
    if (enabled != null) container.read(appUpdateCheckOnLaunchProvider.notifier).state = enabled;
    if (known != null) container.read(appUpdateResultProvider.notifier).state = known;
    await pumpLocalized(
      tester,
      AppUpdateLaunchCheck(
        urlOpener: (url) async {
          opened.add(url);
          return opens;
        },
      ),
      container: container,
      locale: locale,
    );
    expectBuilt(AppUpdateLaunchCheck);
  }

  List<AppNotification> cards() => container.read(notificationsProvider);

  testWidgets('is on unless switched off, and a newer version gets a card', (tester) async {
    await start(tester);

    expect(transport.callCount, 1);
    expect(find.text('Zenith 2.2.2 is available'), findsOneWidget);
    expect(find.text('You have version ${AppConstants.appVersion}.'), findsOneWidget);
    expect(cards().single.kind, NotificationKind.update);
    expect(container.read(appUpdateResultProvider)?.latest, '2.2.2', reason: 'About shows the same answer');
  });

  testWidgets("the card's button opens the page of the new version", (tester) async {
    await start(tester);

    await tester.tap(find.text('Open download page'));
    await tester.pumpAndSettle();

    expect(opened, [releasePage]);
    expect(find.text('Zenith 2.2.2 is available'), findsNothing, reason: 'the press closes the card');
  });

  testWidgets('a page that does not open says so, with the address', (tester) async {
    await start(tester, opens: false);

    await tester.tap(find.text('Open download page'));
    await tester.pumpAndSettle();

    expect(find.text("Couldn't open the link"), findsOneWidget);
    expect(find.text(releasePage), findsOneWidget);
  });

  testWidgets('switched off, it asks GitHub nothing', (tester) async {
    await start(tester, enabled: false);

    expect(transport.callCount, 0);
    expect(cards(), isEmpty);
    expect(container.read(appUpdateResultProvider), isNull);
  });

  testWidgets('switching it on during a session waits for the next start', (tester) async {
    await start(tester, enabled: false);

    container.read(appUpdateCheckOnLaunchProvider.notifier).state = true;
    await tester.pumpAndSettle();

    expect(transport.callCount, 0);
  });

  testWidgets('says nothing when this is the newest version', (tester) async {
    await start(tester, current: '2.2.2');

    expect(transport.callCount, 1);
    expect(cards(), isEmpty);
    expect(container.read(appUpdateResultProvider)?.outcome, AppUpdateOutcome.upToDate);
  });

  testWidgets('says nothing when the check fails', (tester) async {
    transport = FakeHttpTransport()
      ..enqueueError(AppUpdateService.latestReleaseUrl, const SocketException('Failed host lookup'));
    await start(tester);

    expect(cards(), isEmpty);
    expect(container.read(appUpdateResultProvider)?.failure, AppUpdateFailure.offline);
  });

  testWidgets('does not ask again when the main screen comes back in the same session', (tester) async {
    await start(tester, known: AppUpdateResult.upToDate(DateTime.now()));

    expect(transport.callCount, 0);
  });

  testWidgets('an answer to a press that came first stays', (tester) async {
    final pending = Completer<AppUpdateResult>();
    final container = testContainer(
      overrides: [appUpdateServiceProvider.overrideWithValue(_PendingService(pending.future))],
    );
    addTearDown(container.dispose);
    await pumpLocalized(tester, const AppUpdateLaunchCheck(), container: container);

    final pressed = AppUpdateResult.upToDate(DateTime.now());
    container.read(appUpdateResultProvider.notifier).state = pressed;
    pending.complete(AppUpdateResult.failed(DateTime.now(), AppUpdateFailure.offline));
    await tester.pumpAndSettle();

    expect(container.read(appUpdateResultProvider), same(pressed));
  });

  testWidgets('the main screen runs it', (tester) async {
    final temp = await tester.runAsync(() => TempLibrary.create(prefix: 'zzz_app_update_check_'));
    final container = testContainer(
      overrides: [
        libraryOf(const []),
        appUpdateServiceProvider.overrideWithValue(AppUpdateService(transport: transport, currentVersion: '2.2.1')),
        ...temp!.overrides,
      ],
    );
    addTearDown(container.dispose);
    await pumpLocalized(tester, const MainScreen(), container: container, settle: false);
    await tester.pump();

    expect(transport.callCount, 1);
    expect(find.text('Zenith 2.2.2 is available'), findsOneWidget);
  });

  testWidgets('reads in Ukrainian', (tester) async {
    await start(tester, locale: const Locale('uk'));

    expect(find.text('Доступна версія Zenith 2.2.2'), findsOneWidget);
    expect(find.text('Сторінка завантаження'), findsOneWidget);
  });
}

class _PendingService extends AppUpdateService {
  _PendingService(this.answer);

  final Future<AppUpdateResult> answer;

  @override
  Future<AppUpdateResult> check() => answer;
}
