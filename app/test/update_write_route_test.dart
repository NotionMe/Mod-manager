import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/installed_file.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_ingest.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/services/patch_record.dart';
import 'package:zenith/services/patch_removal.dart';
import 'package:zenith/services/update_apply/update_write_route.dart';

/// **Which write installs an update into a folder that holds two downloads.**
///
/// A layer's **position** decides it:
///
/// ```
///   the bottom layer updated → write it by layout, then the layers above back on top
///   any layer above it      → place it over what is below, by basename
/// ```
///
/// Layout belongs to the bottom — it decides where files live. Replaying the
/// folder's layout for a *patch* archive writes its files beside the ones they
/// should replace, where the `.ini` goes on loading the base's, nothing errors,
/// and the update appears to have done nothing at all.
///
/// This used to read a **relative** role off a companion record, because the two
/// shapes a mixed folder came in put the same download in different records
/// depending on install order. **That ambiguity is gone**: both orderings are
/// the same stack, so the two groups below — which were the two shapes — now
/// assert the same answers, and `indexOf` is the whole decision.
void main() {
  /// A folder holding the mod with a patch over it. Both install orders produce
  /// this, which is the point.
  ModOrigin mixed({ModIngest? ingest}) => ModOrigin(
        provenance: OriginProvenance.downloaded,
        source: 'gamebanana',
        ingest: ingest ?? const ModIngest(patchFiles: ['Textures/Body.dds']),
        downloads: const [
          ModDownload(modId: 7100, modIdConfidence: OriginConfidence.user),
          ModDownload(
            role: DownloadRole.patch,
            modId: 5100,
            modIdConfidence: OriginConfidence.exact,
          ),
        ],
      );

  test('two patches of one page refuse an update by their key, saying why, and leave the base writable', () {
    final twoOfPage = mixed().withLayerOnTop(const ModDownload(modId: 5100, fileId: 2));

    final route = updateWriteRoute(origin: twoOfPage, subject: const DownloadKey.patch(5100));

    expect(route.kind, UpdateWriteKind.none);
    expect(route.samePageTwice, isTrue);
    expect(updateWriteRoute(origin: twoOfPage, subject: const DownloadKey.base(7100)).kind, UpdateWriteKind.base);
    expect(updateWriteRoute(origin: mixed(), subject: const DownloadKey.patch(9)).samePageTwice, isFalse,
        reason: 'a layer that is not there is refused for that, not this');
  });

  group('a folder that holds a mod and a patch', () {
    test('the bottom layer writes by layout, with the patch set aside', () {
      final route = updateWriteRoute(origin: mixed(), subject: const DownloadKey.base(7100));

      expect(route.kind, UpdateWriteKind.base);
      expect(route.asCompanion, isFalse);
      expect(route.patchFiles, ['Textures/Body.dds']);
    });

    test('the layer above is placed over what is below it', () {
      final route = updateWriteRoute(origin: mixed(), subject: const DownloadKey.patch(5100));

      expect(route.kind, UpdateWriteKind.patch);
      expect(route.asCompanion, isTrue);
    });

    test('install order cannot change either answer', () {
      // The property the stack exists for. Whichever download the user
      // installed first, the record is the same list — so there is no second
      // shape for this function to have an opinion about.
      final byPatchFirst = ModOrigin(
        provenance: OriginProvenance.downloaded,
        source: 'gamebanana',
        ingest: const ModIngest(patchFiles: ['Textures/Body.dds']),
        // Written by "install the patch, then name what it patches": the base
        // is fetched and placed *underneath*, exactly as above.
        downloads: const [
          ModDownload(modId: 7100, modIdConfidence: OriginConfidence.user),
          ModDownload(
            role: DownloadRole.patch,
            modId: 5100,
            modIdConfidence: OriginConfidence.exact,
          ),
        ],
      );

      expect(
        updateWriteRoute(origin: byPatchFirst, subject: const DownloadKey.base(7100)).kind,
        updateWriteRoute(origin: mixed(), subject: const DownloadKey.base(7100)).kind,
      );
      expect(
        updateWriteRoute(origin: byPatchFirst, subject: const DownloadKey.patch(5100)).kind,
        updateWriteRoute(origin: mixed(), subject: const DownloadKey.patch(5100)).kind,
      );
    });

    test('a page that is the base and a patch routes each layer by its place', () {
      // A lone `.ini` fix from the base's own page: one id, two layers.
      final samePage = ModOrigin(
        provenance: OriginProvenance.downloaded,
        source: 'gamebanana',
        ingest: const ModIngest(patchFiles: ['Body.ini']),
        downloads: const [
          ModDownload(modId: 7100, fileId: 1, modIdConfidence: OriginConfidence.exact),
          ModDownload(
            role: DownloadRole.patch,
            modId: 7100,
            fileId: 2,
            modIdConfidence: OriginConfidence.exact,
            files: [InstalledFile(path: 'Body.ini')],
          ),
        ],
      );

      final base = updateWriteRoute(origin: samePage, subject: const DownloadKey.base(7100));
      expect(base.kind, UpdateWriteKind.base);
      expect(
        updateWriteRoute(origin: samePage, subject: const DownloadKey.patch(7100)).kind,
        UpdateWriteKind.patch,
      );
    });

    test('an older record gives the update\'s files to its single patch, which makes it removable', () {
      // Only the folder-wide list names the patch's files. The update puts them back and the single patch takes them all.
      final after = withPlacedPatches(mixed(), {
        'textures/body.dds': const InstalledFile(path: 'Textures/Body.dds', role: InstalledFileRole.replaced),
      });

      expect(removablePatches(after).map((patch) => patch.modId), [5100]);
    });

    test('two patches with no lists of their own still have the folder-wide list put back', () {
      // The folder-wide list cannot say whose each file is, so the update gives none of them files.
      final twoRecordOnly = mixed().withLayerOnTop(const ModDownload(
        modId: 9000,
        modIdConfidence: OriginConfidence.user,
      ));
      final route = updateWriteRoute(origin: twoRecordOnly, subject: const DownloadKey.base(7100));

      expect(route.patchFiles, ['Textures/Body.dds'],
          reason: 'the folder-wide list is still set aside and put back');
      expect(
        updateWriteRoute(origin: mixed(ingest: const ModIngest()), subject: const DownloadKey.base(7100)).patchFiles,
        isEmpty,
        reason: 'with no folder-wide list either, nothing is put back',
      );
    });
  });

  group('a folder that is one download', () {
    final alone = ModOrigin(
      provenance: OriginProvenance.downloaded,
      source: 'gamebanana',
      downloads: const [
        ModDownload(modId: 4001, modIdConfidence: OriginConfidence.exact),
      ],
    );

    test('it is an ordinary update', () {
      final route = updateWriteRoute(origin: alone, subject: const DownloadKey.base(4001));

      expect(route.kind, UpdateWriteKind.base);
      expect(route.asCompanion, isFalse);
      expect(route.patchFiles, isEmpty,
          reason: 'nothing in it is recorded as a patch, so there is nothing '
              'to set aside — and this is the ordinary overwrite');
      expect(route.flattensPatch, isFalse);
    });

    test('a patch with no identity of its own is still set aside', () {
      // A patch written in from a local archive is a layer with no mod page.
      // It is recorded now — the old shape required an identity and therefore
      // recorded nothing at all — and its *files* are what the write needs.
      final route = updateWriteRoute(
        origin: alone.copyWith(
          ingest: const ModIngest(patchFiles: ['Textures/Body.dds']),
          downloads: [
            alone.base!,
            const ModDownload(
              role: DownloadRole.patch,
              files: [InstalledFile(path: 'Textures/Body.dds')],
            ),
          ],
        ),
        subject: const DownloadKey.base(4001),
      );

      expect(route.kind, UpdateWriteKind.base);
      expect(route.patchFiles, ['Textures/Body.dds']);
      expect(route.flattensPatch, isFalse,
          reason: 'the files are on record, so it can be put back');
    });
  });

  group('what it refuses to guess', () {
    test('a subject that is not in the folder is not written', () {
      // A verdict about a mod this folder does not claim to hold. Writing it
      // would overwrite one mod with another.
      expect(
        updateWriteRoute(origin: mixed(), subject: const DownloadKey.base(999)).kind,
        UpdateWriteKind.none,
      );
    });

    test('a folder with no origin block at all', () {
      expect(
        updateWriteRoute(origin: null, subject: const DownloadKey.base(4001)).kind,
        UpdateWriteKind.none,
      );
    });

    test('no subject at all', () {
      // Every layer is addressed by its own id now. Null used to mean "the
      // folder's own", which was the spelling that made one download special.
      expect(
        updateWriteRoute(origin: mixed(), subject: null).kind,
        UpdateWriteKind.none,
      );
    });

    test('a base update with a patch whose files are unrecorded', () {
      // A folder from before the record existed, or one merged by hand. The
      // base update is what the user wants and the snapshot makes it
      // reversible — but nothing can be put back on top, so the caller has to
      // say so.
      final route = updateWriteRoute(
        origin: mixed(ingest: const ModIngest()),
        subject: const DownloadKey.base(7100),
      );

      expect(route.kind, UpdateWriteKind.base);
      expect(route.patchFiles, isEmpty);
      expect(route.flattensPatch, isTrue,
          reason: 'which is the sentence that has to be on screen first');
    });

    test('a folder with the record intact claims nothing of the kind', () {
      expect(
        updateWriteRoute(origin: mixed(), subject: const DownloadKey.base(7100)).flattensPatch,
        isFalse,
      );
    });
  });
}
