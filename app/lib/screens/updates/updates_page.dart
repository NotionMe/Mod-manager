import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/button_working.dart';
import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/gamebanana/gb_file.dart';
import '../../models/mod_download.dart';
import '../../services/bulk_assume_current.dart';
import '../../services/download/download_job.dart';
import '../../services/download/download_queue.dart';
import '../../services/download/queue_policy.dart';
import '../../services/download/update_job.dart';
import '../../services/gamebanana/file_selection.dart';
import '../../services/installed_record.dart';
import '../../services/origin_write.dart';
import '../../services/update_apply/update_undo.dart';
import '../../services/update_apply/update_write.dart' show UpdateReport, UpdateReportOf;
import '../../services/update_check.dart';
import '../../utils/addon_providers.dart';
import '../../utils/categories.dart';
import '../../utils/member_names.dart' show modCharacterName;
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../all_mods/bulk_report.dart' show isBeingWritten, reportSkippedWhileWriting;
import '../components/character_tile.dart';
import '../components/download_queue_host.dart' show downloadQuestionsProvider;
import '../components/library_actions_host.dart';
import '../components/mod_thumb.dart';
import '../components/progress_track.dart';
import '../components/resolve/resolve_fragments.dart';
import '../components/update_count_button.dart';
import '../components/update_file_rows.dart' show YouHaveParts;
import '../components/update_finished_detail.dart';
import '../components/update_run_words.dart';
import '../components/update_undo_action.dart';
import '../components/zenith_controls.dart';
import '../dialogs/assume_current_dialog.dart';
import '../dialogs/restore_snapshot_flow.dart' show restoreBrokenAction, watchRestoreOffered;
import 'updates_coverage.dart';

/// The Library's Updates page: how much of the library the app can check, the mods with a newer file, and the ones it can't check yet with the ways to settle them (`docs/library-screen.md` §17).
class UpdatesPage extends ConsumerWidget {
  const UpdatesPage({
    super.key,
    required this.onOpenPage,
    required this.onShowUpdate,
    this.loadError,
    this.originWriter,
  });

  /// A mod's name pressed: the mod's page.
  final void Function(ModInfo mod) onOpenPage;

  /// Update pressed: the update dialog.
  final void Function(ModInfo mod) onShowUpdate;

  /// Shown in place of the page when the library didn't load, with its Retry.
  final Widget? loadError;

  /// Injected only by tests — see [OriginWriter].
  final OriginWriter? originWriter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = ZenithPalette.of(context);
    final scanned = ref.watch(libraryProvider.select((l) => l.hasValue));
    final mods = ref.watch(ordinaryModsProvider);
    final coverage = coverageFor(
      mods,
      ref.watch(modUpdateChecksProvider),
      reached: ref.watch(libraryCheckProgressProvider),
    );
    final marking = ref.watch(lastMarkingProvider);
    final cantCheck = coverage.count(CoverageKind.whichFile) +
        coverage.count(CoverageKind.baseUnknown) +
        coverage.count(CoverageKind.notTracked);

    return ColoredBox(
      color: palette.ground,
      child: loadError != null
          ? Center(child: Padding(padding: const EdgeInsets.all(28), child: loadError))
          : !scanned
          ? const Center(child: CircularProgressIndicator())
          : CustomScrollView(
              // Each section is a sliver of the scroll view itself. Inside a SliverMainAxisGroup a section below the window is placed at its bottom edge, and Tab jumps there past the rows in between.
              slivers: [
                _section(const SliverToBoxAdapter(child: _Header()), top: 24),
                if (coverage.total > 0) _section(SliverToBoxAdapter(child: _Coverage(coverage: coverage))),
                _section(
                  _NewerFiles(mods: mods, onOpenPage: onOpenPage, onShowUpdate: onShowUpdate, writer: originWriter),
                ),
                if (cantCheck > 0 || marking != null)
                  _section(
                    SliverToBoxAdapter(child: _CantCheck(coverage: coverage, count: cantCheck, writer: originWriter)),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 40)),
              ],
            ),
    );
  }

  /// One of the page's sections, [top] below the one above it, in the page's width.
  static Widget _section(Widget sliver, {double top = 28}) => SliverConstrainedCrossAxis(
        maxExtent: 1120,
        sliver: SliverPadding(padding: EdgeInsets.fromLTRB(32, top, 32, 0), sliver: sliver),
      );
}

/// The title, when the library was last checked, and the whole-library check.
class _Header extends ConsumerStatefulWidget {
  const _Header();

  @override
  ConsumerState<_Header> createState() => _HeaderState();
}

class _HeaderState extends ConsumerState<_Header> {
  /// Keeps "Last checked 2 minutes ago" true while the page is open.
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && ref.read(libraryCheckedAtProvider) != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final checking = ref.watch(libraryCheckRunningProvider);
    final canCheck = ref.watch(canCheckLibraryProvider);
    final checkedAt = ref.watch(libraryCheckedAtProvider);

    return Wrap(
      spacing: 16,
      runSpacing: 12,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: [
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Text(loc.t('navigation.updates'), style: text.headlineLarge?.copyWith(color: palette.text)),
            Text(_lastChecked(loc, checkedAt), style: text.bodyMedium?.copyWith(color: palette.text2)),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            // Working while the check it started runs; off while any other check runs.
            WorkingAction(
              onPressed: checking || !canCheck
                  ? null
                  : (work) => LibraryActionsHost.of(context).checkForUpdates(work: work),
              builder: (context, onPressed) => OutlinedButton.icon(
                onPressed: onPressed,
                icon: const WorkingIcon(Icon(Icons.sync_rounded)),
                label: Text(loc.t('library.all.check_all')),
              ),
            ),
            if (ref.watch(modsToUpdateCountProvider) > 0) const UpdateCountButton(),
          ],
        ),
      ],
    );
  }

  String _lastChecked(AppLocalizations loc, DateTime? at) {
    if (at == null) return loc.t('library.updates.not_checked');
    final minutes = DateTime.now().difference(at).inMinutes;
    if (minutes < 1) return loc.t('library.updates.checked_now');
    if (minutes < 60) return loc.plural('library.updates.checked_minutes', minutes, params: {'count': '$minutes'});
    final hours = minutes ~/ 60;
    return loc.plural('library.updates.checked_hours', hours, params: {'count': '$hours'});
  }
}

