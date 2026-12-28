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
    required this.clashesWith,
    required this.pickFile,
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

  /// The addon that can't be on at the same time.
  final AddonId clashesWith;

  /// The file to install out of the files on its page.
  /// Null when no current file fits, or more than one does: then this version isn't supported, and nothing is guessed.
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
};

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
}.matches(name, description);

/// Whether [name] is the file of the No Outlines setting, archived files included. For recognising it as a mod of its own.
bool isNoOutlinesFile({required String? name, required String? description}) =>
    _noOutlinesFile.matches(name, description);

GbFile? _pickRabbitFxFile(List<GbFile>? files) => _rabbitFxFile.pick(files);
GbFile? _pickCensorRemoverFile(List<GbFile>? files) =>
    _censorRemoverFile.pick(files);

final _rabbitFxFile = _FileRule(r'v\d+', description: 'Main file');
final _censorRemoverFile = _FileRule(r'censor_remover_v[\d_]+');
final _noOutlinesFile = _FileRule('no_outlines');

/// How a file on a mod page is recognised: by its name, and by its [description] when the rule has one.
/// Capitals don't matter.
class _FileRule {
  /// [stem] is the name without the ending. GameBanana sometimes adds a short code to it, as in `v614_cac91.zip`.
  _FileRule(String stem, {this.description})
    : _name = RegExp(
        '^$stem(_[0-9a-f]{5})?\\.(zip|7z|rar)\$',
        caseSensitive: false,
      );

  final RegExp _name;
  final String? description;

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
    return matching.length == 1 ? matching.single : null;
  }
}
