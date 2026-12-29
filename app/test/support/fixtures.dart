import 'dart:convert';
import 'dart:io';

import 'package:zenith/models/gamebanana/gamebanana.dart';
import 'package:zenith/services/gamebanana/character_skins_tree.dart';

/// Loads a checked-in API response from `test/fixtures/`.
///
/// These are **real captured responses**, not hand-written mocks. GameBanana's
/// `apiv13` is undocumented and discoverable only by probing, so a fixture is
/// the only thing that keeps the parser honest about field names and shapes
/// that nobody can look up. Re-capture with curl if the API shifts; don't
/// hand-edit them to make a test pass.
///
/// Captured from **apiv13** on 2026-08-15, pretty-printed for reviewability —
/// only whitespace differs from the wire bytes. The withheld pair,
/// `mod_multi_withheld_581980` and `mod_profile_withheld_581980`, on 2026-10-20.
/// The Browse enrichment pair on 2026-10-21, both `Mod/Multi` with
/// `_csvProperties=_idRow,_nDownloadCount,_aCategory,_aFiles`: `mod_multi_enrich_p1`
/// for the ids of `mod_index_p1`, and `mod_multi_enrich_newest` for a page of
/// `Generic_Newest` plus the withheld mod 581980. The creator page's pair on 2026-10-21, both `Mod/Index` with
/// `_aFilters[Generic_Submitter]`, `_sSort=Generic_Newest&_nPerpage=50&_nPage=1`: `mod_index_submitter_2307694`
/// (Exce, 24 mods across 20 characters and two Bangboo skins) and `mod_index_submitter_3549585` (summersby, UI and
/// Other/Misc mods filed directly under the root).
/// The Character Skins tree on 2026-12-02, both `Mod/Categories` with `_sSort=a_to_z`: `categories_30305` (its 67
/// children, Sunbringer the only one with children of its own) and `categories_52084` (Sunbringer's three member
/// categories). Sunbringer's mods the same day: the profiles `mod_profile_749518` (filed under Eldreda Sunbringer) and
/// `mod_profile_749447` (filed under Sunbringer itself), the `Mod/Index` listings of `Generic_Category` 52084 and 52085
/// at `_nPerpage=50` (`mod_index_cat_52084`, `mod_index_cat_52085`), and the two mods' `Mod/Multi` records asking
/// `_aCategory` beside `_aRootCategory` (`mod_multi_rootcat_749518_749447`) or `_aSuperCategory`
/// (`mod_multi_supercat_749518_749447`). `mod_multi_sunbringer_15` is the same day's `Mod/Multi` for the 15 mods listed
/// under 52084, asking `_idRow,_sName,_tsDateAdded,_aCategory,_aFiles`.
/// The release-group set on 2026-12-11 and 12: `mod_updates_715645` and `mod_updates_537466` (`Mod/<id>/Updates` with
/// the default page of 5, 537466's the first 5 of its 37 posts), with 715645's profile `mod_profile_715645`;
/// `mod_updates_<id>` for 594083, 638693, 641286, 750357 and 753718, each at `_nPerpage=50`, which holds each feed
/// whole; `file_<id>`, the `File/<id>` records of six deleted files; and `mod_multi_594083_638693`, those two mods'
/// records out of a `Mod/Multi` batch, unchanged.
/// The addons' pages on 2026-12-28, each a `Mod/<id>/ProfilePage`: `addon_page_531649` (RabbitFX),
/// `addon_page_527935` (Censor Remover), `addon_page_553291` (HideUID), `addon_page_600543` (Agent Viewer) and
/// `addon_page_565870` (Universal Hide UI).
///
/// Two things to know before re-capturing:
///
/// - **Match the original request, not just the endpoint.** `mod_index_p1` is
///   `_sSort=Generic_MostLiked&_nPerpage=5`; capturing it under a different sort
///   silently changes the *content mix*, and `content_filter_test` reads this
///   fixture as evidence that a ZZZ listing skews adult.
/// - **`error_no_such_route` is deliberately still an apiv11 capture.** apiv13
///   answers an unrecognised route with a `200` and an HTML error page rather
///   than the JSON envelope, so there is nothing equivalent to capture — while
///   the shape it holds is still live, because a missing *mod* (the case that
///   actually reaches users) still returns `404` with this exact envelope.
String loadFixture(String relativePath) {
  final file = File('test/fixtures/$relativePath');
  if (!file.existsSync()) {
    throw StateError(
      'Missing fixture: ${file.path}\n'
      '(tests run with the package root as the working directory)',
    );
  }
  return file.readAsStringSync();
}

/// Shorthand for the GameBanana fixture directory.
String loadGbFixture(String name) => loadFixture('gamebanana/$name.json');

/// The Character Skins tree as captured: `categories_30305`, with Sunbringer's `categories_52084` under 52084.
CharacterSkinsTree capturedCharacterSkinsTree() => CharacterSkinsTree(
  agents: capturedCategoryChildren(kCharacterSkinsCategoryId),
  membersOf: {52084: capturedCategoryChildren(52084)},
);

/// The children of category [id] as captured, for `categoryChildrenProvider`: Character Skins' and Sunbringer's, and
/// none for any other category.
List<GbCategoryNode> capturedCategoryChildren(int id) => switch (id) {
  kCharacterSkinsCategoryId => parseBareList(loadGbFixture('categories_30305'), GbCategoryNode.fromJson),
  52084 => parseBareList(loadGbFixture('categories_52084'), GbCategoryNode.fromJson),
  _ => const <GbCategoryNode>[],
};

/// One mod's record out of the captured `Mod/Multi` batch, as the bare array a
/// single-id request answers with.
///
/// Sliced from `mod_multi_files` rather than captured again, because a batch
/// record and a one-id record are the same shape — verified against the live API
/// — and re-capturing would mean two files to keep in step. **Still real data**:
/// nothing here builds a record, it only narrows the array.
///
/// This is the shape a per-mod check sees (`fetchModRecord`), and it differs from
/// a profile in the one way that matters: `_aFiles` is the union of current and
/// archived, flagged by `_bIsArchived`.
///
/// [batch] names another captured `Mod/Multi` batch, such as `mod_multi_sunbringer_15`.
String gbMultiRecordFixture(int modId, {String batch = 'mod_multi_files'}) {
  final decoded = jsonDecode(loadGbFixture(batch));
  if (decoded is! List) {
    throw StateError('$batch is not a bare array');
  }
  final record = decoded.firstWhere(
    (r) => r is Map && r['_idRow'] == modId,
    orElse: () => throw StateError(
      '$batch holds no record for mod $modId — '
      'capture it into that batch rather than writing one by hand',
    ),
  );
  return jsonEncode([record]);
}

/// A one-page search whose results are the `mod_multi_files` mods [modIds].
///
/// For a test that picks a search result and goes on to fetch that mod's record:
/// the captured `search_ellen` lists mods this batch holds no record for, and
/// `fetchModRecord` refuses a record carrying another mod's id. Only the id and
/// the captured name are carried over, which is all a result row needs to be
/// shown and picked; the search parser itself is tested against `search_ellen`.
String gbSearchOfMultiRecords(List<int> modIds) {
  final records = [
    for (final id in modIds)
      jsonDecode(gbMultiRecordFixture(id)).single as Map<String, dynamic>,
  ];
  return jsonEncode({
    '_aMetadata': {'_nRecordCount': records.length, '_bIsComplete': true},
    '_aRecords': [
      for (final record in records)
        {'_idRow': record['_idRow'], '_sName': record['_sName']},
    ],
  });
}
