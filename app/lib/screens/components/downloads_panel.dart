import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/gamebanana/gb_file.dart';
import '../../services/api_service.dart';
import '../../services/download/download_job.dart';
import '../../services/download/download_progress.dart';
import '../../services/download/download_queue.dart';
import '../../services/download/queue_policy.dart';
import '../../services/download/save_archive.dart' show savedFolderName;
import '../../services/download/update_job.dart';
import '../../services/gamebanana/content_filter.dart';
import '../../services/gamebanana/file_selection.dart';
import '../../services/update_apply/update_run_stages.dart' show UpdateKeptOf, skipUpdateQuestion;
import '../../services/update_apply/update_undo.dart';
import '../../services/update_check.dart';
import '../../utils/addon_providers.dart';
import '../../utils/byte_format.dart';
import '../../utils/member_names.dart' show filingName, modCharacterName;
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import '../dialogs/restore_snapshot_flow.dart' show restoreBrokenAction, watchRestoreOffered;
import '../../utils/relative_age.dart';
import '../../utils/state_providers.dart';
import '../../utils/zzz_characters.dart';
import 'character_tile.dart';
import 'mod_thumb.dart';
import 'download_queue_host.dart';
import 'marketplace/gb_thumbnail.dart';
import 'progress_track.dart';
import 'resolve/resolve_fragments.dart';
import 'update_finished_detail.dart';
import 'update_run_words.dart';
import 'update_undo_action.dart';
import 'zenith_controls.dart';

/// The Downloads panel as a route on the root `Navigator`: from the right edge, under the title bar, over a scrim that covers the sidebar and the page.
///
/// A route rather than an overlay entry, so it opens above whatever is on screen, a dialog included, and a question dialog the host opens from a row lands above it.
/// Escape, the scrim and the panel's own × close it.
class DownloadsPanelRoute extends RawDialogRoute<void> {
  DownloadsPanelRoute(BuildContext context)
      : super(
          pageBuilder: (context, animation, _) => Align(
            alignment: Alignment.centerRight,
            child: SlideTransition(
              position: Tween(begin: const Offset(1, 0), end: Offset.zero)
                  .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
              child: const SizedBox(width: DownloadsPanel.width, height: double.infinity, child: DownloadsPanel()),
            ),
          ),
          barrierDismissible: true,
          barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
          barrierColor: ZenithPalette.of(context).downloadsScrim,
          transitionDuration: const Duration(milliseconds: 220),
          transitionBuilder: (context, animation, secondary, child) => child,
        );

  /// Closes the panel: animated when it is on top, at once when a dialog is above it.
  void close() {
    final navigator = this.navigator;
    if (!isActive || navigator == null) return;
    if (isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(this);
    }
  }
}

/// Everything the app is fetching or has fetched this session, grouped by what it needs (`docs/downloads.md` §13).
///
/// The Working notification says how far along a download is; this says what, exactly, and lets the user change it.
/// Finished rows stay until they are cleared, since a row that vanished on its own would take the only record of a failure with it.
class DownloadsPanel extends ConsumerStatefulWidget {
  const DownloadsPanel({
    super.key,
    this.enabler = ApiService.enableMod,
    this.fileShower,
    this.clock = DateTime.now,
  });

  static const double width = 440;

  /// Seam for tests. Production is `ApiService.enableMod`, the path every enable from the library takes.
  final ModEnabler enabler;

  /// Seam for tests: shows a saved archive in its folder. Null shows it in the file manager.
  final NotificationFileShower? fileShower;

  /// Seam for tests: the time the Finished rows' ages are measured from.
  final DateTime Function() clock;

  @override
  ConsumerState<DownloadsPanel> createState() => _DownloadsPanelState();
}

class _DownloadsPanelState extends ConsumerState<DownloadsPanel> {
  final ScrollController _scroll = ScrollController();

