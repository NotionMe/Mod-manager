import 'package:flutter/foundation.dart' show setEquals;

/// Something Zenith installs and sets up itself: a mod, or [reShade].
enum AddonId {
  rabbitFx('rabbitfx'),
  censorRemover('censor_remover'),
  hideUid('hideuid'),
  agentViewer('agent_viewer'),
  universalHideUi('universal_hide_ui'),

  /// It isn't a mod, so it has no folder in the library and no page on GameBanana.
  reShade('reshade');

  const AddonId(this.key);

  /// The addons that are mods.
  static const mods = [
    rabbitFx,
    censorRemover,
    hideUid,
    agentViewer,
    universalHideUi,
  ];

  /// The name the addon is stored under. Never changes once released.
  final String key;
}

/// For code that only the addons of [AddonId.mods] reach, when it is given another one.
Never notAMod(AddonId id) => throw ArgumentError.value(id, 'id', 'not a mod');

/// What HideUID hides. [variable] is its flag in HideUID's `Config.ini`.
/// The names are stored in `addons.json`, so they never change once released.
enum HideUidPart {
  profile('profile'),
  network('ping'),
  corner('cornerUid'),
  photo('photo'),
  photoName('photoName'),
  interKnot('interknot'),

  /// Keeps hiding while F6 has turned the other mods off.
  afterF6('ignoreGlobalDisable');

  const HideUidPart(this.variable);

  final String variable;
}

/// The choices Zenith makes in an addon's own folder. Each belongs to one addon, and the others ignore it.
/// The defaults are what the addon's author chose, except for [shaderCache].
class AddonSettings {
  const AddonSettings({
    this.shaderCache = true,
    this.noOutlines = false,
    this.hides = const {
      HideUidPart.profile,
      HideUidPart.network,
      HideUidPart.corner,
      HideUidPart.photo,
      HideUidPart.interKnot,
      HideUidPart.afterF6,
    },
    this.greenScreen = 0x22FF00,
    this.moveSpeed = 0.3,
    this.turnSpeed = 1.0,
  });

  /// RabbitFX: the game keeps the shaders it has worked out, so the next start is faster.
  final bool shaderCache;

  /// Censor Remover: characters are drawn without outlines, by a small mod of the same author.
  final bool noOutlines;

  /// HideUID: what it hides.
  final Set<HideUidPart> hides;

  /// Agent Viewer: the colour of the green screen, as 0xRRGGBB.
  final int greenScreen;

  /// Agent Viewer: how fast the agent moves and turns, as the numbers in its `Config.ini`.
  final double moveSpeed;
  final double turnSpeed;

  AddonSettings copyWith({
    bool? shaderCache,
    bool? noOutlines,
    Set<HideUidPart>? hides,
    int? greenScreen,
    double? moveSpeed,
    double? turnSpeed,
  }) => AddonSettings(
    shaderCache: shaderCache ?? this.shaderCache,
    noOutlines: noOutlines ?? this.noOutlines,
    hides: hides ?? this.hides,
    greenScreen: greenScreen ?? this.greenScreen,
    moveSpeed: moveSpeed ?? this.moveSpeed,
    turnSpeed: turnSpeed ?? this.turnSpeed,
  );

  @override
  bool operator ==(Object other) =>
      other is AddonSettings &&
      other.shaderCache == shaderCache &&
      other.noOutlines == noOutlines &&
      setEquals(other.hides, hides) &&
      other.greenScreen == greenScreen &&
      other.moveSpeed == moveSpeed &&
      other.turnSpeed == turnSpeed;

  @override
  int get hashCode => Object.hash(
    shaderCache,
    noOutlines,
    Object.hashAllUnordered(hides),
    greenScreen,
    moveSpeed,
    turnSpeed,
  );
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
