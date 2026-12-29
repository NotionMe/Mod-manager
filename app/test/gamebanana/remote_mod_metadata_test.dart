import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/gamebanana/gamebanana.dart';
import 'package:zenith/services/gamebanana/character_skins_tree.dart';
import 'package:zenith/services/gamebanana/remote_mod_metadata.dart';
import 'package:zenith/utils/categories.dart';
import 'package:zenith/utils/zzz_characters.dart';

import '../support/fixtures.dart';

/// What a mod page is worth to a freshly-installed mod's sidecar.
///
/// Driven by real captured profiles rather than hand-written maps, because every
/// judgement in this unit is a judgement about what GameBanana actually sends —
/// and two of those fields do not send what a reader would assume: tags are
/// `{_sTitle, _sValue}` objects on a profile, and only the *cover* publishes a
/// small variant.
void main() {
  GbMod profile(String name) => GbMod.fromJson(parseObject(loadGbFixture(name)))!;
  List<GbMod> listing(String name) => parseEnvelope(loadGbFixture(name), GbMod.fromJson).records;
  List<GbMod> multi(String name) => parseBareList(loadGbFixture(name), GbMod.fromJson);
  GbMod withId(List<GbMod> mods, int id) => mods.singleWhere((m) => m.idRow == id);
  final tree = capturedCharacterSkinsTree();

  group('description', () {
    test('is converted out of HTML into the markdown we store', () {
      final remote = RemoteModMetadata.fromMod(profile('mod_profile_tagged'), tree: tree);

      expect(remote.description, isNotNull);
      // The source really is HTML — pinning that keeps this test honest if the
      // fixture is ever re-captured against a changed API.
      expect(profile('mod_profile_tagged').text, contains('<'));
      expect(remote.description, isNot(contains('<br>')));
      expect(remote.description, isNot(contains('<h1')));
    });

    test('is null rather than empty when the page has no text', () {
      final remote = RemoteModMetadata.fromMod(const GbMod(idRow: 1), tree: tree);
      expect(remote.description, isNull);
      expect(remote.tags, isEmpty);
      expect(remote.characterId, isNull);
      expect(remote.imageUrls, isEmpty);
      // Genuinely empty: which mod this is does not come through here at all —
      // the install writes it into the origin block, and the link every surface
      // shows is derived from that. So a page with nothing on it contributes
      // nothing, and no sidecar is written for it.
      expect(remote.isEmpty, isTrue);
    });
  });

  group('author', () {
    test('is the submitter\'s display name on a real profile', () {
      final mod = profile('mod_profile_tagged');

      expect(mod.submitter?.name, isNotNull, reason: 'the fixture names its submitter');
      expect(RemoteModMetadata.fromMod(mod, tree: tree).author, mod.submitter!.name!.trim());
    });

    test('is null when the page names no one', () {
      expect(RemoteModMetadata.fromMod(const GbMod(idRow: 1), tree: tree).author, isNull);
    });
  });

  group('tags', () {
    test('keeps an author tag, flattened to "title: value"', () {
      // The live profile shape, probed directly. Authors fill both halves
      // freely: "Ellen" / "Chained school uniforms".
      final mod = GbMod.fromJson({
        '_idRow': 531275,
        '_aTags': [
          {'_sTitle': 'Ellen', '_sValue': 'Chained school uniforms'},
        ],
      })!;

      expect(RemoteModMetadata.fromMod(mod, tree: tree).tags,
          ['Ellen: Chained school uniforms']);
    });

    test('drops the "Software Used" credit family', () {
      // Every tag this real profile carries is that family, so the whole list
      // goes — which is the point: they name the author's toolchain, and the
      // tag list drives the library's filter chips.
      final mod = profile('mod_profile_tagged');
      expect(mod.tags, hasLength(3));
      expect(mod.tags.first, startsWith('Software Used'));

      expect(RemoteModMetadata.fromMod(mod, tree: tree).tags, isEmpty);
    });

    test('drops a credit tag that arrived with no value', () {
      // `gbTags` emits a bare title when `_sValue` is missing, so this reaches the
      // filter with no colon to split on — and a rule keyed on the colon lets it
      // straight through into the toolbar's filter chips.
      final mod = GbMod.fromJson({
        '_idRow': 1,
        '_aTags': [
          {'_sTitle': 'Software Used'},
        ],
      })!;
      expect(mod.tags, ['Software Used']);

      expect(RemoteModMetadata.fromMod(mod, tree: tree).tags, isEmpty);
    });

    test('a colon inside a kept tag is not mistaken for the credit prefix', () {
      final mod = GbMod.fromJson({
        '_idRow': 1,
        '_aTags': ['ratio 16:9', 'software used: Blender'],
      })!;

      // Case-insensitive on the *title* only, so "ratio 16:9" survives.
      expect(RemoteModMetadata.fromMod(mod, tree: tree).tags, ['ratio 16:9']);
    });
  });

  group('character', () {
    test('comes from the category, which is where the author filed it', () {
      expect(RemoteModMetadata.fromMod(profile('mod_profile_rated'), tree: tree).characterId,
          'ellen');
      expect(RemoteModMetadata.fromMod(profile('mod_profile_tagged'), tree: tree).characterId,
          'jane');
    });

    test("is the app's own Misc category for a mod filed under Other/Misc", () {
      expect(RemoteModMetadata.fromMod(profile('mod_profile_531649'), tree: tree).characterId, 'cat_misc');
    });

    test('every live character category maps to a roster id', () {
      // The canary for this whole approach. If GameBanana adds a character whose
      // category name our roster doesn't know, this fails and says which — far
      // better than silently tagging nothing.
      final categories = parseBareList(
          loadGbFixture('categories_30305'), GbCategoryNode.fromJson);
      expect(categories, hasLength(67));

      final unmapped = <String>[];
      for (final category in categories) {
        final id = detectCharacterId(category.name ?? '');
        if (id == null || characterById(id) == null) {
          unmapped.add(category.name ?? '<unnamed>');
        }
      }
      expect(unmapped, isEmpty);
    });

    test('749518 files under Eldreda from a profile, a listing and Mod/Multi', () {
      // The same mod as each response spells it: a profile names 52085 under 52084, a listing names "Eldreda
      // Sunbringer" under Character Skins with its id only in the url, and Multi either parent.
      final records = [
        profile('mod_profile_749518'),
        withId(listing('mod_index_cat_52085'), 749518),
        withId(multi('mod_multi_rootcat_749518_749447'), 749518),
        withId(multi('mod_multi_supercat_749518_749447'), 749518),
      ];
      for (final mod in records) {
        expect(RemoteModMetadata.filingForMod(mod, tree: tree), (characterId: 'sunbringer', member: 'eldreda'));
        expect(RemoteModMetadata.characterIdForMod(mod, tree: tree), 'sunbringer');
      }
    });

    test('749447 files under the whole agent from all three', () {
      final records = [
        profile('mod_profile_749447'),
        withId(listing('mod_index_cat_52084'), 749447),
        withId(multi('mod_multi_rootcat_749518_749447'), 749447),
        withId(multi('mod_multi_supercat_749518_749447'), 749447),
      ];
      for (final mod in records) {
        expect(RemoteModMetadata.filingForMod(mod, tree: tree), (characterId: 'sunbringer', member: null));
      }
    });

    test("UI and Misc mods file under the app's own categories, and Bangboo mods stay unfiled", () {
      final ofSubmitter = listing('mod_index_submitter_3549585');
      final expected = <GbMod, String?>{
        for (final mod in listing('mod_index_submitter_2307694'))
          if (mod.typeCategoryId == kBangbooSkinsCategoryId) mod: null,
        for (final mod in ofSubmitter)
          if (mod.typeCategoryId == kUiCategoryId) mod: 'cat_ui' else if (mod.typeCategoryId == kMiscCategoryId) mod: 'cat_misc',
        profile('mod_profile_531649'): 'cat_misc',
        // A child of UI, as a profile names it.
        const GbMod(
          idRow: 1,
          category: GbCategoryRef(idRow: 30396, name: 'Character UI'),
          superCategory: GbCategoryRef(idRow: kUiCategoryId, name: 'UI'),
        ): 'cat_ui',
      };
      expect(expected, hasLength(11));
      for (final MapEntry(key: mod, value: id) in expected.entries) {
        final filing = id == null ? null : (characterId: id, member: null);
        expect(RemoteModMetadata.filingForMod(mod, tree: tree), filing, reason: 'mod ${mod.idRow}');
        expect(RemoteModMetadata.filingForMod(mod, tree: CharacterSkinsTree.empty), filing, reason: 'mod ${mod.idRow}');
        if (id != null) expect(isBuiltInCategory(id), isTrue, reason: id);
      }
    });

    test('without the tree a listing record still finds the agent', () {
      final listing749518 = withId(listing('mod_index_cat_52085'), 749518);
      expect(
        RemoteModMetadata.filingForMod(listing749518, tree: CharacterSkinsTree.empty),
        (characterId: 'sunbringer', member: null),
      );
    });

    test('fromMod carries the member', () {
      expect(RemoteModMetadata.fromMod(profile('mod_profile_749518'), tree: tree).characterMember, 'eldreda');
      final whole = RemoteModMetadata.fromMod(profile('mod_profile_749447'), tree: tree);
      expect((whole.characterId, whole.characterMember), ('sunbringer', null));
    });

    test('no root category is mistaken for a character', () {
      // The other half of the canary: a false positive here would tag every UI
      // or Bangboo mod as somebody's skin.
      final roots =
          parseBareList(loadGbFixture('categories_root'), GbCategoryNode.fromJson);
      for (final root in roots) {
        expect(detectCharacterId(root.name ?? ''), isNull,
            reason: 'root category "${root.name}" matched a character');
      }
    });
  });

  group('images', () {
    test('takes the gallery in order, capped, at full size', () {
      final mod = profile('mod_profile_rated');
      expect(mod.images.length, greaterThan(RemoteModMetadata.maxImages));

      final urls = RemoteModMetadata.fromMod(mod, tree: tree).imageUrls;
      expect(urls, hasLength(RemoteModMetadata.maxImages));
      expect(urls.first.toString(), mod.images.first.fullUrl);
      // Full size, not a ladder rung: measured, 112 of 132 captured gallery
      // images publish nothing between `_sFile100` and the original, so asking
      // for a mid-size variant would shrink only the cover.
      expect(urls.first.toString(), isNot(contains('530-')));
    });

    test('every url is absolute http(s)', () {
      for (final url in RemoteModMetadata.fromMod(profile('mod_profile_tagged'), tree: tree)
          .imageUrls) {
        expect(url.isAbsolute, isTrue);
        expect(url.scheme, anyOf('http', 'https'));
      }
    });

    test('an image with no base url is dropped rather than fetched', () {
      // `_sBaseUrl` missing leaves a bare filename, which parses fine as a
      // relative Uri and would be requested as garbage.
      final mod = GbMod.fromJson({
        '_idRow': 1,
        '_aPreviewContent': {
          'screenshots': [
            {'_sFile': 'orphan.jpg'},
            {'_sBaseUrl': 'https://images.gamebanana.com/x', '_sFile': 'ok.jpg'},
          ],
        },
      })!;

      expect(RemoteModMetadata.fromMod(mod, tree: tree).imageUrls.map((u) => '$u'),
          ['https://images.gamebanana.com/x/ok.jpg']);
    });
  });
}