  /// Redraws the Finished rows' ages while the panel is open.
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _close() {
    if (ModalRoute.of(context) case final DownloadsPanelRoute route) route.close();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(downloadsPanelCloseRequestProvider, (_, _) => _close());
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final jobs = ref.watch(downloadQueueProvider);
    final mods = ref.watch(modsProvider);
    final now = widget.clock();

    final attention = [for (final j in jobs) if (jobNeedsAttention(j)) j];
    final updating = updatesInOrderOfWork(jobs);
    // A resumed download waiting for a slot stays with In progress, where its Resume was pressed.
    final inProgress = [
      for (final j in jobs)
        if (!j.isUpdate &&
            j.state.isActive &&
            j.state != DownloadJobState.waiting &&
            (j.state != DownloadJobState.queued || j.resumed))
          j,
    ];
    final waiting = [for (final j in jobs) if (!j.isUpdate && j.state == DownloadJobState.queued && !j.resumed) j];
    final finished = [for (final j in jobs) if (clearedByClearFinished(j)) j]..sort(_newestFirst);
    final controls = updateRunControls(jobs);

    final groups = <(String, Color?, List<DownloadJob>)>[
      (loc.t('downloads.group_attention', params: {'count': '${attention.length}'}), palette.attentionTile.foreground, attention),
      (loc.t(onlyReinstalls(jobs.where((j) => !j.isTerminal)) ? 'downloads.update.reinstall_group' : 'downloads.update.group'), null, updating),
      (loc.t('downloads.group_in_progress'), null, inProgress),
      (loc.t('downloads.group_waiting'), null, waiting),
      (loc.t('downloads.group_finished'), null, finished),
      // The Updating heading stays while it has a button, every job it counts waiting on a question included.
    ].where((g) => g.$3.isNotEmpty || (identical(g.$3, updating) && (controls.cancelAll || controls.continueRun))).toList();

    final actions = _RowCallbacks(
      jobs: jobs,
      holds: updateHolds(jobs),
      mods: mods,
      writing: ref.watch(modWritesInProgressProvider),
      checks: ref.watch(modUpdateChecksProvider),
      now: now,
      turnOn: _turnOn,
      show: _show,
    );

    return Material(
      type: MaterialType.transparency,
      child: Container(
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border(left: BorderSide(color: palette.line)),
          boxShadow: [BoxShadow(color: palette.downloadsShadow, offset: const Offset(-24, 0), blurRadius: 60)],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Header(showClear: finished.isNotEmpty, onClose: _close),
            Expanded(
              child: groups.isEmpty
                  ? Center(
                      child: Text(
                        loc.t('downloads.empty'),
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: palette.text3),
                      ),
                    )
                  : Scrollbar(
                      controller: _scroll,
                      child: SingleChildScrollView(
                        controller: _scroll,
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 10,
                          children: [
                            for (final (i, (label, color, rows)) in groups.indexed) ...[
                              if (identical(rows, updating))
                                _UpdatingHeading(label, first: i == 0, controls: controls)
                              else
                                _GroupLabel(label, first: i == 0, color: color),
                              for (final job in rows) _DownloadRow(key: ValueKey(job.seq), job: job, actions: actions),
                            ],
                          ],
                        ),
                      ),
                    ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: palette.divider))),
              child: Text(
                loc.t(onlyReinstalls(jobs)
                    ? 'downloads.update.reinstall_footer'
                    : jobs.any((j) => j.isUpdate)
                        ? 'downloads.update.footer'
                        : 'downloads.footer'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text3),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Turn on: the enable the library's switch runs, One at a time included, in turn with the library's other presses, and after a running bulk action of the All mods table has ended.
  /// A mod that would turn off a mod covering other members of an agent asks first, as the switch does ([turnOnAsking]).
  Future<void> _turnOn(String modId) => turnOnAsking(context, modId, enabler: widget.enabler);

  /// Show: the mod in the Characters view with its details panel open, or an addon's card, the panel closed; for a saved archive, the file selected in the file manager.
  Future<void> _show(DownloadJob job) async {
    final notify = context.notify;
    final loc = context.loc;
    if (job.outcome == JobOutcome.saved) {
      final archive = job.archive;
      if (archive == null) return;
      return showFileOrReport(loc, notify, archive.path, shower: widget.fileShower);
    }
    if (job.installed.isEmpty) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final folder =
        container.read(modsProvider).map((m) => m.id).where(job.installed.contains).firstOrNull ?? job.installed.first;
    _close();
    // An ordinary mod that was moved to the addons since is on their page too.
    final addon = addonOfMod(container, folder);
    if (addon != null || job.outcome == JobOutcome.addonInstalled) return openAddon(container, addon);
    if (await showModInCharacters(container, folder) == ShowModResult.notInLibrary) {
      notify.note(loc.t('notifications.mod_gone'), body: folder);
    }
  }
}

int _newestFirst(DownloadJob a, DownloadJob b) {
  final at = a.finishedAt;
  final bt = b.finishedAt;
  if (at != null && bt != null && at != bt) return bt.compareTo(at);
  return b.seq.compareTo(a.seq);
}

class _Header extends ConsumerWidget {
  const _Header({required this.showClear, required this.onClose});

  final bool showClear;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: palette.divider))),
      child: Row(
        spacing: 4,
        children: [
          Expanded(
            child: Text(
              loc.t('downloads.title'),
              style: ZenithType.of(context).panelTitle.copyWith(color: palette.text),
            ),
          ),
          if (showClear)
            TextButton(
              style: smallButtonStyle(context),
              onPressed: () => ref.read(downloadQueueProvider.notifier).clearFinished(),
              child: Text(loc.t('downloads.clear_finished')),
            ),
          IconButton(
            style: smallButtonStyle(context, iconOnly: true),
            tooltip: loc.t('downloads.close'),
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.text, {required this.first, this.color});

  final String text;
  final bool first;
  final Color? color;

  /// The space above the label: less over the panel's first group.
  static double topOf({required bool first}) => first ? 4 : 12;

  static const double _bottom = 4;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(2, topOf(first: first), 2, _bottom),
        child: CapsLabel(text, color: color),
      );
}

/// The Updating group's heading, with the run's own controls at its right as ghost buttons (`docs/update-runs.md` §7, [updateRunControls]):
/// Cancel all while more than one update job has not ended and Cancel all has not reached, a question counted, and on a halted run however many it holds;
/// Continue beside it while the run is halted.
class _UpdatingHeading extends ConsumerWidget {
  const _UpdatingHeading(this.text, {required this.first, required this.controls});

