import '../../l10n/app_localizations.dart';
import '../../models/gamebanana/gb_file.dart';
import '../../models/gamebanana/gb_mod.dart';
import '../../models/mod_download.dart';
import '../../models/mod_origin.dart';
import '../../services/gamebanana/file_selection.dart';

/// What to call one layer of a folder's stack, without fetching anything.
///
/// [fetched] first, a page this session holds; then the name saved with the
/// layer (`ModDownload.name`); then its id. Only a bottom layer with no id at
/// all is called by [folderName]: a folder can be named after its patch (a patch
/// installed as its own folder, with the mod it patches fetched in), so the
/// folder name is a fact about the folder and not about its base.
String downloadName(
  AppLocalizations loc,
  ModDownload download, {
  required String folderName,
  String? fetched,
}) {
  if (fetched?.trim() case final name? when name.isNotEmpty) return name;
  if (download.name case final name?) return name;
  if (download.modId case final id?) {
    return loc.t('mods.folder.unnamed', params: {'id': '$id'});
  }
  return download.role == DownloadRole.base
      ? folderName
      : loc.t('mods.folder.local_patch');
}

/// Which file a layer is, for telling it apart from another layer of its page:
/// [name] titles it and [detail] goes in grey beneath, as a file is named
/// everywhere else (`docs/update-checks.md` §7).
class LayerFile {
  const LayerFile(this.name, {this.detail});

  final String name;
  final String? detail;
}

/// Whether another layer of [origin] names [download]'s page.
bool sharesPage(ModOrigin? origin, ModDownload download) {
  final id = download.modId;
  if (id == null || origin == null) return false;
  return origin.downloads.where((layer) => layer.modId == id).length > 1;
}

/// [download]'s file, when another layer of [origin] shares its page and so
/// shares its name; null otherwise, or when nothing names the file.
///
/// The filename and its variant text when [file] or [page] has the file
/// record; without one, the variant text saved with the layer, then its
/// version. Never a tag: both rows already carry the Base or Patch badge.
LayerFile? sharedPageFile(
  ModOrigin? origin,
  ModDownload download, {
  GbMod? page,
  GbFile? file,
}) {
  if (!sharesPage(origin, download)) return null;
  final record = file ??
      switch (download.fileId) {
        final id? => fileWithId(page?.allFiles, id),
        null => null,
      };
  if (record != null) {
    return LayerFile(fileDisplayName(record), detail: fileDisplayDetail(record));
  }
  final label = download.versionLabel?.trim();
  if (label != null && label.isNotEmpty) return LayerFile(label);
  final version = download.version?.trim();
  if (version != null && version.isNotEmpty) return LayerFile(version);
  return null;
}

/// A layer named on one line, where there is no room for a second:
/// `<page> · <file>` when [file] tells it apart from another layer of its page.
String layerLine(String pageName, LayerFile? file) =>
    file == null ? pageName : '$pageName · ${file.name}';
