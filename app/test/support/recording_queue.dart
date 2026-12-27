import 'package:zenith/services/download/download_job.dart';
import 'package:zenith/services/download/download_request.dart';
import 'package:zenith/services/download/update_job.dart';

import 'seeded_queue.dart';

/// A queue that keeps what each press asked for and starts nothing, so no transfer leaves the test.
/// It answers a job for the picks of the mods in [adds] and, for the rest, nothing for the reason [reasons] gives
/// their mod, or [notAdded] when it gives none.
class RecordingQueue extends SeededQueue {
  RecordingQueue({this.adds = const {}, this.notAdded = UpdateNotAdded.inRun, this.reasons = const {}})
      : super(const []);

  final Set<String> adds;
  final UpdateNotAdded notAdded;

  /// Why a pick added nothing, by the folder id of its mod.
  final Map<String, UpdateNotAdded> reasons;
  final List<List<UpdateEnqueue>> pressed = [];

  @override
  List<UpdatePressed> enqueueUpdates(List<UpdateEnqueue> presses) {
    pressed.add(presses);
    return [
      for (final (i, press) in presses.indexed)
        adds.contains(press.task.primary.modId)
            ? (
                job: DownloadJob(
                  seq: i + 1,
                  request: DownloadRequest(url: Uri.parse('https://gamebanana.com/dl/${press.file.idRow}')),
                  intent: DownloadIntent.update,
                  subject: press.subject,
                  file: press.file,
                  update: press.task,
                ),
                notAdded: null,
              )
            : (job: null, notAdded: reasons[press.task.primary.modId] ?? notAdded),
    ];
  }
}

/// A seeded queue that keeps what the rows and headings of the panel and the Updates page ask for and does none of it,
/// so no transfer leaves the test.
class RowActionQueue extends SeededQueue {
  RowActionQueue(super.seed);

  /// Each call in order, as its name and the job's number.
  final List<String> calls = [];

  @override
  Future<void> pause(int seq) async => calls.add('pause $seq');

  @override
  void resume(int seq) => calls.add('resume $seq');

  @override
  Future<void> cancel(int seq) async => calls.add('cancel $seq');

  @override
  Future<void> decline(int seq) async => calls.add('decline $seq');

  @override
  void retry(int seq) => calls.add('retry $seq');

  @override
  void remove(int seq) => calls.add('remove $seq');

  @override
  void continueUpdates() => calls.add('continue');

  @override
  Future<void> cancelAllUpdates() async => calls.add('cancel all');
}
