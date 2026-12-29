import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/core/constants.dart';
import 'package:zenith/models/addon.dart';
import 'package:zenith/models/gamebanana/gb_page.dart' show parseObject;
import 'package:zenith/services/addons/addon_catalog.dart';
import 'package:zenith/services/addons/reshade/launcher_config.dart';
import 'package:zenith/services/addons/reshade/reshade_fetch.dart';
import 'package:zenith/services/addons/reshade/reshade_files.dart';
import 'package:zenith/services/addons/reshade/reshade_store.dart';
import 'package:zenith/services/addons/reshade/ui_list.dart';
import 'package:zenith/services/gamebanana/gamebanana_client.dart';
import 'package:zenith/services/gamebanana/gamebanana_endpoints.dart';
import 'package:zenith/services/shader_fixes/zzmi_layout.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/read_listened.dart';
import 'package:zenith/utils/state_providers.dart';

import 'addon_archives.dart';
import 'download_queue_rig.dart';
import 'fake_http_transport.dart';
import 'fixtures.dart';
import 'launcher_settings.dart';
import 'temp_library.dart';

/// `reshade.json` at [path], with [written] called after each write, for what happens on the disk right then.
class WatchedReShadeStore extends ReShadeStore {
  WatchedReShadeStore({required String path, required this.written})
    : super(path: path);

  final void Function() written;

  @override
  Future<bool> write(ReShadeRecords records) async {
    final done = await super.write(records);
    written();
    return done;
  }
}

/// An XXMI Launcher with its ZZMI and the game in a temp folder, and made-up downloads with the names of the real ones.
class ReShadeRig {
  ReShadeRig._(this.library) {
    final root = library.root.resolveSymbolicLinksSync();
    launcher = p.join(root, 'XXMI');
    game = p.join(root, 'ZenlessZoneZero Game');
    prefix = p.join(root, 'prefix');
    // Made here, since a store made in a widget test's own zone never finishes a write.
    _scannedStore = WatchedReShadeStore(
      path: library.reShade.path,
      written: () {
        final taken = file(scannerLooksAt);
        if (taken.existsSync() &&
            taken.readAsStringSync().contains(scannerTakes)) {
          taken.deleteSync();
        }
      },
    );
  }

  final TempLibrary library;
  final DownloadQueueRig downloads = DownloadQueueRig();
  final FakeHttpTransport http = FakeHttpTransport();

  late final String launcher;
  late final String game;
  late final String prefix;
  late final ReShadeStore _scannedStore;

  String get zzmi => p.join(launcher, 'ZZMI');
  String get folder => p.join(zzmi, 'ReShade');

  /// The file in ReShade's folder that the virus scanner of [scanned] takes, when it has [scannerTakes] in it.
  String scannerLooksAt = reShadeLibrary;
  String scannerTakes = '';

  bool gameRuns = false;

  /// What a look for the launcher answers. It can also throw.
  bool Function() launcherRuns = () => false;

  /// Call it from `setUp`, which runs outside the fake-async zone.
  static Future<ReShadeRig> create() async {
    final rig = ReShadeRig._(await TempLibrary.create(prefix: 'zenith_rs_'));
    addTearDown(rig.downloads.dispose);
    Directory(rig.game).createSync();
    Directory(p.join(rig.prefix, 'drive_c')).createSync(recursive: true);
    Directory(p.join(rig.prefix, 'dosdevices')).createSync();
    Link(p.join(rig.prefix, 'dosdevices', 'z:')).createSync('/');
    rig.writeSettings();
    return rig;
  }

  /// The launcher's settings file, written anew.
  void writeSettings({
    LauncherLibraries libraries = untouchedLibraries,
    String version = '2.5.0',
  }) => writeLauncher(
    launcher,
    launcherSettings(
      version: version,
      gameFolder: 'Z:${game.replaceAll('/', r'\')}',
      libraries: libraries,
    ),
  );

  String get settings => launcherSettingsIn(launcher).readAsStringSync();

  Future<LauncherLibraries> libraries() async => (await LauncherConfig.of(
    zzmi,
    launchTarget: xxmiLauncherIn(launcher),
    winePrefix: '',
    throughWine: true,
  ))!.libraries;

