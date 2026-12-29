import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zenith/main.dart';
import 'package:zenith/services/addons/addon_store.dart';
import 'package:zenith/services/addons/reshade/reshade_store.dart';
import 'package:zenith/services/api_service.dart';
import 'package:zenith/services/loadout_store.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/marketplace_providers.dart';
import 'package:zenith/utils/path_helper.dart';
import 'package:zenith/utils/state_providers.dart';

import '../support/fake_app_window.dart';

/// Runs [body] with the app open on the home folder that `design/tools/films/stage.py` made.
void stageTest(String name, Future<void> Function(WidgetTester tester, Stage stage) body) {
  testWidgets(name, (tester) async {
    debugDisableShadows = false;
    final environment = Platform.environment;
    await body(tester, await Stage._open(tester, environment['STAGE']!, environment['SHOTS']!));
    // The network client keeps its connections open for a while.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
    debugDisableShadows = true;
  }, timeout: const Timeout(Duration(minutes: 5)));
}

/// The real app over the stage's library.
class Stage {
  Stage._(this.tester, this.out);

  final WidgetTester tester;
  final Directory out;
  static const size = Size(1400, 900);

  static Future<Stage> _open(WidgetTester tester, String home, String out) async {
    await tester.binding.setSurfaceSize(size);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    FakeAppWindow();
    // The tests' own answers every request with a 400.
    HttpOverrides.global = null;
    PathHelper.useAppDataForTests('$home/app');
    SharedPreferences.setMockInitialValues({});
    ApiService.resetForTests();
    ApiService.allowInitializeForTests();
    await tester.runAsync(() async {
      final fonts = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
      for (final font in fonts) {
        final loader = FontLoader(font['family'] as String);
        for (final file in font['fonts'] as List) {
          loader.addFont(rootBundle.load(file['asset'] as String));
        }
        await loader.load();
      }
    });
    await tester.pumpWidget(
      ProviderScope(
        retry: noProviderRetry,
        overrides: [
          // The featured strip shows whatever is popular today, which is often too revealing for the README.
          topSubsProvider.overrideWith((ref) async => const []),
          loadoutStoreProvider.overrideWithValue(LoadoutStore(path: '$home/app/loadouts.json')),
          addonStoreProvider.overrideWithValue(AddonStore(path: '$home/app/addons.json')),
          reShadeStoreProvider.overrideWithValue(ReShadeStore(path: '$home/app/reshade.json')),
        ],
        child: const MyApp(),
      ),
    );
    final stage = Stage._(tester, Directory(out)..createSync(recursive: true));
    await stage.wait(60);
    return stage;
  }

  Finder character(String id) => find.byKey(ValueKey('character_$id')).first;

  bool shows(Finder finder) => finder.evaluate().isNotEmpty;

  /// Lets files, pictures and saves finish while the app's clock stands still.
  Future<void> settle() async {
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump(Duration.zero);
    }
  }

  /// Waits for [ready] while the app's clock stands still, then [settle]s.
  Future<void> until(bool Function() ready, String what) async {
    final watch = Stopwatch()..start();
    while (!ready()) {
      if (watch.elapsed > const Duration(seconds: 25)) {
        await shoot('stuck');
        throw StateError('Waited too long for $what');
      }
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(Duration.zero);
    }
    await settle();
  }

  /// Lets files, pictures and saves finish, with the app's own clock going along.
  Future<void> wait([int times = 12]) async {
    for (var i = 0; i < times; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  /// Saves the window as `<name>.png`.
  Future<void> shoot(String name) async {
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    await tester.runAsync(() async {
      final image = await layer.toImage(Offset.zero & size, pixelRatio: 1);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${out.path}/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
      image.dispose();
    });
  }
}
