/// A mod Zenith installs and sets up itself.
enum AddonId {
  rabbitFx('rabbitfx'),
  censorRemover('censor_remover');

  const AddonId(this.key);

  /// The name the addon is stored under. Never changes once released.
  final String key;
}

/// The choices Zenith makes in an addon's own folder. Each belongs to one addon, and the other ignores it.
class AddonSettings {
  const AddonSettings({this.shaderCache = true, this.noOutlines = false});

  /// RabbitFX: the game keeps the shaders it has worked out, so the next start is faster.
  final bool shaderCache;

  /// Censor Remover: characters are drawn without outlines, by a small mod of the same author.
  final bool noOutlines;
}

/// Which mod of the library is an addon, and the choices the user made for it.
class AddonRecord {
  const AddonRecord({
    required this.uid,
    required this.folder,
    this.settings = const AddonSettings(),
  });

  /// The mod's own id (`ModInfo.uid`), which stays the same when its folder is renamed.
  final String uid;

  /// The folder's name when it was recorded. It tells the addon from a copy of its folder, which has the same [uid].
  final String folder;

  final AddonSettings settings;

  AddonRecord withSettings(AddonSettings settings) =>
      AddonRecord(uid: uid, folder: folder, settings: settings);
}

/// Everything Zenith remembers about addons.
class AddonsData {
  const AddonsData({
    this.installed = const {},
    this.bannerHiddenFor = const {},
    this.refused = const {},
    this.laterInstalled = const {},
    this.laterRefused = const {},
  });

  /// The addons Zenith manages. One whose folder is gone stays here.
  final Map<AddonId, AddonRecord> installed;

  /// The uids of the copies in the library when the user pressed Not now, which hides the banner for them.
  final Set<String> bannerHiddenFor;

  /// Per addon, the file whose archive had another shape than Zenith knows, and the Zenith version that found so.
  final Map<AddonId, ({int fileId, String appVersion})> refused;

  /// The entries of [installed] and [refused] for addons this version doesn't know, by key, as they stand in the file.
  /// They are written back unchanged, so going back to an older Zenith loses nothing. Their mods are ordinary mods here.
  final Map<String, Object?> laterInstalled;
  final Map<String, Object?> laterRefused;

  /// The uids of the mods that are addons.
  Set<String> get uids => {for (final record in installed.values) record.uid};

  /// This record with [record] as the addon [id].
  AddonsData withInstalled(AddonId id, AddonRecord record) =>
      copyWith(installed: {...installed, id: record});

  AddonsData copyWith({
    Map<AddonId, AddonRecord>? installed,
    Set<String>? bannerHiddenFor,
    Map<AddonId, ({int fileId, String appVersion})>? refused,
  }) => AddonsData(
    installed: installed ?? this.installed,
    bannerHiddenFor: bannerHiddenFor ?? this.bannerHiddenFor,
    refused: refused ?? this.refused,
    laterInstalled: laterInstalled,
    laterRefused: laterRefused,
  );
}
