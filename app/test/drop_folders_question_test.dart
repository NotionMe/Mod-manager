import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/screens/components/character_pick.dart';
import 'package:zenith/screens/dialogs/folders_modal.dart';
import 'package:zenith/models/mod_origin_seed.dart';
import 'package:zenith/services/import_result.dart';
import 'package:zenith/services/variant_folders.dart';
import 'package:path/path.dart' as p;

import 'support/fake_file_picker.dart';
import 'support/mods_screen_harness.dart';
import 'support/recording_service.dart';
import 'support/temp_library.dart';

/// When a drop asks "Pick what to install" (`docs/importing-mods.md` §1 step 5): per dropped item, only for one that
/// holds more than one mod, a folder of variants included.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TempLibrary temp;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_drop_folders_');
  });

  const ini = '[TextureOverrideBody]\nhash = 0\n';

  Directory folder(String relative, Map<String, String> files) {
    final dir = Directory(p.join(temp.root.path, 'drop', relative))..createSync(recursive: true);
    for (final entry in files.entries) {
      File(p.join(dir.path, entry.key))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(entry.value);
    }
    return dir;
  }

  /// A zip in the drop folder holding [entries], by their path inside it.
  File zip(String name, Map<String, String> entries) {
    final archive = Archive();
    for (final entry in entries.entries) {
      final bytes = utf8.encode(entry.value);
      archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
    }
    final dir = Directory(p.join(temp.root.path, 'drop'))..createSync(recursive: true);
    return File(p.join(dir.path, name))..writeAsBytesSync(ZipEncoder().encode(archive));
  }

  group('variantFoldersOf', () {
    test('a folder whose subfolders each hold an .ini is a pack of them, sorted', () async {
      final pack = folder('Ellen bikini', {'White/x.ini': ini, 'Black/x.ini': ini, 'preview.png': 'png'});
      expect(await variantFoldersOf(pack.path), [p.join(pack.path, 'Black'), p.join(pack.path, 'White')]);
    });

    test('an .ini at the top makes the folder one mod', () async {
      final mod = folder('Ellen', {'mod.ini': ini, 'White/x.ini': ini, 'Black/x.ini': ini});
      expect(await variantFoldersOf(mod.path), isNull);
    });

    test('one subfolder with an .ini is not a pack', () async {
      final mod = folder('Ellen', {'Mod/x.ini': ini, 'Textures/a.dds': 'dds'});
      expect(await variantFoldersOf(mod.path), isNull);
    });

    test('an .ini ZZMI skips does not count', () async {
      final mod = folder('Ellen', {'White/x.ini': ini, 'DISABLED_Black/x.ini': ini, 'Red/DISABLED_x.ini': ini});
      expect(await variantFoldersOf(mod.path), isNull);
    });

    test('a folder that cannot be read is not a pack', () async {
      expect(await variantFoldersOf(p.join(temp.root.path, 'missing')), isNull);
    });
  });

  group('a drop', () {
    /// Turns the real event loop and pumps until [finder] finds something, for up to three seconds.
    Future<void> waitFor(WidgetTester tester, Finder finder) async {
      for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    /// Pastes [paths] onto the Library, as Ctrl+V does; [services] in place of the temp library's own.
    Future<void> paste(WidgetTester tester, List<String> paths, {List<Override>? services}) async {
      await pumpModsScreen(tester, temp, const [], services: services);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') return {'text': paths.join('\n')};
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await tester.runAsync(() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      });
    }

    final pickWhat = find.text('Pick what to install');
    final confirm = find.byKey(const ValueKey('import_confirm'));
    final reviewRows = find.byWidgetPredicate(
      (widget) => widget.key is ValueKey<String> && (widget.key! as ValueKey<String>).value.startsWith('import_name_'),
    );

    /// Presses Import in the review and waits for [mods] to be in the library.
    Future<void> importAndWait(WidgetTester tester, List<String> mods) async {
      await tester.tap(confirm);
      await tester.pump();
      for (var i = 0; i < 60 && !mods.every((mod) => temp.modFolder(mod).existsSync()); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    /// Waits for the import to delete [archives], the last thing it does with them.
    Future<void> waitForDeletion(WidgetTester tester, List<File> archives) async {
      for (var i = 0; i < 60 && archives.any((archive) => archive.existsSync()); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> settle(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    }

    List<String> library() => [for (final dir in temp.mods.listSync().whereType<Directory>()) p.basename(dir.path)]
      ..removeWhere((name) => name.startsWith('.'))
      ..sort();

    testWidgets('of archives that each hold one mod goes straight to the review', (tester) async {
      final archives = [
        zip('Ellen bikini.zip', {'Ellen bikini/x.ini': ini}),
        zip('Ellen maid.zip', {'Ellen maid/x.ini': ini}),
        zip('Ellen suit.zip', {'Ellen suit/x.ini': ini}),
      ];
      await paste(tester, [for (final archive in archives) archive.path]);
      await waitFor(tester, confirm);
      expect(pickWhat, findsNothing);
      expect(reviewRows, findsNWidgets(3), reason: 'one row per archive');

      await importAndWait(tester, ['Ellen bikini', 'Ellen maid', 'Ellen suit']);
      expect(library(), ['Ellen bikini', 'Ellen maid', 'Ellen suit']);
      await waitForDeletion(tester, archives);
      expect(archives.where((archive) => archive.existsSync()), isEmpty, reason: 'consumed archives are deleted');
      await settle(tester);
    });

    testWidgets("asks about an archive of several folders on its own, and Don't install leaves only it out",
        (tester) async {
      final pack = zip('Ellen pack.zip', {'Ellen one/x.ini': ini, 'Ellen two/x.ini': ini});
      final single = zip('Ellen maid.zip', {'Ellen maid/x.ini': ini});
      await paste(tester, [pack.path, single.path]);
      await waitFor(tester, pickWhat);
      expect(find.text('Ellen one/'), findsOneWidget);
      expect(find.text('Ellen maid/'), findsNothing, reason: "the other archive is not part of this one's question");
      await tester.tap(find.text("Don't install"));
      await tester.pump();

      await waitFor(tester, confirm);
      expect(reviewRows, findsOneWidget);
      await importAndWait(tester, ['Ellen maid']);
      expect(library(), ['Ellen maid']);
      await waitForDeletion(tester, [single]);
      expect(single.existsSync(), isFalse);
      expect(pack.existsSync(), isTrue, reason: 'an archive left out is not deleted');
      await settle(tester);
    });

    testWidgets('and archives picked with Add mod go through the same review', (tester) async {
      final maid = zip('Ellen maid.zip', {'Ellen maid/x.ini': ini});
      final suit = zip('Ellen suit.zip', {'Ellen suit/x.ini': ini});
      FilePickerPlatform.instance = FakeFilePicker([maid.path, suit.path]);
      await pumpModsScreen(tester, temp, const []);
      await tester.runAsync(() => tester.tap(find.text('Add mod')));

      await waitFor(tester, confirm);
      expect(reviewRows, findsNWidgets(2));
      await importAndWait(tester, ['Ellen maid', 'Ellen suit']);
      expect(library(), ['Ellen maid', 'Ellen suit']);
      await settle(tester);
    });

    testWidgets("closing an archive's folders window ends the whole drop", (tester) async {
      final pack = zip('Ellen pack.zip', {'Ellen one/x.ini': ini, 'Ellen two/x.ini': ini});
      final single = zip('Ellen maid.zip', {'Ellen maid/x.ini': ini});
      await paste(tester, [pack.path, single.path]);
      await waitFor(tester, pickWhat);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await waitFor(tester, confirm);

      expect(confirm, findsNothing);
      expect(library(), isEmpty);
      expect(pack.existsSync() && single.existsSync(), isTrue);
      await settle(tester);
    });

    testWidgets("One mod for one archive makes it one mod, and the drop's other archives still install", (tester) async {
      final pack = zip('Ellen pack.zip', {'Ellen one/x.ini': ini, 'Ellen two/x.ini': ini});
      final single = zip('Ellen maid.zip', {'Ellen maid/x.ini': ini});
      await paste(tester, [pack.path, single.path]);
      await waitFor(tester, pickWhat);
      await tester.tap(find.text('Ellen one/'));
      await tester.tap(find.text('Ellen two/'));
      await tester.tap(find.text('One mod'));
      await tester.pump();
      await tester.tap(find.text('Install 1 mod'));
      await tester.pump();

      await waitFor(tester, confirm);
      expect(reviewRows, findsNWidgets(2));
      await importAndWait(tester, ['Ellen pack', 'Ellen maid']);
      expect(library(), ['Ellen maid', 'Ellen pack']);
      expect(temp.read('Ellen pack', 'Ellen one/x.ini'), ini);
      expect(temp.read('Ellen pack', 'Ellen two/x.ini'), ini);
      await settle(tester);
    });

    Map<String, dynamic> sidecar(String mod) =>
        jsonDecode(temp.read(mod, '.zenith/metadata.json')!) as Map<String, dynamic>;

    final nameFields = find.descendant(of: find.byType(FoldersModal), matching: find.byType(TextField));

    Future<void> pickInWindow(WidgetTester tester, Finder pill, String search) async {
      await tester.tap(pill);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, search);
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    testWidgets("the folders window's names and characters are what the review starts on", (tester) async {
      final pack = zip('Pack.zip', {'Ellen one/x.ini': ini, 'Miyabi two/x.ini': ini});
      await paste(tester, [pack.path]);
      await waitFor(tester, pickWhat);
      await tester.tap(find.text('Ellen one/'));
      await tester.tap(find.text('Miyabi two/'));
      await tester.pump();
      // A name with no character in it: the Ellen Joe the window showed has to travel with it.
      final miyabiRow = find.ancestor(of: find.widgetWithText(TextField, 'Miyabi two'), matching: find.byType(Row)).first;
      await pickInWindow(tester, find.descendant(of: miyabiRow, matching: find.byType(CharacterPick)), 'Nicole');
      await tester.enterText(find.widgetWithText(TextField, 'Ellen one'), 'Hood up');
      await tester.pump();
      await tester.tap(find.text('Install 2 mods'));
      await tester.pump();

      await waitFor(tester, confirm);
      await importAndWait(tester, ['Hood up', 'Miyabi two']);
      expect(library(), ['Hood up', 'Miyabi two']);
      expect(sidecar('Hood up')['character_id'], 'ellen');
      expect(sidecar('Miyabi two')['character_id'], 'nicole');
      expect(temp.read('Hood up', 'x.ini'), ini);
      await settle(tester);
    });

    testWidgets("a member picked in the folders window reaches the mod, and one nobody said is still asked", (tester) async {
      final pack = zip('Pack.zip', {'Sunbringer outfit/x.ini': ini, 'Ellen one/x.ini': ini});
      await paste(tester, [pack.path]);
      await waitFor(tester, pickWhat);
      await tester.tap(find.text('Sunbringer outfit/'));
      await tester.tap(find.text('Ellen one/'));
      await tester.pump();

      final window = find.byType(FoldersModal);
      expect(find.descendant(of: window, matching: find.text('Sunbringer')), findsOneWidget);
      expect(find.descendant(of: window, matching: find.text('Sunbringer · all three')), findsNothing);
      final row = find.ancestor(of: find.widgetWithText(TextField, 'Sunbringer outfit'), matching: find.byType(Row)).first;
      await tester.tap(find.descendant(of: row, matching: find.byType(CharacterPick)));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(InstallMembersStep), matching: find.text('Dracaene')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Install 2 mods'));
      await tester.pump();

      await waitFor(tester, confirm);
      await importAndWait(tester, ['Sunbringer outfit', 'Ellen one']);
      expect(sidecar('Sunbringer outfit')['character_member'], 'dracaene');
      await settle(tester);
    });

    testWidgets("One mod takes the folders window's name and character", (tester) async {
      final pack = zip('Pack.zip', {'Ellen one/x.ini': ini, 'Ellen two/x.ini': ini});
      await paste(tester, [pack.path]);
      await waitFor(tester, pickWhat);
      await tester.tap(find.text('Ellen one/'));
      await tester.tap(find.text('Ellen two/'));
      await tester.tap(find.text('One mod'));
      await tester.pump();
      await tester.enterText(nameFields, 'Both');
      await pickInWindow(tester, find.byType(CharacterPick), 'Nicole');
      await tester.tap(find.text('Install 1 mod'));
      await tester.pump();

      await waitFor(tester, confirm);
      await importAndWait(tester, ['Both']);
      expect(library(), ['Both']);
      expect(sidecar('Both')['character_id'], 'nicole');
      await settle(tester);
    });

    testWidgets('Separate mods for one archive installs the folders ticked beside the rest', (tester) async {
      final pack = zip('Ellen pack.zip', {'Ellen one/x.ini': ini, 'Ellen two/x.ini': ini, 'Ellen three/x.ini': ini});
      final single = zip('Ellen maid.zip', {'Ellen maid/x.ini': ini});
      await paste(tester, [pack.path, single.path]);
      await waitFor(tester, pickWhat);
      await tester.tap(find.text('Ellen one/'));
      await tester.tap(find.text('Ellen two/'));
      await tester.pump();
      await tester.tap(find.text('Install 2 mods'));
      await tester.pump();

      await waitFor(tester, confirm);
      expect(reviewRows, findsNWidgets(3));
      await importAndWait(tester, ['Ellen one', 'Ellen two', 'Ellen maid']);
      expect(library(), ['Ellen maid', 'Ellen one', 'Ellen two']);
      await settle(tester);
    });

    testWidgets("keeps an archive on disk when its copy failed, while the drop's other mods install", (tester) async {
      final service = _RefusingCombined(temp)..install();
      final pack = zip('Ellen pack.zip', {'Ellen one/x.ini': ini, 'Ellen two/x.ini': ini});
      final single = zip('Ellen maid.zip', {'Ellen maid/x.ini': ini});
      await paste(tester, [pack.path, single.path], services: service.overrides);
      await waitFor(tester, pickWhat);
      await tester.tap(find.text('Ellen one/'));
      await tester.tap(find.text('Ellen two/'));
      await tester.tap(find.text('One mod'));
      await tester.pump();
      await tester.tap(find.text('Install 1 mod'));
      await tester.pump();

      await waitFor(tester, confirm);
      await importAndWait(tester, ['Ellen maid']);
      await waitForDeletion(tester, [single]);
      expect(library(), ['Ellen maid']);
      expect(single.existsSync(), isFalse);
      expect(pack.existsSync(), isTrue, reason: 'nothing of it was installed');
      await settle(tester);
    });

    testWidgets('records only mods of one archive as coming out of one archive', (tester) async {
      final pack = zip('Ellen pack.zip', {'Ellen one/x.ini': ini, 'Ellen two/x.ini': ini});
      final maid = zip('Ellen maid.zip', {'Ellen maid/x.ini': ini});
      final suit = zip('Ellen suit.zip', {'Ellen suit/x.ini': ini});
      await paste(tester, [pack.path, maid.path, suit.path]);
      await waitFor(tester, pickWhat);
      await tester.tap(find.text('Ellen one/'));
      await tester.tap(find.text('Ellen two/'));
      await tester.pump();
      await tester.tap(find.text('Install 2 mods'));
      await tester.pump();

      await waitFor(tester, confirm);
      await importAndWait(tester, ['Ellen one', 'Ellen two', 'Ellen maid', 'Ellen suit']);
      await waitForDeletion(tester, [pack, maid, suit]);
      String? group(String mod) => temp.originOf(mod)?.ingest?.siblingGroup;
      expect(group('Ellen one'), isNotNull);
      expect(group('Ellen one'), group('Ellen two'));
      expect(group('Ellen maid'), isNull, reason: 'the only mod of its archive');
      expect(group('Ellen suit'), isNull);
      await settle(tester);
    });

    testWidgets('of variants all ticked with One mod installs their whole folder, loose files included', (tester) async {
      final archive = zip('Ellen bikini.zip', {
        'Ellen bikini/White/x.ini': ini,
        'Ellen bikini/Black/x.ini': ini,
        'Ellen bikini/preview.png': 'png',
        'Ellen bikini/Shared/body.dds': 'dds',
      });
      await paste(tester, [archive.path]);
      await waitFor(tester, pickWhat);
      await tester.tap(find.text('White/'));
      await tester.tap(find.text('Black/'));
      await tester.tap(find.text('One mod'));
      await tester.pump();
      await tester.enterText(find.widgetWithText(TextField, 'Ellen bikini'), 'Nicole beach');
      await tester.pump();
      await tester.tap(find.text('Install 1 mod'));
      await tester.pump();

      await waitFor(tester, confirm);
      expect(reviewRows, findsOneWidget);
      await importAndWait(tester, ['Nicole beach']);
      await waitForDeletion(tester, [archive]);
      expect(library(), ['Nicole beach'], reason: 'named as One mod named it');
      expect(sidecar('Nicole beach')['character_id'], 'ellen', reason: 'the character the window showed');
      expect(temp.read('Nicole beach', 'White/x.ini'), ini);
      expect(temp.read('Nicole beach', 'Black/x.ini'), ini);
      expect(temp.read('Nicole beach', 'preview.png'), 'png');
      expect(temp.read('Nicole beach', 'Shared/body.dds'), 'dds');
      await settle(tester);
    });

    testWidgets('of variants partly ticked with One mod puts only the ticked ones together', (tester) async {
      final archive = zip('Ellen bikini.zip', {
        'Ellen bikini/White/x.ini': ini,
        'Ellen bikini/Black/x.ini': ini,
        'Ellen bikini/Red/x.ini': ini,
      });
      await paste(tester, [archive.path]);
      await waitFor(tester, pickWhat);
      await tester.tap(find.text('White/'));
      await tester.tap(find.text('Black/'));
      await tester.tap(find.text('One mod'));
      await tester.pump();
      await tester.tap(find.text('Install 1 mod'));
      await tester.pump();

      await waitFor(tester, confirm);
      await importAndWait(tester, ['Ellen bikini']);
      await waitForDeletion(tester, [archive]);
      expect(temp.read('Ellen bikini', 'White/x.ini'), ini);
      expect(temp.read('Ellen bikini', 'Black/x.ini'), ini);
      expect(temp.modFolder('Ellen bikini').listSync().map((e) => p.basename(e.path)), isNot(contains('Red')));
      await settle(tester);
    });

    testWidgets('of an archive whose one folder holds variants offers them', (tester) async {
      zip('Ellen bikini.zip', {'Ellen bikini/White/x.ini': ini, 'Ellen bikini/Black/x.ini': ini});
      await paste(tester, [p.join(temp.root.path, 'drop', 'Ellen bikini.zip')]);
      await waitFor(tester, pickWhat);
      expect(find.text('White/'), findsOneWidget);
      expect(find.text('Black/'), findsOneWidget);
      await tester.tap(find.text('White/'));
      await tester.tap(find.text('Black/'));
      await tester.pump();
      await tester.tap(find.text('Install 2 mods'));
      await tester.pump();

      await waitFor(tester, confirm);
      expect(reviewRows, findsNWidgets(2));
      await importAndWait(tester, ['White', 'Black']);
      expect(library(), ['Black', 'White']);
      await settle(tester);
    });

    testWidgets('of a folder that holds variants offers them', (tester) async {
      final pack = folder('Ellen bikini', {'White/x.ini': ini, 'Black/x.ini': ini});
      await paste(tester, [pack.path]);
      await waitFor(tester, pickWhat);
      expect(find.text('White/'), findsOneWidget);
      expect(find.text('Black/'), findsOneWidget);
      await tester.tap(find.text("Don't install"));
      await tester.pump();
      await waitFor(tester, confirm);
      expect(confirm, findsNothing);
      expect(library(), isEmpty);
      await settle(tester);
    });
  });
}

/// The library's real service, except that a combined mod's copy is refused, as a full disk does.
class _RefusingCombined extends RecordingService {
  _RefusingCombined(super.temp);

  @override
  Future<ImportResult> importCombinedMod(
    List<String> folderPaths,
    String modName, {
    String? detectionHint,
    ModOriginSeed? origin,
    String? knownCharacter,
    String? knownMember,
  }) async => const ImportResult.failed(ImportFailure.copyFailed);
}