/// "N of your M mods checked for updates", over the bar and a legend.
class _Coverage extends StatelessWidget {
  const _Coverage({required this.coverage});

  final UpdatesCoverage coverage;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final small = Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text2);
    final colors = _CoverageColors.of(palette);
    String plural(String key, int count) => loc.plural(key, count, params: {'count': '$count'});

    final total = coverage.total;
    final checked = coverage.checked;
    final line = checked == 0
        ? plural('library.updates.coverage_none', total)
        : checked == total
        ? plural('library.updates.coverage_all', total)
        : loc.plural('library.updates.coverage', total, params: {'checked': '$checked', 'count': '$total'});

    final legend = <(String, CoverageKind?, String?)>[
      for (final (kind, key, tooltip) in [
        (CoverageKind.checked, 'library.updates.legend_checked', null),
        (CoverageKind.datedOnly, 'library.updates.legend_dated', null),
        (CoverageKind.unchecked, 'library.updates.legend_unchecked', null),
        (CoverageKind.whichFile, 'library.updates.legend_which', null),
        (CoverageKind.baseUnknown, 'library.updates.legend_base', loc.t('library.updates.base_tooltip')),
        (CoverageKind.notTracked, 'library.updates.legend_not_tracked', null),
      ])
        if (coverage.count(kind) > 0) (plural(key, coverage.count(kind)), kind, tooltip),
      if (coverage.local > 0) (plural('library.updates.legend_local', coverage.local), null, null),
    ];

    return Container(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
      decoration: BoxDecoration(
        color: palette.dialog,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(line, style: ZenithType.of(context).lead.copyWith(color: palette.text)),
          // The line above and the legend below say what the bar draws.
          ExcludeSemantics(
            child: SizedBox(
              height: 14,
              child: _CoverageBar(coverage: coverage, colors: colors),
            ),
          ),
          Wrap(
            spacing: 20,
            runSpacing: 6,
            children: [
              for (final (label, kind, tooltip) in legend)
                _LegendItem(label: label, kind: kind, tooltip: tooltip, colors: colors, style: small),
            ],
          ),
        ],
      ),
    );
  }
}

/// The bar's colours, worked out from the palette.
class _CoverageColors {
  const _CoverageColors({
    required this.checked,
    required this.dated,
    required this.unchecked,
    required this.which,
    required this.gap,
    required this.hatch,
  });

  factory _CoverageColors.of(ZenithPalette palette) => _CoverageColors(
        checked: palette.accent,
        dated: Color.lerp(palette.raised, palette.accent, 0.5)!,
        unchecked: palette.raised,
        which: palette.coverageWhich,
        gap: palette.dialog,
        hatch: palette.hatch,
      );

  final Color checked;
  final Color dated;

  final Color unchecked;
  final Color which;

  /// Between a base-unknown group's checked cap and its unchecked body: the section's own ground.
  final Color gap;
  final TonePair hatch;
}

/// The bar: always full, with each group's share of the library in it. The mods not checked yet are its grey part, which
/// a check turns into checked ones.
class _CoverageBar extends StatelessWidget {
  const _CoverageBar({required this.coverage, required this.colors});

  final UpdatesCoverage coverage;
  final _CoverageColors colors;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    // Its own layer, so a frame of the change repaints the bar and not the page.
    return RepaintBoundary(
      child: TweenAnimationBuilder(
        tween: _CountsTween(end: _Counts([for (final kind in CoverageKind.values) coverage.count(kind).toDouble()])),
        duration: still ? Duration.zero : const Duration(milliseconds: 350),
        curve: Curves.easeOut,
        builder: (context, counts, _) => CustomPaint(
          size: Size.infinite,
          painter: _BarPainter(counts: counts, colors: colors),
        ),
      ),
    );
  }
}

/// How many mods each [CoverageKind] has. Compared by value, so a rebuild with the same counts starts no animation.
class _Counts {
  const _Counts(this.values);

  final List<double> values;

  @override
  bool operator ==(Object other) => other is _Counts && listEquals(other.values, values);

  @override
  int get hashCode => Object.hashAll(values);
}

class _CountsTween extends Tween<_Counts> {
  _CountsTween({super.end});

  @override
  _Counts lerp(double t) => _Counts([
        for (final (i, from) in begin!.values.indexed) from + (end!.values[i] - from) * t,
      ]);
}

class _BarPainter extends CustomPainter {
  _BarPainter({required this.counts, required this.colors});

  final _Counts counts;
  final _CoverageColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(size.height / 2)));
    for (final (i, (left, width)) in coverageSpans(counts.values, size.width).indexed) {
      if (width > 0) _paintCoverage(canvas, Rect.fromLTWH(left, 0, width, size.height), CoverageKind.values[i], colors);
    }
  }

  @override
  bool shouldRepaint(_BarPainter old) => old.counts != counts || old.colors != colors;
}

/// A legend line's swatch, drawn as its group is in the bar.
class _SwatchPainter extends CustomPainter {
  _SwatchPainter({required this.kind, required this.colors});

  final CoverageKind kind;
  final _CoverageColors colors;

  @override
  void paint(Canvas canvas, Size size) => _paintCoverage(canvas, Offset.zero & size, kind, colors);

  @override
  bool shouldRepaint(_SwatchPainter old) => old.kind != kind || old.colors != colors;
}

