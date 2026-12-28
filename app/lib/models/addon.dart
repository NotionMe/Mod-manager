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
