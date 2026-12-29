import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/addon.dart';
import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/models/gamebanana/gb_mod.dart';
import 'package:zenith/models/gamebanana/gb_page.dart';
import 'package:zenith/services/addons/addon_catalog.dart';
import 'package:zenith/services/addons/reshade/ui_list.dart';

import 'support/fixtures.dart';

/// The list of the game's UI shaders: which file of its page it is, what is read from it, and what REST gets.
void main() {
  group('the file on the page', () {
    final page = GbMod.fromJson(
      parseObject(loadGbFixture('addon_page_${addonPageId(AddonId.reShade)}')),
    )!;
    GbFile? pick(List<GbFile>? files) => pickAddonFile(AddonId.reShade, files);
    GbFile file(int id, String name, {bool archived = false}) =>
        GbFile(idRow: id, file: name, isArchived: archived);

    test('is the list, and not the preset beside it', () {
      expect(page.currentFiles!.map((file) => file.file), [
        'uifix11_ddfaa.rar',
        'zenless_preset_zero_23.rar',
      ]);
      expect(pick(page.currentFiles)!.file, 'uifix11_ddfaa.rar');
    });

    test('has any digits, with or without the code GameBanana adds', () {
      for (final name in ['uifix12.rar', 'UIFIX2_0a1b2.zip', 'uifix120.7z']) {
        expect(pick([file(1, name)])?.file, name);
      }
    });

    test('is none when the name says something else, or two fit', () {
      for (final name in ['uifix.rar', 'uifix12_beta.rar', 'my_uifix12.rar']) {
        expect(pick([file(1, name)]), isNull, reason: name);
      }
      expect(pick([file(1, 'uifix11.rar'), file(2, 'uifix12.rar')]), isNull);
      expect(pick([file(1, 'uifix11.rar', archived: true)]), isNull);
    });
  });

  group('the shaders in it', () {
    String list(List<String> lines, {String groups = '1'}) => [
      '[General]',
      'AmountGroups=$groups',
      '',
      '[Group0_VertexShaders]',
      'ShaderHash0=5',
      'AmountHashes=1',
      '',
      '[Group0_PixelShaders]',
      ...lines,
      '',
      '[Group0]',
      'Name=UI',
      'ShaderHash0=7',
    ].join('\r\n');

    test('are those of the first group of pixel shaders', () {
      expect(
        uiShadersIn(
          list([
            'ShaderHash0=1611853475',
            'ShaderHash1=4133648671',
            'AmountHashes=2',
          ]),
        ),
        [1611853475, 4133648671],
      );
    });

    test('are read with spaces and other line endings too', () {
      expect(
        uiShadersIn(
          '[Group0_PixelShaders]\n ShaderHash0 = 12 \nShaderHash1=3\nAmountHashes = 2',
        ),
        [12, 3],
      );
    });

    test('are null when the file has another shape', () {
      for (final (why, text) in [
        ('an empty file', ''),
        ('no such section', '[Group0]\r\nShaderHash0=1'),
        ('no shaders', list(['AmountHashes=0'])),
        ('no amount', list(['ShaderHash0=1'])),
        (
          'a number in another notation',
          list(['ShaderHash0=0x6012', 'AmountHashes=1']),
        ),
        (
          'one that is no number',
          list(['ShaderHash0=1', 'ShaderHash1=', 'AmountHashes=2']),
        ),
        ('one too few', list(['ShaderHash0=1', 'AmountHashes=2'])),
        ('a negative one', list(['ShaderHash0=-1', 'AmountHashes=1'])),
        (
          'more than 32 bits',
          list(['ShaderHash0=4294967296', 'AmountHashes=1']),
        ),
        (
          'a second group',
          list(['ShaderHash0=1', 'AmountHashes=1'], groups: '2'),
        ),
      ]) {
        expect(uiShadersIn(text), isNull, reason: why);
      }
    });
  });

  test("REST's settings mark only these shaders, for every filter", () {
    final ini = restIni([1611853475, 4133648671]);
    expect(ini, endsWith('\r\n'));
    expect(ini.replaceAll('\r\n', ''), isNot(contains(RegExp('[\r\n]'))));

    final lines = ini.split('\r\n');
    for (final line in [
      'AmountGroups=1',
      'ShaderHash0=1611853475',
      'ShaderHash1=4133648671',
      'AmountHashes=2',
      'Active=True',
      'AutoRenderSRV=True',
      'HideMarkedShaders=False',
      'AllowAllTechniques=True',
      'TechniqueExceptions=False',
    ]) {
      expect(lines.where((l) => l == line), hasLength(1), reason: line);
    }
    expect(ini, isNot(contains(RegExp('^Techniques', multiLine: true))));
    expect(ini, isNot(contains('[Group1')));
    expect(uiShadersIn(ini), [1611853475, 4133648671]);
  });
}
