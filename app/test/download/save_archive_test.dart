import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/download/save_archive.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late File archive;
  late String folder;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('save_archive_test');
    archive = File(p.join(temp.path, 'app', 'mod (2).rar'));
    await archive.create(recursive: true);
    await archive.writeAsString('new');
    folder = p.join(temp.path, 'Downloads');
  });
  tearDown(() => temp.delete(recursive: true));

  test("moves the file under the author's name, making the folder when it is missing", () async {
    final saved = await saveArchiveTo(archive, folder, name: 'mod.rar');

    expect(saved.path, p.join(folder, 'mod.rar'));
    expect(await saved.readAsString(), 'new');
    expect(await archive.exists(), isFalse, reason: "the app's folder keeps no copy");
  });

  test('never overwrites a file of that name', () async {
    final taken = File(p.join(folder, 'mod.rar'));
    await taken.create(recursive: true);
    await taken.writeAsString('old');

    final saved = await saveArchiveTo(archive, folder, name: 'mod.rar');

    expect(p.basename(saved.path), 'mod (2).rar');
    expect(await saved.readAsString(), 'new');
    expect(await taken.readAsString(), 'old');
  });

  test('a folder that cannot be made throws and leaves the file where it was', () async {
    await File(folder).writeAsString('a file, not a folder');

    await expectLater(saveArchiveTo(archive, folder, name: 'mod.rar'), throwsA(isA<FileSystemException>()));
    expect(await archive.readAsString(), 'new');
  });

  // /dev/shm is a disk of its own on Linux, which a rename from the temp folder can't reach unless that is there too.
  test('copies onto another disk, leaving no partial and no source', () async {
    final other = await Directory('/dev/shm').createTemp('save_archive_test');
    addTearDown(() => other.delete(recursive: true));

    final saved = await saveArchiveTo(archive, other.path, name: 'mod.rar');

    expect(await saved.readAsString(), 'new');
    expect(await archive.exists(), isFalse);
    expect([for (final entry in other.listSync()) p.basename(entry.path)], ['mod.rar']);
  }, skip: Directory('/dev/shm').existsSync() ? false : 'no second disk to copy to');
}
