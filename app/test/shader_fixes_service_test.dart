import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/shader_fixes/shader_fixes_plan.dart';
import 'package:zenith/services/shader_fixes/shader_fixes_service.dart';
import 'package:zenith/services/update_apply/mod_activation_port.dart';
import 'package:zenith/utils/directory_copy.dart';
import 'package:path/path.dart' as p;

import 'support/temp_library.dart';

/// **A mod's `ShaderFixes/` goes into ZZMI's shader folder while the mod is on.**
///
/// Through the real activation path, against a temp library whose links folder
/// sits in a ZZMI root with a `d3dx.ini`, so the assertions are about the bytes
/// in the folder ZZMI reads.
void main() {
  late TempLibrary temp;
  late Directory shaders;

  const hashA = '1f6ab42231416fdb-vs_replace.txt';
  const hashB = '26214fb5eedfcbdd-ps_replace.txt';

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_shader_fixes_');
    File(p.join(temp.root.path, 'd3dx.ini'))
        .writeAsStringSync('[Rendering]\noverride_directory = ShaderFixes\n');
    shaders = Directory(p.join(temp.root.path, 'ShaderFixes'))..createSync();
    // ZZMI's own placeholder, which no mod placed.
    File(p.join(shaders.path, 'Sucrose.png')).writeAsStringSync('png');
  });

  File shader(String relative) => File(p.join(shaders.path, relative));

  /// Makes [dir] read-only for the rest of the test. False when that does not
  /// stop writes, as when running as root, so the caller skips instead of
  /// passing without testing anything.
  Future<bool> makeReadOnly(Directory dir) async {
    await Process.run('chmod', ['555', dir.path]);
    addTearDown(() => Process.run('chmod', ['755', dir.path]));
    try {
      File(p.join(dir.path, '.probe'))
        ..createSync()
        ..deleteSync();
      markTestSkipped('chmod does not stop writes for this user');
      return false;
    } on FileSystemException {
      return true;
    }
  }

  void installShaderMod(String name, Map<String, String> shaderFiles) {
    temp.createMod(name);
    temp.write(name, '$name.ini', '[ShaderOverrideX]\nhash = 1f6ab42231416fdb\n');
    shaderFiles.forEach((relative, contents) {
      temp.write(name, 'ShaderFixes/$relative', contents);
    });
  }

  test('enabling copies every shader file in, keeping its time', () async {
    installShaderMod('Jiggle', {
      hashA: 'shader a',
      'JiggleForgeRuntime/motion.hlsl': 'include',
    });
    final source = File(p.join(temp.modFolder('Jiggle').path, 'ShaderFixes', hashA));
    final shipped = DateTime(2025, 1, 2, 3, 4, 5);
    source.setLastModifiedSync(shipped);

    expect(await temp.service.activateMod('Jiggle'), isTrue);

    expect(shader(hashA).readAsStringSync(), 'shader a');
    expect(shader('JiggleForgeRuntime/motion.hlsl').existsSync(), isTrue);
    expect(shader(hashA).lastModifiedSync(), shipped);
    expect(Link(p.join(temp.saveMods.path, 'Jiggle')).existsSync(), isTrue);
  });

  test("disabling removes the mod's files, the cache ZZMI wrote, and emptied folders — nothing else",
      () async {
    installShaderMod('Jiggle', {hashA: 'shader a', 'JiggleForgeRuntime/motion.hlsl': 'x'});
    await temp.service.activateMod('Jiggle');
    shader('1f6ab42231416fdb-vs_replace.bin').writeAsStringSync('compiled by ZZMI');
    shader('0000000000000000-ps_replace.txt').writeAsStringSync('a hunting dump');

    expect(await temp.service.deactivateMod('Jiggle'), isTrue);

    expect(shader(hashA).existsSync(), isFalse);
    expect(shader('1f6ab42231416fdb-vs_replace.bin').existsSync(), isFalse);
    expect(Directory(p.join(shaders.path, 'JiggleForgeRuntime')).existsSync(), isFalse);
    expect(shader('Sucrose.png').existsSync(), isTrue);
    expect(shader('0000000000000000-ps_replace.txt').existsSync(), isTrue);
    expect(shaders.existsSync(), isTrue);
  });

  test('a file edited after it was placed survives a disable', () async {
    installShaderMod('Jiggle', {hashA: 'shader a'});
    await temp.service.activateMod('Jiggle');
    shader(hashA).writeAsStringSync('tweaked by the user');

    await temp.service.deactivateMod('Jiggle');

    expect(shader(hashA).readAsStringSync(), 'tweaked by the user');
  });

  test('a filename another mod placed refuses the enable, names it, and copies nothing', () async {
    installShaderMod('No Outlines', {hashA: 'from no outlines'});
    installShaderMod('Censor Remover', {hashB: 'b', hashA: 'from censor remover'});
    await temp.service.activateMod('No Outlines');

    await expectLater(
      temp.service.activateMod('Censor Remover'),
      throwsA(isA<ShaderPlacementRefused>()
          .having((r) => r.conflicts.single.path, 'path', hashA)
          .having((r) => r.conflicts.single.owner, 'owner', 'No Outlines')),
    );

    expect(shader(hashA).readAsStringSync(), 'from no outlines');
    expect(shader(hashB).existsSync(), isFalse);
    expect(Link(p.join(temp.saveMods.path, 'Censor Remover')).existsSync(), isFalse);
    expect(temp.config.activeMods, isNot(contains('Censor Remover')));
  });

  test('a file copied in by hand with the same bytes is used, announced, and left when the mod is off',
      () async {
    shader(hashA).writeAsStringSync('shader a');
    installShaderMod('Jiggle', {hashA: 'shader a', hashB: 'shader b'});
    final adopted = <ShaderAdoption>[];
    final restarts = <String>[];
    final adoptions = ShaderFixesService.adoptions.listen(adopted.add);
    final changes = ShaderFixesService.changes.listen(restarts.add);
    addTearDown(adoptions.cancel);
    addTearDown(changes.cancel);

    expect(await temp.service.activateMod('Jiggle'), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(adopted.single.mod, 'Jiggle');
    expect(adopted.single.count, 1);
    expect(restarts, ['Jiggle']);

    await temp.service.deactivateMod('Jiggle');
    expect(shader(hashA).readAsStringSync(), 'shader a');
    expect(shader(hashB).existsSync(), isFalse);
  });

  test('a file copied in by hand with different bytes refuses the enable with no owner', () async {
    shader(hashA).writeAsStringSync('hand-copied');
    installShaderMod('Jiggle', {hashA: 'shader a'});

    await expectLater(
      temp.service.activateMod('Jiggle'),
      throwsA(isA<ShaderPlacementRefused>()
          .having((r) => r.conflicts.single.owner, 'owner', isNull)),
    );
    expect(shader(hashA).readAsStringSync(), 'hand-copied');
  });

  test('two mods shipping the same bytes are both on, and the file goes with the last one', () async {
    installShaderMod('Anby Summer', {hashA: 'shared'});
    installShaderMod('Nicole Summer', {hashA: 'shared'});

    expect(await temp.service.activateMod('Anby Summer'), isTrue);
    expect(await temp.service.activateMod('Nicole Summer'), isTrue);

    await temp.service.deactivateMod('Anby Summer');
    expect(shader(hashA).readAsStringSync(), 'shared');
    await temp.service.deactivateMod('Nicole Summer');
    expect(shader(hashA).existsSync(), isFalse);
  });

  test('a mod whose link fails lets go of a shared file, which stays with the mod still on', () async {
    installShaderMod('Anby Summer', {hashA: 'shared'});
    installShaderMod('Nicole Summer', {hashA: 'shared'});
    await temp.service.activateMod('Anby Summer');
    Directory(p.join(temp.saveMods.path, 'Nicole Summer')).createSync();

    expect(await temp.service.activateMod('Nicole Summer'), isFalse);
    expect(shader(hashA).readAsStringSync(), 'shared');

    await temp.service.deactivateMod('Anby Summer');
    expect(shader(hashA).existsSync(), isFalse);
  });

  test('a mod whose link fails lets go of a file it adopted, which stays and is adopted again next time',
      () async {
    shader(hashA).writeAsStringSync('shader a');
    installShaderMod('Jiggle', {hashA: 'shader a'});
    Directory(p.join(temp.saveMods.path, 'Jiggle')).createSync();
    final adopted = <ShaderAdoption>[];
    final subscription = ShaderFixesService.adoptions.listen(adopted.add);
    addTearDown(subscription.cancel);

    expect(await temp.service.activateMod('Jiggle'), isFalse);
    expect(shader(hashA).readAsStringSync(), 'shader a');

    Directory(p.join(temp.saveMods.path, 'Jiggle')).deleteSync();
    expect(await temp.service.activateMod('Jiggle'), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(adopted.single.count, 1);

    await temp.service.deactivateMod('Jiggle');
    expect(shader(hashA).readAsStringSync(), 'shader a');
  });

  test('a copy that fails partway leaves the mod off and takes back what landed', () async {
    installShaderMod('Jiggle', {hashA: 'shader a', 'Sub/motion.hlsl': 'include'});
    if (!await makeReadOnly(Directory(p.join(shaders.path, 'Sub'))..createSync())) return;

    expect(await temp.service.activateMod('Jiggle'), isFalse);

    expect(shader(hashA).existsSync(), isFalse);
    expect(Link(p.join(temp.saveMods.path, 'Jiggle')).existsSync(), isFalse);
  }, skip: Platform.isWindows ? 'chmod is POSIX-only' : false);

  group('a copy that fails partway', () {
    /// A service over the same record whose copy of [failing] writes a few bytes and throws, or with [touch] false,
    /// throws before writing anything.
    ShaderFixesService failingOn(String failing, {bool touch = true}) => ShaderFixesService(
          recordPath: p.join(temp.root.path, 'shader_fixes.json'),
          copyFile: (source, target) async {
            if (p.basename(target) == failing) {
              if (touch) File(target).writeAsStringSync('half');
              throw FileSystemException('No space left on device', target);
            }
            await copyKeepingTime(source, target);
          },
        );

    ShaderFixesRecord record() => ShaderFixesRecord.fromJson(
        jsonDecode(File(p.join(temp.root.path, 'shader_fixes.json')).readAsStringSync()));

    test('removes the file it was writing and the folder made for it, and nothing it did not place', () async {
      installShaderMod('Jiggle', {hashA: 'shader a', 'Sub/motion.hlsl': 'include'});

      await expectLater(
        failingOn('motion.hlsl').place(
          modDir: temp.modFolder('Jiggle').path,
          uid: 'jiggle',
          mod: 'Jiggle',
          saveModsPath: temp.saveMods.path,
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(shader(hashA).existsSync(), isFalse);
      expect(shader('Sub/motion.hlsl').existsSync(), isFalse);
      expect(Directory(p.join(shaders.path, 'Sub')).existsSync(), isFalse);
      expect(shader('Sucrose.png').readAsStringSync(), 'png');
      expect(record().entries, isEmpty);
    });

    test("deletes the mod's own earlier version once the copy has changed it, and keeps it when it has not", () async {
      installShaderMod('Jiggle', {hashA: 'version 1'});
      expect(await temp.service.activateMod('Jiggle'), isTrue);
      final uid = record().entries.single.holders.keys.single;
      temp.write('Jiggle', 'ShaderFixes/$hashA', 'version 2');
      Future<void> placeWith(ShaderFixesService service) => service.place(
            modDir: temp.modFolder('Jiggle').path,
            uid: uid,
            mod: 'Jiggle',
            saveModsPath: temp.saveMods.path,
          );

      await expectLater(placeWith(failingOn(hashA, touch: false)), throwsA(isA<FileSystemException>()));
      expect(shader(hashA).readAsStringSync(), 'version 1');

      await expectLater(placeWith(failingOn(hashA)), throwsA(isA<FileSystemException>()));
      expect(shader(hashA).existsSync(), isFalse);
      // Still held, and gone from disk, so the next disable forgets it.
      await temp.service.deactivateMod('Jiggle');
      expect(record().entries, isEmpty);
    });
  });

  group('a link in the shader folder', () {
    late Directory elsewhere;

    setUp(() => elsewhere = Directory(p.join(temp.root.path, 'elsewhere'))..createSync());

    Matcher refusedByLinkAt(String path) => throwsA(isA<ShaderPlacementRefused>().having(
          (r) => [for (final c in r.conflicts) (c.path, c.owner, c.link)],
          'conflicts',
          [(path, null, true)],
        ));

    test('at a target refuses the enable with no owner, even with the same bytes behind it, and writes nothing',
        () async {
      final user = File(p.join(elsewhere.path, 'user.txt'))..writeAsStringSync('shader a');
      Link(shader(hashA).path).createSync(user.path);
      installShaderMod('Jiggle', {hashA: 'shader a', hashB: 'b'});

      await expectLater(temp.service.activateMod('Jiggle'), refusedByLinkAt(hashA));

      expect(Link(shader(hashA).path).targetSync(), user.path);
      expect(user.readAsStringSync(), 'shader a');
      expect(shader(hashB).existsSync(), isFalse);
    });

    test('dangling at a target refuses the enable, stays, and nothing is made where it points', () async {
      final missing = p.join(elsewhere.path, 'missing.txt');
      Link(shader(hashA).path).createSync(missing);
      installShaderMod('Jiggle', {hashA: 'shader a'});

      await expectLater(temp.service.activateMod('Jiggle'), refusedByLinkAt(hashA));

      expect(Link(shader(hashA).path).targetSync(), missing);
      expect(File(missing).existsSync(), isFalse);
    });

    test('as a folder on the way to a target refuses the enable', () async {
      final runtime = Directory(p.join(elsewhere.path, 'runtime'))..createSync();
      Link(p.join(shaders.path, 'JiggleForgeRuntime')).createSync(runtime.path);
      installShaderMod('Jiggle', {'JiggleForgeRuntime/motion.hlsl': 'x'});

      await expectLater(temp.service.activateMod('Jiggle'), refusedByLinkAt('JiggleForgeRuntime/motion.hlsl'));

      expect(runtime.listSync(), isEmpty);
    });

    test('made after the plan is not written through, and the copy is undone', () async {
      installShaderMod('Jiggle', {hashA: 'shader a', hashB: 'b'});
      final missing = p.join(elsewhere.path, 'missing.txt');
      final service = ShaderFixesService(
        recordPath: p.join(temp.root.path, 'shader_fixes.json'),
        copyFile: (source, target) async {
          await copyKeepingTime(source, target);
          if (p.basename(target) == hashA) Link(shader(hashB).path).createSync(missing);
        },
      );

      await expectLater(
        service.place(modDir: temp.modFolder('Jiggle').path, uid: 'jiggle', mod: 'Jiggle', saveModsPath: temp.saveMods.path),
        throwsA(isA<FileSystemException>()),
      );

      expect(File(missing).existsSync(), isFalse);
      expect(Link(shader(hashB).path).targetSync(), missing);
      expect(shader(hashA).existsSync(), isFalse);
    });

    test('made at a target while it was copied is never removed by the clean-up', () async {
      installShaderMod('Jiggle', {hashA: 'shader a'});
      final missing = p.join(elsewhere.path, 'missing.txt');
      final service = ShaderFixesService(
        recordPath: p.join(temp.root.path, 'shader_fixes.json'),
        copyFile: (source, target) async {
          Link(target).createSync(missing);
          File(target).writeAsStringSync('half');
          throw FileSystemException('No space left on device', target);
        },
      );

      await expectLater(
        service.place(modDir: temp.modFolder('Jiggle').path, uid: 'jiggle', mod: 'Jiggle', saveModsPath: temp.saveMods.path),
        throwsA(isA<FileSystemException>()),
      );

      expect(Link(shader(hashA).path).targetSync(), missing);
    });

    test('put where a placed file and its cache were is left, with what it leads to, when the mod is off', () async {
      installShaderMod('Jiggle', {hashA: 'shader a'});
      expect(await temp.service.activateMod('Jiggle'), isTrue);
      shader(hashA).deleteSync();
      final user = File(p.join(elsewhere.path, 'user.txt'))..writeAsStringSync('shader a');
      Link(shader(hashA).path).createSync(user.path);
      final cache = File(p.join(elsewhere.path, 'cache.bin'))..writeAsStringSync('compiled');
      final bin = shader('1f6ab42231416fdb-vs_replace.bin').path;
      Link(bin).createSync(cache.path);

      expect(await temp.service.deactivateMod('Jiggle'), isTrue);

      expect(Link(shader(hashA).path).targetSync(), user.path);
      expect(Link(bin).targetSync(), cache.path);
      expect(user.readAsStringSync(), 'shader a');
      expect(cache.readAsStringSync(), 'compiled');
    });
  });

  test("an .ini the XXMI Launcher renamed goes under its new name, with no restart notice, and ZZMI's own stays",
      () async {
    shader('DISABLED_help.ini').writeAsStringSync('stock help');
    installShaderMod('Jiggle', {'help.ini': 'shipped help'});
    await temp.service.activateMod('Jiggle');
    // What the Launcher does on launch when the plain name is taken.
    shader('help.ini').renameSync(shader('DISABLED_help_0.ini').path);
    final restarts = <String>[];
    final subscription = ShaderFixesService.changes.listen(restarts.add);
    addTearDown(subscription.cancel);

    await temp.service.deactivateMod('Jiggle');
    await Future<void>.delayed(Duration.zero);

    expect(shader('DISABLED_help_0.ini').existsSync(), isFalse);
    expect(shader('DISABLED_help.ini').readAsStringSync(), 'stock help');
    expect(restarts, isEmpty);
    final record = ShaderFixesRecord.fromJson(
        jsonDecode(File(p.join(temp.root.path, 'shader_fixes.json')).readAsStringSync()));
    expect(record.entries, isEmpty);
  });

  test('a file that could not be deleted stays held, so a later disable takes it out', () async {
    installShaderMod('Jiggle', {hashA: 'shader a'});
    await temp.service.activateMod('Jiggle');
    if (!await makeReadOnly(shaders)) return;

    await temp.service.deactivateMod('Jiggle');
    expect(shader(hashA).existsSync(), isTrue);

    await Process.run('chmod', ['755', shaders.path]);
    await temp.service.activateMod('Jiggle');
    await temp.service.deactivateMod('Jiggle');
    expect(shader(hashA).existsSync(), isFalse);
  }, skip: Platform.isWindows ? 'chmod is POSIX-only' : false);

  test('a file that could not be deleted with its mod is forgotten, not held by a mod that is gone', () async {
    installShaderMod('Jiggle', {hashA: 'shader a'});
    installShaderMod('Other', {hashA: 'other'});
    await temp.service.activateMod('Jiggle');
    if (!await makeReadOnly(shaders)) return;

    await temp.service.deleteMod('Jiggle');
    await Process.run('chmod', ['755', shaders.path]);

    await expectLater(
      temp.service.activateMod('Other'),
      throwsA(isA<ShaderPlacementRefused>()
          .having((r) => r.conflicts.single.owner, 'owner', isNull)),
    );
  }, skip: Platform.isWindows ? 'chmod is POSIX-only' : false);

  test('with no d3dx.ini beside the links folder, only a mod with shader files is refused', () async {
    File(p.join(temp.root.path, 'd3dx.ini')).deleteSync();
    installShaderMod('Jiggle', {hashA: 'shader a'});
    temp.createMod('Ellen School');
    temp.write('Ellen School', 'Ellen.ini', '[TextureOverrideBody]\n');

    await expectLater(
      temp.service.activateMod('Jiggle'),
      throwsA(isA<ShaderPlacementRefused>().having((r) => r.noShaderFolder, 'noShaderFolder', isTrue)),
    );
    expect(await temp.service.activateMod('Ellen School'), isTrue);
  });

  test('re-enabling after the folder changed places the new version and drops the old file', () async {
    installShaderMod('Jiggle', {hashA: 'v1', hashB: 'v1 only'});
    await temp.service.activateMod('Jiggle');
    await temp.service.deactivateMod('Jiggle');
    File(p.join(temp.modFolder('Jiggle').path, 'ShaderFixes', hashB)).deleteSync();
    temp.write('Jiggle', 'ShaderFixes/$hashA', 'v2');

    await temp.service.activateMod('Jiggle');

    expect(shader(hashA).readAsStringSync(), 'v2');
    expect(shader(hashB).existsSync(), isFalse);
  });

  test("deleting an enabled mod takes its shader files with it", () async {
    installShaderMod('Jiggle', {hashA: 'shader a'});
    await temp.service.activateMod('Jiggle');

    expect((await temp.service.deleteMod('Jiggle')).deleted, isTrue);

    expect(shader(hashA).existsSync(), isFalse);
  });

  test('renaming an enabled mod keeps ownership, so a disable still cleans up', () async {
    installShaderMod('Jiggle', {hashA: 'shader a'});
    await temp.service.activateMod('Jiggle');

    expect(await temp.service.renameMod('Jiggle', 'JiggleForge'), isTrue);
    await temp.service.deactivateMod('JiggleForge');

    expect(shader(hashA).existsSync(), isFalse);
  });

  test('a target differing only in case is found on disk and refused, naming its owner', () async {
    installShaderMod('Jiggle', {'JiggleForgeRuntime/motion.hlsl': 'jiggle'});
    installShaderMod('Other', {'jiggleforgeruntime/motion.hlsl': 'other'});
    await temp.service.activateMod('Jiggle');

    await expectLater(
      temp.service.activateMod('Other'),
      throwsA(isA<ShaderPlacementRefused>()
          .having((r) => r.conflicts.single.owner, 'owner', 'Jiggle')),
    );
    expect(Directory(p.join(shaders.path, 'jiggleforgeruntime')).existsSync(), isFalse);

    await temp.service.deactivateMod('Jiggle');
    expect(shader('JiggleForgeRuntime/motion.hlsl').existsSync(), isFalse);
  });

  test('a link that cannot be made takes the placed files back out, with no restart notice', () async {
    installShaderMod('Jiggle', {hashA: 'shader a'});
    // A real folder where the link would go, which the platform refuses to replace.
    Directory(p.join(temp.saveMods.path, 'Jiggle')).createSync();
    final announced = <String>[];
    final subscription = ShaderFixesService.changes.listen(announced.add);
    addTearDown(subscription.cancel);

    expect(await temp.service.activateMod('Jiggle'), isFalse);
    await Future<void>.delayed(Duration.zero);

    expect(shader(hashA).existsSync(), isFalse);
    expect(announced, isEmpty);
  });

  test('the dry run refuses what an enable would, and copies nothing either way', () async {
    installShaderMod('No Outlines', {hashA: 'from no outlines'});
    installShaderMod('Censor Remover', {hashA: 'from censor remover', hashB: 'b'});
    installShaderMod('Jiggle', {'JiggleForgeRuntime/motion.hlsl': 'x'});
    await temp.service.activateMod('No Outlines');

    await expectLater(
      temp.service.checkActivation('Censor Remover'),
      throwsA(isA<ShaderPlacementRefused>()),
    );
    await temp.service.checkActivation('Jiggle');

    expect(shader(hashB).existsSync(), isFalse);
    expect(shader('JiggleForgeRuntime/motion.hlsl').existsSync(), isFalse);
  });

  test("after the links folder moves to another ZZMI, a same-named file there is not the mod's own", () async {
    installShaderMod('Jiggle', {hashA: 'shader a'});
    await temp.service.activateMod('Jiggle');

    final second = Directory(p.join(temp.root.path, 'second'))..createSync();
    File(p.join(second.path, 'd3dx.ini')).writeAsStringSync('[Rendering]\n');
    final secondShaders = Directory(p.join(second.path, 'ShaderFixes'))..createSync();
    File(p.join(secondShaders.path, hashA)).writeAsStringSync('already here');
    final secondMods = Directory(p.join(second.path, 'Mods'))..createSync();
    await temp.config.setPaths(temp.mods.path, second.path);
    expect(temp.config.saveModsPath, secondMods.path);

    await expectLater(
      temp.service.activateMod('Jiggle'),
      throwsA(isA<ShaderPlacementRefused>()
          .having((r) => r.conflicts.single.owner, 'owner', isNull)),
    );
    expect(File(p.join(secondShaders.path, hashA)).readAsStringSync(), 'already here');

    // Deleting the mod still cleans the folder its files went into.
    await temp.service.deleteMod('Jiggle');
    expect(shader(hashA).existsSync(), isFalse);
    expect(File(p.join(secondShaders.path, hashA)).existsSync(), isTrue);
  });

  test('an update that cannot switch the mod back on reports the refusal', () async {
    installShaderMod('No Outlines', {hashA: 'from no outlines'});
    installShaderMod('Censor Remover', {hashA: 'from censor remover'});
    await temp.service.activateMod('No Outlines');
    final reported = <ShaderPlacementRefused>[];
    final subscription = ShaderFixesService.unattendedRefusals.listen(reported.add);
    addTearDown(subscription.cancel);

    final activated = await ModManagerActivationPort(temp.service).activate('Censor Remover');
    await Future<void>.delayed(Duration.zero);

    expect(activated, isFalse);
    expect(reported.single.mod, 'Censor Remover');
  });
}
