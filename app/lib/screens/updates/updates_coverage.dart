import 'dart:math' as math;

import '../../models/character_info.dart';
import '../../models/origin_enums.dart';
import '../../services/origin_status.dart';
import '../../services/update_check.dart';
import '../all_mods/all_mods_rows.dart';

export '../../services/newer_files.dart' show newerFilesOf;

/// What the Updates page's coverage bar says about one mod, in the bar's order.
enum CoverageKind {
  /// Checked this session against its known file, or one worked out and accepted in the tracking screen.
  checked,

  /// Checked this session by the day it was added, since it was marked as current.
  datedOnly,

  /// One the app can check, not checked yet this session.
  unchecked,

  whichFile,

  /// A patch whose own page is checked, over a base mod nobody named.
  baseUnknown,

  notTracked,
}

/// What [mod]'s tracking lets the app do, whatever has been checked: [CoverageKind.checked] or
/// [CoverageKind.datedOnly] for a mod a check can compare, the question it asks otherwise, and null for a Local mod,
/// which the user said is never checked. A folder can be compared only when every layer in it can
/// (`modOriginStatus`).
CoverageKind? coverageOf(ModInfo mod) {
  if (isLocalMod(mod)) return null;
  return switch (modOriginStatus(mod.origin)) {
    ModOriginStatus.untracked => CoverageKind.notTracked,
    ModOriginStatus.versionUnknown => CoverageKind.whichFile,
    ModOriginStatus.secondIdentityUnknown => CoverageKind.baseUnknown,
    ModOriginStatus.versionGuessed => mod.origin?.base?.versionConfidence == OriginConfidence.assumedLatest
        ? CoverageKind.datedOnly
        : CoverageKind.checked,
    ModOriginStatus.none || ModOriginStatus.updateAvailable => CoverageKind.checked,
  };
}

/// Whether [check] is an answer from the mod's page: an update, up to date, or the page gone. A verdict about
/// tracking the mod no longer has, or a page that couldn't be compared, is not. Nor is a folder with a layer still
/// asking which file: a base just marked as current reads that way until a check compares it by date, though a patch
/// on it was answered.
bool answeredByCheck(UpdateCheck? check) {
  final answered = switch (check?.outcome) {
    UpdateOutcome.updateAvailable ||
    UpdateOutcome.possiblyOutdated ||
    UpdateOutcome.upToDate ||
    UpdateOutcome.sourceGone =>
      true,
    _ => false,
  };
  return answered && !check!.layers.any((layer) => layer.check.outcome == UpdateOutcome.versionUnknown);
}

/// The library sorted into the coverage bar's groups.
class UpdatesCoverage {
  const UpdatesCoverage({required this.cells, required this.local});

  /// One per mod that isn't Local, in [CoverageKind] order and by name within a kind.
  final List<(ModInfo, CoverageKind)> cells;

  /// The Local mods, which are in no group.
  final int local;

  int get total => cells.length;

  int count(CoverageKind kind) => cells.where((c) => c.$2 == kind).length;

  /// Checked this session, by file or by date.
  int get checked => count(CoverageKind.checked) + count(CoverageKind.datedOnly);

  List<ModInfo> of(CoverageKind kind) => [for (final (mod, k) in cells) if (k == kind) mod];
}

/// [mods] sorted into cells. A mod the app can check is [CoverageKind.unchecked] until [checks] holds an answer for
/// it, or the running check has [reached] it.
UpdatesCoverage coverageFor(
  List<ModInfo> mods,
  Map<String, UpdateCheck> checks, {
  Set<String> reached = const {},
}) {
  final cells = <(ModInfo, CoverageKind)>[];
  var local = 0;
  for (final mod in mods) {
    final kind = coverageOf(mod);
    if (kind == null) {
      local++;
    } else if ((kind == CoverageKind.checked || kind == CoverageKind.datedOnly) &&
        !answeredByCheck(checks[mod.id]) &&
        !reached.contains(mod.id)) {
      cells.add((mod, CoverageKind.unchecked));
    } else {
      cells.add((mod, kind));
    }
  }
  cells.sort((a, b) {
    final byKind = a.$2.index.compareTo(b.$2.index);
    return byKind != 0 ? byKind : a.$1.name.toLowerCase().compareTo(b.$1.name.toLowerCase());
  });
  return UpdatesCoverage(cells: cells, local: local);
}

/// Where each group is in a bar of [width], as its left edge and its width, for the size of each group in [counts].
/// The groups fill the bar and take their share of it, but never less than a few pixels, so one mod among hundreds
/// still shows. A size under 1 is a group coming or going, whose least width and gap grow with it.
List<(double, double)> coverageSpans(List<double> counts, double width) {
  const gap = 3.0;
  const least = 6.0;
  final total = counts.fold(0.0, (sum, count) => sum + count);
  if (total == 0) return [for (final _ in counts) (0, 0)];
  final shown = [for (final count in counts) count.clamp(0.0, 1.0)];
  // The gap before each group, none before the first.
  final gaps = <double>[];
  var before = 0.0;
  for (final size in shown) {
    gaps.add(gap * math.min(before, size));
    before = math.max(before, size);
  }
  final shared = [for (final size in shown) least * size, ...gaps].fold(width, (left, used) => left - used);
  final spans = <(double, double)>[];
  var left = 0.0;
  for (final (i, count) in counts.indexed) {
    left += gaps[i];
    final size = least * shown[i] + shared * count / total;
    spans.add((left, size));
    left += size;
  }
  return spans;
}
