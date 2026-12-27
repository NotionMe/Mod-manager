import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/loadout.dart';
import 'package:mod_manager_flutter/screens/components/zenith_menu.dart';
import 'package:mod_manager_flutter/services/loadout_store.dart';
import 'package:mod_manager_flutter/utils/notifications.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/all_mods_harness.dart';
import 'support/loadout_fixtures.dart';
import 'support/localized_harness.dart';

/// A store whose every write fails, as a full disk would.
class _FailingStore extends LoadoutStore {
  _FailingStore(String path) : super(path: path);

  @override
  Future<bool> write(List<Loadout> loadouts) async => false;
}

/// All mods' Add to loadout: the menu of stored loadouts, what it adds by bulk Enable's rules, and what it says (`docs/loadouts.md` §6).
void main() {
  /// The table over [mods] with the loadouts at [path], read before anything is ticked; [store] stands in for the store at [path].
  Future<ProviderContainer> pumpTable(
    WidgetTester tester,
    List<ModInfo> mods,
    String path, {
    LoadoutStore? store,
    Size surfaceSize = const Size(1400, 900),
  }) async {
    final container = await pumpAllModsTable(
      tester,
      mods,
      overrides: [loadoutStoreProvider.overrideWithValue(store ?? LoadoutStore(path: path))],
      surfaceSize: surfaceSize,
    );
    await tester.runAsync(() => container.read(loadoutsProvider.future));
    await tester.pump();
    return container;
  }

  Future<List<Loadout>> onDisk(WidgetTester tester, String path) async =>
      ((await tester.runAsync(() => LoadoutStore(path: path).read()))! as LoadoutsReadOk).loadouts;

  List<String> uidsIn(List<Loadout> loadouts, String id) => [for (final e in loadouts.firstWhere((l) => l.id == id).entries) e.uid];

  List<(NotificationKind, String, String)> notified(ProviderContainer container) =>
      [for (final n in container.read(notificationsProvider)) (n.kind, n.title, n.body)];

  Finder menuRow(String name) => find.descendant(of: find.byType(ZenithMenuRow), matching: find.text(name));

  /// Presses Add to loadout and picks [name] from its menu, then waits for the write.
  Future<void> addTo(WidgetTester tester, String name) async {
    await tester.tap(barButton('Add to loadout'));
    await tester.pumpAndSettle();
    await tapWithIo(tester, menuRow(name));
    await settleIo(tester);
  }

  testWidgets('Add to loadout adds the ticked mods and says so', (tester) async {
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', [entry('Miyabi Kimono', characterId: 'miyabi')])]);
    final mods = [mod('Ellen Maid'), mod('Burnice Beach', characterId: 'burnice'), mod('Miyabi Kimono', characterId: 'miyabi')];
    final container = await pumpTable(tester, mods, path);
    await tick(tester, ['Ellen Maid', 'Burnice Beach']);

    await addTo(tester, 'Summer');

    final uids = uidsIn(await onDisk(tester, path), 'summer');
    expect(uids.first, 'uid-Miyabi Kimono', reason: 'the set keeps its own mods first');
    expect(uids, unorderedEquals(['uid-Miyabi Kimono', 'uid-Ellen Maid', 'uid-Burnice Beach']));
    expect(notified(container), [(NotificationKind.done, '2 mods added to the loadout', 'Summer')]);
    expect([for (final m in container.read(modsProvider)) m.isActive], everyElement(isFalse), reason: 'nothing is turned on');
  });

  testWidgets("under One at a time it swaps the loadout's mod of that character", (tester) async {
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', [entry('Ellen School')])]);
    // Renamed since it was saved, so the note names it as the library does now.
    final container = await pumpTable(
      tester,
      [mod('Ellen School v2', uid: 'uid-Ellen School', on: true), mod('Ellen Maid')],
      path,
    );
    await tick(tester, ['Ellen Maid']);

    await addTo(tester, 'Summer');

    expect(uidsIn(await onDisk(tester, path), 'summer'), ['uid-Ellen Maid']);
    expect(notified(container), [
      (NotificationKind.note, 'Swapped out of Summer', 'Ellen School v2'),
      (NotificationKind.done, '1 mod added to the loadout', 'Summer'),
    ]);
    expect(container.read(modsProvider).firstWhere((m) => m.id == 'Ellen School v2').isActive, isTrue);
  });

  testWidgets('two ticked mods that clash are left out with a warning', (tester) async {
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', const [])]);
    final container = await pumpTable(
      tester,
      [mod('Ellen Maid'), mod('Ellen Beach'), mod('Miyabi Kimono', characterId: 'miyabi')],
      path,
    );
    await tick(tester, ['Ellen Maid', 'Ellen Beach', 'Miyabi Kimono']);

    await addTo(tester, 'Summer');

    expect(uidsIn(await onDisk(tester, path), 'summer'), ['uid-Miyabi Kimono']);
    expect(notified(container), [
      (
        NotificationKind.warning,
        'Some mods were left out of Summer',
        "One at a time is on for Ellen Joe, so mods that change the same thing can't be added together. "
            'Add the one you want by itself.',
      ),
      (NotificationKind.done, '1 mod added to the loadout', 'Summer'),
    ]);
  });

  testWidgets('a member mod that would take out a mod for the whole agent is left out with the member warning',
      (tester) async {
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', [entry('Gala Night', characterId: 'sunbringer')])]);
    final container = await pumpTable(
      tester,
      [
        mod('Gala Night', characterId: 'sunbringer'),
        ModInfo(id: 'Eldreda Maid', name: 'Eldreda Maid', characterId: 'sunbringer', characterMember: 'eldreda', isActive: false, uid: 'uid-Eldreda Maid'),
      ],
      path,
    );
    await tick(tester, ['Eldreda Maid']);

    await addTo(tester, 'Summer');

    expect(uidsIn(await onDisk(tester, path), 'summer'), ['uid-Gala Night']);
    expect(notified(container), [
      (
        NotificationKind.warning,
        'Some mods were left out of Summer',
        'Eldreda Maid would also take mods the others wear out of the loadout. '
            'Apply it, make the change in the Library, then save into it again.',
      ),
    ]);
  });

  testWidgets('a mod without an ID is named in a warning, and the rest are added', (tester) async {
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', const [])]);
    final container = await pumpTable(tester, [mod('Ellen Maid', noUid: true), mod('Miyabi Kimono', characterId: 'miyabi')], path);
    await tick(tester, ['Ellen Maid', 'Miyabi Kimono']);

    await addTo(tester, 'Summer');

    expect(uidsIn(await onDisk(tester, path), 'summer'), ['uid-Miyabi Kimono']);
    expect(notified(container), [
      (NotificationKind.warning, "1 mod without an ID wasn't added to Summer", 'Ellen Maid'),
      (NotificationKind.done, '1 mod added to the loadout', 'Summer'),
    ]);
  });

  testWidgets('ticked mods already in the loadout are said to be there', (tester) async {
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', [entry('Ellen Maid')])]);
    final container = await pumpTable(tester, [mod('Ellen Maid')], path);
    await tick(tester, ['Ellen Maid']);

    await addTo(tester, 'Summer');

    expect(uidsIn(await onDisk(tester, path), 'summer'), ['uid-Ellen Maid']);
    expect(notified(container), [(NotificationKind.note, 'Already in Summer', 'Ellen Maid')]);
  });

  testWidgets("the loadout's held Undo card goes once mods are added", (tester) async {
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', const [])]);
    final container = await pumpTable(tester, [mod('Ellen Maid')], path);
    final card = container.read(notificationsProvider.notifier).note('Saved what’s on', body: 'Summer');
    container.read(loadoutUndoCardsProvider)['summer'] = card;
    await tester.pump();
    await tick(tester, ['Ellen Maid']);

    await addTo(tester, 'Summer');

    expect(uidsIn(await onDisk(tester, path), 'summer'), ['uid-Ellen Maid']);
    expect(card.isVisible, isFalse, reason: 'its Undo would no longer name the set the loadout has');
  });

  testWidgets("the loadout's held Undo card goes when a mod is swapped out of it", (tester) async {
    // Ellen Swim clashes with Ellen Beach, so both stay out; its copy, filed under Burnice, swaps Burnice Coat out.
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', [entry('Burnice Coat', characterId: 'burnice')])]);
    final container = await pumpTable(tester, [
      mod('Ellen Swim'),
      mod('Ellen Beach'),
      mod('Swim Copy', characterId: 'burnice', uid: 'uid-Ellen Swim'),
      mod('Burnice Coat', characterId: 'burnice'),
    ], path);
    final card = container.read(notificationsProvider.notifier).note('Saved what’s on', body: 'Summer');
    container.read(loadoutUndoCardsProvider)['summer'] = card;
    await tester.pump();
    await tick(tester, ['Ellen Swim', 'Ellen Beach', 'Swim Copy']);

    await addTo(tester, 'Summer');

    expect(card.isVisible, isFalse, reason: 'its Undo would no longer name the set the loadout has');
    expect(uidsIn(await onDisk(tester, path), 'summer'), ['uid-Ellen Swim']);
  });

  testWidgets('the button is disabled with no loadouts', (tester) async {
    final path = await storeWith(tester);
    await pumpTable(tester, [mod('Ellen Maid')], path);
    await tick(tester, ['Ellen Maid']);

    expect(tester.widget<OutlinedButton>(barButton('Add to loadout')).onPressed, isNull);
    expect(find.byTooltip('No loadouts yet. Save one on the Loadouts page.'), findsOneWidget);
  });

  testWidgets('as an icon with no loadouts, its tooltip names the action and why it is off', (tester) async {
    final path = await storeWith(tester);
    await pumpTable(tester, [mod('Ellen Maid')], path, surfaceSize: const Size(584, 600));
    await tick(tester, ['Ellen Maid']);

    expect(barButton('Add to loadout'), findsNothing, reason: 'the bar is icons at this width');
    expect(find.byTooltip('Add to loadout\nNo loadouts yet. Save one on the Loadouts page.'), findsOneWidget);
  });

  testWidgets("a write that fails says it couldn't add, naming the loadout", (tester) async {
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', const [])]);
    final container = await pumpTable(tester, [mod('Ellen Maid')], path, store: _FailingStore(path));
    await tick(tester, ['Ellen Maid']);

    await addTo(tester, 'Summer');

    expect(uidsIn(await onDisk(tester, path), 'summer'), isEmpty);
    expect(notified(container), [(NotificationKind.error, "Couldn't add to the loadout", 'Summer')]);
  });

  testWidgets('Vanilla is not in the menu', (tester) async {
    final path = await storeWith(tester, stored: [
      loadout('summer', 'Summer', const []),
      loadout('winter', 'Winter', const []),
    ]);
    await pumpTable(tester, [mod('Ellen Maid')], path);
    await tick(tester, ['Ellen Maid']);

    await tester.tap(barButton('Add to loadout'));
    await tester.pumpAndSettle();

    expect(find.text('Vanilla'), findsNothing);
    expect(find.byType(ZenithMenuRow), findsNWidgets(2));
    expect(tester.getTopLeft(menuRow('Summer')).dy, lessThan(tester.getTopLeft(menuRow('Winter')).dy),
        reason: "in the Loadouts page's order");
  });

  testWidgets("a file that can't be read raises an error naming loadouts.json", (tester) async {
    final path = await storeWith(tester, raw: '{"schema_version": 1, "loadouts": [');
    final container = await pumpTable(tester, [mod('Ellen Maid')], path);
    await tick(tester, ['Ellen Maid']);

    await tapWithIo(tester, barButton('Add to loadout'));
    await settleIo(tester);

    expect(notified(container), [(NotificationKind.error, "Loadouts can't be read", path)]);
    expect(File(path).readAsStringSync(), '{"schema_version": 1, "loadouts": [', reason: 'never written over');
  });
}
