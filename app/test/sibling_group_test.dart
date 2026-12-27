import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_ingest.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/services/update_apply/sibling_group.dart';

/// **The other mods that came out of one archive.**
///
/// The load-bearing half of this is the refusals, not the matches. A group
/// drives a real write into folders the user did not name, so what it must never
/// mistake for a group matters more than what it recognises as one.
void main() {
  const archiveModId = 7100;
  const installedFileId = 900;
  const newerFileId = 901;

  final released = DateTime.utc(2026, 3, 1);

  ModInfo mod(
    String id, {
    String? group,
    List<String> folders = const [],
    int? modId = archiveModId,
    int? fileId = installedFileId,
    bool patchOnTop = false,
  }) =>
      ModInfo(
        id: id,
        name: id,
        characterId: 'ellen',
        isActive: false,
        origin: ModOrigin(
          source: 'gamebanana',
          provenance: OriginProvenance.downloaded,
          ingest: ModIngest(folders: folders, siblingGroup: group),
          downloads: [
            ModDownload(
              modId: modId,
              modIdConfidence: OriginConfidence.exact,
              fileId: fileId,
            ),
            if (patchOnTop)
              const ModDownload(
                role: DownloadRole.patch,
                modId: 5100,
                modIdConfidence: OriginConfidence.exact,
              ),
          ],
        ),
      );

  /// The file being installed.
  final target = GbFile(idRow: newerFileId, dateAdded: released);

  SiblingGroupPlan plan({
    required ModInfo primary,
    required List<ModInfo> library,
    List<String> incoming = const ['Ellen Red', 'Ellen Blue'],
    ModIngest? primaryIngest,
  }) =>
      planSiblingUpdates(
        primary: primary,
        primaryIngest: primaryIngest,
        library: library,
        subjectModId: archiveModId,
        target: target,
        incomingFolders: incoming,
      );

  group('what counts as a group', () {
    test('no group id means nothing is offered', () {
      final primary = mod('Ellen Red', folders: ['Ellen Red']);
      final other = mod('Ellen Blue', folders: ['Ellen Blue']);

      expect(plan(primary: primary, library: [primary, other]).isEmpty, isTrue);
    });

    // The canary for `origin-tracking.md` §3: after the offline backfill, two
    // mods from one *page* share a mod id, which is common and expected. Reading
    // that as a group would write one mod's archive over the other's folder, so
    // this asserts the refusal rather than the feature.
    test('a shared mod id is not a group', () {
      final primary = mod('Ellen Red', folders: ['Ellen Red']);
      final samePage = mod('Ellen Blue', folders: ['Ellen Blue']);

      final result = plan(primary: primary, library: [primary, samePage]);

      expect(result.targets, isEmpty);
      expect(result.refused, isEmpty,
          reason: 'not even as a refusal — it was never a member');
    });

    test('a matching group id is', () {
      final primary =
          mod('Ellen Red', group: 'g1', folders: ['Ellen Red']);
      final sibling =
          mod('Ellen Blue', group: 'g1', folders: ['Ellen Blue']);

      final result = plan(primary: primary, library: [primary, sibling]);

      expect(result.targets.map((t) => t.mod.id), ['Ellen Blue']);
      expect(result.targets.single.source, 'Ellen Blue');
    });

    test('a different group id is not', () {
      final primary =
          mod('Ellen Red', group: 'g1', folders: ['Ellen Red']);
      final stranger =
          mod('Ellen Blue', group: 'g2', folders: ['Ellen Blue']);

      expect(plan(primary: primary, library: [primary, stranger]).isEmpty,
          isTrue);
    });

    test('the primary is never one of its own siblings', () {
      final primary =
          mod('Ellen Red', group: 'g1', folders: ['Ellen Red']);
      final sibling =
          mod('Ellen Blue', group: 'g1', folders: ['Ellen Blue']);

      final result = plan(primary: primary, library: [primary, sibling]);

      expect(result.targets.map((t) => t.mod.id), isNot(contains('Ellen Red')));
    });

    // The mod's own folder name is renamed by users and is never consulted: the
    // match is the sidecar's archive-relative basename against the archive.
    test('a folder the user renamed is still found by what it recorded', () {
      final primary =
          mod('Ellen Red', group: 'g1', folders: ['Ellen Red']);
      final renamed =
          mod('my blue one', group: 'g1', folders: ['Ellen Blue']);

      final result = plan(primary: primary, library: [primary, renamed]);

      expect(result.targets.single.mod.id, 'my blue one');
      expect(result.targets.single.source, 'Ellen Blue');
    });
  });

  group('members that are not offered', () {
    test('one already holding the file this would install', () {
      final primary =
          mod('Ellen Red', group: 'g1', folders: ['Ellen Red']);
      final current = mod('Ellen Blue',
          group: 'g1', folders: ['Ellen Blue'], fileId: newerFileId);

      final result = plan(primary: primary, library: [primary, current]);

      expect(result.targets, isEmpty);
      expect(result.refused.single.reason, SiblingRefusal.alreadyCurrent);
    });

    test('an unknown file id is a target, not already current', () {
      final primary =
          mod('Ellen Red', group: 'g1', folders: ['Ellen Red']);
      final unknown = mod('Ellen Blue',
          group: 'g1', folders: ['Ellen Blue'], fileId: null);

      final result = plan(primary: primary, library: [primary, unknown]);

      expect(result.targets.single.mod.id, 'Ellen Blue');
    });

    test('one whose stack does not record this download at all', () {
      final primary =
          mod('Ellen Red', group: 'g1', folders: ['Ellen Red']);
      final elsewhere = mod('Ellen Blue',
          group: 'g1', folders: ['Ellen Blue'], modId: 6000);

      final result = plan(primary: primary, library: [primary, elsewhere]);

      expect(result.targets, isEmpty);
      expect(result.refused.single.reason, SiblingRefusal.notBase);
    });

    test('one whose recorded folder is gone from the archive', () {
      final primary =
          mod('Ellen Red', group: 'g1', folders: ['Ellen Red']);
      final moved =
          mod('Ellen Blue', group: 'g1', folders: ['Ellen Green']);

      final result = plan(primary: primary, library: [primary, moved]);

      expect(result.targets, isEmpty);
      expect(result.refused.single.reason, SiblingRefusal.layoutChanged);
    });

    // `planUpdateLayout` absorbs a renamed upstream folder when there is only
    // one to pick, which is right for a lone mod and wrong for a group: every
    // member absorbs the *same* folder. The collision guard is what stops two
    // mods being written from one folder's contents.
    //
    // The absorption is not lost — a group whose other members have been
    // deleted has no members left to contest it, so the primary takes the
    // ordinary single-mod path and still absorbs the rename.
    test('an archive collapsed to one folder is refused, not shared out', () {
      final primary = mod('Ellen Red', group: 'g1', folders: ['Ellen Red']);
      final sibling = mod('Ellen Blue', group: 'g1', folders: ['Ellen Blue']);

      final result = plan(
        primary: primary,
        library: [primary, sibling],
        incoming: ['Ellen Everything v4'],
      );

      expect(result.targets, isEmpty);
      expect(result.refused.single.reason, SiblingRefusal.sourceCollision);
      expect(result.primaryRefused, SiblingRefusal.sourceCollision);
    });

    test('a layout picked at a stop claims its folders like a recorded one', () {
      // The author renamed the primary's folder, so its record stops and the user is asked.
      // Ticking the sibling's folder too makes the primary combined over both, and the sibling is written from the same folder:
      // the collision the guard exists to refuse, which it can only see if it is handed the pick.
      final primary = mod('Ellen Red', group: 'g1', folders: ['Ellen Red']);
      final sibling = mod('Ellen Blue', group: 'g1', folders: ['Ellen Blue']);

      final result = plan(
        primary: primary,
        library: [primary, sibling],
        incoming: ['Ellen Red v2', 'Ellen Blue'],
        primaryIngest: const ModIngest(
          mode: IngestMode.combined,
          folders: ['Ellen Red v2', 'Ellen Blue'],
        ),
      );

      expect(result.targets, isEmpty);
      expect(result.refused.single.reason, SiblingRefusal.sourceCollision);
      expect(result.primaryRefused, SiblingRefusal.sourceCollision);
    });

    test('a picked layout leaves a sibling it does not claim writable', () {
      final primary = mod('Ellen Red', group: 'g1', folders: ['Ellen Red']);
      final sibling = mod('Ellen Blue', group: 'g1', folders: ['Ellen Blue']);

      final result = plan(
        primary: primary,
        library: [primary, sibling],
        incoming: ['Ellen Red v2', 'Ellen Blue', 'previews'],
        primaryIngest: const ModIngest(folders: ['Ellen Red v2']),
      );

      expect(result.targets.single.mod.id, 'Ellen Blue');
      expect(result.primaryRefused, isNull);
    });

    test('a collision between two siblings refuses both', () {
      // The same collision with the primary standing clear of it. Both
      // claimants are refused, so nobody writes the folder they contested.
      final primary = mod('Ellen Red', group: 'g1', folders: ['Ellen Red']);
      final first = mod('Ellen Blue', group: 'g1', folders: ['Ellen Blue']);
      final second = mod('Ellen Cyan', group: 'g1', folders: ['ellen blue']);

      final result = plan(
        primary: primary,
        library: [primary, first, second],
        incoming: ['Ellen Red', 'Ellen Blue'],
      );

      expect(result.targets, isEmpty, reason: 'both claimants are refused');
      expect(
        result.refused.map((r) => r.mod.id),
        containsAll(['Ellen Blue', 'Ellen Cyan']),
      );
      // The primary claims a folder of its own and writes as normal.
      expect(result.primaryRefused, isNull);
    });

    test('a group with no members left leaves the primary to update alone', () {
      final primary = mod('Ellen Red', group: 'g1', folders: ['Ellen Red']);

      expect(
        plan(
          primary: primary,
          library: [primary],
          incoming: ['Ellen Everything v4'],
        ).isEmpty,
        isTrue,
      );
    });
  });

  group('two members claiming one folder', () {
    // Reachable only from recorded names differing in case, against a repack
    // that kept one of them. On its own each member matches, writes, and is
    // silently wrong — which is the thing grouping can see and a per-mod update
    // cannot.
    ModInfo primary() =>
        mod('Ellen Red', group: 'g1', folders: ['Ellen Red']);
    ModInfo shadow() =>
        mod('Ellen Red 2', group: 'g1', folders: ['ellen red']);

    test('both are refused rather than one guessed at', () {
      final result = plan(
        primary: primary(),
        library: [primary(), shadow()],
        incoming: ['Ellen Red', 'Ellen Blue'],
      );

      expect(result.targets, isEmpty);
      expect(result.refused.single.reason, SiblingRefusal.sourceCollision);
    });

    test('being the mod the user pressed the button on is not evidence', () {
      final result = plan(
        primary: primary(),
        library: [primary(), shadow()],
        incoming: ['Ellen Red', 'Ellen Blue'],
      );

      expect(result.primaryRefused, SiblingRefusal.sourceCollision);
    });

    test('an uncontested member in the same archive still proceeds', () {
      final blue = mod('Ellen Blue', group: 'g1', folders: ['Ellen Blue']);

      final result = plan(
        primary: primary(),
        library: [primary(), shadow(), blue],
        incoming: ['Ellen Red', 'Ellen Blue'],
      );

      expect(result.targets.map((t) => t.mod.id), ['Ellen Blue']);
    });
  });


  group('a member that holds a patch over the mod', () {
    test('is a target, and carries the patch files to put back', () {
      final primary = mod('Ellen Red', group: 'g1', folders: ['Ellen Red']);
      final patched = ModInfo(
        id: 'Ellen Blue',
        name: 'Ellen Blue',
        characterId: 'ellen',
        isActive: false,
        origin: const ModOrigin(
          source: 'gamebanana',
          provenance: OriginProvenance.downloaded,
          ingest: ModIngest(
            folders: ['Ellen Blue'],
            siblingGroup: 'g1',
            patchFiles: ['Textures/Body.dds'],
          ),
          downloads: [
            ModDownload(
              modId: archiveModId,
              modIdConfidence: OriginConfidence.exact,
              fileId: installedFileId,
            ),
            ModDownload(
              role: DownloadRole.patch,
              modId: 5100,
              modIdConfidence: OriginConfidence.exact,
            ),
          ],
        ),
      );

      final result = plan(primary: primary, library: [primary, patched]);

      expect(result.targets.single.route.patchFiles, ['Textures/Body.dds']);
    });
  });
}
