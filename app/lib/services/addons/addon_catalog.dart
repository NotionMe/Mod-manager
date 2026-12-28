import '../../models/addon.dart';
import '../../models/gamebanana/gb_file.dart';

/// What Zenith knows about one addon by design.
class AddonSpec {
  const AddonSpec({
    required this.id,
    required this.modId,
    required this.name,
    required this.author,
    required this.folderName,
    required this.namespace,
    required this.pickFile,
    this.clashesWith,
  });

  final AddonId id;

  /// Its page on GameBanana.
  final int modId;

  final String name;
  final String author;

  /// The name of its folder in the library.
  final String folderName;

  /// The namespace its `.ini` declares, null when it has none.
  final String? namespace;

  /// The addon that can't be on at the same time, null when it works together with every other.
  final AddonId? clashesWith;

  /// The file to install out of the files on its page.
  /// Null when no current file fits, or when more than one does and the newest of them isn't surely the right one.
  /// Then this version isn't supported, and nothing is guessed.
  final GbFile? Function(List<GbFile>? files) pickFile;
}

const Map<AddonId, AddonSpec> addonCatalog = {
  AddonId.rabbitFx: AddonSpec(
    id: AddonId.rabbitFx,
    modId: 531649,
    name: 'RabbitFX',
    author: 'caverabbit',
    folderName: 'RabbitFX',
    namespace: 'RabbitFX',
    clashesWith: AddonId.censorRemover,
    pickFile: _pickRabbitFxFile,
  ),
  AddonId.censorRemover: AddonSpec(
    id: AddonId.censorRemover,
    modId: 527935,
    name: 'Censor Remover',
    author: 'summersby',
    folderName: 'Censor Remover',
    namespace: null,
    clashesWith: AddonId.rabbitFx,
    pickFile: _pickCensorRemoverFile,
  ),
  AddonId.hideUid: AddonSpec(
    id: AddonId.hideUid,
    modId: 553291,
    name: 'HideUID',
    author: 'Satan1c',
    folderName: 'HideUID',
    namespace: r'HideUID\Config',
    pickFile: _pickHideUidFile,
  ),
  AddonId.agentViewer: AddonSpec(
    id: AddonId.agentViewer,
    modId: 600543,
    name: 'Agent Viewer',
    author: 'HelpMeHelpYou',
    folderName: 'AgentViewer',
    namespace: 'AgentViewer',
    pickFile: _pickAgentViewerFile,
  ),
  AddonId.universalHideUi: AddonSpec(
    id: AddonId.universalHideUi,
    modId: 565870,
    name: 'Universal Hide UI',
    author: 'summersby',
    folderName: 'Universal Hide UI',
    namespace: 'universal-hide-ui',
    pickFile: _pickUniversalHideUiFile,
  ),
};

/// Whether the addon [id] has settings to change. The gear on its card opens them.
bool addonHasSettings(AddonId id) => id != AddonId.universalHideUi;

/// The addon whose GameBanana page is [modId].
AddonId? addonOfPage(int? modId) {
  for (final spec in addonCatalog.values) {
    if (spec.modId == modId) return spec.id;
  }
  return null;
}

/// The file of Censor Remover's No Outlines setting, by the same rule as [AddonSpec.pickFile].
GbFile? pickNoOutlinesFile(List<GbFile>? files) => _noOutlinesFile.pick(files);

/// Whether [name] fits the addon's file rule, archived files included. For recognising a copy.
bool isAddonFile(
  AddonId id, {
  required String? name,
  required String? description,
}) => switch (id) {
  AddonId.rabbitFx => _rabbitFxFile,
  AddonId.censorRemover => _censorRemoverFile,
  AddonId.hideUid => _hideUidFile,
  AddonId.agentViewer => _agentViewerFile,
  AddonId.universalHideUi => _universalHideUiFile,
}.matches(name, description);

/// Whether [name] is the file of the No Outlines setting, archived files included. For recognising it as a mod of its own.
bool isNoOutlinesFile({required String? name, required String? description}) =>
    _noOutlinesFile.matches(name, description);

GbFile? _pickRabbitFxFile(List<GbFile>? files) => _rabbitFxFile.pick(files);
GbFile? _pickCensorRemoverFile(List<GbFile>? files) =>
    _censorRemoverFile.pick(files);
GbFile? _pickHideUidFile(List<GbFile>? files) => _hideUidFile.pick(files);
GbFile? _pickAgentViewerFile(List<GbFile>? files) =>
    _agentViewerFile.pick(files);
GbFile? _pickUniversalHideUiFile(List<GbFile>? files) =>
    _universalHideUiFile.pick(files);

final _rabbitFxFile = _FileRule(r'v\d+', description: 'Main file');
final _censorRemoverFile = _FileRule(r'censor_remover_v[\d_]+');
final _noOutlinesFile = _FileRule('no_outlines');

/// The page also has a version for the game's Chinese release, with `cnrel` in its name.
final _hideUidFile = _FileRule(r'hideuid(?!.*cnrel).*', newest: true);

/// The page also has previews of what comes next, with a word after the version.
final _agentViewerFile = _FileRule(r'agent_?viewer_v[\d_]+', newest: true);
final _universalHideUiFile = _FileRule(r'universal_hide_ui_v[\d_]+');

/// How a file on a mod page is recognised: by its name, and by its [description] when the rule has one.
/// Capitals don't matter.
class _FileRule {
  /// [stem] is the name without the ending. GameBanana sometimes adds a short code to it, as in `v614_cac91.zip`.
  _FileRule(String stem, {this.description, this.newest = false})
    : _name = RegExp(
        '^$stem(_[0-9a-f]{5})?\\.(zip|7z|rar)\$',
        caseSensitive: false,
      );

  final RegExp _name;
  final String? description;

  /// Whether the newest file counts when more than one fits, as on a page that lists several versions.
  final bool newest;

  bool matches(String? name, String? description) =>
      name != null &&
      _name.hasMatch(name) &&
      (this.description == null ||
          this.description!.toLowerCase() == description?.toLowerCase());

  GbFile? pick(List<GbFile>? files) {
    final matching = [
      for (final file in files ?? const <GbFile>[])
        if (!file.isArchived && matches(file.file, file.description)) file,
    ];
    if (newest) matching.sort((a, b) => b.idRow.compareTo(a.idRow));
    return newest || matching.length == 1 ? matching.firstOrNull : null;
  }
}
