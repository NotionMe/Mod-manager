import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/l10n/app_localizations.dart';
import 'package:zenith/models/addon.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/loadout.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/screens/all_mods/all_mods_view.dart';
import 'package:zenith/screens/components/library_actions_host.dart';
import 'package:zenith/screens/components/mod_switch_press.dart';
import 'package:zenith/screens/components/palette/command_palette_host.dart';
import 'package:zenith/screens/components/palette/palette_rows.dart';
import 'package:zenith/screens/dialogs/import_selection_dialog.dart';
import 'package:zenith/screens/dialogs/make_patch_flow.dart';
import 'package:zenith/screens/dialogs/patch_install_flow.dart';
import 'package:zenith/screens/dialogs/patch_install_prompt.dart';
import 'package:zenith/screens/loadouts/apply_loadout.dart';
import 'package:zenith/screens/loadouts/loadouts_screen.dart';
import 'package:zenith/screens/loadouts/save_loadout_dialog.dart';
import 'package:zenith/screens/shell/app_sidebar.dart';
import 'package:zenith/screens/components/sidebar_nav_item.dart';
import 'package:zenith/services/addons/addon_store.dart';
import 'package:zenith/services/loadout_store.dart';
import 'package:zenith/services/palette_search.dart';
import 'package:zenith/services/update_check.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/notifications.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/all_mods_harness.dart';
import 'support/held_write.dart';
import 'support/localized_harness.dart';
import 'support/mods_screen_harness.dart';
import 'support/origin_shorthand.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// An addon is left out wherever ordinary mods are shown, counted, checked or switched.
///
/// Every test has a real library with RabbitFX, recorded as an addon and on, beside two ordinary mods.
/// HUD is on and Frames is off. All three are filed under UI, so a rule that works per group would reach the addon.
void main() {
  late TempLibrary temp;
  late LoadoutStore loadouts;
  late String rabbitFxUid;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zenith_addons_outside_');
    loadouts = LoadoutStore(path: p.join(temp.root.path, 'loadouts.json'));
    for (final (i, name) in ['RabbitFX', 'HUD', 'Frames'].indexed) {
      temp.write(name, '$name.ini', '[TextureOverrideBody]\nps-t0 = R\n');
      await temp.writeOrigin(
        name,
        originFixture(
          source: 'gamebanana',
          modId: 100 + i,
          modIdConfidence: OriginConfidence.user,
        ),
      );
      await temp.service.setModCharacter(name, 'cat_ui');
    }
    // Gives each folder its uid.
    await temp.service.getModsInfo();
    for (final name in ['RabbitFX', 'HUD']) {
      expect(await temp.service.activateMod(name), isTrue);
    }
    rabbitFxUid = temp.uidOf('RabbitFX')!;
    await temp.addons.write(
      AddonsData(
        installed: {
          AddonId.rabbitFx: AddonRecord(uid: rabbitFxUid, folder: 'RabbitFX'),
        },
      ),
    );
  });

  ProviderContainer containerWith({AddonStore? store}) {
    final container = testContainer(
      overrides: [
        ...temp.overrides,
        if (store != null) addonStoreProvider.overrideWithValue(store),
        loadoutStoreProvider.overrideWithValue(loadouts),
        zzmiFoundProvider.overrideWith((ref) async => true),
        modBackupsProvider.overrideWith((ref) async => <String>{}),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  /// A container that has read the library and the record.
  Future<ProviderContainer> opened() async {
    final container = containerWith();
    await container.read(libraryProvider.future);
    await container.read(addonsProvider.future);
    return container;
  }

  Future<ProviderContainer> openedIn(WidgetTester tester) async {
    final container = (await tester.runAsync(() async {
      final container = await opened();
      await container.read(loadoutsProvider.future);
      return container;
    }))!;
    return container;
  }

  bool linked(String name) =>
      Link(p.join(temp.saveMods.path, name)).existsSync();

  LoadoutEntry entry(String name) =>
      LoadoutEntry(uid: temp.uidOf(name)!, name: name, characterId: 'cat_ui');

  Loadout loadout(List<LoadoutEntry> entries) => Loadout(
    id: 'raid',
    name: 'Raid',
    entries: entries,
    savedAt: DateTime.utc(2026, 12, 1),
  );

  List<String> notified(ProviderContainer container) => [
    for (final card in container.read(notificationsProvider)) card.title,
  ];

  group('counts', () {
    test("a character's count and mods", () async {
      final container = await opened();

      expect(container.read(modsProvider), hasLength(3));
      final counts = container.read(libraryGroupCountsProvider)['cat_ui']!;
      expect((counts.mods, counts.active), (2, 1));
      container.read(selectedCharacterIdProvider.notifier).state = 'cat_ui';
      expect(
        {
          for (final mod in container.read(currentCharacterSkinsProvider))
            mod.id,
        },
        {'HUD', 'Frames'},
      );
    });

    test('updates, and what a check looks up', () async {
      final container = await opened();
      container.read(modUpdateChecksProvider.notifier).state = {
        for (final name in ['RabbitFX', 'HUD', 'Frames'])
          name: const UpdateCheck(outcome: UpdateOutcome.updateAvailable),
      };

      expect(container.read(libraryUpdateCountProvider), 2);
      expect(container.read(libraryGroupCountsProvider)['cat_ui']!.updates, 2);
      expect(
        container.read(bulkUpdateCheckPlanProvider).modIds,
        unorderedEquals([101, 102]),
      );
    });

    testWidgets("the sidebar's All mods and mods active", (tester) async {
      final container = await openedIn(tester);
      await pumpLocalized(
        tester,
        const Align(
          alignment: Alignment.topLeft,
          child: SizedBox(height: 760, child: AppSidebar()),
        ),
        container: container,
      );
      expectBuilt(AppSidebar);

      final allMods = find.widgetWithText(SidebarNavItem, 'All mods');
      expect(tester.widget<SidebarNavItem>(allMods).count, 2);
      expect(
        find.textContaining('1 mod active', findRichText: true),
        findsOneWidget,
      );
    });
  });

  testWidgets('All mods lists the ordinary mods, and Ctrl K an addon as one', (
    tester,
  ) async {
    final container = await openedIn(tester);
    await loadTableFonts(tester);
    await pumpLocalized(
      tester,
      LibraryActionsHost(
        child: CommandPaletteHost(child: allModsViewForTest()),
      ),
      container: container,
      surfaceSize: const Size(1400, 900),
    );
    expectBuilt(AllModsView);

    expect(rowBox('HUD'), findsOneWidget);
    expect(rowBox('Frames'), findsOneWidget);
    expect(rowBox('RabbitFX'), findsNothing);

    container.read(commandPaletteRequestProvider.notifier).state++;
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'rabbitfx');
    await tester.pumpAndSettle();
    final entries = [
      for (final row in tester.widgetList<PaletteEntryRow>(
        find.byType(PaletteEntryRow),
      ))
        row.entry,
    ];
    expect(entries, [const AddonEntry(id: AddonId.rabbitFx)]);
  });

  group('applying a loadout', () {
    late Future<bool> applying;

    Future<void> pumpApply(
      WidgetTester tester,
      ProviderContainer container,
      Loadout target,
    ) async {
      await pumpLocalized(
        tester,
        Builder(
          builder: (context) => FilledButton(
            onPressed: () =>
                applying = applyLoadout(context, container, target),
            child: const Text('Apply'),
          ),
        ),
        container: container,
      );
    }

    Future<void> apply(
      WidgetTester tester,
      ProviderContainer container,
      Loadout target,
    ) async {
      await pumpApply(tester, container, target);
      await tester.runAsync(() async {
        await tester.tap(find.text('Apply'));
        await applying;
      });
      await tester.pumpAndSettle();
    }

    testWidgets('Vanilla leaves it on', (tester) async {
      final container = await openedIn(tester);
      await apply(tester, container, Loadout.vanilla('Vanilla'));

      expect(linked('RabbitFX'), isTrue);
      expect(linked('HUD'), isFalse);
      expect(notified(container), isEmpty);
    });

    testWidgets('a loadout without it leaves it on', (tester) async {
      final container = await openedIn(tester);
      await apply(tester, container, loadout([entry('Frames')]));

      expect(linked('RabbitFX'), isTrue);
      expect(linked('HUD'), isFalse);
      expect(linked('Frames'), isTrue);
    });

    testWidgets('a loadout saved with it leaves it off', (tester) async {
      await tester.runAsync(() => temp.service.deactivateMod('RabbitFX'));
      final container = await openedIn(tester);
      final saved = loadout([entry('RabbitFX'), entry('Frames')]);
      await apply(tester, container, saved);

      expect(linked('RabbitFX'), isFalse);
      expect(linked('Frames'), isTrue);
    });

    testWidgets('its entry is not called missing once its folder is gone', (
      tester,
    ) async {
      final saved = loadout([entry('RabbitFX'), entry('HUD')]);
      temp.deleteMod('RabbitFX');
      final container = await openedIn(tester);
      await apply(tester, container, saved);

      expect(notified(container), isEmpty);
    });

    testWidgets('waits until the record is read', (tester) async {
      final held = _HeldStore(temp.addons.path);
      final container = containerWith(store: held);
      await tester.runAsync(() => container.read(libraryProvider.future));
      await pumpApply(tester, container, Loadout.vanilla('Vanilla'));
      await tester.runAsync(() async {
        await tester.tap(find.text('Apply'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      expect(linked('HUD'), isTrue, reason: 'nothing is switched yet');

      await tester.runAsync(() async {
        held.release.complete();
        await applying;
      });
      await tester.pumpAndSettle();
      expect(linked('HUD'), isFalse);
      expect(linked('RabbitFX'), isTrue);
    });

    testWidgets('is refused while the record can not be read', (tester) async {
      final good = File(temp.addons.path).readAsStringSync();
      File(temp.addons.path).writeAsStringSync('{');
      final container = containerWith();
      await tester.runAsync(() => container.read(libraryProvider.future));
      await apply(tester, container, Loadout.vanilla('Vanilla'));

      expect(linked('RabbitFX'), isTrue);
      expect(linked('HUD'), isTrue);
      final card = container.read(notificationsProvider).single;
      expect(card.kind, NotificationKind.error);
      expect(card.title, "Couldn't apply the loadout");
      expect(card.body, contains(temp.addons.path));
      expect(container.read(allModsBulkRunningProvider), isFalse);

      File(temp.addons.path).writeAsStringSync(good);
      await apply(tester, container, Loadout.vanilla('Vanilla'));
      expect(linked('RabbitFX'), isTrue);
      expect(linked('HUD'), isFalse, reason: 'the file is read again');
    });
  });

  group('the Loadouts page', () {
    Future<ProviderContainer> pumpPage(
      WidgetTester tester,
      List<Loadout> stored,
    ) async {
      await tester.runAsync(() => loadouts.write(stored));
      final container = await openedIn(tester);
      await pumpLocalized(
        tester,
        const LoadoutsScreen(),
        container: container,
        surfaceSize: const Size(1440, 900),
      );
      expectBuilt(LoadoutsScreen);
      return container;
    }

    testWidgets('ignores the entry of a mod that is now an addon', (
      tester,
    ) async {
      await tester.runAsync(() => temp.service.deactivateMod('RabbitFX'));
      await pumpPage(tester, [
        loadout([entry('RabbitFX'), entry('HUD')]),
      ]);

      final card = find.byKey(const ValueKey('loadout_raid'));
      Finder onCard(String text) =>
          find.descendant(of: card, matching: find.text(text));
      expect(onCard('1 character · 1 mod'), findsOneWidget);
      expect(onCard('Applied'), findsOneWidget);
      expect(find.text('RabbitFX'), findsNothing);
      expect(
        find.text('Every mod off. Addons stay as they are.'),
        findsOneWidget,
      );
    });

    testWidgets("saving what's on leaves it out", (tester) async {
      await pumpPage(tester, [
        loadout([entry('RabbitFX'), entry('Frames')]),
      ]);
      await tester.tap(find.text('Save what’s on into Raid'));
      await tester.pumpAndSettle();
      expectBuilt(SaveLoadoutDialog);
      expect(find.text('RabbitFX'), findsNothing, reason: 'neither in nor out');

      await tester.runAsync(() async {
        await tester.tap(find.text('Save into Raid'));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      final read = (await tester.runAsync(loadouts.read))! as LoadoutsReadOk;
      expect(read.loadouts.single.uids, {temp.uidOf('HUD')});
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });
  });

  group('One at a time', () {
    testWidgets('turning a mod of its group on leaves it on', (tester) async {
      final container = await openedIn(tester);
      container.read(oneAtATimeProvider.notifier).state = {'cat_ui': true};
      late BuildContext context;
      await pumpLocalized(
        tester,
        Builder(
          builder: (built) {
            context = built;
            return const Text('page');
          },
        ),
        container: container,
      );
      await tester.runAsync(
        () => setModOn(
          container,
          context.notify,
          context.loc,
          'Frames',
          turnOn: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(linked('Frames'), isTrue);
      expect(linked('HUD'), isFalse);
      expect(linked('RabbitFX'), isTrue);
    });

    test('a write that ends beside it turns its mod back on', () async {
      await temp.service.deactivateMod('HUD');
      final container = await opened();
      container.read(oneAtATimeProvider.notifier).state = {'cat_ui': true};

      final write = holdWrite(container, 'Frames');
      expect(leftOffAfterWrite(container, 'Frames'), isFalse);
      await write.release();

      final own = holdWrite(container, 'RabbitFX');
      expect(leftOffAfterWrite(container, 'RabbitFX'), isFalse);
      await own.release();
    });

    test('it turns nothing off itself', () async {
      await temp.service.deactivateMod('RabbitFX');
      final container = await opened();
      container.read(oneAtATimeProvider.notifier).state = {'cat_ui': true};
      final library = container.read(modsProvider);
      final rabbitFx = library.firstWhere((mod) => mod.id == 'RabbitFX');

      expect(switchOffFor(container, library, rabbitFx), isEmpty);
    });
  });

  group('the record follows the folder', () {
    test('a deleted folder is no addon', () async {
      temp.deleteMod('RabbitFX');
      final container = await opened();

      expect(container.read(addonModsProvider), isEmpty);
      expect(container.read(ordinaryModsProvider), hasLength(2));
    });

    test('a renamed folder is still the addon', () async {
      temp.modFolder('RabbitFX').renameSync(temp.modFolder('Rabbit').path);
      final container = await opened();

      expect(container.read(addonModsProvider)[AddonId.rabbitFx]?.id, 'Rabbit');
      expect(addonOfMod(container, 'Rabbit'), AddonId.rabbitFx);
      expect(addonOfMod(container, 'HUD'), isNull);
      expect(
        {for (final mod in container.read(ordinaryModsProvider)) mod.id},
        {'HUD', 'Frames'},
      );
    });

    test('of two copies, the folder that was recorded is the addon', () {
      ModInfo copy(String id) => ModInfo(
        id: id,
        name: id,
        characterId: 'cat_ui',
        isActive: false,
        uid: 'a1',
      );
      final library = [copy('A copy'), copy('RabbitFX')];
      const data = AddonsData(
        installed: {
          AddonId.rabbitFx: AddonRecord(uid: 'a1', folder: 'RabbitFX'),
        },
      );

      expect(addonModsIn(library, data)[AddonId.rabbitFx]?.id, 'RabbitFX');
      expect(ordinaryModsIn(library, data).single.id, 'A copy');
    });

    test('without the record every mod is an ordinary one', () async {
      File(temp.addons.path).writeAsStringSync('{');
      final container = containerWith();
      await container.read(libraryProvider.future);
      await expectLater(
        container.read(addonsProvider.future),
        throwsA(isA<AddonsUnreadable>()),
      );

      expect(container.read(ordinaryModsProvider), hasLength(3));
      expect(container.read(addonModsProvider), isEmpty);
    });
  });

  group('dropped files', () {
    /// Drops the archive `<name>.zip` for each of [names], a mod in a folder of that name, and answers once the review is open.
    Future<ProviderContainer> drop(
      WidgetTester tester,
      List<String> names,
    ) async {
      final zips = [
        for (final name in names)
          File(p.join(temp.root.path, '$name.zip'))..writeAsBytesSync(
            ZipEncoder().encode(
              Archive()..addFile(
                ArchiveFile.string('$name/$name.ini', '; dropped $name'),
              ),
            ),
          ),
      ];
      final container = await openedIn(tester);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData'
            ? {'text': zips.map((zip) => zip.path).join('\n')}
            : null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final page = await pumpModsScreen(
        tester,
        temp,
        container.read(libraryProvider).requireValue,
      );
      await settleIo(tester);
      expect(page.read(addonModsProvider), isNotEmpty);
      page.read(selectedCharacterIdProvider.notifier).state = 'cat_ui';
      page.read(characterPickedByUserProvider.notifier).state = true;
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      });
      for (var i = 0; i < 10 && _confirm.evaluate().isEmpty; i++) {
        await settleIo(tester);
      }
      expect(_confirm, findsOneWidget);
      return page;
    }

    bool there(String zip) =>
        File(p.join(temp.root.path, '$zip.zip')).existsSync();

    Future<void> import(WidgetTester tester) async {
      await tester.tap(_confirm);
      for (var i = 0; i < 6; i++) {
        await settleIo(tester);
      }
    }

    testWidgets('named as it are left out, and the rest is imported', (
      tester,
    ) async {
      final page = await drop(tester, ['RabbitFX', 'Lamp']);

      expect(find.text('Update it'), findsNothing);
      expect(find.text('Keep both'), findsNothing);
      expect(
        find.text(
          "RabbitFX is an addon, so it isn't imported here. Update it on the Addons page.",
        ),
        findsOneWidget,
      );
      expect(find.text('Import 1 mod'), findsOneWidget);
      await import(tester);

      expect(temp.read('RabbitFX', 'RabbitFX.ini'), isNot(contains('dropped')));
      expect(there('RabbitFX'), isTrue, reason: 'nothing was made of it');
      expect(temp.read('Lamp', 'Lamp.ini'), '; dropped Lamp');
      expect(there('Lamp'), isFalse, reason: 'its mod is in');
      expect(temp.modFolder('RabbitFX (2)').existsSync(), isFalse);
      expect(notified(page), isEmpty);
    });

    testWidgets('named as it, alone, leave nothing to import', (tester) async {
      await drop(tester, ['RabbitFX']);

      expect(tester.widget<FilledButton>(_confirm).onPressed, isNull);
      await tester.tap(find.text('Cancel'));
      await settleIo(tester);
      expect(there('RabbitFX'), isTrue);
    });

    testWidgets(
      'are left out when their mod became an addon after the review',
      (tester) async {
        final page = await drop(tester, ['HUD', 'Lamp']);
        await tester.tap(find.text('Keep both'));
        await tester.pumpAndSettle();
        final recorded = page
            .read(addonsProvider.notifier)
            .change(
              (was) => was.copyWith(
                installed: {
                  ...was.installed,
                  AddonId.censorRemover: AddonRecord(
                    uid: temp.uidOf('HUD')!,
                    folder: 'HUD',
                  ),
                },
              ),
            );
        await settleIo(tester);
        expect(await recorded, isTrue);
        await import(tester);

        expect(temp.modFolder('HUD (2)').existsSync(), isFalse);
        expect(there('HUD'), isTrue);
        expect(temp.read('Lamp', 'Lamp.ini'), '; dropped Lamp');
        expect(there('Lamp'), isFalse);
        expect(notified(page), ['Not imported']);
      },
    );
  });

  testWidgets("a patch isn't offered it as the mod to go into", (tester) async {
    final patch = Directory(p.join(temp.root.path, 'drop', 'Fix'))
      ..createSync(recursive: true);
    File(p.join(patch.path, 'fix.ini')).writeAsStringSync(
      '[TextureOverrideBody]\nps-t0 = R\n\n[R]\nfilename = Body.dds\n',
    );
    final container = await openedIn(tester);
    late BuildContext context;
    await pumpLocalized(
      tester,
      Builder(
        builder: (built) {
          context = built;
          return const Text('page');
        },
      ),
      container: container,
    );
    List<ModInfo>? offered;
    await tester.runAsync(
      () => decidePatchInstall(
        context,
        plan: ImportPlan(
          folders: [patch.path],
          combine: false,
          combinedName: '',
        ),
        folders: [patch.path],
        modsPath: temp.mods.path,
        prompt:
            (
              context, {
              required List<PatchInstallSubject> subjects,
              required List<ModInfo> library,
              bool combined = false,
            }) async {
              offered = library;
              return null;
            },
      ),
    );

    expect([
      for (final mod in offered!) mod.id,
    ], unorderedEquals(['HUD', 'Frames']));
  });

  testWidgets("a mod can't be made a patch for it", (tester) async {
    final container = await openedIn(tester);
    final hud = container
        .read(modsProvider)
        .firstWhere((mod) => mod.id == 'HUD');
    late WidgetRef ref;
    await pumpLocalized(
      tester,
      Consumer(
        builder: (context, built, _) {
          ref = built;
          return const Text('page');
        },
      ),
      container: container,
      surfaceSize: const Size(1400, 900),
    );
    await tester.runAsync(() async {
      unawaited(makePatchFlow(ref.context, ref, mod: hud));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    expect(find.text('Frames'), findsWidgets);
    expect(find.text('RabbitFX'), findsNothing);
  });
}

final _confirm = find.byKey(const ValueKey('import_confirm'));

/// A store whose read waits for [release].
class _HeldStore extends AddonStore {
  _HeldStore(String path) : super(path: path);

  final release = Completer<void>();

  @override
  Future<AddonsData?> read() async {
    await release.future;
    return super.read();
  }
}
