import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/utils/replace_file.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;

  setUp(() => temp = Directory.systemTemp.createTempSync('zzz_replace_file_'));
  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  test('the new contents replace the old and no temporary file is left', () async {
    final target = File(p.join(temp.path, 'data.json'))..writeAsStringSync('old');

    await writeFileReplacing(target, 'new');

    expect(target.readAsStringSync(), 'new');
    expect(File('${target.path}.tmp').existsSync(), isFalse);
  });

  test('a failed rename throws and leaves no temporary file', () async {
    final target = File(p.join(temp.path, 'data.json'));
    Directory(target.path).createSync();

    await expectLater(writeFileReplacing(target, 'new'), throwsA(isA<FileSystemException>()));
    expect(File('${target.path}.tmp').existsSync(), isFalse);
  });
}
