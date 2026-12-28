import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/addons/reshade/reshade_ini.dart';
import 'package:zenith/services/key_combo.dart';

/// The key of ReShade's menu, between ReShade's own way of writing it and the one that Edit info uses.
void main() {
  group('a key', () {
    for (final (combo, value) in [
      ('VK_F11', '122,0,0,0'),
      ('VK_HOME', '36,0,0,0'),
      ('ctrl VK_F11', '122,1,0,0'),
      ('shift VK_F11', '122,0,1,0'),
      ('alt VK_F11', '122,0,0,1'),
      ('ctrl shift k', '75,1,1,0'),
      ('a', '65,0,0,0'),
      ('z', '90,0,0,0'),
      ('0', '48,0,0,0'),
      ('9', '57,0,0,0'),
      ('VK_NUMPAD0', '96,0,0,0'),
      ('VK_NUMPAD9', '105,0,0,0'),
      ('VK_OEM_3', '192,0,0,0'),
      ('VK_OEM_PLUS', '187,0,0,0'),
      ('ctrl alt shift VK_OEM_7', '222,1,1,1'),
    ]) {
      test('$combo is $value, both ways', () {
        expect(reShadeKeyOf(combo), value);
        expect(comboOfReShadeKey(value), combo);
      });
    }

    test(
      'with the Windows key is refused, since ReShade has no place for it',
      () {
        expect(reShadeKeyOf('windows VK_F11'), isNull);
        expect(reShadeKeyOf('ctrl windows k'), isNull);
      },
    );

    test('that has no name gives no combination', () {
      expect(comboOfReShadeKey('5,0,0,0'), isNull);
      expect(comboOfReShadeKey('0,0,0,0'), isNull);
      expect(comboOfReShadeKey(''), isNull);
      expect(reShadeKeyOf('VK_NONSENSE'), isNull);
      expect(reShadeKeyOf('ctrl'), isNull);
    });

    test('that can be recorded can be written, and has a code of its own', () {
      final codes = <String, String>{};
      for (final key in LogicalKeyboardKey.knownLogicalKeys) {
        final name = iniKeyName(key);
        if (name == null) continue;
        final value = reShadeKeyOf(name);
        expect(value, isNotNull, reason: name);
        expect(comboOfReShadeKey(value!), name);
        expect(codes.putIfAbsent(value, () => name), name);
      }
      expect(codes.length, greaterThan(90));
    });
  });

  group('shown is', () {
    test('its combination', () {
      expect(shownReShadeKey('122,1,0,0'), 'ctrl VK_F11');
    });
    test('its number when it has no name', () {
      expect(shownReShadeKey('255,0,0,0'), '255');
      expect(shownReShadeKey('255,1,0,1'), 'ctrl alt 255');
    });
    test('Home when the file has none, as in ReShade itself', () {
      expect(shownReShadeKey(null), 'VK_HOME');
    });
    test('nothing when the player cleared it', () {
      expect(shownReShadeKey('0,0,0,0'), '');
    });
  });

  group('a new key', () {
    test('changes its value and no other byte', () {
      const before =
          '[GENERAL]\r\nKeyOverlay=1\r\n\r\n[INPUT]\r\nKeyFPS=0,0,0,0\r\n  KeyOverlay = 122,0,0,0  \r\nKeyReload=0,0,0,0\n\u00E9';
      expect(
        withReShadeMenuKey(before, '36,1,0,0'),
        before.replaceFirst('122,0,0,0', '36,1,0,0'),
      );
    });

    test('gets a line when there is none', () {
      expect(
        withReShadeMenuKey(
          '[INPUT]\r\nKeyFPS=0,0,0,0\r\n\r\n[STYLE]\r\nAlpha=1\r\n',
          '36,0,0,0',
        ),
        '[INPUT]\r\nKeyOverlay=36,0,0,0\r\nKeyFPS=0,0,0,0\r\n\r\n[STYLE]\r\nAlpha=1\r\n',
      );
      expect(
        withReShadeMenuKey('[INPUT]', '36,0,0,0'),
        '[INPUT]\r\nKeyOverlay=36,0,0,0\r\n',
      );
    });

    test('gets a section when there is none', () {
      expect(
        withReShadeMenuKey('[STYLE]\nAlpha=1', '36,0,0,0'),
        '[STYLE]\nAlpha=1\n[INPUT]\nKeyOverlay=36,0,0,0\n',
      );
      expect(
        withReShadeMenuKey('', '36,0,0,0'),
        '[INPUT]\r\nKeyOverlay=36,0,0,0\r\n',
      );
    });

    test('is what is read back', () {
      for (final before in [
        '',
        '[INPUT]',
        '[STYLE]\nAlpha=1',
        '[INPUT]\nKeyOverlay=\n',
      ]) {
        expect(
          reShadeMenuKey(withReShadeMenuKey(before, '36,0,1,0')),
          '36,0,1,0',
        );
      }
    });
  });

  test('the menu key is read from its own section', () {
    expect(reShadeMenuKey('[INPUT]\r\nKeyOverlay=36,1,0,0\r\n'), '36,1,0,0');
    expect(reShadeMenuKey('[OTHER]\r\nKeyOverlay=36,1,0,0\r\n'), isNull);
    expect(reShadeMenuKey(''), isNull);
  });
}
