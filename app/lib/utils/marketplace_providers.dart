/// Riverpod state for the native GameBanana browser.
///
/// Kept out of `state_providers.dart` on purpose. That file is the registry for
/// **app-wide** state (tab, theme, locale, the mod library); everything here is
/// one screen's browsing session, and folding a dozen more providers into the
/// central registry would make the thing nobody can skim. The settings that *are*
/// app-wide — the content filter, the sort, Hide installed — stay over there,
/// hydrated from config at startup like the others.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_riverpod/misc.dart';

import '../models/gamebanana/gamebanana.dart';
import '../services/gamebanana/character_skins_tree.dart';
import '../services/gamebanana/gamebanana_client.dart';
import '../services/gamebanana/gamebanana_endpoints.dart';
import '../services/log/logger.dart';
import 'category_agents.dart';
import 'gamebanana_url.dart';
import 'member_tabs.dart';
import 'state_providers.dart';
import 'zzz_characters.dart';

export '../models/gamebanana/gb_category.dart' show kCharacterSkinsCategoryId;
export '../services/gamebanana/character_skins_tree.dart' show CharacterSkinsTree, ModFiling;

final Logger _log = Logger('install');

/// The type chips' short labels, by root category id, in the chips' order. A root this map doesn't know shows its live name, after these.
const Map<int, String> kTypeChipLabelKeys = {
  kCharacterSkinsCategoryId: 'marketplace.type_character',
  kBangbooSkinsCategoryId: 'marketplace.type_bangboo',
  kUiCategoryId: 'marketplace.type_ui',
  kMiscCategoryId: 'marketplace.type_misc',
};

/// The sorts the Sort menu offers, in its order. `latestComment` is a valid `_sSort` the menu leaves out.
const List<GbModSort> kMarketplaceSorts = [
  GbModSort.newest,
  GbModSort.oldest,
  GbModSort.mostLiked,
  GbModSort.mostDownloaded,
  GbModSort.mostViewed,
  GbModSort.latestModified,
];

/// A character picked in the character chip: a Character Skins child, by id, with GameBanana's name for it.
@immutable
class MarketplaceCharacter {
  const MarketplaceCharacter(this.id, this.name);

  /// The character of the Character Skins child [node], named `#id` when GameBanana gives it no name.
  MarketplaceCharacter.ofNode(GbCategoryNode node) : this(node.idRow, node.name ?? '#${node.idRow}');

  final int id;
  final String name;

  /// The name shown: the Library's for a known agent ([shownCategoryName]).
  String get shownName => shownCategoryName(name)!;

  @override
  bool operator ==(Object other) => other is MarketplaceCharacter && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);
}

/// Which of a picked agent's mods the grid shows, for an agent with members (`docs/agent-members.md` §9): a member's
/// category, or with a null [categoryId] the mods filed under the agent itself, without its members'. No member is
/// Everything, the agent's whole category.
@immutable
class MarketplaceMember {
  const MarketplaceMember(this.categoryId, this.label);

  final int? categoryId;

  /// The member's name. Empty for the whole agent, whose word depends on the language and the number of members.
  final String label;

  @override
  bool operator ==(Object other) => other is MarketplaceMember && other.categoryId == categoryId && other.label == label;

  @override
  int get hashCode => Object.hash(categoryId, label);
}

/// Everything that identifies the listing the grid shows.
///
/// One `Mod/Index` listing, whatever is set: the search text is a filter on the
/// title beside the category and sort, not a different listing. The site-wide
/// search endpoint matches any one word in any field, so a full title returned
/// hundreds of unrelated mods where the site's own name filter returns one.
///
/// The chips are two fields, the type and the character, so the filter bar can draw both, while the request takes
/// one category: the member's when one is picked, else the character's, else the type's ([categoryId]).
///
/// Immutable and value-equal, which [MarketplaceQueryController] compares on: setting a query equal to the current
/// one, such as re-picking the current sort or re-submitting the same search, changes nothing.
@immutable
class MarketplaceQuery {
  const MarketplaceQuery({
    this.text = '',
    this.typeId,
    this.character,
    this.member,
    this.sort = kDefaultMarketplaceSort,
  });

  /// The submitted search text, matched anywhere in a mod's title. Empty means
  /// no name filter.
  final String text;

  /// The type chip that is on: a root category id, or null for every mod.
  final int? typeId;

  /// The character picked in the character chip. Set only with [typeId] on Character Skins.
  final MarketplaceCharacter? character;

  /// Which of the picked agent's mods are shown, or null for Everything. Set only with [character].
  final MarketplaceMember? member;

  final GbModSort sort;

  bool get hasText => text.isNotEmpty;

