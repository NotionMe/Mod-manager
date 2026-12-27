import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/installed_file.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_metadata.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/services/layer_records.dart';
import 'package:zenith/services/mod_metadata_service.dart';
import 'package:path/path.dart' as p;

/// **The record a write plans against is brought into line and saved before the write's snapshot** (`LayerRecords.ready`):
/// every layer named, every patch's roles relative to the base, an unnamed base for a patch going into a folder with no
/// record, and no write at all when the sidecar can't be saved.
void main() {
  late Directory root;
  late Directory folder;
  final sidecars = ModMetadataService();

  setUp(() {
    root = Directory.systemTemp.createTempSync('layer_records_');
    folder = Directory(p.join(root.path, 'Ellen'))..createSync();
  });

  tearDown(() {
    Process.runSync('chmod', ['-R', 'u+w', root.path]);
    root.deleteSync(recursive: true);
  });

  /// A base and two patches with no uids, where the upper patch says `added` for a path the lower one says the base has.
  const unnamed = ModOrigin(
    provenance: OriginProvenance.downloaded,
    source: 'gamebanana',
    downloads: [
      ModDownload(modId: 100, fileId: 1),
      ModDownload(role: DownloadRole.patch, modId: 200, fileId: 2, files: [
        InstalledFile(path: 'Ellen.ini', role: InstalledFileRole.replaced),
      ]),
      ModDownload(role: DownloadRole.patch, modId: 300, fileId: 3, files: [
        InstalledFile(path: 'Ellen.ini', role: InstalledFileRole.added),
      ]),
    ],
  );

  test('a record with unnamed layers and roles out of line is named, put in line and saved', () async {
    await sidecars.write(folder.path, const ModMetadata(origin: unnamed));

    final ready = await LayerRecords().ready(folder);

    final origin = ready.origin!;
    expect(origin.downloads.map((layer) => layer.uid), everyElement(isNotNull));
    expect(origin.downloads.map((layer) => layer.uid).toSet(), hasLength(3));
    expect(origin.patches.last.files.single.role, InstalledFileRole.replaced,
        reason: 'the base has a version of the path, whichever patch went on first');
    final saved = (await sidecars.read(folder.path))!.origin!;
    expect(saved.downloads.map((layer) => layer.uid), origin.downloads.map((layer) => layer.uid));
    expect(saved.patches.last.files.single.role, InstalledFileRole.replaced);
  });

  test('a record already in line is returned as it is', () async {
    await sidecars.write(folder.path, const ModMetadata(origin: unnamed));
    final first = (await LayerRecords().ready(folder)).origin!;

    final again = (await LayerRecords().ready(folder)).origin!;

    expect(again.downloads.map((layer) => layer.uid), first.downloads.map((layer) => layer.uid));
  });

  test('a folder with no record gets nothing written, unless a patch is going on top, which gives it an unnamed base', () async {
    final none = await LayerRecords().ready(folder);
    expect(none.ok, isTrue);
    expect(none.origin, isNull);
    expect(await sidecars.hasSidecar(folder.path), isFalse);

    final ready = await LayerRecords().ready(folder, underPatch: true);

    final base = ready.origin!.downloads.single;
    expect(base.uid, isNotNull);
    expect(base.modId, isNull, reason: 'a layer for the files already there, with no page');
    expect(ready.origin!.provenance, OriginProvenance.importedFolder);
    expect((await sidecars.read(folder.path))!.origin!.downloads.single.uid, base.uid);
  });

  test('a sidecar that cannot be saved stops the write', () async {
    await sidecars.write(folder.path, const ModMetadata(origin: unnamed));
    Process.runSync('chmod', ['555', sidecars.metadataDir(folder.path)]);
    addTearDown(() => Process.runSync('chmod', ['755', sidecars.metadataDir(folder.path)]));

    expect((await LayerRecords().ready(folder)).failure, LayersNotReady.sidecar);
    expect((await sidecars.read(folder.path))!.origin!.downloads.first.uid, isNull, reason: 'nothing was saved');
  });
}
