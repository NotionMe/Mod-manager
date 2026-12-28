import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/addons/addon_store.dart';
import 'package:zenith/services/addons/reshade/reshade_store.dart';
import 'package:zenith/services/api_service.dart';
import 'package:zenith/services/loadout_store.dart';
import 'package:zenith/services/log/logger.dart';
import 'package:zenith/utils/dev_sandbox.dart';
import 'package:zenith/utils/path_helper.dart';

import 'support/failure_log_sink.dart';

/// **Suite-wide set-up.** Flutter runs this before `main()` in every test file
/// under `test/`, one isolate per file — there is nothing to import and nothing
/// to remember, which is the whole reason the guard lives here.
///
/// It closes the hole left by `ApiService.useLibraryForTests` being opt-in.
/// That method protects the tests that call it; this makes the tests that
/// *don't* fail loudly instead of quietly reading the developer's own
/// `<appData>/config.json` and scanning their real mod folder.
/// The loadouts store does the same for `<appData>/loadouts.json`, the addons store for `<appData>/addons.json`,
/// and ReShade's for `<appData>/reshade.json`.
/// Nothing has to be reset between tests: a store keeps its state in itself, and every test makes its own over a temp folder.
///
/// Every test starts as a release build with its app data in a fresh temp folder, so it reaches neither the real
/// app data nor the development sandbox. A test that wants a development build or a folder of its own sets that in
/// its own set-up.
///
/// It also gives every test a log that prints only when the test fails ([FailureLogSink]).
/// A test that installs its own router keeps it, since a file's own set-up runs after this one.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  ApiService.refuseRealLibraryInTests();
  LoadoutStore.refuseDefaultPathInTests();
  AddonStore.refuseDefaultPathInTests();
  ReShadeStore.refuseDefaultPathInTests();
  final appDataFolders = <Directory>[];
  setUp(() {
    DevSandbox.overrideForTests(active: false);
    final appData = Directory.systemTemp.createTempSync('zenith_test_appdata');
    appDataFolders.add(appData);
    PathHelper.useAppDataForTests(appData.path);
    Log.install(LogRouter(sinks: [FailureLogSink()]));
  });
  tearDownAll(() {
    for (final folder in appDataFolders) {
      if (folder.existsSync()) folder.deleteSync(recursive: true);
    }
  });
  await testMain();
}
