import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/models/gamebanana/gb_mod.dart';
import 'package:zenith/models/gamebanana/gb_page.dart';
import 'package:zenith/models/gamebanana/gb_update.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_ingest.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/services/update_check.dart';

import 'support/fixtures.dart';
import 'support/origin_shorthand.dart';

/// The update comparator, against **real captured mod pages**.
///
/// Fixtures rather than hand-written mods, for the reason the file-selection
/// rule needed them: a hand-written fixture would have tidy version strings in
/// `_sVersion` and the whole rule would look obviously right while being wrong
/// on the actual data. The two profiles below disagree about what the variant
/// label even means — RabbitFX uses it for the variant (`Main file`, `Glow
/// demo`) and Megalodon uses it for the version (`v3.4`, `v3.0`) — and every
/// interesting case here comes out of that disagreement.
void main() {
  GbMod profile(String name) => GbMod.fromJson(parseObject(loadGbFixture(name)))!;
  GbMod multiRecord(int modId) =>
      parseBareList(loadGbFixture('mod_multi_594083_638693'), GbMod.fromJson)
          .firstWhere((m) => m.idRow == modId);
  List<GbUpdate> feed(int modId) =>
      parseEnvelope(loadGbFixture('mod_updates_$modId'), GbUpdate.fromJson).records;
  GbFile deletedFile(int fileId) => GbFile.fromJson(parseObject(loadGbFixture('file_$fileId')))!;

  final rabbitFx = profile('mod_profile_531649');
  final megalodon = profile('mod_profile_rated');

  ModOrigin origin({
    int? modId = 531649,
    OriginConfidence modIdConfidence = OriginConfidence.user,
    int? fileId,
    String? versionLabel,
    OriginConfidence versionConfidence = OriginConfidence.user,
    String? archiveMd5,
    DateTime? baseline,
    DateTime? dismissedUntil,
    OriginTracking tracking = OriginTracking.auto,
    bool patchShaped = false,
    List<ModDownload> patches = const [],
  }) =>
      originFixture(
        source: 'gamebanana',
        modId: modId,
        modIdConfidence: modIdConfidence,
        fileId: fileId,
        versionLabel: versionLabel,
        versionConfidence: versionConfidence,
        provenance: OriginProvenance.downloaded,
        archiveMd5: archiveMd5,
        baselineRemoteDate: baseline,
        updatesDismissedUntil: dismissedUntil,
        tracking: tracking,
        ingest: patchShaped ? const ModIngest(patchShaped: true) : null,
        patches: patches,
      );

  /// A layer written **over** the folder's bottom one, at the tier the resolve
  /// dialog writes — `user`, never `exact`: we did not download it.
  ModDownload patch(int modId, {int? fileId}) => patchFixture(
        modId: modId,
        modIdConfidence: OriginConfidence.user,
        fileId: fileId,
        versionConfidence:
            fileId == null ? OriginConfidence.unknown : OriginConfidence.user,
      );

  // RabbitFX file ids, from the fixture.
  const mainV77 = 1732269; // current, newest, "Main file"
  const mainV74 = 1696178; // archived, "Main file"
  const glowDemo = 1492636; // current, "Glow demo"
  const engineDemo = 1492637; // current, "Engine FX and cutout demo"

  // Megalodon, used as the *other* mod in a mixed folder. It writes its
  // versions into `_sDescription` — the variant field — so no two files share
  // a label and the strongest verdict its data supports is `possiblyOutdated`.
  // That is the realistic case rather than a weakness of the fixture.
  const megalodonId = 528481;
  const megalodonOldFile = 1258541; // "v3.0"
  const megalodonNewestFile = 1462303; // "v3.4", the current newest

  group('nothing to check', () {
    test('a mod with no origin block is untracked', () {
      expect(
        checkForUpdate(origin: null, remote: rabbitFx).outcome,
        UpdateOutcome.untracked,
      );
    });

    test('a block with no mod id is untracked', () {
      expect(
        checkForUpdate(origin: origin(modId: null), remote: rabbitFx).outcome,
        UpdateOutcome.untracked,
      );
    });

    test('"it\'s my own" wins over a stale mod id still in the block', () {
      // The same precedence the status slot uses. A `source_url` the user has
      // since disowned must not talk them back into being tracked.
      final check = checkForUpdate(
        origin: origin(fileId: mainV74, tracking: OriginTracking.off),
        remote: rabbitFx,
      );
      expect(check.outcome, UpdateOutcome.trackingOff);
    });

    test('an identified mod with no recorded file cannot be judged', () {
      final check = checkForUpdate(
        origin: origin(versionConfidence: OriginConfidence.unknown),
        remote: rabbitFx,
      );
      expect(check.outcome, UpdateOutcome.versionUnknown);
    });

    test('a response that carried no file list says so, not "up to date"', () {
      // `files == null` is "not requested", and concluding "nothing newer" from
      // a question we never asked is the one silent way this feature fails.
      const bare = GbMod(idRow: 531649);
      final check = checkForUpdate(origin: origin(fileId: mainV77), remote: bare);
      expect(check.outcome, UpdateOutcome.indeterminate);
    });

    test('an upstream-gone mod is read from its flags, not from a 404', () {
      const gone = GbMod(idRow: 531649, isTrashed: true, files: []);
      expect(
        checkForUpdate(origin: origin(fileId: mainV77), remote: gone).outcome,
        UpdateOutcome.sourceGone,
      );
    });
  });

  group('the installed file is known', () {
    test('the newest file of its variant is up to date', () {
      final check = checkForUpdate(
        origin: origin(fileId: mainV77, versionLabel: 'Main file'),
        remote: rabbitFx,
      );
      expect(check.outcome, UpdateOutcome.upToDate);
      expect(check.candidate, isNull);
      expect(check.isGuess, isFalse);
    });

    test('a file that has been archived is a confirmed update', () {
      // The strongest verdict available, and it needs no version comparison at
      // all: the file the user installed is no longer offered.
      final check = checkForUpdate(
        origin: origin(fileId: mainV74, versionLabel: 'Main file'),
        remote: rabbitFx,
      );
      expect(check.outcome, UpdateOutcome.updateAvailable);
      expect(check.candidate?.idRow, mainV77);
      expect(check.installedFile?.version, '7.4');
      expect(check.evidence, InstalledFileEvidence.recorded);
    });

    test('a still-offered file beside newer *other* variants is only possibly '
        'outdated', () {
      // A demo with another demo beside it, uploaded six minutes later. Saying
      // "an update is available" would point the user at a different thing
      // entirely.
      final check = checkForUpdate(
        origin: origin(fileId: glowDemo, versionLabel: 'Glow demo'),
        remote: rabbitFx,
      );
      expect(check.outcome, UpdateOutcome.possiblyOutdated);
      expect(check.candidate?.idRow, engineDemo);
    });

    test('a label used as a version number never yields a false "up to date"',
        () {
      // Megalodon publishes ten *current* files labelled v1.2 … v3.4. Nothing
      // is archived, so a rule that only looked for a same-label successor
      // would report an installed v3.0 as current — the silent failure this
      // whole file is shaped to avoid.
      final check = checkForUpdate(
        origin: origin(modId: 528481, fileId: 1258541, versionLabel: 'v3.0'),
        remote: megalodon,
      );
      expect(check.outcome, UpdateOutcome.possiblyOutdated);
      expect(check.candidate?.description, 'v3.4');
    });

    test('the newest file of that same mod is up to date', () {
      final check = checkForUpdate(
        origin: origin(modId: 528481, fileId: 1462303, versionLabel: 'v3.4'),
        remote: megalodon,
      );
      expect(check.outcome, UpdateOutcome.upToDate);
    });

    test('a file deleted from the page outright still resolves a successor',
        () {
      // No published record left to read a label from, so the one stored at
      // install time is what finds the successor. Without it the verdict would
      // be "something changed, no idea what".
      final check = checkForUpdate(
        origin: origin(fileId: 999999, versionLabel: 'Main file'),
        remote: rabbitFx,
      );
      expect(check.outcome, UpdateOutcome.updateAvailable);
      expect(check.installedFile, isNull);
      expect(check.candidate?.idRow, mainV77);
    });

    test('a banked archive hash identifies the file with no file id at all',
        () {
      final archived =
          rabbitFx.archivedFiles!.firstWhere((f) => f.idRow == mainV74);
      final check = checkForUpdate(
        origin: origin(
          versionConfidence: OriginConfidence.unknown,
          archiveMd5: archived.md5Checksum!.toUpperCase(),
          versionLabel: 'Main file',
        ),
        remote: rabbitFx,
      );
      expect(check.evidence, InstalledFileEvidence.archiveHash);
      expect(check.outcome, UpdateOutcome.updateAvailable);
      // A checksum match is exact evidence whatever tier the block records, so
      // it does not get capped down to "possibly".
      expect(check.isGuess, isFalse);
    });
  });

  group("an addon's own file and the other files of its page", () {
    final rabbitPage = profile('addon_page_531649');
    final censorPage = profile('addon_page_527935');
    const censorPageId = 527935;
    const mainV710 = 1864930; // current, "Main file"
    const censorV340 = 1916144; // current, the newest of its page
    const noOutlines = 1656629; // current, older than Censor Remover's

    List<int> offered(UpdateCheck check) => [for (final file in check.newerFiles) file.idRow];
    GbFile fileOf(GbMod page, int id) => page.allFiles!.firstWhere((file) => file.idRow == id);

    /// [page] once its author took the file [id] down.
    GbMod without(GbMod page, int id) => GbMod(
          idRow: page.idRow,
          dateAdded: page.dateAdded,
          files: [for (final file in page.files!) if (file.idRow != id) file],
          archivedFiles: page.archivedFiles,
        );

    /// What is installed, recorded with the name and date its page listed.
    ModOrigin recorded(GbMod page, int id) {
      final file = fileOf(page, id);
      final bare = origin(modId: page.idRow);
      return bare.copyWith(downloads: [bare.base!.withFile(file, confidence: OriginConfidence.exact)]);
    }

    test('a demo is only offered another demo', () {
      for (final it in [origin(fileId: glowDemo), recorded(rabbitPage, glowDemo)]) {
        final check = checkForUpdate(origin: it, remote: rabbitPage);
        expect(offered(check), [engineDemo]);
        expect(check.candidate?.idRow, engineDemo);
      }
    });

    test('a separate No Outlines is up to date', () {
      final check = checkForUpdate(origin: origin(modId: censorPageId, fileId: noOutlines), remote: censorPage);
      expect(check.outcome, UpdateOutcome.upToDate);
      expect(offered(check), isEmpty);
    });

    test('so is one that only the checksum of its archive names', () {
      final check = checkForUpdate(
        origin: origin(
          modId: censorPageId,
          versionConfidence: OriginConfidence.unknown,
          archiveMd5: fileOf(censorPage, noOutlines).md5Checksum,
        ),
        remote: censorPage,
      );
      expect(check.evidence, InstalledFileEvidence.archiveHash);
      expect(check.outcome, UpdateOutcome.upToDate);
    });

    test("HideUID for the game's Chinese release is not offered the other one", () {
      final hideUidPage = profile('addon_page_553291');
      const chinese = 1549067; // archived, older than HideUID's own file
      final check = checkForUpdate(origin: recorded(hideUidPage, chinese), remote: hideUidPage);
      expect(offered(check), isEmpty);
      expect(check.candidate, isNull);
    });

    test('a file taken down is known by its recorded name', () {
      final demo = checkForUpdate(origin: recorded(rabbitPage, glowDemo), remote: without(rabbitPage, glowDemo));
      expect(demo.outcome, UpdateOutcome.updateAvailable);
      expect(offered(demo), [engineDemo]);

      final outlines = checkForUpdate(origin: recorded(censorPage, noOutlines), remote: without(censorPage, noOutlines));
      expect(outlines.outcome, UpdateOutcome.updateAvailable);
      expect(outlines.candidate, isNull);
      expect(offered(outlines), isEmpty);
    });

    test('one taken down whose name was never recorded is judged like any other mod', () {
      final check = checkForUpdate(
        origin: origin(modId: censorPageId, fileId: noOutlines),
        remote: without(censorPage, noOutlines),
      );
      expect(offered(check), [censorV340]);
    });

    test('an addon that is an ordinary mod still gets its update', () {
      for (final it in [origin(fileId: mainV77), recorded(rabbitPage, mainV77)]) {
        final check = checkForUpdate(origin: it, remote: rabbitPage);
        expect(check.outcome, UpdateOutcome.updateAvailable);
        expect(check.candidate?.idRow, mainV710);
      }
      final bare = origin(modId: censorPageId, fileId: 1);
      final censor = checkForUpdate(
        origin: bare.copyWith(downloads: [bare.base!.copyWith(fileName: 'censor_remover_v330.zip')]),
        remote: censorPage,
      );
      expect(censor.outcome, UpdateOutcome.updateAvailable);
      expect(offered(censor), contains(censorV340));
    });

    test('and also when its author describes the old file otherwise since', () {
      final page = GbMod(
        idRow: rabbitPage.idRow,
        files: [
          fileOf(rabbitPage, mainV710),
          GbFile(idRow: mainV77, file: 'v77.zip', description: 'Old', dateAdded: fileOf(rabbitPage, mainV77).dateAdded),
        ],
      );
      expect(offered(checkForUpdate(origin: recorded(rabbitPage, mainV77), remote: page)), [mainV710]);
    });

    test('a mod whose file is not known keeps every newer file', () {
      final check = checkForUpdate(
        origin: origin(versionConfidence: OriginConfidence.assumedLatest, baseline: DateTime.utc(2025, 8, 7, 12)),
        remote: rabbitPage,
      );
      expect(offered(check), contains(mainV710));
    });

    test('a demo put into another mod is judged alone', () {
      final check = checkForUpdate(
        origin: origin(modId: megalodonId, fileId: megalodonOldFile, patches: [patch(531649, fileId: glowDemo)]),
        remote: megalodon,
        companionRemotes: {531649: rabbitPage},
      );
      final [base, demo] = check.layers;
      expect(base.check.candidate?.idRow, megalodonNewestFile);
      expect(offered(demo.check), [engineDemo]);
    });

    test('and so is a RabbitFX put into another mod', () {
      final check = checkForUpdate(
        origin: origin(modId: megalodonId, fileId: megalodonNewestFile, patches: [patch(531649, fileId: mainV77)]),
        remote: megalodon,
        companionRemotes: {531649: rabbitPage},
      );
      final [base, rabbit] = check.layers;
      expect(base.check.outcome, UpdateOutcome.upToDate);
      expect(rabbit.check.candidate?.idRow, mainV710);
    });
  });

  group('a guess may only inform', () {
    test('a guessed file caps the verdict at "possibly"', () {
      final check = checkForUpdate(
        origin: origin(
          fileId: mainV74,
          versionLabel: 'Main file',
          versionConfidence: OriginConfidence.inferred,
        ),
        remote: rabbitFx,
      );
      expect(check.outcome, UpdateOutcome.possiblyOutdated);
      expect(check.isGuess, isTrue);
      // The finding itself is unchanged — only how strongly it may be stated.
      expect(check.candidate?.idRow, mainV77);
    });

    test('a guessed identity caps it too, even with the file confirmed', () {
      // An `inferred` mod id came from a free-form field a human typed. If it
      // names the wrong mod, every file below belongs to somebody else's mod.
      final check = checkForUpdate(
        origin: origin(
          modIdConfidence: OriginConfidence.inferred,
          fileId: mainV74,
          versionLabel: 'Main file',
        ),
        remote: rabbitFx,
      );
      expect(check.outcome, UpdateOutcome.possiblyOutdated);
      expect(check.isGuess, isTrue);
    });

    test('a clean answer from a guess is still labelled a guess', () {
      // "Probably nothing new" and "nothing new" are different claims.
      final check = checkForUpdate(
        origin: origin(
          fileId: mainV77,
          versionConfidence: OriginConfidence.inferred,
        ),
        remote: rabbitFx,
      );
      expect(check.outcome, UpdateOutcome.upToDate);
      expect(check.isGuess, isTrue);
    });
  });

  group('tracked by date only', () {
    test('anything published after the baseline is possibly outdated', () {
      final check = checkForUpdate(
        origin: origin(
          versionConfidence: OriginConfidence.assumedLatest,
          baseline: DateTime.utc(2026, 1, 1),
        ),
        remote: rabbitFx,
      );
      expect(check.outcome, UpdateOutcome.possiblyOutdated);
      expect(check.candidate?.idRow, mainV77);
      expect(check.isGuess, isTrue);
    });

    test('a baseline past everything published is clean', () {
      final check = checkForUpdate(
        origin: origin(
          versionConfidence: OriginConfidence.assumedLatest,
          baseline: DateTime.utc(2027),
        ),
        remote: rabbitFx,
      );
      expect(check.outcome, UpdateOutcome.upToDate);
      expect(check.isGuess, isTrue);
    });

    test('"I don\'t know which file" wins over a banked archive hash', () {
      // An app-installed mod keeps its archive's hash when the user answers by date.
      // The hash names an archived file, so judged by it the mod would be outdated whatever date the user gave.
      final archived = rabbitFx.archivedFiles!.firstWhere((f) => f.idRow == mainV74);
      final check = checkForUpdate(
        origin: origin(
          versionConfidence: OriginConfidence.assumedLatest,
          baseline: DateTime.utc(2027),
          archiveMd5: archived.md5Checksum,
        ),
        remote: rabbitFx,
      );
      expect(check.evidence, InstalledFileEvidence.none);
      expect(check.comparedAgainst, DateTime.utc(2027));
      expect(check.outcome, UpdateOutcome.upToDate);
    });

    test('the baseline is clamped to the mod\'s own creation date', () {
      // The bulk "assume current" action writes an **unclamped** baseline by
      // design — it makes no requests, so it cannot know the mod's creation
      // date. An install date proxied from file timestamps can read years
      // early, leaving a baseline from before the mod existed. Clamping here is
      // what stops that being compared against.
      final mod = GbMod(
        idRow: 1,
        dateAdded: DateTime.utc(2026, 6, 1),
        files: [
          GbFile(idRow: 10, dateAdded: DateTime.utc(2026, 5, 1)),
        ],
      );
      final check = checkForUpdate(
        origin: origin(
          modId: 1,
          versionConfidence: OriginConfidence.assumedLatest,
          baseline: DateTime.utc(2020),
        ),
        remote: mod,
      );
      expect(check.comparedAgainst, DateTime.utc(2026, 6, 1));
      // The file predates the clamped floor, so it cannot be newer than the
      // install. Against the raw 2020 baseline it would have flagged.
      expect(check.outcome, UpdateOutcome.upToDate);
    });

    test('a page updated after the baseline with no newer file is clean', () {
      // Such an update is a note or a post about files already up: there is nothing newer to install.
      final mod = GbMod(
        idRow: 1,
        dateAdded: DateTime.utc(2024),
        dateUpdated: DateTime.utc(2026, 6, 1),
        files: [GbFile(idRow: 10, dateAdded: DateTime.utc(2024, 6))],
      );
      final check = checkForUpdate(
        origin: origin(
          modId: 1,
          versionConfidence: OriginConfidence.assumedLatest,
          baseline: DateTime.utc(2025),
        ),
        remote: mod,
      );
      expect(check.outcome, UpdateOutcome.upToDate);
      expect(check.comparedByDate, isTrue);
    });
  });

  test('obsolete is carried separately from the verdict', () {
    // The author flagging a mod superseded says nothing about whether the file
    // you hold is the newest one it publishes. Folding the two together would
    // report a current install as outdated.
    final mod = GbMod(
      idRow: 1,
      isObsolete: true,
      files: [GbFile(idRow: 10, dateAdded: DateTime.utc(2026))],
    );
    final check = checkForUpdate(origin: origin(modId: 1, fileId: 10), remote: mod);
    expect(check.outcome, UpdateOutcome.upToDate);
    expect(check.isObsolete, isTrue);
  });

  group('files released together are variants, not successors', () {
    // Both false positives found on a real 17-mod library were this, and
    // neither is fixable by comparing labels or dates: the second file is
    // newer, differently labelled, and still not an update. The author's own
    // release grouping is what settles it.
    ReleaseGroups releasesFrom(int modId) => ReleaseGroups.fromUpdates(feed(modId));

    test('an SFW install is not updated by the NSFW variant beside it', () {
      // Mod 549029: "Version 1.5" shipped 1484606 (SFW) and 1484607 (NSFW)
      // ninety seconds apart. Installing the first flagged the second.
      final releases = releasesFrom(549029);
      final remote = GbMod(
        idRow: 549029,
        files: [
          GbFile(
            idRow: 1484606,
            description: 'SFW Variants Only',
            dateAdded: DateTime.utc(2025, 7, 26, 1, 43),
          ),
          GbFile(
            idRow: 1484607,
            description: 'NSFW Variants Included',
            dateAdded: DateTime.utc(2025, 7, 26, 1, 45),
          ),
        ],
      );
      final block = origin(
        modId: 549029,
        fileId: 1484606,
        versionLabel: 'SFW Variants Only',
      );

      expect(
        checkForUpdate(origin: block, remote: remote).outcome,
        UpdateOutcome.possiblyOutdated,
        reason: 'without the release feed this is the old, wrong answer',
      );
      expect(
        checkForUpdate(origin: block, remote: remote, releases: releases)
            .outcome,
        UpdateOutcome.upToDate,
      );
    });

    test('three proportion variants and a re-upload in one post', () {
      // Mod 675945: update 421423 lists 1701139/1701140/1701141/1701164.
      // 1701139 is the deleted `.rar` of a variant, re-uploaded as the `.zip`
      // 1701164 under the same label 39 minutes after the post.
      final post = feed(675945).firstWhere((u) => u.idRow == 421423);
      final deleted = deletedFile(1701139);
      final reupload = post.files.firstWhere((f) => f.idRow == 1701164);
      expect(post.files.map((f) => f.idRow), isNot(contains(1701139)));
      expect(reupload.description, deleted.description);
      expect(
        reupload.dateAdded!.difference(post.dateAdded!),
        greaterThan(ReleaseGroups.announcedSlack),
      );

      final releases = releasesFrom(675945);
      expect(releases.sameRelease(1701140, 1701141, installedOffered: true), isTrue);
      // Attached after the post, within a day of the variant installed.
      expect(releases.sameRelease(1701140, 1701164, installedOffered: true), isTrue);
      // The re-upload replaces the deleted file rather than being its variant.
      expect(releases.sameRelease(1701139, 1701164, installedOffered: false), isFalse);
      // A different post's files are not siblings of it.
      expect(releases.sameRelease(1701140, 1698077, installedOffered: true), isFalse);
    });

    test('a variant attached to your post 46 minutes after your file is not newer while yours is offered', () {
      // Mod 675945, update 421423, with the files its own `_aFiles` holds:
      // 1701140 "Has no glasses" and 1701141 "Has glasses" from before the
      // post, and 1701164 "Original (CBT) Proportions w/glasses" 39 minutes
      // after it.
      final post = feed(675945).firstWhere((u) => u.idRow == 421423);
      final check = checkForUpdate(
        origin: origin(modId: 675945, fileId: 1701140, versionLabel: 'Has no glasses'),
        remote: GbMod(idRow: 675945, files: post.files),
        releases: releasesFrom(675945),
      );
      expect(check.outcome, UpdateOutcome.upToDate);
      expect(check.newerFiles, isEmpty);
    });

    test('a file attached to your post within a day is your replacement once yours is archived', () {
      // Hand-built, for want of a capture: no captured feed has an archived
      // install whose post got a file attached later the same day.
      final posted = DateTime.utc(2026, 5, 1, 12);
      final installed = GbFile(
        idRow: 10,
        description: 'Main',
        dateAdded: posted.subtract(const Duration(minutes: 1)),
        isArchived: true,
      );
      final replacement = GbFile(idRow: 11, description: 'Main', dateAdded: posted.add(const Duration(hours: 2)));
      final check = checkForUpdate(
        origin: origin(modId: 1, fileId: 10, versionLabel: 'Main'),
        remote: GbMod(idRow: 1, files: [replacement], archivedFiles: [installed]),
        releases: ReleaseGroups.fromUpdates([
          GbUpdate(idRow: 1, dateAdded: posted, fileRowIds: const {10, 11}, files: [installed, replacement]),
        ]),
      );
      expect(check.outcome, UpdateOutcome.updateAvailable);
      expect(check.candidate?.idRow, 11);
    });

    test('an update attached to an old post is not taken for a variant', () {
      // Mod 715645, update 469400: posted with 1.2.1 (1866574, 1866575).
      // Sixteen days later the author attached 1.2.2 (1887353, 1887354) to
      // the same post and deleted 1.2.1.
      final releases = releasesFrom(715645);
      final remote = profile('mod_profile_715645');

      for (final (installed, successor) in [(1866574, 1887353), (1866575, 1887354)]) {
        final block = origin(
          modId: 715645,
          fileId: installed,
          versionLabel: deletedFile(installed).description,
        );
        final check = checkForUpdate(origin: block, remote: remote, releases: releases);
        expect(check.outcome, UpdateOutcome.updateAvailable);
        expect(check.candidate?.idRow, successor, reason: 'named by its label');
        expect(check.candidateMatchesVariant, isTrue);

        // The same post with no dates is read as one release, which hides
        // both successors.
        final wholePost = ReleaseGroups.fromUpdates([
          const GbUpdate(idRow: 469400, fileRowIds: {1866575, 1866574, 1887354, 1887353}),
        ]);
        final hidden = checkForUpdate(origin: block, remote: remote, releases: wholePost);
        expect(hidden.candidate, isNull);
        expect(hidden.newerFiles, isEmpty);
      }

      // The two 1.2.2 files are still each other's variants: both offered,
      // uploaded 86 seconds apart.
      expect(releases.sameRelease(1887353, 1887354, installedOffered: true), isTrue);
      expect(
        checkForUpdate(
          origin: origin(modId: 715645, fileId: 1887353, versionLabel: 'NSFW Variants Included'),
          remote: remote,
          releases: releases,
        ).outcome,
        UpdateOutcome.upToDate,
      );
    });

    test('a likely replacement 16 minutes after its post is named', () {
      // Mod 638693, update 391471: the deleted 1603587 and 1604812, uploaded
      // 16 minutes after the post. Likely its replacement; the deleted record
      // is gone, so that is unverified. The slack's upper edge: one more minute
      // of slack and it is hidden again.
      final post = feed(638693).firstWhere((u) => u.idRow == 391471);
      final late = post.files.single.dateAdded!.difference(post.dateAdded!);
      expect(late, greaterThan(ReleaseGroups.announcedSlack));
      expect(late, lessThan(const Duration(minutes: 17)));

      final check = checkForUpdate(
        origin: origin(modId: 638693, fileId: 1603587),
        remote: multiRecord(638693),
        releases: releasesFrom(638693),
      );
      expect(check.outcome, UpdateOutcome.updateAvailable);
      expect(check.candidate?.idRow, 1604812);
    });

    test('replacements attached to their post later are not variants of what they replace', () {
      // Mod 641286, update 430693: 1.1.1 (1732854, 1732855) attached two days
      // after the post, whose earlier files are all deleted.
      final hazeker = releasesFrom(641286);
      for (final (installed, successor) in [(1732776, 1732854), (1731443, 1732854), (1732775, 1732855)]) {
        expect(hazeker.sameRelease(installed, successor, installedOffered: false), isFalse);
      }
      expect(hazeker.sameRelease(1732854, 1732855, installedOffered: true), isTrue);

      // Mod 753718, update 486394: 1928103 deleted and re-uploaded as 1928173
      // under the same label, 59 minutes after the post.
      final post = feed(753718).single;
      expect(post.files.single.description, deletedFile(1928103).description);
      expect(
        releasesFrom(753718).sameRelease(1928103, 1928173, installedOffered: false),
        isFalse,
      );
    });

    test('a release spread over ten hours stays one while your file is offered', () {
      // Mod 537466, update 467347: the fix 1859200 went up 230 minutes before
      // the post, and the six v4.31 parts 34 minutes to 6 hours after it.
      final releases = releasesFrom(537466);
      const parts = [1859502, 1859965, 1859961, 1859959, 1859963, 1859960];
      for (final part in parts) {
        expect(releases.sameRelease(1859200, part, installedOffered: true), isTrue);
      }
      // Once the installed file is gone, only the files the post went up with
      // are held together, so the parts become candidates.
      expect(releases.sameRelease(1859200, 1859965, installedOffered: false), isFalse);

      // A slotfix attached 19 days later replaced the deleted 1859202.
      expect(deletedFile(1859202).file, startsWith('slotfix'));
      expect(releases.sameRelease(1859202, 1883835, installedOffered: false), isFalse);
      expect(releases.sameRelease(1859200, 1883835, installedOffered: true), isFalse,
          reason: 'past the window');
    });

    test('a re-upload sooner than the slack stays grouped with the file it replaced (known miss)', () {
      // Mod 750357, update 484657: 1921584 deleted and re-uploaded as 1921588
      // 7 minutes after the post. Its date alone cannot tell it from a variant
      // published with the post, so no replacement is named for 1921584.
      final post = feed(750357).firstWhere((u) => u.idRow == 484657);
      final deleted = deletedFile(1921584);
      expect(post.files.map((f) => f.idRow), isNot(contains(deleted.idRow)));
      expect(
        post.files.single.dateAdded!.difference(post.dateAdded!),
        lessThan(ReleaseGroups.announcedSlack),
      );
      expect(
        releasesFrom(750357).sameRelease(1921584, 1921588, installedOffered: false),
        isTrue,
      );
    });

    test('a genuinely later release still gets through', () {
      // The rule may only ever *remove* a flag it can prove wrong. Two files
      // from two different update posts stay a successor and a predecessor.
      final releases = releasesFrom(675945);
      final remote = GbMod(
        idRow: 675945,
        files: [
          GbFile(
            idRow: 1698077,
            description: 'Old',
            dateAdded: DateTime.utc(2026, 5, 10),
          ),
          GbFile(
            idRow: 1701140,
            description: 'Old',
            dateAdded: DateTime.utc(2026, 5, 14),
          ),
        ],
      );
      final check = checkForUpdate(
        origin: origin(modId: 675945, fileId: 1698077, versionLabel: 'Old'),
        remote: remote,
        releases: releases,
      );
      expect(check.outcome, UpdateOutcome.updateAvailable);
      expect(check.candidate?.idRow, 1701140);
    });

    test('no release feed changes nothing', () {
      // Most mods have no update posts, and a feed can fail to load. Absent
      // groups must leave the louder, unrefined answer rather than suppress it.
      expect(ReleaseGroups.empty.isEmpty, isTrue);
      expect(
        checkForUpdate(
          origin: origin(fileId: mainV74, versionLabel: 'Main file'),
          remote: rabbitFx,
          releases: ReleaseGroups.empty,
        ).outcome,
        UpdateOutcome.updateAvailable,
      );
    });

    test('a sibling is still not the successor once your file is archived', () {
      // The one place the two suppressions differ in reach: the same-version
      // rule is confined to the still-offered branch, but a release group
      // survives onto the archived one. A file published alongside yours is the
      // *old* build of another part, so it cannot be your replacement whatever
      // happened to yours since.
      //
      // Mod 594083, update 355050: "definitive version (old)" 1485508, archived
      // since, and "(optional)" 1485509, still offered. Both were uploaded
      // before the post went up.
      final remote = multiRecord(594083);
      final holding = origin(
        modId: 594083,
        fileId: 1485508,
        versionLabel: 'definitive version (old)',
      );
      expect(remote.allFiles!.firstWhere((f) => f.idRow == 1485508).isArchived, isTrue);
      expect(remote.currentFiles!.map((f) => f.idRow), contains(1485509));

      // The verdict is untouched — the archive flag is a fact and no grouping
      // may argue with it. What changes is which files get *offered*.
      final grouped = checkForUpdate(
        origin: holding,
        remote: remote,
        releases: releasesFrom(594083),
      );
      expect(grouped.outcome, UpdateOutcome.updateAvailable);
      expect(grouped.newerFiles.map((f) => f.idRow), isNot(contains(1485509)));
      expect(grouped.newerFiles, isNotEmpty);

      final ungrouped = checkForUpdate(origin: holding, remote: remote);
      expect(ungrouped.outcome, UpdateOutcome.updateAvailable);
      expect(ungrouped.newerFiles.map((f) => f.idRow), contains(1485509));
    });

    test('a file taken down, with only files released with it left, can be ignored up to the newest of them', () {
      // File 10 is gone from both lists; 11 shipped beside it. Nothing newer names a date to ignore up to.
      final mod = GbMod(
        idRow: 1,
        files: [GbFile(idRow: 11, description: 'NSFW', dateAdded: DateTime.utc(2026, 2))],
      );
      final groups = ReleaseGroups.fromUpdates([
        const GbUpdate(idRow: 1, fileRowIds: {10, 11}),
      ]);
      final found = checkForUpdate(origin: origin(modId: 1, fileId: 10), remote: mod, releases: groups);
      expect(found.hasUpdate, isTrue);
      expect(found.newerFiles, isEmpty);
      expect(found.dismissableUpTo, DateTime.utc(2026, 2));

      final ignored = checkForUpdate(
        origin: origin(modId: 1, fileId: 10, dismissedUntil: found.dismissableUpTo),
        remote: mod,
        releases: groups,
      );
      expect(ignored.hasUpdate, isFalse);

      final later = GbMod(
        idRow: 1,
        files: [...mod.files!, GbFile(idRow: 12, dateAdded: DateTime.utc(2026, 3))],
      );
      final again = checkForUpdate(
        origin: origin(modId: 1, fileId: 10, dismissedUntil: found.dismissableUpTo),
        remote: later,
        releases: groups,
      );
      expect(again.hasUpdate, isTrue, reason: 'a file uploaded later speaks up again');
    });

    test("a file on offer with no date still can't be ignored, though a file released with it has one", () {
      final mod = GbMod(
        idRow: 1,
        files: [
          GbFile(idRow: 11, dateAdded: DateTime.utc(2026, 2)),
          const GbFile(idRow: 12),
        ],
      );
      final groups = ReleaseGroups.fromUpdates([
        const GbUpdate(idRow: 1, fileRowIds: {10, 11}),
      ]);
      final found = checkForUpdate(origin: origin(modId: 1, fileId: 10), remote: mod, releases: groups);
      expect(found.hasUpdate, isTrue);
      expect(found.dismissableUpTo, isNull);
    });

    test('a single-file update post groups nothing', () {
      // `_aFileRowIds` with one entry says only "this file shipped", which is
      // never evidence that two files are siblings.
      final groups = ReleaseGroups.fromUpdates([
        const GbUpdate(idRow: 1, fileRowIds: {10}),
        const GbUpdate(idRow: 2, fileRowIds: {11}),
      ]);
      expect(groups.isEmpty, isTrue);
      expect(groups.sameRelease(10, 11, installedOffered: true), isFalse);
    });
  });

  group('release group thresholds (hand-built boundaries)', () {
    final posted = DateTime.utc(2026, 5, 1, 12);

    /// One post at [postedAt] holding files 10 and 11, uploaded [at10] and [at11] after it.
    ReleaseGroups onePost(Duration at10, Duration at11, {DateTime? postedAt}) => ReleaseGroups.fromUpdates([
          GbUpdate(
            idRow: 1,
            dateAdded: postedAt,
            fileRowIds: const {10, 11},
            files: [GbFile(idRow: 10, dateAdded: posted.add(at10)), GbFile(idRow: 11, dateAdded: posted.add(at11))],
          ),
        ]);

    test('a file counts as published with its post up to 15 minutes after it', () {
      const late = Duration(minutes: 15);
      expect(onePost(Duration.zero, late, postedAt: posted).sameRelease(10, 11, installedOffered: false), isTrue);
      expect(
        onePost(Duration.zero, late + const Duration(seconds: 1), postedAt: posted)
            .sameRelease(10, 11, installedOffered: false),
        isFalse,
      );
    });

    test('two late files stay together up to 24 hours apart while the installed one is offered', () {
      const hour = Duration(hours: 1);
      const day = Duration(hours: 24);
      expect(onePost(hour, hour + day, postedAt: posted).sameRelease(10, 11, installedOffered: true), isTrue);
      expect(
        onePost(hour, hour + day + const Duration(seconds: 1), postedAt: posted)
            .sameRelease(10, 11, installedOffered: true),
        isFalse,
      );
    });

    test('a post with no date holds all its files together', () {
      expect(onePost(Duration.zero, const Duration(days: 30)).sameRelease(10, 11, installedOffered: false), isTrue);
    });
  });

  group('what an update post holds (canaries on captured feeds)', () {
    // ReleaseGroups reads upload dates from a post's own `_aFiles`, and treats
    // a file with no record there as one the page no longer lists.
    test("a post's _aFiles are its listed files, with the page's dates", () {
      final pages = <int, GbMod>{
        715645: profile('mod_profile_715645'),
        594083: multiRecord(594083),
        638693: multiRecord(638693),
      };
      for (final MapEntry(key: modId, value: page) in pages.entries) {
        final listed = {for (final f in page.allFiles!) f.idRow: f};
        for (final post in feed(modId)) {
          expect(
            post.files.map((f) => f.idRow).toSet(),
            post.fileRowIds.where(listed.containsKey).toSet(),
            reason: 'mod $modId, post ${post.idRow}',
          );
          for (final file in post.files) {
            expect(file.dateAdded, listed[file.idRow]!.dateAdded);
          }
        }
      }
    });

    test('_aFileRowIds keeps the ids of deleted files', () {
      final post = feed(715645).firstWhere((u) => u.idRow == 469400);
      final page = profile('mod_profile_715645').allFiles!.map((f) => f.idRow);
      for (final deleted in [1866574, 1866575]) {
        expect(post.fileRowIds, contains(deleted));
        expect(page, isNot(contains(deleted)));
      }
    });

    test('a file attached after its post went up is an edit of the post', () {
      var late = 0;
      for (final modId in [715645, 641286, 638693, 753718, 537466, 594083, 750357, 675945, 549029]) {
        for (final post in feed(modId)) {
          for (final file in post.files) {
            final at = file.dateAdded;
            if (at == null || !at.isAfter(post.dateAdded!)) continue;
            late++;
            expect(post.dateModified, isNotNull, reason: 'post ${post.idRow}');
            expect(post.dateModified!.isBefore(at), isFalse, reason: 'post ${post.idRow}');
          }
        }
      }
      expect(late, greaterThan(0), reason: 'the captures hold late files');
      expect(
        feed(715645).firstWhere((u) => u.idRow == 469400).dateModified,
        DateTime.utc(2026, 11, 13, 5, 28, 54),
      );
    });
  });

  group('the same declared version is a variant, not a successor', () {
    // The case no release group can catch: mod 621749 published `FULL MOD` and
    // then `NSFW MOD` nine days later in a *separate* update post — but stamped
    // both `1.01`. Comparing two free-form versions for an ordering is
    // hopeless; comparing them for equality is not.
    final shortcake = GbMod(
      idRow: 621749,
      files: [
        GbFile(
          idRow: 1544647,
          version: '1.01',
          description: 'NSFW MOD',
          dateAdded: DateTime.utc(2025, 10, 22),
        ),
        GbFile(
          idRow: 1537945,
          version: '1.01',
          description: 'FULL MOD',
          dateAdded: DateTime.utc(2025, 10, 13),
        ),
      ],
    );

    test('a newer file stamped with my version is not an update', () {
      final check = checkForUpdate(
        origin: origin(modId: 621749, fileId: 1537945, versionLabel: 'FULL MOD'),
        remote: shortcake,
      );
      expect(check.outcome, UpdateOutcome.upToDate);
    });

    test('a bumped version still is', () {
      final bumped = GbMod(
        idRow: 621749,
        files: [
          GbFile(
            idRow: 1544647,
            version: '1.02',
            description: 'NSFW MOD',
            dateAdded: DateTime.utc(2025, 10, 22),
          ),
          shortcake.files!.last,
        ],
      );
      expect(
        checkForUpdate(
          origin:
              origin(modId: 621749, fileId: 1537945, versionLabel: 'FULL MOD'),
          remote: bumped,
        ).outcome,
        UpdateOutcome.possiblyOutdated,
      );
    });

    test('two files declaring no version agree about nothing', () {
      // Absent is not equal. Treating two nulls as a match would silence every
      // unversioned mod on the site — which is most of them.
      final check = checkForUpdate(
        origin: origin(modId: 528481, fileId: 1258541, versionLabel: 'v3.0'),
        remote: megalodon,
      );
      expect(check.outcome, UpdateOutcome.possiblyOutdated);
    });

    test('it never argues with a file that has actually been archived', () {
      // Rule one is a fact, not a comparison, and no version string may
      // override it. Both RabbitFX `Main file` rows would compare equal if the
      // versions matched; the archived one is superseded regardless.
      final mod = GbMod(
        idRow: 1,
        files: [
          GbFile(
            idRow: 11,
            version: '2.0',
            description: 'Main',
            dateAdded: DateTime.utc(2026, 2),
          ),
        ],
        archivedFiles: [
          GbFile(
            idRow: 10,
            version: '2.0',
            description: 'Main',
            dateAdded: DateTime.utc(2026),
            isArchived: true,
          ),
        ],
      );
      final check = checkForUpdate(
        origin: origin(modId: 1, fileId: 10, versionLabel: 'Main'),
        remote: mod,
      );
      expect(check.outcome, UpdateOutcome.updateAvailable);
      expect(check.candidate?.idRow, 11);
    });
  });

  group('a mod that publishes several variants at once', () {
    // The shape most ZZZ mods actually have: an SFW and an NSFW build, both
    // updated together. What matters is that the check follows *the user's*
    // variant rather than the newest file on the page.
    final v1 = DateTime.utc(2026, 1, 1);
    final v2 = DateTime.utc(2026, 6, 1);
    GbFile file(int id, String? desc, DateTime added, {bool archived = false}) =>
        GbFile(
          idRow: id,
          description: desc,
          dateAdded: added,
          isArchived: archived,
        );

    ModOrigin holdingSfw({DateTime? ignored}) => origin(
          modId: 1,
          fileId: 10,
          versionLabel: 'SFW Variants Only',
          dismissedUntil: ignored,
        );

    test('the successor of *your* variant wins over the newest file', () {
      // File 21 (NSFW v2) is the newest thing on the page by two minutes, and
      // it is not the answer. The label match beats recency, which is the whole
      // reason the label is ranked before the date.
      final remote = GbMod(idRow: 1, files: [
        file(10, 'SFW Variants Only', v1),
        file(11, 'NSFW Variants Included', v1.add(const Duration(minutes: 2))),
        file(20, 'SFW Variants Only', v2),
        file(21, 'NSFW Variants Included', v2.add(const Duration(minutes: 2))),
      ]);
      final check = checkForUpdate(origin: holdingSfw(), remote: remote);
      expect(check.outcome, UpdateOutcome.updateAvailable);
      expect(check.candidate?.idRow, 20);
    });

    test('an old ignore never carries forward to the next release', () {
      // Having ignored the *previous* NSFW build must not silence a genuine
      // update published later. This is the property the date buys over a
      // file id, and it is the one worth pinning.
      final remote = GbMod(idRow: 1, files: [
        file(10, 'SFW Variants Only', v1),
        file(11, 'NSFW Variants Included', v1.add(const Duration(minutes: 2))),
        file(20, 'SFW Variants Only', v2),
        file(21, 'NSFW Variants Included', v2.add(const Duration(minutes: 2))),
      ]);
      final check = checkForUpdate(
        origin: holdingSfw(ignored: v1.add(const Duration(minutes: 2))),
        remote: remote,
      );
      expect(check.dismissed, isFalse);
      expect(check.hasUpdate, isTrue);
      expect(check.candidate?.idRow, 20, reason: 'still your variant');
    });

    test('a renamed variant label costs the candidate, not the verdict', () {
      // The author shortened `SFW Variants Only` to `SFW`. Nothing can match
      // the two, so the check falls back to the newest file — which here is the
      // *other* variant. It is reported as `possiblyOutdated` rather than as a
      // confirmed update, which is the honest strength for a guess, but the
      // named file is wrong and the user has to choose for themselves.
      final remote = GbMod(idRow: 1, files: [
        file(10, 'SFW Variants Only', v1),
        file(20, 'SFW', v2),
        file(21, 'NSFW', v2.add(const Duration(minutes: 2))),
      ]);
      final check = checkForUpdate(origin: holdingSfw(), remote: remote);
      expect(check.outcome, UpdateOutcome.possiblyOutdated);
      expect(check.candidate?.idRow, 21);
    });

    test('a superseded install lists no file older than itself', () {
      final older = file(5, 'Old demo', v1.subtract(const Duration(days: 30)));
      final newer = file(20, 'SFW', v2);
      final gone = file(10, 'SFW Variants Only', v1, archived: true);

      final archived = checkForUpdate(
        origin: holdingSfw(),
        remote: GbMod(idRow: 1, files: [older, newer], archivedFiles: [gone]),
      );
      expect(archived.newerFiles.map((f) => f.idRow), [20]);
      expect(archived.candidate?.idRow, 20, reason: 'the one newer file is the replacement');

      // Deleted outright, the date recorded at install is what is left.
      final recorded = holdingSfw();
      final dated = recorded.copyWith(
        downloads: [recorded.downloads.single.copyWith(fileUploadedAt: v1)],
      );
      final deleted = checkForUpdate(origin: dated, remote: GbMod(idRow: 1, files: [older, newer]));
      expect(deleted.newerFiles.map((f) => f.idRow), [20]);

      final onlyOlder = checkForUpdate(
        origin: holdingSfw(),
        remote: GbMod(idRow: 1, files: [older], archivedFiles: [gone]),
      );
      expect(onlyOlder.outcome, UpdateOutcome.updateAvailable);
      expect(onlyOlder.newerFiles.map((f) => f.idRow), [5], reason: 'nothing else is left to install');
    });

    test('a superseded install with no matching successor names none', () {
      // Definitely out of date — the installed file is archived — but the mod
      // now publishes two files and neither is identifiably its replacement.
      // A null candidate is a real answer here: "pick one", not a guess dressed
      // up as an answer.
      final remote = GbMod(
        idRow: 1,
        files: [
          file(20, 'SFW', v2),
          file(21, 'NSFW', v2.add(const Duration(minutes: 2))),
        ],
        archivedFiles: [
          file(10, 'SFW Variants Only', v1, archived: true),
        ],
      );
      final check = checkForUpdate(origin: holdingSfw(), remote: remote);
      expect(check.outcome, UpdateOutcome.updateAvailable);
      expect(check.candidate, isNull);
    });
  });

  group('what the check says once a listed file is written', () {
    GbFile file(int id, int month) => GbFile(idRow: id, description: 'Main', dateAdded: DateTime.utc(2026, month));
    final remote = GbMod(idRow: 1, files: [file(20, 3), file(30, 6)], archivedFiles: [
      GbFile(idRow: 10, description: 'Main', dateAdded: DateTime.utc(2026), isArchived: true),
    ]);
    final before = checkForUpdate(origin: origin(modId: 1, fileId: 10, versionLabel: 'Main'), remote: remote);
    const base = DownloadKey.base(1);

    test('the newest one leaves the mod up to date', () {
      final after = verdictAfterTaking(before, layer: base, taken: file(30, 6), origin: origin(modId: 1, fileId: 30))!;
      expect(after.outcome, UpdateOutcome.upToDate);
      expect(after.installedFile?.idRow, 30);
      expect(layerVerdict(after, base)!.outcome, UpdateOutcome.upToDate);
    });

    test('one below the newest leaves the rest ignored, as the next check does', () {
      final recorded = origin(modId: 1, fileId: 20, versionLabel: 'Main', dismissedUntil: DateTime.utc(2026, 6));
      final after = verdictAfterTaking(before, layer: base, taken: file(20, 3), origin: recorded)!;
      final next = checkForUpdate(origin: recorded, remote: remote);
      for (final check in [after, next]) {
        expect(check.hasUpdate, isFalse);
        expect(check.dismissed, isTrue);
        expect(check.newerFiles.map((f) => f.idRow), [30]);
      }
    });

    test('in a folder with a patch, it is told once no other layer has an update of its own', () {
      ModOrigin stack({required int baseFile, required int patchFile}) => origin(modId: 1, fileId: baseFile, versionLabel: 'Main')
          .copyWith(downloads: [
        origin(modId: 1, fileId: baseFile, versionLabel: 'Main').downloads.single,
        origin(modId: 2, fileId: patchFile, versionLabel: 'Main').downloads.single.copyWith(role: DownloadRole.patch),
      ]);
      final patchPage = GbMod(idRow: 2, files: [file(50, 6)], archivedFiles: [
        GbFile(idRow: 40, description: 'Main', dateAdded: DateTime.utc(2026), isArchived: true),
      ]);
      UpdateCheck check(ModOrigin of) => checkForUpdate(origin: of, remote: remote, companionRemotes: {2: patchPage});

      final both = check(stack(baseFile: 10, patchFile: 40));
      expect(verdictAfterTaking(both, layer: base, taken: file(30, 6), origin: stack(baseFile: 30, patchFile: 40)), isNull);

      final patchOnly = check(stack(baseFile: 30, patchFile: 40));
      final after = verdictAfterTaking(patchOnly,
          layer: const DownloadKey.patch(2), taken: file(50, 6), origin: stack(baseFile: 30, patchFile: 50))!;
      expect(after.outcome, check(stack(baseFile: 30, patchFile: 50)).outcome);
      expect(after.hasUpdate, isFalse);
      expect(after.layers, hasLength(2));
    });

    test('nothing is claimed about a file the check never listed, or one the record does not name', () {
      expect(verdictAfterTaking(before, layer: base, taken: file(99, 7), origin: origin(modId: 1, fileId: 99)), isNull);
      expect(verdictAfterTaking(before, layer: base, taken: file(30, 6), origin: origin(modId: 1, fileId: 10)), isNull);
    });
  });

  group("one layer's verdict", () {
    const base = DownloadKey.base(1);
    const patch = DownloadKey.patch(1);

    test('is its own, though its page is also the other layer\'s, and null for a layer the check did not judge', () {
      final folder = foldDownloads([
        DownloadCheck(download: const ModDownload(modId: 1), key: base, check: const UpdateCheck(outcome: UpdateOutcome.upToDate)),
        DownloadCheck(
          download: const ModDownload(role: DownloadRole.patch, modId: 1),
          key: patch,
          check: const UpdateCheck(outcome: UpdateOutcome.updateAvailable),
        ),
      ]);
      expect(folder.subject, patch, reason: "the folder's verdict is the patch's");
      expect(layerVerdict(folder, base)!.outcome, UpdateOutcome.upToDate);
      expect(layerVerdict(folder, patch)!.outcome, UpdateOutcome.updateAvailable);
      expect(layerVerdict(folder, const DownloadKey.base(9)), isNull);
      expect(layerVerdict(null, base), isNull);
    });

    test("is the folder's when nothing was asked about its layers", () {
      const off = UpdateCheck(outcome: UpdateOutcome.trackingOff);
      expect(layerVerdict(off, base), same(off));
    });
  });

  group('dismissing an update', () {
    test('taken back on a folder of one download, its layer is no longer ignored either', () {
      final ignored = checkForUpdate(
        origin: origin(fileId: mainV74, versionLabel: 'Main file', dismissedUntil: DateTime.utc(2030)),
        remote: rabbitFx,
      );
      final layer = ignored.layers.single.key!;
      expect(layerVerdict(ignored, layer)!.dismissed, isTrue);

      final takenBack = refoldDismissal(ignored, layer, false);
      expect(takenBack.hasUpdate, isTrue);
      // An update run reads the layer's own verdict and skips one that is ignored.
      expect(layerVerdict(takenBack, layer)!.dismissed, isFalse);
      expect(layerVerdict(refoldDismissal(takenBack, layer, true), layer)!.dismissed, isTrue);
    });

    UpdateCheck live() => checkForUpdate(
          origin: origin(fileId: mainV74, versionLabel: 'Main file'),
          remote: rabbitFx,
        );

    test('silences the badge but keeps the finding', () {
      final flagged = live();
      expect(flagged.hasUpdate, isTrue);

      final check = checkForUpdate(
        origin: origin(
          fileId: mainV74,
          versionLabel: 'Main file',
          dismissedUntil: flagged.dismissableUpTo,
        ),
        remote: rabbitFx,
      );
      expect(check.dismissed, isTrue);
      expect(check.hasUpdate, isFalse, reason: 'the card goes quiet');
      // …and the dialog can still say what it is, so the user can change their
      // mind without re-deriving anything.
      expect(check.outcome, UpdateOutcome.updateAvailable);
      expect(check.candidate?.idRow, mainV77);
    });

    test('speaks again the moment something newer is published', () {
      // A date rather than a file id, so it expires by itself.
      final check = checkForUpdate(
        origin: origin(
          fileId: mainV74,
          versionLabel: 'Main file',
          dismissedUntil: DateTime.utc(2026, 6, 19).subtract(
            const Duration(days: 1),
          ),
        ),
        remote: rabbitFx,
      );
      expect(check.dismissed, isFalse);
      expect(check.hasUpdate, isTrue);
    });

    test('never suppresses a finding it cannot date', () {
      // With nothing to compare the dismissal against, erring toward still
      // flagging is the safe direction.
      final mod = GbMod(
        idRow: 1,
        files: const [GbFile(idRow: 11, description: 'a')],
      );
      final check = checkForUpdate(
        origin: origin(
          modId: 1,
          fileId: 10,
          versionLabel: 'a',
          dismissedUntil: DateTime.utc(2030),
        ),
        remote: mod,
      );
      expect(check.dismissableUpTo, isNull);
      expect(check.dismissed, isFalse);
      expect(check.hasUpdate, isTrue);
    });

    test('covers everything the finding reported, not just the candidate', () {
      // The two come apart exactly where the label rule is doing its job: the
      // successor to *your* variant can be older than some other file on the
      // page, so keying the dismissal on the candidate leaves later files
      // silenced while the copy promises anything newer will speak up.
      final mod = GbMod(idRow: 1, files: [
        GbFile(idRow: 10, description: 'SFW', dateAdded: DateTime.utc(2026, 1)),
        GbFile(idRow: 20, description: 'SFW', dateAdded: DateTime.utc(2026, 6)),
        GbFile(idRow: 21, description: 'NSFW', dateAdded: DateTime.utc(2026, 7)),
      ]);
      final holding = origin(modId: 1, fileId: 10, versionLabel: 'SFW');

      final found = checkForUpdate(origin: holding, remote: mod);
      expect(found.candidate?.idRow, 20, reason: 'your variant, not the newest');
      // …but the dismissal has to reach the newest thing it *showed* the user.
      expect(found.dismissableUpTo, DateTime.utc(2026, 7));

      final after = checkForUpdate(
        origin: origin(
          modId: 1,
          fileId: 10,
          versionLabel: 'SFW',
          dismissedUntil: found.dismissableUpTo,
        ),
        remote: mod,
      );
      expect(after.dismissed, isTrue);
      expect(after.hasUpdate, isFalse);

      // And something genuinely later still gets through.
      final later = GbMod(idRow: 1, files: [
        ...mod.files!,
        GbFile(idRow: 30, description: 'SFW', dateAdded: DateTime.utc(2026, 9)),
      ]);
      expect(
        checkForUpdate(
          origin: origin(
            modId: 1,
            fileId: 10,
            versionLabel: 'SFW',
            dismissedUntil: found.dismissableUpTo,
          ),
          remote: later,
        ).hasUpdate,
        isTrue,
      );
    });

    test('is dropped when the folder is rebound to another mod', () {
      // It is a statement about one mod page's releases and means nothing
      // against a different one.
      final rebound = origin(
        fileId: mainV74,
        dismissedUntil: DateTime.utc(2030),
      ).withBase((download) => download.boundTo(
            modId: 999,
            confidence: OriginConfidence.user,
          ));
      expect(rebound.updatesDismissedUntil, isNull);
    });
  });

  group('the two response shapes', () {
    test('Mod/Multi folds archived files into _aFiles, and it still works', () {
      // A canary as much as a test. `ProfilePage` splits current and superseded
      // across two keys; `Mod/Multi` returns the union under one, flagged by
      // `_bIsArchived`. Reading "what is offered now" off the *key* rather than
      // the flag would make every mod on the bulk path look up to date.
      final records = parseBareList(
        loadGbFixture('mod_multi_files'),
        GbMod.fromJson,
      );
      final multi = records.firstWhere((m) => m.idRow == 531649);

      expect(multi.files, hasLength(14), reason: 'union of current + archived');
      expect(multi.archivedFiles, isNull, reason: 'the key is not requested');
      expect(multi.currentFiles, hasLength(6));
      expect(rabbitFx.currentFiles, hasLength(6));

      final check = checkForUpdate(
        origin: origin(fileId: mainV74, versionLabel: 'Main file'),
        remote: multi,
      );
      expect(check.outcome, UpdateOutcome.updateAvailable);
      expect(check.candidate?.idRow, mainV77);
    });
  });

  group('a folder that holds a patch', () {
    // The failure this exists for: the origin block names the *patch's* page,
    // so "nothing newer there" is true about the page we asked and says nothing
    // about the mod the folder actually contains. A patch folder is legible
    // only at install — once the base mod's files are dragged in around it,
    // every reference resolves and no scan can tell it apart.
    test('is never called up to date', () {
      final check = checkForUpdate(
        origin: origin(
          fileId: mainV77,
          versionLabel: 'Main file',
          patchShaped: true,
        ),
        remote: rabbitFx,
      );

      expect(check.outcome, UpdateOutcome.tracksPatchOnly);
      expect(check.hasUpdate, isFalse, reason: 'nothing newer was found');
    });

    test('keeps the evidence it gathered', () {
      // The verdict is downgraded, not thrown away — which file is installed
      // and how we know are still true and still worth showing.
      final plain = checkForUpdate(
        origin: origin(fileId: mainV77, versionLabel: 'Main file'),
        remote: rabbitFx,
      );
      final patched = checkForUpdate(
        origin: origin(
          fileId: mainV77,
          versionLabel: 'Main file',
          patchShaped: true,
        ),
        remote: rabbitFx,
      );

      expect(plain.outcome, UpdateOutcome.upToDate);
      expect(patched.installedFile?.idRow, plain.installedFile?.idRow);
      expect(patched.evidence, plain.evidence);
      expect(patched.isGuess, plain.isGuess);
    });

    test('a real update to the patch itself still reports', () {
      // Only the clean verdict is suppressed. If the patch has genuinely been
      // superseded that is a true finding about the page we track, and hiding
      // it would trade one silence for another.
      final check = checkForUpdate(
        origin: origin(fileId: mainV74, patchShaped: true),
        remote: rabbitFx,
      );

      expect(check.outcome, UpdateOutcome.updateAvailable);
      expect(check.hasUpdate, isTrue);
    });

    test('naming the base mod retires the verdict', () {
      // `tracksPatchOnly` is a statement that we cannot answer the question,
      // and it stops being true the moment there is a second identity to ask
      // about. Note the base's record is supplied: without one, the check has
      // still not looked (below).
      final check = checkForUpdate(
        origin: origin(
          fileId: mainV77,
          versionLabel: 'Main file',
          patchShaped: true,
          patches: [patch(megalodonId)],
        ),
        remote: rabbitFx,
        companionRemotes: {megalodonId: megalodon},
      );

      expect(check.outcome, isNot(UpdateOutcome.tracksPatchOnly));
    });
  });

  group('two identities in one folder', () {
    // The payoff. The folder's primary is the patch (RabbitFX, up to date on
    // its newest file); the companion is the mod it patches, which has
    // published something newer.
    UpdateCheck folded({
      required ModOrigin primary,
      Map<int, GbMod> remotes = const {},
    }) =>
        checkForUpdate(
          origin: primary,
          remote: rabbitFx,
          companionRemotes: remotes,
        );

    test('an update on the companion is reported for the folder', () {
      final check = folded(
        primary: origin(
          fileId: mainV77,
          versionLabel: 'Main file',
          patches: [patch(megalodonId, fileId: megalodonOldFile)],
        ),
        remotes: {megalodonId: megalodon},
      );

      expect(check.outcome, UpdateOutcome.possiblyOutdated,
          reason: 'the base mod stamps its versions into the variant field, so '
              'no label matches and "possibly" is the honest ceiling');
      expect(check.hasUpdate, isTrue);
      expect(
        check.subjectModId,
        megalodonId,
        reason: 'the top-level fields describe the identity that won the fold, '
            'so the dialog can say which mod the files belong to',
      );
      expect(check.candidate?.idRow, megalodonNewestFile);
    });

    test('every identity keeps its own verdict', () {
      // The card folds to one state; the dialog shows both. Losing the
      // per-identity answers would make "up to date" and "update available"
      // indistinguishable from "we only looked at one of them".
      final check = folded(
        primary: origin(
          fileId: mainV77,
          versionLabel: 'Main file',
          patches: [patch(megalodonId, fileId: megalodonOldFile)],
        ),
        remotes: {megalodonId: megalodon},
      );

      // Every layer's verdict is kept, base included — two here.
      expect(check.layers.length, 2);
      expect(check.layers.map((l) => l.download.modId), [531649, megalodonId]);
      expect(check.layers.last.check.outcome, UpdateOutcome.possiblyOutdated);
    });

    test('up to date is only claimed when every identity agrees', () {
      final check = folded(
        primary: origin(fileId: mainV77, versionLabel: 'Main file'),
        remotes: {},
      );
      expect(check.outcome, UpdateOutcome.upToDate,
          reason: 'no companions at all is the ordinary case, unchanged');

      final withUnasked = folded(
        primary: origin(
          fileId: mainV77,
          versionLabel: 'Main file',
          patches: [patch(megalodonId)],
        ),
        remotes: const {},
      );
      expect(
        withUnasked.outcome,
        UpdateOutcome.indeterminate,
        reason: 'a companion we never fetched a record for is silence, and '
            'silence is not evidence — claiming clean here is the false clean '
            'this whole feature exists to avoid',
      );
    });

    test('the bottom layer wins when it is the one with the update', () {
      final check = folded(
        primary: origin(
          fileId: mainV74, // archived — superseded
          patches: [patch(megalodonId, fileId: megalodonNewestFile)],
        ),
        remotes: {megalodonId: megalodon},
      );
      expect(check.outcome, UpdateOutcome.updateAvailable);
      expect(check.subjectModId, 531649,
          reason: 'every layer is named by its own id — there is no longer a '
              'spelling that means "the folder\'s own"');
    });

    test('a companion that cannot be judged is not silently clean', () {
      // Identity known, file unknown, nothing local to identify it — the
      // resolve dialog's job, and the folder should say so rather than
      // reporting the primary's clean bill for both.
      final check = folded(
        primary: origin(
          fileId: mainV77,
          versionLabel: 'Main file',
          patches: [patch(megalodonId)],
        ),
        remotes: {megalodonId: megalodon},
      );

      expect(check.outcome, UpdateOutcome.versionUnknown);
    });

    test('"it\'s my own" silences the whole folder, companions included', () {
      // One switch per folder, which is exactly why a companion carries no
      // tracking of its own. It must not be possible for a muted mod to speak
      // through its second identity.
      final check = folded(
        primary: origin(
          tracking: OriginTracking.off,
          patches: [patch(megalodonId, fileId: megalodonOldFile)],
        ),
        remotes: {megalodonId: megalodon},
      );
      expect(check.outcome, UpdateOutcome.trackingOff);
      expect(check.layers, isEmpty,
          reason: 'nothing is asked about a folder the user declared local');
    });

    test('a dismissal on one identity does not silence the other', () {
      // `updates_dismissed_until` is per identity for this reason: waving away
      // the patch's release must not hide the base mod's.
      final check = folded(
        primary: origin(
          fileId: mainV74, // superseded, so the primary has a finding
          dismissedUntil: DateTime.utc(2030),
          patches: [patch(megalodonId, fileId: megalodonOldFile)],
        ),
        remotes: {megalodonId: megalodon},
      );

      expect(check.hasUpdate, isTrue);
      expect(check.subjectModId, megalodonId);
      expect(
        check.layers.last.check.dismissed,
        isFalse,
        reason: 'the dismissal was written against the other layer\'s releases',
      );
      expect(
        check.layers.first.check.dismissed,
        isTrue,
        reason: 'and it did silence the layer it was written to',
      );
    });

    test('"I don\'t know which file" on the companion still reports', () {
      // The answer a user gives when they cannot say which variant of the
      // other mod is in the folder. It compares against a baseline instead of
      // a file, and it must still be able to find something.
      final check = checkForUpdate(
        origin: origin(fileId: mainV77, versionLabel: 'Main file', patches: [
          patchFixture(
            modId: megalodonId,
            modIdConfidence: OriginConfidence.user,
            versionConfidence: OriginConfidence.assumedLatest,
            baselineRemoteDate: DateTime.utc(2024),
          ),
        ]),
        remote: rabbitFx,
        companionRemotes: {megalodonId: megalodon},
      );

      expect(check.outcome, UpdateOutcome.possiblyOutdated);
      expect(check.subjectModId, megalodonId);
    });

    test('the fold prefers a live finding over a dismissed stronger one', () {
      // Pinned because the naive fold — rank by outcome alone — picks the
      // primary's `updateAvailable` and then reports `hasUpdate: false`,
      // leaving a folder that has a real update rendering as if it had none.
      final check = folded(
        primary: origin(
          fileId: mainV74,
          dismissedUntil: DateTime.utc(2030),
          patches: [patch(megalodonId, fileId: megalodonOldFile)],
        ),
        remotes: {megalodonId: megalodon},
      );
      expect(check.outcome, UpdateOutcome.possiblyOutdated);
      expect(check.hasUpdate, isTrue);
    });
  });

  group('a layer with no mod page', () {
    // A patch dragged in from a local folder: no id, so no page to ask.
    final pageless = patchFixture(modId: null, modIdConfidence: OriginConfidence.unknown);

    test("is left out, so the folder reads its base's clean bill", () {
      final check = checkForUpdate(
        origin: origin(fileId: mainV77, versionLabel: 'Main file', patches: [pageless]),
        remote: rabbitFx,
      );
      expect(check.outcome, UpdateOutcome.upToDate);
    });

    test("and its base's update, with no verdict of its own", () {
      final check = checkForUpdate(
        origin: origin(fileId: mainV74, versionLabel: 'Main file', patches: [pageless]),
        remote: rabbitFx,
      );
      expect(check.outcome, UpdateOutcome.updateAvailable);
      expect(check.hasUpdate, isTrue);
      expect([for (final layer in check.layers) layer.download.modId], [531649]);
    });

    test('a layer with a page whose record never came still makes the folder indeterminate', () {
      final check = checkForUpdate(
        origin: origin(fileId: mainV77, versionLabel: 'Main file', patches: [pageless, patch(megalodonId)]),
        remote: rabbitFx,
      );
      expect(check.outcome, UpdateOutcome.indeterminate);
    });

    test('and so does one whose record came back with no file list', () {
      final check = checkForUpdate(
        origin: origin(fileId: mainV77, versionLabel: 'Main file', patches: [pageless, patch(megalodonId)]),
        remote: rabbitFx,
        companionRemotes: {megalodonId: const GbMod(idRow: megalodonId)},
      );
      expect(check.outcome, UpdateOutcome.indeterminate);
    });
  });

  group('an ignored update in a folder of two downloads', () {
    test('counts as up to date, so a layer that could not be checked wins', () {
      final check = checkForUpdate(
        origin: origin(
          fileId: mainV74,
          versionLabel: 'Main file',
          dismissedUntil: DateTime.utc(2030),
          patches: [patch(megalodonId, fileId: megalodonOldFile)],
        ),
        remote: rabbitFx,
      );
      expect(check.outcome, UpdateOutcome.indeterminate);
      expect(check.subjectModId, megalodonId);
    });

    test('stays the subject over a layer that is up to date', () {
      final check = checkForUpdate(
        origin: origin(
          fileId: mainV74,
          versionLabel: 'Main file',
          dismissedUntil: DateTime.utc(2030),
          patches: [patch(megalodonId, fileId: megalodonNewestFile)],
        ),
        remote: rabbitFx,
        companionRemotes: {megalodonId: megalodon},
      );
      expect(check.outcome, UpdateOutcome.updateAvailable);
      expect(check.dismissed, isTrue);
      expect(check.subjectModId, 531649);
    });
  });

  /// An update run that found its file shaped like a patch puts it on top of the mod as a layer of the same page,
  /// and records on the base the dismissal Ignore writes, up to the newest file the check listed (`docs/update-runs.md` §6).
  group('a patch an update put on top of its own mod', () {
    const pageId = 700;
    final main = GbFile(idRow: 1, file: 'main.zip', dateAdded: DateTime.utc(2026, 1));
    final picked = GbFile(idRow: 5, file: 'main_fixed.zip', dateAdded: DateTime.utc(2026, 3));
    final passedOver = GbFile(idRow: 6, file: 'main_v2.zip', dateAdded: DateTime.utc(2026, 4));

    UpdateCheck check(List<GbFile> files) => checkForUpdate(
          origin: origin(
            modId: pageId,
            fileId: 1,
            dismissedUntil: passedOver.dateAdded,
            patches: [
              // Written with the files listed above the pick passed over, as every write of a layer is.
              patchFixture(
                modId: pageId,
                modIdConfidence: OriginConfidence.exact,
                fileId: picked.idRow,
                versionConfidence: OriginConfidence.exact,
                updatesDismissedUntil: passedOver.dateAdded,
              ),
            ],
          ),
          remote: GbMod(idRow: pageId, files: files),
        );

    UpdateCheck base(UpdateCheck folded) =>
        folded.layers.firstWhere((l) => l.key == const DownloadKey.base(pageId)).check;

    test('neither the placed file nor the others the check listed are offered again', () {
      final folded = check([main, picked, passedOver]);
      expect(base(folded).hasUpdate, isFalse);
      expect(folded.hasUpdate, isFalse, reason: 'the row does not offer the update the user just answered');
    });

    test('a base file published after the dismissal is offered, and the placed file is not', () {
      final later = GbFile(idRow: 7, file: 'main_v3.zip', dateAdded: DateTime.utc(2026, 5));
      final verdict = base(check([main, picked, passedOver, later]));
      expect(verdict.hasUpdate, isTrue, reason: 'the dismissal silences only what was listed when it was written');
      expect(verdict.newerFiles.map((f) => f.idRow), isNot(contains(picked.idRow)),
          reason: 'a file another layer of the folder records is installed');
      expect(verdict.newerFiles.map((f) => f.idRow), contains(later.idRow));
    });
  });

  group('a base and a patch from one page', () {
    // A lone fix file on the main file's own page, the shape about one in
    // twelve of the most-downloaded character pages carries. The page is
    // written out here because what matters is which file each layer holds.
    const pageId = 700;
    const mainFile = 1;
    const fixFile = 2;
    final mainOld = GbFile(idRow: mainFile, file: 'main.zip', description: 'Main file', dateAdded: DateTime.utc(2026, 1));
    final fixOld = GbFile(idRow: fixFile, file: 'fix.zip', description: 'Hair fix', dateAdded: DateTime.utc(2026, 2));

    ModOrigin samePage() => origin(
          modId: pageId,
          fileId: mainFile,
          versionLabel: 'Main file',
          patches: [
            patchFixture(
              modId: pageId,
              modIdConfidence: OriginConfidence.exact,
              fileId: fixFile,
              versionLabel: 'Hair fix',
              versionConfidence: OriginConfidence.exact,
            ),
          ],
        );

    UpdateCheck check(List<GbFile> files) => checkForUpdate(
          origin: samePage(),
          remote: GbMod(idRow: pageId, files: files),
        );

    UpdateCheck layer(UpdateCheck folded, DownloadRole role) =>
        folded.layers.firstWhere((l) => l.key == DownloadKey(pageId, role)).check;

    test('the base is not flagged by its own installed patch', () {
      // The fix is usually the newer upload; it is installed, not an update.
      final folded = check([mainOld, fixOld]);

      expect(layer(folded, DownloadRole.base).outcome, UpdateOutcome.upToDate);
      expect(layer(folded, DownloadRole.patch).outcome, UpdateOutcome.upToDate);
      expect(folded.hasUpdate, isFalse);
    });

    test("a newer file wearing one layer's label goes to that layer only", () {
      final fixNew = GbFile(idRow: 3, file: 'fix2.zip', description: 'Hair fix', dateAdded: DateTime.utc(2026, 3));
      final folded = check([mainOld, fixOld, fixNew]);

      final patch = layer(folded, DownloadRole.patch);
      expect(patch.outcome, UpdateOutcome.updateAvailable);
      expect(patch.candidate?.idRow, 3);
      expect(layer(folded, DownloadRole.base).outcome, UpdateOutcome.upToDate,
          reason: 'the author named that file the fix');
      expect(folded.subject, const DownloadKey.patch(pageId));
    });

    test('an unlabelled newer file is listed under both layers', () {
      // Nothing says whose it is, so both are told: the safe direction.
      final unlabelled = GbFile(idRow: 4, file: 'new.zip', dateAdded: DateTime.utc(2026, 3));
      final folded = check([mainOld, fixOld, unlabelled]);

      for (final role in DownloadRole.values) {
        final verdict = layer(folded, role);
        expect(verdict.outcome, UpdateOutcome.possiblyOutdated, reason: role.wire);
        expect(verdict.newerFiles.map((f) => f.idRow), [4], reason: role.wire);
      }
    });

    test("an archived base is not offered the patch's file", () {
      // Every current file could replace a file taken down, except the one
      // another layer holds.
      final unlabelled = GbFile(idRow: 4, file: 'new.zip', dateAdded: DateTime.utc(2026, 3));
      final archivedMain = GbFile(
          idRow: mainFile, file: 'main.zip', description: 'Main file', dateAdded: DateTime.utc(2026, 1), isArchived: true);
      final base = layer(check([archivedMain, fixOld, unlabelled]), DownloadRole.base);

      expect(base.outcome, UpdateOutcome.updateAvailable);
      expect(base.newerFiles.map((f) => f.idRow), [4]);
      expect(base.candidate?.idRow, 4, reason: 'the one file left to choose');
    });

    test('a dismissal on one layer leaves the other speaking', () {
      final unlabelled = GbFile(idRow: 4, file: 'new.zip', dateAdded: DateTime.utc(2026, 3));
      final folded = check([mainOld, fixOld, unlabelled]);
      final refolded = refoldDismissal(folded, const DownloadKey.patch(pageId), true);

      expect(layer(refolded, DownloadRole.patch).dismissed, isTrue);
      expect(layer(refolded, DownloadRole.base).dismissed, isFalse);
      expect(refolded.hasUpdate, isTrue);
      expect(refolded.subject, const DownloadKey.base(pageId));
    });
  });
}
