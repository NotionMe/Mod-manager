@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/services/wine_prefixes.dart';
import 'package:mod_manager_flutter/services/zzmi_search.dart';
import 'package:mod_manager_flutter/utils/dev_sandbox.dart';
import 'package:path/path.dart' as p;

import 'support/log_capture.dart';

/// First run's ZZMI search (`docs/first-run.md` §3): where it looks, which folder an XXMI Launcher uses, when an
/// install was last used, and which card is recommended.
void main() {
  late Directory home;

  setUp(() {
    home = Directory.systemTemp.createTempSync('zzz_zzmi_search_');
    addTearDown(() => home.deleteSync(recursive: true));
  });

  String inHome(String relative) => p.join(home.path, relative);

  void touch(String path, [String contents = '']) => File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(contents);

  /// A ZZMI folder at [path], with a Mods folder holding [mods] folders unless [mods] is null.
  void zzmiAt(String path, {int? mods = 0}) {
    touch(p.join(path, 'd3dx.ini'), '[Rendering]\n');
    if (mods == null) return;
    Directory(p.join(path, 'Mods')).createSync(recursive: true);
    for (var i = 0; i < mods; i++) {
      Directory(p.join(path, 'Mods', 'mod $i')).createSync();
    }
  }

  /// An XXMI Launcher folder at [path], with [config] as its config file when given.
  void launcherAt(String path, {Object? config}) {
    touch(p.join(path, 'Resources', 'Bin', 'XXMI Launcher.exe'));
    if (config != null) touch(p.join(path, 'XXMI Launcher Config.json'), config is String ? config : jsonEncode(config));
  }

  Map<String, Object?> configWith(String folder) => {
        'Launcher': {'active_importer': 'ZZMI'},
        'Importers': {
          'ZZMI': {
            'Importer': {'importer_folder': folder},
          },
        },
      };

  Future<List<ZzmiInstall>> search({List<String> prefixes = const []}) async =>
      searchZzmiInstalls(await linuxZzmiPlaces(home: home.path, prefixes: prefixes));

  group("the XXMI Launcher's importer_folder", () {
    test('is ZZMI/ when the config is missing, unreadable or says nothing', () async {
      final launcher = inHome('XXMI Launcher');
      launcherAt(launcher);
      expect(await xxmiImporterFolder(launcher, throughWine: true), p.join(launcher, 'ZZMI'));

      touch(p.join(launcher, 'XXMI Launcher Config.json'), '{not json');
      expect(await xxmiImporterFolder(launcher, throughWine: true), p.join(launcher, 'ZZMI'));

      touch(p.join(launcher, 'XXMI Launcher Config.json'), jsonEncode(configWith('')));
      expect(await xxmiImporterFolder(launcher, throughWine: true), p.join(launcher, 'ZZMI'));

      touch(p.join(launcher, 'XXMI Launcher Config.json'), jsonEncode({'Importers': {'GIMI': {}}}));
      expect(await xxmiImporterFolder(launcher, throughWine: true), p.join(launcher, 'ZZMI'));
    });

    test('is relative to the launcher folder, or absolute', () async {
      final launcher = inHome('XXMI Launcher');
      launcherAt(launcher, config: configWith(r'Importers\ZZMI'));
      expect(await xxmiImporterFolder(launcher, throughWine: true), p.join(launcher, 'Importers', 'ZZMI'));

      launcherAt(launcher, config: configWith(inHome('elsewhere/ZZMI')));
      expect(await xxmiImporterFolder(launcher, throughWine: true), inHome('elsewhere/ZZMI'));
    });

    test("a Windows path is mapped through the prefix's drive letters, and falls back to ZZMI/ when it can't be",
        () async {
      final wine = inHome('Games/umu/umu-zenlesszonezero');
      final launcher = p.join(wine, 'drive_c', 'XXMI Launcher');
      Directory(p.join(wine, 'dosdevices')).createSync(recursive: true);
      Link(p.join(wine, 'dosdevices', 'c:')).createSync('../drive_c');
      Link(p.join(wine, 'dosdevices', 'z:')).createSync('/');

      launcherAt(launcher, config: configWith(r'C:\Games\ZZMI'));
      expect(await xxmiImporterFolder(launcher, throughWine: true), p.join(wine, 'drive_c', 'Games', 'ZZMI'));

      launcherAt(launcher, config: configWith('Z:${inHome('elsewhere/ZZMI')}'));
      expect(await xxmiImporterFolder(launcher, throughWine: true), inHome('elsewhere/ZZMI'));

      launcherAt(launcher, config: configWith('D:/ZZMI'));
      expect(await xxmiImporterFolder(launcher, throughWine: true), p.join(launcher, 'ZZMI'), reason: 'no d: letter');

      final outside = inHome('XXMI Launcher');
      launcherAt(outside, config: configWith('C:/XXMI/ZZMI'));
      expect(await xxmiImporterFolder(outside, throughWine: true), p.join(outside, 'ZZMI'), reason: 'in no prefix');
    });
  });

  group('the last ZZMI launch in the log', () {
    test('is the last Launch() line while ZZMI is the loaded package', () {
      const log = '2026-11-01 10:00:00,000 123456 root INFO ApplicationEvents.Launch()\n'
          '2026-11-02 18:00:00,000 123456 root INFO Loaded package: ZZMI\n'
          '2026-11-02 18:00:05,250 123456 root INFO ApplicationEvents.Launch()\r\n'
          '2026-11-02 18:00:09,000 123456 root INFO ApplicationEvents.Ready()\n'
          '2026-11-03 09:00:00,000 654321 root INFO Loaded package: ZZMI\n'
          '  2026-11-03 09:01:02,345 654321 root INFO ApplicationEvents.Launch()  \n'
          '2026-11-04 12:00:00,000 111111 root INFO Loaded package: GIMI\n'
          '2026-11-04 12:00:01,000 111111 root INFO ApplicationEvents.Launch()\n';
      expect(lastZzmiLaunchIn(log), DateTime(2026, 11, 3, 9, 1, 2, 345));
    });

    test('skips a launch line without a time, and is null with no ZZMI launch', () {
      const log = '2026-11-02 18:00:00,000 123456 root INFO Loaded package: ZZMI\n'
          '2026-11-02 18:00:05,250 123456 root INFO ApplicationEvents.Launch()\n'
          'garbage ApplicationEvents.Launch()\n'
          '2026-11-02 18:00:0 123456 root INFO ApplicationEvents.Launch()\n'
          'Loaded package: nothing it knows\n';
      expect(lastZzmiLaunchIn(log), DateTime(2026, 11, 2, 18, 0, 5, 250));
      expect(lastZzmiLaunchIn('2026-11-04 12:00:00,000 1 root INFO Loaded package: WWMI\n'
          '2026-11-04 12:00:01,000 1 root INFO ApplicationEvents.Launch()\n'), isNull);
      expect(lastZzmiLaunchIn(''), isNull);
    });
  });

  test('finds each kind of install with its evidence', () async {
    final wine = inHome('Games/lutris-zzz');
    Directory(p.join(wine, 'drive_c')).createSync(recursive: true);

    final launcher = inHome('Games/XXMI Launcher');
    launcherAt(launcher);
    zzmiAt(p.join(launcher, 'ZZMI'), mods: 2);
    Link(p.join(launcher, 'ZZMI', 'Mods', 'linked')).createSync(inHome('somewhere'));
    Link(p.join(launcher, 'ZZMI', 'Mods', 'DISABLED.zenith.relink.x')).createSync(inHome('somewhere'));
    touch(p.join(launcher, 'ZZMI', 'Mods', 'readme.txt'));
    touch(p.join(launcher, 'XXMI Launcher Log.txt'),
        '2026-12-01 20:30:00,000 000001 root INFO Loaded package: ZZMI\n'
        '2026-12-01 20:30:10,000 000001 root INFO ApplicationEvents.Launch()\n');

    final standalone = p.join(wine, 'drive_c', 'XXMI-ZZMI');
    touch(p.join(standalone, '3DMigoto Loader.exe'));
    zzmiAt(standalone, mods: null);
    final ran = DateTime(2026, 10, 5, 8, 0);
    File(p.join(standalone, 'd3d11_log.txt'))
      ..createSync()
      ..setLastModifiedSync(ran);

    final twintail = inHome('.var/app/app.twintaillauncher.ttl/data/twintaillauncher/extras/xxmi/zzmi');
    zzmiAt(twintail);

    final found = await search(prefixes: [wine]);
    expect([for (final i in found) (i.path, i.kind, i.hasD3dx, i.modsFolder, i.modCount, i.lastUsed)], [
      (p.join(launcher, 'ZZMI'), ZzmiInstallKind.xxmiLauncher, true, ZzmiModsFolder.hasMods, 3,
          DateTime(2026, 12, 1, 20, 30, 10)),
      (standalone, ZzmiInstallKind.standalone, true, ZzmiModsFolder.missing, 0, ran),
      (twintail, ZzmiInstallKind.twintail, true, ZzmiModsFolder.empty, 0, null),
    ]);
  });

  test('looks inside every prefix, at drive_c/XXMI* and the users\' Roaming folders', () async {
    final compat = inHome('.local/share/Steam/steamapps/compatdata/1001/pfx');
    final roaming = p.join(compat, 'drive_c', 'users', 'steamuser', 'AppData', 'Roaming', 'XXMI Launcher');
    launcherAt(roaming);
    zzmiAt(p.join(roaming, 'ZZMI'));
    final quick = p.join(compat, 'drive_c', 'XXMI');
    launcherAt(quick);
    zzmiAt(p.join(quick, 'ZZMI'));
    // Not one of the places: found only by choosing it.
    final elsewhere = p.join(compat, 'drive_c', 'Mods', 'ZZMI');
    touch(p.join(elsewhere, '3DMigoto Loader.exe'));
    zzmiAt(elsewhere);

    final found = await search(prefixes: await findWinePrefixes(home: home.path));
    expect([for (final i in found) i.path], [p.join(quick, 'ZZMI'), p.join(roaming, 'ZZMI')]);
  });

  test('a folder reached by two paths is listed once', () async {
    final launcher = inHome('Games/XXMI Launcher');
    launcherAt(launcher);
    zzmiAt(p.join(launcher, 'ZZMI'));
    Link(inHome('XXMI Launcher')).createSync(launcher);

    expect(await search(), hasLength(1));
  });

  test("a launcher whose ZZMI folder has no d3dx.ini isn't listed", () async {
    launcherAt(inHome('Games/XXMI Launcher'));
    Directory(inHome('Games/XXMI Launcher/ZZMI/Mods')).createSync(recursive: true);

    expect(await search(), isEmpty);
  });

  group('in a development build', () {
    late String root;
    late String xxmi;

    setUp(() {
      root = inHome('.local/share/zenith-dev');
      xxmi = p.join(root, 'XXMI');
      DevSandbox.overrideForTests(active: true, root: root);
    });

    test("looks only in the sandbox's XXMI folder", () async {
      launcherAt(xxmi);
      zzmiAt(p.join(xxmi, 'ZZMI'));
      final real = inHome('Games/XXMI Launcher');
      launcherAt(real);
      zzmiAt(p.join(real, 'ZZMI'));

      final found = await searchZzmiInstalls(devSandboxZzmiPlaces(xxmi: xxmi, throughWine: true));
      expect([for (final i in found) i.path], [p.join(xxmi, 'ZZMI')]);
      expect(await searchDevSandboxZzmi(xxmi: xxmi, throughWine: true), hasLength(1));
    });

    test('an XXMI folder that is a link to an install outside the sandbox is not listed', () async {
      final real = inHome('Games/XXMI Launcher');
      launcherAt(real);
      zzmiAt(p.join(real, 'ZZMI'));
      Directory(root).createSync(recursive: true);
      Link(xxmi).createSync(real);

      expect(await searchDevSandboxZzmi(xxmi: xxmi, throughWine: true), isEmpty);
    });

    test('an XXMI config pointing its ZZMI folder outside the sandbox is not listed', () async {
      final outside = inHome('elsewhere/ZZMI');
      zzmiAt(outside);
      launcherAt(xxmi, config: configWith(outside));

      expect(await searchDevSandboxZzmi(xxmi: xxmi, throughWine: false), isEmpty);
    });

    test('an install outside the sandbox is dropped before anything in it is read', () async {
      final real = inHome('Games/XXMI Launcher');
      launcherAt(real);
      zzmiAt(p.join(real, 'ZZMI'), mods: 2);
      Directory(root).createSync(recursive: true);
      Link(xxmi).createSync(real);
      final log = LogCapture.install();

      await searchDevSandboxZzmi(xxmi: xxmi, throughWine: true);
      expect(log.withMessage('zzmi installs found'), isEmpty, reason: 'a linked XXMI folder is never searched');
      expect([for (final r in log.withMessage('zzmi install outside the development sandbox skipped')) r.fields['zzmi']],
          [xxmi]);

      Link(xxmi).deleteSync();
      launcherAt(xxmi, config: configWith(p.join(real, 'ZZMI')));
      log.records.clear();

      await searchDevSandboxZzmi(xxmi: xxmi, throughWine: false);
      expect([for (final r in log.withMessage('zzmi installs found')) r.fields['count']], [0]);
      expect([for (final r in log.withMessage('zzmi install outside the development sandbox skipped')) r.fields['zzmi']],
          [p.join(real, 'ZZMI')]);
    });
  });

  group('a chosen folder', () {
    test('is resolved as Settings resolves it, with its last use', () async {
      final launcher = inHome('Apps/XXMI Launcher');
      launcherAt(launcher);
      zzmiAt(p.join(launcher, 'ZZMI'), mods: 1);
      touch(p.join(launcher, 'XXMI Launcher Log.txt'),
          '2026-12-01 20:30:00,000 000001 root INFO Loaded package: ZZMI\n'
          '2026-12-01 20:30:10,000 000001 root INFO ApplicationEvents.Launch()\n');

      final chosen = await describeChosenZzmi(launcher);
      expect(chosen.kind, ZzmiInstallKind.chosen);
      expect(chosen.path, p.join(launcher, 'ZZMI'));
      expect(chosen.modCount, 1);
      expect(chosen.lastUsed, DateTime(2026, 12, 1, 20, 30, 10));
    });

    test('without d3dx.ini is kept as picked', () async {
      final picked = inHome('Random');
      Directory(picked).createSync();

      final chosen = await describeChosenZzmi(picked);
      expect(chosen.path, picked);
      expect(chosen.hasD3dx, isFalse);
      expect(chosen.modsFolder, ZzmiModsFolder.missing);
    });
  });

  group('Recommended', () {
    ZzmiInstall install(String path, [DateTime? used]) => ZzmiInstall(
          path: path,
          kind: ZzmiInstallKind.xxmiLauncher,
          hasD3dx: true,
          modsFolder: ZzmiModsFolder.empty,
          modCount: 0,
          lastUsed: used,
        );

    test('is the install used most recently, when two or more are found', () {
      final installs = [install('/a', DateTime(2026, 3)), install('/b'), install('/c', DateTime(2026, 11))];
      expect(recommendedZzmiInstall(installs), 2);
      expect(preselectedZzmiInstall(installs), 2);
    });

    test('is none with one install or no times, and one install is still preselected', () {
      expect(recommendedZzmiInstall([install('/a', DateTime(2026, 3))]), isNull);
      expect(preselectedZzmiInstall([install('/a', DateTime(2026, 3))]), 0);
      expect(recommendedZzmiInstall([install('/a'), install('/b')]), isNull);
      expect(preselectedZzmiInstall([install('/a'), install('/b')]), isNull);
      expect(preselectedZzmiInstall(const []), isNull);
    });
  });
}
