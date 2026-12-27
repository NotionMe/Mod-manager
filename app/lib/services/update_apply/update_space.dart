/// The Update N footer's space warning (`docs/update-runs.md` §10): whether a snapshot of each picked folder and the archives that wait at once may be more than is free.
///
/// It warns and refuses nothing. What a run needs is not known before the unpack, where the real checks refuse.
library;

import 'dart:isolate';
import 'dart:math' show max, min;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../utils/directory_size.dart';
import '../../utils/path_helper.dart';
import '../../utils/state_providers.dart' show modsPathProvider;
import '../download/queue_policy.dart' show kUpdateLookaheadBytes, kUpdateLookaheadCount;
import '../platform_service_factory.dart';

/// What the warning reads once, as the list opens: the free space, null when it can't be read, and each listed mod's folder size by folder id.
class UpdateSpaceReading {
  const UpdateSpaceReading({required this.freeBytes, this.folderBytes = const <String, int>{}});

  final int? freeBytes;
  final Map<String, int> folderBytes;
}

/// Reads the free space and the sizes of the folders [modIds] name.
typedef UpdateSpaceProbe = Future<UpdateSpaceReading> Function(List<String> modIds);

/// The probe the list reads through, a seam for tests.
final updateSpaceProbeProvider = Provider<UpdateSpaceProbe>((ref) {
  final modsPath = ref.watch(modsPathProvider);
  return (modIds) => readUpdateSpace(modsPath, modIds);
});

/// The free space of the app's data folder, which holds both `downloads/`, where the archives land, and `backups/`, where the snapshots go;
/// the unpack's temp folder and the library may be on other volumes and are not read.
/// The folders are walked on one worker isolate, and only when the free space is known, since nothing can be said without it.
/// With no library set, or nothing listed, nothing is read.
Future<UpdateSpaceReading> readUpdateSpace(
  String modsPath,
  List<String> modIds, {
  Future<int?> Function(String path)? freeSpace,
}) async {
  if (modsPath.isEmpty || modIds.isEmpty) return const UpdateSpaceReading(freeBytes: null);
  final free = await (freeSpace ?? PlatformServiceFactory.getInstance().freeSpaceBytes)(PathHelper.getAppDataPath());
  if (free == null) return const UpdateSpaceReading(freeBytes: null);
  final folders = [for (final id in modIds) p.join(modsPath, id)];
  final sizes = await Isolate.run(() => [for (final folder in folders) measureDirectorySync(folder).bytes]);
  return UpdateSpaceReading(freeBytes: free, folderBytes: {for (final (i, id) in modIds.indexed) id: sizes[i]});
}

/// One pick, as the warning counts it.
typedef UpdateSpacePick = ({String modId, int fileId, int fileBytes});

/// What [picks] may need and what is free, when the need is over the free space; null when it fits or the free space is unknown.
///
/// The need is a snapshot of every picked folder, since each update keeps one and retention keeps a mod's newest,
/// plus the archives the lookahead lets wait at once, since each is deleted after its unpack:
/// the [kUpdateLookaheadCount] largest picked files, at most [kUpdateLookaheadBytes] or the largest file when that alone is more.
/// Picks of one file are one download.
({int needed, int free})? updateSpaceShortfall(UpdateSpaceReading reading, Iterable<UpdateSpacePick> picks) {
  final free = reading.freeBytes;
  if (free == null || picks.isEmpty) return null;
  final snapshots = {for (final pick in picks) pick.modId}.fold(0, (sum, id) => sum + (reading.folderBytes[id] ?? 0));
  final files = {for (final pick in picks) pick.fileId: pick.fileBytes}.values.toList()..sort((a, b) => b.compareTo(a));
  final largestAtOnce = files.take(kUpdateLookaheadCount).fold(0, (sum, size) => sum + size);
  final archives = min(largestAtOnce, max(kUpdateLookaheadBytes, files.first));
  final needed = snapshots + archives;
  return needed > free ? (needed: needed, free: free) : null;
}