void _paintCoverage(Canvas canvas, Rect rect, CoverageKind kind, _CoverageColors colors) {
  canvas.save();
  canvas.clipRRect(RRect.fromRectAndRadius(rect, const Radius.circular(3)));
  void fill(Color color, [double from = 0, double to = 1]) => canvas.drawRect(
        Rect.fromLTRB(rect.left, rect.height * from, rect.right, rect.height * to),
        Paint()..color = color,
      );
  switch (kind) {
    case CoverageKind.checked:
      fill(colors.checked);
    case CoverageKind.datedOnly:
      fill(colors.dated);
    case CoverageKind.unchecked:
      fill(colors.unchecked);
    case CoverageKind.whichFile:
      fill(colors.which);
    case CoverageKind.baseUnknown:
      // A thin checked cap for the patch, a gap, and the unnamed base under it.
      fill(colors.checked, 0, 0.26);
      fill(colors.gap, 0.26, 0.38);
      fill(colors.which, 0.38);
    case CoverageKind.notTracked:
      // 4px stripes 8px apart at 45°.
      fill(colors.hatch.background);
      final stripe = Paint()
        ..color = colors.hatch.foreground
        ..strokeWidth = 4;
      for (var x = rect.left - rect.height; x < rect.right; x += 8 * math.sqrt2) {
        canvas.drawLine(Offset(x, rect.height), Offset(x + rect.height, 0), stripe);
      }
  }
  canvas.restore();
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({
    required this.label,
    required this.kind,
    required this.tooltip,
    required this.colors,
    required this.style,
  });

  final String label;

  /// Null for the Local mods, which are in no group and so have no swatch.
  final CoverageKind? kind;
  final String? tooltip;
  final _CoverageColors colors;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final kind = this.kind;
    final item = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        if (kind != null)
          SizedBox(
            width: 9,
            height: kind == CoverageKind.baseUnknown ? 12 : 9,
            child: CustomPaint(painter: _SwatchPainter(kind: kind, colors: colors)),
          ),
        Text(label, style: style),
      ],
    );
    return tooltip == null ? item : Tooltip(message: tooltip, child: item);
  }
}

/// Every mod with an update to show: the file the user has, and the newer one. A mod in an update run keeps its row until the run's finished rows are cleared,
/// a written one with the verdict its write removed, so the row does not leave the moment it reads Updated (`docs/update-runs.md` §9).
///
/// A sliver, so only the rows near the screen are built: a large library can have hundreds.
class _NewerFiles extends ConsumerWidget {
  const _NewerFiles({required this.mods, required this.onOpenPage, required this.onShowUpdate, required this.writer});

  final List<ModInfo> mods;
  final void Function(ModInfo mod) onOpenPage;
  final void Function(ModInfo mod) onShowUpdate;
  final OriginWriter? writer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final checks = ref.watch(modUpdateChecksProvider);
    final checkedAt = ref.watch(libraryCheckedAtProvider);
    // Which update jobs there are, where each stands and how many mods each holds (a pick can join a job), so a progress tick does not rebuild the list; each row watches its own job.
    ref.watch(downloadQueueProvider.select(
      (jobs) => [
        for (final j in jobs)
          if (j.isUpdate) '${j.seq}:${j.state.name}:${j.outcome?.name}:${j.update!.mods.length}',
      ].join(','),
    ));
    final run = [for (final job in ref.read(downloadQueueProvider)) if (job.isUpdate) job];

    final shown = {...checks};
    for (final job in run) {
      if (job.updateReport case UpdateReport(:final removedMarks)) {
        for (final MapEntry(key: id, value: check) in removedMarks.entries) {
          if (shown[id]?.hasUpdate != true) shown[id] = check;
        }
      }
    }
    final rows = newerFilesOf(mods, shown);
    final frame = BoxDecoration(
      color: palette.dialog,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: palette.outline),
    );

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              spacing: 10,
              children: [
                Text(loc.t('library.updates.newer_files'), style: text.titleMedium?.copyWith(color: palette.text)),
                if (rows.isNotEmpty)
                  Text(
                    '${rows.length}',
                    style: ZenithType.of(context).mono.copyWith(color: palette.badgeUpdate.foreground),
                  ),
                const Spacer(),
                if ([for (final job in run) if (!job.isReinstall) job] case final updates when updates.isNotEmpty)
                  _RunLine(run: updates),
              ],
            ),
          ),
        ),
        if (rows.isEmpty)
          SliverToBoxAdapter(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
              decoration: frame,
              child: Text(
                loc.t(checkedAt == null ? 'library.updates.none_yet' : 'library.updates.none_found'),
                style: text.bodyMedium?.copyWith(color: palette.text2),
              ),
            ),
          )
        else
          DecoratedSliver(
            decoration: frame,
            sliver: SliverList.builder(
              itemCount: rows.length,
              findChildIndexCallback: (key) {
                final index = rows.indexWhere((row) => ValueKey(row.$1.id) == key);
                return index < 0 ? null : index;
              },
              itemBuilder: (context, i) {
                final (mod, check) = rows[i];
                return _NewerFileRow(
                  key: ValueKey(mod.id),
                  mod: mod,
                  check: check,
                  last: i == rows.length - 1,
                  onOpenPage: onOpenPage,
                  onShowUpdate: onShowUpdate,
                  writer: writer,
                );
              },
            ),
          ),
      ],
    );
  }
}

class _NewerFileRow extends ConsumerWidget {
  const _NewerFileRow({
    super.key,
    required this.mod,
    required this.check,
    required this.last,
    required this.onOpenPage,
    required this.onShowUpdate,
    required this.writer,
  });

  final ModInfo mod;

  /// The verdict the row shows: the session's, or the one a run's write removed.
  final UpdateCheck check;
  final bool last;
  final void Function(ModInfo mod) onOpenPage;
  final void Function(ModInfo mod) onShowUpdate;
  final OriginWriter? writer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final writing = ref.watch(modWritesInProgressProvider).contains(mod.id);
    final run = ref.watch(updateJobOfModProvider(mod.id));
    // Update and Ignore give way to the run's status while the mod is in it,
    // and come back beside an ended job's status, or this mod's skip in a job still going, while the mod still has a newer file: a skip or a failure writes nothing.
    final hasUpdate = ref.watch(modUpdateChecksProvider.select((checks) => checks[mod.id]?.hasUpdate ?? false));
    final offerUpdate = run == null || ((run.job.isTerminal || run.result != null) && hasUpdate);
    final ignorable = check.subjectModId != null && check.dismissableUpTo != null;
    final author = modAuthor(mod, installedRecord(mod, ref.watch(knownModPagesProvider)).page);
    final character = modCharacterName(mod, loc);