  final String text;
  final bool first;
  final ({bool cancelAll, bool continueRun}) controls;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final queue = ref.read(downloadQueueProvider.notifier);
    if (!controls.cancelAll && !controls.continueRun) return _GroupLabel(text, first: first);
    return Row(
      children: [
        Expanded(child: _GroupLabel(text, first: first)),
        Padding(
          // The label's top less its bottom puts the buttons' centre on the label's text.
          padding: EdgeInsets.only(top: _GroupLabel.topOf(first: first) - _GroupLabel._bottom),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 2,
            children: [
              if (controls.continueRun)
                TextButton(
                  style: smallButtonStyle(context),
                  onPressed: queue.continueUpdates,
                  child: Text(loc.t('downloads.update.continue')),
                ),
              if (controls.cancelAll)
                TextButton(
                  style: smallButtonStyle(context),
                  onPressed: () => unawaited(queue.cancelAllUpdates()),
                  child: Text(loc.t('downloads.update.cancel_all')),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// What a row reads from the panel: the queue and the library, and the two calls that need the panel's context.
class _RowCallbacks {
  const _RowCallbacks({
    required this.jobs,
    required this.holds,
    required this.mods,
    required this.writing,
    required this.checks,
    required this.now,
    required this.turnOn,
    required this.show,
  });

  final List<DownloadJob> jobs;

  /// Why each queued update waits, walked once for every row ([updateHolds]).
  final Map<int, UpdateHold> holds;
  final List<ModInfo> mods;
  final Set<String> writing;

  /// The session's verdicts, for the date of the file an update's mod holds.
  final Map<String, UpdateCheck> checks;
  final DateTime now;
  final Future<void> Function(String modId) turnOn;
  final Future<void> Function(DownloadJob job) show;

  ModInfo? mod(String id) => mods.where((m) => m.id == id).firstOrNull;

  /// The upload date of the file an update job's mod [modId] holds now, its first mod's when null, when the check knows it.
  DateTime? heldFileDate(DownloadJob job, [String? modId]) =>
      checks[modId ?? job.update?.primary.modId]?.installedFile?.dateAdded;

  /// The character the row is about: the one the job named, the one the install filed it under, else the installed mod's own as the library reads it.
  String? characterOf(DownloadJob job) {
    if (job.characterId ?? job.filedUnder case final id?) return id;
    for (final folder in job.installed) {
      if (mod(folder) case final found?) return found.characterId;
    }
    return null;
  }

  /// The mod in the library [job] is about: the one an update or a reinstall writes, or the one an install made.
  ModInfo? libraryModOf(DownloadJob job) {
    for (final id in [?job.update?.primary.modId, ...job.installed]) {
      if (mod(id) case final found?) return found;
    }
    return null;
  }

  /// [characterOf] by name, with its member: "Sunbringer · Eldreda". An install's member is the one it files under;
  /// an update and a patch keep each mod's own, so their row names the first of their mods filed under that character.
  String? characterNameOf(DownloadJob job, AppLocalizations loc) {
    final id = characterOf(job);
    if (id == null) return null;
    if (job.update == null && job.outcome != JobOutcome.patchAdded && job.characterId == id) {
      return filingName(loc, id, job.characterMember);
    }
    for (final folder in [...job.installed, ...?job.update?.mods.map((m) => m.modId)]) {
      if (mod(folder) case final found? when found.characterId == id) return modCharacterName(found, loc);
    }
    return filingName(loc, id, null);
  }

  List<DownloadRowAction> actionsFor(DownloadJob job) => rowActions(
        job,
        jobs,
        modIsOn: (id) => mod(id)?.isActive ?? false,
        modBeingWritten: writing.contains,
      ).where((a) => a != DownloadRowAction.show || job.outcome == JobOutcome.saved || job.installed.isNotEmpty).toList();
}

class _DownloadRow extends ConsumerWidget {
  const _DownloadRow({super.key, required this.job, required this.actions});

  final DownloadJob job;
  final _RowCallbacks actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final queue = ref.read(downloadQueueProvider.notifier);
    final questions = ref.read(downloadQuestionsProvider);
    final rowActions = actions.actionsFor(job);
    final nameStyle = text.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.text);
    final lineStyle = text.bodySmall?.copyWith(color: palette.text3);
    final name = Text(job.subject, maxLines: 1, overflow: TextOverflow.ellipsis, style: nameStyle);
    final file = _FileLine(job.file);
    final tile = _Tile(job: job, characterId: actions.characterOf(job), mod: actions.libraryModOf(job));

    Widget iconButton(IconData icon, String tooltip, VoidCallback onPressed) => IconButton(
          style: smallButtonStyle(context, iconOnly: true),
          tooltip: tooltip,
          onPressed: onPressed,
          icon: Icon(icon),
        );

    Widget control(DownloadRowAction action) => switch (action) {
          DownloadRowAction.pause => iconButton(Icons.pause_rounded, loc.t('downloads.pause'), () => queue.pause(job.seq)),
          DownloadRowAction.resume =>
            iconButton(Icons.play_arrow_rounded, loc.t('downloads.resume'), () => queue.resume(job.seq)),
          DownloadRowAction.cancel =>
            iconButton(Icons.close_rounded, loc.t('downloads.cancel'), () => queue.cancel(job.seq)),
          DownloadRowAction.removeFromQueue =>
            iconButton(Icons.close_rounded, loc.t('downloads.remove_from_queue'), () => queue.cancel(job.seq)),
          DownloadRowAction.updateAnyway => OutlinedButton(
              style: smallButtonStyle(context),
              onPressed: () => questions.updateAnyway(job.seq),
              child: Text(updateAnywayLabel(loc, reinstall: job.isReinstall)),
            ),
          DownloadRowAction.answer => OutlinedButton(
              style: smallButtonStyle(context),
              onPressed: () => questions.answer(job.seq),
              child: Text(loc.t(job.isUpdate ? _updateAnswerKey(job.updateWait?.question) : _answerKey(job.wait?.question))),
            ),
          DownloadRowAction.dontInstall => TextButton(
              style: smallButtonStyle(context),
              onPressed: () => queue.decline(job.seq),
              child: Text(loc.t('downloads.dont_install')),
            ),
          DownloadRowAction.skipUpdate => TextButton(
              style: smallButtonStyle(context),
              onPressed: () => skipUpdateQuestion(ProviderScope.containerOf(context, listen: false), job),
              child: Text(updateSkipLabel(loc, reinstall: job.isReinstall)),
            ),
          DownloadRowAction.openModPage => TextButton(
              style: smallButtonStyle(context),
              onPressed: () => questions.openModPage(job.seq),
              child: Text(loc.t('downloads.open_mod_page')),
            ),
          DownloadRowAction.turnOn => FilledButton(
              style: smallButtonStyle(context),
              onPressed: () => actions.turnOn(job.installed.single),
              child: Text(loc.t('downloads.turn_on')),
            ),
          DownloadRowAction.show => OutlinedButton(
              style: smallButtonStyle(context),
              onPressed: () => actions.show(job),
              child: Text(loc.t(job.outcome == JobOutcome.saved ? 'notifications.actions.show_in_folder' : 'downloads.show')),
            ),
          DownloadRowAction.retry => OutlinedButton(
              style: smallButtonStyle(context),
              onPressed: () => queue.retry(job.seq),
              child: Text(loc.t('downloads.retry')),
            ),
          DownloadRowAction.dismiss =>
            iconButton(Icons.close_rounded, loc.t('downloads.dismiss'), () => queue.remove(job.seq)),
        };

    final failedUpdate = job.isUpdate && job.state == DownloadJobState.failed;
    switch (job.state) {
      case DownloadJobState.waiting:
      case DownloadJobState.failed when failedUpdate:
        final kept = job.updateKept;
        final String line;
        if (failedUpdate) {
          line = updateFailureText(loc, job.error, keptIn: job.archive?.parent.path);
        } else if (job.isUpdate) {
          line = updateQuestionText(loc, job, folderCount: kept?.foldersQuestion?.choices.length ?? 0);
        } else {
          line = _questionLine(loc, job.wait);
        }
        return _RowFrame(
          attention: true,
          children: [
            tile,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      name,
                      file,
                      // A job of several says it on the line of the mod it is about, under the first mod's name here.
                      if (!failedUpdate || job.update!.mods.length == 1 || job.modResults.isEmpty)
                        Text(line, style: lineStyle?.copyWith(color: palette.attention.foreground)),
                      // A failed job of several mods may have written or skipped some of them, which only these lines say.
                      if (failedUpdate && job.update!.mods.length > 1) _UpdateModLines(job: job, actions: actions),
                    ],
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      // A job of several has it on each mod's own line.
                      if (failedUpdate && job.update!.mods.length == 1) _RestoreButton(job: job, modId: job.update!.primary.modId),
                      if (failedUpdate && hasCantSaveGuide(job.error))
                        OutlinedButton(
                          style: smallButtonStyle(context),
                          onPressed: () => openCantSaveGuide(loc, context.notify),
                          child: Text(loc.t('notifications.actions.how_to_fix')),
                        ),
                      for (final a in rowActions)
                        // On an attention row the way off the list is a word, beside the board's other buttons.
                        if (a == DownloadRowAction.dismiss)
                          TextButton(
                            style: smallButtonStyle(context),
                            onPressed: () => queue.remove(job.seq),
                            child: Text(loc.t('downloads.dismiss')),
                          )
                        else
                          control(a),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );

      // In line, or held by the run's halt at any gate, where it reads "Waiting: <reason>" in place of its wait.
      case _ when job.isUpdate && (updatePhaseOf(job) is UpdateInLine || updatePhaseOf(job) is UpdateStopped):
        final place = updateQueuedPlace(job, actions.jobs, holds: actions.holds);
        return Opacity(
          opacity: 0.75,
          child: _RowFrame(
            children: [
              tile,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 6,
                  children: [
                    _RowHeading(job: job, name: name, file: file, trailing: _TrailingWord(loc.t('downloads.update.waiting'))),
                    Text(queuedPlaceText(loc, place, _sizeOf(job)), style: lineStyle),
                  ],
                ),
              ),
              for (final a in rowActions) control(a),
            ],
          ),
        );

      case DownloadJobState.queued when !job.resumed:
        return Opacity(
          opacity: 0.75,
          child: _RowFrame(
            children: [
              tile,
              Expanded(child: _NameAndLine(name: name, file: file, line: Text(_queuedLine(loc, job), style: lineStyle))),
              for (final a in rowActions) control(a),
            ],
          ),
        );

      case DownloadJobState.done when job.isUpdate:
        return _UpdateFinished(job: job, name: name, file: file, tile: tile, actions: actions);

      case DownloadJobState.done || DownloadJobState.failed:
        final failed = job.state == DownloadJobState.failed;
        return _RowFrame(
          children: [
            tile,
            Expanded(
              child: _NameAndLine(
                name: name,
                file: file,
                line: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      failed ? downloadFailureText(loc, job.error) : _finishedLine(loc, job, actions),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: failed ? lineStyle?.copyWith(color: palette.redText) : lineStyle,
                    ),
                    if (job.hotkeys.isNotEmpty)
                      UpdateFinishedDetail(facts: UpdateFinishedFacts(hotkeys: job.hotkeys), modName: job.subject),
                  ],
                ),
              ),
            ),
            for (final a in rowActions) control(a),
          ],
        );

      case _ when job.isUpdate && !job.isTerminal:
        return _RowFrame(
          children: [
            tile,
            Expanded(
              child: _UpdateWorking(
                job: job,
                name: name,
                file: file,
                // The mod being written, which in a shared archive's job is not always the first.
                heldFileDate: actions.heldFileDate(job, job.writing?.modId),
              ),
            ),
            if (rowActions.isNotEmpty)
              Column(mainAxisSize: MainAxisSize.min, spacing: 2, children: [for (final a in rowActions) control(a)]),
          ],
        );

      default:
        final (bar, dimmed) = _barOf(job);
        final fraction = job.progress?.fraction;
        final trailing = switch (job.state) {
          DownloadJobState.updating => _TrailingWord(loc.t('downloads.updating')),
          DownloadJobState.running || DownloadJobState.paused when fraction != null => Text(
              '${(fraction * 100).round()}%',
              style: ZenithType.of(context).monoSmall.copyWith(color: palette.text2),
            ),
          _ => null,
        };
        return _RowFrame(
          children: [
            tile,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 6,
                children: [
                  _RowHeading(job: job, name: name, file: file, trailing: trailing),
                  _Bar(value: bar, dimmed: dimmed),
                  Text(_progressLine(loc, job, actions), maxLines: 2, overflow: TextOverflow.ellipsis, style: lineStyle),
                ],
              ),
            ),
            if (rowActions.isNotEmpty)
              Column(mainAxisSize: MainAxisSize.min, spacing: 2, children: [for (final a in rowActions) control(a)]),
          ],
        );
    }
  }

  /// The bar's fill, null for a sweep, and whether it is dimmed as nothing of it is moving.
  static (double?, bool) _barOf(DownloadJob job) => switch (job.state) {
        DownloadJobState.running => (job.progress?.fraction ?? 0, false),
        DownloadJobState.paused || DownloadJobState.queued => (job.progress?.fraction ?? 0, true),
        DownloadJobState.downloaded => (1, false),
        _ => (null, false),
      };
}

