import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/utils/notifications.dart';
import 'package:mod_manager_flutter/l10n/app_localizations.dart';
import 'package:mod_manager_flutter/models/gamebanana/gamebanana.dart';
import 'package:mod_manager_flutter/models/installed_file.dart';
import 'package:mod_manager_flutter/models/mod_download.dart';
import 'package:mod_manager_flutter/models/mod_metadata.dart';
import 'package:mod_manager_flutter/models/mod_origin.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/screens/dialogs/patch_install_flow.dart';
import 'package:mod_manager_flutter/screens/dialogs/patch_install_prompt.dart';
import 'package:mod_manager_flutter/services/backup/snapshot_service.dart';
import 'package:mod_manager_flutter/services/folder_contents.dart';
import 'package:mod_manager_flutter/services/ini_resources.dart';
import 'package:mod_manager_flutter/services/layer_store.dart';
import 'package:mod_manager_flutter/services/mod_metadata_service.dart';
import 'package:mod_manager_flutter/services/origin_write.dart';
import 'package:mod_manager_flutter/services/patch_placement.dart';
import 'package:mod_manager_flutter/services/patch_record.dart';
import 'package:mod_manager_flutter/services/patch_removal.dart';
import 'package:mod_manager_flutter/services/patch_scan.dart';
import 'package:mod_manager_flutter/services/update_apply/update_applier.dart';
import 'package:mod_manager_flutter/services/update_apply/update_write_route.dart';
import 'package:mod_manager_flutter/services/update_check.dart';
import 'package:path/path.dart' as p;

import 'support/test_container.dart';

class _NoActivation implements ModActivationPort {
  @override
  Future<bool> isActive(String modName) async => false;

  @override
  Future<bool> activate(String modName) async => true;

  @override
  Future<bool> deactivate(String modName) async => true;
}

