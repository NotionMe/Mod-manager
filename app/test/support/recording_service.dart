import 'dart:async';

import 'package:flutter_riverpod/misc.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/services/api_service.dart';
import 'package:zenith/services/mod_manager_service.dart';
import 'package:zenith/services/origin_write.dart';
import 'package:zenith/services/shader_fixes/shader_fixes_service.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/state_providers.dart';
import 'package:path/path.dart' as p;

import 'temp_library.dart';

/// [TempLibrary]'s real service over the same folders, which also records whose keys were dropped and can hold a
/// mod being turned on or refuse origin writes.
///
/// Mount it with [overrides] after [install]: the flows reach it through `modManagerServiceProvider`, and a switch
/// press through `ApiService`.
class RecordingService extends ModManagerService {
  /// [freeSpace] answers the free-space query a write asks before it copies, in place of the disk's.
  RecordingService(this.temp, {super.freeSpace})
      : super(
          temp.config,
          shaderFixes: ShaderFixesService(recordPath: p.join(temp.root.path, 'shader_fixes.json')),
          snapshots: temp.snapshots,
        );

  final TempLibrary temp;

  /// Every mod whose cached keys were dropped, in order.
  final List<String> keysDropped = [];

  /// While set, turning a mod on waits for it.
  Completer<void>? holdActivation;

  /// Whether turning a mod off fails with its link left in place, as a link the disk won't let go of does.
  bool refuseDeactivation = false;

  /// Whether a write to a mod's origin answers [OriginWriteResult.writeFailed], as the service does when the sidecar
  /// cannot be written, a read-only disk's included.
  bool failOriginWrites = false;

  /// While set, a write to a mod's origin throws it: an error nothing expects, which stops a write after its files.
  Object? originWriteError;

  /// While set, a write to a mod's origin waits for it.
  Completer<void>? holdOriginWrites;

  /// While set, the first read of `modManagerServiceProvider` in a container waits for it.
  Completer<void>? holdLookup;

  /// While set, the next read of a mod's origin waits for it, and the reads after that one do not.
  Completer<void>? holdNextOriginRead;

  /// Puts this in `ApiService` in place of the library's own service.
  void install() => ApiService.useLibraryForTests(temp.config, service: this);

  List<Override> get overrides => [
        modManagerServiceProvider.overrideWith((ref) async {
          await holdLookup?.future;
          return this;
        }),
        snapshotServiceProvider.overrideWithValue(temp.snapshots),
        addonStoreProvider.overrideWithValue(temp.addons),
      ];

  @override
  void invalidateKeybinds(String modId) {
    keysDropped.add(modId);
    super.invalidateKeybinds(modId);
  }

  @override
  Future<bool> activateMod(String modName) async {
    await holdActivation?.future;
    return super.activateMod(modName);
  }

  @override
  Future<bool> deactivateMod(String modName) async => refuseDeactivation ? false : super.deactivateMod(modName);

  @override
  Future<ModOrigin?> readModOrigin(String modName) async {
    final hold = holdNextOriginRead;
    holdNextOriginRead = null;
    await hold?.future;
    return super.readModOrigin(modName);
  }

  @override
  Future<OriginWriteResult> updateModOrigin(String modName, ModOrigin? Function(ModOrigin? current) update) async {
    if (originWriteError case final error?) throw error;
    if (failOriginWrites) return OriginWriteResult.writeFailed;
    await holdOriginWrites?.future;
    return super.updateModOrigin(modName, update);
  }
}
