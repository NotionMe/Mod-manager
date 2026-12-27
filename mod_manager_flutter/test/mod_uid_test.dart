import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/mod_metadata.dart';
import 'package:mod_manager_flutter/services/mod_metadata_service.dart';
import 'package:mod_manager_flutter/services/mod_uid.dart';
import 'package:path/path.dart' as p;

/// **A mod folder's identity, which has to be the same string tomorrow.**
///
/// Real directories, because every claim here is about what is written into a
/// folder and read back out of it. The one property worth all of this is
/// stability across the events the app cannot see — a rename in a file manager
/// is not a hook, so anything filed under a folder's *name* is stranded
/// silently, and saved versions are where that costs gigabytes.
void main() {
  late Directory tmp;
  late ModUid uids;
  final sidecars = ModMetadataService();

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('zzz_mod_uid_');
    uids = ModUid();
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Directory modFolder(String name) =>
      Directory(p.join(tmp.path, name))..createSync(recursive: true);

  test('a folder with no uid is given one, and keeps it', () async {
    final mod = modFolder('Ellen');

    final first = await uids.ensure(mod);
    final second = await uids.ensure(mod);

    expect(first, isNotNull);
    expect(first, hasLength(32));
    expect(second, first, reason: 'asking twice must not re-identify the mod');
    expect(await uids.read(mod), first, reason: 'it is on disk, not in memory');
  });

  test('two folders never share one', () async {
    final a = await uids.ensure(modFolder('Ellen'));
    final b = await uids.ensure(modFolder('Miyabi'));

    expect(a, isNot(b));
  });

  test('a folder that has never needed one has none', () async {
    // Not an approximation: a mod with no uid cannot have anything filed under
    // one, so "no uid" and "no saved versions" are the same statement.
    expect(await uids.read(modFolder('Ellen')), isNull);
  });

  test('it survives the rename the app never sees', () async {
    // The whole point. No hook runs on a file-manager rename, so an identity
    // that lived in the folder *name* would be gone here.
    final mod = modFolder('Ellen');
    final uid = await uids.ensure(mod);

    final renamed = Directory(p.join(tmp.path, 'Ellen but better'));
    mod.renameSync(renamed.path);

    expect(await uids.read(renamed), uid);
  });

  test('it is kept when the sidecar is rewritten around it', () async {
    // The sidecar is read-modify-written by every metadata edit. A uid that did
    // not survive a description edit would strand the folder's saved versions
    // on the first edit after they were taken.
    final mod = modFolder('Ellen');
    final uid = await uids.ensure(mod);

    final onDisk = await sidecars.read(mod.path) ?? const ModMetadata();
    await sidecars.write(
      mod.path,
      onDisk.replaceUserFields(
        description: 'edited later',
        author: null,
        tags: const ['x'],
        characterId: 'ellen',
        characterMember: null,
        images: const [],
      ),
    );

    expect(await uids.read(mod), uid);
  });

  test('a folder that cannot be written gets no identity', () async {
    // A folder the app cannot modify is one the operation asking for a uid was
    // about to fail on anyway, so null is the honest answer rather than an
    // in-memory id nothing could ever find again.
    final mod = Directory(p.join(tmp.path, 'Never Existed'));

    expect(await uids.ensure(mod), isNull);
  });

  group('assign, for a folder the app has just created', () {
    test('replaces an identity the folder arrived with', () async {
      // `copyDirectory` carries `.zenith/` wholesale on ingest — on
      // purpose, so a shared folder keeps its author's description and gallery
      // — so an imported folder can arrive holding **somebody else's** uid.
      // Inheriting it would give two mods one identity the moment the same
      // shared folder is imported twice, and one snapshot group between them.
      final mod = modFolder('Ellen');
      await sidecars.write(
        mod.path,
        const ModMetadata(
          uid: 'somebody-elses-identity',
          description: 'from whoever shared this',
        ),
      );

      final assigned = await uids.assign(mod);

      expect(assigned, isNot('somebody-elses-identity'));
      expect(await uids.read(mod), assigned);
      expect((await sidecars.read(mod.path))!.description,
          'from whoever shared this',
          reason: "the author's own fields are kept — it is the claim about "
              'an install that is dropped, the same rule the inbound origin '
              'block follows');
    });

    test('twice over gives two identities, not one', () async {
      // The same archive installed as two mods. Under `ensure` both would end
      // up with the first one's identity.
      final first = modFolder('Ellen');
      final second = modFolder('Ellen 2');
      await sidecars.write(first.path, const ModMetadata(uid: 'shared'));
      await sidecars.write(second.path, const ModMetadata(uid: 'shared'));

      expect(await uids.assign(first), isNot(await uids.assign(second)));
    });
  });

  test('a copied folder carries the same uid, and nothing here notices',
      () async {
    // Filed, not fixed, and pinned so it is a known shape rather than a
    // surprise: both folders claim one history, and an update to either prunes
    // the other's. The scan is where this would have to be caught.
    final mod = modFolder('Ellen');
    final uid = await uids.ensure(mod);

    final copy = modFolder('Ellen copy');
    Directory(p.join(copy.path, '.zenith')).createSync();
    File(p.join(mod.path, '.zenith', 'metadata.json')).copySync(
      p.join(copy.path, '.zenith', 'metadata.json'),
    );

    expect(await uids.read(copy), uid);
  });
}
