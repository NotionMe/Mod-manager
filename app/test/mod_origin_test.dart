import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/models/installed_file.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_ingest.dart';
import 'package:zenith/models/mod_metadata.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';

/// **The sidecar's machine-owned half, and the shape of a mod folder.**
///
/// A folder is a stack of downloads written bottom-up. Most of what this file
/// pins is defensive: a sidecar travels with its mod folder, so one can arrive
/// from a stranger carrying anything at all — and a parse that threw here would
/// have the file treated as absent and **replaced wholesale on the next save**,
/// destroying the user's own description, tags and images.
void main() {
  group('confidence parsing fails safe', () {
    test('an unrecognised tier degrades to unknown, never to exact', () {
      // Load-bearing, not defensive style. A future build inventing a stronger
      // tier must never be read by this build as a claim it can act on: `exact`
      // is the one tier the update check reports a definite verdict on.
      expect(OriginConfidence.parse('attested'), OriginConfidence.unknown);
      expect(OriginConfidence.parse('verified'), OriginConfidence.unknown);
      expect(OriginConfidence.parse('EXACT'), OriginConfidence.unknown,
          reason: 'the wire form is lowercase; anything else is not a match');
      expect(OriginConfidence.parse(null), OriginConfidence.unknown);
      expect(OriginConfidence.parse(42), OriginConfidence.unknown);
      expect(OriginConfidence.parse({'a': 1}), OriginConfidence.unknown);
    });

    test('known tiers round-trip', () {
      for (final tier in OriginConfidence.values) {
        expect(OriginConfidence.parse(tier.wire), tier);
      }
    });

    test('only exact and user count as confirmed', () {
      for (final tier in OriginConfidence.values) {
        expect(
          tier.isConfirmed,
          tier == OriginConfidence.exact || tier == OriginConfidence.user,
          reason: 'tier ${tier.wire}',
        );
      }
    });
  });

  group('provenance parsing', () {
    test('defaults to the least-privileged source', () {
      expect(OriginProvenance.parse('something_new'),
          OriginProvenance.importedFolder);
      expect(OriginProvenance.parse(null), OriginProvenance.importedFolder);
    });

    test('known values round-trip', () {
      for (final source in OriginProvenance.values) {
        expect(OriginProvenance.parse(source.wire), source);
      }
    });
  });

  /// **Position is the truth; the tag is a check on it.**
  group('the role tag', () {
    test('is written from the position, whatever it was given', () {
      // A caller cannot put a `base` above the bottom by asking for one: the
      // write that places a layer sets the role, and every path that reorders
      // re-derives it.
      final origin = ModOrigin(
        provenance: OriginProvenance.downloaded,
        downloads: const [
          ModDownload(modId: 1),
          // Deliberately mislabelled.
          ModDownload(role: DownloadRole.base, modId: 2),
        ],
      ).withLayerOnTop(const ModDownload(modId: 3));

      expect(origin.downloads.map((d) => d.role),
          [DownloadRole.base, DownloadRole.patch, DownloadRole.patch]);
    });

    test('a stored tag that disagrees with its index loses', () {
      // The reason it is stored at all: a sidecar is a file people open and
      // share, and a hand edit that reordered the list would otherwise change
      // what every entry means in silence. The mismatch is logged, not obeyed.
      final origin = ModOrigin.fromJson({
        'provenance': 'downloaded',
        'downloads': [
          {'role': 'patch', 'mod_id': 1},
          {'role': 'base', 'mod_id': 2},
        ],
      })!;

      expect(origin.downloads.map((d) => d.role),
          [DownloadRole.base, DownloadRole.patch]);
      expect(origin.base!.modId, 1);
    });

    test('an unrecognised tag is not obeyed either', () {
      final origin = ModOrigin.fromJson({
        'provenance': 'downloaded',
        'downloads': [
          {'role': 'sideways', 'mod_id': 1},
        ],
      })!;

      expect(origin.base!.role, DownloadRole.base);
    });

    test('round-trips for a stack written by this build', () {
      final origin = ModOrigin(
        provenance: OriginProvenance.downloaded,
        downloads: const [
          ModDownload(modId: 1),
          ModDownload(role: DownloadRole.patch, modId: 2),
        ],
      );

      expect(ModOrigin.fromJson(origin.toJson()), origin);
    });
  });

  group('serialisation', () {
    final full = ModOrigin(
      source: 'gamebanana',
      provenance: OriginProvenance.downloaded,
      ingest: const ModIngest(
        mode: IngestMode.combined,
        folders: ['Mod', 'Dependency'],
        siblingGroup: 'abc123',
        patchShaped: true,
        patchFiles: ['Body.dds'],
      ),
      installedAt: DateTime.utc(2026, 8, 9, 12, 30),
      installedAtIsProxy: true,
      tracking: OriginTracking.off,
      downloads: const [
        ModDownload(
          modId: 700727,
          modIdConfidence: OriginConfidence.user,
          fileId: 1428172,
          version: '3.0',
          versionLabel: 'white hair ver',
          versionConfidence: OriginConfidence.exact,
          archiveMd5: '9e107d9d372bb6826bd81d3542a419d6',
          baselineRemoteDate: null,
          updatesDismissedUntil: null,
          files: [InstalledFile(path: 'Ellen.ini', bytes: 12)],
        ),
        ModDownload(
          role: DownloadRole.patch,
          modId: 605460,
          modIdConfidence: OriginConfidence.exact,
          fileId: 1473174,
          versionConfidence: OriginConfidence.exact,
          baselineRemoteDate: null,
          files: [
            InstalledFile(path: 'Body.dds', role: InstalledFileRole.replaced),
          ],
        ),
      ],
    );

    test('round-trips every field', () {
      // Exhaustive on purpose: the rescan guard compares the whole block, so a
      // field that did not survive the trip is a card that keeps its old
      // verdict after a write that succeeded.
      expect(ModOrigin.fromJson(full.toJson()), full);
    });

    test('omits everything that equals its read-side default', () {
      // Absence already means "default" on read, so writing them would add
      // noise to a file users can open without adding information.
      final json = ModOrigin(
        provenance: OriginProvenance.importedFolder,
        downloads: const [ModDownload(modId: 1)],
      ).toJson();

      expect(json.keys, ['provenance', 'downloads']);
      expect((json['downloads'] as List).single, {'role': 'base', 'mod_id': 1});
    });

    test('an empty stack is absent rather than an empty list', () {
      // A block that records only how the folder got here is a real state —
      // every mod the offline backfill could derive nothing about — and `[]`
      // adds nothing to it.
      final json =
          const ModOrigin(provenance: OriginProvenance.importedFolder).toJson();
      expect(json.containsKey('downloads'), isFalse);
      expect(ModOrigin.fromJson(json)!.downloads, isEmpty);
    });

    test('version and version_label stay distinct', () {
      // Conflating them makes two variants of one release look like two
      // releases, which is the mistake the update check exists to avoid.
      final back = ModOrigin.fromJson(ModOrigin(
        provenance: OriginProvenance.downloaded,
        downloads: const [
          ModDownload(modId: 1, version: '3.0', versionLabel: 'white hair ver'),
        ],
      ).toJson())!;

      expect(back.base!.version, '3.0');
      expect(back.base!.versionLabel, 'white hair ver');
    });

    test('dates are stored as ISO-8601 UTC', () {
      final json = ModOrigin(
        provenance: OriginProvenance.downloaded,
        installedAt: DateTime.utc(2026, 1, 2, 3, 4, 5),
        downloads: [
          ModDownload(
            modId: 1,
            baselineRemoteDate: DateTime.utc(2026, 2, 3),
            updatesDismissedUntil: DateTime.utc(2026, 3, 4),
          ),
        ],
      ).toJson();

      expect(json['installed_at'], '2026-01-02T03:04:05.000Z');
      final layer = (json['downloads'] as List).single as Map;
      expect(layer['baseline_remote_date'], '2026-02-03T00:00:00.000Z');
      expect(layer['updates_dismissed_until'], '2026-03-04T00:00:00.000Z');
    });
  });

  group('fromJson never throws', () {
    test('for a non-object', () {
      for (final raw in ['nonsense', 42, true, <int>[1], null]) {
        expect(ModOrigin.fromJson(raw), isNull, reason: '$raw');
      }
    });

    test('for wrongly-typed scalars', () {
      final origin = ModOrigin.fromJson({
        'source': 42,
        'provenance': <String>[],
        'installed_at': 12345,
        'installed_at_is_proxy': 'yes',
        'tracking': <String, String>{},
        'ingest': 'not an object',
        'downloads': {'not': 'a list'},
      })!;

      expect(origin.source, isNull);
      expect(origin.provenance, OriginProvenance.importedFolder);
      expect(origin.installedAt, isNull);
      expect(origin.installedAtIsProxy, isFalse);
      expect(origin.tracking, OriginTracking.auto);
      expect(origin.ingest, isNull);
      expect(origin.downloads, isEmpty);
    });

    test('a stringly-typed id is tolerated rather than rejected', () {
      // A hand-edited or foreign sidecar may hold the string form, and
      // refusing it loudly would cost the user their file.
      final origin = ModOrigin.fromJson({
        'provenance': 'downloaded',
        'downloads': [
          {'mod_id': '700727', 'file_id': ' 1428172 '},
        ],
      })!;

      expect(origin.base!.modId, 700727);
      expect(origin.base!.fileId, 1428172);
    });

    test('and the surrounding user data survives it', () {
      // The whole point. `ModMetadata.fromJson` must not lose a description
      // because the machine-owned half was garbage.
      final metadata = ModMetadata.fromJson({
        'description': 'mine',
        'tags': ['a'],
        'origin': 'nonsense',
      });

      expect(metadata.description, 'mine');
      expect(metadata.tags, ['a']);
      expect(metadata.origin, isNull);
    });
  });

  group('the stack', () {
    ModOrigin stack(List<ModDownload> downloads) => ModOrigin(
          provenance: OriginProvenance.downloaded,
          downloads: downloads,
        );

    test('base is the bottom and patches are everything above it', () {
      final origin = stack(const [
        ModDownload(modId: 1),
        ModDownload(role: DownloadRole.patch, modId: 2),
        ModDownload(role: DownloadRole.patch, modId: 3),
      ]);

      expect(origin.base!.modId, 1);
      expect(origin.patches.map((d) => d.modId), [2, 3]);
      expect(origin.isMixed, isTrue);
    });

    test('an empty stack has no base and is not mixed', () {
      final origin = stack(const []);
      expect(origin.base, isNull);
      expect(origin.patches, isEmpty);
      expect(origin.isMixed, isFalse);
      expect(origin.hasIdentity, isFalse);
    });

    test('a layer is found and addressed by its page and its place', () {
      final origin = stack(const [
        ModDownload(modId: 1),
        ModDownload(role: DownloadRole.patch, modId: 2),
      ]);

      expect(origin.downloadOf(const DownloadKey.patch(2))!.role, DownloadRole.patch);
      expect(origin.indexOf(const DownloadKey.patch(2)), 1);
      expect(origin.indexOf(const DownloadKey.base(2)), -1, reason: 'page 2 is not the base');
      expect(origin.indexOf(const DownloadKey.base(999)), -1);
      expect(origin.downloadOf(const DownloadKey.base(999)), isNull);
    });

    test('the key follows the position, not the stored tag', () {
      // A fixture or a hand edit can carry a stale role; the position wins.
      final origin = stack(const [ModDownload(modId: 1), ModDownload(modId: 1, fileId: 2)]);

      expect(origin.keyAt(1), const DownloadKey.patch(1));
      expect(origin.indexOf(const DownloadKey.patch(1)), 1);
    });

    test('only layers that name a page are trackable', () {
      final origin = stack(const [
        ModDownload(modId: 1),
        ModDownload(role: DownloadRole.patch),
      ]);

      expect(origin.trackable.map((d) => d.modId), [1]);
    });

    test('a base and a patch of one page are two layers, and both are kept', () {
      // A lone `.ini` fix on the base's own page: one id, two files.
      final origin = ModOrigin.fromJson({
        'provenance': 'downloaded',
        'downloads': [
          {'mod_id': 1, 'file_id': 10},
          {'mod_id': 1, 'file_id': 20},
        ],
      })!;

      expect(origin.downloads.map((d) => d.fileId), [10, 20]);
      expect(origin.patches.single.role, DownloadRole.patch);
    });

    test('a second patch of one page is kept on top of the first', () {
      final origin = ModOrigin.fromJson({
        'provenance': 'downloaded',
        'downloads': [
          {'mod_id': 1, 'file_id': 10},
          {'mod_id': 2, 'file_id': 20},
          {'mod_id': 2, 'file_id': 30},
        ],
      })!;

      expect(origin.downloads.map((d) => d.fileId), [10, 20, 30]);
      expect(origin.downloadOf(const DownloadKey.patch(2))!.fileId, 20, reason: 'the page key reaches the lower one');
    });

    test('a layer recording the same page and file as one below it is dropped', () {
      // One download recorded twice. Kept, a write by key would reach only one
      // of the two copies.
      final origin = ModOrigin.fromJson({
        'provenance': 'downloaded',
        'downloads': [
          {'mod_id': 1, 'file_id': 10},
          {'mod_id': 1, 'file_id': 10},
          {'mod_id': 1, 'file_id': 30},
        ],
      })!;

      expect(origin.downloads.map((d) => d.fileId), [10, 30],
          reason: 'the duplicate goes, and the next patch of the page is the first one');
    });

    test('a layer with a uid is kept though it records the same page and file as one below it', () {
      // The same file installed twice is two layers, each with its own uid and copies, and it reads back as written.
      const patch = ModDownload(role: DownloadRole.patch, uid: 'a0000001', modId: 2, fileId: 20);
      final written = const ModOrigin(provenance: OriginProvenance.downloaded, downloads: [ModDownload(uid: 'b0000001', modId: 1)])
          .withLayerOnTop(patch)
          .withLayerOnTop(patch.withUid(null));

      final reread = ModOrigin.fromJson(written.toJson())!;

      expect(reread, written);
      expect(reread.downloads.map((d) => d.uid).toSet(), hasLength(3));
    });

    test('a key that reaches two patches of one page is known to', () {
      final origin = ModOrigin(provenance: OriginProvenance.downloaded, downloads: const [
        ModDownload(modId: 1, fileId: 10),
        ModDownload(role: DownloadRole.patch, modId: 1, fileId: 20),
        ModDownload(role: DownloadRole.patch, modId: 2, fileId: 30),
        ModDownload(role: DownloadRole.patch, modId: 2, fileId: 40),
      ]);

      expect(origin.namesTwoLayers(const DownloadKey.base(1)), isFalse);
      expect(origin.namesTwoLayers(const DownloadKey.patch(1)), isFalse, reason: 'a base and a patch of one page');
      expect(origin.namesTwoLayers(const DownloadKey.patch(2)), isTrue);
      expect(origin.namesTwoLayers(const DownloadKey.patch(9)), isFalse);
    });

    test('a stack of one layer per page round-trips unchanged', () {
      final origin = ModOrigin.fromJson({
        'provenance': 'downloaded',
        'downloads': [
          {'mod_id': 1, 'file_id': 10, 'version_label': 'Main'},
          {'role': 'patch', 'mod_id': 2, 'file_id': 20},
          {'role': 'patch', 'mod_id': 3},
        ],
      })!;

      expect(ModOrigin.fromJson(origin.toJson()), origin);
      expect(origin.downloads, hasLength(3));
    });

    test('a layer that knows nothing is kept, because its position is a fact',
        () {
      // The one rule here that would be wrong in the old shape: a companion
      // with no identity was worthless, because a companion *was* an identity.
      // Dropping this one would renumber everything above it, turning a patch
      // into the thing it was written over.
      final origin = ModOrigin.fromJson({
        'provenance': 'downloaded',
        'downloads': [
          <String, Object?>{},
          {'mod_id': 2},
        ],
      })!;

      expect(origin.downloads, hasLength(2));
      expect(origin.base!.hasIdentity, isFalse);
      expect(origin.patches.single.modId, 2);
    });

    test('an entry that is not an object at all is dropped', () {
      final origin = ModOrigin.fromJson({
        'provenance': 'downloaded',
        'downloads': [
          'nonsense',
          {'mod_id': 2},
        ],
      })!;

      expect(origin.downloads.map((d) => d.modId), [2]);
    });

    test('order is part of the value identity', () {
      // Unlike the set it replaced: order is meaning now, so two layers swapped
      // is a different folder and the rescan guard has to say so.
      final one = stack(const [
        ModDownload(modId: 1),
        ModDownload(role: DownloadRole.patch, modId: 2),
      ]);
      final other = stack(const [
        ModDownload(modId: 2),
        ModDownload(role: DownloadRole.patch, modId: 1),
      ]);

      expect(one, isNot(other));
    });
  });

  group('writing to the stack', () {
    ModOrigin patchFolder() => ModOrigin(
          provenance: OriginProvenance.downloaded,
          ingest: const ModIngest(patchShaped: true),
          downloads: const [ModDownload(modId: 605460)],
        );

    test('withBaseInserted puts the named mod underneath', () {
      final named = patchFolder().withBaseInserted(const ModDownload(
        modId: 585282,
        modIdConfidence: OriginConfidence.user,
      ));

      expect(named.downloads.map((d) => d.modId), [585282, 605460]);
      expect(named.downloads.map((d) => d.role),
          [DownloadRole.base, DownloadRole.patch]);
    });

    test('the flag records the ingest and the depth answers the question', () {
      // `patch_shaped` says what was taken in, which never stops being true; a
      // second layer says somebody has since named what it applies to. Writing
      // the answer into the flag would make it unrecoverable, and undoing a
      // wrong answer has to stay possible.
      final folder = patchFolder();
      expect(folder.needsBase, isTrue);

      final named = folder.withBaseInserted(const ModDownload(modId: 585282));
      expect(named.ingest!.patchShaped, isTrue, reason: 'still what it was');
      expect(named.needsBase, isFalse, reason: 'but no longer being asked');

      // And removing the base asks again.
      expect(named.withoutDownload(const DownloadKey.base(585282)).needsBase, isTrue);
    });

    test('an empty stack gains a layer for the folder\'s own download', () {
      // Without it the record would read as "this folder is that mod", which
      // is the one thing it is not.
      final named = ModOrigin(
        provenance: OriginProvenance.importedFolder,
        ingest: const ModIngest(patchShaped: true),
      ).withBaseInserted(const ModDownload(modId: 585282));

      expect(named.downloads, hasLength(2));
      expect(named.base!.modId, 585282);
      expect(named.patches.single.hasIdentity, isFalse);
      expect(named.needsBase, isFalse);
    });

    test('withLayerOnTop adds a second patch of a page on top of the first', () {
      // One page often carries several different patches, and nothing tells a newer version of one from another.
      final once = patchFolder().withLayerOnTop(const ModDownload(
        modId: 700,
        version: '1.0',
      ));
      final twice = once.withLayerOnTop(const ModDownload(
        modId: 700,
        version: '1.1',
      ));

      expect(twice.downloads.map((d) => d.modId), [605460, 700, 700]);
      expect(twice.patches.map((d) => d.version), ['1.0', '1.1']);
      expect(twice.patches.first, once.patches.single, reason: 'the first keeps its uid, and so its store');
    });

    test('withLayerOnTop never drops the base, even of the same page', () {
      // A patch whose file comes from its base's own page goes on top of it.
      final base = ModOrigin(
        provenance: OriginProvenance.downloaded,
        downloads: const [ModDownload(modId: 700, fileId: 1)],
      );
      final patched = base.withLayerOnTop(const ModDownload(modId: 700, fileId: 2));

      expect(patched.downloads.map((d) => d.fileId), [1, 2]);
      expect(patched.base!.fileId, 1);

      // A second fix from that page goes on top of the first.
      final again = patched.withLayerOnTop(const ModDownload(modId: 700, fileId: 3));
      expect(again.downloads.map((d) => d.fileId), [1, 2, 3]);
    });

    test('a layer with no id is always additive', () {
      // There is nothing to match it against, and two hand-dragged patches in
      // one folder is a real shape.
      const unnamed = ModDownload(files: [InstalledFile(path: 'a.dds')]);
      final twice =
          patchFolder().withLayerOnTop(unnamed).withLayerOnTop(unnamed);

      expect(twice.downloads, hasLength(3));
    });

    test('withDownload amends one layer and moves nothing', () {
      final origin = patchFolder().withLayerOnTop(const ModDownload(modId: 700));
      final amended =
          origin.withDownload(const DownloadKey.base(605460), (d) => d.copyWith(fileId: 42));

      expect(amended.downloads.map((d) => d.modId), [605460, 700]);
      expect(amended.base!.fileId, 42);
      expect(amended.patches.single.fileId, isNull);
    });

    test('withBase creates a layer when the stack is empty', () {
      // The write for anything that resolves what the folder *is* — the
      // backfill and the resolve dialog — where an empty stack is ordinary.
      final origin = const ModOrigin(
        provenance: OriginProvenance.importedFolder,
      ).withBase((d) => d.copyWith(modId: 555));

      expect(origin.base!.modId, 555);
      expect(origin.base!.role, DownloadRole.base);
    });

    test('withoutDownload re-derives the roles of what is left', () {
      final origin = ModOrigin(
        provenance: OriginProvenance.downloaded,
        downloads: const [
          ModDownload(modId: 1),
          ModDownload(role: DownloadRole.patch, modId: 2),
        ],
      );

      final left = origin.withoutDownload(const DownloadKey.base(1));
      expect(left.downloads.single.modId, 2);
      expect(left.downloads.single.role, DownloadRole.base,
          reason: 'it is the bottom of what is left, so it says so');
    });

    group('withDismissal', () {
      ModOrigin folder() => ModOrigin(
            provenance: OriginProvenance.downloaded,
            downloads: const [
              ModDownload(modId: 1),
              ModDownload(role: DownloadRole.patch, modId: 2),
            ],
          );

      test('lands on the layer it names and no other', () {
        // A dismissal is a statement about one page's releases. Applied to the
        // wrong layer it silences nothing and stamps another mod's release date
        // where it can hide a finding nobody dismissed.
        final until = DateTime.utc(2026, 5, 1);
        final amended = folder().withDismissal(subject: const DownloadKey.patch(2), until: until);

        expect(amended.downloadOf(const DownloadKey.patch(2))!.updatesDismissedUntil, until);
        expect(amended.base!.updatesDismissedUntil, isNull);
      });

      test('on a page that is the base and a patch, dates only the layer named', () {
        final samePage = ModOrigin(
          provenance: OriginProvenance.downloaded,
          downloads: const [
            ModDownload(modId: 1, fileId: 10),
            ModDownload(role: DownloadRole.patch, modId: 1, fileId: 20),
          ],
        );
        final until = DateTime.utc(2026, 5, 1);
        final amended = samePage.withDismissal(subject: const DownloadKey.patch(1), until: until);

        expect(amended.patches.single.updatesDismissedUntil, until);
        expect(amended.base!.updatesDismissedUntil, isNull);
      });

      test('dates both of two patches of one page, which share the key and the verdict', () {
        final twoOfPage = ModOrigin(
          provenance: OriginProvenance.downloaded,
          downloads: const [
            ModDownload(modId: 1),
            ModDownload(role: DownloadRole.patch, modId: 7, fileId: 20),
            ModDownload(role: DownloadRole.patch, modId: 7, fileId: 30),
          ],
        );
        final until = DateTime.utc(2026, 5, 1);
        final amended = twoOfPage.withDismissal(subject: const DownloadKey.patch(7), until: until);

        expect(amended.patches.map((p) => p.updatesDismissedUntil), [until, until]);
        expect(amended.base!.updatesDismissedUntil, isNull);
        expect(amended.withDismissal(subject: const DownloadKey.patch(7), until: null).patches.map((p) => p.updatesDismissedUntil),
            [null, null]);
      });

      test('a null cutoff is the undo', () {
        final amended = folder()
            .withDismissal(subject: const DownloadKey.patch(2), until: DateTime.utc(2026))
            .withDismissal(subject: const DownloadKey.patch(2), until: null);

        expect(amended.downloadOf(const DownloadKey.patch(2))!.updatesDismissedUntil, isNull);
      });

      test('a subject this block no longer carries changes nothing', () {
        // Falling back to another layer would dismiss the wrong mod's
        // releases, and a verdict computed against a block that has since moved
        // on is exactly when that happens.
        final origin = folder();
        expect(origin.withDismissal(subject: const DownloadKey.base(999), until: DateTime.utc(2026)),
            origin);
        expect(origin.withDismissal(subject: const DownloadKey.patch(1), until: DateTime.utc(2026)), origin,
            reason: 'page 1 is the base here, not a patch');
      });
    });
  });

  /// **Reading a sidecar written in the flat shape.**
  ///
  /// Identity on the block itself plus a `companions` list with roles relative
  /// to it. The shape never shipped — 2.2.2 predates the whole origin block —
  /// so the only sidecars in it were written by development builds, and this is
  /// a read-side migration with no version bump: the next save emits a stack.
  group('the flat shape migrates to a stack', () {
    test('a folder with one download becomes a one-deep stack', () {
      final origin = ModOrigin.fromJson({
        'source': 'gamebanana',
        'provenance': 'downloaded',
        'mod_id': 585282,
        'mod_id_confidence': 'exact',
        'file_id': 1433843,
        'version': '1.2',
        'version_label': 'Main file',
        'version_confidence': 'exact',
        'archive_md5': 'abc',
        'remote_missing': true,
        'installed_at': '2026-01-01T00:00:00.000Z',
      })!;

      expect(origin.downloads, hasLength(1));
      final base = origin.base!;
      expect(base.modId, 585282);
      expect(base.modIdConfidence, OriginConfidence.exact);
      expect(base.fileId, 1433843);
      expect(base.version, '1.2');
      expect(base.versionLabel, 'Main file');
      expect(base.versionConfidence, OriginConfidence.exact);
      expect(base.archiveMd5, 'abc');
      expect(base.toJson().containsKey('remote_missing'), isFalse,
          reason: 'a key this build does not read is not carried into the stack');
      // The folder's own facts stay on the folder.
      expect(origin.installedAt, DateTime.utc(2026));
      expect(origin.source, 'gamebanana');
    });

    test('a base companion goes underneath the block\'s own identity', () {
      // The flat shape's own fields were the *patch* in this ordering, and the
      // companion was the mod it patched. As a stack the base is at the bottom.
      final origin = ModOrigin.fromJson({
        'provenance': 'downloaded',
        'mod_id': 605460,
        'companions': [
          {'role': 'base', 'mod_id': 585282, 'mod_id_confidence': 'user'},
        ],
      })!;

      expect(origin.downloads.map((d) => d.modId), [585282, 605460]);
      expect(origin.base!.modIdConfidence, OriginConfidence.user);
      expect(origin.patches.single.role, DownloadRole.patch);
    });

    test('a patch companion goes on top', () {
      final origin = ModOrigin.fromJson({
        'provenance': 'downloaded',
        'mod_id': 585282,
        'companions': [
          {'role': 'patch', 'mod_id': 605460, 'mod_id_confidence': 'exact'},
        ],
      })!;

      expect(origin.downloads.map((d) => d.modId), [585282, 605460]);
    });

    test('the two orderings of one folder migrate to the same stack', () {
      // **The asymmetry the stack removed**, checked at the seam where it still
      // exists. Same two mods, mirror-image records, one answer.
      final patchPrimary = ModOrigin.fromJson({
        'provenance': 'downloaded',
        'mod_id': 605460,
        'companions': [
          {'role': 'base', 'mod_id': 585282},
        ],
      })!;
      final modPrimary = ModOrigin.fromJson({
        'provenance': 'downloaded',
        'mod_id': 585282,
        'companions': [
          {'role': 'patch', 'mod_id': 605460},
        ],
      })!;

      expect(patchPrimary.downloads.map((d) => d.modId),
          modPrimary.downloads.map((d) => d.modId));
    });

    test('the ingest file list moves to the layer that wrote it', () {
      final origin = ModOrigin.fromJson({
        'provenance': 'downloaded',
        'mod_id': 585282,
        'ingest': {
          'mode': 'separate',
          'folders': ['Ellen'],
          'patch_files': ['Body.dds'],
          'files': [
            {'path': 'Ellen.ini', 'role': 'added', 'bytes': 12},
          ],
        },
      })!;

      expect(origin.base!.files.single.path, 'Ellen.ini');
      expect(origin.base!.files.single.bytes, 12);
      // `patch_files` stays on the folder: it is the flat compatibility list.
      expect(origin.ingest!.patchFiles, ['Body.dds']);
    });

    test('a companion naming the block\'s own mod is dropped', () {
      // The flat shape never shipped, and in it a companion naming the block's
      // own mod is that one download said twice: it records no file of its own
      // to tell it apart as a patch of the same page.
      final origin = ModOrigin.fromJson({
        'provenance': 'downloaded',
        'mod_id': 585282,
        'companions': [
          {'role': 'patch', 'mod_id': 585282},
        ],
      })!;

      expect(origin.downloads, hasLength(1));
    });

    test('a block with nothing in it migrates to an empty stack', () {
      // Every mod the offline backfill could derive nothing about.
      final origin = ModOrigin.fromJson({'provenance': 'imported_folder'})!;
      expect(origin.downloads, isEmpty);
      expect(origin.hasIdentity, isFalse);
    });

    test('a `downloads` key wins outright', () {
      // A sidecar this build wrote is never re-migrated, so a stale `mod_id`
      // left beside the stack cannot resurrect itself.
      final origin = ModOrigin.fromJson({
        'provenance': 'downloaded',
        'mod_id': 999,
        'downloads': [
          {'role': 'base', 'mod_id': 1},
        ],
      })!;

      expect(origin.downloads.map((d) => d.modId), [1]);
    });

    test('the next write emits the stack and drops the flat keys', () {
      final json = ModOrigin.fromJson({
        'provenance': 'downloaded',
        'mod_id': 585282,
        'companions': [
          {'role': 'patch', 'mod_id': 605460},
        ],
      })!
          .toJson();

      expect(json.containsKey('mod_id'), isFalse);
      expect(json.containsKey('companions'), isFalse);
      expect((json['downloads'] as List), hasLength(2));
    });
  });

  group('ingest', () {
    test('a missing folders list is empty, not null', () {
      expect(ModIngest.fromJson({'mode': 'separate'})!.folders, isEmpty);
    });

    test('drops non-string folder entries', () {
      final ingest = ModIngest.fromJson({
        'mode': 'separate',
        'folders': ['Good', 42, null, '', 'Also good'],
      })!;
      expect(ingest.folders, ['Good', 'Also good']);
    });

    test('an empty ingest emits nothing but the mode', () {
      expect(const ModIngest().toJson(), {'mode': 'separate'});
      expect(const ModIngest().isEmpty, isTrue);
    });

    group('patch_shaped', () {
      // Knowable only at install — after the base mod's files are dragged in
      // around a patch, the folder is indistinguishable from an ordinary one.
      // So it has to survive the sidecar, or it is worth nothing.
      test('round-trips', () {
        const ingest = ModIngest(patchShaped: true);
        expect(ingest.toJson()['patch_shaped'], true);
        expect(ModIngest.fromJson(ingest.toJson())!.patchShaped, isTrue);
      });

      test('is absent from the json when false', () {
        expect(const ModIngest().toJson().containsKey('patch_shaped'), isFalse);
        expect(ModIngest.fromJson({'mode': 'separate'})!.patchShaped, isFalse);
      });

      test('anything but true reads as false', () {
        for (final raw in [null, 'true', 1, 'yes']) {
          expect(
            ModIngest.fromJson({'mode': 'separate', 'patch_shaped': raw})!
                .patchShaped,
            isFalse,
            reason: '$raw',
          );
        }
      });

      test('is part of the value identity', () {
        expect(const ModIngest(patchShaped: true), isNot(const ModIngest()));
        expect(const ModIngest(patchShaped: true).isEmpty, isFalse);
      });
    });

    /// **The flat patch-file list, kept for compatibility.**
    ///
    /// The authority is each layer's own `files`; this is the derived union an
    /// already-released build can still read. It stays a `string[]` permanently:
    /// that build filters the key to strings, so per-download objects there
    /// would read as *no* patch files and the next base update would flatten
    /// the patch away.
    group('patch_files', () {
      test('round-trips', () {
        const ingest = ModIngest(patchFiles: ['Textures/Body.dds', 'fix.ini']);
        expect(ingest.toJson()['patch_files'], ['Textures/Body.dds', 'fix.ini']);
        expect(ModIngest.fromJson(ingest.toJson())!.patchFiles,
            ['Textures/Body.dds', 'fix.ini']);
      });

      test('keeps the spelling it was given', () {
        // On-disk spelling, because these paths open files. Lower-casing them
        // here would delete nothing on Linux and leave a second copy behind.
        const ingest = ModIngest(patchFiles: ['Textures/BodyA.dds']);
        expect(ModIngest.fromJson(ingest.toJson())!.patchFiles,
            ['Textures/BodyA.dds']);
      });

      test('is absent from the json when empty', () {
        expect(const ModIngest().toJson().containsKey('patch_files'), isFalse);
        expect(ModIngest.fromJson({'mode': 'separate'})!.patchFiles, isEmpty);
      });

      test('drops entries that are not usable paths', () {
        final ingest = ModIngest.fromJson({
          'mode': 'separate',
          'patch_files': ['Body.dds', 42, null, '', 'fix.ini'],
        })!;
        expect(ingest.patchFiles, ['Body.dds', 'fix.ini']);
      });

      test('anything but a list reads as empty', () {
        for (final raw in ['Body.dds', 42, true, <String, String>{}]) {
          expect(
            ModIngest.fromJson({'mode': 'separate', 'patch_files': raw})!
                .patchFiles,
            isEmpty,
            reason: '$raw',
          );
        }
      });

      test('the ingest carries no per-file record of its own', () {
        // Those belong to the layer that wrote them. Pinned so nothing puts a
        // per-download field back on a per-folder record.
        expect(
          const ModIngest(patchFiles: ['a.dds']).toJson().keys,
          ['mode', 'patch_files'],
        );
      });
    });
  });

  group('layer uids', () {
    const origin = ModOrigin(provenance: OriginProvenance.downloaded);
    final hex8 = matches(RegExp(r'^[0-9a-f]{8}$'));

    ModOrigin parse(List<Map<String, Object?>> downloads) =>
        ModOrigin.fromJson({'provenance': 'downloaded', 'downloads': downloads})!;

    test('round-trip through the sidecar', () {
      final stack = origin.copyWith(downloads: const [
        ModDownload(uid: '3f9a0c2e', modId: 1),
        ModDownload(role: DownloadRole.patch, uid: '00ff00ff', modId: 2),
      ]);
      final json = stack.toJson();
      expect((json['downloads'] as List).first['uid'], '3f9a0c2e');
      expect(ModOrigin.fromJson(json), stack);
    });

    test('a value not shaped like a minted uid is read as none, since it names a directory', () {
      final parsed = parse([
        {'uid': '../../etc', 'mod_id': 1},
        {'uid': 'ABCDEF12', 'mod_id': 2},
        {'uid': 12345678, 'mod_id': 3},
        {'uid': 'abc', 'mod_id': 4},
      ]);
      expect(parsed.downloads.map((d) => d.uid), everyElement(isNull));
    });

    test('a uid a lower layer already has is read as none, and parsing mints nothing', () {
      final parsed = parse([
        {'uid': '3f9a0c2e', 'mod_id': 1},
        {'uid': '3f9a0c2e', 'mod_id': 2},
        {'mod_id': 3},
      ]);
      expect(parsed.downloads.map((d) => d.uid), ['3f9a0c2e', null, null]);
    });

    test('uid is part of equality', () {
      expect(const ModDownload(uid: '3f9a0c2e'), isNot(const ModDownload(uid: '00ff00ff')));
      expect(const ModDownload(uid: '3f9a0c2e').hashCode, const ModDownload(uid: '3f9a0c2e').hashCode);
    });

    test('every rebuild of a layer carries it', () {
      const layer = ModDownload(uid: '3f9a0c2e', modId: 1, fileId: 10);
      expect(layer.copyWith(fileId: 11).uid, '3f9a0c2e');
      expect(layer.boundTo(modId: 2, confidence: OriginConfidence.user).uid, '3f9a0c2e');
      expect(layer.updatedTo(modId: 1, file: const GbFile(idRow: 12)).uid, '3f9a0c2e');
      expect(layer.withDateOnly(DateTime.utc(2026)).uid, '3f9a0c2e');
      expect(layer.withVersionBaseline(OriginConfidence.unknown, null).uid, '3f9a0c2e');
      expect(layer.withUpdatesUndismissed().uid, '3f9a0c2e');
      expect(layer.withUid(null).uid, isNull);
    });

    test('a layer put on top is given one, unique in the stack, and the layers below are left as they are', () {
      final stack = origin.copyWith(downloads: const [ModDownload(modId: 1)]);
      final once = stack.withLayerOnTop(const ModDownload(modId: 2));
      final twice = once.withLayerOnTop(const ModDownload());
      expect(twice.downloads.first.uid, isNull, reason: 'the base predates uids; the scan names it');
      expect(twice.downloads[1].uid, hex8);
      expect(twice.downloads[2].uid, hex8);
      expect(twice.downloads[1].uid, isNot(twice.downloads[2].uid));
      expect(twice.downloads[1].uid, once.downloads[1].uid, reason: 'a second patch does not rename the first');
    });

    test('a layer arriving with a uid keeps it, unless a lower layer has it', () {
      final stack = origin.copyWith(downloads: const [ModDownload(uid: '3f9a0c2e', modId: 1)]);
      expect(stack.withLayerOnTop(const ModDownload(uid: '00ff00ff')).downloads.last.uid, '00ff00ff');
      final clash = stack.withLayerOnTop(const ModDownload(uid: '3f9a0c2e')).downloads.last.uid;
      expect(clash, allOf(hex8, isNot('3f9a0c2e')));
    });

    test('a base inserted under a patch is given one, and so is the folder\'s own layer an empty stack gains', () {
      final named = origin
          .copyWith(downloads: const [ModDownload(uid: '3f9a0c2e', modId: 2)])
          .withBaseInserted(const ModDownload(modId: 1));
      expect(named.downloads.first.uid, hex8);
      expect(named.downloads.last.uid, '3f9a0c2e');

      final fromEmpty = origin.withBaseInserted(const ModDownload(modId: 1));
      expect(fromEmpty.downloads.map((d) => d.uid), everyElement(hex8));
      expect(fromEmpty.downloads.first.uid, isNot(fromEmpty.downloads.last.uid));
    });

    test('withPatches names the patches it is given and leaves the base alone', () {
      final stack = origin.copyWith(downloads: const [ModDownload(modId: 1)]);
      final next = stack.withPatches(const [ModDownload(uid: '00ff00ff', modId: 2), ModDownload(modId: 3)]);
      expect(next.downloads.first.uid, isNull);
      expect(next.downloads[1].uid, '00ff00ff');
      expect(next.downloads[2].uid, hex8);
    });

    test('withBase keeps the uid of the base it replaces, whatever the replacement carries', () {
      final stack = origin.copyWith(downloads: const [
        ModDownload(uid: '3f9a0c2e', modId: 1, fileId: 10),
        ModDownload(role: DownloadRole.patch, uid: '00ff00ff', modId: 2),
      ]);
      final replaced = stack.withBase((_) => const ModDownload(modId: 1, fileId: 11));
      expect(replaced.downloads.first.uid, '3f9a0c2e');
      expect(replaced.downloads.first.fileId, 11);
      expect(stack.withBase((_) => const ModDownload(uid: 'aaaaaaaa')).downloads.first.uid, '3f9a0c2e');
      expect(stack.withBase((_) => const ModDownload(uid: '00ff00ff')).downloads.first.uid, '3f9a0c2e');
    });

    test('withBase names the base an empty stack gains, and leaves an unnamed base already there to the scan', () {
      expect(origin.withBase((d) => d.boundTo(modId: 1, confidence: OriginConfidence.user)).downloads.single.uid, hex8);
      final unnamed = origin.copyWith(downloads: const [ModDownload(modId: 1)]);
      expect(unnamed.withBase((d) => d.copyWith(fileId: 10)).downloads.single.uid, isNull);
    });

    group('no operation leaves two layers with one uid', () {
      final stack = origin.copyWith(downloads: const [
        ModDownload(uid: 'aaaaaaaa', modId: 1),
        ModDownload(role: DownloadRole.patch, uid: 'bbbbbbbb', modId: 2),
      ]);
      void unique(ModOrigin o) {
        final uids = o.downloads.map((d) => d.uid).toList();
        expect(uids, everyElement(hex8));
        expect(uids.toSet(), hasLength(uids.length), reason: '$uids');
      }

      test('a base inserted with the uid a patch holds gets a fresh one, and the patch keeps its own', () {
        final inserted = stack.withBaseInserted(const ModDownload(uid: 'bbbbbbbb', modId: 9));
        unique(inserted);
        expect(inserted.downloads.map((d) => d.uid).skip(1), ['aaaaaaaa', 'bbbbbbbb']);
      });

      test('a new base with the uid a patch holds gets a fresh one', () {
        final replaced = stack.withBase((_) => const ModDownload(uid: 'bbbbbbbb', modId: 9));
        unique(replaced);
        expect(replaced.downloads.last.uid, 'bbbbbbbb');
      });

      test('patches given with the base\'s uid, or one uid twice, get fresh ones', () {
        final next = stack.withPatches(const [
          ModDownload(uid: 'aaaaaaaa', modId: 2),
          ModDownload(uid: 'cccccccc', modId: 3),
          ModDownload(uid: 'cccccccc', modId: 4),
        ]);
        unique(next);
        expect(next.downloads.first.uid, 'aaaaaaaa');
        expect(next.downloads[2].uid, 'cccccccc', reason: 'the lower of two keeps it');
      });
    });

    test('layerByUid and withoutLayer address a layer by its uid, page or no page', () {
      final stack = origin.copyWith(downloads: const [
        ModDownload(uid: 'aaaaaaaa', modId: 1),
        ModDownload(role: DownloadRole.patch, uid: 'bbbbbbbb'),
        ModDownload(role: DownloadRole.patch, uid: 'cccccccc', modId: 3),
      ]);
      expect(stack.layerByUid('bbbbbbbb')?.modId, isNull);
      expect(stack.layerByUid('dddddddd'), isNull);

      final without = stack.withoutLayer('bbbbbbbb');
      expect(without.downloads.map((d) => d.uid), ['aaaaaaaa', 'cccccccc']);
      expect(without.downloads.last.role, DownloadRole.patch);
      expect(stack.withoutLayer('dddddddd'), stack);
    });

    group('withPatchOrder', () {
      final stack = origin.copyWith(downloads: const [
        ModDownload(uid: 'aaaaaaaa', modId: 1),
        ModDownload(role: DownloadRole.patch, uid: 'bbbbbbbb', modId: 2),
        ModDownload(role: DownloadRole.patch, uid: 'cccccccc', modId: 3),
        ModDownload(role: DownloadRole.patch, uid: 'dddddddd', modId: 4),
      ]);
      List<String?> uids(ModOrigin o) => o.downloads.map((d) => d.uid).toList();

      test('puts the patches in the order given, the base staying at the bottom', () {
        expect(uids(stack.withPatchOrder(['dddddddd', 'bbbbbbbb', 'cccccccc'])),
            ['aaaaaaaa', 'dddddddd', 'bbbbbbbb', 'cccccccc']);
      });

      test('moves only the patches it names, in the places they hold', () {
        expect(uids(stack.withPatchOrder(['dddddddd', 'bbbbbbbb'])), ['aaaaaaaa', 'dddddddd', 'cccccccc', 'bbbbbbbb']);
      });

      test('ignores the base, unknown uids and repeats', () {
        expect(uids(stack.withPatchOrder(['aaaaaaaa', 'cccccccc', 'eeeeeeee', 'bbbbbbbb', 'cccccccc'])),
            ['aaaaaaaa', 'cccccccc', 'bbbbbbbb', 'dddddddd']);
      });

      test('re-derives the roles from the new positions', () {
        final moved = stack.withPatchOrder(['dddddddd', 'cccccccc', 'bbbbbbbb']);
        expect(moved.downloads.first.role, DownloadRole.base);
        expect(moved.patches.map((d) => d.role), everyElement(DownloadRole.patch));
      });
    });

    test('withLayerUids names every unnamed or repeated layer and is the same object when none is', () {
      final named = origin.copyWith(downloads: const [ModDownload(uid: 'aaaaaaaa', modId: 1)]);
      expect(identical(named.withLayerUids(), named), isTrue);

      final unnamed = origin.copyWith(downloads: const [
        ModDownload(modId: 1),
        ModDownload(role: DownloadRole.patch, uid: 'bbbbbbbb', modId: 2),
        ModDownload(role: DownloadRole.patch, uid: 'bbbbbbbb', modId: 3),
      ]);
      final fixed = unnamed.withLayerUids();
      expect(fixed.downloads.map((d) => d.uid), everyElement(hex8));
      expect(fixed.downloads.map((d) => d.uid).toSet(), hasLength(3));
      expect(fixed.downloads[1].uid, 'bbbbbbbb', reason: 'the lower holder of a repeated uid keeps it');
    });
  });
}