  /// The `Generic_Category` the request sends.
  int? get categoryId => member?.categoryId ?? character?.id ?? typeId;

  /// Whether the grid shows only the mods filed under the agent itself, which no one category holds: its category
  /// lists its members' mods too ([fetchMarketplaceResults]).
  bool get wholeAgentOnly => member != null && member!.categoryId == null;

  MarketplaceQuery withText(String text) =>
      MarketplaceQuery(text: text, typeId: typeId, character: character, member: member, sort: sort);

  MarketplaceQuery withSort(GbModSort sort) =>
      MarketplaceQuery(text: text, typeId: typeId, character: character, member: member, sort: sort);

  /// Shows [member] of the picked agent, or Everything with null.
  MarketplaceQuery withMember(MarketplaceMember? member) =>
      MarketplaceQuery(text: text, typeId: typeId, character: character, member: member, sort: sort);

  /// Turns [typeId] on, or every type off with null. Any type but Character Skins clears the character, and any
  /// type clears the member.
  MarketplaceQuery withType(int? typeId) => MarketplaceQuery(
    text: text,
    typeId: typeId,
    character: typeId == kCharacterSkinsCategoryId ? character : null,
    sort: sort,
  );

  /// Picks [character], which turns Character Skins on, or clears it with null and leaves the type as it is. Either
  /// way the member goes: it belongs to the character it was picked for.
  MarketplaceQuery withCharacter(MarketplaceCharacter? character) => MarketplaceQuery(
    text: text,
    typeId: character == null ? typeId : kCharacterSkinsCategoryId,
    character: character,
    sort: sort,
  );

  /// The grid filtered by a mod page's category link: an agent's category picks that agent, a member's category
  /// ([tree]) picks its agent with that member, a root turns its type on, and a child of another root, which no chip
  /// names, turns its root on. Anything but a character clears the character, Character Skins itself included,
  /// since the link names the whole category.
  MarketplaceQuery showingCategory({
    required int id,
    String? name,
    int? parentId,
    CharacterSkinsTree tree = CharacterSkinsTree.empty,
  }) {
    if (tree.agentNodeOf(id) case final agent?) {
      final picked = withCharacter(MarketplaceCharacter.ofNode(agent));
      if (agent.idRow == id) return picked;
      final filing = tree.filingOf(id);
      final label = memberOf(filing?.characterId, filing?.member)?.name ?? name ?? '#$id';
      return picked.withMember(MarketplaceMember(id, label));
    }
    if (parentId == kCharacterSkinsCategoryId && id != parentId) {
      return withCharacter(MarketplaceCharacter(id, name ?? '#$id'));
    }
    return MarketplaceQuery(text: text, typeId: parentId != null && parentId != id ? parentId : id, sort: sort);
  }

  @override
  bool operator ==(Object other) =>
      other is MarketplaceQuery &&
      other.text == text &&
      other.typeId == typeId &&
      other.character == character &&
      other.member == member &&
      other.sort == sort;

  @override
  int get hashCode => Object.hash(text, typeId, character, member, sort);
}

/// Raised when Browse's search is set from outside its box, so the box shows the search even when the query's text is
/// unchanged and the box holds an edit not yet submitted.
final marketplaceSearchSetProvider = StateProvider<int>((ref) => 0);

/// Sets Browse's search to [text] from outside its box, the chips and the sort kept, and has the box show it: the
/// command palette's Search GameBanana.
void setMarketplaceSearch(ProviderContainer container, String text) {
  final query = container.read(marketplaceQueryProvider.notifier);
  query.state = query.state.withText(text);
  container.read(marketplaceSearchSetProvider.notifier).state++;
}

/// Opens Browse on [characterId]'s mods, the grid filtered to that agent and, for an agent with members, to [tab]:
/// what the Library's Find mods does. The search text goes, since it would hide some of them; the sort stays.
///
/// Browse opens at once. With the Character Skins tree loaded the filter is set in the same step; while it loads,
/// Browse opens unfiltered and the filter is set when the tree lands, as [afterCharacterSkinsTree] allows: not if
/// the user has changed the query or opened a page over the grid meanwhile, nor if a later press has come. Unassigned,
/// the built-in categories, an agent GameBanana has no category for, and any character while the tree can't be had
/// stay unfiltered. A tab whose group GameBanana has no category for opens on Everything, as does the whole agent's
/// tab for an agent with no member categories, whose category then holds only its own mods.
Future<void> showBrowseFor(ProviderContainer container, String characterId, {MemberTab? tab}) {
  final query = container.read(marketplaceQueryProvider.notifier);
  final unfiltered = MarketplaceQuery(sort: query.state.sort);
  MarketplaceQuery filtered(CharacterSkinsTree tree) => _browseQuery(unfiltered, tree, characterId, tab);
  final loaded = container.read(characterSkinsTreeProvider).value;
  query.state = loaded == null ? unfiltered : filtered(loaded);
  container.read(marketplaceSearchSetProvider.notifier).state++;
  container.read(marketplaceRoutesProvider.notifier).toGrid();
  container.read(destinationProvider.notifier).state = AppDestination.browse;
  return afterCharacterSkinsTree(container, (tree) => query.state = filtered(tree));
}

