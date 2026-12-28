import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/services/addons/reshade/launcher_config.dart';
import 'package:zenith/services/addons/reshade/reshade_fetch.dart';
import 'package:zenith/services/addons/reshade/reshade_files.dart';
import 'package:zenith/services/addons/reshade/reshade_store.dart';
import 'package:zenith/services/shader_fixes/zzmi_layout.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/read_listened.dart';
import 'package:zenith/utils/state_providers.dart';

import 'addon_archives.dart';
import 'download_queue_rig.dart';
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
      written: () => file(reShadeLibrary).deleteSync(),
    );
  }

  final TempLibrary library;
  final DownloadQueueRig downloads = DownloadQueueRig();

  late final String launcher;
  late final String game;
  late final String prefix;
  late final ReShadeStore _scannedStore;

  String get zzmi => p.join(launcher, 'ZZMI');
  String get folder => p.join(zzmi, 'ReShade');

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
      ...overrides,
    ]);
    addTearDown(made.dispose);
    made.read(zzmiPathProvider.notifier).state = zzmi;
    made.read(winePrefixProvider.notifier).state = prefix;
    return made;
  }

  /// Has [reShadeLibrary] deleted right after a job placed and recorded it, as a virus scanner does.
  Override scanned() => reShadeStoreProvider.overrideWithValue(_scannedStore);

  static final _installer = Uri.parse('https://reshade.test/setup.exe');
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

  /// Answers one request for each of the three downloads.
  /// [version] is only in the texts of the filters.
  void serve({String version = 'new'}) {
    void answer(Uri url, List<int> body) =>
        downloads.transport.enqueue(url, body: body, chunkSize: 4096);
    answer(_installer, installer);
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
  Future<void> place({
    bool on = true,
    String signature = 'signed by the launcher',
    String version = reShadeVersion,
  }) async {
    for (final (path, text) in [
      (reShadeLibrary, 'crosire, new'),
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