/// The `.dl` box every row is drawn in: amber when it waits for the user's answer.
class _RowFrame extends StatelessWidget {
  const _RowFrame({required this.children, this.attention = false});

  final List<Widget> children;
  final bool attention;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: attention ? palette.attention.background : palette.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: attention ? palette.attention.border! : palette.outline),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: children),
    );
  }
}

class _NameAndLine extends StatelessWidget {
  const _NameAndLine({required this.name, required this.file, required this.line});

  final Widget name;
  final Widget file;
  final Widget line;

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [name, file, line]);
}

/// Which file of the mod page the row is, the design's `.fl`: the file name in mono, and the author's variant text in quotes beside it in grey, so two files of one mod read apart.
/// The name gives way first.
class _FileLine extends StatelessWidget {
  const _FileLine(this.file);

  final GbFile file;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final variant = fileDisplayDetail(file);
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        spacing: 8,
        children: [
          Flexible(
            child: Text(
              fileDisplayName(file),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ZenithType.of(context).monoSmall.copyWith(color: palette.text2),
              // The line is the 12px caption's, as on the canvas, with or without variant text beside it.
              strutStyle: StrutStyle.fromTextStyle(Theme.of(context).textTheme.bodySmall!, forceStrutHeight: true),
            ),
          ),
          if (variant != null)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.6),
              child: Text(
                context.loc.t('marketplace.file_variant', params: {'variant': variant}),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text3),
              ),
            ),
        ],
      ),
    );
  }
}

