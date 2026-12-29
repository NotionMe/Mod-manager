import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/gamebanana/gamebanana.dart';
import '../../services/api_service.dart';
import '../../services/archive_service.dart';
import '../../services/backup/snapshot_service.dart';
import '../../services/download/download_job.dart';
import '../../services/download/download_queue.dart';
import '../../services/log/confirmations.dart';
import '../../services/origin_write.dart';
import '../../services/update_apply/update_applier.dart';
import '../../services/update_apply/update_prepare.dart';
import '../../services/update_apply/update_write.dart';
import '../../utils/marketplace_providers.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../components/extract_failure_message.dart';
import 'archive_password_dialog.dart';
import 'download_with_progress.dart';
import 'import_selection_dialog.dart';
import 'progress_modal.dart';
import 'restore_snapshot_flow.dart' show restoreBrokenAction;
import 'update_failure_message.dart';

/// What fetching a named base came to ([fetchNamedBase]).
sealed class BaseFetch {
  const BaseFetch();
}

/// The base is downloaded, unpacked and previewed against the folder, and nothing is written yet.
///
/// Its row stays in progress on the panel until it is ended, by its write ([writeFetchedBase]) or by [end] when the
/// caller writes nothing, and the unpack and the archive stay on disk until then.
final class FetchedBase extends BaseFetch {
  FetchedBase._({
    required this.ready,
    required this.download,
    required this.extractRoot,
    required this._queue,
  });

  /// The preview the write writes, its request the one the fetch made.
  final PreparedFolders ready;

  /// The archive and the panel row the fetch owns.
  final ForegroundDownload download;

  /// The directory the unpack made.
  final Directory? extractRoot;

  final DownloadQueue _queue;
  var _ended = false;

  File get archive => download.file;

  /// This fetch with [ready] in place of its preview, for a test of a write the preview refuses.
  @visibleForTesting
  FetchedBase withReady(PreparedFolders ready) =>
      FetchedBase._(ready: ready, download: download, extractRoot: extractRoot, queue: _queue);

  /// Ends the row as [end] says, and deletes the unpack and the archive. Only the first call does anything.
  Future<void> end(UpdateEnd end) async {
    if (_ended) return;
    _ended = true;
    _queue.endUpdate(download.seq, end);
    await ArchiveService.deleteExtraction([?extractRoot?.path]);
    await ArchiveService.deleteArchive(archive);
  }
}

/// The user ended it: Cancel in the wait window, a declined password or folders question, or Open mod page. Nothing
/// is left of it.
final class BaseFetchDeclined extends BaseFetch {
  const BaseFetchDeclined();
}

/// It ended without the user ending it, and a card titled [title] has said why: the download, the unpack or the
/// archive failed, the file was already being downloaded, or the window it asks over was gone before it could ask.
/// Nothing is left of it but an archive that would not unpack, kept for the user to unpack by hand.
final class BaseFetchFailed extends BaseFetch {
  const BaseFetchFailed(this.title);

  final String title;
}

/// What writing a fetched base did ([writeFetchedBase]).
sealed class NamedBaseOutcome {
  const NamedBaseOutcome();
}

/// The base landed and its record was written.
final class NamedBaseWritten extends NamedBaseOutcome {
  const NamedBaseWritten(this.snapshot);

  final ModSnapshot? snapshot;
}

/// The base landed and its record was not written, which the caller says, since only it knows what the base was for.
final class NamedBaseNotRecorded extends NamedBaseOutcome {
  const NamedBaseNotRecorded(this.snapshot);

  final ModSnapshot? snapshot;
}

/// Refused before anything was touched: the fetched layout cannot proceed, the patch's placement needs a choice, or
/// the folder's record cannot take a base under it.
final class NamedBaseRefused extends NamedBaseOutcome {
  const NamedBaseRefused(this.lines);

  final NotificationLines lines;
}

/// The write failed and its card said so. [filesMoved] when the folder may differ from before.
final class NamedBaseFailed extends NamedBaseOutcome {
  const NamedBaseFailed(this.lines, {this.failure, this.snapshot, required this.filesMoved});

  final NotificationLines lines;

  /// How the write failed, null for a throw.
  final UpdateApplyFailure? failure;
  final ModSnapshot? snapshot;
  final bool filesMoved;
}

