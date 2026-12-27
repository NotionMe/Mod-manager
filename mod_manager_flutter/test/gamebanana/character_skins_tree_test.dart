import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/gamebanana/gamebanana.dart';
import 'package:mod_manager_flutter/services/gamebanana/gamebanana_client.dart';
import 'package:mod_manager_flutter/services/gamebanana/gamebanana_endpoints.dart';
import 'package:mod_manager_flutter/utils/marketplace_providers.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import '../support/fake_http_transport.dart';
import '../support/fixtures.dart';
import '../support/log_capture.dart';
import '../support/test_container.dart';

/// The Character Skins tree, built from the categories captured on 2026-12-02: Character Skins' 67 children, and
/// Sunbringer's three member categories under it.
void main() {
  List<GbCategoryNode> nodes(String name) => parseBareList(loadGbFixture(name), GbCategoryNode.fromJson);

  final children = nodes('categories_30305');
  final sunbringerChildren = nodes('categories_52084');
  final tree = capturedCharacterSkinsTree();

  test('Character Skins has 67 children and only Sunbringer has its own', () {
    // The canary for the tree: a second agent with members, or Sunbringer's going, fails here first.
    expect(children, hasLength(67));
    expect(children.where((n) => n.hasChildren).map((n) => n.idRow), [52084]);
    expect(sunbringerChildren.map((n) => n.name), ['Dracaene Sunbringer', 'Eldreda Sunbringer', 'Lindverne Sunbringer']);
  });

  test('member categories file under their member, the agent category under the whole agent', () {
    expect(tree.filingOf(52085), (characterId: 'sunbringer', member: 'eldreda'));
    expect(tree.filingOf(52086), (characterId: 'sunbringer', member: 'lindverne'));
    expect(tree.filingOf(52087), (characterId: 'sunbringer', member: 'dracaene'));
    expect(tree.filingOf(52084), (characterId: 'sunbringer', member: null));
    expect(tree.filingOf(kCharacterSkinsCategoryId), isNull);
    expect(tree.filingOf(null), isNull);
    expect(tree.agentNodeOf(52085)?.idRow, 52084);
    expect(tree.agentNodeOf(52084)?.idRow, 52084);
    expect(tree.agentNodeOf(kCharacterSkinsCategoryId), isNull);
  });

  test('an ordinary agent files under itself, with no member', () {
    expect(tree.filingOf(30341), (characterId: 'ellen', member: null));
    expect(tree.memberCategories(30341), isEmpty);
  });

  test('every Character Skins child of the capture files under a roster agent', () {
    final unfiled = [
      for (final node in children)
        if (tree.filingOf(node.idRow) == null) node.name,
    ];
    expect(unfiled, isEmpty);
  });

  test('the categories for an agent and a member are found by roster id', () {
    expect(tree.agentCategoryFor('sunbringer'), 52084);
    expect(tree.agentCategoryFor('ellen'), 30341);
    expect(tree.agentCategoryFor('cat_ui'), isNull);
    expect(tree.memberCategoryFor('sunbringer', 'eldreda'), 52085);
    expect(tree.memberCategoryFor('sunbringer', 'dracaene'), 52087);
    expect(tree.memberCategoryFor('sunbringer', 'nobody'), isNull);
    expect(tree.memberCategoryFor('ellen', 'eldreda'), isNull);
    expect(tree.memberCategories(52084).map((n) => n.idRow), [52087, 52085, 52086]);
  });

  test('a member category the roster does not know files under the whole agent', () {
    const mystery = GbCategoryNode(idRow: 99001, name: 'Mystery Sunbringer');
    final withMystery = CharacterSkinsTree(agents: children, membersOf: {52084: [...sunbringerChildren, mystery]});

    expect(withMystery.filingOf(99001), (characterId: 'sunbringer', member: null));
    expect(withMystery.agentNodeOf(99001)?.idRow, 52084);
    expect(withMystery.filingOf(52085), (characterId: 'sunbringer', member: 'eldreda'));
  });

  test('a Character Skins child the roster does not know is left out', () {
    const stranger = GbCategoryNode(idRow: 99002, name: 'Zzyzx Qwerty', categoryCount: 1);
    const strangerChild = GbCategoryNode(idRow: 99003, name: 'Eldreda Zzyzx Qwerty');
    final withStranger = CharacterSkinsTree(
      agents: [...children, stranger],
      membersOf: {99002: [strangerChild]},
    );

    expect(withStranger.filingOf(99002), isNull);
    expect(withStranger.filingOf(99003), isNull);
    expect(withStranger.agentNodeOf(99003), isNull);
  });

  test('the empty tree files nothing', () {
    expect(CharacterSkinsTree.empty.filingOf(52085), isNull);
    expect(CharacterSkinsTree.empty.agentCategoryFor('sunbringer'), isNull);
    expect(CharacterSkinsTree.empty.memberCategories(52084), isEmpty);
  });

  group('characterSkinsTreeProvider', () {
    test('asks for Character Skins, then for the children of each child that has its own', () async {
      final asked = <int>[];
      final container = testContainer(
        overrides: [
          categoryChildrenProvider.overrideWith((ref, id) async {
            asked.add(id);
            return switch (id) {
              kCharacterSkinsCategoryId => children,
              52084 => sunbringerChildren,
              _ => throw StateError('asked for the children of $id'),
            };
          }),
        ],
      );
      addTearDown(container.dispose);

      final built = await container.read(characterSkinsTreeProvider.future);

      expect(asked, [kCharacterSkinsCategoryId, 52084]);
      expect(built.filingOf(52085), (characterId: 'sunbringer', member: 'eldreda'));
    });

    test('the tree answers empty when the categories cannot be fetched', () async {
      final log = LogCapture.install();
      final transport = FakeHttpTransport()..stubAnything(statusCode: 500, body: '{}');
      final container = testContainer(
        overrides: [gameBananaClientProvider.overrideWithValue(GameBananaClient(transport: transport, maxRetries: 0))],
      );
      addTearDown(container.dispose);

      final answered = await characterSkinsTreeOrEmpty(container);

      expect(answered, same(CharacterSkinsTree.empty));
      expect(log.withMessage('character skins tree not loaded'), hasLength(1));
    });

    test('a failed fetch is asked again by the next call', () async {
      LogCapture.install();
      const endpoints = GameBananaEndpoints(gameId: 19567);
      final transport = FakeHttpTransport()
        ..enqueueError(endpoints.categories(categoryId: kCharacterSkinsCategoryId), StateError('offline'));
      final container = testContainer(
        overrides: [
          gameBananaClientProvider.overrideWithValue(
            GameBananaClient(transport: transport, endpoints: endpoints, maxRetries: 0),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(await characterSkinsTreeOrEmpty(container), same(CharacterSkinsTree.empty));

      transport
        ..stub(endpoints.categories(categoryId: kCharacterSkinsCategoryId), body: loadGbFixture('categories_30305'))
        ..stub(endpoints.categories(categoryId: 52084), body: loadGbFixture('categories_52084'));
      final second = await characterSkinsTreeOrEmpty(container);

      expect(second.filingOf(52085), (characterId: 'sunbringer', member: 'eldreda'));
    });

    test('a failure kept from an earlier read elsewhere is fetched again', () async {
      // Browse opened offline: the provider holds the error, and a later install must not reuse it.
      LogCapture.install();
      const endpoints = GameBananaEndpoints(gameId: 19567);
      final transport = FakeHttpTransport()
        ..enqueueError(endpoints.categories(categoryId: kCharacterSkinsCategoryId), StateError('offline'));
      final container = testContainer(
        overrides: [
          gameBananaClientProvider.overrideWithValue(
            GameBananaClient(transport: transport, endpoints: endpoints, maxRetries: 0),
          ),
        ],
      );
      addTearDown(container.dispose);
      await expectLater(container.read(characterSkinsTreeProvider.future), throwsA(anything));

      transport
        ..stub(endpoints.categories(categoryId: kCharacterSkinsCategoryId), body: loadGbFixture('categories_30305'))
        ..stub(endpoints.categories(categoryId: 52084), body: loadGbFixture('categories_52084'));

      final answered = await characterSkinsTreeOrEmpty(container);
      expect(answered.filingOf(52085), (characterId: 'sunbringer', member: 'eldreda'));
    });

    test('a failed member level is fetched again without reloading the roster', () async {
      LogCapture.install();
      final asked = <int>[];
      var membersFail = true;
      final container = testContainer(
        overrides: [
          categoryChildrenProvider.overrideWith((ref, id) async {
            asked.add(id);
            if (id == 52084 && membersFail) throw StateError('offline');
            return id == kCharacterSkinsCategoryId ? children : sunbringerChildren;
          }),
        ],
      );
      addTearDown(container.dispose);

      expect(await characterSkinsTreeOrEmpty(container), same(CharacterSkinsTree.empty));
      membersFail = false;
      final answered = await characterSkinsTreeOrEmpty(container);

      expect(answered.filingOf(52086), (characterId: 'sunbringer', member: 'lindverne'));
      expect(asked, [kCharacterSkinsCategoryId, 52084, 52084]);
    });

    test('a fresh failure answers empty without asking twice in one call', () async {
      LogCapture.install();
      final asked = <int>[];
      final container = testContainer(
        overrides: [
          categoryChildrenProvider.overrideWith((ref, id) async {
            asked.add(id);
            throw StateError('offline');
          }),
        ],
      );
      addTearDown(container.dispose);

      expect(await characterSkinsTreeOrEmpty(container), same(CharacterSkinsTree.empty));
      expect(asked, [kCharacterSkinsCategoryId]);
    });
  });
}
