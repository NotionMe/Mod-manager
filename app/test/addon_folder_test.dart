import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/models/addon.dart';
import 'package:zenith/services/addons/addon_folder.dart';
import 'package:zenith/services/archive_service.dart';

import 'support/addon_archives.dart';

/// Whether an unpacked addon is what Zenith expects, and its settings as files in its folder.
void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('zenith_addon_folder_');
    addTearDown(() => temp.deleteSync(recursive: true));
  });

  var made = 0;
  Directory folder(Map<String, String> files) =>
      writeAddonFolder(p.join(temp.path, 'addon${made++}'), files);

  /// Every file and its contents, and every folder, by its path.
  Map<String, String?> contentsOf(Directory dir) => {
    for (final entity in dir.listSync(recursive: true))
      p.relative(entity.path, from: dir.path).replaceAll(r'\', '/'):
          entity is File ? latin1.decode(entity.readAsBytesSync()) : null,
  };

  const cacheOff = AddonSettings(shaderCache: false);
  const noOutlinesOn = AddonSettings(noOutlines: true);
  const cacheFile = 'ShaderCacheSettings.ini';

  test('the shader cache is on and No Outlines off by default', () {
    const settings = AddonSettings();
    expect(settings.shaderCache, isTrue);
    expect(settings.noOutlines, isFalse);
  });

  group('the shape', () {
    Future<bool> rabbit(Map<String, String> files) =>
        matchesAddonShape(AddonId.rabbitFx, folder(files));
    Future<bool> censor(Map<String, String> files) =>
        matchesAddonShape(AddonId.censorRemover, folder(files));

    test('of each addon passes, and passes as no other', () async {
      final folders = {
        AddonId.rabbitFx: folder(rabbitFxFiles()),
        AddonId.censorRemover: folder(censorRemoverFiles()),
        AddonId.hideUid: folder(hideUidFiles()),
        AddonId.agentViewer: folder(agentViewerFiles()),
        AddonId.universalHideUi: folder(universalHideUiFiles()),
      };
      for (final id in AddonId.values) {
        for (final MapEntry(key: whose, value: files) in folders.entries) {
          expect(
            await matchesAddonShape(id, files),
            id == whose,
            reason: '${whose.name} as ${id.name}',
          );
        }
      }
    });

    /// [files] with [from] in [file] replaced.
    Map<String, String> changed(
      Map<String, String> files,
      String file,
      String from,
      String to,
    ) {
      final text = files[file]!.replaceFirst(from, to);
      expect(text, isNot(files[file]));
      return {...files, file: text};
    }

    test('of HideUID needs its flags and the line that joins them', () async {
      Future<bool> fits(Map<String, String> files) =>
          matchesAddonShape(AddonId.hideUid, folder(files));
      Map<String, String> config(String from, String to) =>
          changed(hideUidFiles(), 'Config.ini', from, to);

      expect(await fits(oldHideUidFiles()), isFalse);
      expect(await fits(hideUidFiles()..remove('Config.ini')), isFalse);
      expect(await fits(config(r'HideUID\Config', 'Other')), isFalse);
      expect(await fits(config('1 << 3', 'photo')), isFalse);
      expect(await fits(config(r'$config_flags', r'$flags')), isFalse);
      // It can't hide everything then, which a switch would ask for.
      expect(await fits(config(r'$profile | ', '')), isFalse);
      expect(await fits(hideUidFiles(hides: r'$profile | $ping')), isTrue);
    });

    test('of Agent Viewer needs its colour, speeds and keys', () async {
      Future<bool> fits(Map<String, String> files) =>
          matchesAddonShape(AddonId.agentViewer, folder(files));
      Map<String, String> config(String from, String to) =>
          changed(agentViewerFiles(), 'Config.ini', from, to);

      expect(
        await fits(agentViewerFiles()..remove('KeyBindings.ini')),
        isFalse,
      );
      expect(await fits(agentViewerFiles()..remove('Config.ini')), isFalse);
      expect(await fits(config('AgentViewer', 'Other')), isFalse);
      expect(await fits(config(r'$green', r'$lime')), isFalse);
      expect(await fits(config(r'$stepSizeRot', r'$rot')), isFalse);
    });

    test('of Universal Hide UI needs its one file', () async {
      Future<bool> fits(Map<String, String> files) =>
          matchesAddonShape(AddonId.universalHideUi, folder(files));

      expect(await fits({'README.txt': 'x'}), isFalse);
      expect(
        await fits(
          changed(
            universalHideUiFiles(),
            'universal_hide_ui.ini',
            'universal-hide-ui',
            'other',
          ),
        ),
        isFalse,
      );
    });

    test('passes as an archive comes out of the unpacker', () async {
      Future<Directory> unpacked(File zip) async {
        final result = await ArchiveService.extractArchive(
          archiveFile: zip,
          destinationDir: Directory(p.join(temp.path, 'out${made++}'))
            ..createSync(),
          freeSpace: (_) async => null,
        );
        return Directory(result.extractedFolders!.single);
      }

      final rabbitZip = writeAddonZip(
        p.join(temp.path, 'v710.zip'),
        rabbitFxFiles(),
        inside: 'RabbitFX',
      );
      final censorZip = writeAddonZip(
        p.join(temp.path, 'censor_remover_v340.zip'),
        censorRemoverFiles(),
      );
      final outlinesZip = writeAddonZip(
        p.join(temp.path, 'no_outlines.zip'),
        noOutlinesFiles(),
      );

      expect(
        await matchesAddonShape(AddonId.rabbitFx, await unpacked(rabbitZip)),
        isTrue,
      );
      expect(
        await matchesAddonShape(
          AddonId.censorRemover,
          await unpacked(censorZip),
        ),
        isTrue,
      );
      expect(await noOutlinesIniIn(await unpacked(outlinesZip)), isNotNull);

      for (final (id, files, inside) in [
        (AddonId.hideUid, hideUidFiles(), 'HideUID'),
        (AddonId.agentViewer, agentViewerFiles(), 'AgentViewer'),
        (AddonId.universalHideUi, universalHideUiFiles(), null),
      ]) {
        final zip = writeAddonZip(
          p.join(temp.path, '${id.key}.zip'),
          files,
          inside: inside,
        );
        expect(await matchesAddonShape(id, await unpacked(zip)), isTrue);
      }
    });

    test('is found whatever the capitals of the file names', () async {
      final files = rabbitFxFiles();
      expect(
        await rabbit({
          'rabbitfx.INI': files['RabbitFX.ini']!,
          'Disabled/shadercachesettings.ini':
              files['DISABLED/ShaderCacheSettings.ini']!,
        }),
        isTrue,
      );
      expect(
        await censor({'shaderfixes/0123456789ABCDEF-PS_Replace.TXT': 'x'}),
        isTrue,
      );
      expect(
        await noOutlinesIniIn(folder({'No-Outlines.INI': 'x'})),
        isNotNull,
      );
    });

    test('of RabbitFX fails when any one part is missing', () async {
      Map<String, String> withIni(String from, String to) {
        final files = rabbitFxFiles();
        final changed = files['RabbitFX.ini']!.replaceFirst(from, to);
        expect(changed, isNot(files['RabbitFX.ini']));
        return {...files, 'RabbitFX.ini': changed};
      }

      expect(await rabbit(rabbitFxFiles()..remove('RabbitFX.ini')), isFalse);
      expect(
        await rabbit(
          rabbitFxFiles()..remove('DISABLED/ShaderCacheSettings.ini'),
        ),
        isFalse,
      );
      expect(
        await rabbit(withIni('namespace = RabbitFX', 'namespace = Other')),
        isFalse,
      );
      expect(
        await rabbit(withIni('persist global \$censor = 0\r\n', '')),
        isFalse,
      );
      // Not saved by the game, so not the setting Zenith knows.
      expect(await rabbit(withIni('persist global', 'global')), isFalse);
      expect(await rabbit(withIni('persist global', 'global persist')), isTrue);
    });

    test('of Censor Remover fails without shader files', () async {
      expect(await censor({'README.txt': 'x'}), isFalse);
      expect(await censor({'ShaderFixes/readme.txt': 'x'}), isFalse);
      expect(await censor({'0123456789abcdef-ps_replace.txt': 'x'}), isFalse);
    });

    test('of No Outlines fails without its file', () async {
      expect(await noOutlinesIniIn(folder({'outlines.ini': 'x'})), isNull);
    });
  });

  group('the shader cache', () {
    test(
      'on puts a copy of the shipped file in the folder, off removes it',
      () async {
        final rabbitFx = folder(rabbitFxFiles());
        final shipped = contentsOf(rabbitFx);

        for (var i = 0; i < 2; i++) {
          await applyAddonSettings(
            AddonId.rabbitFx,
            rabbitFx,
            const AddonSettings(),
          );
          expect(contentsOf(rabbitFx), {
            ...shipped,
            cacheFile: shipped['DISABLED/$cacheFile'],
          });
          expect(
            (await settingsInFolder(AddonId.rabbitFx, rabbitFx)).shaderCache,
            isTrue,
          );
        }
        for (var i = 0; i < 2; i++) {
          await applyAddonSettings(AddonId.rabbitFx, rabbitFx, cacheOff);
          expect(contentsOf(rabbitFx), shipped);
          expect(
            (await settingsInFolder(AddonId.rabbitFx, rabbitFx)).shaderCache,
            isFalse,
          );
        }
      },
    );

    test('on writes over a copy an older version left', () async {
      final rabbitFx = folder({
        ...rabbitFxFiles(),
        'shadercachesettings.ini': 'old',
      });

      await applyAddonSettings(
        AddonId.rabbitFx,
        rabbitFx,
        const AddonSettings(),
      );

      final after = contentsOf(rabbitFx);
      expect(after['shadercachesettings.ini'], after['DISABLED/$cacheFile']);
      expect(after, isNot(contains(cacheFile)));
    });
  });

  group('the censor default', () {
    test('changes one value, and is left alone when none is given', () async {
      final rabbitFx = folder(rabbitFxFiles());
      final shipped = contentsOf(rabbitFx);

      await applyAddonSettings(AddonId.rabbitFx, rabbitFx, cacheOff);
      expect(contentsOf(rabbitFx), shipped);

      await applyAddonSettings(
        AddonId.rabbitFx,
        rabbitFx,
        cacheOff,
        censorDefault: '1',
      );
      expect(contentsOf(rabbitFx), {
        ...shipped,
        'RabbitFX.ini': rabbitFxFiles(censor: '1')['RabbitFX.ini'],
      });
    });

    test('is read when the game saved none', () async {
      final rabbitFx = folder(rabbitFxFiles(censor: '1'));
      final saved = File(p.join(temp.path, 'd3dx_user.ini'));

      expect(await censorValue(rabbitFx, saved), '1');
      saved.writeAsStringSync('[Constants]\n\$\\zzmiv1\\first_run = 0\n');
      expect(await censorValue(rabbitFx, saved), '1');
      saved.writeAsStringSync('[Constants]\n\$\\rabbitfx\\censor = 0\n');
      expect(await censorValue(rabbitFx, saved), '0');
    });
  });

  group('No Outlines', () {
    test('on puts its file in the folder, off removes it', () async {
      final censorRemover = folder(censorRemoverFiles());
      final shipped = contentsOf(censorRemover);
      final ini = await noOutlinesIniIn(folder(noOutlinesFiles()));

      for (var i = 0; i < 2; i++) {
        await applyAddonSettings(
          AddonId.censorRemover,
          censorRemover,
          noOutlinesOn,
          noOutlinesIni: ini,
        );
        expect(contentsOf(censorRemover), {
          ...shipped,
          'no-outlines.ini': noOutlinesFiles()['no-outlines.ini'],
        });
        expect(
          (await settingsInFolder(
            AddonId.censorRemover,
            censorRemover,
          )).noOutlines,
          isTrue,
        );
      }
      for (var i = 0; i < 2; i++) {
        await applyAddonSettings(
          AddonId.censorRemover,
          censorRemover,
          const AddonSettings(),
        );
        expect(contentsOf(censorRemover), shipped);
        expect(
          (await settingsInFolder(
            AddonId.censorRemover,
            censorRemover,
          )).noOutlines,
          isFalse,
        );
      }
    });

    test('on keeps the file that is there when none is given', () async {
      final censorRemover = folder({
        ...censorRemoverFiles(),
        'no-outlines.ini': 'here',
      });
      final before = contentsOf(censorRemover);

      await applyAddonSettings(
        AddonId.censorRemover,
        censorRemover,
        noOutlinesOn,
      );

      expect(contentsOf(censorRemover), before);
    });

    test('on fails when there is no file at all', () async {
      await expectLater(
        applyAddonSettings(
          AddonId.censorRemover,
          folder(censorRemoverFiles()),
          noOutlinesOn,
        ),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  group('the settings in Config.ini', () {
    const everything = AddonSettings(
      hides: {HideUidPart.corner},
      greenScreen: 0x0000FF,
      moveSpeed: 0.6,
      turnSpeed: 0.5,
    );
    for (final (id, shipped, config) in [
      (
        AddonId.hideUid,
        hideUidFiles(),
        hideUidFiles(
          hides: r'$all & ~($profile | $ping | $photo | $photoName | $interknot | $ignoreGlobalDisable)',
        ),
      ),
      (
        AddonId.agentViewer,
        agentViewerFiles(),
        agentViewerFiles(
          colour: (0, 0, 255),
          moveSpeed: '0.6',
          turnSpeed: '0.5',
        ),
      ),
    ]) {
      test('of ${id.name} are read and written, and nothing else', () async {
        final addon = folder(shipped);
        final before = contentsOf(addon);
        expect(await settingsInFolder(id, addon), const AddonSettings());
        await applyAddonSettings(id, addon, const AddonSettings());
        expect(contentsOf(addon), before);

        final undo = await applyAddonSettings(id, addon, everything);

        expect(contentsOf(addon), {
          ...before,
          'Config.ini': config['Config.ini'],
        });
        final now = await settingsInFolder(id, addon);
        expect(
          now,
          id == AddonId.hideUid
              ? AddonSettings(hides: everything.hides)
              : everything.copyWith(hides: const AddonSettings().hides),
        );
        await undo();
        expect(contentsOf(addon), before);
      });
    }

    test('are read one folder deeper too, as in an unpacked zip', () async {
      final viewer = folder({
        for (final MapEntry(:key, :value) in agentViewerFiles(
          colour: (0, 0, 255),
        ).entries)
          'AgentViewer/$key': value,
      });

      expect(
        (await settingsInFolder(AddonId.agentViewer, viewer)).greenScreen,
        0x0000FF,
      );
    });

    test('of an older HideUID are the defaults, and not written', () async {
      final old = folder(oldHideUidFiles());
      final before = contentsOf(old);

      expect(
        await settingsInFolder(AddonId.hideUid, old),
        const AddonSettings(),
      );
      await expectLater(
        applyAddonSettings(AddonId.hideUid, old, everything),
        throwsA(isA<FileSystemException>()),
      );
      expect(contentsOf(old), before);
    });

    test('there are none for Universal Hide UI', () async {
      final hideUi = folder(universalHideUiFiles());
      final before = contentsOf(hideUi);

      await applyAddonSettings(AddonId.universalHideUi, hideUi, everything);

      expect(contentsOf(hideUi), before);
      expect(
        await settingsInFolder(AddonId.universalHideUi, hideUi),
        const AddonSettings(),
      );
    });
  });

  group('a failure leaves the folder as it was', () {
    for (final (name, start, settings) in [
      ('turning the shader cache on', cacheOff, const AddonSettings()),
      ('turning the shader cache off', const AddonSettings(), cacheOff),
    ]) {
      test('when RabbitFX.ini cannot be written after $name', () async {
        final rabbitFx = folder(rabbitFxFiles());
        await applyAddonSettings(AddonId.rabbitFx, rabbitFx, start);
        // The write goes through this name, so a folder there makes it fail.
        Directory(p.join(rabbitFx.path, 'RabbitFX.ini.tmp')).createSync();
        final before = contentsOf(rabbitFx);

        await expectLater(
          applyAddonSettings(
            AddonId.rabbitFx,
            rabbitFx,
            settings,
            censorDefault: '1',
          ),
          throwsA(isA<FileSystemException>()),
        );

        expect(contentsOf(rabbitFx), before);
      });
    }

    test(
      'when the shipped shader cache file or the censor line is missing',
      () async {
        final noCache = folder(
          rabbitFxFiles()..remove('DISABLED/ShaderCacheSettings.ini'),
        );
        final noCensor = folder({
          ...rabbitFxFiles(),
          'RabbitFX.ini': 'namespace = RabbitFX\n',
        });
        for (final rabbitFx in [noCache, noCensor]) {
          final before = contentsOf(rabbitFx);
          await expectLater(
            applyAddonSettings(
              AddonId.rabbitFx,
              rabbitFx,
              const AddonSettings(),
              censorDefault: '1',
            ),
            throwsA(isA<FileSystemException>()),
          );
          expect(contentsOf(rabbitFx), before);
        }
      },
    );
  });
}
