import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/config_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The dual-storage pattern, tested end to end against a temp directory.
///
/// `ConfigService` writes every setting **twice** — through SharedPreferences and
/// into `config.json` — and adding one means touching three places: the
/// getter/setter, the `_saveToFile()` map, and the `loadFromFile()` parse. Miss the
/// map and the setting works for the whole session and then silently vanishes on
/// restart. That is the failure these tests exist for, and it is invisible to
/// `flutter analyze`.
///
/// "Next session" is simulated the only way that proves anything: build a *fresh*
/// service over the same file with empty preferences, and load.
void main() {
  late Directory temp;
  File configFile() => File('${temp.path}/config.json');

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('zzz_config_test_');
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    if (temp.existsSync()) await temp.delete(recursive: true);
  });

  Future<ConfigService> build() async {
    // A fresh SharedPreferences instance each time, so nothing carries over in
    // memory and the file is genuinely the only channel.
    final prefs = await SharedPreferences.getInstance();
    return ConfigService(prefs, configFile: configFile());
  }

  Future<Map<String, dynamic>> readFile() async =>
      jsonDecode(await configFile().readAsString()) as Map<String, dynamic>;

  group('marketplace sort', () {
    test('is empty until chosen, so the caller applies its own default',
        () async {
      expect((await build()).marketplaceSort, '');
    });

    test('reaches config.json, not just SharedPreferences', () async {
      await (await build()).setMarketplaceSort('mostLiked');
      expect((await readFile())['marketplace_sort'], 'mostLiked');
    });

    test('survives into a fresh session', () async {
      await (await build()).setMarketplaceSort('mostViewed');

      // The restart: new prefs (empty), new service, same file.
      SharedPreferences.setMockInitialValues({});
      final next = await build();
      expect(next.marketplaceSort, '',
          reason: 'nothing in prefs yet — the file has not been loaded');

      await next.loadFromFile();
      expect(next.marketplaceSort, 'mostViewed');
    });
  });

  group('theme', () {
    test('is empty until chosen, so the caller applies its own default',
        () async {
      expect((await build()).theme, '');
    });

    test('survives into a fresh session', () async {
      await (await build()).setTheme('light');

      SharedPreferences.setMockInitialValues({});
      final next = await build();
      expect(next.theme, '',
          reason: 'nothing in prefs yet — the file has not been loaded');

      await next.loadFromFile();
      expect(next.theme, 'light');
    });

    test('reaches config.json, not just SharedPreferences', () async {
      await (await build()).setTheme('dark');
      expect((await readFile())['theme'], 'dark');
    });
  });

  group('content filter', () {
    test('defaults to blur with nothing stored', () async {
      expect((await build()).contentFilter, 'blur');
    });

    test('survives into a fresh session', () async {
      await (await build()).setContentFilter('show');

      SharedPreferences.setMockInitialValues({});
      final next = await build();
      await next.loadFromFile();
      expect(next.contentFilter, 'show');
    });

    test('a fresh session with no file keeps the safe default', () async {
      // Failing *open* here would un-blur adult content on a missing config.
      final next = await build();
      expect(await next.loadFromFile(), isFalse, reason: 'no file to load');
      expect(next.contentFilter, 'blur');
    });
  });

  group('update check on launch', () {
    test('defaults to off, so mods are checked only when the user asks', () async {
      expect((await build()).updateCheckOnLaunch, isFalse);
    });

    test('survives into a fresh session', () async {
      await (await build()).setUpdateCheckOnLaunch(true);

      SharedPreferences.setMockInitialValues({});
      final next = await build();
      await next.loadFromFile();
      expect(next.updateCheckOnLaunch, isTrue);
    });

    test('a fresh session with no file keeps the safe default', () async {
      final next = await build();
      expect(await next.loadFromFile(), isFalse, reason: 'no file to load');
      expect(next.updateCheckOnLaunch, isFalse);
    });

    test('turning it back off survives too', () async {
      // A bool round-trip has a failure the string settings do not: a
      // `containsKey` guard that reads a stored `false` as "nothing stored"
      // would make the setting impossible to switch off again.
      final service = await build();
      await service.setUpdateCheckOnLaunch(true);
      await service.setUpdateCheckOnLaunch(false);

      SharedPreferences.setMockInitialValues({});
      final next = await build();
      await next.loadFromFile();
      expect(next.updateCheckOnLaunch, isFalse);
    });
  });

  group('app update check on launch', () {
    test('is on until the user switches it off, and that survives a restart', () async {
      final service = await build();
      expect(service.appUpdateCheckOnLaunch, isTrue);
      await service.setAppUpdateCheckOnLaunch(false);

      SharedPreferences.setMockInitialValues({});
      final next = await build();
      await next.loadFromFile();
      expect(next.appUpdateCheckOnLaunch, isFalse);
    });
  });

  group('writing a log file', () {
    test('defaults to on, so the run that broke was already recorded', () async {
      // The opposite default from the startup check above, and deliberately:
      // that one reaches the network unasked, this one reaches nothing. A log
      // switched off by default is a log nobody has when they need it.
      expect((await build()).fileLogging, isTrue);
    });

    test('turning it off survives into a fresh session', () async {
      // The case a `?? true` default gets wrong: a stored `false` read back as
      // "nothing stored" would make the setting impossible to switch off.
      await (await build()).setFileLogging(false);

      SharedPreferences.setMockInitialValues({});
      final next = await build();
      await next.loadFromFile();
      expect(next.fileLogging, isFalse);
    });

    test('and turning it back on survives too', () async {
      final service = await build();
      await service.setFileLogging(false);
      await service.setFileLogging(true);

      SharedPreferences.setMockInitialValues({});
      final next = await build();
      await next.loadFromFile();
      expect(next.fileLogging, isTrue);
    });
  });

  test('both marketplace preferences persist together', () async {
    final service = await build();
    await service.setMarketplaceSort('latestModified');
    await service.setContentFilter('hide');

    SharedPreferences.setMockInitialValues({});
    final next = await build();
    await next.loadFromFile();

    expect(next.marketplaceSort, 'latestModified');
    expect(next.contentFilter, 'hide');
  });

  test('writing one setting does not drop the others', () async {
    // `_saveToFile` rewrites the whole document every time, so a partial map would
    // silently erase unrelated settings.
    final service = await build();
    await service.setPaths('/mods', '/game');
    await service.setTheme('dark-blue');
    await service.setContentFilter('show');
    await service.setMarketplaceSort('oldest');

    final json = await readFile();
    expect(json['mods_path'], '/mods');
    expect(json['zzmi_path'], '/game');
    expect(json['save_mods_path'], '/game/Mods');
    expect(json['theme'], 'dark-blue');
    expect(json['content_filter'], 'show');
    expect(json['marketplace_sort'], 'oldest');
  });

  test('every key written to the file is read back by loadFromFile', () async {
    // The three-place rule, enforced rather than remembered: anything `_saveToFile`
    // emits must have a matching branch in `loadFromFile`, or it works all session
    // and vanishes on restart.
    final service = await build();
    await service.setPaths('/mods', '/game');
    await service.setTheme('light');
    await service.setAccent('own', own: '#FF8A5C');
    await service.setLaunchTarget('/games/XXMI Launcher.exe');
    await service.setLaunchArguments('--nogui --xxmi ZZMI -use-d3d11');
    await service.setWineRunner('/proton/GE/proton');
    await service.setWinePrefix('/prefixes/zzz');
    await service.setWineUseUmu(false);
    await service.setLanguage('uk');
    await service.setSortMode('nameAsc');
    await service.setContentFilter('hide');
    await service.setMarketplaceSort('mostDownloaded');
    await service.setUpdateCheckOnLaunch(true);
    await service.setAppUpdateCheckOnLaunch(false);
    await service.setHideEmptyCharacters(true);
    await service.setOneAtATimeDefault(false);
    await service.setSnapshotsToKeep(5);
    await service.setRemindF10(false);
    await service.setMarketplaceHideInstalled(true);
    await service.setMarketplaceTurnOnAfterInstall(true);
    await service.setImportTurnOnAfter(true);
    await service.addActiveMod('SomeMod');
    await service.addFavoriteMod('SomeMod');
    await service.setModCharacterTag('SomeMod', 'ellen');
    await service.setModNote('SomeMod', 'use with the white hairpin');
    await service.setModKeyLabels('SomeMod', {'keyhair': 'Hairpin style'});
    await service.setOneAtATime('cat_ui', true);

    final written = (await readFile()).keys.toSet();

    SharedPreferences.setMockInitialValues({});
    final next = await build();
    await next.loadFromFile();
    final restored = <String, Object?>{
      'mods_path': next.modsPath,
      'zzmi_path': next.zzmiPath,
      'save_mods_path': next.saveModsPath,
      'theme': next.theme,
      'accent': next.accent,
      'own_accent': next.ownAccent,
      'launch_target': next.launchTarget,
      'launch_arguments': next.launchArguments,
      'wine_runner': next.wineRunner,
      'wine_prefix': next.winePrefix,
      'wine_use_umu': next.wineUseUmu,
      'language': next.language,
      'sort_mode': next.sortMode,
      'content_filter': next.contentFilter,
      'marketplace_sort': next.marketplaceSort,
      'update_check_on_launch': next.updateCheckOnLaunch,
      'app_update_check_on_launch': next.appUpdateCheckOnLaunch,
      'hide_empty_characters': next.hideEmptyCharacters,
      'one_at_a_time_default': next.oneAtATimeDefault,
      'snapshots_to_keep': next.snapshotsToKeep,
      'remind_f10': next.remindF10,
      'marketplace_hide_installed': next.marketplaceHideInstalled,
      'marketplace_turn_on_after_install': next.marketplaceTurnOnAfterInstall,
      'import_turn_on_after': next.importTurnOnAfter,
      'file_logging': next.fileLogging,
      'active_mods': next.activeMods,
      'favorite_mods': next.favoriteMods,
      'mod_character_tags': next.modCharacterTags,
      'mod_notes': next.modNotes,
      'mod_keys': next.modKeyLabels,
      'one_at_a_time': next.oneAtATime,
      // False once the first-run setup is done; its round trip is in 'dropping refused paths'.
      'first_run': false,
    };

    expect(written.difference(restored.keys.toSet()), isEmpty,
        reason: 'a key is written to config.json but never read back');
    for (final entry in restored.entries) {
      if (entry.key == 'first_run') continue;
      // A bool cannot be "empty", so the emptiness probe says nothing about one
      // and is asserted directly below instead.
      if (entry.value is bool || entry.value is int) continue;
      expect(entry.value, isNot(anyOf(isNull, '', isEmpty)),
          reason: '${entry.key} did not survive the restart');
    }
    expect(next.updateCheckOnLaunch, isTrue,
        reason: 'update_check_on_launch did not survive the restart');
    expect(next.appUpdateCheckOnLaunch, isFalse, reason: 'app_update_check_on_launch did not survive the restart');
    expect(next.wineUseUmu, isFalse, reason: 'wine_use_umu did not survive the restart');
    expect(next.hideEmptyCharacters, isTrue, reason: 'hide_empty_characters did not survive the restart');
    expect(next.oneAtATimeDefault, isFalse, reason: 'one_at_a_time_default did not survive the restart');
    expect(next.snapshotsToKeep, 5, reason: 'snapshots_to_keep did not survive the restart');
    expect(next.remindF10, isFalse, reason: 'remind_f10 did not survive the restart');
    expect(next.marketplaceHideInstalled, isTrue, reason: 'marketplace_hide_installed did not survive the restart');
    expect(next.marketplaceTurnOnAfterInstall, isTrue,
        reason: 'marketplace_turn_on_after_install did not survive the restart');
    expect(next.importTurnOnAfter, isTrue, reason: 'import_turn_on_after did not survive the restart');
  });

  test("picking one of the app's accents keeps the user's own colour", () async {
    final service = await build();
    await service.setAccent('own', own: '#FF8A5C');
    await service.setAccent('teal');
    final json = await readFile();
    expect((json['accent'], json['own_accent']), ('teal', '#FF8A5C'));
  });

  test('the Mods settings start on their defaults, and a value of the wrong kind is ignored', () async {
    final fresh = await build();
    expect(fresh.oneAtATimeDefault, isTrue);
    expect(fresh.snapshotsToKeep, 3);
    expect(fresh.remindF10, isTrue);

    await configFile().writeAsString(jsonEncode({
      'one_at_a_time_default': 'no',
      'snapshots_to_keep': 'many',
      'remind_f10': 0,
      'app_update_check_on_launch': 'never',
      'file_logging': false,
    }));
    final service = await build();
    expect(await service.loadFromFile(), isTrue);
    expect(service.oneAtATimeDefault, isTrue);
    expect(service.snapshotsToKeep, 3);
    expect(service.remindF10, isTrue);
    expect(service.appUpdateCheckOnLaunch, isTrue);
  });

  test('Snapshots to keep stays between one and ten, however it is written', () async {
    final service = await build();
    await service.setSnapshotsToKeep(0);
    expect(service.snapshotsToKeep, 1);
    await service.setSnapshotsToKeep(40);
    expect(service.snapshotsToKeep, 10);

    await configFile().writeAsString(jsonEncode({'snapshots_to_keep': 99, 'file_logging': false}));
    final next = await build();
    expect(await next.loadFromFile(), isTrue);
    expect(next.snapshotsToKeep, 10);
  });

  test('Turn on after installing is off until switched on, and a value that is not a bool is ignored', () async {
    expect((await build()).marketplaceTurnOnAfterInstall, isFalse);

    await configFile().writeAsString(jsonEncode({'marketplace_turn_on_after_install': 1, 'file_logging': false}));
    final service = await build();
    expect(await service.loadFromFile(), isTrue);
    expect(service.marketplaceTurnOnAfterInstall, isFalse);
    expect(service.fileLogging, isFalse);
  });

  test('Turn on after import is off until switched on, and a value that is not a bool is ignored', () async {
    expect((await build()).importTurnOnAfter, isFalse);

    await configFile().writeAsString(jsonEncode({'import_turn_on_after': 'yes', 'file_logging': false}));
    final service = await build();
    expect(await service.loadFromFile(), isTrue);
    expect(service.importTurnOnAfter, isFalse);
  });

  test('Hide installed is off until switched on, and a value that is not a bool is ignored', () async {
    expect((await build()).marketplaceHideInstalled, isFalse);

    await configFile().writeAsString(jsonEncode({'marketplace_hide_installed': 'yes', 'file_logging': false}));
    final service = await build();
    expect(await service.loadFromFile(), isTrue);
    expect(service.marketplaceHideInstalled, isFalse);
    expect(service.fileLogging, isFalse);
  });

  test('a Hide empty that is not a bool is ignored, and the settings after it still load', () async {
    await configFile().writeAsString(jsonEncode({'hide_empty_characters': 'yes', 'file_logging': false}));

    final service = await build();
    expect(await service.loadFromFile(), isTrue);
    expect(service.hideEmptyCharacters, isFalse);
    expect(service.fileLogging, isFalse);
  });

  test('umu-launcher is on until switched off', () async {
    final service = await build();
    expect(service.wineUseUmu, isTrue);
  });

  group('launch arguments', () {
    test('unset, they read as the default and are not written', () async {
      final service = await build();
      await service.setTheme('dark');

      expect(service.launchArguments, '--nogui --xxmi ZZMI');
      expect((await readFile()).containsKey('launch_arguments'), isFalse);
    });

    test('emptied, they stay empty after a restart', () async {
      final service = await build();
      await service.setLaunchArguments('');

      SharedPreferences.setMockInitialValues({});
      final next = await build();
      await next.loadFromFile();
      expect(next.launchArguments, '');
    });

    test('reset, the key is gone and the default applies again', () async {
      final service = await build();
      await service.setLaunchArguments('--xxmi ZZMI');
      await service.setLaunchArguments(null);

      expect(service.launchArguments, '--nogui --xxmi ZZMI');
      expect((await readFile()).containsKey('launch_arguments'), isFalse);
    });
  });

  group('the ZZMI folder', () {
    late String zzmi;

    setUp(() {
      zzmi = '${temp.path}/ZZMI';
      Directory(zzmi).createSync();
    });

    Future<ConfigService> loadFrom(Map<String, Object?> json) async {
      await configFile().writeAsString(jsonEncode(json));
      final service = await build();
      await service.loadFromFile();
      return service;
    }

    test('a config with only save_mods_path reads its parent as the ZZMI folder', () async {
      Directory('$zzmi/Mods').createSync();
      final service = await loadFrom({'save_mods_path': '$zzmi/Mods'});

      expect(service.zzmiPath, zzmi);
      expect(service.saveModsPath, '$zzmi/Mods');
    });

    test('a lowercase mods folder is kept as the links folder', () async {
      Directory('$zzmi/mods').createSync();
      final service = await loadFrom({'save_mods_path': '$zzmi/mods'});

      expect(service.zzmiPath, zzmi);
      expect(service.saveModsPath, '$zzmi/mods');
    });

    test('a links folder not named Mods migrates to its parent', () async {
      Directory('$zzmi/Links').createSync();
      final service = await loadFrom({'save_mods_path': '$zzmi/Links'});

      expect(service.zzmiPath, zzmi);
      expect(service.saveModsPath, '$zzmi/Mods');
    });

    test('the next save writes both keys', () async {
      Directory('$zzmi/Mods').createSync();
      final service = await loadFrom({'save_mods_path': '$zzmi/Mods'});
      await service.setTheme('light');

      final json = await readFile();
      expect(json['zzmi_path'], zzmi);
      expect(json['save_mods_path'], '$zzmi/Mods');
    });

    test('zzmi_path wins over save_mods_path', () async {
      final service = await loadFrom({
        'zzmi_path': zzmi,
        'save_mods_path': '/elsewhere/Mods',
      });

      expect(service.zzmiPath, zzmi);
      expect(service.saveModsPath, '$zzmi/Mods');
    });

    test('a file without zzmi_path is not overridden by a stale one in memory', () async {
      // A downgrade writes the file without the key, so its links folder is newer.
      final service = await build();
      await service.setPaths('/mods', '/old');
      final other = '${temp.path}/Other';
      await configFile().writeAsString(jsonEncode({'save_mods_path': '$other/Mods'}));
      await service.loadFromFile();

      expect(service.zzmiPath, other);
      expect(service.saveModsPath, '$other/Mods');
    });

    test('setPaths writes zzmi_path and the links folder worked out from it', () async {
      Directory('$zzmi/mods').createSync();
      final service = await build();
      await service.setPaths('/mods', zzmi);

      final json = await readFile();
      expect(json['zzmi_path'], zzmi);
      expect(json['save_mods_path'], '$zzmi/mods');
      expect(service.saveModsPath, '$zzmi/mods');
    });
  });

  group('the names given to a mod\'s keys', () {
    test('are kept by folder and section, and an empty set removes the mod\'s entry', () async {
      final service = await build();
      await service.setModKeyLabels('Winter Maid', {'keyhair': 'Hairpin style', 'keycoat': 'Coat on / off'});
      await service.setModKeyLabels('Other', {'keyhair': 'Hair'});

      expect(service.modKeyLabels['Winter Maid'], {'keyhair': 'Hairpin style', 'keycoat': 'Coat on / off'});
      expect((await readFile())['mod_keys'], {
        'Winter Maid': {'labels': {'keyhair': 'Hairpin style', 'keycoat': 'Coat on / off'}},
        'Other': {'labels': {'keyhair': 'Hair'}},
      });

      await service.setModKeyLabels('Other', const {});
      expect(service.modKeyLabels.keys, ['Winter Maid']);
    });

    test('move with the mod when it is renamed', () async {
      final service = await build();
      await service.setModKeyLabels('Winter Maid', {'keyhair': 'Hairpin style'});

      await service.migrateModName('Winter Maid', 'Winter Maid 2');

      expect(service.modKeyLabels, {'Winter Maid 2': {'keyhair': 'Hairpin style'}});
    });

    test('survive a restart, and a wrong value in a hand-edited file costs only its entry', () async {
      await configFile().writeAsString(jsonEncode({
        'file_logging': false,
        'mod_keys': {
          'Good': {'labels': {'keya': 'A', 'keyb': 5, 'keyc': ''}},
          'NoLabels': {'notes': []},
          'Wrong': 'text',
        },
      }));
      final service = await build();
      expect(await service.loadFromFile(), isTrue);

      expect(service.modKeyLabels, {'Good': {'keya': 'A'}});
    });
  });

  group('the per-mod writes say when config.json was not written', () {
    test('true when it was', () async {
      final service = await build();
      expect(await service.setModNote('Winter Maid', 'the blue one'), isTrue);
      expect(await service.setOneAtATime('ellen', true), isTrue);
      expect(await service.addFavoriteMod('Winter Maid'), isTrue);
      expect(await service.removeFavoriteMod('Winter Maid'), isTrue);
      expect(await service.migrateModName('Winter Maid', 'Winter Maid 2'), isTrue);
    });

    test('false when it could not be', () async {
      // A folder where the file should be, so the write throws.
      Directory(configFile().path).createSync();
      final service = await build();

      expect(await service.setModNote('Winter Maid', 'the blue one'), isFalse);
      expect(await service.setOneAtATime('ellen', true), isFalse);
      expect(await service.addFavoriteMod('Winter Maid'), isFalse);
      expect(await service.removeFavoriteMod('Winter Maid'), isFalse);
      expect(await service.migrateModName('Winter Maid', 'Winter Maid 2'), isFalse);
    });
  });

  group('writing config.json', () {
    File tempFile() => File('${configFile().path}.tmp');

    test('a save is renamed into place, leaving no temporary file', () async {
      final service = await build();
      expect(await service.setModNote('Winter Maid', 'the blue one'), isTrue);

      expect(tempFile().existsSync(), isFalse);
      expect((await readFile())['mod_notes'], {'Winter Maid': 'the blue one'});
    });

    test('a save that fails part-way leaves the previous file whole', () async {
      final service = await build();
      expect(await service.setModNote('Winter Maid', 'kept'), isTrue);
      final before = await configFile().readAsString();

      // A folder where the temporary file goes, so the write fails before the rename.
      Directory(tempFile().path).createSync();
      expect(await service.setModNote('Winter Maid', 'lost'), isFalse);
      expect(await configFile().readAsString(), before);

      Directory(tempFile().path).deleteSync();
      expect(await service.setModNote('Winter Maid', 'written'), isTrue);
      expect((await readFile())['mod_notes'], {'Winter Maid': 'written'});
    });

    test('overlapping saves end with the last state on disk', () async {
      final service = await build();
      final saves = [
        for (var i = 0; i < 5; i++) service.setModNote('Winter Maid', 'note $i'),
      ];

      expect(await Future.wait(saves), everyElement(isTrue));
      expect((await readFile())['mod_notes'], {'Winter Maid': 'note 4'});
      expect(tempFile().existsSync(), isFalse);
    });

    test('a save asked for while another writes is written after it, with the newer state', () async {
      final service = await build();
      final first = service.setModNote('Winter Maid', 'first');
      // Lets the first save start writing before the second is asked for.
      await Future<void>.delayed(Duration.zero);
      final second = service.setModNote('Winter Maid', 'second');

      expect(await first, isTrue);
      expect(await second, isTrue);
      expect((await readFile())['mod_notes'], {'Winter Maid': 'second'});
    });

    test('a leftover temporary file is not read, and the next save writes over it', () async {
      await (await build()).setMarketplaceSort('mostLiked');
      tempFile().writeAsStringSync('{ "marketplace_sort": "torn');

      SharedPreferences.setMockInitialValues({});
      final next = await build();
      expect(await next.loadFromFile(), isTrue);
      expect(next.marketplaceSort, 'mostLiked');

      await next.setMarketplaceSort('newest');
      expect(tempFile().existsSync(), isFalse);
      expect((await readFile())['marketplace_sort'], 'newest');
    });

    test('with config.json gone, a whole temporary file is what loads', () async {
      await (await build()).setMarketplaceSort('mostLiked');
      configFile().renameSync(tempFile().path);

      SharedPreferences.setMockInitialValues({});
      final next = await build();
      expect(await next.loadFromFile(), isTrue);
      expect(next.marketplaceSort, 'mostLiked');
    });

    test('with config.json gone, a torn temporary file loads nothing', () async {
      tempFile().writeAsStringSync('{ "marketplace_sort": "torn');
      expect(await (await build()).loadFromFile(), isFalse);
    });
  });

  group('dropping refused paths', () {
    Future<ConfigService> withPaths() async {
      final service = await build();
      await service.setPaths('/outside/library', '/sandbox/XXMI/ZZMI');
      await service.setFirstRunComplete();
      return service;
    }

    test('a refused library clears both paths and reopens the first-run setup, in config.json too', () async {
      final service = await withPaths();

      expect(await service.dropPathsWhere((path) async => path == '/outside/library'), isTrue);
      expect(service.modsPath, isNull);
      expect(service.zzmiPath, isNull);
      expect(service.isFirstRun, isTrue);

      final json = await readFile();
      expect(json['mods_path'], anyOf(isNull, ''));
      expect(json['zzmi_path'], anyOf(isNull, ''));
      expect(json['save_mods_path'], anyOf(isNull, ''));
      expect(json['first_run'], isTrue);
      expect(await configFile().readAsString(), isNot(contains('/outside')));
      expect(await configFile().readAsString(), isNot(contains('/sandbox')));

      SharedPreferences.setMockInitialValues({});
      final next = await build();
      await next.loadFromFile();
      expect(next.modsPath, anyOf(isNull, ''));
      expect(next.zzmiPath, anyOf(isNull, ''));
      expect(next.isFirstRun, isTrue);
    });

    test('the first-run setup stays reopened through a save, until it is completed', () async {
      final service = await withPaths();
      await service.dropPathsWhere((path) async => true);

      await service.setLanguage('uk');
      expect((await readFile())['first_run'], isTrue);

      await service.setFirstRunComplete();
      expect((await readFile())['first_run'], isFalse);
    });

    test('a reopened first-run setup stays open through a save after a restart', () async {
      await (await withPaths()).dropPathsWhere((path) async => true);

      SharedPreferences.setMockInitialValues({});
      final next = await build();
      await next.loadFromFile();
      await next.setLanguage('uk');
      expect((await readFile())['first_run'], isTrue);
    });

    test('a save before the first-run setup was ever done writes it as done', () async {
      final service = await build();
      expect(service.isFirstRun, isTrue);

      await service.setLanguage('uk');
      expect((await readFile())['first_run'], isFalse);
    });

    test('a refused legacy links folder is cleared too', () async {
      await configFile().writeAsString(jsonEncode({
        'mods_path': '/sandbox/library',
        'save_mods_path': '/outside/ZZMI/Mods',
        'first_run': false,
      }));
      final service = await build();
      await service.loadFromFile();

      expect(await service.dropPathsWhere((path) async => path == '/outside/ZZMI'), isTrue);
      expect(service.zzmiPath, isNull);
      expect(service.saveModsPath, isNull);
    });

    test('a check that throws counts as refusing', () async {
      final service = await withPaths();

      expect(await service.dropPathsWhere((path) async => throw const FileSystemException('denied')), isTrue);
      expect(service.modsPath, isNull);
      expect(service.isFirstRun, isTrue);
    });

    test('nothing refused changes nothing', () async {
      final service = await withPaths();
      final before = await readFile();

      expect(await service.dropPathsWhere((path) async => false), isFalse);
      expect(service.modsPath, '/outside/library');
      expect(service.zzmiPath, '/sandbox/XXMI/ZZMI');
      expect(service.isFirstRun, isFalse);
      expect(await readFile(), before);
    });

    test('empty paths are never asked about', () async {
      final service = await build();
      await service.setPaths('', '');
      final asked = <String>[];

      expect(await service.dropPathsWhere((path) async {
        asked.add(path);
        return true;
      }), isFalse);
      expect(asked, isEmpty);
    });
  });
}