/// Runs [act] with the Character Skins tree: at once when it is loaded, and otherwise when it lands, or with
/// [CharacterSkinsTree.empty] when it can't be had. A run that waited happens only if Browse is as it was when the
/// wait began, the same query and the same pages over the grid, and no later call has begun since. So a user who
/// changes Browse meanwhile keeps what they made, and of two presses during one wait the later one wins.
Future<void> afterCharacterSkinsTree(ProviderContainer container, void Function(CharacterSkinsTree tree) act) async {
  final calls = container.read(_treeWaitsProvider.notifier);
  final call = ++calls.state;
  final loaded = container.read(characterSkinsTreeProvider).value;
  if (loaded != null) {
    act(loaded);
    return;
  }

  final query = container.read(marketplaceQueryProvider);
  final pages = container.read(marketplaceRoutesProvider);
  final tree = await characterSkinsTreeOrEmpty(container);
  if (calls.state != call) return;
  if (container.read(marketplaceQueryProvider) != query) return;
  if (!listEquals(container.read(marketplaceRoutesProvider), pages)) return;
  act(tree);
}

/// The number of the latest [afterCharacterSkinsTree] call, so a call that waited can tell a later one has begun.
final _treeWaitsProvider = StateProvider<int>((ref) => 0);

/// [base] filtered to [characterId]'s agent and [tab]'s group, as far as [tree] has categories for them.
MarketplaceQuery _browseQuery(MarketplaceQuery base, CharacterSkinsTree tree, String characterId, MemberTab? tab) {
  final agentCategory = tree.agentCategoryFor(characterId);
  final agent = tree.agentNodeOf(agentCategory);
  if (agentCategory == null || agent == null) return base;
  return base
      .withCharacter(MarketplaceCharacter.ofNode(agent))
      .withMember(_browseMember(tree, characterId, agentCategory, tab));
}

MarketplaceMember? _browseMember(CharacterSkinsTree tree, String characterId, int agentCategory, MemberTab? tab) {
  switch (tab?.kind) {
    case MemberTabKind.whole when tree.memberCategories(agentCategory).isNotEmpty:
      return const MarketplaceMember(null, '');
    case MemberTabKind.member:
      final member = tab!.member!;
      final category = tree.memberCategoryFor(characterId, member);
      return category == null ? null : MarketplaceMember(category, memberOf(characterId, member)?.name ?? member);
    default:
      return null;
  }
}

/// What the results grid is currently asking for.
///
/// Starts on the user's saved sort (`marketplaceSortProvider`, hydrated from
/// config at startup) rather than a hardcoded one, which is what makes the choice
/// survive a restart. Read, not watched: this is a starting value, and re-creating
/// the whole query — losing the chips and the search — because a preference
/// changed would be wrong.
final marketplaceQueryProvider = StateNotifierProvider<MarketplaceQueryController, MarketplaceQuery>((ref) {
  return MarketplaceQueryController(MarketplaceQuery(sort: ref.read(marketplaceSortProvider)));
});

/// Holds the query and tells its listeners only when it changes by value, so an equal query neither restarts the
/// listing at page 1 nor scrolls the grid to the top.
class MarketplaceQueryController extends StateController<MarketplaceQuery> {
  MarketplaceQueryController(super.state);

  @override
  bool updateShouldNotify(MarketplaceQuery old, MarketplaceQuery current) => old != current;
}

/// Runs one page of a query against the client.
///
/// [refresh] issues the identical request with the cache bypassed. Without that, refresh is a no-op: invalidating
/// the listing re-runs this, the client's 10-minute response cache answers from memory, and the byte-identical page
/// comes back, so for up to ten minutes the button would do nothing at all.
Future<GbPage<GbMod>> fetchMarketplaceResults(
  GameBananaClient client,
  MarketplaceQuery query, {
  int page = 1,
  bool refresh = false,
}) {
  if (gameBananaModIdFromText(query.text) case final modId?) {
    return _lookUpMod(client, modId, refresh: refresh);
  }
  if (query.character case final agent? when query.wholeAgentOnly) {
    if (page > 1) return Future.value(const GbPage<GbMod>(records: [], isComplete: true));
    return _wholeAgent(client, query, agent.id, refresh: refresh);
  }
  return client.browseMods(
    categoryId: query.categoryId,
    name: query.text,
    sort: query.sort,
    page: page,
    refresh: refresh,
  );
}

