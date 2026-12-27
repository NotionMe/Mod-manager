import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/loadout.dart';
import 'package:mod_manager_flutter/screens/loadouts/loadout_rows.dart';
import 'package:mod_manager_flutter/screens/loadouts/loadouts_screen.dart';
import 'package:mod_manager_flutter/screens/loadouts/save_loadout_dialog.dart';
import 'package:mod_manager_flutter/services/loadout_store.dart';
import 'package:mod_manager_flutter/utils/notifications.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';
import 'package:mod_manager_flutter/utils/zzz_characters.dart' show unknownCharacterId;

import 'support/held_write.dart';
import 'support/library_override.dart';
import 'support/loadout_fixtures.dart';
import 'support/localized_harness.dart';
import 'support/test_container.dart';

/// The save window, and renaming, duplicating and deleting a loadout from its ⋯ menu.
void main() {
  /// Mounts the page over [mods] and the loadouts at [path]; [library] stands in for [mods] when given, and [store] for the store at [path].
  Future<ProviderContainer> pumpPage(
    WidgetTester tester,
    List<ModInfo> mods,
    String path, {
    Override? library,
    LoadoutStore? store,
  }) async {
    final container = testContainer(overrides: [
      library ?? libraryOf(mods),
      loadoutStoreProvider.overrideWithValue(store ?? LoadoutStore(path: path)),
    ]);
    addTearDown(container.dispose);
    await tester.runAsync(() => container.read(loadoutsProvider.future));
    await pumpLocalized(tester, const LoadoutsScreen(), container: container, surfaceSize: const Size(1440, 900));
    expectBuilt(LoadoutsScreen);
    return container;
  }

  Future<List<Loadout>> onDisk(WidgetTester tester, String path) async =>
      ((await tester.runAsync(() => LoadoutStore(path: path).read()))! as LoadoutsReadOk).loadouts;

  Finder inWindow(Finder finder) => find.descendant(of: find.byType(SaveLoadoutDialog), matching: finder);

  Finder chip(String label, LoadoutChipKind kind) =>
      find.byWidgetPredicate((w) => w is LoadoutChip && w.label == label && w.kind == kind);

  Finder inRow(String groupId, Finder finder) =>
      find.descendant(of: find.byKey(ValueKey('save_row_$groupId')), matching: finder);

  Future<void> openMenuEntry(WidgetTester tester, String label) async {
    await tester.tap(find.byTooltip('Rename, duplicate or delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  // Summer holds Shark Hoodie and Summer Sailor; Winter Maid, Summer Sailor and Pastel Burnice are on.
  final summer = loadout('summer', 'Summer', [entry('Shark Hoodie'), entry('Summer Sailor', characterId: 'anby')]);
  final library = [
    mod('Shark Hoodie'),
    mod('Winter Maid', on: true),
    mod('Summer Sailor', characterId: 'anby', on: true),
    mod('Pastel Burnice', characterId: 'burnice', on: true),
  ];

  testWidgets('the save window lists what enters and leaves per character', (tester) async {
    final path = await storeWith(tester, stored: [summer]);
    await pumpPage(tester, library, path);

    await tester.tap(find.text('Save what’s on into Summer'));
    await tester.pumpAndSettle();

    expect(inWindow(find.text('Save what’s on into Summer?')), findsOneWidget);
    expect(inRow('ellen', chip('Winter Maid', LoadoutChipKind.turnsOn)), findsOneWidget);
    expect(inRow('ellen', chip('Shark Hoodie', LoadoutChipKind.turnsOff)), findsOneWidget);
    expect(inRow('burnice', chip('Pastel Burnice', LoadoutChipKind.turnsOn)), findsOneWidget);
    expect(find.byKey(const ValueKey('save_row_anby')), findsNothing, reason: 'Anby already matches');
    expect(inWindow(find.text('1 other character in Summer already matches what’s on.')), findsOneWidget);
  });

  testWidgets('saving captures every mod that is on, categories included', (tester) async {
    final path = await storeWith(tester);
    final container = await pumpPage(tester, [
      mod('Winter Maid', on: true),
      mod('Shark Hoodie'),
      mod('Clean HUD', characterId: 'cat_ui', on: true),
      mod('Party Hats', characterId: unknownCharacterId, on: true),
    ], path);

    await tester.tap(find.text('Save what’s on as a loadout'));
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Save loadout');
    expect(tester.widget<FilledButton>(save).onPressed, isNull, reason: 'the name is empty');

    await tester.enterText(inWindow(find.byType(TextField)), '  Summer ');
    await tester.pump();
    await tapWithIo(tester, save);
    await settleIo(tester);

    final stored = (await onDisk(tester, path)).single;
    expect(stored.name, 'Summer');
    expect(stored.entries.map((e) => e.uid), ['uid-Winter Maid', 'uid-Clean HUD', 'uid-Party Hats']);
    expect(find.byType(SaveLoadoutDialog), findsNothing);
    expect(container.read(selectedLoadoutProvider), stored.id, reason: 'the new loadout is shown');
    expect(container.read(notificationsProvider), isEmpty, reason: 'creating raises nothing');
  });

  testWidgets('saving into a loadout offers Undo, which restores the old set', (tester) async {
    final path = await storeWith(tester, stored: [summer]);
    final container = await pumpPage(tester, library, path);

    await tester.tap(find.text('Save what’s on into Summer'));
    await tester.pumpAndSettle();
    await tapWithIo(tester, find.widgetWithText(FilledButton, 'Save into Summer'));
    await settleIo(tester);

    expect((await onDisk(tester, path)).single.entries.map((e) => e.uid),
        ['uid-Winter Maid', 'uid-Summer Sailor', 'uid-Pastel Burnice']);
    final card = container.read(notificationsProvider).single;
    expect((card.kind, card.title, card.body), (NotificationKind.note, 'Saved what’s on', 'Summer'));

    await tapWithIo(tester, find.text('Undo'));
    await settleIo(tester);

    expect((await onDisk(tester, path)).single.entries.map((e) => e.uid), ['uid-Shark Hoodie', 'uid-Summer Sailor']);
    expect(container.read(notificationsProvider), isEmpty, reason: 'an Undo that works says nothing');
  });

  testWidgets('a mod without a uid is named as left out', (tester) async {
    final path = await storeWith(tester);
    await pumpPage(tester, [
      mod('Winter Maid', on: true),
      ModInfo(id: 'No ID', name: 'No ID', characterId: 'ellen', isActive: true),
      mod('Lab Coat', characterId: 'jane', on: true, uid: 'shared'),
      mod('Lab Coat (copy)', characterId: 'jane', on: true, uid: 'shared'),
    ], path);

    await tester.tap(find.text('Save what’s on as a loadout'));
    await tester.pumpAndSettle();

    expect(inWindow(find.text('Can’t be saved without an ID: No ID')), findsOneWidget);
    expect(inWindow(find.text('Not saved, same ID as another mod that’s on: Lab Coat (copy)')), findsOneWidget);

    await tester.enterText(inWindow(find.byType(TextField)), 'Summer');
    await tester.pump();
    await tapWithIo(tester, find.widgetWithText(FilledButton, 'Save loadout'));
    await settleIo(tester);

    expect((await onDisk(tester, path)).single.entries.map((e) => e.uid), ['uid-Winter Maid', 'shared']);
  });

  testWidgets('a taken name keeps the window open with its error', (tester) async {
    final path = await storeWith(tester, stored: [summer]);
    await pumpPage(tester, library, path);

    await tester.tap(find.text('Save what’s on as a loadout'));
    await tester.pumpAndSettle();
    await tester.enterText(inWindow(find.byType(TextField)), 'summer ');
    await tester.pump();
    await tapWithIo(tester, find.widgetWithText(FilledButton, 'Save loadout'));
    await settleIo(tester);

    expect(find.byType(SaveLoadoutDialog), findsOneWidget);
    expect(inWindow(find.text('Another loadout already has this name.')), findsOneWidget);
    expect((await onDisk(tester, path)).map((l) => l.name), ['Summer']);
  });

  testWidgets('saving waits for the first scan and for a running bulk action', (tester) async {
    OutlinedButton button(String label) => tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, label));
    final path = await storeWith(tester, stored: [summer]);

    await pumpPage(tester, const [], path, library: libraryProvider.overrideWith(_NeverScanned.new));
    expect(button('Save what’s on as a loadout').onPressed, isNull, reason: 'the library is on its first scan');
    expect(button('Save what’s on into Summer').onPressed, isNull, reason: 'the library is on its first scan');

    final container = await pumpPage(tester, library, path);
    expect(button('Save what’s on as a loadout').onPressed, isNotNull);
    expect(button('Save what’s on into Summer').onPressed, isNotNull);
    container.read(allModsBulkRunningProvider.notifier).state = true;
    await tester.pump();

    expect(button('Save what’s on as a loadout').onPressed, isNull);
    expect(button('Save what’s on into Summer').onPressed, isNull);
  });

  testWidgets('a left-out mod shows the name and filing it has in the library now', (tester) async {
    // Summer saved Shark Hoodie under Ellen; it is renamed and refiled under Jane since, and is off.
    final path = await storeWith(tester, stored: [summer]);
    await pumpPage(tester, [
      ModInfo(id: 'Shark Hoodie', name: 'Shark Hoodie v2', characterId: 'jane', isActive: false, uid: 'uid-Shark Hoodie'),
      mod('Summer Sailor', characterId: 'anby', on: true),
    ], path);

    await tester.tap(find.text('Save what’s on into Summer'));
    await tester.pumpAndSettle();

    expect(inRow('jane', chip('Shark Hoodie v2', LoadoutChipKind.turnsOff)), findsOneWidget);
    expect(inWindow(chip('Shark Hoodie', LoadoutChipKind.turnsOff)), findsNothing);
    expect(find.byKey(const ValueKey('save_row_ellen')), findsNothing);
  });

  testWidgets('with only mods that can’t be saved on, the window names them and doesn’t say nothing is on', (tester) async {
    final path = await storeWith(tester);
    await pumpPage(tester, [ModInfo(id: 'No ID', name: 'No ID', characterId: 'ellen', isActive: true)], path);

    await tester.tap(find.text('Save what’s on as a loadout'));
    await tester.pumpAndSettle();

    expect(inWindow(find.text('Can’t be saved without an ID: No ID')), findsOneWidget);
    expect(inWindow(find.text('Nothing is on, so the loadout holds no mods.')), findsNothing);
  });

  testWidgets('saving into a loadout with a mod without a uid on doesn’t say it already holds what’s on', (tester) async {
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', [entry('Winter Maid')])]);
    await pumpPage(tester, [
      mod('Winter Maid', on: true),
      ModInfo(id: 'No ID', name: 'No ID', characterId: 'burnice', isActive: true),
    ], path);

    await tester.tap(find.text('Save what’s on into Summer'));
    await tester.pumpAndSettle();

    expect(inWindow(find.text('Can’t be saved without an ID: No ID')), findsOneWidget);
    expect(inWindow(find.text('Summer already holds what’s on.')), findsNothing);
    expect(inWindow(find.textContaining('other character')), findsNothing);
  });

  testWidgets('saving takes in a mod mid-write that was on as its write started', (tester) async {
    final path = await storeWith(tester, stored: [summer]);
    final container = await pumpPage(tester, library, path);
    // Shark Hoodie is on as its write starts, and the write turns it off for now.
    container.read(libraryProvider.notifier).put([for (final m in library) m.id == 'Shark Hoodie' ? m.copyWith(isActive: true) : m]);
    final hold = holdWrite(container, 'Shark Hoodie');
    container.read(libraryProvider.notifier).put(library);
    await tester.pump();

    await tester.tap(find.text('Save what’s on into Summer'));
    await tester.pumpAndSettle();
    expect(inRow('ellen', chip('Shark Hoodie', LoadoutChipKind.turnsOff)), findsNothing, reason: 'it stays in Summer');

    await tapWithIo(tester, find.widgetWithText(FilledButton, 'Save into Summer'));
    await settleIo(tester);

    expect((await onDisk(tester, path)).single.entries.map((e) => e.uid), contains('uid-Shark Hoodie'));
    await tester.runAsync(hold.release);
  });

  testWidgets('an Undo that fails after a rename names the loadout by its new name', (tester) async {
    final path = await storeWith(tester, stored: [summer]);
    final store = _FailingStore(path: path);
    final container = await pumpPage(tester, library, path, store: store);

    await tester.tap(find.text('Save what’s on into Summer'));
    await tester.pumpAndSettle();
    await tapWithIo(tester, find.widgetWithText(FilledButton, 'Save into Summer'));
    await settleIo(tester);
    await tester.runAsync(() => container.read(loadoutsProvider.notifier).rename('summer', 'Beach'));
    await tester.pump();
    store.failWrites = true;

    await tapWithIo(tester, find.text('Undo'));
    await settleIo(tester);

    final cards = container.read(notificationsProvider);
    final error = cards.singleWhere((n) => n.kind == NotificationKind.error);
    expect((error.title, error.body), ("Couldn't undo the save", 'Beach'));
  });

  testWidgets('the open save window follows changes to its loadout and closes when it goes', (tester) async {
    final path = await storeWith(tester, stored: [summer]);
    final container = await pumpPage(tester, library, path);
    final notifier = container.read(loadoutsProvider.notifier);

    await tester.tap(find.text('Save what’s on into Summer'));
    await tester.pumpAndSettle();
    expect(inRow('ellen', chip('Shark Hoodie', LoadoutChipKind.turnsOff)), findsOneWidget);

    // Ellen is taken out of Summer, as a take-out's Undo card can be pressed while the window is open.
    await tester.runAsync(() => notifier.removeGroup('summer', 'ellen', library));
    await tester.pump();
    expect(inRow('ellen', chip('Shark Hoodie', LoadoutChipKind.turnsOff)), findsNothing);
    expect(inRow('ellen', chip('Winter Maid', LoadoutChipKind.turnsOn)), findsOneWidget);

    await tester.runAsync(() => notifier.delete('summer'));
    await tester.pumpAndSettle();
    expect(find.byType(SaveLoadoutDialog), findsNothing);
  });

  testWidgets('delete asks first and names the loadout', (tester) async {
    final path = await storeWith(tester, stored: [
      loadout('everyday', 'Everyday', [entry('Winter Maid')]),
      summer,
      loadout('streaming', 'Streaming', [entry('Pastel Burnice', characterId: 'burnice')]),
    ]);
    final container = await pumpPage(tester, library, path);
    await tester.tap(find.byKey(const ValueKey('loadout_summer')));
    await tester.pumpAndSettle();

    await openMenuEntry(tester, 'Delete…');
    expect(find.text('Delete Summer?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect((await onDisk(tester, path)).map((l) => l.id), ['everyday', 'summer', 'streaming']);

    await openMenuEntry(tester, 'Delete…');
    await tapWithIo(tester, find.widgetWithText(FilledButton, 'Delete'));
    await settleIo(tester);

    expect((await onDisk(tester, path)).map((l) => l.id), ['everyday', 'streaming']);
    expect(container.read(selectedLoadoutProvider), 'streaming', reason: 'the neighbour below is shown');
    expect(container.read(notificationsProvider), isEmpty, reason: 'the delete is visible');
  });

  testWidgets('deleting a loadout takes its Undo card away', (tester) async {
    final path = await storeWith(tester, stored: [summer]);
    final container = await pumpPage(tester, library, path);

    await tester.tap(find.text('Save what’s on into Summer'));
    await tester.pumpAndSettle();
    await tapWithIo(tester, find.widgetWithText(FilledButton, 'Save into Summer'));
    await settleIo(tester);
    expect(container.read(notificationsProvider).single.title, 'Saved what’s on');

    await openMenuEntry(tester, 'Delete…');
    await tapWithIo(tester, find.widgetWithText(FilledButton, 'Delete'));
    await settleIo(tester);

    expect(await onDisk(tester, path), isEmpty);
    expect(container.read(notificationsProvider), isEmpty, reason: 'its Undo would have nothing to put back');
    expect(container.read(selectedLoadoutProvider), Loadout.vanillaId);
  });

  testWidgets('duplicate makes a copy under the new name', (tester) async {
    final path = await storeWith(tester, stored: [summer]);
    final container = await pumpPage(tester, library, path);

    await openMenuEntry(tester, 'Duplicate…');
    expect(find.text('Duplicate Summer'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Summer copy'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'summer');
    await tester.pump();
    await tapWithIo(tester, find.widgetWithText(FilledButton, 'Duplicate'));
    await settleIo(tester);
    expect(find.text('Another loadout already has this name.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Summer 2');
    await tester.pump();
    await tapWithIo(tester, find.widgetWithText(FilledButton, 'Duplicate'));
    await settleIo(tester);

    final stored = await onDisk(tester, path);
    expect(stored.map((l) => l.name), ['Summer', 'Summer 2']);
    expect(stored.last.entries.map((e) => e.uid), stored.first.entries.map((e) => e.uid));
    expect(container.read(selectedLoadoutProvider), stored.last.id, reason: 'the copy is shown');
  });

  testWidgets('rename keeps the set under the new name', (tester) async {
    final path = await storeWith(tester, stored: [summer]);
    await pumpPage(tester, library, path);

    await openMenuEntry(tester, 'Rename…');
    final rename = find.widgetWithText(FilledButton, 'Rename');
    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    expect(tester.widget<FilledButton>(rename).onPressed, isNull, reason: 'the name is empty');

    await tester.enterText(find.byType(TextField), 'Beach');
    await tester.pump();
    await tapWithIo(tester, rename);
    await settleIo(tester);

    final stored = (await onDisk(tester, path)).single;
    expect((stored.id, stored.name), ('summer', 'Beach'));
    expect(stored.entries.map((e) => e.uid), ['uid-Shark Hoodie', 'uid-Summer Sailor']);
    expect(find.text('Save what’s on into Beach'), findsOneWidget);
  });
}

/// A library whose first scan never returns.
class _NeverScanned extends LibraryNotifier {
  @override
  Future<List<ModInfo>> build() => Completer<List<ModInfo>>().future;
}

/// A store whose writes fail once [failWrites] is set, as a full disk's would.
class _FailingStore extends LoadoutStore {
  _FailingStore({super.path});

  bool failWrites = false;

  @override
  Future<bool> write(List<Loadout> loadouts) => failWrites ? Future.value(false) : super.write(loadouts);
}
