import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/utils/dev_sandbox.dart';
import 'package:mod_manager_flutter/utils/path_helper.dart';
import 'package:path/path.dart' as p;

void main() {
  group('PathHelper.appDataPathFor', () {
    test('a release build on Linux keeps the app data in the user\'s data folder', () {
      expect(PathHelper.appDataPathFor(dev: false, windows: false, env: {'HOME': '/h'}),
          '/h/.local/share/zenith');
      expect(PathHelper.appDataPathFor(dev: false, windows: false, env: {'HOME': '/h', 'XDG_DATA_HOME': '/x'}),
          '/x/zenith');
    });

    test('a development build on Linux keeps its app data in the sandbox', () {
      expect(PathHelper.appDataPathFor(dev: true, windows: false, env: {'HOME': '/h'}),
          '/h/.local/share/zenith-dev/app-data');
      expect(PathHelper.appDataPathFor(dev: true, windows: false, env: {'HOME': '/h', 'XDG_DATA_HOME': '/x'}),
          '/x/zenith-dev/app-data');
    });

    test('a development build reads an empty XDG_DATA_HOME as unset, so its root is never a relative folder', () {
      expect(PathHelper.appDataPathFor(dev: true, windows: false, env: {'HOME': '/h', 'XDG_DATA_HOME': ''}),
          '/h/.local/share/zenith-dev/app-data');
    });

    test('on Windows a release build uses APPDATA, and a development build the sandbox inside it', () {
      expect(PathHelper.appDataPathFor(dev: false, windows: true, env: {'APPDATA': r'C:\A'}), r'C:\A\zenith');
      expect(PathHelper.appDataPathFor(dev: true, windows: true, env: {'APPDATA': r'C:\A'}), r'C:\A\zenith-dev\app-data');
    });
  });

  group('PathHelper.appDataPathFor with variables missing', () {
    test('a release build on Windows without APPDATA uses the roaming folder of the user profile', () {
      expect(PathHelper.appDataPathFor(dev: false, windows: true, env: {'USERPROFILE': r'C:\Users\al'}),
          r'C:\Users\al\AppData\Roaming\zenith');
    });

    test('with neither APPDATA nor USERPROFILE no folder is made up', () {
      expect(() => PathHelper.appDataPathFor(dev: false, windows: true, env: {}), throwsException);
    });

    test('with no HOME on Linux no folder is made up, XDG_DATA_HOME set or not', () {
      expect(() => PathHelper.appDataPathFor(dev: false, windows: false, env: {}), throwsException);
      expect(() => PathHelper.appDataPathFor(dev: false, windows: false, env: {'XDG_DATA_HOME': '/x'}),
          throwsException);
    });
  });

  group('isWithinRoot', () {
    test('the root itself and anything below it are inside', () {
      expect(isWithinRoot('/s/zenith-dev', '/s/zenith-dev', p.posix), isTrue);
      expect(isWithinRoot('/s/zenith-dev/library/x', '/s/zenith-dev', p.posix), isTrue);
    });

    test('a sibling folder sharing the root as a prefix is outside', () {
      expect(isWithinRoot('/s/zenith-dev-old/library', '/s/zenith-dev', p.posix), isFalse);
    });

    test('Windows paths that differ only in case are the same folder', () {
      expect(isWithinRoot(r'C:\A\Zenith-Dev\library', r'C:\a\zenith-dev', p.windows), isTrue);
    });
  });

  group('DevSandbox.contains', () {
    late Directory temp;
    late String root;
    late String outside;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('zenith_dev_sandbox_test');
      root = p.join(temp.path, 'root');
      outside = p.join(temp.path, 'outside');
      Directory(p.join(root, 'library')).createSync(recursive: true);
      Directory(outside).createSync();
      DevSandbox.overrideForTests(active: true, root: root);
      addTearDown(() => temp.deleteSync(recursive: true));
    });

    test('a library folder not made yet is judged by the folder above it', () async {
      expect(await DevSandbox.contains(p.join(root, 'library', 'not-made-yet')), isTrue);
    });

    test('.. segments that climb out of the root are outside', () async {
      expect(await DevSandbox.contains('$root/library/../../elsewhere'), isFalse);
    });

    test('a link inside the root pointing outside is outside', () async {
      Link(p.join(root, 'library', 'out')).createSync(outside);
      expect(await DevSandbox.contains(p.join(root, 'library', 'out')), isFalse);
      expect(await DevSandbox.contains(p.join(root, 'library', 'out', 'not-made-yet')), isFalse);
      expect(await DevSandbox.contains('$root/library/out/../x'), isFalse, reason: '.. climbs from the target');
    });

    test('.. after a folder not made yet that lands on a link pointing outside is outside', () async {
      Link(p.join(root, 'library', 'out')).createSync(outside);
      expect(await DevSandbox.contains('$root/library/missing/../out/foo'), isFalse);
      expect(await DevSandbox.contains('$root/library/missing/../still-inside'), isTrue);
    });

    test('a broken link inside the root pointing outside is outside', () async {
      Link(p.join(root, 'library', 'gone')).createSync(p.join(outside, 'unplugged'));
      expect(await DevSandbox.contains(p.join(root, 'library', 'gone')), isFalse);
    });

    test('a link outside the root pointing at its library is inside', () async {
      final link = p.join(outside, 'to-library');
      Link(link).createSync(p.join(root, 'library'));
      expect(await DevSandbox.contains(link), isTrue);
    });

    test('a root that is itself a link is inside through the link and through its target', () async {
      final real = p.join(temp.path, 'real');
      final link = p.join(temp.path, 'link');
      Directory(p.join(real, 'library')).createSync(recursive: true);
      Link(link).createSync(real);
      DevSandbox.overrideForTests(active: true, root: link);

      expect(await DevSandbox.contains(p.join(link, 'library')), isTrue);
      expect(await DevSandbox.contains(p.join(real, 'library')), isTrue);
      expect(await DevSandbox.contains(p.join(outside, 'library')), isFalse);
    });
  });

  group('DevSandbox.ensureLayout', () {
    test('makes the three folders and leaves what is already there', () async {
      final temp = Directory.systemTemp.createTempSync('zenith_dev_sandbox_layout');
      addTearDown(() => temp.deleteSync(recursive: true));
      final root = p.join(temp.path, 'root');
      DevSandbox.overrideForTests(active: true, root: root);

      await DevSandbox.ensureLayout();
      for (final folder in ['app-data', 'library', 'XXMI']) {
        expect(Directory(p.join(root, folder)).existsSync(), isTrue, reason: folder);
      }
      expect(DevSandbox.libraryPath, p.join(root, 'library'));
      expect(DevSandbox.xxmiPath, p.join(root, 'XXMI'));

      final kept = File(p.join(root, 'library', 'kept.txt'))..writeAsStringSync('mine');
      await DevSandbox.ensureLayout();
      expect(kept.readAsStringSync(), 'mine');
    });
  });

  group('DevSandbox.isActive', () {
    test('follows the test override, and the build type once reset', () {
      DevSandbox.overrideForTests(active: true);
      expect(DevSandbox.isActive, isTrue);
      DevSandbox.overrideForTests(active: false);
      expect(DevSandbox.isActive, isFalse);
      DevSandbox.resetForTests();
      expect(DevSandbox.isActive, isTrue, reason: 'flutter test is not a release build');
    });

    test('the root is PathHelper\'s unless a test set one', () {
      DevSandbox.resetForTests();
      expect(DevSandbox.rootPath, PathHelper.getDevSandboxPath());
      DevSandbox.overrideForTests(active: true, root: '/elsewhere');
      expect(DevSandbox.rootPath, '/elsewhere');
    });
  });
}
