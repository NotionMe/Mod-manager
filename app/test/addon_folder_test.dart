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

    test('of both addons passes, and neither passes as the other', () async {
      expect(await rabbit(rabbitFxFiles()), isTrue);
      expect(await censor(censorRemoverFiles()), isTrue);
      expect(await rabbit(censorRemoverFiles()), isFalse);
      expect(await censor(rabbitFxFiles()), isFalse);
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