/// The whole agent's listing reads its category in at most this many requests of `_nPerpage`'s cap, 50, so 1000 of
/// the category's mods.
const int kWholeAgentMaxRequests = 20;

/// The mods filed under the agent [agentId] itself, as one complete page.
///
/// GameBanana has no filter for a category without its children: the agent's category lists its members' mods too.
/// So every page of it is read and only the records whose own category (`_aSubCategory`) is the agent's are kept.
/// Served as one page, the count it shows is what is kept, where paging the filtered listing would count the
/// members' mods too (`docs/gamebanana-api.md`).
Future<GbPage<GbMod>> _wholeAgent(
  GameBananaClient client,
  MarketplaceQuery query,
  int agentId, {
  required bool refresh,
}) async {
  final kept = <GbMod>[];
  final seen = <int>{};
  for (var page = 1; page <= kWholeAgentMaxRequests; page++) {
    final batch = await client.browseMods(
      categoryId: agentId,
      name: query.text,
      sort: query.sort,
      page: page,
      perPage: GameBananaEndpoints.maxPerPage,
      // Past the cache after the first page, as every listing's later pages are.
      refresh: refresh || page > 1,
    );
    kept.addAll(_unseen(batch.records, seen).where((mod) => mod.subCategory?.idRow == agentId));
    if (_isLastPage(batch, seen.length)) break;
  }
  return GbPage(records: kept, recordCount: kept.length, perPage: kept.length, isComplete: true);
}

/// A pasted mod link or id shows that one mod as the whole result set.
///
/// The category and sort are ignored for it: an id names a mod outright, and
/// hiding it because a filter happens to be set would read as "not found".
/// A mod that does not exist any more, or belongs to another game, comes back
/// as an empty page rather than an error, so the grid shows "no mods found"
/// with the same clear-search action a fruitless name search gets.
Future<GbPage<GbMod>> _lookUpMod(GameBananaClient client, int modId, {required bool refresh}) async {
  const nothing = GbPage<GbMod>(records: [], recordCount: 0, isComplete: true);
  final GbMod mod;
  try {
    mod = await client.modProfile(modId, refresh: refresh);
  } on GbApiException catch (e) {
    if (e.isNotFound) return nothing;
    rethrow;
  }
  final ours = client.endpoints.gameId;
  if (ours != null && mod.gameId != null && mod.gameId != ours) return nothing;
  return GbPage(records: [mod], recordCount: 1, perPage: 1, isComplete: true);
}

/// Fetches page [page] (1-based) of [query], bypassing the client's cache with [refresh].
typedef MarketplacePageFetcher = Future<GbPage<GbMod>> Function(MarketplaceQuery query, int page, {bool refresh});

/// How the listing reaches GameBanana: [fetchMarketplaceResults] on the app's client. A test overrides it to hand
/// back pages without a network.
final marketplacePageFetcherProvider = Provider<MarketplacePageFetcher>((ref) {
  final client = ref.watch(gameBananaClientProvider);
  return (query, page, {refresh = false}) => fetchMarketplaceResults(client, query, page: page, refresh: refresh);
});

/// The pages of the listing loaded so far, for the grid's infinite scroll.
@immutable
class MarketplaceFeed {
  const MarketplaceFeed({required this.pages, required this.isComplete, this.loadingMore = false, this.loadMoreError});

  /// The first page of a listing.
  factory MarketplaceFeed.first(GbPage<GbMod> page) =>
      MarketplaceFeed(pages: [page.records], isComplete: _isLastPage(page, page.records.length));

  /// Each loaded page's records, in order. Kept per page, since each page's enrichment is one request keyed by its
  /// ids.
  final List<List<GbMod>> pages;

  /// Whether the last page is in: `_bIsComplete`, the record count reached, or a page that came back empty.
  final bool isComplete;

  /// Whether the next page is in flight.
  final bool loadingMore;

  /// Why the last next-page request failed, until the next one is asked for.
  final Object? loadMoreError;

  List<GbMod> get records => [for (final page in pages) ...page];

  /// [page] appended as the next page, less the mods already loaded ([_unseen]).
  MarketplaceFeed append(GbPage<GbMod> page) {
    final seen = {for (final mod in records) mod.idRow};
    final fresh = _unseen(page.records, seen);
    return MarketplaceFeed(pages: [...pages, fresh], isComplete: _isLastPage(page, seen.length));
  }

