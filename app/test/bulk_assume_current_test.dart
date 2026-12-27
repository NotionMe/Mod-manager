import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_ingest.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/services/bulk_assume_current.dart';
import 'package:zenith/services/origin_status.dart';

import 'support/origin_shorthand.dart';

/// The zero-network "assume current" bulk action.
///
/// Two things here are worth more than the rest. The **planner** decides how
/// many mods the confirmation claims it will touch, and a plan that disagrees
/// with what the writes actually do is a lie told to the user right before a
/// batch rewrite. The **transform** is the guard that stops that batch
/// downgrading a mod someone resolved exactly while it was running.
void main() {
  final installedAt = DateTime.utc(2026, 5, 8, 15);

  ModOrigin origin({
    int? modId = 1,
    OriginConfidence versionConfidence = OriginConfidence.unknown,
    OriginTracking tracking = OriginTracking.auto,
    DateTime? at,
    bool undated = false,
    bool proxy = true,
  }) =>
      originFixture(
        source: 'gamebanana',
        modId: modId,
        modIdConfidence:
            modId == null ? OriginConfidence.unknown : OriginConfidence.inferred,
        versionConfidence: versionConfidence,
        provenance: OriginProvenance.importedFolder,
        tracking: tracking,
        installedAt: undated ? null : (at ?? installedAt),
        installedAtIsProxy: proxy,
      );

  ModInfo mod(String name, {ModOrigin? origin}) => ModInfo(
        id: name,
        name: name,
        characterId: 'ellen',
        isActive: false,
        origin: origin,
      );

  group('planning', () {
    test('splits a mixed library into the three groups the dialog names', () {
      final plan = planBulkAssumeCurrent([
        mod('no sidecar'),
        mod('no identity', origin: origin(modId: null)),
        mod('tracked, versionless', origin: origin()),
        mod('no install date', origin: origin(undated: true)),
        mod('already exact',
            origin: origin(versionConfidence: OriginConfidence.exact)),
        mod('already assumed',
            origin: origin(versionConfidence: OriginConfidence.assumedLatest)),
        mod('my own', origin: origin(tracking: OriginTracking.off)),
      ]);

      expect(plan.eligible.map((m) => m.name), ['tracked, versionless']);
      expect(plan.untracked.map((m) => m.name), ['no sidecar', 'no identity']);
      expect(plan.undatable.map((m) => m.name), ['no install date']);
    });

    test('an already-assumed mod is not swept up again', () {
      // Re-running the action must be a no-op rather than rewriting the same
      // baseline: `assumed_latest` is a resolved state, and re-flagging it would
      // make the count grow back every time the user looks at it.
      final plan = planBulkAssumeCurrent([
        mod('assumed',
            origin: origin(versionConfidence: OriginConfidence.assumedLatest)),
      ]);
      expect(plan.hasWork, isFalse);
    });

    test('the proxy caveat is shown only when a derived date is being used', () {
      expect(
        planBulkAssumeCurrent([mod('a', origin: origin(proxy: true))])
            .anyBaselineIsProxy,
        isTrue,
      );
      expect(
        planBulkAssumeCurrent([mod('a', origin: origin(proxy: false))])
            .anyBaselineIsProxy,
        isFalse,
      );
    });

    test('a folder whose base mod nobody named is skipped, whatever its version', () {
      // Settled in the tracking dialog: a date for one layer leaves it asking.
      for (final versionConfidence in [OriginConfidence.unknown, OriginConfidence.exact]) {
        final baseUnknown = originFixture(
          source: 'gamebanana',
          modId: 1,
          modIdConfidence: OriginConfidence.inferred,
          versionConfidence: versionConfidence,
          installedAt: installedAt,
          ingest: const ModIngest(patchShaped: true),
        );
        expect(modOriginStatus(baseUnknown), ModOriginStatus.secondIdentityUnknown);
        final plan = planBulkAssumeCurrent([mod('patch only', origin: baseUnknown)]);
        expect(plan.eligible, isEmpty, reason: '$versionConfidence');
        expect(plan.untracked, isEmpty, reason: '$versionConfidence');
        expect(plan.undatable, isEmpty, reason: '$versionConfidence');
        expect(plan.elsewhere.map((m) => m.name), ['patch only'], reason: 'named under Left as they are');
      }
    });

    test("a known base under a patch whose file is unknown keeps its file", () {
      // "Which file?" is the patch's question here, and the date this action writes is the base's.
      for (final baseVersion in [OriginConfidence.exact, OriginConfidence.unknown]) {
        final patched = originFixture(
          source: 'gamebanana',
          modId: 1,
          modIdConfidence: OriginConfidence.exact,
          fileId: 10,
          versionConfidence: baseVersion,
          installedAt: installedAt,
          patches: const [
            ModDownload(role: DownloadRole.patch, modId: 2, modIdConfidence: OriginConfidence.exact),
          ],
        );
        expect(modOriginStatus(patched), ModOriginStatus.versionUnknown);
        final plan = planBulkAssumeCurrent([mod('patched', origin: patched)]);
        expect(plan.eligible, isEmpty, reason: '$baseVersion');
        expect(plan.elsewhere.map((m) => m.name), ['patched'], reason: '$baseVersion');
        expect(bulkAssumeCurrent(patched), isNull, reason: 'the write declines it too');
      }
    });

    test('an empty library plans no work', () {
      expect(planBulkAssumeCurrent(const <ModInfo>[]).hasWork, isFalse);
    });
  });

  group('the transform', () {
    test('records the baseline and nothing else', () {
      final next = bulkAssumeCurrent(origin())!;

      expect(next.versionConfidence, OriginConfidence.assumedLatest);
      expect(next.baselineRemoteDate, installedAt);
      // The honest half: no version is invented, and identity is untouched.
      expect(next.fileId, isNull);
      expect(next.version, isNull);
      expect(next.versionLabel, isNull);
      expect(next.modId, 1);
      expect(next.modIdConfidence, OriginConfidence.inferred);
    });

    test('abandons a mod resolved out from under it', () {
      // The plan is built from a scan; the write re-reads. Between the two, the
      // user can resolve a mod exactly through the per-mod dialog — and
      // applying `assumed_latest` on top would turn a known version back into a
      // guess, silently, inside a batch.
      for (final resolved in [
        OriginConfidence.exact,
        OriginConfidence.user,
        OriginConfidence.inferred,
        OriginConfidence.assumedLatest,
      ]) {
        expect(
          bulkAssumeCurrent(origin(versionConfidence: resolved)),
          isNull,
          reason: 'must not downgrade a $resolved version',
        );
      }
    });

    test('abandons a mod that lost its identity or its date', () {
      expect(bulkAssumeCurrent(origin(modId: null)), isNull);
      expect(bulkAssumeCurrent(origin(undated: true)), isNull);
      expect(bulkAssumeCurrent(null), isNull);
    });

    test('abandons a mod the user declared their own', () {
      expect(bulkAssumeCurrent(origin(tracking: OriginTracking.off)), isNull);
    });

    test('reads its baseline from the block it is given, not from the plan', () {
      // `updateOrigin` hands over the sidecar as it is on disk now. A mod whose
      // install date was corrected in the meantime must use the corrected one.
      final corrected = DateTime.utc(2026, 7, 1);
      expect(
        bulkAssumeCurrent(origin(at: corrected))!.baselineRemoteDate,
        corrected,
      );
    });

    test('leaves everything the action is not about alone', () {
      final before = origin().copyBase(archiveMd5: 'a' * 32);
      final after = bulkAssumeCurrent(before)!;
      expect(after.archiveMd5, before.archiveMd5);
      expect(after.provenance, before.provenance);
      expect(after.installedAt, before.installedAt);
      expect(after.installedAtIsProxy, before.installedAtIsProxy);
    });
  });

  group('undo', () {
    MarkedAsCurrent mark(ModOrigin before, {void Function(ModOrigin? next)? wrote}) {
      late MarkedAsCurrent marked;
      final next = bulkAssumeCurrentRecorded(before, (base, baseline) {
        marked = MarkedAsCurrent(modId: 'a', before: base, baseline: baseline);
      });
      wrote?.call(next);
      return marked;
    }

    test('the recorded transform writes what the plain one does, and names what it replaced', () {
      final before = origin();
      ModOrigin? written;
      final marked = mark(before, wrote: (next) => written = next);

      expect(written, bulkAssumeCurrent(before));
      expect(marked.before, before.base);
      expect(marked.baseline, installedAt);
    });

    test('the recorded transform says nothing when it declines', () {
      var called = false;
      final next = bulkAssumeCurrentRecorded(origin(versionConfidence: OriginConfidence.exact), (_, _) => called = true);
      expect(next, isNull);
      expect(called, isFalse);
    });

    test('puts back the base as it was before the marking', () {
      final before = origin();
      final marked = mark(before);
      final undone = undoAssumeCurrent(bulkAssumeCurrent(before), marked)!;

      expect(undone.base, before.base, reason: 'the baseline is cleared, not kept');
      expect(modOriginStatus(undone), ModOriginStatus.versionUnknown);
      expect(undone.installedAt, before.installedAt);
    });

    test('puts back a file the marking cleared', () {
      // A date replaces a file on record, so the undo restores the file too.
      final before = origin().copyBase(fileId: 10, version: '1.0', versionLabel: 'Main');
      final marked = mark(before);
      expect(bulkAssumeCurrent(before)!.base!.fileId, isNull);
      final undone = undoAssumeCurrent(bulkAssumeCurrent(before), marked)!;

      expect(undone.base, before.base);
    });

    test('leaves a mod answered another way since', () {
      final before = origin();
      final marked = mark(before);
      final picked = bulkAssumeCurrent(before)!.copyBase(fileId: 10, versionConfidence: OriginConfidence.user);
      expect(undoAssumeCurrent(picked, marked), isNull, reason: 'a file picked since stays picked');

      final redated = bulkAssumeCurrent(before)!.copyBase(baselineRemoteDate: DateTime.utc(2026, 9));
      expect(undoAssumeCurrent(redated, marked), isNull, reason: 'a later marking is not this one');
      expect(undoAssumeCurrent(null, marked), isNull);
    });
  });
}
