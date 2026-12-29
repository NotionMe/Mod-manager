import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../models/addon.dart';
import '../../archive_hash.dart';
import '../../archive_service.dart';
import '../../download/download_queue.dart' show downloadServiceProvider;
import '../../download/download_request.dart';
import '../addon_catalog.dart';
import '../addon_fetch.dart';
import '../addon_outcome.dart';
import 'reshade_files.dart' show ReShadeParts, reShadeVersion;
import 'ui_list.dart';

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

  /// Null for the UI list, which is checked by its shape,
  /// and for an archive that GitHub makes anew on request, whose bytes can change. The commit in [url] fixes that one.
  final String? sha256;
}

/// [addonLibrary] is the build that loads add-ons, for [rest], the add-on that keeps filters off the UI.
typedef ReShadeSources = ({
  ReShadeSource library,
  ReShadeSource addonLibrary,
  ReShadeSource rest,
  List<ReShadeSource> filters,
});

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
    addonLibrary: ReShadeSource(
      Uri.parse(
        'https://reshade.me/downloads/ReShade_Setup_${reShadeVersion}_Addon.exe',
      ),
      saveAs: 'zenith-reshade-$reShadeVersion-addon.7z',
      bytes: 4426008,
      sha256:
          'bbc176d567b1c4f68b91f1362fb24f3f607104a494f431d99427c2d819551f5a',
    ),
    rest: ReShadeSource(
      Uri.parse(
        'https://github.com/Pav-Osmolski/ReshadeEffectShaderToggler/releases/download/v1.7.8.680/REST-Enhanced-Modern-v1.7.8.680.zip',
      ),
      saveAs: 'zenith-rest-1.7.8.680.zip',
      bytes: 834996,
      sha256:
          '5afae787ba66e9245c41b2eee3da529d2fba2e42c5d6ff47b38c2bf63dc8da63',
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

  /// The newest list of the game's UI shaders, from its page on GameBanana.
  /// Nothing tells how far this one is, since it is small.
  Future<UiList> uiList() async {
    const id = AddonId.reShade;
    final page = await readAddonPage(_container, id);
    final file = pickedAddonFile(pickAddonFile(id, page.currentFiles), page);
    final unpacked = await _fetch(
      ReShadeSource(
        Uri.parse('https://gamebanana.com/dl/${file.idRow}'),
        saveAs: 'zenith-${file.file}',
        bytes: file.filesize ?? 0,
      ),
      onReceived: (_) {},
    );
    final folders = unpacked.extractedFolders!;
    final ini = File(p.join(folders.first, restSettings));
    final List<int>? shaders;
    try {
      shaders = await ini.exists()
          ? uiShadersIn(await ini.readAsString(encoding: latin1))
          : null;
    } on FileSystemException catch (e) {
      throw AddonStop(AddonFailed(AddonFailure.unpack, e));
    }
    if (shaders == null) {
      await rememberRefusedFile(_container, id, file);
      throw AddonStop(AddonUnsupported(await topOfFolders(folders)));
    }
    return (file: file.idRow, shaders: shaders);
  }

  /// ReShade and the filters that come with it. With [keepUi] it is the build that loads add-ons, and REST with it.
  /// A virus scanner can take a library out right after the unpack. Only for ReShade's own that stops the job here.
  Future<ReShadeParts> parts({required bool keepUi}) async {
    final sources = _container.read(reShadeSourcesProvider);
    final all = [
      keepUi ? sources.addonLibrary : sources.library,
      ...sources.filters,
      if (keepUi) sources.rest,
    ];
    final total = all.fold(0, (sum, source) => sum + source.bytes);
    final unpacks = <ArchiveExtractionResult>[];
    var before = 0;
    for (final source in all) {
      final from = before;
      unpacks.add(
        await _fetch(
          source,
          onReceived: (bytes) =>
              onProgress((from + math.min(bytes, source.bytes)) / total),
        ),
      );
      before += source.bytes;
    }
    onProgress(null);

    Directory folderOf(ArchiveExtractionResult unpacked) =>
        Directory(unpacked.extractedFolders!.first);
    final library = File(p.join(folderOf(unpacks.first).path, 'ReShade64.dll'));
    // Its files are beside two folders, which the unpack takes for two mods.
    final rest = keepUi ? Directory(unpacks.last.extractionRoot!) : null;
    if (!await library.exists()) {
      throw AddonStop(
        AddonFailed(
          AddonFailure.fileGone,
          FileSystemException('not in the download', library.path),
        ),
      );
    }
    return (
      library: library,
      filters: [
        for (final unpacked in unpacks.skip(1).take(sources.filters.length))
          folderOf(unpacked),
      ],
      rest: rest,
    );
  }

  Future<ArchiveExtractionResult> _fetch(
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
      return unpacked;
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
