import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/installed_file.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_ingest.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/services/folder_contents.dart';
import 'package:zenith/services/patch_removal.dart';

/// **What taking a patch out would do**, decided before anything is touched.
///
/// Each path the patch records goes one of five ways: the copy of the layer under it comes back, it is deleted with
/// nothing under it, it stays because the copy under it was never kept, it stays because a patch above records it too,
/// or it is already gone. Getting the first two backwards deletes the mod.
void main() {
  const baseUid = 'b0000001';

  ModDownload patch({
    required String uid,
    int? modId = 605460,
    List<InstalledFile> files = const [],
  }) =>
      ModDownload(
        role: DownloadRole.patch,
        uid: uid,
        modId: modId,
        modIdConfidence: OriginConfidence.exact,
        versionConfidence: OriginConfidence.exact,
        files: files,
      );

  /// A folder whose bottom layer is the mod, with [patches] written over it.
  ModOrigin origin({List<ModDownload> patches = const []}) => ModOrigin(
        source: 'gamebanana',
        provenance: OriginProvenance.downloaded,
        downloads: [
          const ModDownload(uid: baseUid, modId: 585282, modIdConfidence: OriginConfidence.exact),
          ...patches,
        ],
      );

  /// The comparison keys are lower-cased, as everywhere the loader's case-insensitivity is respected.
  FolderContents folder(List<String> paths) => FolderContents(
        files: {for (final p in paths) p.toLowerCase()},
        actualPaths: {for (final p in paths) p.toLowerCase(): p},
      );

  InstalledFile added(String path) => InstalledFile(path: path, role: InstalledFileRole.added);
  InstalledFile replaced(String path) => InstalledFile(path: path, role: InstalledFileRole.replaced);

  test('a file the patch added is deleted', () {
    final top = patch(uid: 'a0000001', files: [added('ellen_patch.ini')]);
    final plan = planPatchRemoval(
      origin: origin(patches: [top]),
      patch: top,
      onDisk: folder(['ellen_patch.ini']),
      held: const {},
    );

    expect(plan.delete, ['ellen_patch.ini']);
    expect(plan.restore, isEmpty);
    expect(plan.unrecoverable, isEmpty);
  });

  test("a file the patch wrote over gets the mod's own copy back, not deleted", () {
    // Deleting this would take the mod's own file with the patch and leave a hole where a texture used to be.
    final top = patch(uid: 'a0000001', files: [replaced('Textures/Body.dds')]);
    final plan = planPatchRemoval(
      origin: origin(patches: [top]),
      patch: top,
      onDisk: folder(['Textures/Body.dds']),
      held: const {(baseUid, 'textures/body.dds')},
    );

    expect(plan.restore, ['Textures/Body.dds']);
    expect(plan.delete, isEmpty);
  });

  test('a file with no copy kept under it is left where it is', () {
    // A folder whose store could not be written. Deleting it leaves a hole; leaving it keeps a patched file in a
    // folder that no longer claims to be patched, and the user is told.
    final top = patch(uid: 'a0000001', files: [replaced('Textures/Body.dds')]);
    final plan = planPatchRemoval(
      origin: origin(patches: [top]),
      patch: top,
      onDisk: folder(['Textures/Body.dds']),
      held: const {},
    );

    expect(plan.unrecoverable, ['Textures/Body.dds']);
    expect(plan.delete, isEmpty);
    expect(plan.restore, isEmpty);
    expect(plan.leavesPatchBehind, isTrue);
  });

  test('a recorded file the user deleted themselves is reported, not restored', () {
    // The record says what the app wrote, so a path that is gone is an edit rather than damage.
    final top = patch(uid: 'a0000001', files: [replaced('Body.dds'), added('extra.ini')]);
    final plan = planPatchRemoval(
      origin: origin(patches: [top]),
      patch: top,
      onDisk: folder(const []),
      held: const {(baseUid, 'body.dds')},
    );

    expect(plan.gone, ['Body.dds', 'extra.ini']);
    expect(plan.restore, isEmpty);
    expect(plan.delete, isEmpty);
    expect(plan.touchesFiles, isFalse);
  });

  test('paths are matched case-insensitively and acted on as the disk spells them', () {
    // The path that reaches `File` has to be the real spelling or it deletes nothing on Linux.
    final top = patch(uid: 'a0000001', files: [added('Textures/BodyA.dds')]);
    final plan = planPatchRemoval(
      origin: origin(patches: [top]),
      patch: top,
      onDisk: folder(['textures/bodya.dds']),
      held: const {},
    );

    expect(plan.delete, ['textures/bodya.dds']);
  });

  group('a patch with another above or below it', () {
    final lower = patch(uid: 'a0000001', modId: 111, files: [added('Glow.dds'), replaced('Body.dds')]);
    final upper = patch(uid: 'a0000002', modId: 222, files: [added('Glow.dds')]);

    test('a middle patch whose files are all covered changes nothing on disk, and still has copies to drop', () {
      final middle = patch(uid: 'a0000001', modId: 111, files: [added('Glow.dds')]);
      final plan = planPatchRemoval(
        origin: origin(patches: [middle, upper]),
        patch: middle,
        onDisk: folder(['Glow.dds']),
        held: const {('a0000001', 'glow.dds')},
      );

      expect(plan.covered, ['Glow.dds']);
      expect(plan.touchesFiles, isFalse);
      expect(plan.isEmpty, isFalse, reason: 'its own copy leaves its store, so the removal is not a no-op');
    });

    test("a file the top patch added comes back as the lower patch's, not deleted", () {
      // `added` says the base has no version; the patch below has one, and it is what the folder held before.
      final plan = planPatchRemoval(
        origin: origin(patches: [lower, upper]),
        patch: upper,
        onDisk: folder(['Glow.dds', 'Body.dds']),
        held: const {('a0000001', 'glow.dds'), (baseUid, 'body.dds')},
      );

      expect(plan.restore, ['Glow.dds']);
      expect(plan.delete, isEmpty);
    });

    test('a page-less patch is planned the same way', () {
      final dragged = patch(uid: 'a0000003', modId: null, files: [added('Glow.dds')]);
      final plan = planPatchRemoval(
        origin: origin(patches: [lower, dragged]),
        patch: dragged,
        onDisk: folder(['Glow.dds', 'Body.dds']),
        held: const {('a0000001', 'glow.dds')},
      );

      expect(plan.restore, ['Glow.dds']);
    });
  });

  group('what it refuses to plan', () {
    test('a patch this folder does not record', () {
      final plan = planPatchRemoval(
        origin: origin(patches: [patch(uid: 'a0000001', files: [added('a.ini')])]),
        patch: patch(uid: 'a9999999', modId: 999999, files: [added('a.ini')]),
        onDisk: folder(['a.ini']),
        held: const {},
      );

      expect(plan.isEmpty, isTrue);
    });

    test('a patch with no file registry', () {
      // A folder merged by hand has no way to tell the patch's files from the mod's, and guessing would delete the mod.
      final bare = patch(uid: 'a0000001');
      final plan = planPatchRemoval(
        origin: origin(patches: [bare]),
        patch: bare,
        onDisk: folder(['a.ini']),
        held: const {},
      );

      expect(plan.isEmpty, isTrue);
    });

    test('the bottom layer, which is what the folder is', () {
      final folderOrigin = origin(patches: [patch(uid: 'a0000001', files: [added('b.ini')])]);
      final plan = planPatchRemoval(
        origin: folderOrigin,
        patch: folderOrigin.downloads.first.copyWith(files: [added('a.ini')]),
        onDisk: folder(['a.ini']),
        held: const {},
      );

      expect(plan.isEmpty, isTrue);
    });

    test('a folder with no origin block', () {
      expect(
        planPatchRemoval(
          origin: null,
          patch: patch(uid: 'a0000001', files: [added('a.ini')]),
          onDisk: folder(const []),
          held: const {},
        ).isEmpty,
        isTrue,
      );
    });
  });

  group('which patches offer the action at all', () {
    test('every layer whose files are known, with a page or not, topmost first', () {
      final origins = origin(patches: [
        patch(uid: 'a0000001', modId: 111, files: [added('a.ini')]),
        patch(uid: 'a0000002', modId: 222),
        patch(uid: 'a0000003', modId: null, files: [added('c.ini')]),
        patch(uid: 'a0000004', modId: 333, files: [added('b.ini')]),
      ]);

      expect(removablePatches(origins).map((c) => c.uid), ['a0000004', 'a0000003', 'a0000001']);
    });

    test('never the bottom layer, however the folder was assembled', () {
      // A patch-shaped folder nobody has named a base for: its only layer is at the bottom, so there is nothing here to
      // take out. What a user wants there is deleting the mod, which already exists.
      expect(
        removablePatches(ModOrigin(
          source: 'gamebanana',
          provenance: OriginProvenance.downloaded,
          ingest: const ModIngest(patchShaped: true),
          downloads: [patch(uid: 'a0000001', files: [added('a.ini')])],
        )),
        isEmpty,
      );
      expect(removablePatches(null), isEmpty);
    });

    test('of two patches from one page, each is its own layer', () {
      final first = patch(uid: 'a0000001', files: [added('a.ini')]);
      final second = patch(uid: 'a0000002', files: [added('b.ini')]);
      final folderOrigin = origin(patches: [first, second]);

      expect(layerIn(folderOrigin, first)?.uid, 'a0000001');
      expect(layerIn(folderOrigin, second)?.uid, 'a0000002');
    });
  });
}
