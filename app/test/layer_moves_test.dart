import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/installed_file.dart';
import 'package:zenith/models/layer_uid.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/services/folder_contents.dart';
import 'package:zenith/services/ini_resources.dart';
import 'package:zenith/services/layer_moves.dart';

/// **Which files move where when the layer on top at a path changes.**
///
/// The rule every plan keeps: at each path a patch records, the topmost layer recording it has its version on disk and
/// every other one has its version in its own store. These pin the moves that keep it true for a reorder, a Take out
/// and a placement, with no folder involved.
void main() {
  const replaced = InstalledFileRole.replaced;
  const added = InstalledFileRole.added;

  LayerView layer(String uid, Map<String, InstalledFileRole> files, {bool base = false}) => LayerView(
        uid: uid,
        isBase: base,
        files: {
          for (final MapEntry(key: path, value: role) in files.entries)
            normalizeIniPath(path): InstalledFile(path: path, role: role),
        },
      );

  FolderContents disk(Iterable<String> paths) => FolderContents(
        files: {for (final p in paths) normalizeIniPath(p)},
        actualPaths: {for (final p in paths) normalizeIniPath(p): p},
      );

  Set<(String, String)> held(Iterable<(String, String)> entries) =>
      {for (final (uid, p) in entries) (uid, normalizeIniPath(p))};

  final base = layer('base', const {}, base: true);

  group('who records a path', () {
    test('the base counts where a patch says replaced, whatever its own file list names', () {
      final stack = [
        layer('base', {'own.ini': added, 'New.dds': added}, base: true),
        layer('p1', {'Body.dds': replaced, 'New.dds': added}),
        layer('p2', {'Body.dds': replaced}),
      ];
      expect(ownersAt(stack, 'body.dds'), ['base', 'p1', 'p2']);
      expect(ownersAt(stack, 'New.dds'), ['p1'], reason: 'the patch says the base had no version there');
      expect(roleAt(stack, 'New.dds', occupied: true), added, reason: 'the role a new layer takes agrees');
      expect(ownersAt(stack, 'own.ini'), isEmpty, reason: 'no patch records it');
      expect(ownersAt(stack, 'nothing.dds'), isEmpty);
    });

    test('a new placement takes the role of the lowest patch at the path, else whether it was occupied', () {
      final stack = [base, layer('p1', {'New.dds': added})];
      expect(roleAt(stack, 'new.dds', occupied: true), added, reason: 'the base has no version of it');
      expect(roleAt(stack, 'Other.dds', occupied: true), replaced);
      expect(roleAt(stack, 'Other.dds', occupied: false), added);
    });

    test('facts are built from a record only once every layer has a uid', () {
      const origin = ModOrigin(provenance: OriginProvenance.downloaded, downloads: [
        ModDownload(uid: 'aaaaaaaa', modId: 1),
        ModDownload(role: DownloadRole.patch, modId: 2),
      ]);
      expect(LayerFacts.of(origin), isNull);
      final facts = LayerFacts.of(origin.withLayerUids())!;
      expect(facts.stack.map((l) => l.isBase), [true, false]);
    });
  });

  group('planReorder', () {
    test('patches that share no path move no file', () {
      final facts = LayerFacts(
        stack: [base, layer('p1', {'a.dds': replaced}), layer('p2', {'b.dds': replaced})],
        onDisk: disk(['a.dds', 'b.dds']),
      );
      final plan = planReorder(facts, ['p2', 'p1']);
      expect(plan.moves, isEmpty);
      expect(plan.swaps, isEmpty);
      expect(plan.isRefused, isFalse);
    });

    test('at a shared path the old top is stashed and the new top raised, path by path', () {
      final facts = LayerFacts(
        stack: [
          base,
          layer('p1', {'Ellen.ini': replaced, 'Body.dds': replaced}),
          layer('p2', {'Ellen.ini': replaced, 'Body.dds': replaced}),
        ],
        held: held([('p1', 'Ellen.ini'), ('p1', 'Body.dds'), ('base', 'Ellen.ini')]),
        onDisk: disk(['Ellen.ini', 'Body.dds']),
      );
      final plan = planReorder(facts, ['p2', 'p1']);
      expect(plan.moves, const [
        Stash('p2', 'Ellen.ini'),
        Raise('p1', 'Ellen.ini'),
        Stash('p2', 'Body.dds'),
        Raise('p1', 'Body.dds'),
      ]);
      expect(plan.swaps.single.now, 'p1');
      expect(plan.swaps.single.was, 'p2');
      expect(plan.swaps.single.paths, ['Ellen.ini', 'Body.dds']);
    });

    test('a copy no store holds refuses the reorder, naming the layer, the path and the layer it would go over', () {
      final facts = LayerFacts(
        stack: [base, layer('p1', {'Body.dds': replaced}), layer('p2', {'Body.dds': replaced})],
        onDisk: disk(['Body.dds']),
      );
      final plan = planReorder(facts, ['p2', 'p1']);
      expect(plan.isRefused, isTrue);
      expect(plan.refused, const [LayerRefusal(uid: 'p1', path: 'Body.dds', over: 'p2')]);
      expect(plan.moves, isEmpty);
    });

    test('a path gone from disk is left alone, neither moved nor refused', () {
      final facts = LayerFacts(
        stack: [base, layer('p1', {'Body.dds': replaced}), layer('p2', {'Body.dds': replaced})],
        onDisk: disk(const []),
      );
      final plan = planReorder(facts, ['p2', 'p1']);
      expect(plan.moves, isEmpty);
      expect(plan.refused, isEmpty);
      expect(plan.gone, ['Body.dds']);
    });

    test('paths are grouped by the pair of layers they swap', () {
      final facts = LayerFacts(
        stack: [
          base,
          layer('p1', {'a.dds': replaced, 'b.dds': replaced}),
          layer('p2', {'c.dds': replaced}),
          layer('p3', {'a.dds': replaced, 'b.dds': replaced, 'c.dds': replaced}),
        ],
        held: held([('p1', 'a.dds'), ('p1', 'b.dds'), ('p2', 'c.dds')]),
        onDisk: disk(['a.dds', 'b.dds', 'c.dds']),
      );
      final plan = planReorder(facts, ['p3', 'p1', 'p2']);
      expect([for (final s in plan.swaps) (s.now, s.was, s.paths.join(','))], [
        ('p1', 'p3', 'a.dds,b.dds'),
        ('p2', 'p3', 'c.dds'),
      ]);
    });

    test('moves are spelled as the folder spells the file', () {
      final facts = LayerFacts(
        stack: [base, layer('p1', {'textures/body.dds': replaced}), layer('p2', {'textures/body.dds': replaced})],
        held: held([('p1', 'Textures/Body.dds')]),
        onDisk: disk(['Textures/Body.dds']),
      );
      expect(planReorder(facts, ['p2', 'p1']).moves, const [
        Stash('p2', 'Textures/Body.dds'),
        Raise('p1', 'Textures/Body.dds'),
      ]);
    });

    test('an order naming only some patches leaves the others in place', () {
      // p2 has no file list; moving p1 over p3 is the only change.
      final facts = LayerFacts(
        stack: [base, layer('p1', {'x.dds': replaced}), layer('p2', const {}), layer('p3', {'x.dds': replaced})],
        held: held([('p1', 'x.dds')]),
        onDisk: disk(['x.dds']),
      );
      expect(planReorder(facts, ['p3', 'p1']).moves, const [Stash('p3', 'x.dds'), Raise('p1', 'x.dds')]);
    });

    test('a path the lower patch added and the upper went over swaps like any other', () {
      final facts = LayerFacts(
        stack: [base, layer('p1', {'New.dds': added}), layer('p2', {'New.dds': added})],
        held: held([('p1', 'New.dds')]),
        onDisk: disk(['New.dds']),
      );
      final plan = planReorder(facts, ['p2', 'p1']);
      expect(plan.moves, const [Stash('p2', 'New.dds'), Raise('p1', 'New.dds')]);
      expect(plan.isRefused, isFalse);
    });

    test('three patches, the bottom one moved to the top: each path takes the new top over its old one', () {
      final facts = LayerFacts(
        stack: [
          base,
          layer('p1', {'x.dds': replaced, 'y.dds': replaced}),
          layer('p2', {'x.dds': replaced, 'y.dds': replaced, 'z.dds': replaced}),
          layer('p3', {'x.dds': replaced, 'z.dds': replaced}),
        ],
        held: held([('base', 'x.dds'), ('p1', 'x.dds'), ('p2', 'x.dds'), ('p1', 'y.dds'), ('p2', 'z.dds')]),
        onDisk: disk(['x.dds', 'y.dds', 'z.dds']),
      );
      final plan = planReorder(facts, ['p2', 'p3', 'p1']);
      expect(plan.moves, const [
        Stash('p3', 'x.dds'),
        Raise('p1', 'x.dds'),
        Stash('p2', 'y.dds'),
        Raise('p1', 'y.dds'),
      ], reason: 'z stays p3\'s: p2 is still under it');
    });

    test('a layer with no files moved past ones with files moves nothing', () {
      final facts = LayerFacts(
        stack: [base, layer('p1', {'x.dds': replaced}), layer('p2', const {}), layer('p3', {'x.dds': replaced})],
        held: held([('p1', 'x.dds')]),
        onDisk: disk(['x.dds']),
      );
      expect(planReorder(facts, ['p2', 'p1', 'p3']).moves, isEmpty);
      expect(planReorder(facts, ['p1', 'p3', 'p2']).moves, isEmpty);
      expect(planReorder(facts, ['p1', 'p3', 'p2']).isRefused, isFalse);
    });

    test('the order the record is written in and the order the files are moved to are one rule', () {
      InstalledFile file(String path) => InstalledFile(path: path, role: replaced);
      final origin = ModOrigin(provenance: OriginProvenance.downloaded, downloads: [
        const ModDownload(uid: 'b0b0b0b0', modId: 1),
        ModDownload(role: DownloadRole.patch, uid: 'aaaaaaaa', modId: 2, files: [file('x.dds'), file('y.dds')]),
        const ModDownload(role: DownloadRole.patch, uid: 'bbbbbbbb', modId: 3),
        ModDownload(role: DownloadRole.patch, uid: 'cccccccc', modId: 4, files: [file('x.dds')]),
        ModDownload(role: DownloadRole.patch, uid: 'dddddddd', modId: 5, files: [file('y.dds')]),
      ]);
      final facts = LayerFacts.of(
        origin,
        held: {
          for (final uid in ['b0b0b0b0', 'aaaaaaaa', 'cccccccc', 'dddddddd'])
            for (final p in ['x.dds', 'y.dds']) (uid, p),
        },
        onDisk: disk(['x.dds', 'y.dds']),
      )!;
      const orders = [
        ['dddddddd', 'aaaaaaaa'],
        ['cccccccc', 'aaaaaaaa', 'dddddddd'],
        ['b0b0b0b0', 'dddddddd', 'nope', 'aaaaaaaa', 'dddddddd'],
        ['bbbbbbbb', 'aaaaaaaa'],
        <String>[],
      ];
      for (final order in orders) {
        final recorded = origin.withPatchOrder(order);
        final after = LayerFacts.of(recorded)!.stack;
        expect(
          [for (final l in orderPatches(facts.stack, (l) => l.uid, order)) l.uid],
          [for (final d in recorded.downloads) d.uid],
          reason: '$order',
        );
        final plan = planReorder(facts, order);
        for (final p in ['x.dds', 'y.dds']) {
          final raised = [for (final m in plan.moves) if (m is Raise && m.path == p) m.uid];
          final top = raised.isEmpty ? ownersAt(facts.stack, p).last : raised.single;
          expect(top, ownersAt(after, p).last, reason: '$order at $p');
        }
      }
    });
  });

  group('planTakeOut', () {
    // P1 under P2, both changing x, after a base update: the base's store holds the new base's x, P1's store P1's x,
    // and P2's x is on disk.
    final stack = [
      base,
      layer('p1', {'x.dds': replaced}),
      layer('p2', {'x.dds': replaced}),
    ];
    final stores = held([('base', 'x.dds'), ('p1', 'x.dds')]);

    test('taking out the top raises the lower patch\'s version out of its store, one move', () {
      final plan = planTakeOut(LayerFacts(stack: stack, held: stores, onDisk: disk(['x.dds'])), 'p2');
      expect(plan.moves, const [Raise('p1', 'x.dds')]);
    });

    test('taking out the lower first changes nothing on disk: the top\'s file stays', () {
      final plan = planTakeOut(LayerFacts(stack: stack, held: stores, onDisk: disk(['x.dds'])), 'p1');
      expect(plan.moves, isEmpty);
      expect(plan.covered, ['x.dds']);
    });

    test('then taking out the other puts the base\'s version back', () {
      final after = [base, layer('p2', {'x.dds': replaced})];
      final plan = planTakeOut(LayerFacts(stack: after, held: held([('base', 'x.dds')]), onDisk: disk(['x.dds'])), 'p2');
      expect(plan.moves, const [Raise('base', 'x.dds')]);
    });

    test('a file nothing is under is deleted, and an added file with a patch below comes back from that patch', () {
      final facts = LayerFacts(
        stack: [base, layer('p1', {'shared.dds': added}), layer('p2', {'shared.dds': added, 'own.dds': added})],
        held: held([('p1', 'shared.dds')]),
        onDisk: disk(['shared.dds', 'own.dds']),
      );
      final plan = planTakeOut(facts, 'p2');
      expect(plan.moves, const [Raise('p1', 'shared.dds'), Delete('own.dds')]);
    });

    test('a copy under it that no store holds is left as the patch made it, and named', () {
      final facts = LayerFacts(stack: [base, layer('p1', {'x.dds': replaced})], onDisk: disk(['x.dds']));
      final plan = planTakeOut(facts, 'p1');
      expect(plan.moves, isEmpty);
      expect(plan.unrecoverable, ['x.dds']);
    });

    test('a recorded file gone from disk is left alone, and named', () {
      final facts = LayerFacts(stack: [base, layer('p1', {'x.dds': added})], onDisk: disk(const []));
      final plan = planTakeOut(facts, 'p1');
      expect(plan.moves, isEmpty);
      expect(plan.gone, ['x.dds']);
    });

    test('raises come before deletes', () {
      final facts = LayerFacts(
        stack: [base, layer('p1', {'a.dds': added, 'b.dds': replaced, 'c.dds': added})],
        held: held([('base', 'b.dds')]),
        onDisk: disk(['a.dds', 'b.dds', 'c.dds']),
      );
      expect(planTakeOut(facts, 'p1').moves, const [
        Raise('base', 'b.dds'),
        Delete('a.dds'),
        Delete('c.dds'),
      ]);
    });

    test('the base, or a uid not in the stack, plans nothing', () {
      final facts = LayerFacts(stack: [layer('base', {'x.dds': added}, base: true)], onDisk: disk(['x.dds']));
      expect(planTakeOut(facts, 'base').moves, isEmpty);
      expect(planTakeOut(facts, 'nope').moves, isEmpty);
    });
  });

  group('planPlacement', () {
    test('a patch on top keeps the file under each path under its owner, then writes its own', () {
      final facts = LayerFacts(
        stack: [base, layer('p1', {'Body.dds': replaced})],
        onDisk: disk(['Body.dds', 'Ellen.ini']),
      );
      final plan = planPlacement(facts, 'p2', ['Body.dds', 'Ellen.ini', 'New.dds']);
      expect(plan.moves, const [
        Keep('p1', 'Body.dds'),
        Keep('base', 'Ellen.ini'),
        Write('Body.dds'),
        Write('Ellen.ini'),
        Write('New.dds'),
      ]);
    });

    test('a lower patch\'s own update writes a path a patch above records into its own store, not over the disk', () {
      final facts = LayerFacts(
        stack: [base, layer('p1', {'x.dds': replaced, 'y.dds': replaced}), layer('p2', {'x.dds': replaced})],
        onDisk: disk(['x.dds', 'y.dds', 'z.dds']),
      );
      final plan = planPlacement(facts, 'p1', ['x.dds', 'y.dds', 'z.dds']);
      expect(plan.moves, const [
        Keep('base', 'z.dds'),
        Put('p1', 'x.dds'),
        Write('y.dds'),
        Write('z.dds'),
      ], reason: 'y is already p1\'s on disk; z is new to p1, so the base\'s file there is kept first');
    });

    test('a path on disk is written as the folder spells it, so no second file appears beside it', () {
      final facts = LayerFacts(
        stack: [base, layer('p1', {'Ellen.ini': replaced, 'Textures/Body.dds': replaced}), layer('p2', {'Body.ib': added})],
        onDisk: disk(['Ellen.ini', 'Textures', 'Textures/Body.dds', 'Body.ib']),
      );
      expect(planPlacement(facts, 'p3', ['ellen.ini', 'textures/new.dds', 'Shaders/New.hlsl']).moves, const [
        Keep('p1', 'Ellen.ini'),
        Write('Ellen.ini'),
        Write('Textures/new.dds'),
        Write('Shaders/New.hlsl'),
      ], reason: 'a new file goes into the folder the disk already has, keeping its own name; a new folder keeps the incoming spelling');
      expect(planPlacement(facts, 'p1', ['ELLEN.INI', 'body.ib']).moves, const [
        Write('Ellen.ini'),
        Put('p1', 'Body.ib'),
      ]);
    });

    test('a bottom layer\'s own update has nothing under it to keep', () {
      final facts = LayerFacts(stack: [layer('only', {'x.dds': added}, base: true)], onDisk: disk(['x.dds', 'y.dds']));
      expect(planPlacement(facts, 'only', ['x.dds', 'y.dds']).moves, const [Write('x.dds'), Write('y.dds')]);
    });

    test("a bottom layer's own update deletes a dropped file nothing is under, and leaves one a patch records", () {
      final facts = LayerFacts(
        stack: [
          layer('only', {'x.dds': replaced, 'y.dds': added, 'z.dds': added}, base: true),
          layer('p1', {'z.dds': added}),
        ],
        onDisk: disk(['x.dds', 'y.dds', 'z.dds']),
      );
      final plan = planPlacement(facts, 'only', ['y.dds'], dropped: ['x.dds', 'z.dds']);
      expect(plan.moves, const [Write('y.dds'), Delete('x.dds')]);
      expect(plan.covered, ['z.dds']);
    });

    test('a dropped path comes out as Take out takes it, and a covered one only leaves the layer\'s store', () {
      final facts = LayerFacts(
        stack: [
          base,
          layer('p0', {'under.dds': replaced}),
          layer('p1', {'under.dds': replaced, 'alone.dds': added, 'covered.dds': added, 'gone.dds': added}),
          layer('p2', {'covered.dds': added}),
        ],
        held: held([('p0', 'under.dds'), ('p1', 'covered.dds')]),
        onDisk: disk(['under.dds', 'alone.dds', 'covered.dds']),
      );
      final plan = planPlacement(facts, 'p1', const [],
          dropped: ['under.dds', 'alone.dds', 'covered.dds', 'gone.dds', 'not-recorded.dds']);
      expect(plan.moves, const [
        Raise('p0', 'under.dds'),
        Delete('alone.dds'),
        Drop('p1', 'covered.dds'),
      ]);
      expect(plan.covered, ['covered.dds']);
      expect(plan.gone, ['gone.dds']);
    });
  });

  group('withBaseRelativeRoles', () {
    ModOrigin stack(List<List<InstalledFile>> patches) => ModOrigin(
          provenance: OriginProvenance.downloaded,
          downloads: [
            const ModDownload(modId: 1),
            for (final files in patches) ModDownload(role: DownloadRole.patch, files: files),
          ],
        );

    test('every patch at a path takes the lowest patch\'s role there', () {
      final origin = stack([
        [const InstalledFile(path: 'Body.dds', role: added)],
        [const InstalledFile(path: 'body.dds', role: replaced), const InstalledFile(path: 'x.ini', role: replaced)],
      ]);
      final normalised = withBaseRelativeRoles(origin);
      expect(normalised.patches.last.files.map((f) => (f.path, f.role)), [('body.dds', added), ('x.ini', replaced)]);
      expect(normalised.base, origin.base);
    });

    test('a record that already agrees is the same object', () {
      final origin = stack([
        [const InstalledFile(path: 'Body.dds', role: replaced)],
        [const InstalledFile(path: 'Body.dds', role: replaced)],
      ]);
      expect(identical(withBaseRelativeRoles(origin), origin), isTrue);
    });
  });
}
