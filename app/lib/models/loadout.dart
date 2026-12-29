import 'dart:math';

final Random _random = Random.secure();

/// One mod in a loadout, found by [uid].
/// [name], [characterId] and [characterMember] are the mod's as they were at saving, read only when no mod in the library has [uid].
class LoadoutEntry {
  const LoadoutEntry({required this.uid, required this.name, required this.characterId, this.characterMember});

  final String uid;
  final String name;
  final String characterId;
  final String? characterMember;

  /// Throws when a field holds the wrong type; the caller drops an entry with no `uid` before calling this.
  factory LoadoutEntry.fromJson(Map<String, Object?> json) => LoadoutEntry(
        uid: json['uid'] as String,
        name: json['name'] as String,
        characterId: json['character_id'] as String,
        characterMember: json['character_member'] as String?,
      );

  Map<String, Object?> toJson() => {
        'uid': uid,
        'name': name,
        'character_id': characterId,
        if (characterMember != null) 'character_member': characterMember,
      };
}

/// A saved set of mods. Applying it makes that set the whole setup: its mods on, every other mod off.
class Loadout {
  const Loadout({required this.id, required this.name, required this.entries, required this.savedAt});

  /// Stays the same when the loadout is renamed.
  final String id;
  final String name;
  final List<LoadoutEntry> entries;
  final DateTime savedAt;

  static const String vanillaId = 'vanilla';

  /// The built-in loadout with nothing in it, which turns every mod off.
  /// It is never stored; [name] is translated by the caller.
  static Loadout vanilla(String name) =>
      Loadout(id: vanillaId, name: name, entries: const [], savedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));

  /// 32 hex characters from `Random.secure()`.
  static String newId() => [for (var i = 0; i < 16; i++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();

  bool get isVanilla => id == vanillaId;

  Set<String> get uids => {for (final entry in entries) entry.uid};

  Loadout copyWith({String? name, List<LoadoutEntry>? entries, DateTime? savedAt}) => Loadout(
        id: id,
        name: name ?? this.name,
        entries: entries ?? this.entries,
        savedAt: savedAt ?? this.savedAt,
      );
}