    final name = Row(
      spacing: 12,
      children: [
        ModThumb(mod: mod, width: 56, height: 36),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ZenithLink(
                mod.name,
                onTap: () => onOpenPage(mod),
                style: text.bodyMedium?.copyWith(color: palette.text, fontWeight: FontWeight.w600),
              ),
              Text(
                [character, ?author].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall?.copyWith(color: palette.text3),
              ),
            ],
          ),
        ),
      ],
    );
    final files = Row(
      spacing: 16,
      children: [
        Expanded(child: _youHave(context, check)),
        Icon(Icons.arrow_forward_rounded, size: 20, color: palette.amber),
        Expanded(child: _newer(context, check)),
      ],
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 12,
      children: [
        if (run != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: _RunStatus(mod: mod, run: run, heldFileDate: check.installedFile?.dateAdded),
          ),
        if (offerUpdate)
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              TextButton(
                style: smallButtonStyle(context),
                onPressed: writing || !ignorable ? null : () => unawaited(_ignore(context, check)),
                child: Text(loc.t('library.updates.ignore')),
              ),
              OutlinedButton(
                style: smallButtonStyle(context),
                onPressed: writing ? null : () => onShowUpdate(mod),
                child: Text(loc.t('library.updates.update')),
              ),
            ],
          ),
      ],
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: palette.rowDivider)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => constraints.maxWidth >= 760
            ? Row(
                spacing: 16,
                children: [
                  Expanded(flex: 13, child: name),
                  Expanded(flex: 21, child: files),
                  actions,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  Row(spacing: 16, children: [Expanded(child: name), actions]),
                  files,
                ],
              ),
      ),
    );
  }

  Widget _youHave(BuildContext context, UpdateCheck check) {
    final loc = context.loc;
    final installed = check.installedFile;
    final compared = check.comparedAgainst;
    final byDate = check.comparedByDate;
    // A file taken off its page is named by what the layer kept of it, by the update dialogs' rule.
    final subject = check.subject;
    if (YouHaveParts.recordedFile(loc, check, subject == null ? null : mod.origin?.downloadOf(subject)) case final kept?) {
      return _FileColumn(
        label: loc.t('library.updates.you_have'),
        file: kept.name,
        plain: null,
        detail: [?kept.note, ?kept.uploaded].join(' · '),
      );
    }
    return _FileColumn(
      label: loc.t('library.updates.you_have'),
      file: installed == null ? null : fileDisplayName(installed),
      plain: installed != null ? null : loc.t(byDate ? 'library.updates.marked_current' : 'library.updates.file_gone'),
      detail: installed?.dateAdded != null
          ? loc.t('library.updates.uploaded', params: {'date': formatResolveDate(installed!.dateAdded!)})
          : byDate
          ? loc.t('library.updates.newest_on', params: {'date': formatResolveDate(compared!)})
          : null,
    );
  }

  Widget _newer(BuildContext context, UpdateCheck check) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final GbFile? file = check.candidate ?? (check.newerFiles.length == 1 ? check.newerFiles.single : null);
    final label = file?.description?.trim();
    final heading = loc.t(
      check.outcome == UpdateOutcome.updateAvailable ? 'library.updates.newer' : 'library.updates.maybe_newer',
    );
    // No file to name: the installed file was taken down and every file left shipped with it.
    if (file == null && check.newerFiles.isEmpty) {
      return _FileColumn(
        label: heading,
        labelColor: palette.badgeUpdate.foreground,
        file: null,
        plain: loc.t('library.updates.page_changed'),
        detail: null,
      );
    }
    DateTime? newest;
    for (final candidate in check.newerFiles) {
      final date = candidate.dateAdded;
      if (date != null && (newest == null || date.isAfter(newest))) newest = date;
    }
    return _FileColumn(
      label: heading,
      labelColor: palette.badgeUpdate.foreground,
      file: file == null ? null : fileDisplayName(file),
      fileColor: palette.text,
      plain: file != null
          ? null
          : loc.plural('library.updates.newer_count', check.newerFiles.length,
              params: {'count': '${check.newerFiles.length}'}),
      detail: [
        if ((file?.dateAdded ?? newest) case final date?)
          loc.t('library.updates.uploaded', params: {'date': formatResolveDate(date)}),
        if (label != null && label.isNotEmpty) loc.t('library.updates.variant', params: {'label': label}),
      ].join(' · '),
    );
  }

  /// Ignores this update, as the update dialog's Ignore does. The row leaves the list, so only a failure is said.
  Future<void> _ignore(BuildContext context, UpdateCheck check) async {
    final loc = context.loc;
    final notify = context.notify;
    final container = ProviderScope.containerOf(context, listen: false);
    final dismissed = await ignoreUpdate(container, mod: mod, check: check, writer: writer);
    if (dismissed.isNotEmpty) return;
    notify.error(
      loc.t('mods.update.dismiss_failed_title'),
      body: loc.t('mods.update.dismiss_failed', params: {'mod': mod.name}),
      characterId: mod.characterId,
    );
  }
}

/// Where a mod is in an update run, in the row's status cell (`docs/update-runs.md` §2, §5, §8): a mini bar and the phase,
/// Answer beside a question, and an ended job's outcome with its reason or the write's detail under it, and Undo while the rule offers it.
class _RunStatus extends ConsumerWidget {
  const _RunStatus({required this.mod, required this.run, required this.heldFileDate});

  final ModInfo mod;
  final ModUpdateState run;

  /// The upload date of the file the mod holds, for a skip the user chose.
  final DateTime? heldFileDate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final job = run.job;
    final result = run.result;
    final phase = updatePhaseOf(job, mod.id);
    // The mod's own result, once there is one: a job that failed for another mod may have written or skipped this one.
    // A transfer fails the whole job before any mod has a result.
    final failed = phase == null &&
        (result == null
            ? job.state == DownloadJobState.failed
            : result.end == UpdateModEnd.failed || result.end == UpdateModEnd.refused);
    // Read only for a mod whose write Undo could take back; the rule is the one the panel reads (`updateUndoProvider`).
    final wrote = phase == null && result != null && result.hasWrite;
    final undoOffered = wrote && ref.watch(updateUndoProvider((seq: job.seq, modId: mod.id))) == null;
    // Selected, so a tick of another download does not rebuild the row (`offersTryAgain`, the panel's rule).
    final tryAgain = failed &&
        result == null &&
        ref.watch(downloadQueueProvider.select((jobs) => offersTryAgain(job, jobs)));
    final facts = phase == null ? UpdateFinishedFacts.of(job, mod.id) : null;

