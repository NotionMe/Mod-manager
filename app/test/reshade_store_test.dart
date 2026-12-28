import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/services/addons/reshade/launcher_config.dart';
import 'package:zenith/services/addons/reshade/reshade_store.dart';

/// `reshade.json`: what it keeps, and that a file Zenith can't read is never written over.
void main() {
  late ReShadeStore store;

  setUp(() {
    final temp = Directory.systemTemp.createTempSync('zenith_reshade_');
    addTearDown(() => temp.deleteSync(recursive: true));
    store = ReShadeStore(path: p.join(temp.path, 'reshade.json'));
  });

  const original = LauncherLibraries(
    list: 'tools/x.dll\ntools/y.dll',
    signature: 'signed',
    enabled: true,
    mode: 'HOOK',
  );

  test('the record of each ZZMI folder reads back', () async {
    expect(
      await store.write(const {
        '/XXMI/ZZMI': ReShadeRecord(version: '6.9.1', original: original),
        r'D:\other\ZZMI': ReShadeRecord(
          version: '6.8.0',
          original: LauncherLibraries(
            list: '',
            signature: '',
            enabled: false,
            mode: 'DIRECT',
          ),
          uiKept: true,
          uiListFile: 1234,
        ),
      }),
      isTrue,
    );

    final read = (await ReShadeStore(path: store.path).read())!;
    expect(read.keys, ['/XXMI/ZZMI', r'D:\other\ZZMI']);
    final first = read['/XXMI/ZZMI']!;
    expect(first.version, '6.9.1');
    expect(first.original, original);
    expect((first.uiKept, first.uiListFile), (false, null));
    final second = read[r'D:\other\ZZMI']!;
    expect(second.original.mode, 'DIRECT');
    expect((second.uiKept, second.uiListFile), (true, 1234));
  });

  test('without a file, ReShade is installed nowhere', () async {
    expect(await store.read(), isEmpty);
  });

  test("a file that can't be read is never written over", () async {
    for (final broken in [
      '{',
      jsonEncode({'schema_version': 2, 'installed': <String, Object?>{}}),
      jsonEncode({
        'schema_version': 1,
        'installed': {
          '/XXMI/ZZMI': {'version': '6.9.1'},
        },
      }),
    ]) {
      File(store.path).writeAsStringSync(broken);
      expect(await store.read(), isNull);
      expect(await store.write(const {}), isFalse);
      expect(File(store.path).readAsStringSync(), broken);
    }
  });
}