/// Fetches the file [file] of the mod a patch names as its base, for [mod]'s folder, in a window of its own: the one
/// download that still runs in front of the user rather than as a job of a run (`docs/update-runs.md` §9,
/// `docs/applying-updates.md` §6).
///
/// It runs inside an install's finish, which has its own window, or straight after Make this a patch's window, so it
/// waits in front of the user: the download and
/// the unpack in the wait modal ([ProgressModal]), the archive's password and its folders asked over it. Nothing is
/// written: the caller checks what came back and writes it ([writeFetchedBase]) or ends it ([FetchedBase.end]).
/// [patchFiles] are the folder's files the base goes under, in on-disk spelling.
///
/// [mod] carries no origin: the preparation replays a recorded layout, and the folder's is the patch's own archive's,
/// which would pick the wrong folders of the base's. Whether [mod]'s folder exists is the caller's to check.
Future<BaseFetch> fetchNamedBase(
  BuildContext context,
  WidgetRef ref, {
  required ModInfo mod,
  required int remoteModId,
  required GbFile file,
  required List<String> patchFiles,
}) async {
  final loc = context.loc;
  final notify = context.notify;
  final container = ProviderScope.containerOf(context, listen: false);
  void fail(String title, String body, {List<NotificationAction> actions = const []}) =>
      notify.error(title, body: body, characterId: mod.characterId, actions: actions);

  final config = await ApiService.getConfig();
  final modsPath = config['mods_path'] ?? '';
  if (modsPath.isEmpty) {
    final title = loc.t('marketplace.install_missing_path_title');
    fail(title, loc.t('marketplace.install_missing_path_body'), actions: [openSettingsAction(loc, container)]);
    return BaseFetchFailed(title);
  }

  // How the row ends when no base is handed back, once there is a row.
  UpdateEnd end = const UpdateDeclined();

  // A window gone before it could ask is not the user declining, so it is a failure, with a card since nothing else
  // will say what became of the base.
  BaseFetchFailed windowGone() {
    final title = loc.t('mods.update_apply.base_window_closed_title');
    fail(title, mod.name);
    end = UpdateFailed(title);
    return BaseFetchFailed(title);
  }

  // Over the wait modal, so it asks only while the window this runs from lives.
  var unasked = false;
  Future<PasswordAnswer?> askPassword({required bool failed}) async {
    if (context.mounted) return showArchivePasswordDialog(context, modName: mod.name, failed: failed);
    unasked = true;
    return null;
  }

  if (!context.mounted) return windowGone();
  final navigator = Navigator.of(context, rootNavigator: true);
  // **One window from the press to the write.** The download's modal stays up through the unpacking and the two
  // folder walks, because closing it there reads as the job having finished.
  final hold = ProgressHold();
  String? transferFailed;
  final download = await downloadFileWithProgress(
    context,
    ref,
    file,
    characterId: mod.characterId,
    subject: mod.name,
    hold: hold,
    onFailed: (title) => transferFailed = title,
  );
  if (download == null) {
    hold.dispose();
    return switch (transferFailed) { final title? => BaseFetchFailed(title), null => const BaseFetchDeclined() };
  }

  // **Ended on every path that hands back no base**, in the `finally`: a fetched base's row stays on the panel until
  // its write or its caller ends it.
  final queue = container.read(downloadQueueProvider.notifier);
  FetchedBase? fetched;
  var archiveConsumed = false;
  var openModPage = false;
  Directory? extractRoot;
  try {
    hold.say(loc.t('marketplace.preparing_unpacking'));
    final request = UpdateRequest(
      mod: mod,
      modsPath: modsPath,
      remoteModId: remoteModId,
      file: file,
      patchFiles: patchFiles,
      asCompanion: true,
      previewSiblings: false,
    );
    var prepared = await _prepareAsking(
      container,
      request,
      download: download,
      modName: mod.name,
      ask: askPassword,
      openModPage: () => openModPage = true,
      queue: queue,
      onUnpacked: (unpacked) {
        archiveConsumed = true;
        extractRoot = unpacked.root;
      },
      onPreviewing: () => hold.say(loc.t('marketplace.preparing_comparing')),
    );
    if (prepared == null) {
      // Declined at the password, or never asked: the archive has nothing left to be used for.
      await ArchiveService.deleteArchive(download.file);
      return unasked ? windowGone() : const BaseFetchDeclined();
    }

    // Which of the archive's folders is the mod is not something anybody has asked yet. The answer is recorded after
    // the write, so the next update replays it.
    if (prepared case UpdateAsks(question: final FoldersQuestion question)) {
      final FoldersQuestion(:problem, :choices) = question;
      hold.release();
      queue.updateStep(download.seq, UpdateStep.asking);
      if (!context.mounted) return windowGone();
      final picked = await pickUpdateFolders(
        context,
        mod: mod,
        choices: [for (final choice in choices) ImportFolderChoice(path: choice.path, name: choice.name)],
        modsPath: modsPath,
        // The name asked for: the file on disk can carry a suffix a name collision added.
        archiveName: file.file ?? download.result.requestedName ?? path.basename(download.file.path),
      );
      final chosen = picked?.given?.folders;
      logConfirmation('update.layout',
          accepted: chosen != null,
          subject: mod.id,
          fields: {
            'problem': problem.name,
            if (chosen != null) 'folders': [for (final folder in chosen) path.basename(folder)],
          });
      if (chosen == null) return const BaseFetchDeclined();
      prepared = await prepareUpdate(
        container,
        request,
        archive: download.file,
        archiveMd5: download.md5,
        foldersAnswer: question.answer(chosen),
      );
    }

    switch (prepared) {
      case final PreparedFolders folders:
        fetched = FetchedBase._(ready: folders, download: download, extractRoot: extractRoot, queue: queue);
        return fetched;
      case UpdateUnpackFailed(:final extraction):
        // The archive is kept on purpose: the user can still extract it by hand, and saying where it is turns a dead
        // end into a workaround.
        final lines = extractFailureMessage(
          loc,
          archivePath: download.file.path,
          reason: extraction.failure ?? ExtractFailure.other,
          shortfall: extraction.shortfall,
          notify: notify,
        );
        fail(lines.title, lines.body, actions: lines.actions);
        end = UpdateFailed(lines.title);
        return BaseFetchFailed(lines.title);
      case UpdateNothingToInstall():
        final title = loc.t('marketplace.install_empty_title');
        fail(title, loc.t('marketplace.install_empty_body'));
        end = UpdateFailed(title);
        return BaseFetchFailed(title);
      // The password and the folders question are answered above.
      case UpdateAsks():
        throw StateError('a named base asked a question after the password and the folders were answered');
      case PreparedPatch():
        throw StateError('a named base was prepared as a patch placement');
    }
  } catch (e) {
    final title = loc.t('mods.update_apply.failed_title');
    end = UpdateFailed(title);
    final body = '$e';
    fail(title, body, actions: [copyDetailsAction(loc, notify, title: title, body: body)]);
    return BaseFetchFailed(title);
  } finally {
    // Every path releases it before a question or the write; a throw would otherwise leave the modal up.
    hold.dispose();
    if (fetched == null) {
      queue.endUpdate(download.seq, end);
      // After the modal's own close, so the windows it closes are the ones left over the pages.
      if (openModPage) _openInBrowse(navigator, container, remoteModId);
      await ArchiveService.deleteExtraction([?extractRoot?.path]);
      if (archiveConsumed) await ArchiveService.deleteArchive(download.file);
    }
  }
}

