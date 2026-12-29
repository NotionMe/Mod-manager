import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/core/constants.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/services/addons/addon_store.dart';
import 'package:zenith/services/addons/reshade/reshade_store.dart';
import 'package:zenith/services/api_service.dart';
import 'package:zenith/services/backup/snapshot_service.dart';
import 'package:zenith/services/config_service.dart';
import 'package:zenith/services/mod_manager_service.dart';
import 'package:zenith/services/platform_service.dart';
import 'package:zenith/services/shader_fixes/shader_fixes_service.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/state_providers.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// **A whole library in a temp directory**, with the app's globals pointed at it.
///
/// What this exists for: the flows worth testing are the ones that *write* —
/// take a patch out, apply an update, rename a mod — and every one of them
/// reaches `ApiService`, which is static and builds a `ConfigService` over the
/// developer's real `<appData>/config.json` on first use. A widget test of one
/// of those dialogs would repoint the developer's library and rewrite their
/// active-mod list, so those dialogs were tested only as far down as the pure
/// planner, never as the thing the user presses.
///
/// **Everything here is the real service, over a directory this owns.** There is
/// no fake filesystem and no stubbed config, deliberately: what these flows do
/// is copy, delete and restore files, so a fake would replace the only part
/// worth trusting with an assertion that the fake was called. The substitution
/// is *where* the writes land, never *whether* they happen — which means a test
/// asserts against the bytes on disk, the same way the user finds out.
///
/// Four globals get redirected, and between them they cover the app's writes:
///
/// | Global | Redirected to |
/// |---|---|
/// | `ApiService`'s config + mod manager | [config] over `<root>/config.json` |
/// | `modManagerServiceProvider` | the same [service] instance |
/// | `snapshotServiceProvider` | [snapshots], rooted at `<root>/backups` |
/// | `addonStoreProvider` | [addons], over `<root>/addons.json` |
/// | `reShadeStoreProvider` | [reShade], over `<root>/reshade.json` |
///
/// ## Its own file helpers are synchronous, and that is not a style choice
///
/// A `testWidgets` body runs inside a **fake async** zone, which never turns the
/// real event loop — so `await File(...).writeAsString(...)` in a test body does
/// not complete, and the test hangs with no failure and no output. Only
/// [WidgetTester.runAsync] turns it.
///
/// So every helper here is `…Sync`, which works in either zone, and the two
/// places a test has to reach real production async code — the patch store and
/// the metadata repository — say so on the method. The flow under test is
/// reached with `tapWithIo`, which presses the button inside a `runAsync`.
///
/// Tear-down is registered by [create], so a test needs no `tearDown` of its
/// own. That is not a convenience: `ApiService`'s fields are static, so a
/// library left installed leaks into the next test in the same file, which then
/// writes into a deleted directory and fails somewhere else entirely.
class TempLibrary {
  TempLibrary._({
    required this.root,
    required this.mods,
    required this.saveMods,
    required this.config,
    required this.service,
    required this.snapshots,
    required this.addons,
    required this.reShade,
    required this.trash,
  });

  /// The temp directory holding everything below. Deleted on tear-down.
  final Directory root;

  /// `<root>/library` — the library. A mod is a folder directly inside it. Not
  /// `mods`: on a case-insensitive disk that is the links folder.
  final Directory mods;

  /// `<root>/Mods` — where activation puts its links. [root] is the ZZMI folder.
  final Directory saveMods;

  final ConfigService config;
  final ModManagerService service;
  final SnapshotService snapshots;

  /// Which mods are addons. Made with the library and not by a widget test's body: a store made under the fake clock never answers.
  final AddonStore addons;

  /// Where Zenith installed ReShade. Made with the library for the same reason.
  final ReShadeStore reShade;

  /// The trash this library's service sends folders to: `<root>/trash`, standing in for the system's, which a test
  /// must never reach.
  final FakeTrash trash;

