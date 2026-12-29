import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/gamebanana/gamebanana.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/screens/dialogs/folders_modal.dart';
import 'package:zenith/screens/dialogs/import_selection_dialog.dart';
import 'package:zenith/screens/dialogs/install_archive_flow.dart';
import 'package:zenith/screens/dialogs/named_base_flow.dart';
import 'package:zenith/screens/dialogs/patch_install_flow.dart';
import 'package:zenith/screens/dialogs/patch_install_prompt.dart';
import 'package:zenith/screens/dialogs/window_answer.dart';
import 'package:zenith/services/download/download_handle.dart';
import 'package:zenith/services/download/download_job.dart';
import 'package:zenith/services/download/download_queue.dart';
import 'package:zenith/services/download/download_request.dart';
import 'package:zenith/services/download/download_service.dart';
import 'package:zenith/services/patch_scan.dart';
import 'package:zenith/services/update_apply/sibling_group.dart' show SiblingRefusal;
import 'package:zenith/services/update_apply/update_prepare.dart';
import 'package:zenith/services/update_apply/update_target.dart';
import 'package:zenith/utils/notifications.dart';
import 'package:path/path.dart' as p;

import 'support/fake_download_transport.dart';
import 'support/localized_harness.dart';
import 'support/recording_service.dart';
import 'support/system_temp.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// A Browse install whose patch the user answered as a new mod with the mod it patches: the base is downloaded and
/// checked before anything is written, the folder is made base first, and a base that does not come installs nothing
/// of its patch (`docs/origin-tracking.md` §10, `docs/downloads.md` §10).
void main() {
  const page = GbMod(idRow: 700001, name: 'Ellen Fix page');
  // An `.ini` loading a texture the folder does not hold: a patch for another mod.
  const patchIni = '[TextureOverrideBody]\nps-t0 = R\n\n[R]\nfilename = Body.dds\n';
  const modIni = '[TextureOverrideBody]\nhash = 1\n';

  late TempLibrary temp;
  late RecordingService service;
  late FakeDownloadTransport transport;
  late ProviderContainer container;
  late Directory systemTemp;
  late Directory downloads;
  late BuildContext context;
  late WidgetRef ref;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_patch_base_');
    service = RecordingService(temp)..install();
    transport = FakeDownloadTransport();
    systemTemp = Directory(p.join(temp.root.path, 'system_temp'))..createSync();
    downloads = Directory(p.join(temp.root.path, 'patch_downloads'))..createSync();
    IOOverrides.global = SystemTempIn(systemTemp);
  });
  tearDown(() => IOOverrides.global = null);

  List<int> zipBytes(Map<String, String> files) {
    final archive = Archive();
    for (final entry in files.entries) {
      final bytes = utf8.encode(entry.value);
      archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
    }
    return ZipEncoder().encode(archive);
  }

  /// The base's file, served once at its own url.
  GbFile serveBase(List<int> body, {int fileId = 7}) {
    final url = Uri.parse('https://gamebanana.com/dl/$fileId');
    transport.enqueue(url, body: body);
    return GbFile(idRow: fileId, file: 'ellen_maid.zip', filesize: body.length, downloadUrl: '$url');
  }

  /// What the folders the base unpacked into are, while they are on disk.
  List<String> unpacksLeft() => [
        for (final entry in systemTemp.listSync())
          if (p.basename(entry.path).startsWith('zzz_archive_extract_')) p.basename(entry.path),
      ];

  DownloadJob jobFor(File archive, {Object? prepared, InstallWait? wait}) => DownloadJob(
        seq: 1,
        request: DownloadRequest(url: Uri.parse('https://gamebanana.com/dl/700002')),
        intent: DownloadIntent.install,
        subject: 'Ellen Fix',
        file: GbFile(idRow: 700002, file: p.basename(archive.path)),
        mod: page,
        characterId: 'ellen',
        state: DownloadJobState.installing,
        result: DownloadResult(file: archive, totalBytes: 1, requestedName: p.basename(archive.path)),
        prepared: prepared,
        wait: wait,
      );

  Future<void> mount(WidgetTester tester) async {
    container = testContainer(overrides: [
      ...service.overrides,
      downloadServiceProvider.overrideWith(
        (ref) => DownloadService(
          transport: transport,
          directory: Directory(p.join(temp.root.path, 'downloads')),
          progressInterval: const Duration(milliseconds: 10),
          freeSpace: (_) async => 1 << 40,
        ),
      ),
    ]);
    addTearDown(container.dispose);
    await pumpLocalized(
      tester,
      Consumer(
        builder: (c, r, _) {
          context = c;
          ref = r;
          return const SizedBox.shrink();
        },
      ),
      container: container,
    );
  }

  Future<void> pumpUntil(WidgetTester tester, bool Function() done, {String reason = 'it never happened'}) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(done(), isTrue, reason: reason);
  }

  /// Runs the patch archive's install up to its question and answers it with [answer]; the job to run again.
  Future<DownloadJob> answered(WidgetTester tester, Map<String, String> archive, PatchDestination answer,
      {String patchName = 'Ellen Fix'}) async {
    final file = File(p.join(downloads.path, 'Ellen Fix.zip'))..writeAsBytesSync(zipBytes(archive));
    late InstallStep step;
    await tester.runAsync(() async => step = await runArchiveInstall(context, ref, jobFor(file)));
    final waits = step as InstallWaits;
    expect(waits.wait.question, InstallQuestion.patch);
    late InstallAnswer given;
    await tester.runAsync(() async {
      given = await answerInstallQuestion(
        context,
        ref,
        jobFor(file, prepared: waits.prepared, wait: waits.wait),
        prompt: (context, {required subjects, required library, bool combined = false}) async =>
            WindowAnswer<Map<String, PatchDestination>>({patchName: answer}),
      );
    });
    return jobFor(file, prepared: (given as AnswerGiven).prepared);
  }

  /// Runs [job] to its end while frames are pumped, since the base's wait window is a window.
  Future<InstallStep> finish(WidgetTester tester, DownloadJob job, {Future<void> Function()? meanwhile}) async {
    InstallStep? step;
    await tester.runAsync(() async {
      unawaited(runArchiveInstall(context, ref, job).then((s) => step = s));
    });
    if (meanwhile != null) await meanwhile();
    await pumpUntil(tester, () => step != null, reason: 'the install never ended');
    await tester.pumpAndSettle();
    return step!;
  }

  InstallAsNewMod newMod(GbFile file) => InstallAsNewMod(
        base: const ModDownload(modId: 100, modIdConfidence: OriginConfidence.user, name: 'Ellen Maid'),
        baseName: 'Ellen Maid',
        baseFile: file,
      );

  Map<String, String> patchArchive() => {'Ellen Fix/fix.ini': patchIni, 'Ellen Fix/Hair.dds': 'patch hair'};

  bool nothingOfThePatch() => !temp.modFolder('Ellen Fix').existsSync();

  testWidgets('the base is downloaded first and the new folder is the base with the patch over it', (tester) async {
    await mount(tester);
    final base = serveBase(zipBytes({
      'Ellen Maid/Ellen Maid.ini': modIni,
      'Ellen Maid/Body.dds': 'base body',
      'Ellen Maid/Hair.dds': 'base hair',
    }));
    final job = await answered(tester, patchArchive(), newMod(base));

    final step = await finish(tester, job);

    final result = (step as InstallEnds).result;
    expect(result.mods, ['Ellen Fix']);
    expect(temp.read('Ellen Fix', 'Ellen Maid.ini'), modIni);
    expect(temp.read('Ellen Fix', 'Body.dds'), 'base body');
    expect(temp.read('Ellen Fix', 'Hair.dds'), 'patch hair');
    expect(temp.read('Ellen Fix', 'fix.ini'), patchIni);
    final origin = temp.originOf('Ellen Fix')!;
    expect(origin.downloads.map((d) => d.modId), [100, page.idRow]);
    expect(origin.needsBase, isFalse);
    expect(container.read(downloadQueueProvider).single.outcome, JobOutcome.baseInstalled);
    expect(unpacksLeft(), isEmpty);
  });

  testWidgets("a base the user cancels in its wait window installs nothing, and the job ends as Don't install does",
      (tester) async {
    await mount(tester);
    final stream = StreamController<List<int>>();
    addTearDown(stream.close);
    final url = Uri.parse('https://gamebanana.com/dl/6');
    transport.enqueueControlled(url, stream, contentLength: 100);
    final job =
        await answered(tester, patchArchive(), newMod(GbFile(idRow: 6, file: 'ellen6.zip', filesize: 100, downloadUrl: '$url')));

    final step = await finish(tester, job, meanwhile: () async {
      await pumpUntil(tester, () => find.text('Cancel download').evaluate().isNotEmpty, reason: 'no wait window');
      await tester.runAsync(() => tester.tap(find.text('Cancel download')));
    });

    final result = (step as InstallEnds).result;
    expect(result.mods, isEmpty);
    expect(result.failure, isNull, reason: 'the user ended it, so the job leaves as Don\'t install');
    expect(nothingOfThePatch(), isTrue);
  });

  testWidgets(
      'a base whose download fails, whose archive will not unpack, or which is empty installs nothing and fails, '
      'with one card each', (tester) async {
    await mount(tester);
    final errorCards = <int>{};
    container.listen(notificationsProvider, (_, cards) {
      errorCards.addAll([for (final card in cards) if (card.kind == NotificationKind.error) card.id]);
    });
    final broken = Uri.parse('https://gamebanana.com/dl/8');
    transport.enqueueError(broken, const SocketException('no route'));
    final cases = <String, GbFile>{
      'download': GbFile(idRow: 8, file: 'ellen8.zip', filesize: 10, downloadUrl: '$broken'),
      'unpack': serveBase(utf8.encode('not a zip at all'), fileId: 9),
      'empty': serveBase(zipBytes({}), fileId: 10),
    };
    for (final MapEntry(key: what, value: file) in cases.entries) {
      final cardsBefore = errorCards.length;
      final job = await answered(tester, patchArchive(), newMod(file));
      final step = await finish(tester, job);
      final result = (step as InstallEnds).result;
      expect(result.mods, isEmpty, reason: what);
      expect(result.failureKind, NotificationKind.error, reason: what);
      expect(result.failureSaid, isTrue, reason: "$what: the fetch's card said it, so the job's result raises none");
      expect(errorCards.length - cardsBefore, 1, reason: '$what: the one card is the fetch\'s');
      expect(nothingOfThePatch(), isTrue, reason: what);
      expect(temp.originOf('Ellen Fix'), isNull, reason: '$what: no sidecar');
    }
  });

  testWidgets('a base holding the patch files twice installs nothing and waits again, its row off and its unpack gone',
      (tester) async {
    await mount(tester);
    final base = serveBase(zipBytes({
      'Ellen Maid/Ellen Maid.ini': modIni,
      'Ellen Maid/sfw/Hair.dds': 'sfw hair',
      'Ellen Maid/nsfw/Hair.dds': 'nsfw hair',
    }));
    final job = await answered(tester, patchArchive(), newMod(base));

    final step = await finish(tester, job);

    expect(step, isA<InstallWaits>());
    final waits = step as InstallWaits;
    expect(waits.wait.question, InstallQuestion.patch);
    expect(waits.wait.patchRefused, isTrue);
    final prepared = waits.prepared;
    expect(prepared.patchRefusals['Ellen Fix']?.reason, PatchRefusal.brokenBase);
    expect(prepared.folders.every((f) => Directory(f).existsSync()), isTrue, reason: "the patch's unpack is kept");
    expect(nothingOfThePatch(), isTrue);
    expect(container.read(downloadQueueProvider), isEmpty, reason: "the base's row is off the list");
    expect(unpacksLeft().length, 1, reason: "only the patch's own unpack is left");
  });

  testWidgets('an archive with an ordinary mod and a patch whose base is cancelled installs the mod and says nothing more',
      (tester) async {
    await mount(tester);
    final stream = StreamController<List<int>>();
    addTearDown(stream.close);
    final url = Uri.parse('https://gamebanana.com/dl/6');
    transport.enqueueControlled(url, stream, contentLength: 100);
    final archive = File(p.join(downloads.path, 'Ellen Pack.zip'))
      ..writeAsBytesSync(zipBytes({'Ellen Other/other.ini': modIni, ...patchArchive()}));
    late InstallStep first;
    await tester.runAsync(() async => first = await runArchiveInstall(context, ref, jobFor(archive)));
    final folders = first as InstallWaits;
    expect(folders.wait.question, InstallQuestion.severalFolders);
    final both = folders.prepared.copyWith(
      plan: ImportPlan(folders: folders.prepared.folders, combine: false, combinedName: ''),
    );
    late InstallStep second;
    await tester.runAsync(() async => second = await runArchiveInstall(context, ref, jobFor(archive, prepared: both)));
    final patch = second as InstallWaits;
    late InstallAnswer given;
    await tester.runAsync(() async {
      given = await answerInstallQuestion(
        context,
        ref,
        jobFor(archive, prepared: patch.prepared, wait: patch.wait),
        prompt: (context, {required subjects, required library, bool combined = false}) async => WindowAnswer<Map<String, PatchDestination>>(
            {'Ellen Fix': newMod(GbFile(idRow: 6, file: 'ellen6.zip', filesize: 100, downloadUrl: '$url'))}),
      );
    });

    final step = await finish(tester, jobFor(archive, prepared: (given as AnswerGiven).prepared), meanwhile: () async {
      await pumpUntil(tester, () => find.text('Cancel download').evaluate().isNotEmpty, reason: 'no wait window');
      await tester.runAsync(() => tester.tap(find.text('Cancel download')));
    });

    final result = (step as InstallEnds).result;
    expect(result.mods, ['Ellen Other']);
    expect(result.warnings, isEmpty, reason: "the user's own cancel needs no card");
    expect(nothingOfThePatch(), isTrue);
  });

  testWidgets("a patch renamed in the folders window is made over its base under that name and that row's character",
      (tester) async {
    await mount(tester);
    final base = serveBase(zipBytes({'Ellen Maid/Ellen Maid.ini': modIni, 'Ellen Maid/Body.dds': 'base body'}));
    final archive = File(p.join(downloads.path, 'Ellen Pack.zip'))
      ..writeAsBytesSync(zipBytes({'Ellen Other/other.ini': modIni, ...patchArchive()}));
    late InstallStep first;
    await tester.runAsync(() async => first = await runArchiveInstall(context, ref, jobFor(archive)));
    final waits = first as InstallWaits;
    final folders = [...waits.prepared.folders]..sort((a, b) => p.basename(a).compareTo(p.basename(b)));
    final named = waits.prepared.copyWith(
      plan: ImportPlan(folders: folders, combine: false, combinedName: '', mods: const [
        FolderMod(name: 'My fix', character: 'miyabi', picked: true),
        FolderMod(name: 'Other', character: 'ellen'),
      ]),
    );
    late InstallStep second;
    await tester.runAsync(() async => second = await runArchiveInstall(context, ref, jobFor(archive, prepared: named)));
    final patch = second as InstallWaits;
    late InstallAnswer given;
    await tester.runAsync(() async {
      given = await answerInstallQuestion(
        context,
        ref,
        jobFor(archive, prepared: patch.prepared, wait: patch.wait),
        prompt: (context, {required subjects, required library, bool combined = false}) async =>
            WindowAnswer<Map<String, PatchDestination>>({'My fix': newMod(base)}),
      );
    });

    final step = await finish(tester, jobFor(archive, prepared: (given as AnswerGiven).prepared));

    expect((step as InstallEnds).result.mods, unorderedEquals(['Other', 'My fix']));
    expect(temp.read('My fix', 'Body.dds'), 'base body');
    expect(temp.read('My fix', 'fix.ini'), patchIni);
    expect(temp.read('My fix', '.zenith/metadata.json'), contains('"miyabi"'));
    expect(temp.modFolder('Ellen Fix').existsSync(), isFalse);
  });

  testWidgets('a name another library folder has fetches no base, leaves that folder alone and says the name is taken',
      (tester) async {
    await mount(tester);
    temp.write('Ellen Fix', 'theirs.ini', 'someone else');
    final base = serveBase(zipBytes({'Ellen Maid/Ellen Maid.ini': modIni, 'Ellen Maid/Hair.dds': 'base hair'}));
    final job = await answered(tester, patchArchive(), newMod(base));

    final step = await finish(tester, job);

    final result = (step as InstallEnds).result;
    expect(result.mods, isEmpty);
    expect(result.failure?.title, 'Not installed: the name is taken');
    expect(result.failure?.body, contains('Ellen Fix'));
    expect(transport.requests, isEmpty, reason: 'the base is not downloaded for a folder that cannot be made');
    expect(temp.read('Ellen Fix', 'theirs.ini'), 'someone else');
    expect(temp.has('Ellen Fix', 'fix.ini'), isFalse);
  });

  testWidgets("a name an earlier file of the same page took is made over its base under that file's variant", (tester) async {
    await mount(tester);
    temp.write('Ellen Fix', 'fix.ini', 'the first file');
    container.read(downloadQueueProvider.notifier).state = [
      DownloadJob(
        seq: 90,
        request: DownloadRequest(url: Uri.parse('https://gamebanana.com/dl/90')),
        intent: DownloadIntent.install,
        subject: 'Ellen Fix',
        file: const GbFile(idRow: 90, file: 'first.zip'),
        mod: page,
        state: DownloadJobState.done,
        outcome: JobOutcome.installed,
        installed: const ['Ellen Fix'],
      ),
    ];
    final base = serveBase(zipBytes({'Ellen Maid/Ellen Maid.ini': modIni, 'Ellen Maid/Hair.dds': 'base hair'}));
    final job = await answered(tester, patchArchive(), newMod(base));

    final step = await finish(tester, job);

    expect((step as InstallEnds).result.mods, ['Ellen Fix (Ellen Fix)']);
    expect(temp.read('Ellen Fix', 'fix.ini'), 'the first file');
  });

  testWidgets('a write that fails after the base came has its own card, with Copy details, and leaves no folder',
      (tester) async {
    await mount(tester);
    final base = serveBase(zipBytes({'Ellen Maid/Ellen Maid.ini': modIni, 'Ellen Maid/Hair.dds': 'base hair'}));
    final job = await answered(tester, patchArchive(), newMod(base));
    service.failOriginWrites = true;

    final step = await finish(tester, job);

    final result = (step as InstallEnds).result;
    expect(result.mods, isEmpty);
    expect(result.failure?.title, "Couldn't install the mod with its patch");
    expect(result.failure?.actions.map((a) => a.label), ['Copy details']);
    expect(result.failureSaid, isFalse, reason: 'nothing else said it');
    expect(nothingOfThePatch(), isTrue);
    expect(container.read(downloadQueueProvider).single.state, DownloadJobState.failed,
        reason: "the base's row ends with the write");
  });

  testWidgets("a base that gives no folder to write as the mod is refused with the reason, every base's row ended",
      (tester) async {
    await mount(tester);
    final file = serveBase(zipBytes({'Ellen Maid/Ellen Maid.ini': modIni, 'Ellen Maid/Hair.dds': 'base hair'}));
    // The base fetched for real, its preview then marked as one that can't be written. No archive reaches that through
    // the fetch, which asks which folder is the mod and fails an empty archive itself, so it is put in place here.
    Future<BaseFetch> unusable(BuildContext context, WidgetRef ref,
        {required mod, required remoteModId, required file, required patchFiles}) async {
      final fetched = await fetchNamedBase(context, ref,
          mod: mod, remoteModId: remoteModId, file: file, patchFiles: patchFiles) as FetchedBase;
      final ready = fetched.ready;
      final none = PreparedFolders(
        request: ready.request,
        unpacked: ready.unpacked,
        questions: ready.questions,
        services: ready.services,
        primary: UpdateTarget(mod: ready.primary.mod, preview: ready.primary.preview, refusal: SiblingRefusal.notBase),
        group: ready.group,
        picked: ready.picked,
      );
      expect(none.primary.canProceed, isFalse);
      return fetched.withReady(none);
    }

    PatchBases? bases;
    await tester.runAsync(() async {
      unawaited(fetchPatchBases(
        context,
        ref,
        decision: PatchInstallDecision(scan: PlannedPatchScan.empty, destinations: {'Ellen Fix': newMod(file)}),
        modsPath: temp.mods.path,
        fetchBase: unusable,
      ).then((b) => bases = b));
    });
    await pumpUntil(tester, () => bases != null, reason: 'the fetch never ended');
    await tester.pumpAndSettle();

    final refused = (bases! as PatchBasesRefused).refused['Ellen Fix']!;
    expect(refused.reason, PatchRefusal.unusableBase);
    expect(refused.file, 'ellen_maid.zip');
    expect(container.read(downloadQueueProvider), isEmpty, reason: "the base's row is off the list");
    expect(unpacksLeft(), isEmpty);
    expect(nothingOfThePatch(), isTrue);
  });
}
