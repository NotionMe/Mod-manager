import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/core/constants.dart';
import 'package:zenith/models/addon.dart';
import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/models/gamebanana/gb_mod.dart';
import 'package:zenith/models/gamebanana/gb_page.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/services/addons/addon_catalog.dart';
import 'package:zenith/services/addons/addon_copies.dart';
import 'package:zenith/services/addons/addon_folder.dart';
import 'package:zenith/services/addons/addon_jobs.dart';
import 'package:zenith/services/addons/addon_store.dart';
import 'package:zenith/services/addons/addon_switch.dart';
import 'package:zenith/services/addons/addon_versions.dart';
import 'package:zenith/services/backup/snapshot_service.dart';
import 'package:zenith/services/gamebanana/gamebanana_client.dart';
import 'package:zenith/services/gamebanana/gamebanana_endpoints.dart';
import 'package:zenith/services/platform_service.dart' show TrashResult;
import 'package:zenith/services/update_apply/update_applier.dart';
import 'package:zenith/services/writes_in_flight.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/addon_archives.dart';
import 'support/breaking_snapshots.dart';
import 'support/download_queue_rig.dart' show waitUntil;
import 'support/fake_http_transport.dart';
import 'support/fixtures.dart';
import 'support/held_write.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

const _rabbit = AddonId.rabbitFx;
const _censor = AddonId.censorRemover;
const _hideUid = AddonId.hideUid;
const _viewer = AddonId.agentViewer;
const _hideUi = AddonId.universalHideUi;

const _rabbitPage = 531649;
const _censorPage = 527935;

const _cacheFile = 'ShaderCacheSettings.ini';
const _shippedCache = 'DISABLED/ShaderCacheSettings.ini';
const _outlinesIni = 'no-outlines.ini';

