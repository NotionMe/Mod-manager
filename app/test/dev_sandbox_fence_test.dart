import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/screens/first_run/first_run_flow.dart';
import 'package:zenith/screens/first_run/first_run_setup.dart';
import 'package:zenith/services/api_service.dart';
import 'package:zenith/services/config_service.dart';
import 'package:zenith/utils/dev_sandbox.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_first_run.dart';

/// **The fence.** A development build refuses a library or ZZMI folder outside its sandbox, wherever one is chosen.
void main() {
  late Directory root;
  late Directory outside;
  late String sandboxZzmi;
  late String sandboxLibrary;

  setUp(() {
    root = Directory.systemTemp.createTempSync('zenith_fence_root_');
    outside = Directory.systemTemp.createTempSync('zenith_fence_outside_');
    addTearDown(() {
      root.deleteSync(recursive: true);
      outside.deleteSync(recursive: true);
    });
    sandboxZzmi = p.join(root.path, 'XXMI', 'ZZMI');
    sandboxLibrary = p.join(root.path, 'library');
    DevSandbox.overrideForTests(active: true, root: root.path);
  });

  Matcher refused(String folder) => isA<OutsideDevSandbox>()
      .having((r) => r.folder, 'folder', folder)
      .having((r) => r.root, 'root', root.path);

  test('a library outside the sandbox is refused', () async {
    final library = p.join(outside.path, 'lib');
    await expectLater(ApiService.refuseOverlappingLibrary(library, sandboxZzmi), throwsA(refused(library)));
  });

  test('a ZZMI folder outside the sandbox is refused', () async {
    final zzmi = p.join(outside.path, 'ZZMI');
    await expectLater(ApiService.refuseOverlappingLibrary(sandboxLibrary, zzmi), throwsA(refused(zzmi)));
  });

  test('both folders inside the sandbox pass', () async {
    await ApiService.refuseOverlappingLibrary(sandboxLibrary, sandboxZzmi);
  });

  group('the Mods and shader folders worked out from ZZMI', () {
    /// A ZZMI folder in the sandbox with a `d3dx.ini` holding [ini], and a `Mods` folder unless [mods] is false.
    void makeZzmi({String ini = '', bool mods = true}) {
      Directory(sandboxZzmi).createSync(recursive: true);
      File(p.join(sandboxZzmi, 'd3dx.ini')).writeAsStringSync(ini);
      if (mods) Directory(p.join(sandboxZzmi, 'Mods')).createSync();
    }

    Future<ConfigService> savedConfig() async {
      SharedPreferences.setMockInitialValues({});
      final config = ConfigService(await SharedPreferences.getInstance(), configFile: File(p.join(root.path, 'c.json')));
      await config.setPaths(sandboxLibrary, sandboxZzmi);
      await config.setFirstRunComplete();
      return config;
    }

    test('a Mods folder that is a link out is refused at save, by its own path', () async {
      makeZzmi(mods: false);
      final mods = p.join(sandboxZzmi, 'Mods');
      Link(mods).createSync(outside.path);
      await expectLater(ApiService.refuseOverlappingLibrary(sandboxLibrary, sandboxZzmi), throwsA(refused(mods)));
    });

    test('a ShaderFixes folder that is a link out is refused at save', () async {
      makeZzmi();
      final shaders = p.join(sandboxZzmi, 'ShaderFixes');
      Link(shaders).createSync(outside.path);
      await expectLater(ApiService.refuseOverlappingLibrary(sandboxLibrary, sandboxZzmi), throwsA(refused(shaders)));
    });

    test('an override_directory outside the sandbox is refused at save', () async {
      final shaders = p.join(outside.path, 'ShaderFixes');
      makeZzmi(ini: '[Rendering]\noverride_directory = $shaders\n');
      await expectLater(ApiService.refuseOverlappingLibrary(sandboxLibrary, sandboxZzmi), throwsA(refused(shaders)));
    });

    test('a normal ZZMI folder in the sandbox passes, at save and at startup', () async {
      makeZzmi(ini: '[Rendering]\noverride_directory = ShaderFixes\n');
      await ApiService.refuseOverlappingLibrary(sandboxLibrary, sandboxZzmi);

      final config = await savedConfig();
      expect(await ApiService.dropPathsOutsideSandbox(config), isFalse);
      expect(config.zzmiPath, sandboxZzmi);
    });

    test('a Mods folder that is a link out clears the paths at startup', () async {
      makeZzmi(mods: false);
      Link(p.join(sandboxZzmi, 'Mods')).createSync(outside.path);
      final config = await savedConfig();

      expect(await ApiService.dropPathsOutsideSandbox(config), isTrue);
      expect(config.zzmiPath, isNull);
      expect(config.isFirstRun, isTrue);
    });

    test('a shader folder outside the sandbox clears the paths at startup', () async {
      makeZzmi(ini: '[Rendering]\noverride_directory = ${p.join(outside.path, 'ShaderFixes')}\n');
      final config = await savedConfig();

      expect(await ApiService.dropPathsOutsideSandbox(config), isTrue);
      expect(config.zzmiPath, isNull);
    });

    test('a library holding a mod named Mods that links out still passes', () async {
      makeZzmi();
      Directory(sandboxLibrary).createSync(recursive: true);
      Link(p.join(sandboxLibrary, 'Mods')).createSync(outside.path);
      await ApiService.refuseOverlappingLibrary(sandboxLibrary, sandboxZzmi);
      expect(await ApiService.dropPathsOutsideSandbox(await savedConfig()), isFalse);
    });
  });

  test('a release build lets folders outside the sandbox through', () async {
    DevSandbox.overrideForTests(active: false, root: root.path);
    await ApiService.refuseOverlappingLibrary(p.join(outside.path, 'lib'), p.join(outside.path, 'ZZMI'));
  });

  test('one folder is fenced on its own, as a first-run pick is', () async {
    final picked = p.join(outside.path, 'ZZMI');
    await expectLater(ApiService.refuseFolderOutsideSandbox(picked), throwsA(refused(picked)));
    await ApiService.refuseFolderOutsideSandbox(sandboxZzmi);
  });

  test("first run's picks go through that fence", () {
    expect(FirstRunSeams(platform: FakeFirstRunPlatform()).fence, ApiService.refuseFolderOutsideSandbox);
  });

  test('a library change in Settings is refused before anything is saved', () async {
    final library = p.join(outside.path, 'lib');
    await expectLater(
      ApiService.updateConfig(modsPath: library, zzmiPath: sandboxZzmi),
      throwsA(refused(library)),
    );
  });

  test('first run passes the refusal on as it is, not as a failed write', () async {
    final library = p.join(outside.path, 'lib');
    final made = <String>[];
    final writers = FirstRunWriters(
      checkLibrary: (library, zzmi) async => throw OutsideDevSandbox(library, root.path),
      makeLibrary: (library) async => made.add(library),
      language: (_) async {},
      paths: ({required modsPath, required zzmiPath}) async {},
      launchSetting: (_, _) async {},
      useUmu: (_) async {},
    );

    await expectLater(
      writeFirstRunSetup(FirstRunSetup(language: 'en', zzmiPath: sandboxZzmi, libraryPath: library), writers),
      throwsA(refused(library)),
    );
    expect(made, isEmpty);
  });
}