  ProviderContainer container([List<Override> overrides = const []]) {
    final made = downloads.container([
      ...library.overrides,
      isGameRunningProvider.overrideWithValue(() async => gameRuns),
      isLauncherRunningProvider.overrideWithValue(() async => launcherRuns()),
      reShadeSourcesProvider.overrideWithValue(sources),
      gameBananaClientProvider.overrideWithValue(
        GameBananaClient(transport: http, maxRetries: 0),
      ),
      ...overrides,
    ]);
    addTearDown(made.dispose);
    made.read(zzmiPathProvider.notifier).state = zzmi;
    made.read(winePrefixProvider.notifier).state = prefix;
    return made;
  }

  /// Has [scannerLooksAt] deleted right after a job placed and recorded it, as a virus scanner does.
  Override scanned() => reShadeStoreProvider.overrideWithValue(_scannedStore);

  static final _installer = Uri.parse('https://reshade.test/setup.exe');
  static final _addonInstaller = Uri.parse('https://reshade.test/addon.exe');
  static final _rest = Uri.parse('https://github.test/rest');
  static final _slim = Uri.parse('https://github.test/slim');
  static final _sweetFx = Uri.parse('https://github.test/sweetfx');

  /// What the installer has to be. Changed for a download that isn't it.
  String? sha256Of;

  ReShadeSources get sources => (
    library: ReShadeSource(
      _installer,
      saveAs: 'zenith-reshade.7z',
      bytes: 100,
      sha256: sha256Of ?? '${sha256.convert(installer)}',
    ),
    addonLibrary: ReShadeSource(
      _addonInstaller,
      saveAs: 'zenith-reshade-addon.7z',
      bytes: 100,
      sha256: '${sha256.convert(addonInstaller)}',
    ),
    rest: ReShadeSource(
      _rest,
      saveAs: 'zenith-rest.zip',
      bytes: 100,
      sha256: '${sha256.convert(rest)}',
    ),
    filters: [
      ReShadeSource(_slim, saveAs: 'zenith-slim.zip', bytes: 100),
      ReShadeSource(_sweetFx, saveAs: 'zenith-sweetfx.zip', bytes: 100),
    ],
  );

  /// A zip, which 7-Zip opens whatever its ending. The real one is a program that it opens too.
  /// Made once, since a zip has the time in it and its checksum has to stay.
  late final List<int> installer = _zipped({
    'ReShade32.dll': 'the 32-bit one',
    'ReShade64.dll': 'crosire, new',
    'ReShade64.json': '{}',
  });

  late final List<int> addonInstaller = _zipped({
    'ReShade32.dll': 'the 32-bit one',
    'ReShade64.dll': addonBuild,
    'ReShade64.json': '{}',
  });

  /// Has REST missing from its unpacked download, in every [container] made after this.
  void takeRestFromDownload() => rest = _restZip(whole: false);

  late List<int> rest = _restZip();

  /// Laid out as the real one: its files are beside two folders.
  List<int> _restZip({bool whole = true}) => _zipped({
    'README.md': 'not needed',
    'ReshadeEffectShaderToggler.addon32': 'the 32-bit one',
    if (whole) 'ReshadeEffectShaderToggler.addon64': 'REST',
    'Shaders/REST_FLIP.fx': 'FLIP',
    'Shaders/REST_NOOP.fx': 'NOOP',
    'docs/faq.md': 'not needed',
  });

  /// `ReShade64.asi` once the filters are kept off the UI.
  static const addonBuild = 'crosire, the add-on build';

  /// What is only in ReShade's folder while they are.
  static const uiFiles = [
    'ReshadeEffectShaderToggler.addon64',
    'ReshadeEffectShaderToggler.ini',
    'reshade-shaders/Shaders/REST_FLIP.fx',
    'reshade-shaders/Shaders/REST_NOOP.fx',
  ];

  /// The file of the UI list on the captured page.
  static const listFile = 1617403;

  static final listPage = GameBananaEndpoints(
    gameId: AppConstants.gameBananaGameId,
  ).modProfile(addonPageId(AddonId.reShade));

  /// Answers one request for the page of the UI list, with [fileId] and [fileName] as its file.
  void serveListPage({
    int fileId = listFile,
    String fileName = 'uifix11_ddfaa.rar',
  }) {
    final json = parseObject(
      loadGbFixture('addon_page_${addonPageId(AddonId.reShade)}'),
    );
    (json['_aFiles'] as List).cast<Map<String, dynamic>>().singleWhere(
        (file) => file['_idRow'] == listFile,
      )
      ..['_idRow'] = fileId
      ..['_sFile'] = fileName
      ..['_sDownloadUrl'] = '${DownloadQueueRig.urlFor(fileId)}';
    http.enqueue(listPage, body: jsonEncode(json));
  }

