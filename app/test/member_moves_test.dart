import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/utils/member_moves.dart';

/// Moving a mod between an agent's members: a mod that is on is turned on where it lands, under the same rules as a
/// press (`docs/agent-members.md` §6.2).
void main() {
  ModInfo sun(String id, {String? member, bool on = false}) =>
      ModInfo(id: id, name: id, characterId: 'sunbringer', characterMember: member, isActive: on);

  MemberMove plan(List<ModInfo> library, String id, String? to) => planMemberMove(
    library,
    library.firstWhere((m) => m.id == id),
    to,
    const {},
    agentsDefault: true,
  );

  test('moving an Eldreda mod that is on to all three asks and turns off the member mods', () {
    final library = [sun('battle', member: 'eldreda', on: true), sun('hoodie', member: 'dracaene', on: true)];

    final move = plan(library, 'battle', null);

    expect(move.from.characterMember, 'eldreda');
    expect(move.moved.characterMember, isNull);
    expect(move.moved.isActive, isTrue, reason: 'the mod stays on where it lands');
    expect(move.switchOff, {'hoodie'});
    expect(move.asks, isTrue);
  });

  test('moving a mod that is off switches nothing', () {
    final library = [sun('hair', member: 'eldreda'), sun('hoodie', member: 'dracaene', on: true)];

    final move = plan(library, 'hair', null);

    expect(move.moved.characterMember, isNull);
    expect(move.switchOff, isEmpty);
    expect(move.asks, isFalse);
  });

  test('moving to a member that wears a mod of its own switches it off without asking', () {
    final library = [sun('battle', member: 'eldreda', on: true), sun('lind2', member: 'lindverne', on: true)];

    final move = plan(library, 'battle', 'lindverne');

    expect(move.moved.characterMember, 'lindverne');
    expect(move.switchOff, {'lind2'});
    expect(move.asks, isFalse);
  });

  test("a member the agent doesn't list moves it to the whole agent", () {
    final library = [sun('battle', member: 'eldreda')];

    expect(plan(library, 'battle', 'gone').moved.characterMember, isNull);
  });

  test('with One at a time off for the agent, a move switches nothing', () {
    final library = [sun('battle', member: 'eldreda', on: true), sun('hoodie', member: 'dracaene', on: true)];

    final move = planMemberMove(library, library.first, null, const {'sunbringer': false}, agentsDefault: true);

    expect(move.switchOff, isEmpty);
    expect(move.asks, isFalse);
  });
}
