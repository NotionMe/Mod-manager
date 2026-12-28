import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../archive_hash.dart';
import '../../archive_service.dart';
import '../../download/download_queue.dart' show downloadServiceProvider;
import '../../download/download_request.dart';
import '../addon_fetch.dart';
import '../addon_outcome.dart';
import 'reshade_files.dart' show ReShadeParts, reShadeVersion;

/// One file that ReShade is made of, at a fixed version.
class ReShadeSource {
  const ReShadeSource(
    this.url, {
    required this.saveAs,
    required this.bytes,
    this.sha256,
  });

  final Uri url;

  /// Its name in the downloads folder, which no mod's file has.
  /// [ArchiveService] goes by the ending, and 7-Zip opens a program that unpacks itself like any archive.
  final String saveAs;

  /// Its size, for how far the downloads are.
  final int bytes;

  /// Null for an archive that GitHub makes anew on request, whose bytes can change. The commit in [url] fixes that one.
  final String? sha256;
}

typedef ReShadeSources = ({ReShadeSource library, List<ReShadeSource> filters});

/// Where ReShade and its filters come from. A provider so a test can put small files in their place.
final reShadeSourcesProvider = Provider<ReShadeSources>(
  (ref) => (
    library: ReShadeSource(
      Uri.parse(
        'https://reshade.me/downloads/ReShade_Setup_$reShadeVersion.exe',
      ),
      saveAs: 'zenith-reshade-$reShadeVersion.7z',
      bytes: 4171000,
      sha256:
          '383354d97bab8378bcc132e2e214010f7220f45021903108754bc4dac01b8eca',
    ),
    filters: [
      ReShadeSource(
        Uri.parse(
          'https://codeload.github.com/crosire/reshade-shaders/zip/fd0022170615ce0d8162d219bff07232fa6dd84f',
        ),
        saveAs: 'zenith-reshade-shaders-fd00221.zip',
        bytes: 58091,
      ),
      ReShadeSource(
        Uri.parse(
          'https://codeload.github.com/CeeJayDK/SweetFX/zip/93ddf39b357f5da534ed6d34ba4ec8cc7dcfa361',
        ),
        saveAs: 'zenith-sweetfx-93ddf39.zip',
        bytes: 123972,
      ),
    ],
  ),
);

/// The downloads of one job on ReShade. [end] deletes what they left, and must run however the job ends.
///
/// Whatever stops it is thrown as an [AddonStop].
class ReShadeFetch {
  ReShadeFetch(this._container, {required this.onProgress});

  final ProviderContainer _container;

  /// Told the share of all the downloads that is in, null once they are.
  final void Function(double? share) onProgress;

  final List<File> _archives = [];
  final List<String> _unpacks = [];

  Future<ReShadeParts> parts() async {
    final sources = _container.read(reShadeSourcesProvider);
    final all = [sources.library, ...sources.filters];
    final total = all.fold(0, (sum, source) => sum + source.bytes);
    final folders = <Directory>[];
    var before = 0;
    for (final source in all) {
      final from = before;
      folders.add(
        await _fetch(
          source,
          onReceived: (bytes) =>
              onProgress((from + math.min(bytes, source.bytes)) / total),
        ),
      );
      before += source.bytes;
    }
    onProgress(null);

    final library = File(p.join(folders.first.path, 'ReShade64.dll'));
    // A virus scanner can take it out right after the unpack.
    if (!await library.exists()) {
      throw AddonStop(
        AddonFailed(
          AddonFailure.fileGone,
          FileSystemException('not in the installer', library.path),
        ),
      );
    }
    return (library: library, filters: folders.sublist(1));
  }

  /// The one folder that [source] unpacks to.
  Future<Directory> _fetch(
    ReShadeSource source, {
    required void Function(int bytes) onReceived,
  }) async {
    final handle = _container
        .read(downloadServiceProvider)
        .start(
          DownloadRequest(
            url: source.url,
            suggestedFilename: source.saveAs,
            expectedSize: source.bytes,
          ),
        );
    final progress = handle.progress.listen((now) => onReceived(now.received));
    try {
      final download = await addonDownload(handle.done);
      _archives.add(download.file);
      if (source.sha256 case final expected?) {
        final found = await sha256OfFile(download.file);
        if (found != expected) {
          throw AddonStop(
            AddonFailed(AddonFailure.checksum, '${source.url}: $found'),
          );
        }
      }
      final unpacked = await unpackAddonDownload(download);
      _unpacks.addAll([?unpacked.extractionRoot]);
      return Directory(unpacked.extractedFolders!.first);
    } finally {
      await progress.cancel();
    }
  }

  Future<void> end() async {
    await ArchiveService.deleteExtraction(_unpacks);
    for (final archive in _archives) {
      await ArchiveService.deleteArchive(archive);
    }
  }
}
