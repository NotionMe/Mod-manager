import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/l10n/app_localizations.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/screens/dialogs/import_selection_dialog.dart';
import 'package:mod_manager_flutter/screens/dialogs/patch_install_flow.dart';
import 'package:mod_manager_flutter/screens/dialogs/patch_install_prompt.dart';
import 'package:mod_manager_flutter/services/folder_contents.dart';
import 'package:mod_manager_flutter/services/patch_refusal.dart';
import 'package:mod_manager_flutter/utils/notifications.dart';
import 'package:path/path.dart' as p;

import 'support/localized_harness.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// **No install falls back to a folder of the patch alone** (`docs/origin-tracking.md` §10): an answer that can't be
/// carried out is asked again with its reason, and a patch nobody could be asked about is left out.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations loc;
  setUpAll(() async {
    loc = AppLocalizations(const Locale('en'));
    await loc.load();
  });

  group('patchRefusalFor', () {
    const patch = FolderContents(files: {'body.dds'});

    test('a folder that is not there is gone', () {
      expect(patchRefusalFor(incoming: patch, existing: null), PatchRefusal.goneMod);
    });

    test('a folder none of whose files the patch has is the wrong mod', () {
      expect(patchRefusalFor(incoming: patch, existing: const FolderContents(files: {'hair.dds'})), PatchRefusal.wrongMod);
    });

    test('a folder holding the file twice was merged by hand', () {
      expect(
        patchRefusalFor(incoming: patch, existing: const FolderContents(files: {'sfw/body.dds', 'nsfw/body.dds'})),
        PatchRefusal.brokenMod,
      );
    });

    test('a folder holding the file once takes it', () {
      expect(patchRefusalFor(incoming: patch, existing: const FolderContents(files: {'tex/body.dds', 'mod.ini'})), isNull);
    });

    test('the check hands back the placement it resolved when it passes, and none when it refuses', () {
      // The finish writes with this placement, so it is the one the check judged, not a second resolve.
      final passed = checkPatchPlacement(incoming: patch, existing: const FolderContents(files: {'tex/body.dds'}));
      expect(passed.refusal, isNull);
      expect(passed.placement?.mapping, {'body.dds': 'tex/body.dds'});

      final refused = checkPatchPlacement(incoming: patch, existing: const FolderContents(files: {'hair.dds'}));
      expect(refused.refusal, PatchRefusal.wrongMod);
      expect(refused.placement, isNull);
    });
  });

  group('the drop asks until its answer can be carried out', () {
    late TempLibrary temp;
    late String modsPath;

    const patchIni = '[TextureOverrideBody]\nps-t0 = R\n\n[R]\nfilename = Body.dds\n';
    const modIni = '[TextureOverrideBody]\nhash = 1\n';

    String folderOf(String root, String name, Map<String, String> files) {
      for (final entry in files.entries) {
        File(p.join(root, name, entry.key))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(entry.value);
      }
      return p.join(root, name);
    }

    /// A drop of a patch and an ordinary mod, and a library with a mod the patch can't go into and one it can.
    late String patchFolder;
    late String modFolder;
    setUp(() async {
      // A real library, since the window's list is read from it when the window opens.
      temp = await TempLibrary.create(prefix: 'zzz_patch_refusal_');
      modsPath = temp.mods.path;
      folderOf(modsPath, 'Ellen Hair', {'hair.ini': modIni, 'Hair.dds': 'hair'});
      folderOf(modsPath, 'Ellen Maid', {'fix.ini': modIni, 'Body.dds': 'maid'});
      patchFolder = folderOf(p.join(temp.root.path, 'drop'), 'Ellen Fix', {'fix.ini': patchIni});
      modFolder = folderOf(p.join(temp.root.path, 'drop'), 'Ellen Hat', {'hat.ini': modIni});
    });

    ImportPlan plan({bool combine = false}) =>
        ImportPlan(folders: [patchFolder, modFolder], combine: combine, combinedName: 'Ellen Pack');

    /// Mounts a context and runs the decision from it; [unmount] takes the context away before it is called.
    Future<PatchInstallDecision?> decide(
      WidgetTester tester, {
      required PatchDestinationPrompt prompt,
      bool unmount = false,
      bool combine = false,
    }) async {
      late BuildContext context;
      await pumpLocalized(
        tester,
        Builder(builder: (c) {
          context = c;
          return const SizedBox.shrink();
        }),
        overrides: temp.overrides,
      );
      if (unmount) await tester.pumpWidget(const SizedBox.shrink());
      PatchInstallDecision? decision;
      await tester.runAsync(() async {
        decision = await decidePatchInstall(
          context,
          plan: plan(combine: combine),
          folders: [patchFolder, modFolder],
          modsPath: modsPath,
          prompt: prompt,
        );
      });
      return decision;
    }

    testWidgets('only the patch made with One mod loses "Add it to a mod you already have"; another patch keeps it',
        (tester) async {
      final drop = p.join(temp.root.path, 'drop');
      final packFolders = [
        folderOf(drop, 'Pack body', {'fix.ini': patchIni}),
        folderOf(drop, 'Pack legs', {'legs.ini': patchIni}),
      ];
      late BuildContext context;
      await pumpLocalized(
        tester,
        Builder(builder: (c) {
          context = c;
          return const SizedBox.shrink();
        }),
        overrides: temp.overrides,
      );
      final asked = <PatchInstallSubject>[];
      await tester.runAsync(() async {
        await decidePatchInstall(
          context,
          plan: plan(),
          mods: [
            ...plannedMods(ImportPlan(folders: [patchFolder], combine: false, combinedName: ''), [patchFolder]),
            ...plannedMods(ImportPlan(folders: packFolders, combine: true, combinedName: 'Ellen Pack'), packFolders),
          ],
          folders: [patchFolder],
          modsPath: modsPath,
          prompt: (context, {required List<PatchInstallSubject> subjects, required List<ModInfo> library, bool combined = false}) async {
            asked.addAll(subjects);
            return null;
          },
        );
      });

      final byName = {for (final subject in asked) subject.modName: subject};
      expect(byName.keys, unorderedEquals(['Ellen Fix', 'Ellen Pack']));
      expect(byName['Ellen Fix']!.combined, isFalse);
      expect(byName['Ellen Fix']!.check, isNotNull);
      expect(byName['Ellen Fix']!.destinations, isNotEmpty, reason: 'the library is ranked for the patch beside it');
      expect(byName['Ellen Pack']!.combined, isTrue);
      expect(byName['Ellen Pack']!.destinations, isEmpty);
    });

    testWidgets('a refused answer reopens the window on it with its reason, and the next answer is the decision',
        (tester) async {
      final asked = <List<PatchInstallSubject>>[];
      final decision = await decide(
        tester,
        prompt: (context, {required List<PatchInstallSubject> subjects, required List<ModInfo> library, bool combined = false}) async {
          asked.add(subjects);
          // A window that keeps reopening is the failure; it ends here rather than hanging the suite.
          if (asked.length > 2) return null;
          return {
            'Ellen Fix': asked.length == 1
                ? const InstallIntoMod(modId: 'Ellen Hair', modName: 'Ellen Hair')
                : const InstallIntoMod(modId: 'Ellen Maid', modName: 'Ellen Maid'),
          };
        },
      );

      expect(asked, hasLength(2), reason: 'Ellen Hair holds none of the files, so the window opens again');
      expect(asked.first.single.refused, isNull);
      final again = asked.last.single;
      expect(again.refused?.reason, PatchRefusal.wrongMod);
      expect(again.refused?.mod, 'Ellen Hair');
      expect((again.previous as InstallIntoMod?)?.modId, 'Ellen Hair');
      expect(decision!.refused, isEmpty, reason: 'what the drop carries out refuses nothing');
      expect(decision.writes.keys, ['Ellen Fix']);
      expect(decision.writes['Ellen Fix']!.into.modId, 'Ellen Maid');
      expect(Directory(p.join(modsPath, 'Ellen Fix')).existsSync(), isFalse, reason: 'nothing copied while it asks');
    });

    testWidgets("Don't install in the reopened window ends the drop", (tester) async {
      var calls = 0;
      final decision = await decide(
        tester,
        prompt: (context, {required List<PatchInstallSubject> subjects, required List<ModInfo> library, bool combined = false}) async =>
            ++calls == 1 ? {'Ellen Fix': const InstallIntoMod(modId: 'Gone', modName: 'Gone')} : null,
      );

      expect(calls, 2);
      expect(decision, isNull);
    });

    testWidgets('a context gone before the window leaves out every patch-shaped folder and keeps the rest',
        (tester) async {
      var asked = false;
      final decision = await decide(
        tester,
        unmount: true,
        prompt: (context, {required List<PatchInstallSubject> subjects, required List<ModInfo> library, bool combined = false}) async {
          asked = true;
          return null;
        },
      );

      expect(asked, isFalse);
      expect(decision, isNotNull, reason: 'unable to ask is not Don\'t install: the rest of the drop installs');
      expect(decision!.notAsked, ['Ellen Fix']);
      expect(decision.excludes(patchFolder), isTrue, reason: 'no folder of the patch alone');
      expect(decision.excludes(modFolder), isFalse);
    });

    testWidgets("the drop's import of a patch it could not ask about makes no folder of it, and its card names it",
        (tester) async {
      // The drop screen's own wiring after the answer: the screen can't be held mid-scan to unmount it there, so the
      // decision an unmounted context gives is put through the same step, then the same import.
      final decision = await decide(
        tester,
        unmount: true,
        prompt: (context, {required List<PatchInstallSubject> subjects, required List<ModInfo> library, bool combined = false}) async =>
            null,
      );
      final container = testContainer();
      addTearDown(container.dispose);
      final folders = [patchFolder, modFolder];

      leavePatchesOutOfDrop(loc, container.read(notificationsProvider.notifier), decision!, folders);
      await tester.runAsync(() => temp.service.importMods(folders));

      expect(Directory(p.join(modsPath, 'Ellen Hat')).existsSync(), isTrue, reason: 'the rest of the drop installs');
      expect(Directory(p.join(modsPath, 'Ellen Fix')).existsSync(), isFalse, reason: 'no folder of the patch alone');
      final card = container.read(notificationsProvider).single;
      expect(card.kind, NotificationKind.warning);
      expect(card.title, 'Not installed: 1 mod looks like a patch');
      expect(card.body, 'Ellen Fix. Drop it again to choose what it patches.');
    });

    testWidgets('a combined drop that could not ask leaves out every folder of the one mod', (tester) async {
      final decision = await decide(
        tester,
        unmount: true,
        combine: true,
        prompt: (context, {required List<PatchInstallSubject> subjects, required List<ModInfo> library, bool combined = false}) async =>
            null,
      );

      // One mod made of both folders, and an `.ini` asking for a file none of them has: a patch.
      expect(decision!.notAsked, ['Ellen Pack']);
      expect(decision.excludes(patchFolder), isTrue);
      expect(decision.excludes(modFolder), isTrue);
    });
  });
}
