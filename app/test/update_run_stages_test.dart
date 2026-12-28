import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/models/installed_file.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_ingest.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/services/archive_service.dart';
import 'package:zenith/services/backup/snapshot_service.dart';
import 'package:zenith/services/download/download_handle.dart';
import 'package:zenith/services/download/download_job.dart';
import 'package:zenith/services/download/download_queue.dart';
import 'package:zenith/services/download/download_request.dart';
import 'package:zenith/services/download/update_job.dart';
import 'package:zenith/services/space_shortfall.dart';
import 'package:zenith/services/update_apply/update_applier.dart';
import 'package:zenith/services/update_apply/update_layout.dart';
import 'package:zenith/services/update_apply/update_prepare.dart';
import 'package:zenith/services/update_apply/update_run_stages.dart';
import 'package:zenith/services/update_apply/update_write.dart';
import 'package:zenith/services/update_check.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/state_providers.dart';
import 'package:path/path.dart' as p;

import 'support/addon_record.dart';
import 'support/all_mods_harness.dart';
import 'support/breaking_snapshots.dart';
import 'support/held_write.dart';
import 'support/localized_harness.dart';
import 'support/log_capture.dart';
import 'support/origin_shorthand.dart';
import 'support/recording_queue.dart';
import 'support/recording_service.dart';
import 'support/seeded_queue.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';
import 'support/update_jobs.dart';

