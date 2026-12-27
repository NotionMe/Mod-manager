import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/services/download/download_exceptions.dart';
import 'package:zenith/services/download/download_job.dart';
import 'package:zenith/services/download/download_queue.dart';
import 'package:zenith/services/log/log_level.dart';
import 'package:zenith/services/log/log_record.dart';

import '../support/download_queue_rig.dart';
import '../support/fake_download_transport.dart';
import '../support/log_capture.dart';

/// The queue, end to end, against a scripted transport and a temp directory.
///
/// The service underneath is already covered by `download_service_test.dart`;
/// what is new here is everything *between* downloads — the cap, the handover to
/// the host, and the four ways a job can stop.
void main() {
  late Directory temp;
  late FakeDownloadTransport transport;
  late ProviderContainer container;

  final body = List<int>.generate(200, (i) => i % 256);

  Uri urlFor(int fileId) => Uri.parse('https://gamebanana.com/dl/$fileId');

  GbFile fileFor(int fileId) => GbFile(
        idRow: fileId,
        file: 'mod$fileId.rar',
        filesize: body.length,
        downloadUrl: urlFor(fileId).toString(),
      );

  DownloadQueue queue() => container.read(downloadQueueProvider.notifier);
  List<DownloadJob> jobs() => container.read(downloadQueueProvider);

  DownloadJob jobOf(int seq) => jobs().firstWhere((j) => j.seq == seq);

  /// Whether the row left the list, as a cancelled or declined one does.
  bool gone(int seq) => jobs().every((j) => j.seq != seq);

  late DownloadQueueRig rig;

  setUp(() {
    rig = DownloadQueueRig();
    temp = rig.temp;
    transport = rig.transport;
    container = rig.container();
  });

  tearDown(() {
    container.dispose();
    rig.dispose();
  });

  DownloadJob enqueue(
    int fileId, {
    DownloadIntent intent = DownloadIntent.install,
  }) =>
      queue().enqueue(
        file: fileFor(fileId),
        subject: 'mod $fileId',
        intent: intent,
      );

  group('the cap', () {
    test('runs two and holds the third', () async {
      final controllers = [for (var i = 1; i <= 3; i++) rig.controlled(i, contentLength: body.length)];

      for (var i = 1; i <= 3; i++) {
        enqueue(i);
      }
      await settle();

      expect(jobOf(1).state, DownloadJobState.running);
      expect(jobOf(2).state, DownloadJobState.running);
      expect(jobOf(3).state, DownloadJobState.queued);

      // Finishing one frees exactly one slot, and the queue starts the next
      // without anyone asking it to.
      controllers[0].add(body);
      unawaited(controllers[0].close());
      await waitUntil(
        () => jobOf(1).state == DownloadJobState.downloaded,
        'the first transfer to finish',
      );

      expect(jobOf(3).state, DownloadJobState.running);
    });
  });

  group('asking twice', () {
    test('the same file is never fetched twice at once', () async {
      rig.controlled(1, contentLength: body.length);

      final first = enqueue(1);
      final second = enqueue(1);
      await settle();

      expect(second.seq, first.seq);
      expect(jobs(), hasLength(1));
      // One transfer, one `.part`, one resume record. Two would append two
      // streams into one plausible and corrupt archive.
      expect(transport.callCount, 1);
    });

    test('but a finished one can be asked for again', () async {
      transport.enqueue(urlFor(1), body: body);
      enqueue(1);
      await waitUntil(
        () => jobOf(1).state == DownloadJobState.downloaded,
        'the first attempt to finish',
      );
      queue().markDone(1);

      transport.enqueue(urlFor(1), body: body);
      final again = enqueue(1);
      expect(again.seq, isNot(1));
      await waitUntil(
        () => jobOf(again.seq).state == DownloadJobState.downloaded,
        'the second attempt to finish',
      );
    });
  });

  group('when the bytes land', () {
    test('an install job waits for the host, with its archive', () async {
      transport.enqueue(urlFor(1), body: body);
      enqueue(1);
      await waitUntil(
        () => jobOf(1).state == DownloadJobState.downloaded,
        'the transfer to finish',
      );

      final job = jobOf(1);
      expect(job.archive, isNotNull);
      expect(job.archive!.readAsBytesSync(), body);
    });

    test("a caller-owned job is handed to the named base's write, which ends it", () async {
      transport.enqueue(urlFor(1), body: body);
      final job = enqueue(1, intent: DownloadIntent.callerHandles);
      final result = await queue().completionOf(job.seq);

      expect(result.file.readAsBytesSync(), body);
      // Never `downloaded`: the host is told to ignore these. It stays on the
      // panel until the flow ends it.
      expect(jobOf(1).state, DownloadJobState.updating);
      queue().updateStep(1, UpdateStep.writing);
      expect(jobOf(1).updateStep, UpdateStep.writing);
      queue().endUpdate(1, const UpdateWritten(mods: ['Ellen']));
      expect(jobOf(1).state, DownloadJobState.done);
      expect(jobOf(1).outcome, JobOutcome.baseInstalled);
      expect(jobOf(1).installed, ['Ellen']);
      expect(jobOf(1).finishedAt, isNotNull);
    });

    test('an update declined leaves the list, one that failed is a failure with no retry', () async {
      transport.enqueue(urlFor(1), body: body);
      transport.enqueue(urlFor(2), body: body);
      final declined = enqueue(1, intent: DownloadIntent.callerHandles);
      final failed = enqueue(2, intent: DownloadIntent.callerHandles);
      await queue().completionOf(declined.seq);
      await queue().completionOf(failed.seq);

      queue().endUpdate(declined.seq, const UpdateDeclined());
      queue().endUpdate(failed.seq, const UpdateFailed('Update failed'));

      expect(gone(declined.seq), isTrue);
      expect(jobOf(failed.seq).state, DownloadJobState.failed);
      expect(jobOf(failed.seq).error, isA<InstallFailure>());
      expect('${jobOf(failed.seq).error}', 'Update failed');
    });

    test('an updating job cannot be cancelled', () async {
      transport.enqueue(urlFor(1), body: body);
      final job = enqueue(1, intent: DownloadIntent.callerHandles);
      await queue().completionOf(job.seq);
      await queue().cancel(job.seq);
      expect(jobOf(job.seq).state, DownloadJobState.updating);
    });
  });

  group('the handover', () {
    test('claims one job and refuses to claim a second', () async {
      transport.enqueue(urlFor(1), body: body);
      transport.enqueue(urlFor(2), body: body);
      enqueue(1);
      enqueue(2);
      await waitUntil(
        () => jobs().every((j) => j.state == DownloadJobState.downloaded),
        'both transfers to finish',
      );

      final claimed = queue().claimNextForHost();
      expect(claimed?.seq, 1);
      expect(claimed?.state, DownloadJobState.installing);
      expect(queue().claimNextForHost(), isNull);

      queue().markDone(1);
      expect(queue().claimNextForHost()?.seq, 2);
    });
  });

  group('stopping', () {
    test('a queued job is cancelled without ever connecting', () async {
      for (var i = 1; i <= 3; i++) {
        rig.controlled(i, contentLength: body.length);
      }
      for (var i = 1; i <= 3; i++) {
        enqueue(i);
      }
      await settle();

      await queue().cancel(3);
      expect(gone(3), isTrue);
      expect(transport.callCount, 2);
    });

    test('a running job stops and frees its slot', () async {
      for (var i = 1; i <= 3; i++) {
        rig.controlled(i, contentLength: body.length);
      }
      for (var i = 1; i <= 3; i++) {
        enqueue(i);
      }
      await settle();

      await queue().cancel(1);
      await waitUntil(
        () => jobOf(3).state == DownloadJobState.running,
        'the freed slot to be taken by the next job',
      );

      expect(gone(1), isTrue);
    });

    test('a cancelled transfer leaves the list and takes its partial with it', () async {
      // Nothing to read on a row the user asked to stop, and no failure the
      // sidebar should count.
      final controller = rig.controlled(1, contentLength: body.length);
      enqueue(1);
      await settle();
      controller.add(body.sublist(0, 50));
      await settle();

      await queue().cancel(1);
      await waitUntil(() => gone(1), 'the row to leave');
      expect(temp.listSync().whereType<File>().where((f) => f.path.endsWith('.part')), isEmpty);
    });

    test('an installing job cannot be cancelled', () async {
      // The refusal lives here rather than only in the button that declines to
      // offer it: there is no safe stopping point between the unpack and the
      // import, and the archive delete below would pull the file out from under
      // a running extraction.
      transport.enqueue(urlFor(1), body: body);
      enqueue(1);
      await waitUntil(
        () => jobOf(1).state == DownloadJobState.downloaded,
        'the transfer to finish',
      );
      final archive = jobOf(1).archive!;
      queue().claimNextForHost();
      expect(jobOf(1).state, DownloadJobState.installing);

      await queue().cancel(1);

      expect(jobOf(1).state, DownloadJobState.installing);
      expect(archive.existsSync(), isTrue);
    });

    test('an archive that cannot be deleted is logged, and the cancel still goes through', () async {
      final log = LogCapture.install();
      transport.enqueue(urlFor(1), body: body);
      enqueue(1);
      await waitUntil(() => jobOf(1).state == DownloadJobState.downloaded, 'the bytes to land');
      final archive = jobOf(1).archive!;
      Process.runSync('chmod', ['555', archive.parent.path]);
      addTearDown(() => Process.runSync('chmod', ['755', archive.parent.path]));

      await queue().cancel(1);

      expect(gone(1), isTrue);
      expect(archive.existsSync(), isTrue);
      final record = log.withMessage('could not delete a consumed archive').single;
      expect(record.level, LogLevel.warning);
      expect(record.fields['archive'], archive.path);
    }, skip: Platform.isWindows ? 'chmod has no Windows counterpart' : false);

    test('cancelling after the bytes landed takes the archive with it',
        () async {
      // Nothing else will ever come for it — the install that would have
      // consumed it is what is being called off — so leaving it would be
      // several hundred megabytes in a folder the user does not manage.
      transport.enqueue(urlFor(1), body: body);
      enqueue(1);
      await waitUntil(
        () => jobOf(1).state == DownloadJobState.downloaded,
        'the transfer to finish',
      );

      final archive = jobOf(1).archive!;
      expect(archive.existsSync(), isTrue);

      await queue().cancel(1);
      expect(gone(1), isTrue);
      expect(archive.existsSync(), isFalse);
    });
  });

  group('pause', () {
    test('keeps the partial, frees the slot for the next job, and Resume puts it first in line', () async {
      final first = rig.controlled(1, contentLength: body.length);
      final second = rig.controlled(2, contentLength: body.length);
      rig.controlled(3, contentLength: body.length);
      for (var i = 1; i <= 3; i++) {
        enqueue(i);
      }
      await settle();
      first.add(body.sublist(0, 80));
      await waitUntil(() => (jobOf(1).progress?.received ?? 0) == 80, 'bytes to arrive');

      await queue().pause(1);
      await waitUntil(() => jobOf(3).state == DownloadJobState.running, 'the freed slot to go to the next job');
      expect(jobOf(1).state, DownloadJobState.paused);
      expect(jobOf(1).error, isNull);
      final part = File('${temp.path}/mod1.rar.part');
      expect(part.existsSync(), isTrue, reason: 'the partial is what Resume picks up from');
      expect(part.lengthSync(), 80);

      // A free slot: the resumed job takes it, ahead of any queued job.
      queue().resume(1);
      expect(jobOf(1).state, DownloadJobState.queued);
      expect(jobOf(1).resumed, isTrue);
      // A 200 to the ranged request starts over, under the resume policy; either way the archive is whole.
      transport.enqueue(urlFor(1), body: body);
      second.add(body);
      unawaited(second.close());
      await waitUntil(() => jobOf(1).state == DownloadJobState.downloaded, 'the resumed transfer to finish');
      expect(jobOf(1).archive!.readAsBytesSync(), body);
    });

    test('a second Install of a paused file resumes it rather than starting another', () async {
      rig.controlled(1, contentLength: body.length);
      final job = enqueue(1);
      await settle();
      await queue().pause(1);
      await waitUntil(() => jobOf(1).state == DownloadJobState.paused, 'the pause');

      rig.controlled(1, contentLength: body.length);
      final again = enqueue(1);
      expect(again.seq, job.seq);
      expect(jobs(), hasLength(1));
      await waitUntil(() => jobOf(1).state == DownloadJobState.running, 'the resume');
    });

    test('cancelling a paused job deletes its partial and leaves the list', () async {
      final controller = rig.controlled(1, contentLength: body.length);
      enqueue(1);
      await settle();
      controller.add(body.sublist(0, 40));
      await waitUntil(() => (jobOf(1).progress?.received ?? 0) == 40, 'bytes to arrive');
      await queue().pause(1);
      await waitUntil(() => jobOf(1).state == DownloadJobState.paused, 'the pause');
      expect(File('${temp.path}/mod1.rar.part').existsSync(), isTrue);

      await queue().cancel(1);
      expect(gone(1), isTrue);
      expect(File('${temp.path}/mod1.rar.part').existsSync(), isFalse);
      expect(File('${temp.path}/mod1.rar.part.json').existsSync(), isFalse);
    });

    test('Resume pressed before the pause has stopped the transfer waits for the stop, and the row keeps going',
        () async {
      final first = rig.controlled(1, contentLength: body.length);
      enqueue(1);
      await settle();
      first.add(body.sublist(0, 80));
      await waitUntil(() => (jobOf(1).progress?.received ?? 0) == 80, 'bytes to arrive');

      transport.enqueue(urlFor(1), body: body);
      // In the same turn: the stop the pause asked for has not come back yet.
      final paused = queue().pause(1);
      queue().resume(1);
      expect(jobOf(1).state, DownloadJobState.paused, reason: 'a second transfer now would share the .part');
      expect(transport.requests, hasLength(1));

      await paused;
      await waitUntil(() => jobOf(1).state == DownloadJobState.downloaded, 'the resumed transfer to finish');
      expect(jobs(), hasLength(1));
      expect(transport.requests, hasLength(2));
      expect(jobOf(1).archive!.readAsBytesSync(), body);
    });

    test('Cancel pressed before the pause has stopped the transfer still takes the row and the partial', () async {
      final controller = rig.controlled(1, contentLength: body.length);
      enqueue(1);
      await settle();
      controller.add(body.sublist(0, 40));
      await waitUntil(() => (jobOf(1).progress?.received ?? 0) == 40, 'bytes to arrive');

      final paused = queue().pause(1);
      await queue().cancel(1);
      await paused;
      await settle();

      expect(gone(1), isTrue);
      expect(File('${temp.path}/mod1.rar.part').existsSync(), isFalse);
    });

    test('Remove from queue on a resumed download takes its partial too', () async {
      final first = rig.controlled(1, contentLength: body.length);
      rig.controlled(2, contentLength: body.length);
      rig.controlled(3, contentLength: body.length);
      for (var i = 1; i <= 3; i++) {
        enqueue(i);
      }
      await settle();
      first.add(body.sublist(0, 40));
      await waitUntil(() => (jobOf(1).progress?.received ?? 0) == 40, 'bytes to arrive');
      await queue().pause(1);
      await waitUntil(() => jobOf(3).state == DownloadJobState.running, 'the freed slot to go to the next job');

      // Both slots are taken, so the resumed download waits in line.
      queue().resume(1);
      expect(jobOf(1).state, DownloadJobState.queued);
      expect(jobOf(1).resumed, isTrue);
      expect(File('${temp.path}/mod1.rar.part').existsSync(), isTrue);

      await queue().cancel(1);
      expect(gone(1), isTrue);
      expect(File('${temp.path}/mod1.rar.part').existsSync(), isFalse);
      expect(File('${temp.path}/mod1.rar.part.json').existsSync(), isFalse);
    });

    test('a new press on a paused file takes over what happens once it lands', () async {
      rig.controlled(1, contentLength: body.length);
      queue().enqueue(file: fileFor(1), subject: 'mod 1', intent: DownloadIntent.keepArchive);
      await settle();
      await queue().pause(1);
      await waitUntil(() => jobOf(1).state == DownloadJobState.paused, 'the pause');

      rig.controlled(1, contentLength: body.length);
      queue().enqueue(
        file: fileFor(1),
        subject: 'Mod One',
        intent: DownloadIntent.install,
        characterId: 'sunbringer',
        characterMember: 'eldreda',
        turnOn: true,
      );

      final job = jobOf(1);
      expect(jobs(), hasLength(1));
      expect(job.intent, DownloadIntent.install);
      expect(job.characterId, 'sunbringer');
      expect(job.characterMember, 'eldreda');
      expect(job.turnOn, isTrue);
      expect(job.subject, 'Mod One');
      await waitUntil(() => jobOf(1).state == DownloadJobState.running, 'the resume');
    });

    test('an update download does not pause', () async {
      rig.controlled(1, contentLength: body.length);
      enqueue(1, intent: DownloadIntent.callerHandles);
      await settle();
      await queue().pause(1);
      expect(jobOf(1).state, DownloadJobState.running);
    });
  });

  group('waiting for the user', () {
    Future<void> landed(int fileId) async {
      transport.enqueue(urlFor(fileId), body: body);
      enqueue(fileId);
      await waitUntil(() => jobs().any((j) => j.file.idRow == fileId && j.state == DownloadJobState.downloaded),
          'the transfer to land');
    }

    test('a waiting job frees the install slot, and once answered goes ahead of jobs that have not waited', () async {
      await landed(1);
      await landed(2);
      await landed(3);
      expect(queue().claimNextForHost()?.seq, 1);
      queue().markWaiting(1, const InstallWait(InstallQuestion.severalFolders, folderCount: 3), prepared: 'kept');
      expect(jobOf(1).state, DownloadJobState.waiting);
      expect(jobOf(1).wait?.folderCount, 3);

      // The slot is free: the next job installs while the first waits.
      expect(queue().claimNextForHost()?.seq, 2);
      queue().markDone(2, outcome: JobOutcome.installed, installed: const ['B']);

      queue().markAnswered(1, prepared: 'answered');
      expect(jobOf(1).state, DownloadJobState.downloaded);
      expect(jobOf(1).wait, isNull);
      expect(queue().claimNextForHost()?.seq, 1, reason: 'answered, so ahead of job 3');
      expect(jobOf(1).prepared, 'answered');
    });

    test("Don't install deletes the archive and the unpacked folders, and the row leaves the list", () async {
      await landed(1);
      final archive = jobOf(1).archive!;
      final extract = Directory.systemTemp.createTempSync('zzz_archive_extract_');
      final folder = Directory('${extract.path}/Mod')..createSync();
      queue().claimNextForHost();
      queue().markWaiting(1, const InstallWait(InstallQuestion.patch), unpacked: [folder.path]);

      await queue().decline(1);

      expect(gone(1), isTrue);
      expect(archive.existsSync(), isFalse);
      expect(extract.existsSync(), isFalse);
    });

    test('Cancel on an answered download waiting for the slot deletes the folders it unpacked', () async {
      await landed(1);
      final extract = Directory.systemTemp.createTempSync('zzz_archive_extract_');
      final folder = Directory('${extract.path}/Mod')..createSync();
      queue().claimNextForHost();
      queue().markWaiting(1, const InstallWait(InstallQuestion.severalFolders, folderCount: 2), unpacked: [folder.path]);
      queue().markAnswered(1, prepared: 'answered');
      expect(jobOf(1).state, DownloadJobState.downloaded);

      await queue().cancel(1);

      expect(gone(1), isTrue);
      expect(extract.existsSync(), isFalse);
    });

    test('the password goes once the unpack it was given for has run', () async {
      await landed(1);
      queue().claimNextForHost();
      queue().markWaiting(1, const InstallWait(InstallQuestion.password));
      queue().markAnswered(1, password: 'SECRET');
      queue().claimNextForHost();
      queue().dropPassword(1);
      expect(jobOf(1).password, isNull);
      expect(jobOf(1).state, DownloadJobState.installing);
    });

    test('a password is held until the run it was given for, then dropped', () async {
      await landed(1);
      queue().claimNextForHost();
      queue().markWaiting(1, const InstallWait(InstallQuestion.password));
      queue().markAnswered(1, password: 'SECRET');
      expect(jobOf(1).password, 'SECRET');
      queue().claimNextForHost();
      expect(jobOf(1).password, 'SECRET');
      queue().markWaiting(1, const InstallWait(InstallQuestion.password, passwordFailed: true));
      expect(jobOf(1).password, isNull);
      expect(jobOf(1).wait?.passwordFailed, isTrue);
    });
  });

  group('what a job carries', () {
    test('the character, its member and Turn on after installing travel with it, through a retry', () async {
      transport.enqueueError(urlFor(1), const SocketException('no route'));
      queue().enqueue(
        file: fileFor(1),
        subject: 'mod 1',
        intent: DownloadIntent.install,
        characterId: 'sunbringer',
        characterMember: 'eldreda',
        turnOn: true,
      );
      expect((jobOf(1).characterId, jobOf(1).characterMember), ('sunbringer', 'eldreda'));
      expect(jobOf(1).turnOn, isTrue);
      await waitUntil(() => jobOf(1).state == DownloadJobState.failed, 'the transfer to fail');

      transport.enqueue(urlFor(1), body: body);
      queue().retry(1);
      await waitUntil(() => jobOf(1).state == DownloadJobState.downloaded, 'the retry to finish');
      expect((jobOf(1).characterId, jobOf(1).characterMember), ('sunbringer', 'eldreda'));
      expect(jobOf(1).turnOn, isTrue);
    });

    test('a job turns nothing on unless asked', () {
      transport.enqueue(urlFor(1), body: body);
      expect(enqueue(1).turnOn, isFalse);
    });
  });

  group('failure and retry', () {
    test('records the failure and offers the job back unchanged', () async {
      transport.enqueueError(urlFor(1), const SocketException('no route'));
      enqueue(1);
      await waitUntil(
        () => jobOf(1).state == DownloadJobState.failed,
        'the transfer to fail',
      );

      expect(jobOf(1).error, isA<DownloadNetworkException>());

      transport.enqueue(urlFor(1), body: body);
      queue().retry(1);
      await waitUntil(
        () => jobOf(1).state == DownloadJobState.downloaded,
        'the retry to finish',
      );

      // Same row, same place in the list — and the previous error is gone
      // rather than lingering under a job that has since succeeded.
      expect(jobs(), hasLength(1));
      expect(jobOf(1).state, DownloadJobState.downloaded);
      expect(jobOf(1).error, isNull);
    });

    test('a stale failed row cannot start a second transfer of the same file',
        () async {
      // The whole reason `enqueue` de-duplicates, reached around the back. Two
      // runs of one file write the same `.part` and the same resume record, and
      // append two streams into a corrupt archive that still looks plausible.
      //
      // Entirely reachable: the failed row stays in the panel by design, the
      // user presses Download on the same file again, and then presses Retry on
      // the older of the two rows now showing the same mod name.
      transport.enqueueError(urlFor(1), const SocketException('no route'));
      final first = enqueue(1);
      await waitUntil(
        () => jobOf(first.seq).state == DownloadJobState.failed,
        'the first attempt to fail',
      );

      rig.controlled(1, contentLength: body.length);
      final second = enqueue(1);
      await settle();
      expect(jobOf(second.seq).state, DownloadJobState.running);

      final callsBefore = transport.callCount;
      queue().retry(first.seq);
      await settle();

      expect(jobOf(first.seq).state, DownloadJobState.failed,
          reason: 'the stale row must stay put rather than restart');
      expect(transport.callCount, callsBefore,
          reason: 'no second transfer of a file already in flight');
    });

    test('a retried job can be awaited again', () async {
      transport.enqueueError(urlFor(1), const SocketException('no route'));
      final job = enqueue(1, intent: DownloadIntent.keepArchive);
      await expectLater(
        queue().completionOf(job.seq),
        throwsA(isA<DownloadNetworkException>()),
      );

      transport.enqueue(urlFor(1), body: body);
      queue().retry(job.seq);
      // A completer cannot be completed twice, so a retry has to replace it.
      // Without that the second attempt succeeds and nothing ever hears.
      final result = await queue().completionOf(job.seq);
      expect(result.file.readAsBytesSync(), body);
    });

    // A failed download has one error line with its cause, beside the card's own line (docs/logging.md §4 and §6).
    group('a failure is logged once, an error with its cause', () {
      late LogCapture capture;
      setUp(() => capture = LogCapture.install());
      List<LogRecord> failed() => capture.withMessage('download failed');

      test('a transfer that cannot reach the server', () async {
        transport.enqueueError(urlFor(1), const SocketException('no route'));
        enqueue(1);
        await waitUntil(() => jobOf(1).state == DownloadJobState.failed, 'the transfer to fail');

        expect(failed(), hasLength(1));
        final line = failed().single;
        expect(line.source, 'download');
        expect(line.level, LogLevel.error);
        expect(line.error, same(jobOf(1).error));
        expect(line.fields, containsPair('job', 1));
        expect(line.fields, containsPair('intent', 'install'));
        expect(line.fields, containsPair('mod', 'mod 1'));
        expect(line.fields, containsPair('file', 'mod1.rar'));
        expect(capture.lines[capture.records.indexOf(line)], contains('SocketException: no route'),
            reason: 'the rendered line names the error underneath, not only that the server was not reached');
      });

      test('a url that will not parse', () {
        final job = queue().enqueue(
          file: const GbFile(idRow: 1, file: 'broken.rar', downloadUrl: 'http://[oops'),
          subject: 'broken',
          intent: DownloadIntent.install,
        );
        expect(failed(), hasLength(1));
        expect(failed().single.error, same(job.error));
        expect(failed().single.fields, containsPair('file', 'broken.rar'));
      });

      test('a transfer that breaks after bytes arrived', () async {
        final controller = rig.controlled(1, contentLength: body.length);
        enqueue(1);
        controller.add(body.sublist(0, 80));
        await waitUntil(() => (jobOf(1).progress?.received ?? 0) == 80, 'bytes to arrive');
        controller.addError(const SocketException('connection reset'));
        await waitUntil(() => jobOf(1).state == DownloadJobState.failed, 'the transfer to fail');

        expect(failed(), hasLength(1));
        expect(failed().single.error, same(jobOf(1).error));
        expect(failed().single.fields, containsPair('received', 80));
      });

      test('a stall and a refusal for space, each a warning from the service and the failure from the queue', () async {
        rig.stallTimeout = const Duration(milliseconds: 100);
        rig.controlled(1);
        enqueue(1);
        await waitUntil(() => jobOf(1).state == DownloadJobState.failed, 'the stall');
        expect(jobOf(1).error, isA<DownloadStalledException>());

        rig.freeSpace = 1;
        transport.enqueue(urlFor(2), body: body);
        enqueue(2);
        await waitUntil(() => jobOf(2).state == DownloadJobState.failed, 'the refusal for space');
        expect(jobOf(2).error, isA<InsufficientSpaceException>());

        final stalled = capture.withMessage('transfer stalled');
        final refused = capture.withMessage('refused for space');
        expect((stalled.length, refused.length), (1, 1));
        expect(stalled.single.fields, allOf(containsPair('file', 'mod1.rar'), containsPair('file_id', 1)));
        expect(refused.single.fields, allOf(containsPair('file', 'mod2.rar'), containsPair('file_id', 2)));
        expect([...stalled, ...refused].map((r) => r.level), everyElement(LogLevel.warning));
        expect([for (final line in failed()) line.fields['job']], [1, 2], reason: 'both end the job');
        expect(failed().map((r) => r.level), everyElement(LogLevel.error));
        expect(failed()[0].error, same(jobOf(1).error));
        expect(failed()[1].error, same(jobOf(2).error));
      });
    });
  });

  group('clearing', () {
    test('takes the finished rows and leaves the rest', () async {
      transport.enqueue(urlFor(1), body: body);
      rig.controlled(2, contentLength: body.length);

      final finished = enqueue(1, intent: DownloadIntent.callerHandles);
      enqueue(2);
      await queue().completionOf(finished.seq);
      queue().endUpdate(finished.seq, const UpdateWritten());

      queue().clearFinished();
      expect(jobs().map((j) => j.seq), [2]);
    });

    test('a running job cannot be removed', () async {
      rig.controlled(1, contentLength: body.length);
      enqueue(1);
      await settle();

      queue().remove(1);
      expect(jobs(), hasLength(1));
    });
  });

  test('a url that will not parse arrives as a failed row, not silence',
      () async {
    // Both callers read a null return as "already reported", so an enqueue that
    // quietly refused turned pressing Download into nothing happening at all.
    final job = queue().enqueue(
      file: const GbFile(idRow: 1, downloadUrl: 'http://[oops'),
      subject: 'broken',
      intent: DownloadIntent.install,
    );
    expect(job.state, DownloadJobState.failed);
    expect(jobs(), hasLength(1));
    await expectLater(
      queue().completionOf(job.seq),
      throwsA(isA<DownloadNetworkException>()),
    );
  });
}
