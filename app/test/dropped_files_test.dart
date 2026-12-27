import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/installed_file.dart';
import 'package:zenith/services/update_apply/dropped_files.dart';

/// **Which of the last version's files the new one leaves out**, decided with no folder and no download.
///
/// The rule is a set difference with one refusal: a file the new version's own `.ini` still asks for stays. What then
/// happens to each path that comes out (what is under it, who else records it) is the planner's, in
/// `layer_moves_test.dart` and the applier's tests.
void main() {
  InstalledFile added(String path) => InstalledFile(path: path, role: InstalledFileRole.added);

  DroppedFiles plan({
    List<InstalledFile> recorded = const [],
    Set<String> incoming = const {},
    Set<String> onDisk = const {},
    Set<String> incomingReferences = const {},
  }) =>
      planDroppedFiles(
        recorded: recorded,
        incoming: incoming,
        onDisk: onDisk,
        incomingReferences: incomingReferences,
      );

  test('a file the new version has no name for comes out', () {
    // The author dropped a shader, and no `.ini` in the folder references it, so no reference check can see it.
    final result = plan(
      recorded: [added('ellen.ini'), added('ShaderFixes/glow.hlsl')],
      incoming: {'ellen.ini'},
      onDisk: {'ellen.ini', 'shaderfixes/glow.hlsl'},
    );

    expect(result.takeOut, ['ShaderFixes/glow.hlsl']);
    expect(result.stillNeeded, isEmpty);
  });

  test('a file the new version ships again is left to the copy', () {
    final result = plan(
      recorded: [added('ellen.ini'), added('Body.dds')],
      incoming: {'ellen.ini', 'body.dds'},
      onDisk: {'ellen.ini', 'body.dds'},
    );

    expect(result.takeOut, isEmpty);
    expect(result.stillNeeded, isEmpty);
  });

  test('paths are compared normalised and handed on as recorded', () {
    // A lower-cased path handed to `File` deletes nothing on Linux and names a file the user does not have.
    final result = plan(
      recorded: [added('Textures/BodyA.dds')],
      incoming: {'ellen.ini'},
      onDisk: {'textures/bodya.dds'},
    );

    expect(result.takeOut, ['Textures/BodyA.dds']);
  });

  test('a download with no record decides nothing', () {
    // A folder installed before the record existed. Guessing which files are the mod's would delete the mod.
    final result = plan(incoming: {'ellen.ini'}, onDisk: {'ellen.ini', 'body.dds'});

    expect(result, same(DroppedFiles.nothing));
  });

  test('a file the new version asks for but did not bring stays', () {
    // The template-`.ini` idiom: an author who replaced one component ships a fraction of what their own `.ini`
    // references. Removing this would break a working mod on the update meant to improve it.
    final result = plan(
      recorded: [added('Textures/Body.dds')],
      incoming: {'ellen.ini'},
      onDisk: {'textures/body.dds'},
      incomingReferences: {'textures/body.dds'},
    );

    expect(result.stillNeeded, ['Textures/Body.dds']);
    expect(result.takeOut, isEmpty);
  });

  test('a recorded file already gone still comes out, for the planner to name', () {
    final result = plan(
      recorded: [added('ellen.ini'), added('Glow.dds')],
      incoming: {'ellen.ini'},
      onDisk: {'ellen.ini'},
      incomingReferences: {'glow.dds'},
    );

    expect(result.takeOut, ['Glow.dds'], reason: 'asked for but not on disk is nothing to keep');
    expect(result.stillNeeded, isEmpty);
  });
}
