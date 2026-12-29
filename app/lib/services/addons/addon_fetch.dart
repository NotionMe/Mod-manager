import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/constants.dart';
import '../../models/addon.dart';
import '../../models/gamebanana/gb_file.dart';
import '../../models/gamebanana/gb_mod.dart';
import '../../utils/addon_providers.dart';
import '../archive_service.dart';
import '../download/download_exceptions.dart';
import '../download/download_handle.dart';
import '../download/download_job.dart';
import '../download/download_queue.dart';
import '../download/queue_policy.dart';
import '../log/logger.dart';
import '../update_apply/keybind_changes.dart';
import '../update_apply/update_prepare.dart' show UpdateUnpacked;
import 'addon_catalog.dart';
import 'addon_folder.dart';
import 'addon_outcome.dart';

final Logger _log = Logger('addons');

/// What [done], the end of a download, came to. A failure is thrown as an [AddonStop].
Future<DownloadResult> addonDownload(Future<DownloadResult> done) async {
  try {
    return await done;
  } on DownloadCancelledException {
    throw const AddonStop(AddonCancelled());
  } catch (e) {
    throw AddonStop(AddonFailed(AddonFailure.download, e));
  }
}

/// Unpacks the archive of [download], into a folder that the caller deletes. A failure is thrown as an [AddonStop].
Future<ArchiveExtractionResult> unpackAddonDownload(
  DownloadResult download,
) async {
  final result = await ArchiveService.extractArchive(
    archiveFile: download.file,
    knownMd5: download.md5,
    nameHint: download.requestedName,
  );
  if (!result.success) {
    throw AddonStop(AddonFailed(AddonFailure.unpack, result));
  }
  return result;
}

/// The page that Zenith reads for [id], as it is now ([addonPageId]). A failure is thrown as an [AddonStop].
Future<GbMod> readAddonPage(ProviderContainer container, AddonId id) async {
  try {
    return await container.read(addonPagesProvider.notifier).read(id);
  } catch (e) {
    throw AddonStop(AddonFailed(AddonFailure.page, e));
  }
}

/// [file], picked from [page]. When none was, this version isn't supported, which is thrown as an [AddonStop].
GbFile pickedAddonFile(GbFile? file, GbMod page, {bool noOutlines = false}) =>
    file ??
    (throw AddonStop(
      AddonUnsupported([
        for (final file in page.currentFiles ?? const <GbFile>[]) ?file.file,
      ], noOutlines: noOutlines),
    ));

/// Remembers that this version of Zenith doesn't support [file], which has another shape inside.
Future<void> rememberRefusedFile(
  ProviderContainer container,
  AddonId id,
  GbFile file,
) async {
  _log.warning(
    'addon file has another shape',
    fields: {'addon': id.key, 'file': file.idRow, 'name': file.file},
  );
  final saved = await container
      .read(addonsProvider.notifier)
      .change(
        (was) => was.copyWith(
          refused: {
            ...was.refused,
            id: (fileId: file.idRow, appVersion: AppConstants.appVersion),
          },
        ),
      );
  if (!saved) {
    _log.warning('refused file not saved', fields: {'addon': id.key});
  }
}

/// What is directly in each of [folders], with the folder's name. For a report.
Future<List<String>> topOfFolders(List<String> folders) async => [
  for (final folder in folders)
    await for (final entity in Directory(folder).list(followLinks: false))
      '${p.basename(folder)}/${p.basename(entity.path)}',
]..sort();

/// An addon's archive, unpacked and checked. Nothing in the library has changed yet.
class FetchedAddon {
  const FetchedAddon({
    required this.page,
    required this.file,
    required this.unpacked,
    required this.folder,
    required this.noOutlinesIni,
  });

  final GbMod page;
  final GbFile file;
  final UpdateUnpacked unpacked;

  /// The one folder of [unpacked].
  final Directory folder;

  /// The current file of the No Outlines setting, when that is on.
  final File? noOutlinesIni;
}

/// The downloads of one job on an addon, from its page to checked folders.
/// [end] ends their rows and deletes what they left, and must run however the job ends.
///
/// Whatever stops it is thrown as an [AddonStop].
class AddonFetch {
  AddonFetch(this._container, this.id, {required this.onProgress});

  final ProviderContainer _container;
  final AddonId id;

  /// Told the share of the download that is in, null while there is none to tell.
  final void Function(double? share) onProgress;

  final List<int> _rows = [];
  final List<File> _archives = [];
  final List<String> _unpacks = [];
  ({String folder, List<KeybindChange> hotkeys})? _written;

