import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/loadout.dart';
import 'package:mod_manager_flutter/screens/loadouts/apply_loadout.dart';
import 'package:mod_manager_flutter/utils/notifications.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';
import 'package:path/path.dart' as p;

import 'support/held_write.dart';
import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// Apply over a real library in a temp directory: what it turns on and off, what it leaves alone, and what it reports (`docs/loadouts.md` §5).
void main() {
  late TempLibrary temp;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_apply_loadout_');
  });

  ModInfo mod(String name, {String characterId = 'ellen', bool active = false}) =>
      ModInfo(id: name, name: name, characterId: characterId, isActive: active, uid: 'uid-$name');

  LoadoutEntry entry(String name, {String characterId = 'ellen'}) =>
      LoadoutEntry(uid: 'uid-$name', name: name, characterId: characterId);

  Loadout loadout(List<LoadoutEntry> entries) =>
      Loadout(id: 'raid', name: 'Raid', entries: entries, savedAt: DateTime.utc(2026, 12, 1));

  void installMod(String name) {
    temp.createMod(name);
    temp.write(name, '$name.ini', '[TextureOverrideBody]\nps-t0 = R\n');
  }

  /// Installs [name] and turns it on, as the held list says it is.
  Future<void> installActive(WidgetTester tester, String name) async {
    installMod(name);
    await tester.runAsync(() async {
      expect(await temp.service.activateMod(name), isTrue);
    });
  }

  String linkPath(String name) => p.join(temp.saveMods.path, name);

  bool linked(String name) => Link(linkPath(name)).existsSync();

  List<(String, String)> notified(ProviderContainer container) =>
      [for (final n in container.read(notificationsProvider)) (n.title, n.body)];

  /// The run [_ApplyButton]'s last press started.
  Future<bool>? applying;

  /// Mounts a button that applies [target] over [mods], held in memory, and hands back the container.
  /// With [gameRunning], the game reads as running, so a switch would raise the F10 reminder.
  Future<ProviderContainer> pumpApply(
    WidgetTester tester,
    List<ModInfo> mods,
    Loadout target, {
    bool gameRunning = false,
  }) async {
    applying = null;
    final container = testContainer(overrides: [
      libraryOf(mods),
      ...temp.overrides,
      if (gameRunning) isGameRunningProvider.overrideWithValue(() async => true),
    ]);
    addTearDown(container.dispose);
    // The library is read as a page showing it reads it, so a write started now records whether its mod was on.
    container.read(modsProvider);
    await pumpLocalized(
      tester,
      _ApplyButton(loadout: target, onApply: (run) => applying = run),
      container: container,
    );
    expectBuilt(_ApplyButton);
    return container;
  }

  /// Presses Apply and waits in real time for the run to end; answers whether it ran.
  Future<bool> pressApply(WidgetTester tester) async {
    final ran = await tester.runAsync(() async {
      await tester.tap(find.text('Apply'));
      return applying!;
    });
    await tester.pumpAndSettle();
    return ran!;
  }

  testWidgets('apply turns off what is outside and on what is in', (tester) async {
    installMod('Ellen School');
    await installActive(tester, 'Ellen Maid');
    await installActive(tester, 'HUD');
    final container = await pumpApply(
      tester,
      [mod('Ellen School'), mod('Ellen Maid', active: true), mod('HUD', characterId: 'cat_ui', active: true)],
      loadout([entry('Ellen School')]),
    );

    expect(await pressApply(tester), isTrue);

    expect(linked('Ellen School'), isTrue);
    expect(linked('Ellen Maid'), isFalse);
    expect(linked('HUD'), isFalse);
    expect(temp.config.activeMods, ['Ellen School']);
    expect(container.read(allModsBulkRunningProvider), isFalse);
  });

  testWidgets('apply puts back two mods of one character under One at a time', (tester) async {
    // One already on, so a One at a time switch-off of the character's other mods would take it out.
    await installActive(tester, 'Ellen School');
    installMod('Ellen Maid');
    final container = await pumpApply(
      tester,
      [mod('Ellen School', active: true), mod('Ellen Maid')],
      loadout([entry('Ellen School'), entry('Ellen Maid')]),
    );
    container.read(oneAtATimeProvider.notifier).state = {'ellen': true};

    await pressApply(tester);

    expect(linked('Ellen School'), isTrue);
    expect(linked('Ellen Maid'), isTrue);
    expect(notified(container), isEmpty);
  });

  testWidgets('a shader refusal skips that mod only', (tester) async {
    File(p.join(temp.root.path, 'd3dx.ini')).writeAsStringSync('[Rendering]\noverride_directory = ShaderFixes\n');
    installMod('Shader One');
    temp.write('Shader One', 'ShaderFixes/x.hlsl', 'one');
    installMod('Shader Two');
    temp.write('Shader Two', 'ShaderFixes/x.hlsl', 'two');
    installMod('Plain');
    final container = await pumpApply(
      tester,
      [mod('Shader One'), mod('Shader Two'), mod('Plain')],
      loadout([entry('Shader One'), entry('Shader Two'), entry('Plain')]),
    );

    await pressApply(tester);

    expect(linked('Shader One'), isTrue);
    expect(linked('Shader Two'), isFalse);
    expect(linked('Plain'), isTrue);
    final notifications = container.read(notificationsProvider);
    expect([for (final n in notifications) n.kind], [NotificationKind.error]);
    expect(notifications.single.body, startsWith('Shader Two stays off'));
  });

  testWidgets('apply swaps two mods that ship the same shader file', (tester) async {
    File(p.join(temp.root.path, 'd3dx.ini')).writeAsStringSync('[Rendering]\noverride_directory = ShaderFixes\n');
    installMod('Shader One');
    temp.write('Shader One', 'ShaderFixes/x.hlsl', 'one');
    await tester.runAsync(() async {
      expect(await temp.service.activateMod('Shader One'), isTrue);
    });
    installMod('Shader Two');
    temp.write('Shader Two', 'ShaderFixes/x.hlsl', 'two');
    final container = await pumpApply(
      tester,
      [mod('Shader One', active: true), mod('Shader Two')],
      loadout([entry('Shader Two')]),
    );

    await pressApply(tester);

    expect(linked('Shader Two'), isTrue);
    expect(linked('Shader One'), isFalse);
    expect(File(p.join(temp.root.path, 'ShaderFixes', 'x.hlsl')).readAsStringSync(), 'two');
    expect(notified(container), isEmpty);
  });

  testWidgets('dead links and foreign links survive apply', (tester) async {
    await installActive(tester, 'Ellen School');
    installMod('Ellen Maid');
    final elsewhere = Directory(p.join(temp.root.path, 'elsewhere', 'Ellen Maid'))..createSync(recursive: true);
    Link(linkPath('Ellen Maid')).createSync(elsewhere.path);
    final gone = p.join(temp.mods.path, 'Old');
    Link(linkPath('Old')).createSync(gone);
    // A link of its name that isn't its own reads off.
    final container = await pumpApply(
      tester,
      [mod('Ellen School', active: true), mod('Ellen Maid')],
      Loadout.vanilla('Vanilla'),
    );

    await pressApply(tester);

    expect(linked('Ellen School'), isFalse);
    expect(Link(linkPath('Ellen Maid')).targetSync(), elsewhere.path);
    expect(Link(linkPath('Old')).targetSync(), gone);
    expect(notified(container), isEmpty);
  });

  testWidgets('a missing mod is named, the rest applies', (tester) async {
    installMod('Ellen School');
    await installActive(tester, 'Ellen Maid');
    final container = await pumpApply(
      tester,
      [mod('Ellen School'), mod('Ellen Maid', active: true)],
      loadout([entry('Ellen School'), entry('Lost Mod', characterId: 'miyabi')]),
    );

    await pressApply(tester);

    expect(linked('Ellen School'), isTrue);
    expect(linked('Ellen Maid'), isFalse);
    final notifications = container.read(notificationsProvider);
    expect([for (final n in notifications) n.kind], [NotificationKind.warning]);
    expect(notifications.single.title, "Skipped what isn't in your library");
    expect(notifications.single.body, "Lost Mod. It stays in the loadout for when it's back.");
    expect(notifications.single.characterId, 'miyabi');
  });

  testWidgets('a mod being written that should go off is left off by its write', (tester) async {
    installMod('Ellen School');
    await installActive(tester, 'Ellen Maid');
    final container = await pumpApply(
      tester,
      [mod('Ellen School'), mod('Ellen Maid', active: true)],
      loadout([entry('Ellen School')]),
    );
    final write = holdWrite(container, 'Ellen Maid');

    await pressApply(tester);

    expect(linked('Ellen School'), isTrue);
    expect(linked('Ellen Maid'), isFalse);
    expect(leftOffAfterWrite(container, 'Ellen Maid'), isTrue);
    expect(notified(container), isEmpty);
    await tester.runAsync(write.release);
    expect(linked('Ellen Maid'), isFalse);
  });

  testWidgets('a mod being written that should go on is skipped and named', (tester) async {
    installMod('Ellen School');
    installMod('Miyabi Kimono');
    final container = await pumpApply(
      tester,
      [mod('Ellen School'), mod('Miyabi Kimono', characterId: 'miyabi')],
      loadout([entry('Ellen School'), entry('Miyabi Kimono', characterId: 'miyabi')]),
    );
    final write = holdWrite(container, 'Miyabi Kimono');

    await pressApply(tester);

    expect(linked('Ellen School'), isTrue);
    expect(linked('Miyabi Kimono'), isFalse);
    expect(notified(container), [
      (
        '1 mod skipped while its folder is being changed',
        'Miyabi Kimono. Try again once the update, reinstall, patch or restore is done.',
      ),
    ]);
    await tester.runAsync(write.release);
  });

  testWidgets('apply outlives the page', (tester) async {
    for (final name in ['One', 'Two', 'Three']) {
      installMod(name);
    }
    await installActive(tester, 'Four');
    final container = await pumpApply(
      tester,
      [mod('One'), mod('Two'), mod('Three'), mod('Four', active: true)],
      loadout([entry('One'), entry('Two'), entry('Three')]),
    );
    final scans = container.read(libraryScansProvider);

    await tester.runAsync(() => tester.tap(find.text('Apply')));
    expect(container.read(allModsBulkRunningProvider), isTrue, reason: 'the run is still going');
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const SizedBox()));
    expect(find.byType(_ApplyButton), findsNothing);
    await tester.runAsync(() => applying!);

    expect([for (final name in ['One', 'Two', 'Three', 'Four']) linked(name)], [true, true, true, false]);
    expect(container.read(libraryScansProvider), scans + 1);
    expect(container.read(allModsBulkRunningProvider), isFalse);
    expect(notified(container), isEmpty);
  });

  testWidgets('apply does not start beside a bulk action', (tester) async {
    installMod('Ellen School');
    await installActive(tester, 'Ellen Maid');
    final container = await pumpApply(
      tester,
      [mod('Ellen School'), mod('Ellen Maid', active: true)],
      loadout([entry('Ellen School')]),
    );
    container.read(allModsBulkRunningProvider.notifier).state = true;

    expect(await pressApply(tester), isFalse);

    expect(linked('Ellen School'), isFalse);
    expect(linked('Ellen Maid'), isTrue);
    expect(container.read(allModsBulkRunningProvider), isTrue, reason: 'the flag is the other action\'s to clear');
    expect(notified(container), isEmpty);
  });

  testWidgets('apply does not start while a switch press is in flight', (tester) async {
    installMod('Ellen School');
    final container = await pumpApply(tester, [mod('Ellen School')], loadout([entry('Ellen School')]));
    final write = holdWrite(container, 'Ellen School');
    // A press on a mod being written waits for its write, so it stays in flight until the release.
    final press = container.read(libraryTogglesProvider.notifier).run('Ellen School', () async => true);

    expect(await pressApply(tester), isFalse);

    expect(linked('Ellen School'), isFalse);
    await tester.runAsync(() async {
      await write.release();
      await press;
    });
  });

  testWidgets('apply reports nothing when everything worked, not even the F10 reminder', (tester) async {
    installMod('Ellen School');
    await installActive(tester, 'Ellen Maid');
    final container = await pumpApply(
      tester,
      [mod('Ellen School'), mod('Ellen Maid', active: true)],
      loadout([entry('Ellen School')]),
      gameRunning: true,
    );
    expect(container.read(remindF10Provider), isTrue);
    expect(await tester.runAsync(container.read(isGameRunningProvider)), isTrue);
    final working = <AppNotification>[];
    final listening = container.listen<List<AppNotification>>(notificationsProvider, (_, next) {
      for (final n in next) {
        if (n.kind == NotificationKind.working && !working.any((w) => w.id == n.id)) working.add(n);
      }
    });
    addTearDown(listening.close);

    await pressApply(tester);

    expect([for (final n in working) (n.title, n.body)], [('Applying Raid: changing 2 mods…', 'Ellen Maid and Ellen School')]);
    expect(notified(container), isEmpty);
  });
}

/// The least a page needs to apply a loadout: one button, pressed as the Loadouts page's Apply is.
class _ApplyButton extends StatelessWidget {
  const _ApplyButton({required this.loadout, required this.onApply});

  final Loadout loadout;
  final void Function(Future<bool> run) onApply;

  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed: () => onApply(applyLoadout(context, ProviderScope.containerOf(context, listen: false), loadout)),
        child: const Text('Apply'),
      );
}