    final bar = updateRowBar(job, phase);
    Widget? link;
    Widget? detail;
    String? reason;
    final (String label, Color color) = switch (phase) {
      UpdateAsking() => (updatePhaseLabel(loc, job, phase), palette.badgeInfo.foreground),
      UpdateStopped() => (updatePhaseLabel(loc, job, phase), palette.text2),
      UpdateInLine() => (updatePhaseLabel(loc, job, phase), palette.text3),
      final UpdatePhase working => (updatePhaseLabel(loc, job, working), palette.text),
      null when result?.undone ?? false => (loc.t('downloads.update.undone'), palette.text2),
      null when result?.undoProblem != null => (loc.t('downloads.update.undo_failed'), palette.badgeMissing.foreground),
      null when result == null && failedInTransfer(job) => (
          loc.t('library.updates.status.download_failed'),
          palette.badgeMissing.foreground,
        ),
      null when failed => (updateFailedLabel(loc, job), palette.badgeMissing.foreground),
      null when result?.end == UpdateModEnd.skipped || job.outcome == JobOutcome.skipped => (
          updateSkipText(
            loc,
            result?.skipReason ?? job.skipReason,
            stillOn: heldFileDate,
            result: result,
            nameOf: (id) => _modName(ref, id),
          ),
          palette.text2,
        ),
      null when result?.patchAdded ?? false => (loc.t('downloads.update.patch_added'), palette.accent),
      null => switch (job.outcome) {
          JobOutcome.patchAdded => (loc.t('downloads.update.patch_added'), palette.accent),
          JobOutcome.reinstalled => (loc.t('downloads.reinstalled_undated'), palette.accent),
          JobOutcome.undone => (loc.t('downloads.update.undone'), palette.text2),
          _ => (loc.t('downloads.updated_undated'), palette.accent),
        },
    };

    switch (phase) {
      case UpdateAsking():
        link = ZenithLink(
          loc.t('library.updates.status.answer'),
          onTap: () => unawaited(ref.read(downloadQuestionsProvider).answer(job.seq)),
          style: text.bodySmall?.copyWith(fontWeight: FontWeight.w600, color: palette.accent),
        );
      case UpdateStopped(:final halt):
        reason = updateHeldReason(loc, halt);
      case null when result?.undone ?? false:
        reason = updateUndoneText(loc, job, result!, heldFileDate: facts!.heldFileDate, nameOf: (id) => _modName(ref, id));
      case null when failed:
        reason = updateFailureText(loc, result?.failure ?? job.error, keptIn: job.archive?.parent.path);
        if (tryAgain) {
          link = ZenithLink(
            loc.t('downloads.retry'),
            onTap: () => ref.read(downloadQueueProvider.notifier).retry(job.seq),
            style: text.bodySmall?.copyWith(fontWeight: FontWeight.w600, color: palette.accent),
          );
        }
      case null when wrote:
        // A press that did nothing keeps what the write did on the row, under why.
        if (result.undoProblem case final problem?) reason = updateUndoProblemText(loc, problem);
        final ownUpdate = result.end == UpdateModEnd.written && !result.patchAdded;
        detail = UpdateFinishedDetail(
          facts: facts!,
          modName: _modName(ref, facts.folderId ?? mod.id),
          lead: ownUpdate ? updateSnapshotText(loc, facts.heldFileDate) : null,
          alignEnd: true,
        );
      default:
    }
    final broken = failed ? result?.failure?.broken : null;
    if (watchRestoreOffered(ref, broken)) {
      link = ZenithLink(
        loc.t('mods.backups.restore'),
        onTap: () => restoreBrokenAction(ProviderScope.containerOf(context, listen: false), loc, context.notify, broken)
            ?.onPressed(),
        style: text.bodySmall?.copyWith(fontWeight: FontWeight.w600, color: palette.accent),
      );
    }
    // The board's quiet Undo beside the outcome, on the row of a mod whose write the rule still lets it take back.
    if (undoOffered) {
      link = ZenithLink(
        loc.t('downloads.update.undo'),
        onTap: () => unawaited(undoUpdate(ProviderScope.containerOf(context, listen: false), job.seq, mod.id)),
        style: text.bodySmall?.copyWith(fontWeight: FontWeight.w500, color: palette.text2),
      );
    }

    final style = text.bodySmall?.copyWith(fontWeight: FontWeight.w600, color: color);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: 2,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            if (bar != null) SizedBox(width: 90, child: ProgressTrack(value: bar.share, height: 4)),
            Flexible(
              child: Text(
                link == null ? label : '$label ·',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
            ?link,
          ],
        ),
        if (reason != null)
          Text(
            reason,
            textAlign: TextAlign.end,
            style: text.bodySmall?.copyWith(color: palette.text3),
          ),
        ?detail,
      ],
    );
  }
}

/// The library's name for the folder [modId], or the id when it is no longer there.
String _modName(WidgetRef ref, String modId) =>
    ref.read(modsProvider).where((mod) => mod.id == modId).firstOrNull?.name ?? modId;

/// Over the list while the run holds update jobs: how many of their mods are updated, an undone one not counted,
/// and Clear finished once one has ended without failing, which takes those jobs off this page and the Downloads panel.
/// A failed job stays until Remove from the list in the panel, as it does there.
/// A reinstall is neither counted nor cleared here: it updates nothing, and the panel lists and clears it.
class _RunLine extends ConsumerWidget {
  const _RunLine({required this.run});