  MarketplaceFeed copyWith({bool? loadingMore, Object? loadMoreError, bool clearError = false}) => MarketplaceFeed(
    pages: pages,
    isComplete: isComplete,
    loadingMore: loadingMore ?? this.loadingMore,
    loadMoreError: clearError ? null : (loadMoreError ?? this.loadMoreError),
  );

}

/// Whether [page] is a listing's last, with [loaded] distinct mods read so far: `_bIsComplete`, the record count
/// reached, or a page that came back empty.
bool _isLastPage(GbPage<GbMod> page, int loaded) =>
    page.isComplete || page.records.isEmpty || (page.recordCount != null && loaded >= page.recordCount!);

/// The mods of [records] whose ids aren't in [seen] yet, which takes them in. A listing shifts while it is paged, as
/// new mods arrive at the top of Newest, so a mod can come back on the next page.
List<GbMod> _unseen(List<GbMod> records, Set<int> seen) => [
  for (final mod in records)
    if (seen.add(mod.idRow)) mod,
];

/// The listing for the current query, page by page. A query change starts again at page 1.
final marketplaceFeedProvider = AsyncNotifierProvider<MarketplaceFeedNotifier, MarketplaceFeed>(
  MarketplaceFeedNotifier.new,
);

class MarketplaceFeedNotifier extends AsyncNotifier<MarketplaceFeed> {
  /// Bumped by every build, so a next page that lands after the query changed is dropped rather than appended to
  /// the new listing.
  int _generation = 0;

  @override
  Future<MarketplaceFeed> build() async {
    final query = ref.watch(marketplaceQueryProvider);
    final fetch = ref.watch(marketplacePageFetcherProvider);
    _generation++;
    return MarketplaceFeed.first(await fetch(query, 1));
  }

  /// Fetches and appends the next page. Does nothing while a page is in flight, once the last page is in, while the
  /// first page loads, or while it has failed: Riverpod keeps the previous listing's feed beside the error, and a
  /// page appended to that would mix the old query's cards with the new one's.
  ///
  /// Always past the client's cache. Page 1 may be answered from it, which keeps flipping back to a chip instant,
  /// but a later page from the cache can be minutes older than the page above it, and a Refresh would then be fresh
  /// only for its first page.
  Future<void> loadMore() async {
    final current = state.value;
    if (current == null || state.isLoading || state.hasError || current.isComplete || current.loadingMore) return;
    final generation = _generation;
    final query = ref.read(marketplaceQueryProvider);
    final fetch = ref.read(marketplacePageFetcherProvider);
    state = AsyncData(current.copyWith(loadingMore: true, clearError: true));
    try {
      final page = await fetch(query, current.pages.length + 1, refresh: true);
      if (generation == _generation) state = AsyncData(current.append(page));
    } on Object catch (error) {
      if (generation == _generation) state = AsyncData(current.copyWith(loadingMore: false, loadMoreError: error));
    }
  }

  /// Forces a network re-fetch of page 1 and starts the listing again from it.
  ///
  /// Two steps, one request: the first call goes to the network and repopulates the
  /// client's cache, then invalidating makes the build re-read that now-fresh
  /// entry (an instant cache hit). In this order the grid keeps showing the old
  /// cards while the request is in flight, rather than flashing a spinner over
  /// content that is about to be replaced by something nearly identical.
  ///
  /// Scoped to the listing. The category tree is structural and rarely changes,
  /// and the carousel's windows turn over daily — neither is what someone pressing
  /// refresh above the grid is asking about.
  Future<void> refresh() async {
    final query = ref.read(marketplaceQueryProvider);
    await ref.read(marketplacePageFetcherProvider)(query, 1, refresh: true);
    ref.invalidateSelf();
    await future;
  }
}

/// The ids of one batch of mods, value-equal so it can key a provider family.
@immutable
class ModIdList {
  const ModIdList(this.ids);

  final List<int> ids;

  @override
  bool operator ==(Object other) => other is ModIdList && listEquals(other.ids, ids);

  @override
  int get hashCode => Object.hashAll(ids);
}

/// What `Mod/Multi` is asked for to fill out a card: listings carry no download count and no files, and TopSubs
/// no character.
const List<String> modEnrichmentProperties = ['_idRow', '_nDownloadCount', '_aCategory', '_aFiles'];

/// The records of an enrichment response by mod id.
///
/// A withheld mod comes back blank — its count, category and files all null — and is left out, so its card reads
/// as one with no enrichment rather than as a mod with no files. Every published mod has a download count, zero
/// for a new one, so a record without one is the blank.
Map<int, GbMod> enrichmentByMod(Iterable<GbMod> records) => {
  for (final record in records)
    if (record.downloadCount != null || record.category != null) record.idRow: record,
};