  /// [serveListPage], and one request for the file on it, whose list has [shaders]. Null gives it another shape.
  void serveList({
    int fileId = listFile,
    List<int>? shaders = const [1611853475, 2777595903],
  }) {
    serveListPage(fileId: fileId, fileName: 'uifix11_ddfaa.zip');
    downloads.transport.enqueue(
      DownloadQueueRig.urlFor(fileId),
      body: listArchive(shaders),
      chunkSize: 4096,
    );
  }

  List<int> listArchive([
    List<int>? shaders = const [1611853475, 2777595903],
  ]) => _zipped({
    'ReshadeEffectShaderToggler.addon64': 'an older REST',
    'ReshadeEffectShaderToggler.ini': shaders == null
        ? '[Shaders]\r\nHash=1\r\n'
        : restIni(shaders),
  });

  /// Answers one request for each of the downloads: three, and REST with [keepUi].
  /// [version] is only in the texts of the filters.
  void serve({String version = 'new', bool keepUi = false}) {
    void answer(Uri url, List<int> body) =>
        downloads.transport.enqueue(url, body: body, chunkSize: 4096);
    if (keepUi) {
      answer(_addonInstaller, addonInstaller);
      answer(_rest, rest);
    } else {
      answer(_installer, installer);
    }
    answer(
      _slim,
      _zipped({
        'README.md': 'not a filter',
        'Shaders/LUT.fx': 'LUT, $version',
        'Shaders/ReShade.fxh': 'ReShade.fxh, $version',
        'Textures/lut.png': 'lut.png, $version',
      }, inside: 'reshade-shaders-fd00221'),
    );
    answer(
      _sweetFx,
      _zipped({
        'LICENSE': 'not a filter',
        'Shaders/SweetFX/CAS.fx': 'CAS, $version',
        'Shaders/SweetFX/Template.fx': 'not a filter either',
        'Textures/SweetFX/Layer.png': 'Layer.png, $version',
      }, inside: 'SweetFX-93ddf39'),
    );
  }

  List<int> _zipped(Map<String, String> files, {String? inside}) {
    final zip = writeAddonZip(
      p.join(library.root.path, 'made.zip'),
      files,
      inside: inside,
    );
    final bytes = zip.readAsBytesSync();
    zip.deleteSync();
    return bytes;
  }

  /// Puts ReShade in place as an install by the Zenith of [version] left it, and in the launcher with [list].
  /// With [uiKept] it keeps filters off the UI, by the list that is on the captured page.
  Future<void> place({
    bool on = true,
    String signature = 'signed by the launcher',
    String version = reShadeVersion,
    bool uiKept = false,
  }) async {
    for (final (path, text) in [
      (reShadeLibrary, uiKept ? addonBuild : 'crosire, new'),
      if (uiKept)
        for (final path in uiFiles) (path, 'placed by Zenith'),
      (reShadeIni, '[INPUT]\r\nKeyOverlay=122,0,0,0\r\n'),
      (p.join('Presets', 'Mine.ini'), 'Techniques=CAS@CAS.fx'),
    ]) {
      file(path)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(text);
    }
    list(on: on, signature: signature);
    await library.reShade.write({
      await reShadeRecordKey(zzmi): ReShadeRecord(
        version: version,
        original: untouchedLibraries,
        ui: uiKept
            ? (list: (file: listFile, shaders: [1, 2]), files: uiFiles)
            : null,
      ),
    });
  }

  /// Has the launcher list ReShade. With an empty [signature] it still has to ask about that.
  void list({bool on = true, String signature = 'signed by the launcher'}) {
    final listed = withReShade(
      untouchedLibraries,
      importerFolder: 'ZZMI/',
      throughWine: true,
    );
    writeSettings(
      libraries: LauncherLibraries(
        list: listed.list,
        signature: signature,
        enabled: on,
        mode: on ? listed.mode : untouchedLibraries.mode,
      ),
    );
  }

  /// Every file in `ZZMI/ReShade`, by its path in there.
  Map<String, String> files() => filesIn(folder);

  static Map<String, String> filesIn(String folder) => {
    if (Directory(folder).existsSync())
      for (final entity in Directory(folder).listSync(recursive: true))
        if (entity is File)
          p.relative(entity.path, from: folder): latin1.decode(
            entity.readAsBytesSync(),
          ),
  };

  File file(String relative) => File(p.join(folder, relative));

  Future<ReShadeRecord?> record() async =>
      (await library.reShade.read())!.values.singleOrNull;

  Future<ReShadeState> state(ProviderContainer container) =>
      readListened(container, reShadeProvider.future);
}