/// Writes [fetched] into its folder behind a Working card, in the update's order: the snapshot, the clear, the base by its layout and the folder's files put back over it, the record after (`writeUpdate`).
/// It reads [container], never a window's `ref`, so a write that started finishes and is recorded whether or not the window is still there.
///
/// [baseUnder] is given for a base going in under a folder whose record names none ([BaseUnder]).
///
/// A layout that cannot proceed, a placement that needs a choice, or a [baseUnder] the folder's record cannot take is [NamedBaseRefused], with nothing changed.
/// A failure turns the Working card into its own, with Copy details where it has an error to copy, and reads the library again when files may have moved.
/// A record that was not written is [NamedBaseNotRecorded], and saying so is the caller's.
/// It ends [fetched]'s row and deletes its unpack and archive on every path.
Future<NamedBaseOutcome> writeFetchedBase(
  ProviderContainer container,
  AppLocalizations loc,
  NotificationCenter notify,
  FetchedBase fetched, {
  BaseUnder? baseUnder,
}) async {
  final ready = fetched.ready;
  final mod = ready.request.mod;
  UpdateEnd end = const UpdateDeclined();
  NotificationHandle? writing;

  NamedBaseOutcome failed(
    NotificationLines lines, {
    UpdateApplyFailure? failure,
    ModSnapshot? snapshot,
    required bool filesMoved,
  }) {
    end = UpdateFailed(lines.title);
    final card = writing;
    writing = null;
    if (card != null) {
      card.update(kind: NotificationKind.error, title: lines.title, body: lines.body, characterId: mod.characterId, actions: lines.actions);
    } else {
      notify.error(lines.title, body: lines.body, characterId: mod.characterId, actions: lines.actions);
    }
    // A failed copy still moved files, and the library is what the user reads the folder by.
    if (filesMoved) container.invalidate(libraryProvider);
    return NamedBaseFailed(lines, failure: failure, snapshot: snapshot, filesMoved: filesMoved);
  }

  NamedBaseOutcome refused(UpdateApplyResult result) {
    final lines = updateFailureMessage(loc, result, mod.name, notify);
    failed(lines, filesMoved: false);
    return NamedBaseRefused(lines);
  }

  try {
    // Asked here rather than left to `writeUpdate`, which refuses a target that cannot proceed with an `ArgumentError`.
    if (!ready.primary.canProceed) return refused(UpdateApplyResult.failed(UpdateApplyFailure.layout));

    fetched._queue.updateStep(fetched.download.seq, UpdateStep.writing);
    // Raised through the captured center, so it ends whether or not the context lasts.
    writing = notify.working(loc.t('mods.update_apply.writing_base_title'), body: mod.name, characterId: mod.characterId);

    final applied = (await writeUpdate(container, ready, targets: [ready.primary], baseUnder: baseUnder)).applied.single;
    final result = applied.result;
    if (result.failure == UpdateApplyFailure.layout || result.failure == UpdateApplyFailure.baseUnderRefused) {
      return refused(result);
    }
    if (!result.success) {
      return failed(
        updateFailureMessage(loc, result, mod.name, notify,
            restore: restoreBrokenAction(container, loc, notify, result.brokenMod(mod.id))),
        failure: result.failure,
        snapshot: result.snapshot,
        filesMoved: result.failure == UpdateApplyFailure.copy,
      );
    }
    end = UpdateWritten(mods: [mod.id]);
    return applied.recorded == OriginWriteResult.written
        ? NamedBaseWritten(result.snapshot)
        : NamedBaseNotRecorded(result.snapshot);
  } catch (e) {
    // A throw from the write may come after the copy, so the folder may differ.
    final title = loc.t('mods.update_apply.failed_title');
    final body = '$e';
    return failed(
      NotificationLines(title, body,
          kind: NotificationKind.error, actions: [copyDetailsAction(loc, notify, title: title, body: body)]),
      filesMoved: true,
    );
  } finally {
    writing?.dismiss();
    await fetched.end(end);
  }
}

