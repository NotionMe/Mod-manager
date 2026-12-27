import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/gamebanana/gb_file.dart';
import 'package:mod_manager_flutter/models/installed_file.dart';
import 'package:mod_manager_flutter/models/mod_download.dart';
import 'package:mod_manager_flutter/models/mod_origin.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/services/archive_service.dart';
import 'package:mod_manager_flutter/services/mod_rollback.dart';
import 'package:mod_manager_flutter/services/origin_write.dart';
import 'package:mod_manager_flutter/services/patch_over_base.dart';
import 'package:mod_manager_flutter/services/update_apply/update_applier.dart';
import 'package:mod_manager_flutter/services/update_apply/update_prepare.dart';
import 'package:path/path.dart' as p;

import 'support/recording_service.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// Counts the origin writes, which a new folder made base first makes once.
class _CountingService extends RecordingService {
  _CountingService(super.temp, {super.freeSpace});

  final List<String> originWrites = [];

  @override
  Future<OriginWriteResult> updateModOrigin(String modName, ModOrigin? Function(ModOrigin? current) update) {
    originWrites.add(modName);
    return super.updateModOrigin(modName, update);
  }
}

/// The install's new folder made base first (`ModManagerService.importPatchOverBase`): the base by its layout, the
/// patch over it with the base's replaced files kept under the base's uid, one record after the files, and the folder
/// removed when any of it fails (`docs/applying-updates.md`, An install makes its folder base first).
void main() {
  const modName = 'Ellen Fix';

  late TempLibrary temp;
  late _CountingService service;
  late ProviderContainer container;
  late Directory scratch;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_over_base_');
    service = _CountingService(temp);
    container = testContainer(overrides: service.overrides);
    addTearDown(container.dispose);
    scratch = Directory(p.join(temp.root.path, 'scratch'))..createSync();
  });

  File zip(String name, Map<String, String> files) {
    final archive = Archive();
    for (final entry in files.entries) {
      final bytes = entry.value.codeUnits;
      archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
    }
    return File(p.join(scratch.path, name))..writeAsBytesSync(ZipEncoder().encode(archive));
  }

  /// A folder of the patch's unpack, holding [files].
  String patchSource(String name, Map<String, String> files) {
    final root = p.join(scratch.path, 'patch', name);
    for (final entry in files.entries) {
      File(p.join(root, entry.key))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(entry.value);
    }
    return root;
  }

  /// The base's archive unpacked and previewed for a folder that does not exist yet, as the install's fetch does.
  Future<UpdatePreview> basePreview(Map<String, String> files) async {
    final request = UpdateRequest(
      mod: ModInfo(id: modName, name: modName, characterId: 'ellen', isActive: false),
      modsPath: temp.mods.path,
      remoteModId: 100,
      file: const GbFile(idRow: 7, file: 'base.zip'),
      patchFiles: const [],
      asCompanion: true,
    );
    final prepared = await prepareUpdate(container, request, archive: zip('base.zip', files));
    expect(prepared, isA<PreparedFolders>());
    final ready = prepared as PreparedFolders;
    addTearDown(() => ArchiveService.deleteExtraction([?ready.unpacked.root?.path]));
    return ready.primary.preview;
  }

  const baseRecord = ModDownload(modId: 100, modIdConfidence: OriginConfidence.user, name: 'Ellen Maid');
  const patchLayer = ModDownload(
    modId: 200,
    modIdConfidence: OriginConfidence.exact,
    name: 'Ellen Fix page',
    fileId: 20,
    versionConfidence: OriginConfidence.exact,
  );

  Future<PatchOverBaseResult> make(UpdatePreview base, Map<String, String> sources, {String name = modName}) =>
      service.importPatchOverBase(
        name,
        base: base,
        baseRecord: baseRecord,
        baseFile: const GbFile(idRow: 7, file: 'base.zip'),
        baseMd5: 'md5-of-base',
        patchSources: sources,
        patchLayer: patchLayer,
        knownCharacter: 'ellen',
      );

  Map<String, String> baseFiles() => {'Base/Base.ini': 'base ini', 'Base/Body.dds': 'base body', 'Base/Face.dds': 'face'};

  test('the folder is the base with the patch over it, the base\'s replaced file kept under its uid, recorded once',
      () async {
    final base = await basePreview(baseFiles());
    final source = patchSource('Ellen Fix', {'Patch.ini': 'patch ini', 'Body.dds': 'patch body'});

    final result = await make(base, {source: ''});

    expect(result, isA<PatchOverBaseMade>());
    expect(temp.read(modName, 'Base.ini'), 'base ini');
    expect(temp.read(modName, 'Face.dds'), 'face');
    expect(temp.read(modName, 'Body.dds'), 'patch body', reason: 'where both have a file, the patch wins');
    expect(temp.read(modName, 'Patch.ini'), 'patch ini');

    final origin = temp.originOf(modName)!;
    expect(service.originWrites.where((name) => name == modName), hasLength(1),
        reason: 'one record, after the files');
    expect(origin.downloads, hasLength(2));
    final [bottom, top] = origin.downloads;
    expect(bottom.modId, 100);
    expect(bottom.name, 'Ellen Maid');
    expect(bottom.fileId, 7);
    expect(bottom.archiveMd5, 'md5-of-base');
    expect(bottom.modIdConfidence, OriginConfidence.exact);
    expect(bottom.versionConfidence, OriginConfidence.exact);
    expect(bottom.files.map((f) => f.path), unorderedEquals(['Base.ini', 'Body.dds', 'Face.dds']));
    expect(top.modId, 200);
    expect(top.fileId, 20);
    expect({for (final f in top.files) f.path: f.role}, {
      'Body.dds': InstalledFileRole.replaced,
      'Patch.ini': InstalledFileRole.added,
    });
    expect(bottom.uid, isNotNull);
    expect(top.uid, isNot(bottom.uid));
    expect(origin.ingest?.patchShaped, isTrue);
    expect(origin.ingest?.siblingGroup, isNull);
    expect(origin.provenance, OriginProvenance.downloaded);
    expect(temp.read(modName, '.zzz-mod-manager/layers/${bottom.uid}/Body.dds.orig'), 'base body',
        reason: "the base's version, under the base's uid, which is what Take out gives back");

    final mod = ModInfo(id: modName, name: modName, characterId: 'ellen', isActive: false, origin: origin);
    final removal = await preparePatchRemoval(container, mod: mod, patch: top);
    final removed = await writePatchRemoval(container, removal!);
    expect(removed.success, isTrue);
    expect(temp.read(modName, 'Body.dds'), 'base body');
    expect(temp.has(modName, 'Patch.ini'), isFalse);
  });

  test('a One mod patch of two folders is placed by basename over the base', () async {
    final base = await basePreview({
      'Base/Base.ini': 'base ini',
      'Base/Textures/Body.dds': 'base body',
      'Base/Textures/Hair.dds': 'base hair',
    });
    final first = patchSource('Body Fix', {'Body.dds': 'patch body'});
    final second = patchSource('Hair Fix', {'Hair.dds': 'patch hair'});

    final result = await make(base, {first: 'Body Fix', second: 'Hair Fix'});

    expect(result, isA<PatchOverBaseMade>());
    expect(temp.read(modName, 'Textures/Body.dds'), 'patch body');
    expect(temp.read(modName, 'Textures/Hair.dds'), 'patch hair');
    expect(temp.has(modName, 'Body Fix/Body.dds'), isFalse, reason: 'placed over the base, not beside it');
  });

  test('a copy that throws part-way leaves no folder and no character filed for it', () async {
    final base = await basePreview(baseFiles());
    final source = patchSource('Ellen Fix', {'Patch.ini': 'patch ini', 'Body.dds': 'patch body'});
    final unreadable = File(p.join(source, 'Body.dds'));
    await Process.run('chmod', ['000', unreadable.path]);
    addTearDown(() => Process.run('chmod', ['644', unreadable.path]));

    final result = await make(base, {source: ''});

    expect(result, isA<PatchOverBaseFailed>());
    expect((result as PatchOverBaseFailed).leftBehind, isFalse);
    expect(temp.modFolder(modName).existsSync(), isFalse);
    expect(temp.config.modCharacterTags.containsKey(modName), isFalse,
        reason: 'the removal clears what the filing set');
  }, skip: Platform.isWindows ? 'chmod is POSIX' : null);

  test('a record that is not written leaves no folder', () async {
    final base = await basePreview(baseFiles());
    final source = patchSource('Ellen Fix', {'Patch.ini': 'patch ini', 'Body.dds': 'patch body'});
    service.failOriginWrites = true;

    final result = await make(base, {source: ''});

    expect(result, isA<PatchOverBaseFailed>());
    expect(temp.modFolder(modName).existsSync(), isFalse);
  });

  test('a name another folder took since it was picked is refused, and that folder is left alone', () async {
    final base = await basePreview(baseFiles());
    final source = patchSource('Ellen Fix', {'Patch.ini': 'patch ini', 'Body.dds': 'patch body'});
    temp.write(modName, 'theirs.ini', 'someone else');

    final result = await make(base, {source: ''});

    expect(result, isA<PatchOverBaseNameTaken>());
    expect(temp.read(modName, 'theirs.ini'), 'someone else');
    expect(temp.has(modName, 'Base.ini'), isFalse);
    expect(temp.has(modName, 'Patch.ini'), isFalse);
  });

  test('a folder of that name made while the write gets ready is refused, and that folder is left alone', () async {
    // The space query comes after the first look at the name and before the folder is made: the folder appears there.
    service = _CountingService(temp, freeSpace: (_) async {
      temp.write(modName, 'theirs.ini', 'someone else');
      return 1 << 40;
    });
    final base = await basePreview(baseFiles());
    final source = patchSource('Ellen Fix', {'Patch.ini': 'patch ini', 'Body.dds': 'patch body'});

    final result = await make(base, {source: ''});

    expect(result, isA<PatchOverBaseNameTaken>());
    expect(temp.read(modName, 'theirs.ini'), 'someone else');
    expect(temp.has(modName, 'Base.ini'), isFalse);
    expect(temp.has(modName, 'Patch.ini'), isFalse);
  });

  test("a patch file whose case differs from the base's is placed over the base's file, which is kept", () async {
    final base = await basePreview({'Base/ellen.ini': 'base ini', 'Base/Body.dds': 'base body'});
    final source = patchSource('Ellen Fix', {'Ellen.ini': 'patch ini'});

    final result = await make(base, {source: ''});

    expect(result, isA<PatchOverBaseMade>());
    final names = temp.modFolder(modName).listSync().map((e) => p.basename(e.path)).where((n) => n.endsWith('.ini'));
    expect(names, ['ellen.ini'], reason: 'one .ini, written over the base\'s, not a second beside it');
    expect(temp.read(modName, 'ellen.ini'), 'patch ini');
    final [bottom, top] = temp.originOf(modName)!.downloads;
    expect({for (final f in top.files) f.path: f.role}, {'ellen.ini': InstalledFileRole.replaced});
    expect(temp.read(modName, '.zzz-mod-manager/layers/${bottom.uid}/ellen.ini.orig'), 'base ini');
  });
}
