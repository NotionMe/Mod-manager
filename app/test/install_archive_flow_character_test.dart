import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/gamebanana/gamebanana.dart';
import 'package:zenith/models/install_result.dart';
import 'package:zenith/models/app_notification.dart';
import 'package:zenith/screens/dialogs/import_selection_dialog.dart';
import 'package:zenith/screens/dialogs/install_archive_flow.dart';
import 'package:zenith/screens/dialogs/patch_install_prompt.dart';
import 'package:zenith/services/download/download_handle.dart';
import 'package:zenith/services/download/download_job.dart';
import 'package:zenith/services/download/download_queue.dart';
import 'package:zenith/services/download/download_request.dart';
import 'package:path/path.dart' as p;

import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/seeded_queue.dart';
import 'support/temp_library.dart';

/// The character a Browse install files its mod under is the one the job carries, the mod page's pick, and the
/// import is told it: not the GameBanana category's, which the user may have changed, and not the folder name's.
/// A page that names no character carries Unassigned, which the import honours too. The member the job carries goes
/// in beside its character.
///
/// The origin record names the file taken, its name and upload date included, and a file below the newest its page
/// lists records the newer ones as passed over.
///
/// The whole install over a real zip and a library in a temp directory, since the part worth trusting is the sidecar
/// the import writes.
void main() {
  /// A zip at [path] holding one mod folder named [folder].
  File zipOf(String path, String folder) {
    final archive = Archive();
    final ini = '[TextureOverrideBody]\nhash = 1\n'.codeUnits;
    archive.addFile(ArchiveFile('$folder/mod.ini', ini.length, ini));
    return File(path)..writeAsBytesSync(ZipEncoder().encode(archive));
  }

  // A Zhao skin whose name reads as Nicole, filed under Ellen Joe upstream: three different answers.
  const page = GbMod(
    idRow: 900001,
    name: 'Zhao Nicole',
    category: GbCategoryRef(idRow: 30306, name: 'Ellen Joe'),
    superCategory: GbCategoryRef(idRow: 30305, name: 'Character Skins'),
  );

  late TempLibrary temp;
  late Directory downloads;
  late BuildContext context;
  late WidgetRef ref;
  late SeededQueue queue;

  Future<void> mount(WidgetTester tester) async {
    await tester.runAsync(() async {
      temp = await TempLibrary.create();
      downloads = Directory.systemTemp.createTempSync('zzz_flow_zip_');
    });
    addTearDown(() => downloads.deleteSync(recursive: true));
    queue = SeededQueue(const []);
    await pumpLocalized(
      tester,
      Consumer(
        builder: (c, r, _) {
          context = c;
          ref = r;
          return const SizedBox.shrink();
        },
      ),
      overrides: [...temp.overrides, libraryOf(const []), downloadQueueProvider.overrideWith(() => queue)],
    );
    ref.read(downloadQueueProvider);
  }

  /// Runs the install of [file] from [mod], an archive named after the file holding one [folder], as job [seq].
  Future<InstallResult?> run(
    WidgetTester tester, {
    int seq = 1,
    GbMod mod = page,
    GbFile file = const GbFile(idRow: 900002, file: 'Zhao Nicole.zip'),
    String folder = 'Zhao Nicole',
    required String? characterId,
    String? characterMember,
  }) async {
    InstallResult? result;
    await tester.runAsync(() async {
      final zip = zipOf(p.join(downloads.path, file.file!), folder);
      final job = DownloadJob(
        seq: seq,
        request: DownloadRequest(url: Uri.parse('https://gamebanana.com/dl/${file.idRow}')),
        intent: DownloadIntent.install,
        subject: mod.name!,
        file: file,
        mod: mod,
        characterId: characterId,
        characterMember: characterMember,
        state: DownloadJobState.installing,
        result: DownloadResult(file: zip, totalBytes: zip.lengthSync()),
      );
      queue.hold(job);
      final step = await runArchiveInstall(context, ref, job);
      result = (step as InstallEnds).result;
      queue.markDone(seq, outcome: JobOutcome.installed, installed: result!.mods);
    });
    await tester.pumpAndSettle();
    return result;
  }

  Map<String, dynamic>? sidecarOf(String mod) => switch (temp.read(mod, '.zenith/metadata.json')) {
    final sidecar? => jsonDecode(sidecar) as Map<String, dynamic>,
    null => null,
  };

  String? characterOf(String mod) => sidecarOf(mod)?['character_id'] as String?;

  // Filed under Eldreda upstream, so a member the sidecar holds can only have come from the job.
  const eldredaPage = GbMod(
    idRow: 749518,
    name: 'Beefier Eldreda',
    category: GbCategoryRef(idRow: 52085, name: 'Eldreda Sunbringer'),
    superCategory: GbCategoryRef(idRow: 52084, name: 'Sunbringer'),
  );
  const eldredaFile = GbFile(idRow: 1914876, file: 'beefier_eldreda.zip');

  group('the member', () {
    testWidgets('a job for Eldreda installs the mod under Sunbringer · Eldreda', (tester) async {
      await mount(tester);
      final result = await run(
        tester,
        mod: eldredaPage,
        file: eldredaFile,
        folder: 'Beefier Eldreda',
        characterId: 'sunbringer',
        characterMember: 'eldreda',
      );
      expect(result?.mods, ['Beefier Eldreda']);
      expect(
        sidecarOf('Beefier Eldreda'),
        allOf(containsPair('character_id', 'sunbringer'), containsPair('character_member', 'eldreda')),
      );
    });

    testWidgets('a job for the whole agent writes no member', (tester) async {
      await mount(tester);
      await run(tester, mod: eldredaPage, file: eldredaFile, folder: 'Beefier Eldreda', characterId: 'sunbringer');
      final sidecar = sidecarOf('Beefier Eldreda');
      expect(sidecar, containsPair('character_id', 'sunbringer'));
      expect(sidecar, isNot(contains('character_member')), reason: "the job's answer, not the page's Eldreda");
    });

    testWidgets("a member the job's agent doesn't list is not written", (tester) async {
      await mount(tester);
      await run(
        tester,
        mod: eldredaPage,
        file: eldredaFile,
        folder: 'Beefier Eldreda',
        characterId: 'ellen',
        characterMember: 'eldreda',
      );
      final sidecar = sidecarOf('Beefier Eldreda');
      expect(sidecar, containsPair('character_id', 'ellen'));
      expect(sidecar, isNot(contains('character_member')));
    });

    test('copyWith keeps the member, and so do a retry and a wait', () {
      final job = DownloadJob(
        seq: 1,
        request: DownloadRequest(url: Uri.parse('https://gamebanana.com/dl/1914876')),
        intent: DownloadIntent.install,
        subject: 'Beefier Eldreda',
        file: eldredaFile,
        characterId: 'sunbringer',
        characterMember: 'eldreda',
      );
      expect(job.copyWith(state: DownloadJobState.running).characterMember, 'eldreda');
      expect(job.restarted().characterMember, 'eldreda');
      expect(job.withWait(null).characterMember, 'eldreda');
      expect(
        job
            .pressedAgain(
              intent: DownloadIntent.install,
              subject: 'Beefier Eldreda',
              mod: eldredaPage,
              characterId: 'sunbringer',
              characterMember: null,
              turnOn: false,
            )
            .characterMember,
        isNull,
        reason: 'a new press takes over the filing, the whole agent included',
      );
    });
  });

  testWidgets("the import files the mod under the job's character, over the category and the folder name", (
    tester,
  ) async {
    await mount(tester);
    final result = await run(tester, characterId: 'anby');
    expect(result?.mods, ['Zhao Nicole']);
    expect(result?.characterId, 'anby');
    expect(characterOf('Zhao Nicole'), 'anby');
  });

  testWidgets("the category's character, when that is what the page showed", (tester) async {
    await mount(tester);
    await run(tester, characterId: 'ellen');
    expect(characterOf('Zhao Nicole'), 'ellen', reason: 'not Nicole, which the folder name reads as');
  });

  testWidgets('a page that names no character files the mod under Unassigned, not under the folder name', (
    tester,
  ) async {
    await mount(tester);
    const misc = GbMod(
      idRow: 900003,
      name: 'Zhao Nicole',
      category: GbCategoryRef(idRow: 29496, name: 'Other/Misc'),
    );
    final result = await run(tester, mod: misc, characterId: 'unknown');
    expect(result?.mods, ['Zhao Nicole']);
    expect(characterOf('Zhao Nicole'), isNull, reason: 'Unassigned, stored as absence; the name reads as Nicole');
    expect(temp.read('Zhao Nicole', '.zenith/metadata.json'), isNot(contains('"unknown"')),
        reason: 'the placeholder never reaches disk');
  });

  testWidgets('two files of one page with the same folder inside install side by side, the later one named after '
      'its variant', (tester) async {
    await mount(tester);
    const ellen = GbMod(idRow: 900010, name: 'Ellen Maid');
    final first = await run(
      tester,
      mod: ellen,
      file: const GbFile(idRow: 1, file: 'ellen_maid.zip', description: 'Default'),
      folder: 'Ellen Maid',
      characterId: 'ellen',
    );
    final second = await run(
      tester,
      seq: 2,
      mod: ellen,
      file: const GbFile(idRow: 2, file: 'ellen_maid_white.zip', description: 'White hair ver.'),
      folder: 'Ellen Maid',
      characterId: 'ellen',
    );
    final third = await run(
      tester,
      seq: 3,
      mod: ellen,
      file: const GbFile(idRow: 3, file: 'ellen_maid_white2.zip', description: 'White hair ver.'),
      folder: 'Ellen Maid',
      characterId: 'ellen',
    );

    expect(first?.mods, ['Ellen Maid']);
    expect(second?.mods, ['Ellen Maid (White hair ver)'], reason: 'never skipped as already in the library');
    expect(third?.mods, ['Ellen Maid (White hair ver) (2)']);
    for (final mod in ['Ellen Maid', 'Ellen Maid (White hair ver)', 'Ellen Maid (White hair ver) (2)']) {
      expect(temp.has(mod, 'mod.ini'), isTrue, reason: mod);
      expect(characterOf(mod), 'ellen', reason: mod);
    }
  });

  group('the origin record', () {
    final older = GbFile(
      idRow: 41,
      file: 'ellen_v1.zip',
      description: 'White hair ver.',
      dateAdded: DateTime.utc(2026, 3, 1),
    );
    final newer = GbFile(idRow: 42, file: 'ellen_v2.zip', dateAdded: DateTime.utc(2026, 5, 1));
    final archived = GbFile(idRow: 43, file: 'ellen_v3.zip', dateAdded: DateTime.utc(2026, 6, 1), isArchived: true);
    final ellen = GbMod(idRow: 900030, name: 'Ellen Maid', files: [older, newer, archived]);

    Map<String, dynamic> baseOf(String mod) =>
        ((sidecarOf(mod)!['origin'] as Map)['downloads'] as List).first as Map<String, dynamic>;

    testWidgets("keeps the file's name and upload date beside its id", (tester) async {
      await mount(tester);
      await run(tester, mod: ellen, file: newer, folder: 'Ellen Maid', characterId: 'ellen');
      expect(
        baseOf('Ellen Maid'),
        allOf(
          containsPair('file_id', 42),
          containsPair('file_name', 'ellen_v2.zip'),
          containsPair('file_uploaded_at', '2026-05-01T00:00:00.000Z'),
        ),
      );
    });

    testWidgets('the newest file the page offers records no dismissal', (tester) async {
      await mount(tester);
      await run(tester, mod: ellen, file: newer, folder: 'Ellen Maid', characterId: 'ellen');
      expect(baseOf('Ellen Maid'), isNot(contains('updates_dismissed_until')),
          reason: 'an archived file is not on offer, so it is not passed over');
    });

    testWidgets('an older file is dismissed up to the newest the page offers', (tester) async {
      await mount(tester);
      await run(tester, mod: ellen, file: older, folder: 'Ellen Maid', characterId: 'ellen');
      expect(
        baseOf('Ellen Maid'),
        allOf(
          containsPair('updates_dismissed_until', '2026-05-01T00:00:00.000Z'),
          containsPair('version_label', 'White hair ver.'),
        ),
      );
    });
  });

  group('a patch into a mod the library has', () {
    /// Installs one archive with a one-texture patch for each of [mods], in that order. Nothing can be saved about the
    /// ones in [blocked], whose data folder is a file, so a patch can't go into them.
    Future<InstallResult> patchInto(WidgetTester tester, List<String> mods, {Set<String> blocked = const {}}) async {
      await mount(tester);
      late InstallResult result;
      await tester.runAsync(() async {
        for (final mod in mods) {
          temp.write(mod, '$mod.ini', '[TextureOverrideBody]\n');
          temp.write(mod, 'Textures/Body.dds', 'v1');
          if (blocked.contains(mod)) temp.write(mod, '.zenith', '');
          File(p.join(downloads.path, '$mod Fix', 'Textures', 'Body.dds'))
            ..createSync(recursive: true)
            ..writeAsStringSync('v2');
        }
        final folders = [for (final mod in mods) p.join(downloads.path, '$mod Fix')];
        final zip = zipOf(p.join(downloads.path, 'fix.zip'), 'unused');
        final step = await runArchiveInstall(
          context,
          ref,
          DownloadJob(
            seq: 1,
            request: DownloadRequest(url: Uri.parse('https://gamebanana.com/dl/1')),
            intent: DownloadIntent.install,
            subject: 'Ellen Fix',
            file: const GbFile(idRow: 1, file: 'fix.zip'),
            mod: const GbMod(idRow: 900040, name: 'Ellen Fix'),
            state: DownloadJobState.installing,
            result: DownloadResult(file: zip, totalBytes: zip.lengthSync()),
            prepared: PreparedInstall(
              folders: folders,
              duplicateAnswered: true,
              plan: ImportPlan(folders: folders, combine: false, combinedName: 'Fix'),
              destinations: {
                for (final mod in mods) '$mod Fix': InstallIntoMod(modId: mod, modName: mod, characterId: 'ellen'),
              },
            ),
          ),
        );
        result = (step as InstallEnds).result;
      });
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('ends with the patch applied and the mod it went into', (tester) async {
      final result = await patchInto(tester, ['Ellen Maid']);
      expect(temp.read('Ellen Maid', 'Textures/Body.dds'), 'v2');
      expect(result.mods, isEmpty);
      expect(result.patched, ['Ellen Maid']);
      expect(result.characterId, 'ellen');
      expect((result.failureKind, result.failure?.title), (NotificationKind.done, 'Patch applied'));
    });

    testWidgets('ends as the error when it could not go in', (tester) async {
      final result = await patchInto(tester, ['Ellen Maid'], blocked: {'Ellen Maid'});
      expect(temp.read('Ellen Maid', 'Textures/Body.dds'), 'v1');
      expect(result.patched, isEmpty);
      expect((result.failureKind, result.failure?.title), (NotificationKind.error, 'Nothing was changed'));
    });

    testWidgets('ends with the patch applied when another of its patches could not go in', (tester) async {
      final result = await patchInto(tester, ['Ellen Suit', 'Ellen Maid'], blocked: {'Ellen Suit'});
      expect(result.patched, ['Ellen Maid']);
      expect(result.failure?.title, 'Patch applied');
      expect([for (final lines in result.warnings) lines.title], ['Nothing was changed']);
    });
  });

  testWidgets("a folder name another page's mod has goes in under a name of its own, that mod untouched", (tester) async {
    await mount(tester);
    await run(
      tester,
      mod: const GbMod(idRow: 900020, name: 'Ellen Maid'),
      file: const GbFile(idRow: 1, file: 'ellen_maid.zip'),
      folder: 'Ellen Maid',
      characterId: 'ellen',
    );
    temp.write('Ellen Maid', 'mod.ini', 'theirs');
    final before = temp.read('Ellen Maid', '.zenith/metadata.json');
    final other = await run(
      tester,
      seq: 2,
      mod: const GbMod(idRow: 900021, name: 'Another Ellen Maid'),
      file: const GbFile(idRow: 2, file: 'another.zip', description: 'v2'),
      folder: 'Ellen Maid',
      characterId: 'anby',
    );
    expect(other?.mods, ['Ellen Maid (v2)']);
    expect(other?.failure, isNull);
    expect(other?.warnings, isEmpty);
    expect(temp.has('Ellen Maid (v2)', 'mod.ini'), isTrue);
    expect(characterOf('Ellen Maid (v2)'), 'anby');
    expect(temp.read('Ellen Maid', 'mod.ini'), 'theirs');
    expect(temp.read('Ellen Maid', '.zenith/metadata.json'), before);
  });

  testWidgets('a second file of one page goes in beside the first with no row of the first in Downloads', (tester) async {
    await mount(tester);
    const ellen = GbMod(idRow: 900010, name: 'Ellen Maid');
    temp.write('Ellen Maid', 'mod.ini', 'the first file');
    final second = await run(
      tester,
      mod: ellen,
      file: const GbFile(idRow: 2, file: 'ellen_maid_white.zip', description: 'White hair ver.'),
      folder: 'Ellen Maid',
      characterId: 'ellen',
    );
    expect(second?.mods, ['Ellen Maid (White hair ver)']);
    expect(temp.read('Ellen Maid', 'mod.ini'), 'the first file');
  });
}
