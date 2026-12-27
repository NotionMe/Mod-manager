import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;
import 'package:mod_manager_flutter/core/constants.dart';
import 'package:mod_manager_flutter/models/mod_metadata.dart';
import 'package:mod_manager_flutter/models/mod_origin.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/services/mod_metadata_service.dart';
import 'package:mod_manager_flutter/utils/zzz_characters.dart';

import 'support/origin_shorthand.dart';

/// A sidecar with **every** typed field set to a non-null value.
///
/// Adding a typed field to [ModMetadata] means adding it here too. The
/// `knownKeys` test below derives both of its expectations from this fixture,
/// so it can only police fields it can see — a conditionally-emitted field
/// (most of them) left out of here is invisible to it.
/// Keys read from the sidecar that a fully-known mod is not written with.
///
/// `source_url` is the whole set: it stays in `knownKeys` so an existing file's
/// copy cannot fall through to `extra` and be preserved forever, and it is
/// emitted only while the origin block names no mod — which the fixture below
/// does, so it is absent there.
const _readOnlyKeys = <String>{'source_url'};

const _fullyPopulatedJson = <String, dynamic>{
  'schema_version': 2,
  'uid': 'a1b2c3d4e5f60718293a4b5c6d7e8f90',
  'description': 'd',
  'author': 'a',
  'source_url': 'u',
  'tags': ['t'],
  'character_id': 'sunbringer',
  'character_member': 'eldreda',
  'images': ['i'],
  'origin': {
    'source': 'gamebanana',
    'mod_id': 531649,
    'mod_id_confidence': 'exact',
    'file_id': 1491924,
    'version': '1.0',
    'version_label': 'Full Mod',
    'version_confidence': 'exact',
    'provenance': 'downloaded',
    'ingest': {
      'mode': 'separate',
      'folders': ['Ellen Swimsuit'],
      'sibling_group': 'a3f1c9d2e4b5',
    },
    'installed_at': '2026-08-01T12:00:00.000Z',
    'installed_at_is_proxy': true,
    'baseline_remote_date': '2026-07-01T00:00:00.000Z',
    'archive_md5': '9e107d9d372bb6826bd81d3542a419d6',
    'tracking': 'off',
  },
};

