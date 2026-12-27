import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/core/palette.dart';
import 'package:mod_manager_flutter/screens/components/character_pick.dart';
import 'package:mod_manager_flutter/screens/components/character_tile.dart';
import 'package:mod_manager_flutter/screens/components/member_step_box.dart';
import 'package:mod_manager_flutter/screens/components/zenith_menu.dart';
import 'package:mod_manager_flutter/utils/zzz_characters.dart';

import 'support/all_mods_harness.dart' show loadTableFonts;
import 'support/localized_harness.dart';

/// The pill that shows a mod's character and the list it opens.
void main() {
  String? picked;

  Future<void> pump(WidgetTester tester, {String? groupId = 'ellen', bool offerUnassigned = true, Brightness brightness = Brightness.dark}) async {
    picked = null;
    await pumpLocalized(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: SizedBox(
            width: 300,
            child: CharacterPick(groupId: groupId, offerUnassigned: offerUnassigned, onChanged: (choice) => picked = choice.id),
          ),
        ),
      ),
      brightness: brightness,
    );
    expectBuilt(CharacterPick);
  }

  Future<void> openList(WidgetTester tester) async {
    await tester.tap(find.byType(CharacterPick));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
  }


  testWidgets('shows the character on its tile, in a 36px pill', (tester) async {
    await pump(tester);

    expect(find.text('Ellen Joe'), findsOneWidget);
    expect(tester.widget<CharacterTile>(find.byType(CharacterTile)).groupId, 'ellen');
    expect(tester.getSize(find.byType(CharacterPick)).height, 36);
    expect(tester.getSize(find.byType(CharacterPick)).width, 300);
  });

  testWidgets('with no choice made, is amber and asks for one', (tester) async {
    await pump(tester, groupId: null);

    final palette = ZenithPalette.dark(AccentChoice.violet);
    expect(find.text('Choose a character or type'), findsOneWidget);
    expect(find.byType(CharacterTile), findsNothing);
    expect(tester.widget<Text>(find.text('Choose a character or type')).style!.color, palette.needsPick.foreground);
    final material = tester.widget<Material>(find.descendant(of: find.byType(CharacterPick), matching: find.byType(Material)).first);
    expect(material.color, palette.needsPick.background);
  });

  group('the list', () {
    testWidgets('opens under the pill, with Unassigned, the types, then the agents A to Z', (tester) async {
      await pump(tester);
      await openList(tester);

      final pill = tester.getRect(find.byType(CharacterPick));
      expect(tester.getTopLeft(find.byType(TextField)).dy, greaterThan(pill.bottom));
      expect(find.text('TYPES'), findsOneWidget);
      expect(find.text('AGENTS'), findsOneWidget);
      double y(String label) => tester.getTopLeft(find.text(label).last).dy;
      expect(y('Unassigned'), lessThan(y('TYPES')));
      expect(y('TYPES'), lessThan(y('UI')));
      expect(y('Misc'), lessThan(y('AGENTS')));
      expect(y('AGENTS'), lessThan(y('Alexandrina Sebastiane')));
      expect(y('Alexandrina Sebastiane'), lessThan(y('Alice Thymefield')));
    });

    testWidgets('marks the current one with a check', (tester) async {
      await pump(tester);
      await openList(tester);

      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    });

    testWidgets('leaves Unassigned out when it is not offered', (tester) async {
      await pump(tester, offerUnassigned: false);
      await openList(tester);

      expect(find.text('Unassigned'), findsNothing);
    });

    testWidgets('a press on a row picks it and closes the list', (tester) async {
      await pump(tester);
      await openList(tester);
      await tester.tap(find.text('Texture'));
      await tester.pumpAndSettle();

      expect(picked, 'cat_texture');
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('Unassigned picks the unknown id', (tester) async {
      await pump(tester);
      await openList(tester);
      await tester.tap(find.text('Unassigned'));
      await tester.pumpAndSettle();

      expect(picked, unknownCharacterId);
    });

    testWidgets('the search narrows by name, and Enter picks the first match', (tester) async {
      await pump(tester);
      await openList(tester);
      await tester.enterText(find.byType(TextField), 'miya');
      await tester.pumpAndSettle();

      expect(find.text('Hoshimi Miyabi'), findsOneWidget);
      expect(find.text('Texture'), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(picked, 'miyabi');
    });

    testWidgets('a search that matches nothing says so', (tester) async {
      await pump(tester);
      await openList(tester);
      await tester.enterText(find.byType(TextField), 'zzzzqq');
      await tester.pumpAndSettle();

      expect(find.text('No characters or types match'), findsOneWidget);
    });

    testWidgets('the arrow keys move the hot row and Enter picks it', (tester) async {
      await pump(tester);
      await openList(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(picked, 'cat_ui', reason: 'Unassigned, then UI');
    });

    testWidgets('Escape closes the list and picks nothing', (tester) async {
      await pump(tester);
      await openList(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(picked, isNull);
      expect(find.byType(TextField), findsNothing);
    });
  });

  group('the install picker', () {
    CharacterChoice? choice;
    var answered = false;

    Finder step() => find.byType(InstallMembersStep);
    Finder option(String label) => find.descendant(of: step(), matching: find.text(label));
    bool stepHasFocus() =>
        FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<InstallMembersStep>() != null;
    bool searchHasFocus() =>
        FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TextField>() != null;

    Future<void> openInstall(
      WidgetTester tester, {
      String currentId = 'sunbringer',
      String? currentMember,
      bool askMember = true,
    }) async {
      choice = null;
      answered = false;
      await pumpLocalized(
        tester,
        Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () async {
                choice = await showCharacterPicker(
                  context,
                  currentId: currentId,
                  currentMember: currentMember,
                  offerUnassigned: true,
                  askMember: askMember,
                );
                answered = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> clickSunbringer(WidgetTester tester) async {
      await tester.enterText(find.byType(TextField), 'sunbr');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sunbringer'));
      await tester.pumpAndSettle();
    }

    testWidgets('opening on Sunbringer · Eldreda shows the step with Eldreda picked and the search focused',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await openInstall(tester, currentMember: 'eldreda');

      expect(step(), findsOneWidget);
      expect(option('Members'), findsOneWidget);
      expect(find.text('Changes'), findsNothing);
      for (final label in ['All three', 'Eldreda', 'Lindverne', 'Dracaene']) {
        expect(option(label), findsOneWidget, reason: label);
      }
      expect(find.text('Everything'), findsNothing, reason: 'an install files under one answer');
      expect(tester.getSemantics(option('Eldreda')), isSemantics(label: 'Eldreda', isChecked: true));
      expect(tester.getSemantics(option('All three')), isSemantics(label: 'All three', isChecked: false));
      expect(searchHasFocus(), isTrue);
      expect(stepHasFocus(), isFalse);
      expect(find.text('AGENTS'), findsOneWidget, reason: 'the list stays as it is');
      expect(
        tester.getTopLeft(step()).dy,
        allOf(greaterThan(tester.getBottomLeft(find.byType(TextField)).dy), lessThan(tester.getTopLeft(find.text('Unassigned')).dy)),
        reason: 'under the search, over the list',
      );
      semantics.dispose();
    });

    testWidgets('opening on a Sunbringer row with no member shows All three picked', (tester) async {
      final semantics = tester.ensureSemantics();
      await openInstall(tester);
      expect(tester.getSemantics(option('All three')), isSemantics(label: 'All three', isChecked: true));
      expect(tester.getSemantics(option('Eldreda')), isSemantics(label: 'Eldreda', isChecked: false));
      semantics.dispose();
    });

    testWidgets('one click on Lindverne answers Sunbringer · Lindverne', (tester) async {
      await openInstall(tester, currentMember: 'eldreda');
      await tester.tap(option('Lindverne'));
      await tester.pumpAndSettle();
      expect(answered, isTrue);
      expect(choice, (id: 'sunbringer', member: 'lindverne'));
      expect(step(), findsNothing);
    });

    testWidgets("the step is the shared box's compact form", (tester) async {
      await openInstall(tester, currentMember: 'eldreda');
      expect(tester.widget<MemberStepBox<String?>>(find.byType(MemberStepBox<String?>)).compact, isTrue);
    });

    testWidgets('the picker grows by the step and no more, so the list keeps its height', (tester) async {
      // The app's fonts, since the test font's square letters wrap the step's pills onto more rows.
      await loadTableFonts(tester);
      double listHeight() => tester.getSize(find.byType(SingleChildScrollView)).height;
      double pickerHeight() => tester.getSize(find.byType(ZenithMenuSurface)).height;
      await openInstall(tester, currentId: 'ellen');
      final (list, picker) = (listHeight(), pickerHeight());
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await openInstall(tester, currentMember: 'eldreda');
      final stepHeight = tester.getSize(step()).height;
      expect(listHeight(), closeTo(list, 1));
      expect(pickerHeight() - picker, closeTo(stepHeight, 1), reason: 'the allowance is what the step takes');
      expect(stepHeight, lessThan(110), reason: 'compact, under the board-sized box and its margin of 126px');
    });

    testWidgets('opening on an ordinary agent shows no step', (tester) async {
      await openInstall(tester, currentId: 'ellen');
      expect(step(), findsNothing);
      expect(find.text('Members'), findsNothing);
    });

    testWidgets('closing without a choice answers nothing', (tester) async {
      await openInstall(tester, currentMember: 'eldreda');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(answered, isTrue);
      expect(choice, isNull);

      await openInstall(tester, currentMember: 'eldreda');
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(answered, isTrue);
      expect(choice, isNull, reason: 'a click outside closes it the same way');
    });

    testWidgets('Tab reaches the visible step, the arrows move and Enter picks', (tester) async {
      await openInstall(tester, currentMember: 'eldreda');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(stepHasFocus(), isTrue);
      expect(option('move'), findsOneWidget, reason: 'the hint shows while the step has the keyboard');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(choice, (id: 'sunbringer', member: 'lindverne'), reason: 'the step starts on Eldreda');
    });

    testWidgets('the arrow keys in the search still move the hot row, and Enter picks it', (tester) async {
      await openInstall(tester, currentMember: 'eldreda');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(choice, (id: 'cat_ui', member: null), reason: 'Unassigned, then UI');
    });

    testWidgets('clicking an agent with members picks it, focuses its step, and closing answers all three',
        (tester) async {
      await openInstall(tester, currentId: 'ellen');
      await clickSunbringer(tester);
      expect(answered, isFalse, reason: 'an agent with members asks one more thing');
      expect(stepHasFocus(), isTrue);
      expect(
        tester.widget<ZenithMenuRow>(find.ancestor(of: find.byIcon(Icons.check_rounded), matching: find.byType(ZenithMenuRow))).label,
        'Sunbringer',
        reason: 'the check moves to the pick',
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(answered, isTrue);
      expect(choice, (id: 'sunbringer', member: null));

      await openInstall(tester, currentId: 'ellen');
      await clickSunbringer(tester);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(choice, (id: 'sunbringer', member: null), reason: 'a click outside closes it the same way');
    });

    testWidgets("clicking the row's own agent again keeps its member when closed", (tester) async {
      await openInstall(tester, currentMember: 'eldreda');
      await clickSunbringer(tester);
      expect(stepHasFocus(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(choice, (id: 'sunbringer', member: 'eldreda'));
    });

    testWidgets('clicking an ordinary agent picks it and closes', (tester) async {
      await openInstall(tester, currentMember: 'eldreda');
      await tester.enterText(find.byType(TextField), 'ellen');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ellen Joe'));
      await tester.pumpAndSettle();
      expect(choice, (id: 'ellen', member: null));
    });

    testWidgets('without askMember there is no step, and an agent with members is picked at once', (tester) async {
      await openInstall(tester, askMember: false, currentMember: 'eldreda');
      expect(step(), findsNothing);
      await clickSunbringer(tester);
      expect(choice, (id: 'sunbringer', member: null));
    });

    testWidgets("a five-member agent's step lists the whole agent and five more", (tester) async {
      const names = ['Aria', 'Brielle', 'Coda', 'Dulcie', 'Ember'];
      final quintet = CharacterData(
        id: 'starling_quintet',
        briefName: 'Starling Quintet',
        attribute: AgentAttribute.ether,
        members: [for (final name in names) CharacterMember(id: name.toLowerCase(), name: name)],
      );
      final semantics = tester.ensureSemantics();
      String? pickedMember = 'none';
      await pumpLocalized(
        tester,
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 320,
            child: InstallMembersStep(agent: quintet, member: 'coda', onPick: (member) => pickedMember = member),
          ),
        ),
      );
      expectBuilt(InstallMembersStep);
      for (final label in ['All five', ...names]) {
        expect(option(label), findsOneWidget, reason: label);
      }
      expect(tester.getSemantics(option('Coda')), isSemantics(label: 'Coda', isChecked: true));
      await tester.tap(option('Ember'));
      expect(pickedMember, 'ember');
      await tester.tap(option('All five'));
      expect(pickedMember, isNull);
      semantics.dispose();
    });
  });

  testWidgets('Arrow Down on the focused pill opens the list', (tester) async {
    await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsOneWidget);
  });
}
