@TestOn('linux')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/wine_prefixes.dart';
import 'package:path/path.dart' as p;

/// The Wine prefixes first run looks in, and the one its launching step suggests (`docs/first-run.md` §3 and §4).
void main() {
  late Directory home;

  setUp(() {
    home = Directory.systemTemp.createTempSync('zzz_prefixes_home_');
    addTearDown(() => home.deleteSync(recursive: true));
  });

  String inHome(String relative) => p.join(home.path, relative);

  /// A prefix at [relative] under home: the folder holding `drive_c`.
  String prefix(String relative) {
    Directory(p.join(inHome(relative), 'drive_c')).createSync(recursive: true);
    return inHome(relative);
  }

  test('the prefix a path sits in is the folder holding its last drive_c', () {
    expect(prefixHolding('/home/al/Games/umu/zzz/drive_c/XXMI Launcher/ZZMI'), '/home/al/Games/umu/zzz');
    expect(prefixHolding('/p/drive_c/x/drive_c/y'), '/p/drive_c/x');
    expect(prefixHolding('/home/al/XXMI Launcher/ZZMI'), isNull);
  });

  test("a prefix's layout is read from where drive_c is", () async {
    prefix('plain');
    prefix('steam/pfx');
    prefix('umu');
    Link(inHome('umu/pfx')).createSync(inHome('umu'));
    Directory(inHome('empty')).createSync();

    expect(await winePrefixLayoutOf(''), WinePrefixLayout.unset);
    expect(await winePrefixLayoutOf(inHome('plain')), WinePrefixLayout.plain);
    expect(await winePrefixLayoutOf(inHome('steam')), WinePrefixLayout.protonOnly);
    expect(await winePrefixLayoutOf(inHome('umu')), WinePrefixLayout.compatData);
    expect(await winePrefixLayoutOf(inHome('empty')), WinePrefixLayout.missing);
  });

  test('finds the prefixes of Steam, Heroic, umu, Bottles, Lutris and Twintail, and nothing else', () async {
    final library = Directory.systemTemp.createTempSync('zzz_prefixes_library_');
    addTearDown(() => library.deleteSync(recursive: true));
    File(inHome('.local/share/Steam/steamapps/libraryfolders.vdf'))
      ..createSync(recursive: true)
      ..writeAsStringSync('"libraryfolders"\n{\n\t"1"\n\t{\n\t\t"path"\t\t"${library.path}"\n\t}\n}\n');
    Directory(p.join(library.path, 'steamapps/compatdata/2001/pfx/drive_c')).createSync(recursive: true);

    final found = [
      prefix('.local/share/Steam/steamapps/compatdata/1001/pfx'),
      p.join(library.path, 'steamapps/compatdata/2001/pfx'),
      prefix('Games/Heroic/Prefixes/default/ZZZ'),
      prefix('Games/umu/umu-zenlesszonezero'),
      prefix('.local/share/bottles/bottles/Games'),
      prefix('.var/app/com.usebottles.bottles/data/bottles/bottles/Flat'),
      prefix('Games/lutris-zzz'),
      prefix('.local/share/twintaillauncher/compatibility/prefixes/zzz/pfx'),
      prefix('.var/app/app.twintaillauncher.ttl/data/twintaillauncher/compatibility/prefixes/zzz/pfx'),
    ];
    // umu's prefix links pfx back to itself, and must still be listed once.
    Link(inHome('Games/umu/umu-zenlesszonezero/pfx')).createSync('.');
    Directory(inHome('Games/not-a-prefix/stuff')).createSync(recursive: true);
    prefix('Games/deeper/still/drive_c-holder');

    expect((await findWinePrefixes(home: home.path)).toSet(), found.toSet());
    expect(await findWinePrefixes(home: home.path), hasLength(found.length));
  });

  group('the suggestion', () {
    test('is the prefix the ZZMI folder sits in', () async {
      final wine = prefix('Games/lutris-zzz');
      final suggestion = await suggestWinePrefix(p.join(wine, 'drive_c', 'XXMI Launcher', 'ZZMI'), const []);
      expect(suggestion.path, wine);
      expect(suggestion.reason, PrefixReason.holdsZzmi);
    });

    test('is the folder above pfx when the ZZMI folder is inside one', () async {
      final compat = inHome('.local/share/Steam/steamapps/compatdata/1001');
      final zzmi = p.join(compat, 'pfx', 'drive_c', 'users', 'steamuser', 'AppData', 'Roaming', 'XXMI Launcher', 'ZZMI');
      final suggestion = await suggestWinePrefix(zzmi, const []);
      expect(suggestion.path, compat);
      expect(suggestion.reason, PrefixReason.holdsZzmi);
    });

    test("otherwise is the prefix the game's Player.log changed in last", () async {
      final older = prefix('Games/lutris-zzz');
      final newer = prefix('.local/share/Steam/steamapps/compatdata/1001/pfx');
      final quiet = prefix('Games/umu/other');
      final time = DateTime(2026, 11, 30, 21, 15);
      void played(String prefix, String user, DateTime when) => File(
            p.join(prefix, 'drive_c/users', user, 'AppData/LocalLow/miHoYo/ZenlessZoneZero/Player.log'),
          )
            ..createSync(recursive: true)
            ..setLastModifiedSync(when);
      played(older, 'me', time.subtract(const Duration(days: 3)));
      played(newer, 'steamuser', time);

      final suggestion = await suggestWinePrefix(inHome('XXMI Launcher/ZZMI'), [older, quiet, newer]);
      expect(suggestion.path, inHome('.local/share/Steam/steamapps/compatdata/1001'), reason: 'above its pfx');
      expect(suggestion.reason, PrefixReason.gameRanHere);
      expect(suggestion.gameLastRan, time);
    });

    test('is none when the game ran in no prefix', () async {
      final suggestion = await suggestWinePrefix(inHome('XXMI Launcher/ZZMI'), [prefix('Games/lutris-zzz')]);
      expect(suggestion.path, isNull);
      expect(suggestion.reason, PrefixReason.none);
    });
  });
}
