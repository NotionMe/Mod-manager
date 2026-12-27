import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/core/palette.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/loadout.dart';
import 'package:mod_manager_flutter/screens/components/library_actions_host.dart';
import 'package:mod_manager_flutter/screens/components/zenith_switch.dart';
import 'package:mod_manager_flutter/screens/loadouts/loadout_rows.dart';
import 'package:mod_manager_flutter/screens/loadouts/loadouts_screen.dart';
import 'package:mod_manager_flutter/screens/mods_screen.dart';
import 'package:mod_manager_flutter/services/loadout_store.dart';
import 'package:mod_manager_flutter/services/origin_write.dart';
import 'package:mod_manager_flutter/utils/categories.dart';
import 'package:mod_manager_flutter/utils/notifications.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';
import 'package:path/path.dart' as p;

import 'support/library_override.dart';
import 'support/loadout_fixtures.dart';
import 'support/localized_harness.dart';
import 'support/mods_screen_harness.dart' show cardOf;
import 'support/recording_service.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// The Loadouts page: the list, what Apply would change, Applied, taking a character out, and a file that can't be read.
void main() {
  /// Mounts the page over [mods], held in memory, and the loadouts at [path], read before the first frame.
  /// [library] stands in for [mods] when given, such as a library still on its first scan.
  Future<ProviderContainer> pumpPage(
    WidgetTester tester,
    List<ModInfo> mods,
    String path, {
    List<Override> overrides = const [],
    Override? library,
  }) async {
    final container = testContainer(overrides: [
      library ?? libraryOf(mods),
      loadoutStoreProvider.overrideWithValue(LoadoutStore(path: path)),
      ...overrides,
    ]);
    addTearDown(container.dispose);
    await tester.runAsync(() => container.read(loadoutsProvider.future));
    await pumpLocalized(tester, const LoadoutsScreen(), container: container, surfaceSize: const Size(1440, 900));
    expectBuilt(LoadoutsScreen);
    return container;
  }

  Future<List<Loadout>> onDisk(WidgetTester tester, String path) async =>
      ((await tester.runAsync(() => LoadoutStore(path: path).read()))! as LoadoutsReadOk).loadouts;

  Finder card(String id) => find.byKey(ValueKey('loadout_$id'));

  testWidgets('the header counts every mod Apply changes', (tester) async {
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', [entry('Shark Hoodie')])]);
    await pumpPage(tester, [
      mod('Shark Hoodie'),
      mod('Winter Maid', on: true),
      mod('Pastel Burnice', characterId: 'burnice', on: true),
    ], path);

    expect(find.textContaining('Applying turns 1 mod on and 2 off.'), findsOneWidget);
    expect(find.textContaining('2 characters change.'), findsOneWidget);
  });

  testWidgets('the Not in row lists characters outside the loadout', (tester) async {
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', [entry('Shark Hoodie')])]);
    await pumpPage(tester, [
      mod('Shark Hoodie'),
      mod('Pastel Burnice', characterId: 'burnice', on: true),
    ], path);

    expect(find.text('Not in Summer'), findsOneWidget);
    expect(find.text('Burnice White'), findsOneWidget);
    expect(find.text('Pastel Burnice'), findsOneWidget);
  });

  testWidgets('the rows Apply changes come first, then the Not in row, then the rows that stay', (tester) async {
    expect(libraryGroupIds.indexOf('ellen'), lessThan(libraryGroupIds.indexOf('cat_ui')), reason: 'the list puts Ellen first');
    final path = await storeWith(tester, stored: [
      loadout('summer', 'Summer', [entry('Shark Hoodie'), entry('Clean HUD', characterId: 'cat_ui')]),
    ]);
    await pumpPage(tester, [
      mod('Shark Hoodie', on: true),
      mod('Clean HUD', characterId: 'cat_ui'),
      mod('Pastel Burnice', characterId: 'burnice', on: true),
    ], path);

    final ui = tester.getTopLeft(find.byKey(const ValueKey('row_cat_ui'))).dy;
    final notIn = tester.getTopLeft(find.text('Not in Summer')).dy;
    final ellen = tester.getTopLeft(find.byKey(const ValueKey('row_ellen'))).dy;
    expect(ui, lessThan(notIn));
    expect(notIn, lessThan(ellen));
  });

  testWidgets('Applied marks the loadout that matches what is on', (tester) async {
    final path = await storeWith(tester, stored: [
      loadout('everyday', 'Everyday', [entry('Winter Maid')]),
      loadout('summer', 'Summer', [entry('Shark Hoodie')]),
    ]);
    await pumpPage(tester, [mod('Shark Hoodie'), mod('Winter Maid', on: true)], path);

    expect(find.descendant(of: card('everyday'), matching: find.text('Applied')), findsOneWidget);
    expect(find.text('Applied'), findsOneWidget, reason: 'Summer and Vanilla differ from what is on');
    expect(find.descendant(of: card('everyday'), matching: find.text('1 character · 1 mod')), findsOneWidget);
    expect(find.descendant(of: card(Loadout.vanillaId), matching: find.text('Every mod off')), findsOneWidget);
    expect(find.text('Matches what’s on now, so applying changes nothing.'), findsOneWidget,
        reason: 'the first loadout is selected');
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Apply loadout')).onPressed, isNull);
  });

  testWidgets('Vanilla reads Applied when every mod is off, and is last', (tester) async {
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', [entry('Shark Hoodie')])]);
    await pumpPage(tester, [mod('Shark Hoodie')], path);

    expect(find.descendant(of: card(Loadout.vanillaId), matching: find.text('Applied')), findsOneWidget);
    expect(tester.getTopLeft(card(Loadout.vanillaId)).dy, greaterThan(tester.getTopLeft(card('summer')).dy));
  });

  testWidgets('Vanilla has no rename, save or delete', (tester) async {
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', [entry('Shark Hoodie')])]);
    await pumpPage(tester, [mod('Shark Hoodie'), mod('Winter Maid', on: true)], path);

    expect(find.text('Save what’s on into Summer'), findsOneWidget);
    expect(find.byTooltip('Rename, duplicate or delete'), findsOneWidget);

    await tester.tap(find.text('Vanilla'));
    await tester.pumpAndSettle();

    expect(find.text('Save what’s on into Vanilla'), findsNothing);
    expect(find.byTooltip('Rename, duplicate or delete'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Apply loadout'), findsOneWidget);
    expect(find.text('Not in Vanilla'), findsOneWidget);
    expect(find.byTooltip('Take Ellen Joe out of Vanilla'), findsNothing, reason: 'the Not in row has no ×');
  });

  testWidgets('taking a character out offers Undo, which puts it back', (tester) async {
    final path = await storeWith(tester, stored: [
      loadout('summer', 'Summer', [entry('Shark Hoodie'), entry('Pastel Burnice', characterId: 'burnice')]),
    ]);
    final container = await pumpPage(tester, [
      mod('Shark Hoodie'),
      mod('Pastel Burnice', characterId: 'burnice'),
    ], path);

    await tapWithIo(tester, find.byTooltip('Take Ellen Joe out of Summer'));

    expect(find.text('Shark Hoodie'), findsNothing);
    expect((await onDisk(tester, path)).single.entries.map((e) => e.uid), ['uid-Pastel Burnice']);
    final card = container.read(notificationsProvider).single;
    expect((card.kind, card.title, card.body), (NotificationKind.note, 'Taken out of Summer', 'Ellen Joe'));

    await tapWithIo(tester, find.text('Undo'));
    await settleIo(tester);

    expect(find.text('Shark Hoodie'), findsOneWidget);
    expect((await onDisk(tester, path)).single.entries.map((e) => e.uid), ['uid-Shark Hoodie', 'uid-Pastel Burnice']);
    expect(container.read(notificationsProvider), isEmpty, reason: 'an Undo that works says nothing');
  });

  testWidgets('the undo is forgotten when its card goes', (tester) async {
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', [entry('Shark Hoodie')])]);
    final container = await pumpPage(tester, [mod('Shark Hoodie')], path);
    final notifier = container.read(loadoutsProvider.notifier);

    await tapWithIo(tester, find.byTooltip('Take Ellen Joe out of Summer'));
    // The first change with Undo in a container keeps its set under token 1.
    expect(notifier.undoFor('summer', 1), isNotNull);

    container.read(notificationsProvider.notifier).clear();
    await settleIo(tester);

    expect(notifier.undoFor('summer', 1), isNull);
  });

  testWidgets('a newer take-out dismisses the earlier Undo card of that loadout', (tester) async {
    final path = await storeWith(tester, stored: [
      loadout('summer', 'Summer', [entry('Shark Hoodie'), entry('Pastel Burnice', characterId: 'burnice')]),
    ]);
    final container = await pumpPage(tester, [
      mod('Shark Hoodie'),
      mod('Pastel Burnice', characterId: 'burnice'),
    ], path);

    await tapWithIo(tester, find.byTooltip('Take Ellen Joe out of Summer'));
    expect(container.read(notificationsProvider).single.body, 'Ellen Joe');
    await tapWithIo(tester, find.byTooltip('Take Burnice White out of Summer'));
    await settleIo(tester);

    expect(container.read(notificationsProvider).map((card) => card.body), ['Burnice White'],
        reason: "Ellen's Undo no longer names the kept set");
    expect(container.read(loadoutsProvider.notifier).undoFor('summer', 2), isNotNull, reason: "Burnice's Undo still works");
  });

  testWidgets('a missing entry is a muted chip with its tooltip, left out of the counts', (tester) async {
    final path = await storeWith(tester, stored: [
      loadout('summer', 'Summer', [entry('Shark Hoodie'), entry('Gone Hoodie')]),
    ]);
    await pumpPage(tester, [mod('Shark Hoodie')], path);

    expect(find.textContaining('Applying turns 1 mod on.'), findsOneWidget);
    final chip = find.byWidgetPredicate((w) => w is LoadoutChip && w.kind == LoadoutChipKind.missing);
    expect(tester.widget<LoadoutChip>(chip).label, 'Gone Hoodie');
    final palette = ZenithPalette.of(tester.element(chip));
    expect(tester.widget<Text>(find.descendant(of: chip, matching: find.text('Gone Hoodie'))).style?.color, palette.text3);
    expect(find.descendant(of: find.byTooltip('Not in your library'), matching: find.text('Gone Hoodie')), findsOneWidget);
  });

  testWidgets('Apply loadout is disabled while a bulk action runs', (tester) async {
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', [entry('Shark Hoodie')])]);
    final container = await pumpPage(tester, [mod('Shark Hoodie')], path);
    FilledButton apply() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Apply loadout'));
    expect(apply().onPressed, isNotNull);

    container.read(allModsBulkRunningProvider.notifier).state = true;
    await tester.pump();
    expect(apply().onPressed, isNull);

    container.read(allModsBulkRunningProvider.notifier).state = false;
    await tester.pump();
    expect(apply().onPressed, isNotNull);
  });

  testWidgets('Apply loadout and both saves are disabled while a switch press lands', (tester) async {
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', [entry('Shark Hoodie')])]);
    final container = await pumpPage(tester, [mod('Shark Hoodie'), mod('Winter Maid', on: true)], path);
    VoidCallback? pressOf(String label) => tester.widget<ButtonStyleButton>(find.ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        )).onPressed;
    const labels = ['Apply loadout', 'Save what’s on into Summer', 'Save what’s on as a loadout'];
    for (final label in labels) {
      expect(pressOf(label), isNotNull, reason: label);
    }

    final landed = Completer<bool>();
    final press = container.read(libraryTogglesProvider.notifier).run('Winter Maid', () => landed.future);
    await tester.pump();
    for (final label in labels) {
      expect(pressOf(label), isNull, reason: label);
    }

    landed.complete(true);
    await press;
    await tester.pump();
    for (final label in labels) {
      expect(pressOf(label), isNotNull, reason: label);
    }
  });

  testWidgets('before the first scan, nothing reads Applied and no row or count is drawn', (tester) async {
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', [entry('Shark Hoodie')])]);
    await pumpPage(tester, const [], path, library: libraryProvider.overrideWith(_NeverScanned.new));

    expect(card('summer'), findsOneWidget);
    expect(find.text('Applied'), findsNothing);
    expect(find.textContaining('Applying turns'), findsNothing);
    expect(find.text('Matches what’s on now, so applying changes nothing.'), findsNothing);
    expect(find.byType(LoadoutChip), findsNWidgets(3), reason: "only the legend's three");
    expect(find.text('Not in Summer'), findsNothing);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Apply loadout')).onPressed, isNull);
  });

  testWidgets('an unreadable file shows the notice and no save', (tester) async {
    final path = await storeWith(tester, raw: '{"schema_version": 1, "loadouts": [');
    await pumpPage(tester, [mod('Shark Hoodie', on: true)], path);

    expect(find.textContaining('loadouts.json'), findsOneWidget);
    expect(find.text('Save what’s on as a loadout'), findsNothing);
    expect(find.text('Vanilla'), findsNothing);
    expect(find.byTooltip('Rename, duplicate or delete'), findsNothing);
  });

  testWidgets('with no loadouts but Vanilla, the list shows Vanilla and the save button', (tester) async {
    final path = await storeWith(tester);
    await pumpPage(tester, [mod('Shark Hoodie', on: true)], path);

    expect(card(Loadout.vanillaId), findsOneWidget);
    expect(find.text('Save what’s on as a loadout'), findsOneWidget);
    expect(find.text('Not in Vanilla'), findsOneWidget, reason: 'the detail shows Vanilla');
  });

  testWidgets('switches are disabled while apply runs', (tester) async {
    final temp = (await tester.runAsync(() => TempLibrary.create(prefix: 'zzz_loadouts_screen_apply_')))!;
    temp.createMod('Shark Hoodie');
    temp.write('Shark Hoodie', 'Shark Hoodie.ini', '[TextureOverrideBody]\n');
    final service = RecordingService(temp)
      ..install()
      ..holdActivation = Completer<void>();
    final path = await storeWith(tester, stored: [loadout('summer', 'Summer', [entry('Shark Hoodie')])]);
    final container = await pumpPage(tester, [mod('Shark Hoodie')], path, overrides: [
      ...service.overrides,
      modBackupsProvider.overrideWith((ref) async => <String>{}),
      isGameRunningProvider.overrideWithValue(() async => false),
    ]);

    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, 'Apply loadout'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    expect(container.read(allModsBulkRunningProvider), isTrue, reason: 'the enable is held');

    container.read(selectedCharacterIdProvider.notifier).state = 'ellen';
    await pumpLocalized(
      tester,
      LibraryActionsHost(
        updateFetcher: (_) async => throw StateError('no fetch expected'),
        updatesFetcher: (_) async => throw StateError('no fetch expected'),
        originWriter: (_, _) async => OriginWriteResult.writeFailed,
        child: const ModsScreen(),
      ),
      container: container,
      settle: false,
    );
    await tester.pump();
    Finder switchOf(String id) => find.descendant(of: cardOf(id), matching: find.byType(ZenithSwitch));
    expect(tester.widget<ZenithSwitch>(switchOf('Shark Hoodie')).onChanged, isNull);

    await tester.runAsync(() async {
      service.holdActivation!.complete();
      for (var i = 0; i < 200 && container.read(allModsBulkRunningProvider); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();

    expect(tester.widget<ZenithSwitch>(switchOf('Shark Hoodie')).onChanged, isNotNull);
    expect(Link(p.join(temp.saveMods.path, 'Shark Hoodie')).existsSync(), isTrue);
  });
}

/// A library whose first scan never returns.
class _NeverScanned extends LibraryNotifier {
  @override
  Future<List<ModInfo>> build() => Completer<List<ModInfo>>().future;
}
