import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/core/palette.dart';
import 'package:zenith/services/api_service.dart';
import 'package:zenith/utils/dev_sandbox.dart';
import 'package:zenith/utils/path_helper.dart';
import 'package:zenith/utils/state_providers.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/test_container.dart';

/// What [ApiService.initialize] reads at startup, and what a development build refuses to take from it.
/// It runs the real initialize over the temp app-data folder the suite gives every test.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late String sandbox;
  late File config;
  late ProviderContainer container;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('zenith_startup');
    sandbox = p.join(temp.path, 'sandbox');
    config = File(p.join(PathHelper.getAppDataPath(), 'config.json'));
    container = testContainer();
    ApiService.resetForTests();
    ApiService.allowInitializeForTests();
    addTearDown(() {
      container.dispose();
      ApiService.resetForTests();
      ApiService.refuseRealLibraryInTests();
      temp.deleteSync(recursive: true);
    });
  });

  void developmentBuild() => DevSandbox.overrideForTests(active: true, root: sandbox);

  String folder(String path) => (Directory(path)..createSync(recursive: true)).path;

  void writeConfig({required String library, required String zzmi}) =>
      config.writeAsStringSync(jsonEncode({'mods_path': library, 'zzmi_path': zzmi, 'language': 'uk'}));

  test('a release build reads the platform settings store', () async {
    SharedPreferences.setMockInitialValues({'language': 'uk'});

    await ApiService.initialize(container: container);

    expect(container.read(localeProvider).languageCode, 'uk');
  });

  Future<ProviderContainer> restart() async {
    ApiService.resetForTests();
    ApiService.allowInitializeForTests();
    // Only config.json is left, as after a move to another machine.
    SharedPreferences.setMockInitialValues({});
    final next = testContainer();
    addTearDown(next.dispose);
    await ApiService.initialize(container: next);
    return next;
  }

  test('the check for a new version at the start stays off after a restart', () async {
    await ApiService.initialize(container: container);
    expect(container.read(appUpdateCheckOnLaunchProvider), isTrue);

    await ApiService.setAppUpdateCheckOnLaunch(false);
    expect(container.read(appUpdateCheckOnLaunchProvider), isFalse);

    final next = await restart();
    expect(next.read(appUpdateCheckOnLaunchProvider), isFalse);
  });

  test("the user's own accent survives a restart, also while another one is on", () async {
    const own = OwnAccent(0xFF8A5C);
    await ApiService.initialize(container: container);
    // Not waited for one by one, as while the colour is being picked.
    await Future.wait([ApiService.setAccent(const OwnAccent(0x123456)), ApiService.setAccent(own)]);
    var next = await restart();
    expect((next.read(accentProvider), next.read(ownAccentProvider)), (own, own));

    await ApiService.setAccent(AccentChoice.lime);
    next = await restart();
    expect((next.read(accentProvider), next.read(ownAccentProvider)), (AccentChoice.lime, own));
  });

  test('a development build leaves the platform settings store alone, since it is outside the sandbox', () async {
    SharedPreferences.setMockInitialValues({'language': 'uk'});
    developmentBuild();

    await ApiService.initialize(container: container);

    expect(container.read(localeProvider).languageCode, 'en');
  });

  test('a development build clears folders outside its sandbox at startup, and reopens first run', () async {
    developmentBuild();
    writeConfig(library: folder(p.join(temp.path, 'library')), zzmi: folder(p.join(temp.path, 'ZZMI')));

    await ApiService.initialize(container: container);

    expect(container.read(localeProvider).languageCode, 'uk', reason: 'the rest of config.json is still read');
    expect(container.read(modsPathProvider), isEmpty);
    expect(container.read(zzmiPathProvider), isEmpty);
    final saved = jsonDecode(config.readAsStringSync()) as Map<String, dynamic>;
    expect(saved['mods_path'] ?? '', isEmpty);
    expect(saved['zzmi_path'] ?? '', isEmpty);
    expect(saved['first_run'], isTrue);
  });

  test('a development build keeps folders inside its sandbox', () async {
    developmentBuild();
    final library = folder(p.join(sandbox, 'library'));
    final zzmi = folder(p.join(sandbox, 'XXMI', 'ZZMI'));
    writeConfig(library: library, zzmi: zzmi);

    await ApiService.initialize(container: container);

    expect(container.read(modsPathProvider), library);
    expect(container.read(zzmiPathProvider), zzmi);
  });
}
