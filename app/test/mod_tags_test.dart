import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/utils/mod_tags.dart';

ModInfo _mod(String id, List<String> tags) => ModInfo(id: id, name: id, characterId: 'ellen', isActive: false, tags: tags);

void main() {
  test('one tag whatever its case and spaces, spelled as first met, counting each mod once', () {
    final counts = libraryTagCounts([
      _mod('a', ['Maid']),
      _mod('b', ['maid ']),
      _mod('c', [' MAID', 'maid']),
      _mod('d', ['', '  ']),
    ]);
    expect(counts, [(tag: 'Maid', count: 3)], reason: 'empty tags are skipped');
  });

  test('the most used first, then A to Z without regard to case', () {
    final counts = libraryTagCounts([
      _mod('a', ['outfit', 'Zed', 'apron']),
      _mod('b', ['Outfit', 'Beach']),
    ]);
    // A case-sensitive order would put "Beach" and "Zed" before "apron".
    expect([for (final c in counts) c.tag], ['outfit', 'apron', 'Beach', 'Zed']);
    expect(counts.first.count, 2);
  });

  test("Edit info's exclusions: the mod being edited and the tags it has", () {
    final counts = libraryTagCounts(
      [
        _mod('editing', ['Lore', 'Unique']),
        _mod('a', ['Outfit', 'Recolor']),
        _mod('b', ['outfit', 'Lore']),
      ],
      excludingMod: 'editing',
      excludingTags: ['OUTFIT'],
    );
    expect([for (final c in counts) c.tag], ['Lore', 'Recolor']);
  });
}