  /// The run's update jobs, its reinstalls left out.
  final List<DownloadJob> run;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final total = run.fold(0, (sum, job) => sum + job.update!.mods.length);
    final updated = run.fold(
      0,
      (sum, job) => sum + job.modResults.where((result) => result.end == UpdateModEnd.written && !result.undone).length,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      spacing: 8,
      children: [
        Text(
          loc.plural('library.updates.run_line', total, params: {'done': '$updated', 'count': '$total'}),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text2),
        ),
        if (run.any(clearedByClearFinished))
          TextButton(
            style: smallButtonStyle(context),
            onPressed: () => ref.read(downloadQueueProvider.notifier).clearFinished(updatesOnly: true),
            child: Text(loc.t('downloads.clear_finished')),
          ),
      ],
    );
  }
}

/// A caps label over a file name in mono, or over [plain] text when there is no file to name, and a detail line.
class _FileColumn extends StatelessWidget {
  const _FileColumn({
    required this.label,
    this.labelColor,
    required this.file,
    this.fileColor,
    required this.plain,
    required this.detail,
  });

  final String label;
  final Color? labelColor;
  final String? file;
  final Color? fileColor;
  final String? plain;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final type = ZenithType.of(context);
    final file = this.file;
    final detail = this.detail;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label.toUpperCase(), style: type.caps.copyWith(color: labelColor ?? palette.text3)),
        if (file != null)
          Tooltip(
            message: file,
            child: Text(
              file,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: type.mono.copyWith(color: fileColor ?? palette.text2),
            ),
          )
        else
          Text(plain ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodySmall?.copyWith(color: palette.text2)),
        if (detail != null && detail.isNotEmpty)
          Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodySmall?.copyWith(color: palette.text3)),
      ],
    );
  }
}

/// The mods the app can't check yet, and the ways to settle them. Folds away for the session.
class _CantCheck extends ConsumerWidget {
  const _CantCheck({required this.coverage, required this.count, required this.writer});

  final UpdatesCoverage coverage;
  final int count;
  final OriginWriter? writer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final hidden = ref.watch(updatesCantCheckHiddenProvider);
    final marking = ref.watch(lastMarkingProvider);
    final which = coverage.of(CoverageKind.whichFile);
    final untracked = coverage.of(CoverageKind.notTracked);
    final baseUnknown = coverage.of(CoverageKind.baseUnknown);

    final left = [
      if (marking != null) _MarkedCard(marking: marking, writer: writer),
      if (which.isNotEmpty) _WhichFileCard(mods: which, writer: writer),
    ];
    final right = untracked.isEmpty && baseUnknown.isEmpty
        ? null
        : _OriginCard(untracked: untracked, baseUnknown: baseUnknown);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        Row(
          spacing: 10,
          children: [
            Text(loc.t('library.all.cant_check'), style: text.titleMedium?.copyWith(color: palette.text)),
            if (count > 0)
              Text('$count', style: ZenithType.of(context).mono.copyWith(color: palette.badgeInfo.foreground)),
            if (hidden) Text('· ${loc.t('library.updates.hidden')}', style: text.bodySmall?.copyWith(color: palette.text3)),
            const Spacer(),
            TextButton.icon(
              style: smallButtonStyle(context),
              onPressed: () => ref.read(updatesCantCheckHiddenProvider.notifier).state = !hidden,
              iconAlignment: IconAlignment.end,
              icon: AnimatedRotation(
                turns: hidden ? -0.25 : 0,
                duration: const Duration(milliseconds: 150),
                child: const Icon(Icons.expand_more_rounded),
              ),
              label: Text(loc.t(hidden ? 'library.updates.show' : 'library.updates.hide')),
            ),
          ],
        ),
        if (!hidden) ...[
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Text(loc.t('library.updates.cant_intro'), style: text.bodyMedium?.copyWith(color: palette.text2)),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final leftColumn = left.isEmpty
                  ? null
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: left);
              if (leftColumn != null && right != null && constraints.maxWidth >= 760) {
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 14,
                    children: [
                      Expanded(flex: 3, child: leftColumn),
                      Expanded(flex: 2, child: right),
                    ],
                  ),
                );
              }
              return ConstrainedBox(
                constraints: BoxConstraints(maxWidth: leftColumn != null && right != null ? double.infinity : 640),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 14,
                  children: [?leftColumn, ?right],
                ),
              );
            },
          ),
        ],
      ],
    );
  }
}

/// A card of the Can't be checked section: an icon beside a title and a line, then [children].
class _Card extends StatelessWidget {
  const _Card({
    required this.tone,
    required this.icon,
    required this.title,
    this.badge,
    this.body,
    required this.children,
    this.decoration,
  });

  final TonePair tone;
  final IconData icon;
  final String title;
  final Widget? badge;
  final String? body;
  final List<Widget> children;
  final BoxDecoration? decoration;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final body = this.body;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: decoration ??
          BoxDecoration(
            color: palette.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: palette.outline),
          ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 14,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: tone.background,
                  borderRadius: BorderRadius.circular(9),
                  border: tone.border == null ? null : Border.all(color: tone.border!),
                ),
                child: Icon(icon, size: 16, color: tone.foreground),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(title, style: text.titleSmall?.copyWith(color: palette.text)),
                        ?badge,
                      ],
                    ),
                    if (body != null) Text(body, style: text.bodyMedium?.copyWith(color: palette.textProse)),
                  ],
                ),
              ),
            ],
          ),
          ...children,
        ],
      ),
    );
  }
}

/// "Lab Coat, Office Attire, Track Suit and 27 more".
String _namesLine(AppLocalizations loc, List<ModInfo> mods) {
  final names = mods.take(3).map((m) => m.name).join(', ');
  final more = mods.length - 3;
  return more <= 0 ? names : loc.plural('library.updates.names_more', more, params: {'names': names, 'count': '$more'});
}

/// The names line with its "See them" link, which opens All mods on Can't be checked.
class _NamesWithLink extends ConsumerWidget {
  const _NamesWithLink({required this.mods});

  final List<ModInfo> mods;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final style = Theme.of(context).textTheme.bodySmall;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('${_namesLine(loc, mods)} · ', style: style?.copyWith(color: palette.text2)),
        ZenithLink(
          loc.t('library.updates.see_them'),
          onTap: () => openAllModsFiltered(ref, AllModsFilter.needsAttention),
          style: style?.copyWith(color: palette.link),
        ),
      ],
    );
  }
}

