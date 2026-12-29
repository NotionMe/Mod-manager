@TestOn('linux')
library;

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/models/addon.dart';
import 'package:zenith/services/addons/addon_outcome.dart';
import 'package:zenith/services/addons/addon_versions.dart';
import 'package:zenith/services/addons/reshade/launcher_config.dart';
import 'package:zenith/services/addons/reshade/reshade_files.dart';
import 'package:zenith/services/addons/reshade/reshade_jobs.dart';
import 'package:zenith/services/addons/reshade/reshade_store.dart';
import 'package:zenith/services/addons/reshade/ui_list.dart';
import 'package:zenith/services/mod_manager_service.dart' show DeleteStatus;
import 'package:zenith/services/platform_service.dart' show TrashResult;
import 'package:zenith/services/shader_fixes/zzmi_layout.dart';
import 'package:zenith/services/writes_in_flight.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/dev_sandbox.dart';
import 'package:zenith/utils/game_watch.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/launcher_settings.dart';
import 'support/reshade_rig.dart';

const _ours =
    'ZZMI/d3dcompiler_47.dll\nZZMI/ReShade/ReShade64.asi\nZZMI/d3d11.dll';

/// What the launcher's settings have once ReShade is on and the player pressed Keep.
const _kept = LauncherLibraries(
  list: _ours,
  signature: 'signed by the launcher',
  enabled: true,
  mode: 'DIRECT',
);

