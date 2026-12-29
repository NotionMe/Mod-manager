@TestOn('linux')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/services/addons/reshade/reshade_files.dart';
import 'package:zenith/services/addons/reshade/ui_list.dart';

import 'support/addon_archives.dart';
import 'support/reshade_rig.dart' show ReShadeRig;

/// What goes where in `ZZMI/ReShade`, and what a newer version replaces in there.
void main() {
  late String root;
  late String folder;

  setUp(() {
    final temp = Directory.systemTemp.createTempSync('zenith_reshade_');
    addTearDown(() => temp.deleteSync(recursive: true));
    root = temp.path;
    folder = p.join(root, 'ReShade');
  });

  Map<String, String> files() => ReShadeRig.filesIn(folder);

  Future<Directory> build(
    String into, {
    String version = '1',
    bool settings = true,
  }) async {
    final from = writeAddonFolder(p.join(root, 'from $into'), {
      'ReShade64.dll': 'ReShade $version',
      'slim/README.md': 'not a filter',
      'slim/Shaders/LUT.fx': 'LUT $version',
      'slim/Textures/lut.png': 'lut.png $version',
      'sweetfx/Shaders/SweetFX/CAS.fx': 'CAS $version',
      'sweetfx/Shaders/SweetFX/Template.fx': 'not a filter either',
      'sweetfx/Textures/SweetFX/Layer.png': 'Layer.png $version',
    });
    final made = Directory(p.join(root, into));
    await buildReShade(made, (
      library: File(p.join(from.path, 'ReShade64.dll')),
      filters: [
        Directory(p.join(from.path, 'slim')),
        Directory(p.join(from.path, 'sweetfx')),
      ],
      rest: null,
    ));
    if (settings) await addReShadeSettings(made);
    return made;
  }

  test(
    'ReShade, both collections of filters, its settings and a preset',
    () async {
      await build('ReShade');

      expect(files(), {
        'ReShade64.asi': 'ReShade 1',
        'ReShade.ini': [
          '[GENERAL]',
          r'EffectSearchPaths=.\reshade-shaders\Shaders\**',
          r'TextureSearchPaths=.\reshade-shaders\Textures\**',
          r'PresetPath=.\Presets\Default.ini',
          r'IntermediateCachePath=.\Cache',
          '',
          '[INPUT]',
          'KeyOverlay=122,0,0,0',
          '',
          '[OVERLAY]',
          'TutorialProgress=4',
          '',
        ].join('\r\n'),
        'Presets/Default.ini': 'Techniques=\r\nTechniqueSorting=\r\n',
        'reshade-shaders/Shaders/LUT.fx': 'LUT 1',
        'reshade-shaders/Shaders/SweetFX/CAS.fx': 'CAS 1',
        'reshade-shaders/Textures/lut.png': 'lut.png 1',
        'reshade-shaders/Textures/SweetFX/Layer.png': 'Layer.png 1',
      });
      expect(Directory(p.join(folder, 'Cache')).listSync(), isEmpty);
    },
  );

  test('settings are only added to a folder that has none', () async {
    final made = Directory(p.join(root, 'made'))..createSync();
    writeAddonFolder(folder, {'Presets/Default.ini': 'mine'});
    await addReShadeSettings(made, inUse: Directory(folder));
    expect(ReShadeRig.filesIn(made.path).keys, ['ReShade.ini']);

    File(p.join(made.path, 'ReShade.ini')).deleteSync();
    writeAddonFolder(folder, {'ReShade.ini': 'mine'});
    File(p.join(folder, 'Presets', 'Default.ini')).deleteSync();
    await addReShadeSettings(made, inUse: Directory(folder));
    expect(ReShadeRig.filesIn(made.path), isEmpty);
  });

  test('what keeps filters off the UI goes beside them', () async {
    final rest = writeAddonFolder(p.join(root, 'rest'), {
      'README.md': 'not needed',
      'ReshadeEffectShaderToggler.addon32': 'the 32-bit one',
      'ReshadeEffectShaderToggler.addon64': 'REST',
      'Shaders/REST_NOOP.fx': 'NOOP',
      'docs/faq.md': 'not needed',
    });
    final placed = await addUiKeeper(Directory(folder), rest, [12, 3]);
    expect(files(), {
      'ReshadeEffectShaderToggler.addon64': 'REST',
      'ReshadeEffectShaderToggler.ini': restIni([12, 3]),
      'reshade-shaders/Shaders/REST_NOOP.fx': 'NOOP',
    });
    expect(placed, unorderedEquals(files().keys));
  });

  group('a newer version', () {
    /// ReShade as the player has it after a while.
    Future<void> used() async {
      await build('ReShade');
      writeAddonFolder(folder, {
        'ReShade.ini': '[INPUT]\r\nKeyOverlay=36,0,0,0\r\n',
        'Presets/Default.ini': 'Techniques=CAS@CAS.fx\r\n',
        'Presets/Mine.ini': 'Techniques=LUT@LUT.fx\r\n',
        'reshade-shaders/Shaders/Mine.fx': 'a filter of the player',
      });
    }

    test('replaces ReShade and its filters, and nothing else', () async {
      await used();
      final before = files();
      final next = await build('next', version: '2', settings: false);
      await placeReShade(
        next,
        Directory(folder),
        replaced: Directory(p.join(root, 'replaced')),
      );

      expect(files(), {
        ...before,
        'ReShade64.asi': 'ReShade 2',
        'reshade-shaders/Shaders/LUT.fx': 'LUT 2',
        'reshade-shaders/Shaders/SweetFX/CAS.fx': 'CAS 2',
        'reshade-shaders/Textures/lut.png': 'lut.png 2',
        'reshade-shaders/Textures/SweetFX/Layer.png': 'Layer.png 2',
      });
    });

    test('can be taken back, files that were missing included', () async {
      await used();
      File(p.join(folder, 'ReShade64.asi')).deleteSync();
      final before = files();
      final undo = await placeReShade(
        await build('next', version: '2', settings: false),
        Directory(folder),
        replaced: Directory(p.join(root, 'replaced')),
      );
      expect(files(), isNot(before));
      await undo();
      expect(files(), before);
    });

    test('can take files away with it, and give them back', () async {
      await used();
      final before = files();
      final undo = await placeReShade(
        await build('next', version: '2', settings: false),
        Directory(folder),
        replaced: Directory(p.join(root, 'replaced')),
        gone: ['reshade-shaders/Shaders/Mine.fx', 'not there.fx'],
      );
      expect(files().keys, isNot(contains('reshade-shaders/Shaders/Mine.fx')));
      expect(files().length, before.length - 1);
      await undo();
      expect(files(), before);
    });

    test('can replace only some files, and add those that are gone', () async {
      await used();
      const cas = 'reshade-shaders/Shaders/SweetFX/CAS.fx';
      const lut = 'reshade-shaders/Shaders/LUT.fx';
      File(p.join(folder, cas)).deleteSync();
      final before = files();
      final undo = await placeReShade(
        await build('next', version: '2', settings: false),
        Directory(folder),
        replaced: Directory(p.join(root, 'replaced')),
        replacing: [reShadeLibrary, lut],
      );
      expect(files(), {
        ...before,
        reShadeLibrary: 'ReShade 2',
        lut: 'LUT 2',
        cas: 'CAS 2',
      });
      await undo();
      expect(files(), before);
    });

    test("that can't be put in place whole leaves everything", () async {
      await used();
      // A folder with the name of one of the files.
      File(p.join(folder, 'reshade-shaders', 'Textures', 'lut.png'))
          .deleteSync();
      Directory(p.join(folder, 'reshade-shaders', 'Textures', 'lut.png', 'x'))
          .createSync(recursive: true);
      final before = files();
      final next = await build('next', version: '2', settings: false);
      await expectLater(
        placeReShade(
          next,
          Directory(folder),
          replaced: Directory(p.join(root, 'replaced')),
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(files(), before);
    });
  });
}
