import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/models/addon.dart';
import 'package:zenith/services/addons/addon_store.dart';
import 'package:zenith/utils/addon_providers.dart';

import 'support/test_container.dart';

/// `addons.json`: what it keeps, and that a file Zenith can't read is never written over.
void main() {
  late Directory temp;
  late AddonStore store;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('zenith_addons_');
    store = AddonStore(path: p.join(temp.path, 'addons.json'));
  });

  tearDown(() => temp.deleteSync(recursive: true));

  const data = AddonsData(
    installed: {
      AddonId.rabbitFx: AddonRecord(
        uid: 'a1',
        folder: 'RabbitFX',
        settings: AddonSettings(shaderCache: false),
      ),
      AddonId.censorRemover: AddonRecord(
        uid: 'b2',
        folder: 'Censor Remover (2)',
        settings: AddonSettings(noOutlines: true),
      ),
    },
    bannerHiddenFor: {'c3', 'd4'},
    refused: {AddonId.rabbitFx: (fileId: 1864930, appVersion: '3.0.0')},
  );

  test('what is written reads back', () async {
    expect(await store.write(data), isTrue);

    final read = (await AddonStore(path: store.path).read())!;
    expect(read.installed.keys, [AddonId.rabbitFx, AddonId.censorRemover]);
    final rabbitFx = read.installed[AddonId.rabbitFx]!;
    expect((rabbitFx.uid, rabbitFx.folder), ('a1', 'RabbitFX'));
    expect(rabbitFx.settings.shaderCache, isFalse);
    expect(rabbitFx.settings.noOutlines, isFalse);
    final remover = read.installed[AddonId.censorRemover]!;
    expect((remover.uid, remover.folder), ('b2', 'Censor Remover (2)'));
    expect(remover.settings.shaderCache, isTrue);
    expect(remover.settings.noOutlines, isTrue);
    expect(read.bannerHiddenFor, {'c3', 'd4'});
    expect(read.refused, {
      AddonId.rabbitFx: (fileId: 1864930, appVersion: '3.0.0'),
    });
    expect(File('${store.path}.tmp').existsSync(), isFalse);
  });

  test('the settings kept in a Config.ini read back', () async {
    const settings = AddonSettings(
      hides: {HideUidPart.corner, HideUidPart.afterF6},
      greenScreen: 0x0000FF,
      moveSpeed: 0.45,
      turnSpeed: 2,
    );
    await store.write(
      const AddonsData(
        installed: {
          AddonId.agentViewer: AddonRecord(
            uid: 'a1',
            folder: 'AgentViewer',
            settings: settings,
          ),
        },
      ),
    );

    final read = (await AddonStore(path: store.path).read())!;
    expect(read.installed[AddonId.agentViewer]!.settings, settings);
    final written = jsonDecode(File(store.path).readAsStringSync()) as Map;
    expect(written['installed']['agent_viewer']['settings'], {
      'shader_cache': true,
      'no_outlines': false,
      'hides': ['corner', 'afterF6'],
      'green_screen': '#0000ff',
      'move_speed': 0.45,
      'turn_speed': 2.0,
    });
  });

  test('a hidden part of a later version is left out', () async {
    File(store.path).writeAsStringSync(
      jsonEncode({
        'schema_version': 1,
        'installed': {
          'rabbitfx': {
            'uid': 'a1',
            'folder': 'RabbitFX',
            'settings': {
              'hides': ['photo', 'later_part'],
              'green_screen': '#22ff00',
              'move_speed': 1,
            },
          },
        },
        'banner_hidden_for': <String>[],
        'refused': <String, Object?>{},
      }),
    );

    expect(
      (await store.read())!.installed[AddonId.rabbitFx]!.settings,
      const AddonSettings(hides: {HideUidPart.photo}, moveSpeed: 1),
    );
  });

  test('a missing file reads as no addons', () async {
    final read = (await store.read())!;

    expect(read.installed, isEmpty);
    expect(read.bannerHiddenFor, isEmpty);
    expect(read.refused, isEmpty);
  });

  test('a setting the file lacks reads as its default', () async {
    File(store.path).writeAsStringSync(
      jsonEncode({
        'schema_version': 1,
        'installed': {
          'rabbitfx': {'uid': 'a1', 'folder': 'RabbitFX', 'settings': {}},
        },
        'banner_hidden_for': <String>[],
        'refused': <String, Object?>{},
      }),
    );

    final settings =
        (await store.read())!.installed[AddonId.rabbitFx]!.settings;
    expect(settings.shaderCache, isTrue);
    expect(settings.noOutlines, isFalse);
    expect(
      settings.hides,
      {...HideUidPart.values}..remove(HideUidPart.photoName),
    );
    expect(settings.greenScreen, 0x22FF00);
    expect((settings.moveSpeed, settings.turnSpeed), (0.3, 1.0));
  });

  for (final (what, contents) in [
    ('truncated', '{"schema_version": 1, "installed": {"rabbitfx"'),
    ('of a newer schema', '{"schema_version": 2, "installed": {}}'),
  ]) {
    test('a file $what is not written over', () async {
      File(store.path).writeAsStringSync(contents);

      expect(await store.read(), isNull);
      expect(await store.write(data), isFalse);
      expect(File(store.path).readAsStringSync(), contents);
    });
  }

  test('an addon of a later version is kept as it was written', () async {
    const later = {
      'uid': 'z9',
      'folder': 'Later',
      'settings': {'colour': '#00ff00'},
      'more': [1, 2],
    };
    File(store.path).writeAsStringSync(
      jsonEncode({
        'schema_version': 1,
        'installed': {
          'later_one': later,
          'rabbitfx': {'uid': 'a1', 'folder': 'RabbitFX', 'settings': {}},
        },
        'banner_hidden_for': <String>[],
        'refused': {
          'later_one': {'file_id': 7, 'app_version': '4.0.0', 'why': 'shape'},
        },
      }),
    );
    final container = testContainer(
      overrides: [addonStoreProvider.overrideWithValue(store)],
    );
    addTearDown(container.dispose);

    expect((await container.read(addonsProvider.future)).uids, {'a1'});
    expect(
      await container
          .read(addonsProvider.notifier)
          .change((was) => was.copyWith(installed: {}, refused: {})),
      isTrue,
    );

    final written = jsonDecode(File(store.path).readAsStringSync()) as Map;
    expect(written['installed'], {'later_one': later});
    expect(written['refused'], {
      'later_one': {'file_id': 7, 'app_version': '4.0.0', 'why': 'shape'},
    });
  });

  group('addonsProvider', () {
    test('writes a change and shows it', () async {
      final container = testContainer(
        overrides: [addonStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);

      final changes = [
        container
            .read(addonsProvider.notifier)
            .change((was) => was.copyWith(installed: data.installed)),
        container
            .read(addonsProvider.notifier)
            .change((was) => was.copyWith(bannerHiddenFor: {'c3'})),
      ];
      expect(await Future.wait(changes), [true, true]);

      final shown = container.read(addonsProvider).requireValue;
      expect(shown.uids, {'a1', 'b2'}, reason: 'the second change kept it');
      expect(shown.bannerHiddenFor, {'c3'});
      expect((await store.read())!.uids, {'a1', 'b2'});
    });

    test('changes nothing while the file can not be read', () async {
      File(store.path).writeAsStringSync('{');
      final container = testContainer(
        overrides: [addonStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);

      expect(
        await container.read(addonsProvider.notifier).change((_) => data),
        isFalse,
      );
      expect(container.read(addonsProvider).hasError, isTrue);
      expect(File(store.path).readAsStringSync(), '{');
    });

    test('refuses the default path in tests', () async {
      final container = testContainer();
      addTearDown(container.dispose);

      await expectLater(
        container.read(addonsProvider.future),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('addonStoreProvider.overrideWithValue'),
          ),
        ),
      );
    });
  });
}