/// Installing, switching, updating, repairing and uninstalling ReShade, with nothing asked.
void main() {
  late ReShadeRig rig;
  late ProviderContainer container;

  /// Stands in for the system's temp folder, so a test sees every unpack that is left behind.
  late Directory unpacks;

  setUp(() async {
    rig = await ReShadeRig.create();
    unpacks = Directory.systemTemp.createTempSync('zenith_reshade_unpacks_');
    addTearDown(() => unpacks.deleteSync(recursive: true));
    container = rig.container();
  });

  /// Runs [job] and expects it to leave no unpack, no download and no half-made folder, however it ends.
  Future<T> run<T>(Future<T> Function(ProviderContainer container) job) async {
    final result = await IOOverrides.runZoned(
      () => job(container),
      getSystemTempDirectory: () => unpacks,
    );
    expect(unpacks.listSync(), isEmpty, reason: 'an unpack was left behind');
    expect(
      rig.downloads.temp.listSync(),
      isEmpty,
      reason: 'a download was left behind',
    );
    expect(
      [
        for (final entity in Directory(rig.zzmi).listSync())
          p.basename(entity.path),
      ],
      anyOf(isEmpty, ['ReShade']),
      reason: 'something was left beside ReShade',
    );
    expect(container.read(addonWorkProvider), isEmpty);
    return result;
  }

  Future<AddonOutcome> switchTo({required bool on}) =>
      run((container) => switchReShade(container, on: on));

  Future<void> install() async {
    rig.serve();
    expect(await run(installReShade), isA<AddonDone>());
  }

  /// [install], after which the player pressed Keep in the launcher.
  Future<void> installAndKeep() async {
    await install();
    rig.writeSettings(libraries: _kept);
    container.invalidate(reShadeProvider);
  }

  Matcher failed(AddonFailure why, {Object? error}) => isA<AddonFailed>()
      .having((failed) => failed.why, 'why', why)
      .having((failed) => failed.error, 'error', error ?? anything);

  group('installing', () {
    test('puts the files in place, records it, and lists it', () async {
      final before = rig.settings;
      rig.serve();
      final outcome = await run(installReShade);

      expect((outcome as AddonDone).turnedOn, isA<AddonIsOn>());
      expect(
        rig.files().keys,
        unorderedEquals([
          'ReShade64.asi',
          'ReShade.ini',
          'Presets/Default.ini',
          'reshade-shaders/Shaders/LUT.fx',
          'reshade-shaders/Shaders/ReShade.fxh',
          'reshade-shaders/Shaders/SweetFX/CAS.fx',
          'reshade-shaders/Textures/lut.png',
          'reshade-shaders/Textures/SweetFX/Layer.png',
        ]),
      );
      expect(rig.files()['ReShade64.asi'], 'crosire, new');
      expect(Directory(p.join(rig.folder, 'Cache')).existsSync(), isTrue);

      final record = (await rig.record())!;
      expect(record.version, reShadeVersion);
      expect(record.original, untouchedLibraries);
      expect(record.ui, isNull);

      expect(
        await rig.libraries(),
        const LauncherLibraries(
          list: _ours,
          signature: '',
          enabled: true,
          mode: 'DIRECT',
        ),
      );
      expect(
        rig.settings.split('\r\n'),
        hasLength(before.split('\r\n').length),
      );
    });

    test('the state follows it, and the Keep that is still to come', () async {
      final none = await rig.state(container);
      expect((none.installed, none.on), (false, false));

      await install();
      final now = await rig.state(container);
      expect((now.installed, now.on, now.launcherWillAsk), (true, true, true));
      expect(
        (now.fileMissing, now.hasUpdate, now.uiKept),
        (false, false, false),
      );
      expect(now.menuKey, '122,0,0,0');

      rig.writeSettings(libraries: _kept);
      container.invalidate(reShadeProvider);
      expect((await rig.state(container)).launcherWillAsk, isFalse);
    });

    test('shows how far the downloads are', () async {
      final shown = <double?>[];
      final kinds = <AddonWorkKind>{};
      container.listen(addonWorkProvider, (_, work) {
        final now = work[AddonId.reShade];
        if (now == null) return;
        kinds.add(now.kind);
        shown.add(now.progress);
      });
      await install();
      expect(kinds, {AddonWorkKind.installing});
      final shares = shown.nonNulls.toList();
      expect(shares, isNotEmpty);
      expect(shares, everyElement(inInclusiveRange(0, 1)));
      expect(shares, orderedEquals([...shares]..sort()));
      expect(shown.last, isNull, reason: 'the files are put in place then');
    });

    /// Expects [job] to stop with [failure] before it has asked for anything or changed anything.
    Future<void> refuses(Matcher failure, {Object? why}) async {
      final settings = rig.settings;
      final files = rig.files();
      expect(await run(installReShade), failure, reason: '$why');
      expect(rig.downloads.transport.requests, isEmpty, reason: '$why');
      expect(rig.settings, settings, reason: '$why');
      expect(rig.files(), files, reason: '$why');
      expect(await rig.record(), isNull, reason: '$why');
    }

    test('is refused while the launcher or the game runs', () async {
      rig.gameRuns = true;
      await refuses(failed(AddonFailure.launcherOpen));
      rig.gameRuns = false;
      rig.launcherRuns = () => true;
      await refuses(failed(AddonFailure.launcherOpen));
      rig.launcherRuns = () => throw const FileSystemException('no /proc');
      await refuses(
        failed(AddonFailure.launcherOpen),
        why: 'nothing is written on a guess',
      );
    });

    test(
      'is refused without a launcher, and for one that is too old',
      () async {
        for (final version in ['2.4.0', '1.10.9', '']) {
          rig.writeSettings(version: version);
          await refuses(failed(AddonFailure.launcherTooOld), why: version);
        }
        launcherSettingsIn(rig.launcher).writeAsStringSync('{');
        await refuses(failed(AddonFailure.noLauncher));
      },
    );

    test('works from 2.4.1 on, compared as numbers', () async {
      rig.writeSettings(version: '2.4.1');
      await install();
      await run(uninstallReShade);
      rig.writeSettings(version: '2.10.0');
      await install();
    });

    test('without a ZZMI folder there is nowhere to put it', () async {
      container.read(zzmiPathProvider.notifier).state = '';
      expect(await installReShade(container), failed(AddonFailure.library));
    });

    test('a development build leaves a folder outside the sandbox', () async {
      final sandbox = Directory(p.join(rig.library.root.path, 'sandbox'))
        ..createSync();
      DevSandbox.overrideForTests(active: true, root: sandbox.path);
      addTearDown(() => DevSandbox.overrideForTests(active: false));
      for (final job in [installReShade, updateReShade]) {
        expect(await run(job), failed(AddonFailure.library));
      }
      expect(rig.downloads.transport.requests, isEmpty);
      expect(rig.files(), isEmpty);
    });

    group('is refused beside another ReShade:', () {
      test('one in the list, on or not', () async {
        for (final (list, line) in [
          (r'C:\tools\ReShade64.dll', r'C:\tools\ReShade64.dll'),
          ('tools/x.dll\nmine/my-RESHADE.asi', 'mine/my-RESHADE.asi'),
          (_ours, 'ZZMI/ReShade/ReShade64.asi'),
        ]) {
          rig.writeSettings(
            libraries: LauncherLibraries(
              list: list,
              signature: 'signed',
              enabled: false,
              mode: 'HOOK',
            ),
          );
          await refuses(failed(AddonFailure.reShadeListed, error: line));
        }
      });

      test('a folder that Zenith has no record of', () async {
        rig.file('ReShade.ini')
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('mine');
        await refuses(failed(AddonFailure.otherReShade, error: rig.folder));
        expect((await rig.state(container)).installed, isFalse);
      });

      test('a file beside the game with its name in it', () async {
        for (final name in ['ReShade64.dll', 'dxgi.dll', 'D3D11.dll']) {
          final file = File(p.join(rig.game, name))
            ..writeAsBytesSync([0, 255, ...'by crosire'.codeUnits, 0]);
          await refuses(failed(AddonFailure.otherReShade, error: file.path));
          file.deleteSync();
        }
      });
    });

    test('works beside a file and lines that are something else', () async {
      File(p.join(rig.game, 'dxgi.dll')).writeAsStringSync('DXVK');
      File(p.join(rig.game, 'readme.txt')).writeAsStringSync('crosire');
      rig.writeSettings(
        libraries: const LauncherLibraries(
          list: 'reshade tools/x.dll',
          signature: 'signed',
          enabled: true,
          mode: 'HOOK',
        ),
      );
      await install();
      expect((await rig.libraries()).list, '$_ours\nreshade tools/x.dll');
    });

    test('a download that is another file is never unpacked', () async {
      rig.sha256Of = '0' * 64;
      container = rig.container();
      final settings = rig.settings;
      rig.serve();
      expect(await run(installReShade), failed(AddonFailure.checksum));
      expect(rig.files(), isEmpty);
      expect(rig.settings, settings);
      expect(await rig.record(), isNull);
    });

    test(
      "a download that fails changes nothing, and can be tried again",
      () async {
        final settings = rig.settings;
        expect(await run(installReShade), failed(AddonFailure.download));
        expect(rig.files(), isEmpty);
        expect(rig.settings, settings);
        await install();
      },
    );

    test('a launcher that opens during the download stops it', () async {
      final settings = rig.settings;
      var looks = 0;
      final placed = <bool>[];
      rig.launcherRuns = () {
        placed.add(Directory(rig.folder).existsSync());
        return ++looks > 1;
      };
      rig.serve();
      expect(await run(installReShade), failed(AddonFailure.launcherOpen));
      expect(rig.downloads.transport.requests, hasLength(3));
      expect(placed, [false, false], reason: 'nothing was put in place');
      expect(Directory(rig.folder).existsSync(), isFalse);
      expect(await rig.record(), isNull);
      expect(rig.settings, settings);
    });

    /// Runs [then] at the last look for the launcher, when the files are in place and nothing is listed yet.
    void onceInPlace(bool Function() then) =>
        rig.launcherRuns = () =>
            rig.file(reShadeLibrary).existsSync() && then();

    test('a launcher that opens right after the move takes it back', () async {
      final settings = rig.settings;
      onceInPlace(() => true);
      rig.serve();
      expect(await run(installReShade), failed(AddonFailure.launcherOpen));
      expect(Directory(rig.folder).existsSync(), isFalse);
      expect(await rig.record(), isNull);
      expect(rig.settings, settings);
    });

    test('a file that is gone right after the move is never listed', () async {
      final settings = rig.settings;
      onceInPlace(() {
        // As a virus scanner does.
        rig.file(reShadeLibrary).deleteSync();
        return false;
      });
      rig.serve();
      expect(await run(installReShade), failed(AddonFailure.fileGone));
      expect(rig.settings, settings, reason: 'the game would not start');
      expect(Directory(rig.folder).existsSync(), isFalse);
      expect(await rig.record(), isNull);
    });

    test("files that can't be taken back can still be uninstalled", () async {
      final settings = rig.settings;
      final presets = p.join(rig.folder, 'Presets');
      onceInPlace(() {
        // Stands in for a file that another program has open on Windows.
        Process.runSync('chmod', ['555', presets]);
        return true;
      });
      addTearDown(() {
        if (Directory(presets).existsSync()) {
          Process.runSync('chmod', ['755', presets]);
        }
      });
      rig.serve();
      expect(
        await run(installReShade),
        failed(AddonFailure.launcherOpen),
        reason: 'what stopped the install, and not the delete',
      );
      expect(rig.files(), isNotEmpty);
      expect((await rig.record())!.original, untouchedLibraries);
      final left = await rig.state(container);
      expect((left.installed, left.on), (true, false));

      Process.runSync('chmod', ['755', presets]);
      rig.launcherRuns = () => false;
      expect(await run(uninstallReShade), isA<ReShadeUninstalled>());
      expect(Directory(rig.folder).existsSync(), isFalse);
      expect(await rig.record(), isNull);
      expect(rig.settings, settings);
    });

    test(
      'another ZZMI folder, chosen during the download, is left alone',
      () async {
        final other = p.join(p.dirname(rig.launcher), 'Other XXMI');
        writeLauncher(other, launcherSettings());
        final settings = launcherSettingsIn(other).readAsStringSync();
        container.listen(addonWorkProvider, (_, work) {
          if (work[AddonId.reShade]?.progress != null) {
            container.read(zzmiPathProvider.notifier).state = p.join(
              other,
              'ZZMI',
            );
          }
        });
        await install();
        expect(container.read(zzmiPathProvider), p.join(other, 'ZZMI'));
        expect(launcherSettingsIn(other).readAsStringSync(), settings);
        expect(Directory(p.join(other, 'ZZMI')).listSync(), isEmpty);
        expect((await rig.libraries()).list, _ours);
        expect(rig.file(reShadeLibrary).existsSync(), isTrue);
      },
    );

    test(
      "settings that can't be written take the files and record with them",
      () async {
        // The launcher's settings, without one of the four values.
        final broken = rig.settings.replaceAll(
          '"extra_libraries_signature"',
          '"something_else"',
        );
        launcherSettingsIn(rig.launcher).writeAsStringSync(broken);
        rig.serve();
        expect(await run(installReShade), failed(AddonFailure.write));
        expect(Directory(rig.folder).existsSync(), isFalse);
        expect(await rig.record(), isNull);
        expect(rig.settings, broken);
      },
    );

    test("a record that can't be written takes the files with it", () async {
      final settings = rig.settings;
      // A folder where the file goes.
      Directory('${rig.library.reShade.path}.tmp').createSync();
      rig.serve();
      expect(await run(installReShade), failed(AddonFailure.record));
      expect(Directory(rig.folder).existsSync(), isFalse);
      expect(rig.settings, settings);
    });

    test("nothing is done while the record can't be read", () async {
      File(rig.library.reShade.path).writeAsStringSync('{');
      expect(await run(installReShade), failed(AddonFailure.record));
      expect(rig.downloads.transport.requests, isEmpty);
      await expectLater(
        rig.state(container),
        throwsA(isA<ReShadeUnreadable>()),
      );
    });

    test('a line that is added during the download stays', () async {
      var looks = 0;
      rig.launcherRuns = () {
        // The look right before the settings are written.
        if (++looks == 3) {
          rig.writeSettings(
            libraries: const LauncherLibraries(
              list: 'tools/new.dll',
              signature: 'signed new',
              enabled: true,
              mode: 'HOOK',
            ),
          );
        }
        return false;
      };
      await install();
      expect((await rig.libraries()).list, '$_ours\ntools/new.dll');
      expect((await rig.record())!.original.list, 'tools/new.dll');
    });

    test('there is one job at a time, and one ReShade', () async {
      rig.serve();
      final ended = await run(
        (container) =>
            Future.wait([installReShade(container), installReShade(container)]),
      );
      expect(ended, [isA<AddonDone>(), isA<AddonCancelled>()]);
      expect(await run(installReShade), isA<AddonCancelled>());
    });

    test('closing the app waits from the move into place on', () async {
      final counts = <int>[];
      var looks = 0;
      rig.launcherRuns = () {
        counts.add(WritesInFlight.shared.count);
        looks++;
        return false;
      };
      await install();
      expect(looks, 3);
      expect(counts, [0, 0, 1]);
    });
  });

  group('switching', () {
    test(
      'off leaves the list the launcher signed, and on enables it',
      () async {
        await installAndKeep();
        expect(await switchTo(on: false), isA<AddonDone>());
        expect(
          await rig.libraries(),
          const LauncherLibraries(
            list: _ours,
            signature: 'signed by the launcher',
            enabled: false,
            mode: 'HOOK',
          ),
        );
        final off = await rig.state(container);
        expect((off.installed, off.on), (true, false));

        expect(await switchTo(on: true), isA<AddonDone>());
        expect(await rig.libraries(), _kept);
        final on = await rig.state(container);
        expect((on.on, on.launcherWillAsk), (true, false));
      },
    );

    test(
      "after the launcher's Reset it is off, and on lists it again",
      () async {
        const players = LauncherLibraries(
          list: 'tools/x.dll',
          signature: 'signed x',
          enabled: true,
          mode: 'HOOK',
        );
        rig.writeSettings(libraries: players);
        await install();
        rig.writeSettings(
          libraries: const LauncherLibraries(
            list: '',
            signature: '',
            enabled: true,
            mode: 'DIRECT',
          ),
        );
        container.invalidate(reShadeProvider);
        final reset = await rig.state(container);
        expect((reset.installed, reset.on), (true, false));
        expect(reset.launcherWillAsk, isFalse);

        expect(await switchTo(on: true), isA<AddonDone>());
        expect((await rig.libraries()).list, _ours);
        expect((await rig.state(container)).launcherWillAsk, isTrue);
        expect((await rig.record())!.original, players);
      },
    );

    test('is refused while the launcher runs', () async {
      await installAndKeep();
      final settings = rig.settings;
      rig.launcherRuns = () => true;
      expect(await switchTo(on: false), failed(AddonFailure.launcherOpen));
      expect(rig.settings, settings);
    });

    test('without its file it can go off, and not on', () async {
      await installAndKeep();
      rig.file(reShadeLibrary).deleteSync();
      container.invalidate(reShadeProvider);
      expect((await rig.state(container)).fileMissing, isTrue);

      expect(await switchTo(on: false), isA<AddonDone>());
      final off = await rig.state(container);
      expect((off.on, off.fileMissing), (false, false));
      expect(off.hasUpdate, isTrue, reason: 'Update puts the file back');

      final settings = rig.settings;
      expect(await switchTo(on: true), failed(AddonFailure.fileGone));
      expect(rig.settings, settings, reason: 'the game would not start');
    });

    test("does nothing when it isn't installed", () async {
      expect(await switchTo(on: true), isA<AddonCancelled>());
    });
  });

  group('updating', () {
    /// ReShade as the player has it after a while, installed by an older Zenith.
    Future<void> used() async {
      await installAndKeep();
      final record = (await rig.library.reShade.read())!;
      await rig.library.reShade.write({
        for (final MapEntry(:key, :value) in record.entries)
          key: ReShadeRecord(version: '6.8.0', original: value.original),
      });
      rig.file(reShadeLibrary).writeAsStringSync('crosire, old');
      rig
          .file('ReShade.ini')
          .writeAsStringSync('[INPUT]\r\nKeyOverlay=36,0,0,0\r\n');
      rig.file('Presets/Mine.ini').writeAsStringSync('Techniques=CAS@CAS.fx');
      rig.file('reshade-shaders/Shaders/LUT.fx').writeAsStringSync('LUT, old');
      rig.file('reshade-shaders/Shaders/Mine.fx').writeAsStringSync('mine');
      container.invalidate(reShadeProvider);
    }

    test(
      "replaces what Zenith ships and leaves what is the player's",
      () async {
        await used();
        final before = rig.files();
        final settings = rig.settings;
        final old = await rig.state(container);
        expect((old.hasUpdate, old.menuKey), (true, '36,0,0,0'));

        rig.serve(version: 'newer');
        expect(await run(updateReShade), isA<AddonDone>());

        final after = rig.files();
        expect(after['ReShade64.asi'], 'crosire, new');
        expect(after['reshade-shaders/Shaders/LUT.fx'], 'LUT, newer');
        for (final path in [
          'ReShade.ini',
          'Presets/Default.ini',
          'Presets/Mine.ini',
          'reshade-shaders/Shaders/Mine.fx',
        ]) {
          expect(after[path], before[path], reason: path);
        }
        expect(after.keys, unorderedEquals(before.keys));
        expect(rig.settings, settings, reason: 'the launcher asks nothing');
        expect((await rig.record())!.version, reShadeVersion);
        expect((await rig.record())!.original, untouchedLibraries);
        expect((await rig.state(container)).hasUpdate, isFalse);
      },
    );

    test('repairs a missing file, and changes nothing else', () async {
      await installAndKeep();
      rig.file('ReShade.ini').writeAsStringSync('mine');
      final before = rig.files();
      rig.file(reShadeLibrary).deleteSync();
      container.invalidate(reShadeProvider);
      final broken = await rig.state(container);
      expect((broken.on, broken.fileMissing), (true, true));

      rig.serve();
      expect(await run(updateReShade), isA<AddonDone>());
      expect(rig.files(), before);
      expect((await rig.state(container)).fileMissing, isFalse);
    });

    test('is not done when the file is gone again right away', () async {
      await used();
      final before = rig.files();
      container = rig.container([rig.scanned()]);
      rig.serve(version: 'newer');
      expect(await run(updateReShade), failed(AddonFailure.fileGone));

      final after = rig.files();
      expect(after['reshade-shaders/Shaders/LUT.fx'], 'LUT, newer');
      expect(after['Presets/Mine.ini'], before['Presets/Mine.ini']);
      expect((await rig.record())!.version, reShadeVersion);
      expect((await rig.state(container)).fileMissing, isTrue);
    });

    test(
      'with nothing newer only puts back the filters that are gone',
      () async {
        await installAndKeep();
        const lut = 'reshade-shaders/Textures/lut.png';
        const cas = 'reshade-shaders/Shaders/SweetFX/CAS.fx';
        rig.file(lut).writeAsStringSync('a LUT of the player');
        final before = rig.files();
        rig.file(reShadeLibrary).deleteSync();
        rig.file(cas).deleteSync();

        rig.serve(version: 'other');
        expect(
          await run((container) => updateReShade(container, repair: true)),
          isA<AddonDone>(),
        );
        expect(rig.files(), {...before, cas: 'CAS, other'});
      },
    );

    test('repairs a folder that is gone altogether', () async {
      await installAndKeep();
      final before = rig.files();
      Directory(rig.folder).deleteSync(recursive: true);
      container.invalidate(reShadeProvider);
      final broken = await rig.state(container);
      expect((broken.installed, broken.fileMissing), (true, true));

      rig.serve();
      expect(await run(updateReShade), isA<AddonDone>());
      expect(rig.files(), before);
    });

    test(
      'is refused while the launcher runs, also once it is downloaded',
      () async {
        await used();
        final before = rig.files();
        rig.launcherRuns = () => true;
        expect(await run(updateReShade), failed(AddonFailure.launcherOpen));
        expect(
          rig.downloads.transport.requests,
          hasLength(3),
          reason: 'only those of the install',
        );

        var looks = 0;
        rig.launcherRuns = () => ++looks > 1;
        rig.serve();
        expect(await run(updateReShade), failed(AddonFailure.launcherOpen));
        expect(rig.files(), before);
        expect((await rig.record())!.version, '6.8.0');
      },
    );

    test("puts the old files back when the record can't be written", () async {
      await used();
      final before = rig.files();
      Directory('${rig.library.reShade.path}.tmp').createSync();
      rig.serve(version: 'newer');
      expect(await run(updateReShade), failed(AddonFailure.record));
      expect(rig.files(), before);
    });
  });

  group('keeping filters off the UI', () {
    const asi = 'ReShade64.asi';
    const restSettings = 'ReshadeEffectShaderToggler.ini';

    Future<AddonOutcome> keepOff({required bool on}) =>
        run((container) => setFiltersOffUi(container, on: on));

    /// ReShade as the player has it after a while, with a filter named as REST's are.
    Future<void> used() async {
      await installAndKeep();
      rig.file('ReShade.ini').writeAsStringSync('[INPUT]\nKeyOverlay=36\n');
      rig.file('Presets/Mine.ini').writeAsStringSync('Techniques=CAS@CAS.fx');
      rig
          .file('reshade-shaders/Shaders/REST_MINE.fx')
          .writeAsStringSync('mine');
    }

    /// [used], with the setting turned on.
    Future<void> keptOff() async {
      await used();
      rig
        ..serveList()
        ..serve(keepUi: true);
      expect(await keepOff(on: true), isA<AddonDone>());
    }

    test('on puts the add-on build, REST and its list in place', () async {
      await used();
      final before = rig.files();
      final settings = rig.settings;
      rig
        ..serveList()
        ..serve(keepUi: true);
      // Its settings don't change, so it may be open.
      rig.launcherRuns = () => true;
      expect(await keepOff(on: true), isA<AddonDone>());

      expect(rig.files(), {
        ...before,
        asi: ReShadeRig.addonBuild,
        'ReshadeEffectShaderToggler.addon64': 'REST',
        restSettings: restIni([1611853475, 2777595903]),
        'reshade-shaders/Shaders/REST_FLIP.fx': 'FLIP',
        'reshade-shaders/Shaders/REST_NOOP.fx': 'NOOP',
      });
      expect(rig.settings, settings, reason: 'the launcher asks nothing');
      final ui = (await rig.record())!.ui!;
      expect(ui.list.file, ReShadeRig.listFile);
      expect(ui.list.shaders, [1611853475, 2777595903]);
      expect(ui.files, unorderedEquals(ReShadeRig.uiFiles));
      final now = await rig.state(container);
      expect((now.uiKept, now.uiListFile), (true, ReShadeRig.listFile));
      expect((now.on, now.launcherWillAsk), (true, false));
      expect(container.read(reShadeHasUpdateProvider), isFalse);
    });

    test('off leaves exactly what was there before', () async {
      await used();
      final before = rig.files();
      final settings = rig.settings;
      rig
        ..serveList()
        ..serve(keepUi: true);
      await keepOff(on: true);
      rig.serve();
      expect(await keepOff(on: false), isA<AddonDone>());
      expect(rig.files(), before);
      expect(rig.settings, settings);
      expect((await rig.record())!.ui, isNull);
      expect((await rig.state(container)).uiKept, isFalse);
    });

    test('off works without the files that are gone already', () async {
      await keptOff();
      rig.file(asi).deleteSync();
      rig.file(ReShadeRig.uiFiles.first).deleteSync();
      rig.serve();
      expect(await keepOff(on: false), isA<AddonDone>());
      expect(rig.files()[asi], 'crosire, new');
      expect(
        rig.files().keys.toSet().intersection({...ReShadeRig.uiFiles}),
        isEmpty,
      );
    });

    test("leaves the player's own file in the place of a filter", () async {
      await used();
      const lut = 'reshade-shaders/Textures/lut.png';
      rig.file(lut).writeAsStringSync('a LUT of the player');
      final before = rig.files();
      rig
        ..serveList()
        ..serve(version: 'other', keepUi: true);
      expect(await keepOff(on: true), isA<AddonDone>());
      expect(rig.files()[lut], 'a LUT of the player');

      // REST's files are Zenith's, so an update for the list alone replaces them.
      final kept = rig.files();
      rig.file(ReShadeRig.uiFiles.last).writeAsStringSync('older');
      rig
        ..serveList(fileId: 1700000, shaders: [9])
        ..serve(version: 'other', keepUi: true);
      expect(await run(updateReShade), isA<AddonDone>());
      expect(rig.files(), {
        ...kept,
        restSettings: restIni([9]),
      });

      rig.serve(version: 'other');
      expect(await keepOff(on: false), isA<AddonDone>());
      expect(rig.files(), before);
    });

    /// Expects [job] to stop with [failure], and everything to be as it was.
    Future<void> changesNothing(
      Future<AddonOutcome> Function() job,
      Matcher failure,
    ) async {
      final files = rig.files();
      final settings = rig.settings;
      final record = await rig.record();
      expect(await job(), failure);
      expect(rig.files(), files);
      expect(rig.settings, settings);
      final now = await rig.record();
      expect(
        (now!.version, now.ui?.list.file),
        (record!.version, record.ui?.list.file),
      );
    }

    test('is not changed while the game runs', () async {
      await used();
      rig.gameRuns = true;
      final asked = rig.downloads.transport.requests.length;
      await changesNothing(
        () => keepOff(on: true),
        failed(AddonFailure.gameRunning),
      );
      expect(rig.http.requests, isEmpty);
      expect(rig.downloads.transport.requests, hasLength(asked));
    });

    test('nor by a game that started during the download', () async {
      await used();
      container.listen(addonWorkProvider, (_, work) {
        if (work[AddonId.reShade]?.progress != null) rig.gameRuns = true;
      });
      rig
        ..serveList()
        ..serve(keepUi: true);
      await changesNothing(
        () => keepOff(on: true),
        failed(AddonFailure.gameRunning),
      );
    });

    test('stays off with a list that has another shape', () async {
      await used();
      rig.serveList(shaders: null);
      await changesNothing(
        () => keepOff(on: true),
        isA<AddonUnsupported>().having((it) => it.files, 'files', [
          'zenith-uifix11_ddfaa/ReshadeEffectShaderToggler.addon64',
          'zenith-uifix11_ddfaa/ReshadeEffectShaderToggler.ini',
        ]),
      );
      expect(
        rig.downloads.transport.requests,
        hasLength(4),
        reason: 'the list comes first, after the three of the install',
      );
    });

    test('stays off when no file on the page is the list', () async {
      await used();
      rig.serveListPage(fileName: 'uifix_beta.rar');
      await changesNothing(
        () => keepOff(on: true),
        isA<AddonUnsupported>().having((it) => it.files, 'files', [
          'uifix_beta.rar',
          'zenless_preset_zero_23.rar',
        ]),
      );
    });

    test('stays as it is when a download fails', () async {
      await used();
      rig.http.enqueueError(
        ReShadeRig.listPage,
        const SocketException('no route'),
      );
      await changesNothing(() => keepOff(on: true), failed(AddonFailure.page));
      rig.serveList();
      await changesNothing(
        () => keepOff(on: true),
        failed(AddonFailure.download),
      );

      rig
        ..serveList()
        ..serve(keepUi: true);
      await keepOff(on: true);
      await changesNothing(
        () => keepOff(on: false),
        failed(AddonFailure.download),
      );
    });

    test('a write that fails halfway is taken back', () async {
      await used();
      // A folder that nothing can be put in.
      final shaders = p.join(rig.folder, 'reshade-shaders', 'Shaders');
      Process.runSync('chmod', ['555', shaders]);
      addTearDown(() => Process.runSync('chmod', ['755', shaders]));
      rig
        ..serveList()
        ..serve(keepUi: true);
      await changesNothing(() => keepOff(on: true), failed(AddonFailure.write));
    });

    test("so is one whose record can't be written", () async {
      await used();
      Directory('${rig.library.reShade.path}.tmp').createSync();
      rig
        ..serveList()
        ..serve(keepUi: true);
      await changesNothing(
        () => keepOff(on: true),
        failed(AddonFailure.record),
      );
    });

    test('and one whose ReShade a virus scanner takes right away', () async {
      await used();
      rig.scannerTakes = ReShadeRig.addonBuild;
      container = rig.container([rig.scanned()]);
      rig
        ..serveList()
        ..serve(keepUi: true);
      await changesNothing(
        () => keepOff(on: true),
        failed(AddonFailure.fileGone),
      );
      expect(rig.files()[asi], 'crosire, new', reason: 'the game starts');
    });

    test('and one whose REST it takes', () async {
      await used();
      rig.scannerLooksAt = restLibrary;
      container = rig.container([rig.scanned()]);
      rig
        ..serveList()
        ..serve(keepUi: true);
      await changesNothing(
        () => keepOff(on: true),
        failed(AddonFailure.uiFileGone, error: rig.file(restLibrary).path),
      );
    });

    /// Has a virus scanner take [file] out of the new ReShade right before it is moved into place.
    void takenBeforePlacing(String file) {
      var looks = 0;
      container = rig.container([
        isGameRunningProvider.overrideWithValue(() async {
          if (++looks == 2) {
            File(p.join(rig.zzmi, '.zenith-reshade', 'new', file)).deleteSync();
          }
          return false;
        }),
      ]);
    }

    for (final (file, why) in [
      (asi, AddonFailure.fileGone),
      (restLibrary, AddonFailure.uiFileGone),
    ]) {
      test('nothing moves without $file', () async {
        await used();
        takenBeforePlacing(file);
        rig
          ..serveList()
          ..serve(keepUi: true);
        await changesNothing(() => keepOff(on: true), failed(why));
      });
    }

    test('nor in an update without ReShade itself', () async {
      await keptOff();
      takenBeforePlacing(asi);
      rig
        ..serveList(fileId: 1700000)
        ..serve(keepUi: true);
      await changesNothing(
        () => run(updateReShade),
        failed(AddonFailure.fileGone),
      );
    });

    group('REST that is gone', () {
      /// Expects ReShade to be whole but for REST, with an Update that brings it.
      Future<void> onlyRestIsGone() async {
        expect(rig.files()[asi], ReShadeRig.addonBuild);
        expect(rig.files().keys, isNot(contains(restLibrary)));
        final now = await rig.state(container);
        expect((now.fileMissing, now.uiKept), (false, true));
        expect(container.read(reShadeHasUpdateProvider), isTrue);
      }

      test('is put back by an update', () async {
        await keptOff();
        final before = rig.files();
        rig.file(restLibrary).deleteSync();
        container.invalidate(reShadeProvider);
        await onlyRestIsGone();
        rig
          ..serveList()
          ..serve(keepUi: true);
        expect(await run(updateReShade), isA<AddonDone>());
        expect(rig.files(), before);
        await rig.state(container);
        expect(container.read(reShadeHasUpdateProvider), isFalse);
      });

      test('is nothing to update while the setting is off', () async {
        await used();
        expect((await rig.state(container)).hasUpdate, isFalse);
      });

      for (final (moment, take) in [
        (
          'from the download',
          () {
            rig.takeRestFromDownload();
            container = rig.container();
          },
        ),
        ('right before the move', () => takenBeforePlacing(restLibrary)),
        (
          'right after it',
          () {
            rig.scannerLooksAt = restLibrary;
            container = rig.container([rig.scanned()]);
          },
        ),
      ]) {
        test('$moment does not keep a repair from the rest', () async {
          await rig.place(uiKept: true);
          rig.file(asi).deleteSync();
          rig.file(restLibrary).deleteSync();
          take();
          rig
            ..serveList()
            ..serve(keepUi: true);
          expect(
            await run((container) => updateReShade(container, repair: true)),
            failed(AddonFailure.uiFileGone, error: rig.file(restLibrary).path),
          );
          expect((await rig.record())!.ui!.files, contains(restLibrary));
          await onlyRestIsGone();
        });
      }

      test('stops an install, which leaves nothing', () async {
        await keptOff();
        await switchTo(on: false);
        Directory(rig.folder).deleteSync(recursive: true);
        takenBeforePlacing(restLibrary);
        rig
          ..serveList()
          ..serve(keepUi: true);
        await changesNothing(
          () => run(installReShade),
          failed(AddonFailure.uiFileGone),
        );
      });
    });

    test("a file of the player's in the way is left alone", () async {
      await used();
      final theirs = rig.file(restSettings)..writeAsStringSync('mine');
      rig
        ..serveList()
        ..serve(keepUi: true);
      await changesNothing(
        () => keepOff(on: true),
        failed(AddonFailure.fileInTheWay, error: theirs.path),
      );
    });

    test('a press for what it is already does nothing', () async {
      expect(await keepOff(on: true), isA<AddonCancelled>());
      await used();
      expect(await keepOff(on: false), isA<AddonCancelled>());
    });

    test('stays through off and on of ReShade, and not an uninstall', () async {
      await keptOff();
      final files = rig.files();
      await switchTo(on: false);
      expect((await rig.state(container)).uiKept, isTrue);
      await switchTo(on: true);
      expect((await rig.state(container)).uiKept, isTrue);
      expect(rig.files(), files);

      await run(uninstallReShade);
      await install();
      expect((await rig.state(container)).uiKept, isFalse);
      expect(rig.files()[asi], 'crosire, new');
    });

    test('an update brings the newest list, and forgets old files', () async {
      await keptOff();
      final record = (await rig.record())!;
      rig.file('reshade-shaders/Shaders/REST_OLD.fx').writeAsStringSync('old');
      await rig.library.reShade.write({
        await reShadeRecordKey(rig.zzmi): ReShadeRecord(
          version: '6.8.0',
          original: record.original,
          ui: (
            list: record.ui!.list,
            files: [...record.ui!.files, 'reshade-shaders/Shaders/REST_OLD.fx'],
          ),
        ),
      });
      final before = rig.files();
      rig
        ..serveList(fileId: 1700000, shaders: [9, 8, 7])
        ..serve(keepUi: true);
      expect(await run(updateReShade), isA<AddonDone>());

      expect(
        rig.files(),
        {
          ...before,
          restSettings: restIni([9, 8, 7]),
        }..remove('reshade-shaders/Shaders/REST_OLD.fx'),
      );
      final ui = (await rig.record())!.ui!;
      expect(ui.list.file, 1700000);
      expect(ui.files, unorderedEquals(ReShadeRig.uiFiles));
    });

    test('a repair puts the add-on build back', () async {
      await keptOff();
      final before = rig.files();
      rig.file(asi).deleteSync();
      rig.file('ReshadeEffectShaderToggler.addon64').deleteSync();
      rig
        ..serveList()
        ..serve(keepUi: true);
      expect(await run(updateReShade), isA<AddonDone>());
      expect(rig.files(), before);
    });

    test('an install after the folder was deleted keeps the setting', () async {
      await keptOff();
      await switchTo(on: false);
      Directory(rig.folder).deleteSync(recursive: true);
      container.invalidate(reShadeProvider);
      expect((await rig.state(container)).installed, isFalse);
      rig
        ..serveList(fileId: 1700000, shaders: [9])
        ..serve(keepUi: true);
      expect(await run(installReShade), isA<AddonDone>());
      expect(rig.files()[asi], ReShadeRig.addonBuild);
      expect(rig.files()[restSettings], restIni([9]));
      expect((await rig.state(container)).uiListFile, 1700000);
    });

    group('a repair goes on with the list it has when the newest', () {
      /// Repairs a ReShade whose folder is gone, and gives why the list stayed.
      Future<AddonOutcome?> repaired() async {
        final before = rig.files();
        Directory(rig.folder).deleteSync(recursive: true);
        rig.serve(keepUi: true);
        final outcome = await run(updateReShade);
        for (final path in [asi, ...ReShadeRig.uiFiles]) {
          expect(rig.files()[path], before[path], reason: path);
        }
        final ui = (await rig.record())!.ui!;
        expect(ui.list.file, ReShadeRig.listFile);
        expect(ui.list.shaders, [1611853475, 2777595903]);
        return (outcome as AddonDone).uiListKept;
      }

      test("can't be fetched", () async {
        await keptOff();
        rig.http.enqueueError(
          ReShadeRig.listPage,
          const SocketException('no route'),
        );
        expect(await repaired(), failed(AddonFailure.page));
      });

      test('has another shape', () async {
        await keptOff();
        rig.serveList(fileId: 1700000, shaders: null);
        expect(await repaired(), isA<AddonUnsupported>());

        // It isn't offered again, and the card can say why.
        await rig.state(container);
        expect(container.read(reShadeHasUpdateProvider), isFalse);
        expect(
          container.read(newestAddonProvider(AddonId.reShade)).supported,
          isFalse,
        );
      });
    });

    group('a newer list', () {
      test('is an update while the setting is on', () async {
        await keptOff();
        await container.read(addonsProvider.future);
        await rig.state(container);
        expect(container.read(canCheckLibraryProvider), isTrue);
        rig.serveListPage(fileId: 1700000);
        final found = await run(checkAddons);
        expect(container.read(reShadeHasUpdateProvider), isTrue);
        expect(found.updates, [AddonId.reShade]);
        expect(found.notChecked, isNot(contains(AddonId.reShade)));

        rig
          ..serveList(fileId: 1700000)
          ..serve(keepUi: true);
        await run(updateReShade);
        expect(container.read(reShadeHasUpdateProvider), isFalse);
      });

      test('is nothing when the page has the same file', () async {
        await keptOff();
        rig.serveListPage();
        expect((await run(checkAddons)).updates, isEmpty);
        expect(container.read(reShadeHasUpdateProvider), isFalse);
      });

      test("nobody claims one when the page can't be read", () async {
        await keptOff();
        rig.http.enqueueError(
          ReShadeRig.listPage,
          const SocketException('no route'),
        );
        final found = await run(checkAddons);
        expect(found.updates, isEmpty);
        expect(found.notChecked, contains(AddonId.reShade));
        expect(container.read(reShadeHasUpdateProvider), isFalse);
      });

      test('is not looked for while the setting is off', () async {
        await installAndKeep();
        await container.read(addonsProvider.future);
        expect(container.read(canCheckLibraryProvider), isFalse);
        final found = await run(checkAddons);
        expect(rig.http.requests, isNot(contains(ReShadeRig.listPage)));
        expect(found.notChecked, isNot(contains(AddonId.reShade)));

        await run(uninstallReShade);
        await run(checkAddons);
        expect(rig.http.requests, isNot(contains(ReShadeRig.listPage)));
      });
    });
  });

  group('a newer ReShade is among the updates of a check', () {
    test('while filters may cover the UI', () async {
      await rig.place(version: '6.8.0');
      final found = await run(checkAddons);
      expect(found.updates, [AddonId.reShade]);
      expect(found.notChecked, isNot(contains(AddonId.reShade)));
    });

    test("while the page of the UI list can't be read", () async {
      await rig.place(version: '6.8.0', uiKept: true);
      rig.http.enqueueError(
        ReShadeRig.listPage,
        const SocketException('no route'),
      );
      final found = await run(checkAddons);
      expect(found.updates, [AddonId.reShade]);
      expect(found.notChecked, contains(AddonId.reShade));
    });

    test('and not when there is none', () async {
      await rig.place();
      expect((await run(checkAddons)).updates, isEmpty);
    });
  });

  group('uninstalling', () {
    Matcher trashed(DeleteStatus status) => isA<ReShadeUninstalled>().having(
      (ended) => ended.outcome.status,
      'status',
      status,
    );

    test('gives the launcher its settings back, byte for byte', () async {
      final before = rig.settings;
      await install();
      rig.launcherRuns = () {
        expect(rig.library.trash.calls, isEmpty, reason: 'settings first');
        return false;
      };
      expect(await run(uninstallReShade), trashed(DeleteStatus.deleted));
      expect(rig.settings, before);
      expect(rig.library.trash.names, ['ReShade']);
      expect(Directory(rig.folder).existsSync(), isFalse);
      expect(await rig.record(), isNull);
      final gone = await rig.state(container);
      expect((gone.installed, gone.on), (false, false));
    });

    test('leaves it installed and off when the trash refuses', () async {
      final before = rig.settings;
      await installAndKeep();
      final files = rig.files();
      rig.library.trash.answer = TrashResult.unavailable;
      final outcome = await run(uninstallReShade);
      expect(outcome, trashed(DeleteStatus.notTrashed));
      expect(
        (outcome as ReShadeUninstalled).outcome.trash,
        TrashResult.unavailable,
      );
      expect(rig.files(), files);
      final now = await rig.state(container);
      expect((now.installed, now.on), (true, false));

      expect(
        await run((container) => uninstallReShade(container, forGood: true)),
        trashed(DeleteStatus.deleted),
      );
      expect(Directory(rig.folder).existsSync(), isFalse);
      expect(rig.library.trash.names, isEmpty);
      expect(rig.settings, before);
      expect(await rig.record(), isNull);
    });

    test('is refused while the launcher or the game runs', () async {
      await installAndKeep();
      final settings = rig.settings;
      final files = rig.files();
      Future<void> refused() async {
        final outcome = await run(uninstallReShade);
        expect(
          (outcome as ReShadeNotUninstalled).failed,
          failed(AddonFailure.launcherOpen),
        );
        expect(rig.settings, settings);
        expect(rig.files(), files);
        expect(await rig.record(), isNotNull);
      }

      rig.launcherRuns = () => true;
      await refused();
      rig.launcherRuns = () => false;
      rig.gameRuns = true;
      await refused();
    });

    test('takes it off the list when its folder is gone already', () async {
      final before = rig.settings;
      await install();
      Directory(rig.folder).deleteSync(recursive: true);
      expect(await run(uninstallReShade), trashed(DeleteStatus.deleted));
      expect(rig.settings, before);
      expect(await rig.record(), isNull);
    });
  });

  test('without a launcher, off and uninstall change nothing', () async {
    await installAndKeep();
    File(xxmiLauncherIn(rig.launcher)).deleteSync();
    final settings = rig.settings;
    final files = rig.files();

    expect(await switchTo(on: false), failed(AddonFailure.noLauncher));
    for (final forGood in [false, true]) {
      final outcome = await run(
        (container) => uninstallReShade(container, forGood: forGood),
      );
      expect(
        (outcome as ReShadeNotUninstalled).failed,
        failed(AddonFailure.noLauncher),
      );
    }
    expect(rig.settings, settings);
    expect(rig.files(), files);
    expect(rig.library.trash.calls, isEmpty);
    expect(await rig.record(), isNotNull);
  });

  test(
    'installs again after its folder was deleted while it was off',
    () async {
      await installAndKeep();
      await switchTo(on: false);
      Directory(rig.folder).deleteSync(recursive: true);
      container.invalidate(reShadeProvider);
      expect((await rig.state(container)).installed, isFalse);

      await install();
      expect(await rig.libraries(), _kept);
      expect((await rig.record())!.original, untouchedLibraries);
    },
  );

  test('the state is read again when the game closes', () async {
    await install();
    container.listen(reShadeProvider, (_, _) {});
    await container.read(reShadeProvider.future);
    final watch = container.read(gameWatchProvider.notifier);
    rig.gameRuns = true;
    await watch.look();
    // The launcher asked before it started the game.
    rig.writeSettings(libraries: _kept);
    expect(container.read(gameWatchProvider), GameState.running);
    rig.gameRuns = false;
    await watch.look();
    expect((await rig.state(container)).launcherWillAsk, isFalse);
  });
}
