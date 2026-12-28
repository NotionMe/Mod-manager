import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/models/addon.dart';
import 'package:zenith/services/addons/addon_copies.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/addon_archives.dart';
import 'support/log_capture.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// Finding a second RabbitFX, which crashes the game, in the mods that are on and in ZZMI's `Mods`.
void main() {
  late TempLibrary temp;

  /// The folders each scan read, by name, a list per scan.
  late List<List<String>> scans;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zenith_second_rabbitfx_');
    scans = [];
    writeAddonFolder(temp.modFolder('RabbitFX').path, rabbitFxFiles());
  });

  void jacket(String ini, {String at = 'Neon.ini'}) =>
      temp.write('Neon Rider Jacket', at, ini);

  /// A mod with an ini of its own and nothing else.
  void ordinary(String name) =>
      temp.write(name, 'mod.ini', 'namespace = $name\n[Constants]\n');

  /// Opens the library with [on] turned on, and keeps the scan listened to as a card on screen does.
  Future<ProviderContainer> opened({
    List<String> on = const ['RabbitFX'],
  }) async {
    // Gives each folder its uid.
    await temp.service.getModsInfo();
    for (final name in on) {
      expect(await temp.service.activateMod(name), isTrue);
    }
    await temp.addons.write(
      AddonsData(
        installed: {
          AddonId.rabbitFx: AddonRecord(
            uid: temp.uidOf('RabbitFX')!,
            folder: 'RabbitFX',
          ),
        },
      ),
    );
    final container = testContainer(
      overrides: [
        ...temp.overrides,
        addonFinderProvider.overrideWithValue((folders) {
          scans.add([for (final folder in folders) p.basename(folder)]);
          return lookForAddons(folders);
        }),
      ],
    );
    addTearDown(container.dispose);
    await container.read(libraryProvider.future);
    await container.read(addonsProvider.future);
    container.listen(otherRabbitFxProvider, (_, _) {});
    return container;
  }

  Future<List<OtherRabbitFx>> found(ProviderContainer container) =>
      container.read(otherRabbitFxProvider.future);

  Future<void> switchMod(
    ProviderContainer container,
    String name, {
    required bool on,
  }) async {
    on
        ? await temp.service.activateMod(name)
        : await temp.service.deactivateMod(name);
    container
        .read(libraryProvider.notifier)
        .put(
          withModsSwitched(
            container.read(modsProvider),
            on: {if (on) name},
            off: {if (!on) name},
          ),
        );
  }

  test(
    'one in a subfolder of a mod that is on is found, in any capitals',
    () async {
      jacket(
        '; Neon\r\nNameSpace = rabbitfx\r\n[Constants]\r\n',
        at: 'Lib/fx/Main.INI',
      );
      final container = await opened(on: ['RabbitFX', 'Neon Rider Jacket']);

      expect(await found(container), [
        (
          name: 'Neon Rider Jacket',
          folder: temp.modFolder('Neon Rider Jacket').path,
          modId: 'Neon Rider Jacket',
        ),
      ]);
    },
  );

  test(
    'one under DISABLED, one in a mod that is off and the addon itself are not',
    () async {
      jacket('namespace = RabbitFX\n', at: 'Disabled fx/RabbitFX.ini');
      jacket('namespace = RabbitFX\n', at: 'DISABLED.ini');
      jacket('[Constants]\nnamespace = RabbitFX\n');
      temp.write('Frames', 'RabbitFX.ini', 'namespace = RabbitFX\n');
      final container = await opened(on: ['RabbitFX', 'Neon Rider Jacket']);

      expect(await found(container), isEmpty);
      expect(scans, [
        ['Neon Rider Jacket'],
      ]);
    },
  );

  test(
    'a folder put in Mods by hand is found, and one that is off there is not',
    () async {
      for (final name in ['My RabbitFX', 'DISABLED RabbitFX']) {
        writeAddonFolder(p.join(temp.saveMods.path, name), rabbitFxFiles());
      }
      final container = await opened();

      expect(await found(container), [
        (
          name: 'My RabbitFX',
          folder: p.join(temp.saveMods.path, 'My RabbitFX'),
          modId: null,
        ),
      ]);
    },
  );

  test('the other addons that are on are none', () async {
    writeAddonFolder(temp.modFolder('HideUID').path, hideUidFiles());
    writeAddonFolder(temp.modFolder('AgentViewer').path, agentViewerFiles());
    final container = await opened(on: ['RabbitFX', 'HideUID', 'AgentViewer']);

    expect(await found(container), isEmpty);
  });

  test('nothing is read while RabbitFX is off', () async {
    jacket('namespace = RabbitFX\n');
    final container = await opened(on: ['Neon Rider Jacket']);

    expect(await found(container), isEmpty);
    expect(scans, isEmpty);

    await switchMod(container, 'RabbitFX', on: true);
    expect((await found(container)).single.modId, 'Neon Rider Jacket');

    await switchMod(container, 'RabbitFX', on: false);
    expect(await found(container), isEmpty);
    expect(scans, hasLength(1));
  });

  test('turning a mod on reads only that mod', () async {
    ordinary('HUD');
    jacket('namespace = RabbitFX\n');
    final container = await opened(on: ['RabbitFX', 'HUD']);
    expect(await found(container), isEmpty);

    await switchMod(container, 'Neon Rider Jacket', on: true);
    expect((await found(container)).single.modId, 'Neon Rider Jacket');
    expect(scans, [
      ['HUD'],
      ['Neon Rider Jacket'],
    ]);

    await switchMod(container, 'Neon Rider Jacket', on: false);
    expect(await found(container), isEmpty);
    expect(scans, hasLength(2));
  });

  test(
    'a change to a mod that is no change to its files reads nothing',
    () async {
      ordinary('HUD');
      ordinary('Frames');
      final container = await opened(on: ['RabbitFX', 'HUD']);
      await found(container);

      container.read(libraryProvider.notifier).put([
        for (final mod in container.read(modsProvider))
          mod.copyWith(isFavorite: true, description: 'new'),
      ]);
      await found(container);

      expect(scans, hasLength(1));
    },
  );

  test(
    'one taken out or put in by hand shows after the next library scan',
    () async {
      ordinary('HUD');
      jacket('namespace = RabbitFX\n', at: 'fx/RabbitFX.ini');
      final container = await opened(
        on: ['RabbitFX', 'HUD', 'Neon Rider Jacket'],
      );
      expect(await found(container), hasLength(1));

      File(
        p.join(temp.modFolder('Neon Rider Jacket').path, 'fx', 'RabbitFX.ini'),
      ).deleteSync();
      writeAddonFolder(p.join(temp.saveMods.path, 'By hand'), rabbitFxFiles());
      await container.read(libraryProvider.notifier).rescan();

      expect(
        [for (final other in await found(container)) other.name],
        ['By hand'],
      );
      expect(
        scans.last,
        isNot(contains('HUD')),
        reason: 'nothing changed there',
      );
    },
  );

  test('a mod whose files changed is read again', () async {
    ordinary('HUD');
    final container = await opened(on: ['RabbitFX', 'HUD']);
    expect(await found(container), isEmpty);

    writeAddonFolder(p.join(temp.modFolder('HUD').path, 'fx'), rabbitFxFiles());
    await container.read(libraryProvider.notifier).rescan();

    expect((await found(container)).single.modId, 'HUD');
  });

  test('a folder that can not be read is skipped, and logged once', () async {
    final log = LogCapture.install();
    ordinary('HUD');
    jacket('namespace = RabbitFX\n');
    final closed = Directory(p.join(temp.modFolder('HUD').path, 'closed'))
      ..createSync();
    Process.runSync('chmod', ['000', closed.path]);
    addTearDown(() => Process.runSync('chmod', ['755', closed.path]));
    final container = await opened(
      on: ['RabbitFX', 'HUD', 'Neon Rider Jacket'],
    );

    expect((await found(container)).single.modId, 'Neon Rider Jacket');
    await container.read(libraryProvider.notifier).rescan();
    await found(container);

    expect(scans.last, contains('HUD'), reason: 'it may be readable by now');
    expect(log.withMessage('folder not searched for an addon'), hasLength(1));
  }, testOn: 'linux');
}
