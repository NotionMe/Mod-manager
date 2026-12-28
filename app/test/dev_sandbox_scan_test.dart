@TestOn('linux')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/log/log_level.dart';
import 'package:zenith/utils/dev_sandbox.dart';
import 'package:path/path.dart' as p;

import 'support/log_capture.dart';
import 'support/temp_library.dart';

/// The library scan in a development build: a mod folder that is a link out of the sandbox is skipped, so nothing the
/// app does to a mod can reach a folder outside it.
void main() {
  late TempLibrary library;
  late Directory outside;

  setUp(() async {
    library = await TempLibrary.create();
    outside = Directory.systemTemp.createTempSync('zzz_outside_sandbox_');
    addTearDown(() => outside.deleteSync(recursive: true));
    library.createMod('Ellen Maid');
    final elsewhere = Directory(p.join(outside.path, 'Miyabi Kimono'))..createSync();
    Link(p.join(library.mods.path, 'Miyabi Kimono')).createSync(elsewhere.path);
  });

  test('a development build skips a mod folder linked out of the sandbox, with a warning naming it', () async {
    DevSandbox.overrideForTests(active: true, root: library.root.path);
    final log = LogCapture.install();

    expect(await library.service.scanMods(), ['Ellen Maid']);
    final skipped = log.records.where((r) => r.fields.values.contains(p.join(library.mods.path, 'Miyabi Kimono')));
    expect(skipped, hasLength(1));
    expect(skipped.single.level, LogLevel.warning);
  });

  test('a development build keeps a mod folder linked to elsewhere in the sandbox', () async {
    DevSandbox.overrideForTests(active: true, root: library.root.path);
    final elsewhere = Directory(p.join(library.root.path, 'Nicole'))..createSync();
    Link(p.join(library.mods.path, 'Nicole')).createSync(elsewhere.path);

    expect(await library.service.scanMods(), unorderedEquals(['Ellen Maid', 'Nicole']));
  });

  test('a development build skips every mod of a library outside the sandbox', () async {
    DevSandbox.overrideForTests(active: true, root: outside.path);

    // Miyabi Kimono is the link that leads into this sandbox.
    expect(await library.service.scanMods(), ['Miyabi Kimono']);
  });

  test('a release build scans both', () async {
    DevSandbox.overrideForTests(active: false);

    expect(await library.service.scanMods(), unorderedEquals(['Ellen Maid', 'Miyabi Kimono']));
  });
}
