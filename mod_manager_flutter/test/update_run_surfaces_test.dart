import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/services/backup/snapshot_service.dart';
import 'package:mod_manager_flutter/core/palette.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/gamebanana/gb_file.dart';
import 'package:mod_manager_flutter/models/mod_download.dart';
import 'package:mod_manager_flutter/screens/components/downloads_button.dart';
import 'package:mod_manager_flutter/screens/components/downloads_panel.dart';
import 'package:mod_manager_flutter/screens/components/library_actions_host.dart';
import 'package:mod_manager_flutter/screens/components/mod_thumb.dart';
import 'package:mod_manager_flutter/screens/components/progress_track.dart';
import 'package:mod_manager_flutter/screens/updates/updates_page.dart';
import 'package:mod_manager_flutter/services/download/download_exceptions.dart';
import 'package:mod_manager_flutter/services/download/download_job.dart';
import 'package:mod_manager_flutter/services/download/download_queue.dart';
import 'package:mod_manager_flutter/services/download/update_job.dart';
import 'package:mod_manager_flutter/services/origin_write.dart';
import 'package:mod_manager_flutter/services/update_apply/update_applier.dart' show UpdateWriteStep, WriteStop;
import 'package:mod_manager_flutter/services/update_apply/update_layout.dart';
import 'package:mod_manager_flutter/services/update_apply/update_prepare.dart';
import 'package:mod_manager_flutter/services/update_apply/update_run_stages.dart';
import 'package:mod_manager_flutter/services/update_apply/update_target.dart';
import 'package:mod_manager_flutter/services/update_apply/update_write.dart';
import 'package:mod_manager_flutter/services/update_check.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/all_mods_harness.dart';
import 'support/find_tooltip.dart';
import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/recording_queue.dart';
import 'support/seeded_queue.dart';
import 'support/update_jobs.dart';

