import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/download/queue_policy.dart' show kUpdateLookaheadBytes, kUpdateLookaheadCount;
import 'package:zenith/services/update_apply/update_space.dart';
import 'package:path/path.dart' as p;

/// The Update N footer's space warning (`docs/update-runs.md` §10): what it adds up, and what it reads.
void main() {
  const megabyte = 1 << 20;
  const reading = UpdateSpaceReading(
    freeBytes: 500 * megabyte,
    folderBytes: {'Ellen': 100 * megabyte, 'Miyabi': 300 * megabyte},
  );

  group('the shortfall', () {
    test('a snapshot of every picked folder and the picked files, against the free space', () {
      expect(
        updateSpaceShortfall(reading, [
          (modId: 'Ellen', fileId: 1, fileBytes: 50 * megabyte),
          (modId: 'Miyabi', fileId: 2, fileBytes: 200 * megabyte),
        ]),
        (needed: 650 * megabyte, free: 500 * megabyte),
        reason: 'snapshots of 100 and 300 MB, both kept, and both files waiting at once',
      );
    });

    test('picks of one file are one download', () {
      expect(
        updateSpaceShortfall(reading, [
          (modId: 'Ellen', fileId: 1, fileBytes: 90 * megabyte),
          (modId: 'Miyabi', fileId: 1, fileBytes: 90 * megabyte),
        ]),
        isNull,
        reason: '90 MB once and 400 MB of snapshots fit in 500 MB',
      );
    });

    group('the archives count only as many as the lookahead lets wait at once', () {
      const gibibyte = kUpdateLookaheadBytes;
      // Nothing free, so every need is a shortfall and its figure can be read; no folder is measured.
      const full = UpdateSpaceReading(freeBytes: 0);
      int neededFor(List<int> files) => updateSpaceShortfall(full, [
            for (final (i, size) in files.indexed) (modId: 'mod$i', fileId: i, fileBytes: size),
          ])!.needed;

      test('the three largest files', () {
        expect(neededFor([10, 40, 30, 20, 50]), 120, reason: '50, 40 and 30');
        expect(kUpdateLookaheadCount, 3);
      });

      test('at most 1 GiB of them', () {
        expect(neededFor([600 * megabyte, 500 * megabyte, 400 * megabyte]), gibibyte);
      });

      test('or the largest file, when it alone is over 1 GiB, since it runs alone', () {
        expect(neededFor([1200 * megabyte, 500 * megabyte, 10 * megabyte]), 1200 * megabyte);
      });
    });

    test('nothing to say with no picks, a fit, or an unknown free space', () {
      expect(updateSpaceShortfall(reading, const []), isNull);
      expect(updateSpaceShortfall(reading, [(modId: 'Ellen', fileId: 1, fileBytes: 10 * megabyte)]), isNull);
      expect(
        updateSpaceShortfall(
          const UpdateSpaceReading(freeBytes: null),
          [(modId: 'Ellen', fileId: 1, fileBytes: 10 << 30)],
        ),
        isNull,
      );
    });

    test('a folder that was not measured counts as empty', () {
      expect(
        updateSpaceShortfall(reading, [(modId: 'Rina', fileId: 1, fileBytes: 501 * megabyte)]),
        (needed: 501 * megabyte, free: 500 * megabyte),
      );
    });
  });

  group('the reading', () {
    late Directory library;

    setUp(() {
      library = Directory.systemTemp.createTempSync('update_space_');
      File(p.join(library.path, 'Ellen', 'Ellen.ini')).createSync(recursive: true);
      File(p.join(library.path, 'Ellen', 'Ellen.ini')).writeAsBytesSync(List.filled(4096, 1));
    });

    tearDown(() => library.deleteSync(recursive: true));

    test('measures each listed folder once the free space is known', () async {
      final read = await readUpdateSpace(library.path, ['Ellen', 'Gone'], freeSpace: (_) async => 1234);
      expect(read.freeBytes, 1234);
      expect(read.folderBytes, {'Ellen': 4096, 'Gone': 0});
    });

    test('walks nothing when the free space cannot be read', () async {
      final read = await readUpdateSpace(library.path, ['Ellen'], freeSpace: (_) async => null);
      expect(read.freeBytes, isNull);
      expect(read.folderBytes, isEmpty);
    });

    test('asks nothing with no library set or nothing listed', () async {
      var asked = 0;
      Future<int?> free(String _) async => ++asked;
      expect((await readUpdateSpace('', ['Ellen'], freeSpace: free)).freeBytes, isNull);
      expect((await readUpdateSpace(library.path, const [], freeSpace: free)).freeBytes, isNull);
      expect(asked, 0);
    });
  });
}
