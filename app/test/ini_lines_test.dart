import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/services/addons/ini_lines.dart';

/// Reading a namespace and changing one value in an `.ini`, by the loader's own rules, with every other byte kept.
void main() {
  group('iniNamespace', () {
    late Directory temp;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('zenith_ini_lines_');
      addTearDown(() => temp.deleteSync(recursive: true));
    });

    Future<String?> namespaceOf(List<int> bytes) =>
        iniNamespace(File(p.join(temp.path, 'a.ini'))..writeAsBytesSync(bytes));

    test('is found after a comment, with CRLF and in any capitals', () async {
      expect(
        await namespaceOf(
          latin1.encode(
            '; by someone\r\n\r\n  NameSpace\t=  rabbitFX \r\n[Constants]\r\n',
          ),
        ),
        'rabbitFX',
      );
    });

    test('is found behind a byte-order mark', () async {
      expect(
        await namespaceOf([
          0xEF,
          0xBB,
          0xBF,
          ...latin1.encode('namespace = RabbitFX\n'),
        ]),
        'RabbitFX',
      );
    });

    test('is not read from a comment or after the first section', () async {
      expect(
        await namespaceOf(
          latin1.encode(
            '; namespace = RabbitFX\n [Constants]\nnamespace = RabbitFX\n',
          ),
        ),
        isNull,
      );
    });

    test('is found in a file that is not valid UTF-8', () async {
      expect(
        await namespaceOf([
          0x3B,
          0xE9,
          0xFF,
          0x0A,
          ...latin1.encode('namespace = RabbitFX'),
        ]),
        'RabbitFX',
      );
    });
  });

  group('a value', () {
    const rabbitFx =
        'namespace = RabbitFX\r\n'
        '[KeyOther]\r\n'
        r'$censor = 0,1'
        '\r\n'
        '[Constants]\r\n'
        r'; persist global $censor = 5'
        '\r\n'
        r'global $censored = 7'
        '\r\n'
        r'persist global $censor = 0'
        '\r\n\r\n'
        '[KeyCensor]\r\n'
        r'$censor = 0,1'
        '\r\n';

    test('changes in its declaration only, one byte of the file', () {
      expect(iniValue(rabbitFx, r'$censor'), '0');

      final changed = withIniValue(rabbitFx, r'$censor', '1')!;

      expect(
        changed,
        rabbitFx.replaceFirst(
          r'persist global $censor = 0',
          r'persist global $censor = 1',
        ),
      );
      final before = latin1.encode(rabbitFx), after = latin1.encode(changed);
      expect(after, hasLength(before.length));
      expect([
        for (var i = 0; i < before.length; i++)
          if (before[i] != after[i]) i,
      ], hasLength(1));
    });

    test('is found when the declaration says global persist', () {
      const text = '[constants]\nGlobal  Persist \$Censor=0';
      expect(iniValue(text, r'$censor'), '0');
      expect(
        withIniValue(text, r'$censor', '1'),
        '[constants]\nGlobal  Persist \$Censor=1',
      );
    });

    for (final words in [
      'global locked',
      'locked global',
      'global persist locked',
      'Persist  Locked\tGlobal',
    ]) {
      test('is found when the declaration says $words', () {
        final text = '[Constants]\r\n$words \$profile = 1 << 0\r\n';
        expect(iniValue(text, r'$profile'), '1 << 0');
        expect(
          withIniValue(text, r'$profile', '0'),
          '[Constants]\r\n$words \$profile = 0\r\n',
        );
      });
    }

    test('is found under its namespaced name in any capitals', () {
      const text =
          '; saved by the game\r\n[Constants]\r\n'
          r'$\zzmiv1\first_run = 0'
          '\r\n'
          r'$\RabbitFX\Censor = 0'
          '\r\n';
      expect(iniValue(text, r'$\rabbitfx\censor'), '0');
      expect(
        withIniValue(text, r'$\rabbitfx\censor', '1'),
        text.replaceFirst(r'Censor = 0', r'Censor = 1'),
      );
    });

    test('keeps bytes that are not valid UTF-8 and mixed line endings', () {
      final before = [
        0x3B, 0xE9, 0xFF, 0x80, 0x0D, 0x0A, //
        ...latin1.encode('[Constants]\n\$\\rabbitfx\\censor =  0 \t\r\n;'),
        0xC3,
      ];
      final after = latin1.encode(
        withIniValue(latin1.decode(before), r'$\rabbitfx\censor', '1')!,
      );
      expect(after, [...before]..[before.lastIndexOf(0x30)] = 0x31);
    });

    test('is null when the line is not there', () {
      const text = '[Constants]\nglobal \$other = 1\n[KeyA]\n\$censor = 0,1\n';
      expect(iniValue(text, r'$censor'), isNull);
      expect(withIniValue(text, r'$censor', '1'), isNull);
    });
  });

  test('withoutIniNamespace drops the lines of that namespace only', () {
    const text =
        '[Constants]\r\n'
        r'$\rabbitfx\censor = 1'
        '\r\n'
        r'$\rabbitfx2\x = 1'
        '\r\n'
        r'$\RabbitFX\other = 2'
        '\r\n'
        r'$\zzmiv1\first_run = 0'
        '\r\n'
        r'$\rabbitfx\last = 3';
    expect(
      withoutIniNamespace(text, 'RabbitFX'),
      '[Constants]\r\n'
      r'$\rabbitfx2\x = 1'
      '\r\n'
      r'$\zzmiv1\first_run = 0'
      '\r\n',
    );
  });
}
