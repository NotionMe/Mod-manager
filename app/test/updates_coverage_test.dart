import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_ingest.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/screens/updates/updates_coverage.dart';
import 'package:zenith/services/update_check.dart';

import 'support/origin_shorthand.dart';

/// The Updates page's sorting of the library: which mods the app can check, and which have a newer file.
void main() {
  final added = DateTime.utc(2026, 5, 8);

  ModOrigin tracked({
    OriginConfidence versionConfidence = OriginConfidence.unknown,
    List<ModDownload> patches = const [],
    ModIngest? ingest,
    OriginTracking tracking = OriginTracking.auto,
  }) =>
      originFixture(
        modId: 1,
        modIdConfidence: OriginConfidence.user,
        fileId: versionConfidence == OriginConfidence.unknown ? null : 10,
        versionConfidence: versionConfidence,
        installedAt: added,
        ingest: ingest,
        tracking: tracking,
        patches: patches,
      );

  ModInfo mod(String name, [ModOrigin? origin]) =>
      ModInfo(id: name, name: name, characterId: 'ellen', isActive: false, origin: origin);

  group('a mod\'s cell', () {
    test('a known or worked-out file is checked, a date alone is dated only', () {
      expect(coverageOf(mod('a', tracked(versionConfidence: OriginConfidence.exact))), CoverageKind.checked);
      expect(coverageOf(mod('a', tracked(versionConfidence: OriginConfidence.user))), CoverageKind.checked);
      expect(coverageOf(mod('a', tracked(versionConfidence: OriginConfidence.inferred))), CoverageKind.checked);
      expect(coverageOf(mod('a', tracked(versionConfidence: OriginConfidence.assumedLatest))), CoverageKind.datedOnly);
    });

    test('the questions are their own cells', () {
      expect(coverageOf(mod('a', tracked())), CoverageKind.whichFile);
      expect(coverageOf(mod('a')), CoverageKind.notTracked);
      expect(
        coverageOf(mod('a', tracked(versionConfidence: OriginConfidence.exact, ingest: const ModIngest(patchShaped: true)))),
        CoverageKind.baseUnknown,
      );
    });

    test('a folder is checked only when every layer is', () {
      final patch = const ModDownload(modId: 2, modIdConfidence: OriginConfidence.user);
      expect(
        coverageOf(mod('a', tracked(versionConfidence: OriginConfidence.exact, patches: [patch]))),
        CoverageKind.whichFile,
      );
    });

    test('a Local mod has no cell', () {
      expect(coverageOf(mod('a', tracked(tracking: OriginTracking.off))), isNull);
    });
  });

  const answered = UpdateCheck(outcome: UpdateOutcome.upToDate);

  test('the groups run checked, dated only, not checked yet, which file?, base unknown, not tracked', () {
    final coverage = coverageFor(
      [
        mod('untracked'),
        mod('b which', tracked()),
        mod('local', tracked(tracking: OriginTracking.off)),
        mod('dated', tracked(versionConfidence: OriginConfidence.assumedLatest)),
        mod('a which', tracked()),
        mod('known', tracked(versionConfidence: OriginConfidence.exact)),
        mod('waiting', tracked(versionConfidence: OriginConfidence.exact)),
      ],
      {'known': answered, 'dated': answered},
    );

    expect(
      [for (final (m, _) in coverage.cells) m.name],
      ['known', 'dated', 'waiting', 'a which', 'b which', 'untracked'],
    );
    expect(coverage.total, 6);
    expect(coverage.local, 1);
    expect(coverage.checked, 2, reason: 'dated only counts as checked');
    expect(coverage.count(CoverageKind.unchecked), 1);
    expect(coverage.count(CoverageKind.whichFile), 2);
  });

  group('the bar', () {
    test('is one solid part when every mod is checked, however few there are', () {
      expect(coverageSpans([30, 0, 0, 0, 0, 0], 1000), [(0, 1000), ...List.filled(5, (1000, 0))]);
      expect(coverageSpans([1, 0], 1000).first, (0, 1000));
    });

    test('is full with several groups, each with its share', () {
      final spans = coverageSpans([20, 0, 0, 30, 2, 9], 1000);
      expect(spans.last.$1 + spans.last.$2, closeTo(1000, 0.001));
      expect(spans[3].$1, closeTo(spans[0].$2 + 3, 0.001), reason: 'a group no mod is in leaves no gap');
      expect(spans[3].$2, greaterThan(spans[0].$2));
      expect(spans[0].$2, greaterThan(spans[5].$2));
    });

    test('still shows one mod among hundreds', () {
      expect(coverageSpans([800, 1], 1000).last.$2, greaterThan(6));
    });

    test('stays full while a group comes or goes', () {
      for (final counts in <List<double>>[[29.6, 0.4], [0.4, 29.6], [10, 0.5, 20]]) {
        final spans = coverageSpans(counts, 1000);
        expect(spans.last.$1 + spans.last.$2, closeTo(1000, 0.001), reason: '$counts');
      }
    });
  });

  group('a mod the app can check', () {
    final known = mod('known', tracked(versionConfidence: OriginConfidence.exact));

    test('is not checked until this session has an answer from its page', () {
      expect(coverageFor([known], const {}).cells.single.$2, CoverageKind.unchecked);
      for (final outcome in [UpdateOutcome.updateAvailable, UpdateOutcome.upToDate, UpdateOutcome.sourceGone]) {
        expect(coverageFor([known], {'known': UpdateCheck(outcome: outcome)}).cells.single.$2, CoverageKind.checked);
      }
    });

    test("isn't checked by a page that couldn't be compared, or a verdict about other tracking", () {
      for (final outcome in [UpdateOutcome.indeterminate, UpdateOutcome.versionUnknown, UpdateOutcome.untracked]) {
        expect(
          coverageFor([known], {'known': UpdateCheck(outcome: outcome)}).cells.single.$2,
          CoverageKind.unchecked,
          reason: '$outcome',
        );
      }
    });

    test("isn't checked by date the moment it is marked, though the patch on it had an update", () {
      final marked = mod(
        'marked',
        tracked(
          versionConfidence: OriginConfidence.assumedLatest,
          patches: [patchFixture(modId: 2, fileId: 20, versionConfidence: OriginConfidence.user)],
        ),
      );
      final origin = marked.origin!;
      // The verdict from before the marking: the base asked which file, the patch had a newer one.
      final held = foldDownloads([
        DownloadCheck(
          download: origin.downloads[0],
          key: origin.keyAt(0),
          check: const UpdateCheck(outcome: UpdateOutcome.versionUnknown),
        ),
        DownloadCheck(
          download: origin.downloads[1],
          key: origin.keyAt(1),
          check: const UpdateCheck(outcome: UpdateOutcome.updateAvailable),
        ),
      ]);
      expect(coverageOf(marked), CoverageKind.datedOnly);
      expect(coverageFor([marked], {'marked': held}).cells.single.$2, CoverageKind.unchecked);
    });

    test('is checked as soon as the running check reaches it', () {
      expect(coverageFor([known], const {}, reached: {'known'}).cells.single.$2, CoverageKind.checked);
    });

    test('a question needs no check to be drawn', () {
      expect(coverageFor([mod('which', tracked())], const {}).cells.single.$2, CoverageKind.whichFile);
    });
  });

  test('newer files are the mods with an update to show, the newest upload first', () {
    UpdateCheck found(DateTime uploaded, {bool dismissed = false}) => UpdateCheck(
          outcome: UpdateOutcome.updateAvailable,
          newerFiles: [GbFile(idRow: 1, dateAdded: uploaded)],
          dismissed: dismissed,
        );
    final mods = [mod('older'), mod('newer'), mod('ignored'), mod('current'), mod('unchecked')];
    final found_ = newerFilesOf(mods, {
      'older': found(DateTime.utc(2026, 8)),
      'newer': found(DateTime.utc(2026, 10)),
      'ignored': found(DateTime.utc(2026, 9), dismissed: true),
      'current': const UpdateCheck(outcome: UpdateOutcome.upToDate),
    });
    expect([for (final (m, _) in found_) m.name], ['newer', 'older']);
  });
}
