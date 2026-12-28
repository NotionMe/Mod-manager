import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/palette_search.dart';
import 'package:zenith/utils/zzz_characters.dart';

/// The four built-in categories and Unassigned, with fixed names, as the character list shows them first.
const _others = {
  'cat_ui': 'UI',
  'cat_texture': 'Textures',
  'cat_audio': 'Audio',
  'cat_misc': 'Miscellaneous',
  'unknown': 'Unassigned',
};

/// A mod under [groupId]; its line is the character's full name unless given.
PaletteMod _mod(
  String name,
  String groupId, {
  String? line,
  List<String> tags = const [],
  bool active = false,
  bool update = false,
  bool favorite = false,
}) => PaletteMod(
  id: name,
  name: name,
  line: line ?? _others[groupId] ?? characterById(groupId)!.fullName,
  groupId: groupId,
  tags: tags,
  active: active,
  hasUpdate: update,
  favorite: favorite,
);

/// The character list's rows, with the counts [mods] give them.
List<PaletteCharacter> _characters(List<PaletteMod> mods) {
  int count(String id) => mods.where((m) => m.groupId == id).length;
  int on(String id) => mods.where((m) => m.groupId == id && m.active).length;
  var order = 0;
  return [
    for (final MapEntry(key: id, value: name) in _others.entries)
      PaletteCharacter(
        groupId: id,
        name: name,
        shortName: name,
        ownTerms: const [],
        memberTerms: const [],
        isAgent: false,
        order: order++,
        mods: count(id),
        active: on(id),
      ),
    for (final c in zzzCharactersData)
      PaletteCharacter.fromCharacter(c, order: order++, mods: count(c.id), active: on(c.id)),
  ];
}

const _pageLabels = ['Characters', 'All mods', 'Updates', 'Loadouts', 'Addons', 'Browse', 'Downloads', 'Settings'];

final _pages = [
  for (final label in _pageLabels) PalettePageItem(page: label, label: label),
  const PalettePageItem(page: 'settings.storage', label: 'Settings · Storage', sectionLabel: 'Storage'),
];

const _globals = [
  PaletteGlobalAction(kind: PaletteActionKind.checkAll, label: 'Check all for updates'),
  PaletteGlobalAction(kind: PaletteActionKind.updateMods, label: 'Update 2 mods'),
  PaletteGlobalAction(kind: PaletteActionKind.launchGame, label: 'Launch game'),
  PaletteGlobalAction(kind: PaletteActionKind.showFavorites, label: 'Show favorite mods'),
  PaletteGlobalAction(kind: PaletteActionKind.showAttention, label: "Show mods that can't be checked"),
];

/// The board's library: Ellen's four mods.
final _board = [
  _mod('Winter Maid Uniform', 'ellen', active: true, tags: ['Outfit']),
  _mod('Shark Hoodie Recolor', 'ellen', update: true),
  _mod('Classic Long Skirt', 'ellen'),
  _mod('Beach Day', 'ellen'),
];

PaletteResults _search(
  String query,
  List<PaletteMod> mods, {
  List<PaletteTag>? tags,
  List<PalettePageItem>? pages,
  List<PaletteGlobalAction> actions = _globals,
  bool libraryRead = true,
  bool bulkRunning = false,
  bool bulkBlocked = false,
}) => paletteResults(
  query: PaletteQuery.parse(query),
  characters: _characters(mods),
  mods: mods,
  addons: const [],
  tags: tags ?? const [],
  pages: pages ?? _pages,
  actions: actions,
  libraryRead: libraryRead,
  bulkRunning: bulkRunning,
  bulkBlocked: bulkBlocked,
);

List<PaletteEntry> _group(PaletteResults results, PaletteGroup group) =>
    results.groups.where((g) => g.group == group).firstOrNull?.entries ?? const [];

List<String> _characterIds(PaletteResults results) => [
  for (final entry in _group(results, PaletteGroup.characters)) (entry as CharacterEntry).groupId,
];

