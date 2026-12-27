import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../models/gamebanana/gamebanana.dart';
import '../../services/download/download_exceptions.dart';
import '../../services/download/download_handle.dart';
import '../../services/download/download_job.dart';
import '../../services/download/download_progress.dart';
import '../../services/download/download_queue.dart';
import '../../services/download/queue_policy.dart';
import '../../services/space_shortfall.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import 'progress_modal.dart';

/// Fetches one published file **while the user waits**, with a modal progress
/// dialog in front of it.
///
/// The one remaining foreground transfer, and the exception rather than the rule: every download the user starts goes to the queue and runs in the background, an update run's included.
/// This exists for the base a dropped patch names (`fetchNamedBase`), which runs inside an install's finish with that install's window still in front of the user.
///
/// It still goes through the queue, so the panel shows every transfer the app is
/// making and the concurrency cap covers all of them. A
/// [DownloadIntent.callerHandles] job **bypasses the cap on the way in** (see
/// [DownloadJob.bypassesCap]): the user is watching this modal for a file they
/// asked for now, and parked behind two background transfers it would say
/// "waiting for a slot" until an unrelated download ended.
///
/// Returns null when the user cancelled, the transfer failed or the file is already being downloaded. A notification
/// has already said so for all but a cancel, and [onFailed] is told its title. Otherwise the job stays on the panel as
/// [DownloadJobState.updating], and the caller reports its steps to the queue and
/// ends it with [DownloadQueue.endUpdate] on every path.
Future<ForegroundDownload?> downloadFileWithProgress(
  BuildContext context,
  WidgetRef ref,
  GbFile file, {
  /// Whose portrait leads any notification this raises. A [GbFile] knows
  /// neither the character nor the mod's name, and both callers do — so they
  /// arrive as parameters rather than being looked up here, which would be a
  /// read after the awaits below.
  String? characterId,

  /// What the download is *of*, for the body line. `file.file` is a filename,
  /// not a mod name.
  String? subject,

  /// Handed in by a caller that still has work to do before it can ask the user
  /// anything — unpacking the archive, reading the folder it is going into.
  ///
  /// With one, the modal **stays up** and switches to its preparing phase, and
  /// the caller takes it down when its question is ready. Without one the modal
  /// closes here, which is what a caller with nothing further to do wants. See
  /// [ProgressHold].
  ProgressHold? hold,

  /// Told the title of the card raised when the transfer ends for any reason but the user's Cancel: it failed, or the
  /// file is already being downloaded. So a caller can tell those from a cancel.
  void Function(String title)? onFailed,
}) async {
  final loc = context.loc;
  // Read before the first await and kept: the dialog this runs behind can be
  // gone by the time there is something to report, and this object does not
  // care.
  final notify = context.notify;
  final navigator = Navigator.of(context, rootNavigator: true);

  final body = subject ?? file.file ?? loc.t('marketplace.unknown_file');
  void report(String title) {
    notify.error(title, body: body, characterId: characterId);
    onFailed?.call(title);
  }

  final queue = ref.read(downloadQueueProvider.notifier);

  // The queue keys on the file id, and that is load-bearing rather than polite:
  // two runs of the same file would write the same `.part` and the same resume
  // record in `<appData>/downloads`, appending two streams into one plausible
  // and corrupt archive. So a file already being fetched is never fetched twice
  // — and here that means declining, because the job in flight belongs to
  // somebody else and will be consumed by them: a background install, or another
  // update whose flow deletes the archive when it ends.
  final inFlight = activeJobForFile(ref.read(downloadQueueProvider), file.idRow);
  if (inFlight != null) {
    notify.note(
      loc.t('marketplace.download_already_queued_title'),
      body: body,
      characterId: characterId,
      actions: [openDownloadsAction(loc, ProviderScope.containerOf(context, listen: false))],
    );
    onFailed?.call(loc.t('marketplace.download_already_queued_title'));
    return null;
  }

  final job = queue.enqueue(
    file: file,
    subject: body,
    characterId: characterId,
    intent: DownloadIntent.callerHandles,
  );
  if (job.state == DownloadJobState.failed) {
    // The only way enqueuing fails outright: a download url that will not parse.
    // Reported here rather than returned silently — the caller reads a null as
    // "already reported", so a quiet one makes pressing Update do nothing at
    // all.
    report(loc.t('marketplace.download_failed_title'));
    queue.remove(job.seq);
    return null;
  }

  final progress = ValueNotifier<DownloadProgress>(
    job.progress ?? const DownloadProgress(state: DownloadState.connecting),
  );
  final subscription =
      queue.progressOf(job.seq).listen((p) => progress.value = p);

  var closed = false;
  // A navigator gone with its window has nothing left to close.
  void close() {
    if (closed) return;
    closed = true;
    if (navigator.mounted) navigator.pop();
  }

  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ProgressModal(
        progress: progress,
        onCancel: () => unawaited(queue.cancel(job.seq)),
        hold: hold ?? ProgressHold(),
      ),
    ),
  );

  // Whether the modal is the caller's problem now. Everything below has to
  // leave it alone once it is: closing it, or disposing what it is still
  // listening to, would take the window down mid-wait.
  var handedOver = false;

  try {
    final result = ForegroundDownload(job.seq, await queue.completionOf(job.seq));
    // **Handed over rather than closed**, when the caller has more to do: the
    // bytes have landed but there is still nothing to ask about, and a modal
    // that closes here is the same signal the user gets when a job is done.
    if (hold != null) {
      handedOver = true;
      hold.handOver(() {
        close();
        progress.dispose();
      });
    } else {
      close();
    }
    return result;
  } on DownloadCancelledException {
    close();
    return null;
  } catch (e) {
    close();
    if (e is DownloadStalledException) {
      // The one recoverable failure, so its body is the way out rather than the
      // name of what stalled.
      notify.error(
        loc.t('marketplace.download_stalled_title'),
        body: loc.t('marketplace.download_stalled_body'),
        characterId: characterId,
      );
      onFailed?.call(loc.t('marketplace.download_stalled_title'));
    } else if (e is InsufficientSpaceException) {
      // The numbers rather than the mod's name: nothing was attempted, so what
      // the user needs is how much short they are.
      notify.error(
        loc.t('marketplace.download_space_title'),
        body: loc.t('marketplace.download_space_body', params: e.shortfall.params),
        characterId: characterId,
      );
      onFailed?.call(loc.t('marketplace.download_space_title'));
    } else {
      report(loc.t('marketplace.download_failed_title'));
    }
    return null;
  } finally {
    await subscription.cancel();
    if (!handedOver) {
      close();
      progress.dispose();
    }
  }
}

/// A foreground download's archive, and the queue job the caller now owns until it ends it.
class ForegroundDownload {
  const ForegroundDownload(this.seq, this.result);

  final int seq;
  final DownloadResult result;

  File get file => result.file;
  String? get md5 => result.md5;
}
