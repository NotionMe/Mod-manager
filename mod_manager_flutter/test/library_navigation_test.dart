import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/utils/member_tabs.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/library_override.dart';
import 'support/test_container.dart';

/// The rules the sidebar, Settings' Storage section, a notification's Open Settings and the command palette share
/// (`docs/command-palette.md` §5).
void main() {
  final maid = ModInfo(id: 'Winter Maid', name: 'Winter Maid', characterId: 'ellen', isActive: false, uid: 'uid-maid');
  final gloves = ModInfo(
    id: 'Gloves',
    name: 'Gloves',
    characterId: 'sunbringer',
    characterMember: 'lindverne',
    isActive: false,
  );

  ProviderContainer containerOn(AppDestination destination) {
    final container = testContainer(overrides: [libraryOf([maid, gloves])]);
    addTearDown(container.dispose);
    container.read(destinationProvider.notifier).state = destination;
    return container;
  }

  group('showModPage', () {
    test('from Settings, opens the page over Characters with the mod selected', () {
      final container = containerOn(AppDestination.settings);

      showModPage(container, maid);

      expect(container.read(destinationProvider), AppDestination.characters);
      expect(container.read(selectedCharacterIdProvider), 'ellen');
      expect(container.read(selectedModIdProvider), 'Winter Maid');
      final page = container.read(openModPageProvider);
      expect(page?.modId, 'Winter Maid');
      expect(page?.pageKey, 'uid-maid');
      expect(container.read(characterPickedByUserProvider), isFalse, reason: 'opening a page is not a pick');
    });

    test('from All mods, stays on All mods', () {
      final container = containerOn(AppDestination.allMods);

      showModPage(container, maid);

      expect(container.read(destinationProvider), AppDestination.allMods);
      expect(container.read(openModPageProvider)?.modId, 'Winter Maid');
    });

    test("for an agent with members, opens the mod's own tab when the tab remembered doesn't show it", () {
      final container = containerOn(AppDestination.settings);
      pickMemberTab(container, 'sunbringer', const MemberTab.member('eldreda'));

      showModPage(container, gloves);

      expect(container.read(currentMemberTabProvider)?.member, 'lindverne');
    });

    test('keeps a tab that shows the mod', () {
      final container = containerOn(AppDestination.settings);
      pickMemberTab(container, 'sunbringer', const MemberTab.everything());

      showModPage(container, gloves);

      expect(container.read(currentMemberTabProvider)?.kind, MemberTabKind.everything);
    });
  });

  group('goToLibraryView', () {
    test("picked on the Library, closes a mod's page", () {
      final container = containerOn(AppDestination.characters);
      container.read(openModPageProvider.notifier).state = const ModPageRequest('Winter Maid');

      goToLibraryView(container, AppDestination.allMods);

      expect(container.read(destinationProvider), AppDestination.allMods);
      expect(container.read(openModPageProvider), isNull);
    });

    test("picked from another page, returns to the mod's page the Library showed", () {
      final container = containerOn(AppDestination.loadouts);
      container.read(openModPageProvider.notifier).state = const ModPageRequest('Winter Maid');

      goToLibraryView(container, AppDestination.characters);

      expect(container.read(destinationProvider), AppDestination.characters);
      expect(container.read(openModPageProvider)?.modId, 'Winter Maid');
    });
  });

  test('openSettings opens Settings on the section asked for, the first by default', () {
    final container = containerOn(AppDestination.characters);

    openSettings(container, SettingsSection.storage);
    expect(container.read(destinationProvider), AppDestination.settings);
    expect(container.read(settingsSectionProvider), SettingsSection.storage);

    openSettings(container);
    expect(container.read(settingsSectionProvider), SettingsSection.folders);
  });
}