  /// Builds the library, installs it, and registers its tear-down.
  ///
  /// Call it from `setUp`, which runs outside the fake-async zone, or from
  /// inside a [WidgetTester.runAsync]. [platform] makes the links the way another platform does. [renameFolder] and
  /// [freeSpace] stand in for the service's folder rename and free-space probe, and [shaderFixes] for its shader
  /// service, which is otherwise a real one recording under the root.
  static Future<TempLibrary> create({
    String prefix = 'zzz_library_',
    PlatformService? platform,
    Future<void> Function(String from, String to)? renameFolder,
    Future<int?> Function(String path)? freeSpace,
    ShaderFixesService? shaderFixes,
  }) async {
    final root = Directory.systemTemp.createTempSync(prefix);
    final mods = Directory(p.join(root.path, 'library'))..createSync();
    final saveMods = Directory(p.join(root.path, 'Mods'))..createSync();

    SharedPreferences.setMockInitialValues({});
    final config = ConfigService(
      await SharedPreferences.getInstance(),
      configFile: File(p.join(root.path, 'config.json')),
    );
    await config.setPaths(mods.path, root.path);

    // One store for the service and the tests: a delete removes a mod's saved versions, and the service's default
    // store is the developer's real `<appData>/backups`.
    final snapshots = SnapshotService(rootPath: p.join(root.path, 'backups'));
    final trash = FakeTrash(p.join(root.path, 'trash'));
    final library = TempLibrary._(
      root: root,
      mods: mods,
      saveMods: saveMods,
      config: config,
      service: ModManagerService(
        config,
        shaderFixes: shaderFixes ?? ShaderFixesService(recordPath: p.join(root.path, 'shader_fixes.json')),
        snapshots: snapshots,
        moveToTrash: trash.move,
        renameFolder: renameFolder,
        freeSpace: freeSpace,
        platform: platform,
      ),
      snapshots: snapshots,
      addons: AddonStore(path: p.join(root.path, 'addons.json')),
      reShade: ReShadeStore(path: p.join(root.path, 'reshade.json')),
      trash: trash,
    );

    ApiService.useLibraryForTests(config, service: library.service);
    addTearDown(() {
      ApiService.resetForTests();
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    return library;
  }

  /// The overrides a widget test mounts, for the dependencies read through
  /// `ref` rather than through the static facade. The game and the XXMI Launcher are never running,
  /// so a test doesn't scan this machine's processes, and raises no F10 note when the developer happens to be playing.
  List<Override> get overrides => [
        modManagerServiceProvider.overrideWith((ref) async => service),
        snapshotServiceProvider.overrideWithValue(snapshots),
        addonStoreProvider.overrideWithValue(addons),
        reShadeStoreProvider.overrideWithValue(reShade),
        isGameRunningProvider.overrideWithValue(() async => false),
        isLauncherRunningProvider.overrideWithValue(() async => false),
      ];

  Directory modFolder(String modName) => Directory(p.join(mods.path, modName));

  /// A mod folder, created empty.
  Directory createMod(String modName) =>
      modFolder(modName)..createSync(recursive: true);

  /// Writes a file inside a mod, creating the folders above it.
  ///
  /// [relative] is `/`-separated in the spelling it should have on disk, which
  /// is the spelling a registry records and the one a removal deletes through.
  void write(String modName, String relative, String contents) {
    final file = _file(modName, relative);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(contents);
  }

  /// What is at [relative] inside a mod, or null when nothing is.
  String? read(String modName, String relative) {
    final file = _file(modName, relative);
    return file.existsSync() ? file.readAsStringSync() : null;
  }

  bool has(String modName, String relative) => _file(modName, relative).existsSync();

  /// Removes a mod's whole folder, for the case where the files a record names
  /// are no longer there.
  void deleteMod(String modName) {
    final folder = modFolder(modName);
    if (folder.existsSync()) folder.deleteSync(recursive: true);
  }

  /// Writes a mod's origin block **through the real repository**, so the sidecar
  /// on disk is the one the flow under test will read and rewrite.
  ///
  /// Async production code: call it inside a [WidgetTester.runAsync] from a
  /// widget test.
  Future<void> writeOrigin(String modName, ModOrigin origin) async {
    final written = await service.updateModOrigin(modName, (_) => origin);
    expect(written.ok, isTrue, reason: 'the origin fixture did not reach $modName');
  }

  /// The origin block **as it is on disk now** — what a write is asserted
  /// against, rather than the in-memory value the caller passed in.
  ModOrigin? originOf(String modName) {
    final file = File(p.join(
      modFolder(modName).path,
      AppConstants.modMetadataDirName,
      AppConstants.modMetadataFileName,
    ));
    if (!file.existsSync()) return null;
    final json = jsonDecode(file.readAsStringSync());
    if (json is! Map<String, Object?>) return null;
    return ModOrigin.fromJson(json['origin']);
  }

  /// Which snapshots exist for a mod — the folder names, which is all "is there
  /// a way back?" needs.
  ///
  /// Resolved through the mod's **uid**, read off its sidecar, because that is
  /// how the store is keyed. A mod with no uid has never had a snapshot taken,
  /// so the empty answer is the true one rather than a lookup miss.
  List<String> snapshotsOf(String modName) {
    final uid = uidOf(modName);
    if (uid == null) return const [];
    final dir = Directory(p.join(snapshots.rootPath, uid));
    if (!dir.existsSync()) return const [];
    return [
      for (final entity in dir.listSync().whereType<Directory>())
        p.basename(entity.path),
    ]..sort();
  }

  /// The mod's identity as it stands on disk, or null if nothing has needed one.
  String? uidOf(String modName) {
    final file = File(p.join(
      modFolder(modName).path,
      AppConstants.modMetadataDirName,
      AppConstants.modMetadataFileName,
    ));
    if (!file.existsSync()) return null;
    final json = jsonDecode(file.readAsStringSync());
    return json is Map<String, Object?> ? json['uid'] as String? : null;
  }

  File _file(String modName, String relative) =>
      File(p.joinAll([modFolder(modName).path, ...relative.split('/')]));
}

/// A stand-in for the system trash: a folder "trashed" is renamed into [root], and the calls are recorded.
class FakeTrash {
  FakeTrash(this.root);

  final String root;

  /// What the next [move] answers. Anything but [TrashResult.trashed] leaves the folder where it was.
  TrashResult answer = TrashResult.trashed;

  /// The paths asked about, in order.
  final calls = <String>[];

  /// The names of the folders in the trash.
  List<String> get names {
    final dir = Directory(root);
    if (!dir.existsSync()) return const [];
    return [for (final entity in dir.listSync()) p.basename(entity.path)]..sort();
  }

  /// Does its file work synchronously, so it also finishes in a test's fake-async zone.
  Future<TrashResult> move(String folder) async {
    calls.add(folder);
    if (answer != TrashResult.trashed) return answer;
    Directory(root).createSync(recursive: true);
    Directory(folder).renameSync(p.join(root, p.basename(folder)));
    return TrashResult.trashed;
  }
}
