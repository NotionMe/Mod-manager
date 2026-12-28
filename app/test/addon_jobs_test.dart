import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/core/constants.dart';
import 'package:zenith/models/addon.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/services/addons/addon_catalog.dart';
import 'package:zenith/services/addons/addon_copies.dart';
import 'package:zenith/services/addons/addon_jobs.dart';
import 'package:zenith/services/addons/addon_settings.dart';
import 'package:zenith/services/addons/addon_switch.dart';
import 'package:zenith/services/addons/addon_versions.dart';
import 'package:zenith/services/api_service.dart';
import 'package:zenith/services/backup/snapshot_service.dart';
import 'package:zenith/services/download/download_job.dart';
import 'package:zenith/services/download/download_queue.dart';
import 'package:zenith/services/gamebanana/gamebanana_client.dart';
import 'package:zenith/services/gamebanana/gamebanana_endpoints.dart';
import 'package:zenith/services/mod_manager_service.dart';
import 'package:zenith/services/platform_service.dart' show TrashResult;
import 'package:zenith/services/platform_service_windows.dart';
import 'package:zenith/services/shader_fixes/shader_fixes_service.dart';
import 'package:zenith/services/update_apply/update_applier.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/addon_archives.dart';
import 'support/addons_page_rig.dart' show addonFiles, filesOf;
import 'support/breaking_snapshots.dart';
import 'support/download_queue_rig.dart';
import 'support/fake_http_transport.dart';
import 'support/fake_windows_link_calls.dart';
import 'support/fixtures.dart';
import 'support/temp_library.dart';

const _rabbit = AddonId.rabbitFx;
const _censor = AddonId.censorRemover;

/// The files the captured pages list.
const _rabbitFile = 1864930;
const _censorFile = 1916144;
const _outlinesFile = 1656629;

const _cacheFile = 'ShaderCacheSettings.ini';
const _shaderFile = 'ShaderFixes/0123456789abcdef-ps_replace.txt';

/// Runs [during] once a version is saved, which is in the middle of a write: the old files are still there and the mod is off.
class _HookedSnapshots extends SnapshotService {
  _HookedSnapshots(String rootPath, this.during) : super(rootPath: rootPath);

  final Future<void> Function() during;

  @override
  Future<SnapshotAttempt> take({
    required String modName,
    required String modUid,
    required Directory modFolder,
    required SnapshotReason reason,
    String? version,
    String? versionLabel,
    DateTime? now,
  }) async {
    final attempt = await super.take(
      modName: modName,
      modUid: modUid,
      modFolder: modFolder,
      reason: reason,
      version: version,
      versionLabel: versionLabel,
      now: now,
    );
    await during();
    return attempt;
  }
}