/// One `Mod/Multi` for a batch of ids: a page of the listing, or the carousel's entries.
///
/// Keyed by the id list so a rebuild doesn't fetch again. A failed request is an empty map, so the cards stay as they
/// are, without download counts and with Install opening the mod page; nothing retries and nothing is said, since
/// the client has already logged the failure and the cards work without it.
final modEnrichmentProvider = FutureProvider.autoDispose.family<Map<int, GbMod>, ModIdList>((ref, key) async {
  if (key.ids.isEmpty) return const {};
  try {
    final records = await ref.watch(gameBananaClientProvider).modsMulti(key.ids, properties: modEnrichmentProperties);
    return enrichmentByMod(records);
  } on GbException {
    return const {};
  }
});

/// How far down the grid the user was, for the listing they were reading.
///
/// Browse is thrown away when another page of the app is shown, and an addon's Install goes to one.
/// [marketplaceFeedProvider] keeps the pages that were loaded, so the grid opens at the same mods.
final marketplaceGridPlaceProvider = Provider<MarketplaceGridPlace>((ref) => MarketplaceGridPlace());

class MarketplaceGridPlace {
  MarketplaceQuery? _query;
  double _offset = 0;

  void leftAt(MarketplaceQuery query, double offset) {
    _query = query;
    _offset = offset;
  }

  /// The top for any other listing than the one that was left.
  double offsetFor(MarketplaceQuery query) => query == _query ? _offset : 0;
}

/// Mods whose card Install is fetching the mod page before the download is queued, shown as Queued meanwhile.
final marketplacePendingInstallsProvider = StateProvider<Set<int>>((ref) => const {});

/// Full detail for one mod, by id.
///
/// `.family` keyed by mod id so opening a detail view twice reuses the response
/// (and the client's cache) instead of refetching.
final modProfileProvider = FutureProvider.family<GbMod, int>((ref, modId) {
  return ref.watch(gameBananaClientProvider).modProfile(modId);
});

/// The author's update posts for one mod: the first page of `Mod/<id>/Updates`, which the mod page's Updates section
/// lists. Disposed with the page, so reopening the mod asks again, through the client's cache.
final modUpdatesProvider = FutureProvider.autoDispose.family<List<GbUpdate>, int>((ref, modId) {
  return ref.watch(gameBananaClientProvider).modUpdates(modId);
});

/// The game's root mod categories — Character Skins, Bangboo Skins, Other/Misc,
/// UI — which the type chips are built from.
///
/// Fetched, never hardcoded. GameBanana is the authority on what categories exist,
/// so a local copy is exactly the thing that goes stale.
final rootCategoriesProvider = FutureProvider<List<GbCategoryNode>>((ref) {
  return ref.watch(gameBananaClientProvider).categories();
});

/// The children of one category. The character chip's menu is Character Skins' children, the live roster.
///
/// **No offline fallback to the local roster, deliberately.**
/// `utils/zzz_characters.dart` carries no GameBanana category ids, and an id is
/// the only thing `Generic_Category` accepts — a name is not a filter value here,
/// so a local list could only render entries that cannot filter.
final categoryChildrenProvider = FutureProvider.family<List<GbCategoryNode>, int>((ref, categoryId) {
  return ref.watch(gameBananaClientProvider).categories(categoryId: categoryId);
});

/// Character Skins' children, and the children of each that has its own: the tree a mod is filed by. Two levels are
/// all GameBanana has under Character Skins.
///
/// A flow reads [characterSkinsTreeOrEmpty]. A widget build that files a mod holds while the tree loads with no value
/// and the tree could change the filing, as the mod page's Install for does. `value ?? CharacterSkinsTree.empty`
/// fits only a build where a missing tree costs nothing.
final characterSkinsTreeProvider = FutureProvider<CharacterSkinsTree>((ref) async {
  final agents = await ref.watch(categoryChildrenProvider(kCharacterSkinsCategoryId).future);
  final nested = [for (final agent in agents) if (agent.hasChildren) agent.idRow];
  final children = await Future.wait([for (final id in nested) ref.watch(categoryChildrenProvider(id).future)]);
  return CharacterSkinsTree(agents: agents, membersOf: {for (var i = 0; i < nested.length; i++) nested[i]: children[i]});
});

/// The Character Skins tree, or [CharacterSkinsTree.empty] when it can't be fetched, so a mod is filed by the rule
/// without the tree rather than not at all. Never throws.
///
/// A failure kept from an earlier read is asked again first ([retryFailedCharacterSkinsTree]); a fresh one answers
/// empty.
Future<CharacterSkinsTree> characterSkinsTreeOrEmpty(ProviderContainer container) async {
  retryFailedCharacterSkinsTree(container);
  try {
    return await container.read(characterSkinsTreeProvider.future);
  } on Object catch (error) {
    _log.warning('character skins tree not loaded', error: error);
    return CharacterSkinsTree.empty;
  }
}

