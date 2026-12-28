/// A mod Zenith installs and sets up itself.
enum AddonId {
  rabbitFx('rabbitfx'),
  censorRemover('censor_remover');

  const AddonId(this.key);

  /// The name the addon is stored under. Never changes once released.
  final String key;
}