/// The mods whose page is known and whose file isn't: mark them all as current, or pick each file.
class _WhichFileCard extends ConsumerWidget {
  const _WhichFileCard({required this.mods, required this.writer});

  final List<ModInfo> mods;
  final OriginWriter? writer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final checking = ref.watch(libraryCheckRunningProvider);
    final plan = planBulkAssumeCurrent(mods);
    final characters = <String>{for (final mod in mods) libraryGroupOf(mod.characterId)}.take(5).toList();

    return _Card(
      tone: palette.badgeInfo,
      icon: Icons.contact_support_outlined,
      title: loc.plural('library.all.mods', mods.length, params: {'count': '${mods.length}'}),
      badge: ZenithBadge(label: loc.t('library.card.file_unknown'), tone: palette.badgeInfo),
      body: loc.t('library.updates.which_line'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.badgeInfo.border ?? palette.outline),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [palette.infoWash, palette.card],
          stops: const [0, 0.7],
        ),
      ),
      children: [
        Row(
          spacing: 10,
          children: [
            _PortraitStack(groupIds: characters),
            Expanded(child: _NamesWithLink(mods: mods)),
          ],
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: palette.ground,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: palette.divider),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text(
                loc.t('library.updates.mark_all_title'),
                style: text.bodyMedium?.copyWith(color: palette.text, fontWeight: FontWeight.w600),
              ),
              Text(loc.t('library.updates.mark_all_line'), style: text.bodySmall?.copyWith(color: palette.text2)),
            ],
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: plan.hasWork ? () => unawaited(_markAll(context, plan)) : null,
              icon: const Icon(Icons.event_available_outlined),
              label: Text(loc.t('library.updates.mark_all')),
            ),
            TextButton(
              onPressed: checking ? null : () => unawaited(LibraryActionsHost.of(context).sortOutTracking()),
              child: Text(loc.t('library.updates.one_by_one')),
            ),
          ],
        ),
      ],
    );
  }

  /// Marks the mods asking "Which file?" as current, after the confirmation that lists each one, and keeps what each base was for Undo.
  /// Reads the app's container, so leaving the page mid-run still records, reports and rescans.
  Future<void> _markAll(BuildContext context, BulkAssumeCurrentPlan plan) async {
    final loc = context.loc;
    final notify = context.notify;
    final container = ProviderScope.containerOf(context, listen: false);
    final write = writer ?? originWriterFor(container.read(modManagerServiceProvider.future));
    final writing = <ModInfo>[];
    final marked = <MarkedAsCurrent>[];
    final outcome = await confirmAndApplyAssumeCurrent(
      context,
      plan,
      // The dialog's transform is `bulkAssumeCurrent`; the recorded one writes the same and says what it replaced.
      writer: (modId, _) async {
        final mod = plan.eligible.firstWhere((m) => m.id == modId);
        if (isBeingWritten(container, mod)) {
          writing.add(mod);
          return OriginWriteResult.declined;
        }
        ModDownload? before;
        DateTime? baseline;
        final result = await whileWritingMod(
          container,
          modId,
          () => write(
            modId,
            (current) => bulkAssumeCurrentRecorded(current, (base, date) {
              before = base;
              baseline = date;
            }),
          ),
        );
        if (result.ok && before != null) marked.add(MarkedAsCurrent(modId: modId, before: before!, baseline: baseline));
        return result;
      },
    );
    if (outcome == null) return;
    final shown = BulkAssumeCurrentOutcome(
      written: outcome.written,
      skipped: outcome.skipped - writing.length,
      failed: outcome.failed,
    );
    reportSkippedWhileWriting(loc, notify, writing);
    // What was written shows as the marked card, so only a failure or a run that wrote nothing is said.
    if (shown.failed > 0 || (shown.written == 0 && shown.skipped > 0)) {
      showAssumeCurrentOutcome(loc, notify, shown, into: outcome.card);
    } else {
      outcome.card?.dismiss();
    }
    await container.read(libraryProvider.notifier).rescan();
    // After the rescan, so Check them now on the card checks the mods as marked.
    if (marked.isNotEmpty) container.read(lastMarkingProvider.notifier).state = marked;
  }
}

/// After "Mark all as current": how many were marked, a check of just those, and Undo.
class _MarkedCard extends ConsumerStatefulWidget {
  const _MarkedCard({required this.marking, required this.writer});

  final List<MarkedAsCurrent> marking;
  final OriginWriter? writer;

  @override
  ConsumerState<_MarkedCard> createState() => _MarkedCardState();
}

class _MarkedCardState extends ConsumerState<_MarkedCard> {
  bool _undoing = false;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final checking = ref.watch(libraryCheckRunningProvider);
    final count = widget.marking.length;
    final ids = {for (final m in widget.marking) m.modId};
    final mods = [for (final mod in ref.watch(modsProvider)) if (ids.contains(mod.id)) mod];

