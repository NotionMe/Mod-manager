import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/services/import_source.dart';

/// Which folders are the library's own, so an import leaves them out (`docs/importing-mods.md` §1).
void main() {
  late Directory tmp;
  late String library;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('zzz_import_source_');
    library = p.join(tmp.path, 'ZZZ', 'library');
    Directory(p.join(library, 'Ellen', 'Textures')).createSync(recursive: true);
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  String folder(String relative) => (Directory(p.join(tmp.path, relative))..createSync(recursive: true)).path;

  String link(String relative, String target) {
    final link = Link(p.join(tmp.path, relative));
    link.parent.createSync(recursive: true);
    link.createSync(target);
    return link.path;
  }

  Future<void> expectFromLibrary(String dropped, bool expected, {String? of}) async =>
      expect(await isFromLibrary(dropped, of ?? library), expected, reason: dropped);

  test('the library, what is in it and what holds it are its own', () async {
    await expectFromLibrary(library, true);
    await expectFromLibrary('$library${p.separator}', true);
    await expectFromLibrary(p.join(library, 'Ellen'), true);
    await expectFromLibrary(p.join(library, 'Ellen', 'Textures'), true);
    await expectFromLibrary(p.dirname(library), true);
  });

  test('a link to a mod, or to a folder in one, is followed', () async {
    await expectFromLibrary(link('links/Ellen', p.join(library, 'Ellen')), true);
    await expectFromLibrary(link('links/Textures', p.join(library, 'Ellen', 'Textures')), true);
  });

  test("ZZMI's Mods folder with one link to a library mod is the library's", () async {
    folder('ZZMI/Mods/By hand');
    link('ZZMI/Mods/Ellen', p.join(library, 'Ellen'));

    await expectFromLibrary(p.join(tmp.path, 'ZZMI', 'Mods'), true);
    await expectFromLibrary(p.join(tmp.path, 'ZZMI', 'Mods', 'By hand'), false);
  });

  test('a library path that is a link counts by where it leads', () async {
    final alias = link('alias', library);

    await expectFromLibrary(p.join(library, 'Ellen'), true, of: alias);
    await expectFromLibrary(p.dirname(library), true, of: alias);
    await expectFromLibrary(p.join(alias, 'Ellen'), true);
    folder('ZZMI/Mods');
    link('ZZMI/Mods/Ellen', p.join(library, 'Ellen'));
    await expectFromLibrary(p.join(tmp.path, 'ZZMI', 'Mods'), true, of: alias);
  });

  test('a folder beside the library is not its own', () async {
    await expectFromLibrary(folder('ZZZ/Downloads'), false);
    await expectFromLibrary(folder('ZZZ/library old'), false);
  });

  test('links to elsewhere, to nothing and to what holds the library are not its own', () async {
    folder('drop/Miyabi/Textures');
    link('drop/Miyabi/Shared', folder('Shared'));
    link('drop/Miyabi/Gone', p.join(tmp.path, 'gone'));
    // A Wine prefix has one such link, to the whole disk.
    link('drop/Miyabi/z:', tmp.path);

    await expectFromLibrary(p.join(tmp.path, 'drop', 'Miyabi'), false);
  });

  test('a folder or a library that is gone answers false', () async {
    await expectFromLibrary(p.join(tmp.path, 'gone'), false);
    await expectFromLibrary(folder('drop/Miyabi'), false, of: p.join(tmp.path, 'unmounted', 'library'));
  });
}
