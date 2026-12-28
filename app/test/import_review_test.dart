import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/import_review.dart';
import 'package:zenith/utils/member_tabs.dart';
import 'package:zenith/utils/zzz_characters.dart';

/// The import review's rules, with no dialog and no library on disk (`docs/importing-mods.md` §2 to §4).
void main() {
  ImportItem item(
    String name, {
    String? id,
    String? guess,
    String? picked,
    OnClash choice = OnClash.update,
  }) => ImportItem(
    id: id ?? name,
    sources: ['/drop/$name'],
    label: name,
    kind: ImportSourceKind.folder,
    name: name,
    guessedCharacter: guess,
    pickedCharacter: picked,
    choice: choice,
  );

  ExistingMod existing(String id, {String character = 'ellen', bool busy = false}) =>
      ExistingMod(id: id, characterId: character, busy: busy);

  group('a row with the name of an addon', () {
    const addon = ExistingMod(id: 'RabbitFX', characterId: 'cat_ui', isAddon: true);

    test('is left out, whatever the answer, a missing character or a patch', () {
      final review = evaluateImport([
        item('rabbitfx'),
        const ImportItem(
          id: 'p',
          sources: ['/drop/p'],
          label: 'p',
          kind: ImportSourceKind.folder,
          name: 'RabbitFX',
          isPatch: true,
        ),
        item('Lamp', guess: 'cat_ui'),
      ], const [addon]);

      expect([for (final row in review.rows) row.leftOut], [true, true, false]);
      expect(review.rows.first.updates, isFalse);
      expect(review.rows.first.finalName, 'RabbitFX', reason: 'it takes no name of its own');
      expect([for (final row in review.rows) row.problem], everyElement(isNull));
      expect([for (final row in review.importing) row.finalName], ['Lamp']);
      expect(review.canImport, isTrue);
    });

    test('alone leaves nothing to import', () {
      final review = evaluateImport([item('RabbitFX', guess: 'cat_ui')], const [addon]);
      expect(review.canImport, isFalse);
      expect(review.blocked, isNull);
    });

    test('is an ordinary row again under a free name', () {
      final review = evaluateImport([item('RabbitFX', guess: 'cat_ui').copyWith(name: 'Rabbit ears')], const [addon]);
      expect(review.rows.single.leftOut, isFalse);
      expect(review.canImport, isTrue);
    });
  });

  group('a dropped patch with the name of a mod', () {
    ImportItem patch({String? guess, OnClash choice = OnClash.update}) => ImportItem(
      id: 'p',
      sources: const ['/drop/Maid'],
      label: 'Maid',
      kind: ImportSourceKind.folder,
      name: 'Maid',
      guessedCharacter: guess,
      choice: choice,
      isPatch: true,
    );

    test('never updates the mod, and starts where it is filed', () {
      final row = evaluateImport([patch(guess: 'nicole')], [existing('Maid')]).rows.single;

      expect(row.patchOfNamesake, isTrue);
      expect(row.updates, isFalse);
      expect(row.finalName, 'Maid (2)');
      expect(row.character, 'ellen');
    });

    test('updates a mod that is that patch alone', () {
      const alone = ExistingMod(id: 'Maid', characterId: 'ellen', isPatch: true);
      final row = evaluateImport([patch()], const [alone]).rows.single;

      expect(row.patchOfNamesake, isFalse);
      expect(row.updates, isTrue);
    });

    test('stays a patch while its row is edited', () {
      final edited = patch().copyWith(name: 'Maid', choice: OnClash.update);
      expect(evaluateImport([edited], [existing('Maid')]).rows.single.updates, isFalse);
    });
  });

  group('the character', () {
    test('is the guess until the user picks one, and the pick wins', () {
      final guessed = evaluateImport([item('A', guess: 'ellen')], const []);
      expect(guessed.rows.single.character, 'ellen');

      final picked = evaluateImport([item('A', guess: 'ellen', picked: 'cat_ui')], const []);
      expect(picked.rows.single.character, 'cat_ui');
    });

    test('is missing when nothing says, which stops the import and names the row', () {
      final review = evaluateImport([item('Shark'), item('Hood', guess: 'ellen'), item('Fin')], const []);

      expect(review.canImport, isFalse);
      expect(review.blocked!.kind, BlockedKind.character);
      expect(review.blocked!.name, 'Shark');
      expect(review.blocked!.more, 1);
    });

    test('Unassigned is an answer', () {
      final review = evaluateImport([item('A', picked: 'unknown')], const []);

      expect(review.canImport, isTrue);
    });
  });

  group('the name', () {
    test('an empty or invalid name stops the import, and the row is named by its source when it is empty', () {
      const blank = ImportItem(
        id: 'x',
        sources: ['/drop/folder_x'],
        label: 'folder_x',
        kind: ImportSourceKind.folder,
        name: '  ',
        guessedCharacter: 'ellen',
      );
      final empty = evaluateImport([blank], const []);
      expect(empty.rows.single.problem, NameProblem.empty);
      expect(empty.blocked!.kind, BlockedKind.name);
      expect(empty.blocked!.name, 'folder_x');

      for (final bad in ['a/b', r'a\b', 'a:b', '.hidden', '__x', 'what?', 'CON', 'nul.old', 'Com1', 'Ellen.']) {
        final review = evaluateImport([item(bad, guess: 'ellen')], const []);
        expect(review.rows.single.problem, NameProblem.invalid, reason: bad);
        expect(review.canImport, isFalse, reason: bad);
      }
    });

    test('a name that only holds a word Windows keeps for itself is fine', () {
      for (final good in ['Console', 'CON Ellen', 'Ellen CON', 'COM10', 'v1.2', 'Ellen (2)']) {
        expect(evaluateImport([item(good, guess: 'ellen')], const []).rows.single.problem, isNull, reason: good);
      }
    });

    test('a mod already in the library under such a name can still be updated', () {
      const existing = ExistingMod(id: 'Ellen.', characterId: 'ellen');
      ImportReview review(OnClash choice) =>
          evaluateImport([item('Ellen.', guess: 'ellen').copyWith(choice: choice)], [existing]);
      expect(review(OnClash.update).canImport, isTrue);
      expect(review(OnClash.keepBoth).rows.single.problem, NameProblem.invalid);
    });

    test('two rows that end up in one folder are twins, ignoring letter case', () {
      final review = evaluateImport([
        item('Same', id: 'a', guess: 'ellen'),
        item('same', id: 'b', guess: 'ellen'),
        item('Other', guess: 'ellen'),
      ], const []);

      expect(review.rows.map((r) => r.problem), [NameProblem.twin, NameProblem.twin, null]);
      expect(review.canImport, isFalse);
    });
  });

  group('a mod the library already has', () {
    test('is found library-wide whatever its character, and ignoring letter case', () {
      final review = evaluateImport([item('winter maid', guess: 'nicole')], [existing('Winter Maid')]);

      final row = review.rows.single;
      expect(row.clashes, isTrue);
      expect(row.existing!.id, 'Winter Maid');
    });

    test('where the library holds Foo and foo, each name matches its own folder', () {
      final library = [existing('Foo', character: 'ellen'), existing('foo', character: 'nicole')];

      final review = evaluateImport([item('foo', id: 'a'), item('Foo', id: 'b')], library);

      expect(review.rows[0].existing!.characterId, 'nicole');
      expect(review.rows[0].finalName, 'foo');
      expect(review.rows[1].existing!.characterId, 'ellen');
      expect(review.rows[1].finalName, 'Foo');
    });

    test('where the library holds Foo and foo, a third spelling matches neither rather than the wrong one', () {
      final library = [existing('Foo'), existing('foo')];

      final review = evaluateImport([item('FOO', guess: 'ellen')], library);

      expect(review.rows.single.clashes, isFalse);
      expect(review.rows.single.finalName, 'FOO');
    });

    test('Update it is the default and takes the existing mod\'s folder and character', () {
      final review = evaluateImport([item('winter maid', guess: 'nicole')], [existing('Winter Maid')]);

      final row = review.rows.single;
      expect(row.updates, isTrue);
      expect(row.finalName, 'Winter Maid', reason: 'the folder keeps the spelling it has');
      expect(row.character, 'ellen', reason: 'a guess from the name never moves a mod');
    });

    test('a character the user picked beats the existing mod\'s', () {
      final review = evaluateImport([item('Winter Maid', picked: 'cat_ui')], [existing('Winter Maid')]);

      expect(review.rows.single.character, 'cat_ui');
    });

    test('Keep both takes the first free Name (n), in the library and among the rows', () {
      final review = evaluateImport(
        [
          item('Maid', id: 'a', guess: 'ellen', choice: OnClash.keepBoth),
          item('Maid', id: 'b', guess: 'ellen', choice: OnClash.keepBoth),
        ],
        [existing('Maid'), existing('Maid (2)')],
      );

      expect(review.rows.map((r) => r.finalName), ['Maid (3)', 'Maid (4)']);
      expect(review.rows.map((r) => r.problem), [null, null]);
      expect(review.canImport, isTrue);
    });

    test('Keep both does not take a name another row types for itself', () {
      final review = evaluateImport(
        [
          item('Maid', id: 'a', guess: 'ellen', choice: OnClash.keepBoth),
          item('Maid (2)', id: 'b', guess: 'ellen'),
        ],
        [existing('Maid')],
      );

      expect(review.rows.map((r) => r.finalName), ['Maid (3)', 'Maid (2)']);
    });

    test('two rows set to Update it for one mod are twins; one of each is not', () {
      final both = evaluateImport(
        [item('Maid', id: 'a'), item('Maid', id: 'b')],
        [existing('Maid')],
      );
      expect(both.rows.map((r) => r.problem), [NameProblem.twin, NameProblem.twin]);

      final mixed = evaluateImport(
        [item('Maid', id: 'a'), item('Maid', id: 'b', choice: OnClash.keepBoth)],
        [existing('Maid')],
      );
      expect(mixed.rows.map((r) => r.problem), [null, null]);
      expect(mixed.rows.map((r) => r.finalName), ['Maid', 'Maid (2)']);
    });

    test('a mod whose folder is being written cannot be updated, so the row keeps both', () {
      final review = evaluateImport([item('Maid', guess: 'ellen')], [existing('Maid', busy: true)]);

      final row = review.rows.single;
      expect(row.updateBlocked, isTrue);
      expect(row.updates, isFalse);
      expect(row.choice, OnClash.keepBoth);
      expect(row.finalName, 'Maid (2)');
    });

    test('a name that no longer matches is a plain new mod, whatever was chosen before', () {
      final review = evaluateImport([item('Maid 2', guess: 'ellen')], [existing('Maid')]);

      expect(review.rows.single.clashes, isFalse);
      expect(review.rows.single.finalName, 'Maid 2');
    });
  });

  group('whether the import may go ahead', () {
    test('a character stops it before a name does, and the count of the rest is given', () {
      final review = evaluateImport([
        item('a/b', id: '1', guess: 'ellen'),
        item('Fine', id: '2'),
        item('Also', id: '3'),
      ], const []);

      expect(review.blocked!.kind, BlockedKind.character);
      expect(review.blocked!.name, 'Fine');
      expect(review.blocked!.more, 1);
    });

    test('with nothing wrong it can import, and with no rows it cannot', () {
      expect(evaluateImport([item('A', guess: 'ellen')], const []).canImport, isTrue);
      expect(evaluateImport(const [], const []).canImport, isFalse);
    });

    test('a pick is forgotten when the choice changes', () {
      final picked = item('Maid', picked: 'cat_ui');

      expect(picked.copyWith(choice: OnClash.keepBoth, clearPick: true).pickedCharacter, isNull);
      expect(picked.copyWith(choice: OnClash.keepBoth).pickedCharacter, 'cat_ui');
    });
  });

  group('what an agent with members changes', () {
    /// A row as the Library builds it: the guess from [name], and where it was dropped: on [droppedOn], with [tab]
    /// of [page]'s agent let go over or open.
    ImportItem guessed(String name, {String? droppedOn, String? page, MemberTab? tab}) {
      final guess = guessImport(detectCharacter(name), droppedOn: droppedOn, page: page, tab: tab);
      return ImportItem(
        id: name,
        sources: ['/drop/$name'],
        label: name,
        kind: ImportSourceKind.folder,
        name: name,
        guessedCharacter: guess.character,
        guessedMember: guess.member,
        memberTerm: guess.memberTerm,
      );
    }

    test('a name naming a member starts on that member, with the term', () {
      final item = guessed('Dracie Hoodie');
      final review = evaluateImport([item], const []);

      expect(review.rows.single.character, 'sunbringer');
      expect(review.rows.single.member, (member: 'dracaene'));
      expect(item.memberTerm, 'Dracie');
      expect(review.canImport, isTrue);
    });

    test('a name naming only the agent waits for a pick', () {
      final review = evaluateImport([guessed('Sunbringer Gala')], const []);

      expect(review.rows.single.member, isNull);
      expect(review.rows.single.needsMember, isTrue);
      expect(review.blocked?.kind, BlockedKind.member);
      expect(review.blocked?.name, 'Sunbringer Gala');

      final picked = evaluateImport([guessed('Sunbringer Gala').copyWith(pickedMember: (member: null))], const []);
      expect(picked.rows.single.member, (member: null), reason: 'the whole agent is an answer');
      expect(picked.canImport, isTrue);
    });

    test('a character is asked for before what it changes, and that before a name', () {
      final review = evaluateImport([
        item('a/b', id: '1', guess: 'ellen'),
        guessed('Sunbringer Gala'),
        item('Shark', id: '3'),
      ], const []);
      expect(review.blocked?.kind, BlockedKind.character);

      final next = evaluateImport([item('a/b', id: '1', guess: 'ellen'), guessed('Sunbringer Gala')], const []);
      expect(next.blocked?.kind, BlockedKind.member);
    });

    test('an agent without members needs no answer', () {
      final review = evaluateImport([item('Winter Maid', guess: 'ellen')], const []);

      expect(review.rows.single.member, (member: null));
      expect(review.rows.single.needsMember, isFalse);
    });

    test('picking another character forgets the member pick', () {
      final item = guessed('Sunbringer Gala').copyWith(pickedMember: (member: 'eldreda'));
      expect(evaluateImport([item], const []).rows.single.member, (member: 'eldreda'));

      final ellen = item.copyWith(pickedCharacter: 'ellen');
      expect(ellen.pickedMember, isNull);
      final back = evaluateImport([ellen.copyWith(pickedCharacter: 'sunbringer')], const []);
      expect(back.rows.single.needsMember, isTrue, reason: 'the guess was no answer, and the pick is gone');
      expect(item.copyWith(choice: OnClash.keepBoth, clearPick: true).pickedMember, isNull);
    });

    test("picked back to the guessed agent, the name's member holds again", () {
      final dracie = guessed('Dracie Hoodie').copyWith(pickedCharacter: 'ellen');
      expect(evaluateImport([dracie.copyWith(pickedCharacter: 'sunbringer')], const []).rows.single.member,
          (member: 'dracaene'), reason: 'back on the guessed agent, the guess holds again');
    });

    test("an update keeps the existing mod's member", () {
      final review = evaluateImport(
        [guessed('Sunbringer Gala')],
        [const ExistingMod(id: 'Sunbringer Gala', characterId: 'sunbringer', characterMember: 'lindverne')],
      );

      expect(review.rows.single.updates, isTrue);
      expect(review.rows.single.member, (member: 'lindverne'));
      expect(review.canImport, isTrue);

      final whole = evaluateImport(
        [guessed('Dracie Hoodie')],
        [const ExistingMod(id: 'Dracie Hoodie', characterId: 'sunbringer')],
      );
      expect(whole.rows.single.member, (member: null), reason: 'a guess from the name never moves a mod');

      final kept = evaluateImport(
        [guessed('Sunbringer Gala').copyWith(choice: OnClash.keepBoth)],
        [const ExistingMod(id: 'Sunbringer Gala', characterId: 'sunbringer', characterMember: 'lindverne')],
      );
      expect(kept.rows.single.needsMember, isTrue, reason: 'Keep both is a new mod, and its name says no member');
    });

    test('a drop on a tab or a tile starts on it, whatever the name says', () {
      MemberAnswer? member(String name, MemberTab? tab) => evaluateImport([
        guessed(name, droppedOn: 'sunbringer', page: 'sunbringer', tab: tab),
      ], const []).rows.single.member;

      expect(member('Dracie Hoodie', const MemberTab.member('eldreda')), (member: 'eldreda'));
      expect(member('Dracie Hoodie', const MemberTab.whole()), (member: null));
      expect(member('Dracie Hoodie', const MemberTab.everything()), (member: 'dracaene'),
          reason: 'on Everything the name decides');
      expect(member('Gala Night', const MemberTab.everything()), isNull);
      expect(
        guessImport(
          detectCharacter('Dracie Hoodie'),
          droppedOn: 'sunbringer',
          page: 'sunbringer',
          tab: const MemberTab.whole(),
        ).memberTerm,
        isNull,
        reason: 'the name is not why',
      );
    });

    test("on a page the user didn't pick, the open tab answers when the name finds the page's agent", () {
      ImportRow row(String name, MemberTab tab) =>
          evaluateImport([guessed(name, page: 'sunbringer', tab: tab)], const []).rows.single;

      final gala = row('Sunbringer Gala', const MemberTab.member('eldreda'));
      expect(gala.character, 'sunbringer');
      expect(gala.member, (member: 'eldreda'));
      expect(row('Dracie Hoodie', const MemberTab.whole()).member, (member: null));
      expect(row('Dracie Hoodie', const MemberTab.everything()).member, (member: 'dracaene'));

      expect(row('Ellen Maid', const MemberTab.member('eldreda')).character, 'ellen',
          reason: 'the name, not the page, gives the character');
      expect(row('Shark', const MemberTab.member('eldreda')).character, isNull);
    });

    test('an update row filed under another agent takes the guess, or asks', () {
      const maid = ExistingMod(id: 'Dracie Hoodie', characterId: 'ellen');
      final refiled = evaluateImport([guessed('Dracie Hoodie').copyWith(pickedCharacter: 'sunbringer')], [maid]);
      expect(refiled.rows.single.updates, isTrue);
      expect(refiled.rows.single.member, (member: 'dracaene'));
      expect(refiled.rows.single.memberGuessed, isTrue);

      const gala = ExistingMod(id: 'Sunbringer Gala', characterId: 'ellen');
      final asks = evaluateImport([guessed('Sunbringer Gala').copyWith(pickedCharacter: 'sunbringer')], [gala]);
      expect(asks.rows.single.needsMember, isTrue, reason: "Ellen's mod has no member of Sunbringer to keep");
    });
  });
}
