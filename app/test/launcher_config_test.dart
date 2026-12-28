@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/services/addons/reshade/launcher_config.dart';
import 'package:zenith/services/shader_fixes/zzmi_layout.dart';
import 'package:zenith/utils/dev_sandbox.dart';

import 'support/launcher_settings.dart';

/// The part of the XXMI Launcher's settings that lists the libraries it loads into the game: what is written there
/// for ReShade, what comes back when it goes, and which launcher's file it is.
void main() {
  const ours =
      'ZZMI/d3dcompiler_47.dll\nZZMI/ReShade/ReShade64.asi\nZZMI/d3d11.dll';
  const untouched = untouchedLibraries;
  const players = LauncherLibraries(
    list: 'tools/x.dll',
    signature: 'signed x',
    enabled: true,
    mode: 'HOOK',
  );

  LauncherLibraries on(
    LauncherLibraries was, {
    String importerFolder = 'ZZMI/',
    bool throughWine = true,
  }) => withReShade(
    was,
    importerFolder: importerFolder,
    throughWine: throughWine,
  );
  LauncherLibraries off(
    LauncherLibraries now,
    LauncherLibraries original, {
    bool forGood = false,
  }) =>
      withoutReShade(now, original, importerFolder: 'ZZMI/', forGood: forGood);

  /// [now] after the player pressed Keep, or saved the settings in the launcher.
  LauncherLibraries signed(
    LauncherLibraries now, {
    String? list,
    String? mode,
    bool? enabled,
  }) => LauncherLibraries(
    list: list ?? now.list,
    signature: 'signed since',
    enabled: enabled ?? now.enabled,
    mode: mode ?? now.mode,
  );

  group('with ReShade', () {
    test('the list has the three files in order, on, and unsigned', () {
      expect(
        on(untouched),
        const LauncherLibraries(
          list: ours,
          signature: '',
          enabled: true,
          mode: 'DIRECT',
        ),
      );
    });

    test("Windows doesn't need the compiler", () {
      expect(
        on(untouched, throughWine: false).list,
        'ZZMI/ReShade/ReShade64.asi\nZZMI/d3d11.dll',
      );
    });

    test("the player's lines come after ours, and none is there twice", () {
      final now = on(
        const LauncherLibraries(
          list: 'tools/x.dll\n\nzzmi\\D3D11.dll\ntools/y.dll',
          signature: 'signed',
          enabled: false,
          mode: 'HOOK',
        ),
      );
      expect(now.list, '$ours\ntools/x.dll\ntools/y.dll');
      expect(now.signature, isEmpty);
    });

    test('the lines start with the importer folder as it is written', () {
      expect(
        on(
          untouched,
          importerFolder: r'D:\XXMI\ZZMI\',
          throughWine: false,
        ).list,
        'D:\\XXMI\\ZZMI\\ReShade\\ReShade64.asi\nD:\\XXMI\\ZZMI\\d3d11.dll',
      );
      expect(
        on(untouched, importerFolder: 'D:/XXMI/ZZMI', throughWine: false).list,
        'D:/XXMI/ZZMI/ReShade/ReShade64.asi\nD:/XXMI/ZZMI/d3d11.dll',
        reason: "the launcher's own folder picker ends it without a slash",
      );
    });

    test('a list that is right already keeps its signature', () {
      final now = signed(on(players), enabled: false, mode: 'HOOK');
      final again = on(now);
      expect(again.list, now.list);
      expect(again.signature, 'signed since');
      expect(again.enabled, isTrue);
      expect(again.mode, 'DIRECT');
    });

    test("a list emptied by the launcher's Reset is written and unsigned", () {
      final again = on(signed(on(untouched), list: ''));
      expect(again.list, ours);
      expect(again.signature, isEmpty);
    });
  });

  group('off', () {
    test('without lines of the player, the list and signature stay', () {
      final now = signed(on(untouched));
      expect(
        off(now, untouched),
        LauncherLibraries(
          list: ours,
          signature: now.signature,
          enabled: false,
          mode: 'HOOK',
        ),
      );
    });

    test('before the launcher has asked about the list, it goes again', () {
      expect(off(on(untouched), untouched), untouched);
    });

    test('with lines of the player, all four values are back', () {
      expect(off(signed(on(players)), players), players);
      const theirD3d11 = LauncherLibraries(
        list: 'ZZMI/d3d11.dll\n\ntools/x.dll',
        signature: 'signed theirs',
        enabled: false,
        mode: 'SKIP',
      );
      expect(off(signed(on(theirD3d11)), theirD3d11), theirD3d11);
    });
  });

  group('off for good', () {
    test('all four original values are back, also after off', () {
      final now = signed(on(untouched));
      expect(off(now, untouched, forGood: true), untouched);
      expect(off(off(now, untouched), untouched, forGood: true), untouched);
      expect(off(signed(on(players)), players, forGood: true), players);
    });

    test("a line the player added since stays, and still loads", () {
      final now = signed(on(untouched), list: '$ours\ntools/new.dll');
      expect(
        off(now, untouched, forGood: true),
        const LauncherLibraries(
          list: 'tools/new.dll',
          signature: '',
          enabled: true,
          mode: 'HOOK',
        ),
      );
      expect(
        off(
          signed(on(players), list: '$ours\ntools/x.dll\ntools/new.dll'),
          players,
          forGood: true,
        ).list,
        'tools/x.dll\ntools/new.dll',
      );
    });

    test("a line of their own that the player removed since stays away", () {
      const two = LauncherLibraries(
        list: 'tools/x.dll\ntools/y.dll',
        signature: 'signed two',
        enabled: true,
        mode: 'HOOK',
      );
      final now = signed(on(two), list: '$ours\ntools/y.dll');
      expect(off(now, two, forGood: true).list, 'tools/y.dll');
    });

    test('a mode the player changed since stays', () {
      final now = signed(on(untouched), mode: 'SKIP');
      expect(off(now, untouched, forGood: true).mode, 'SKIP');
    });

    test("after the launcher's Reset, the player's own lines are back", () {
      final now = signed(on(players), list: '');
      expect(off(now, players, forGood: true), players);
    });

    test('a list the launcher signed without ReShade keeps that signature', () {
      final now = signed(on(untouched), list: 'tools/new.dll');
      expect(off(now, untouched, forGood: true).signature, 'signed since');
    });
  });

  test(
    'ReShade is listed while its file is in the list and the list is on',
    () {
      bool listed(LauncherLibraries now) =>
          listsReShade(now, importerFolder: 'ZZMI/');
      final now = on(players);
      expect(listed(now), isTrue);
      expect(listed(signed(now, list: r'zzmi\reshade\reshade64.asi')), isTrue);
      expect(listed(signed(now, enabled: false)), isFalse);
      expect(listed(signed(now, list: '')), isFalse);
      expect(listed(signed(now, list: 'other/ReShade64.asi')), isFalse);
      expect(listed(players), isFalse);
    },
  );

  group('the file', () {
    late String root;
    late String launcher;
    late String zzmi;

    setUp(() {
      final temp = Directory.systemTemp.createTempSync('zenith_launcher_');
      addTearDown(() => temp.deleteSync(recursive: true));
      root = temp.resolveSymbolicLinksSync();
      launcher = p.join(root, 'XXMI');
      zzmi = p.join(launcher, 'ZZMI');
    });

    Future<LauncherConfig?> find({
      String? of,
      String chosen = '',
      String winePrefix = '',
    }) => LauncherConfig.of(
      of ?? zzmi,
      launchTarget: chosen,
      winePrefix: winePrefix,
      throughWine: true,
    );

    test('is read: version, importer folder and the four values', () async {
      writeLauncher(launcher, launcherSettings(libraries: players));
      final config = (await find())!;
      expect(config.path, launcherSettingsIn(launcher).path);
      expect(config.version, '2.5.0');
      expect(config.importerFolder, 'ZZMI/');
      expect(config.gameFolder, isNull);
      expect(config.libraries, players);
    });

    test(
      'of an older launcher, without the four values, is read too',
      () async {
        writeLauncher(
          launcher,
          jsonEncode({
            'Packages': {
              'packages': {
                'Launcher': {'deployed_version': '1.0.0'},
              },
            },
            'Importers': {
              'ZZMI': {
                'Importer': {'importer_folder': 'ZZMI/'},
              },
            },
          }),
        );
        final config = (await find())!;
        expect(config.version, '1.0.0');
        expect(config.libraries, untouched);
        final before = launcherSettingsIn(launcher).readAsStringSync();
        await expectLater(config.write(players), throwsFormatException);
        expect(launcherSettingsIn(launcher).readAsStringSync(), before);
      },
    );

    test("has the game's folder, through the Wine prefix", () async {
      final prefix = p.join(root, 'prefix');
      Directory(p.join(prefix, 'drive_c')).createSync(recursive: true);
      Directory(p.join(prefix, 'dosdevices')).createSync();
      Link(p.join(prefix, 'dosdevices', 'z:')).createSync('/');
      final game = p.join(root, 'ZenlessZoneZero Game');
      Directory(game).createSync();

      writeLauncher(
        launcher,
        launcherSettings(gameFolder: 'Z:${game.replaceAll('/', r'\')}'),
      );
      expect((await find(winePrefix: prefix))!.gameFolder, game);
      expect((await find())!.gameFolder, isNull, reason: 'no prefix known');

      final proton = p.join(root, 'compatdata');
      Directory(proton).createSync();
      Directory(prefix).renameSync(p.join(proton, 'pfx'));
      expect((await find(winePrefix: proton))!.gameFolder, game);

      Directory(game).deleteSync();
      expect((await find(winePrefix: proton))!.gameFolder, isNull);
    });

    test("isn't taken from a launcher that uses another ZZMI", () async {
      final other = p.join(root, 'other', 'ZZMI');
      Directory(other).createSync(recursive: true);
      writeLauncher(launcher, launcherSettings(importerFolder: other));
      expect(await find(), isNull);
      expect(
        await find(of: other),
        isNull,
        reason: 'it is not beside the other one, and not chosen either',
      );
    });

    test(
      'is that of the chosen launcher, or else of the one beside ZZMI',
      () async {
        final elsewhere = p.join(root, 'elsewhere');
        writeLauncher(launcher, launcherSettings());
        writeLauncher(elsewhere, launcherSettings(importerFolder: zzmi));
        final chosen = xxmiLauncherIn(elsewhere);
        expect(
          (await find(chosen: chosen))!.path,
          launcherSettingsIn(elsewhere).path,
        );
        final script = p.join(root, 'start.sh');
        expect(
          (await find(chosen: script))!.path,
          launcherSettingsIn(launcher).path,
        );

        File(xxmiLauncherIn(launcher)).deleteSync();
        expect(await find(chosen: script), isNull);
      },
    );

    test('is found through links', () async {
      writeLauncher(launcher, launcherSettings());
      final link = p.join(root, 'link');
      Link(link).createSync(launcher);
      final elsewhere = p.join(root, 'elsewhere');
      writeLauncher(
        elsewhere,
        launcherSettings(importerFolder: p.join(link, 'ZZMI')),
      );
      File(xxmiLauncherIn(launcher)).deleteSync();
      expect(await find(chosen: xxmiLauncherIn(elsewhere)), isNotNull);
    });

    test('that is missing or broken gives null', () async {
      writeLauncher(launcher, '{not json');
      expect(await find(), isNull);
      launcherSettingsIn(launcher).writeAsStringSync('[]');
      expect(await find(), isNull);
      launcherSettingsIn(launcher).deleteSync();
      expect(await find(), isNull);
    });

    test('outside the sandbox gives null in a development build', () async {
      writeLauncher(launcher, launcherSettings());
      final sandbox = p.join(root, 'sandbox');
      final inside = p.join(sandbox, 'XXMI');
      writeLauncher(inside, launcherSettings());
      DevSandbox.overrideForTests(active: true, root: sandbox);
      addTearDown(() => DevSandbox.overrideForTests(active: false));

      expect(await find(), isNull);
      expect(await find(of: p.join(inside, 'ZZMI')), isNotNull);

      launcherSettingsIn(inside).deleteSync();
      Link(launcherSettingsIn(inside).path)
          .createSync(launcherSettingsIn(launcher).path);
      expect(await find(of: p.join(inside, 'ZZMI')), isNull);
    });

    group('written', () {
      const wanted = LauncherLibraries(
        list: '$ours\nD:\\Ігри\\x.dll',
        signature: '',
        enabled: true,
        mode: 'DIRECT',
      );

      test('changes the four values and no other byte', () async {
        writeLauncher(launcher, launcherSettings(libraries: players));
        await (await find())!.write(wanted);

        final after = launcherSettingsIn(launcher).readAsStringSync();
        expect(after, launcherSettings(libraries: wanted));
        expect((await find())!.libraries, wanted);
        expect(
          Directory(launcher).listSync().map((e) => p.basename(e.path)),
          isNot(contains(endsWith('.tmp'))),
        );
      });

      test('leaves everything outside the four values as decoded', () async {
        writeLauncher(launcher, launcherSettings(libraries: players));
        Map<String, Object?> rest() {
          final json = jsonDecode(
            launcherSettingsIn(launcher).readAsStringSync(),
          );
          (json['Importers']['ZZMI']['Importer'] as Map)
            ..remove('extra_libraries')
            ..remove('extra_libraries_signature')
            ..remove('extra_libraries_enabled')
            ..remove('xxmi_dll_inject_mode');
          return json as Map<String, Object?>;
        }

        final before = rest();
        await (await find())!.write(wanted);
        expect(rest(), before);
      });

      test('keeps what the launcher saved since it was read', () async {
        writeLauncher(launcher, launcherSettings());
        final config = (await find())!;
        final file = launcherSettingsIn(launcher);
        file.writeAsStringSync(
          file.readAsStringSync().replaceAll(
            '"launch_count": 3',
            '"launch_count": 4',
          ),
        );
        await config.write(wanted);
        expect(
          '"launch_count": 4'.allMatches(file.readAsStringSync()),
          hasLength(2),
        );
      });

      test('goes into the file a link leads to', () async {
        writeLauncher(launcher, launcherSettings());
        final real = p.join(root, 'settings.json');
        launcherSettingsIn(launcher).renameSync(real);
        Link(launcherSettingsIn(launcher).path).createSync(real);
        await (await find())!.write(wanted);
        expect(
          FileSystemEntity.isLinkSync(launcherSettingsIn(launcher).path),
          isTrue,
        );
        expect((await find())!.libraries, wanted);
      });
    });
  });
}
