import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' show md5;
// ignore: depend_on_referenced_packages
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/models/gamebanana/gb_mod.dart';
import 'package:zenith/models/installed_file.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/screens/components/character_hero.dart';
import 'package:zenith/screens/components/character_list.dart';
import 'package:zenith/screens/components/character_pick.dart';
import 'package:zenith/screens/components/member_choice.dart';
import 'package:zenith/screens/components/question_parts.dart';
import 'package:zenith/screens/dialogs/import_progress_dialog.dart' show ImportProgressDialog;
import 'package:zenith/screens/dialogs/patch_modal.dart' show PatchModal;
import 'package:zenith/services/bulk_update_check.dart' show updateCheckProperties;
import 'package:zenith/services/download/download_queue.dart' show downloadServiceProvider;
import 'package:zenith/services/download/download_service.dart';
import 'package:zenith/services/gamebanana/gamebanana_client.dart';
import 'package:zenith/services/gamebanana/gamebanana_endpoints.dart';
import 'package:zenith/screens/components/mod_card_widget.dart';
import 'package:zenith/screens/components/mod_details_panel.dart';
import 'package:zenith/screens/components/mods_toolbar.dart';
import 'package:zenith/screens/components/notification_overlay.dart';
import 'package:zenith/screens/components/zenith_switch.dart';
import 'package:zenith/screens/dialogs/member_clash_modal.dart';
import 'package:zenith/screens/mod_page/mod_page.dart';
import 'package:zenith/screens/mods_screen.dart';
import 'package:zenith/services/mod_manager_service.dart';
import 'package:zenith/services/platform_service_linux.dart';
import 'package:zenith/services/update_apply/mod_activation_port.dart';
import 'package:zenith/utils/marketplace_providers.dart' show categoryChildrenProvider, marketplaceQueryProvider;
import 'package:zenith/utils/member_tabs.dart';
import 'package:zenith/utils/notifications.dart';
import 'package:zenith/services/update_check.dart';
import 'package:zenith/utils/state_providers.dart';
import 'package:zenith/utils/zzz_characters.dart';
import 'package:path/path.dart' as p;

import 'support/all_mods_harness.dart';
import 'support/fake_download_transport.dart';
import 'support/fake_file_picker.dart';
import 'support/fake_http_transport.dart';
import 'support/fixtures.dart' show capturedCategoryChildren, gbMultiRecordFixture, gbSearchOfMultiRecords;
import 'support/held_write.dart';
import 'support/library_override.dart';
import 'support/link_fails_under.dart';
import 'support/localized_harness.dart';
import 'support/mods_screen_harness.dart';
import 'support/origin_shorthand.dart';
import 'support/recording_service.dart';
import 'support/temp_library.dart';