List<String> _modIds(PaletteResults results, [PaletteGroup group = PaletteGroup.mods]) => [
  for (final entry in _group(results, group)) (entry as ModEntry).modId,
];

List<ActionEntry> _actions(PaletteResults results) => [
  for (final entry in _group(results, PaletteGroup.actions)) entry as ActionEntry,
];

List<PaletteActionKind> _actionKinds(PaletteResults results) => [for (final a in _actions(results)) a.kind];

const _contextual = {PaletteActionKind.turnOnFor, PaletteActionKind.findOnGameBanana, PaletteActionKind.turnOffFor};

void main() {
  group('words', () {
    test('split on the separators and where case or digits change', () {
      String words(String text) => [for (final w in paletteWords(text)) text.substring(w.start, w.end)].join('|');
      expect(words('Winter Maid Uniform'), 'Winter|Maid|Uniform');
      expect(words('EllenMaidOutfit'), 'Ellen|Maid|Outfit');
      expect(words('ellen_maid-v2.1 (fix)[x],a/b'), 'ellen|maid|v|2|1|fix|x|a|b');
      expect(words('Mod2Final'), 'Mod|2|Final');
      expect(words('UIMod'), 'UIMod', reason: 'upper meeting upper is no boundary');
      expect(words('Ellen+Maid'), 'Ellen|Maid', reason: 'every character but a letter or digit ends a word');
      expect(words('Ellen "Maid" Outfit'), 'Ellen|Maid|Outfit');
      expect(words('★Ellen&Joe★'), 'Ellen|Joe');
      expect(words('Святкова СукняЕллен'), 'Святкова|Сукня|Еллен', reason: 'Cyrillic letters are letters, with case');
    });

    test('the query splits as a text does', () {
      expect(PaletteQuery.parse('[nsfw]').words, ['nsfw']);
      expect(PaletteQuery.parse(' Ellen+Maid ').words, ['ellen', 'maid']);
      expect(PaletteQuery.parse('> (fix)').words, ['fix']);
    });

    test('a word matches the whole text, its start, or a later word, in that order', () {
      expect(matchWord('Ellen', 'ellen')?.tier, 0);
      expect(matchWord('Ellen Joe', 'ell')?.tier, 1);
      expect(matchWord('Ellen Joe', 'joe')?.tier, 2);
      expect(matchWord('Ellen Joe', 'joe')?.span, (start: 6, end: 9));
      expect(matchWord('Belle', 'ell'), isNull, reason: 'nothing inside a word');
      expect(matchWord('Hollowell', 'ell'), isNull);
      expect(matchWord('Éclair', 'eclair'), isNull, reason: 'accents are not folded');
      expect(matchWord('[NSFW] Ellen Maid', 'nsfw')?.tier, 1, reason: 'the first word, after a bracket');
    });
  });

  group('the board', () {
    test('"ell" lists Ellen alone, her mods in the tie-break order and her three actions', () {
      final results = _search('ell', _board);

      expect(_characterIds(results), ['ellen'], reason: 'Belle, Hollowell and Lowell match only inside a word');
      expect(_modIds(results), ['Winter Maid Uniform', 'Shark Hoodie Recolor', 'Beach Day', 'Classic Long Skirt']);
      expect(_actions(results), [
        const ActionEntry(kind: PaletteActionKind.turnOnFor, groupId: 'ellen', modId: 'Shark Hoodie Recolor'),
        const ActionEntry(kind: PaletteActionKind.findOnGameBanana, groupId: 'ellen'),
        const ActionEntry(
          kind: PaletteActionKind.turnOffFor,
          groupId: 'ellen',
          shownModIds: ['Winter Maid Uniform', 'Shark Hoodie Recolor', 'Beach Day', 'Classic Long Skirt'],
        ),
      ]);
      expect([for (final g in results.groups) g.group], [
        PaletteGroup.characters,
        PaletteGroup.mods,
        PaletteGroup.actions,
      ], reason: 'an empty group is not drawn');
      expect(results.noResults, isFalse);
    });
  });

  group('matching', () {
    test('every word must match, in any order, at word starts only', () {
      final mods = [..._board, _mod('EllenMaidOutfit', 'ellen')];

      expect(_modIds(_search('maid winter', mods)), ['Winter Maid Uniform']);
      expect(_modIds(_search('winter maid', mods)), ['Winter Maid Uniform']);
      expect(_modIds(_search('maid', mods)), containsAll(['Winter Maid Uniform', 'EllenMaidOutfit']));
      final inside = _search('aid', mods);
      expect(_modIds(inside), isEmpty, reason: 'nothing matches inside a word');
      expect(inside.noResults, isTrue);
      expect(inside.searchGameBanana, isTrue);
    });

    test('punctuation and other scripts: separators of any kind, a bracketed query, a Cyrillic name', () {
      final mods = [
        _mod('Ellen+Maid', 'ellen'),
        _mod('Ellen "Maid" Outfit', 'ellen'),
        _mod('[NSFW] Ellen Beach', 'ellen'),
        _mod('Святкова сукня', 'ellen'),
      ];
      expect(_modIds(_search('maid', mods)), ['Ellen "Maid" Outfit', 'Ellen+Maid']);
      expect(_modIds(_search('[nsfw]', mods)), ['[NSFW] Ellen Beach']);
      expect(_modIds(_search('сукня', mods)), ['Святкова сукня']);
      expect(_modIds(_search('СВЯТ', mods)), ['Святкова сукня'], reason: 'case is ignored in Cyrillic too');
    });

    test("a tag-only match shows the tag the word matches best", () {
      final results = _search('maid', [
        _mod('Bunny Suit', 'anby', tags: ['Maid Outfit', 'Maid']),
      ]);
      expect(_group(results, PaletteGroup.mods).cast<ModEntry>().single.tagShown, 'Maid');
    });

    test("a mod's name beats its character's line, which beats a tag, and a tag-only match shows the tag", () {
      final mods = [
        ..._board,
        _mod('Ellen Swimsuit', 'anby'),
        _mod('Bunny Suit', 'anby', tags: ['Ellen-inspired']),
      ];
      final results = _search('ell', mods);

      expect(_modIds(results), [
        'Ellen Swimsuit',
        'Winter Maid Uniform',
        'Shark Hoodie Recolor',
        'Beach Day',
        'Classic Long Skirt',
        'Bunny Suit',
      ]);
      final rows = _group(results, PaletteGroup.mods).cast<ModEntry>();
      expect(rows.last.tagShown, 'Ellen-inspired');
      expect(rows.first.tagShown, isNull);
      expect(rows.elementAt(1).tagShown, isNull, reason: 'a tag also matched does not show when the line did');
    });

    test('several characters offer no action; an alias finds its one character and offers them', () {
      final mods = [_mod('Coat', 'jane')];
      final a = _search('a', mods);
      expect(_characterIds(a).length, greaterThan(1));
      expect(_actionKinds(a).where(_contextual.contains), isEmpty);

      final alias = _search('janedoe', mods);
      expect(_characterIds(alias), ['jane']);
      expect(_modIds(alias), isEmpty, reason: 'a mod is matched by its line, "Jane Doe", not by the alias');
      expect(_actionKinds(alias), [PaletteActionKind.findOnGameBanana], reason: 'Turn on needs its mod to be a row');
    });

    test("a member's name finds the agent through the member, with the member's mods and no action", () {
      final mods = [
        _mod('Robe', 'sunbringer', line: 'Sunbringer · Eldreda', active: true),
        _mod('Gloves', 'sunbringer', line: 'Sunbringer · Lindverne'),
      ];
      final results = _search('eldreda', mods);

      final rows = _group(results, PaletteGroup.characters).cast<CharacterEntry>();
      expect(rows.map((r) => r.groupId), ['sunbringer']);
      expect(rows.single.viaMemberOnly, isTrue);
      expect(_modIds(results), ['Robe']);
      expect(_actionKinds(results).where(_contextual.contains), isEmpty);

      final both = _search('sunbringer eldreda', mods);
      expect(_group(both, PaletteGroup.characters).cast<CharacterEntry>().single.viaMemberOnly, isTrue);
      expect(_actionKinds(both).where(_contextual.contains), isEmpty, reason: 'a query naming a member offers none');

      final own = _search('sunbringer', mods);
      expect(_group(own, PaletteGroup.characters).cast<CharacterEntry>().single.viaMemberOnly, isFalse);
      expect(_actionKinds(own), contains(PaletteActionKind.findOnGameBanana));
    });

    test('a Settings section matches on its whole row, and only when the query names the section', () {
      List<Object> pages(String query) => [
        for (final entry in _group(_search(query, _board), PaletteGroup.pages)) (entry as PageEntry).page,
      ];
      expect(pages('storage'), ['settings.storage']);
      expect(pages('settings storage'), ['settings.storage'], reason: 'its own label finds it');
      expect(pages('settings'), ['Settings'], reason: 'not every section');
    });
  });

  group('actions only', () {
    test('">" lists the global actions alone, filtered by what follows', () {
      final all = _search('>', _board);
      expect([for (final g in all.groups) g.group], [PaletteGroup.actions]);
      expect(_actionKinds(all), [for (final a in _globals) a.kind]);

      final launch = _search('> launch', _board);
      expect(_actionKinds(launch), [PaletteActionKind.launchGame]);

      final ell = _search('>ell', _board);
      expect(_actionKinds(ell), isEmpty, reason: 'no character row, so no contextual action');

      final none = _search('>zz', _board);
      expect(none.groups, isEmpty);
      expect(none.searchGameBanana, isFalse);
    });

    test('a query without ">" lists the global actions it matches', () {
      expect(_actionKinds(_search('launch', _board)), [PaletteActionKind.launchGame]);
    });
  });

  group('caps', () {
    test('eight mods and eight pages at most', () {
      final mods = [for (var i = 0; i < 12; i++) _mod('Ellen look $i', 'anby')];
      expect(_modIds(_search('ellen look', mods)).length, 8);

      final pages = [for (var i = 0; i < 10; i++) PalettePageItem(page: i, label: 'Page $i')];
      expect(_group(_search('page', mods, pages: pages), PaletteGroup.pages).length, 8);
    });

    test('five characters at most, those with mods first', () {
      final mods = [_mod('Coat', 'soukaku')];
      final rows = _characterIds(_search('s', mods));
      expect(rows.length, 5);
      expect(rows.first, 'soukaku');
    });
  });

  group('the empty query', () {
    test('lists three favourites, the one that is on first, every page and the global actions', () {
      final mods = [
        _mod('Echo', 'ellen', favorite: true),
        _mod('Delta', 'ellen', favorite: true),
        _mod('Charlie', 'ellen', favorite: true),
        _mod('Bravo', 'ellen', favorite: true),
        _mod('Zulu', 'ellen', favorite: true, active: true),
        // An update doesn't raise a favourite: on first, then A to Z.
        _mod('Yankee', 'ellen', favorite: true, update: true),
        _mod('Alpha', 'ellen'),
      ];
      final results = _search('  ', mods);

      expect([for (final g in results.groups) g.group], [
        PaletteGroup.favorites,
        PaletteGroup.pages,
        PaletteGroup.actions,
      ]);
      expect(_modIds(results, PaletteGroup.favorites), ['Zulu', 'Bravo', 'Charlie']);
      expect([for (final e in _group(results, PaletteGroup.pages)) (e as PageEntry).page], _pageLabels);
      expect(_actionKinds(results), [for (final a in _globals) a.kind]);
      expect(results.noResults, isFalse);
    });
  });

  group('the contextual actions', () {
    test('Turn off every mod is absent when a mod it turns off is not a row', () {
      final nine = [for (var i = 0; i < 9; i++) _mod('Look $i', 'ellen', active: true)];
      expect(_actionKinds(_search('ell', nine)), isNot(contains(PaletteActionKind.turnOffFor)));

      final pushedOut = [
        _mod('Beach Day', 'ellen', active: true),
        for (var i = 0; i < 8; i++) _mod('Ellen look $i', 'anby'),
      ];
      final results = _search('ell', pushedOut);
      expect(_modIds(results), isNot(contains('Beach Day')));
      expect(_actionKinds(results), [PaletteActionKind.findOnGameBanana]);
    });

    test('the bulk guards', () {
      expect(_actionKinds(_search('ell', _board, bulkBlocked: true)), [
        PaletteActionKind.turnOnFor,
        PaletteActionKind.findOnGameBanana,
      ]);
      expect(_actionKinds(_search('ell', _board, bulkRunning: true, bulkBlocked: true)), [
        PaletteActionKind.findOnGameBanana,
      ]);
    });

    test('Turn on is absent when none of the mods that are off is a row', () {
      final allOn = [for (final m in _board) _mod(m.name, 'ellen', active: true)];
      expect(_actionKinds(_search('ell', allOn)), [
        PaletteActionKind.findOnGameBanana,
        PaletteActionKind.turnOffFor,
      ]);
    });

    test('a category or Unassigned gets Turn on and Turn off but no Find', () {
      final mods = [
        _mod('Quiet Steps', 'cat_audio', active: true),
        _mod('Loud Steps', 'cat_audio'),
        _mod('Stray', 'unknown', active: true),
        _mod('Lost', 'unknown'),
      ];
      expect(_characterIds(_search('audio', mods)), ['cat_audio']);
      expect(_actionKinds(_search('audio', mods)), [PaletteActionKind.turnOnFor, PaletteActionKind.turnOffFor]);
      expect(_characterIds(_search('unassigned', mods)), ['unknown']);
      expect(_actionKinds(_search('unassigned', mods)), [PaletteActionKind.turnOnFor, PaletteActionKind.turnOffFor]);
    });
  });

  test('before the first read: characters, Find and Launch, and nothing the library holds', () {
    final tags = [(tag: 'Ellen-inspired', count: 1)].map((t) => PaletteTag(tag: t.tag, count: t.count)).toList();
    final results = _search('ell', _board, tags: tags, libraryRead: false);
    expect(_characterIds(results), ['ellen']);
    expect(_group(results, PaletteGroup.mods), isEmpty);
    expect(_group(results, PaletteGroup.tags), isEmpty);
    expect(_actionKinds(results), [PaletteActionKind.findOnGameBanana]);

    expect(_actionKinds(_search('', _board, libraryRead: false)), [PaletteActionKind.launchGame]);
  });

  test('tags rank by how many mods carry them, then A to Z', () {
    final tags = [
      const PaletteTag(tag: 'Outfit', count: 2),
      const PaletteTag(tag: 'outdoors', count: 2),
      const PaletteTag(tag: 'Out of place', count: 5),
      const PaletteTag(tag: 'Outline', count: 1),
    ];
    final results = _search('out', _board, tags: tags);
    expect([for (final e in _group(results, PaletteGroup.tags)) (e as TagEntry).tag], [
      'Out of place',
      'outdoors',
      'Outfit',
    ]);
  });

  test('highlights merge where they overlap or touch', () {
    expect(paletteHighlights('Ellen Joe', ['el', 'ell']), [(start: 0, end: 3)]);
    expect(paletteHighlights('Winter Maid Uniform', ['maid', 'winter']), [(start: 0, end: 6), (start: 7, end: 11)]);
    expect(paletteHighlights('EllenMaid', ['ellen', 'maid']), [(start: 0, end: 9)]);
    expect(paletteHighlights('Belle', ['ell']), isEmpty);
  });
}