/// An update run's two stages against a real library in a temp directory:
/// the unpack and preview with the questions it stops at,
/// and the write with what it reads again first (`docs/update-runs.md` §6 "Staleness at the write") and what came of each mod of the job.
void main() {
  const modName = 'Ellen';
  const ini = '[TextureOverrideBody]\nhash = 1\nps-t0 = ResourceBody\n\n[ResourceBody]\nfilename = Body.dds\n';

  late TempLibrary temp;
  late RecordingService service;
  late ProviderContainer container;
  late Directory archives;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_update_run_');
    service = RecordingService(temp);
    container = testContainer(overrides: service.overrides);
    addTearDown(container.dispose);
    archives = Directory(p.join(temp.root.path, 'archives'))..createSync();
  });

  File zip(String name, Map<String, String> files) {
    final archive = Archive();
    for (final entry in files.entries) {
      final bytes = entry.value.codeUnits;
      archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
    }
    return File(p.join(archives.path, name))..writeAsBytesSync(ZipEncoder().encode(archive));
  }

  File plainZip() => zip('plain.zip', {'Ellen/Ellen.ini': ini, 'Ellen/Body.dds': 'v2'});

  ModOrigin origin({List<String> folders = const [modName], List<ModDownload> patches = const []}) => originFixture(
        modId: 100,
        modIdConfidence: OriginConfidence.exact,
        fileId: 1,
        versionConfidence: OriginConfidence.exact,
        ingest: ModIngest(folders: folders),
        patches: patches,
      );

  Future<void> installed({ModOrigin? recorded}) async {
    temp.write(modName, 'Ellen.ini', ini);
    temp.write(modName, 'Body.dds', 'v1');
    await temp.writeOrigin(modName, recorded ?? origin());
  }

  /// The job as the queue hands it to the unpack lane: its file landed as [archive].
  /// By default it is Ellen's base, picked while its record named the file [origin] records.
  DownloadJob landed(File archive, {List<UpdateMod>? mods, DateTime? published}) => DownloadJob(
        seq: 1,
        request: DownloadRequest(url: Uri.parse('https://gamebanana.com/dl/2')),
        intent: DownloadIntent.update,
        subject: modName,
        file: GbFile(idRow: 2, file: 'ellen2.zip', dateAdded: published),
        state: DownloadJobState.updating,
        updateStep: UpdateStep.unpacking,
        result: DownloadResult(file: archive, totalBytes: archive.lengthSync()),
        update: UpdateTask(mods: mods ?? [baseOf(modName, 100, heldFileId: 1)]),
      );

  /// The job as the queue hands it to the install lane, with what the unpack lane kept.
  DownloadJob unpacked(DownloadJob job, UpdateStageReady ready) =>
      job.copyWith(updateStep: UpdateStep.writing, prepared: ready.prepared);

  Future<void> deleteKept(Object? kept) => ArchiveService.deleteExtraction((kept! as UpdateRunKept).unpackedFolders);

  Future<UpdateStageReady> prepared(DownloadJob job, {ProviderContainer? within}) async {
    final result = await prepareUpdateJob(within ?? container, job);
    expect(result, isA<UpdateStageReady>());
    final ready = result as UpdateStageReady;
    addTearDown(() => deleteKept(ready.prepared));
    return ready;
  }

  UpdateModResult resultFor(UpdateStageResult result, String modId) => switch (result) {
        UpdateStageWritten(:final results) ||
        UpdateStageSkipped(:final results) ||
        UpdateStageFailed(:final results) =>
          results.firstWhere((r) => r.mod.modId == modId),
        _ => fail('$result carries no results'),
      };

  test('a plain update is unpacked, previewed and written, and the archive goes once unpacked', () async {
    await installed();
    final archive = plainZip();
    final job = landed(archive);

    final ready = await prepared(job);
    expect(archive.existsSync(), isFalse);
    expect(temp.read(modName, 'Body.dds'), 'v1', reason: 'nothing is written before the write');

    final written = await writeUpdateJob(container, unpacked(job, ready));
    expect((written as UpdateStageWritten).outcome, JobOutcome.updated);
    expect(resultFor(written, modName).end, UpdateModEnd.written);
    expect(temp.read(modName, 'Body.dds'), 'v2');
    expect(temp.snapshotsOf(modName), hasLength(1));
  });

  test('a file for a patch whose page has two patches in the folder is refused with why, before anything is unpacked',
      () async {
    await installed(recorded: origin(patches: [patchFixture(modId: 700, fileId: 20), patchFixture(modId: 700, fileId: 30)]));
    final archive = zip('fix.zip', {'Ellen Fix/Body.dds': 'fix v2'});

    final result = await prepareUpdateJob(container, landed(archive, mods: [patchOf(modName, 700, heldFileId: 20)]));

    expect((result as UpdateStageFailed).failure.kind, UpdateFailureKind.twoPatchesOfPage);
    expect(temp.read(modName, 'Body.dds'), 'v1');
  });

  group('the unpack stops at a question', () {
    test('a patch-shaped download, which is never written', () async {
      await installed();
      final result = await prepareUpdateJob(container, landed(zip('patch.zip', {'Ellen Fix/Ellen.ini': ini})));
      final asks = result as UpdateStageAsks;
      addTearDown(() => deleteKept(asks.prepared));
      expect(asks.wait.question, UpdateQuestionKind.patchShaped);
      expect((asks.prepared! as UpdateRunKept).unpackedFolders, isNotEmpty,
          reason: 'the job holds its unpacked folders while it waits');
      expect(temp.read(modName, 'Body.dds'), 'v1');
    });

    test('a patch-shaped file of several folders is not asked about, since no answer could place it, and the write refuses it',
        () async {
      await installed();
      final job = landed(zip('parts.zip', {'Part1/Ellen.ini': ini, 'Part2/Extra.ini': ini}));
      final asks = await prepareUpdateJob(container, job) as UpdateStageAsks;
      addTearDown(() => deleteKept(asks.prepared));
      expect(asks.wait.question, UpdateQuestionKind.folders);
      final kept = asks.prepared! as UpdateRunKept;
      final both = kept.withPickedFolders([for (final choice in kept.foldersQuestion!.choices) choice.path]);

      final ready = await prepareUpdateJob(container, job.copyWith(prepared: both));
      expect(ready, isA<UpdateStageReady>(), reason: 'no patch question is asked');
      final result = await writeUpdateJob(container, unpacked(job, ready as UpdateStageReady));
      expect((result as UpdateStageFailed).failure.kind, UpdateFailureKind.refused);
      expect(resultFor(result, modName).end, UpdateModEnd.refused);
      expect(temp.read(modName, 'Body.dds'), 'v1', reason: 'never written by the wipe');
      expect(temp.read(modName, 'Ellen.ini'), ini);
    });

    test("which folder a patch's own update is, and the write takes only the picked one", () async {
      temp.write(modName, 'Glow.dds', 'glow v1');
      await installed(
        recorded: origin(patches: [
          patchFixture(
            modId: 700,
            fileId: 20,
            files: const [InstalledFile(path: 'Glow.dds', role: InstalledFileRole.added)],
          ),
        ]),
      );
      final job = landed(
        zip('glow.zip', {'White/Glow.dds': 'white', 'Black/Glow.dds': 'black'}),
        mods: [patchOf(modName, 700, heldFileId: 20)],
      );
      final asks = await prepareUpdateJob(container, job) as UpdateStageAsks;
      addTearDown(() => deleteKept(asks.prepared));
      expect(asks.wait.question, UpdateQuestionKind.folders);
      expect(temp.read(modName, 'Glow.dds'), 'glow v1');

      // Each answer in turn, so a write that ignores the pick can't pass by the order the disk lists the folders in.
      final kept = asks.prepared! as UpdateRunKept;
      for (final (name, content) in [('White', 'white'), ('Black', 'black')]) {
        await temp.writeOrigin(modName, origin(patches: [
          patchFixture(
            modId: 700,
            fileId: 20,
            files: const [InstalledFile(path: 'Glow.dds', role: InstalledFileRole.added)],
          ),
        ]));
        final folder = kept.foldersQuestion!.choices.firstWhere((choice) => choice.name == name).path;
        final ready = await prepareUpdateJob(container, job.copyWith(prepared: kept.withPickedFolders([folder])));
        final written = await writeUpdateJob(container, unpacked(job, ready as UpdateStageReady));
        expect((written as UpdateStageWritten).outcome, JobOutcome.updated);
        expect(temp.read(modName, 'Glow.dds'), content);
        expect(temp.read(modName, 'Body.dds'), 'v1', reason: 'the mod under the patch stays');
        final recorded = (await service.readModOrigin(modName))!;
        expect(recorded.patches.single.fileId, 2);
        expect(recorded.base!.fileId, 1);
      }
    });

    test('a patch in the folder that nothing records', () async {
      await installed(recorded: origin(patches: [patchFixture(fileId: 9)]));
      final result = await prepareUpdateJob(container, landed(plainZip()));
      final asks = result as UpdateStageAsks;
      addTearDown(() => deleteKept(asks.prepared));
      expect(asks.wait.question, UpdateQuestionKind.unrecordedPatch);
    });

    final sevenZip = ['7z', '7za'].map((tool) {
      try {
        final which = Process.runSync('which', [tool]);
        return which.exitCode == 0 ? which.stdout.toString().trim() : null;
      } catch (_) {
        return null;
      }
    }).whereType<String>().firstOrNull;

    test('a folders question drops a pick kept from before it, whose paths name another unpack', () async {
      await installed();
      final job = landed(zip('two.zip', {'A/A.ini': ini, 'B/B.ini': ini}))
          .copyWith(prepared: const UpdateRunKept(pickedFolders: ['/elsewhere/A']));
      final asks = await prepareUpdateJob(container, job) as UpdateStageAsks;
      addTearDown(() => deleteKept(asks.prepared));
      expect(asks.wait.question, UpdateQuestionKind.folders);
      final kept = asks.prepared! as UpdateRunKept;
      expect(kept.foldersQuestion, isNotNull);
      expect(kept.pickedFolders, isNull);
    });

    test('reading which mods are left out logs no skip for a first mod that is not there; the stage that skips it does', () async {
      final capture = LogCapture.install();
      int notThere() => capture.withMessage('update skipped, the mod is not there').length;
      final job = landed(plainZip());

      expect(await modsLeftOut(container, job), isEmpty);
      expect(notThere(), 0);
      expect((await prepareUpdateJob(container, job) as UpdateStageSkipped).reason, UpdateSkipReason.modGone);
      expect(notThere(), 1);
    });

    test('a locked archive, before anything is unpacked, and the archive is kept for the password', () async {
      await installed();
      final source = Directory(p.join(temp.root.path, 'src', modName))..createSync(recursive: true);
      File(p.join(source.path, 'Ellen.ini')).writeAsStringSync(ini);
      final archive = p.join(archives.path, 'locked.7z');
      final made = Process.runSync(sevenZip!, ['a', '-pSECRET-1', '-mhe=on', archive, source.path]);
      expect(made.exitCode, 0, reason: made.stderr.toString());

      final result = await prepareUpdateJob(container, landed(File(archive)));
      expect((result as UpdateStageAsks).wait.question, UpdateQuestionKind.password);
      expect(result.wait.passwordFailed, isFalse);
      expect(File(archive).existsSync(), isTrue);
    }, skip: sevenZip == null ? 'no 7-Zip on this system' : false);
  });

  group('the unpack fails', () {
    test('an archive that is not one stays, and the failure is the mod\'s own', () async {
      await installed();
      final broken = File(p.join(archives.path, 'broken.zip'))..writeAsStringSync('not a zip');
      final failure = ((await prepareUpdateJob(container, landed(broken))) as UpdateStageFailed).failure;
      expect(failure.kind, UpdateFailureKind.unpackFailed);
      expect(failure.haltsRun, isFalse);
      expect(broken.existsSync(), isTrue);
    });

    test('an unpack with no mod folder in it fails as nothing to install, and its directory goes', () async {
      await installed();
      // An empty zip is refused by the extractor itself; this is the unpack such an archive would leave.
      final root = Directory.systemTemp.createTempSync('zzz_archive_extract_empty_');
      final job = landed(plainZip()).copyWith(
        prepared: UpdateRunKept(unpacked: UpdateUnpacked(root: root, folders: const [], archiveMd5: null)),
      );
      final result = await prepareUpdateJob(container, job);
      expect((result as UpdateStageFailed).failure.kind, UpdateFailureKind.nothingToInstall);
      expect(root.existsSync(), isFalse);
    });
  });

  group('at the write', () {
    test('an unpack that is gone fails before anything is turned off or cleared', () async {
      await installed();
      final job = landed(plainZip());
      final ready = await prepared(job);
      await deleteKept(ready.prepared);

      final result = await writeUpdateJob(container, unpacked(job, ready));
      final failure = (result as UpdateStageFailed).failure;
      expect(failure.kind, UpdateFailureKind.unpackGone);
      expect(failure.haltsRun, isFalse);
      expect(temp.read(modName, 'Body.dds'), 'v1');
      expect(temp.snapshotsOf(modName), isEmpty);
    });

    test('a mod gone from the library is skipped, and nothing is written', () async {
      await installed();
      final job = landed(plainZip());
      final ready = await prepared(job);
      temp.deleteMod(modName);

      final result = await writeUpdateJob(container, unpacked(job, ready));
      expect((result as UpdateStageSkipped).reason, UpdateSkipReason.modGone);
      expect(temp.has(modName, 'Body.dds'), isFalse);
    });

    test('a folder renamed meanwhile is skipped as renamed, and nothing is written', () async {
      await installed();
      final uid = (await container.read(libraryProvider.future)).firstWhere((m) => m.id == modName).uid;
      expect(uid, isNotNull, reason: 'a scanned mod has a uid');
      final job = landed(plainZip(),
          mods: [UpdateMod(modId: modName, layer: const DownloadKey.base(100), uid: uid, heldFileId: 1)]);
      final ready = await prepared(job);

      temp.modFolder(modName).renameSync(p.join(temp.mods.path, 'Ellen Renamed'));
      container.invalidate(libraryProvider);

      final result = await writeUpdateJob(container, unpacked(job, ready));
      expect((result as UpdateStageSkipped).reason, UpdateSkipReason.folderRenamed);
      expect(temp.read('Ellen Renamed', 'Body.dds'), 'v1');
    });

    test('a verdict changed since the unpack is a new question', () async {
      await installed();
      final job = landed(zip('two.zip', {'Ellen/Ellen.ini': ini, 'Ellen/Body.dds': 'v2', 'Extras/Other.ini': ini}));
      final ready = await prepared(job);
      // Restored to a version recorded with other folders while the job waited.
      await temp.writeOrigin(modName, origin(folders: const ['Ellen Old']));

      final result = await writeUpdateJob(container, unpacked(job, ready));
      expect((result as UpdateStageAsks).wait.question, UpdateQuestionKind.folders);
      expect(temp.read(modName, 'Body.dds'), 'v1');

      // The question carries what the picker offers, and the pick goes back through the same unpack.
      final kept = result.prepared! as UpdateRunKept;
      addTearDown(() => deleteKept(kept));
      final question = kept.foldersQuestion!;
      expect(question.problem, UpdateLayoutProblem.layoutChanged);
      expect([for (final c in question.choices) c.name], unorderedEquals(['Ellen', 'Extras']));
      final ellen = question.choices.firstWhere((c) => c.name == 'Ellen').path;
      final picked = kept.withPickedFolders([ellen]);
      expect(picked.foldersQuestion, isNull, reason: 'an answered question is no longer kept');
      final again = await prepareUpdateJob(container, job.copyWith(prepared: picked));
      expect(again, isA<UpdateStageReady>());
    });

    test("a write tells the queue the part it has started, and a mod that was off is never 'linked in'", () async {
      await installed();
      final job = landed(plainZip());
      final ready = await prepared(job);
      final writing = unpacked(job, ready);
      final seeded = testContainer(
        overrides: [...service.overrides, downloadQueueProvider.overrideWith(() => SeededQueue([writing]))],
      );
      addTearDown(seeded.dispose);
      final steps = <UpdateWriteStep>[];
      seeded.listen(downloadQueueProvider, (_, jobs) {
        final step = jobs.single.writing?.step;
        if (step != null && (steps.isEmpty || steps.last != step)) steps.add(step);
      });

      await writeUpdateJob(seeded, writing);
      expect(steps, [UpdateWriteStep.savingSnapshot, UpdateWriteStep.replacingFiles]);
    });

    // Every run's seconds per stage, for any later measurement to read (docs/update-runs.md §4.5).
    test('a write logs the seconds of each of its steps and of the whole write, with the mod', () async {
      final capture = LogCapture.install();
      await installed();
      expect(await service.activateMod(modName), isTrue, reason: 'a mod that is on is linked again, its last step');
      final job = landed(plainZip());
      final ready = await prepared(job);

      expect(await writeUpdateJob(container, unpacked(job, ready)), isA<UpdateStageWritten>());
      final ended = capture.withMessage('update stage ended');
      expect([for (final r in ended) r.fields['stage']], ['snapshot', 'wipe_and_copy', 'link_and_prune', 'write']);
      for (final r in ended) {
        final stage = r.fields['stage'];
        expect(r.source, 'update', reason: '$stage');
        expect(r.fields['mod'], modName, reason: '$stage');
        expect(r.fields['seconds'], allOf(isA<num>(), greaterThanOrEqualTo(0)), reason: '$stage');
      }
    });

    test('a folder the host passes as being written is skipped', () async {
      await installed();
      final job = landed(plainZip());
      final ready = await prepared(job);

      final result = await writeUpdateJob(container, unpacked(job, ready), skip: {modName});
      expect((result as UpdateStageSkipped).reason, UpdateSkipReason.beingWritten);
      expect(temp.read(modName, 'Body.dds'), 'v1');
    });

    test('a folder something else started writing is skipped, read by the stage itself', () async {
      await installed();
      final job = landed(plainZip());
      final ready = await prepared(job);
      final restore = holdWrite(container, modName);

      final result = await writeUpdateJob(container, unpacked(job, ready));
      await restore.release();
      expect((result as UpdateStageSkipped).reason, UpdateSkipReason.beingWritten);
      expect(temp.read(modName, 'Body.dds'), 'v1');
    });

    test('a mod whose update was ignored while the job waited is skipped, and nothing is written', () async {
      await installed();
      final job = landed(plainZip());
      final ready = await prepared(job);
      container.read(modUpdateChecksProvider.notifier).state = {
        modName: const UpdateCheck(
          outcome: UpdateOutcome.updateAvailable,
          dismissed: true,
          subject: DownloadKey.base(100),
        ),
      };

      final result = await writeUpdateJob(container, unpacked(job, ready));
      expect((result as UpdateStageSkipped).reason, UpdateSkipReason.ignoredMeanwhile);
      expect(temp.read(modName, 'Body.dds'), 'v1');
    });

    test('a dismissal on the sidecar that reaches the picked file is an Ignore too, and it is kept', () async {
      await installed();
      final until = DateTime.utc(2026, 3, 1);
      final job = landed(plainZip(), published: until);
      final ready = await prepared(job);
      await temp.writeOrigin(modName, origin().copyBase(updatesDismissedUntil: until));

      final result = await writeUpdateJob(container, unpacked(job, ready));
      expect((result as UpdateStageSkipped).reason, UpdateSkipReason.ignoredMeanwhile);
      expect(temp.read(modName, 'Body.dds'), 'v1');
      expect((await service.readModOrigin(modName))?.updatesDismissedUntil, until);
    });

    group('a dismissal is read against the one the layer held at the press', () {
      final jan1 = DateTime.utc(2026, 1, 1);
      final jan5 = DateTime.utc(2026, 1, 5);

      // SFW v2 of Jan 1 and NSFW v2 of Jan 5 were ignored, NSFW v3 brought the mod back, and the user picked SFW v2.
      Future<DownloadJob> pickedOverIgnore() async {
        await installed(recorded: origin().copyBase(updatesDismissedUntil: jan5));
        final job = landed(
          plainZip(),
          published: jan1,
          mods: [UpdateMod(modId: modName, layer: const DownloadKey.base(100), heldFileId: 1, heldDismissedUntil: jan5)],
        );
        return unpacked(job, await prepared(job));
      }

      test('one already there at the press is not an Ignore: the picked file is written', () async {
        final result = await writeUpdateJob(container, await pickedOverIgnore());
        expect(result, isA<UpdateStageWritten>());
        expect(temp.read(modName, 'Body.dds'), 'v2');
      });

      test('one raised since the press is, and it is kept', () async {
        final job = await pickedOverIgnore();
        final feb2 = DateTime.utc(2026, 2, 2);
        await temp.writeOrigin(modName, origin().copyBase(updatesDismissedUntil: feb2));

        final result = await writeUpdateJob(container, job);
        expect((result as UpdateStageSkipped).reason, UpdateSkipReason.ignoredMeanwhile);
        expect(temp.read(modName, 'Body.dds'), 'v1');
        expect((await service.readModOrigin(modName))?.updatesDismissedUntil, feb2);
      });
    });

    group("an update the user had ignored, pressed in the one-mod window (docs/update-checks.md: still installable)", () {
      final ignoredUntil = DateTime.utc(2026, 3, 1);
      const ignoredVerdict = UpdateCheck(
        outcome: UpdateOutcome.updateAvailable,
        dismissed: true,
        subject: DownloadKey.base(100),
      );

      // The verdict dismisses the layer, and the sidecar holds the Ignore the press was made over.
      Future<DownloadJob> pressedOverIgnore() async {
        await installed(recorded: origin().copyBase(updatesDismissedUntil: ignoredUntil));
        container.read(modUpdateChecksProvider.notifier).state = {modName: ignoredVerdict};
        final job = landed(
          plainZip(),
          published: ignoredUntil,
          mods: [UpdateMod(modId: modName, layer: const DownloadKey.base(100), heldFileId: 1, heldDismissedUntil: ignoredUntil)],
        );
        return unpacked(job, await prepared(job));
      }

      test('ignored before the press: the picked file is written', () async {
        final result = await writeUpdateJob(container, await pressedOverIgnore());
        expect(resultFor(result, modName).end, UpdateModEnd.written);
        expect(temp.read(modName, 'Body.dds'), 'v2');
      });

      test('ignored again after the press: skipped, and nothing is written', () async {
        final job = await pressedOverIgnore();
        final raised = DateTime.utc(2026, 4, 1);
        await temp.writeOrigin(modName, origin().copyBase(updatesDismissedUntil: raised));

        final result = await writeUpdateJob(container, job);
        expect((result as UpdateStageSkipped).reason, UpdateSkipReason.ignoredMeanwhile);
        expect(temp.read(modName, 'Body.dds'), 'v1');
      });

      test('not ignored at the press and ignored after it: skipped, and nothing is written', () async {
        await installed();
        final job = landed(plainZip(), published: ignoredUntil);
        final ready = await prepared(job);
        await temp.writeOrigin(modName, origin().copyBase(updatesDismissedUntil: ignoredUntil));
        container.read(modUpdateChecksProvider.notifier).state = {modName: ignoredVerdict};

        final result = await writeUpdateJob(container, unpacked(job, ready));
        expect((result as UpdateStageSkipped).reason, UpdateSkipReason.ignoredMeanwhile);
        expect(temp.read(modName, 'Body.dds'), 'v1');
      });
    });

    group('a mod that became an addon while the job waited is left out,', () {
      test('before anything is unpacked', () async {
        await installed();
        await recordAsAddon(container, modName);
        final archive = plainZip();

        final result = await prepareUpdateJob(container, landed(archive));

        expect((result as UpdateStageSkipped).reason, UpdateSkipReason.nowAddon);
        expect(resultFor(result, modName).skipReason, UpdateSkipReason.nowAddon);
        expect(archive.existsSync(), isTrue);
      });

      test('and at the write', () async {
        await installed();
        final job = landed(plainZip());
        final ready = await prepared(job);
        await recordAsAddon(container, modName);

        final result = await writeUpdateJob(container, unpacked(job, ready));

        expect((result as UpdateStageSkipped).reason, UpdateSkipReason.nowAddon);
        expect(temp.read(modName, 'Body.dds'), 'v1');
        expect(temp.snapshotsOf(modName), isEmpty);
      });

      test('a reinstall too, whatever file it has now', () async {
        await installed();
        await recordAsAddon(container, modName);
        final job = landed(plainZip()).copyWith(
          update: UpdateTask(kind: UpdateKind.reinstall, mods: [baseOf(modName, 100, heldFileId: 2)]),
        );

        expect((await prepareUpdateJob(container, job) as UpdateStageSkipped).reason, UpdateSkipReason.nowAddon);
      });
    });

    group('a reinstall', () {
      DownloadJob reinstallOf(File archive) => landed(archive).copyWith(
            update: UpdateTask(kind: UpdateKind.reinstall, mods: [baseOf(modName, 100, heldFileId: 2)]),
          );

      test('is written and settles as reinstalled, its record and its Ignore kept', () async {
        final ignored = DateTime.utc(2026, 5, 1);
        await installed(recorded: origin().copyBase(fileId: 2, updatesDismissedUntil: ignored));
        final job = reinstallOf(plainZip());

        final result = await writeUpdateJob(container, unpacked(job, await prepared(job)));
        expect((result as UpdateStageWritten).outcome, JobOutcome.reinstalled);
        expect(temp.read(modName, 'Body.dds'), 'v2');
        final record = await service.readModOrigin(modName);
        expect(record?.fileId, 2);
        expect(record?.updatesDismissedUntil, ignored);
      });

      test("is not refused by its archive's group, which it does not look for", () async {
        // A sibling of the same group, on an older file, records the same folder: an update would refuse both claimants.
        const grouped = ModIngest(folders: [modName], siblingGroup: 'g1');
        await installed(recorded: origin().copyBase(fileId: 2).copyWith(ingest: grouped));
        temp.write('Ellen Copy', 'Ellen.ini', ini);
        await temp.writeOrigin('Ellen Copy', origin().copyWith(ingest: grouped));
        final job = reinstallOf(plainZip());

        final result = await writeUpdateJob(container, unpacked(job, await prepared(job)));
        expect((result as UpdateStageWritten).outcome, JobOutcome.reinstalled);
        expect(temp.read(modName, 'Body.dds'), 'v2');
      });

      test('whose layer names another file than at the press is skipped, and nothing is written', () async {
        await installed(recorded: origin().copyBase(fileId: 2));
        final job = reinstallOf(plainZip());
        final ready = await prepared(job);
        // An older snapshot restored meanwhile: the record names the file it held then.
        await temp.writeOrigin(modName, origin());
        temp.write(modName, 'Body.dds', 'v0');

        final result = await writeUpdateJob(container, unpacked(job, ready));
        expect((result as UpdateStageSkipped).reason, UpdateSkipReason.fileChanged);
        expect(temp.read(modName, 'Body.dds'), 'v0');
      });
    });

    test('a layer that named no file at the press and names one now is already updated, not written back', () async {
      // Marked current by date: the record names no file.
      await installed(
        recorded: originFixture(
          modId: 100,
          modIdConfidence: OriginConfidence.exact,
          ingest: const ModIngest(folders: [modName]),
        ),
      );
      final job = landed(plainZip(), mods: [baseOf(modName, 100)]);
      final ready = await prepared(job);
      // A newer file through the one-mod window, which records it and drops the folder's verdict.
      await temp.writeOrigin(modName, origin().copyBase(fileId: 3));
      temp.write(modName, 'Body.dds', 'v3');

      final result = await writeUpdateJob(container, unpacked(job, ready));
      expect((result as UpdateStageSkipped).reason, UpdateSkipReason.alreadyUpdated);
      expect(temp.read(modName, 'Body.dds'), 'v3');
    });

    test('a write by something else that starts after the stage began reading skips the folder', () async {
      await installed();
      final job = landed(plainZip());
      final ready = await prepared(job);

      final result = writeUpdateJob(container, unpacked(job, ready));
      // Started and ended while the stage reads, so it is neither running at the folder's turn nor seen by the reads
      // that came before it landed.
      await whileWritingMod(container, modName, () async {});
      expect(container.read(modWritesInProgressProvider), isEmpty, reason: 'the other write has ended');

      expect(((await result) as UpdateStageSkipped).reason, UpdateSkipReason.beingWritten);
      expect(temp.read(modName, 'Body.dds'), 'v1');
    });

    test("a base and then its patch, picked in one press, both write: the run's own write is not something else's",
        () async {
      const patchPage = 605460;
      final patchFiles = [const InstalledFile(path: 'Body.dds', role: InstalledFileRole.replaced)];
      await installed(
        recorded: originFixture(
          modId: 100,
          modIdConfidence: OriginConfidence.exact,
          fileId: 1,
          versionConfidence: OriginConfidence.exact,
          ingest: const ModIngest(folders: [modName], patchFiles: ['Body.dds']),
          patches: [patchFixture(fileId: 9, files: patchFiles)],
        ),
      );

      final base = landed(plainZip());
      final baseResult = await writeUpdateJob(container, unpacked(base, await prepared(base)));
      expect(resultFor(baseResult, modName).end, UpdateModEnd.written);

      // The folder's next job is unpacked and written only once the base's job has ended.
      final patch = landed(zip('fix.zip', {'Fix/Body.dds': 'p2'}), mods: [patchOf(modName, patchPage, heldFileId: 9)]);
      final patchResult = await writeUpdateJob(container, unpacked(patch, await prepared(patch)));
      expect(resultFor(patchResult, modName).end, UpdateModEnd.written);
      expect(temp.read(modName, 'Body.dds'), 'p2');
    });

    test('a layer written by something else meanwhile is skipped as already updated, not written back', () async {
      await installed();
      final job = landed(plainZip(), mods: [const UpdateMod(modId: modName, layer: DownloadKey.base(100), heldFileId: 1)]);
      final ready = await prepared(job);
      // A newer file written through the one-mod window: the record moves on and the folder's mark goes.
      await temp.writeOrigin(modName, origin().copyBase(fileId: 3));
      temp.write(modName, 'Body.dds', 'v3');

      final result = await writeUpdateJob(container, unpacked(job, ready));
      expect((result as UpdateStageSkipped).reason, UpdateSkipReason.alreadyUpdated);
      expect(resultFor(result, modName).alongWith, isNull);
      expect(temp.read(modName, 'Body.dds'), 'v3');
    });

    test('a layer whose record changed while the verdict still offers the update is written', () async {
      await installed();
      final job = landed(plainZip(), mods: [const UpdateMod(modId: modName, layer: DownloadKey.base(100), heldFileId: 1)]);
      final ready = await prepared(job);
      // Restored to an older file meanwhile: the update is still wanted.
      await temp.writeOrigin(modName, origin().copyBase(fileId: 0));
      container.read(modUpdateChecksProvider.notifier).state = {
        modName: const UpdateCheck(outcome: UpdateOutcome.updateAvailable, subject: DownloadKey.base(100)),
      };

      final result = await writeUpdateJob(container, unpacked(job, ready));
      expect(result, isA<UpdateStageWritten>());
      expect(temp.read(modName, 'Body.dds'), 'v2');
    });

    test('a mod another job of the run wrote reads as updated along with that job\'s mod', () async {
      await installed();
      final job = landed(plainZip());
      final ready = await prepared(job);
      final writing = unpacked(job, ready);
      final other = updateJob(5, state: DownloadJobState.done, mods: [baseOf('Miyabi', 100), baseOf(modName, 100)])
          .copyWith(modResults: [UpdateModResult.written(baseOf('Miyabi', 100)), UpdateModResult.written(baseOf(modName, 100))]);
      final seeded = testContainer(
        overrides: [...service.overrides, downloadQueueProvider.overrideWith(() => SeededQueue([other, writing]))],
      );
      addTearDown(seeded.dispose);
      // That job's write recorded the file this job holds.
      await temp.writeOrigin(modName, origin().copyBase(fileId: 2));

      final result = await writeUpdateJob(seeded, writing);
      expect((result as UpdateStageSkipped).reason, UpdateSkipReason.alreadyUpdated);
      expect(resultFor(result, modName).alongWith, 'Miyabi');
      expect(temp.read(modName, 'Body.dds'), 'v1');
    });

    test('a patch layer\'s write keeps the verdict it drops as the mark it removed', () async {
      const patchPage = 605460;
      temp.write(modName, 'Ellen.ini', ini);
      temp.write(modName, 'Body.dds', 'v1');
      await temp.writeOrigin(
        modName,
        origin(patches: [
          patchFixture(fileId: 9, files: const [InstalledFile(path: 'Body.dds', role: InstalledFileRole.replaced)]),
        ]),
      );
      const verdict = UpdateCheck(outcome: UpdateOutcome.updateAvailable, subject: DownloadKey.patch(patchPage));
      container.read(modUpdateChecksProvider.notifier).state = {modName: verdict};
      final job = landed(zip('fix.zip', {'Fix/Body.dds': 'p2'}), mods: [patchOf(modName, patchPage, heldFileId: 9)]);
      final ready = await prepared(job);

      final result = await writeUpdateJob(container, unpacked(job, ready));
      final report = (result as UpdateStageWritten).report! as UpdateReport;
      expect(temp.read(modName, 'Body.dds'), 'p2');
      expect(report.removedMarks[modName], same(verdict), reason: 'the Updates row reads the same after the write');
      expect(container.read(modUpdateChecksProvider), isNot(contains(modName)));
    });

    group("a patch layer's write, on what the folder's verdict becomes:", () {
      const patchPage = 605460;
      const verdict = UpdateCheck(outcome: UpdateOutcome.updateAvailable, subject: DownloadKey.patch(patchPage));

      Future<DownloadJob> patchInstalled({UpdateKind kind = UpdateKind.update}) async {
        temp.write(modName, 'Ellen.ini', ini);
        temp.write(modName, 'Body.dds', 'v1');
        await temp.writeOrigin(
          modName,
          origin(patches: [
            patchFixture(fileId: 9, files: const [InstalledFile(path: 'Body.dds', role: InstalledFileRole.replaced)]),
          ]),
        );
        return landed(zip('fix.zip', {'Fix/Body.dds': 'p2', 'Fix/New.dds': 'n2'})).copyWith(
          update: UpdateTask(kind: kind, mods: [patchOf(modName, patchPage, heldFileId: 9)]),
        );
      }

      test('a reinstall leaves it as it was, and removes no mark', () async {
        final job = await patchInstalled(kind: UpdateKind.reinstall);
        final ready = await prepared(job);
        container.read(modUpdateChecksProvider.notifier).state = {modName: verdict};

        final result = await writeUpdateJob(container, unpacked(job, ready));
        expect(temp.read(modName, 'Body.dds'), 'p2');
        expect(((result as UpdateStageWritten).report! as UpdateReport).removedMarks, isEmpty);
        expect(container.read(modUpdateChecksProvider)[modName], same(verdict));
      });

      test('one that broke part-way drops it and keeps it as the mark it removed', () async {
        final job = await patchInstalled();
        final breaking = testContainer(overrides: [
          ...service.overrides,
          snapshotServiceProvider.overrideWithValue(BreakingSnapshots(p.join(temp.root.path, 'backups'))),
        ]);
        addTearDown(breaking.dispose);
        final ready = await prepared(job, within: breaking);
        breaking.read(modUpdateChecksProvider.notifier).state = {modName: verdict};

        final result = await writeUpdateJob(breaking, unpacked(job, ready)) as UpdateStageFailed;
        expect(result.failure.kind, UpdateFailureKind.writtenPartway);
        expect((result.report! as UpdateReport).removedMarks[modName], same(verdict));
        expect(breaking.read(modUpdateChecksProvider), isNot(contains(modName)));
      }, testOn: 'linux');
    });

    test('no room for the snapshot halts the run, with both figures, and nothing is written', () async {
      await installed();
      final job = landed(plainZip());
      final ready = await prepared(job);

      final full = testContainer(overrides: [
        ...service.overrides,
        snapshotServiceProvider.overrideWithValue(
          SnapshotService(rootPath: p.join(temp.root.path, 'backups'), freeSpace: (_) async => 1),
        ),
      ]);
      addTearDown(full.dispose);
      final failure = ((await writeUpdateJob(full, unpacked(job, ready))) as UpdateStageFailed).failure;
      expect(failure.kind, UpdateFailureKind.noSpace);
      expect(failure.haltsRun, isTrue);
      expect(failure.shortfall?.availableBytes, 1);
      expect(failure.shortfall?.requiredBytes, greaterThan(1));
      expect(temp.read(modName, 'Body.dds'), 'v1');
    });
  });

  group('a write whose record could not be saved', () {
    test('for a base fails the mod, halts the run and keeps its update mark', () async {
      await installed();
      const verdict = UpdateCheck(outcome: UpdateOutcome.updateAvailable, subject: DownloadKey.base(100));
      container.read(modUpdateChecksProvider.notifier).state = {modName: verdict};
      final job = landed(plainZip());
      final ready = await prepared(job);
      service.failOriginWrites = true;

      final result = await writeUpdateJob(container, unpacked(job, ready));

      expect(temp.read(modName, 'Body.dds'), 'v2');
      final failure = resultFor(result, modName).failure!;
      expect((failure.kind, failure.haltsRun, failure.into), (UpdateFailureKind.notRecorded, true, null));
      expect(container.read(modUpdateChecksProvider)[modName], same(verdict));
      expect(temp.snapshotsOf(modName), hasLength(1), reason: 'History has the old files');
    });

    test('for a patch layer keeps the folder\'s verdict too', () async {
      const patchPage = 605460;
      temp.write(modName, 'Ellen.ini', ini);
      temp.write(modName, 'Body.dds', 'v1');
      await temp.writeOrigin(
        modName,
        origin(patches: [
          patchFixture(fileId: 9, files: const [InstalledFile(path: 'Body.dds', role: InstalledFileRole.replaced)]),
        ]),
      );
      const verdict = UpdateCheck(outcome: UpdateOutcome.updateAvailable, subject: DownloadKey.patch(patchPage));
      container.read(modUpdateChecksProvider.notifier).state = {modName: verdict};
      final job = landed(zip('fix.zip', {'Fix/Body.dds': 'p2'}), mods: [patchOf(modName, patchPage, heldFileId: 9)]);
      final ready = await prepared(job);
      service.failOriginWrites = true;

      final result = await writeUpdateJob(container, unpacked(job, ready));

      expect(resultFor(result, modName).failure!.kind, UpdateFailureKind.notRecorded);
      expect(container.read(modUpdateChecksProvider)[modName], same(verdict));
    });
  });

  test('how a folder\'s failed write is called: a copy that failed part-way and a snapshot halt the run', () {
    UpdateApplyResult failed(UpdateApplyFailure failure, {SpaceShortfall? room}) =>
        UpdateApplyResult.failed(failure, snapshotNoRoom: room);
    expect(updateFailureOf(failed(UpdateApplyFailure.copy), folderId: 'Ellen').kind, UpdateFailureKind.writtenPartway);
    expect(updateFailureOf(failed(UpdateApplyFailure.snapshot), folderId: 'Ellen').kind, UpdateFailureKind.snapshotFailed);
    final noRoom = updateFailureOf(
        failed(UpdateApplyFailure.snapshot, room: (requiredBytes: 9, availableBytes: 3)), folderId: 'Ellen');
    expect((noRoom.kind, noRoom.shortfall), (UpdateFailureKind.noSpace, (requiredBytes: 9, availableBytes: 3)));
    expect(updateFailureOf(failed(UpdateApplyFailure.layout), folderId: 'Ellen').kind, UpdateFailureKind.refused);
    final blocked = updateFailureOf(failed(UpdateApplyFailure.recordBlocked), folderId: 'Ellen');
    expect((blocked.kind, blocked.haltsRun), (UpdateFailureKind.recordBlocked, false), reason: 'one folder of its own');
    expect(updateFailureOf(failed(UpdateApplyFailure.diskFull), folderId: 'Ellen').kind, UpdateFailureKind.noSpace);
    for (final halting in [UpdateApplyFailure.copy, UpdateApplyFailure.snapshot]) {
      expect(updateFailureOf(failed(halting), folderId: 'Ellen').haltsRun, isTrue, reason: halting.name);
    }
  });

  group('the answers (docs/update-runs.md §6)', () {
    const patchIni = '[TextureOverrideBody]\nhash = 2\nps-t0 = ResourceBody\n\n[ResourceBody]\nfilename = Body.dds\n';
    final listed = DateTime.utc(2026, 4, 1);
    final picked = DateTime.utc(2026, 3, 1);

    /// Ellen's update whose file is a patch, picked from a check that listed a later file too, so its Ignore would dismiss up to [listed].
    /// [published] is the file list the job carries, the check's own by default.
    DownloadJob patchJob({List<GbFile>? published, DateTime? dismissUpTo}) {
      final job = landed(zip('patch.zip', {'Ellen Fix/Ellen.ini': patchIni}), published: picked);
      return job.copyWith(
        update: UpdateTask(
          mods: [baseOf(modName, 100, heldFileId: 1, dismissUpTo: dismissUpTo ?? listed)],
          published: published ?? [job.file, GbFile(idRow: 3, dateAdded: listed)],
        ),
      );
    }

    /// The patch question [job]'s unpack stops at, answered with [answer], and the preview made again with it.
    Future<UpdateStageReady> answered(DownloadJob job, UpdateModAnswer answer) async {
      final asks = await prepareUpdateJob(container, job) as UpdateStageAsks;
      addTearDown(() => deleteKept(asks.prepared));
      final kept = asks.prepared! as UpdateRunKept;
      final again = await prepareUpdateJob(container, job.copyWith(prepared: kept.withAnswer(asks.wait.modId!, answer)));
      expect(again, isA<UpdateStageReady>(), reason: 'an answered question is not asked again at the next preview');
      return again as UpdateStageReady;
    }

    test('the patch question is about the mod, and shows what its .ini asks for', () async {
      await installed();
      final asks = await prepareUpdateJob(container, patchJob()) as UpdateStageAsks;
      addTearDown(() => deleteKept(asks.prepared));
      expect(asks.wait.question, UpdateQuestionKind.patchShaped);
      expect(asks.wait.modId, modName);
      final finding = (asks.prepared! as UpdateRunKept).patchQuestion!;
      expect(finding.modId, modName);
      expect(finding.sources, hasLength(1));
      expect(finding.missing.map((name) => p.basename(name).toLowerCase()), contains('body.dds'));
    });

    test('Put it on top places the file as a patch layer, keeps the files, and dismisses the files listed on the base', () async {
      await installed();
      final job = patchJob();
      final ready = await answered(job, const PlaceAsPatch(modName));
      container.read(modUpdateChecksProvider.notifier).state = {
        modName: const UpdateCheck(outcome: UpdateOutcome.updateAvailable, subject: DownloadKey.base(100)),
      };

      final result = await writeUpdateJob(container, unpacked(job, ready));
      expect((result as UpdateStageWritten).outcome, JobOutcome.patchAdded);
      expect(resultFor(result, modName).patchAdded, isTrue);
      expect(temp.read(modName, 'Ellen.ini'), patchIni, reason: 'the patch went on top');
      expect(temp.read(modName, 'Body.dds'), 'v1', reason: 'placed, never written by the wipe');
      expect(temp.snapshotsOf(modName), hasLength(1), reason: 'snapshot first');

      final stack = (await service.readModOrigin(modName))!.downloads;
      expect(stack, hasLength(2));
      expect(stack.last.modId, 100);
      expect(stack.last.fileId, 2);
      expect(stack.last.modIdConfidence, OriginConfidence.exact);
      expect(stack.last.updatesDismissedUntil, listed, reason: 'the file listed above the pick was passed over');
      expect(stack.first.fileId, 1, reason: 'the base layer is the file it was');
      expect(stack.first.updatesDismissedUntil, listed, reason: 'the value Ignore writes: the newest file the check listed');

      expect(container.read(modUpdateChecksProvider).containsKey(modName), isFalse);
      expect((result.report! as UpdateReport).removedMarks.keys, [modName],
          reason: 'the row keeps the mark the write removed, so it reads "Patch added"');
    });

    test('the base dismissal is what Ignore writes for the check, whatever file list the job carries', () async {
      await installed();
      final check = UpdateCheck(
        outcome: UpdateOutcome.updateAvailable,
        subject: const DownloadKey.base(100),
        newerFiles: [GbFile(idRow: 2, dateAdded: picked), GbFile(idRow: 3, dateAdded: listed)],
      );
      final later = DateTime.utc(2026, 5, 1);
      // Not the check's own list: it holds a file published after the check listed its files.
      final job = patchJob(
        published: [GbFile(idRow: 2, dateAdded: picked), GbFile(idRow: 3, dateAdded: listed), GbFile(idRow: 4, dateAdded: later)],
        dismissUpTo: check.dismissableUpTo,
      );
      final ready = await answered(job, const PlaceAsPatch(modName));

      final result = await writeUpdateJob(container, unpacked(job, ready));
      expect((result as UpdateStageWritten).outcome, JobOutcome.patchAdded);
      final base = (await service.readModOrigin(modName))!.downloads.first;
      expect(base.updatesDismissedUntil, check.dismissableUpTo);
      expect(base.updatesDismissedUntil, isNot(later), reason: 'a file the check never listed is not dismissed');
    });

    test('a different mod has the patch put on top of it, marked as being written while it lands, and the mod keeps its mark',
        () async {
      await installed();
      temp.write('Miyabi', 'Ellen.ini', ini);
      temp.write('Miyabi', 'Body.dds', 'm1');
      await temp.writeOrigin('Miyabi', originFixture(modId: 200, modIdConfidence: OriginConfidence.exact, fileId: 7));
      final job = patchJob();
      final ready = await answered(job, const PlaceAsPatch('Miyabi'));
      container.read(modUpdateChecksProvider.notifier).state = {
        modName: const UpdateCheck(outcome: UpdateOutcome.updateAvailable, subject: DownloadKey.base(100)),
        'Miyabi': const UpdateCheck(outcome: UpdateOutcome.upToDate),
      };
      final marked = <Set<String>>[];
      container.listen(modWritesInProgressProvider, (_, next) => marked.add(next));

      final result = await writeUpdateJob(container, unpacked(job, ready));
      expect((result as UpdateStageSkipped).reason, UpdateSkipReason.patchAddedElsewhere);
      expect(resultFor(result, modName).patchedInto, 'Miyabi');
      expect(marked.any((writing) => writing.contains('Miyabi')), isTrue, reason: 'the second folder is marked for the write');
      expect(container.read(modWritesInProgressProvider), isEmpty);

      expect(temp.read('Miyabi', 'Ellen.ini'), patchIni);
      expect(temp.read('Miyabi', 'Body.dds'), 'm1');
      expect((await service.readModOrigin('Miyabi'))!.downloads.last.modId, 100);
      expect((result.report! as UpdateReport).undo.keys, [modName]);
      expect(temp.read(modName, 'Ellen.ini'), ini, reason: 'the mod the update was for is not written');
      expect(temp.snapshotsOf(modName), isEmpty);
      expect((await service.readModOrigin(modName))!.downloads.single.updatesDismissedUntil, isNull,
          reason: 'it keeps its update mark, as a skip does');
      expect(container.read(modUpdateChecksProvider).keys, [modName], reason: "the other mod's verdict named its old layers");
    });

    test('a patch for a mod that became an addon since the answer is not put into it, and says so', () async {
      await installed();
      temp.write('Miyabi', 'Ellen.ini', ini);
      final job = patchJob();
      final ready = await answered(job, const PlaceAsPatch('Miyabi'));
      await recordAsAddon(container, 'Miyabi');

      final result = await writeUpdateJob(container, unpacked(job, ready));

      expect((result as UpdateStageSkipped).reason, UpdateSkipReason.patchIntoAddon);
      expect(resultFor(result, modName).alongWith, 'Miyabi');
      expect(temp.read('Miyabi', 'Ellen.ini'), ini);
      expect(temp.snapshotsOf('Miyabi'), isEmpty);
    });

    test('a patch put into another mod whose record was not saved fails naming that mod', () async {
      await installed();
      temp.write('Miyabi', 'Ellen.ini', ini);
      await temp.writeOrigin('Miyabi', originFixture(modId: 200, modIdConfidence: OriginConfidence.exact, fileId: 7));
      final job = patchJob();
      final ready = await answered(job, const PlaceAsPatch('Miyabi'));
      service.failOriginWrites = true;

      final result = await writeUpdateJob(container, unpacked(job, ready));

      expect(temp.read('Miyabi', 'Ellen.ini'), patchIni);
      final failure = resultFor(result, modName).failure!;
      expect((failure.kind, failure.into), (UpdateFailureKind.notRecorded, 'Miyabi'));
      expect(temp.read(modName, 'Ellen.ini'), ini);
    });

    test('a reinstall put on top adds the file as a layer, keeps the Ignore on the base and records no other', () async {
      final ignored = DateTime.utc(2026, 5, 1);
      await installed(recorded: origin().copyBase(fileId: 2, updatesDismissedUntil: ignored));
      final job = landed(zip('patch.zip', {'Ellen Fix/Ellen.ini': patchIni}), published: picked).copyWith(
            update: UpdateTask(kind: UpdateKind.reinstall, mods: [baseOf(modName, 100, heldFileId: 2)]),
          );
      final ready = await answered(job, const PlaceAsPatch(modName));

      final result = await writeUpdateJob(container, unpacked(job, ready));

      expect(resultFor(result, modName).patchAdded, isTrue);
      expect(temp.read(modName, 'Ellen.ini'), patchIni);
      expect(temp.read(modName, 'Body.dds'), 'v1', reason: 'placed, never written by the wipe');
      expect(temp.snapshotsOf(modName), hasLength(1));
      final stack = (await service.readModOrigin(modName))!.downloads;
      expect([for (final layer in stack) layer.fileId], [2, 2]);
      expect(stack.first.updatesDismissedUntil, ignored);
      expect(stack.last.updatesDismissedUntil, isNull, reason: 'a reinstall passes nothing over');
    });

    test('a patch that lands while something else is writing its folder gets no Undo', () async {
      await installed();
      temp.write('Miyabi', 'Ellen.ini', ini);
      await temp.writeOrigin('Miyabi', originFixture(modId: 200, modIdConfidence: OriginConfidence.exact, fileId: 7));
      final job = patchJob();
      final ready = await answered(job, const PlaceAsPatch('Miyabi'));
      // Read ahead of the stage, so the first thing to name the folder is its placement, after the check that would skip it.
      await container.read(libraryProvider.future);
      final folder = p.join(temp.mods.path, 'Miyabi');
      HeldWrite? other;

      final result = await IOOverrides.runZoned(
        () => writeUpdateJob(container, unpacked(job, ready)),
        createDirectory: (path) {
          if (path == folder) other ??= holdWrite(container, 'Miyabi');
          return Zone.root.run(() => Directory(path));
        },
      );
      await other!.release();

      expect(resultFor(result, modName).patchedInto, 'Miyabi', reason: 'the write started before the other one was seen');
      expect(temp.read('Miyabi', 'Ellen.ini'), patchIni);
      expect(((result as UpdateStageSkipped).report! as UpdateReport).undo, isEmpty);
    });

    test('Update anyway at an unrecorded patch is kept, and the update is written', () async {
      await installed(recorded: origin(patches: [patchFixture(fileId: 9)]));
      final job = landed(plainZip());
      final ready = await answered(job, const UpdateAnyway());

      final result = await writeUpdateJob(container, unpacked(job, ready));
      expect((result as UpdateStageWritten).outcome, JobOutcome.updated);
      expect(temp.read(modName, 'Body.dds'), 'v2');
    });

    testWidgets('the press of Update N carries the dismissal Ignore writes for the check, and "Patch added" writes it on the base',
        (t) async {
      await t.runAsync(installed);
      final check = UpdateCheck(
        outcome: UpdateOutcome.updateAvailable,
        subject: const DownloadKey.base(100),
        newerFiles: [GbFile(idRow: 2, file: 'ellen2.zip', dateAdded: picked), GbFile(idRow: 3, file: 'ellen3.zip', dateAdded: listed)],
      );
      final queue = RecordingQueue();
      final ellen = ModInfo(id: modName, name: modName, characterId: 'ellen', isActive: false, origin: origin());
      final table = await pumpAllModsTable(t, [ellen], overrides: [downloadQueueProvider.overrideWith(() => queue), ...service.overrides]);
      table.read(modUpdateChecksProvider.notifier).state = {modName: check};
      await t.pumpAndSettle();
      // The list reads the mod's sidecar as it opens.
      await tapWithIo(t, find.widgetWithText(FilledButton, 'Update 1'));
      await t.tap(find.text('ellen2.zip'));
      await t.pumpAndSettle();
      await tapWithIo(t, find.widgetWithText(FilledButton, 'Update 1 mod'));

      final press = queue.pressed.single.single;
      expect(press.task.primary.dismissUpTo, check.dismissableUpTo, reason: 'read from the check when the press is made');

      final result = await t.runAsync(() async {
        final job = DownloadJob(
          seq: 1,
          request: DownloadRequest(url: Uri.parse('https://gamebanana.com/dl/${press.file.idRow}')),
          intent: DownloadIntent.update,
          subject: press.subject,
          file: press.file,
          state: DownloadJobState.updating,
          updateStep: UpdateStep.unpacking,
          result: DownloadResult(file: zip('patch.zip', {'Ellen Fix/Ellen.ini': patchIni}), totalBytes: 1),
          update: press.task,
        );
        // The stages run in the real event loop, through the library the test's own container reads from the disk.
        final asks = await prepareUpdateJob(container, job) as UpdateStageAsks;
        addTearDown(() => deleteKept(asks.prepared));
        final kept = (asks.prepared! as UpdateRunKept).withAnswer(modName, const PlaceAsPatch(modName));
        final ready = await prepareUpdateJob(container, job.copyWith(prepared: kept)) as UpdateStageReady;
        return writeUpdateJob(container, unpacked(job, ready));
      });
      expect((result! as UpdateStageWritten).outcome, JobOutcome.patchAdded);
      final base = (await t.runAsync(() => service.readModOrigin(modName)))!.downloads.first;
      expect(base.updatesDismissedUntil, check.dismissableUpTo);
    });

    test('a mod ignored while its job waited asks nothing and is not unpacked', () async {
      await installed();
      final archive = plainZip();
      container.read(modUpdateChecksProvider.notifier).state = {
        modName: const UpdateCheck(outcome: UpdateOutcome.updateAvailable, dismissed: true, subject: DownloadKey.base(100)),
      };

      final result = await prepareUpdateJob(container, landed(archive));
      expect((result as UpdateStageSkipped).reason, UpdateSkipReason.ignoredMeanwhile);
      expect(archive.existsSync(), isTrue, reason: 'it was never unpacked; the queue deletes it as the job ends');
    });
  });

  group('a job of several mods says what came of each', () {
    final published = DateTime(2026, 1, 1);
    const names = ['Ellen', 'Miyabi', 'Soukaku', 'Nicole'];

    ModOrigin groupOrigin(String name, {int fileId = 1}) => originFixture(
          modId: 100,
          modIdConfidence: OriginConfidence.exact,
          fileId: fileId,
          versionConfidence: OriginConfidence.exact,
          ingest: ModIngest(folders: [name], siblingGroup: 'g1'),
        );

    /// Ellen, Miyabi and Soukaku of one archive; Nicole is already on the file, so the group refuses her.
    Future<void> group({String bigOne = ''}) async {
      for (final name in names) {
        temp.write(name, '$name.ini', ini);
        temp.write(name, 'Body.dds', name == bigOne ? 'v1' * 40000 : 'v1');
        await temp.writeOrigin(name, groupOrigin(name, fileId: name == 'Nicole' ? 2 : 1));
      }
    }

    File groupZip() => zip('group.zip', {
          for (final name in names) ...{'$name/$name.ini': ini, '$name/Body.dds': 'v2'},
        });

    DownloadJob job(List<String> picked) => landed(
          groupZip(),
          mods: [for (final name in picked) baseOf(name, 100, heldFileId: name == 'Nicole' ? 2 : 1)],
          published: published,
        );

    test('a pick joined by its file that the archive\'s group does not list is refused, and the rest written',
        () async {
      await installed();
      temp.write('Rina', 'Rina.ini', ini);
      final mixed = job([modName, 'Rina']);
      final ready = await prepared(mixed);

      final result = await writeUpdateJob(container, unpacked(mixed, ready));
      expect(result, isA<UpdateStageWritten>());
      expect(resultFor(result, modName).end, UpdateModEnd.written);
      expect(resultFor(result, 'Rina').end, UpdateModEnd.refused);
      expect(temp.read('Rina', 'Rina.ini'), ini, reason: 'nothing is written into it');
    });

    test("a press of one mod whose archive collapsed its group's folders into one is refused, and nothing is written",
        () async {
      await group();
      // Every member would absorb the one folder; the group is what sees two mods claim it.
      final collapsed = landed(
        zip('collapsed.zip', {'Everything/Ellen.ini': ini, 'Everything/Body.dds': 'v2'}),
        mods: [baseOf(modName, 100, heldFileId: 1)],
        published: published,
      );
      final ready = await prepared(collapsed);

      final result = await writeUpdateJob(container, unpacked(collapsed, ready));
      expect(resultFor(result, modName).end, UpdateModEnd.refused);
      for (final name in names) {
        expect(temp.read(name, 'Body.dds'), 'v1', reason: name);
      }
    });

    test("a press of one mod in a group previews no other member's folder at either stage, and a job of two its other one",
        () async {
      final capture = LogCapture.install();
      List<Object?> previewed() =>
          [for (final r in capture.withMessage('update looked at the archive group')) r.fields['previewed']];
      await group();

      final one = job([modName]);
      final ready = await prepared(one);
      final written = await writeUpdateJob(container, unpacked(one, ready));
      expect(resultFor(written, modName).end, UpdateModEnd.written);
      expect(previewed(), [<String>[], <String>[]], reason: 'the unpack and the write each read the group, and preview no member');
      for (final name in ['Miyabi', 'Soukaku']) {
        expect(temp.read(name, 'Body.dds'), 'v1', reason: name);
      }

      capture.records.clear();
      await prepared(job([modName, 'Miyabi']));
      expect(previewed(), [
        ['Miyabi'],
      ]);
    });

    test('a busy sibling is skipped and one already on the file says so, while the others are written', () async {
      await group();
      final picks = job(['Ellen', 'Miyabi', 'Soukaku', 'Nicole']);
      final ready = await prepared(picks);

      final result = await writeUpdateJob(container, unpacked(picks, ready), skip: {'Soukaku'});
      expect(result, isA<UpdateStageWritten>());
      expect(resultFor(result, 'Ellen').end, UpdateModEnd.written);
      expect(resultFor(result, 'Miyabi').end, UpdateModEnd.written);
      expect(resultFor(result, 'Soukaku').skipReason, UpdateSkipReason.beingWritten);
      // Her record already names this file, so there is nothing to write.
      expect(resultFor(result, 'Nicole').skipReason, UpdateSkipReason.alreadyUpdated);
      expect(temp.read('Soukaku', 'Body.dds'), 'v1');
      expect(temp.read('Nicole', 'Body.dds'), 'v1');
    });

    test('a folder something else starts writing while the one before it is written is skipped at its turn',
        () async {
      await group();
      final picks = job(['Ellen', 'Miyabi']);
      final ready = await prepared(picks);
      HeldWrite? restore;
      final watching = container.listen<Set<String>>(modWritesInProgressProvider, (_, writing) {
        if (writing.contains('Ellen') && restore == null) {
          scheduleMicrotask(() => restore = holdWrite(container, 'Miyabi'));
        }
      });
      addTearDown(watching.close);

      final result = await writeUpdateJob(container, unpacked(picks, ready));
      await restore?.release();
      expect(restore, isNotNull);
      expect(resultFor(result, 'Ellen').end, UpdateModEnd.written);
      expect(resultFor(result, 'Miyabi').skipReason, UpdateSkipReason.beingWritten);
      expect(temp.read('Miyabi', 'Body.dds'), 'v1');
    });

    for (final addon in ['Ellen', 'Miyabi']) {
      test('$addon, an addon by now, is left out while the other one is written', () async {
        await group();
        final picks = job(['Ellen', 'Miyabi']);
        final ready = await prepared(picks);
        await recordAsAddon(container, addon);
        final other = addon == 'Ellen' ? 'Miyabi' : 'Ellen';

        final result = await writeUpdateJob(container, unpacked(picks, ready));

        expect(resultFor(result, addon).skipReason, UpdateSkipReason.nowAddon);
        expect(resultFor(result, other).end, UpdateModEnd.written);
        expect(temp.read(addon, 'Body.dds'), 'v1');
        expect(temp.read(other, 'Body.dds'), 'v2');
      });
    }

    test('a mod that becomes an addon while the one before it is written is left out at its turn', () async {
      await group();
      final picks = job(['Ellen', 'Miyabi']);
      final ready = await prepared(picks);
      await container.read(libraryProvider.future);
      await container.read(addonsProvider.future);
      Future<void>? recorded;
      final watching = container.listen<Set<String>>(modWritesInProgressProvider, (_, writing) {
        if (writing.contains('Ellen')) recorded ??= Future.microtask(() => recordAsAddon(container, 'Miyabi'));
      });
      addTearDown(watching.close);

      final result = await writeUpdateJob(container, unpacked(picks, ready));
      await recorded;

      expect(recorded, isNotNull);
      expect(resultFor(result, 'Ellen').end, UpdateModEnd.written);
      expect(resultFor(result, 'Miyabi').skipReason, UpdateSkipReason.nowAddon);
      expect(temp.read('Miyabi', 'Body.dds'), 'v1');
    });

    // Each picked sibling carries its own preview, and the confirmation a run does not show checked every one of them.
    test('a picked sibling whose download is shaped like a patch stops the job, and nothing is written', () async {
      await group();
      File halfZip() => zip('half.zip', {'Ellen/Ellen.ini': ini, 'Ellen/Body.dds': 'v2', 'Miyabi/Miyabi.ini': ini});

      final alone = await prepared(job(['Ellen']).copyWith(result: DownloadResult(file: halfZip(), totalBytes: 1)));
      expect(alone, isA<UpdateStageReady>(), reason: 'Ellen\'s own preview is a plain update');

      final both = landed(
        halfZip(),
        mods: [baseOf('Ellen', 100, heldFileId: 1), baseOf('Miyabi', 100, heldFileId: 1)],
        published: published,
      );
      final result = await prepareUpdateJob(container, both);
      final asks = result as UpdateStageAsks;
      addTearDown(() => deleteKept(asks.prepared));
      expect(asks.wait.question, UpdateQuestionKind.patchShaped);

      // The same at the write, from a preview made again then.
      final again = await writeUpdateJob(container, both.copyWith(updateStep: UpdateStep.writing, prepared: asks.prepared));
      expect((again as UpdateStageAsks).wait.question, UpdateQuestionKind.patchShaped);
      expect(temp.read('Ellen', 'Body.dds'), 'v1');
      expect(temp.read('Miyabi', 'Body.dds'), 'v1');
    });

    /// Ellen's and Miyabi's file, Miyabi's folder of it holding only [miyabiFile], an `.ini` without the textures it asks for.
    DownloadJob placing(String miyabiFile) => landed(
          zip('placing.zip', {'Ellen/Ellen.ini': ini, 'Ellen/Body.dds': 'v2', 'Miyabi/$miyabiFile': '$ini; fix\n'}),
          mods: [baseOf('Ellen', 100, heldFileId: 1), baseOf('Miyabi', 100, heldFileId: 1)],
          published: published,
        );

    /// [job] prepared again with [answers], as the unpack lane does once they are given.
    Future<UpdateStageReady> answeredWith(DownloadJob job, Map<String, UpdateModAnswer> answers) async {
      final asks = await prepareUpdateJob(container, job) as UpdateStageAsks;
      addTearDown(() => deleteKept(asks.prepared));
      expect(asks.wait.modId, 'Miyabi');
      var kept = asks.prepared! as UpdateRunKept;
      for (final MapEntry(key: modId, value: answer) in answers.entries) {
        kept = kept.withAnswer(modId, answer);
      }
      final ready = await prepareUpdateJob(container, job.copyWith(prepared: kept));
      expect(ready, isA<UpdateStageReady>());
      return ready as UpdateStageReady;
    }

    test('a patch refused by a sibling of its job leaves that sibling, whose own file was written, as written', () async {
      await group();
      final job = placing('Miyabi.ini');
      final ready = await answeredWith(job, {'Miyabi': const PlaceAsPatch('Ellen')});

      final result = await writeUpdateJob(container, unpacked(job, ready));
      expect(resultFor(result, 'Ellen').end, UpdateModEnd.written, reason: "Ellen's own update was written");
      expect(resultFor(result, 'Miyabi').end, UpdateModEnd.failed, reason: 'nothing in Ellen matches the patch');
      expect(temp.read('Ellen', 'Body.dds'), 'v2');
      expect(temp.read('Miyabi', 'Body.dds'), 'v1');
    });

    test('a patch put into a sibling of its job the user skipped leaves that sibling skipped, with its verdict', () async {
      await group();
      container.read(modUpdateChecksProvider.notifier).state = {
        'Ellen': const UpdateCheck(outcome: UpdateOutcome.updateAvailable, subject: DownloadKey.base(100)),
        'Miyabi': const UpdateCheck(outcome: UpdateOutcome.updateAvailable, subject: DownloadKey.base(100)),
      };
      final job = placing('Ellen.ini').copyWith(modResults: [
        UpdateModResult.skipped(baseOf('Ellen', 100, heldFileId: 1), UpdateSkipReason.skippedByUser),
      ]);
      final ready = await answeredWith(job, {'Miyabi': const PlaceAsPatch('Ellen')});

      final result = await writeUpdateJob(container, unpacked(job, ready));
      expect(result, isA<UpdateStageSkipped>());
      expect(resultFor(result, 'Ellen').skipReason, UpdateSkipReason.skippedByUser, reason: 'not "Updated": its file was not written');
      expect(resultFor(result, 'Miyabi').skipReason, UpdateSkipReason.patchAddedElsewhere);
      expect(resultFor(result, 'Miyabi').patchedInto, 'Ellen');
      expect(temp.read('Ellen', 'Ellen.ini'), '$ini; fix\n', reason: 'the patch went on top of Ellen');
      expect(temp.read('Ellen', 'Body.dds'), 'v1', reason: "Ellen's own update was not written");
      expect(container.read(modUpdateChecksProvider).containsKey('Ellen'), isTrue,
          reason: "Ellen's update is still to take, so her mark stays");
    });

    test('a picked sibling whose folder holds a patch nothing records stops the job', () async {
      await group();
      await temp.writeOrigin('Miyabi', originFixture(
        modId: 100,
        modIdConfidence: OriginConfidence.exact,
        fileId: 1,
        versionConfidence: OriginConfidence.exact,
        ingest: const ModIngest(folders: ['Miyabi'], siblingGroup: 'g1'),
        patches: [patchFixture(fileId: 9)],
      ));

      final picks = job(['Ellen', 'Miyabi']);
      final result = await prepareUpdateJob(container, picks);
      final asks = result as UpdateStageAsks;
      addTearDown(() => deleteKept(asks.prepared));
      expect(asks.wait.question, UpdateQuestionKind.unrecordedPatch);
      expect(asks.wait.modId, 'Miyabi', reason: "only Miyabi's row asks it");
      expect(temp.read('Miyabi', 'Body.dds'), 'v1');

      // Skip on Miyabi's question leaves Miyabi as it was and writes Ellen.
      final skipped = picks.copyWith(prepared: asks.prepared, modResults: [
        UpdateModResult.skipped(baseOf('Miyabi', 100, heldFileId: 1), UpdateSkipReason.skippedByUser),
      ]);
      final ready = await prepareUpdateJob(container, skipped) as UpdateStageReady;
      final written = await writeUpdateJob(container, unpacked(skipped, ready));
      expect(resultFor(written, 'Ellen').end, UpdateModEnd.written);
      expect(resultFor(written, 'Miyabi').skipReason, UpdateSkipReason.skippedByUser);
      expect(temp.read('Ellen', 'Body.dds'), 'v2');
      expect(temp.read('Miyabi', 'Body.dds'), 'v1');
    });

    test('a group that fails part-way keeps the folders that were written as written', () async {
      await group(bigOne: 'Miyabi');
      final picks = job(['Ellen', 'Miyabi']);
      final tight = testContainer(overrides: [
        ...service.overrides,
        // Room for Ellen's snapshot and not Miyabi's.
        snapshotServiceProvider.overrideWithValue(
          SnapshotService(rootPath: p.join(temp.root.path, 'backups'), freeSpace: (_) async => 20000),
        ),
      ]);
      addTearDown(tight.dispose);
      final ready = await prepared(picks, within: tight);

      final result = await writeUpdateJob(tight, unpacked(picks, ready));
      final failure = (result as UpdateStageFailed).failure;
      expect(failure.kind, UpdateFailureKind.noSpace);
      expect(resultFor(result, 'Ellen').end, UpdateModEnd.written);
      expect(resultFor(result, 'Miyabi').end, UpdateModEnd.failed);
      expect(temp.read('Ellen', 'Body.dds'), 'v2');
      expect(temp.read('Miyabi', 'Body.dds'), startsWith('v1'));
    });
  });
}
