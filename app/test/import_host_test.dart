import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
// ignore: depend_on_referenced_packages
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/main.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/screens/components/character_pick.dart';
import 'package:zenith/screens/components/download_queue_host.dart';
import 'package:zenith/screens/components/import_host.dart';
import 'package:zenith/screens/components/notification_overlay.dart';
import 'package:zenith/screens/mods_screen.dart';
import 'package:zenith/services/mod_manager_service.dart';
import 'package:zenith/utils/notifications.dart';
import 'package:zenith/utils/state_providers.dart';
import 'package:path/path.dart' as p;

import 'support/fake_file_picker.dart';
import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/mods_screen_harness.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// An import is owned by the host above the page switcher: it outlives the page it was dropped on, and a second one waits its turn (`docs/importing-mods.md` §1).
void main() {
  late TempLibrary temp;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_import_host_');
  });

  /// An archive holding the mod [name], outside the library.
  File zip(String name) {
    final ini = '[TextureOverrideBody]\n'.codeUnits;
    final archive = Archive()..addFile(ArchiveFile('$name/$name.ini', ini.length, ini));
    final dir = Directory(p.join(temp.root.path, 'drop'))..createSync(recursive: true);
    return File(p.join(dir.path, '$name.zip'))..writeAsBytesSync(ZipEncoder().encode(archive));
  }

  /// The Library on [character]'s page, picked by the user, in a switcher that disposes it on another page as the app's does.
  Future<ProviderContainer> pumpLibrary(WidgetTester tester, {String character = 'ellen', Override? library}) async {
    final container = await pumpModsScreen(
      tester,
      temp,
      const [],
      selected: character,
      library: library,
      page: const _Pages(),
    );
    container.read(characterPickedByUserProvider.notifier).state = true;
    await tester.pumpAndSettle();
    return container;
  }

  /// Drops [file], and [others] with it, on the page, and runs [then] before the import has read anything from the disk.
  Future<void> drop(
    WidgetTester tester,
    FileSystemEntity file, {
    List<FileSystemEntity> others = const [],
    void Function()? then,
  }) async {
    final target = tester.widgetList<DropTarget>(find.byType(DropTarget)).first;
    expect(target.enable, isTrue, reason: 'the page takes a drop');
    await tester.runAsync(() async {
      target.onDragDone?.call(
        DropDoneDetails(
          files: [for (final dropped in [file, ...others]) DropItemFile(dropped.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      then?.call();
    });
    await tester.pump();
  }

  Future<void> waitUntil(WidgetTester tester, bool Function() done, String what) async {
    for (var i = 0; i < 80 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done(), isTrue, reason: what);
  }

  final confirm = find.byKey(const ValueKey('import_confirm'));
  final great = find.text('Great!');
  final queued = find.descendant(of: find.byType(NotificationOverlay), matching: find.text('Queued for import'));

  /// Waits for the review of the mod [name].
  Future<void> review(WidgetTester tester, String name) => waitUntil(
    tester,
    () => confirm.evaluate().isNotEmpty && find.widgetWithText(TextField, name).evaluate().isNotEmpty,
    'the review of $name',
  );

  /// Presses [button] and lets its window fade out. Not with a settle: the next import's Working card never does.
  Future<void> close(WidgetTester tester, Finder button) async {
    await tester.tap(button);
    for (var i = 0; i < 20 && button.evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(button, findsNothing);
  }

  /// Presses Import and closes the window that says it is done.
  Future<void> import(WidgetTester tester) async {
    await tester.tap(confirm);
    await tester.pump();
    await waitUntil(tester, () => great.evaluate().isNotEmpty, 'the import is done');
    await tester.pumpAndSettle();
    await close(tester, great);
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
  }

  testWidgets('an archive dropped on the Library is imported while another page is open', (tester) async {
    final nicole = ModInfo(id: 'Nicole Maid', name: 'Nicole Maid', characterId: 'ellen', isActive: false);
    final container = await pumpLibrary(tester, library: libraryRevealing(const [], [nicole]));
    container.read(importTurnOnAfterProvider.notifier).state = true;
    final archive = zip('Nicole Maid');

    await drop(tester, archive, then: () => container.read(destinationProvider.notifier).state = AppDestination.addons);
    expect(find.byType(ModsScreen), findsNothing, reason: 'the page is gone before the archive is unpacked');
    await review(tester, 'Nicole Maid');
    await import(tester);

    expect(temp.has('Nicole Maid', 'Nicole Maid.ini'), isTrue);
    expect(archive.existsSync(), isFalse, reason: 'the library has the mod');
    expect(Link(p.join(temp.saveMods.path, 'Nicole Maid')).existsSync(), isTrue, reason: 'Turn on after import');
    await settle(tester);
  });

  testWidgets('an archive dropped during an import waits its turn, and says so', (tester) async {
    await pumpLibrary(tester);

    await drop(tester, zip('Ellen Maid'));
    expect(queued, findsNothing, reason: 'the first one starts at once');
    await drop(tester, zip('Ellen Suit'));
    expect(queued, findsOneWidget);
    expect(find.text('Ellen Suit.zip'), findsOneWidget);

    await review(tester, 'Ellen Maid');
    expect(find.widgetWithText(TextField, 'Ellen Suit'), findsNothing);
    await import(tester);
    await review(tester, 'Ellen Suit');
    await import(tester);

    expect(temp.has('Ellen Maid', 'Ellen Maid.ini'), isTrue);
    expect(temp.has('Ellen Suit', 'Ellen Suit.ini'), isTrue);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await settle(tester);
    expect(confirm, findsNothing, reason: 'nothing is imported twice');
  });

  testWidgets('an archive dropped while the review is open is imported after it, also when that one is cancelled',
      (tester) async {
    await pumpLibrary(tester);

    await drop(tester, zip('Ellen Maid'));
    await review(tester, 'Ellen Maid');
    await drop(tester, zip('Ellen Suit'));
    expect(queued, findsOneWidget);
    await tester.pumpAndSettle();
    await close(tester, find.text('Cancel'));

    await review(tester, 'Ellen Suit');
    await import(tester);
    expect(temp.modFolder('Ellen Maid').existsSync(), isFalse);
    expect(temp.has('Ellen Suit', 'Ellen Suit.ini'), isTrue);
    await settle(tester);
  });

  testWidgets('an import that fails lets the next one start', (tester) async {
    final service = Completer<ModManagerService>();
    final container = await pumpModsScreen(
      tester,
      temp,
      const [],
      services: [...temp.overrides, modManagerServiceProvider.overrideWith((ref) => service.future)],
    );
    await drop(tester, zip('Ellen Maid'));
    await drop(tester, zip('Ellen Suit'));
    expect(container.read(importQueueProvider), hasLength(2));

    await tester.runAsync(() async => service.completeError(StateError('no library')));
    await waitUntil(tester, () => container.read(importQueueProvider).isEmpty, 'both have ended');
    expect(
      container.read(notificationsProvider).where((n) => n.title == 'Import failed'),
      isNotEmpty,
    );
    await settle(tester);
  });

  testWidgets("the library's own folders are left out and named, and nothing else is said", (tester) async {
    final container = await pumpLibrary(tester);
    temp.write('Ellen Maid', 'ellen.ini', 'x');
    final link = Link(p.join(temp.saveMods.path, 'Ellen Maid'))..createSync(temp.modFolder('Ellen Maid').path);

    await drop(tester, temp.modFolder('Ellen Maid'), others: [temp.mods, link]);
    await waitUntil(tester, () => container.read(importQueueProvider).isEmpty, 'the import has ended');

    final said = container.read(notificationsProvider).single;
    expect((said.kind, said.title), (NotificationKind.note, "Can't import from your own library"));
    expect(said.body, 'Ellen Maid, library and 1 more');
    expect(confirm, findsNothing);
    expect(temp.read('Ellen Maid', 'ellen.ini'), 'x');
    await settle(tester);
  });

  testWidgets("a library folder in a drop is left out, and the rest is imported", (tester) async {
    final container = await pumpLibrary(tester);
    temp.write('Ellen Maid', 'ellen.ini', 'x');

    await drop(tester, temp.modFolder('Ellen Maid'), others: [zip('Ellen Suit')]);
    await review(tester, 'Ellen Suit');
    expect(find.widgetWithText(TextField, 'Ellen Maid'), findsNothing);
    expect(
      [for (final n in container.read(notificationsProvider)) if (n.title == "Can't import from your own library") n.body],
      ['Ellen Maid'],
    );
    await import(tester);

    expect(temp.has('Ellen Suit', 'Ellen Suit.ini'), isTrue);
    expect(temp.read('Ellen Maid', 'ellen.ini'), 'x');
    expect(temp.snapshotsOf('Ellen Maid'), isEmpty);
    await settle(tester);
  });

  testWidgets('the app mounts the host above the pages', (tester) async {
    final container = testContainer(
      overrides: [libraryOf(const []), appUpdateCheckOnLaunchProvider.overrideWith((ref) => false), ...temp.overrides],
    );
    addTearDown(container.dispose);
    await pumpLocalized(tester, const MainScreen(), container: container, settle: false);
    await tester.pump();

    expect(find.ancestor(of: find.byType(AnimatedSwitcher), matching: find.byType(ImportHost)), findsWidgets);
    expect(find.ancestor(of: find.byType(ImportHost), matching: find.byType(DownloadQueueHost)), findsOneWidget);
  });

  testWidgets('a waiting import keeps the character of the page it was dropped on', (tester) async {
    final container = await pumpLibrary(tester);
    void open(String character) => container.read(selectedCharacterIdProvider.notifier).state = character;

    await drop(tester, zip('Ellen Maid'), then: () => open('miyabi'));
    await tester.pumpAndSettle();
    // Named for neither page.
    await drop(tester, zip('Nicole Suit'), then: () => open('anby'));
    await review(tester, 'Ellen Maid');
    await import(tester);

    await review(tester, 'Nicole Suit');
    expect(tester.widget<CharacterPick>(find.byType(CharacterPick)).groupId, 'miyabi');
    await import(tester);
    await settle(tester);
  });

  testWidgets('archives picked with Add mod are imported when the page was left while the file window was open',
      (tester) async {
    final container = await pumpLibrary(tester);
    final picker = FakeFilePicker([zip('Nicole Maid').path])..held = Completer<void>();
    FilePickerPlatform.instance = picker;

    await tester.tap(find.text('Add mod'));
    container.read(destinationProvider.notifier).state = AppDestination.addons;
    await tester.pumpAndSettle();
    expect(find.byType(ModsScreen), findsNothing);
    await tester.runAsync(() async => picker.held!.complete());

    await review(tester, 'Nicole Maid');
    expect(tester.widget<CharacterPick>(find.byType(CharacterPick)).groupId, 'ellen', reason: 'the page it was pressed on');
    await import(tester);
    expect(temp.has('Nicole Maid', 'Nicole Maid.ini'), isTrue);
    await settle(tester);
  });
}

/// The Library while the sidebar is on one of its views, and nothing of it otherwise, as `MainScreen` switches.
class _Pages extends ConsumerWidget {
  const _Pages();

  @override
  Widget build(BuildContext context, WidgetRef ref) => switch (ref.watch(destinationProvider)) {
    AppDestination.characters || AppDestination.allMods || AppDestination.updates => const ModsScreen(),
    _ => const Text('Another page'),
  };
}