/// The row's 56×42 lead: the mod page's first image on the character's element tile, the misc tile for a category or Unknown, or for a waiting download its question's icon on an amber tile.
/// A job that carries no page, as an update does not, shows the cover of its mod in the library.
class _Tile extends ConsumerWidget {
  const _Tile({required this.job, required this.characterId, required this.mod});

  static const double width = 56;
  static const double height = 42;

  final DownloadJob job;
  final String? characterId;
  final ModInfo? mod;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = ZenithPalette.of(context);
    if (jobNeedsAttention(job)) {
      final icon = switch (job) {
        DownloadJob(state: DownloadJobState.failed) => Icons.error_outline_rounded,
        DownloadJob(isUpdate: true) => _updateQuestionIcon(job.updateWait?.question),
        _ => _questionIcon(job.wait?.question),
      };
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(color: palette.attentionTile.background, borderRadius: BorderRadius.circular(7)),
        child: Icon(icon, size: 16, color: palette.attentionTile.foreground),
      );
    }
    final image = job.mod?.coverImage;
    if (mod case final mod? when image == null && mod.imagePath != null) {
      return ModThumb(mod: mod, width: width, height: height, radius: 7);
    }
    Widget? cover;
    if (image != null) {
      // The user asked for this download, so a mature preview is blurred rather than left out.
      final treatment = switch (contentTreatment(job.mod!.effectiveVisibility, ref.watch(contentFilterProvider))) {
        ContentTreatment.omit => ContentTreatment.blur,
        final other => other,
      };
      // An empty placeholder, so the tile's ground shows where the image is missing or still loading.
      cover = GbThumbnail(image: image, treatment: treatment, width: width, height: height, placeholder: const SizedBox.expand());
    }
    return CharacterGroundTile(characterId: characterId, width: width, height: height, radius: 7, child: cover);
  }
}

IconData _questionIcon(InstallQuestion? question) => switch (question) {
      InstallQuestion.patch => Icons.link_rounded,
      InstallQuestion.severalFolders => Icons.folder_outlined,
      InstallQuestion.alreadyInstalled => Icons.copy_rounded,
      InstallQuestion.password || null => Icons.lock_outline_rounded,
    };

String _answerKey(InstallQuestion? question) => switch (question) {
      InstallQuestion.alreadyInstalled => 'downloads.answer_already_installed',
      InstallQuestion.severalFolders => 'downloads.answer_several_folders',
      InstallQuestion.patch => 'downloads.answer_patch',
      InstallQuestion.password || null => 'downloads.answer_password',
    };

IconData _updateQuestionIcon(UpdateQuestionKind? question) => switch (question) {
      UpdateQuestionKind.folders => Icons.folder_outlined,
      UpdateQuestionKind.patchShaped || UpdateQuestionKind.unrecordedPatch => Icons.link_rounded,
      UpdateQuestionKind.password || null => Icons.lock_outline_rounded,
    };

/// The answer button of an update question, which opens its window. An unrecorded patch's is Update anyway instead.
String _updateAnswerKey(UpdateQuestionKind? question) => switch (question) {
      UpdateQuestionKind.folders => 'downloads.update.answer_folders',
      UpdateQuestionKind.patchShaped => 'downloads.answer_patch',
      _ => 'downloads.answer_password',
    };

/// The head of a row at work or in line: its name with what it is doing at the right, the file, and for an update's shared archive how many mods it updates.
class _RowHeading extends StatelessWidget {
  const _RowHeading({required this.job, required this.name, required this.file, required this.trailing});

