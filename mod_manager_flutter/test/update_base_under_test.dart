import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/gamebanana/gb_file.dart';
import 'package:mod_manager_flutter/models/installed_file.dart';
import 'package:mod_manager_flutter/models/mod_download.dart';
import 'package:mod_manager_flutter/models/mod_ingest.dart';
import 'package:mod_manager_flutter/models/mod_origin.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/services/archive_service.dart';
import 'package:mod_manager_flutter/services/mod_rollback.dart';
import 'package:mod_manager_flutter/services/origin_write.dart';
import 'package:mod_manager_flutter/services/update_apply/update_applier.dart';
import 'package:mod_manager_flutter/services/update_apply/update_prepare.dart';
import 'package:mod_manager_flutter/services/update_apply/update_write.dart';
import 'package:path/path.dart' as p;

import 'support/recording_service.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// A base written **under** a folder whose record names none (`UpdateRequest.baseUnder`): the base's kept files are
/// filed under the uid the caller made, and the record after the files inserts the base under the folder's own layer
/// with that uid (`docs/applying-updates.md` §6).
void main() {
  const modName = 'Patch';
  const ownUid = '0aa00001';
  const baseUid = '0bb00001';

  late TempLibrary temp;
  late RecordingService service;
  late ProviderContainer container;
  late Directory archives;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_base_under_');
    service = RecordingService(temp);
    container = testContainer(overrides: service.overrides);
    addTearDown(container.dispose);
    archives = Directory(p.join(temp.root.path, 'archives'))..createSync();
  });

  File zip(String name, Map<String, String> files) {
    final archive = Archive();
    for (final entry in files.entries) {
      final bytes = entry.value.codeUnits;
      archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
    }
    return File(p.join(archives.path, name))..writeAsBytesSync(ZipEncoder().encode(archive));
  }

  /// The base's archive: its own `.ini`, the texture the patch replaces, and one the patch doesn't have.
  File baseArchive() => zip('base.zip', {'Base/Base.ini': 'base ini', 'Base/Body.dds': 'base body', 'Base/Face.dds': 'face'});

  /// The folder holding only the patch: an `.ini` of its own and the texture it replaces.
  void patchFolder() {
    temp.write(modName, 'Patch.ini', 'patch ini');
    temp.write(modName, 'Body.dds', 'patch body');
  }

  /// The patch's own download as the folder's one layer: its page, its file, its uid, its files, and a sibling group.
  ModOrigin oneLayer() => ModOrigin(
        provenance: OriginProvenance.downloaded,
        source: 'gamebanana',
        ingest: const ModIngest(folders: ['Patch'], siblingGroup: 'patch-archive.zip'),
        downloads: [
          ModDownload(
            uid: ownUid,
            modId: 200,
            modIdConfidence: OriginConfidence.exact,
            fileId: 20,
            versionConfidence: OriginConfidence.exact,
            files: const [
              InstalledFile(path: 'Patch.ini', bytes: 9, role: InstalledFileRole.added),
              InstalledFile(path: 'Body.dds', bytes: 10, role: InstalledFileRole.added),
            ],
          ),
        ],
      );

  /// Prepares and writes the base archive into the folder, as the named base does: no origin on the request's mod,
  /// every file of the folder as the patch.
  Future<UpdateReport> writeBase({
    BaseUnder? baseUnder,
    File? archive,
    List<String> patchFiles = const ['Patch.ini', 'Body.dds'],
  }) async {
    final request = UpdateRequest(
      mod: ModInfo(id: modName, name: modName, characterId: 'ellen', isActive: false),
      modsPath: temp.mods.path,
      remoteModId: 100,
      file: GbFile(idRow: 7, file: 'base.zip'),
      patchFiles: patchFiles,
      asCompanion: true,
    );
    final prepared = await prepareUpdate(container, request, archive: archive ?? baseArchive());
    expect(prepared, isA<PreparedFolders>());
    final ready = prepared as PreparedFolders;
    addTearDown(() => ArchiveService.deleteExtraction([?ready.unpacked.root?.path]));
    return writeUpdate(container, ready, targets: [ready.primary], baseUnder: baseUnder);
  }

  BaseUnder under() => (uid: baseUid, template: const ModDownload(name: 'Base page'));

  /// Every file under the folder, the sidecar and the layers' stores included, by path, as bytes.
  Map<String, List<int>> everything() {
    final root = temp.modFolder(modName);
    return {
      for (final file in root.listSync(recursive: true).whereType<File>())
        p.relative(file.path, from: root.path): file.readAsBytesSync(),
    };
  }

  String store(String uid, String relative) => '.zzz-mod-manager/layers/$uid/$relative.orig';

  test("the base's file under one the folder puts back is kept under the given uid, and nothing under the folder's own",
      () async {
    patchFolder();
    await temp.writeOrigin(modName, oneLayer());

    final report = await writeBase(baseUnder: under());

    expect(report.applied.single.result.success, isTrue);
    expect(temp.read(modName, 'Body.dds'), 'patch body', reason: "the folder's file goes back over the base's");
    expect(temp.read(modName, store(baseUid, 'Body.dds')), 'base body',
        reason: 'keyed by the bottom layer at the write, it would be under the patch, and Take out would give back nothing');
    expect(Directory(p.join(temp.modFolder(modName).path, '.zzz-mod-manager', 'layers', ownUid)).existsSync(), isFalse);
  });

  test('the record inserts the base under the folder\'s own layer, and taking that layer out gives back the base\'s file',
      () async {
    patchFolder();
    await temp.writeOrigin(modName, oneLayer());

    final report = await writeBase(baseUnder: under());
    expect(report.applied.single.recorded, OriginWriteResult.written);

    final origin = temp.originOf(modName)!;
    expect(origin.downloads, hasLength(2), reason: "today's withBase would have written over the folder's own layer");
    final base = origin.downloads[0];
    expect(base.uid, baseUid);
    expect(base.modId, 100);
    expect(base.name, 'Base page');
    expect(base.fileId, 7);
    expect(base.modIdConfidence, OriginConfidence.exact);
    expect(base.versionConfidence, OriginConfidence.exact);
    expect(base.files.map((f) => f.path), unorderedEquals(['Base.ini', 'Body.dds', 'Face.dds']));

    final own = origin.downloads[1];
    expect(own.uid, ownUid);
    expect(own.modId, 200);
    expect(own.fileId, 20);
    expect({for (final f in own.files) f.path: f.role}, {
      'Body.dds': InstalledFileRole.replaced,
      'Patch.ini': InstalledFileRole.added,
    });
    expect(origin.ingest?.patchShaped, isTrue);
    expect(origin.ingest?.siblingGroup, isNull, reason: 'the group named the archive no longer at the bottom');
    expect(origin.ingest?.folders, ['Base'], reason: "the base's layout is what the next update replays");

    final mod = ModInfo(id: modName, name: modName, characterId: 'ellen', isActive: false, origin: origin);
    final removal = await preparePatchRemoval(container, mod: mod, patch: own);
    final removed = await writePatchRemoval(container, removal!);
    expect(removed.success, isTrue);
    expect(temp.read(modName, 'Body.dds'), 'base body');
    expect(temp.has(modName, 'Patch.ini'), isFalse);
  });

  test("a put-back file whose case differs from the base's goes over the base's file, which is kept", () async {
    temp.write(modName, 'Ellen.ini', 'patch ini');

    await writeBase(
      baseUnder: under(),
      archive: zip('base.zip', {'Base/ellen.ini': 'base ini', 'Base/Body.dds': 'base body'}),
      patchFiles: const ['Ellen.ini'],
    );

    final inis = [
      for (final entry in temp.modFolder(modName).listSync())
        if (p.basename(entry.path).endsWith('.ini')) p.basename(entry.path),
    ];
    expect(inis, ['ellen.ini'], reason: "one .ini, written over the base's, not a second beside it");
    expect(temp.read(modName, 'ellen.ini'), 'patch ini');
    final own = temp.originOf(modName)!.downloads[1];
    expect({for (final f in own.files) f.path: f.role}, {'ellen.ini': InstalledFileRole.replaced});
    expect(temp.read(modName, store(baseUid, 'ellen.ini')), 'base ini');
  });

  test('a folder with no record gains two layers, the base under the given uid and its own above with one of its own',
      () async {
    patchFolder();

    await writeBase(baseUnder: under());

    final origin = temp.originOf(modName)!;
    expect(origin.downloads, hasLength(2));
    expect(origin.downloads[0].uid, baseUid);
    expect(origin.downloads[0].modId, 100);
    expect(origin.downloads[1].uid, isNotNull);
    expect(origin.downloads[1].uid, isNot(baseUid));
    expect(origin.downloads[1].files.map((f) => f.path), unorderedEquals(['Patch.ini', 'Body.dds']));
    expect(origin.ingest?.patchShaped, isTrue);
    expect(temp.read(modName, store(baseUid, 'Body.dds')), 'base body');
  });

  test('without a base under, an absent base is written over the bottom layer as before, its files kept under that uid',
      () async {
    patchFolder();
    await temp.writeOrigin(modName, oneLayer());

    final report = await writeBase();

    expect(report.applied.single.recorded, OriginWriteResult.written);
    final origin = temp.originOf(modName)!;
    expect(origin.downloads, hasLength(1), reason: 'the bottom layer is replaced, not pushed up');
    expect(origin.downloads.single.uid, ownUid);
    expect(origin.downloads.single.modId, 100);
    expect(origin.ingest?.siblingGroup, 'patch-archive.zip');
    expect(temp.read(modName, store(ownUid, 'Body.dds')), 'base body');
  });

  test('a record that is refused is reported, and the write still reads as landed', () async {
    patchFolder();
    await temp.writeOrigin(modName, oneLayer());
    service.failOriginWrites = true;

    final report = await writeBase(baseUnder: under());

    final applied = report.applied.single;
    expect(applied.result.success, isTrue);
    expect(applied.recorded, OriginWriteResult.writeFailed);
    expect(report.outcome.changed, isTrue);
    expect(temp.read(modName, 'Base.ini'), 'base ini');
  });

  group('a record that cannot take a base under it refuses the write with nothing changed', () {
    /// Writes with a base under, expects its own refusal, and that no file under the folder changed.
    Future<void> refused() async {
      final before = everything();

      final report = await writeBase(baseUnder: under());

      final applied = report.applied.single;
      expect(applied.result.failure, UpdateApplyFailure.baseUnderRefused,
          reason: "not the layout refusal, whose card says the new files couldn't be placed");
      expect(applied.recorded, isNull, reason: 'no record is attempted for a write that did not land');
      expect(report.outcome.changed, isFalse);
      final after = everything();
      expect(after.keys, unorderedEquals(before.keys), reason: 'no file came or went, the stores included');
      for (final entry in before.entries) {
        expect(after[entry.key], entry.value, reason: '${entry.key} changed');
      }
      expect(temp.snapshotsOf(modName), isEmpty, reason: 'refused before the snapshot');
      expect(Directory(p.join(temp.modFolder(modName).path, '.zzz-mod-manager', 'layers', baseUid)).existsSync(), isFalse);
    }

    test('a stack of two layers, which already has its base', () async {
      patchFolder();
      temp.write(modName, '.zzz-mod-manager/layers/$ownUid/Body.dds.orig', 'old base body');
      final own = oneLayer();
      await temp.writeOrigin(
        modName,
        own.copyWith(downloads: [
          const ModDownload(
            uid: '0cc00001',
            modId: 300,
            modIdConfidence: OriginConfidence.exact,
            fileId: 30,
            versionConfidence: OriginConfidence.exact,
            files: [InstalledFile(path: 'Body.dds', bytes: 13, role: InstalledFileRole.added)],
          ),
          ...own.downloads,
        ]),
      );

      await refused();
    });
  });

  test("one layer of the base's own page gets the base under it as a layer of its own, and taking it out gives back the base's file",
      () async {
    patchFolder();
    final own = oneLayer();
    await temp.writeOrigin(modName, own.copyWith(downloads: [own.downloads.single.copyWith(modId: 100)]));

    final report = await writeBase(baseUnder: under());

    expect(report.applied.single.result.success, isTrue, reason: 'a base and a patch of one page are two layers');
    expect(report.applied.single.recorded, OriginWriteResult.written);
    final origin = temp.originOf(modName)!;
    expect(origin.downloads, hasLength(2), reason: 'withBase would have written the base over the folder\'s own layer');
    final base = origin.downloads[0];
    final patch = origin.downloads[1];
    expect((base.uid, base.modId, base.fileId), (baseUid, 100, 7));
    expect((patch.uid, patch.modId, patch.fileId), (ownUid, 100, 20), reason: "the folder's own layer keeps its uid");
    expect({for (final f in patch.files) f.path: f.role}, {
      'Body.dds': InstalledFileRole.replaced,
      'Patch.ini': InstalledFileRole.added,
    });
    expect(temp.read(modName, store(baseUid, 'Body.dds')), 'base body',
        reason: "the base's file is kept under the base's uid, not the patch's");
    expect(Directory(p.join(temp.modFolder(modName).path, '.zzz-mod-manager', 'layers', ownUid)).existsSync(), isFalse);

    final mod = ModInfo(id: modName, name: modName, characterId: 'ellen', isActive: false, origin: origin);
    final removal = await preparePatchRemoval(container, mod: mod, patch: patch);
    final removed = await writePatchRemoval(container, removal!);
    expect(removed.success, isTrue);
    expect(temp.read(modName, 'Body.dds'), 'base body');
    expect(temp.has(modName, 'Patch.ini'), isFalse);
    expect(temp.originOf(modName)!.downloads.single.uid, baseUid);
  });

  group('the check before a write and the write refuse the same placements', () {
    final cases = <({String name, Map<String, String> base, bool refused})>[
      (name: 'one place for each file', base: {'Base/Base.ini': 'ini', 'Base/Body.dds': 'body'}, refused: false),
      (name: 'two places for one file', base: {'Base/A/Body.dds': 'a', 'Base/B/Body.dds': 'b', 'Base/Base.ini': 'ini'}, refused: true),
    ];
    for (final c in cases) {
      test(c.name, () async {
        patchFolder();
        await temp.writeOrigin(modName, oneLayer());
        final request = UpdateRequest(
          mod: ModInfo(id: modName, name: modName, characterId: 'ellen', isActive: false),
          modsPath: temp.mods.path,
          remoteModId: 100,
          file: GbFile(idRow: 7, file: 'base.zip'),
          patchFiles: const ['Patch.ini', 'Body.dds'],
        );
        final ready = await prepareUpdate(container, request, archive: zip('${c.name}.zip', c.base)) as PreparedFolders;
        addTearDown(() => ArchiveService.deleteExtraction([?ready.unpacked.root?.path]));

        expect(placementOverBase(ready.primary.preview, request.patchFiles).needsChoice, c.refused);
        final report = await writeUpdate(container, ready, targets: [ready.primary], baseUnder: under());
        final result = report.applied.single.result;
        expect(result.success, !c.refused);
        if (c.refused) {
          expect(result.failure, UpdateApplyFailure.layout);
          expect(temp.read(modName, 'Body.dds'), 'patch body', reason: 'refused before the folder was touched');
          expect(temp.originOf(modName)!.downloads, hasLength(1));
          expect(report.applied.single.recorded, isNull, reason: 'no record is attempted for a write that did not land');
        }
      });
    }
  });
}
