import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/gamebanana/gamebanana.dart';
import 'package:zenith/models/install_result.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/screens/components/character_pick.dart';
import 'package:zenith/screens/dialogs/folders_modal.dart';
import 'package:zenith/screens/dialogs/import_selection_dialog.dart';
import 'package:zenith/screens/dialogs/install_archive_flow.dart';
import 'package:zenith/screens/dialogs/patch_install_prompt.dart';
import 'package:zenith/screens/dialogs/window_answer.dart';
import 'package:zenith/services/addons/addon_copies.dart' show addonFinderProvider;
import 'package:zenith/services/patch_refusal.dart';
import 'package:zenith/services/download/download_handle.dart';
import 'package:zenith/services/download/download_job.dart';
import 'package:zenith/services/download/download_request.dart';
import 'package:zenith/services/update_check.dart';
import 'package:zenith/utils/zzz_characters.dart' show unknownCharacterId;
import 'package:zenith/utils/state_providers.dart';
import 'package:path/path.dart' as p;

import 'support/addon_archives.dart';
import 'support/addon_record.dart';
import 'support/localized_harness.dart';
import 'support/temp_library.dart';

/// The install's questions over a real library in a temp directory and real archives: each one makes the install
/// wait without a window, and each answer lets the next run finish.
void main() {
  const page = GbMod(idRow: 700001, name: 'Ellen Swimsuit');

  /// A zip at [file] holding [entries], path to contents.
  File zipOf(File file, Map<String, String> entries) {
    final archive = Archive();
    for (final entry in entries.entries) {
      final bytes = entry.value.codeUnits;
      archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
    }
    return file..writeAsBytesSync(ZipEncoder().encode(archive));
  }

  const modIni = '[TextureOverrideBody]\nhash = 1\n';
  // An `.ini` loading a texture the folder does not hold: a patch for another mod.
  const patchIni = '[TextureOverrideBody]\nps-t0 = R\n\n[R]\nfilename = Body.dds\n';

  DownloadJob jobFor(
    File archive, {
    Object? prepared,
    InstallWait? wait,
    String? password,
    GbMod mod = page,
    GbFile? file,
  }) =>
      DownloadJob(
        seq: 1,
        request: DownloadRequest(url: Uri.parse('https://gamebanana.com/dl/700002')),
        intent: DownloadIntent.install,
        subject: 'Ellen Swimsuit',
        file: file ?? GbFile(idRow: 700002, file: p.basename(archive.path)),
        mod: mod,
        characterId: 'ellen',
        state: DownloadJobState.installing,
        result: DownloadResult(file: archive, totalBytes: 1, requestedName: p.basename(archive.path)),
        prepared: prepared,
        wait: wait,
        password: password,
      );

  late TempLibrary temp;
  late Directory downloads;
  late BuildContext context;
  late WidgetRef ref;

  Future<void> mount(WidgetTester tester, {List<Override> overrides = const []}) async {
    await tester.runAsync(() async {
      temp = await TempLibrary.create();
      downloads = Directory.systemTemp.createTempSync('zzz_questions_dl_');
      addTearDown(() => downloads.deleteSync(recursive: true));
    });
    await pumpLocalized(
      tester,
      Consumer(
        builder: (c, r, _) {
          context = c;
          ref = r;
          return const SizedBox.shrink();
        },
      ),
      overrides: [...temp.overrides, ...overrides],
    );
  }

  Future<InstallStep> run(WidgetTester tester, DownloadJob job) async {
    late InstallStep step;
    await tester.runAsync(() async => step = await runArchiveInstall(context, ref, job));
    return step;
  }

  testWidgets('several folders: the install waits with the unpacked folders, and the folder pick finishes it',
      (tester) async {
    await mount(tester);
    final archive = zipOf(File(p.join(downloads.path, 'Ellen Pack.zip')), {
      'Ellen A/a.ini': modIni,
      'Ellen B/b.ini': modIni,
    });

    final step = await run(tester, jobFor(archive));

    expect(step, isA<InstallWaits>());
    final waits = step as InstallWaits;
    expect(waits.wait.question, InstallQuestion.severalFolders);
    expect(waits.wait.folderCount, 2);
    expect(archive.existsSync(), isFalse, reason: 'unpacked, so the archive is spent');
    expect(waits.prepared.folders, hasLength(2));
    expect(waits.prepared.folders.every((f) => Directory(f).existsSync()), isTrue,
        reason: 'the waiting job keeps its unpacked folders');
    expect(temp.mods.listSync(), isEmpty, reason: 'nothing installed while it waits');

    // The answer the picker gives: one folder, on its own. No patch, so nothing else to ask.
    final chosen = waits.prepared.folders.firstWhere((f) => p.basename(f) == 'Ellen B');
    final answered = waits.prepared.copyWith(
      plan: ImportPlan(folders: [chosen], combine: false, combinedName: ''),
    );
    final done = await run(tester, jobFor(archive, prepared: answered));

    expect(done, isA<InstallEnds>());
    expect((done as InstallEnds).result.mods, ['Ellen B']);
    expect(Directory(p.join(temp.mods.path, 'Ellen B')).existsSync(), isTrue);
    expect(Directory(p.join(temp.mods.path, 'Ellen A')).existsSync(), isFalse);
    expect(Directory(waits.prepared.folders.first).parent.existsSync(), isFalse,
        reason: 'a finished install deletes its temp folder');
  });

  testWidgets('already installed: a second install of the same archive waits, and Install anyway answers it',
      (tester) async {
    await mount(tester);
    final first = zipOf(File(p.join(downloads.path, 'Ellen Swimsuit.zip')), {'Ellen Swimsuit/mod.ini': modIni});
    final bytes = first.readAsBytesSync();
    final installed = await run(tester, jobFor(first));
    expect((installed as InstallEnds).result.mods, ['Ellen Swimsuit']);

    final again = File(p.join(downloads.path, 'Ellen Swimsuit (2).zip'))..writeAsBytesSync(bytes);
    final step = await run(tester, jobFor(again));
    expect(step, isA<InstallWaits>());
    final waits = step as InstallWaits;
    expect(waits.wait.question, InstallQuestion.alreadyInstalled);
    expect(waits.wait.installedAs, ['Ellen Swimsuit']);

    // The row's Install anyway: no dialog, since one folder and no patch leave nothing else to ask.
    late InstallAnswer answer;
    await tester.runAsync(() async {
      answer = await answerInstallQuestion(context, ref, jobFor(again, prepared: waits.prepared, wait: waits.wait));
    });
    expect(answer, isA<AnswerGiven>());
    final prepared = (answer as AnswerGiven).prepared!;
    expect(prepared.duplicateAnswered, isTrue);
    expect(prepared.destinations, isEmpty);

    final done = await run(tester, jobFor(again, prepared: prepared));
    expect(done, isA<InstallEnds>(), reason: 'the answered question is not asked again');
    expect((done as InstallEnds).result.mods, ['Ellen Swimsuit (Ellen Swimsuit (2))'], reason: 'a second mod beside the first');
    expect(temp.has('Ellen Swimsuit', 'mod.ini'), isTrue);
  });

  group('a folder name the library has', () {
    /// Installs an archive of [entries] with [plan] made of its folders. [meanwhile] runs while the folders question waits.
    Future<InstallResult> install(
      WidgetTester tester,
      Map<String, String> entries,
      ImportPlan Function(List<String> folders) plan, {
      void Function()? meanwhile,
    }) async {
      final archive = zipOf(File(p.join(downloads.path, 'Ellen Pack.zip')), entries);
      const file = GbFile(idRow: 700002, file: 'Ellen Pack.zip', description: 'v2');
      final waits = await run(tester, jobFor(archive, file: file)) as InstallWaits;
      final folders = [...waits.prepared.folders]..sort();
      meanwhile?.call();
      final done = await run(tester, jobFor(archive, file: file, prepared: waits.prepared.copyWith(plan: plan(folders))));
      return (done as InstallEnds).result;
    }

    ImportPlan separate(List<String> folders) => ImportPlan(folders: folders, combine: false, combinedName: '');

    testWidgets('is not used for One mod either', (tester) async {
      await mount(tester);
      temp.write('Ellen Pack', 'theirs.ini', modIni);
      final result = await install(
        tester,
        {'Ellen A/a.ini': modIni, 'Ellen B/b.ini': modIni},
        (folders) => ImportPlan(folders: folders, combine: true, combinedName: 'Ellen Pack'),
      );
      expect(result.mods, ['Ellen Pack (v2)']);
      expect(result.failure, isNull);
      expect(temp.has('Ellen Pack (v2)', 'Ellen A/a.ini'), isTrue);
      expect(temp.has('Ellen Pack (v2)', 'Ellen B/b.ini'), isTrue);
      expect(temp.has('Ellen Pack', 'theirs.ini'), isTrue);
      expect(temp.has('Ellen Pack', 'Ellen A/a.ini'), isFalse);
    });

    testWidgets('gives a name no other folder of the archive has', (tester) async {
      await mount(tester);
      temp.write('Ellen', 'theirs.ini', modIni);
      final result = await install(tester, {'Ellen/a.ini': modIni, 'Ellen (v2)/b.ini': modIni}, separate);
      expect(result.mods, hasLength(2));
      expect({for (final mod in result.mods) ...temp.modFolder(mod).listSync().map((e) => p.basename(e.path))},
          containsAll(['a.ini', 'b.ini']));
    });

    testWidgets("is left out when it is an addon's, and the rest goes in", (tester) async {
      await mount(tester);
      temp.write('RabbitFX', 'RabbitFX.ini', modIni);
      await tester.runAsync(() => recordAsAddon(ProviderScope.containerOf(context, listen: false), 'RabbitFX'));
      final result = await install(tester, {'Ellen/a.ini': modIni, 'RabbitFX/b.ini': modIni}, separate);
      expect(result.mods, ['Ellen'], reason: 'a second RabbitFX crashes the game');
      expect(temp.has('RabbitFX', 'b.ini'), isFalse);
    });

    testWidgets("is left out when it is an addon's that is still an ordinary mod, and another mod's isn't", (tester) async {
      await mount(tester);
      writeAddonFolder(temp.modFolder('RabbitFX').path, rabbitFxFiles());
      temp.write('Ellen', 'theirs.ini', modIni);
      final result = await install(tester, {'Ellen/a.ini': modIni, 'RabbitFX/b.ini': modIni}, separate);
      expect(result.mods, ['Ellen (v2)']);
      expect(temp.has('RabbitFX', 'b.ini'), isFalse);
    });

    testWidgets("is left out when the library's read that finds the addon is still running", (tester) async {
      await mount(tester);
      final result = await install(
        tester,
        {'Ellen/a.ini': modIni, 'RabbitFX/b.ini': modIni},
        separate,
        meanwhile: () {
          writeAddonFolder(temp.modFolder('RabbitFX').path, rabbitFxFiles());
          ref.invalidate(libraryProvider);
        },
      );
      expect(result.mods, ['Ellen']);
    });

    testWidgets('goes in as a variant when the look for addons fails', (tester) async {
      await mount(tester, overrides: [
        addonFinderProvider.overrideWithValue((_) async => throw const FileSystemException('unreadable')),
      ]);
      temp.write('Ellen', 'theirs.ini', modIni);
      final result = await install(tester, {'Ellen/a.ini': modIni, 'Ellen B/b.ini': modIni}, separate);
      expect(result.mods, unorderedEquals(['Ellen (v2)', 'Ellen B']));
      expect(result.failure, isNull);
    });
  });

  testWidgets('a patch: the install waits, and the prompt answers it, keeps it waiting, or ends it', (tester) async {
    await mount(tester);
    final archive = zipOf(File(p.join(downloads.path, 'Ellen Fix.zip')), {'Ellen Fix/fix.ini': patchIni});

    final step = await run(tester, jobFor(archive));
    expect(step, isA<InstallWaits>());
    final waits = step as InstallWaits;
    expect(waits.wait.question, InstallQuestion.patch);
    final waiting = jobFor(archive, prepared: waits.prepared, wait: waits.wait);

    Future<InstallAnswer> answerWith(WindowAnswer<Map<String, PatchDestination>>? reply) async {
      late InstallAnswer answer;
      await tester.runAsync(() async {
        answer = await answerInstallQuestion(
          context,
          ref,
          waiting,
          prompt: (context, {required List<PatchInstallSubject> subjects, required List<ModInfo> library, bool combined = false}) async {
            expect(subjects.map((s) => s.modName), ['Ellen Fix']);
            return reply;
          },
        );
      });
      return answer;
    }

    final kept = await answerWith(null);
    expect(kept, isA<AnswerKept>(), reason: 'a prompt closed without an answer puts the question back');
    expect((kept as AnswerKept).wait.question, InstallQuestion.patch);

    expect(await answerWith(const WindowAnswer<Map<String, PatchDestination>>.declined()), isA<AnswerDeclined>());

    temp.write('Ellen Maid', 'mod.ini', modIni);
    temp.write('Ellen Maid', 'fix.ini', 'an older fix');
    final given = await answerWith(const WindowAnswer<Map<String, PatchDestination>>(
        {'Ellen Fix': InstallIntoMod(modId: 'Ellen Maid', modName: 'Ellen Maid', characterId: 'ellen')}));
    expect(given, isA<AnswerGiven>());
    final done = await run(tester, jobFor(archive, prepared: (given as AnswerGiven).prepared));
    expect(done, isA<InstallEnds>());
    expect(File(p.join(temp.mods.path, 'Ellen Maid', 'fix.ini')).readAsStringSync(), patchIni);
    expect(Directory(p.join(temp.mods.path, 'Ellen Fix')).existsSync(), isFalse);
  });

  testWidgets("a patch put into a mod you already have drops that mod's update verdict, and only its", (tester) async {
    // The verdict names the folder's layers, and the patch is a new one.
    await mount(tester);
    temp.write('Ellen Maid', 'fix.ini', modIni);
    temp.write('Ellen Maid', 'Body.dds', 'the mod');
    final archive = zipOf(File(p.join(downloads.path, 'Ellen Fix.zip')), {'Ellen Fix/fix.ini': patchIni});
    final container = ProviderScope.containerOf(context, listen: false);
    container.read(modUpdateChecksProvider.notifier).state = {
      'Ellen Maid': const UpdateCheck(outcome: UpdateOutcome.upToDate),
      'Winter Maid': const UpdateCheck(outcome: UpdateOutcome.upToDate),
    };

    final waits = await run(tester, jobFor(archive)) as InstallWaits;
    late InstallAnswer given;
    await tester.runAsync(() async {
      given = await answerInstallQuestion(
        context,
        ref,
        jobFor(archive, prepared: waits.prepared, wait: waits.wait),
        prompt: (context, {required List<PatchInstallSubject> subjects, required List<ModInfo> library, bool combined = false}) async =>
            const WindowAnswer<Map<String, PatchDestination>>({'Ellen Fix': InstallIntoMod(modId: 'Ellen Maid', modName: 'Ellen Maid')}),
      );
    });
    final done = await run(tester, jobFor(archive, prepared: (given as AnswerGiven).prepared));

    expect(done, isA<InstallEnds>());
    expect(temp.read('Ellen Maid', 'fix.ini'), patchIni, reason: 'the patch went in');
    expect(container.read(modUpdateChecksProvider).keys, ['Winter Maid']);
  });

  testWidgets('a patch below the newest file its page offers, put into a mod you have, ignores the newer ones on its own layer',
      (tester) async {
    await mount(tester);
    temp.write('Ellen Maid', 'fix.ini', modIni);
    temp.write('Ellen Maid', 'Body.dds', 'the mod');
    const base = ModDownload(
      modId: 500,
      modIdConfidence: OriginConfidence.exact,
      fileId: 5000,
      versionConfidence: OriginConfidence.exact,
    );
    await tester.runAsync(
      () => temp.writeOrigin('Ellen Maid', const ModOrigin(provenance: OriginProvenance.downloaded, downloads: [base])),
    );
    final older = GbFile(idRow: 700002, file: 'Ellen Fix.zip', description: 'Hair fix', dateAdded: DateTime.utc(2026, 3));
    final newer = GbFile(idRow: 700003, file: 'Ellen Fix v2.zip', dateAdded: DateTime.utc(2026, 5));
    final fixPage = GbMod(idRow: 700001, name: 'Ellen Fix', files: [older, newer]);
    final archive = zipOf(File(p.join(downloads.path, 'Ellen Fix.zip')), {'Ellen Fix/fix.ini': patchIni});

    final waits = await run(tester, jobFor(archive, mod: fixPage, file: older)) as InstallWaits;
    late InstallAnswer given;
    await tester.runAsync(() async {
      given = await answerInstallQuestion(
        context,
        ref,
        jobFor(archive, prepared: waits.prepared, wait: waits.wait, mod: fixPage, file: older),
        prompt: (context, {required List<PatchInstallSubject> subjects, required List<ModInfo> library, bool combined = false}) async =>
            const WindowAnswer<Map<String, PatchDestination>>({'Ellen Fix': InstallIntoMod(modId: 'Ellen Maid', modName: 'Ellen Maid')}),
      );
    });
    final done = await run(tester, jobFor(archive, prepared: (given as AnswerGiven).prepared, mod: fixPage, file: older));

    expect(done, isA<InstallEnds>());
    final origin = temp.originOf('Ellen Maid')!;
    final patch = origin.downloadOf(const DownloadKey.patch(700001));
    expect(patch?.updatesDismissedUntil, DateTime.utc(2026, 5), reason: 'the newer file was on screen beside it');
    expect((patch?.fileName, patch?.fileUploadedAt, patch?.versionLabel), ('Ellen Fix.zip', DateTime.utc(2026, 3), 'Hair fix'));
    expect(origin.base?.updatesDismissedUntil, isNull, reason: 'the mod it went into keeps its own updates');
    expect(origin.base?.fileId, 5000);
  });

  group('an archive whose only folder is a pack of variants', () {
    /// `Ellen bikini.zip`, run up to its question.
    Future<(File, InstallWaits)> waiting(WidgetTester tester) async {
      await mount(tester);
      final archive = zipOf(File(p.join(downloads.path, 'Ellen bikini.zip')), {
        'Ellen bikini/White/white.ini': modIni,
        'Ellen bikini/Black/black.ini': modIni,
        'Ellen bikini/readme.txt': 'read me',
      });
      return (archive, await run(tester, jobFor(archive)) as InstallWaits);
    }

    testWidgets('waits for which variants to install, and installs the one picked', (tester) async {
      final (archive, waits) = await waiting(tester);
      expect((waits.wait.question, waits.wait.folderCount), (InstallQuestion.severalFolders, 2));
      expect(temp.mods.listSync(), isEmpty);

      final white = waits.prepared.folders.firstWhere((f) => p.basename(f) == 'White');
      final done = await run(
        tester,
        jobFor(archive, prepared: waits.prepared.copyWith(plan: ImportPlan(folders: [white], combine: false, combinedName: ''))),
      ) as InstallEnds;

      expect(done.result.mods, ['White']);
      expect(File(p.join(temp.mods.path, 'White', 'white.ini')).existsSync(), isTrue);
      expect(temp.originOf('White')?.ingest?.folders, ['White'], reason: 'an update takes the same variant');
      expect(Directory(p.dirname(p.dirname(white))).existsSync(), isFalse, reason: 'the whole temp folder goes');
    });

    testWidgets('a variant whose name the library has needs another name, and is not left out', (tester) async {
      final (archive, waits) = await waiting(tester);
      temp.write('White', 'other.ini', modIni);
      InstallAnswer? answer;
      await pumpLocalized(
        tester,
        Consumer(
          builder: (c, r, _) {
            context = c;
            ref = r;
            return TextButton(
              onPressed: () async =>
                  answer = await answerInstallQuestion(c, r, jobFor(archive, prepared: waits.prepared, wait: waits.wait)),
              child: const Text('answer'),
            );
          },
        ),
        overrides: temp.overrides,
      );
      await tapWithIo(tester, find.text('answer'));
      await tapWithIo(tester, find.text('White/'));
      await tapWithIo(tester, find.text('Black/'));
      expect(find.text('You already have a mod with this name.'), findsOneWidget);
      await tapWithIo(tester, find.text('Install 2 mods'));
      expect(answer, isNull, reason: 'the window waits for another name');

      await tester.enterText(find.widgetWithText(TextField, 'White'), 'Ellen white');
      await tester.pump();
      expect(find.text('You already have a mod with this name.'), findsNothing);
      await tapWithIo(tester, find.text('Install 2 mods'));
      final done = await run(tester, jobFor(archive, prepared: (answer! as AnswerGiven).prepared)) as InstallEnds;

      expect(done.result.mods, unorderedEquals(['Ellen white', 'Black']));
      expect(temp.originOf('Ellen white')?.ingest?.folders, ['White']);
    });

    testWidgets('One mod with every variant ticked installs the whole folder', (tester) async {
      final (archive, waits) = await waiting(tester);
      InstallAnswer? answer;
      await pumpLocalized(
        tester,
        Consumer(
          builder: (c, r, _) {
            context = c;
            ref = r;
            return TextButton(
              onPressed: () async =>
                  answer = await answerInstallQuestion(c, r, jobFor(archive, prepared: waits.prepared, wait: waits.wait)),
              child: const Text('answer'),
            );
          },
        ),
        overrides: temp.overrides,
      );
      await tapWithIo(tester, find.text('answer'));
      await tapWithIo(tester, find.text('White/'));
      await tapWithIo(tester, find.text('Black/'));
      await tapWithIo(tester, find.text('One mod'));
      await tapWithIo(tester, find.text('Install 1 mod'));
      expect(answer, isA<AnswerGiven>());

      final done =
          await run(tester, jobFor(archive, prepared: (answer! as AnswerGiven).prepared)) as InstallEnds;
      expect(done.result.mods, ['Ellen bikini']);
      final mod = p.join(temp.mods.path, 'Ellen bikini');
      expect(File(p.join(mod, 'White', 'white.ini')).existsSync(), isTrue);
      expect(File(p.join(mod, 'Black', 'black.ini')).existsSync(), isTrue);
      expect(File(p.join(mod, 'readme.txt')).existsSync(), isTrue, reason: 'the files beside the variants come too');
      expect(temp.originOf('Ellen bikini')?.ingest?.folders, ['Ellen bikini']);
    });
  });

  testWidgets('a closed folder picker keeps the download waiting at that question', (tester) async {
    await mount(tester);
    final archive = zipOf(File(p.join(downloads.path, 'Pack.zip')), {'A/a.ini': modIni, 'B/b.ini': modIni});
    final waits = await run(tester, jobFor(archive)) as InstallWaits;

    InstallAnswer? answer;
    await pumpLocalized(
      tester,
      Consumer(
        builder: (c, r, _) => TextButton(
          onPressed: () async =>
              answer = await answerInstallQuestion(c, r, jobFor(archive, prepared: waits.prepared, wait: waits.wait)),
          child: const Text('answer'),
        ),
      ),
      overrides: temp.overrides,
    );
    await tapWithIo(tester, find.text('answer'));
    expect(find.byType(FoldersModal), findsOneWidget, reason: 'the folder picker, asked from the press');
    await tapWithIo(tester, find.byTooltip('Close'));

    expect(answer, isA<AnswerKept>());
    expect((answer as AnswerKept).wait.question, InstallQuestion.severalFolders);
    expect(waits.prepared.folders.every((f) => Directory(f).existsSync()), isTrue);
  });

  testWidgets("the folder picker's Don't install ends the download", (tester) async {
    await mount(tester);
    final archive = zipOf(File(p.join(downloads.path, 'Pack.zip')), {'A/a.ini': modIni, 'B/b.ini': modIni});
    final waits = await run(tester, jobFor(archive)) as InstallWaits;

    InstallAnswer? answer;
    await pumpLocalized(
      tester,
      Consumer(
        builder: (c, r, _) => TextButton(
          onPressed: () async =>
              answer = await answerInstallQuestion(c, r, jobFor(archive, prepared: waits.prepared, wait: waits.wait)),
          child: const Text('answer'),
        ),
      ),
      overrides: temp.overrides,
    );
    await tapWithIo(tester, find.text('answer'));
    expect(find.text('Pick what to install'), findsOneWidget);
    await tapWithIo(tester, find.text("Don't install"));

    expect(answer, isA<AnswerDeclined>());
  });

  group('an answer the finish can no longer carry out', () {
    /// Runs an archive of the patch and an ordinary mod up to its patch question, answered into [target], then
    /// [beforeFinish], and runs the finish: the step it came to, and the archive.
    Future<(InstallStep, File)> finishInto(WidgetTester tester, String target, {void Function()? beforeFinish}) async {
      final archive = zipOf(File(p.join(downloads.path, 'Ellen Fix.zip')), {
        'Ellen Fix/fix.ini': patchIni,
        'Ellen Hat/hat.ini': modIni,
      });
      final folders = await run(tester, jobFor(archive)) as InstallWaits;
      final planned = folders.prepared.copyWith(
        plan: ImportPlan(folders: folders.prepared.folders, combine: false, combinedName: ''),
      );
      final patch = await run(tester, jobFor(archive, prepared: planned)) as InstallWaits;
      expect(patch.wait.question, InstallQuestion.patch);
      expect(patch.wait.patchRefused, isFalse);
      final answered = patch.prepared.copyWith(
        destinations: {'Ellen Fix': InstallIntoMod(modId: target, modName: target)},
      );
      beforeFinish?.call();
      return (await run(tester, jobFor(archive, prepared: answered)), archive);
    }

    /// The job waiting again: nothing of it in the library, its unpack kept, and the refusal on the patch.
    InstallWaits expectWaitsAgain(InstallStep step, PatchRefusal reason, {required String target}) {
      expect(step, isA<InstallWaits>(), reason: 'a refused answer installs nothing and asks again');
      final waits = step as InstallWaits;
      expect(waits.wait.question, InstallQuestion.patch);
      expect(waits.wait.patchRefused, isTrue);
      expect(waits.prepared.destinations, isNull, reason: 'the question is open again');
      expect(waits.prepared.patchRefusals['Ellen Fix']?.reason, reason);
      expect(waits.prepared.patchRefusals['Ellen Fix']?.mod, target);
      expect(waits.prepared.folders.every((f) => Directory(f).existsSync()), isTrue,
          reason: 'the waiting job keeps its unpack for the answer');
      expect(Directory(p.join(temp.mods.path, 'Ellen Fix')).existsSync(), isFalse,
          reason: 'no folder of the patch alone');
      expect(Directory(p.join(temp.mods.path, 'Ellen Hat')).existsSync(), isFalse,
          reason: 'nothing of the job is imported while it waits');
      return waits;
    }

    testWidgets('into a mod deleted before the finish: it waits again, and the window asked again installs it',
        (tester) async {
      await mount(tester);
      temp.write('Ellen Maid', 'fix.ini', modIni);
      temp.write('Ellen Winter', 'fix.ini', modIni);
      temp.write('Ellen Winter', 'Body.dds', 'the mod');
      // Deleted between the answer and the finish.
      final (step, archive) = await finishInto(tester, 'Ellen Maid', beforeFinish: () => temp.deleteMod('Ellen Maid'));
      final waits = expectWaitsAgain(step, PatchRefusal.goneMod, target: 'Ellen Maid');

      late InstallAnswer answer;
      PatchInstallSubject? asked;
      await tester.runAsync(() async {
        answer = await answerInstallQuestion(
          context,
          ref,
          jobFor(archive, prepared: waits.prepared, wait: waits.wait),
          prompt: (context, {required List<PatchInstallSubject> subjects, required List<ModInfo> library, bool combined = false}) async {
            asked = subjects.single;
            return const WindowAnswer<Map<String, PatchDestination>>({'Ellen Fix': InstallIntoMod(modId: 'Ellen Winter', modName: 'Ellen Winter')});
          },
        );
      });
      expect(asked?.refused?.reason, PatchRefusal.goneMod, reason: 'the window opens with the reason');
      expect((asked?.previous as InstallIntoMod?)?.modId, 'Ellen Maid', reason: 'and on the earlier answer');
      final given = (answer as AnswerGiven).prepared!;
      expect(given.patchRefusals, isEmpty, reason: 'a new answer clears the old reason');

      final done = await run(tester, jobFor(archive, prepared: given));
      expect(done, isA<InstallEnds>());
      expect((done as InstallEnds).result.mods, ['Ellen Hat']);
      expect(temp.read('Ellen Winter', 'fix.ini'), patchIni, reason: 'the patch went where the new answer said');
      expect(waits.prepared.folders.every((f) => !Directory(f).existsSync()), isTrue,
          reason: 'a finished install deletes its unpack');
    });

    testWidgets('into a mod none of whose files the patch matches any more: it waits again with wrongMod',
        (tester) async {
      await mount(tester);
      temp.write('Ellen Maid', 'other.ini', modIni);
      temp.write('Ellen Maid', 'Hair.dds', 'the mod');
      final (step, _) = await finishInto(tester, 'Ellen Maid');

      expectWaitsAgain(step, PatchRefusal.wrongMod, target: 'Ellen Maid');
      expect(temp.read('Ellen Maid', 'other.ini'), modIni, reason: 'nothing written to the picked mod');
    });

    testWidgets('into a mod that now holds the files it replaces twice: it waits again with brokenMod', (tester) async {
      await mount(tester);
      temp.write('Ellen Maid', 'sfw/fix.ini', modIni);
      temp.write('Ellen Maid', 'nsfw/fix.ini', modIni);
      final (step, _) = await finishInto(tester, 'Ellen Maid');

      expectWaitsAgain(step, PatchRefusal.brokenMod, target: 'Ellen Maid');
      expect(temp.read('Ellen Maid', 'sfw/fix.ini'), modIni);
    });
  });
  group('the names and characters of the folders window', () {
    /// Installs a two-folder archive, answering the folders window with [plan] of the unpacked folders, sorted.
    Future<InstallEnds> installAs(
      WidgetTester tester,
      Map<String, String> entries,
      ImportPlan Function(List<String> folders) plan,
    ) async {
      final archive = zipOf(File(p.join(downloads.path, 'Ellen Pack.zip')), entries);
      final waits = await run(tester, jobFor(archive)) as InstallWaits;
      final folders = [...waits.prepared.folders]..sort((a, b) => p.basename(a).compareTo(p.basename(b)));
      final answered = waits.prepared.copyWith(plan: plan(folders));
      return await run(tester, jobFor(archive, prepared: answered)) as InstallEnds;
    }

    String? characterOf(String mod) => switch (temp.read(mod, '.zenith/metadata.json')) {
      final sidecar? => (jsonDecode(sidecar) as Map<String, dynamic>)['character_id'] as String?,
      null => null,
    };

    const two = {'Ellen A/a.ini': modIni, 'Ellen B/b.ini': modIni};

    testWidgets("each mod takes its row's name and character, the job's where the row was left", (tester) async {
      await mount(tester);
      final done = await installAs(
        tester,
        two,
        (folders) => ImportPlan(folders: folders, combine: false, combinedName: '', mods: const [
          FolderMod(name: 'Swim', character: 'ellen'),
          FolderMod(name: 'Ellen B', character: 'miyabi', picked: true),
        ]),
      );

      expect(done.result.mods, unorderedEquals(['Swim', 'Ellen B']));
      expect(temp.read('Swim', 'a.ini'), modIni);
      expect(characterOf('Swim'), 'ellen');
      expect(characterOf('Ellen B'), 'miyabi');
    });

    testWidgets("a row set to Unassigned is not filled in with the page's character", (tester) async {
      await mount(tester);
      await installAs(
        tester,
        two,
        (folders) => ImportPlan(folders: folders, combine: false, combinedName: '', mods: const [
          FolderMod(name: 'Ellen A', character: unknownCharacterId, picked: true),
          FolderMod(name: 'Ellen B', character: 'ellen'),
        ]),
      );

      expect(characterOf('Ellen A'), isNull);
      expect(characterOf('Ellen B'), 'ellen');
    });

    testWidgets("a chosen member is written, and the result says what the first mod was filed under", (tester) async {
      await mount(tester);
      final done = await installAs(
        tester,
        two,
        (folders) => ImportPlan(folders: folders, combine: false, combinedName: '', mods: const [
          FolderMod(name: 'Ellen A', character: 'sunbringer', member: 'eldreda', picked: true),
          FolderMod(name: 'Ellen B', character: 'ellen'),
        ]),
      );

      expect(temp.read('Ellen A', '.zenith/metadata.json'), contains('eldreda'));
      final first = done.result.mods.first;
      expect(done.result.filed, first == 'Ellen A' ? (character: 'sunbringer', member: 'eldreda') : (character: 'ellen', member: null));
    });

    testWidgets('a mod set to Unassigned is reported as Unassigned, not as nothing', (tester) async {
      await mount(tester);
      final done = await installAs(
        tester,
        two,
        (folders) => ImportPlan(folders: folders, combine: true, combinedName: 'Both', mods: const [
          FolderMod(name: 'Both', character: unknownCharacterId, picked: true),
        ]),
      );

      expect(done.result.filed, (character: unknownCharacterId, member: null));
    });

    testWidgets("One mod takes its row's character", (tester) async {
      await mount(tester);
      final done = await installAs(
        tester,
        two,
        (folders) => ImportPlan(folders: folders, combine: true, combinedName: 'Both', mods: const [
          FolderMod(name: 'Both', character: 'miyabi', picked: true),
        ]),
      );

      expect(done.result.mods, ['Both']);
      expect(characterOf('Both'), 'miyabi');
    });

    testWidgets('a renamed patch is asked about, and written, under its new name', (tester) async {
      await mount(tester);
      temp.write('Ellen Maid', 'fix.ini', 'an older fix');
      final archive = zipOf(File(p.join(downloads.path, 'Ellen Pack.zip')), {'Fix/fix.ini': patchIni, 'Mod/a.ini': modIni});
      final waits = await run(tester, jobFor(archive)) as InstallWaits;
      final folders = [...waits.prepared.folders]..sort((a, b) => p.basename(a).compareTo(p.basename(b)));
      final asked = await run(
        tester,
        jobFor(archive, prepared: waits.prepared.copyWith(plan: ImportPlan(folders: folders, combine: false, combinedName: '', mods: const [
          FolderMod(name: 'My fix', character: 'ellen'),
          FolderMod(name: 'My mod', character: 'ellen'),
        ]))),
      ) as InstallWaits;
      expect(asked.wait.question, InstallQuestion.patch);

      late InstallAnswer given;
      await tester.runAsync(() async {
        given = await answerInstallQuestion(
          context,
          ref,
          jobFor(archive, prepared: asked.prepared, wait: asked.wait),
          prompt: (context, {required List<PatchInstallSubject> subjects, required List<ModInfo> library, bool combined = false}) async {
            expect(subjects.map((s) => s.modName), ['My fix']);
            return const WindowAnswer<Map<String, PatchDestination>>({'My fix': InstallIntoMod(modId: 'Ellen Maid', modName: 'Ellen Maid', characterId: 'ellen')});
          },
        );
      });
      final done = await run(tester, jobFor(archive, prepared: (given as AnswerGiven).prepared)) as InstallEnds;

      expect(done.result.mods, ['My mod']);
      expect(temp.read('Ellen Maid', 'fix.ini'), patchIni);
      expect(Directory(p.join(temp.mods.path, 'My fix')).existsSync(), isFalse);
    });

    testWidgets("the window starts on the job's character, and refuses a typed name the library has", (tester) async {
      await mount(tester);
      temp.write('Taken', 'mod.ini', modIni);
      final archive = zipOf(File(p.join(downloads.path, 'Ellen Pack.zip')), two);
      final waits = await run(tester, jobFor(archive)) as InstallWaits;

      Future<InstallAnswer>? pending;
      await tester.runAsync(() async {
        pending = answerInstallQuestion(context, ref, jobFor(archive, prepared: waits.prepared, wait: waits.wait));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ellen A/'));
      await tester.pump();
      expect(tester.widget<CharacterPick>(find.byType(CharacterPick)).groupId, 'ellen');
      await tester.enterText(find.byType(TextField), 'taken');
      await tester.pump();
      expect(find.text('You already have a mod with this name.'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(await tester.runAsync(() => pending!), isA<AnswerKept>());
    });
  });

}
