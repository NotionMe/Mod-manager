import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/screens/shell/back_and_forward.dart';
import 'package:zenith/utils/marketplace_providers.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/test_container.dart';

/// Going back and forward through the whole app (`docs/navigation.md`). Browse's own pages, menus and text fields are
/// in `marketplace_stack_test.dart`.
void main() {
  late ProviderContainer container;

  ModInfo mod(String id, String character) =>
      ModInfo(id: id, name: id, characterId: character, isActive: false, uid: 'uid_$id');
  final hoodie = mod('Hoodie', 'ellen');
  final dress = mod('Dress', 'alice');

  Future<void> pump(WidgetTester tester) async {
    container = testContainer(overrides: [libraryOf([hoodie, dress])]);
    addTearDown(container.dispose);
    await container.read(libraryProvider.future);
    container.read(selectedCharacterIdProvider.notifier).state = 'ellen';
    await pumpLocalized(tester, const BackAndForward(child: SizedBox.expand()), container: container);
  }

  void go(AppDestination to) => container.read(destinationProvider.notifier).state = to;

  /// What is on screen, in one line.
  String shown() => [
    container.read(destinationProvider).name,
    if (isLibraryView(container.read(destinationProvider))) ...[
      container.read(selectedCharacterIdProvider),
      ?container.read(openModPageProvider)?.modId,
    ] else if (container.read(destinationProvider) == AppDestination.browse)
      for (final page in container.read(marketplaceRoutesProvider))
        switch (page) {
          MarketplaceModRoute(:final modId) => 'mod $modId',
          MarketplaceCreatorRoute(:final member) => 'creator ${member.idRow}',
        },
  ].join(' / ');

  Future<void> alt(WidgetTester tester, LogicalKeyboardKey arrow) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(arrow);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pump();
  }

  Future<void> side(WidgetTester tester, int button) async {
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse, buttons: button);
    await gesture.down(const Offset(200, 200));
    await gesture.up();
    await tester.pump();
  }

  Future<void> back(WidgetTester tester) => alt(tester, LogicalKeyboardKey.arrowLeft);
  Future<void> forward(WidgetTester tester) => alt(tester, LogicalKeyboardKey.arrowRight);
  Future<void> escape(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
  }

  for (final (name, back, forward) in [
    ('Alt+Left and Alt+Right', back, forward),
    (
      "the mouse's side buttons",
      (WidgetTester t) => side(t, kBackMouseButton),
      (WidgetTester t) => side(t, kForwardMouseButton),
    ),
  ]) {
    testWidgets('$name go through every page visited, across the app', (tester) async {
      await pump(tester);
      showModPage(container, hoodie);
      await tester.pump();
      container.read(marketplaceRoutesProvider.notifier).openFromGrid(7);
      go(AppDestination.browse);
      await tester.pump();
      go(AppDestination.settings);
      await tester.pump();

      const visited = ['characters / ellen', 'characters / ellen / Hoodie', 'browse / mod 7', 'settings'];
      for (final place in visited.reversed) {
        expect(shown(), place);
        await back(tester);
      }
      expect(shown(), visited.first, reason: 'nothing before the first');
      for (final place in visited) {
        expect(shown(), place);
        await forward(tester);
      }
      expect(shown(), visited.last, reason: 'nothing after the last');
    });
  }

  testWidgets('back after Find mods returns to the character', (tester) async {
    await pump(tester);
    await showBrowseFor(container, 'ellen');
    await tester.pump();
    expect(shown(), 'browse');
    await back(tester);
    expect(shown(), 'characters / ellen');
  });

  testWidgets('back returns to the character that was on screen, though picking one is no step', (tester) async {
    await pump(tester);
    container.read(selectedCharacterIdProvider.notifier).state = 'miyabi';
    await tester.pump();
    // The palette opens a mod of another character.
    showModPage(container, dress);
    await tester.pump();
    expect(shown(), 'characters / alice / Dress');
    await back(tester);
    expect(shown(), 'characters / miyabi');
    await back(tester);
    expect(shown(), 'characters / miyabi');
    await forward(tester);
    expect(shown(), 'characters / alice / Dress');
    expect(container.read(selectedModIdProvider), 'Dress');
  });

  testWidgets("Escape closes a mod's page and stays in the Library", (tester) async {
    await pump(tester);
    go(AppDestination.browse);
    await tester.pump();
    go(AppDestination.allMods);
    await tester.pump();
    showModPage(container, hoodie);
    await tester.pump();

    await escape(tester);
    expect(shown(), 'allMods / ellen');
    await escape(tester);
    expect(shown(), 'allMods / ellen', reason: 'no page left to close');

    // The closed page is ahead, not behind.
    await back(tester);
    expect(shown(), 'browse');
    await forward(tester);
    await forward(tester);
    expect(shown(), 'allMods / ellen / Hoodie');
  });

  testWidgets('a page closed onto one not visited before it is ahead too, not behind', (tester) async {
    await pump(tester);
    // Straight to a mod's page in Browse, as the update dialog does, then up to the grid.
    container.read(marketplaceRoutesProvider.notifier).openFromGrid(7);
    go(AppDestination.browse);
    await tester.pump();
    await escape(tester);
    expect(shown(), 'browse');
    await back(tester);
    expect(shown(), 'characters / ellen');
    await forward(tester);
    await forward(tester);
    expect(shown(), 'browse / mod 7');
  });

  testWidgets("a mod's page returned to from the sidebar and then closed is not behind", (tester) async {
    await pump(tester);
    showModPage(container, hoodie);
    await tester.pump();
    go(AppDestination.settings);
    await tester.pump();
    goToLibraryView(container, AppDestination.characters);
    await tester.pump();
    expect(shown(), 'characters / ellen / Hoodie');
    await escape(tester);
    expect(shown(), 'characters / ellen');
    await back(tester);
    expect(shown(), 'settings');
  });

  testWidgets('somewhere new after going back drops what was ahead', (tester) async {
    await pump(tester);
    go(AppDestination.addons);
    await tester.pump();
    await back(tester);
    go(AppDestination.loadouts);
    await tester.pump();
    await forward(tester);
    expect(shown(), 'loadouts');
    await back(tester);
    expect(shown(), 'characters / ellen');
  });

  testWidgets('a deleted mod is skipped, and a renamed one opens under its new name', (tester) async {
    await pump(tester);
    showModPage(container, hoodie);
    await tester.pump();
    go(AppDestination.addons);
    await tester.pump();
    showModPage(container, dress);
    await tester.pump();
    go(AppDestination.settings);
    await tester.pump();

    container.read(libraryProvider.notifier).put([hoodie.copyWith(id: 'Hoodie 2')]);
    await tester.pump();
    await back(tester);
    expect(shown(), 'addons');
    await back(tester);
    expect(shown(), 'characters / ellen / Hoodie 2');
  });

  testWidgets('a dialog keeps the page under it where it is', (tester) async {
    await pump(tester);
    showModPage(container, hoodie);
    await tester.pump();
    showDialog<void>(
      context: tester.element(find.byType(BackAndForward)),
      builder: (_) => const AlertDialog(content: Text('A dialog')),
    );
    await tester.pumpAndSettle();
    await back(tester);
    await escape(tester);
    await tester.pumpAndSettle();
    expect(find.text('A dialog'), findsNothing);
    expect(shown(), 'characters / ellen / Hoodie');
  });
}
