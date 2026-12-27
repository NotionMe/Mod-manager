import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/screens/components/update_press.dart';
import 'package:zenith/screens/components/update_run_words.dart' show UpdateStopped, updatePhaseOf;
import 'package:zenith/services/download/download_exceptions.dart';
import 'package:zenith/services/download/download_job.dart';
import 'package:zenith/services/download/download_queue.dart';
import 'package:zenith/services/download/download_request.dart';
import 'package:zenith/services/download/queue_policy.dart';
import 'package:zenith/services/download/update_job.dart';
import 'package:zenith/services/log/log_level.dart';
import 'package:zenith/services/update_apply/update_applier.dart' show UpdateWriteStep;
import 'package:zenith/services/writes_in_flight.dart';
import 'package:path/path.dart' as p;

import '../support/download_queue_rig.dart';
import '../support/log_capture.dart';
import '../support/seeded_queue.dart';
import '../support/update_jobs.dart';

/// An update run's jobs in the real queue (`docs/update-runs.md` §4.1, §7):
/// what a press adds, the download pool, a whole run going through the lanes, a stall, the halt and Continue, Cancel all, Try again, and the queue's half of the lanes.
/// The lanes' stages are the test's own settles, as the host's seams are.
void main() {
  late DownloadQueueRig rig;
  late ProviderContainer container;

  final body = List<int>.generate(200, (i) => i % 256);

  setUp(() {
    rig = DownloadQueueRig();
    container = rig.container();
  });

  tearDown(() {
    WritesInFlight.shared.reopenForTests();
    container.dispose();
    rig.dispose();
  });

  DownloadQueue queue() => container.read(downloadQueueProvider.notifier);
  List<DownloadJob> jobs() => container.read(downloadQueueProvider);
  DownloadJob jobOf(int seq) => jobs().firstWhere((j) => j.seq == seq);
  bool gone(int seq) => jobs().every((j) => j.seq != seq);

  /// The queue, starting from [seeded] rather than empty. A queued job it admits fetches from the rig's transport.
  DownloadQueue seed(List<DownloadJob> seeded) {
    container.dispose();
    container = rig.container([downloadQueueProvider.overrideWith(() => SeededQueue(seeded))]);
    container.read(downloadQueueProvider);
    return queue();
  }

  GbFile fileFor(int fileId, {int? size}) => GbFile(
        idRow: fileId,
        file: 'mod$fileId.zip',
        filesize: size ?? body.length,
        downloadUrl: DownloadQueueRig.urlFor(fileId).toString(),
      );

  DownloadJob? enqueueUpdate(int fileId, List<UpdateMod> mods, {int? size}) =>
      queue().enqueueUpdates([
        UpdateEnqueue(file: fileFor(fileId, size: size), subject: mods.first.modId, task: UpdateTask(mods: mods)),
      ]).single.job;

  /// A file that arrives as soon as it is asked for.
  void instant(int fileId) => rig.transport.enqueue(DownloadQueueRig.urlFor(fileId), body: body);

  /// The host's two lanes, run by hand: every unpack the queue hands out comes back ready, and every write written.
  /// The order the writes were claimed in goes into [written].
  void drive(List<int> written) {
    for (var moved = true; moved;) {
      moved = false;
      final unpack = queue().claimNextUpdateUnpack();
      if (unpack != null) {
        queue().settleUpdate(unpack.seq, const UpdateStageReady());
        moved = true;
      }
      final write = queue().claimNextForHost();
      if (write != null) {
        written.add(write.seq);
        queue().settleUpdate(write.seq, const UpdateStageWritten(JobOutcome.updated));
        moved = true;
      }
    }
  }

  /// Drives the lanes until every update job has ended.
  Future<void> runToTheEnd(List<int> written) => waitUntil(() {
        drive(written);
        return jobs().every((j) => !j.isUpdate || j.isTerminal);
      }, 'every update job to end');

  /// The file ids in the order their transfers started.
  List<int> started() => [for (final url in rig.transport.requests) int.parse(url.pathSegments.last)];

  group('what a press adds', () {
    test('a second press for a layer already in the run adds nothing', () {
      rig.controlled(1);
      final first = enqueueUpdate(1, [baseOf('Ellen', 1)])!;
      expect(enqueueUpdate(2, [baseOf('Ellen', 1)]), isNull);
      expect(jobs(), hasLength(1));
      expect(first.intent, DownloadIntent.update);
    });

    test("Update N's second press for the same mod adds nothing, whichever newer file it picks", () {
      rig.controlled(1);
      final ellen = ModInfo(id: 'Ellen', name: 'Ellen', characterId: 'ellen', isActive: false, uid: 'u1');
      UpdatePick pick(int fileId) =>
          UpdatePick(modId: 'Ellen', file: fileFor(fileId), subject: const DownloadKey.base(100), published: const []);

      expect(queue().enqueueUpdates([updateEnqueueOf(pick(1), ellen)]).single.job, isNotNull);
      expect(queue().enqueueUpdates([updateEnqueueOf(pick(1), ellen)]).single.job, isNull);
      expect(queue().enqueueUpdates([updateEnqueueOf(pick(2), ellen)]).single.job, isNull);
      expect(jobs(), hasLength(1));
    });

    test('another layer of the same folder is a job of its own', () {
      rig.controlled(1);
      enqueueUpdate(1, [baseOf('Ellen', 1)]);
      expect(enqueueUpdate(2, [patchOf('Ellen', 2)]), isNotNull);
      expect(jobs(), hasLength(2));
    });

    test('mods picked with the same file are one job, written in the order picked', () {
      rig.controlled(1);
      final job = enqueueUpdate(1, [baseOf('Ellen', 1), baseOf('Ellen Alt', 2)])!;
      expect(enqueueUpdate(1, [baseOf('Ellen Swim', 3)])?.seq, job.seq);
      expect(jobs(), hasLength(1));
      expect(jobOf(job.seq).update!.mods.map((m) => m.modId), ['Ellen', 'Ellen Alt', 'Ellen Swim']);
    });

    test('a pick for a file a Browse download holds adds nothing', () {
      rig.controlled(1);
      queue().enqueue(file: fileFor(1), subject: 'Ellen', intent: DownloadIntent.install);
      expect(enqueueUpdate(1, [baseOf('Ellen', 1)]), isNull);
    });

    group('a reinstall and an update of one archive are never one job', () {
      UpdateEnqueue pressOf(String modId, UpdateKind kind) => UpdateEnqueue(
            file: fileFor(1),
            subject: modId,
            task: UpdateTask(kind: kind, mods: [baseOf(modId, 100)]),
          );

      test('an update pressed while a reinstall holds the file adds nothing, and says the file is held', () {
        rig.controlled(1);
        final reinstall = queue().enqueueUpdates([pressOf('Ellen', UpdateKind.reinstall)]).single;
        expect(reinstall.job, isNotNull);

        final update = queue().enqueueUpdates([pressOf('Ellen Alt', UpdateKind.update)]).single;
        expect(update.job, isNull);
        expect(update.notAdded, UpdateNotAdded.fileHeld);
        expect(jobOf(reinstall.job!.seq).update!.mods.map((m) => m.modId), ['Ellen'], reason: 'the reinstall writes its mod alone');
      });

      test('a reinstall pressed while an update holds the file adds nothing, and says the file is held', () {
        rig.controlled(1);
        final update = queue().enqueueUpdates([pressOf('Ellen', UpdateKind.update)]).single;
        expect(update.job, isNotNull);

        final reinstall = queue().enqueueUpdates([pressOf('Ellen Alt', UpdateKind.reinstall)]).single;
        expect(reinstall.job, isNull);
        expect(reinstall.notAdded, UpdateNotAdded.fileHeld);
        expect(jobOf(update.job!.seq).update!.kind, UpdateKind.update);
        expect(jobOf(update.job!.seq).update!.mods.map((m) => m.modId), ['Ellen']);
      });

      test('a press for a layer already in the run says so, not that its file is held', () {
        rig.controlled(1);
        queue().enqueueUpdates([pressOf('Ellen', UpdateKind.update)]);
        final again = queue().enqueueUpdates([pressOf('Ellen', UpdateKind.reinstall)]).single;
        expect(again.notAdded, UpdateNotAdded.inRun);
      });
    });

    test('a pick for a file whose job has been unpacked adds nothing, since it could not join that unpack', () {
      seed([updateJob(1, state: DownloadJobState.updating, step: UpdateStep.unpacked)]);
      expect(enqueueUpdate(1, [baseOf('Lycaon', 7)]), isNull);
    });

    test('a press asks for its bases before its patches, whatever order they came in', () {
      rig.controlled(1);
      rig.controlled(2);
      final added = queue().enqueueUpdates([
        UpdateEnqueue(file: fileFor(1), subject: 'patch', task: UpdateTask(mods: [patchOf('Ellen', 1)])),
        UpdateEnqueue(file: fileFor(2), subject: 'base', task: UpdateTask(mods: [baseOf('Ellen', 2)])),
      ]);
      expect(added[1].job!.seq, lessThan(added[0].job!.seq));
    });

    test('a job added while the run is halted is held by the same halt', () {
      final seeded = seed([
        updateJob(101, state: DownloadJobState.updating, step: UpdateStep.writing),
        updateJob(102),
      ]);
      seeded.settleUpdate(101, const UpdateStageFailed(UpdateFailure(UpdateFailureKind.noSpace)));
      final added = enqueueUpdate(3, [baseOf('Nicole', 3)])!;
      expect(added.seq, greaterThan(102), reason: 'a new job is numbered above the seeded ones');
      expect(added.halt?.bySeq, 101);
      expect(jobOf(added.seq).state, DownloadJobState.queued, reason: 'not admitted while halted');
    });
  });

  group('the download pool', () {
    test('three update downloads beside two Browse downloads, smallest first, and none of them pauses', () async {
      for (var i = 1; i <= 6; i++) {
        rig.controlled(i);
      }
      queue().enqueue(file: fileFor(1), subject: 'browse 1', intent: DownloadIntent.install);
      queue().enqueue(file: fileFor(2), subject: 'browse 2', intent: DownloadIntent.install);
      // One press, its first pick the largest.
      queue().enqueueUpdates([
        for (final (fileId, size) in [(3, 300), (4, 20), (5, 80), (6, 40)])
          UpdateEnqueue(
            file: fileFor(fileId, size: size),
            subject: 'mod $fileId',
            task: UpdateTask(mods: [baseOf('mod$fileId', fileId)]),
          ),
      ]);
      await settle();
      final running = [for (final j in jobs()) if (j.state == DownloadJobState.running) j.seq];
      expect(running, unorderedEquals([1, 2, 4, 5, 6]), reason: 'the 300 one waits');
      expect(jobOf(4).pausable, isFalse);

      await queue().pause(4);
      expect(jobOf(4).state, DownloadJobState.running, reason: 'an update run has no Pause');
    });

    test("an update download that cannot reach the server logs its cause once, with the job's mod", () async {
      final capture = LogCapture.install();
      rig.transport.enqueueError(DownloadQueueRig.urlFor(1), const SocketException('no route'));
      final job = enqueueUpdate(1, [baseOf('Ellen', 1)])!;
      await waitUntil(() => jobOf(job.seq).state == DownloadJobState.failed, 'the transfer to fail');

      final failed = capture.withMessage('download failed');
      expect(failed, hasLength(1));
      expect(failed.single.source, 'download');
      expect(failed.single.level, LogLevel.error);
      expect(failed.single.error, isA<DownloadNetworkException>());
      expect(failed.single.fields, containsPair('job', job.seq));
      expect(failed.single.fields, containsPair('intent', 'update'));
      expect(failed.single.fields, containsPair('mod', 'Ellen'));
      expect(failed.single.fields, containsPair('file', 'mod1.zip'));
      expect(capture.withMessage('update run halted'), isEmpty, reason: 'a network failure is one mod\'s own');
    });

    test('a stalled transfer goes to the end of the line once, and fails the second time', () async {
      final capture = LogCapture.install();
      rig.stallTimeout = const Duration(milliseconds: 100);
      rig.controlled(1);
      rig.controlled(1);
      final job = enqueueUpdate(1, [baseOf('Ellen', 1)])!;
      await waitUntil(() => jobOf(job.seq).stalled, 'the first stall');
      expect(jobOf(job.seq).deferred, isTrue);
      expect(jobOf(job.seq).state, isNot(DownloadJobState.failed));

      await waitUntil(() => jobOf(job.seq).state == DownloadJobState.failed, 'the second stall');
      expect(jobOf(job.seq).error, isA<DownloadStalledException>());
      expect(jobs().where((j) => j.halt != null), isEmpty, reason: 'a stall is one node, not the disk');
      final stalled = capture.withMessage('transfer stalled');
      expect(stalled, hasLength(2));
      for (final line in stalled) {
        expect(line.level, LogLevel.warning);
        expect(line.fields, allOf(containsPair('file', 'mod1.zip'), containsPair('file_id', 1)));
      }
      final failed = capture.withMessage('download failed');
      expect(failed, hasLength(1), reason: 'only the second stall ends the job');
      expect(failed.single.level, LogLevel.error);
      expect(failed.single.error, same(jobOf(job.seq).error));
      expect(capture.records.where((r) => r.level.index >= LogLevel.error.index), [failed.single],
          reason: 'the first stall is no failure');
    });

    test('a job tried again goes to the end of the line and has its own stall to spare', () async {
      rig.stallTimeout = const Duration(milliseconds: 100);
      for (var i = 0; i < 4; i++) {
        rig.controlled(1);
      }
      final job = enqueueUpdate(1, [baseOf('Ellen', 1)])!;
      await waitUntil(() => jobOf(job.seq).state == DownloadJobState.failed, 'two stalls');

      queue().retry(job.seq);
      expect(jobOf(job.seq).deferred, isTrue);
      expect(jobOf(job.seq).stalled, isFalse);
      await waitUntil(() => jobOf(job.seq).stalled, 'the retried job stalls once');
      expect(jobOf(job.seq).state, isNot(DownloadJobState.failed), reason: 'its first stall sends it to the end again');
    });
  });

  group('a whole run through the lanes', () {
    test('the five-mod picture and a 1.2 GB file: every job is admitted, smallest first, the large one alone', () async {
      final sizes = {1: 1229, 2: 300, 3: 20, 4: 200, 5: 80, 6: 40};
      sizes.keys.forEach(instant);
      final starts = <int, Set<int>>{};
      container.listen(downloadQueueProvider, (_, next) {
        for (final job in next) {
          if (job.state == DownloadJobState.running && !starts.containsKey(job.seq)) {
            starts[job.seq] = {
              for (final other in next)
                if (other.seq != job.seq && other.isUpdate && !other.isTerminal && other.state != DownloadJobState.queued)
                  other.seq,
            };
          }
        }
      });
      queue().enqueueUpdates([
        for (final MapEntry(key: id, value: size) in sizes.entries)
          UpdateEnqueue(file: fileFor(id, size: size * mb), subject: 'mod $id', task: UpdateTask(mods: [baseOf('mod$id', id)])),
      ]);

      final written = <int>[];
      await runToTheEnd(written);

      expect([for (final seq in starts.keys) sizes[jobOf(seq).file.idRow]], [20, 40, 80, 200, 300, 1229],
          reason: 'the order the queue admitted them in');
      expect(written, hasLength(6));
      expect(jobs().every((j) => j.outcome == JobOutcome.updated), isTrue);
      expect(starts[1], isEmpty, reason: 'the 1.2 GB file runs with nothing else ahead');
    });

    test('a job that ends frees its place, and the next queued one starts', () async {
      rig.controlled(4);
      final seeded = seed([
        updateJob(1, state: DownloadJobState.updating, step: UpdateStep.writing),
        updateJob(2, state: DownloadJobState.updating, step: UpdateStep.unpacked),
        updateJob(3, state: DownloadJobState.downloaded),
        updateJob(4),
      ]);
      expect(jobOf(4).state, DownloadJobState.queued, reason: 'three are ahead');
      seeded.settleUpdate(1, const UpdateStageWritten(JobOutcome.updated));
      expect(jobOf(4).state, DownloadJobState.running);
    });

    test('a base over 1 GiB with its patch: the base first, the patch after it, and nothing is stuck', () async {
      instant(1);
      instant(2);
      queue().enqueueUpdates([
        UpdateEnqueue(file: fileFor(1, size: 150 * mb), subject: 'patch', task: UpdateTask(mods: [patchOf('Ellen', 1)])),
        UpdateEnqueue(file: fileFor(2, size: 900 * mb), subject: 'base', task: UpdateTask(mods: [baseOf('Ellen', 2)])),
      ]);
      final written = <int>[];
      await runToTheEnd(written);
      expect(started(), [2, 1]);
      expect([for (final seq in written) jobOf(seq).update!.primary.isPatchLayer], [false, true]);
    });

    test('Try again on a base waits for its patch to end, so it never previews a folder being written', () async {
      instant(101);
      final seeded = seed([
        updateJob(101, state: DownloadJobState.failed, size: 50 * mb, mods: [baseOf('Ellen', 101)])
            .copyWith(error: const DownloadNetworkException('reset')),
        updateJob(102, state: DownloadJobState.updating, step: UpdateStep.unpacked, mods: [patchOf('Ellen', 102)]),
        updateJob(103, state: DownloadJobState.downloaded, mods: [baseOf('Lycaon', 103)]),
      ]);
      seeded.retry(101);
      expect(jobOf(101).state, DownloadJobState.failed, reason: 'the patch of its folder has not ended');
      final written = <int>[];
      await runToTheEnd(written);
      expect(written, [102, 103]);

      seeded.retry(101);
      await runToTheEnd(written);
      expect(written, [102, 103, 101], reason: 'tried again once the folder is free, and the run goes on');
    });

    test('a pick that joins an earlier job holds a later unpacked job of its folder, which takes no place', () async {
      final transfer = rig.controlled(1);
      final earlier = enqueueUpdate(1, [baseOf('Lycaon', 1)])!;
      instant(2);
      final patch = enqueueUpdate(2, [patchOf('Ellen', 2)])!;
      await waitUntil(() => jobOf(patch.seq).state == DownloadJobState.downloaded, 'the patch to land');
      expect(queue().claimNextUpdateUnpack()?.seq, patch.seq);
      queue().settleUpdate(patch.seq, const UpdateStageReady());
      instant(3);
      final other = enqueueUpdate(3, [baseOf('Nicole', 3)])!;
      await waitUntil(() => jobOf(other.seq).state == DownloadJobState.downloaded, 'the other file to land');
      expect(queue().claimNextUpdateUnpack(), isNull, reason: 'the unpacked patch holds the one place');

      // A pick of Ellen's base for the earlier job's file, still downloading, joins it.
      expect(enqueueUpdate(1, [baseOf('Ellen', 1)])?.seq, earlier.seq);
      expect(jobOf(earlier.seq).update!.folders, {'Lycaon', 'Ellen'});
      expect(isHeldByPipeline(jobOf(patch.seq), jobs()), isTrue);
      expect(queue().claimNextForHost(), isNull, reason: 'the patch waits for the earlier job of its folder');
      expect(queue().claimNextUpdateUnpack()?.seq, other.seq, reason: 'the held patch leaves the place free');
      queue().settleUpdate(other.seq, const UpdateStageReady());

      transfer
        ..add(body)
        ..close();
      await waitUntil(() => jobOf(earlier.seq).state == DownloadJobState.downloaded, 'the earlier file to land');
      final written = <int>[];
      await runToTheEnd(written);
      expect(written, [other.seq, earlier.seq, patch.seq], reason: 'the earlier job is unpacked and written first');
    });

    // Every run's seconds per stage, for any later measurement to read (docs/update-runs.md §4.5). The write's own lines are the write stage's.
    test('each stage the queue sees a job through logs the mod and the seconds it took', () async {
      final capture = LogCapture.install();
      instant(1);
      enqueueUpdate(1, [baseOf('Ellen', 1)]);
      await runToTheEnd([]);

      final ended = capture.withMessage('update stage ended');
      expect([for (final r in ended) r.fields['stage']],
          ['download', 'waited_for_unpack', 'unpack_and_preview', 'waited_for_install']);
      for (final r in ended) {
        final stage = r.fields['stage'];
        expect(r.source, 'update', reason: '$stage');
        expect(r.fields['mod'], 'Ellen', reason: '$stage');
        expect(r.fields['seconds'], allOf(isA<num>(), greaterThanOrEqualTo(0)), reason: '$stage');
      }
    });
  });

  group('the halt', () {
    test('no room for a download stops the run, and Continue lets it go on', () async {
      final first = rig.controlled(1, contentLength: body.length);
      enqueueUpdate(1, [baseOf('Ellen', 1)]);
      await waitUntil(() => rig.transport.requests.isNotEmpty, 'the first transfer past its own space check');

      rig.freeSpace = 1;
      instant(2);
      enqueueUpdate(2, [baseOf('Lycaon', 2)]);
      await waitUntil(() => jobOf(2).state == DownloadJobState.failed, 'the refusal for space');
      expect(jobOf(2).error, isA<InsufficientSpaceException>());
      expect(jobOf(1).halt?.bySeq, 2, reason: 'the transfer under way finishes, held');

      rig.freeSpace = 1 << 40;
      first.add(body);
      unawaited(first.close());
      await waitUntil(() => jobOf(1).state == DownloadJobState.downloaded, 'the first to land');
      expect(queue().claimNextUpdateUnpack(), isNull);

      queue().continueUpdates();
      expect(queue().claimNextUpdateUnpack()?.seq, 1);
    });

    test('a failure every later job shares holds every job of the run that has not ended', () {
      rig.controlled(102);
      final seeded = seed([
        updateJob(101, state: DownloadJobState.updating, step: UpdateStep.writing),
        updateJob(102),
        updateJob(103, state: DownloadJobState.downloaded),
        updateJob(104, state: DownloadJobState.waiting),
        updateJob(105, state: DownloadJobState.updating, step: UpdateStep.unpacking),
      ]);
      seeded.settleUpdate(
        101,
        const UpdateStageFailed(UpdateFailure(UpdateFailureKind.noSpace, shortfall: (requiredBytes: 10, availableBytes: 2))),
      );
      expect(jobOf(101).state, DownloadJobState.failed);
      for (final seq in [102, 103, 104, 105]) {
        expect(jobOf(seq).halt?.bySeq, 101, reason: 'job $seq');
        expect((jobOf(seq).halt?.cause as UpdateFailure?)?.kind, UpdateFailureKind.noSpace);
      }
      expect(currentHalt(jobs())?.bySeq, 101);

      seeded.settleUpdate(105, const UpdateStageReady());
      expect(seeded.claimNextForHost(), isNull, reason: 'held back from the write');
      expect(seeded.claimNextUpdateUnpack(), isNull, reason: 'and from the unpack');

      seeded.continueUpdates();
      expect(jobs().every((j) => j.halt == null), isTrue);
      expect(seeded.claimNextForHost()?.seq, 105);
    });

    test('a halt logs one error, with the job, the mod that stopped the run and the failure as its error', () {
      final capture = LogCapture.install();
      final seeded = seed([
        updateJob(101, state: DownloadJobState.updating, step: UpdateStep.writing),
        updateJob(102, state: DownloadJobState.downloaded),
        updateJob(103, state: DownloadJobState.updating, step: UpdateStep.unpacking),
      ]);
      const failure = UpdateFailure(UpdateFailureKind.noSpace, shortfall: (requiredBytes: 10, availableBytes: 2));
      seeded.settleUpdate(101, const UpdateStageFailed(failure));

      final halted = capture.withMessage('update run halted');
      expect(halted, hasLength(1), reason: 'one line for the run, however many jobs it holds');
      expect(halted.single.source, 'update');
      expect(halted.single.level, LogLevel.error);
      expect(halted.single.fields, {'job': 101, 'mod': 'mod101'});
      expect(halted.single.error, same(failure));
    });

    test('a download refused for space logs the halt, the refusal as its error', () async {
      final capture = LogCapture.install();
      rig.freeSpace = 1;
      instant(1);
      final job = enqueueUpdate(1, [baseOf('Lycaon', 1)])!;
      await waitUntil(() => jobOf(job.seq).state == DownloadJobState.failed, 'the refusal for space');

      final halted = capture.withMessage('update run halted');
      expect(halted, hasLength(1));
      expect(halted.single.level, LogLevel.error);
      expect(halted.single.fields, {'job': job.seq, 'mod': 'Lycaon'});
      expect(halted.single.error, isA<InsufficientSpaceException>());
      expect(capture.withMessage('download failed'), isEmpty, reason: 'the halt line is the failure, with its cause');
      final refused = capture.withMessage('refused for space').single;
      expect(refused.level, LogLevel.warning);
      expect(refused.fields, allOf(containsPair('file', 'mod1.zip'), containsPair('file_id', 1)));
    });

    test("a failure of one mod's own stops nothing else", () {
      final seeded = seed([
        updateJob(101, state: DownloadJobState.updating, step: UpdateStep.unpacking),
        updateJob(102, state: DownloadJobState.downloaded),
      ]);
      seeded.settleUpdate(101, const UpdateStageFailed(UpdateFailure(UpdateFailureKind.unpackFailed)));
      expect(jobs().every((j) => j.halt == null), isTrue);
      expect(seeded.claimNextUpdateUnpack()?.seq, 102);
    });

    for (final over in ['every halted job ended', 'Cancel all']) {
      test('a job that failed while halted takes no halt into its Try again once the halt is over ($over)', () async {
        seed([
          updateJob(101, state: DownloadJobState.updating, step: UpdateStep.writing),
          if (over == 'Cancel all') updateJob(103, state: DownloadJobState.updating, step: UpdateStep.unpacking),
        ]);
        final transfer = rig.controlled(2, contentLength: 1000);
        final job = enqueueUpdate(2, [baseOf('B', 2)], size: 1000)!;
        await waitUntil(() => jobOf(job.seq).state == DownloadJobState.running, 'the transfer to start');

        queue().settleUpdate(101, const UpdateStageFailed(UpdateFailure(UpdateFailureKind.noSpace)));
        expect(jobOf(job.seq).halt?.bySeq, 101, reason: 'held while it downloads');

        transfer.addError(const SocketException('reset'));
        await waitUntil(() => jobOf(job.seq).isTerminal, 'the transfer to fail');
        expect(jobOf(job.seq).halt, isNull, reason: 'an ended job keeps no halt');

        if (over == 'Cancel all') {
          await queue().cancelAllUpdates();
          queue().settleUpdate(103, const UpdateStageReady());
        }
        expect(currentHalt(jobs()), isNull);
        expect(jobs().where((j) => j.halt != null), isEmpty);

        rig.controlled(2);
        queue().retry(job.seq);
        expect(jobOf(job.seq).halt, isNull, reason: 'nothing is halted now');
        expect(currentHalt(jobs()), isNull);

        rig.controlled(7);
        final pressed = enqueueUpdate(7, [baseOf('Nicole', 7)])!;
        expect(pressed.halt, isNull);
        expect(jobOf(pressed.seq).state, DownloadJobState.running, reason: 'the run is not stopped');
      });
    }

    test('Continue leaves no halt on any job of the list, ended ones included', () {
      final seeded = seed([
        updateJob(101, state: DownloadJobState.updating, step: UpdateStep.writing),
        updateJob(102, state: DownloadJobState.downloaded),
      ]);
      seeded.settleUpdate(101, const UpdateStageFailed(UpdateFailure(UpdateFailureKind.noSpace)));
      seeded.continueUpdates();
      expect(jobs().where((j) => j.halt != null), isEmpty);
    });

    test('Continue pressed twice starts each held job once', () async {
      rig.controlled(103);
      final seeded = seed([
        updateJob(101, state: DownloadJobState.updating, step: UpdateStep.writing),
        updateJob(102, state: DownloadJobState.downloaded),
        updateJob(103),
      ]);
      seeded.settleUpdate(101, const UpdateStageFailed(UpdateFailure(UpdateFailureKind.noSpace)));
      seeded.continueUpdates();
      final after = jobs();
      seeded.continueUpdates();
      expect(identical(jobs(), after), isTrue, reason: 'the second press changes nothing');
      expect(jobOf(103).state, DownloadJobState.running);
      await waitUntil(() => rig.transport.requests.isNotEmpty, 'the held transfer to start');
      expect(rig.transport.requests, hasLength(1), reason: 'one transfer, not two');
    });

    test('Try again during a halt is held by it, so it does not write onto a full disk', () {
      final seeded = seed([
        updateJob(101, state: DownloadJobState.failed).copyWith(error: const DownloadNetworkException('reset')),
        updateJob(102, state: DownloadJobState.updating, step: UpdateStep.writing),
        updateJob(103),
      ]);
      seeded.settleUpdate(102, const UpdateStageFailed(UpdateFailure(UpdateFailureKind.noSpace)));
      seeded.retry(101);
      expect(jobOf(101).halt?.bySeq, 102, reason: 'the halt is live, held by job 103');
      expect(jobOf(101).state, DownloadJobState.queued, reason: 'not admitted');
    });

    test('a press during a halt is held by it, reads Stopped, and Continue lets it go', () {
      final seeded = seed([
        updateJob(101, state: DownloadJobState.updating, step: UpdateStep.writing),
        updateJob(102, state: DownloadJobState.downloaded),
      ]);
      seeded.settleUpdate(101, const UpdateStageFailed(UpdateFailure(UpdateFailureKind.noSpace)));

      rig.controlled(7);
      final pressed = enqueueUpdate(7, [baseOf('Nicole', 7)])!;
      expect(jobOf(pressed.seq).halt?.bySeq, 101);
      expect(jobOf(pressed.seq).state, DownloadJobState.queued, reason: 'not admitted onto a full disk');
      expect(updatePhaseOf(jobOf(pressed.seq)), isA<UpdateStopped>(), reason: 'its row says Stopped, as the others do');

      seeded.continueUpdates();
      expect(jobOf(pressed.seq).halt, isNull);
      expect(jobOf(pressed.seq).state, DownloadJobState.running);
    });
  });

  group('Cancel all', () {
    test('stops every job that can stop in one change, and an unpack in flight is deleted when it lands', () async {
      final seen = <List<int>>[];
      final seeded = seed([
        updateJob(101, state: DownloadJobState.updating, step: UpdateStep.writing),
        updateJob(102, state: DownloadJobState.updating, step: UpdateStep.unpacking),
        updateJob(103, state: DownloadJobState.updating, step: UpdateStep.unpacked),
        updateJob(104, state: DownloadJobState.downloaded),
        updateJob(105, state: DownloadJobState.waiting),
        updateJob(106),
        updateJob(107, state: DownloadJobState.done),
      ]);
      container.listen(downloadQueueProvider, (_, next) => seen.add([for (final j in next) j.seq]));
      await seeded.cancelAllUpdates();
      expect(seen.first, [101, 102, 107], reason: 'one change, and no job claimed or started between');

      seeded.settleUpdate(102, const UpdateStageReady());
      expect(gone(102), isTrue, reason: 'it lands and is not written');
      expect(seeded.claimNextForHost(), isNull);

      seeded.settleUpdate(101, const UpdateStageWritten(JobOutcome.updated));
      expect(jobOf(101).outcome, JobOutcome.updated, reason: 'a write in flight ends as it ends');
    });

    test('pressed twice, the second press stops nothing more and the write still ends as it ends', () async {
      final seen = <List<int>>[];
      final seeded = seed([
        updateJob(101, state: DownloadJobState.updating, step: UpdateStep.writing),
        updateJob(102),
      ]);
      container.listen(downloadQueueProvider, (_, next) => seen.add([for (final j in next) j.seq]));
      await Future.wait([seeded.cancelAllUpdates(), seeded.cancelAllUpdates()]);
      await seeded.cancelAllUpdates();
      expect(seen.first, [101]);
      expect(jobs().single.stopOnSettle, isTrue);

      seeded.settleUpdate(101, const UpdateStageWritten(JobOutcome.updated));
      expect(jobOf(101).outcome, JobOutcome.updated);
      await seeded.cancelAllUpdates();
      expect(jobOf(101).outcome, JobOutcome.updated, reason: 'an ended job is not touched');
    });

    test('ends the halt: nothing is held, and the next press runs', () async {
      final seeded = seed([
        updateJob(101, state: DownloadJobState.updating, step: UpdateStep.writing),
        updateJob(102, state: DownloadJobState.updating, step: UpdateStep.unpacking),
        updateJob(103),
      ]);
      seeded.settleUpdate(101, const UpdateStageFailed(UpdateFailure(UpdateFailureKind.noSpace)));
      expect(currentHalt(jobs()), isNotNull);

      await seeded.cancelAllUpdates();
      expect(currentHalt(jobs()), isNull);
      seeded.settleUpdate(102, const UpdateStageFailed(UpdateFailure(UpdateFailureKind.noSpace)));
      expect(currentHalt(jobs()), isNull, reason: 'a cancelled job halts nothing');

      rig.controlled(7);
      final added = enqueueUpdate(7, [baseOf('Nicole', 7)])!;
      expect(added.halt, isNull);
      expect(jobOf(added.seq).state, DownloadJobState.running);
    });

    test('an unpack Cancel all let finish keeps its layer until it settles, so a press for its mod adds nothing', () async {
      final ellen = baseOf('Ellen', 1);
      final seeded = seed([
        updateJob(101, state: DownloadJobState.updating, step: UpdateStep.unpacking, mods: [ellen]),
        updateJob(102),
      ]);
      await seeded.cancelAllUpdates();
      expect(jobOf(101).stopOnSettle, isTrue);
      expect(layersInRun(jobs()).contains('Ellen', ellen.layer), isTrue, reason: 'its row is still in the panel');

      rig.controlled(7);
      final refused = seeded.enqueueUpdates([
        UpdateEnqueue(file: fileFor(7), subject: 'Ellen', task: UpdateTask(mods: [ellen])),
      ]).single;
      expect(refused.job, isNull);
      expect(refused.notAdded, UpdateNotAdded.inRun, reason: 'the Note says it is already in Downloads');

      seeded.settleUpdate(101, const UpdateStageReady());
      expect(gone(101), isTrue, reason: 'it lands and is not written');
      expect(layersInRun(jobs()).isEmpty, isTrue, reason: 'so Update N lists the mod again');
      final pressed = enqueueUpdate(7, [ellen]);
      expect(pressed, isNotNull);
      expect(jobOf(pressed!.seq).state, DownloadJobState.running);
    });

    test('a write Cancel all let finish keeps its layer until it ends, so a press for its mod adds nothing', () async {
      final ellen = baseOf('Ellen', 1);
      final seeded = seed([
        updateJob(101, state: DownloadJobState.updating, step: UpdateStep.writing, mods: [ellen]),
        updateJob(102),
      ]);
      await seeded.cancelAllUpdates();
      expect(jobOf(101).stopOnSettle, isTrue);
      expect(layersInRun(jobs()).contains('Ellen', ellen.layer), isTrue, reason: 'the write finishes and is recorded');

      rig.controlled(7);
      final refused = seeded.enqueueUpdates([
        UpdateEnqueue(file: fileFor(7), subject: 'Ellen', task: UpdateTask(mods: [ellen])),
      ]).single;
      expect(refused.notAdded, UpdateNotAdded.inRun);
      expect(updateJobOfMod(jobs(), 'Ellen')?.job.seq, 101, reason: 'its row follows the write, whose Undo reaches it');

      seeded.settleUpdate(101, const UpdateStageWritten(JobOutcome.updated));
      expect(layersInRun(jobs()).isEmpty, isTrue);
      expect(enqueueUpdate(7, [ellen]), isNotNull, reason: 'the layer is free once the write ends');
    });

    test('a press for the file of a job Cancel all let finish adds nothing until that job lets go of it', () async {
      final ellen = baseOf('Ellen', 1);
      final archive = File(p.join(rig.temp.path, 'mod101.zip'))..writeAsStringSync('bytes');
      final seeded = seed([
        updateJob(101, state: DownloadJobState.updating, step: UpdateStep.unpacking, mods: [ellen], archive: archive),
      ]);
      await seeded.cancelAllUpdates();

      // A new transfer of the file would land as the archive this unpack reads, and its settle deletes by that name.
      // Another mod of the same archive, since Ellen's own layer is still held.
      final refused = seeded.enqueueUpdates([
        UpdateEnqueue(file: fileFor(101), subject: 'Ellen Alt', task: UpdateTask(mods: [baseOf('Ellen Alt', 1)])),
      ]).single;
      expect(refused.job, isNull);
      expect(refused.notAdded, UpdateNotAdded.fileHeld);

      seeded.settleUpdate(101, const UpdateStageReady());
      expect(gone(101), isTrue, reason: 'it lands and is not written');
      await waitUntil(() => !archive.existsSync(), 'its archive to go');

      rig.controlled(101);
      expect(enqueueUpdate(101, [ellen]), isNotNull, reason: 'the file is free again');
    });
  });

  group('Try again', () {
    test('a failed transfer goes to the end of the line with its own stall to spare', () {
      rig.controlled(1);
      rig.controlled(2);
      rig.controlled(3);
      final seeded = seed([
        updateJob(101, state: DownloadJobState.failed, error: const DownloadStalledException('', stallTimeout: Duration(seconds: 60))),
      ]);
      for (final fileId in [1, 2, 3]) {
        enqueueUpdate(fileId, [baseOf('mod$fileId', fileId)]);
      }
      seeded.retry(101);
      expect(jobOf(101).state, DownloadJobState.queued, reason: 'three are ahead of it');
      expect(jobOf(101).deferred, isTrue);
      expect(jobOf(101).stalled, isFalse, reason: 'being tried again and having stalled are two flags');
      expect(jobOf(101).error, isNull);
    });

    test('is refused after a failure past the download', () {
      final seeded = seed([
        updateJob(101, state: DownloadJobState.failed, error: const UpdateFailure(UpdateFailureKind.unpackFailed)),
      ]);
      seeded.retry(101);
      expect(jobOf(101).state, DownloadJobState.failed);
    });

    test('is refused while another job of the run holds its layer', () {
      final ellen = baseOf('Ellen', 1);
      rig.controlled(7);
      final seeded = seed([
        updateJob(101, state: DownloadJobState.failed, mods: [ellen], error: const DownloadNetworkException('reset')),
      ]);
      enqueueUpdate(7, [ellen]);
      seeded.retry(101);
      expect(jobOf(101).state, DownloadJobState.failed);
    });

    for (final step in [UpdateStep.writing, UpdateStep.unpacking]) {
      test('is refused while a later job of the same folder is at ${step.name}, Cancel all reaching it or not, and offered once it ends',
          () async {
        rig.controlled(101);
        final seeded = seed([
          updateJob(101, state: DownloadJobState.failed, mods: [baseOf('Ellen', 101)], error: const DownloadNetworkException('reset')),
          updateJob(102, state: DownloadJobState.updating, step: step, mods: [patchOf('Ellen', 102)]),
          updateJob(103),
        ]);
        seeded.retry(101);
        expect(jobOf(101).state, DownloadJobState.failed, reason: 'its folder is being worked on by a later job');

        await seeded.cancelAllUpdates();
        expect(jobOf(102).stopOnSettle, isTrue);
        expect(offersTryAgain(jobOf(101), jobs()), isFalse, reason: 'a job Cancel all let finish still works on the folder');
        seeded.retry(101);
        expect(jobOf(101).state, DownloadJobState.failed);

        seeded.settleUpdate(
          102,
          step == UpdateStep.writing ? const UpdateStageWritten(JobOutcome.patchAdded) : const UpdateStageReady(),
        );
        expect(offersTryAgain(jobOf(101), jobs()), isTrue);
        seeded.retry(101);
        expect(jobOf(101).state, DownloadJobState.running);
      });
    }
  });

  group('the ends of a job', () {
    test('Skip at a question leaves the row as skipped; Cancel takes it off the list', () async {
      final seeded = seed([
        updateJob(1, state: DownloadJobState.waiting),
        updateJob(2, state: DownloadJobState.waiting),
      ]);
      await seeded.skipUpdate(1);
      expect(jobOf(1).outcome, JobOutcome.skipped);
      expect(jobOf(1).skipReason, UpdateSkipReason.skippedByUser);
      expect(jobOf(1).resultFor('mod1')?.skipReason, UpdateSkipReason.skippedByUser);
      await seeded.cancel(2);
      expect(gone(2), isTrue);
    });

    test('an undone row stays, and Clear finished takes finished rows away', () {
      final seeded = seed([updateJob(1, state: DownloadJobState.updating, step: UpdateStep.writing)]);
      seeded.settleUpdate(1, const UpdateStageWritten(JobOutcome.updated));
      expect(jobOf(1).installed, ['mod1']);
      seeded.markUndone(1, 'mod1');
      expect(jobOf(1).resultFor('mod1')!.undone, isTrue);
      expect(jobOf(1).outcome, JobOutcome.undone);
      seeded.clearFinished();
      expect(gone(1), isTrue);
    });

    test('a job of several mods is undone one folder at a time, and is undone once every write is', () {
      final seeded = seed([
        updateJob(1, state: DownloadJobState.updating, step: UpdateStep.writing, mods: [baseOf('Ellen', 1), baseOf('Miyabi', 1)]),
      ]);
      seeded.settleUpdate(1, const UpdateStageWritten(JobOutcome.updated));

      seeded.markUndoFailed(1, 'Ellen', UpdateUndoProblem.snapshotGone);
      expect(jobOf(1).resultFor('Ellen')!.undoProblem, UpdateUndoProblem.snapshotGone);
      expect(jobOf(1).resultFor('Ellen')!.undone, isFalse);

      seeded.markUndone(1, 'Ellen');
      expect(jobOf(1).resultFor('Ellen')!.undone, isTrue);
      expect(jobOf(1).resultFor('Ellen')!.undoProblem, isNull, reason: 'a press that worked clears the last one\'s reason');
      expect(jobOf(1).resultFor('Miyabi')!.undone, isFalse, reason: 'each folder has its own Undo');
      expect(jobOf(1).outcome, JobOutcome.updated, reason: 'Miyabi is still updated');

      seeded.markUndone(1, 'Miyabi');
      expect(jobOf(1).outcome, JobOutcome.undone);
    });

    test('a failed job whose written mod is undone stays failed', () {
      final seeded = seed([
        updateJob(1, state: DownloadJobState.updating, step: UpdateStep.writing, mods: [baseOf('Ellen', 1), baseOf('Miyabi', 1)]),
      ]);
      const failure = UpdateFailure(UpdateFailureKind.refused);
      seeded.settleUpdate(
        1,
        UpdateStageFailed(failure, results: [UpdateModResult.written(baseOf('Ellen', 1))]),
      );
      seeded.markUndone(1, 'Ellen');
      expect(jobOf(1).state, DownloadJobState.failed);
      expect(jobOf(1).resultFor('Ellen')!.undone, isTrue);
    });

    test("the Updates page's Clear finished takes only the run's finished rows", () {
      final seeded = seed([
        updateJob(1, state: DownloadJobState.done),
        updateJob(2, state: DownloadJobState.waiting),
        DownloadJob(
          seq: 3,
          request: DownloadRequest(url: Uri.parse('https://gamebanana.com/dl/3')),
          intent: DownloadIntent.install,
          subject: 'Browse 3',
          file: GbFile(idRow: 3),
          state: DownloadJobState.done,
        ),
      ]);
      seeded.clearFinished(updatesOnly: true);
      expect([for (final j in jobs()) j.seq], [2, 3]);
    });

    test("the Updates page's Clear finished leaves a finished reinstall, which its run line does not count", () {
      final seeded = seed([
        updateJob(1, state: DownloadJobState.done),
        updateJob(2, state: DownloadJobState.done, kind: UpdateKind.reinstall),
      ]);
      seeded.clearFinished(updatesOnly: true);
      expect([for (final j in jobs()) j.seq], [2]);
      seeded.clearFinished();
      expect(jobs(), isEmpty, reason: "the panel's Clear finished takes it");
    });

    test('neither Clear finished takes a failed update, which only Remove from the list does', () {
      final seeded = seed([
        updateJob(1, state: DownloadJobState.failed),
        updateJob(2, state: DownloadJobState.done),
        DownloadJob(
          seq: 3,
          request: DownloadRequest(url: Uri.parse('https://gamebanana.com/dl/3')),
          intent: DownloadIntent.install,
          subject: 'Browse 3',
          file: GbFile(idRow: 3),
          state: DownloadJobState.failed,
        ),
      ]);
      seeded.clearFinished(updatesOnly: true);
      expect([for (final j in jobs()) j.seq], [1, 3]);
      seeded.clearFinished();
      expect([for (final j in jobs()) j.seq], [1], reason: 'a failed download is a Finished row, cleared as before');
      seeded.remove(1);
      expect(jobs(), isEmpty);
    });

    test('a writing job carries the part of its write that has started, and a new write starts without one', () {
      final seeded = seed([updateJob(1, state: DownloadJobState.updating, step: UpdateStep.writing)]);
      seeded.reportWriteStep(1, const UpdateWriting('mod1', UpdateWriteStep.replacingFiles));
      expect(jobOf(1).writing?.step, UpdateWriteStep.replacingFiles);

      seeded.settleUpdate(1, const UpdateStageAsks(UpdateWait(UpdateQuestionKind.unrecordedPatch)));
      seeded.reportWriteStep(1, const UpdateWriting('mod1', UpdateWriteStep.linking));
      expect(jobOf(1).writing?.step, UpdateWriteStep.replacingFiles, reason: 'only a writing job takes a step');
    });

    test('a job that ends before its unpack deletes its archive; one that could not be unpacked keeps it', () async {
      File archive(String name) => File(p.join(rig.temp.path, name))..writeAsStringSync('bytes');
      final gone = archive('gone.zip');
      final broken = archive('broken.zip');
      final seeded = seed([
        updateJob(1, state: DownloadJobState.updating, step: UpdateStep.unpacking, archive: gone),
        updateJob(2, state: DownloadJobState.updating, step: UpdateStep.unpacking, archive: broken),
      ]);
      seeded.settleUpdate(1, const UpdateStageSkipped(UpdateSkipReason.modGone));
      seeded.settleUpdate(2, const UpdateStageFailed(UpdateFailure(UpdateFailureKind.unpackFailed)));
      await waitUntil(() => !gone.existsSync(), 'the skipped job\'s archive to go');
      expect(broken.existsSync(), isTrue, reason: 'kept, as an install keeps one it could not unpack');
    });

    test('an answered question goes back to the unpack lane ahead of the jobs that have not waited', () {
      final seeded = seed([
        updateJob(1, state: DownloadJobState.downloaded),
        updateJob(2, state: DownloadJobState.waiting).withUpdateWait(const UpdateWait(UpdateQuestionKind.password)),
      ]);
      seeded.answerUpdate(2, asking: 0, prepared: 'the answer', password: 'secret');
      expect(jobOf(2).state, DownloadJobState.downloaded);
      expect(jobOf(2).hasWaited, isTrue);
      expect(jobOf(2).password, 'secret');
      final claimed = seeded.claimNextUpdateUnpack();
      expect(claimed?.seq, 2);
      expect(claimed?.prepared, 'the answer');

      seeded.settleUpdate(2, const UpdateStageReady());
      expect(jobOf(2).password, isNull, reason: 'a password goes once the unpack it was given for has run');
    });

    test('a question at the write leaves the install lane and keeps its place under the lookahead', () {
      final seeded = seed([updateJob(1, state: DownloadJobState.updating, step: UpdateStep.writing)]);
      seeded.settleUpdate(1, const UpdateStageAsks(UpdateWait(UpdateQuestionKind.folders)));
      expect(jobOf(1).state, DownloadJobState.waiting);
      expect(jobOf(1).updateWait?.question, UpdateQuestionKind.folders);
      expect(container.read(updateJobOfModProvider('mod1'))?.job.seq, 1);
    });

    test("a mod's row is not told about a change to another job, and is told about one to its own", () {
      final seeded = seed([
        updateJob(1, state: DownloadJobState.updating, step: UpdateStep.unpacked),
        updateJob(2, state: DownloadJobState.updating, step: UpdateStep.writing),
      ]);
      final before = container.read(updateJobOfModProvider('mod1'));

      seeded.reportWriteStep(2, const UpdateWriting('mod2', UpdateWriteStep.replacingFiles));
      expect(container.read(updateJobOfModProvider('mod1')), before, reason: 'equal, so its row is not rebuilt');
      seeded.settleUpdate(1, const UpdateStageAsks(UpdateWait(UpdateQuestionKind.unrecordedPatch)));
      expect(container.read(updateJobOfModProvider('mod1')), isNot(before));
    });

    test('an answer or a Skip given to another question than the one the job waits on changes nothing', () async {
      final seeded = seed([
        updateJob(1, state: DownloadJobState.waiting).withUpdateWait(const UpdateWait(UpdateQuestionKind.password, asking: 2)),
      ]);
      expect(seeded.answerUpdate(1, asking: 1, password: 'secret'), isFalse);
      await seeded.skipUpdate(1, asking: 1);
      expect(jobOf(1).state, DownloadJobState.waiting);
      expect(jobOf(1).updateWait?.asking, 2);
      expect(jobOf(1).password, isNull);
      expect(jobOf(1).modResults, isEmpty);

      expect(seeded.answerUpdate(1, asking: 2, password: 'secret'), isTrue, reason: 'the question it does wait on');
      expect(jobOf(1).state, DownloadJobState.downloaded);
    });

    test('a mod skipped at its question while its job went on keeps that skip however the job ends', () async {
      for (final end in [
        const UpdateStageFailed(UpdateFailure(UpdateFailureKind.unpackGone)) as UpdateStageResult,
        const UpdateStageSkipped(UpdateSkipReason.modGone),
        UpdateStageSkipped(
          UpdateSkipReason.beingWritten,
          results: [for (final id in ['P', 'S']) UpdateModResult.skipped(baseOf(id, 1), UpdateSkipReason.beingWritten)],
        ),
      ]) {
        final mods = [baseOf('P', 1), baseOf('S', 1)];
        final seeded = seed([
          updateJob(1, state: DownloadJobState.waiting, mods: mods)
              .withUpdateWait(const UpdateWait(UpdateQuestionKind.patchShaped, modId: 'S')),
        ]);
        expect(
          seeded.answerUpdate(1, asking: 0, skipping: UpdateModResult.skipped(mods[1], UpdateSkipReason.skippedByUser)),
          isTrue,
        );
        expect(seeded.claimNextUpdateUnpack()?.seq, 1);
        seeded.settleUpdate(1, end);

        final job = jobOf(1);
        final s = job.resultFor('S')!;
        expect((s.end, s.skipReason), (UpdateModEnd.skipped, UpdateSkipReason.skippedByUser), reason: '$end');
        final p = job.resultFor('P')!;
        expect(
          (p.end, p.skipReason),
          switch (end) {
            UpdateStageFailed() => (UpdateModEnd.failed, null),
            UpdateStageSkipped(:final reason) => (UpdateModEnd.skipped, reason),
            _ => fail('$end'),
          },
          reason: 'the other mod ends as the stage said',
        );
      }
    });

    /// Job 1 for P and S, waiting on a question about [about], skipped there by the user, and claimed by the unpack lane again.
    DownloadQueue skippedAt(String about) {
      final mods = [baseOf('P', 1), baseOf('S', 1)];
      final seeded = seed([
        updateJob(1, state: DownloadJobState.waiting, mods: mods)
            .withUpdateWait(UpdateWait(UpdateQuestionKind.patchShaped, modId: about)),
      ]);
      final skipped = mods.firstWhere((m) => m.modId == about);
      expect(seeded.answerUpdate(1, asking: 0, skipping: UpdateModResult.skipped(skipped, UpdateSkipReason.skippedByUser)), isTrue);
      expect(seeded.claimNextUpdateUnpack()?.seq, 1);
      return seeded;
    }

    test('a job claimed the moment its question is answered already holds the skip given with the answer', () {
      final mods = [baseOf('P', 1), baseOf('S', 1)];
      final seeded = seed([
        updateJob(1, state: DownloadJobState.waiting, mods: mods)
            .withUpdateWait(const UpdateWait(UpdateQuestionKind.patchShaped, modId: 'S')),
      ]);
      // As the host does: it claims from inside the queue's change, before the answer returns.
      DownloadJob? claimed;
      container.listen(downloadQueueProvider, (_, _) => claimed ??= seeded.claimNextUpdateUnpack());

      seeded.answerUpdate(1, asking: 0, skipping: UpdateModResult.skipped(mods[1], UpdateSkipReason.skippedByUser));
      expect(claimed?.seq, 1);
      expect(claimed?.resultFor('S')?.skipReason, UpdateSkipReason.skippedByUser);
    });

    test("a job its stage skips as a whole takes its first mod's reason, here the user's Skip of it", () {
      skippedAt('P').settleUpdate(1, const UpdateStageSkipped(UpdateSkipReason.beingWritten));
      expect(jobOf(1).skipReason, UpdateSkipReason.skippedByUser);
      expect(jobOf(1).resultFor('S')?.skipReason, UpdateSkipReason.sharedFileNotWritten);
    });

    test("a job its stage skips as a whole takes the stage's reason when its first mod has none", () {
      final seeded = seed([updateJob(1, state: DownloadJobState.updating, step: UpdateStep.unpacking)]);
      seeded.settleUpdate(
        1,
        UpdateStageSkipped(
          UpdateSkipReason.beingWritten,
          results: [UpdateModResult(baseOf('mod1', 1), UpdateModEnd.refused, failure: const UpdateFailure(UpdateFailureKind.refused))],
        ),
      );
      expect(jobOf(1).resultFor('mod1')?.skipReason, isNull);
      expect(jobOf(1).skipReason, UpdateSkipReason.beingWritten);
    });

    test("the user's Skip of a mod wins over what the stage finds about it later: already updated, or ignored meanwhile", () {
      for (final end in [
        UpdateStageWritten(JobOutcome.updated, results: [
          UpdateModResult.written(baseOf('P', 1)),
          UpdateModResult.skipped(baseOf('S', 1), UpdateSkipReason.alreadyUpdated),
        ]) as UpdateStageResult,
        UpdateStageSkipped(UpdateSkipReason.ignoredMeanwhile, results: [
          UpdateModResult.skipped(baseOf('P', 1), UpdateSkipReason.ignoredMeanwhile),
          UpdateModResult.skipped(baseOf('S', 1), UpdateSkipReason.ignoredMeanwhile),
        ]),
      ]) {
        skippedAt('S').settleUpdate(1, end);
        final s = jobOf(1).resultFor('S')!;
        expect((s.end, s.skipReason), (UpdateModEnd.skipped, UpdateSkipReason.skippedByUser), reason: '$end');
      }
    });

    test('Skip with a reason of its own leaves the row skipped for it', () async {
      final seeded = seed([updateJob(1, state: DownloadJobState.waiting)]);
      await seeded.skipUpdate(1, reason: UpdateSkipReason.modGone);
      expect(jobOf(1).skipReason, UpdateSkipReason.modGone);
      expect(jobOf(1).resultFor('mod1')?.skipReason, UpdateSkipReason.modGone);
    });
  });

  group('closing', () {
    test('once the app is closing, no install and no update starts its write, and nothing is unpacked', () {
      final seeded = seed([
        updateJob(1, state: DownloadJobState.updating, step: UpdateStep.unpacked),
        updateJob(2, state: DownloadJobState.downloaded),
      ]);
      WritesInFlight.shared.close();
      expect(seeded.claimNextForHost(), isNull);
      expect(seeded.claimNextUpdateUnpack(), isNull);

      WritesInFlight.shared.reopenForTests();
      expect(seeded.claimNextForHost()?.seq, 1);
    });

    test('a claim made from inside a tracked write is held back too', () async {
      final seeded = seed([updateJob(1, state: DownloadJobState.updating, step: UpdateStep.unpacked)]);
      DownloadJob? claimed;
      await WritesInFlight.shared.track(() async {
        WritesInFlight.shared.close();
        claimed = seeded.claimNextForHost();
      });
      expect(claimed, isNull);
    });
  });
}