  final DownloadJob job;
  final Widget name;
  final Widget file;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final mods = job.update?.mods.length ?? 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 1,
      children: [
        Row(spacing: 8, children: [Expanded(child: name), ?trailing]),
        file,
        if (mods > 1)
          Text(
            context.loc.plural('downloads.update.shared', mods, params: {'count': '$mods'}),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: ZenithPalette.of(context).text3),
          ),
      ],
    );
  }
}

/// What a row is doing, at the right of its name.
class _TrailingWord extends StatelessWidget {
  const _TrailingWord(this.word);

  final String word;

  @override
  Widget build(BuildContext context) => Text(
        word,
        style: Theme.of(context)
            .textTheme
            .labelSmall
            ?.copyWith(fontWeight: FontWeight.w400, letterSpacing: 0, color: ZenithPalette.of(context).text2),
      );
}

/// An update row at work: downloading with its bar and real rate, unpacking with no bar,
/// since no step of it reports how far along it is, or installing with a sweep and the part of the write that is true (`docs/update-runs.md` §2).
class _UpdateWorking extends StatelessWidget {
  const _UpdateWorking({required this.job, required this.name, required this.file, required this.heldFileDate});

  final DownloadJob job;
  final Widget name;
  final Widget file;

  /// The upload date of the file the mod holds, which the write keeps as a snapshot.
  final DateTime? heldFileDate;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final lineStyle = Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text3);

    final String trailing;
    final String line;
    final phase = updatePhaseOf(job);
    switch (phase) {
      case UpdateConnecting() || UpdateDownloading():
        final fraction = job.progress?.fraction;
        trailing = fraction == null ? '' : '${(fraction * 100).round()}%';
        line = phase is UpdateConnecting ? loc.t('downloads.connecting') : _transferParts(loc, job).join(' · ');
      case UpdateInstalling(:final step):
        // Cancel all lets a write in flight end as it ends, so its row says it goes on.
        trailing = loc.t(job.stopOnSettle ? 'downloads.update.installing_will_finish' : 'downloads.update.installing');
        line = switch (step) {
          final step? => heldFileDate == null
              ? loc.t('downloads.update.kept_step_undated', params: {'step': updateStepText(loc, step)})
              : loc.t('downloads.update.kept_step',
                  params: {'date': formatResolveDate(heldFileDate!), 'step': updateStepText(loc, step)}),
          null => loc.t('downloads.update.checking'),
        };
      default:
        trailing = loc.t('downloads.update.unpacking');
        line = loc.t('downloads.update.checking');
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        _RowHeading(job: job, name: name, file: file, trailing: _TrailingWord(trailing)),
        // The installing bar is the accent drawn towards the text colour, so it reads apart from a download's.
        if (updateRowBar(job, phase) case (:final share)?)
          _Bar(value: share, sweepColor: Color.lerp(palette.text, palette.accent, 0.55)),
        Text(line, maxLines: 2, overflow: TextOverflow.ellipsis, style: lineStyle),
      ],
    );
  }
}

/// An update run's Finished row (`docs/update-runs.md` §5, §8): what came of its mod, "Updated · the 2026-08-12 file is a snapshot",
/// with the hotkeys changed and the folders left out under it, and Undo at the right while the rule offers it.
/// A job of several mods says the same for each of them on a line of its own, each with its own Undo, and no Undo for them all.
class _UpdateFinished extends StatelessWidget {
  const _UpdateFinished({
    required this.job,
    required this.name,
    required this.file,
    required this.tile,
    required this.actions,
  });

  final DownloadJob job;
  final Widget name;
  final Widget file;
  final Widget tile;
  final _RowCallbacks actions;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final lineStyle = Theme.of(context).textTheme.bodySmall?.copyWith(color: ZenithPalette.of(context).text3);
    final mods = job.update!.mods;
    final only = mods.length == 1 ? job.resultFor(mods.single.modId) : null;
    final character = actions.characterNameOf(job, loc);
    final finishedAt = job.finishedAt;
    final where = [
      ?character,
      if (finishedAt != null) relativeAgeLabel(loc, finishedAt, actions.now),
    ];

    if (only == null) {
      return _RowFrame(
        children: [
          tile,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                name,
                file,
                Text(_finishedLine(loc, job, actions), maxLines: 3, overflow: TextOverflow.ellipsis, style: lineStyle),
                if (mods.length > 1) _UpdateModLines(job: job, actions: actions),
              ],
            ),
          ),
        ],
      );
    }

    final modId = only.mod.modId;
    final facts = UpdateFinishedFacts.of(job, modId);
    String nameOf(String id) => updateModName(actions.mod(id), job, id);
    return _RowFrame(
      children: [
        tile,
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              name,
              file,
              _UpdateModLine(job: job, result: only, facts: facts, actions: actions, trailing: where, maxLines: 3),
              _detailOf(job, only, facts, nameOf),
            ],
          ),
        ),
        _UpdateUndoButton(job: job, modId: modId),
      ],
    );
  }
}

/// What the write did for [result]'s mod, under its line. A press of Undo that did nothing hides the line's "Updated · the 12 Aug file is a snapshot",
/// so the snapshot leads the detail then.
Widget _detailOf(DownloadJob job, UpdateModResult result, UpdateFinishedFacts facts, String Function(String modId) nameOf) =>
    Builder(builder: (context) {
      final ownUpdate = result.end == UpdateModEnd.written && !result.patchAdded;
      return UpdateFinishedDetail(
        facts: facts,
        modName: nameOf(facts.folderId ?? result.mod.modId),
        lead: ownUpdate && result.undoProblem != null ? updateSnapshotText(context.loc, facts.heldFileDate) : null,
      );
    });

