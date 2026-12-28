import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/core/palette.dart';
import 'package:zenith/screens/components/character_pick.dart';
import 'package:zenith/screens/components/member_choice.dart';
import 'package:zenith/screens/components/zenith_switch.dart';
import 'package:zenith/screens/dialogs/import_review_dialog.dart';
import 'package:zenith/services/import_review.dart';

import 'support/localized_harness.dart';

/// The review a drop opens before anything is copied (`docs/importing-mods.md` §2 to §4).
void main() {
  ImportItem item(
    String name, {
    String? guess,
    ImportSourceKind kind = ImportSourceKind.folder,
    String? label,
    int? bytes,
  }) => ImportItem(
    id: name,
    sources: ['/drop/$name'],
    label: label ?? name,
    kind: kind,
    name: name,
    bytes: bytes,
    guessedCharacter: guess,
  );

  // The canvas's three rows: a clean archive, one the library already has, and one with no character.
  List<ImportItem> canvasItems() => [
    item(
      'Winter Maid Uniform',
      guess: 'ellen',
      kind: ImportSourceKind.archive,
      label: 'EllenMaidWinter_v1_4.zip',
      bytes: 186 * 1024 * 1024,
    ),
    item(
      'Shark Hoodie Recolor',
      guess: 'ellen',
      kind: ImportSourceKind.archive,
      label: 'SharkHoodie_2.1.7z',
      bytes: 142 * 1024 * 1024,
    ),
    item('new_outfit_final', bytes: 77 * 1024 * 1024),
  ];

  List<ExistingMod> library({bool busy = false, DateTime? installedAt}) => [
    ExistingMod(
      id: 'Shark Hoodie Recolor',
      characterId: 'ellen',
      installedAt: installedAt ?? DateTime(2026, 8, 12),
      busy: busy,
    ),
  ];

  ImportReviewResult? result;
  var closed = false;
  final turnedOn = <bool>[];

  Future<void> open(
    WidgetTester tester,
    List<ImportItem> items, {
    List<ExistingMod>? existing,
    Brightness brightness = Brightness.dark,
  }) async {
    result = null;
    closed = false;
    turnedOn.clear();
    await pumpLocalized(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await showImportReviewDialog(
              context,
              items: items,
              library: existing ?? const [],
              turnOnWriter: (on) async => turnedOn.add(on),
            );
            closed = true;
          },
          child: const Text('open'),
        ),
      ),
      brightness: brightness,
      surfaceSize: const Size(1000, 900),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expectBuilt(ImportReviewDialog);
  }

  Finder confirm() => find.byKey(const ValueKey('import_confirm'));

  bool confirmEnabled(WidgetTester tester) => tester.widget<FilledButton>(confirm()).onPressed != null;

  /// Files the row's pill under [name] through its popover.
  Future<void> pick(WidgetTester tester, int row, String name) async {
    await tester.tap(find.byType(CharacterPick).at(row));
    await tester.pumpAndSettle();
    await tester.tap(find.text(name).last);
    await tester.pumpAndSettle();
  }

  group('the canvas\'s three rows', () {
    testWidgets('say what each one is, and what the library already has', (tester) async {
      await open(tester, canvasItems(), existing: library());

      expect(find.text('Import 3 mods'), findsOneWidget);
      expect(
        find.text('Check where each one goes. Names, characters and types are guessed from the files.'),
        findsOneWidget,
      );
      expect(find.text('EllenMaidWinter_v1_4.zip · 186 MB'), findsOneWidget);
      expect(find.text('new_outfit_final/ · folder · 77.0 MB'), findsOneWidget);
      expect(find.text('Ellen Joe already has a mod with this name, installed 2026-08-12.'), findsOneWidget);
      expect(find.text('Update it'), findsOneWidget);
      expect(find.text('Keep both'), findsOneWidget);
      expect(find.text('A copy of the current mod is saved first, then its files are replaced with these.'), findsOneWidget);
      expect(find.text('Choose a character or type'), findsOneWidget, reason: 'the row with no character asks');
      expect(find.text('Turn on after import'), findsOneWidget);
    });

    testWidgets('keep Import off, and say why under the card, until the third row has a character', (tester) async {
      await open(tester, canvasItems(), existing: library());

      expect(confirmEnabled(tester), isFalse);
      expect(find.text('Import 3'), findsOneWidget);
      expect(find.text('Choose a character or type for new_outfit_final to continue'), findsOneWidget);

      await pick(tester, 2, 'Unassigned');

      expect(confirmEnabled(tester), isTrue);
      expect(find.byKey(const ValueKey('import_blocked')), findsNothing);
    });

    testWidgets('answer with every row as it stands, Update it as it was preselected', (tester) async {
      await open(tester, canvasItems(), existing: library());
      await pick(tester, 2, 'Unassigned');

      await tester.tap(confirm());
      await tester.pumpAndSettle();

      expect(closed, isTrue);
      final rows = result!.rows;
      expect(rows.map((r) => r.finalName), ['Winter Maid Uniform', 'Shark Hoodie Recolor', 'new_outfit_final']);
      expect(rows.map((r) => r.updates), [false, true, false]);
      expect(rows.map((r) => r.character), ['ellen', 'ellen', 'unknown']);
      expect(result!.turnOn, isFalse);
    });
  });

  group('a mod the library already has', () {
    testWidgets('Keep both says what it will be added as, and Update it takes it back', (tester) async {
      await open(tester, canvasItems(), existing: library());

      await tester.tap(find.text('Keep both'));
      await tester.pumpAndSettle();
      expect(find.text('It will be added as Shark Hoodie Recolor (2).'), findsOneWidget);
      expect(find.text('A copy of the current mod is saved first, then its files are replaced with these.'), findsNothing);

      await tester.tap(find.text('Update it'));
      await tester.pumpAndSettle();
      expect(find.text('A copy of the current mod is saved first, then its files are replaced with these.'), findsOneWidget);
    });

    testWidgets('a name edited away from the existing mod is a plain new mod, and edited back is a clash again', (tester) async {
      await open(tester, canvasItems(), existing: library());
      final field = find.byKey(const ValueKey('import_name_Shark Hoodie Recolor'));

      await tester.enterText(field, 'Shark Hoodie Recolor 2');
      await tester.pumpAndSettle();
      expect(find.text('Update it'), findsNothing);

      await tester.enterText(field, 'shark hoodie recolor');
      await tester.pumpAndSettle();
      expect(find.text('Update it'), findsOneWidget, reason: 'the library is flat and the match ignores letter case');
    });

    testWidgets('a mod being written offers only Keep both, and says why', (tester) async {
      await open(tester, canvasItems(), existing: library(busy: true));

      expect(find.text('Update it'), findsNothing);
      expect(find.text('Keep both'), findsOneWidget);
      expect(
        find.text(
          "Shark Hoodie Recolor is being changed right now, so it can't be updated. Keep both, or import again once that's done.",
        ),
        findsOneWidget,
      );
    });

    testWidgets('an addon is left out of the import and its counts, until the row has another name', (tester) async {
      await open(
        tester,
        [item('Lamp', guess: 'ellen'), item('RabbitFX')],
        existing: [const ExistingMod(id: 'RabbitFX', characterId: 'cat_ui', isAddon: true)],
      );

      const note = "RabbitFX is an addon, so it isn't imported here. Update it on the Addons page.";
      expect(find.text(note), findsOneWidget);
      expect(find.text('Import 1 mod'), findsOneWidget);
      expect(confirmEnabled(tester), isTrue, reason: 'a row left out needs no character');
      expect(find.byType(CharacterPick), findsOneWidget, reason: 'and asks for none');

      bool typing() => tester
          .widget<EditableText>(find.descendant(of: find.byKey(const ValueKey('import_name_RabbitFX')), matching: find.byType(EditableText)))
          .focusNode
          .hasFocus;
      await tester.enterText(find.byKey(const ValueKey('import_name_RabbitFX')), 'Rabbit ears');
      await tester.pumpAndSettle();
      expect(typing(), isTrue, reason: 'the pick coming back leaves the field alone');
      expect(find.byType(CharacterPick), findsNWidgets(2));
      expect(find.text(note), findsNothing);
      expect(find.text('Import 2 mods'), findsOneWidget);
      expect(confirmEnabled(tester), isFalse, reason: 'now it does');

      await tester.enterText(find.byKey(const ValueKey('import_name_RabbitFX')), 'RabbitFX');
      await tester.pumpAndSettle();
      expect(typing(), isTrue);
      await tester.tap(confirm());
      await tester.pumpAndSettle();
      expect([for (final row in result!.rows) row.finalName], ['Lamp']);
      expect([for (final row in result!.leftOut) row.finalName], ['RabbitFX']);
    });

    testWidgets('a mod that has no install date is not given one', (tester) async {
      await open(
        tester,
        [item('Shark Hoodie Recolor', guess: 'ellen')],
        existing: [const ExistingMod(id: 'Shark Hoodie Recolor', characterId: 'ellen')],
      );

      expect(find.text('Ellen Joe already has a mod with this name.'), findsOneWidget);
    });

    testWidgets('a mod filed under a type says the library has it, not the type', (tester) async {
      await open(
        tester,
        [item('Menu Skin', guess: 'cat_ui')],
        existing: [ExistingMod(id: 'Menu Skin', characterId: 'cat_ui', installedAt: DateTime(2026, 8, 12))],
      );

      expect(find.text('Your library already has a mod with this name, installed 2026-08-12.'), findsOneWidget);
    });

    testWidgets('a patch on it that nothing records is said before the write', (tester) async {
      await open(
        tester,
        [item('Shark Hoodie Recolor', guess: 'ellen')],
        existing: [const ExistingMod(id: 'Shark Hoodie Recolor', characterId: 'ellen', flattensPatch: true)],
      );

      expect(find.textContaining('A patch is on this mod and nothing records which files are its'), findsOneWidget);

      await tester.tap(find.text('Keep both'));
      await tester.pumpAndSettle();
      expect(find.textContaining('A patch is on this mod'), findsNothing, reason: 'the existing mod is not touched');
    });
  });

  group('names', () {
    testWidgets('two rows with one name are told apart, and stop the import', (tester) async {
      await open(tester, [item('One', guess: 'ellen'), item('Two', guess: 'ellen')]);

      await tester.enterText(find.byKey(const ValueKey('import_name_Two')), 'One');
      await tester.pumpAndSettle();

      expect(find.text('Two of these have the same name.'), findsNWidgets(2));
      expect(confirmEnabled(tester), isFalse);
      expect(find.text('Fix the name of One and 1 more to continue'), findsOneWidget);
    });

    testWidgets('the cursor stays in the second name while "the same name" comes and goes', (tester) async {
      await open(tester, [item('Ellen maid', guess: 'ellen'), item('Two', guess: 'ellen')]);
      Key? focused() =>
          FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TextField>()?.key;
      const second = ValueKey('import_name_Two');

      await tester.enterText(find.byKey(second), 'Ellen maid');
      await tester.pumpAndSettle();
      expect(find.text('Two of these have the same name.'), findsNWidgets(2));
      expect(focused(), second);

      await tester.enterText(find.byKey(second), 'Ellen maid blue');
      await tester.pumpAndSettle();
      expect(find.text('Two of these have the same name.'), findsNothing);
      expect(focused(), second);
    });

    testWidgets('an invalid name says so under its field', (tester) async {
      await open(tester, [item('Fine', guess: 'ellen')]);

      await tester.enterText(find.byType(TextField), 'a/b');
      await tester.pumpAndSettle();

      expect(find.text("Name contains invalid characters"), findsOneWidget);
      expect(confirmEnabled(tester), isFalse);

      await tester.enterText(find.byType(TextField), 'CON');
      await tester.pumpAndSettle();

      expect(find.text("Windows can't use this name: it ends in a dot, or is a word it keeps for itself, such as CON"), findsOneWidget);
      expect(confirmEnabled(tester), isFalse);
    });

    testWidgets('an empty name asks for one', (tester) async {
      await open(tester, [item('Fine', guess: 'ellen')]);

      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();

      expect(find.text('Give the mod a name.'), findsOneWidget);
      expect(confirmEnabled(tester), isFalse);
    });
  });

  group('the keyboard and the footer', () {
    testWidgets('Enter in a name field imports when it can', (tester) async {
      await open(tester, [item('Fine', guess: 'ellen')]);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(closed, isTrue);
      expect(result!.rows.single.finalName, 'Fine');
    });

    testWidgets('Enter does nothing while the import is off', (tester) async {
      await open(tester, [item('Fine')]);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(closed, isFalse);
    });

    testWidgets('Escape and Cancel answer nothing', (tester) async {
      await open(tester, [item('Fine', guess: 'ellen')]);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      expect(result, isNull);

      await open(tester, [item('Fine', guess: 'ellen')]);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      expect(result, isNull);
    });

    testWidgets('Turn on after import is saved when switched, and comes back in the answer', (tester) async {
      await open(tester, [item('Fine', guess: 'ellen')]);

      await tester.tap(find.byType(ZenithSwitch));
      await tester.pumpAndSettle();
      expect(turnedOn, [true]);

      await tester.tap(find.text('Turn on after import'));
      await tester.pumpAndSettle();
      expect(turnedOn, [true, false], reason: 'the label is the switch\'s too');

      await tester.tap(find.byType(ZenithSwitch));
      await tester.pumpAndSettle();
      await tester.tap(confirm());
      await tester.pumpAndSettle();
      expect(result!.turnOn, isTrue);
    });

    testWidgets('the button names the count, and one mod reads in the singular', (tester) async {
      await open(tester, [item('Fine', guess: 'ellen')]);

      expect(find.text('Import 1 mod'), findsOneWidget);
      expect(find.text('Import 1'), findsOneWidget);
    });
  });

  group('a combined mod', () {
    testWidgets('is one row that says how many folders it holds', (tester) async {
      await open(tester, [
        ImportItem(
          id: 'combined',
          sources: const ['/drop/Body', '/drop/Hair'],
          label: 'Ellen Set',
          kind: ImportSourceKind.combined,
          name: 'Ellen Set',
          bytes: 5 * 1024 * 1024,
          guessedCharacter: 'ellen',
        ),
      ]);

      expect(find.text('Import 1 mod'), findsOneWidget);
      expect(find.text('2 folders, combined · 5.0 MB'), findsOneWidget);
    });
  });

  group('an agent with members', () {
    // The board's two Sunbringer rows: one whose name names Dracaene, and one that names only the agent.
    List<ImportItem> sunbringerItems() => [
      const ImportItem(
        id: 'Dracie Hoodie',
        sources: ['/drop/Dracie Hoodie'],
        label: 'Dracie_Hoodie_v2.zip',
        kind: ImportSourceKind.archive,
        name: 'Dracie Hoodie',
        bytes: 64 * 1024 * 1024,
        guessedCharacter: 'sunbringer',
        guessedMember: (member: 'dracaene'),
        memberTerm: 'Dracie',
      ),
      const ImportItem(
        id: 'Sunbringer Gala',
        sources: ['/drop/Sunbringer Gala'],
        label: 'SunbringerGala.7z',
        kind: ImportSourceKind.archive,
        name: 'Sunbringer Gala',
        bytes: 210 * 1024 * 1024,
        guessedCharacter: 'sunbringer',
      ),
    ];

    Finder changes(int row) => find.byType(MemberChoice).at(row);

    testWidgets('the row shows Changes and the reason, and Import waits for a pick', (tester) async {
      await open(tester, sunbringerItems());

      expect(find.text('Changes'), findsNWidgets(2));
      expect(find.text('Guessed from “Dracie” in the name.'), findsOneWidget);
      expect(find.text('The name doesn’t say which of them it changes. Pick one, or All three.'), findsOneWidget);
      expect(find.text('Choose what Sunbringer Gala changes to continue'), findsOneWidget);
      expect(confirmEnabled(tester), isFalse);

      await tester.tap(find.descendant(of: changes(1), matching: find.text('Lindverne')));
      await tester.pumpAndSettle();

      expect(find.text('The name doesn’t say which of them it changes. Pick one, or All three.'), findsNothing);
      expect(find.text('Picked by you.'), findsOneWidget, reason: 'the name gave no answer, so the pick is why');
      final picked = tester.widget<Text>(find.text('Picked by you.'));
      expect(picked.style?.color, ZenithPalette.of(tester.element(find.text('Picked by you.'))).text3);

      await tester.tap(find.descendant(of: changes(0), matching: find.text('Eldreda')));
      await tester.pumpAndSettle();
      expect(find.text('Guessed from “Dracie” in the name.'), findsNothing);
      expect(find.text('Picked by you.'), findsOneWidget, reason: 'a row whose name guessed says nothing after a pick');
      await tester.tap(find.descendant(of: changes(0), matching: find.text('Dracaene')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('import_blocked')), findsNothing);
      expect(confirmEnabled(tester), isTrue);

      await tester.tap(confirm());
      await tester.pumpAndSettle();
      expect(result!.rows.map((r) => r.member), [(member: 'dracaene'), (member: 'lindverne')]);
    });

    testWidgets('two rows waiting say how many more', (tester) async {
      await open(tester, [
        sunbringerItems()[1],
        const ImportItem(
          id: 'Sunbringer Ball',
          sources: ['/drop/Sunbringer Ball'],
          label: 'Sunbringer Ball',
          kind: ImportSourceKind.folder,
          name: 'Sunbringer Ball',
          guessedCharacter: 'sunbringer',
        ),
      ]);

      expect(find.text('Choose what Sunbringer Gala and 1 more change to continue'), findsOneWidget);
    });

    testWidgets('picking another character forgets the pick and takes the row away', (tester) async {
      await open(tester, sunbringerItems());
      await tester.tap(find.descendant(of: changes(1), matching: find.text('All three')));
      await tester.pumpAndSettle();
      expect(confirmEnabled(tester), isTrue);

      /// Files row 1 under [name], found through the picker's search.
      Future<void> search(String name) async {
        await tester.tap(find.byType(CharacterPick).at(1));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, name);
        await tester.pumpAndSettle();
        await tester.tap(find.text(name).last);
        await tester.pumpAndSettle();
      }

      await search('Ellen Joe');
      expect(find.byType(MemberChoice), findsOneWidget, reason: 'Ellen has no members');
      await search('Sunbringer');
      expect(find.text('Choose what Sunbringer Gala changes to continue'), findsOneWidget);
    });

    testWidgets("the clash sentence names the existing mod's member", (tester) async {
      await open(
        tester,
        [sunbringerItems()[1]],
        existing: [
          ExistingMod(
            id: 'Sunbringer Gala',
            characterId: 'sunbringer',
            characterMember: 'eldreda',
            installedAt: DateTime(2026, 11, 28),
          ),
        ],
      );

      expect(find.text('Sunbringer · Eldreda already has a mod with this name, installed 2026-11-28.'), findsOneWidget);
      expect(confirmEnabled(tester), isTrue, reason: 'an update keeps the member it has');
    });
  });

  group('in Ukrainian and on paper', () {
    testWidgets('the title takes the form the count asks for', (tester) async {
      result = null;
      await pumpLocalized(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showImportReviewDialog(
              context,
              items: [item('A', guess: 'ellen'), item('B', guess: 'ellen'), item('C', guess: 'ellen')],
              library: const [],
              turnOnWriter: (_) async {},
            ),
            child: const Text('open'),
          ),
        ),
        locale: const Locale('uk'),
        brightness: Brightness.light,
        surfaceSize: const Size(1000, 900),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Імпортувати 3 моди'), findsOneWidget);
    });
  });
}