    final card = _Card(
      tone: TonePair(Color.lerp(palette.card, palette.accent, 0.16)!, palette.accent,
          Color.lerp(palette.card, palette.accent, 0.4)),
      icon: Icons.check_rounded,
      title: loc.plural('library.updates.marked_title', count, params: {'count': '$count'}),
      badge: ZenithBadge(label: loc.t('library.card.dated'), tone: palette.badgeNeutral),
      body: loc.t('library.updates.marked_line'),
      decoration: BoxDecoration(
        color: Color.lerp(palette.card, palette.accent, 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Color.lerp(palette.outline, palette.accent, 0.4)!),
      ),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            WorkingAction(
              onPressed: checking || _undoing || mods.isEmpty
                  ? null
                  : (work) => LibraryActionsHost.of(context).checkMods(mods, work: work),
              builder: (context, onPressed) => FilledButton.icon(
                onPressed: onPressed,
                icon: const WorkingIcon(Icon(Icons.sync_rounded)),
                label: Text(loc.t('library.updates.check_them')),
              ),
            ),
            TextButton(
              onPressed: _undoing ? null : () => unawaited(_undo()),
              child: Text(loc.t('library.updates.undo')),
            ),
          ],
        ),
      ],
    );
    return Semantics(liveRegion: true, container: true, child: card);
  }

  /// Puts back each marked mod's tracking from before the marking. A mod answered another way since is left as it is.
  /// The session's verdict by date on the ones put back is dropped, since they no longer have the date; one about a patch in the same folder stays.
  ///
  /// A mod whose folder is being written is skipped and named, as the bulk actions do.
  /// It and any whose write fails stay in the marking, so Undo can be pressed again for them. One whose folder is gone is named and let go.
  Future<void> _undo() async {
    final loc = context.loc;
    final notify = context.notify;
    final container = ProviderScope.containerOf(context, listen: false);
    final write = widget.writer ?? originWriterFor(container.read(modManagerServiceProvider.future));
    final mods = {for (final mod in container.read(modsProvider)) mod.id: mod};
    setState(() => _undoing = true);
    final undone = <MarkedAsCurrent>[];
    final kept = <MarkedAsCurrent>[];
    final failed = <String>[];
    final missing = <String>[];
    final skipped = <ModInfo>[];
    for (final marked in widget.marking) {
      final mod = mods[marked.modId];
      if (mod != null && isBeingWritten(container, mod)) {
        skipped.add(mod);
        kept.add(marked);
        continue;
      }
      final result = await whileWritingMod(
        container,
        marked.modId,
        () => write(marked.modId, (origin) => undoAssumeCurrent(origin, marked)),
      );
      switch (result) {
        case OriginWriteResult.written:
          undone.add(marked);
        case OriginWriteResult.writeFailed:
          failed.add(mod?.name ?? marked.modId);
          kept.add(marked);
        // Named but not kept: a folder renamed or removed since the marking can't be found under this name again.
        case OriginWriteResult.folderMissing:
          missing.add(mod?.name ?? marked.modId);
        case OriginWriteResult.declined:
          break;
      }
    }
    if (failed.isNotEmpty || missing.isNotEmpty) {
      final count = failed.length + missing.length;
      // A warning when some were put back, an error when none were.
      notify.show(
        undone.isEmpty ? NotificationKind.error : NotificationKind.warning,
        loc.plural('library.updates.undo_failed_title', count, params: {'count': '$count'}),
        body: [
          if (failed.isNotEmpty) loc.t('library.updates.undo_failed_write', params: {'names': failed.join(', ')}),
          if (missing.isNotEmpty) loc.t('library.updates.undo_failed_gone', params: {'names': missing.join(', ')}),
        ].join(' '),
      );
    }
    reportSkippedWhileWriting(loc, notify, skipped);
    await container.read(libraryProvider.notifier).rescan();
    // After the rescan, so the bar and the cards never show a mod as both put back and still marked.
    final checks = container.read(modUpdateChecksProvider.notifier);
    final next = {...checks.state};
    for (final marked in undone) {
      final check = next[marked.modId];
      if (check == null) continue;
      if (forgetBaseVerdict(check) case final folder?) {
        next[marked.modId] = folder;
      } else {
        next.remove(marked.modId);
      }
    }
    checks.state = next;
    container.read(lastMarkingProvider.notifier).state = kept.isEmpty ? null : kept;
    if (mounted) setState(() => _undoing = false);
  }
}

/// The mods with no page on record, and the patches over a base nobody named. Both are settled in the tracking screen.
class _OriginCard extends ConsumerWidget {
  const _OriginCard({required this.untracked, required this.baseUnknown});

  final List<ModInfo> untracked;
  final List<ModInfo> baseUnknown;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final checking = ref.watch(libraryCheckRunningProvider);
    final strong = text.bodyMedium?.copyWith(color: palette.text, fontWeight: FontWeight.w600);

    Widget entry({required String title, required Widget badge, required Widget line, required bool divided}) =>
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            border: divided ? Border(bottom: BorderSide(color: palette.divider)) : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Row(spacing: 8, children: [Text(title, style: strong), badge]),
              line,
            ],
          ),
        );

    return _Card(
      tone: palette.badgeNeutral,
      icon: Icons.link_off_rounded,
      title: loc.t('library.updates.origin_title'),
      children: [
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: palette.divider),
          ),
          child: Column(
            children: [
              if (untracked.isNotEmpty)
                entry(
                  title: loc.plural('library.all.mods', untracked.length, params: {'count': '${untracked.length}'}),
                  badge: ZenithBadge(label: loc.t('library.card.not_tracked'), tone: palette.badgeNeutral),
                  line: _NamesWithLink(mods: untracked),
                  divided: baseUnknown.isNotEmpty,
                ),
              if (baseUnknown.isNotEmpty)
                entry(
                  title: loc.plural('library.updates.patches', baseUnknown.length,
                      params: {'count': '${baseUnknown.length}'}),
                  badge: ZenithBadge(label: loc.t('library.card.base_unknown'), tone: palette.badgeInfo),
                  line: Text(
                    loc.plural('library.updates.base_line', baseUnknown.length,
                        params: {'count': '${baseUnknown.length}'}),
                    style: text.bodySmall?.copyWith(color: palette.text2),
                  ),
                  divided: false,
                ),
            ],
          ),
        ),
        Text(loc.t('library.updates.origin_footer'), style: text.bodySmall?.copyWith(color: palette.text2)),
        OutlinedButton(
          onPressed: checking ? null : () => unawaited(LibraryActionsHost.of(context).sortOutTracking()),
          child: Text(loc.t('library.updates.sort_out')),
        ),
      ],
    );
  }
}

/// Up to five portraits, each overlapping the one before.
class _PortraitStack extends StatelessWidget {
  const _PortraitStack({required this.groupIds});

  final List<String> groupIds;

  static const double _size = 28;
  static const double _step = 20;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    if (groupIds.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      width: _size + _step * (groupIds.length - 1),
      height: _size,
      child: Stack(
        children: [
          for (final (i, id) in groupIds.indexed)
            Positioned(
              left: i * _step,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: palette.card, width: 2),
                ),
                child: CharacterTile(groupId: id, size: _size - 4, radius: 6),
              ),
            ),
        ],
      ),
    );
  }
}
