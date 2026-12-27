import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/screens/components/mods_toolbar.dart';
import 'package:mod_manager_flutter/screens/components/zenith_controls.dart';
import 'package:mod_manager_flutter/services/update_check.dart';
import 'package:mod_manager_flutter/utils/member_tabs.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/test_container.dart';

/// The member tabs of an agent with members: what each tab shows, what its tile says, which tab the page opens on,
/// and the providers that count and filter inside the picked tab (`docs/library-screen.md` §18).
void main() {
  ModInfo mod(String id, String characterId, {String? member, bool active = false}) =>
      ModInfo(id: id, name: id, characterId: characterId, characterMember: member, isActive: active);

  final gala = mod('gala', 'sunbringer', active: true);
  final gala2 = mod('gala2', 'sunbringer');
  final battle = mod('battle', 'sunbringer', member: 'eldreda');
  final maid = mod('maid', 'sunbringer', member: 'eldreda');
  final lind = mod('lind', 'sunbringer', member: 'lindverne');
  final hoodie = mod('hoodie', 'sunbringer', member: 'dracaene');
  final ellen1 = mod('ellen1', 'ellen', active: true);
  final ellen2 = mod('ellen2', 'ellen');
  final library = [gala, gala2, battle, maid, lind, hoodie, ellen1, ellen2];

  ProviderContainer containerWith(List<ModInfo> mods, {String character = 'sunbringer'}) {
    final container = testContainer(overrides: [libraryOf(mods)]);
    addTearDown(container.dispose);
    container.read(selectedCharacterIdProvider.notifier).state = character;
    return container;
  }

  List<String> ids(Iterable<ModInfo> mods) => [for (final m in mods) m.id];

  MemberTile tileOf(ProviderContainer container, MemberTab tab) =>
      container.read(memberTilesProvider).singleWhere((t) => t.tab == tab);

  test('a tab shows only its group, Everything shows all', () {
    const everything = MemberTab.everything();
    const whole = MemberTab.whole();
    const eldreda = MemberTab.member('eldreda');
    expect(ids(library.where(everything.shows)), ['gala', 'gala2', 'battle', 'maid', 'lind', 'hoodie', 'ellen1', 'ellen2']);
    expect(ids(library.where(whole.shows)).take(2), ['gala', 'gala2']);
    expect(whole.shows(battle), isFalse);
    expect(ids(library.where(eldreda.shows)), ['battle', 'maid']);

    final container = containerWith(library);
    pickMemberTab(container, 'sunbringer', eldreda);
    expect(ids(container.read(currentTabModsProvider)), ['battle', 'maid']);
    expect(ids(container.read(visibleModsProvider)).toSet(), {'battle', 'maid'});
    pickMemberTab(container, 'sunbringer', whole);
    expect(ids(container.read(currentTabModsProvider)), ['gala', 'gala2']);
    pickMemberTab(container, 'sunbringer', everything);
    expect(ids(container.read(currentTabModsProvider)), ['gala', 'gala2', 'battle', 'maid', 'lind', 'hoodie']);
  });

  test('a stored member the agent does not list shows under the whole agent', () {
    final stray = mod('stray', 'sunbringer', member: 'magus');
    expect(const MemberTab.whole().shows(stray), isTrue);
    expect(const MemberTab.member('magus').shows(stray), isFalse);
  });

  test('the chips count inside the picked tab', () {
    final container = containerWith(library);
    container.read(modUpdateChecksProvider.notifier).state = {
      'gala': const UpdateCheck(outcome: UpdateOutcome.updateAvailable),
      'battle': const UpdateCheck(outcome: UpdateOutcome.updateAvailable),
      'lind': const UpdateCheck(outcome: UpdateOutcome.updateAvailable),
    };
    expect(container.read(modsWithUpdatesCountProvider), 3);
    expect(container.read(modsNeedingAttentionCountProvider), 6);

    pickMemberTab(container, 'sunbringer', const MemberTab.member('eldreda'));
    expect(container.read(modsWithUpdatesCountProvider), 1);
    expect(container.read(modsNeedingAttentionCountProvider), 2);
  });

  testWidgets("the toolbar's chips count the picked tab's mods", (tester) async {
    final eldredaOn = mod('battle', 'sunbringer', member: 'eldreda', active: true);
    final container = containerWith([gala, gala2, eldredaOn, maid, lind, hoodie]);
    pickMemberTab(container, 'sunbringer', const MemberTab.member('eldreda'));

    await pumpLocalized(tester, ModsToolbar(oneAtATimeWriter: (_, _) async => true), container: container);
    expectBuilt(ModsToolbar);

    int? count(String label) => tester.widget<ZenithChip>(find.widgetWithText(ZenithChip, label)).count;
    expect(count('All'), 2);
    expect(count('Active'), 1);
  });

  test('the page opens on the tile used last for that agent, Everything the first time', () {
    final container = containerWith(library);
    expect(container.read(currentMemberTabProvider), const MemberTab.everything());

    pickMemberTab(container, 'sunbringer', const MemberTab.member('lindverne'));
    container.read(selectedCharacterIdProvider.notifier).state = 'ellen';
    expect(container.read(currentMemberTabProvider), isNull);
    container.read(selectedCharacterIdProvider.notifier).state = 'sunbringer';
    expect(container.read(currentMemberTabProvider), const MemberTab.member('lindverne'));

    // A remembered member the roster no longer lists opens on Everything.
    container.read(memberTabsProvider.notifier).state = {'sunbringer': const MemberTab.member('magus')};
    expect(container.read(currentMemberTabProvider), const MemberTab.everything());
  });

  test("a mod for all three that is on shows on every member's tile", () {
    final on = [gala, mod('battle', 'sunbringer', member: 'eldreda', active: true), lind, hoodie];
    final container = containerWith(on);
    final tiles = container.read(memberTilesProvider);
    expect([for (final t in tiles) t.tab], const [
      MemberTab.everything(),
      MemberTab.whole(),
      MemberTab.member('eldreda'),
      MemberTab.member('lindverne'),
      MemberTab.member('dracaene'),
    ]);
    expect([for (final t in tiles) t.count], [4, 1, 1, 1, 1]);
    expect(ids(tileOf(container, const MemberTab.member('eldreda')).wearing), ['battle', 'gala']);
    expect(ids(tileOf(container, const MemberTab.member('lindverne')).wearing), ['gala']);
    expect(ids(tileOf(container, const MemberTab.member('dracaene')).wearing), ['gala']);
    expect(ids(tileOf(container, const MemberTab.whole()).wearing), ['gala']);
    expect(ids(tileOf(container, const MemberTab.everything()).wearing), ['gala', 'battle']);
  });

  test('a tile has an update when one of its mods does', () {
    final container = containerWith(library);
    container.read(modUpdateChecksProvider.notifier).state = {
      'maid': const UpdateCheck(outcome: UpdateOutcome.updateAvailable),
      'lind': const UpdateCheck(outcome: UpdateOutcome.updateAvailable, dismissed: true),
    };
    final tiles = container.read(memberTilesProvider);
    // Everything, the whole agent, Eldreda, Lindverne, Dracaene. An ignored update is no update.
    expect([for (final t in tiles) t.hasUpdate], [true, false, true, false, false]);
  });

  test('showModInCharacters picks a tab that shows the mod', () async {
    final container = containerWith(library, character: 'ellen');
    pickMemberTab(container, 'sunbringer', const MemberTab.member('lindverne'));
    expect(await showModInCharacters(container, 'battle'), ShowModResult.shown);
    expect(container.read(currentCharacterIdProvider), 'sunbringer');
    expect(container.read(currentMemberTabProvider), const MemberTab.member('eldreda'));
    expect(ids(container.read(currentTabModsProvider)), contains('battle'));

    // A tab that already shows the mod stays.
    pickMemberTab(container, 'sunbringer', const MemberTab.everything());
    await showModInCharacters(container, 'maid');
    expect(container.read(currentMemberTabProvider), const MemberTab.everything());

    // A mod for all three opens the whole agent's tab.
    pickMemberTab(container, 'sunbringer', const MemberTab.member('dracaene'));
    await showModInCharacters(container, 'gala2');
    expect(container.read(currentMemberTabProvider), const MemberTab.whole());
  });

  test('an ordinary agent has no tab and no tiles', () {
    final container = containerWith(library, character: 'ellen');
    expect(container.read(currentMemberTabProvider), isNull);
    expect(container.read(memberTilesProvider), isEmpty);
    expect(ids(container.read(currentTabModsProvider)), ['ellen1', 'ellen2']);
    expect(container.read(asksFirstProvider), isEmpty);
  });

  group('asksFirstProvider', () {
    test("names the current agent's off mods whose turn-on would ask", () {
      final on = [gala, gala2, battle, maid, lind, hoodie];
      final container = containerWith(on);
      // With gala on, every member mod would switch it off; gala2 would switch gala off, covering the same.
      expect(container.read(asksFirstProvider), {'battle', 'maid', 'lind', 'hoodie'});
    });

    test('follows One at a time', () {
      final container = containerWith([gala, battle]);
      expect(container.read(asksFirstProvider), {'battle'});
      container.read(oneAtATimeProvider.notifier).state = {'sunbringer': false};
      expect(container.read(asksFirstProvider), isEmpty);
      container.read(oneAtATimeProvider.notifier).state = const {};
      container.read(oneAtATimeDefaultProvider.notifier).state = false;
      expect(container.read(asksFirstProvider), isEmpty);
    });

    test('counts a mod being written as on', () {
      final container = containerWith([gala.copyWith(isActive: false), battle]);
      expect(container.read(asksFirstProvider), isEmpty);
      container.read(modWritesInProgressProvider.notifier).state = {'gala'};
      expect(container.read(asksFirstProvider), {'battle'});
    });
  });
}