/// Open mod page in the password dialog, once the write has ended: every window over the pages closes, the install's
/// own and the Downloads panel included, and the mod's page opens in Browse.
void _openInBrowse(NavigatorState navigator, ProviderContainer container, int modId) {
  container.read(downloadsPanelCloseRequestProvider.notifier).state++;
  if (navigator.mounted) navigator.popUntil((route) => route.isFirst);
  container.read(marketplaceOpenModProvider.notifier).state = modId;
  container.read(destinationProvider.notifier).state = AppDestination.browse;
}

/// Prepares the base, asking for the archive's password when it has one, and again after one that did not open it.
/// The unpack's own listing is what says it has one, before anything is written.
/// Null when the user declined, which is also what Open mod page is, told to [openModPage].
Future<UpdatePrepareResult?> _prepareAsking(
  ProviderContainer container,
  UpdateRequest request, {
  required ForegroundDownload download,
  required String modName,
  required Future<PasswordAnswer?> Function({required bool failed}) ask,
  required void Function() openModPage,
  required DownloadQueue queue,
  required void Function(UpdateUnpacked unpacked) onUnpacked,
  required void Function() onPreviewing,
}) async {
  String? password;
  while (true) {
    queue.updateStep(download.seq, UpdateStep.unpacking);
    final prepared = await prepareUpdate(
      container,
      request,
      archive: download.file,
      archiveMd5: download.md5,
      password: password,
      onUnpacked: onUnpacked,
      onPreviewing: onPreviewing,
    );
    if (prepared is! UpdateAsks || prepared.question is! PasswordQuestion) return prepared;
    queue.updateStep(download.seq, UpdateStep.asking);
    final answer = await ask(failed: (prepared.question as PasswordQuestion).failed);
    if (answer is PasswordOpenModPage) openModPage();
    if (answer is! PasswordGiven) {
      logConfirmation('update.password', accepted: false, subject: modName, dismissed: answer == null);
      return null;
    }
    password = answer.password;
  }
}
