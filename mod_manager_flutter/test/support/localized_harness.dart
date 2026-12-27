import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/core/app_theme.dart';
import 'package:mod_manager_flutter/core/palette.dart';
import 'package:mod_manager_flutter/l10n/app_localizations.dart';
import 'package:mod_manager_flutter/screens/components/notification_overlay.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart' show noProviderRetry;

import 'test_container.dart';

/// Wraps a widget in a `MaterialApp` whose localizations are **already loaded**.
///
/// Needed because `AppLocalizations.delegate` reads its JSON from the asset bundle
/// asynchronously, and `pumpAndSettle` does *not* wait for real async I/O — it pumps
/// until no more frames are scheduled, which happens long before a bundle read
/// finishes. The result is a `Localizations` widget that renders an empty box
/// forever, with **no exception**: every `find` returns nothing and every
/// "did it overflow?" assertion passes vacuously.
///
/// So the load is done up front through [WidgetTester.runAsync] (the only place real
/// async work is allowed in a widget test) and handed back through a delegate that
/// returns a [SynchronousFuture]. The tree is then fully built on the first frame,
/// deterministically.
///
/// Always assert something is actually on screen after pumping — see
/// [expectBuilt] — so a future harness regression fails loudly instead of quietly
/// making tests meaningless.
/// The tree is **always** wrapped in a `ProviderScope`, whether or not
/// [overrides] are given. It used to be conditional, which turned any widget
/// that gained a `ref` into a `Bad state: No ProviderScope found` in every test
/// that had no reason to pass overrides — a failure about the harness, not
/// about the widget. Pass [overrides] to substitute fakes so nothing reaches
/// the network.
/// Pass [container] instead of [overrides] when the test needs to read provider
/// state back afterwards. It becomes the **root** scope rather than one nested
/// inside the widget under test — which is not a detail: notifications are
/// rendered by a host mounted above `home`, so a container nested below it is a
/// second, invisible stack. A widget raising `context.notify` inside one would
/// write to a queue nothing is watching, and the test would assert against an
/// empty screen.
Future<void> pumpLocalized(
  WidgetTester tester,
  Widget child, {
  Locale locale = const Locale('en'),
  List<Override>? overrides,
  ProviderContainer? container,
  Size surfaceSize = const Size(1200, 800),

  /// The app's theme to render in: ink by default, paper with [Brightness.light].
  Brightness brightness = Brightness.dark,

  /// Pass false for a tree that contains an **indeterminate** progress
  /// indicator. Those animate forever, so `pumpAndSettle` never returns and the
  /// test fails as a timeout that says nothing about the widget. A single pump
  /// still builds everything; what it gives up is the rebuild-loop check below,
  /// which is why it is opt-in rather than the default.
  bool settle = true,

  /// What `MaterialApp.builder` mounts above the navigator: the notification host by default. Pass the app's own
  /// frame to test something that lives above the navigator, as the title bar does.
  TransitionBuilder? builder,
}) async {
  assert(
    container == null || overrides == null,
    'a container brings its own overrides; passing both silently drops these',
  );
  await tester.binding.setSurfaceSize(surfaceSize);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  AppLocalizations? loaded;
  await tester.runAsync(() async {
    final localizations = AppLocalizations(locale);
    await localizations.load();
    loaded = localizations;
  });
  assert(loaded != null, 'localizations failed to load for $locale');

  final app = MaterialApp(
    locale: locale,
    // The Material and Widgets ones as `main.dart` has them, so a field or a dialog renders in Ukrainian too.
    localizationsDelegates: [
      _PreloadedLocalizations(loaded!),
      ...GlobalMaterialLocalizations.delegates,
    ],
    supportedLocales: [locale],
    // The app's own theme, so a layout test measures the text and the controls the app renders.
    theme: buildAppTheme(brightness: brightness, accent: AccentChoice.violet),
    // Exactly how `main.dart` mounts it, so a test that triggers a notification
    // renders one — `find.text` over a message is then the same assertion in a
    // test as it is on screen. Without it every `context.notify` call in a
    // widget under test would land in the provider and show nothing.
    builder: builder ?? (context, child) => NotificationHost(child: child!),
    home: Scaffold(body: child),
  );

  await tester.pumpWidget(
    container != null
        ? UncontrolledProviderScope(container: container, child: app)
        : ProviderScope(retry: noProviderRetry, overrides: lastOverrides(overrides ?? const []), child: app),
  );
  // A rebuild loop shows up here as a pumpAndSettle timeout rather than as a
  // failed expectation, which is the point of settling instead of pumping once.
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

/// Taps something whose handler does **real file I/O**, then settles the frames.
///
/// The tap happens inside [WidgetTester.runAsync] on purpose. A widget test body
/// runs in a fake-async zone that never turns the real event loop, so a handler
/// awaiting a directory read never resumes: the press appears to do nothing, the
/// dialog it would open is never built, and every `find` afterwards returns
/// nothing **with no exception**. Running the tap inside `runAsync` puts the
/// handler in the real zone, where its reads and writes complete.
///
/// Frames are pumped after, not inside: the handler's dialog is a route, and
/// building routes belongs to the fake clock.
Future<void> tapWithIo(WidgetTester tester, Finder finder) async {
  await tester.runAsync(() async {
    await tester.tap(finder);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  await tester.pumpAndSettle();
}

/// Lets a flow that does real file I/O and also waits for frames finish: turns the real event loop, where its reads
/// and writes complete, then pumps a frame, a few times over. For what [tapWithIo] leaves waiting, such as the entry
/// a menu runs once the frame that closes it has passed.
Future<void> settleIo(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Guards against a vacuous test: fails if the subtree under test never built.
void expectBuilt(Type widgetType) {
  expect(
    find.byType(widgetType),
    findsOneWidget,
    reason: '$widgetType did not build — assertions about it would be meaningless',
  );
}

class _PreloadedLocalizations extends LocalizationsDelegate<AppLocalizations> {
  const _PreloadedLocalizations(this._loaded);

  final AppLocalizations _loaded;

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(_loaded);

  @override
  bool shouldReload(_) => false;
}
