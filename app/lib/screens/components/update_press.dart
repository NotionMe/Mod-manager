/// The press that starts an update run: Update N, the one-mod Update and Reinstall all put their jobs in the download
/// queue through here (`docs/update-runs.md` §3, §9).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/gamebanana/gamebanana.dart';
import '../../models/mod_download.dart';
import '../../services/download/download_job.dart';
import '../../services/download/download_queue.dart';
import '../../services/download/update_job.dart';
import '../../services/log/confirmations.dart';
import '../../services/log/logger.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';

final Logger _log = Logger('update');

/// One file picked for one mod: what Update N, the one-mod Update and Reinstall press.
class UpdatePick {
  const UpdatePick({
    required this.modId,
    required this.file,
    required this.subject,
    required this.published,
    this.dismissUpTo,
    this.heldDismissal,
  });

  /// The mod's folder id. The mod itself is read again when its turn comes, since a rescan replaces every `ModInfo`.
  final String modId;
  final GbFile file;

  /// The layer the file belongs to: the folder's own mod, or a patch over it.
  final DownloadKey subject;

  /// Every file the check found newer, so a pick below the newest records the rest as passed over.
  final List<GbFile> published;

  /// What Ignore writes for the check the pick was made from (`UpdateCheck.dismissableUpTo`).
  final DateTime? dismissUpTo;

  /// The dismissal the layer's record holds now, when the window the pick was made in wrote it after the library was last read.
  /// Null to take it from the library.
  final ({DateTime? until})? heldDismissal;
}

/// The update job [pick] asks for, of [mod] as the library holds it now: what a press of Update N puts in the queue, or with [kind] Reinstall's.
/// The layer is the pick's own key, so a second press for the same layer is the same layer and adds nothing.
/// What the layer's record holds now is kept, so the write tells what changed since the press from what was already there.
/// A reinstall carries no published list: it writes the file the layer holds and passes nothing over, so it records no new dismissal (`docs/update-runs.md` §9).
UpdateEnqueue updateEnqueueOf(UpdatePick pick, ModInfo mod, {UpdateKind kind = UpdateKind.update}) {
  final record = mod.origin?.downloadOf(pick.subject);
  final reinstall = kind == UpdateKind.reinstall;
  return UpdateEnqueue(
    file: pick.file,
    subject: mod.name,
    characterId: mod.characterId,
    task: UpdateTask(
      kind: kind,
      mods: [
        UpdateMod(
          modId: mod.id,
          layer: pick.subject,
          name: mod.name,
          uid: mod.uid,
          heldFileId: record?.fileId,
          heldDismissedUntil: switch (pick.heldDismissal) {
            (:final until) => until,
            null => record?.updatesDismissedUntil,
          },
          dismissUpTo: reinstall ? null : pick.dismissUpTo,
        ),
      ],
      published: reinstall ? const <GbFile>[] : pick.published,
    ),
  );
}

/// Updates the mods [picks] names as a run in the background. The press is the consent, so it is logged as one, for the picks whose mod is still in the library.
/// A mod no longer in the library is left out, and one whose layer is already in the run adds nothing; the Note says which and why.
void pressUpdates(
  ProviderContainer container,
  List<UpdatePick> picks, {
  required AppLocalizations loc,
  required NotificationCenter notify,
}) {
  if (picks.isEmpty) return;
  final library = {for (final mod in container.read(modsProvider)) mod.id: mod};
  final presses = [
    for (final pick in picks)
      if (library[pick.modId] case final mod?) updateEnqueueOf(pick, mod),
  ];
  final gone = [for (final pick in picks) if (!library.containsKey(pick.modId)) pick.modId];
  logConfirmation('update.run',
      accepted: true,
      subject: '${presses.length} mods',
      fields: {
        'mods': [for (final press in presses) press.task.primary.modId],
        if (gone.isNotEmpty) 'not_in_library': gone.length,
      });
  enqueuePress(container, presses, loc: loc, notify: notify, gone: gone);
}

/// Puts one press's [presses] in the queue (`DownloadQueue.enqueueUpdates`), and says which added nothing and why:
/// a layer already in the run, a file another download holds, or, for [gone], the folder ids of picks whose mod has left the library.
/// The caller has closed its window as if they had.
List<DownloadJob?> enqueuePress(
  ProviderContainer container,
  List<UpdateEnqueue> presses, {
  required AppLocalizations loc,
  required NotificationCenter notify,
  List<String> gone = const <String>[],
}) {
  final added = presses.isEmpty
      ? const <UpdatePressed>[]
      : container.read(downloadQueueProvider.notifier).enqueueUpdates(presses);
  _log.info('update run pressed', fields: {
    'picked': presses.length + gone.length,
    'jobs_added': [for (final pressed in added) ?pressed.job].length,
  });
  final missed = <UpdateNotAdded, List<({String subject, String? characterId, bool reinstall})>>{};
  for (final (i, pressed) in added.indexed) {
    final press = presses[i];
    if (pressed.notAdded case final reason?) {
      (missed[reason] ??= []).add(
          (subject: press.subject, characterId: press.characterId, reinstall: press.task.isReinstall));
    }
  }
  if (gone.isNotEmpty) {
    missed[UpdateNotAdded.notInLibrary] = [for (final id in gone) (subject: id, characterId: null, reinstall: false)];
  }
  for (final MapEntry(key: reason, value: picks) in missed.entries) {
    notify.note(
      _notAddedTitle(loc, reason, picks.length, reinstall: picks.length == 1 && picks.single.reinstall),
      body: subjectList(loc, [for (final pick in picks) pick.subject]),
      characterId: picks.length == 1 ? picks.single.characterId : null,
    );
  }
  return [for (final pressed in added) pressed.job];
}

/// "1 update not added: it is already in Downloads", in the words of [reason], or a reinstall's own.
String _notAddedTitle(AppLocalizations loc, UpdateNotAdded reason, int count, {required bool reinstall}) {
  final params = {'count': '$count'};
  return switch (reason) {
    UpdateNotAdded.inRun when reinstall => loc.t('downloads.update.reinstall_not_added_in_run'),
    UpdateNotAdded.fileHeld when reinstall => loc.t('downloads.update.reinstall_not_added_file_held'),
    UpdateNotAdded.inRun => loc.plural('downloads.update.not_added_in_run', count, params: params),
    UpdateNotAdded.fileHeld => loc.plural('downloads.update.not_added_file_held', count, params: params),
    UpdateNotAdded.notInLibrary => loc.plural('downloads.update.not_added_gone', count, params: params),
  };
}