/// An addon that is in the library as an ordinary mod: recognising it, and moving it to the addons.
void main() {
  late TempLibrary temp;
  late FakeHttpTransport http;

  /// The folders each search read, by name, a list per search.
  late List<List<String>> searches;

  /// While set, a search waits for it.
  Completer<void>? holdSearch;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zenith_addon_copies_');
    File(p.join(temp.root.path, 'd3dx.ini'))
        .writeAsStringSync('[Rendering]\noverride_directory=ShaderFixes\n');
    http = FakeHttpTransport();
    searches = [];
    holdSearch = null;
  });

  GbMod pageOf(int modId) =>
      GbMod.fromJson(parseObject(loadGbFixture('addon_page_$modId')))!;
  GbFile fileOn(int modId, String name) =>
      pageOf(modId).allFiles!.singleWhere((file) => file.file == name);

  void rabbit([String name = 'RabbitFX', Map<String, String>? files]) =>
      writeAddonFolder(temp.modFolder(name).path, files ?? rabbitFxFiles());
  void censor([String name = 'Censor Remover']) =>
      writeAddonFolder(temp.modFolder(name).path, censorRemoverFiles());
  void outlines([String name = 'No Outlines']) =>
      writeAddonFolder(temp.modFolder(name).path, noOutlinesFiles());
  void hideUid([String name = 'HideUID', Map<String, String>? files]) =>
      writeAddonFolder(temp.modFolder(name).path, files ?? hideUidFiles());
  void viewer([String name = 'AgentViewer', Map<String, String>? files]) =>
      writeAddonFolder(temp.modFolder(name).path, files ?? agentViewerFiles());
  void hideUi([String name = 'Universal Hide UI']) =>
      writeAddonFolder(temp.modFolder(name).path, universalHideUiFiles());

  /// Records [file] of the page [modId] as what the mod [name] was installed from.
  /// With [named] false only its id is kept, as in an older record. [page] is how sure the page is, when the file isn't as sure.
  Future<void> from(
    String name,
    int modId,
    GbFile? file, {
    OriginConfidence confidence = OriginConfidence.exact,
    OriginConfidence? page,
    bool named = true,
    DateTime? installedAt,
  }) => temp.writeOrigin(
    name,
    ModOrigin(
      provenance: OriginProvenance.importedArchive,
      installedAt: installedAt,
      downloads: [
        ModDownload(
          modId: modId,
          modIdConfidence: page ?? confidence,
          fileId: file?.idRow,
          fileName: named ? file?.file : null,
          versionLabel: named ? file?.description : null,
          versionConfidence: file == null
              ? OriginConfidence.unknown
              : confidence,
        ),
      ],
    ),
  );

  /// Records what a drop of the page's archive [file] leaves: the MD5 of it, and no page but one that was [guessed].
  Future<void> dropped(String name, GbFile file, {int? guessed}) =>
      temp.writeOrigin(
        name,
        ModOrigin(
          provenance: OriginProvenance.importedArchive,
          downloads: [
            ModDownload(
              modId: guessed,
              modIdConfidence: guessed == null
                  ? OriginConfidence.unknown
                  : OriginConfidence.inferred,
              archiveMd5: file.md5Checksum!.toUpperCase(),
            ),
          ],
        ),
      );

  Future<void> censorFromPage([String name = 'Censor Remover']) async {
    censor(name);
    await from(
      name,
      _censorPage,
      fileOn(_censorPage, 'censor_remover_v340.zip'),
    );
  }

  Future<void> outlinesFromPage() async {
    outlines();
    await from(
      'No Outlines',
      _censorPage,
      fileOn(_censorPage, 'no_outlines_0ef81.zip'),
    );
  }

  ProviderContainer newContainer({
    SnapshotService? snapshots,
    AddonStore? store,
  }) {
    final container = testContainer(
      overrides: [
        ...temp.overrides,
        gameBananaClientProvider.overrideWithValue(
          GameBananaClient(transport: http, maxRetries: 0),
        ),
        addonFinderProvider.overrideWithValue((folders) async {
          searches.add([for (final folder in folders) p.basename(folder)]);
          await holdSearch?.future;
          return lookForAddons(folders);
        }),
        if (snapshots != null)
          snapshotServiceProvider.overrideWithValue(snapshots),
        if (store != null) addonStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  /// A container that has read the library and the record, with the mods in [on] turned on.
  Future<ProviderContainer> opened({
    List<String> on = const [],
    SnapshotService? snapshots,
    AddonStore? store,
  }) async {
    for (final name in on) {
      expect(await temp.service.activateMod(name), isTrue, reason: name);
    }
    final container = newContainer(snapshots: snapshots, store: store);
    await container.read(libraryProvider.future);
    await container.read(addonsProvider.future);
    return container;
  }

  /// Reads the page of the addon [id], as captured.
  Future<void> readPage(ProviderContainer container, AddonId id) {
    http.enqueue(
      GameBananaEndpoints(gameId: AppConstants.gameBananaGameId)
          .modProfile(addonCatalog[id]!.modId),
      body: loadGbFixture('addon_page_${addonCatalog[id]!.modId}'),
    );
    return container.read(addonPagesProvider.notifier).read(id);
  }

  Future<Map<AddonId, AddonCopy>> copies(ProviderContainer container) =>
      container.read(addonCopiesProvider.future);

  /// The folder of each copy.
  Future<Map<AddonId, String>> found(ProviderContainer container) async => {
    for (final copy in (await copies(container)).values) copy.id: copy.mod.id,
  };

  Future<AddonOutcome> move(ProviderContainer container, AddonId id) async =>
      moveCopy(container, (await copies(container))[id]!);

  bool linked(String name) =>
      Link(p.join(temp.saveMods.path, name)).existsSync();

  Future<AddonRecord?> record(AddonId id) async =>
      (await temp.addons.read())!.installed[id];

  /// Every file and folder in the library, the links and the saved versions, by its path.
  Map<String, String?> everything() => {
    for (final dir in [
      temp.mods,
      temp.saveMods,
      Directory(temp.snapshots.rootPath),
    ])
      if (dir.existsSync())
        for (final entity in dir.listSync(recursive: true, followLinks: false))
          p.relative(entity.path, from: temp.root.path): switch (entity) {
            File() => latin1.decode(entity.readAsBytesSync()),
            Link() => entity.targetSync(),
            _ => null,
          },
  };

  group('what counts as a copy', () {
    for (final (file, what) in [
      ('v710.zip', 'the current file'),
      ('v614_cac91.zip', 'an archived file'),
    ]) {
      test('$what of the page', () async {
        rabbit('Some name');
        await from('Some name', _rabbitPage, fileOn(_rabbitPage, file));
        final container = await opened();

        expect(await found(container), {_rabbit: 'Some name'});
        expect(searches, isEmpty, reason: 'the record says enough');
      });
    }

    test('one the user named', () async {
      censor();
      await from(
        'Censor Remover',
        _censorPage,
        fileOn(_censorPage, 'censor_remover_v340.zip'),
        confidence: OriginConfidence.user,
      );

      expect(await found(await opened()), {_censor: 'Censor Remover'});
    });

    test('no guess, and no demo of the same page', () async {
      temp.write('Guess', 'mod.ini', '[Constants]\n');
      temp.write('Guessed file', 'mod.ini', '[Constants]\n');
      await from(
        'Guessed file',
        _rabbitPage,
        fileOn(_rabbitPage, 'v710.zip'),
        page: OriginConfidence.user,
        confidence: OriginConfidence.inferred,
      );
      temp.write('Demo', 'demo.ini', 'namespace = RabbitFX\n');
      await from(
        'Guess',
        _rabbitPage,
        fileOn(_rabbitPage, 'v710.zip'),
        confidence: OriginConfidence.inferred,
      );
      await from(
        'Demo',
        _rabbitPage,
        fileOn(_rabbitPage, 'anbisworddemonew.zip'),
      );

      expect(await found(await opened()), isEmpty);
    });

    test('an older record, once the page is there', () async {
      rabbit();
      censor();
      temp.write('Demo', 'demo.ini', '[Constants]\n');
      await from(
        'RabbitFX',
        _rabbitPage,
        fileOn(_rabbitPage, 'v77.zip'),
        named: false,
      );
      await from(
        'Demo',
        _rabbitPage,
        fileOn(_rabbitPage, 'anbisworddemonew.zip'),
        named: false,
      );
      await from(
        'Censor Remover',
        _censorPage,
        fileOn(_censorPage, 'censor_remover_v340.zip'),
        named: false,
      );
      final container = await opened();
      expect(await found(container), isEmpty);
      expect(http.requests, isEmpty, reason: 'it never waits for the network');

      await readPage(container, _rabbit);
      expect(await found(container), {_rabbit: 'RabbitFX'});
      await readPage(container, _censor);
      expect(await found(container), {
        _rabbit: 'RabbitFX',
        _censor: 'Censor Remover',
      });
    });

    test(
      'an older record of a file the author deleted, by namespace',
      () async {
        rabbit();
        await from(
          'RabbitFX',
          _rabbitPage,
          const GbFile(idRow: 1),
          named: false,
        );
        final container = await opened();

        await readPage(container, _rabbit);

        expect(await found(container), {_rabbit: 'RabbitFX'});
      },
    );

    test('a separate No Outlines, archived files included', () async {
      await censorFromPage();
      outlines('Lines');
      await from(
        'Lines',
        _censorPage,
        const GbFile(idRow: 1, file: 'no_outlines.zip', isArchived: true),
      );

      final copy = (await copies(await opened()))[_censor]!;

      expect(copy.mod.id, 'Censor Remover');
      expect(copy.noOutlines?.id, 'Lines');
    });

    test('No Outlines on its own is none', () async {
      await outlinesFromPage();
      expect(await found(await opened()), isEmpty);
    });

    test('a dropped archive, by its MD5, once the page is there', () async {
      censor('Dropped');
      await dropped('Dropped', fileOn(_censorPage, 'censor_remover_v340.zip'));
      temp.write('Old', 'mod.ini', '[Constants]\n');
      await dropped('Old', fileOn(_rabbitPage, 'v614_cac91.zip'));
      final container = await opened();
      expect(await found(container), isEmpty);

      await readPage(container, _censor);
      expect(await found(container), {_censor: 'Dropped'});
      await readPage(container, _rabbit);
      expect(await found(container), {_censor: 'Dropped', _rabbit: 'Old'});
    });

    test('a dropped No Outlines, by its MD5', () async {
      await censorFromPage();
      outlines('Lines');
      await dropped('Lines', fileOn(_censorPage, 'no_outlines_0ef81.zip'));
      final container = await opened();
      await readPage(container, _censor);

      expect((await copies(container))[_censor]!.noOutlines?.id, 'Lines');
    });

    test('no other file of the page, by its MD5', () async {
      temp.write('Demo', 'demo.ini', 'namespace = RabbitFX\n');
      await dropped('Demo', fileOn(_rabbitPage, 'anbisworddemonew.zip'));
      final container = await opened();
      await readPage(container, _rabbit);

      expect(await found(container), isEmpty);
    });

    test('one from another page, whatever its MD5', () async {
      censor();
      await dropped(
        'Censor Remover',
        fileOn(_censorPage, 'censor_remover_v340.zip'),
        guessed: 1234,
      );
      final container = await opened();
      await readPage(container, _censor);

      expect(await found(container), isEmpty);
    });

    test('a Censor Remover whose page was guessed, by its shape', () async {
      censor();
      outlines('Lines');
      censor('Fixes');
      temp.write('Fixes', 'mod.ini', '[Constants]\n');
      for (final name in ['Censor Remover', 'Lines']) {
        await from(
          name,
          _censorPage,
          null,
          confidence: OriginConfidence.inferred,
        );
      }
      final container = await opened();

      expect(await found(container), {_censor: 'Censor Remover'});
      expect((await copies(container))[_censor]!.noOutlines, isNull);
    });

    test('a mod with no page and the namespace', () async {
      rabbit();
      temp.write('Fixes', 'ShaderFixes/0123456789abcdef-ps_replace.txt', 'x');

      expect(await found(await opened()), {_rabbit: 'RabbitFX'});
    });

    test('one whose page was only guessed, by namespace', () async {
      rabbit();
      await from(
        'RabbitFX',
        _rabbitPage,
        null,
        confidence: OriginConfidence.inferred,
      );

      expect(await found(await opened()), {_rabbit: 'RabbitFX'});
    });

    test('in the folder its archive was unpacked in', () async {
      writeAddonFolder(
        p.join(temp.modFolder('v710').path, 'RabbitFX'),
        rabbitFxFiles(),
      );

      expect(await found(await opened()), {_rabbit: 'v710'});
    });

    test('the namespace counts for nothing with another page', () async {
      rabbit();
      await from(
        'RabbitFX',
        1234,
        const GbFile(idRow: 5, file: 'v710.zip', description: 'Main file'),
      );
      rabbit('Guessed');
      await from('Guessed', 1234, null, confidence: OriginConfidence.inferred);
      final container = await opened();

      expect(await found(container), isEmpty);
      expect(searches, isEmpty);
    });

    test('a mod that only has a RabbitFX in it is that mod', () async {
      writeAddonFolder(
        p.join(temp.modFolder('Neon Rider Jacket').path, 'RabbitFX'),
        rabbitFxFiles(),
      );
      temp.write('Neon Rider Jacket', 'Neon.ini', '[TextureOverrideBody]\n');

      expect(await found(await opened()), isEmpty);
    });

    test('nor is one with its files loose beside its own', () async {
      rabbit('Neon Rider Jacket');
      temp.write('Neon Rider Jacket', 'Neon.ini', '[TextureOverrideBody]\n');
      temp.write('Neon Rider Jacket', 'Textures/Body.DDS', 'x');

      expect(await found(await opened()), isEmpty);
    });

    test('one of each addon, with one search', () async {
      rabbit();
      await censorFromPage();
      hideUid();
      viewer();
      hideUi();
      temp.write('HUD', 'mod.ini', 'namespace = HUD\n[Constants]\n');

      expect(await found(await opened()), {
        _rabbit: 'RabbitFX',
        _censor: 'Censor Remover',
        _hideUid: 'HideUID',
        _viewer: 'AgentViewer',
        _hideUi: 'Universal Hide UI',
      });
      expect(searches, [
        unorderedEquals([
          'RabbitFX',
          'HideUID',
          'AgentViewer',
          'Universal Hide UI',
          'HUD',
        ]),
      ]);
    });

    for (final (id, page, file) in [
      (_hideUid, 553291, 'hideuid_019ea_-LsQfXr.7z'),
      (_viewer, 600543, 'agentviewer_v3_2.zip'),
      (_hideUi, 565870, 'universal_hide_ui_v340.zip'),
    ]) {
      test('$file of its page', () async {
        temp.write('Some name', 'mod.ini', '[Constants]\n');
        await from('Some name', page, fileOn(page, file));

        expect(await found(await opened()), {id: 'Some name'});
        expect(searches, isEmpty);
      });
    }

    for (final (what, page, file) in [
      (
        'a preview of Agent Viewer',
        600543,
        'agentviewer_v3_x_trackball_rotation.zip',
      ),
      (
        "HideUID for the game's Chinese release",
        553291,
        'hideuid_cnrel_-X16aPE.zip',
      ),
    ]) {
      test('$what is none', () async {
        page == 553291 ? hideUid() : viewer();
        await from(
          page == 553291 ? 'HideUID' : 'AgentViewer',
          page,
          fileOn(page, file),
        );

        expect(await found(await opened()), isEmpty);
      });
    }

    test('a skin with an Agent Viewer beside its own .ini is none', () async {
      writeAddonFolder(
        p.join(temp.modFolder('Skin').path, 'AgentViewer'),
        agentViewerFiles(),
      );
      temp.write('Skin', 'Skin.ini', '[TextureOverrideBody]\n');

      expect(await found(await opened()), isEmpty);
    });

    test('nor is a mod that holds more than one addon', () async {
      viewer('Viewer');
      hideUi('Viewer');
      for (final (name, files) in [
        ('HideUID', hideUidFiles()),
        ('AgentViewer', agentViewerFiles()),
      ]) {
        writeAddonFolder(p.join(temp.modFolder('Tools').path, name), files);
      }

      expect(await found(await opened()), isEmpty);
    });

    test('Universal Hide UI among other loose files is none', () async {
      hideUi('Loose');
      temp.write('Loose', 'other.ini', '[Constants]\n');

      expect(await found(await opened()), isEmpty);
    });

    test('an addon that is installed has none', () async {
      rabbit();
      rabbit('RabbitFX (2)');
      await temp.service.getModsInfo();
      await temp.addons.write(
        AddonsData(
          installed: {
            _rabbit: AddonRecord(
              uid: temp.uidOf('RabbitFX')!,
              folder: 'RabbitFX',
            ),
          },
        ),
      );
      final container = await opened();

      expect(await found(container), isEmpty);
    });

    test('with addons.json unreadable nothing is one', () async {
      rabbit();
      File(p.join(temp.root.path, 'addons.json')).writeAsStringSync('{ half');
      final container = newContainer();
      await container.read(libraryProvider.future);
      await expectLater(
        container.read(addonsProvider.future),
        throwsA(isA<AddonsUnreadable>()),
      );

      expect(await found(container), isEmpty);
    });
  });

  test('of two copies the one that is on is picked, else the newest', () async {
    rabbit('Old');
    rabbit('New');
    final file = fileOn(_rabbitPage, 'v710.zip');
    await from('Old', _rabbitPage, file, installedAt: DateTime.utc(2025));
    await from('New', _rabbitPage, file, installedAt: DateTime.utc(2026));
    final container = await opened();
    expect(await found(container), {_rabbit: 'New'});

    await temp.service.activateMod('Old');
    await container.read(libraryProvider.notifier).rescan();
    expect(await found(container), {_rabbit: 'Old'});

    expect(await move(container, _rabbit), isA<AddonDone>());
    expect(
      [for (final mod in container.read(ordinaryModsProvider)) mod.id],
      ['New'],
      reason: 'the other one stays an ordinary mod',
    );
  });

  test('a folder is read once, until its files change', () async {
    rabbit();
    temp.write('HUD', 'mod.ini', 'namespace = HUD\n[Constants]\n');
    final container = await opened();
    await copies(container);

    container.read(libraryProvider.notifier).put([
      for (final mod in container.read(modsProvider))
        mod.copyWith(isFavorite: true),
    ]);
    expect(await found(container), {_rabbit: 'RabbitFX'});
    expect(searches, [
      unorderedEquals(['RabbitFX', 'HUD']),
    ]);

    writeAddonFolder(temp.modFolder('HUD').path, {
      'keys.ini': '[KeyHud]\nkey = 7\n\$hud = 0,1\n',
    });
    await container.read(libraryProvider.notifier).rescan();
    await copies(container);
    expect(searches.last, ['HUD']);
  });

  group('moving', () {
    test('keeps the folder, what is on and what the user changed', () async {
      rabbit('My rabbit', rabbitFxFiles(censor: '1'));
      final ini = temp.read('My rabbit', 'RabbitFX.ini');
      final container = await opened(on: ['My rabbit']);

      expect(await move(container, _rabbit), isA<AddonDone>());

      expect(linked('My rabbit'), isTrue);
      expect(temp.read('My rabbit', 'RabbitFX.ini'), ini);
      expect(
        temp.read('My rabbit', _cacheFile),
        temp.read('My rabbit', _shippedCache),
        reason: 'the shader cache is on',
      );
      final kept = (await record(_rabbit))!;
      expect(kept.uid, temp.uidOf('My rabbit'));
      expect(kept.folder, 'My rabbit');
      expect(kept.settings.shaderCache, isTrue);
      final addon = container.read(addonModsProvider)[_rabbit]!;
      expect((addon.id, addon.isActive), ('My rabbit', true));
      expect(container.read(ordinaryModsProvider), isEmpty);
      expect(await found(container), isEmpty);

      final saved = temp.snapshotsOf('My rabbit').single;
      final files = Directory(
        p.join(temp.snapshots.rootPath, kept.uid, saved, 'files'),
      );
      expect(File(p.join(files.path, 'RabbitFX.ini')).existsSync(), isTrue);
      expect(File(p.join(files.path, _cacheFile)).existsSync(), isFalse);
    });

    test('one that is off leaves it off', () async {
      rabbit();
      final container = await opened();

      expect(await move(container, _rabbit), isA<AddonDone>());

      expect(linked('RabbitFX'), isFalse);
      expect(container.read(addonModsProvider)[_rabbit]!.isActive, isFalse);
    });

    test(
      'puts a shader cache file that was moved out of DISABLED back',
      () async {
        rabbit();
        File(p.join(temp.modFolder('RabbitFX').path, _shippedCache))
            .renameSync(p.join(temp.modFolder('RabbitFX').path, _cacheFile));
        final cache = temp.read('RabbitFX', _cacheFile);
        final container = await opened();

        expect(await move(container, _rabbit), isA<AddonDone>());

        expect(temp.read('RabbitFX', _cacheFile), cache);
        expect(temp.read('RabbitFX', _shippedCache), cache);
        expect(
          await matchesAddonShape(_rabbit, temp.modFolder('RabbitFX')),
          isTrue,
        );
      },
    );

    test('an older shape changes none of its files', () async {
      rabbit('RabbitFX', {
        'RabbitFX.ini': 'namespace = RabbitFX\r\n[Constants]\r\n',
        _cacheFile: '[Rendering]\r\ncache_shaders = 1',
      });
      final container = await opened(on: ['RabbitFX']);
      final before = {
        for (final entity
            in temp.modFolder('RabbitFX').listSync(recursive: true))
          entity.path,
      };

      expect(await move(container, _rabbit), isA<AddonDone>());

      expect({
        for (final entity
            in temp.modFolder('RabbitFX').listSync(recursive: true))
          entity.path,
      }, before);
      expect(container.read(addonModsProvider)[_rabbit]!.isActive, isTrue);
      expect((await record(_rabbit))!.settings.shaderCache, isTrue);
    });

    for (final (id, name, files, settings) in [
      (
        _viewer,
        'AgentViewer',
        agentViewerFiles(
          colour: (0, 0, 255),
          moveSpeed: '0.60',
          turnSpeed: '.5',
        ),
        const AddonSettings(
          greenScreen: 0x0000FF,
          moveSpeed: 0.6,
          turnSpeed: 0.5,
        ),
      ),
      (
        _hideUid,
        'HideUID',
        hideUidFiles(hides: r'$profile | $ping'),
        const AddonSettings(hides: {HideUidPart.profile, HideUidPart.network}),
      ),
      (_hideUi, 'Hide UI', universalHideUiFiles(), const AddonSettings()),
      // Its files stay as they are until it is updated.
      (_hideUid, 'Old HideUID', oldHideUidFiles(), const AddonSettings()),
    ]) {
      test('$name records what its files say, and leaves them', () async {
        writeAddonFolder(temp.modFolder(name).path, files);
        final container = await opened(on: [name]);

        expect(await move(container, id), isA<AddonDone>());

        expect((await record(id))!.settings, settings);
        for (final MapEntry(key: file, value: text) in files.entries) {
          expect(temp.read(name, file), text, reason: file);
        }
        expect(container.read(addonModsProvider)[id]!.isActive, isTrue);
        expect(
          await container.read(addonFitsProvider(id).future),
          name != 'Old HideUID',
        );
      });
    }

    test('keeps the settings of one that sits one folder deeper', () async {
      writeAddonFolder(
        p.join(temp.modFolder('agentviewer_v3_2').path, 'AgentViewer'),
        agentViewerFiles(colour: (0, 0, 255)),
      );
      final container = await opened();

      expect(await move(container, _viewer), isA<AddonDone>());

      expect((await record(_viewer))!.settings.greenScreen, 0x0000FF);
    });

    test('closes its page, and leaves another open', () async {
      rabbit();
      temp.write('HUD', 'mod.ini', '[Constants]\n');
      final container = await opened();
      final open = container.read(openModPageProvider.notifier);
      open.state = ModPageRequest('HUD');

      await move(container, _rabbit);
      expect(open.state?.modId, 'HUD');

      await censorFromPage();
      await container.read(libraryProvider.notifier).rescan();
      open.state = ModPageRequest('Censor Remover');
      await move(container, _censor);
      expect(open.state, isNull);
    });

    test('twice at once moves it once', () async {
      rabbit();
      final container = await opened();
      final copy = (await copies(container))[_rabbit]!;

      final ended = await Future.wait([
        moveCopy(container, copy),
        moveCopy(container, copy),
      ]);
      expect(ended, [isA<AddonDone>(), isA<AddonCancelled>()]);
      expect(await moveCopy(container, copy), isA<AddonCancelled>());
      expect(temp.snapshotsOf('RabbitFX'), hasLength(1));
    });

    test('waits for a write of its folder', () async {
      rabbit();
      final container = await opened();
      final copy = (await copies(container))[_rabbit]!;
      final write = holdWrite(container, 'RabbitFX');

      final moving = moveCopy(container, copy);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(temp.snapshotsOf('RabbitFX'), isEmpty);

      await write.release();
      expect(await moving, isA<AddonDone>());
    });
  });

  group('with both on', () {
    for (final (what, ids) in [
      ('RabbitFX', [_rabbit]),
      ('Censor Remover', [_censor]),
      ('both at once', [_rabbit, _censor]),
    ]) {
      test('moving $what leaves only RabbitFX on', () async {
        rabbit();
        await censorFromPage();
        final container = await opened(on: ['RabbitFX', 'Censor Remover']);
        final now = await copies(container);

        final ended = await Future.wait([
          for (final id in ids) moveCopy(container, now[id]!),
        ]);

        expect(ended, everyElement(isA<AddonDone>()));
        expect(linked('RabbitFX'), isTrue);
        expect(linked('Censor Remover'), isFalse);
        expect(
          [
            for (final mod in container.read(modsProvider))
              if (mod.isActive) mod.id,
          ],
          ['RabbitFX'],
        );
        expect(
          (await temp.addons.read())!.installed.keys,
          unorderedEquals(ids),
        );
        expect(
          Directory(p.join(temp.root.path, 'ShaderFixes')).listSync(),
          isEmpty,
        );
      });
    }

    test('moving a RabbitFX that is off leaves Censor Remover on', () async {
      rabbit();
      await censorFromPage();
      final container = await opened(on: ['Censor Remover']);

      expect(await move(container, _rabbit), isA<AddonDone>());

      expect(linked('RabbitFX'), isFalse);
      expect(linked('Censor Remover'), isTrue);
    });

    test('moving another addon turns neither off', () async {
      rabbit();
      await censorFromPage();
      hideUid();
      final container = await opened(
        on: ['RabbitFX', 'Censor Remover', 'HideUID'],
      );

      expect(await move(container, _hideUid), isA<AddonDone>());

      expect(linked('RabbitFX'), isTrue);
      expect(linked('Censor Remover'), isTrue);
      expect(linked('HideUID'), isTrue);
    });

    test('one of them installed and the other a copy, too', () async {
      rabbit();
      await censorFromPage();
      final container = await opened(on: ['RabbitFX']);
      await move(container, _rabbit);
      await temp.service.activateMod('Censor Remover');
      await container.read(libraryProvider.notifier).rescan();

      expect(await move(container, _censor), isA<AddonDone>());

      expect(linked('RabbitFX'), isTrue);
      expect(linked('Censor Remover'), isFalse);
    });
  });

  group('a separate No Outlines', () {
    setUp(() async {
      await censorFromPage();
      await outlinesFromPage();
    });

    test('that is on becomes the setting, and goes to the trash', () async {
      final ini = temp.read('No Outlines', _outlinesIni);
      final container = await opened(on: ['Censor Remover', 'No Outlines']);

      expect(await move(container, _censor), isA<AddonDone>());

      expect(temp.read('Censor Remover', _outlinesIni), ini);
      expect((await record(_censor))!.settings.noOutlines, isTrue);
      expect(temp.trash.names, ['No Outlines']);
      expect(linked('No Outlines'), isFalse);
      expect(linked('Censor Remover'), isTrue);
      expect(
        [for (final mod in container.read(modsProvider)) mod.id],
        ['Censor Remover'],
      );
    });

    test('is taken care of before Zenith closes, once recorded', () async {
      rabbit();
      final container = await opened(
        on: ['RabbitFX', 'Censor Remover', 'No Outlines'],
      );
      addTearDown(WritesInFlight.shared.reopenForTests);
      final recorded = Completer<void>();
      container.listen(addonsProvider, (_, now) {
        if (!now.value!.installed.containsKey(_censor)) return;
        WritesInFlight.shared.close();
        recorded.complete();
      });

      final moving = move(container, _censor);
      await recorded.future;
      expect(
        await WritesInFlight.shared.settle(const Duration(seconds: 5)),
        isTrue,
      );

      expect(temp.trash.names, ['No Outlines']);
      expect(linked('Censor Remover'), isFalse, reason: 'RabbitFX is on');
      expect(await moving, isA<AddonDone>());
    });

    test('that is off leaves the setting off, and goes too', () async {
      final container = await opened(on: ['Censor Remover']);

      expect(await move(container, _censor), isA<AddonDone>());

      expect(temp.has('Censor Remover', _outlinesIni), isFalse);
      expect((await record(_censor))!.settings.noOutlines, isFalse);
      expect(temp.trash.names, ['No Outlines']);
    });

    test('that the trash refuses stays, turned off', () async {
      final container = await opened(on: ['Censor Remover', 'No Outlines']);
      temp.trash.answer = TrashResult.unavailable;

      final outcome = await move(container, _censor) as AddonDone;

      expect(outcome.notTrashed?.mod.id, 'No Outlines');
      expect(outcome.notTrashed?.outcome.trash, TrashResult.unavailable);
      expect((await record(_censor))!.settings.noOutlines, isTrue);
      expect(temp.has('No Outlines', _outlinesIni), isTrue);
      expect(linked('No Outlines'), isFalse, reason: 'it would load twice');
      expect(
        [for (final mod in container.read(ordinaryModsProvider)) mod.isActive],
        [false],
      );
    });

    test('without its file stays an ordinary mod', () async {
      File(p.join(temp.modFolder('No Outlines').path, _outlinesIni))
          .deleteSync();
      final container = await opened(on: ['Censor Remover', 'No Outlines']);

      expect(await move(container, _censor), isA<AddonDone>());

      expect((await record(_censor))!.settings.noOutlines, isFalse);
      expect(temp.trash.calls, isEmpty);
      expect(linked('No Outlines'), isTrue);
    });
  });

  group('a move that fails changes nothing:', () {
    late ProviderContainer container;
    late Map<String, String?> before;

    /// Everything of a Censor Remover and a No Outlines that are on, one of them saved before.
    Future<void> start({SnapshotService? snapshots, AddonStore? store}) async {
      await censorFromPage();
      await outlinesFromPage();
      await temp.service.getModsInfo();
      await temp.service.setModCharacter('Censor Remover', 'cat_misc');
      final uid = temp.uidOf('Censor Remover')!;
      await temp.snapshots.take(
        modName: 'Censor Remover',
        modUid: uid,
        modFolder: temp.modFolder('Censor Remover'),
        reason: SnapshotReason.beforeUpdate,
      );
      container = await opened(
        on: ['Censor Remover', 'No Outlines'],
        snapshots: snapshots,
        store: store,
      );
      before = everything();
    }

    Future<AddonFailed> fail() async {
      final outcome = await move(container, _censor) as AddonFailed;
      expect(everything(), before);
      expect(temp.trash.calls, isEmpty);
      expect(await found(container), {_censor: 'Censor Remover'});
      final mod = container
          .read(ordinaryModsProvider)
          .singleWhere((mod) => mod.id == 'Censor Remover');
      expect((mod.isActive, mod.characterId), (true, 'cat_misc'));
      return outcome;
    }

    test('no version can be saved', () async {
      await start(
        snapshots: SnapshotService(
          rootPath: temp.snapshots.rootPath,
          freeSpace: (_) async => 1,
        ),
      );

      final outcome = await fail();

      expect(outcome.why, AddonFailure.write);
      final error = outcome.error! as UpdateApplyResult;
      expect(error.failure, UpdateApplyFailure.snapshot);
      expect(error.snapshotNoRoom, isNotNull);
    });

    test('the settings can not be written', () async {
      await start(
        snapshots: BreakingSnapshots(temp.snapshots.rootPath)..locked = false,
      );

      expect((await fail()).why, AddonFailure.write);
    }, testOn: 'linux');

    test('it can not be recorded', () async {
      await start();
      // A folder of that name can't be written over with a file.
      Directory(p.join(temp.root.path, 'addons.json', 'in the way'))
          .createSync(recursive: true);

      expect((await fail()).why, AddonFailure.record);
    });
  });

  test('a failed move of RabbitFX leaves its shader cache as it was', () async {
    rabbit();
    File(p.join(temp.modFolder('RabbitFX').path, _shippedCache))
        .renameSync(p.join(temp.modFolder('RabbitFX').path, _cacheFile));
    final container = await opened(on: ['RabbitFX']);
    final before = everything();
    Directory(p.join(temp.root.path, 'addons.json', 'in the way'))
        .createSync(recursive: true);

    expect(await move(container, _rabbit), isA<AddonFailed>());

    expect(everything(), before);
  });

  group('the banner', () {
    List<AddonId> shown(ProviderContainer container) => [
      for (final copy in container.read(addonBannerProvider)) copy.id,
    ];

    test(
      'is hidden by Not now, also after a restart, until another copy',
      () async {
        rabbit();
        var container = await opened();
        await copies(container);
        expect(shown(container), [_rabbit]);

        expect(await hideAddonBanner(container), isTrue);
        expect(shown(container), isEmpty);
        expect(await found(container), {_rabbit: 'RabbitFX'});

        container = await opened();
        await copies(container);
        expect(shown(container), isEmpty);

        await censorFromPage();
        await container.read(libraryProvider.notifier).rescan();
        await copies(container);
        expect(shown(container), [_rabbit, _censor]);
      },
    );

    test('has all of them in the order of the page', () async {
      hideUi();
      viewer();
      hideUid();
      await censorFromPage();
      rabbit();
      final container = await opened();
      await copies(container);

      expect(shown(container), AddonId.values);
    });

    test('stays hidden when another of the copies there is picked', () async {
      rabbit();
      rabbit('RabbitFX (2)');
      final container = await opened(on: ['RabbitFX']);
      await copies(container);
      await hideAddonBanner(container);

      await temp.service.deactivateMod('RabbitFX');
      await temp.service.activateMod('RabbitFX (2)');
      await container.read(libraryProvider.notifier).rescan();

      expect(await found(container), {_rabbit: 'RabbitFX (2)'});
      expect(shown(container), isEmpty);
    });

    test('has the copies that are left after a move', () async {
      rabbit();
      await censorFromPage();
      final container = await opened();

      await move(container, _rabbit);
      await copies(container);

      expect(shown(container), [_censor]);
    });
  });

  test('installing is refused while there is a copy', () async {
    // As it is left when Zenith closes between the import of an install and its record.
    rabbit();
    await from(
      'RabbitFX',
      _rabbitPage,
      fileOn(_rabbitPage, 'v710.zip'),
      named: false,
    );
    final container = await opened();
    http.enqueue(
      GameBananaEndpoints(gameId: AppConstants.gameBananaGameId)
          .modProfile(_rabbitPage),
      body: loadGbFixture('addon_page_$_rabbitPage'),
    );

    expect(await installAddon(container, _rabbit), isA<AddonCancelled>());

    expect(await record(_rabbit), isNull);
    expect(temp.mods.listSync(), hasLength(1));
    expect(await found(container), {_rabbit: 'RabbitFX'});
  });

  test('a copy of the other addon clashes while it is on', () async {
    rabbit();
    await censorFromPage();
    final container = await opened(on: ['RabbitFX']);

    expect(
      [for (final mod in await addonClash(container, _censor)) mod.id],
      ['RabbitFX'],
    );
    expect(await addonClash(container, _rabbit), isEmpty);
  });

  test(
    'a library that changes during the search still gets an answer',
    () async {
      rabbit();
      final container = await opened(on: ['RabbitFX']);
      final hold = holdSearch = Completer();

      final clash = addonClash(container, _censor);
      await waitUntil(() => searches.isNotEmpty, 'the search runs');
      container.read(libraryProvider.notifier).put([
        for (final mod in container.read(modsProvider))
          mod.copyWith(isFavorite: true),
      ]);
      hold.complete();

      expect((await clash).single.isFavorite, isTrue);
    },
  );
}
