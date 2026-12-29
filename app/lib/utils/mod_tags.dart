import '../models/character_info.dart';
import 'mod_sorting.dart';

/// What two spellings of one tag share: tags are free text, compared trimmed and without regard to case.
String tagKey(String tag) => tag.trim().toLowerCase();

/// The tags [mods] carry and how many mods carry each, the most used first, then A to Z without regard to case. A tag is
/// free text, so tags are one tag when they match trimmed and without regard to case, shown in the first spelling
/// met; an empty tag is skipped. Edit info's suggestions leave out the mod being edited ([excludingMod]) and the
/// tags it has ([excludingTags]).
List<({String tag, int count})> libraryTagCounts(
  Iterable<ModInfo> mods, {
  String? excludingMod,
  Iterable<String> excludingTags = const [],
}) {
  final excluded = {for (final tag in excludingTags) tagKey(tag)};
  final counts = <String, ({String tag, int count})>{};
  for (final mod in mods) {
    if (mod.id == excludingMod) continue;
    // A mod counts once for a tag it carries in two spellings.
    final counted = <String>{};
    for (final raw in mod.tags) {
      final tag = raw.trim();
      final key = tagKey(tag);
      if (key.isEmpty || excluded.contains(key) || !counted.add(key)) continue;
      final seen = counts[key];
      counts[key] = (tag: seen?.tag ?? tag, count: (seen?.count ?? 0) + 1);
    }
  }
  return counts.values.toList()
    ..sort((a, b) => a.count != b.count ? b.count.compareTo(a.count) : compareIgnoringCase(a.tag, b.tag));
}