/// What came of one mod of a finished update job, "Updated · the 12 Aug file is a snapshot", led by [lead] and followed by [trailing].
/// "Couldn't undo" with why is in the danger colour, as on the Updates page's row.
class _UpdateModLine extends StatelessWidget {
  const _UpdateModLine({
    required this.job,
    required this.result,
    required this.facts,
    required this.actions,
    this.lead,
    this.trailing = const <String>[],
    this.maxLines = 2,
    this.color,
  });

  final DownloadJob job;
  final UpdateModResult result;
  final UpdateFinishedFacts facts;
  final _RowCallbacks actions;
  final String? lead;
  final List<String> trailing;
  final int? maxLines;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(color: color ?? palette.text3);
    final modId = result.mod.modId;
    final line = updateModLineText(
      loc,
      job,
      result,
      heldFileDate: facts.heldFileDate,
      stillOn: actions.heldFileDate(job, modId),
      nameOf: (id) => updateModName(actions.mod(id), job, id),
    );
    return Text.rich(
      TextSpan(children: [
        if (lead case final lead?) TextSpan(text: lead),
        TextSpan(
          text: line,
          style: result.undoProblem == null ? null : TextStyle(color: palette.badgeMissing.foreground),
        ),
        if (trailing.isNotEmpty) TextSpan(text: ' · ${trailing.join(' · ')}'),
      ]),
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      style: style,
    );
  }
}

/// One line for each mod of an update job of several: its name and what came of it, each written one's own Undo and its detail under it.
class _UpdateModLines extends StatelessWidget {
  const _UpdateModLines({required this.job, required this.actions});

  final DownloadJob job;
  final _RowCallbacks actions;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    String nameOf(String id) => updateModName(actions.mod(id), job, id);
    final lines = [
      for (final mod in job.update!.mods)
        if (job.resultFor(mod.modId) case final result?) (result: result, facts: UpdateFinishedFacts.of(job, mod.modId)),
    ];
    // The archive's folders no written folder took are the job's, so they are said once, under its mods.
    final leftOut = lines.map((line) => line.facts.leftOut).firstWhere((folders) => folders.isNotEmpty, orElse: () => const []);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          for (final (:result, :facts) in lines)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 1,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: _UpdateModLine(
                        job: job,
                        result: result,
                        facts: facts,
                        actions: actions,
                        lead: loc.t('downloads.update.mod_lead', params: {'mod': nameOf(result.mod.modId)}),
                        color: result.failure == null ? palette.text2 : palette.attention.foreground,
                        // Why it failed ends with what to do about it.
                        maxLines: result.failure == null ? 2 : null,
                      ),
                    ),
                    _UpdateUndoButton(job: job, modId: result.mod.modId, quiet: true),
                    _RestoreButton(job: job, modId: result.mod.modId),
                  ],
                ),
                _detailOf(job, result, facts.ownOnly, nameOf),
              ],
            ),
          if (leftOut.isNotEmpty) UpdateFinishedDetail(facts: UpdateFinishedFacts(leftOut: leftOut), modName: job.subject),
        ],
      ),
    );
  }
}

/// Restore for the mod [job]'s write for [modId] left broken, drawn only while there is one and nothing writes it.
class _RestoreButton extends ConsumerWidget {
  const _RestoreButton({required this.job, required this.modId});

  final DownloadJob job;
  final String modId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final broken = job.resultFor(modId)?.failure?.broken;
    if (!watchRestoreOffered(ref, broken)) return const SizedBox.shrink();
    final container = ProviderScope.containerOf(context, listen: false);
    return OutlinedButton(
      style: smallButtonStyle(context),
      onPressed: () => restoreBrokenAction(container, context.loc, context.notify, broken)?.onPressed(),
      child: Text(context.loc.t('mods.backups.restore')),
    );
  }
}

/// Undo for the mod in the folder [modId] of [job], drawn only while the rule offers it ([updateUndoProvider]).
/// [quiet] is the text button of a mod's own line under a job of several; otherwise the board's outlined button at the row's right.
class _UpdateUndoButton extends ConsumerWidget {
  const _UpdateUndoButton({required this.job, required this.modId, this.quiet = false});

  final DownloadJob job;
  final String modId;
  final bool quiet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wrote = job.resultFor(modId)?.hasWrite ?? false;
    if (!wrote || ref.watch(updateUndoProvider((seq: job.seq, modId: modId))) != null) return const SizedBox.shrink();
    void undo() => unawaited(undoUpdate(ProviderScope.containerOf(context, listen: false), job.seq, modId));
    final label = Text(context.loc.t('downloads.update.undo'));
    return quiet
        ? TextButton(style: smallButtonStyle(context), onPressed: undo, child: label)
        : OutlinedButton(style: smallButtonStyle(context), onPressed: undo, child: label);
  }
}

/// "79 of 233 MB" and "4.1 MB/s", each once it is known, for a transfer past its "Connecting...".
List<String> _transferParts(AppLocalizations loc, DownloadJob job) => [
      ?_transferred(loc, job),
      if (job.progress?.bytesPerSecond case final rate?)
        loc.t('marketplace.download_rate', params: {'rate': formatBytes(rate.round())}),
    ];

/// The 6px bar under a panel row's name ([ProgressTrack]).
class _Bar extends StatelessWidget {
  const _Bar({required this.value, this.dimmed = false, this.sweepColor});

  final double? value;
  final bool dimmed;
  final Color? sweepColor;

  @override
  Widget build(BuildContext context) => ProgressTrack(value: value, height: 6, dimmed: dimmed, sweepColor: sweepColor);
}

