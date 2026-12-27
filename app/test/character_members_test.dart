import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/utils/zzz_characters.dart';

/// Members are game-defined characters inside one agent:
/// the roster lists them, and name detection finds the agent through them (`docs/agent-members.md` §3, §5).
void main() {
  test('Sunbringer lists Eldreda, Lindverne and Dracaene in order', () {
    expect(membersOf('sunbringer').map((m) => m.id), ['eldreda', 'lindverne', 'dracaene']);
    expect(membersOf('sunbringer').map((m) => m.label), ['EL', 'LI', 'DR']);
    expect(membersOf('orphie'), isEmpty); // Magus is Orphie's gun, not a member
  });

  test('an agent with no members, an unknown id and null list none', () {
    expect(membersOf('ellen'), isEmpty);
    expect(membersOf('cat_ui'), isEmpty);
    expect(membersOf(unknownCharacterId), isEmpty);
    expect(membersOf(null), isEmpty);
  });

  test('member ids are unique across the roster and never an agent id', () {
    final memberIds = [for (final c in zzzCharactersData) ...c.members.map((m) => m.id)];
    expect(memberIds, isNotEmpty);
    expect(memberIds.toSet(), hasLength(memberIds.length), reason: 'a member id appears twice: $memberIds');
    final agentIds = zzzCharacterIds.toSet();
    expect(memberIds.where(agentIds.contains), isEmpty, reason: 'a member id is also an agent id');
  });

  test('a member name finds its agent and the member', () {
    expect(detectCharacter('Beefier Eldreda'), (characterId: 'sunbringer', member: 'eldreda', memberTerm: 'Eldreda'));
  });

  test('an alias finds the member, spelled as in the name', () {
    expect(detectCharacter('Dracie Hoodie'), (characterId: 'sunbringer', member: 'dracaene', memberTerm: 'Dracie'));
  });

  test('the agent name alone leaves the member open', () {
    expect(detectCharacter('Sunbringer Gala'), (characterId: 'sunbringer', member: null, memberTerm: null));
  });

  test('the agent and a member named find the member', () {
    expect(
      detectCharacter('Lindverne Sunbringer'),
      (characterId: 'sunbringer', member: 'lindverne', memberTerm: 'Lindverne'),
    );
  });

  test('a member name inside a longer word still finds the member', () {
    expect(detectCharacter('EldredaMaid'), (characterId: 'sunbringer', member: 'eldreda', memberTerm: 'Eldreda'));
  });

  test('two members named leave the member open', () {
    expect(detectCharacter('Eldreda and Lindverne pack')?.member, isNull);
    expect(detectCharacter('Eldreda and Lindverne pack')?.characterId, 'sunbringer');
  });

  test('another agent named whole-word wins over a member', () {
    expect(detectCharacter('Dracaene Roxy 2.5 (Shield rebuilt)'), (characterId: 'roxy', member: null, memberTerm: null));
  });

  test('a member named whole-word wins over an agent found only as a substring', () {
    // "ellen" is only a substring of "EllenMaid"; "Eldreda" is a whole word.
    expect(detectCharacter('EllenMaid Eldreda'), (characterId: 'sunbringer', member: 'eldreda', memberTerm: 'Eldreda'));
  });

  test('nothing named finds nothing', () {
    expect(detectCharacter('Gala Night'), isNull);
    expect(detectCharacterId('Gala Night'), isNull);
  });

  test('detectCharacterId answers the agent of detectCharacter', () {
    expect(detectCharacterId('Beefier Eldreda'), 'sunbringer');
    expect(detectCharacterId('Soldier 0 - Anby'), 'solder0anby');
  });

  test('storedMember drops an id the agent does not list', () {
    expect(storedMember('sunbringer', 'eldreda'), 'eldreda');
    expect(storedMember('sunbringer', 'magus'), isNull);
    expect(storedMember('ellen', 'eldreda'), isNull);
    expect(storedMember(null, 'eldreda'), isNull);
    expect(storedMember('sunbringer', null), isNull);
  });

  test('memberOf finds a listed member only', () {
    expect(memberOf('sunbringer', 'dracaene')?.name, 'Dracaene');
    expect(memberOf('sunbringer', 'magus'), isNull);
    expect(memberOf(null, 'dracaene'), isNull);
  });

  test('memberForCategoryName matches a member category by name', () {
    expect(memberForCategoryName('sunbringer', 'Eldreda Sunbringer'), 'eldreda');
    expect(memberForCategoryName('sunbringer', 'Dracaene Sunbringer'), 'dracaene');
    expect(memberForCategoryName('sunbringer', 'Sunbringer'), isNull);
    expect(memberForCategoryName('sunbringer', null), isNull);
    expect(memberForCategoryName('ellen', 'Eldreda Sunbringer'), isNull);
  });

  test('an agent detection terms take in its members, and its own name terms do not', () {
    final sunbringer = characterById('sunbringer')!;
    expect(sunbringer.nameTerms, ['sunbringer']);
    expect(sunbringer.detectionTerms, containsAll(['sunbringer', 'eldreda', 'lindverne', 'dracaene', 'dracie']));
  });

  test('a short label is the first two letters unless set', () {
    expect(const CharacterMember(id: 'x', name: 'Xi').label, 'XI');
    expect(const CharacterMember(id: 'x', name: 'Eldreda', shortLabel: 'Ed').label, 'Ed');
  });
}
