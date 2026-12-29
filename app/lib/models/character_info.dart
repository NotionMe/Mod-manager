import 'keybind_info.dart';
import 'mod_origin.dart';

/// Модель даних для скіна персонажа
class ModInfo {
  final String id;
  final String name;
  final String characterId;

  /// The member of [characterId]'s agent this mod is filed under, or null for the whole agent. The scan reads the
  /// sidecar's value through `storedMember`, so a scanned mod's member is one its agent lists.
  final String? characterMember;
  final bool isActive;

  /// Cover image (absolute path). Equals the first entry of [images] when set.
  final String? imagePath;
  final String? description;

  /// Who made the mod, as stored in its sidecar: what the user typed in Edit info, or the submitter's name the
  /// install copied. Null until either. Show it through `modAuthor`, which falls back to the page the session holds.
  final String? author;

  /// User tags.
  final List<String> tags;

  /// All gallery images (absolute paths); the first is the cover.
  final List<String> images;
  final bool isFavorite;
  final List<KeybindInfo>? keybinds;

  /// Where this mod came from, as read from its sidecar — **read-only here.**
  ///
  /// Machine-owned, and this is the one field on `ModInfo` that never travels
  /// back to disk. The save path reads the sidecar and calls
  /// [ModMetadata.replaceUserFields], which carries `origin` over from the file
  /// and takes no `origin` parameter, so there is no route by which a value set
  /// here could be persisted. Mutate it in memory and the change is simply lost
  /// on the next scan.
  ///
  /// That distinction is why carrying it here is safe. An earlier decision
  /// banned `origin` from `ModInfo` outright, because at the time `save()` built
  /// a fresh `ModMetadata` out of the runtime view — so an unrelated description
  /// edit rebuilt the sidecar without the block and silently erased it. That
  /// hole was closed structurally before anything wrote an origin block; the
  /// remaining alternative was for every status badge to re-read all ~80
  /// sidecars to redraw data the scan had already parsed and thrown away. See
  /// `docs/metadata-schema.md` §3.
  final ModOrigin? origin;

  /// This folder's stable identity, as read from its sidecar — **read-only
  /// here, on the same terms as [origin].**
  ///
  /// Null until something needed to remember this folder; see `ModUid`. What
  /// reads it is anything that must survive a rename the app never saw: today
  /// that is the saved-versions store, which is keyed by it.
  final String? uid;

  ModInfo({
    required this.id,
    required this.name,
    required this.characterId,
    this.characterMember,
    required this.isActive,
    this.imagePath,
    this.description,
    this.author,
    this.tags = const [],
    this.images = const [],
    this.isFavorite = false,
    this.keybinds,
    this.origin,
    this.uid,
  });

  ModInfo copyWith({
    String? id,
    String? name,
    String? characterId,
    String? characterMember,
    bool clearCharacterMember = false,
    bool? isActive,
    String? imagePath,
    String? description,
    String? author,
    List<String>? tags,
    List<String>? images,
    bool? isFavorite,
    List<KeybindInfo>? keybinds,
    ModOrigin? origin,
    String? uid,
  }) {
    return ModInfo(
      id: id ?? this.id,
      name: name ?? this.name,
      characterId: characterId ?? this.characterId,
      characterMember: clearCharacterMember ? null : (characterMember ?? this.characterMember),
      isActive: isActive ?? this.isActive,
      imagePath: imagePath ?? this.imagePath,
      description: description ?? this.description,
      author: author ?? this.author,
      tags: tags ?? this.tags,
      images: images ?? this.images,
      isFavorite: isFavorite ?? this.isFavorite,
      keybinds: keybinds ?? this.keybinds,
      // Carried, not clearable — the mods screen rebuilds mods through
      // `copyWith` on every editorial action, and dropping the block there would
      // make a mod's status slot flicker to "untracked" until the next scan.
      origin: origin ?? this.origin,
      // Carried for the same reason, and it costs more to drop: a mod whose uid
      // went missing between rebuilds loses the "Restore a previous version…"
      // entry while its saved versions are sitting right there.
      uid: uid ?? this.uid,
    );
  }

  /// Value equality over **every** field, which is what `LibraryNotifier`
  /// compares to decide whether a scan may replace the library and refresh the
  /// grid.
  ///
  /// It replaced a hand-written field list there, and that list had failed
  /// silently twice — `origin`, then `keybinds` — each time leaving a surface
  /// rendering yesterday's data until the tab was switched. A field added here
  /// is covered the moment someone adds it to the constructor, because leaving
  /// it out breaks nothing loudly *here* either but the compiler is no help
  /// either way: what changes is that there is now one list to keep, not two.
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ModInfo &&
          other.id == id &&
          other.name == name &&
          other.characterId == characterId &&
          other.characterMember == characterMember &&
          other.isActive == isActive &&
          other.imagePath == imagePath &&
          other.description == description &&
          other.author == author &&
          other.isFavorite == isFavorite &&
          other.origin == origin &&
          other.uid == uid &&
          _sameList(other.tags, tags) &&
          _sameList(other.images, images) &&
          _sameList(other.keybinds, keybinds);

  @override
  int get hashCode => Object.hash(
        id,
        name,
        characterId,
        characterMember,
        isActive,
        imagePath,
        description,
        author,
        isFavorite,
        origin,
        uid,
        Object.hashAll(tags),
        Object.hashAll(images),
        keybinds == null ? null : Object.hashAll(keybinds!),
      );

  /// Order-sensitive, and nullable because `keybinds` is: a mod with no `.ini`
  /// bindings never has the field set, which is a different value from a mod
  /// that was parsed and found none.
  static bool _sameList<T>(List<T>? a, List<T>? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
