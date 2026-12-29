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
          ui: (
            list: (file: 1234, shaders: [1611853475, 4133648671]),
            files: ['REST.addon64', 'reshade-shaders/Shaders/REST_NOOP.fx'],
          ),
        ),
      }),
      isTrue,
    );

    final read = (await ReShadeStore(path: store.path).read())!;
    expect(read.keys, ['/XXMI/ZZMI', r'D:\other\ZZMI']);
    final first = read['/XXMI/ZZMI']!;
    expect(first.version, '6.9.1');
    expect(first.original, original);
    expect(first.ui, isNull);
    final second = read[r'D:\other\ZZMI']!;
    expect(second.original.mode, 'DIRECT');
    final ui = second.ui!;
    expect(ui.list.file, 1234);
    expect(ui.list.shaders, [1611853475, 4133648671]);
    expect(ui.files, ['REST.addon64', 'reshade-shaders/Shaders/REST_NOOP.fx']);
  });

  test('a record without a word about the UI has filters over it', () async {
    await store.write(const {
      '/XXMI/ZZMI': ReShadeRecord(version: '6.9.1', original: original),
    });
    final file = File(store.path);
    final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    final installed = json['installed']! as Map<String, Object?>;
    (installed['/XXMI/ZZMI']! as Map<String, Object?>)
      ..remove('ui')
      ..['ui_kept'] = false;
    file.writeAsStringSync(jsonEncode(json));
    expect((await store.read())!.values.single.ui, isNull);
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
