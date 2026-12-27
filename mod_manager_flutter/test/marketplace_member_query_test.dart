import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/gamebanana/gamebanana.dart';
import 'package:mod_manager_flutter/services/gamebanana/gamebanana_client.dart';
import 'package:mod_manager_flutter/utils/marketplace_providers.dart';
import 'package:mod_manager_flutter/utils/member_tabs.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/fake_http_transport.dart';
import 'support/fixtures.dart';
import 'support/test_container.dart';

/// The member in Browse's query: what a member pick asks GameBanana for, the whole agent's listing, the category
/// link and Find mods (`docs/marketplace.md`, `docs/agent-members.md` §9).
void main() {
  const sunbringer = MarketplaceCharacter(52084, 'Sunbringer');
  const eldreda = MarketplaceMember(52085, 'Eldreda');
  const query = MarketplaceQuery();
  final tree = capturedCharacterSkinsTree();

  late FakeHttpTransport transport;
  late GameBananaClient client;

  setUp(() {
    transport = FakeHttpTransport();
    client = GameBananaClient(transport: transport);
  });

  /// The agent's category, page [page] at 50 a page, as the whole agent's listing asks for it.
  Uri agentPage(MarketplaceQuery query, int page) => client.endpoints.modIndex(
    categoryId: query.character!.id,
    name: query.text,
    sort: query.sort,
    page: page,
    perPage: 50,
  );

  /// A `Mod/Index` page of records [ids], each filed under category [categoryOf].
  String listing(List<int> ids, {required int Function(int id) categoryOf, int? recordCount, bool complete = false}) =>
      jsonEncode({
        '_aMetadata': {'_nRecordCount': ?recordCount, '_bIsComplete': complete, '_nPerpage': 50},
        '_aRecords': [
          for (final id in ids)
            {
              '_idRow': id,
              '_sName': 'Mod $id',
              '_aSubCategory': {'_sName': 'c', '_sProfileUrl': 'https://gamebanana.com/mods/cats/${categoryOf(id)}'},
            },
        ],
      });

  group('the query', () {
    test('a member pick asks for the member category', () {
      final picked = query.withCharacter(sunbringer).withMember(eldreda);
      expect(picked.categoryId, 52085);
      expect(picked.wholeAgentOnly, isFalse);
    });

    test('the whole agent asks for the agent category and lists only its own mods', () {
      final whole = query.withCharacter(sunbringer).withMember(const MarketplaceMember(null, ''));
      expect(whole.categoryId, 52084);
      expect(whole.wholeAgentOnly, isTrue);
      expect(query.withCharacter(sunbringer).wholeAgentOnly, isFalse, reason: 'Everything is no member');
    });

    test('picking another character or type clears the member', () {
      final picked = query.withCharacter(sunbringer).withMember(eldreda);
      expect(picked.withCharacter(const MarketplaceCharacter(30341, 'Ellen Joe')).member, isNull);
      expect(picked.withCharacter(null).member, isNull);
      expect(picked.withType(kCharacterSkinsCategoryId).member, isNull);
      expect(picked.withType(null).member, isNull);
    });

    test('the text and sort keep the member', () {
      final picked = query.withCharacter(sunbringer).withMember(eldreda);
      expect(picked.withText('maid').member, eldreda);
      expect(picked.withSort(GbModSort.mostLiked).member, eldreda);
    });

    test('the member is part of the value', () {
      final picked = query.withCharacter(sunbringer).withMember(eldreda);
      expect(picked, query.withCharacter(sunbringer).withMember(const MarketplaceMember(52085, 'Eldreda')));
      expect(picked.hashCode, query.withCharacter(sunbringer).withMember(eldreda).hashCode);
      expect(picked, isNot(query.withCharacter(sunbringer)));
      expect(picked, isNot(query.withCharacter(sunbringer).withMember(const MarketplaceMember(52086, 'Lindverne'))));
    });
  });

  group('the whole agent listing', () {
    final wholeQuery = query.withCharacter(sunbringer).withMember(const MarketplaceMember(null, ''));

    test("the whole agent lists the agent category without its members' mods", () async {
      transport.stub(agentPage(wholeQuery, 1), body: loadGbFixture('mod_index_cat_52084'));

      final page = await fetchMarketplaceResults(client, wholeQuery);
      expect(page.records.map((m) => m.idRow), unorderedEquals([749610, 749590, 749476, 749447]));
      expect((page.recordCount, page.isComplete), (4, true));
      expect((await fetchMarketplaceResults(client, wholeQuery, page: 2)).records, isEmpty);
      expect(transport.callCount, 1, reason: 'page 2 is empty without asking');
    });

    test('the whole-agent listing reads every page', () async {
      final searched = wholeQuery.withText('maid').withSort(GbModSort.mostLiked);
      int categoryOf(int id) => id.isEven ? 52084 : 52085;
      transport
        ..enqueue(
          agentPage(searched, 1),
          body: listing([for (var i = 0; i < 50; i++) 1000 + i], categoryOf: categoryOf, recordCount: 53),
        )
        ..enqueue(agentPage(searched, 2), body: listing([2000, 2001, 2002], categoryOf: categoryOf, recordCount: 53));

      final page = await fetchMarketplaceResults(client, searched);
      expect(transport.callCount, 2, reason: 'as many records as the count says, so no third page');
      expect(page.records, hasLength(27));
      expect(page.records.map((m) => m.idRow), containsAll([1000, 1048, 2000, 2002]));
      expect(page.records.every((m) => m.idRow.isEven), isTrue);
      expect((page.recordCount, page.perPage, page.isComplete), (27, 27, true));
    });

    test('stops at 20 requests', () async {
      for (var p = 1; p <= 21; p++) {
        transport.stub(
          agentPage(wholeQuery, p),
          body: listing([for (var i = 0; i < 50; i++) p * 100 + i], categoryOf: (_) => 52084),
        );
      }
      final page = await fetchMarketplaceResults(client, wholeQuery);
      expect(transport.callCount, 20);
      expect(page.records, hasLength(1000));
      expect(page.isComplete, isTrue);
    });

    test('a mod a later page repeats is listed once, and later pages go past the cache', () async {
      final shifted = listing([1049, 2000, 2001], categoryOf: (_) => 52084, recordCount: 52);
      transport
        ..enqueue(
          agentPage(wholeQuery, 1),
          body: listing([for (var i = 0; i < 50; i++) 1000 + i], categoryOf: (_) => 52084, recordCount: 52),
        )
        // The listing shifted by one: 1049 slid down onto page 2.
        ..enqueue(agentPage(wholeQuery, 2), body: shifted);

      final page = await fetchMarketplaceResults(client, wholeQuery);
      expect(page.records.where((m) => m.idRow == 1049), hasLength(1));
      expect(page.records, hasLength(52));

      // A second read: page 1 may come from the cache, page 2 must not.
      transport.enqueue(agentPage(wholeQuery, 2), body: shifted);
      await fetchMarketplaceResults(client, wholeQuery);
      expect(transport.requests.skip(2).map((u) => u.queryParameters['_nPage']), ['2'],
          reason: 'page 1 from the cache, page 2 asked again');
    });

    test('an empty page ends it', () async {
      transport
        ..enqueue(agentPage(wholeQuery, 1), body: listing([10, 12], categoryOf: (_) => 52084))
        ..enqueue(agentPage(wholeQuery, 2), body: listing([], categoryOf: (_) => 52084));
      final page = await fetchMarketplaceResults(client, wholeQuery);
      expect(transport.callCount, 2);
      expect(page.records.map((m) => m.idRow), [10, 12]);
    });
  });

  group('a mod page category link', () {
    test('a member category link shows the agent with that member picked', () {
      final q = query.showingCategory(id: 52085, name: 'Eldreda Sunbringer', parentId: 52084, tree: tree);
      expect((q.typeId, q.character?.id, q.member?.categoryId), (kCharacterSkinsCategoryId, 52084, 52085));
      expect((q.character?.name, q.member?.label), ('Sunbringer', 'Eldreda'));
    });

    test("an agent category link shows the agent, whatever the mod's parent says", () {
      final q = query.withCharacter(sunbringer).withMember(eldreda).showingCategory(
        id: 52084,
        name: 'Sunbringer',
        parentId: kCharacterSkinsCategoryId,
        tree: tree,
      );
      expect((q.typeId, q.character, q.member), (kCharacterSkinsCategoryId, sunbringer, null));
    });

    test('without the tree a link reads as it does today', () {
      final q = query.showingCategory(id: 30341, name: 'Ellen Joe', parentId: kCharacterSkinsCategoryId);
      expect((q.character, q.member), (const MarketplaceCharacter(30341, 'Ellen Joe'), null));
    });
  });

  group('the type a mod is shown as', () {
    final member = GbMod.fromJson(parseObject(loadGbFixture('mod_profile_749518')))!;
    final whole = GbMod.fromJson(parseObject(loadGbFixture('mod_profile_749447')))!;

    test("a member mod's profile is a Character Skins mod", () {
      expect(member.typeCategoryId, 52084, reason: "a profile names its own category's parent, the agent");
      expect(tree.typeIdOf(member), kCharacterSkinsCategoryId);
      expect(tree.typeIdOf(whole), kCharacterSkinsCategoryId);
    });

    test('without the tree it is the parent the record names', () {
      expect(CharacterSkinsTree.empty.typeIdOf(member), 52084);
    });
  });

  group('showBrowseFor', () {
    ProviderContainer containerWithTree() {
      final container = testContainer(
        overrides: [
          // By category id: the tree reads Character Skins' children, then each agent's that has its own.
          categoryChildrenProvider.overrideWith((ref, id) async => capturedCategoryChildren(id)),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('a member tab opens Browse on that member', () async {
      final container = containerWithTree();
      container.read(marketplaceQueryProvider.notifier).state = const MarketplaceQuery(
        text: 'maid',
        sort: GbModSort.mostLiked,
      ).withType(kUiCategoryId);
      container.read(marketplaceRoutesProvider.notifier).openFromGrid(749518);

      await showBrowseFor(container, 'sunbringer', tab: const MemberTab.member('eldreda'));

      final q = container.read(marketplaceQueryProvider);
      expect((q.typeId, q.character, q.member), (kCharacterSkinsCategoryId, sunbringer, eldreda));
      expect((q.text, q.sort), ('', GbModSort.mostLiked), reason: 'a search would hide some of them; the sort stays');
      expect(container.read(destinationProvider), AppDestination.browse);
      expect(container.read(marketplaceRoutesProvider), isEmpty, reason: 'the grid, not a mod page left open');
    });

    test('the whole agent tab opens Browse on the whole agent, and Everything on the agent', () async {
      final container = containerWithTree();
      await showBrowseFor(container, 'sunbringer', tab: const MemberTab.whole());
      final whole = container.read(marketplaceQueryProvider);
      expect((whole.character, whole.wholeAgentOnly), (sunbringer, true));

      await showBrowseFor(container, 'sunbringer', tab: const MemberTab.everything());
      final everything = container.read(marketplaceQueryProvider);
      expect((everything.character, everything.member), (sunbringer, null));
    });

    test('an agent without members opens Browse on that agent', () async {
      final container = containerWithTree();
      await showBrowseFor(container, 'ellen');
      final q = container.read(marketplaceQueryProvider);
      expect((q.typeId, q.character?.id, q.member), (kCharacterSkinsCategoryId, 30341, null));
      expect(container.read(destinationProvider), AppDestination.browse);
    });

    test('a character GameBanana has no category for opens Browse unfiltered', () async {
      final container = containerWithTree();
      container.read(marketplaceQueryProvider.notifier).state = query.withCharacter(sunbringer);
      await showBrowseFor(container, 'cat_ui');
      final q = container.read(marketplaceQueryProvider);
      expect((q.typeId, q.character, q.member, q.text), (null, null, null, ''));
      expect(container.read(destinationProvider), AppDestination.browse);
    });

    test("an agent without member categories opens its whole tab on Everything", () async {
      final container = containerWithTree();
      await showBrowseFor(container, 'ellen', tab: const MemberTab.whole());
      final q = container.read(marketplaceQueryProvider);
      expect((q.character?.id, q.member), (30341, null), reason: 'its category holds only its own mods');
    });

    test('a member GameBanana has no category for opens on Everything', () async {
      final container = testContainer(
        overrides: [
          categoryChildrenProvider.overrideWith(
            (ref, id) async => [for (final node in capturedCategoryChildren(id)) if (node.idRow != 52086) node],
          ),
        ],
      );
      addTearDown(container.dispose);
      await showBrowseFor(container, 'sunbringer', tab: const MemberTab.member('lindverne'));
      final q = container.read(marketplaceQueryProvider);
      expect((q.character, q.member), (sunbringer, null), reason: "not the whole agent's own mods, which leave hers out");
    });

    test('with the tree loaded the filter is set in the same step as Browse', () async {
      final container = containerWithTree();
      await container.read(characterSkinsTreeProvider.future);

      final done = showBrowseFor(container, 'sunbringer', tab: const MemberTab.member('eldreda'));
      expect(container.read(destinationProvider), AppDestination.browse);
      expect(container.read(marketplaceQueryProvider).member, eldreda, reason: 'no wait, so no unfiltered listing');
      await done;
    });

    group('while the tree loads', () {
      late Completer<List<GbCategoryNode>> roster;

      ProviderContainer containerWaitingForTree() {
        roster = Completer();
        final container = testContainer(
          overrides: [
            categoryChildrenProvider.overrideWith(
              (ref, id) => id == kCharacterSkinsCategoryId ? roster.future : Future.value(capturedCategoryChildren(id)),
            ),
          ],
        );
        addTearDown(container.dispose);
        return container;
      }

      test('Browse opens at once, unfiltered, and is filtered when the tree lands', () async {
        final container = containerWaitingForTree();
        container.read(marketplaceQueryProvider.notifier).state = const MarketplaceQuery(
          text: 'maid',
          sort: GbModSort.mostLiked,
        );

        final done = showBrowseFor(container, 'sunbringer', tab: const MemberTab.member('eldreda'));
        expect(container.read(destinationProvider), AppDestination.browse, reason: 'the press shows at once');
        expect(container.read(marketplaceQueryProvider), const MarketplaceQuery(sort: GbModSort.mostLiked));

        roster.complete(capturedCategoryChildren(kCharacterSkinsCategoryId));
        await done;
        final q = container.read(marketplaceQueryProvider);
        expect((q.character, q.member, q.sort), (sunbringer, eldreda, GbModSort.mostLiked));
      });

      test('a search typed meanwhile stays as the user made it', () async {
        final container = containerWaitingForTree();
        final done = showBrowseFor(container, 'sunbringer', tab: const MemberTab.member('eldreda'));
        final searched = container.read(marketplaceQueryProvider).withText('maid');
        container.read(marketplaceQueryProvider.notifier).state = searched;

        roster.complete(capturedCategoryChildren(kCharacterSkinsCategoryId));
        await done;
        expect(container.read(marketplaceQueryProvider), searched);
      });

      test('a mod page opened meanwhile stays, over an unfiltered grid', () async {
        final container = containerWaitingForTree();
        final done = showBrowseFor(container, 'sunbringer', tab: const MemberTab.member('eldreda'));
        container.read(marketplaceRoutesProvider.notifier).openFromGrid(749518);

        roster.complete(capturedCategoryChildren(kCharacterSkinsCategoryId));
        await done;
        expect(container.read(marketplaceQueryProvider).categoryId, isNull);
        expect(container.read(marketplaceRoutesProvider), [const MarketplaceModRoute(749518)]);
      });

      test('a second press meanwhile wins over the first', () async {
        final container = containerWaitingForTree();
        final first = showBrowseFor(container, 'sunbringer', tab: const MemberTab.member('eldreda'));
        final second = showBrowseFor(container, 'sunbringer', tab: const MemberTab.member('lindverne'));

        roster.complete(capturedCategoryChildren(kCharacterSkinsCategoryId));
        await Future.wait([first, second]);
        final q = container.read(marketplaceQueryProvider);
        expect((q.character, q.member?.categoryId), (sunbringer, 52086));
      });

      test('leaving Browse meanwhile is not undone', () async {
        final container = containerWaitingForTree();
        final done = showBrowseFor(container, 'sunbringer');
        container.read(destinationProvider.notifier).state = AppDestination.settings;

        roster.complete(capturedCategoryChildren(kCharacterSkinsCategoryId));
        await done;
        expect(container.read(destinationProvider), AppDestination.settings);
      });
    });

    test('without the tree Browse opens unfiltered', () async {
      final container = testContainer(
        overrides: [categoryChildrenProvider.overrideWith((ref, id) async => throw const GbFormatException('down'))],
      );
      addTearDown(container.dispose);
      await showBrowseFor(container, 'sunbringer', tab: const MemberTab.member('eldreda'));
      expect(container.read(marketplaceQueryProvider).categoryId, isNull);
      expect(container.read(destinationProvider), AppDestination.browse);
    });
  });
}
