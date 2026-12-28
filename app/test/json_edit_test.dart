import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/utils/json_edit.dart';

/// Replacing one value in a JSON file while every other byte stays.
void main() {
  /// As the XXMI Launcher writes its settings: an indent of 4, CRLF, and `\u` for anything that isn't ASCII.
  final text =
      r'''
{
    "Launcher": {
        "folder": "D:\\\u0406\u0433\u0440\u0438 {1}\\",
        "list": "outside"
    },
    "Importers": {
        "GIMI": {
            "Importer": {
                "list": "",
                "enabled": false
            }
        },
        "ZZMI": {
            "Importer": {
                "names": [
                    "ZenlessZoneZero.exe",
                    {
                        "list": "in an array"
                    }
                ],
                "note": "\"list\": \"not a key\", [{",
                "list": "",
                "enabled": false,
                "delay": 0.50,
                "empty": {},
                "last": null
            }
        }
    }
}'''
          .replaceAll('\n', '\r\n');
  const importer = ['Importers', 'ZZMI', 'Importer'];

  /// [text] with [was], which is in ZZMI's part and there only once, written as [now].
  String expected(String was, String now) {
    final from = text.indexOf('"ZZMI"');
    expect(was.allMatches(text.substring(from)), hasLength(1));
    return text.replaceFirst(was, now, from);
  }

  test('only the value changes, and the same key elsewhere stays', () {
    expect(
      withJsonValue(text, [...importer, 'list'], 'ZZMI/a.dll'),
      expected('"list": "",', '"list": "ZZMI/a.dll",'),
    );
    expect(
      withJsonValue(text, [...importer, 'enabled'], true),
      expected('"enabled": false', '"enabled": true'),
    );
    expect(
      withJsonValue(text, [...importer, 'delay'], 1),
      expected('0.50', '1'),
    );
    expect(
      withJsonValue(text, [...importer, 'last'], 'x'),
      expected('null', '"x"'),
    );
  });

  test('a value that is an object or a list is replaced whole', () {
    expect(withJsonValue(text, [...importer, 'empty'], 1), expected('{}', '1'));
    final names = withJsonValue(text, [...importer, 'names'], <String>[])!;
    expect(names, contains('"names": [],\r\n                "note"'));
  });

  test('the value it already has gives the same text', () {
    expect(withJsonValue(text, [...importer, 'enabled'], false), text);
  });

  test('quotes, backslashes and line breaks are escaped, and so is all that is not ASCII', () {
    const value = 'D:\\Ігри\\"a".dll\nb.dll 🎮';
    final edited = withJsonValue(text, [...importer, 'list'], value)!;

    expect(
      edited,
      expected(
        '"list": "",',
        r'"list": "D:\\\u0406\u0433\u0440\u0438\\\"a\".dll\nb.dll \ud83c\udfae",',
      ),
    );
    expect(
      ((jsonDecode(edited) as Map)['Importers']
          as Map)['ZZMI']['Importer']['list'],
      value,
    );
  });

  test("a path that isn't there gives null", () {
    expect(withJsonValue(text, [...importer, 'gone'], 1), isNull);
    expect(withJsonValue(text, ['Importers', 'WWMI', 'Importer'], 1), isNull);
    expect(withJsonValue(text, [...importer, 'enabled', 'deeper'], 1), isNull);
    expect(withJsonValue(text, ['list'], 1), isNull);
    expect(withJsonValue('', ['list'], 1), isNull);
  });
}