  /// Fetches the addon's file from its [page], and No Outlines when [settings] has it on.
  Future<FetchedAddon> addon(GbMod page, AddonSettings settings) async {
    final spec = addonCatalog[id]!;
    final file = pickedAddonFile(spec.pickFile(page.currentFiles), page);
    final unpacked = await _unpack(file, subject: spec.name);
    final folder = await _only(
      unpacked,
      (folder) => matchesAddonShape(id, folder),
    );
    if (folder == null) {
      await rememberRefusedFile(_container, id, file);
      throw AddonStop(AddonUnsupported(await topOfFolders(unpacked.folders)));
    }
    return FetchedAddon(
      page: page,
      file: file,
      unpacked: unpacked,
      folder: folder,
      noOutlinesIni: id == AddonId.censorRemover && settings.noOutlines
          ? await noOutlinesIni(page)
          : null,
    );
  }

  /// The addon's page as it is now.
  Future<GbMod> page() => readAddonPage(_container, id);

  /// Fetches the file of the No Outlines setting, which is on Censor Remover's [page].
  Future<File> noOutlinesIni(GbMod page) async {
    final file = pickedAddonFile(
      pickNoOutlinesFile(page.currentFiles),
      page,
      noOutlines: true,
    );
    final unpacked = await _unpack(file, subject: 'No Outlines');
    final folder = await _only(
      unpacked,
      (folder) async => await noOutlinesIniIn(folder) != null,
    );
    if (folder == null) {
      throw AddonStop(
        AddonUnsupported(
          await topOfFolders(unpacked.folders),
          noOutlines: true,
        ),
      );
    }
    return (await noOutlinesIniIn(folder))!;
  }

  /// The downloads are in the mod folder [folder], which is what their rows say.
  /// The addon's own row also lists the [hotkeys] that an update changed.
  void written(
    String folder, {
    List<KeybindChange> hotkeys = const <KeybindChange>[],
  }) => _written = (folder: folder, hotkeys: hotkeys);

  /// The step the rows are on.
  void step(UpdateStep step) {
    for (final seq in _rows) {
      _queue.updateStep(seq, step);
    }
  }

  Future<void> end() async {
    for (final (i, seq) in _rows.indexed) {
      _queue.endUpdate(seq, switch (_written) {
        null => const UpdateDeclined(),
        (:final folder, :final hotkeys) => AddonWritten(
          folder,
          // The addon's own file comes before No Outlines.
          hotkeys: i == 0 ? hotkeys : const [],
        ),
      });
    }
    await ArchiveService.deleteExtraction(_unpacks);
    for (final archive in _archives) {
      await ArchiveService.deleteArchive(archive);
    }
  }

  DownloadQueue get _queue => _container.read(downloadQueueProvider.notifier);

  Future<UpdateUnpacked> _unpack(GbFile file, {required String subject}) async {
    // Two downloads of one file would write to the same partial file.
    if (activeJobForFile(_container.read(downloadQueueProvider), file.idRow) !=
        null) {
      throw const AddonStop(AddonFailed(AddonFailure.alreadyDownloading));
    }
    final seq = _queue
        .enqueue(
          file: file,
          subject: subject,
          intent: DownloadIntent.callerHandles,
        )
        .seq;
    _rows.add(seq);
    onProgress(null);
    final progress = _queue
        .progressOf(seq)
        .listen((now) => onProgress(now.fraction), onError: (Object _) {});
    final DownloadResult download;
    try {
      download = await addonDownload(_queue.completionOf(seq));
    } finally {
      await progress.cancel();
      onProgress(null);
    }
    _archives.add(download.file);

    final result = await unpackAddonDownload(download);
    final root = result.extractionRoot;
    if (root != null) _unpacks.add(root);
    return UpdateUnpacked(
      root: root == null ? null : Directory(root),
      folders: result.extractedFolders ?? const [],
      archiveMd5: result.archiveMd5,
    );
  }

  /// The one folder of [unpacked] when [fits] it, else null.
  static Future<Directory?> _only(
    UpdateUnpacked unpacked,
    Future<bool> Function(Directory folder) fits,
  ) async {
    if (unpacked.folders.length != 1) return null;
    final folder = Directory(unpacked.folders.single);
    try {
      return await fits(folder) ? folder : null;
    } on FileSystemException catch (e) {
      throw AddonStop(AddonFailed(AddonFailure.unpack, e));
    }
  }
}
