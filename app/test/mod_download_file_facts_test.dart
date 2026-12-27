import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/gamebanana/gamebanana.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/services/origin_resolution.dart';
import 'package:zenith/services/patch_record.dart';

/// A layer's `file_name` and `file_uploaded_at`: what "You have" names the installed file by once its author deletes
/// it from the page. They travel with `file_id`, so every write that changes which file the layer holds sets or clears
/// them with it.
void main() {
  final uploaded = DateTime.utc(2026, 3, 1, 12);
  final recorded = ModDownload(
    uid: 'aaaaaaaa',
    modId: 7,
    modIdConfidence: OriginConfidence.exact,
    fileId: 70,
    versionLabel: 'White hair ver.',
    fileName: 'ellen_v1.zip',
    fileUploadedAt: uploaded,
    versionConfidence: OriginConfidence.exact,
  );

  group('the sidecar', () {
    test('round-trips both', () {
      final json = recorded.toJson();
      expect(json, containsPair('file_name', 'ellen_v1.zip'));
      expect(json, containsPair('file_uploaded_at', '2026-03-01T12:00:00.000Z'));
      expect(ModDownload.fromJson(json, index: 0), recorded);
    });

    test('a layer an older build wrote reads with neither, and writes neither back', () {
      final old = ModDownload.fromJson(const {'role': 'base', 'mod_id': 7, 'file_id': 70}, index: 0)!;
      expect(old.fileName, isNull);
      expect(old.fileUploadedAt, isNull);
      expect(old.toJson().keys, isNot(contains('file_name')));
      expect(old.toJson().keys, isNot(contains('file_uploaded_at')));
    });

    test('a value of the wrong shape is read as none', () {
      final odd = ModDownload.fromJson(const {'file_name': 3, 'file_uploaded_at': 'not a date'}, index: 0)!;
      expect(odd.fileName, isNull);
      expect(odd.fileUploadedAt, isNull);
    });

    test('equality sees both', () {
      expect(recorded.withFileFacts(fileName: 'other.zip', fileUploadedAt: uploaded), isNot(recorded));
      expect(recorded.withFileFacts(fileName: 'ellen_v1.zip', fileUploadedAt: null), isNot(recorded));
      expect(recorded.copyWith(), recorded);
    });
  });

  group('the writes', () {
    test('a file taken replaces all five of its facts, clearing what the new file lacks', () {
      final next = recorded.withFile(
        GbFile(idRow: 71, file: 'ellen_v2.zip', version: '2.0', description: 'Black hair', dateAdded: DateTime.utc(2026, 5)),
        confidence: OriginConfidence.user,
      );
      expect(
        (next.fileId, next.version, next.versionLabel, next.fileName, next.fileUploadedAt, next.versionConfidence),
        (71, '2.0', 'Black hair', 'ellen_v2.zip', DateTime.utc(2026, 5), OriginConfidence.user),
      );
      final bare = next.withFile(const GbFile(idRow: 72), confidence: OriginConfidence.user);
      expect((bare.version, bare.versionLabel, bare.fileName, bare.fileUploadedAt), (null, null, null, null),
          reason: "the old file's facts would describe a file the layer no longer holds");
      expect((bare.uid, bare.modId, bare.name), (next.uid, next.modId, next.name), reason: 'the rest of the layer stays');
      expect(identical(recorded.withFile(null, confidence: OriginConfidence.user), recorded), isTrue,
          reason: 'no file taken leaves the layer as it is');
    });

    test('an update replaces both with the new file, and clears them when it has none', () {
      final next = recorded.updatedTo(
        modId: 7,
        file: GbFile(idRow: 71, file: 'ellen_v2.zip', dateAdded: DateTime.utc(2026, 5, 1)),
      );
      expect(next.fileName, 'ellen_v2.zip');
      expect(next.fileUploadedAt, DateTime.utc(2026, 5, 1));
      final unnamed = recorded.updatedTo(modId: 7, file: const GbFile(idRow: 72));
      expect(unnamed.fileName, isNull, reason: "the old file's name would describe a file the layer no longer holds");
      expect(unnamed.fileUploadedAt, isNull);
      expect(unnamed.versionLabel, isNull);
    });

    test('a rebind to another mod clears them; the same mod keeps them', () {
      final rebound = recorded.boundTo(modId: 8, confidence: OriginConfidence.user);
      expect(rebound.fileName, isNull);
      expect(rebound.fileUploadedAt, isNull);
      final same = recorded.boundTo(modId: 7, confidence: OriginConfidence.user);
      expect(same.fileName, 'ellen_v1.zip');
      expect(same.fileUploadedAt, uploaded);
    });

    test('"I don\'t know which file" clears them with the file id', () {
      final dated = recorded.withDateOnly(DateTime.utc(2026, 1, 1));
      expect(dated.fileId, isNull);
      expect(dated.fileName, isNull);
      expect(dated.fileUploadedAt, isNull);
    });

    test('the uid, baseline and dismissal writes keep them', () {
      expect(recorded.withUid('bbbbbbbb').fileName, 'ellen_v1.zip');
      expect(recorded.withVersionBaseline(OriginConfidence.user, null).fileUploadedAt, uploaded);
      expect(recorded.copyWith(updatesDismissedUntil: uploaded).withUpdatesUndismissed().fileName, 'ellen_v1.zip');
    });

    test("the tracking dialog's pick records the picked file's, and clears the old ones when it lists none", () {
      final origin = ModOrigin(provenance: OriginProvenance.importedFolder, downloads: [recorded]);
      final picked = OriginResolution.pickFile(
        origin,
        modId: 7,
        file: GbFile(idRow: 71, file: 'ellen_v2.zip', dateAdded: DateTime.utc(2026, 5, 1)),
        exact: false,
      )!;
      expect(picked.base?.fileName, 'ellen_v2.zip');
      expect(picked.base?.fileUploadedAt, DateTime.utc(2026, 5, 1));
      final bare = OriginResolution.pickFile(origin, modId: 7, file: const GbFile(idRow: 72), exact: false)!;
      expect(bare.base?.fileName, isNull);
      expect(bare.base?.fileUploadedAt, isNull);
    });

    test("picking a file with no version or variant text keeps none of the old file's", () {
      final labelled = ModOrigin(
        provenance: OriginProvenance.importedFolder,
        downloads: [recorded.copyWith(version: '1.0')],
      );
      final picked = OriginResolution.pickFile(
        labelled,
        modId: 7,
        file: GbFile(idRow: 71, file: 'ellen_v2.zip', dateAdded: DateTime.utc(2026, 5, 1)),
        exact: false,
      )!;
      expect(picked.base?.version, isNull);
      expect(picked.base?.versionLabel, isNull, reason: '"You have" would show it under the new file\'s name');
      expect(picked.base?.fileName, 'ellen_v2.zip');
    });

    test('re-picking the file on record keeps its version and label where the row has none, so nothing changes', () {
      final origin = ModOrigin(
        provenance: OriginProvenance.importedFolder,
        downloads: [recorded.copyWith(version: '1.0')],
      );
      // The author blanked the row's version and description since the install.
      final rePicked = OriginResolution.pickFile(
        origin,
        modId: 7,
        file: GbFile(idRow: 70, file: 'ellen_v1.zip', dateAdded: uploaded),
        exact: false,
      )!;
      expect((rePicked.base?.version, rePicked.base?.versionLabel), ('1.0', 'White hair ver.'),
          reason: 'the label is what the check matches a successor by once the file is deleted');
      expect(rePicked, origin, reason: 'with nothing else different, the tracking dialog has nothing to save');

      final relabelled = OriginResolution.pickFile(
        origin,
        modId: 7,
        file: GbFile(idRow: 70, file: 'ellen_v1.zip', description: 'White hair', dateAdded: uploaded),
        exact: false,
      )!;
      expect((relabelled.base?.version, relabelled.base?.versionLabel), ('1.0', 'White hair'),
          reason: "text the row does have is the page's current word on the file");
    });

    test("a file the bulk pass works out keeps none of a previous file's facts either", () {
      final unknown = ModOrigin(
        provenance: OriginProvenance.importedFolder,
        downloads: [recorded.copyWith(version: '1.0', versionConfidence: OriginConfidence.unknown)],
      );
      final inferred = OriginResolution.inferFile(unknown, modId: 7, file: const GbFile(idRow: 71))!;
      expect(
        (inferred.base?.fileId, inferred.base?.version, inferred.base?.versionLabel, inferred.base?.fileName),
        (71, null, null, null),
      );
      expect(inferred.base?.versionConfidence, OriginConfidence.inferred);
    });

    test("a patch's layer carries its file's name, upload date and the dismissal it was handed", () {
      final layer = PatchIdentity(
        modId: 9,
        file: GbFile(idRow: 90, file: 'fix.zip', dateAdded: uploaded),
        updatesDismissedUntil: DateTime.utc(2026, 5, 1),
      ).layer;
      expect(layer.fileId, 90);
      expect(layer.fileName, 'fix.zip');
      expect(layer.fileUploadedAt, uploaded);
      expect(layer.updatesDismissedUntil, DateTime.utc(2026, 5, 1));
      expect(layer.versionConfidence, OriginConfidence.exact);
    });
  });
}