/// Invalidates the tree, and each category it reads, that holds a failure, so the next read fetches it again.
/// A FutureProvider otherwise keeps its error for the session. Categories that loaded are left as they are.
void retryFailedCharacterSkinsTree(ProviderContainer container) {
  bool failed(ProviderBase<AsyncValue<Object?>> provider) =>
      container.read(provider.exists) && container.read(provider) is AsyncError;

  var retry = failed(characterSkinsTreeProvider);
  final root = categoryChildrenProvider(kCharacterSkinsCategoryId);
  if (failed(root)) {
    container.invalidate(root);
    retry = true;
  } else if (container.read(root.exists)) {
    for (final agent in container.read(root).value ?? const <GbCategoryNode>[]) {
      final members = categoryChildrenProvider(agent.idRow);
      if (agent.hasChildren && failed(members)) {
        container.invalidate(members);
        retry = true;
      }
    }
  }
  if (retry) container.invalidate(characterSkinsTreeProvider);
}

/// The game's "best of period" submissions, behind the featured carousel.
///
/// Its own provider rather than part of the listing: it does not depend on
/// the query at all (no filters, no sort, no paging — the endpoint takes no
/// parameters), so tying it to `marketplaceQueryProvider` would refetch it on
/// every filter change for no reason.
final topSubsProvider = FutureProvider<List<GbTopSub>>((ref) {
  return ref.watch(gameBananaClientProvider).topSubs();
});

/// One page over Browse's grid: a mod's page or a creator's page.
///
/// Value-equal on what the page shows, the mod id or the member id, which is what the stack finds a page by.
@immutable
sealed class MarketplaceRoute {
  const MarketplaceRoute();
}

/// A mod's page.
final class MarketplaceModRoute extends MarketplaceRoute {
  const MarketplaceModRoute(this.modId);

  final int modId;

  @override
  bool operator ==(Object other) => other is MarketplaceModRoute && other.modId == modId;

  @override
  int get hashCode => Object.hash(MarketplaceModRoute, modId);
}

/// A creator's page: every Zenless Zone Zero mod [member] published. The member comes from the mod page that
/// linked here, so the page has a name and an avatar before its listing loads.
final class MarketplaceCreatorRoute extends MarketplaceRoute {
  const MarketplaceCreatorRoute(this.member);

  final GbSubmitter member;

  @override
  bool operator ==(Object other) => other is MarketplaceCreatorRoute && other.member.idRow == member.idRow;

  @override
  int get hashCode => Object.hash(MarketplaceCreatorRoute, member.idRow);
}

/// The pages open over Browse's grid, bottom first; empty while the grid is shown.
///
/// The marketplace lives inside the app's own page switcher rather than a `Navigator`, so which page is shown is
/// state rather than a route. Every page in the stack stays mounted under the top one (`docs/marketplace.md` §3).
final marketplaceRoutesProvider = StateNotifierProvider<MarketplaceRoutesController, List<MarketplaceRoute>>(
  (ref) => MarketplaceRoutesController(),
);

class MarketplaceRoutesController extends StateController<List<MarketplaceRoute>> {
  MarketplaceRoutesController([super.state = const []]);

  /// Shows [route] on top. A page already in the stack is gone back to rather than opened twice, which keeps the
  /// stack as deep as the pages it holds, and each page's state in one place.
  void open(MarketplaceRoute route) {
    final at = state.indexOf(route);
    state = at < 0 ? [...state, route] : state.sublist(0, at + 1);
  }

  /// A mod's page as the only page over the grid: a card or the carousel on the grid, or a caller outside Browse.
  void openFromGrid(int modId) => state = [MarketplaceModRoute(modId)];

  /// Goes back one page.
  void back() {
    if (state.isNotEmpty) state = state.sublist(0, state.length - 1);
  }

  /// Goes back to the grid.
  void toGrid() => state = const [];

  @override
  bool updateShouldNotify(List<MarketplaceRoute> old, List<MarketplaceRoute> current) => !listEquals(old, current);
}

/// The mod whose page is on top, for a caller outside Browse: the Library's update dialog opens a mod's page by
/// writing its id here.
///
/// Writing an id makes that mod's page the only page over the grid, and null goes back to the grid. Reading gives
/// the mod on top of [marketplaceRoutesProvider], or null while the grid or a creator's page is shown.
final marketplaceOpenModProvider = StateNotifierProvider<MarketplaceOpenModController, int?>((ref) {
  final controller = MarketplaceOpenModController(ref.read(marketplaceRoutesProvider.notifier));
  ref.listen(marketplaceRoutesProvider, (_, routes) => controller._follow(routes));
  return controller;
});