/// Where an update run shows (`docs/update-runs.md` §5, §10): the Downloads panel's groups and rows, the sidebar
/// badge, and the Updates page's status cell. Every surface reads the queue's jobs, seeded here.
void main() {
  final dark = ZenithPalette.dark(AccentChoice.violet);
  final aug = DateTime.utc(2026, 8, 12);

  ProviderContainer seeded(List<DownloadJob> jobs, {List<ModInfo> library = const [], SeededQueue? queue}) =>
      queueContainer(queue ?? SeededQueue(jobs), [libraryOf(library)]);

  const unpack = UpdateUnpacked(root: null, folders: ['/tmp/a/One', '/tmp/a/Two'], archiveMd5: null);
  const foldersKept = UpdateRunKept(
    unpacked: unpack,
    foldersQuestion: FoldersQuestion(
      problem: UpdateLayoutProblem.layoutUnknown,
      unpacked: unpack,
      choices: [
        UpdateFolderChoice(path: '/tmp/a/One', name: 'One'),
        UpdateFolderChoice(path: '/tmp/a/Two', name: 'Two'),
      ],
    ),
  );

  group('the Downloads panel', () {
    Future<void> pumpPanel(WidgetTester t, ProviderContainer container) async {
      await pumpLocalized(
        t,
        Align(
          alignment: Alignment.centerRight,
          child: SizedBox(width: DownloadsPanel.width, height: 1400, child: DownloadsPanel(clock: () => aug)),
        ),
        container: container,
        surfaceSize: const Size(1200, 1500),
        settle: false,
      );
      expectBuilt(DownloadsPanel);
    }

    double top(WidgetTester t, String text) => t.getTopLeft(find.text(text)).dy;

    testWidgets("an update's row shows its mod's cover, and the character's tile when it has none", (t) async {
      final covered = ModInfo(id: 'mod1', name: 'mod 1', characterId: 'unassigned', isActive: false, imagePath: '/covers/mod1.png');
      final bare = ModInfo(id: 'mod2', name: 'mod 2', characterId: 'unassigned', isActive: false);
      await pumpPanel(t, seeded([downloadingJob(1), writtenJob(2)], library: [covered, bare]));
      expect(t.widget<ModThumb>(find.byType(ModThumb)).mod, covered);

      await t.pumpWidget(const SizedBox());
      await pumpPanel(t, seeded([writtenJob(1)], library: [covered]));
      expect(find.byType(ModThumb), findsOneWidget, reason: 'a finished update keeps it');
    });

    testWidgets('a panel with only reinstalls says Reinstalling, and with an update beside them Updating', (t) async {
      final reinstalls = [for (final seq in [1, 2]) updateJob(seq, kind: UpdateKind.reinstall)];
      await pumpPanel(t, seeded(reinstalls));
      expect(find.text('REINSTALLING'), findsOneWidget);
      expect(find.text('UPDATING'), findsNothing);
      expect(find.text('Each reinstall keeps the folder as it was as a snapshot.'), findsOneWidget);

      await t.pumpWidget(const SizedBox());
      await pumpPanel(t, seeded([...reinstalls, updateJob(3)]));
      expect(find.text('UPDATING'), findsOneWidget);
      expect(find.text('Each update keeps the file it replaces as a snapshot.'), findsOneWidget);
    });

    testWidgets("a patch's folders question asks for the one that is the patch", (t) async {
      final job = askingJob(1, const UpdateWait(UpdateQuestionKind.folders), prepared: foldersKept)
          .copyWith(update: UpdateTask(mods: [patchOf('mod1', 700)]));
      await pumpPanel(t, seeded([job]));
      expect(find.text('This update has 2 folders. Pick the one for your patch.'), findsOneWidget);
    });

    testWidgets('questions and failures need attention, the rest is Updating in its order, and the footer says so',
        (t) async {
      final container = seeded([
        askingJob(1, const UpdateWait(UpdateQuestionKind.folders), prepared: foldersKept),
        failedJob(2, const UpdateFailure(UpdateFailureKind.noSpace, shortfall: (requiredBytes: 2 * mb, availableBytes: mb))),
        downloadingJob(3),
        writingJob(4, UpdateWriteStep.replacingFiles),
        updateJob(5, size: 50 * mb),
        updateJob(6, size: 80 * mb),
        writtenJob(7),
      ]);
      await pumpPanel(t, container);

      expect(find.text('NEEDS YOUR ATTENTION · 2'), findsOneWidget);
      expect(find.text('UPDATING'), findsOneWidget);
      expect(find.textContaining('ONE DOWNLOAD AT A TIME'), findsNothing);
      expect(find.text('FINISHED'), findsOneWidget);
      expect(find.text('Each update keeps the file it replaces as a snapshot.'), findsOneWidget);

      expect(find.text('This update has 2 folders. Pick the ones that replace the mod.'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Pick folder…'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Skip update'), findsOneWidget);
      expect(find.text('Not enough space — 2.0 MB needed, 1.0 MB free. Nothing was changed.'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Remove from the list'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);

      // The order of work: the write, the download, then the line.
      expect(top(t, 'mod 4'), lessThan(top(t, 'mod 3')));
      expect(top(t, 'mod 3'), lessThan(top(t, 'mod 5')));
      expect(top(t, 'mod 5'), lessThan(top(t, 'mod 6')));
      expect(find.text('Installing'), findsOneWidget);
      expect(find.text('The old file is kept: replacing the files'), findsOneWidget);
      expect(find.text('79.0 MB of 233 MB · 4.1 MB/s'), findsOneWidget);
      expect(find.text('34%'), findsOneWidget);
      expect(find.text('50.0 MB · waits for an install to finish'), findsOneWidget,
          reason: 'three are ahead of the install, which is the lookahead full');
      expect(find.text('80.0 MB · 1 ahead of it'), findsOneWidget);
      final dimmed = t.widget<Opacity>(find.ancestor(of: find.text('mod 5'), matching: find.byType(Opacity)).first);
      expect(dimmed.opacity, 0.75);
    });

    testWidgets("each question's row says it, with its own answer button and Skip update", (t) async {
      final container = seeded([
        askingJob(1, const UpdateWait(UpdateQuestionKind.patchShaped, modId: 'mod1')),
        askingJob(2, const UpdateWait(UpdateQuestionKind.unrecordedPatch, modId: 'mod2')),
      ]);
      await pumpPanel(t, container);

      expect(find.text('This update looks like a patch. Choose what it should do.'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Choose…'), findsOneWidget);
      expect(
        find.text('This folder holds a patch as well, and nothing records which files came from it. '
            'Updating removes the patch from the folder, and the saved copy keeps it.'),
        findsOneWidget,
      );
      expect(find.widgetWithText(OutlinedButton, 'Update anyway'), findsOneWidget,
          reason: 'an unrecorded patch is answered on the row itself');
      expect(find.widgetWithText(TextButton, 'Skip update'), findsNWidgets(2));
    });

    testWidgets("a reinstall's question reads as a reinstall's, with Reinstall anyway and Skip reinstall", (t) async {
      final container = seeded([
        updateJob(1, state: DownloadJobState.waiting, kind: UpdateKind.reinstall)
            .withUpdateWait(const UpdateWait(UpdateQuestionKind.unrecordedPatch, modId: 'mod1')),
        updateJob(2, state: DownloadJobState.waiting, kind: UpdateKind.reinstall)
            .copyWith(prepared: foldersKept)
            .withUpdateWait(const UpdateWait(UpdateQuestionKind.folders, modId: 'mod2')),
      ]);
      await pumpPanel(t, container);

      expect(
        find.text('This folder holds a patch as well, and nothing records which files came from it. '
            'Reinstalling removes the patch from the folder, and the saved copy keeps it.'),
        findsOneWidget,
      );
      expect(find.text('The file has 2 folders. Pick the ones that replace the mod.'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Reinstall anyway'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Skip reinstall'), findsNWidgets(2));
      expect(find.text('Skip update'), findsNothing);
      expect(find.text('Update anyway'), findsNothing);
      expect(find.textContaining('This update', findRichText: true), findsNothing);
    });

    testWidgets("Skip update on a sibling's question skips that mod alone and sends the job back in line", (t) async {
      const kept = UpdateRunKept(unpacked: unpack);
      final container = seeded([
        updateJob(1, state: DownloadJobState.waiting, mods: [baseOf('mod1', 1), baseOf('Shrine', 1)])
            .copyWith(prepared: kept)
            .withUpdateWait(const UpdateWait(UpdateQuestionKind.unrecordedPatch, modId: 'Shrine')),
      ]);
      await pumpPanel(t, container);

      await t.tap(find.widgetWithText(TextButton, 'Skip update'));
      await t.pump();
      final job = container.read(downloadQueueProvider).single;
      expect(job.state, DownloadJobState.downloaded, reason: 'the job goes on with the other mod');
      expect(job.resultFor('Shrine')?.skipReason, UpdateSkipReason.skippedByUser);
      expect(job.outcome, isNull);
    });

    testWidgets('the first in line downloads next, and with every place taken by questions it waits for the answers',
        (t) async {
      var container = seeded([updateJob(1, size: 10 * mb), updateJob(2, size: 20 * mb)]);
      await pumpPanel(t, container);
      expect(find.text('10.0 MB · downloads next'), findsOneWidget);
      expect(find.text('20.0 MB · 1 ahead of it'), findsOneWidget);

      container = seeded([
        for (final seq in [1, 2, 3]) askingJob(seq, const UpdateWait(UpdateQuestionKind.patchShaped)),
        updateJob(4, size: 10 * mb),
      ]);
      await pumpPanel(t, container);
      expect(find.text('10.0 MB · waits for your answers'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Pick folders…'), findsNothing,
          reason: 'a patch-shaped file is not asked here, only skipped');
      expect(find.widgetWithText(TextButton, 'Skip update'), findsNWidgets(3));
    });

    testWidgets("a shared archive's writing line dates the file of the mod being written", (t) async {
      final container = seeded([
        updateJob(1, state: DownloadJobState.updating, step: UpdateStep.writing, mods: [baseOf('mod1', 1), baseOf('Miyabi', 1)])
            .withWriting(const UpdateWriting('Miyabi', UpdateWriteStep.replacingFiles)),
      ]);
      UpdateCheck holding(DateTime date) => UpdateCheck(
            outcome: UpdateOutcome.updateAvailable,
            installedFile: GbFile(idRow: 1, file: 'old.zip', dateAdded: date),
            subject: const DownloadKey.base(1),
          );
      container.read(modUpdateChecksProvider.notifier).state = {
        'mod1': holding(aug),
        'Miyabi': holding(DateTime.utc(2026, 7, 1)),
      };
      await pumpPanel(t, container);
      expect(find.text('The 2026-07-01 file is kept: replacing the files'), findsOneWidget);
    });

    testWidgets('a download in its first second says Connecting...', (t) async {
      await pumpPanel(t, seeded([downloadingJob(1, received: 0, rate: null)]));
      expect(find.text('Connecting...'), findsOneWidget);
    });

    testWidgets('the bar is the share while downloading and a sweep while installing, with none while unpacking', (t) async {
      for (final (job, bars) in [
        (downloadingJob(1), [79 / 233]),
        (updateJob(1, state: DownloadJobState.running), [0.0]),
        (updateJob(1, state: DownloadJobState.updating, step: UpdateStep.unpacking), <double?>[]),
        (writingJob(1, UpdateWriteStep.replacingFiles), [null]),
      ]) {
        await pumpPanel(t, seeded([job]));
        expect([for (final bar in t.widgetList<ProgressTrack>(find.byType(ProgressTrack))) bar.value], bars);
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a halted run says what stopped it on the rows it holds, landed and unpacked ones included', (t) async {
      const halt = UpdateHalt(cause: UpdateFailure(UpdateFailureKind.snapshotFailed), bySeq: 9, modName: 'Ellen');
      await pumpPanel(
        t,
        seeded([
          updateJob(1, halt: halt),
          updateJob(2, state: DownloadJobState.downloaded, halt: halt),
          updateJob(3, state: DownloadJobState.updating, step: UpdateStep.unpacked, halt: halt),
        ]),
      );
      expect(find.text("Waiting: something went wrong with Ellen, and it could happen here too. Press Continue in Downloads to go on."), findsNWidgets(3));
      expect(find.text('Checking what is in the file'), findsNothing);
      expect(find.text('Unpacking'), findsNothing);
    });

    testWidgets('a finished reinstall reads as a reinstall, not as an update', (t) async {
      await pumpPanel(
        t,
        seeded([
          updateJob(1, state: DownloadJobState.done, kind: UpdateKind.reinstall).copyWith(
            outcome: JobOutcome.reinstalled,
            modResults: [UpdateModResult.written(baseOf('mod1', 1))],
          ),
        ]),
      );
      expect(find.textContaining('Reinstalled · the old file is a snapshot', findRichText: true), findsOneWidget);
      expect(find.textContaining('Updated', findRichText: true), findsNothing);
    });

    testWidgets("a failed update offers How to fix it only where the guide has the answer", (t) async {
      for (final (kind, offered) in [
        (UpdateFailureKind.recordBlocked, findsOneWidget),
        (UpdateFailureKind.notRecorded, findsOneWidget),
        (UpdateFailureKind.refused, findsNothing),
      ]) {
        await pumpPanel(t, seeded([failedJob(1, UpdateFailure(kind))]));
        expect(find.text('How to fix it'), offered, reason: kind.name);
      }
    });

    testWidgets('a mod left broken says so and offers Restore; one put back says nothing changed', (t) async {
      final broken = (modId: 'mod1', snapshot: ModSnapshot(modName: 'mod1', modUid: 'u1', id: 's1', takenAt: aug, sizeBytes: 1, directory: Directory('/nonexistent')));
      for (final (failure, line, restore) in [
        (UpdateFailure(UpdateFailureKind.writtenPartway, stop: WriteStop.blocked, broken: broken),
            "The mod is broken and turned off: it couldn't be put back completely because a file is open in another program", findsOneWidget),
        (const UpdateFailure(UpdateFailureKind.rolledBack, stop: WriteStop.full),
            'The drive is full. The old version is back, so nothing changed.', findsNothing),
      ]) {
        final job = failedJob(1, failure).copyWith(
            modResults: [UpdateModResult(baseOf('mod1', 1), UpdateModEnd.failed, failure: failure)]);
        await pumpPanel(t, seeded([job], library: [ModInfo(id: 'mod1', name: 'mod1', characterId: 'ellen', isActive: false)]));
        expect(find.textContaining(line), findsOneWidget);
        expect(find.text('Restore'), restore);
        expect(find.text('How to fix it'), findsOneWidget);
        expect(find.text('Try again'), findsNothing);
      }
    });

    testWidgets('a failed job of several says why on the line of the mod it is about, not under the first mod', (t) async {
      const failure = UpdateFailure(UpdateFailureKind.rolledBack, stop: WriteStop.blocked);
      final mods = [baseOf('mod1', 1, name: 'Ellen'), baseOf('mod2', 1, name: 'Miyabi')];
      await pumpPanel(t, seeded([
        updateJob(1, state: DownloadJobState.failed, mods: mods, error: failure).copyWith(modResults: [
          UpdateModResult.written(mods.first),
          UpdateModResult(mods.last, UpdateModEnd.failed, failure: failure),
        ]),
      ]));
      final why = find.textContaining("can't be changed", findRichText: true);
      expect(why, findsOneWidget);
      expect(t.widget<Text>(find.ancestor(of: why, matching: find.byType(Text)).first).textSpan?.toPlainText() ??
          t.widget<Text>(find.ancestor(of: why, matching: find.byType(Text)).first).data, startsWith('Miyabi: '));
    });

    testWidgets('a full disk at the download offers the guide beside Try again', (t) async {
      await pumpPanel(t, seeded([failedJob(1, const InsufficientSpaceException('', (requiredBytes: 2 * mb, availableBytes: mb)))]));
      expect(find.text('How to fix it'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });

    testWidgets('a mod held by a halt is not told its own files are in', (t) async {
      const halt = UpdateHalt(cause: UpdateFailure(UpdateFailureKind.notRecorded), bySeq: 9, modName: 'Ellen');
      await pumpPanel(t, seeded([updateJob(1, halt: halt)]));
      expect(find.text("Waiting: something went wrong with Ellen, and it could happen here too. Press Continue in Downloads to go on."), findsOneWidget);
    });

    testWidgets('Clear finished leaves a failed update in Needs your attention', (t) async {
      final container = seeded([
        failedJob(1, const UpdateFailure(UpdateFailureKind.noSpace, shortfall: (requiredBytes: 2 * mb, availableBytes: mb))),
        writtenJob(2),
      ]);
      await pumpPanel(t, container);
      await t.tap(find.widgetWithText(TextButton, 'Clear finished'));
      await t.pump();
      expect([for (final j in container.read(downloadQueueProvider)) j.seq], [1]);
      expect(find.text('NEEDS YOUR ATTENTION · 1'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Clear finished'), findsNothing);
    });
  });

  group('the sidebar badge counts update jobs', () {
    Future<void> pumpItem(WidgetTester t, ProviderContainer container) async {
      await pumpLocalized(t, const Center(child: SizedBox(width: 196, child: DownloadsNavItem())), container: container);
      expectBuilt(DownloadsNavItem);
    }

    testWidgets('an update waiting on a question is the amber pill', (t) async {
      await pumpItem(t, seeded([askingJob(1, const UpdateWait(UpdateQuestionKind.password)), writingJob(2, null)]));
      expect(findUnspokenTooltip('1 download needs your attention'), findsOneWidget);
    });

    testWidgets('a failed update is the red pill', (t) async {
      await pumpItem(t, seeded([failedJob(1, const DownloadNetworkException('gone'))]));
      expect(findUnspokenTooltip('1 download failed'), findsOneWidget);
    });

    testWidgets('updates at work are the plain count', (t) async {
      await pumpItem(t, seeded([downloadingJob(1), writingJob(2, null), writtenJob(3)]));
      expect(find.text('2'), findsOneWidget);
    });
  });

  group("the panel's Cancel all, Continue and Try again (docs/update-runs.md §7, §10)", () {
    const halt = UpdateHalt(cause: UpdateFailure(UpdateFailureKind.noSpace, shortfall: (requiredBytes: 2 * mb, availableBytes: mb)), bySeq: 9);

    Future<void> pumpPanelOn(WidgetTester t, List<DownloadJob> jobs, SeededQueue queue) async {
      // The app's fonts, so a row's buttons take the width they take in the app.
      await loadTableFonts(t);
      await pumpLocalized(
        t,
        Align(
          alignment: Alignment.centerRight,
          child: SizedBox(width: DownloadsPanel.width, height: 1000, child: DownloadsPanel(clock: () => aug)),
        ),
        container: seeded(jobs, queue: queue),
        surfaceSize: const Size(1000, 1100),
        settle: false,
      );
      expectBuilt(DownloadsPanel);
    }

    Future<RowActionQueue> pumpPanel(WidgetTester t, List<DownloadJob> jobs) async {
      final queue = RowActionQueue(jobs);
      await pumpPanelOn(t, jobs, queue);
      return queue;
    }

    testWidgets('every job waiting on a question: the Updating heading stays, with Cancel all and no row under it', (t) async {
      final queue = await pumpPanel(t, [
        askingJob(1, const UpdateWait(UpdateQuestionKind.password)),
        askingJob(2, const UpdateWait(UpdateQuestionKind.folders)),
      ]);
      expect(find.text('UPDATING'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Cancel all'), findsOneWidget);
      expect(find.text('Continue'), findsNothing);
      expect(t.getTopLeft(find.text('UPDATING')).dy, greaterThan(t.getTopLeft(find.text('NEEDS YOUR ATTENTION · 2')).dy),
          reason: 'the questions are in Needs your attention, above it');

      await t.tap(find.text('Cancel all'));
      expect(queue.calls, ['cancel all']);
    });

    testWidgets('a halt whose held jobs all wait on questions has Continue on the heading', (t) async {
      await pumpPanel(t, [
        askingJob(1, const UpdateWait(UpdateQuestionKind.password)).withHalt(halt),
        askingJob(2, const UpdateWait(UpdateQuestionKind.folders)).withHalt(halt),
      ]);
      expect(find.widgetWithText(TextButton, 'Continue'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Cancel all'), findsOneWidget);
    });

    testWidgets('no update job, no Updating heading', (t) async {
      await pumpPanel(t, [writtenJob(1)]);
      expect(find.text('UPDATING'), findsNothing);
    });

    testWidgets("the heading's Cancel all against the real queue: what can stop goes, and a write says it will finish", (t) async {
      final jobs = [
        writingJob(1, UpdateWriteStep.replacingFiles),
        updateJob(2),
        askingJob(3, const UpdateWait(UpdateQuestionKind.password)),
      ];
      final queue = SeededQueue(jobs);
      await pumpPanelOn(t, jobs, queue);
      expect(find.text('Installing'), findsOneWidget);

      await t.tap(find.widgetWithText(TextButton, 'Cancel all'));
      await t.pump();
      final left = ProviderScope.containerOf(t.element(find.byType(DownloadsPanel))).read(downloadQueueProvider);
      expect([for (final job in left) job.seq], [1]);
      expect(left.single.stopOnSettle, isTrue);
      expect(find.text('Installing · will finish'), findsOneWidget);
      expect(find.text('Cancel all'), findsNothing, reason: 'nothing is left for it to stop');
      expect(find.textContaining('NEEDS YOUR ATTENTION'), findsNothing, reason: 'the question went with it');
    });

    testWidgets('one update at work has no Cancel all', (t) async {
      await pumpPanel(t, [downloadingJob(1)]);
      expect(find.text('UPDATING'), findsOneWidget);
      expect(find.text('Cancel all'), findsNothing);
      expect(find.text('Continue'), findsNothing);
    });

    testWidgets("more than one has Cancel all at the Updating heading's right, a question's job counted", (t) async {
      final queue = await pumpPanel(t, [downloadingJob(1), askingJob(2, const UpdateWait(UpdateQuestionKind.password))]);
      expect(find.widgetWithText(TextButton, 'Cancel all'), findsOneWidget);
      expect(find.text('Continue'), findsNothing, reason: 'nothing is halted');
      expect(t.getTopLeft(find.text('Cancel all')).dx, greaterThan(t.getTopLeft(find.text('UPDATING')).dx));

      await t.tap(find.text('Cancel all'));
      expect(queue.calls, ['cancel all']);
    });

    testWidgets('a halted run has Continue and Cancel all, and the jobs it holds say why they wait', (t) async {
      final queue = await pumpPanel(t, [
        updateJob(1, halt: halt),
        updateJob(2, state: DownloadJobState.downloaded, halt: halt),
      ]);
      expect(find.text("Waiting: there wasn't enough room on the drive for another mod. Free some space, then press Continue in Downloads."), findsNWidgets(2));
      expect(find.widgetWithText(TextButton, 'Continue'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Cancel all'), findsOneWidget);

      await t.tap(find.text('Continue'));
      expect(queue.calls, ['continue']);
    });

    testWidgets('a single job held by a halt still has Continue and Cancel all', (t) async {
      await pumpPanel(t, [updateJob(1, halt: halt)]);
      expect(find.text('Continue'), findsOneWidget);
      expect(find.text('Cancel all'), findsOneWidget);
    });

    testWidgets('a write Cancel all reached says it will finish, and is no reason for another Cancel all', (t) async {
      await pumpPanel(t, [
        writingJob(1, UpdateWriteStep.replacingFiles).copyWith(stopOnSettle: true),
        updateJob(2, state: DownloadJobState.updating, step: UpdateStep.unpacking).copyWith(stopOnSettle: true),
      ]);
      expect(find.text('Installing · will finish'), findsOneWidget);
      expect(find.text('Installing'), findsNothing);
      expect(find.text('Cancel all'), findsNothing);
    });

    testWidgets('a write Cancel all has not reached reads Installing', (t) async {
      await pumpPanel(t, [writingJob(1, UpdateWriteStep.replacingFiles), updateJob(2)]);
      expect(find.text('Installing'), findsOneWidget);
      expect(find.text('Installing · will finish'), findsNothing);
    });

    testWidgets('a failed download has Try again beside Remove from the list; a failure past it only Remove', (t) async {
      final queue = await pumpPanel(t, [
        failedJob(1, const DownloadStalledException('stalled', stallTimeout: Duration(seconds: 60))),
        failedJob(2, const UpdateFailure(UpdateFailureKind.unpackFailed)),
        updateJob(3, state: DownloadJobState.failed, kind: UpdateKind.reinstall, error: const DownloadNetworkException('x')),
      ]);
      expect(find.widgetWithText(OutlinedButton, 'Try again'), findsNWidgets(2), reason: 'the stall and the reinstall');
      expect(find.widgetWithText(TextButton, 'Remove from the list'), findsNWidgets(3));
      final tryAgain = t.getRect(find.widgetWithText(OutlinedButton, 'Try again').first);
      final removes = [
        for (var i = 0; i < 3; i++) t.getCenter(find.widgetWithText(TextButton, 'Remove from the list').at(i)),
      ];
      expect(removes.where((at) => (at.dy - tryAgain.center.dy).abs() < 8 && at.dx > tryAgain.right), hasLength(1),
          reason: "the board's order: Retry, then Remove, on the same row");

      await t.tap(find.widgetWithText(OutlinedButton, 'Try again').first);
      expect(queue.calls, ['retry 1']);
    });
  });

  group("the Updates page's rows", () {
    ModInfo mod(String id) => ModInfo(id: id, name: id, characterId: 'ellen', isActive: false);

    UpdateCheck check(int remoteId) => UpdateCheck(
          outcome: UpdateOutcome.updateAvailable,
          installedFile: GbFile(idRow: 1, file: 'old$remoteId.zip', dateAdded: aug),
          newerFiles: [GbFile(idRow: 2, file: 'new$remoteId.zip', dateAdded: DateTime.utc(2026, 10, 1))],
          subject: DownloadKey.base(remoteId),
        );

    Future<ProviderContainer> pumpUpdates(
      WidgetTester t,
      List<DownloadJob> jobs,
      Map<String, UpdateCheck> checks, {
      required List<String> mods,
      SeededQueue? queue,
    }) async {
      final container = seeded(jobs, library: [for (final id in mods) mod(id)], queue: queue);
      container.read(modUpdateChecksProvider.notifier).state = checks;
      await loadTableFonts(t);
      await pumpLocalized(
        t,
        LibraryActionsHost(
          updateFetcher: (_) async => throw StateError('no fetch expected'),
          originWriter: (_, _) async => OriginWriteResult.writeFailed,
          child: UpdatesPage(onOpenPage: (_) {}, onShowUpdate: (_) {}),
        ),
        container: container,
        surfaceSize: const Size(1400, 1000),
        settle: false,
      );
      await t.pump();
      expectBuilt(UpdatesPage);
      return container;
    }

    Finder inRow(String mod, Finder finder) => find.descendant(
          of: find.ancestor(of: find.text(mod), matching: find.byKey(ValueKey(mod))),
          matching: finder,
        );

    testWidgets('a patch put on top reads "Patch added"; one put into another mod is a skip that names that mod',
        (t) async {
      await pumpUpdates(
        t,
        [
          updateJob(1, state: DownloadJobState.done).copyWith(
            outcome: JobOutcome.patchAdded,
            modResults: [UpdateModResult.written(baseOf('mod1', 1), patchedInto: 'mod1')],
          ),
          updateJob(2, state: DownloadJobState.done).copyWith(
            outcome: JobOutcome.skipped,
            skipReason: UpdateSkipReason.patchAddedElsewhere,
            modResults: [
              UpdateModResult.skipped(baseOf('mod2', 2), UpdateSkipReason.patchAddedElsewhere, patchedInto: 'mod3'),
            ],
          ),
        ],
        {'mod1': check(1), 'mod2': check(2)},
        mods: ['mod1', 'mod2', 'mod3'],
      );

      expect(inRow('mod1', find.text('Patch added')), findsOneWidget);
      expect(inRow('mod2', find.text('Skipped · patch added to mod3')), findsOneWidget);
      expect(inRow('mod2', find.text('Update')), findsOneWidget, reason: 'it keeps its update, as a skip does');
    });

    testWidgets("a mod held because another's record was not saved is not told its own files are in", (t) async {
      for (final into in [null, 'mod3']) {
        final halt = UpdateHalt(cause: UpdateFailure(UpdateFailureKind.notRecorded, into: into), bySeq: 9, modName: 'Ellen');
        await pumpUpdates(t, [updateJob(1, halt: halt)], {'mod1': check(1)}, mods: ['mod1']);
        expect(inRow('mod1', find.text("something went wrong with Ellen, and it could happen here too. Press Continue in Downloads to go on.")), findsOneWidget);
      }
    });

    testWidgets('a reinstalled mod reads "Reinstalled" on its row, not "Updated"', (t) async {
      await pumpUpdates(
        t,
        [
          updateJob(1, state: DownloadJobState.done, kind: UpdateKind.reinstall).copyWith(
            outcome: JobOutcome.reinstalled,
            modResults: [UpdateModResult.written(baseOf('mod1', 1))],
          ),
        ],
        {'mod1': check(1)},
        mods: ['mod1'],
      );

      expect(inRow('mod1', find.textContaining('Reinstalled')), findsOneWidget);
      expect(inRow('mod1', find.textContaining('Updated')), findsNothing);
    });

    testWidgets("a reinstall reads Waiting to reinstall in line and Couldn't reinstall once it failed", (t) async {
      await pumpUpdates(
        t,
        [
          updateJob(1, kind: UpdateKind.reinstall),
          updateJob(2, state: DownloadJobState.failed, kind: UpdateKind.reinstall)
              .copyWith(error: const UpdateFailure(UpdateFailureKind.nothingToInstall)),
        ],
        {'mod1': check(1), 'mod2': check(2)},
        mods: ['mod1', 'mod2'],
      );

      expect(inRow('mod1', find.text('Waiting to reinstall')), findsOneWidget);
      expect(inRow('mod1', find.text('Waiting to update')), findsNothing);
      expect(inRow('mod2', find.text("Couldn't reinstall")), findsOneWidget);
      expect(inRow('mod2', find.text("Couldn't update")), findsNothing);
    });

    testWidgets('a mod skipped at its question reads skipped at once, with Update and Ignore, while its job goes on',
        (t) async {
      await pumpUpdates(
        t,
        [
          updateJob(1, state: DownloadJobState.downloaded, mods: [baseOf('mod1', 1), baseOf('mod2', 1)]).copyWith(
            modResults: [UpdateModResult.skipped(baseOf('mod2', 1), UpdateSkipReason.ignoredMeanwhile)],
          ),
        ],
        {'mod1': check(1), 'mod2': check(1)},
        mods: ['mod1', 'mod2'],
      );

      expect(inRow('mod2', find.text('Skipped · ignored meanwhile')), findsOneWidget);
      expect(inRow('mod2', find.text('Update')), findsOneWidget);
      expect(inRow('mod2', find.text('Ignore')), findsOneWidget);
      expect(inRow('mod1', find.text('Update')), findsNothing, reason: "the job's other mod is still in the run");
    });

    testWidgets("a question about one mod of a job is asked on that mod's row only", (t) async {
      await pumpUpdates(
        t,
        [
          updateJob(1, state: DownloadJobState.waiting, mods: [baseOf('mod1', 1), baseOf('mod2', 1)])
              .withUpdateWait(const UpdateWait(UpdateQuestionKind.unrecordedPatch, modId: 'mod2')),
        ],
        {'mod1': check(1), 'mod2': check(1)},
        mods: ['mod1', 'mod2'],
      );

      expect(inRow('mod2', find.text('Answer')), findsOneWidget);
      expect(inRow('mod1', find.text('Answer')), findsNothing);
      expect(inRow('mod1', find.text('Waiting to update')), findsOneWidget);
    });

    testWidgets('a mod in a run shows its phase in place of Update and Ignore, one not in a run keeps them',
        (t) async {
      await pumpUpdates(
        t,
        [
          downloadingJob(1),
          askingJob(2, const UpdateWait(UpdateQuestionKind.password)),
          writingJob(3, UpdateWriteStep.linking),
          updateJob(4, state: DownloadJobState.downloaded),
          askingJob(5, const UpdateWait(UpdateQuestionKind.unrecordedPatch)),
          updateJob(6),
        ],
        {for (final (i, id) in ['mod1', 'mod2', 'mod3', 'mod4', 'mod5', 'mod6', 'mod7'].indexed) id: check(i + 1)},
        mods: ['mod1', 'mod2', 'mod3', 'mod4', 'mod5', 'mod6', 'mod7'],
      );

      expect(inRow('mod1', find.text('Downloading')), findsOneWidget);
      final bar = t.widget<ProgressTrack>(inRow('mod1', find.byType(ProgressTrack)));
      expect(bar.value, closeTo(79 / 233, 0.001));
      expect(t.getSize(inRow('mod1', find.byType(ProgressTrack))), const Size(90, 4));
      expect(inRow('mod1', find.text('Update')), findsNothing);
      expect(inRow('mod1', find.text('Ignore')), findsNothing);

      expect(inRow('mod2', find.text('Needs you ·')), findsOneWidget);
      expect(inRow('mod2', find.text('Answer')), findsOneWidget);
      final needsYou = t.widget<Text>(inRow('mod2', find.text('Needs you ·')));
      expect(needsYou.style?.color, dark.badgeInfo.foreground);

      expect(inRow('mod3', find.text('Installing · linking it in')), findsOneWidget);
      expect(t.widget<ProgressTrack>(inRow('mod3', find.byType(ProgressTrack))).value, isNull, reason: 'a sweep');
      expect(inRow('mod4', find.text('Checking what is in the file')), findsOneWidget);
      expect(inRow('mod4', find.byType(ProgressTrack)), findsNothing, reason: 'an unpack reports no progress');
      expect(inRow('mod5', find.text('Answer')), findsOneWidget, reason: 'every question has its window');
      expect(inRow('mod5', find.text('Skip update')), findsNothing);
      expect(inRow('mod6', find.text('Waiting to update')), findsOneWidget);

      expect(inRow('mod7', find.text('Update')), findsOneWidget);
      expect(inRow('mod7', find.text('Ignore')), findsOneWidget);
    });

    testWidgets('a written mod keeps its row, read from the verdict its write removed, with the run line', (t) async {
      final removed = check(1);
      final container = await pumpUpdates(
        t,
        [
          writtenJob(
            1,
            report: UpdateReport(
              applied: const [],
              outcome: const GroupWriteOutcome(settledMarks: {'mod1'}, changed: true),
              removedMarks: {'mod1': removed},
            ),
          ),
          downloadingJob(2),
        ],
        {'mod2': check(2)},
        mods: ['mod1', 'mod2'],
      );

      expect(inRow('mod1', find.text('Updated')), findsOneWidget);
      expect(t.widget<Text>(inRow('mod1', find.text('Updated'))).style?.color, dark.accent);
      expect(inRow('mod1', find.text('new1.zip')), findsOneWidget, reason: 'the row still reads as it did');
      expect(inRow('mod1', find.text('Update')), findsNothing);
      expect(find.text('1 of 2 updated'), findsOneWidget);

      await t.tap(find.widgetWithText(TextButton, 'Clear finished'));
      await t.pump();
      expect(find.byKey(const ValueKey('mod1')), findsNothing, reason: "Clear finished takes the run's ended rows");
      expect(find.text('0 of 1 updated'), findsOneWidget);
      expect(container.read(downloadQueueProvider), hasLength(1));
    });

    testWidgets('a reinstall alone shows no run line', (t) async {
      await pumpUpdates(t, [reinstalledJob(1)], {'mod2': check(2)}, mods: ['mod1', 'mod2']);
      expect(find.textContaining('updated'), findsNothing);
      expect(find.widgetWithText(TextButton, 'Clear finished'), findsNothing);
    });

    testWidgets('a reinstall beside an update is not counted on the run line, and Clear finished there leaves it',
        (t) async {
      final container =
          await pumpUpdates(t, [reinstalledJob(1), writtenJob(2)], {'mod2': check(2)}, mods: ['mod1', 'mod2']);
      expect(find.text('1 of 1 updated'), findsOneWidget, reason: 'only the update job is counted');
      await t.tap(find.widgetWithText(TextButton, 'Clear finished'));
      await t.pump();
      expect([for (final job in container.read(downloadQueueProvider)) job.seq], [1],
          reason: 'the reinstall stays for the Downloads panel to clear');
    });

    testWidgets('a failure says why under the status, with the figures, and Update comes back; so does a skip',
        (t) async {
      await pumpUpdates(
        t,
        [
          failedJob(1, const UpdateFailure(UpdateFailureKind.noSpace, shortfall: (requiredBytes: 3 * mb, availableBytes: mb))),
          skippedJob(2),
          failedJob(3, const DownloadStalledException('stalled', stallTimeout: Duration(seconds: 60))),
        ],
        {'mod1': check(1), 'mod2': check(2), 'mod3': check(3)},
        mods: ['mod1', 'mod2', 'mod3'],
      );

      expect(inRow('mod1', find.text("Couldn't update")), findsOneWidget);
      expect(t.widget<Text>(inRow('mod1', find.text("Couldn't update"))).style?.color, dark.badgeMissing.foreground);
      expect(inRow('mod1', find.text('Not enough space — 3.0 MB needed, 1.0 MB free. Nothing was changed.')),
          findsOneWidget);
      expect(inRow('mod1', find.text('Update')), findsOneWidget, reason: 'nothing was written, so it can be asked again');

      expect(inRow('mod2', find.text('Skipped · still on the 2026-08-12 file')), findsOneWidget);
      expect(inRow('mod2', find.text('Update')), findsOneWidget);

      expect(inRow('mod3', find.text('Download failed ·')), findsOneWidget);
      expect(inRow('mod3', find.text('GameBanana stopped sending the file. Nothing was changed.')), findsOneWidget);
      expect(inRow('mod3', find.text('Try again')), findsOneWidget, reason: 'a transfer failure, as the board draws it');
      expect(inRow('mod1', find.text('Try again')), findsNothing, reason: 'past the download a second one changes nothing');
    });

    testWidgets('a refused download says why, and offers Try again unless the file is gone', (t) async {
      await pumpUpdates(
        t,
        [
          failedJob(1, const DownloadHttpException('gone', statusCode: 404)),
          failedJob(2, const DownloadHttpException('slow down', statusCode: 429)),
        ],
        {'mod1': check(1), 'mod2': check(2)},
        mods: ['mod1', 'mod2'],
      );
      expect(inRow('mod1', find.text('GameBanana no longer has this file')), findsOneWidget);
      expect(inRow('mod1', find.text('Try again')), findsNothing);
      expect(inRow('mod2', find.text('Too many requests to GameBanana — wait a few minutes, then try again')), findsOneWidget);
      expect(inRow('mod2', find.text('Try again')), findsOneWidget);
    });

    testWidgets("Try again on a row tries the job again, a reinstall's included", (t) async {
      final jobs = [
        failedJob(1, const DownloadNetworkException('reset')),
        updateJob(2, state: DownloadJobState.failed, kind: UpdateKind.reinstall, error: const DownloadNetworkException('x')),
      ];
      final queue = RowActionQueue(jobs);
      await pumpUpdates(t, jobs, {'mod1': check(1), 'mod2': check(2)}, mods: ['mod1', 'mod2'], queue: queue);

      await t.tap(inRow('mod1', find.text('Try again')));
      await t.tap(inRow('mod2', find.text('Try again')));
      expect(queue.calls, ['retry 1', 'retry 2']);
    });

    testWidgets("a job that failed for one mod reads each mod's own result", (t) async {
      final partial = updateJob(
        1,
        state: DownloadJobState.failed,
        mods: [baseOf('mod1', 1), baseOf('mod2', 1), baseOf('mod3', 1)],
        error: const UpdateFailure(UpdateFailureKind.writtenPartway),
      ).copyWith(modResults: [
        UpdateModResult.written(baseOf('mod1', 1)),
        const UpdateModResult(
          UpdateMod(modId: 'mod2', layer: DownloadKey.base(1)),
          UpdateModEnd.failed,
          failure: UpdateFailure(UpdateFailureKind.writtenPartway),
        ),
        UpdateModResult.skipped(baseOf('mod3', 1), UpdateSkipReason.beingWritten),
      ]);
      await pumpUpdates(t, [partial], {'mod1': check(1), 'mod2': check(1), 'mod3': check(1)},
          mods: ['mod1', 'mod2', 'mod3']);

      expect(inRow('mod1', find.text('Updated')), findsOneWidget);
      expect(inRow('mod1', find.textContaining('Nothing was changed')), findsNothing);
      expect(inRow('mod2', find.text("Couldn't update")), findsOneWidget);
      expect(inRow('mod3', find.text('Skipped · its folder was being changed')), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Clear finished'), findsNothing,
          reason: 'a failed job is taken off the list only by Remove from the list');
    });

    testWidgets('a mod left broken shows the whole reason, and Restore', (t) async {
      final broken = (modId: 'mod1', snapshot: ModSnapshot(modName: 'mod1', modUid: 'u1', id: 's1', takenAt: aug, sizeBytes: 1, directory: Directory('/nonexistent')));
      final failure = UpdateFailure(UpdateFailureKind.writtenPartway, stop: WriteStop.blocked, broken: broken);
      final job = failedJob(1, failure).copyWith(modResults: [UpdateModResult(baseOf('mod1', 1), UpdateModEnd.failed, failure: failure)]);
      await pumpUpdates(t, [job], {'mod1': check(1)}, mods: ['mod1']);
      final reason = inRow('mod1', find.textContaining('then press Restore.'));
      expect(reason, findsOneWidget);
      expect(t.renderObject<RenderParagraph>(find.descendant(of: reason, matching: find.byType(RichText)).first).didExceedMaxLines, isFalse);
      expect(inRow('mod1', find.text('Restore')), findsOneWidget);
    });

    testWidgets('a halted job that landed reads Waiting with the reason, not as checking', (t) async {
      const halt = UpdateHalt(cause: UpdateFailure(UpdateFailureKind.snapshotFailed), bySeq: 9, modName: 'Ellen');
      await pumpUpdates(t, [updateJob(1, state: DownloadJobState.downloaded, halt: halt)], {'mod1': check(1)},
          mods: ['mod1']);
      expect(inRow('mod1', find.text('Waiting')), findsOneWidget);
      expect(inRow('mod1', find.text("something went wrong with Ellen, and it could happen here too. Press Continue in Downloads to go on.")), findsOneWidget);
      expect(inRow('mod1', find.byType(ProgressTrack)), findsNothing);
    });

    testWidgets("a skip's reason is on the row only while a verdict or another job's removed mark keeps the row",
        (t) async {
      DownloadJob settled(int seq, UpdateSkipReason reason, {String? alongWith}) =>
          updateJob(seq, state: DownloadJobState.done).copyWith(
            outcome: JobOutcome.skipped,
            skipReason: reason,
            modResults: [UpdateModResult.skipped(baseOf('mod$seq', seq), reason, alongWith: alongWith)],
          );
      // Miyabi's job wrote mod3's layer too, so its write removed mod3's mark and keeps it.
      final miyabi = updateJob(9, state: DownloadJobState.done, mods: [baseOf('Miyabi', 3), baseOf('mod3', 3)]).copyWith(
        outcome: JobOutcome.updated,
        modResults: [UpdateModResult.written(baseOf('Miyabi', 3)), UpdateModResult.written(baseOf('mod3', 3))],
        report: UpdateReport(
          applied: const [],
          outcome: const GroupWriteOutcome(settledMarks: {'Miyabi', 'mod3'}, changed: true),
          removedMarks: {'mod3': check(3)},
        ),
      );
      await pumpUpdates(
        t,
        [
          miyabi,
          settled(1, UpdateSkipReason.ignoredMeanwhile),
          settled(2, UpdateSkipReason.alreadyUpdated),
          settled(3, UpdateSkipReason.alreadyUpdated, alongWith: 'Miyabi'),
          settled(4, UpdateSkipReason.ignoredMeanwhile),
        ],
        // A restore leaves the session's verdicts as they are, so mod1 and mod2 keep theirs after one brought back a
        // sidecar that dismisses or names the picked file. mod4 was ignored from the update dialog, which took its verdict.
        {'mod1': check(1), 'mod2': check(2)},
        mods: ['mod1', 'mod2', 'mod3', 'mod4', 'Miyabi'],
      );
      expect(inRow('mod1', find.text('Skipped · ignored meanwhile')), findsOneWidget);
      expect(inRow('mod2', find.text('Skipped · already updated')), findsOneWidget);
      expect(inRow('mod3', find.text('Skipped · already updated along with Miyabi')), findsOneWidget);
      expect(find.byKey(const ValueKey('mod4')), findsNothing, reason: 'its skip is read on the Downloads panel');
    });

    testWidgets('a pick that joins a downloading job counts on the run line', (t) async {
      final container =
          await pumpUpdates(t, [downloadingJob(1)], {'mod1': check(1), 'mod2': check(1)}, mods: ['mod1', 'mod2']);
      expect(find.text('0 of 1 updated'), findsOneWidget);

      final job = container.read(downloadQueueProvider).single;
      container.read(downloadQueueProvider.notifier).enqueueUpdates([
        UpdateEnqueue(file: job.file, subject: 'mod2', task: UpdateTask(mods: [baseOf('mod2', 1)])),
      ]);
      await t.pump();
      expect(container.read(downloadQueueProvider).single.update!.mods, hasLength(2), reason: 'it joined the job');
      expect(find.text('0 of 2 updated'), findsOneWidget);
    });
  });
}
