import 'dart:io';

import 'package:zenith/services/backup/snapshot_service.dart';

/// Breaks every write that adds or removes a file once its snapshot is taken, by closing the mod's folder, and can't put
/// the old files back while [locked]. Linux only.
class BreakingSnapshots extends SnapshotService {
  BreakingSnapshots(String rootPath) : super(rootPath: rootPath);

  bool locked = true;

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
    Process.runSync('chmod', ['500', modFolder.path]);
    return attempt;
  }

  @override
  Future<Object?> putBack(ModSnapshot snapshot, Directory modFolder) async {
    Process.runSync('chmod', ['700', modFolder.path]);
    return locked
        ? const FileSystemException('locked', '', OSError('Permission denied', 13))
        : super.putBack(snapshot, modFolder);
  }
}