/// The Library page as a whole: the page's one scroll view, the details panel beside or over it, the drop tile, the
/// paste key, and what a toggle that fails says (`docs/library-screen.md`).
void main() {
  late TempLibrary temp;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_mods_screen_');
  });

  ModInfo mod(String id, {String characterId = 'ellen', bool isActive = false}) =>
      ModInfo(id: id, name: id, characterId: characterId, isActive: isActive);

  final ellens = [for (var i = 0; i < 30; i++) mod('Ellen ${'$i'.padLeft(2, '0')}')];

  group('at the smallest window', () {
    // The window's minimum is 800×500; less the sidebar, the title bar and the status bar, the page gets 584×428.
    testWidgets('the header and the filters scroll away to show the mods', (tester) async {
      await pumpModsScreen(
        tester,
        temp,
        [for (var i = 0; i < 6; i++) mod('Ellen ${'$i'.padLeft(2, '0')}')],
        surfaceSize: const Size(584, 428),
      );
      expect(tester.takeException(), isNull);
      expect(tester.getRect(find.byType(ModsToolbar)).bottom, greaterThan(428),
          reason: 'what sits above the grid is taller than the page, so held in place it would overflow');

      await tester.scrollUntilVisible(
        find.byType(ModCardWidget).hitTestable(),
        100,
        scrollable: pageScrollable(),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(ModCardWidget).hitTestable(), findsWidgets);
    });
  });

  group('the details panel keeps the page where it was', () {
    // The page is the same child of the same Stack whether the panel is closed, beside it or over it, so it keeps
    // its scroll position through every open and close.
    Future<void> scrollOpenAndClose(WidgetTester tester, {required bool beside}) async {
      pagePosition(tester).jumpTo(600);
      await tester.pumpAndSettle();
      // A card in the scrolled-to part of the grid, whose name is on screen to be pressed.
      final page = tester.getRect(pageScrollable());
      final name = ellens
          .map((m) => find.descendant(of: cardOf(m.id), matching: find.text(m.name)))
          .firstWhere((f) => f.evaluate().isNotEmpty && page.contains(tester.getCenter(f)));

      await tester.tap(name);
      await tester.pumpAndSettle();
      expect(find.byType(ModDetailsPanel), findsOneWidget);
      final panel = tester.getRect(find.byType(ModDetailsPanel));
      expect(panel.left >= tester.getRect(pageScrollable()).right, beside,
          reason: beside ? 'beside the page' : 'over the page');
      expect(pagePosition(tester).pixels, 600, reason: 'opening the panel');

      await tester.tap(find.byTooltip('Close details'));
      await tester.pumpAndSettle();
      expect(find.byType(ModDetailsPanel), findsNothing);
      expect(pagePosition(tester).pixels, 600, reason: 'closing the panel');
    }

    testWidgets('beside it, in a wide window', (tester) async {
      await pumpModsScreen(tester, temp, ellens);
      expect(find.byType(ModCardWidget), findsWidgets);
      await scrollOpenAndClose(tester, beside: true);
    });

    testWidgets('over it, in a narrow one', (tester) async {
      // 1000 less the character list leaves 720, and 720 less the panel is under the 420 a column of cards needs.
      await pumpModsScreen(tester, temp, ellens, surfaceSize: const Size(1000, 800));
      await scrollOpenAndClose(tester, beside: false);
    });
  });

  group('Ctrl+V', () {
    /// A clipboard holding [text], for the page's paste and a text field's alike.
    void clipboardHolds(WidgetTester tester, String text) {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') return {'text': text};
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    }

    /// Inside `runAsync`, so the import's folder check and the note's save can reach the disk.
    Future<void> pressPaste(WidgetTester tester, {bool settle = true}) async {
      await tester.runAsync(() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        // Past the note's 600ms pause, so its save is done before the library is torn down.
        await Future<void>.delayed(const Duration(milliseconds: 800));
      });
      if (settle) await tester.pumpAndSettle();
    }

    /// The review every import opens: waits for it, files a row that has no character under Unassigned when
    /// [pickUnassigned] says so, and presses Import.
    Future<void> confirmReview(WidgetTester tester, {bool pickUnassigned = false, String? changes}) async {
      final confirm = find.byKey(const ValueKey('import_confirm'));
      for (var i = 0; i < 40 && confirm.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(confirm, findsOneWidget, reason: 'the review is the step before the copy');
      if (pickUnassigned) {
        await tester.tap(find.byType(CharacterPick));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Unassigned').last);
        await tester.pumpAndSettle();
      }
      if (changes != null) {
        await tester.tap(find.descendant(of: find.byType(MemberChoice), matching: find.text(changes)));
        await tester.pumpAndSettle();
      }
      await tester.tap(confirm);
      await tester.pump();
    }

    const noValid = 'No mod folders or archives found';

    String nowhere() => p.join(temp.root.path, 'not a folder');

    testWidgets('on the page imports what the clipboard names', (tester) async {
      await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
      clipboardHolds(tester, nowhere());

      await pressPaste(tester);

      // The path is not a folder, which is how far the import gets: it did try.
      expect(find.text(noValid), findsOneWidget);
    });

    testWidgets('of an archive imports the mod inside it', (tester) async {
      final ini = '[TextureOverrideBody]\n'.codeUnits;
      final archive = Archive()..addFile(ArchiveFile('Swimsuit/Swimsuit.ini', ini.length, ini));
      final zip = File(p.join(temp.root.path, 'Swimsuit.zip'))..writeAsBytesSync(ZipEncoder().encode(archive));
      final container = await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
      final raised = <AppNotification>[];
      container.listen(notificationsProvider, (_, next) => raised.addAll(next));
      clipboardHolds(tester, zip.path);

      await pressPaste(tester, settle: false);
      await confirmReview(tester, pickUnassigned: true);
      // The import raises a progress dialog between its disk steps, so frames and real time take turns. Its
      // bar never settles.
      final done = find.text('Imported successfully!');
      for (var i = 0; i < 40 && done.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();

      expect(find.text(noValid), findsNothing, reason: 'an existing archive is something to import');
      expect(done, findsOneWidget);
      expect(File(p.join(temp.modFolder('Swimsuit').path, 'Swimsuit.ini')).existsSync(), isTrue);
      final unpacking = raised.where((n) => n.kind == NotificationKind.working).toList();
      expect(unpacking.map((n) => n.title), contains('Unpacking 1 archive…'));
      expect(unpacking.first.body, 'Swimsuit.zip');
      expect(container.read(notificationsProvider).where((n) => n.kind == NotificationKind.working), isEmpty,
          reason: 'the card is down before the import goes on');
    });

    testWidgets('with Turn on after import, a mod that would turn off a mod for one member asks first', (tester) async {
      // The name names no member, so the review asks: All three is picked there, and the mod on is Eldreda's.
      temp.createMod('Battle Maid');
      temp.write('Battle Maid', 'Battle Maid.ini', '[TextureOverrideBody]\n');
      await tester.runAsync(() => temp.service.activateMod('Battle Maid'));
      final dropped = Directory(p.join(temp.root.path, 'drop', 'Sunbringer Gala'));
      File(p.join(dropped.path, 'Sunbringer Gala.ini'))
        ..createSync(recursive: true)
        ..writeAsStringSync('[TextureOverrideBody]\n');
      final battle = ModInfo(
        id: 'Battle Maid',
        name: 'Battle Maid',
        characterId: 'sunbringer',
        characterMember: 'eldreda',
        isActive: true,
      );
      final gala = ModInfo(id: 'Sunbringer Gala', name: 'Sunbringer Gala', characterId: 'sunbringer', isActive: false);
      final container = await pumpModsScreen(
        tester,
        temp,
        const [],
        selected: 'sunbringer',
        library: libraryProvider.overrideWith(() => _FolderLibrary([battle, gala], temp.mods)),
      );
      container.read(importTurnOnAfterProvider.notifier).state = true;
      clipboardHolds(tester, dropped.path);

      await pressPaste(tester, settle: false);
      await confirmReview(tester, changes: 'All three');
      final asks = find.text('Turn on Sunbringer Gala?');
      for (var i = 0; i < 60 && asks.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(asks, findsOneWidget);
      // The review may still be fading out behind the popup.
      await tapWithIo(tester, find.descendant(of: find.byType(MemberClashModal), matching: find.text('Cancel')));

      expect(temp.modFolder('Sunbringer Gala').existsSync(), isTrue, reason: 'the import itself is done');
      expect(Link(p.join(temp.saveMods.path, 'Sunbringer Gala')).existsSync(), isFalse, reason: 'Cancel leaves it off');
      expect(Link(p.join(temp.saveMods.path, 'Battle Maid')).existsSync(), isTrue);
      expect([for (final m in container.read(modsProvider)) if (m.isActive) m.id], ['Battle Maid']);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });

    testWidgets("of a locked archive whose password is not given raises no Working card and says nothing", (tester) async {
      final ini = '[TextureOverrideBody]\n'.codeUnits;
      final archive = Archive()..addFile(ArchiveFile('Locked/Locked.ini', ini.length, ini));
      final zip = File(p.join(temp.root.path, 'Locked.zip'))
        ..writeAsBytesSync(ZipEncoder(password: 'SECRET').encode(archive));
      final container = await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
      final raised = <AppNotification>[];
      container.listen(notificationsProvider, (_, next) => raised.addAll(next));
      clipboardHolds(tester, zip.path);

      await pressPaste(tester);
      expect(find.text("Don't install"), findsOneWidget, reason: 'the password is asked for first');
      await tester.runAsync(() async {
        await tester.tap(find.text("Don't install"));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();

      expect(raised.where((n) => n.kind == NotificationKind.working), isEmpty, reason: 'there is nothing to unpack');
      expect(find.text('Nothing to import'), findsNothing, reason: 'the user was asked and answered');
      expect(temp.modFolder('Locked').existsSync(), isFalse);
    });

    testWidgets('of a patch put into an existing mod shows a Working card, which becomes the patch applied', (tester) async {
      temp.write('Ellen Maid', 'Ellen Maid.ini', '[TextureOverrideBody]\n');
      temp.write('Ellen Maid', 'Textures/Body.dds', 'v1');
      final fix = Directory(p.join(temp.root.path, 'Ellen Fix'));
      File(p.join(fix.path, 'Textures', 'Body.dds'))
        ..createSync(recursive: true)
        ..writeAsStringSync('v2');
      final container = await pumpModsScreen(tester, temp, [mod('Ellen Maid')]);
      final raised = <AppNotification>[];
      container.listen(notificationsProvider, (_, next) => raised.addAll(next));
      clipboardHolds(tester, fix.path);

      Future<void> pumpUntil(Finder finder) async {
        for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(finder, findsWidgets);
      }

      await pressPaste(tester, settle: false);
      await confirmReview(tester);
      await pumpUntil(find.text('Add it to a mod you already have'));
      await tapWithIo(tester, find.widgetWithText(PickRow, 'Ellen Maid'));
      await tester.tap(find.widgetWithText(FilledButton, 'Patch Ellen Maid'));
      await tester.pump();
      final applied = find.descendant(of: find.byType(NotificationOverlay), matching: find.text('Patch applied'));
      await pumpUntil(applied);

      expect(temp.read('Ellen Maid', 'Textures/Body.dds'), 'v2');
      final working = raised.firstWhere((n) => n.kind == NotificationKind.working && n.title == 'Applying the patch…');
      expect(working.body, 'Ellen Maid');
      final card = container.read(notificationsProvider).single;
      expect(card.id, working.id, reason: 'the Working card became the patch applied rather than raising a second card');
      expect(card.kind, NotificationKind.done);
      // Past the Done card's clock, so the test ends with nothing on one.
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });

    testWidgets("of a patch with a mod's own name asks where it goes instead of replacing the mod", (tester) async {
      temp.write('Ellen Maid', 'Ellen Maid.ini', '[TextureOverrideBody]\n');
      temp.write('Ellen Maid', 'Body.dds', 'v1');
      final fix = Directory(p.join(temp.root.path, 'drop', 'Ellen Maid'));
      File(p.join(fix.path, 'Body.dds'))
        ..createSync(recursive: true)
        ..writeAsStringSync('v2');
      await pumpModsScreen(tester, temp, [mod('Ellen Maid')]);
      clipboardHolds(tester, fix.path);

      Future<void> pumpUntil(bool Function() done) async {
        for (var i = 0; i < 60 && !done(); i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(done(), isTrue);
      }

      await pressPaste(tester, settle: false);
      await pumpUntil(() => find.textContaining("so it won't replace Ellen Maid").evaluate().isNotEmpty);
      expect(find.text('Update it'), findsNothing);
      await confirmReview(tester);
      await pumpUntil(() => find.text('Add it to a mod you already have').evaluate().isNotEmpty);
      await tapWithIo(tester, find.widgetWithText(PickRow, 'Ellen Maid'));
      await tester.tap(find.widgetWithText(FilledButton, 'Patch Ellen Maid'));
      await pumpUntil(() => temp.read('Ellen Maid', 'Body.dds') == 'v2');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();

      expect(temp.read('Ellen Maid', 'Ellen Maid.ini'), '[TextureOverrideBody]\n', reason: 'the mod is still there');
      expect(temp.modFolder('Ellen Maid (2)').existsSync(), isFalse);
      expect(temp.originOf('Ellen Maid')!.patches.single.name, 'Ellen Maid', reason: 'the name it was dropped with');
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });

    testWidgets('of a new version of a patch that is a mod of its own offers Update it', (tester) async {
      temp.write('Ellen Fix', 'Body.dds', 'v1');
      final fix = Directory(p.join(temp.root.path, 'drop', 'Ellen Fix'));
      File(p.join(fix.path, 'Body.dds'))
        ..createSync(recursive: true)
        ..writeAsStringSync('v2');
      await pumpModsScreen(tester, temp, [mod('Ellen Fix')]);
      clipboardHolds(tester, fix.path);

      await pressPaste(tester, settle: false);
      final update = find.text('Update it');
      for (var i = 0; i < 60 && update.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(update, findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
    });

    group('of a patch answered as a new mod', () {
      const baseModId = 528481;
      const baseModName = 'Megalodon Maid Ellen';
      final record = (jsonDecode(gbMultiRecordFixture(baseModId)) as List).single as Map<String, dynamic>;
      final firstFile = (record['_aFiles'] as List).first as Map<String, dynamic>;
      final baseUrl = Uri.parse(firstFile['_sDownloadUrl'] as String);
      const patchFiles = {
        'fix.ini': '[TextureOverrideBody]\nps-t0 = R\n\n[R]\nfilename = Body.dds\n',
        'Hair.dds': 'patch hair',
      };

      List<int> zipOf(Map<String, String> files) {
        final archive = Archive();
        for (final entry in files.entries) {
          final bytes = utf8.encode(entry.value);
          archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
        }
        return ZipEncoder().encode(archive);
      }

      Future<void> pumpUntil(WidgetTester tester, Finder finder) async {
        for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(finder, findsWidgets);
      }

      /// Pastes [clip], a patch, over a library holding Ellen Hair, answers it as a new mod over [baseModId]'s one
      /// file, which [downloads] serves, and presses Install.
      ///
      /// [folders] answers a folders question first; [pickUnassigned] files the review's row under Unassigned.
      Future<ProviderContainer> answerNewMod(
        WidgetTester tester,
        String clip,
        FakeDownloadTransport downloads, {
        Future<void> Function(WidgetTester tester)? folders,
        bool pickUnassigned = false,
      }) async {
        final endpoints = GameBananaEndpoints(gameId: 19567);
        final api = FakeHttpTransport()
          ..stub(endpoints.search(baseModName), body: gbSearchOfMultiRecords(const [baseModId]))
          ..stub(endpoints.modsMulti(const [baseModId], updateCheckProperties), body: jsonEncode([
            {...record, '_aFiles': [firstFile]},
          ]));
        temp.write('Ellen Hair', 'Ellen Hair.ini', '[TextureOverrideHair]\n');
        final container = await pumpModsScreen(tester, temp, [mod('Ellen Hair')], overrides: [
          gameBananaClientProvider.overrideWithValue(GameBananaClient(transport: api, maxRetries: 0)),
          downloadServiceProvider.overrideWith(
            (ref) => DownloadService(
              transport: downloads,
              directory: Directory(p.join(temp.root.path, 'downloads')),
              progressInterval: const Duration(milliseconds: 10),
              freeSpace: (_) async => 1 << 40,
            ),
          ),
        ]);
        clipboardHolds(tester, clip);

        const newMod = 'Install it as a new mod, with the mod it patches';
        await pressPaste(tester, settle: false);
        await folders?.call(tester);
        await confirmReview(tester, pickUnassigned: pickUnassigned);
        await pumpUntil(tester, find.text(newMod));
        await tester.tap(find.text(newMod));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.descendant(of: find.widgetWithText(ChoiceCard, newMod), matching: find.byType(TextField)), baseModName);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        await tester.tap(find.text(baseModName).last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Install as new mod'));
        await tester.pump();
        return container;
      }

      /// The patch as a folder on disk, to paste.
      String patchFolder() {
        final fix = Directory(p.join(temp.root.path, 'drop', 'Ellen Fix'));
        for (final entry in patchFiles.entries) {
          File(p.join(fix.path, entry.key))
            ..createSync(recursive: true)
            ..writeAsStringSync(entry.value);
        }
        return fix.path;
      }

      testWidgets(
          'fetches its base before the Importing window, and a base holding the patch files twice reopens the window '
          'with nothing copied', (tester) async {
        // The base's one file holds the texture the patch brings twice, so it can't go on top.
        final downloads = FakeDownloadTransport()
          ..enqueue(baseUrl, body: zipOf({
            'Ellen Maid/Ellen Maid.ini': '[TextureOverrideBody]\n',
            'Ellen Maid/sfw/Hair.dds': 'sfw',
            'Ellen Maid/nsfw/Hair.dds': 'nsfw',
          }));
        await answerNewMod(tester, patchFolder(), downloads);

        final reason = find.byKey(const ValueKey('patch-refusal-Ellen Fix'));
        await pumpUntil(tester, reason);
        await tester.pumpAndSettle();
        expect(
            find.descendant(of: reason, matching: find.textContaining('holds two copies of the files Ellen Fix replaces')),
            findsOneWidget);
        expect(downloads.requests, isNotEmpty, reason: 'the base was downloaded');
        expect(find.byType(ImportProgressDialog), findsNothing, reason: 'the base is fetched before the Importing window');
        expect(temp.modFolder('Ellen Fix').existsSync(), isFalse, reason: 'nothing copied while it asks again');

        await tester.tap(find.text("Don't install"));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
        await tester.pumpAndSettle();
        expect(find.byType(PatchModal), findsNothing);
        expect(temp.modFolder('Ellen Fix').existsSync(), isFalse);
      });

      testWidgets("unpacked from an archive, records the archive's md5 on the patch's layer", (tester) async {
        final zipBytes = zipOf({for (final entry in patchFiles.entries) 'Ellen Fix/${entry.key}': entry.value});
        final zip = File(p.join(temp.root.path, 'Ellen Fix.zip'))..writeAsBytesSync(zipBytes);
        final downloads = FakeDownloadTransport()
          ..enqueue(baseUrl, body: zipOf({'Ellen Maid/Ellen Maid.ini': '[TextureOverrideBody]\n', 'Ellen Maid/Hair.dds': 'base'}));
        await answerNewMod(tester, zip.path, downloads);

        for (var i = 0; i < 100 && temp.originOf('Ellen Fix') == null; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
        await tester.pumpAndSettle();

        final [base, patch] = temp.originOf('Ellen Fix')!.downloads;
        expect(base.modId, baseModId);
        expect(patch.archiveMd5, md5.convert(zipBytes).toString(),
            reason: 'what lets the patch be matched at exact, as an imported archive is');
        expect(patch.name, 'Ellen Fix');
        expect(temp.read('Ellen Fix', 'Hair.dds'), 'patch hair');
      });

      testWidgets("made with One mod keeps the character picked in the review, not the one its name suggests",
          (tester) async {
        final zip = File(p.join(temp.root.path, 'Ellen Fix pack.zip'))
          ..writeAsBytesSync(zipOf({
            for (final entry in patchFiles.entries) 'Hair fix/${entry.key}': entry.value,
            'Body fix/body.ini': '[TextureOverrideBody]\nps-t0 = R\n\n[R]\nfilename = Body.dds\n',
          }));
        final downloads = FakeDownloadTransport()
          ..enqueue(baseUrl, body: zipOf({'Ellen Maid/Ellen Maid.ini': '[TextureOverrideBody]\n', 'Ellen Maid/Hair.dds': 'base'}));
        await answerNewMod(tester, zip.path, downloads, pickUnassigned: true, folders: (tester) async {
          await pumpUntil(tester, find.text('Pick what to install'));
          await tester.tap(find.text('Hair fix/'));
          await tester.tap(find.text('Body fix/'));
          await tester.tap(find.text('One mod'));
          await tester.pump();
          await tester.tap(find.text('Install 1 mod'));
          await tester.pump();
        });

        for (var i = 0; i < 100 && temp.originOf('Ellen Fix pack') == null; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
        await tester.pumpAndSettle();

        expect(temp.read('Ellen Fix pack', 'Hair.dds'), 'patch hair', reason: 'the patch went on top of its base');
        final sidecar = jsonDecode(File(p.join(temp.modFolder('Ellen Fix pack').path, '.zenith', 'metadata.json'))
            .readAsStringSync()) as Map<String, dynamic>;
        expect(sidecar['character_id'], isNot('ellen'), reason: 'the review filed it under Unassigned');
      });

      testWidgets('a base the user cancels in its wait window says nothing and installs nothing', (tester) async {
        final stream = StreamController<List<int>>();
        addTearDown(stream.close);
        final downloads = FakeDownloadTransport()..enqueueControlled(baseUrl, stream, contentLength: 100);
        final container = await answerNewMod(tester, patchFolder(), downloads);
        final raised = <AppNotification>[];
        container.listen(notificationsProvider, (_, next) => raised.addAll(next));

        await pumpUntil(tester, find.text('Cancel download'));
        await tester.runAsync(() => tester.tap(find.text('Cancel download')));
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pumpAndSettle();

        expect(temp.modFolder('Ellen Fix').existsSync(), isFalse);
        expect(raised.where((n) => n.kind != NotificationKind.working), isEmpty,
            reason: "the user's own cancel needs no card, not even that the library already had it");
      });
    });

    testWidgets("of a patch picked into a mod it can't go into says why in the window, and Don't install copies nothing",
        (tester) async {
      temp.write('Ellen Hair', 'Ellen Hair.ini', '[TextureOverrideHair]\n');
      temp.write('Ellen Hair', 'Textures/Hair.dds', 'hair');
      final fix = Directory(p.join(temp.root.path, 'Ellen Fix'));
      File(p.join(fix.path, 'Textures', 'Body.dds'))
        ..createSync(recursive: true)
        ..writeAsStringSync('v2');
      await pumpModsScreen(tester, temp, [mod('Ellen Hair')]);
      clipboardHolds(tester, fix.path);

      Future<void> pumpUntil(Finder finder) async {
        for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(finder, findsWidgets);
      }

      await pressPaste(tester, settle: false);
      await confirmReview(tester);
      await pumpUntil(find.text('Add it to a mod you already have'));
      // The pick is checked against the folder on disk as it is made.
      await tapWithIo(tester, find.widgetWithText(PickRow, 'Ellen Hair'));

      final reason = find.byKey(const ValueKey('library-pick-refused'));
      await pumpUntil(reason);
      expect(find.descendant(of: reason, matching: find.textContaining('Nothing in Ellen Fix matches a file in Ellen Hair')),
          findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.descendant(of: find.byType(PatchModal), matching: find.byType(FilledButton)))
            .onPressed,
        isNull,
        reason: 'a refused pick is not pressed',
      );

      await tester.tap(find.text("Don't install"));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();

      expect(find.byType(PatchModal), findsNothing);
      expect(temp.modFolder('Ellen Fix').existsSync(), isFalse, reason: 'no folder of the patch alone');
      expect(temp.read('Ellen Hair', 'Textures/Hair.dds'), 'hair');
      expect(temp.has('Ellen Hair', 'Textures/Body.dds'), isFalse, reason: 'nothing written to the picked mod');
    });

    testWidgets('of a folder named like a mod the library has updates that mod, snapshot first, and says so', (tester) async {
      temp.write('Ellen Maid', 'Ellen Maid.ini', 'old ini');
      temp.write('Ellen Maid', 'old_only.dds', 'old');
      final dropped = Directory(p.join(temp.root.path, 'drop', 'Ellen Maid'));
      File(p.join(dropped.path, 'Ellen Maid.ini'))
        ..createSync(recursive: true)
        ..writeAsStringSync('new ini');
      final container = await pumpModsScreen(tester, temp, [mod('Ellen Maid')]);
      container.read(modUpdateChecksProvider.notifier).state = {
        'Ellen Maid': const UpdateCheck(outcome: UpdateOutcome.upToDate),
      };
      clipboardHolds(tester, dropped.path);

      await pressPaste(tester, settle: false);
      await confirmReview(tester);
      final updated = find.descendant(
        of: find.byType(NotificationOverlay),
        matching: find.text('Updated 1 mod from the dropped files'),
      );
      for (var i = 0; i < 60 && updated.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(updated, findsOneWidget);
      expect(temp.read('Ellen Maid', 'Ellen Maid.ini'), 'new ini');
      expect(temp.has('Ellen Maid', 'old_only.dds'), isFalse);
      expect(temp.snapshotsOf('Ellen Maid'), hasLength(1), reason: 'the copy of the old mod was taken first');
      expect(Directory(p.join(temp.mods.path, 'Ellen Maid (2)')).existsSync(), isFalse, reason: 'it was not kept beside');
      expect(container.read(modUpdateChecksProvider), isEmpty, reason: 'the verdict named the old file');
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });

    testWidgets("of an archive whose patch can't go in, or whose mod could not be recorded, keeps the archive and reads the changed folder again",
        (tester) async {
      temp.write('Ellen Maid', 'Ellen Maid.ini', '[TextureOverrideBody]\n');
      temp.write('Ellen Maid', 'Body.dds', 'v1');
      temp.createMod('Winter Maid');
      final locked = Directory(p.join(temp.modFolder('Ellen Maid').path, '.zenith'))..createSync();
      Process.runSync('chmod', ['555', locked.path]);
      addTearDown(() => Process.runSync('chmod', ['755', locked.path]));
      File zip(String name, String file, String contents) {
        final bytes = utf8.encode(contents);
        final archive = Archive()..addFile(ArchiveFile('$name/$file', bytes.length, bytes));
        return File(p.join(temp.root.path, '$name.zip'))..writeAsBytesSync(ZipEncoder().encode(archive));
      }

      final service = RecordingService(temp)..failOriginWrites = true;
      final container = await pumpModsScreen(tester, temp, [mod('Ellen Maid'), mod('Winter Maid')], services: service.overrides);
      final overlay = find.byType(NotificationOverlay);
      Future<void> pumpUntil(Finder finder) async {
        for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(finder, findsWidgets);
      }

      final fix = zip('Ellen Fix', 'Body.dds', 'v2');
      clipboardHolds(tester, fix.path);
      await pressPaste(tester, settle: false);
      await confirmReview(tester);
      await pumpUntil(find.text('Add it to a mod you already have'));
      await tapWithIo(tester, find.widgetWithText(PickRow, 'Ellen Maid'));
      await tester.tap(find.widgetWithText(FilledButton, 'Patch Ellen Maid'));
      await tester.pump();
      await pumpUntil(find.descendant(of: overlay, matching: find.text('Nothing was changed')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump();
      expect(temp.read('Ellen Maid', 'Body.dds'), 'v1');
      expect(fix.existsSync(), isTrue);

      final scans = container.read(libraryScansProvider);
      final update = zip('Winter Maid', 'Winter Maid.ini', 'new ini');
      clipboardHolds(tester, update.path);
      await pressPaste(tester, settle: false);
      await confirmReview(tester);
      await pumpUntil(find.descendant(of: overlay, matching: find.text('Files put in, but not recorded')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump();
      expect(update.existsSync(), isTrue);
      expect(container.read(libraryScansProvider), greaterThan(scans), reason: 'the folder holds the new files');
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    }, skip: Platform.isWindows);

    testWidgets("of a patch put into an existing mod drops that mod's update verdict, and only its", (tester) async {
      // The verdict names the folder's layers, and the patch is a new one.
      temp.write('Ellen Maid', 'Ellen Maid.ini', '[TextureOverrideBody]\n');
      temp.write('Ellen Maid', 'Textures/Body.dds', 'v1');
      temp.createMod('Winter Maid');
      final fix = Directory(p.join(temp.root.path, 'Ellen Fix'));
      File(p.join(fix.path, 'Textures', 'Body.dds'))
        ..createSync(recursive: true)
        ..writeAsStringSync('v2');
      final container = await pumpModsScreen(tester, temp, [mod('Ellen Maid'), mod('Winter Maid')]);
      container.read(modUpdateChecksProvider.notifier).state = {
        'Ellen Maid': const UpdateCheck(outcome: UpdateOutcome.upToDate),
        'Winter Maid': const UpdateCheck(outcome: UpdateOutcome.upToDate),
      };
      clipboardHolds(tester, fix.path);

      Future<void> pumpUntil(Finder finder) async {
        for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(finder, findsWidgets);
      }

      await pressPaste(tester, settle: false);
      await confirmReview(tester);
      await pumpUntil(find.text('Add it to a mod you already have'));
      await tapWithIo(tester, find.widgetWithText(PickRow, 'Ellen Maid'));
      await tester.tap(find.widgetWithText(FilledButton, 'Patch Ellen Maid'));
      await tester.pump();
      await pumpUntil(find.descendant(of: find.byType(NotificationOverlay), matching: find.text('Patch applied')));

      expect(container.read(modUpdateChecksProvider).keys, ['Winter Maid']);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });

    testWidgets("of an archive that can't be unpacked turns its Working card into the error, and Copy details copies it",
        (tester) async {
      final zip = File(p.join(temp.root.path, 'Broken.zip'))..writeAsStringSync('not a zip');
      final container = await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
      final raised = <AppNotification>[];
      container.listen(notificationsProvider, (_, next) => raised.addAll(next));
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') return {'text': zip.path};
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

      await pressPaste(tester);

      final working = raised.firstWhere((n) => n.kind == NotificationKind.working);
      expect(working.title, 'Unpacking 1 archive…');
      final error = container.read(notificationsProvider).firstWhere((n) => n.kind == NotificationKind.error);
      expect(error.id, working.id, reason: 'the Working card became the error rather than raising a second card');
      expect(error.title, 'Import failed');
      expect(error.body, startsWith('Broken.zip: '));

      await tester.runAsync(() async {
        await tester.tap(find.descendant(of: find.byType(NotificationOverlay), matching: find.text('Copy details')));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();
      expect(copied, '${error.title}\n${error.body}');
      expect(find.text('Details copied'), findsOneWidget);
      // Past the Done card's clock, so the test ends with nothing on one.
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });

    testWidgets("in the note is the note's paste, not an import", (tester) async {
      await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
      await tester.tap(find.text('Winter Maid'));
      await tester.pumpAndSettle();
      final note = find.descendant(of: find.byType(ModDetailsPanel), matching: find.byType(TextField));
      await tester.tap(note);
      await tester.pumpAndSettle();
      clipboardHolds(tester, nowhere());

      await pressPaste(tester);

      expect(find.text(noValid), findsNothing);
      expect(find.text('No paths found'), findsNothing);
      expect(tester.widget<TextField>(note).controller!.text, nowhere());
    });

    testWidgets("in the character filter is the field's paste too", (tester) async {
      await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
      final filter = find.descendant(of: find.byType(CharacterList), matching: find.byType(TextField));
      await tester.tap(filter);
      await tester.pumpAndSettle();
      clipboardHolds(tester, 'miya');

      await pressPaste(tester);

      expect(find.text(noValid), findsNothing);
      expect(tester.widget<TextField>(filter).controller!.text, 'miya');
    });

    group('across the window going inactive and back', () {
      // Flutter parks focus at the root of the app while the window is inactive on a desktop, and hands it back on
      // return; the page must not take it in between.
      Future<void> switchWindowAwayAndBack(WidgetTester tester) async {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pumpAndSettle();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
      }

      testWidgets('a dialog over the page keeps its field and its Ctrl+V', (tester) async {
        await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
        final field = TextEditingController();
        addTearDown(field.dispose);
        unawaited(
          showDialog<void>(
            context: tester.element(find.byType(ModsScreen)),
            builder: (_) => AlertDialog(content: TextField(controller: field, autofocus: true)),
          ),
        );
        await tester.pumpAndSettle();
        final dialogField = find.descendant(of: find.byType(AlertDialog), matching: find.byType(EditableText));
        expect(tester.state<EditableTextState>(dialogField).widget.focusNode.hasFocus, isTrue);

        await switchWindowAwayAndBack(tester);

        expect(tester.state<EditableTextState>(dialogField).widget.focusNode.hasFocus, isTrue);
        clipboardHolds(tester, nowhere());
        await pressPaste(tester);
        expect(find.text(noValid), findsNothing, reason: 'the paste is the dialog field\'s, not an import under it');
        expect(field.text, nowhere());
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

      testWidgets('the note keeps its caret', (tester) async {
        await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
        await tester.tap(find.text('Winter Maid'));
        await tester.pumpAndSettle();
        final note = find.descendant(of: find.byType(ModDetailsPanel), matching: find.byType(EditableText));
        await tester.tap(note);
        await tester.pumpAndSettle();
        expect(tester.state<EditableTextState>(note).widget.focusNode.hasFocus, isTrue);

        await switchWindowAwayAndBack(tester);

        expect(tester.state<EditableTextState>(note).widget.focusNode.hasFocus, isTrue);
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
    });

    testWidgets('after a click away from the character filter is the page\'s again', (tester) async {
      await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
      final filter = find.descendant(of: find.byType(CharacterList), matching: find.byType(TextField));
      await tester.tap(filter);
      await tester.enterText(filter, 'ell');
      await tester.pumpAndSettle();

      // A mouse click on the header, which lets go of the field without taking focus itself.
      final header = tester.getTopLeft(find.byType(CharacterHero)) + const Offset(8, 8);
      await tester.tapAt(header, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      clipboardHolds(tester, nowhere());

      await pressPaste(tester);

      expect(find.text(noValid), findsOneWidget);
      expect(tester.widget<TextField>(filter).controller!.text, 'ell');
    });
  });

  group('files dropped on an agent with members (docs/importing-mods.md §2)', () {
    final battle = ModInfo(
      id: 'Battle Maid',
      name: 'Battle Maid',
      characterId: 'sunbringer',
      characterMember: 'eldreda',
      isActive: false,
    );
    Finder tile(MemberTab tab) => find.byKey(ValueKey(tab));
    DropTarget page(WidgetTester tester) => tester.widgetList<DropTarget>(find.byType(DropTarget)).first;

    /// A folder named [name] holding one `.ini`, outside the library.
    Directory folder(String name) {
      final dropped = Directory(p.join(temp.root.path, 'drop', name));
      File(p.join(dropped.path, '$name.ini'))
        ..createSync(recursive: true)
        ..writeAsStringSync('[TextureOverrideBody]\n');
      return dropped;
    }

    /// Sunbringer's page on [tab], [picked] by the user or, when not, the page the Library opens on.
    Future<ProviderContainer> pumpSunbringer(
      WidgetTester tester,
      MemberTab tab, {
      bool picked = true,
      List<Override> overrides = const [],
    }) async {
      final container = await pumpModsScreen(tester, temp, [battle], selected: 'sunbringer', overrides: overrides);
      container.read(characterPickedByUserProvider.notifier).state = picked;
      pickMemberTab(container, 'sunbringer', tab);
      await tester.pumpAndSettle();
      return container;
    }

    /// Drops [dropped] at [at] and waits for the review.
    Future<void> dropAt(WidgetTester tester, Directory dropped, Offset at) async {
      await tester.runAsync(() async {
        page(tester).onDragDone?.call(
          DropDoneDetails(files: [DropItemFile(dropped.path)], localPosition: at, globalPosition: at),
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      final confirm = find.byKey(const ValueKey('import_confirm'));
      for (var i = 0; i < 40 && confirm.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(confirm, findsOneWidget, reason: 'the review is the step before the copy');
    }

    String? changes(WidgetTester tester) => tester.widget<MemberChoice>(find.byType(MemberChoice)).member;

    testWidgets('a folder dropped while the Eldreda tab is open is imported for Eldreda', (tester) async {
      await pumpSunbringer(tester, const MemberTab.member('eldreda'));
      final dracie = folder('Dracie Hoodie');

      await dropAt(tester, dracie, tester.getCenter(find.byType(ModsToolbar)));
      expect(changes(tester), 'eldreda', reason: "the tab is where the user dropped it, whatever the name says");
      await tester.tap(find.byKey(const ValueKey('import_confirm')));
      await tester.pump();
      final done = find.text('Imported successfully!');
      for (var i = 0; i < 40 && done.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();

      final sidecar = jsonDecode(
        File(p.join(temp.modFolder('Dracie Hoodie').path, '.zenith', 'metadata.json')).readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(sidecar['character_id'], 'sunbringer');
      expect(sidecar['character_member'], 'eldreda');
    });

    testWidgets('files dragged over a tile turn it into a target that reads Add it here', (tester) async {
      await pumpSunbringer(tester, const MemberTab.everything());
      const lindverne = MemberTab.member('lindverne');
      Finder addHere(MemberTab tab) => find.descendant(of: tile(tab), matching: find.text('Add it here'));
      void hover(Offset at) => page(tester).onDragUpdated?.call(DropEventDetails(localPosition: at, globalPosition: at));

      page(tester).onDragEntered?.call(DropEventDetails(localPosition: Offset.zero, globalPosition: Offset.zero));
      hover(tester.getCenter(tile(lindverne)));
      await tester.pump();
      expect(addHere(lindverne), findsOneWidget);
      expect(find.text('Add it here'), findsOneWidget, reason: 'only the tile under the files');

      hover(tester.getCenter(tile(const MemberTab.everything())));
      await tester.pump();
      expect(find.text('Add it here'), findsNothing, reason: 'Everything is a way of looking, not a place');

      hover(tester.getCenter(tile(const MemberTab.whole())));
      await tester.pump();
      expect(addHere(const MemberTab.whole()), findsOneWidget);

      page(tester).onDragExited?.call(DropEventDetails(localPosition: Offset.zero, globalPosition: Offset.zero));
      await tester.pump();
      expect(find.text('Add it here'), findsNothing);

      // Let go over Lindverne's tile on Everything: the tile decides, not the name.
      await dropAt(tester, folder('Dracie Hoodie'), tester.getCenter(tile(lindverne)));
      expect(changes(tester), 'lindverne');
      expect(find.text('Add it here'), findsNothing);
    });

    testWidgets('a folder dropped on Everything lets its name decide', (tester) async {
      await pumpSunbringer(tester, const MemberTab.everything());

      await dropAt(tester, folder('Dracie Hoodie'), tester.getCenter(find.byType(ModsToolbar)));
      expect(changes(tester), 'dracaene');
      expect(find.text('Guessed from “Dracie” in the name.'), findsOneWidget);
    });

    testWidgets('files dragged in while an import runs light the tile they are over, and their drop waits its turn', (tester) async {
      // The library service never arrives, so the first import stays running with no dialog over the page, as it
      // does while an archive unpacks under its Working card.
      final held = Completer<ModManagerService>();
      final container = await pumpModsScreen(
        tester,
        temp,
        [battle],
        selected: 'sunbringer',
        services: [
          modManagerServiceProvider.overrideWith((ref) => held.future),
          snapshotServiceProvider.overrideWithValue(temp.snapshots),
          isGameRunningProvider.overrideWithValue(() async => false),
        ],
      );
      container.read(characterPickedByUserProvider.notifier).state = true;
      await tester.pumpAndSettle();
      final first = folder('Dracie Hoodie');
      final second = folder('Ellen Maid');
      await tester.runAsync(() async {
        page(tester).onDragDone?.call(
          DropDoneDetails(files: [DropItemFile(first.path)], localPosition: Offset.zero, globalPosition: Offset.zero),
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();

      page(tester).onDragEntered?.call(DropEventDetails(localPosition: Offset.zero, globalPosition: Offset.zero));
      final over = tester.getCenter(tile(const MemberTab.member('lindverne')));
      page(tester).onDragUpdated?.call(DropEventDetails(localPosition: over, globalPosition: over));
      await tester.pump();
      expect(find.text('Release to add it'), findsOneWidget);
      expect(find.text('Add it here'), findsOneWidget);

      page(tester).onDragDone?.call(
        DropDoneDetails(files: [DropItemFile(second.path)], localPosition: over, globalPosition: over),
      );
      await tester.pump();
      expect(find.text('Add it here'), findsNothing);
      expect(find.text('Release to add it'), findsNothing, reason: 'the drop is over');
      final waiting = container.read(importQueueProvider).last;
      expect(waiting.paths, [second.path]);
      expect(waiting.place.tab, const MemberTab.member('lindverne'));
    });

    String? character(WidgetTester tester) => tester.widget<CharacterPick>(find.byType(CharacterPick)).groupId;

    testWidgets('on a page the user did not pick, a tile still says where', (tester) async {
      await pumpSunbringer(tester, const MemberTab.everything(), picked: false);

      await dropAt(tester, folder('Ellen Maid'), tester.getCenter(tile(const MemberTab.member('lindverne'))));
      expect(character(tester), 'sunbringer');
      expect(changes(tester), 'lindverne');
    });

    testWidgets('on a page the user did not pick, files let go over Everything are named by their name', (tester) async {
      await pumpSunbringer(tester, const MemberTab.everything(), picked: false);

      await dropAt(tester, folder('Ellen Maid'), tester.getCenter(tile(const MemberTab.everything())));
      expect(character(tester), 'ellen', reason: 'Everything is no place, so the drop is one anywhere on the page');
      expect(find.byType(MemberChoice), findsNothing);
    });

    testWidgets("on a page the user did not pick, a mod named for its agent starts on the open tab", (tester) async {
      await pumpSunbringer(tester, const MemberTab.member('eldreda'), picked: false);

      await dropAt(tester, folder('Sunbringer Gala'), tester.getCenter(find.byType(ModsToolbar)));
      expect(character(tester), 'sunbringer');
      expect(changes(tester), 'eldreda');
    });

    testWidgets("on a page the user did not pick, a mod named for another agent ignores the open tab", (tester) async {
      await pumpSunbringer(tester, const MemberTab.member('eldreda'), picked: false);

      await dropAt(tester, folder('Ellen Maid'), tester.getCenter(find.byType(ModsToolbar)));
      expect(character(tester), 'ellen');
      expect(find.byType(MemberChoice), findsNothing);
    });

    group('Find mods', () {
      // By category id: the tree reads Character Skins' children, then Sunbringer's.
      final capturedTree = categoryChildrenProvider.overrideWith((ref, id) async => capturedCategoryChildren(id));

      testWidgets('Find mods on the Eldreda tab opens Browse on Sunbringer · Eldreda', (tester) async {
        final container = await pumpSunbringer(tester, const MemberTab.member('eldreda'), overrides: [capturedTree]);

        await tester.tap(find.text('Find mods'));
        await tester.pumpAndSettle();

        expect(container.read(destinationProvider), AppDestination.browse);
        final query = container.read(marketplaceQueryProvider);
        expect((query.character?.id, query.member?.categoryId), (52084, 52085));
      });

      testWidgets("an Everything section's Find mods opens Browse on its group, and the header's on the agent",
          (tester) async {
        final container = await pumpSunbringer(tester, const MemberTab.everything(), overrides: [capturedTree]);

        await tester.tap(find.byTooltip('Find mods for Eldreda'));
        await tester.pumpAndSettle();
        expect(container.read(destinationProvider), AppDestination.browse);
        expect(container.read(marketplaceQueryProvider).member?.categoryId, 52085);

        container.read(destinationProvider.notifier).state = AppDestination.characters;
        await tester.pumpAndSettle();
        await tester.tap(find.text('Find mods'));
        await tester.pumpAndSettle();
        final query = container.read(marketplaceQueryProvider);
        expect((query.character?.id, query.member), (52084, null), reason: 'Everything is the whole category');
      });
    });
  });

  group('the drop tile', () {
    const detects = 'Its character is worked out from its name';

    /// What the tile says a drop does: detect, or "It lands on <name> automatically".
    String? hint(WidgetTester tester) {
      if (find.text(detects).evaluate().isNotEmpty) return detects;
      final landsOn = find.textContaining('It lands on');
      return landsOn.evaluate().isEmpty ? null : tester.widget<Text>(landsOn).data;
    }

    /// Clicks the character list's row for [id], scrolling down to it.
    Future<void> pickRow(WidgetTester tester, String id) async {
      final row = find.descendant(of: find.byType(CharacterList), matching: find.byKey(ValueKey('character_$id')));
      final list = find.descendant(of: find.byType(CharacterList), matching: find.byType(ListView));
      await tester.dragUntilVisible(row, list, const Offset(0, -200));
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
    }

    testWidgets('works the character out from the name before one is picked', (tester) async {
      // Ellen is on screen as the first agent with a mod, which is the app's fallback, not the user's choice.
      final container = await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
      expect(container.read(currentCharacterIdProvider), 'ellen');
      expect(hint(tester), detects);
    });

    testWidgets('files under the character the user picked, even the one already on screen', (tester) async {
      await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
      expect(hint(tester), detects);

      // The same character stays on screen; only who chose it changes.
      await pickRow(tester, 'ellen');

      expect(hint(tester), 'It lands on Ellen Joe automatically');
    });

    testWidgets('works the character out on one the app picked', (tester) async {
      final container = await pumpModsScreen(
        tester,
        temp,
        [mod('Winter Maid'), mod('Cherry Blossom', characterId: 'miyabi')],
      );
      await pickRow(tester, 'ellen');
      expect(hint(tester), 'It lands on Ellen Joe automatically');

      container.read(selectedCharacterIdProvider.notifier).state = 'miyabi';
      container.read(characterPickedByUserProvider.notifier).state = false;
      await tester.pumpAndSettle();

      expect(container.read(currentCharacterIdProvider), 'miyabi');
      expect(hint(tester), detects);
    });

    testWidgets('works the character out on Unassigned, which has no one to file under', (tester) async {
      final container = await pumpModsScreen(tester, temp, [mod('Loose', characterId: unknownCharacterId)]);
      await pickRow(tester, unknownCharacterId);
      expect(container.read(currentCharacterIdProvider), unknownCharacterId);
      expect(hint(tester), detects);
    });

    testWidgets('stays out of a filtered grid', (tester) async {
      final container = await pumpModsScreen(
        tester,
        temp,
        [mod('Winter Maid'), mod('Swimsuit', isActive: true)],
        selected: 'ellen',
      );
      container.read(modGridFilterProvider.notifier).state = ModGridFilter.active;
      await tester.pumpAndSettle();

      expect(find.byType(ModCardWidget), findsOneWidget);
      expect(hint(tester), isNull, reason: 'it would read as one of the results');
    });

    testWidgets('is all a character with no mods shows, whatever the filter', (tester) async {
      final container = await pumpModsScreen(tester, temp, [mod('Winter Maid')], selected: 'miyabi');
      container.read(modGridFilterProvider.notifier).state = ModGridFilter.active;
      await tester.pumpAndSettle();

      expect(find.text('Drop a folder, .zip, .7z or .rar'), findsOneWidget);
    });

    for (final (name, label) in [('it', 'Drop a folder, .zip, .7z or .rar'), ('Add mod', 'Add mod')]) {
      testWidgets('pressing $name opens the file window for archives, and cancelling it changes nothing', (tester) async {
        final picker = FakeFilePicker(const []);
        FilePickerPlatform.instance = picker;
        await pumpModsScreen(tester, temp, [mod('Winter Maid')]);

        await tester.tap(find.text(label));
        await tester.pumpAndSettle();

        expect(picker.askedFor, [
          ['zip', '7z', 'rar'],
        ]);
        expect(find.byType(Dialog), findsNothing);
        expect(find.text('Nothing to import'), findsNothing);
      });
    }

    testWidgets('a second press while the file window is open opens no other', (tester) async {
      final picker = FakeFilePicker(const [])..held = Completer<void>();
      FilePickerPlatform.instance = picker;
      await pumpModsScreen(tester, temp, [mod('Winter Maid')]);

      await tester.tap(find.text('Add mod'));
      await tester.tap(find.text('Add mod'));
      expect(picker.askedFor, hasLength(1));

      picker.held!.complete();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add mod'));
      expect(picker.askedFor, hasLength(2), reason: 'the button works again once the window is closed');
      await tester.pumpAndSettle();
    });
  });

  testWidgets("a card's semantics read the mod's name once", (tester) async {
    final handle = tester.ensureSemantics();
    await pumpModsScreen(tester, temp, [mod('Winter Maid')]);

    // The card's own node, whose label is the name inside it. The switch's label names the mod as well, as its own.
    final label =
        tester.getSemantics(find.descendant(of: cardOf('Winter Maid'), matching: find.byType(ModCardWidget))).label;
    expect('Winter Maid'.allMatches(label).length, 1, reason: 'the label reads "$label"');
    handle.dispose();
  });

  testWidgets('All mods says why the library failed to load, with Retry, as the character view does', (tester) async {
    final container = await pumpModsScreen(
      tester,
      temp,
      const [],
      library: libraryFailing(const FileSystemException('Permission denied', '/mods')),
    );
    for (final view in [AppDestination.characters, AppDestination.allMods]) {
      container.read(destinationProvider.notifier).state = view;
      await tester.pumpAndSettle();
      expect(find.text('Try again'), findsOneWidget, reason: '$view');
      expect(find.byType(CircularProgressIndicator), findsNothing, reason: '$view');
    }
  });

  /// Opens Edit info from the card's right-click menu and sets the Name field to [name].
  Future<void> renameInEditInfo(WidgetTester tester, String from, String name) async {
    await tester.tap(cardOf(from), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit info…').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('edit_name')), name);
    await tester.pump();
  }

  Finder saveChanges() => find.widgetWithText(FilledButton, 'Save changes');

  /// Presses Save changes and waits for the save, which writes the sidecar, renames the folder and moves the config.
  Future<void> saveEditInfo(WidgetTester tester) async {
    await tapWithIo(tester, saveChanges());
    for (var round = 0; round < 10; round++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pumpAndSettle();
    }
  }

  testWidgets('a renamed mod keeps its All mods tick under its new name', (tester) async {
    // The menu's items are sized for the app's font, not the test font's full-em glyphs.
    await loadTableFonts(tester);
    temp.createMod('Winter Maid');
    final container = await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
    container.read(allModsSelectionProvider.notifier).state = {'Winter Maid'};
    await tester.pumpAndSettle();

    await renameInEditInfo(tester, 'Winter Maid', 'Winter Maid Blue');
    await saveEditInfo(tester);

    expect(temp.modFolder('Winter Maid Blue').existsSync(), isTrue);
    expect(container.read(allModsSelectionProvider), {'Winter Maid Blue'});
  });

  testWidgets('a rename left off under its new name moves the tick and the selection with it', (tester) async {
    await loadTableFonts(tester);
    final platform = LinkFailsUnder('Winter Maid Blue');
    final left = (await tester.runAsync(() => TempLibrary.create(prefix: 'zzz_left_off_', platform: platform)))!;
    platform.occupying = left.modFolder('Winter Maid').path;
    left.createMod('Winter Maid');
    expect(await tester.runAsync(() => left.service.activateMod('Winter Maid')), isTrue);
    final container = await pumpModsScreen(tester, left, [mod('Winter Maid', isActive: true)]);
    container.read(allModsSelectionProvider.notifier).state = {'Winter Maid'};
    container.read(selectedModIdProvider.notifier).state = 'Winter Maid';
    await tester.pumpAndSettle();

    await renameInEditInfo(tester, 'Winter Maid', 'Winter Maid Blue');
    await saveEditInfo(tester);

    expect(left.modFolder('Winter Maid Blue').existsSync(), isTrue);
    expect(container.read(allModsSelectionProvider), {'Winter Maid Blue'});
    expect(container.read(selectedModIdProvider), 'Winter Maid Blue');
  });

  testWidgets('a rename that leaves the mod off raises a warning that stays until closed', (tester) async {
    // The mod won't load until it is turned back on, so the warning must not leave on its own.
    await loadTableFonts(tester);
    final platform = LinkFailsUnder('Winter Maid Blue');
    final left = (await tester.runAsync(() => TempLibrary.create(prefix: 'zzz_left_off_', platform: platform)))!;
    platform.occupying = left.modFolder('Winter Maid').path;
    left.createMod('Winter Maid');
    expect(await tester.runAsync(() => left.service.activateMod('Winter Maid')), isTrue);
    final container = await pumpModsScreen(tester, left, [mod('Winter Maid', isActive: true)]);

    await renameInEditInfo(tester, 'Winter Maid', 'Winter Maid Blue');
    await saveEditInfo(tester);

    final warning = container.read(notificationsProvider).single;
    expect(warning.kind, NotificationKind.warning);
    expect(warning.title, 'The mod is renamed, but off');
    expect(warning.stays, isTrue);
    expect(warning.hasClock, isFalse);
  });

  testWidgets('a mod whose folder is being written is not renamed, and the dialog says why', (tester) async {
    await loadTableFonts(tester);
    temp.createMod('Winter Maid');
    final container = await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
    // Never released: the test ends with the write still running.
    holdWrite(container, 'Winter Maid');

    await renameInEditInfo(tester, 'Winter Maid', 'Winter Maid Blue');

    expect(find.textContaining('is being changed by an update'), findsWidgets);
    await tapWithIo(tester, saveChanges());
    expect(temp.modFolder('Winter Maid').existsSync(), isTrue);
    expect(temp.modFolder('Winter Maid Blue').existsSync(), isFalse);
  });

  testWidgets('a drop meant for Edit info\'s cover is not also imported as a mod', (tester) async {
    // desktop_drop gives every enabled target every drop, so the page under a dialog must not be one.
    await loadTableFonts(tester);
    temp.createMod('Winter Maid');
    final container = await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
    bool pageTakesDrops() => tester.widgetList<DropTarget>(find.byType(DropTarget)).first.enable;
    expect(pageTakesDrops(), isTrue);

    await tester.tap(cardOf('Winter Maid'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit info…').last);
    await tester.pumpAndSettle();

    final targets = tester.widgetList<DropTarget>(find.byType(DropTarget)).toList();
    expect(targets, hasLength(2), reason: 'the page and the dialog\'s cover');
    expect(targets.first.enable, isFalse, reason: 'the page is under the dialog');
    expect(targets.last.enable, isTrue);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(pageTakesDrops(), isTrue, reason: 'and takes drops again once the dialog is gone');

    container.read(destinationProvider.notifier).state = AppDestination.allMods;
    await tester.pumpAndSettle();
    expect(pageTakesDrops(), isTrue);
    await tester.tap(find.text('Winter Maid').first, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit info…').last);
    await tester.pumpAndSettle();
    expect(tester.widgetList<DropTarget>(find.byType(DropTarget)).first.enable, isFalse, reason: 'All mods too');
  });

  testWidgets('a right-click names each patch by the page the session already has', (tester) async {
    // The menu's items are sized for the app's font, not the test font's full-em glyphs.
    await loadTableFonts(tester);
    temp.createMod('Winter Maid');
    InstalledFile added(String path) => InstalledFile(path: path, role: InstalledFileRole.added);
    final origin = originFixture(
      modId: 100,
      modIdConfidence: OriginConfidence.exact,
      patches: [
        patchFixture(modId: 1001, files: [added('a.dds')]),
        patchFixture(modId: 1002, files: [added('b.dds')]),
      ],
    );
    final container = await pumpModsScreen(tester, temp, [
      ModInfo(id: 'Winter Maid', name: 'Winter Maid', characterId: 'ellen', isActive: false, origin: origin),
    ]);
    container.read(fetchedModPagesProvider.notifier).state = {1001: const GbMod(idRow: 1001, name: 'Ellen Fix')};
    await tester.pump();

    await tester.tap(cardOf('Winter Maid'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();

    expect(find.text('Remove patch: Ellen Fix'), findsOneWidget);
    expect(find.text('Remove patch: #1002'), findsOneWidget, reason: 'nothing is fetched for a menu');
  });

  testWidgets('an Ignore still written after the page is left still has the library read again', (tester) async {
    // The update dialog answers once its writes end, and by then the screen that opened it can be gone.
    await loadTableFonts(tester);
    temp.createMod('Winter Maid');
    final origin = originFixture(
      modId: 100,
      modIdConfidence: OriginConfidence.exact,
      fileId: 10,
      versionConfidence: OriginConfidence.exact,
    );
    await tester.runAsync(() => temp.writeOrigin('Winter Maid', origin));
    final service = RecordingService(temp)..holdOriginWrites = Completer<void>();
    final container = await pumpModsScreen(
      tester,
      temp,
      [ModInfo(id: 'Winter Maid', name: 'Winter Maid', characterId: 'ellen', isActive: false, origin: origin)],
      services: service.overrides,
    );
    container.read(modUpdateChecksProvider.notifier).state = {
      'Winter Maid': UpdateCheck(
        outcome: UpdateOutcome.updateAvailable,
        candidate: GbFile(idRow: 11, dateAdded: DateTime.utc(2026, 6, 19)),
      ),
    };
    await tester.pump();

    await tester.tap(cardOf('Winter Maid'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ignore'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    // Another page in the screen's place, so the screen that opened the dialog is gone.
    await pumpLocalized(tester, const SizedBox(), container: container);
    expect(find.byType(ModsScreen), findsNothing);
    final scans = container.read(libraryScansProvider);

    // The write reaches the disk, so frames and real time take turns until the rescan lands.
    service.holdOriginWrites!.complete();
    for (var i = 0; i < 40 && container.read(libraryScansProvider) == scans; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
    }

    expect(container.read(libraryScansProvider), scans + 1);
    expect(container.read(modUpdateChecksProvider)['Winter Maid']?.dismissed, isTrue);
  });

  testWidgets("a mod deleted from its details takes its All mods tick with it", (tester) async {
    // Or a mod installed later under the same name comes in ticked.
    temp.createMod('Winter Maid');
    final container = await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
    container.read(allModsSelectionProvider.notifier).state = {'Winter Maid', 'Other'};
    container.read(selectedModIdProvider.notifier).state = 'Winter Maid';
    await tester.pumpAndSettle();

    await tapWithIo(tester, find.byTooltip('Delete mod'));
    await tapWithIo(tester, find.widgetWithText(FilledButton, 'Delete'));

    expect(temp.modFolder('Winter Maid').existsSync(), isFalse);
    expect(container.read(allModsSelectionProvider), {'Other'});
  });

  testWidgets('a drag onto a row that fails turns its Working card into the error, with no second card',
      (tester) async {
    // Listed, but not on disk: there is no sidecar to write the character into.
    final container = await pumpModsScreen(tester, temp, [mod('Ghost')], selected: 'ellen');

    final gesture = await tester.startGesture(tester.getCenter(cardOf('Ghost')), kind: PointerDeviceKind.mouse);
    await gesture.moveTo(tester.getCenter(find.byKey(const ValueKey('character_cat_ui'))));
    await tester.pump();
    final ids = <int>{};
    final sub = container.listen(notificationsProvider, (_, next) => ids.addAll(next.map((n) => n.id)), fireImmediately: true);
    addTearDown(sub.close);
    await tester.runAsync(() async {
      await gesture.up();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final card = container.read(notificationsProvider).single;
    expect(card.kind, NotificationKind.error);
    expect(card.title, 'Mod not moved');
    expect(ids, {card.id}, reason: 'the Working card became the error rather than raising a second card');
  });

  testWidgets("a drag onto a row is counted as a write of the mod's folder, so an update's Undo is not offered over it",
      (tester) async {
    temp.write('Ellen', 'Ellen.ini', '[TextureOverrideBody]\nhash = 1\n');
    final container = await pumpModsScreen(tester, temp, [mod('Ellen')], selected: 'ellen');
    expect(container.read(modWritesStartedProvider)['Ellen'], isNull);

    final gesture = await tester.startGesture(tester.getCenter(cardOf('Ellen')), kind: PointerDeviceKind.mouse);
    await gesture.moveTo(tester.getCenter(find.byKey(const ValueKey('character_cat_ui'))));
    await tester.pump();
    await tester.runAsync(() async {
      await gesture.up();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(container.read(modWritesStartedProvider)['Ellen'], 1);
    expect(container.read(notificationsProvider), isEmpty, reason: 'the move worked, so its Working card went');
  });

  testWidgets('a card pressed with the mouse is clicked under 8px of movement and picked up past it, with no wait',
      (tester) async {
    final container = await pumpModsScreen(tester, temp, [mod('Ellen'), mod('Battle')], selected: 'ellen');
    expect(container.read(selectedModIdProvider), isNull);

    final click = await tester.startGesture(tester.getCenter(cardOf('Ellen')), kind: PointerDeviceKind.mouse);
    await click.moveBy(const Offset(5, 5));
    await tester.pump();
    expect(container.read(draggedModProvider), isNull, reason: 'a sloppy click is not a drag');
    await click.up();
    await tester.pumpAndSettle();
    expect(container.read(selectedModIdProvider), 'Ellen', reason: 'it is still a click');

    final drag = await tester.startGesture(tester.getCenter(cardOf('Battle')), kind: PointerDeviceKind.mouse);
    await drag.moveBy(const Offset(9, 0));
    await tester.pump();
    expect(container.read(draggedModProvider)?.id, 'Battle', reason: 'past 8px the card is picked up at once');
    await drag.up();
    await tester.pumpAndSettle();
    expect(container.read(draggedModProvider), isNull);
    expect(container.read(selectedModIdProvider), 'Ellen', reason: 'a drag is not a click');
  });

  testWidgets('a finger that wobbles 12px on a card taps it rather than picking it up', (tester) async {
    final container = await pumpModsScreen(tester, temp, [mod('Ellen')], selected: 'ellen');

    final tap = await tester.startGesture(tester.getCenter(cardOf('Ellen')));
    await tap.moveBy(const Offset(12, 0));
    await tester.pump();
    expect(container.read(draggedModProvider), isNull, reason: "within a finger's slop, so not a drag");
    await tap.up();
    await tester.pumpAndSettle();
    expect(container.read(selectedModIdProvider), 'Ellen');
  });

  group('a toggle that fails says so', () {
    Finder switchOf(String id) => find.descendant(of: cardOf(id), matching: find.byType(ZenithSwitch));

    testWidgets('turning on a mod whose folder is gone', (tester) async {
      // Listed, but not on disk: there is nothing to link.
      await pumpModsScreen(tester, temp, [mod('Ghost')]);

      await tapWithIo(tester, switchOf('Ghost'));

      expect(find.text('Mod not turned on'), findsOneWidget);
      expect(find.descendant(of: find.byType(NotificationOverlay), matching: find.text('Ghost')), findsOneWidget);
    });

    testWidgets('turning off a mod with no link to remove', (tester) async {
      temp.createMod('Unlinked');
      await pumpModsScreen(tester, temp, [mod('Unlinked', isActive: true)]);

      await tapWithIo(tester, switchOf('Unlinked'));

      expect(find.text('Mod not turned off'), findsOneWidget);
    });

    testWidgets('one that throws offers Open folder on the mod first, then Copy details', (tester) async {
      final throwing = (await tester.runAsync(
        () => TempLibrary.create(prefix: 'zzz_toggle_throws_', platform: _LinkUnreadable()),
      ))!;
      // Shader files make the enable's dry run read the link, which is what throws.
      throwing.write('Lab Coat', 'ShaderFixes/fix.txt', 'x');
      final container = await pumpModsScreen(tester, throwing, [mod('Lab Coat')]);
      container.read(modsPathProvider.notifier).state = throwing.mods.path;

      await tapWithIo(tester, switchOf('Lab Coat'));

      final card = container.read(notificationsProvider).single;
      expect(card.kind, NotificationKind.error);
      expect(card.actions.map((a) => a.label), ['Open folder', 'Copy details']);
    });

    testWidgets('a toggle that works says nothing', (tester) async {
      temp.createMod('Winter Maid');
      temp.write('Winter Maid', 'Winter Maid.ini', '[TextureOverrideBody]\n');
      final container = await pumpModsScreen(tester, temp, [mod('Winter Maid')]);

      await tapWithIo(tester, switchOf('Winter Maid'));

      expect(find.text('Mod not turned on'), findsNothing);
      expect(container.read(modsProvider).single.isActive, isTrue);
      expect(Link(p.join(temp.saveMods.path, 'Winter Maid')).existsSync(), isTrue);
    });

    group('with the game running', () {
      Future<ProviderContainer> pumpRunning(WidgetTester tester, {required bool running}) async {
        temp.createMod('Winter Maid');
        temp.write('Winter Maid', 'Winter Maid.ini', '[TextureOverrideBody]\n');
        return pumpModsScreen(
          tester,
          temp,
          [mod('Winter Maid')],
          services: [...temp.overrides, isGameRunningProvider.overrideWithValue(() async => running)],
        );
      }

      testWidgets('turning a mod on says to press F10, and Undo turns it off again', (tester) async {
        final container = await pumpRunning(tester, running: true);

        await tapWithIo(tester, switchOf('Winter Maid'));

        final card = container.read(notificationsProvider).single;
        expect(card.kind, NotificationKind.note);
        expect(card.title, 'Winter Maid is on');
        expect(card.keycap, 'F10');
        expect(card.actions.map((a) => a.label), ['Undo']);
        expect(container.read(modsProvider).single.isActive, isTrue);

        await tapWithIo(tester, find.text('Undo'));

        expect(container.read(modsProvider).single.isActive, isFalse);
        expect(Link(p.join(temp.saveMods.path, 'Winter Maid')).existsSync(), isFalse);
      });

      testWidgets('Undo does its own toggle, which says so with an Undo of its own', (tester) async {
        final container = await pumpRunning(tester, running: true);
        await tapWithIo(tester, switchOf('Winter Maid'));

        await tapWithIo(tester, find.text('Undo'));

        final titles = container.read(notificationsProvider).map((n) => n.title);
        expect(titles, contains('Winter Maid is off'));
      });

      testWidgets('a press that turned the character\'s other mod off has no Undo, since pressing back leaves none on', (
        tester,
      ) async {
        temp.createMod('Beach');
        temp.write('Beach', 'Beach.ini', '[TextureOverrideBody]\n');
        await tester.runAsync(() => temp.service.activateMod('Beach'));
        temp.createMod('Winter Maid');
        temp.write('Winter Maid', 'Winter Maid.ini', '[TextureOverrideBody]\n');
        final container = await pumpModsScreen(
          tester,
          temp,
          [mod('Winter Maid'), mod('Beach', isActive: true)],
          services: [...temp.overrides, isGameRunningProvider.overrideWithValue(() async => true)],
        );

        await tapWithIo(tester, switchOf('Winter Maid'));

        final card = container.read(notificationsProvider).single;
        expect(card.title, 'Winter Maid is on');
        expect(card.actions, isEmpty);
        expect(container.read(modsProvider).firstWhere((m) => m.id == 'Beach').isActive, isFalse);
      });

      testWidgets('Undo pressed while a bulk action runs does nothing', (tester) async {
        final container = await pumpRunning(tester, running: true);
        await tapWithIo(tester, switchOf('Winter Maid'));
        container.read(allModsBulkRunningProvider.notifier).state = true;

        await tapWithIo(tester, find.text('Undo'));

        expect(container.read(modsProvider).single.isActive, isTrue);
      });

      testWidgets('turning one off says so too', (tester) async {
        final container = await pumpRunning(tester, running: true);
        await tapWithIo(tester, switchOf('Winter Maid'));
        container.read(notificationsProvider.notifier).clear();

        await tapWithIo(tester, switchOf('Winter Maid'));

        expect(container.read(notificationsProvider).map((n) => n.title), contains('Winter Maid is off'));
      });

      testWidgets('with the game closed a toggle says nothing', (tester) async {
        final container = await pumpRunning(tester, running: false);

        await tapWithIo(tester, switchOf('Winter Maid'));

        expect(container.read(notificationsProvider), isEmpty);
        expect(container.read(modsProvider).single.isActive, isTrue);
      });

      testWidgets('with Remind me to press F10 off a toggle says nothing', (tester) async {
        final container = await pumpRunning(tester, running: true);
        container.read(remindF10Provider.notifier).state = false;

        await tapWithIo(tester, switchOf('Winter Maid'));

        expect(container.read(notificationsProvider), isEmpty);
      });
    });

    testWidgets("with Settings' One active mod per character off, another of the character's mods stays on", (
      tester,
    ) async {
      for (final name in ['Beach', 'Winter Maid']) {
        temp.createMod(name);
        temp.write(name, '$name.ini', '[TextureOverrideBody]\n');
      }
      await tester.runAsync(() => temp.service.activateMod('Beach'));
      final container = await pumpModsScreen(tester, temp, [mod('Winter Maid'), mod('Beach', isActive: true)]);
      container.read(oneAtATimeDefaultProvider.notifier).state = false;

      await tapWithIo(tester, switchOf('Winter Maid'));

      expect(container.read(modsProvider).where((m) => m.isActive).map((m) => m.id), unorderedEquals(['Beach', 'Winter Maid']));
    });

    testWidgets("with Settings' One active mod per character on, the same press turns the other off", (tester) async {
      for (final name in ['Beach', 'Winter Maid']) {
        temp.createMod(name);
        temp.write(name, '$name.ini', '[TextureOverrideBody]\n');
      }
      await tester.runAsync(() => temp.service.activateMod('Beach'));
      final container = await pumpModsScreen(tester, temp, [mod('Winter Maid'), mod('Beach', isActive: true)]);

      await tapWithIo(tester, switchOf('Winter Maid'));

      expect(container.read(modsProvider).where((m) => m.isActive).map((m) => m.id), ['Winter Maid']);
    });

    group("an agent with members (docs/agent-members.md §6.1)", () {
      ModInfo sunbringer(String id, {String? member, bool isActive = false}) =>
          ModInfo(id: id, name: id, characterId: 'sunbringer', characterMember: member, isActive: isActive);

      /// [mods] on disk, those that are on linked, and the Library on Sunbringer, tall enough for a section each.
      Future<ProviderContainer> pumpSunbringer(WidgetTester tester, List<ModInfo> mods) async {
        for (final m in mods) {
          temp.createMod(m.id);
          temp.write(m.id, '${m.id}.ini', '[TextureOverrideBody]\n');
        }
        for (final m in mods.where((m) => m.isActive)) {
          await tester.runAsync(() => temp.service.activateMod(m.id));
        }
        return pumpModsScreen(tester, temp, mods, selected: 'sunbringer', surfaceSize: const Size(1200, 2400));
      }

      List<String> on(ProviderContainer container) =>
          [for (final m in container.read(modsProvider)) if (m.isActive) m.id];

      bool linked(String id) => Link(p.join(temp.saveMods.path, id)).existsSync();

      testWidgets("pressing a member mod's switch while an old Sunbringer mod is on asks first", (tester) async {
        // Installed before members existed: no member, so it changes all three.
        final container = await pumpSunbringer(tester, [
          sunbringer('Gala Night', isActive: true),
          sunbringer('Battle Maid', member: 'eldreda'),
        ]);

        await tapWithIo(tester, switchOf('Battle Maid'));

        expect(find.text('Turn on Battle Maid?'), findsOneWidget);
        await tapWithIo(tester, find.text('Cancel'));

        expect(find.text('Turn on Battle Maid?'), findsNothing);
        expect(on(container), ['Gala Night'], reason: 'Cancel changes nothing');
        expect(linked('Gala Night'), isTrue);
        expect(linked('Battle Maid'), isFalse);
      });

      testWidgets('confirming turns the mod on and the others off', (tester) async {
        final container = await pumpSunbringer(tester, [
          sunbringer('Battle Maid', member: 'eldreda', isActive: true),
          sunbringer('Dracie Hoodie', member: 'dracaene', isActive: true),
          sunbringer('Gala Night'),
        ]);

        await tapWithIo(tester, switchOf('Gala Night'));
        await tapWithIo(tester, find.widgetWithText(FilledButton, 'Turn on Gala Night'));

        expect(on(container), ['Gala Night']);
        expect([for (final id in ['Battle Maid', 'Dracie Hoodie', 'Gala Night']) linked(id)], [false, false, true]);
      });

      testWidgets('switching inside one member turns the other off without asking', (tester) async {
        final container = await pumpSunbringer(tester, [
          sunbringer('Battle Maid', member: 'eldreda', isActive: true),
          sunbringer('Lab Coat', member: 'lindverne', isActive: true),
          sunbringer('Winter Maid', member: 'eldreda'),
        ]);

        await tapWithIo(tester, switchOf('Winter Maid'));

        expect(find.byType(MemberClashModal), findsNothing);
        expect(on(container), unorderedEquals(['Lab Coat', 'Winter Maid']), reason: "Lindverne's mod doesn't clash");
      });
    });

    testWidgets('the switch is greyed out and a press ignored while a bulk action runs', (tester) async {
      temp.createMod('Winter Maid');
      temp.write('Winter Maid', 'Winter Maid.ini', '[TextureOverrideBody]\n');
      final container = await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
      container.read(allModsBulkRunningProvider.notifier).state = true;
      await tester.pump();

      expect(tester.widget<ZenithSwitch>(switchOf('Winter Maid')).onChanged, isNull);
      await tapWithIo(tester, switchOf('Winter Maid'));
      expect(Link(p.join(temp.saveMods.path, 'Winter Maid')).existsSync(), isFalse);
    });

    testWidgets("the details panel's and the mod page's switches are greyed out while a bulk action runs",
        (tester) async {
      temp.createMod('Winter Maid');
      final container = await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
      container.read(selectedModIdProvider.notifier).state = 'Winter Maid';
      container.read(allModsBulkRunningProvider.notifier).state = true;
      await tester.pumpAndSettle();

      final panelSwitch = find.descendant(of: find.byType(ModDetailsPanel), matching: find.byType(ZenithSwitch));
      expect(tester.widget<ZenithSwitch>(panelSwitch).onChanged, isNull);

      container.read(openModPageProvider.notifier).state = const ModPageRequest('Winter Maid');
      await tester.pumpAndSettle();
      final pageSwitch = find.descendant(of: find.byType(LibraryModPage), matching: find.byType(ZenithSwitch));
      expect(tester.widget<ZenithSwitch>(pageSwitch).onChanged, isNull);
    });

    testWidgets('a switch press holds the bulk actions off until it is done, and greys out no switch',
        (tester) async {
      temp.createMod('Winter Maid');
      temp.write('Winter Maid', 'Winter Maid.ini', '[TextureOverrideBody]\n');
      final container = await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
      final presses = <int>[];
      container.listen(libraryTogglesProvider, (_, waiting) => presses.add(waiting));
      final bulk = <bool>[];
      container.listen(allModsBulkRunningProvider, (_, running) => bulk.add(running));

      await tapWithIo(tester, switchOf('Winter Maid'));

      expect(presses, [1, 0]);
      expect(bulk, isEmpty, reason: 'that flag greys out the switches');
      expect(container.read(modsProvider).single.isActive, isTrue);
    });

    testWidgets('a press that fails lets the bulk actions run again', (tester) async {
      // Listed, but not on disk: the enable fails.
      final container = await pumpModsScreen(tester, temp, [mod('Ghost')]);

      await tapWithIo(tester, switchOf('Ghost'));

      expect(find.text('Mod not turned on'), findsOneWidget);
      expect(container.read(libraryTogglesProvider), 0);
    });

    group("while a mod's folder is being written", () {
      bool linked(String id) => Link(p.join(temp.saveMods.path, id)).existsSync();

      /// Holds a write on [id], as an update or a restore does, until [done] completes. Started on the real event
      /// loop, so it can end there.
      Future<void> holdWrite(WidgetTester tester, ProviderContainer container, String id, Completer<void> done) async {
        await tester.runAsync(() async => unawaited(whileWritingMod(container, id, () => done.future)));
        await tester.pump();
      }

      /// Ends the write [holdWrite] started, and lets what waited on it land.
      Future<void> endWrite(WidgetTester tester, Completer<void> done) async {
        await tester.runAsync(() async {
          done.complete();
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();
      }

      Future<void> pressAndWait(WidgetTester tester, String id) => tester.runAsync(() async {
            await tester.tap(switchOf(id));
            await Future<void>.delayed(const Duration(milliseconds: 100));
          });

      testWidgets('a press on it waits for the write, then lands', (tester) async {
        temp.createMod('Winter Maid');
        final container = await pumpModsScreen(tester, temp, [mod('Winter Maid')]);
        final done = Completer<void>();
        await holdWrite(tester, container, 'Winter Maid', done);

        expect(tester.widget<ZenithSwitch>(switchOf('Winter Maid')).onChanged, isNotNull);
        await pressAndWait(tester, 'Winter Maid');
        expect(linked('Winter Maid'), isFalse, reason: 'the folder is still being written');
        expect(container.read(libraryTogglesProvider), 1);

        await endWrite(tester, done);

        expect(linked('Winter Maid'), isTrue);
        expect(container.read(modsProvider).single.isActive, isTrue);
        expect(container.read(libraryTogglesProvider), 0);
      });

      testWidgets('a press confirmed while a write began on its mod waits for the write, then asks again',
          (tester) async {
        ModInfo sunbringer(String id, {String? member, bool isActive = false}) =>
            ModInfo(id: id, name: id, characterId: 'sunbringer', characterMember: member, isActive: isActive);
        for (final id in ['Gala Night', 'Battle Maid']) {
          temp.createMod(id);
          temp.write(id, '$id.ini', '[TextureOverrideBody]\n');
        }
        await tester.runAsync(() => temp.service.activateMod('Gala Night'));
        final container = await pumpModsScreen(
          tester,
          temp,
          [sunbringer('Gala Night', isActive: true), sunbringer('Battle Maid', member: 'eldreda')],
          selected: 'sunbringer',
          // Tall enough for Eldreda's section under the whole agent's.
          surfaceSize: const Size(1200, 1600),
        );
        final confirm = find.widgetWithText(FilledButton, 'Turn on Battle Maid');

        await tapWithIo(tester, switchOf('Battle Maid'));
        expect(find.text('Turn on Battle Maid?'), findsOneWidget);
        final done = Completer<void>();
        await holdWrite(tester, container, 'Battle Maid', done);
        await tapWithIo(tester, confirm);

        expect(linked('Battle Maid'), isFalse, reason: 'the folder is still being written');
        expect(linked('Gala Night'), isTrue, reason: 'nothing is switched off before the press lands');
        expect(container.read(libraryTogglesProvider), 1);

        await endWrite(tester, done);
        expect(find.text('Turn on Battle Maid?'), findsOneWidget, reason: 'it asks again, on the library as it is now');
        await tapWithIo(tester, confirm);

        expect(linked('Battle Maid'), isTrue);
        expect(linked('Gala Night'), isFalse);
        expect(container.read(libraryTogglesProvider), 0);
      });

      testWidgets('a press confirmed after a write began and ended on its mod asks again before linking', (tester) async {
        ModInfo sunbringer(String id, {String? member, bool isActive = false}) =>
            ModInfo(id: id, name: id, characterId: 'sunbringer', characterMember: member, isActive: isActive);
        for (final id in ['Gala Night', 'Battle Maid']) {
          temp.createMod(id);
          temp.write(id, '$id.ini', '[TextureOverrideBody]\n');
        }
        await tester.runAsync(() => temp.service.activateMod('Gala Night'));
        final container = await pumpModsScreen(
          tester,
          temp,
          [sunbringer('Gala Night', isActive: true), sunbringer('Battle Maid', member: 'eldreda')],
          selected: 'sunbringer',
          // Tall enough for Eldreda's section under the whole agent's.
          surfaceSize: const Size(1200, 1600),
        );
        final confirm = find.widgetWithText(FilledButton, 'Turn on Battle Maid');

        await tapWithIo(tester, switchOf('Battle Maid'));
        final done = Completer<void>();
        await holdWrite(tester, container, 'Battle Maid', done);
        await endWrite(tester, done);
        expect(find.text('Turn on Battle Maid?'), findsOneWidget, reason: 'the popup stayed open through the write');
        await tapWithIo(tester, confirm);

        expect(find.text('Turn on Battle Maid?'), findsOneWidget, reason: 'it asks again, on the library as it is now');
        expect(linked('Battle Maid'), isFalse);
        expect(linked('Gala Night'), isTrue);

        await tapWithIo(tester, confirm);
        expect(linked('Battle Maid'), isTrue);
        expect(linked('Gala Night'), isFalse);
        expect(container.read(libraryTogglesProvider), 0);
      });

      testWidgets("a press on another mod doesn't wait, even behind a press that does", (tester) async {
        temp.createMod('Winter Maid');
        temp.createMod('Starlight');
        final container = await pumpModsScreen(tester, temp, [mod('Winter Maid'), mod('Starlight')]);
        // So both can be on, and the second press doesn't turn the first mod off.
        container.read(oneAtATimeProvider.notifier).state = {'ellen': false};
        final done = Completer<void>();
        await holdWrite(tester, container, 'Winter Maid', done);

        await pressAndWait(tester, 'Winter Maid');
        await pressAndWait(tester, 'Starlight');

        expect(linked('Starlight'), isTrue);
        expect(linked('Winter Maid'), isFalse);

        await endWrite(tester, done);
        expect(linked('Winter Maid'), isTrue);
      });

      // Read off: a rescan during the write sees the link the write took out.
      for (final readOff in [false, true]) {
      testWidgets(
          "One at a time turns it off at once for another of its character's mods, and the write leaves it off"
          "${readOff ? ', when the library already reads it off' : ''}", (tester) async {
        File(p.join(temp.root.path, 'd3dx.ini')).writeAsStringSync('[Rendering]\noverride_directory = ShaderFixes\n');
        temp.createMod('Winter Maid');
        temp.write('Winter Maid', 'ShaderFixes/abc123-ps_replace.txt', 'shader');
        temp.createMod('Starlight');
        await tester.runAsync(() => temp.service.activateMod('Winter Maid'));
        final placed = File(p.join(temp.root.path, 'ShaderFixes', 'abc123-ps_replace.txt'));
        expect(placed.existsSync(), isTrue);
        final container = await pumpModsScreen(tester, temp, [mod('Winter Maid', isActive: true), mod('Starlight')]);

        // A write's own turn-off and turn-back-on, held between the two, as an update holds them around its copy.
        final done = Completer<void>();
        await tester.runAsync(() async {
          unawaited(whileWritingMod(container, 'Winter Maid', () async {
            final port = ModManagerActivationPort(temp.service, leaveOff: (m) => leftOffAfterWrite(container, m));
            await port.deactivate('Winter Maid');
            await done.future;
            await port.activate('Winter Maid');
          }));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        if (readOff) container.read(libraryProvider.notifier).put([mod('Winter Maid'), mod('Starlight')]);
        await tester.pump();

        await pressAndWait(tester, 'Starlight');
        expect(linked('Starlight'), isTrue, reason: "it doesn't wait for the other mod's write");

        await endWrite(tester, done);
        expect(linked('Starlight'), isTrue);
        expect(linked('Winter Maid'), isFalse);
        expect(placed.existsSync(), isFalse, reason: 'its shader files are not placed again');
        expect(find.text('Mod not turned on'), findsNothing);
        expect(leftOffAfterWrite(container, 'Winter Maid'), isFalse, reason: 'the mark ends with the write');
      });
      }
    });

    group('while a press is landing', () {
      late RecordingService service;

      setUp(() {
        service = RecordingService(temp)
          ..install()
          ..holdActivation = Completer<void>();
      });

      /// Presses [id]'s switch with the key the keyboard uses, and leaves the enable held.
      Future<void> pressWithKeyboard(WidgetTester tester, String id) async {
        final node = Focus.of(tester.element(find.descendant(of: switchOf(id), matching: find.byType(GestureDetector))));
        node.requestFocus();
        await tester.pump();
        await tester.runAsync(() async {
          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump();
      }

      Future<void> release(WidgetTester tester) async {
        await tester.runAsync(() async {
          service.holdActivation!.complete();
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();
      }

      testWidgets('every switch stays live, and the one pressed keeps the keyboard', (tester) async {
        temp.createMod('Winter Maid');
        temp.createMod('Starlight');
        final container = await pumpModsScreen(tester, temp, [mod('Winter Maid'), mod('Starlight')]);
        container.read(selectedModIdProvider.notifier).state = 'Winter Maid';
        await tester.pumpAndSettle();

        await pressWithKeyboard(tester, 'Winter Maid');

        expect(container.read(libraryTogglesProvider), 1, reason: 'the press is held mid-way');
        for (final element in find.byType(ZenithSwitch).evaluate()) {
          expect((element.widget as ZenithSwitch).onChanged, isNotNull);
        }
        final focused = FocusManager.instance.primaryFocus?.context;
        expect(focused?.findAncestorWidgetOfExactType<ZenithSwitch>(), isNotNull,
            reason: 'a switch greyed out mid-press drops the focus, and the next Space reaches the card');

        await release(tester);
        expect(container.read(modsProvider).firstWhere((m) => m.id == 'Winter Maid').isActive, isTrue);
      });

      testWidgets('a second switch waits its turn, so One at a time leaves one mod on', (tester) async {
        // Ellen's mods are One at a time unless the user turned it off.
        temp.createMod('Winter Maid');
        temp.createMod('Starlight');
        final container = await pumpModsScreen(tester, temp, [mod('Winter Maid'), mod('Starlight')]);

        await tester.runAsync(() async {
          await tester.tap(switchOf('Winter Maid'));
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.tap(switchOf('Starlight'));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        expect(container.read(libraryTogglesProvider), 2);
        await release(tester);

        expect(container.read(libraryTogglesProvider), 0);
        expect({for (final m in container.read(modsProvider)) m.id: m.isActive}, {
          'Winter Maid': false,
          'Starlight': true,
        });
        expect(Link(p.join(temp.saveMods.path, 'Winter Maid')).existsSync(), isFalse);
        expect(Link(p.join(temp.saveMods.path, 'Starlight')).existsSync(), isTrue);
      });

      testWidgets('pressing the same switch again asks for the same thing, not the opposite', (tester) async {
        temp.createMod('Winter Maid');
        final container = await pumpModsScreen(tester, temp, [mod('Winter Maid')]);

        await tester.runAsync(() async {
          await tester.tap(switchOf('Winter Maid'));
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.tap(switchOf('Winter Maid'));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await release(tester);

        expect(container.read(modsProvider).single.isActive, isTrue);
        expect(Link(p.join(temp.saveMods.path, 'Winter Maid')).existsSync(), isTrue);
      });
    });
  });
}

/// A library of the mods of [_mods] whose folders are in [_folder], as a scan reads them, without the scan's walk.
class _FolderLibrary extends LibraryNotifier {
  _FolderLibrary(this._mods, this._folder);

  final List<ModInfo> _mods;
  final Directory _folder;

  List<ModInfo> get _present => [
    for (final m in _mods)
      if (Directory(p.join(_folder.path, m.id)).existsSync()) m,
  ];

  @override
  FutureOr<List<ModInfo>> build() => _present;

  @override
  Future<void> rescan() async {
    await Future<void>.value();
    state = AsyncData(_present);
  }
}

/// Links as Linux makes them, except that reading one throws: a toggle that fails with an exception.
class _LinkUnreadable extends LinuxPlatformService {
  @override
  Future<String?> readModLinkTarget(String linkPath) async => throw FileSystemException('unreadable', linkPath);
}