/// The question a waiting row says.
String _questionLine(AppLocalizations loc, InstallWait? wait) => switch (wait) {
      InstallWait(passwordFailed: true) => loc.t('downloads.question.password_wrong'),
      InstallWait(question: InstallQuestion.password) || null => loc.t('downloads.question.password'),
      InstallWait(question: InstallQuestion.alreadyInstalled, :final installedAs) =>
        loc.t('downloads.question.already_installed', params: {'mods': installedAs.join(', ')}),
      InstallWait(question: InstallQuestion.severalFolders, :final folderCount) =>
        loc.plural('downloads.question.several_folders', folderCount, params: {'count': '$folderCount'}),
      InstallWait(question: InstallQuestion.patch, patchRefused: true) => loc.t('downloads.question.patch_refused'),
      InstallWait(question: InstallQuestion.patch) => loc.t('downloads.question.patch'),
    };

/// The size a job will be, once known: the transfer's own total, else the file's listed size.
int? _sizeOf(DownloadJob job) {
  final size = job.progress?.total ?? job.request.expectedSize;
  return size != null && size > 0 ? size : null;
}

/// "133 MB of 214 MB", or what has arrived while the total is unknown.
String? _transferred(AppLocalizations loc, DownloadJob job) {
  final progress = job.progress;
  if (progress == null) return null;
  final total = progress.total;
  if (total == null || total <= 0) return formatBytes(progress.received);
  return loc.t('downloads.transfer', params: {'received': formatBytes(progress.received), 'total': formatBytes(total)});
}

String _queuedLine(AppLocalizations loc, DownloadJob job) => switch (_sizeOf(job)) {
      final size? => loc.t('downloads.starts_after', params: {'size': formatBytes(size)}),
      null => loc.t('downloads.queued'),
    };

/// An In progress row's line. The running line has no time left: the rate is what tells a slow node from a dead one (`docs/downloads.md` §5).
String _progressLine(AppLocalizations loc, DownloadJob job, _RowCallbacks actions) {
  switch (job.state) {
    case DownloadJobState.running:
      final progress = job.progress;
      if (progress == null || progress.state == DownloadState.connecting) return loc.t('downloads.connecting');
      // An agent only: a category or Unknown says nothing about who a mod is for.
      final agent = characterById(job.characterId ?? '') == null ? null : actions.characterNameOf(job, loc);
      return [
        ..._transferParts(loc, job),
        if (agent != null) loc.t('downloads.for_character', params: {'character': agent}),
      ].join(' · ');
    case DownloadJobState.paused:
      return [loc.t('downloads.paused'), ?_transferred(loc, job)].join(' · ');
    case DownloadJobState.queued:
      return [loc.t('downloads.queued'), ?_transferred(loc, job)].join(' · ');
    case DownloadJobState.downloaded:
      if (job.intent == DownloadIntent.keepArchive) return loc.t('downloads.saving');
      return switch (_sizeOf(job)) {
        final size? => loc.t('downloads.installs_after', params: {'size': formatBytes(size)}),
        null => loc.t('downloads.installs_after_unsized'),
      };
    case DownloadJobState.installing:
      if (job.intent == DownloadIntent.keepArchive) return loc.t('downloads.saving');
      return loc.t(job.installStage == InstallStage.installing ? 'downloads.installing' : 'downloads.stage_unpacking');
    case DownloadJobState.updating:
      final date = job.file.dateAdded;
      final params = {if (date != null) 'date': formatResolveDate(date)};
      return switch (job.updateStep) {
        UpdateStep.asking => loc.t('downloads.needs_you'),
        UpdateStep.writing =>
          loc.t(date == null ? 'downloads.update_writing_undated' : 'downloads.update_writing', params: params),
        UpdateStep.unpacking || UpdateStep.unpacked || null =>
          loc.t(date == null ? 'downloads.update_unpacking_undated' : 'downloads.update_unpacking', params: params),
      };
    default:
      return '';
  }
}

/// A Finished row's line: what it came to, where the mod was filed, and how long ago.
String _finishedLine(AppLocalizations loc, DownloadJob job, _RowCallbacks actions) {
  final date = job.file.dateAdded;
  final params = {if (date != null) 'date': formatResolveDate(date)};
  String dated(String key, String undated) => loc.t(date == null ? undated : key, params: params);

  final head = switch (job.outcome) {
    JobOutcome.installed when job.installed.length > 1 =>
      loc.plural('downloads.installed_many', job.installed.length, params: {'count': '${job.installed.length}'}),
    JobOutcome.installed => loc.t('downloads.done'),
    JobOutcome.updated => dated('downloads.updated', 'downloads.updated_undated'),
    JobOutcome.reinstalled => dated('downloads.reinstalled', 'downloads.reinstalled_undated'),
    JobOutcome.baseInstalled => loc.t('downloads.base_installed'),
    JobOutcome.addonInstalled => loc.t('downloads.addon_installed'),
    JobOutcome.saved => switch (job.archive) {
      final archive? => loc.t('downloads.saved', params: {'folder': savedFolderName(archive.parent.path)}),
      null => loc.t('downloads.done'),
    },
    JobOutcome.patchAdded => loc.t('downloads.update.patch_added'),
    JobOutcome.skipped => updateSkipText(
        loc,
        job.skipReason,
        stillOn: actions.heldFileDate(job),
        result: job.resultFor(job.update?.primary.modId ?? ''),
        nameOf: (id) => updateModName(actions.mod(id), job, id),
      ),
    JobOutcome.undone => loc.t('downloads.update.undone'),
    JobOutcome.nothingInstalled || null => job.headline ?? loc.t('downloads.done'),
  };
  if (job.outcome == JobOutcome.nothingInstalled) return head;

  // Where the install filed it, Unknown included, since that is where to look for it. A saved archive and an addon are in no character.
  final character = switch (job.outcome) {
    JobOutcome.saved || JobOutcome.addonInstalled => null,
    _ => actions.characterNameOf(job, loc),
  };
  final finishedAt = job.finishedAt;
  return [
    head,
    ?character,
    if (finishedAt != null) relativeAgeLabel(loc, finishedAt, actions.now),
  ].join(' · ');
}