/// **A patch whose file comes from its base's own page**, through every write a folder meets, over a real directory.
///
/// Page P publishes main file A and a lone `.ini` fix B. A is installed, B is put into it, B is ignored and then
/// updated, A is updated with B put back on top, and B is taken out. The sidecar is the folder's own, read back after
/// every write, so the stack's read rule is in the loop as it is on disk. Each write is the one the app makes; the
/// two update writes are the flows' own steps without their windows (`docs/origin-tracking.md` §10).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const page = 700;
  const fileA = 1;
  const fileB = 2;
  const fileB2 = 3;
  const fileA2 = 4;
  const fileC = 5;
  const base = DownloadKey.base(page);
  const patch = DownloadKey.patch(page);

  final a = GbFile(idRow: fileA, file: 'main.zip', description: 'Main file', dateAdded: DateTime.utc(2026, 1));
  final b = GbFile(idRow: fileB, file: 'fix.zip', description: 'Hair fix', dateAdded: DateTime.utc(2026, 2));
  final b2 = GbFile(idRow: fileB2, file: 'fix2.zip', description: 'Hair fix', dateAdded: DateTime.utc(2026, 3));

  late AppLocalizations loc;
  late Directory tmp;
  late String modsPath;
  late Directory folder;
  late UpdateApplier applier;
  final sidecars = ModMetadataService();

  setUpAll(() async {
    loc = AppLocalizations(const Locale('en'));
    await loc.load();
  });

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('zzz_same_page_');
    modsPath = p.join(tmp.path, 'mods');
    folder = Directory(p.join(modsPath, 'Ellen'))..createSync(recursive: true);
    applier = UpdateApplier(
      snapshots: SnapshotService(rootPath: p.join(tmp.path, 'backups')),
      activation: _NoActivation(),
    );
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  void write(String root, String relative, String contents) {
    final file = File(p.join(root, relative.replaceAll('/', p.separator)));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(contents);
  }

  String? read(String relative) {
    final file = File(p.join(folder.path, relative.replaceAll('/', p.separator)));
    return file.existsSync() ? file.readAsStringSync() : null;
  }

  Directory unpacked(String name, Map<String, String> files) {
    final root = p.join(tmp.path, 'extract', name);
    for (final entry in files.entries) {
      write(root, entry.key, entry.value);
    }
    return Directory(root);
  }

  Future<ModOrigin?> origin() async => (await sidecars.read(folder.path))?.origin;

  Future<OriginWriteResult> amend(String modName, ModOrigin? Function(ModOrigin? current) update) async {
    final metadata = await sidecars.read(folder.path) ?? const ModMetadata();
    final next = update(metadata.origin);
    if (next == null) return OriginWriteResult.declined;
    return await sidecars.write(folder.path, metadata.withOrigin(next))
        ? OriginWriteResult.written
        : OriginWriteResult.writeFailed;
  }

  /// Folder holding A, its sidecar on disk.
  Future<void> installA() async {
    write(folder.path, 'ellen.ini', 'A ini');
    write(folder.path, 'Textures/Body.dds', 'A body');
    await amend(
      'Ellen',
      (_) => const ModOrigin(
        source: 'gamebanana',
        provenance: OriginProvenance.downloaded,
        downloads: [
          ModDownload(
            modId: page,
            modIdConfidence: OriginConfidence.exact,
            fileId: fileA,
            versionLabel: 'Main file',
            versionConfidence: OriginConfidence.exact,
            files: [InstalledFile(path: 'ellen.ini'), InstalledFile(path: 'Textures/Body.dds')],
          ),
        ],
      ),
    );
  }

  /// Puts a fix of [page] into the folder through the install's own write.
  Future<void> putIn(String name, String text, {required int fileId}) async {
    final fix = unpacked(name, {'ellen.ini': text});
    final decision = await resolvePatchDestinations(
      scan: PlannedPatchScan(iniPatches: {name}),
      destinations: {name: const InstallIntoMod(modId: 'Ellen', modName: 'Ellen')},
      folders: [fix.path],
      modsPath: modsPath,
    );
    final container = testContainer();
    addTearDown(container.dispose);
    final notify = container.read(notificationsProvider.notifier);
    await applyPatchInstall(
      loc,
      notify,
      decision: decision,
      importedMods: const [],
      modsPath: modsPath,
      applier: applier,
      amend: amend,
      patch: PatchIdentity(modId: page, file: GbFile(idRow: fileId, description: 'Hair fix')),
    );
  }

  /// Takes [layer] out as the menu does: the files, then the record by its uid.
  Future<void> takeOut(ModDownload layer) async {
    final removed = await applier.removePatch(modName: 'Ellen', modFolder: folder, patch: layer);
    expect(removed.success, isTrue);
    expect(removed.failed, isEmpty);
    await amend('Ellen', (current) => withRebuiltPatchFiles(current!.withoutLayer(layer.uid!)));
  }

  test('a patch from its base\'s own page lives through every write as a patch from another page', () async {
    await installA();

    // ---- put B in, through the install's own write --------------------------------------------------------------
    await putIn('Ellen Fix', 'B fix', fileId: fileB);

    expect((await origin())!.downloads.map((d) => (d.modId, d.fileId)), [(page, fileA), (page, fileB)],
        reason: 'the base is kept and the fix sits on top of it');
    expect(read('ellen.ini'), 'B fix');
    expect(removablePatches(await origin()).single.fileId, fileB, reason: 'History lists it with Take out');

    // ---- a check reads both layers -------------------------------------------------------------------------------
    final clean = checkForUpdate(origin: await origin(), remote: GbMod(idRow: page, files: [a, b]));
    expect(clean.layers.map((l) => l.key), [base, patch]);
    expect(clean.outcome, UpdateOutcome.upToDate, reason: "the base is not flagged by the fix it holds");

    // ---- ignore B's update -------------------------------------------------------------------------------------------
    final found = checkForUpdate(origin: await origin(), remote: GbMod(idRow: page, files: [a, b, b2]));
    expect(found.subject, patch);
    await amend('Ellen', (current) => current!.withDismissal(subject: found.subject!, until: found.dismissableUpTo));
    expect((await origin())!.patches.single.updatesDismissedUntil, b2.dateAdded);
    expect((await origin())!.base!.updatesDismissedUntil, isNull, reason: "only B's entry is dated");

    // ---- update B to B2, as the patch update flow writes it ----------------------------------------------------
    expect(updateWriteRoute(origin: await origin(), subject: patch).kind, UpdateWriteKind.patch);
    final uidOfB = (await origin())!.patches.single.uid;
    final fix2 = unpacked('Ellen Fix 2', {'ellen.ini': 'B2 fix'});
    final incoming = await readFolderContents(fix2);
    final existing = await readFolderContents(folder);
    final placed = await applier.applyPatchInto(
      modName: 'Ellen',
      modFolder: folder,
      source: fix2,
      incoming: incoming,
      existing: existing,
      placement: resolvePatchPlacement(incoming: incoming.files, target: existing.files),
      layer: patch,
    );
    expect(placed.success, isTrue);
    expect(placed.layerUid, uidOfB, reason: "a patch's own update stays on its layer");
    await amend(
      'Ellen',
      (current) => withDownloadUpdatedTo(current,
          layer: patch, file: GbFile(idRow: fileB2, description: 'Hair fix'), files: placed.writtenFiles),
    );
    expect((await origin())!.downloads.map((d) => d.fileId), [fileA, fileB2], reason: 'only B is replaced');
    expect((await origin())!.base!.files.map((f) => f.path), ['ellen.ini', 'Textures/Body.dds']);
    expect(read('ellen.ini'), 'B2 fix');

    // ---- update A to A2, as the base update flow writes it -----------------------------------------------------
    final route = updateWriteRoute(origin: await origin(), subject: base);
    expect(route.kind, UpdateWriteKind.base);
    final main2 = unpacked('Ellen 2', {'ellen.ini': 'A2 ini', 'Textures/Body.dds': 'A2 body'});
    final preview =
        await applier.preview(modFolder: folder, incomingFolders: [main2.path], ingest: (await origin())!.ingest);
    final rewritten = await applier.applyBaseThenPatch(
      modName: 'Ellen',
      modFolder: folder,
      preview: preview,
      patchFiles: route.patchFiles,
    );
    expect(rewritten.success, isTrue);
    expect(rewritten.placedFrom.keys, route.patchFiles.map(normalizeIniPath), reason: 'each by the path it came from');
    expect(rewritten.placedFrom.values, rewritten.placedPatchFiles);
    await amend('Ellen', (current) {
      final updated = withDownloadUpdatedTo(current, layer: base, file: GbFile(idRow: fileA2), files: rewritten.writtenFiles)!;
      return withRebuiltPatchFiles(withPlacedPatches(updated, rewritten.placedFrom));
    });
    expect(read('ellen.ini'), 'B2 fix', reason: 'B2 is put back on top');
    expect(read('Textures/Body.dds'), 'A2 body');
    expect((await origin())!.downloads.map((d) => (d.modId, d.fileId)), [(page, fileA2), (page, fileB2)],
        reason: 'both records stay');

    // ---- take B out --------------------------------------------------------------------------------------------
    await takeOut((await origin())!.patches.single);

    expect((await origin())!.downloads.map((d) => (d.modId, d.fileId)), [(page, fileA2)]);
    expect(read('ellen.ini'), 'A2 ini', reason: "A2's own file comes back");
  });

  test('a second fix from the same page goes on top of the first, which keeps its place and its copy', () async {
    await installA();
    await putIn('Ellen Fix', 'B fix', fileId: fileB);
    final first = (await origin())!.patches.single;

    await putIn('Ellen Fix C', 'C fix', fileId: fileC);

    final after = (await origin())!;
    expect(after.downloads.map((d) => (d.modId, d.fileId)), [(page, fileA), (page, fileB), (page, fileC)]);
    expect(after.patches.first, first, reason: 'the first fix is not replaced');
    expect(after.patches.last.uid, isNot(first.uid));
    expect(read('ellen.ini'), 'C fix');
    expect(await const LayerStore().held(folder), {(after.base!.uid!, 'ellen.ini'), (first.uid!, 'ellen.ini')},
        reason: "the mod's and the first fix's versions are both kept");

    // Taking the second out brings the first back; taking the first out then brings the mod's back.
    await takeOut(after.patches.last);
    expect(read('ellen.ini'), 'B fix');
    await takeOut((await origin())!.patches.single);
    expect(read('ellen.ini'), 'A ini');
    expect(await const LayerStore().held(folder), isEmpty);
  });
}