void main() {
  late Directory tmp;
  late ModMetadataService service;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('modmeta_test_');
    service = ModMetadataService();
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  group('ModMetadata model', () {
    test('toJson/fromJson round-trips', () {
      const meta = ModMetadata(
        description: 'A cool mod',
        tags: ['nsfw', 'recolor'],
        characterId: 'miyabi',
        images: ['.zenith/images/01.png'],
      );
      final restored = ModMetadata.fromJson(meta.toJson());
      expect(restored.description, meta.description);
      expect(restored.tags, meta.tags);
      expect(restored.characterId, meta.characterId);
      expect(restored.images, meta.images);
      expect(restored.schemaVersion, ModMetadata.currentSchemaVersion);
    });

    test('isEmpty reflects content', () {
      expect(const ModMetadata().isEmpty, isTrue);
      expect(const ModMetadata(tags: ['x']).isEmpty, isFalse);
      expect(const ModMetadata(characterId: 'anby').isEmpty, isFalse);
      // Unknown keys are someone else's data — worth persisting.
      expect(const ModMetadata(extra: {'vendor_x': 1}).isEmpty, isFalse);
      // An origin-only sidecar is worth writing too. Not covered by the
      // knownKeys test below, and without it loadOrMigrate silently refuses to
      // persist a freshly-recorded origin.
      expect(
        const ModMetadata(
          origin: ModOrigin(provenance: OriginProvenance.importedFolder),
        ).isEmpty,
        isFalse,
      );
    });

    test('toJson never resurrects a known key from extra', () {
      // A null description means the user cleared it. A stale entry in `extra`
      // must not put it back — that would defeat the whole full-replacement
      // save design.
      const meta = ModMetadata(description: null, extra: {'description': 'stale'});
      expect(meta.toJson().containsKey('description'), isFalse);
    });

    test('knownKeys matches the full set of typed keys', () {
      // A typed field whose key is missing from knownKeys is read into `extra`
      // *as well*, so it shadows the typed field and gets written twice.
      //
      // Asserting set *equality* (not just "emitted keys are known") is what
      // makes this bite: most keys are emitted conditionally, so a new field
      // left null in a fixture emits nothing and a subset check stays green.
      // Both directions are checked against the same fixture, so knownKeys and
      // _fullyPopulatedJson can't drift apart silently.
      expect(ModMetadata.knownKeys, _fullyPopulatedJson.keys.toSet());

      final meta = ModMetadata.fromJson(Map.of(_fullyPopulatedJson));
      expect(meta.extra, isEmpty, reason: 'a typed key leaked into extra');
      expect(
        meta.toJson().keys.toSet(),
        ModMetadata.knownKeys.difference(_readOnlyKeys),
        reason: 'a typed field that failed to parse emits nothing and silently '
            'drops out of this set — check its fromJson against the fixture',
      );
    });

    group('the legacy link', () {
      // `source_url` is *known* so it cannot fall through to `extra`, which
      // would preserve it forever, and it is written only while it is still the
      // only thing that names the mod — which is the whole of what it is for
      // now, as the offline backfill's input.
      test('is read, and kept while nothing else names the mod', () {
        final onDisk = ModMetadata.fromJson({
          'source_url': 'https://gamebanana.com/mods/123',
          'description': 'd',
          'vendor_x': {'id': 1},
        });
        expect(onDisk.sourceUrl, 'https://gamebanana.com/mods/123',
            reason: 'the backfill has nothing else to parse');
        expect(onDisk.extra.containsKey('source_url'), isFalse);

        final written = onDisk.toJson();
        expect(written['source_url'], 'https://gamebanana.com/mods/123',
            reason: 'a save landing before the backfill ran must not take the '
                'only candidate away with it');
        expect(written['description'], 'd');
        expect(written['vendor_x'], {'id': 1},
            reason: 'a key we simply do not know is someone else\'s data');
      });

      test('goes once the block names one', () {
        final onDisk = ModMetadata.fromJson({
          'source_url': 'https://gamebanana.com/mods/123',
          'origin': {
            'provenance': 'downloaded',
            'downloads': [
              {'role': 'base', 'mod_id': 123, 'mod_id_confidence': 'inferred'},
            ],
          },
        });
        expect(onDisk.toJson().containsKey('source_url'), isFalse);
      });

      test('a url naming no mod page is kept, not discarded', () {
        // Nothing derived anything from it, so it is still the only candidate
        // — and a later build may parse what this one cannot.
        final onDisk = ModMetadata.fromJson({
          'source_url': 'https://example.com/my-mirror',
          'description': 'd',
        });
        expect(onDisk.toJson()['source_url'], 'https://example.com/my-mirror');
      });
    });

    test('extra is unmodifiable on every path it arrives through', () {
      final fromRead = ModMetadata.fromJson({'vendor_x': {'id': 1}});
      expect(() => fromRead.extra['x'] = 1, throwsUnsupportedError);
      expect(() => const ModMetadata().extra['x'] = 1, throwsUnsupportedError);
      expect(
        () => const ModMetadata().copyWith(extra: {'a': 1}).extra['x'] = 1,
        throwsUnsupportedError,
      );
    });

    test('replaceUserFields clears user fields but keeps machine-owned and unknown', () {
      // The exact failure this design exists to prevent: install from the
      // marketplace, sidecar gains an origin block, user edits the description
      // a week later, save rebuilds metadata from ModInfo (which has no origin
      // field) — and the mod silently reverts to untracked.
      final onDisk = ModMetadata.fromJson({
        'schema_version': 7,
        'uid': 'a1b2c3d4e5f60718293a4b5c6d7e8f90',
        'description': 'old',
        'character_id': 'ellen',
        'origin': {'provenance': 'downloaded', 'mod_id': 123},
        'vendor_x': {'id': 1},
      });
      final saved = onDisk.replaceUserFields(
        description: null,
        author: null,
        tags: const [],
        characterId: null,
        characterMember: null,
        images: const [],
      );
      final json = saved.toJson();
      expect(json.containsKey('description'), isFalse, reason: 'clearing must work');
      expect(json.containsKey('character_id'), isFalse);
      expect(json['schema_version'], 7, reason: 'machine-owned: carried from disk');
      expect(json['vendor_x'], {'id': 1}, reason: 'unknown: carried from disk');
      expect(
        baseJson(json['origin'])['mod_id'],
        123,
        reason: 'typed machine-owned field survives a user edit',
      );
      expect((json['origin'] as Map)['provenance'], 'downloaded');
      // The same failure with a worse ending. A description edit that dropped
      // the uid would leave every saved version of this mod filed under an
      // identity nothing can claim again — unreachable from the app and exempt
      // from pruning forever.
      expect(json['uid'], 'a1b2c3d4e5f60718293a4b5c6d7e8f90',
          reason: 'the identity its saved versions are filed under');
    });

    test('replaceUserFields never lets the "unknown" placeholder reach disk', () {
      // The placeholder is a runtime/display convention. Normalising it here
      // rather than at each save site means a future one (the marketplace
      // install) can't reintroduce it by omission.
      for (final placeholder in [unknownCharacterId, '']) {
        final json = const ModMetadata().replaceUserFields(
          description: null,
          author: null,
          tags: const [],
          characterId: placeholder,
          characterMember: null,
          images: const [],
        ).toJson();
        expect(json.containsKey('character_id'), isFalse, reason: 'for "$placeholder"');
      }
    });


    group('schema_version', () {
      test('an absent version means the file predates versioning', () {
        // Not "current". The key has been written on every save since v1, so
        // its absence dates the file — defaulting to current would stamp the
        // newest format onto the oldest files and make the marker useless.
        final meta = ModMetadata.fromJson({'description': 'old file'});
        expect(meta.schemaVersion, 1);
        expect(ModMetadata.assumedSchemaVersion, 1);
      });

      test('an ordinary save does not touch the version', () {
        // A user editing a description must not silently restamp the format.
        final onDisk = ModMetadata.fromJson({'schema_version': 1, 'tags': ['a']});
        final saved = onDisk.replaceUserFields(
          description: 'new',
          author: null,
          tags: const [],
          characterId: null,
          characterMember: null,
          images: const [],
        );
        expect(saved.schemaVersion, 1);
      });

      test('writing an origin advances the version to match the content', () {
        // Leaving a v1 stamp on a file that now holds an origin block would
        // make the marker say the opposite of what is true.
        final onDisk = ModMetadata.fromJson({'schema_version': 1});
        final withOrigin = onDisk.withOrigin(
          const ModOrigin(provenance: OriginProvenance.downloaded),
        );
        expect(withOrigin.schemaVersion, ModMetadata.currentSchemaVersion);
        expect(withOrigin.toJson()['schema_version'], 2);
      });

      test('a newer build\'s version is never downgraded', () {
        final fromFuture = ModMetadata.fromJson({'schema_version': 7});
        final withOrigin = fromFuture.withOrigin(
          const ModOrigin(provenance: OriginProvenance.downloaded),
        );
        expect(withOrigin.schemaVersion, 7);
      });

      test('clearing an origin leaves the version alone', () {
        // The file has been through a v2 build; saying so stays true.
        final tracked = ModMetadata.fromJson({
          'schema_version': 2,
          'origin': {'provenance': 'downloaded'},
        });
        expect(tracked.withOrigin(null).schemaVersion, 2);
      });
    });

    test('copyWith preserves unknown keys', () {
      // The setModCharacter path: read from disk, adjust one field, write back.
      final onDisk = ModMetadata.fromJson({
        'schema_version': 1,
        'vendor_x': {'id': 456},
        'origin': {'provenance': 'imported_archive', 'mod_id': 456},
      });
      final json = onDisk.copyWith(characterId: 'miyabi').toJson();
      expect(json['character_id'], 'miyabi');
      expect(json['vendor_x'], {'id': 456});
      expect(baseJson(json['origin'])['mod_id'], 456,
          reason: 'the flat block migrated on read and the stack was written '
              'back, with the identity intact');
    });
  });

  group('ModMetadataService read/write', () {
    test('read returns null when no sidecar exists', () async {
      expect(await service.read(tmp.path), isNull);
    });

    test('write then read round-trips and creates the sidecar path', () async {
      const meta = ModMetadata(description: 'hello', characterId: 'ellen', tags: ['a']);
      final ok = await service.write(tmp.path, meta);
      expect(ok, isTrue);

      final file = File(path.join(tmp.path, '.zenith', 'metadata.json'));
      expect(await file.exists(), isTrue);

      final read = await service.read(tmp.path);
      expect(read, isNotNull);
      expect(read!.description, 'hello');
      expect(read.characterId, 'ellen');
      expect(read.tags, ['a']);
    });

    test('read returns null on corrupt json', () async {
      final dir = Directory(path.join(tmp.path, '.zenith'))..createSync(recursive: true);
      File(path.join(dir.path, 'metadata.json')).writeAsStringSync('{ not valid json');
      expect(await service.read(tmp.path), isNull);
    });

    test('unknown keys survive a read/write cycle', () async {
      // The invariant this whole design exists for: a sidecar written by a
      // newer build (or another tool) must not be stripped when an older build
      // saves an unrelated user edit.
      final file = File(path.join(tmp.path, '.zenith', 'metadata.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({
          'schema_version': 1,
          'description': 'hello',
          'tags': ['a'],
          'images': <String>[],
          // A map-valued unknown key as well as a scalar one: nested structures
          // are the shape most likely to be mangled by a naive re-encode.
          'ratings': {'sc': 'Sexual Content'},
          'vendor_x': 'whatever',
        }));

      final read = await service.read(tmp.path);
      expect(read, isNotNull);
      expect(read!.description, 'hello');
      expect(read.extra, {
        'ratings': {'sc': 'Sexual Content'},
        'vendor_x': 'whatever',
      });

      expect(await service.write(tmp.path, read), isTrue);

      final raw = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(raw['ratings'], {'sc': 'Sexual Content'});
      expect(raw['vendor_x'], 'whatever');
      expect(raw['description'], 'hello');
      expect(raw['tags'], ['a']);
    });

    test('a corrupt sidecar is replaced wholesale on the next write', () async {
      // Known gap, pinned deliberately: read() conflates "missing" and
      // "corrupt" into a single null, so unknown keys in an unparseable file
      // are lost. See docs/metadata-schema.md §2.
      final file = File(path.join(tmp.path, '.zenith', 'metadata.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync('{ not valid json, "vendor_x": {"id": 1}');

      expect(await service.read(tmp.path), isNull);
      expect(await service.write(tmp.path, const ModMetadata(description: 'new')), isTrue);

      final raw = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(raw['description'], 'new');
      expect(raw.containsKey('vendor_x'), isFalse);
    });

    group('checkWritable', () {
      late File file;
      setUp(() => file = File(path.join(tmp.path, '.zenith', 'metadata.json')));

      test('answers null and leaves the file byte for byte as it was, a corrupt one included', () async {
        file
          ..createSync(recursive: true)
          ..writeAsBytesSync([0x7b, 0xff, 0x00]);
        expect(await service.checkWritable(tmp.path), isNull);
        expect(file.readAsBytesSync(), [0x7b, 0xff, 0x00]);
        expect(file.parent.listSync(), hasLength(1));
      });

      test('leaves no file for a mod that has none', () async {
        expect(await service.checkWritable(tmp.path), isNull);
        expect(file.parent.listSync(), isEmpty);
      });

      test('says a full disk is one, and leaves the old file whole', () async {
        await service.write(tmp.path, const ModMetadata(description: 'kept'));
        // Every write to /dev/full fails for want of space.
        Link('${file.path}.tmp').createSync('/dev/full');

        expect((await service.checkWritable(tmp.path))?.diskFull, isTrue);
        expect((await service.read(tmp.path))!.description, 'kept');
      }, skip: Platform.isLinux ? false : '/dev/full is Linux-only');

      test('tries once more when something holds the file open for a moment', () async {
        await service.write(tmp.path, const ModMetadata(description: 'old'));
        for (final (held, saved) in [(1, true), (2, false)]) {
          final busy = _Busy(held);
          final ok = await IOOverrides.runZoned(
            () => service.write(tmp.path, ModMetadata(description: 'held $held')),
            createFile: (path) => path.endsWith('metadata.json.tmp') ? _BusyFile(path, busy) : _plainFile(path),
          );
          expect(ok, saved, reason: '$held');
        }
        expect((await service.read(tmp.path))!.description, 'held 1');
      }, skip: Platform.isLinux ? false : 'the error code is Linux\'s');

      test('says what stops a save, and that write fails for it leaves the old file whole', () async {
        await service.write(tmp.path, const ModMetadata(description: 'kept'));
        Process.runSync('chmod', ['555', file.parent.path]);
        addTearDown(() => Process.runSync('chmod', ['755', file.parent.path]));

        final blocked = await service.checkWritable(tmp.path);

        expect(blocked, isNotNull);
        expect(blocked!.diskFull, isFalse);
        expect(await service.write(tmp.path, const ModMetadata(description: 'lost')), isFalse);
        expect((await service.read(tmp.path))!.description, 'kept');
      });
    });

    test('never recreates a mod folder that no longer exists', () async {
      // The "ghost folder" guard: a mod renamed out from under an open edit
      // dialog must not be re-materialized holding only our sidecar.
      final gone = path.join(tmp.path, 'vanished');

      expect(await service.write(gone, const ModMetadata(description: 'x')), isFalse);
      expect(await service.addImageBytes(gone, [1, 2, 3]), isNull);

      final src = File(path.join(tmp.path, 'external.png'))..writeAsBytesSync([1]);
      expect(await service.importImageFile(gone, src.path), isNull);

      expect(Directory(gone).existsSync(), isFalse);
    });
  });

  group('ModMetadataService images', () {
    test('addImageBytes writes into images dir and increments index', () async {
      final rel1 = await service.addImageBytes(tmp.path, [1, 2, 3], extension: 'png');
      final rel2 = await service.addImageBytes(tmp.path, [4, 5, 6], extension: 'png');

      expect(rel1, path.join('.zenith', 'images', '01.png'));
      expect(rel2, path.join('.zenith', 'images', '02.png'));
      expect(await File(path.join(tmp.path, rel1!)).exists(), isTrue);
      expect(await File(path.join(tmp.path, rel2!)).exists(), isTrue);
    });

    test('importImageFile copies an external file into the mod folder', () async {
      final src = File(path.join(tmp.path, 'external.jpg'))..writeAsBytesSync([9, 9, 9]);
      final rel = await service.importImageFile(tmp.path, src.path);
      expect(rel, path.join('.zenith', 'images', '01.jpg'));
      expect(await File(path.join(tmp.path, rel!)).readAsBytes(), [9, 9, 9]);
    });
  });

  /// The card-sized copy written beside an imported cover, so the grid never
  /// decodes a full screenshot again. It is derived state: never listed in the
  /// sidecar, best-effort to write, and gone with its image.
  group('ModMetadataService thumbnails', () {
    String thumbnail(String name) =>
        path.join(tmp.path, '.zenith', 'thumbnails', name);

    test('a cover wider than a card gets one, at the card width', () async {
      final wide = img.encodePng(img.Image(width: 1600, height: 900));

      final rel = await service.addImageBytes(tmp.path, wide);

      expect(rel, path.join('.zenith', 'images', '01.png'));
      final written = File(thumbnail('01.png'));
      expect(written.existsSync(), isTrue);
      final decoded = img.decodePng(written.readAsBytesSync())!;
      expect(decoded.width, AppConstants.modCardDecodeWidth);
      expect(decoded.height, 360, reason: 'the aspect ratio is kept');
    });

    test('an image no wider than a card gets none', () async {
      // Nothing to gain: the original already decodes at card size.
      final small = img.encodePng(img.Image(width: 640, height: 360));

      await service.addImageBytes(tmp.path, small);

      expect(File(thumbnail('01.png')).existsSync(), isFalse);
    });

    test('a jpeg cover gets a png thumbnail under its own number', () async {
      final wide = img.encodeJpg(img.Image(width: 1280, height: 720));

      final rel = await service.addImageBytes(tmp.path, wide, extension: 'jpg');

      expect(rel, path.join('.zenith', 'images', '01.jpg'));
      expect(File(thumbnail('01.png')).existsSync(), isTrue);
    });

    test('an animated format is stored as it is, with no thumbnail', () async {
      // A copy of the first frame would stand in for the whole animation.
      final gif = img.encodeGif(img.Image(width: 1600, height: 900));

      final rel = await service.addImageBytes(tmp.path, gif, extension: 'gif');

      expect(rel, path.join('.zenith', 'images', '01.gif'));
      expect(File(thumbnail('01.png')).existsSync(), isFalse);
    });

    test('bytes that do not decode still import, without one', () async {
      final rel = await service.addImageBytes(tmp.path, [1, 2, 3]);

      expect(rel, path.join('.zenith', 'images', '01.png'));
      expect(File(thumbnail('01.png')).existsSync(), isFalse);
    });

    test('removing a managed image takes its thumbnail with it', () async {
      final wide = img.encodePng(img.Image(width: 1600, height: 900));
      final rel = (await service.addImageBytes(tmp.path, wide))!;
      final image = path.join(tmp.path, rel);
      expect(File(thumbnail('01.png')).existsSync(), isTrue);

      await service.removeManagedImage(tmp.path, image);

      expect(File(image).existsSync(), isFalse);
      expect(File(thumbnail('01.png')).existsSync(), isFalse);
    });

    test('removing never touches a file the mod author shipped', () async {
      final preview = File(path.join(tmp.path, 'Preview.png'))
        ..writeAsBytesSync([1]);

      await service.removeManagedImage(tmp.path, preview.path);

      expect(preview.existsSync(), isTrue);
    });
  });
}

File _plainFile(String path) => IOOverrides.runWithIOOverrides(() => File(path), _NoOverrides());

final class _NoOverrides extends IOOverrides {}

class _Busy {
  _Busy(this.left);
  int left;
}

/// A file whose rename fails as busy while [busy] has any left.
class _BusyFile extends Fake implements File {
  _BusyFile(this.path, this.busy) : _file = _plainFile(path);

  @override
  final String path;
  final _Busy busy;
  final File _file;

  @override
  Future<File> writeAsBytes(List<int> bytes, {FileMode mode = FileMode.write, bool flush = false}) =>
      _file.writeAsBytes(bytes, mode: mode, flush: flush);

  @override
  Future<bool> exists() => _file.exists();

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) => _file.delete(recursive: recursive);

  @override
  Future<File> rename(String newPath) {
    if (busy.left-- > 0) throw FileSystemException('busy', path, const OSError('Device or resource busy', 16));
    return _file.rename(newPath);
  }
}