class MarketplaceOpenModController extends StateController<int?> {
  MarketplaceOpenModController(this._routes) : super(_topMod(_routes.state));

  final MarketplaceRoutesController _routes;

  @override
  set state(int? modId) => modId == null ? _routes.toGrid() : _routes.openFromGrid(modId);

  void _follow(List<MarketplaceRoute> routes) => super.state = _topMod(routes);

  static int? _topMod(List<MarketplaceRoute> routes) => switch (routes.lastOrNull) {
    MarketplaceModRoute(:final modId) => modId,
    _ => null,
  };
}

/// A creator's page fetches at most this many records a request: `_nPerpage`'s cap on `Mod/Index`.
const int kCreatorPageSize = 50;

/// And at most this many pages, so 1000 mods; past that the page says it shows the first 1000.
const int kCreatorMaxPages = 20;

/// One member's Zenless Zone Zero mods at one sort: what a creator's page lists.
@immutable
class CreatorListing {
  const CreatorListing(this.memberId, this.sort);

  final int memberId;
  final GbModSort sort;

  @override
  bool operator ==(Object other) => other is CreatorListing && other.memberId == memberId && other.sort == sort;

  @override
  int get hashCode => Object.hash(memberId, sort);
}

/// Fetches page [page] (1-based) of [listing], [kCreatorPageSize] records long.
typedef CreatorPageFetcher = Future<GbPage<GbMod>> Function(CreatorListing listing, int page);

/// How a creator's page reaches GameBanana: `Mod/Index` filtered by `Generic_Submitter`. A test overrides it.
final creatorPageFetcherProvider = Provider<CreatorPageFetcher>((ref) {
  final client = ref.watch(gameBananaClientProvider);
  return (listing, page) =>
      client.browseMods(submitterId: listing.memberId, sort: listing.sort, page: page, perPage: kCreatorPageSize);
});

/// Whether [feed] stopped at [kCreatorMaxPages] with more of the member's mods left on GameBanana.
bool isCreatorFeedCapped(MarketplaceFeed feed) => !feed.isComplete && feed.pages.length >= kCreatorMaxPages;

/// Every page of a member's mods, up to [kCreatorMaxPages]: the character tiles and both counts are about the whole
/// set, so the page loads all of it rather than scrolling into it.
///
/// The build answers with page 1, and the later pages are then fetched one at a time and appended as each lands, so
/// the header and the tiles show from the first page and fill as the rest come in. A later page that fails stops
/// the loading with the pages already in kept, until [retry]. Every page goes through the client's cache.
final creatorFeedProvider = AsyncNotifierProvider.autoDispose
    .family<CreatorFeedNotifier, MarketplaceFeed, CreatorListing>(CreatorFeedNotifier.new);

class CreatorFeedNotifier extends AsyncNotifier<MarketplaceFeed> {
  CreatorFeedNotifier(this.listing);

  final CreatorListing listing;

  /// Bumped by every build and by disposal, so the loop of a feed that was rebuilt or closed stops at its next page.
  int _generation = 0;

  @override
  Future<MarketplaceFeed> build() async {
    ref.onDispose(() => _generation++);
    final generation = ++_generation;
    // Each page that lands is a new state, which asks for the next: page 2 follows page 1 becoming the state.
    listenSelf((_, next) {
      if (generation == _generation && next.hasValue && !next.isLoading) _loadNext(generation);
    });
    return MarketplaceFeed.first(await ref.watch(creatorPageFetcherProvider)(listing, 1));
  }

  /// Fetches the next page again after one failed, and the rest after it.
  void retry() {
    final current = state.value;
    if (current?.loadMoreError == null) return;
    state = AsyncData(current!.copyWith(clearError: true));
  }

  /// Fetches the next page, unless one is in flight, the last is in, the cap is reached or the last one failed.
  Future<void> _loadNext(int generation) async {
    final current = state.value;
    if (current == null ||
        current.isComplete ||
        current.loadingMore ||
        current.loadMoreError != null ||
        isCreatorFeedCapped(current)) {
      return;
    }
    state = AsyncData(current.copyWith(loadingMore: true));
    try {
      final page = await ref.read(creatorPageFetcherProvider)(listing, current.pages.length + 1);
      if (generation == _generation) state = AsyncData(current.append(page));
    } on Object catch (error) {
      if (generation == _generation) state = AsyncData(current.copyWith(loadingMore: false, loadMoreError: error));
    }
  }
}
