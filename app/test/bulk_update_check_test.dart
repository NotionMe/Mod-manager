import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/gamebanana/gb_exceptions.dart';
import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/models/gamebanana/gb_mod.dart';
import 'package:zenith/models/gamebanana/gb_update.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/services/bulk_update_check.dart';
import 'package:zenith/services/update_check.dart';

import 'support/fixtures.dart';
import 'support/origin_shorthand.dart';

/// The whole-library pass: what it asks about, how it batches, and — the part
/// that is genuinely easy to get wrong — what it does when the batch endpoint
/// refuses the whole request because one id is bad.
///
/// That is not a hypothetical: most ids in a legacy library are `inferred`,
/// parsed out of a `source_url` somebody typed. A wrong paste, a mod since
/// deleted, and `Mod/Multi` answers `400` for the other forty-nine.
void main() {
  ModOrigin origin({
    int? modId,
    int? fileId,
    String? versionLabel,
    OriginConfidence? versionConfidence,
    OriginTracking tracking = OriginTracking.auto,
    List<ModDownload> patches = const [],
  }) =>
      originFixture(
        source: modId == null ? null : 'gamebanana',
        modId: modId,
        modIdConfidence:
            modId == null ? OriginConfidence.unknown : OriginConfidence.user,
        fileId: fileId,
        versionLabel: versionLabel,
        versionConfidence: versionConfidence ??
            (fileId == null
                ? OriginConfidence.unknown
                : OriginConfidence.user),
        provenance: OriginProvenance.downloaded,
        tracking: tracking,
        patches: patches,
      );

  ModInfo mod(String name, {ModOrigin? origin}) => ModInfo(
        id: name,
        name: name,
        characterId: 'ellen',
        isActive: false,
        origin: origin,
      );

  /// A remote mod publishing one current file, [fileId], added in 2026.
  GbMod record(int modId, {int fileId = 10}) => GbMod(
        idRow: modId,
        files: [GbFile(idRow: fileId, dateAdded: DateTime.utc(2026))],
      );

  /// Real responses for one withheld mod, 581980: what `Mod/Multi` sends, and its `ProfilePage`.
  GbMod withheldBlank() =>
      GbMod.fromJson((jsonDecode(loadGbFixture('mod_multi_withheld_581980')) as List).single as Map<String, dynamic>)!;
  GbMod withheldProfile() =>
      GbMod.fromJson(jsonDecode(loadGbFixture('mod_profile_withheld_581980')) as Map<String, dynamic>)!;

  GbApiException noSuchRecord() => const GbApiException(
        "Record Mod.999 doesn't exist",
        code: 'INPUT_ERRORS',
        statusCode: 400,
        fieldErrors: {
          '_csvRowIds': GbFieldError(code: 'NO_SUCH_RECORD'),
        },
      );

  group('planning', () {
    test('splits by what can be asked about at all', () {
      final plan = planBulkUpdateCheck([
        mod('tracked', origin: origin(modId: 1, fileId: 10)),
        mod('bare'),
        mod('no id', origin: origin()),
        mod('mine', origin: origin(modId: 2, tracking: OriginTracking.off)),
      ]);

      expect(plan.modIds, [1]);
      expect(plan.checkable, hasLength(1));
      expect(plan.skipped['bare']?.outcome, UpdateOutcome.untracked);
      expect(plan.skipped['no id']?.outcome, UpdateOutcome.untracked);
      expect(plan.skipped['mine']?.outcome, UpdateOutcome.trackingOff);
    });

    test('one mod page can be several folders', () {
      // Two variants of one mod installed side by side is common, not an edge
      // case — measured twice in a real 23-mod library. They share a request
      // and each gets its own verdict, because each has its own file id.
      final plan = planBulkUpdateCheck([
        mod('a', origin: origin(modId: 7, fileId: 10)),
        mod('b', origin: origin(modId: 7, fileId: 11)),
      ]);
      expect(plan.modIds, [7]);
      expect(plan.checkable, hasLength(2));
    });
  });

  group('a folder with two identities', () {
    /// A mixed folder: the origin block names [modId] (the patch we installed)
    /// and a companion names [baseId] (the mod it patches, which the user told
    /// us about).
    ModInfo mixed(
      String name, {
      required int modId,
      int fileId = 10,
      required int baseId,
      int? baseFileId = 10,
    }) =>
        mod(
          name,
          // The base underneath, the patch over it — the stack the old shape
          // recorded as "primary is the patch, companion is the base".
          origin: origin(
            modId: baseId,
            fileId: baseFileId,
            versionConfidence: baseFileId == null
                ? OriginConfidence.unknown
                : OriginConfidence.user,
            patches: [
              patchFixture(
                modId: modId,
                fileId: fileId,
                versionConfidence: OriginConfidence.user,
              ),
            ],
          ),
        );

    test('is asked about under both of its ids', () {
      final plan = planBulkUpdateCheck([
        mixed('EllenBikini', modId: 222, baseId: 111),
      ]);
      expect(plan.modIds..sort(), [111, 222]);
      expect(plan.byModId[222]?.map((m) => m.id), ['EllenBikini']);
      expect(plan.byModId[111]?.map((m) => m.id), ['EllenBikini']);
    });

    test('counts as one mod however many pages answer for it', () {
      // What the toolbar button promises. The user counts cards, and a mixed
      // folder is one card — the *request* count is the internal number and is
      // reported separately as `outcome.requests`.
      final plan = planBulkUpdateCheck([
        mixed('EllenBikini', modId: 222, baseId: 111),
      ]);
      expect(plan.modIds.length, 2, reason: 'two pages to ask');
      expect(plan.checkable, hasLength(1), reason: 'one mod to report on');
    });

    test('a folder the user declared their own asks about neither half', () {
      // The folder-level switch, which is exactly why a companion carries no
      // `tracking` of its own. A muted mod must not be able to speak through
      // its second identity.
      final plan = planBulkUpdateCheck([
        mod(
          'mine',
          origin: origin(
            modId: 111,
            tracking: OriginTracking.off,
            patches: [patchFixture(modId: 222)],
          ),
        ),
      ]);
      expect(plan.modIds, isEmpty);
      expect(plan.skipped['mine']?.outcome, UpdateOutcome.trackingOff);
    });

    test('a page that is the base and a patch is asked once', () async {
      // A lone fix file on the base's own page: one id, two layers, one request.
      final asked = <int>[];
      final plan = planBulkUpdateCheck([
        mod(
          'EllenFix',
          origin: origin(modId: 111, fileId: 10, patches: [
            patchFixture(modId: 111, modIdConfidence: OriginConfidence.exact, fileId: 20),
          ]),
        ),
      ]);
      final outcome = await runBulkUpdateCheck(
        plan: plan,
        fetch: (ids) async {
          asked.addAll(ids);
          return [
            GbMod(idRow: 111, files: [
              GbFile(idRow: 10, dateAdded: DateTime.utc(2026, 1)),
              GbFile(idRow: 20, dateAdded: DateTime.utc(2026, 2)),
            ]),
          ];
        },
      );

      expect(asked, [111]);
      expect(outcome.requests, 1);
      expect(plan.byModId[111], hasLength(1), reason: 'the folder is listed once under its page');
      final check = outcome.checks['EllenFix']!;
      expect(check.layers, hasLength(2));
      expect(check.outcome, UpdateOutcome.upToDate,
          reason: "the base is not flagged by the patch's own installed file");
    });

    test('a finding on the other mod reaches the folder', () async {
      final outcome = await runBulkUpdateCheck(
        plan: planBulkUpdateCheck([
          // The patch is on its newest file — nothing newer there.
          mixed('EllenBikini', modId: 222, fileId: 10, baseId: 111,
              baseFileId: 99),
        ]),
        // Both mods publish only file 10, so the base's recorded file 99 is
        // gone from its page: a real finding, and one only the second identity
        // can produce.
        fetch: (ids) async => [for (final id in ids) record(id)],
        batchSize: 1,
      );

      final check = outcome.checks['EllenBikini']!;
      expect(check.outcome, UpdateOutcome.updateAvailable);
      expect(check.subjectModId, 111,
          reason: 'the finding belongs to the base mod, and the verdict has to '
              'say so or the dialog shows one mod\'s files under another\'s name');
      expect(outcome.updatesFound, 1);
    });

    test('a verdict is not overwritten by a later batch', () async {
      // **The failure §2d names.** The pass used to fold as each record
      // arrived, so a folder under two ids was written twice and the second
      // write won — the primary's origin compared against the *companion's*
      // page, which is nonsense that happens to look like an answer.
      //
      // Catching it needs the two records to disagree about the primary's own
      // file. 222 no longer publishes file 99, so the primary is superseded;
      // 111 does publish it, so the same origin folded against 111's page
      // reads as up to date and the finding vanishes.
      //
      // `modIds` is insertion-ordered, primary before companion, so batchSize 1
      // lands 222 first and 111 last — the losing order for fold-on-arrival.
      final asked = <List<int>>[];
      final outcome = await runBulkUpdateCheck(
        plan: planBulkUpdateCheck([
          mixed('EllenBikini', modId: 222, fileId: 99, baseId: 111,
              baseFileId: 10),
        ]),
        fetch: (ids) async {
          asked.add(ids);
          return [
            for (final id in ids)
              GbMod(
                idRow: id,
                files: [
                  GbFile(idRow: 10, dateAdded: DateTime.utc(2026)),
                  // Only the base mod still offers the file the *patch* was
                  // installed from. Nothing about that is odd — the two pages
                  // number their files independently.
                  if (id == 111)
                    GbFile(idRow: 99, dateAdded: DateTime.utc(2026)),
                ],
              ),
          ];
        },
        batchSize: 1,
      );

      // **In stack order, bottom first**, and split across batches — so the
      // clean answer lands in one batch and the finding in another. The fold
      // runs once every record is in, which is what keeps a later batch from
      // overwriting an earlier verdict.
      expect(asked, [
        [111],
        [222],
      ]);

      final check = outcome.checks['EllenBikini']!;
      expect(check.outcome, UpdateOutcome.updateAvailable);
      expect(check.subjectModId, 222,
          reason: 'the layer the finding is about, named by its own id');
    });

    test('a companion whose page could not be reached is never clean',
        () async {
      // The pass got a real answer for the patch and nothing for the base. The
      // folder is *not* up to date — it is unanswered, and saying otherwise is
      // the false clean this whole feature exists to remove.
      final outcome = await runBulkUpdateCheck(
        plan: planBulkUpdateCheck([
          mixed('EllenBikini', modId: 222, fileId: 10, baseId: 111),
        ]),
        fetch: (ids) async {
          if (ids.contains(111)) throw Exception('offline');
          return [for (final id in ids) record(id)];
        },
        batchSize: 1,
      );

      expect(outcome.checks['EllenBikini']?.outcome,
          isNot(UpdateOutcome.upToDate));
      expect(outcome.failed, contains('EllenBikini'));
    });

    test('a patch with no mod page is neither asked about nor missed', () async {
      final plan = planBulkUpdateCheck([
        mod(
          'EllenBikini',
          origin: origin(
            modId: 111,
            fileId: 10,
            patches: [patchFixture(modId: null, modIdConfidence: OriginConfidence.unknown)],
          ),
        ),
      ]);
      expect(plan.modIds, [111]);

      final outcome = await runBulkUpdateCheck(
        plan: plan,
        fetch: (ids) async => [for (final id in ids) record(id)],
        batchSize: 1,
      );
      expect(outcome.checks['EllenBikini']?.outcome, UpdateOutcome.upToDate);
      expect(outcome.failed, isEmpty);
    });

    test('the reported case: a patch folder whose base has a newer variant',
        () async {
      // Reproduces a real pair, with real dates. The folder is a patch
      // installed from its own page; the mod it patches published a second
      // variant six days after the one recorded here, in its own update post —
      // so no release group suppresses it.
      final outcome = await runBulkUpdateCheck(
        plan: planBulkUpdateCheck([
          mod(
            'the patch',
            origin: origin(
              modId: 585282,
              fileId: 1430055,
              versionLabel: 'SFW Variants Only',
              versionConfidence: OriginConfidence.user,
              patches: [patchFixture(modId: 605460, fileId: 1473174)],
            ),
          ),
        ]),
        fetch: (ids) async => [
          for (final id in ids)
            if (id == 605460)
              GbMod(idRow: id, files: [
                GbFile(
                    idRow: 1473174,
                    dateAdded: DateTime.utc(2025, 7, 7, 15, 18, 30)),
              ])
            else
              GbMod(idRow: id, files: [
                GbFile(
                  idRow: 1430055,
                  description: 'SFW Variants Only',
                  dateAdded: DateTime.utc(2025, 4, 29, 18, 6, 59),
                ),
                GbFile(
                  idRow: 1433843,
                  description: 'NSFW Variants Included',
                  dateAdded: DateTime.utc(2025, 5, 5, 13, 18, 22),
                ),
              ]),
        ],
        // Two posts, one file each — `ReleaseGroups` keeps only groups of more
        // than one, so this is empty and suppresses nothing.
        fetchUpdates: (modId) async => [
          GbUpdate(idRow: 338426, fileRowIds: const {1433843}),
          GbUpdate(idRow: 337261, fileRowIds: const {1430055}),
        ],
      );

      final check = outcome.checks['the patch']!;
      expect(check.hasUpdate, isTrue);
      expect(check.subjectModId, 585282);
      expect(check.candidate?.idRow, 1433843);
    });

    test('the release feed is pulled for the identity that flagged', () async {
      // Phase two only runs for mods that flagged, and here that is the
      // companion. Asking the patch's feed would refine the wrong verdict and
      // leave the real finding unrefined.
      final feedsAsked = <int>[];
      await runBulkUpdateCheck(
        plan: planBulkUpdateCheck([
          mixed('EllenBikini', modId: 222, fileId: 10, baseId: 111,
              baseFileId: 99),
        ]),
        fetch: (ids) async => [for (final id in ids) record(id)],
        fetchUpdates: (modId) async {
          feedsAsked.add(modId);
          return const [];
        },
      );

      expect(feedsAsked, [111],
          reason: 'only the identity that produced the finding — release groups '
              'refine one mod\'s verdict, and the patch\'s groups say nothing '
              'about the base mod\'s files');
    });

    test('a release group on the companion re-folds the folder', () async {
      // Phase two can turn a flag *off*, and when it turns off the one the
      // folder was reporting, the folder falls back to what its other identity
      // said rather than keeping a verdict that has just been withdrawn.
      final outcome = await runBulkUpdateCheck(
        plan: planBulkUpdateCheck([
          mixed('EllenBikini', modId: 222, fileId: 10, baseId: 111,
              baseFileId: 99),
        ]),
        fetch: (ids) async => [
          for (final id in ids)
            GbMod(
              idRow: id,
              files: [
                GbFile(idRow: 10, dateAdded: DateTime.utc(2026)),
                if (id == 111) GbFile(idRow: 99, dateAdded: DateTime.utc(2025)),
              ],
            ),
        ],
        // The author shipped 99 and 10 together, so 10 is the other variant of
        // the installed file rather than its successor.
        fetchUpdates: (modId) async => [
          GbUpdate(idRow: 1, fileRowIds: const {10, 99}),
        ],
      );

      final check = outcome.checks['EllenBikini']!;
      expect(check.hasUpdate, isFalse);
      expect(outcome.updatesFound, 0);
    });
  });

  group('running', () {
    test('batches, and folds a record onto every folder that shares its id',
        () async {
      final asked = <List<int>>[];
      final outcome = await runBulkUpdateCheck(
        plan: planBulkUpdateCheck([
          mod('a', origin: origin(modId: 1, fileId: 10)),
          mod('b', origin: origin(modId: 1, fileId: 99)),
          mod('c', origin: origin(modId: 2, fileId: 10)),
          mod('d', origin: origin(modId: 3, fileId: 10)),
        ]),
        fetch: (ids) async {
          asked.add(ids);
          return [for (final id in ids) record(id)];
        },
        batchSize: 2,
      );

      expect(asked, [
        [1, 2],
        [3],
      ]);
      expect(outcome.requests, 2);
      expect(outcome.checks['a']?.outcome, UpdateOutcome.upToDate);
      // Same remote record, different recorded file — and file 99 is not among
      // what the mod offers now.
      expect(outcome.checks['b']?.outcome, UpdateOutcome.updateAvailable);
      expect(outcome.updatesFound, 1);
      expect(outcome.failed, isEmpty);
    });

    test('after each batch, says which folders it has reached', () async {
      final reached = <Set<String>>[];
      await runBulkUpdateCheck(
        plan: planBulkUpdateCheck([
          mod('a', origin: origin(modId: 1, fileId: 10)),
          mod('b', origin: origin(modId: 1, fileId: 99)),
          mod('c', origin: origin(modId: 2, fileId: 10)),
          mod('d', origin: origin(modId: 3, fileId: 10)),
        ]),
        fetch: (ids) async => [
          for (final id in ids)
            GbMod(idRow: id, dateAdded: DateTime.utc(2025), files: [GbFile(idRow: 10, dateAdded: DateTime.utc(2026))]),
        ],
        onProgress: reached.add,
        batchSize: 2,
      );

      expect(reached, [
        {'a', 'b', 'c'},
        {'a', 'b', 'c', 'd'},
      ]);
    });

    test('leaves out a folder whose page it reached but cannot compare', () async {
      final reached = <Set<String>>[];
      final plan = planBulkUpdateCheck([
        mod('fine', origin: origin(modId: 1, fileId: 10)),
        mod('no files', origin: origin(modId: 2, fileId: 10)),
        mod('withheld', origin: origin(modId: 3, fileId: 10)),
        mod('gone', origin: origin(modId: 4, fileId: 10)),
        // The base can be compared, its patch's page can't.
        mod('mixed', origin: origin(modId: 1, fileId: 10, patches: [patchFixture(modId: 2)])),
      ]);
      expect([for (final m in plan.checkable) m.id], contains('mixed'));
      await runBulkUpdateCheck(
        plan: plan,
        fetch: (ids) async => [
          GbMod(idRow: 1, dateAdded: DateTime.utc(2025), files: [GbFile(idRow: 10, dateAdded: DateTime.utc(2026))]),
          GbMod(idRow: 2, dateAdded: DateTime.utc(2025)),
          const GbMod(idRow: 3),
          const GbMod(idRow: 4, isTrashed: true),
        ],
        fetchProfile: (_) async => throw StateError('offline'),
        onProgress: reached.add,
      );

      expect(reached.single, {'fine', 'gone'}, reason: 'a page found gone is an answer');
    });

    test('halves the batch around an id the server refuses', () async {
      final asked = <List<int>>[];
      final outcome = await runBulkUpdateCheck(
        plan: planBulkUpdateCheck([
          for (final id in [1, 2, 3, 999])
            mod('mod$id', origin: origin(modId: id, fileId: 10)),
        ]),
        fetch: (ids) async {
          asked.add(ids);
          if (ids.contains(999)) throw noSuchRecord();
          return [for (final id in ids) record(id)];
        },
      );

      // The good mods still get real answers…
      expect(outcome.checks['mod1']?.outcome, UpdateOutcome.upToDate);
      expect(outcome.checks['mod2']?.outcome, UpdateOutcome.upToDate);
      expect(outcome.checks['mod3']?.outcome, UpdateOutcome.upToDate);
      // …and the bad id is an answer of its own, not a failure to report.
      expect(outcome.checks['mod999']?.outcome, UpdateOutcome.sourceGone);
      expect(outcome.failed, isEmpty);
      expect(outcome.abortedBy, isNull);
      // Narrowed rather than retried one at a time: [1,2,3,999] → [1,2] →
      // [3,999] → [3] → [999].
      expect(asked.last, [999]);
      expect(outcome.requests, lessThan(8));
    });

    test('an error about anything but the ids aborts instead of splitting',
        () async {
      // A malformed `_csvProperties` fails identically for every half, so
      // bisecting would issue a hundred requests to learn what the first one
      // already said.
      var calls = 0;
      final outcome = await runBulkUpdateCheck(
        plan: planBulkUpdateCheck([
          for (final id in [1, 2, 3, 4])
            mod('mod$id', origin: origin(modId: id, fileId: 10)),
        ]),
        fetch: (ids) async {
          calls++;
          throw const GbApiException(
            'bad property',
            code: 'INPUT_ERRORS',
            statusCode: 400,
            fieldErrors: {
              '_csvProperties': GbFieldError(code: 'UNKNOWN_PROPERTY'),
            },
          );
        },
      );

      expect(calls, 1);
      expect(outcome.abortedBy, isA<GbApiException>());
      // Every mod the pass never answered is reported unchecked, whichever way
      // it gave up. "No entry in the map" is indistinguishable from "not in the
      // library" to the caller, and a summary built from that would describe
      // nothing-was-checked as nothing-was-found.
      expect(outcome.failed, {'mod1', 'mod2', 'mod3', 'mod4'});
      expect(outcome.checks.values.where((c) => c.hasUpdate), isEmpty);
    });

    test('an outage is reported as unchecked, never as up to date', () async {
      var calls = 0;
      final outcome = await runBulkUpdateCheck(
        plan: planBulkUpdateCheck([
          for (final id in [1, 2, 3, 4])
            mod('mod$id', origin: origin(modId: id, fileId: 10)),
        ]),
        fetch: (ids) async {
          calls++;
          throw const GbNetworkException('offline');
        },
        batchSize: 2,
      );

      // Not split, and the remaining batch is not attempted — the answer would
      // be the same, and the honest report is "we could not look".
      expect(calls, 1);
      expect(outcome.failed, {'mod1', 'mod2', 'mod3', 'mod4'});
      expect(outcome.abortedBy, isA<GbNetworkException>());
    });

    test('an id that comes back in nothing is treated as gone', () async {
      final outcome = await runBulkUpdateCheck(
        plan: planBulkUpdateCheck([
          mod('a', origin: origin(modId: 1, fileId: 10)),
          mod('b', origin: origin(modId: 2, fileId: 10)),
        ]),
        fetch: (ids) async => [record(1)],
      );
      expect(outcome.checks['a']?.outcome, UpdateOutcome.upToDate);
      expect(outcome.checks['b']?.outcome, UpdateOutcome.sourceGone);
    });

    test('a withheld mod is judged by its profile, not by the blank Mod/Multi sends', () async {
      final profiled = <int>[];
      final outcome = await runBulkUpdateCheck(
        plan: planBulkUpdateCheck([
          // The newer of the mod's two files.
          mod('anby', origin: origin(modId: 581980, fileId: 1466027)),
        ]),
        fetch: (ids) async => [withheldBlank()],
        fetchProfile: (id) async {
          profiled.add(id);
          return withheldProfile();
        },
      );
      expect(profiled, [581980]);
      expect(outcome.requests, 2);
      expect(outcome.checks['anby']?.outcome, UpdateOutcome.upToDate);
      expect(outcome.records[581980]?.isWithheld, isTrue);
    });

    test('a withheld mod whose profile can\'t be reached reads Couldn\'t check, is reported unchecked, and the pass '
        'goes on', () async {
      final outcome = await runBulkUpdateCheck(
        plan: planBulkUpdateCheck([
          mod('anby', origin: origin(modId: 581980, fileId: 1466027)),
          mod('other', origin: origin(modId: 2, fileId: 10)),
        ]),
        fetch: (ids) async => [
          for (final id in ids)
            if (id == 581980)
              withheldBlank()
            else
              GbMod(idRow: id, dateAdded: DateTime.utc(2026), files: [GbFile(idRow: 10, dateAdded: DateTime.utc(2026))]),
        ],
        fetchProfile: (id) async => throw const GbNetworkException('offline'),
        batchSize: 1,
      );
      expect(outcome.checks['anby']?.outcome, UpdateOutcome.indeterminate);
      expect(outcome.checks['other']?.outcome, UpdateOutcome.upToDate);
      // What keeps the notification from saying "No updates found" over a request that failed.
      expect(outcome.failed, {'anby'});
      expect(outcome.abortedBy, isNull);
    });

    test('mods that need no request are still in the result', () async {
      final outcome = await runBulkUpdateCheck(
        plan: planBulkUpdateCheck([mod('bare')]),
        fetch: (ids) async => fail('should not have asked about anything'),
      );
      expect(outcome.requests, 0);
      expect(outcome.checks['bare']?.outcome, UpdateOutcome.untracked);
    });
  });
}
