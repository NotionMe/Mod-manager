import '../../models/addon.dart';
import '../../models/gamebanana/gb_file.dart';

/// What Zenith knows by design about one addon that is a mod.
class AddonSpec {
  AddonSpec._({
    required this.id,
    required this.modId,
    required this.name,
    required this.author,
    required this.folderName,
    required this.namespace,
    required this._file,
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
  GbFile? pickFile(List<GbFile>? files) => _file.pick(files);

  final _FileRule _file;
}

/// The addons of [AddonId.mods], in that order.
final Map<AddonId, AddonSpec> addonCatalog = {
  AddonId.rabbitFx: AddonSpec._(
    id: AddonId.rabbitFx,
    modId: 531649,
    name: 'RabbitFX',
    author: 'caverabbit',
    folderName: 'RabbitFX',
    namespace: 'RabbitFX',
    clashesWith: AddonId.censorRemover,
    file: _FileRule(r'v\d+', description: 'Main file'),
  ),
  AddonId.censorRemover: AddonSpec._(
    id: AddonId.censorRemover,
    modId: 527935,
    name: 'Censor Remover',
    author: 'summersby',
    folderName: 'Censor Remover',
    namespace: null,
    clashesWith: AddonId.rabbitFx,
    file: _FileRule(r'censor_remover_v[\d_]+'),
  ),
  AddonId.hideUid: AddonSpec._(
    id: AddonId.hideUid,
    modId: 553291,
    name: 'HideUID',
    author: 'Satan1c',
    folderName: 'HideUID',
    namespace: r'HideUID\Config',
    // The page also has a version for the game's Chinese release, with `cnrel` in its name.
    file: _FileRule(r'hideuid(?!.*cnrel).*', newest: true),
  ),
  AddonId.agentViewer: AddonSpec._(
    id: AddonId.agentViewer,
    modId: 600543,
    name: 'Agent Viewer',
    author: 'HelpMeHelpYou',
    folderName: 'AgentViewer',
    namespace: 'AgentViewer',
    // The page also has previews of what comes next, with a word after the version.
    file: _FileRule(r'agent_?viewer_v[\d_]+', newest: true),
  ),
  AddonId.universalHideUi: AddonSpec._(
    id: AddonId.universalHideUi,
    modId: 565870,
    name: 'Universal Hide UI',
    author: 'summersby',
    folderName: 'Universal Hide UI',
    namespace: 'universal-hide-ui',
    file: _FileRule(r'universal_hide_ui_v[\d_]+'),
  ),
};

/// The name and author of any addon.
({String name, String author}) addonTitle(AddonId id) =>
    switch (addonCatalog[id]) {
      AddonSpec(:final name, :final author) => (name: name, author: author),
      null => (name: 'ReShade', author: 'crosire'),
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

/// The page on GameBanana that Zenith reads for [id].
/// ReShade's is the one with the list of the game's UI shaders, which Keep filters off the UI needs.
int addonPageId(AddonId id) => addonCatalog[id]?.modId ?? 649933;

/// The file that Zenith takes from the page of [addonPageId], by the same rule as [AddonSpec.pickFile].
GbFile? pickAddonFile(AddonId id, List<GbFile>? files) =>
    (addonCatalog[id]?._file ?? _uiListFile).pick(files);

/// The file of Censor Remover's No Outlines setting, by the same rule as [AddonSpec.pickFile].
GbFile? pickNoOutlinesFile(List<GbFile>? files) => _noOutlinesFile.pick(files);

/// Whether [name] fits the addon's file rule, archived files included. For recognising a copy.
bool isAddonFile(
  AddonId id, {
  required String? name,
  required String? description,
}) => addonCatalog[id]!._file.matches(name, description);

/// Whether [name] is the file of the No Outlines setting, archived files included. For recognising it as a mod of its own.
bool isNoOutlinesFile({required String? name, required String? description}) =>
    _noOutlinesFile.matches(name, description);

final _noOutlinesFile = _FileRule('no_outlines');

/// The page also has a preset, which isn't used.
final _uiListFile = _FileRule(r'uifix\d+');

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