/// Installing, updating, going back and uninstalling an addon, with nothing asked.
void main() {
  late TempLibrary library;
  late DownloadQueueRig rig;
  late FakeHttpTransport http;
  late ProviderContainer container;

  /// Stands in for the system's temp folder, so a test sees every unpack that is left behind.
  late Directory unpacks;
  late bool gameRuns;

  ProviderContainer newContainer({SnapshotService? snapshots}) {
    final made = rig.container([
      ...library.overrides,
      gameBananaClientProvider.overrideWithValue(
        GameBananaClient(transport: http, maxRetries: 0),
      ),
      isGameRunningProvider.overrideWithValue(() async => gameRuns),
      if (snapshots != null)
        snapshotServiceProvider.overrideWithValue(snapshots),
    ]);
    addTearDown(made.dispose);
    return made;
  }

  setUp(() async {
    library = await TempLibrary.create(prefix: 'zenith_addon_jobs_');
    File(p.join(library.root.path, 'd3dx.ini'))
        .writeAsStringSync('[Rendering]\noverride_directory=ShaderFixes\n');
    rig = DownloadQueueRig();
    addTearDown(rig.dispose);
    unpacks = Directory.systemTemp.createTempSync('zenith_addon_unpacks_');
    addTearDown(() => unpacks.deleteSync(recursive: true));
    http = FakeHttpTransport();
    gameRuns = false;
    container = newContainer();
  });

  /// Answers one request for [id]'s page: as captured, with [change] made to its files.
  void page(
    AddonId id, {
    void Function(List<Map<String, dynamic>> files)? change,
  }) {
    final modId = addonCatalog[id]!.modId;
    final json =
        jsonDecode(loadGbFixture('addon_page_$modId')) as Map<String, dynamic>;
    final files = (json['_aFiles'] as List).cast<Map<String, dynamic>>();
    change?.call(files);
    http.enqueue(
      GameBananaEndpoints(gameId: AppConstants.gameBananaGameId)
          .modProfile(modId),
      body: jsonEncode(json),
    );
  }

  /// [page] with the addon's own file replaced by [fileId], as after a release.
  void pageWith(AddonId id, int fileId) => page(
    id,
    change: (files) {
      files.singleWhere((file) => file['_idRow'] == addonFiles[id])
        ..['_idRow'] = fileId
        ..['_sMd5Checksum'] = 'md5 of $fileId'
        // HideUID's is a .7z, and the archives here are zips.
        ..update('_sFile', (name) => '$name'.replaceFirst('.7z', '.zip'))
        ..['_sDownloadUrl'] = '${DownloadQueueRig.urlFor(fileId)}';
    },
  );

  List<int> zipped(Map<String, String> files, {String? inside}) {
    final zip = writeAddonZip(
      p.join(library.root.path, 'made.zip'),
      files,
      inside: inside,
    );
    final bytes = zip.readAsBytesSync();
    zip.deleteSync();
    return bytes;
  }

  void serve(int fileId, List<int> body) => rig.transport.enqueue(
    DownloadQueueRig.urlFor(fileId),
    body: body,
    chunkSize: 4096,
  );

  void serveRabbit({int fileId = _rabbitFile, String version = '7.10'}) =>
      serve(
        fileId,
        zipped(rabbitFxFiles(version: version), inside: 'RabbitFX'),
      );
  void serveCensor({int fileId = _censorFile, String version = '3.4'}) =>
      serve(fileId, zipped(censorRemoverFiles(version: version)));
  void serveOutlines({String version = '1'}) =>
      serve(_outlinesFile, zipped(noOutlinesFiles(version: version)));

  /// Runs [job] and expects it to leave no unpack, no archive and no running row, however it ends.
  Future<T> run<T>(Future<T> Function() job) async {
    final result = await IOOverrides.runZoned(
      job,
      getSystemTempDirectory: () => unpacks,
    );
    expect(unpacks.listSync(), isEmpty, reason: 'an unpack was left behind');
    expect(
      [
        for (final entity in rig.temp.listSync(recursive: true))
          if (entity is File && !entity.path.endsWith('.json')) entity.path,
      ],
      isEmpty,
      reason: 'a download was left behind',
    );
    expect(
      container.read(downloadQueueProvider).where((job) => !job.isTerminal),
      isEmpty,
      reason: 'a row was left running',
    );
    expect(container.read(addonWorkProvider), isEmpty);
    return result;
  }

  Future<AddonOutcome> install(AddonId id) =>
      run(() => installAddon(container, id));
  Future<AddonOutcome> update(AddonId id) =>
      run(() => updateAddon(container, id));
  Future<AddonOutcome> goBack(AddonId id) =>
      run(() => restoreAddon(container, id));

  Future<void> installRabbit({int? fileId, String version = '7.10'}) async {
    fileId == null ? page(_rabbit) : pageWith(_rabbit, fileId);
    serveRabbit(fileId: fileId ?? _rabbitFile, version: version);
    expect(await install(_rabbit), isA<AddonDone>());
  }

  Future<void> updateRabbit(int fileId, String version) async {
    pageWith(_rabbit, fileId);
    serveRabbit(fileId: fileId, version: version);
    expect(await update(_rabbit), isA<AddonDone>());
  }

  Future<void> installCensor() async {
    page(_censor);
    serveCensor();
    expect(await install(_censor), isA<AddonDone>());
  }

  Future<void> choose(AddonId id, AddonSettings settings) =>
      container.read(addonsProvider.notifier).change((was) {
        final record = was.installed[id]!;
        return was.copyWith(
          installed: {
            ...was.installed,
            id: AddonRecord(
              uid: record.uid,
              folder: record.folder,
              settings: settings,
            ),
          },
        );
      });

  Future<AddonsData> stored() async => (await library.addons.read())!;

  /// Every file in the library and in the links folder, by its path.
  Map<String, String> contents() => {
    for (final dir in [library.mods, library.saveMods])
      for (final entity in dir.listSync(recursive: true))
        if (entity is File)
          p.relative(entity.path, from: library.root.path): latin1.decode(
            entity.readAsBytesSync(),
          ),
  };

  File userIni() => File(p.join(library.root.path, 'd3dx_user.ini'));
  void writeUserIni(List<String> lines) =>
      userIni().writeAsStringSync(lines.join('\r\n'));

  bool isOn(AddonId id) =>
      container.read(addonModsProvider)[id]?.isActive ?? false;
  bool linked(String folder) =>
      FileSystemEntity.typeSync(p.join(library.saveMods.path, folder)) !=
      FileSystemEntityType.notFound;

  Matcher leftOff(AddonNotOnReason reason) =>
      isA<AddonNotTurnedOn>().having((off) => off.reason, 'reason', reason);

  group('installing', () {
    test('RabbitFX puts it in the library, set up, recorded and on', () async {
      await installRabbit();

      expect(library.read('RabbitFX', _cacheFile), contains('cache_shaders'));
      final base = library.originOf('RabbitFX')!.base!;
      expect(base.fileId, _rabbitFile);
      expect(base.modId, 531649);
      expect(base.modIdConfidence, OriginConfidence.exact);
      expect(base.versionConfidence, OriginConfidence.exact);
      expect(
        library.originOf('RabbitFX')!.provenance,
        OriginProvenance.downloaded,
      );

      final record = (await stored()).installed[_rabbit]!;
      expect(record.uid, library.uidOf('RabbitFX'));
      expect(record.folder, 'RabbitFX');
      expect(linked('RabbitFX'), isTrue);
      expect(isOn(_rabbit), isTrue);
      expect(container.read(ordinaryModsProvider), isEmpty);
      expect(
        container.read(modsProvider).single.characterId,
        'unknown',
        reason: 'filed under Unassigned',
      );

      final row = container.read(downloadQueueProvider).single;
      expect(row.outcome, JobOutcome.addonInstalled);
      expect(row.installed, ['RabbitFX']);
    });

    test('Censor Remover places its shader files', () async {
      await installCensor();

      expect(isOn(_censor), isTrue);
      expect(
        [
          for (final file in Directory(
            p.join(library.root.path, 'ShaderFixes'),
          ).listSync())
            p.basename(file.path),
        ],
        unorderedEquals([
          '0123456789abcdef-ps_replace.txt',
          'fedcba9876543210-ps_replace.txt',
        ]),
      );
      expect(library.has('Censor Remover', 'no-outlines.ini'), isFalse);
    });

    test('both at the same time turns exactly one on', () async {
      page(_rabbit);
      serveRabbit();
      page(_censor);
      serveCensor();

      final ended = await run(
        () => Future.wait([
          installAddon(container, _rabbit),
          installAddon(container, _censor),
        ]),
      );

      expect([isOn(_rabbit), isOn(_censor)], unorderedEquals([true, false]));
      expect(linked('RabbitFX'), isOn(_rabbit));
      expect(linked('Censor Remover'), isOn(_censor));
      final off = isOn(_rabbit) ? ended.last : ended.first;
      expect(
        (off as AddonDone).turnedOn,
        isA<AddonOffBecauseOf>().having(
          (off) => off.other,
          'other',
          isOn(_rabbit) ? _rabbit : _censor,
        ),
      );
    });

    test(
      'all five at the same time leaves none off without a reason',
      () async {
        // Enough mods that the scans after the installs overlap.
        for (var i = 0; i < 60; i++) {
          library.write(
            'Mod $i',
            'mod.ini',
            '[KeySwap]\nkey = a\n${'; x\n' * 2000}',
          );
        }
        await container.read(libraryProvider.future);
        for (final id in AddonId.values) {
          pageWith(id, addonFiles[id]!);
          serve(addonFiles[id]!, zipped(filesOf(id, version: '1')));
        }

        final ended = await run(
          () => Future.wait([
            for (final id in AddonId.values) installAddon(container, id),
          ]),
        );

        final on = [
          for (final outcome in ended) (outcome as AddonDone).turnedOn,
        ];
        expect(on.whereType<AddonNotTurnedOn>(), isEmpty);
        expect(on.whereType<AddonIsOn>(), hasLength(4));
        expect([isOn(_rabbit), isOn(_censor)], unorderedEquals([true, false]));
      },
    );

    test('takes the first free name', () async {
      library.write('rabbitfx', 'mine.ini', 'mine');

      page(_rabbit);
      serveRabbit();
      expect(await install(_rabbit), isA<AddonDone>());

      expect(library.has('RabbitFX (2)', 'RabbitFX.ini'), isTrue);
      expect(library.read('rabbitfx', 'mine.ini'), 'mine');
      expect((await stored()).installed[_rabbit]!.folder, 'RabbitFX (2)');
    });

    test('leaves it off while the other addon is on, and says which', () async {
      await installCensor();
      page(_rabbit);
      serveRabbit();

      final outcome = await install(_rabbit);

      expect(
        (outcome as AddonDone).turnedOn,
        isA<AddonOffBecauseOf>().having((off) => off.other, 'other', _censor),
      );
      expect(isOn(_rabbit), isFalse);
      expect(isOn(_censor), isTrue);
    });

    test('says that it is on', () async {
      page(_rabbit);
      serveRabbit();

      final outcome = await install(_rabbit);

      expect((outcome as AddonDone).turnedOn, isA<AddonIsOn>());
    });

    test('leaves a real folder of its name in Mods, and says so', () async {
      final own = File(p.join(library.saveMods.path, 'RabbitFX', 'mine.ini'))
        ..createSync(recursive: true);
      page(_rabbit);
      serveRabbit();

      final outcome = await install(_rabbit);

      expect((outcome as AddonDone).turnedOn, leftOff(.folderInTheWay));
      expect(own.existsSync(), isTrue);
      expect(library.has('RabbitFX', 'RabbitFX.ini'), isTrue);
      expect(isOn(_rabbit), isFalse);
    });

    test('from a network folder Windows can not link to says so', () async {
      library = await TempLibrary.create(
        prefix: 'zenith_addon_jobs_',
        platform: WindowsPlatformService(
          calls: FakeWindowsLinkCalls()
            ..symlinks = false
            ..onNetwork = ((_) => true),
        ),
      );
      container = newContainer();
      page(_rabbit);
      serveRabbit();

      final outcome = await install(_rabbit);

      expect((outcome as AddonDone).turnedOn, leftOff(.networkFolder));
      expect(isOn(_rabbit), isFalse);
    });

    test('whose shader files are refused says so', () async {
      File(p.join(library.root.path, 'd3dx.ini')).deleteSync();
      page(_censor);
      serveCensor();
      final refusals = <ShaderPlacementRefused>[];
      final listening = ShaderFixesService.unattendedRefusals.listen(
        refusals.add,
      );
      addTearDown(listening.cancel);

      final outcome = await install(_censor);

      expect((outcome as AddonDone).turnedOn, leftOff(.shaderFiles));
      expect(isOn(_censor), isFalse);
      expect(refusals, hasLength(1), reason: 'the card that says why');
    });

    test('after its folder was deleted by hand keeps the choices', () async {
      await installRabbit();
      await choose(_rabbit, const AddonSettings(shaderCache: false));
      library.deleteMod('RabbitFX');
      await container.read(libraryProvider.notifier).rescan();

      await installRabbit();

      expect(library.has('RabbitFX', _cacheFile), isFalse);
      final record = (await stored()).installed[_rabbit]!;
      expect(record.settings.shaderCache, isFalse);
      expect(record.uid, library.uidOf('RabbitFX'));
    });

    test('does nothing when it is there already', () async {
      await installRabbit();
      final before = contents();

      expect(await install(_rabbit), isA<AddonCancelled>());

      expect(contents(), before);
    });

    test('pressed twice installs once', () async {
      page(_rabbit);
      serveRabbit();

      final outcomes = await run(
        () => Future.wait([
          installAddon(container, _rabbit),
          installAddon(container, _rabbit),
        ]),
      );

      expect(outcomes, [isA<AddonDone>(), isA<AddonCancelled>()]);
      expect(library.mods.listSync(), hasLength(1));
    });

    test('shows the work and how far the download is', () async {
      final body = zipped(rabbitFxFiles(), inside: 'RabbitFX');
      page(_rabbit);
      final download = rig.controlled(_rabbitFile, contentLength: body.length);
      final seen = <double?>[];
      container.listen(addonWorkProvider, (_, work) {
        if (work[_rabbit] case final now?) seen.add(now.progress);
      });

      await run(() async {
        final job = installAddon(container, _rabbit);
        expect(
          container.read(addonWorkProvider)[_rabbit]?.kind,
          AddonWorkKind.installing,
        );
        download.add(body.sublist(0, body.length ~/ 2));
        await waitUntil(
          () => seen.any((share) => share != null && share > 0 && share < 1),
          'the download is part of the way',
        );
        download.add(body.sublist(body.length ~/ 2));
        unawaited(download.close());
        await job;
      });
    });

    test('with addons.json unreadable downloads nothing', () async {
      File(p.join(library.root.path, 'addons.json'))
          .writeAsStringSync('{ half');

      final outcome = await install(_rabbit);

      expect((outcome as AddonFailed).why, AddonFailure.record);
      expect(http.requests, isEmpty);
      expect(library.mods.listSync(), isEmpty);
    });

    test('that can not be recorded leaves nothing in the library', () async {
      page(_rabbit);
      final body = zipped(rabbitFxFiles(), inside: 'RabbitFX');
      final download = rig.controlled(_rabbitFile, contentLength: body.length);

      final outcome = await run(() async {
        final job = installAddon(container, _rabbit);
        await waitUntil(
          () => container.read(downloadQueueProvider).isNotEmpty,
          'the download is asked for',
        );
        // A folder of that name can't be written over with a file.
        Directory(p.join(library.root.path, 'addons.json', 'in the way'))
            .createSync(recursive: true);
        download.add(body);
        unawaited(download.close());
        return job;
      });

      expect((outcome as AddonFailed).why, AddonFailure.record);
      expect(library.mods.listSync(), isEmpty);
    });

    test('without a library or a ZZMI folder says so', () async {
      await library.config.setPaths(library.mods.path, '');

      final outcome = await install(_rabbit);

      expect((outcome as AddonFailed).why, AddonFailure.library);
      expect(http.requests, isEmpty);
    });

    test('says when the page can not be read', () async {
      http.enqueueError(
        GameBananaEndpoints(gameId: AppConstants.gameBananaGameId)
            .modProfile(531649),
        const SocketException('no network'),
      );

      final outcome = await install(_rabbit);

      expect((outcome as AddonFailed).why, AddonFailure.page);
      expect(library.mods.listSync(), isEmpty);
    });

    test('drops the values the game saved for an earlier install', () async {
      writeUserIni([
        '[Constants]',
        r'$\rabbitfx\censor = 1',
        r'$\some_mod\swap = 2',
        r'$\no-outlines\enable = 0',
        '',
      ]);

      await installRabbit();

      expect(
        userIni().readAsStringSync(),
        [
          '[Constants]',
          r'$\some_mod\swap = 2',
          r'$\no-outlines\enable = 0',
          '',
        ].join('\r\n'),
      );

      await installCensor();

      expect(
        userIni().readAsStringSync(),
        ['[Constants]', r'$\some_mod\swap = 2', ''].join('\r\n'),
      );
    });
  });

  group('a version Zenith does not know', () {
    Future<void> refused(AddonOutcome outcome, int fileId) async {
      expect(outcome, isA<AddonUnsupported>());
      expect((outcome as AddonUnsupported).files, isNotEmpty);
      expect((await stored()).refused[_rabbit], (
        fileId: fileId,
        appVersion: AppConstants.appVersion,
      ));
    }

    test('of another shape is not installed, and is remembered', () async {
      page(_rabbit);
      serve(_rabbitFile, zipped({'RabbitFX.ini': 'namespace = Other'}));

      final outcome = await install(_rabbit);

      await refused(outcome, _rabbitFile);
      expect((outcome as AddonUnsupported).files, ['v710/RabbitFX.ini']);
      expect(outcome.noOutlines, isFalse);
      expect(library.mods.listSync(), isEmpty);
      expect((await stored()).installed, isEmpty);
      expect(container.read(downloadQueueProvider), isEmpty);
    });

    test('of two folders leaves the installed one as it is', () async {
      await installRabbit();
      final before = contents();
      pageWith(_rabbit, 2000000);
      serve(
        2000000,
        zipped({
          for (final MapEntry(:key, :value) in rabbitFxFiles().entries) ...{
            'One/$key': value,
            'Two/$key': value,
          },
        }),
      );

      await refused(await update(_rabbit), 2000000);

      expect(contents(), before);
      expect(isOn(_rabbit), isTrue);
      expect(library.snapshotsOf('RabbitFX'), isEmpty);
    });

    test('is over once a version installs', () async {
      page(_rabbit);
      serve(_rabbitFile, zipped({'RabbitFX.ini': 'namespace = Other'}));
      await refused(await install(_rabbit), _rabbitFile);

      await installRabbit(fileId: 2000000);

      expect((await stored()).refused, isEmpty);
    });

    test('with no file on the page names the files there', () async {
      await installRabbit();
      final before = contents();
      page(
        _rabbit,
        change: (files) =>
            files.removeWhere((file) => file['_idRow'] == _rabbitFile),
      );

      final outcome = await update(_rabbit);

      expect(
        (outcome as AddonUnsupported).files,
        contains('karincolorshifttest.zip'),
      );
      expect(outcome.noOutlines, isFalse);
      expect(contents(), before);
      expect((await stored()).refused, isEmpty);
    });
  });

  group('updating', () {
    test('keeps what the user chose, and saves the old version', () async {
      await installRabbit();
      await choose(_rabbit, const AddonSettings(shaderCache: false));
      File(p.join(library.modFolder('RabbitFX').path, _cacheFile)).deleteSync();
      writeUserIni(['[Constants]', r'$\rabbitfx\censor = 1', '']);

      await updateRabbit(2000000, '8.0');

      expect(library.read('RabbitFX', 'README.txt'), 'version 8.0');
      expect(library.has('RabbitFX', _cacheFile), isFalse);
      expect(
        library.read('RabbitFX', 'RabbitFX.ini'),
        contains(r'persist global $censor = 1'),
      );
      expect(library.originOf('RabbitFX')!.base!.fileId, 2000000);
      expect(library.snapshotsOf('RabbitFX'), hasLength(1));
      expect(isOn(_rabbit), isTrue);
      expect(linked('RabbitFX'), isTrue);
      expect(
        (await stored()).installed[_rabbit]!.settings.shaderCache,
        isFalse,
      );
      expect(
        userIni().readAsStringSync(),
        contains(r'$\rabbitfx\censor = 1'),
        reason: 'an update leaves what the game saved',
      );
    });

    test('puts the shader cache in the new version while it is on', () async {
      await installRabbit();
      await updateRabbit(2000000, '8.0');

      expect(library.read('RabbitFX', _cacheFile), contains('version 8.0'));
    });

    for (final (what, folder) in [
      ('of another shape', ''),
      ('in the folder it was unpacked in', 'RabbitFX/'),
    ]) {
      test('a moved copy $what sets it up', () async {
        final old = rabbitFxFiles(version: '6.0', censor: '1')
          ..remove('DISABLED/$_cacheFile');
        writeAddonFolder(library.modFolder('Mine').path, {
          for (final MapEntry(:key, :value) in old.entries)
            '$folder$key': value,
        });
        await container.read(libraryProvider.future);
        await container.read(addonsProvider.future);
        final copies = await container.read(addonCopiesProvider.future);
        expect(
          await run(() => moveCopy(container, copies[_rabbit]!)),
          isA<AddonDone>(),
        );

        await updateRabbit(_rabbitFile, '7.10');

        expect(library.read('Mine', 'README.txt'), 'version 7.10');
        expect(library.has('Mine', 'RabbitFX'), isFalse);
        expect(library.has('Mine', _cacheFile), isTrue);

        // Nothing says which file the copy came from.
        expect(await goBack(_rabbit), isA<AddonDone>());
        expect(library.read('Mine', '${folder}README.txt'), 'version 6.0');
        expect(await goBack(_rabbit), isA<AddonCancelled>());
      });
    }

    test('names a key that it changed back, on the row in Downloads', () async {
      const id = AddonId.agentViewer;
      const keys = 'KeyBindings.ini';
      pageWith(id, addonFiles[id]!);
      serve(addonFiles[id]!, zipped(agentViewerFiles(version: '1')));
      expect(await install(id), isA<AddonDone>());
      final folder = addonCatalog[id]!.folderName;
      library.write(folder, keys, agentViewerFiles(toggleKey: 'CTRL H')[keys]!);

      pageWith(id, 2000000);
      serve(2000000, zipped(agentViewerFiles(version: '2')));
      expect(await update(id), isA<AddonDone>());

      expect(library.read(folder, keys), contains('CTRL VK_F5'));
      final [installed, updated] = [
        for (final fileId in [addonFiles[id], 2000000])
          container
              .read(downloadQueueProvider)
              .singleWhere((row) => row.file.idRow == fileId),
      ];
      expect(installed.hotkeys, isEmpty);
      expect(updated.hotkeys.single.section, 'KeyToggleMod');
    });

    test('of one that is off leaves it off', () async {
      await installRabbit();
      await library.service.deactivateMod('RabbitFX');
      await container.read(libraryProvider.notifier).rescan();

      await updateRabbit(2000000, '8.0');

      expect(isOn(_rabbit), isFalse);
      expect(linked('RabbitFX'), isFalse);
    });

    test('of Censor Remover brings the current No Outlines', () async {
      await installCensor();
      await choose(_censor, const AddonSettings(noOutlines: true));
      library.write('Censor Remover', 'no-outlines.ini', 'the old one');
      pageWith(_censor, 2000000);
      serveCensor(fileId: 2000000, version: '3.5');
      serveOutlines(version: '9');

      expect(await update(_censor), isA<AddonDone>());

      expect(
        library.read('Censor Remover', _shaderFile),
        'made up, version 3.5',
      );
      expect(
        library.read('Censor Remover', 'no-outlines.ini'),
        contains('version 9'),
      );
    });

    test('changes nothing when No Outlines can not be downloaded', () async {
      await installCensor();
      await choose(_censor, const AddonSettings(noOutlines: true));
      library.write('Censor Remover', 'no-outlines.ini', 'the old one');
      final before = contents();
      pageWith(_censor, 2000000);
      serveCensor(fileId: 2000000, version: '3.5');
      rig.transport.enqueueError(
        DownloadQueueRig.urlFor(_outlinesFile),
        const SocketException('no network'),
      );

      final outcome = await update(_censor);

      expect((outcome as AddonFailed).why, AddonFailure.download);
      expect(contents(), before);
      expect(library.snapshotsOf('Censor Remover'), isEmpty);
    });

    test('is unsupported when No Outlines has another shape', () async {
      await installCensor();
      await choose(_censor, const AddonSettings(noOutlines: true));
      library.write('Censor Remover', 'no-outlines.ini', 'the old one');
      final before = contents();
      pageWith(_censor, 2000000);
      serveCensor(fileId: 2000000, version: '3.5');
      serve(_outlinesFile, zipped({'other.ini': 'x'}));

      final outcome = await update(_censor);

      expect((outcome as AddonUnsupported).noOutlines, isTrue);
      expect(outcome.files, [endsWith('/other.ini')]);
      expect(contents(), before);
      expect(
        (await stored()).refused,
        isEmpty,
        reason: 'the addon\'s own file is fine',
      );
    });

    test('is unsupported when No Outlines is not on the page', () async {
      await installCensor();
      await choose(_censor, const AddonSettings(noOutlines: true));
      final before = contents();
      page(
        _censor,
        change: (files) =>
            files.removeWhere((file) => file['_idRow'] == _outlinesFile),
      );
      serveCensor();

      final outcome = await update(_censor);

      expect((outcome as AddonUnsupported).noOutlines, isTrue);
      expect(contents(), before);
    });

    test(
      'that fails half-way leaves the old version and its settings',
      () async {
        await installRabbit();
        await choose(_rabbit, const AddonSettings(shaderCache: false));
        File(p.join(library.modFolder('RabbitFX').path, _cacheFile))
            .deleteSync();
        final before = contents();
        container = newContainer(
          snapshots: BreakingSnapshots(library.snapshots.rootPath)
            ..locked = false,
        );
        pageWith(_rabbit, 2000000);
        serveRabbit(fileId: 2000000, version: '8.0');

        final outcome = await update(_rabbit);

        expect((outcome as AddonFailed).why, AddonFailure.write);
        expect(
          (outcome.error! as UpdateApplyResult).failure,
          UpdateApplyFailure.rolledBack,
        );
        expect(contents(), before);
        expect(library.originOf('RabbitFX')!.base!.fileId, _rabbitFile);
        expect(isOn(_rabbit), isTrue);
        expect(
          (await stored()).installed[_rabbit]!.settings.shaderCache,
          isFalse,
        );
      },
      testOn: 'linux',
    );

    test('leaves it off when it was turned off during the write', () async {
      await installRabbit();
      container = newContainer(
        snapshots: _HookedSnapshots(
          library.snapshots.rootPath,
          () => ApiService.switchOffMods([
            'RabbitFX',
          ], whileWritten: (mod) => turnOffDuringWrite(container, mod)),
        ),
      );
      pageWith(_rabbit, 2000000);
      serveRabbit(fileId: 2000000, version: '8.0');

      expect(await update(_rabbit), isA<AddonDone>());

      expect(library.read('RabbitFX', 'README.txt'), 'version 8.0');
      expect(linked('RabbitFX'), isFalse);
      expect(isOn(_rabbit), isFalse);
    });

    test('that is not installed does nothing', () async {
      expect(await update(_rabbit), isA<AddonCancelled>());
      expect(http.requests, isEmpty);
    });
  });

  group('cancelling the download', () {
    /// Starts [job], and cancels the download of [fileId] in Downloads once it runs.
    Future<AddonOutcome> cancelled(
      Future<AddonOutcome> Function() job,
      int fileId,
    ) {
      final body = rig.controlled(fileId, contentLength: 5000);
      return run(() async {
        final running = job();
        await waitUntil(
          () =>
              rig.transport.requests.contains(DownloadQueueRig.urlFor(fileId)),
          'the download starts',
        );
        body.add(List.filled(1000, 0));
        await settle();
        final row = container
            .read(downloadQueueProvider)
            .singleWhere((row) => row.file.idRow == fileId);
        await container.read(downloadQueueProvider.notifier).cancel(row.seq);
        return running;
      });
    }

    test('of an install leaves nothing', () async {
      page(_rabbit);

      final outcome = await cancelled(
        () => installAddon(container, _rabbit),
        _rabbitFile,
      );

      expect(outcome, isA<AddonCancelled>());
      expect((await stored()).installed, isEmpty);
      expect(library.mods.listSync(), isEmpty);
      expect(container.read(downloadQueueProvider), isEmpty);
    });

    test('of an update leaves the installed version', () async {
      await installRabbit();
      final before = contents();
      pageWith(_rabbit, 2000000);

      final outcome = await cancelled(
        () => updateAddon(container, _rabbit),
        2000000,
      );

      expect(outcome, isA<AddonCancelled>());
      expect(contents(), before);
      expect(isOn(_rabbit), isTrue);
      expect(library.snapshotsOf('RabbitFX'), isEmpty);
    });

    test('of No Outlines ends the update too', () async {
      await installCensor();
      await choose(_censor, const AddonSettings(noOutlines: true));
      library.write('Censor Remover', 'no-outlines.ini', 'the old one');
      final before = contents();
      pageWith(_censor, 2000000);
      serveCensor(fileId: 2000000, version: '3.5');

      final outcome = await cancelled(
        () => updateAddon(container, _censor),
        _outlinesFile,
      );

      expect(outcome, isA<AddonCancelled>());
      expect(contents(), before);
    });
  });

  test('a failed download says so and changes nothing', () async {
    page(_rabbit);
    rig.transport.enqueueError(
      DownloadQueueRig.urlFor(_rabbitFile),
      const SocketException('no network'),
    );

    final outcome = await install(_rabbit);

    expect((outcome as AddonFailed).why, AddonFailure.download);
    expect(library.mods.listSync(), isEmpty);
    expect((await stored()).installed, isEmpty);
  });

  test(
    'a file that is already being downloaded is not fetched twice',
    () async {
      page(_rabbit);
      final body = rig.controlled(_rabbitFile);
      final file = GbFile.fromJson({
        '_idRow': _rabbitFile,
        '_sFile': 'v710.zip',
      })!;
      final other = container
          .read(downloadQueueProvider.notifier)
          .enqueue(
            file: file,
            subject: 'RabbitFX',
            intent: DownloadIntent.keepArchive,
          );

      final outcome = await installAddon(container, _rabbit);

      expect((outcome as AddonFailed).why, AddonFailure.alreadyDownloading);
      expect(
        container.read(downloadQueueProvider).single.seq,
        other.seq,
        reason: 'the other download goes on',
      );
      await container.read(downloadQueueProvider.notifier).cancel(other.seq);
      unawaited(body.close());
    },
  );

  group('the previous version', () {
    ModSnapshot saved(int minute) => ModSnapshot(
      modName: 'RabbitFX',
      modUid: 'u',
      id: 's$minute',
      takenAt: DateTime.utc(2026, 1, 1, 0, minute),
      sizeBytes: 1,
      directory: Directory('/nowhere'),
    );

    test('is the newest saved one with a lower file', () {
      final v1 = saved(1);
      final v2 = saved(2);
      final v3 = saved(3);

      expect(previousVersionOf(30, [(v2, 20), (v1, 10)]), v2);
      expect(
        previousVersionOf(20, [(v3, 30), (v2, 20), (v1, 10)]),
        v1,
        reason: 'going back again never goes forward',
      );
      expect(previousVersionOf(10, [(v3, 30), (v2, 20), (v1, 10)]), isNull);
    });

    test('can be one whose file is not known', () {
      final v1 = saved(1);
      final v2 = saved(2);
      expect(previousVersionOf(20, [(v1, null)]), v1);
      expect(previousVersionOf(20, [(v2, 10), (v1, null)]), v2);
      expect(previousVersionOf(20, [(v2, 20), (v1, null)]), v1);
    });

    test('of an unknown installed file is none', () {
      expect(previousVersionOf(null, [(saved(1), 10)]), isNull);
    });

    test('comes back with the settings as they are now', () async {
      await installRabbit(fileId: 10, version: '1');
      await updateRabbit(20, '2');
      await updateRabbit(30, '3');
      await choose(_rabbit, const AddonSettings(shaderCache: false));
      writeUserIni(['[Constants]', r'$\rabbitfx\censor = 1', '']);

      expect(await goBack(_rabbit), isA<AddonDone>());

      expect(library.read('RabbitFX', 'README.txt'), 'version 2');
      expect(library.originOf('RabbitFX')!.base!.fileId, 20);
      expect(library.has('RabbitFX', _cacheFile), isFalse);
      expect(
        library.read('RabbitFX', 'RabbitFX.ini'),
        contains(r'persist global $censor = 1'),
      );
      expect(isOn(_rabbit), isTrue);

      expect(await goBack(_rabbit), isA<AddonDone>());
      expect(library.read('RabbitFX', 'README.txt'), 'version 1');

      expect(await goBack(_rabbit), isA<AddonCancelled>());
      expect(library.read('RabbitFX', 'README.txt'), 'version 1');
    });

    test('of Censor Remover brings No Outlines along', () async {
      await installCensor();
      pageWith(_censor, 2000000);
      serveCensor(fileId: 2000000, version: '3.5');
      expect(await update(_censor), isA<AddonDone>());
      await choose(_censor, const AddonSettings(noOutlines: true));
      library.write('Censor Remover', 'no-outlines.ini', 'the current one');

      expect(await goBack(_censor), isA<AddonDone>());

      expect(
        library.read('Censor Remover', _shaderFile),
        'made up, version 3.4',
      );
      expect(
        library.read('Censor Remover', 'no-outlines.ini'),
        'the current one',
      );
    });

    test('of another shape comes back as it was saved', () async {
      await installRabbit(fileId: 10, version: '1');
      File(
        p.joinAll([library.modFolder('RabbitFX').path, 'DISABLED', _cacheFile]),
      ).deleteSync();
      await updateRabbit(20, '2');

      expect(await goBack(_rabbit), isA<AddonDone>());

      expect(library.read('RabbitFX', 'README.txt'), 'version 1');
    });

    test('whose settings can not be applied is taken back', () async {
      await installCensor();
      pageWith(_censor, 2000000);
      serveCensor(fileId: 2000000, version: '3.5');
      expect(await update(_censor), isA<AddonDone>());
      // On, with no file for it anywhere.
      await choose(_censor, const AddonSettings(noOutlines: true));
      final before = contents();
      final saved = library.snapshotsOf('Censor Remover');

      final outcome = await goBack(_censor);

      expect((outcome as AddonFailed).why, AddonFailure.write);
      expect(contents(), before);
      expect(library.snapshotsOf('Censor Remover'), saved);
      expect(isOn(_censor), isTrue);
    });
  });

  Future<DeleteOutcome?> uninstall(AddonId id) =>
      run(() => uninstallAddon(container, id));

  group('uninstalling', () {
    test('leaves nothing of it', () async {
      await installRabbit();
      await updateRabbit(2000000, '8.0');
      final uid = library.uidOf('RabbitFX')!;
      writeUserIni([
        '[Constants]',
        r'$\rabbitfx\censor = 1',
        r'$\some_mod\swap = 2',
        '',
      ]);

      expect((await uninstall(_rabbit))!.deleted, isTrue);

      expect(library.trash.names, ['RabbitFX']);
      expect(library.mods.listSync(), isEmpty);
      expect(linked('RabbitFX'), isFalse);
      expect(
        Directory(p.join(library.snapshots.rootPath, uid)).existsSync(),
        isFalse,
      );
      expect((await stored()).installed, isEmpty);
      expect(
        userIni().readAsStringSync(),
        ['[Constants]', r'$\some_mod\swap = 2', ''].join('\r\n'),
      );
      expect(container.read(modsProvider), isEmpty);
    });

    test(
      'while the game runs leaves its saved values to the next install',
      () async {
        await installRabbit();
        writeUserIni(['[Constants]', r'$\rabbitfx\censor = 1', '']);
        final before = userIni().readAsBytesSync();
        gameRuns = true;

        expect((await uninstall(_rabbit))!.deleted, isTrue);
        expect(userIni().readAsBytesSync(), before);

        gameRuns = false;
        await installRabbit();
        expect(userIni().readAsStringSync(), '[Constants]\r\n');
      },
    );

    test('that the trash refuses changes nothing', () async {
      await installRabbit();
      writeUserIni(['[Constants]', r'$\rabbitfx\censor = 1', '']);
      library.trash.answer = TrashResult.unavailable;

      final outcome = await uninstall(_rabbit);

      expect(outcome!.status, DeleteStatus.notTrashed);
      expect(library.has('RabbitFX', 'RabbitFX.ini'), isTrue);
      expect((await stored()).installed, contains(_rabbit));
      expect(userIni().readAsStringSync(), contains('rabbitfx'));
      expect(isOn(_rabbit), isTrue);

      final forGood = await run(
        () => uninstallAddon(container, _rabbit, forGood: true),
      );
      expect(forGood!.deleted, isTrue);
      expect(library.mods.listSync(), isEmpty);
      expect((await stored()).installed, isEmpty);
    });

    test('is not started while another job of it runs', () async {
      await installRabbit();
      container.read(addonWorkProvider.notifier).state = {
        _rabbit: (kind: AddonWorkKind.updating, progress: null),
      };

      expect(await uninstallAddon(container, _rabbit), isNull);

      expect(library.has('RabbitFX', 'RabbitFX.ini'), isTrue);
    });
  });

  for (final (id, chosen, files) in [
    (
      AddonId.hideUid,
      const AddonSettings(hides: {HideUidPart.corner}),
      (String version) => hideUidFiles(
        version: version,
        hides: r'$all & ~($profile | $ping | $photo | $photoName | $interknot | $ignoreGlobalDisable)',
      ),
    ),
    (
      AddonId.agentViewer,
      const AddonSettings(greenScreen: 0x0000FF, moveSpeed: 0.6),
      (String version) => agentViewerFiles(
        version: version,
        colour: (0, 0, 255),
        moveSpeed: '0.6',
      ),
    ),
    (
      AddonId.universalHideUi,
      const AddonSettings(),
      (String version) => universalHideUiFiles(version: version),
    ),
  ]) {
    group('${addonCatalog[id]!.name}:', () {
      final folder = addonCatalog[id]!.folderName;

      Future<void> installed() async {
        pageWith(id, addonFiles[id]!);
        serve(addonFiles[id]!, zipped(filesOf(id, version: '1')));
        final outcome = await install(id);
        expect((outcome as AddonDone).turnedOn, isA<AddonIsOn>());
      }

      Future<void> updated() async {
        pageWith(id, 2000000);
        serve(2000000, zipped(filesOf(id, version: '2')));
        expect(await update(id), isA<AddonDone>());
      }

      void expectFiles(Map<String, String> files) {
        for (final MapEntry(key: file, value: text) in files.entries) {
          expect(library.read(folder, file), text, reason: file);
        }
      }

      test('an install turns it on, with the files as they are', () async {
        await installRabbit();
        await installed();

        expect(isOn(id), isTrue);
        expect(isOn(_rabbit), isTrue);
        expectFiles(filesOf(id, version: '1'));
        final record = (await stored()).installed[id]!;
        expect(record.uid, library.uidOf(folder));
        expect(record.settings, const AddonSettings());
      });

      test('an update and a step back keep the settings', () async {
        await installed();
        await choose(id, chosen);

        await updated();
        expectFiles(files('2'));
        expect((await stored()).installed[id]!.settings, chosen);
        expect(isOn(id), isTrue);

        expect(await goBack(id), isA<AddonDone>());
        expectFiles(files('1'));
        expect((await stored()).installed[id]!.settings, chosen);
      });

      test('an uninstall forgets it', () async {
        await installed();

        expect((await uninstall(id))!.deleted, isTrue);

        expect(library.trash.names, [folder]);
        expect((await stored()).installed, isEmpty);
        expect(linked(folder), isFalse);
      });
    });
  }

  test(
    'the poses saved in Agent Viewer stay until it is uninstalled',
    () async {
      const saved = [
        '[Constants]',
        r'$\agentviewer\pos1x = 1.5',
        r'$\AgentViewer\rot1y = 2',
        r'$\some_mod\swap = 2',
        '',
      ];
      writeUserIni(saved);
      page(AddonId.agentViewer);
      serve(addonFiles[AddonId.agentViewer]!, zipped(agentViewerFiles()));
      expect(await install(AddonId.agentViewer), isA<AddonDone>());
      expect(userIni().readAsStringSync(), saved.join('\r\n'));

      expect((await uninstall(AddonId.agentViewer))!.deleted, isTrue);
      expect(
        userIni().readAsStringSync(),
        ['[Constants]', r'$\some_mod\swap = 2', ''].join('\r\n'),
      );
    },
  );

  group('a setting in Config.ini', () {
    const id = AddonId.hideUid;
    const settings = AddonSettings();

    Future<void> installed(AddonId id) async {
      pageWith(id, addonFiles[id]!);
      serve(addonFiles[id]!, zipped(filesOf(id)));
      expect(await install(id), isA<AddonDone>());
    }

    String config(AddonId id) =>
        library.read(addonCatalog[id]!.folderName, 'Config.ini')!;

    Future<AddonOutcome> hide(HideUidPart part) => setConfigSettings(
      container,
      id,
      (now) => now.copyWith(hides: {...now.hides, part}),
    );
    Future<AddonOutcome> show(HideUidPart part) => setConfigSettings(
      container,
      id,
      (now) => now.copyWith(hides: now.hides.difference({part})),
    );

    test('is written and recorded, also while the game runs', () async {
      await installed(id);
      await installed(AddonId.agentViewer);
      gameRuns = true;

      expect(await show(HideUidPart.corner), isA<AddonDone>());
      expect(
        config(id),
        hideUidFiles(hides: r'$all & ~($cornerUid | $photoName)')['Config.ini'],
      );
      expect(
        await setConfigSettings(
          container,
          AddonId.agentViewer,
          (now) => now.copyWith(greenScreen: 0x0000FF, moveSpeed: 0.3 * 3),
        ),
        isA<AddonDone>(),
      );
      expect(
        config(AddonId.agentViewer),
        agentViewerFiles(colour: (0, 0, 255), moveSpeed: '0.9')['Config.ini'],
      );

      expect(
        (await stored()).installed[id]!.settings.hides,
        settings.hides.difference({HideUidPart.corner}),
      );
      final viewer = (await stored()).installed[AddonId.agentViewer]!.settings;
      expect(viewer.greenScreen, 0x0000FF);
      expect(viewer.moveSpeed, closeTo(0.9, 1e-9));
      expect(viewer.turnSpeed, 1);
      expect(userIni().existsSync(), isFalse);
    });

    test('waits for the one before it, however that ends', () async {
      await installed(id);
      final outcomes = await Future.wait([
        show(HideUidPart.corner),
        setConfigSettings(container, id, (_) => throw StateError('made up')),
        hide(HideUidPart.photoName),
        show(HideUidPart.profile),
      ]);
      expect(outcomes[1], isA<AddonFailed>());
      expect([
        outcomes[0],
        outcomes[2],
        outcomes[3],
      ], everyElement(isA<AddonDone>()));
      expect(
        (await stored()).installed[id]!.settings.hides,
        HideUidPart.values.toSet().difference({
          HideUidPart.corner,
          HideUidPart.profile,
        }),
      );
      expect(config(id), contains(r'= $all & ~($profile | $cornerUid)'));
    });

    test('starts from what the file has, not from the record', () async {
      await installed(id);
      final file = File(
        p.join(
          library.modFolder(addonCatalog[id]!.folderName).path,
          'Config.ini',
        ),
      )..writeAsStringSync(hideUidFiles(hides: r'$ping')['Config.ini']!);

      expect(await hide(HideUidPart.photo), isA<AddonDone>());
      const hides = {HideUidPart.network, HideUidPart.photo};
      expect(
        file.readAsStringSync(),
        endsWith(
          r'= $all & ~($profile | $cornerUid | $photoName | $interknot | $ignoreGlobalDisable)',
        ),
      );
      expect((await stored()).installed[id]!.settings.hides, hides);
    });

    test('does not scan the library, and shows what changed', () async {
      await installed(id);
      final scans = container.read(libraryScansProvider);
      final libraryReads = <Object?>[];
      container.listen(libraryProvider, (_, now) => libraryReads.add(now));
      final shown = container.listen(addonSettingsProvider(id), (_, _) {});
      await container.read(addonSettingsProvider(id).future);

      await show(HideUidPart.corner);
      expect(
        shown.read().value!.settings.hides,
        isNot(contains(HideUidPart.corner)),
      );
      await pumpEventQueue();
      expect(container.read(libraryScansProvider), scans);
      expect(libraryReads, isEmpty);
    });

    for (final (what, blocked) in [
      ('file', () => p.join(library.mods.path, 'HideUID', 'Config.ini')),
      ('record', () => p.join(library.root.path, 'addons.json')),
    ]) {
      test('is changed nowhere when the $what can not be written', () async {
        await installed(id);
        final before = config(id);
        final inTheWay = Directory('${blocked()}.tmp')..createSync();

        expect(await show(HideUidPart.corner), isA<AddonFailed>());
        expect(config(id), before);
        expect((await stored()).installed[id]!.settings, settings);

        inTheWay.deleteSync();
        expect(await show(HideUidPart.corner), isA<AddonDone>());
      });
    }

    test('is not changed while another job of the addon runs', () async {
      await installed(id);
      final before = config(id);
      container.read(addonWorkProvider.notifier).state = {
        id: (kind: AddonWorkKind.updating, progress: null),
      };
      expect(await show(HideUidPart.corner), isA<AddonCancelled>());
      expect(config(id), before);
    });
  });

  group('an update', () {
    ModInfo installed({int? fileId, String? md5}) => ModInfo(
      id: 'RabbitFX',
      name: 'RabbitFX',
      characterId: 'unknown',
      isActive: true,
      origin: ModOrigin(
        provenance: OriginProvenance.downloaded,
        downloads: [
          ModDownload(modId: 531649, fileId: fileId, archiveMd5: md5),
        ],
      ),
    );
    final picked = GbFile.fromJson({
      '_idRow': 20,
      '_sFile': 'v2.zip',
      '_sMd5Checksum': 'ABC',
    })!;

    test('is another file with other contents', () {
      expect(addonHasUpdate(installed(fileId: 10, md5: 'def'), picked), isTrue);
      expect(addonHasUpdate(installed(fileId: 10), picked), isTrue);
      expect(addonHasUpdate(installed(fileId: 20), picked), isFalse);
      expect(
        addonHasUpdate(installed(fileId: 10, md5: 'abc'), picked),
        isFalse,
      );
    });

    test('is there for an unknown installed file, and never without one', () {
      expect(addonHasUpdate(installed(), picked), isTrue);
      expect(addonHasUpdate(installed(fileId: 10), null), isFalse);
    });
  });

  group('the pages', () {
    test('are read for every addon, and one can fail alone', () async {
      for (final id in AddonId.values) {
        if (id != _censor) page(id);
      }
      http.enqueueError(
        GameBananaEndpoints(gameId: AppConstants.gameBananaGameId)
            .modProfile(527935),
        const SocketException('no network'),
      );
      expect(container.read(addonPagesProvider).checkedAt, isNull);

      await container.read(addonPagesProvider.notifier).refresh();

      final state = container.read(addonPagesProvider);
      for (final MapEntry(key: id, value: spec) in addonCatalog.entries) {
        if (id == _censor) continue;
        expect(state.of(id).page!.idRow, spec.modId);
        expect(state.of(id).error, isNull);
      }
      expect(state.of(_censor).page, isNull);
      expect(state.of(_censor).error, isNotNull);
      expect(state.checkedAt, isNotNull);
    });

    test(
      'are asked for again only when forced, and a failure keeps the page',
      () async {
        AddonId.values.forEach(page);
        final pages = container.read(addonPagesProvider.notifier);
        await pages.refresh();
        await pages.refresh();
        expect(http.callCount, 5);

        for (final id in AddonId.values) {
          if (id != _censor) page(id);
        }
        http.enqueueError(
          GameBananaEndpoints(gameId: AppConstants.gameBananaGameId)
              .modProfile(527935),
          const SocketException('no network'),
        );
        await pages.refresh(force: true);

        expect(http.callCount, 10);
        final censor = container.read(addonPagesProvider).of(_censor);
        expect(censor.page, isNotNull);
        expect(censor.error, isNotNull);
      },
    );
  });

  test(
    'the other addon clashes while it is on, also during its write',
    () async {
      await installRabbit();
      expect(
        [for (final mod in await addonClash(container, _censor)) mod.id],
        ['RabbitFX'],
      );
      expect(await addonClash(container, _rabbit), isEmpty);

      final during = <List<String>>[];
      container = newContainer(
        snapshots: _HookedSnapshots(library.snapshots.rootPath, () async {
          await container.read(libraryProvider.notifier).rescan();
          during.add([
            for (final mod in await addonClash(container, _censor)) mod.id,
          ]);
        }),
      );
      pageWith(_rabbit, 2000000);
      serveRabbit(fileId: 2000000, version: '8.0');
      expect(await update(_rabbit), isA<AddonDone>());

      expect(during, [
        ['RabbitFX'],
      ]);
    },
  );
}
