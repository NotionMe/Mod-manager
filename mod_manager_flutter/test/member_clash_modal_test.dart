import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/screens/dialogs/member_clash_modal.dart';
import 'package:mod_manager_flutter/utils/member_clash.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';
import 'package:mod_manager_flutter/utils/zzz_characters.dart';

import 'support/localized_harness.dart';

/// The popup before turning on a mod that would turn off a mod another of an agent's members wears
/// (`docs/agent-members.md` §6.1).
void main() {
  ModInfo mod(String id, {String characterId = 'sunbringer', String? member, bool active = false}) =>
      ModInfo(id: id, name: id, characterId: characterId, characterMember: member, isActive: active);

  /// The rows, as "member: now -> after", each side the mods' names joined by commas.
  List<String> rows(WidgetTester tester) => [
    for (final row in tester.widgetList<MemberClashRow>(find.byType(MemberClashRow)))
      '${row.look.member.name}: ${row.look.now.map((m) => m.name).join(', ')} -> '
          '${row.look.after.map((m) => m.name).join(', ')}',
  ];

  /// Pumps a button that asks, and presses it; the answer lands in the returned list.
  Future<List<bool>> ask(
    WidgetTester tester, {
    required List<ModInfo> library,
    required ModInfo turningOn,
  }) async {
    final answers = <bool>[];
    final switchOff = modsToSwitchOff(library, turningOn, const {}, agentsDefault: true);
    await pumpLocalized(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => answers.add(
            await confirmMemberClash(
              context,
              turningOn: turningOn,
              switchOff: modsByIds(library, switchOff),
              view: memberClashView(library, turningOn, switchOff),
            ),
          ),
          child: const Text('ask'),
        ),
      ),
    );
    await tester.tap(find.text('ask'));
    await tester.pumpAndSettle();
    expectBuilt(MemberClashModal);
    return answers;
  }

  testWidgets('a mod for all three names what it turns off and each of them now and after', (tester) async {
    final gala = mod('Gala Night');
    final library = [
      mod('Battle Maid', member: 'eldreda', active: true),
      mod('Dracie Hoodie', member: 'dracaene', active: true),
      gala,
    ];
    final answers = await ask(tester, library: library, turningOn: gala);

    expect(find.text('Turn on Gala Night?'), findsOneWidget);
    expect(find.text('Sunbringer · for all three'), findsOneWidget);
    expect(find.text('Gala Night changes all three of them, so it turns off Battle Maid and Dracie Hoodie.'), findsOneWidget);
    expect(find.text('CHARACTER'), findsOneWidget);
    expect(find.text('NOW'), findsOneWidget);
    expect(find.text('AFTER'), findsOneWidget);
    expect(rows(tester), [
      'Eldreda: Battle Maid -> Gala Night',
      'Lindverne:  -> Gala Night',
      'Dracaene: Dracie Hoodie -> Gala Night',
    ]);
    expect(find.text('Default look'), findsOneWidget, reason: "Lindverne wears nothing now");
    expect(find.text('One at a time is on for Sunbringer: each of them wears one mod at a time.'), findsOneWidget);
    expect(find.text('Nothing is deleted'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Turn on Gala Night'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(answers, [false]);
    expect(find.byType(MemberClashModal), findsNothing);
  });

  testWidgets('the button says yes, and Escape says no', (tester) async {
    final gala = mod('Gala Night');
    final library = [mod('Battle Maid', member: 'eldreda', active: true), gala];
    final answers = await ask(tester, library: library, turningOn: gala);

    await tester.tap(find.text('Turn on Gala Night'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ask'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(answers, [true, false]);
  });

  testWidgets('a member mod turning off a mod for all three says the others go back to their default look', (
    tester,
  ) async {
    final battle = mod('Battle Maid', member: 'eldreda');
    final library = [mod('Gala Night', active: true), battle];
    await ask(tester, library: library, turningOn: battle);

    expect(find.text('Turn on Battle Maid?'), findsOneWidget);
    expect(find.text('Sunbringer · for Eldreda'), findsOneWidget);
    expect(
      find.text(
        'Gala Night is on, and it changes all three. A mod is on or off as a whole, so turning it off for Eldreda puts '
        'Lindverne and Dracaene back on their default look too.',
      ),
      findsOneWidget,
    );
    expect(rows(tester), [
      'Eldreda: Gala Night -> Battle Maid',
      'Lindverne: Gala Night -> ',
      'Dracaene: Gala Night -> ',
    ]);
    expect(find.text('Default look'), findsNWidgets(2));
    expect(find.widgetWithText(FilledButton, 'Turn on Battle Maid'), findsOneWidget);
  });

  testWidgets('a move asks Move rather than Turn on', (tester) async {
    final battle = mod('Battle Maid', member: 'eldreda');
    final library = [mod('Gala Night', active: true), battle];
    await pumpLocalized(
      tester,
      MemberClashModal(
        agent: characterById('sunbringer')!,
        turningOn: battle,
        switchOff: [library.first],
        view: memberClashView(library, battle, {'Gala Night'}),
        move: true,
      ),
    );
    expectBuilt(MemberClashModal);
    expect(find.text('Move Battle Maid?'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Move Battle Maid'), findsOneWidget);
  });

  testWidgets('a five-member agent shows five rows', (tester) async {
    const names = ['Ada', 'Bea', 'Cal', 'Dov', 'Eve'];
    final agent = CharacterData(
      id: 'quintet',
      briefName: 'Quintet',
      members: [for (final n in names) CharacterMember(id: n.toLowerCase(), name: n)],
    );
    final whole = mod('Five Suits', characterId: 'quintet');
    final ada = mod('Ada Coat', characterId: 'quintet', member: 'ada', active: true);
    await pumpLocalized(
      tester,
      MemberClashModal(
        agent: agent,
        turningOn: whole,
        switchOff: [ada],
        view: [
          for (final m in agent.members)
            (member: m, now: m.id == 'ada' ? [ada] : const <ModInfo>[], after: [whole]),
        ],
      ),
    );
    expectBuilt(MemberClashModal);

    expect(find.byType(MemberClashRow), findsNWidgets(5));
    for (final n in names) {
      expect(find.text(n), findsOneWidget);
    }
    expect(find.text('Quintet · for all five'), findsOneWidget);
    expect(find.text('Five Suits changes all five of them, so it turns off Ada Coat.'), findsOneWidget);
  });
}
