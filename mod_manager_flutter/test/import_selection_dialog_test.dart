import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/mod_ingest.dart';
import 'package:mod_manager_flutter/models/mod_origin.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/screens/components/question_parts.dart';
import 'package:mod_manager_flutter/screens/components/character_pick.dart';
import 'package:mod_manager_flutter/screens/dialogs/folders_modal.dart';
import 'package:mod_manager_flutter/screens/dialogs/import_selection_dialog.dart';
import 'package:mod_manager_flutter/screens/dialogs/window_answer.dart';
import 'package:mod_manager_flutter/services/archive_folder_summary.dart';
import 'package:path/path.dart' as p;

import 'support/localized_harness.dart';

/// The folders window, "Pick what to install" (board `FoldersModal`), in its install and update contexts.
void main() {
  // Regression test for the single-folder aliasing bug: resolveImportSelection
  // must return a fresh list, not the caller's own. Both call sites do
  // `folderPaths..clear()..addAll(plan.folders)`; if plan.folders aliased the
  // argument, that cleared the list and dropped the only folder — surfacing as
  // a false "Mods already exist or an error occurred" with nothing installed.
  testWidgets('single-folder plan does not alias the input list', (tester) async {
    ImportPlan? plan;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return TextButton(
              onPressed: () async {
                final folders = ['/tmp/extract/Grace-HazekerRedux'];
                plan = (await resolveImportSelection(
                  context,
                  folders,
                  defaultCombinedName: 'Grace-HazekerRedux',
                ))
                    ?.given;
                // Emulate the caller: mutate the ORIGINAL list.
                folders
                  ..clear()
                  ..addAll(plan!.folders);
              },
              child: const Text('go'),
            );
          },
        ),
      ),
    );

    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();

    expect(plan, isNotNull);
    expect(plan!.combine, isFalse);
    expect(plan!.folders, ['/tmp/extract/Grace-HazekerRedux']);
  });

  const hood = ImportFolderChoice(path: '/x/Shark Hoodie (Hood up)', name: 'Shark Hoodie (Hood up)');
  const down = ImportFolderChoice(path: '/x/Shark Hoodie (Hood down)', name: 'Shark Hoodie (Hood down)');
  const previews = ImportFolderChoice(path: '/x/Previews', name: 'Previews');
  final summaries = {
    previews.path: const FolderSummary(path: '/x/Previews', files: 12, images: 12, bytes: 8 * 1024 * 1024),
    hood.path: const FolderSummary(
        path: '/x/Shark Hoodie (Hood up)', files: 42, images: 0, bytes: 142 * 1024 * 1024, firstIni: 'SharkHoodie.ini'),
    down.path: const FolderSummary(
        path: '/x/Shark Hoodie (Hood down)', files: 40, images: 0, bytes: 139 * 1024 * 1024, firstIni: 'SharkHoodie.ini'),
  };

  Future<List<WindowAnswer<ImportPlan>?>> open(
    WidgetTester tester,
    FoldersContext question,
    List<ImportFolderChoice> choices, {
    Size surfaceSize = const Size(1440, 900),
    Locale locale = const Locale('en'),
  }) async {
    final answers = <WindowAnswer<ImportPlan>?>[];
    await pumpLocalized(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async =>
              answers.add(await showFoldersModal(context, question: question, choices: choices, summaries: summaries)),
          child: const Text('open'),
        ),
      ),
      surfaceSize: surfaceSize,
      locale: locale,
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expectBuilt(FoldersModal);
    return answers;
  }

  bool ticked(WidgetTester tester, String folder) => tester
      .widget<ChoiceCheck>(find.descendant(of: find.widgetWithText(InkWell, '$folder/'), matching: find.byType(ChoiceCheck)))
      .ticked;

  FilledButton primary(WidgetTester tester) => tester.widget<FilledButton>(find.byType(FilledButton));

  List<String> typed(WidgetTester tester) =>
      [for (final field in tester.widgetList<TextField>(find.byType(TextField))) field.controller!.text];

  List<CharacterPick> picks(WidgetTester tester) => tester.widgetList<CharacterPick>(find.byType(CharacterPick)).toList();

  group('install', () {
    const install = FoldersInstall(archiveName: 'SharkHoodie_Pack.zip', defaultCombinedName: 'SharkHoodie_Pack');
    final filed = FoldersInstall(
      archiveName: 'SharkHoodie_Pack.zip',
      defaultCombinedName: 'SharkHoodie_Pack',
      filingOf: (_) => (character: 'ellen', member: null, memberOpen: false),
      takenNames: const {'taken mod'},
    );

    testWidgets('nothing is ticked, each folder says what it holds, and previews are hinted', (tester) async {
      await open(tester, install, [previews, hood, down]);

      expect(find.text('Pick what to install'), findsOneWidget);
      for (final folder in ['Previews', 'Shark Hoodie (Hood up)', 'Shark Hoodie (Hood down)']) {
        expect(ticked(tester, folder), isFalse, reason: 'nothing is ticked for you');
      }
      expect(find.text('12 images, no .ini'), findsOneWidget);
      expect(find.text('SharkHoodie.ini and 41 files'), findsOneWidget);
      expect(find.text('Looks like preview images'), findsOneWidget);
      expect(find.text('Tick at least one folder'), findsOneWidget);
      expect(primary(tester).onPressed, isNull);
      expect(find.text('Install'), findsOneWidget);
    });

    testWidgets('separate mods count the folders ticked, and the pick is what was ticked', (tester) async {
      final answers = await open(tester, install, [previews, hood, down]);
      await tester.tap(find.text('Shark Hoodie (Hood up)/'));
      await tester.tap(find.text('Shark Hoodie (Hood down)/'));
      await tester.pump();

      expect(find.text('2 folders, 2 mods'), findsOneWidget);
      await tester.tap(find.text('Install 2 mods'));
      await tester.pumpAndSettle();

      expect(answers.single!.given!.folders, [hood.path, down.path]);
      expect(answers.single!.given!.combine, isFalse);
    });

    testWidgets('One mod makes one, under the name given', (tester) async {
      final answers = await open(tester, install, [previews, hood, down]);
      await tester.tap(find.text('Shark Hoodie (Hood up)/'));
      await tester.tap(find.text('Shark Hoodie (Hood down)/'));
      await tester.tap(find.text('One mod'));
      await tester.pump();

      expect(find.text('2 folders, 1 mod'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Shark Hoodie');
      await tester.pump();
      await tester.tap(find.text('Install 1 mod'));
      await tester.pumpAndSettle();

      expect(answers.single!.given!.combine, isTrue);
      expect(answers.single!.given!.combinedName, 'Shark Hoodie');
    });

    testWidgets("One mod under a name a mod can't have is refused, and separate mods don't mind it", (tester) async {
      await open(tester, install, [previews, hood, down]);
      await tester.tap(find.text('Shark Hoodie (Hood up)/'));
      await tester.tap(find.text('One mod'));
      await tester.pump();

      for (final (name, reason) in [('../x', 'Name contains invalid characters'), ('CON', "Windows can't use this name: it ends in a dot, or is a word it keeps for itself, such as CON")]) {
        await tester.enterText(find.byType(TextField), name);
        await tester.pump();
        expect(find.text(reason), findsOneWidget, reason: name);
        expect(primary(tester).onPressed, isNull, reason: name);
      }

      await tester.tap(find.text('Separate mods'));
      await tester.pump();
      expect(primary(tester).onPressed, isNotNull);
    });

    testWidgets('each ticked folder gets a name and a character, starting on what the folder says', (tester) async {
      final answers = await open(tester, filed, [previews, hood, down]);
      expect(find.byType(TextField), findsNothing, reason: 'nothing is ticked yet');
      await tester.tap(find.text('Shark Hoodie (Hood up)/'));
      await tester.tap(find.text('Shark Hoodie (Hood down)/'));
      await tester.pump();

      expect(find.text('NAMES'), findsOneWidget);
      expect(typed(tester), ['Shark Hoodie (Hood up)', 'Shark Hoodie (Hood down)']);
      expect([for (final pick in picks(tester)) pick.groupId], ['ellen', 'ellen']);

      await tester.enterText(find.byType(TextField).first, '  Hood up  ');
      await tester.pump();
      await tester.tap(find.text('Install 2 mods'));
      await tester.pumpAndSettle();

      expect([for (final mod in answers.single!.given!.mods) (mod.name, mod.character, mod.picked)], [
        ('Hood up', 'ellen', false),
        ('Shark Hoodie (Hood down)', 'ellen', false),
      ]);
    });

    testWidgets('One mod gets one name and one character', (tester) async {
      final answers = await open(tester, filed, [hood, down]);
      await tester.tap(find.text('Shark Hoodie (Hood up)/'));
      await tester.tap(find.text('One mod'));
      await tester.pump();

      expect(find.text('NAME'), findsOneWidget);
      expect(typed(tester), ['SharkHoodie_Pack']);
      expect(picks(tester).single.groupId, 'ellen');
      await tester.enterText(find.byType(TextField), 'Shark Hoodie');
      await tester.pump();
      await tester.tap(find.text('Install 1 mod'));
      await tester.pumpAndSettle();

      expect(answers.single!.given!.combinedName, 'Shark Hoodie');
      expect(answers.single!.given!.mods.single.name, 'Shark Hoodie');
    });

    testWidgets("an agent with members whose member isn't known yet is named alone", (tester) async {
      await open(
        tester,
        FoldersInstall(
          defaultCombinedName: 'Pack',
          filingOf: (folder) => (character: 'sunbringer', member: null, memberOpen: folder == hood.path),
        ),
        [hood, down],
      );
      await tester.tap(find.text('Shark Hoodie (Hood up)/'));
      await tester.tap(find.text('Shark Hoodie (Hood down)/'));
      await tester.pump();

      expect(find.text('Sunbringer'), findsOneWidget);
      expect(find.text('Sunbringer · all three'), findsOneWidget);
    });

    testWidgets('a character chosen in the window is marked as chosen', (tester) async {
      final answers = await open(tester, filed, [hood]);
      await tester.tap(find.text('Shark Hoodie (Hood up)/'));
      await tester.pump();
      await tester.tap(find.byType(CharacterPick));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Miyabi');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Install 1 mod'));
      await tester.pumpAndSettle();

      expect((answers.single!.given!.mods.single.character, answers.single!.given!.mods.single.picked), ('miyabi', true));
    });

    testWidgets("an empty, refused or repeated name, or one typed that the library has, holds Install back",
        (tester) async {
      await open(tester, filed, [hood, down]);
      await tester.tap(find.text('Shark Hoodie (Hood up)/'));
      await tester.tap(find.text('Shark Hoodie (Hood down)/'));
      await tester.pump();

      for (final (name, reason) in [
        ('', 'Give the mod a name.'),
        ('a/b', 'Name contains invalid characters'),
        ('shark hoodie (hood DOWN)', 'Two of these have the same name.'),
        ('taken MOD', 'You already have a mod with this name.'),
      ]) {
        await tester.enterText(find.byType(TextField).first, name);
        await tester.pump();
        expect(find.text(reason), findsAtLeastNWidgets(1), reason: name);
        expect(primary(tester).onPressed, isNull, reason: name);
      }
      await tester.enterText(find.byType(TextField).first, 'Fine');
      await tester.pump();
      expect(primary(tester).onPressed, isNotNull);
    });

    testWidgets("a folder's own name that the library has is left for the install to report", (tester) async {
      await open(
        tester,
        const FoldersInstall(defaultCombinedName: 'Pack', takenNames: {'shark hoodie (hood up)'}),
        [hood, down],
      );
      await tester.tap(find.text('Shark Hoodie (Hood up)/'));
      await tester.pump();

      expect(find.text('You already have a mod with this name.'), findsNothing);
      expect(primary(tester).onPressed, isNotNull);
    });

    testWidgets('names typed are kept while a folder is unticked and ticked again', (tester) async {
      await open(tester, filed, [hood, down]);
      await tester.tap(find.text('Shark Hoodie (Hood up)/'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'Hood up');
      await tester.tap(find.text('Shark Hoodie (Hood up)/'));
      await tester.pump();
      await tester.tap(find.text('Shark Hoodie (Hood up)/'));
      await tester.pump();

      expect(typed(tester), ['Hood up']);
    });

    testWidgets("Don't install is an answer, and closing the window is none", (tester) async {
      final answers = await open(tester, install, [hood, down]);
      await tester.tap(find.text("Don't install"));
      await tester.pumpAndSettle();
      expect(answers.single!.declined, isTrue);

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(answers.last, isNull);
    });

    testWidgets('Ukrainian counts take their own forms', (tester) async {
      await open(tester, install, [previews, hood, down], locale: const Locale('uk'));
      await tester.tap(find.text('Shark Hoodie (Hood up)/'));
      await tester.tap(find.text('Shark Hoodie (Hood down)/'));
      await tester.pump();
      expect(find.text('2 теки, 2 моди'), findsOneWidget);
      expect(find.text('Встановити 2 моди'), findsOneWidget);
    });

    testWidgets('fits the narrowest window', (tester) async {
      await open(tester, install, [previews, hood, down], surfaceSize: const Size(480, 900));
      await tester.tap(find.text('Shark Hoodie (Hood up)/'));
      await tester.pump();
      expectBuilt(CharacterPick);
      expect(tester.takeException(), isNull);
    });
  });

  group('update', () {
    final pastel = ModInfo(
      id: 'PastelBurnice',
      name: 'Pastel Burnice',
      characterId: 'burnice',
      isActive: true,
      origin: const ModOrigin(provenance: OriginProvenance.downloaded, ingest: ModIngest(folders: ['PastelBurnice'])),
    );
    const same = ImportFolderChoice(path: '/x/PastelBurnice', name: 'PastelBurnice');
    const noJacket =
        ImportFolderChoice(path: '/x/PastelBurnice_NoJacket', name: 'PastelBurnice_NoJacket');
    final question = FoldersUpdate(
      archiveName: 'PastelBurnice_NoJacket.zip',
      mod: pastel,
      current: const FolderSummary(
          path: '/lib/PastelBurnice', files: 39, images: 0, bytes: 114 * 1024 * 1024, firstIni: 'PastelBurnice.ini'),
      heldFileDate: DateTime(2026, 7, 15),
    );

    testWidgets('what the mod has now, the folders with their hints and nothing ticked, and no name or separate mods',
        (tester) async {
      await open(tester, question, [same, noJacket]);

      expect(find.text('YOU HAVE NOW'), findsOneWidget);
      expect(find.text('PastelBurnice.ini and 38 files · from the 2026-07-15 file'), findsOneWidget);
      expect(find.text('Same name as your folder'), findsOneWidget);
      expect(find.text('Named like the file'), findsOneWidget);
      expect(ticked(tester, 'PastelBurnice'), isFalse, reason: 'a guess never ticks');
      expect(ticked(tester, 'PastelBurnice_NoJacket'), isFalse);
      expect(find.text('One mod'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.textContaining('It keeps its name, its character and whether'), findsOneWidget);
      expect(find.text('Tick the folder that replaces it'), findsOneWidget);
      expect(primary(tester).onPressed, isNull);
      expect(find.text('Update Pastel Burnice'), findsOneWidget, reason: 'the button names the mod');
    });

    testWidgets('one folder replaces the mod, two go into it together, and the pick is the ticked ones', (tester) async {
      final answers = await open(tester, question, [same, noJacket]);
      await tester.tap(find.text('PastelBurnice_NoJacket/'));
      await tester.pump();
      expect(find.text('1 folder replaces Pastel Burnice'), findsOneWidget);
      await tester.tap(find.text('PastelBurnice/').last);
      await tester.pump();
      expect(find.text('2 folders go into Pastel Burnice together'), findsOneWidget);
      await tester.tap(find.text('PastelBurnice/').last);
      await tester.pump();

      await tester.tap(find.text('Update Pastel Burnice'));
      await tester.pumpAndSettle();
      expect(answers.single!.given!.folders, [noJacket.path]);
      expect(answers.single!.given!.combine, isFalse);
    });

    testWidgets('Skip this update is an answer, and closing the window is none', (tester) async {
      final answers = await open(tester, question, [same, noJacket]);
      await tester.tap(find.text('Skip this update'));
      await tester.pumpAndSettle();
      expect(answers.single!.declined, isTrue);
    });

    testWidgets('fits the narrowest window', (tester) async {
      await open(tester, question, [same, noJacket], surfaceSize: const Size(480, 900));
      expect(tester.takeException(), isNull);
    });
  });

  group('update of a patch', () {
    final pastel = ModInfo(id: 'PastelBurnice', name: 'Pastel Burnice', characterId: 'burnice', isActive: true);
    final question = FoldersUpdate(archiveName: 'Glow.zip', mod: pastel, patch: true);
    // Each holds an .ini, which for a mod's own folders is what lets several be ticked.
    final choices = [hood, down, previews];

    int picked(WidgetTester tester) =>
        tester.widgetList<ChoiceRadio>(find.byType(ChoiceRadio)).where((radio) => radio.selected).length;

    testWidgets('nothing is picked, only one folder can be, and it replaces the patch and not the mod', (tester) async {
      final answers = await open(tester, question, choices);
      expect(find.byType(ChoiceCheck), findsNothing);
      expect(find.byType(ChoiceRadio), findsNWidgets(3));
      expect(picked(tester), 0);
      expect(primary(tester).onPressed, isNull);
      expect(find.text('Pick the folder to use'), findsOneWidget);
      expect(find.textContaining('replaces what this patch put in Pastel Burnice'), findsOneWidget);
      expect(find.textContaining('replace what Pastel Burnice has now'), findsNothing);
      expect(find.textContaining('Pick the version you want'), findsNothing, reason: 'every folder has a round button');

      await tester.tap(find.text('${hood.name}/'));
      await tester.pump();
      await tester.tap(find.text('${down.name}/'));
      await tester.pump();
      expect(picked(tester), 1);
      expect(find.text('Updates the patch in Pastel Burnice'), findsOneWidget);

      await tester.tap(find.text('Update Pastel Burnice'));
      await tester.pumpAndSettle();
      expect(answers.single!.given!.folders, [down.path]);
    });

    testWidgets('fits the narrowest window, in Ukrainian too', (tester) async {
      for (final locale in [const Locale('en'), const Locale('uk')]) {
        await open(tester, question, choices, surfaceSize: const Size(480, 900), locale: locale);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('versions of one patch', () {
    FolderSummary folder(String name, Set<String> files, {String? ini}) =>
        FolderSummary(path: '/v/$name', files: files.length, images: 0, bytes: 1, firstIni: ini, assetNames: files);
    final sfw = folder('SFW', {'body.dds'});
    final nsfw = folder('NSFW', {'body.dds', 'legs.dds'});
    final extras = folder('Extras', {'hat.dds'});

    test('are folders without an .ini that share a file name', () {
      expect(patchVersionsOf([sfw, nsfw, extras]), {
        '/v/SFW': {'/v/NSFW'},
        '/v/NSFW': {'/v/SFW'},
      });
      expect(patchVersionsOf([sfw, nsfw, folder('Mod', {'mod.ini'}, ini: 'mod.ini')]), isEmpty,
          reason: "a mod's own folders can share names");
    });

    testWidgets('only one can be picked, beside a folder that is not one', (tester) async {
      final answers = <WindowAnswer<ImportPlan>?>[];
      await pumpLocalized(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => answers.add(await showFoldersModal(
              context,
              question: const FoldersInstall(archiveName: 'Patch.zip', defaultCombinedName: 'Patch'),
              choices: [for (final f in [sfw, nsfw, extras]) ImportFolderChoice(path: f.path, name: f.name)],
              summaries: {for (final f in [sfw, nsfw, extras]) f.path: f},
            )),
            child: const Text('open'),
          ),
        ),
        surfaceSize: const Size(1440, 900),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Pick the version you want'), findsOneWidget);
      expect(find.byType(ChoiceCheck), findsOneWidget, reason: 'the extras keep their checkbox');

      for (final name in ['SFW', 'Extras', 'NSFW']) {
        await tester.tap(find.text('$name/'));
        await tester.pump();
      }
      await tester.tap(find.text('One mod'));
      await tester.pump();
      await tester.tap(find.text('Install 1 mod'));
      await tester.pumpAndSettle();
      expect(answers.single!.given!.folders, [nsfw.path, extras.path]);
    });
  });

  test('a folder is summarised from what is in it', () {
    final root = Directory.systemTemp.createTempSync('zzz_folder_summary_');
    addTearDown(() => root.deleteSync(recursive: true));
    final mod = Directory(p.join(root.path, 'Mod'))..createSync();
    File(p.join(mod.path, 'b.ini')).writeAsStringSync('');
    File(p.join(mod.path, 'A.ini')).writeAsStringSync('');
    File(p.join(mod.path, 'Body.dds')).writeAsStringSync('12345');
    File(p.join(mod.path, 'Thumbs.db')).writeAsStringSync('');
    Directory(p.join(mod.path, '.zzz-mod-manager')).createSync();
    File(p.join(mod.path, '.zzz-mod-manager', 'meta.json')).writeAsStringSync('{}');
    final pics = Directory(p.join(root.path, 'Pics'))..createSync();
    File(p.join(pics.path, 'one.png')).writeAsStringSync('');
    File(p.join(pics.path, 'two.JPG')).writeAsStringSync('');
    final shaders = Directory(p.join(root.path, 'Shaders', 'ShaderFixes'))..createSync(recursive: true);
    File(p.join(shaders.path, 'x.txt')).writeAsStringSync('');

    final modSummary = summariseFolderSync(mod.path);
    expect(modSummary.files, 4, reason: "the app's own sidecar folder is not the mod's");
    expect(modSummary.firstIni, 'A.ini');
    expect(modSummary.bytes, 5);
    expect(modSummary.assetNames, {'body.dds'}, reason: 'a Thumbs.db in two folders makes them no versions of each other');
    expect(modSummary.looksLikePreviews, isFalse);
    expect(summariseFolderSync(pics.path).looksLikePreviews, isTrue);
    expect(summariseFolderSync(p.join(root.path, 'Shaders')).shaderOnly, isTrue);
    expect(namedLikeMod('pastelburnice', modId: 'PastelBurnice'), isTrue);
    expect(namedLikeArchive('PastelBurnice_NoJacket', 'PastelBurnice_NoJacket.zip'), isTrue);
  });

  /// Import moves shader files out of a folder of another name without asking,
  /// so the picker says which folder they came from.
  testWidgets("names the folder a choice's shader fixes came from", (tester) async {
    final root = Directory.systemTemp.createTempSync('zzz_import_picker_');
    addTearDown(() => root.deleteSync(recursive: true));
    final mover = Directory(p.join(root.path, 'CharacterMoverMod'))..createSync();
    File(p.join(mover.path, 'mover.ini')).writeAsStringSync('');
    Directory(p.join(mover.path, 'ShaderFixes')).createSync();
    final previewsDir = Directory(p.join(root.path, 'previews'))..createSync();

    await pumpLocalized(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => resolveImportSelection(
            context,
            [mover.path, previewsDir.path],
            defaultCombinedName: 'CharacterMoverMod',
            shaderSources: {mover.path: 'PUT THESE IN SHADERFIXES'},
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tapWithIo(tester, find.text('open'));
    expectBuilt(FoldersModal);

    final moverRow = find.widgetWithText(InkWell, 'CharacterMoverMod/');
    expect(
      find.descendant(of: moverRow, matching: find.text('mover.ini only · Shader fixes from “PUT THESE IN SHADERFIXES”')),
      findsOneWidget,
    );
  });
}
