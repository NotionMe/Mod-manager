import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/utils/member_clash.dart';
import 'package:zenith/utils/state_providers.dart';

/// Which mods of an agent with members clash, what One at a time switches off for them, and when that asks first
/// (`docs/agent-members.md` §6).
void main() {
  ModInfo mod(String id, String characterId, {String? member, bool active = false}) =>
      ModInfo(id: id, name: id, characterId: characterId, characterMember: member, isActive: active);

  final gala = mod('gala', 'sunbringer', active: true);
  final battle = mod('battle', 'sunbringer', member: 'eldreda', active: true);
  final hoodie = mod('hoodie', 'sunbringer', member: 'dracaene', active: true);
  final maid = mod('maid', 'sunbringer', member: 'eldreda');
  final lind = mod('lind', 'sunbringer', member: 'lindverne');
  final gala2 = mod('gala2', 'sunbringer');
  final ellen1 = mod('ellen1', 'ellen', active: true);
  final ellen2 = mod('ellen2', 'ellen');

  Set<String> switchOff(List<ModInfo> library, ModInfo turningOn, [Map<String, bool> choices = const {}]) =>
      modsToSwitchOff(library, turningOn, choices, agentsDefault: true);

  test("coversMember: a member's own mods and the whole agent's, a member the agent doesn't list as the whole agent",
      () {
    expect(coversMember(battle, 'eldreda'), isTrue);
    expect(coversMember(battle, 'lindverne'), isFalse);
    expect(coversMember(gala, 'lindverne'), isTrue);
    expect(coversMember(mod('stray', 'sunbringer', member: 'magus'), 'dracaene'), isTrue);
  });

  group('modsClash', () {
    test('an Eldreda mod and a Lindverne mod do not clash', () => expect(modsClash(battle, lind), isFalse));

    test('a mod for all three clashes with every member mod', () {
      expect(modsClash(gala, battle), isTrue);
      expect(modsClash(gala, hoodie), isTrue);
      expect(modsClash(gala, lind), isTrue);
      expect(modsClash(lind, gala), isTrue);
    });

    test('two mods of one member clash', () => expect(modsClash(battle, maid), isTrue));

    test('mods of different agents never clash', () {
      expect(modsClash(gala, ellen1), isFalse);
      expect(modsClash(battle, ellen1), isFalse);
    });

    test("an ordinary agent's mods always clash", () => expect(modsClash(ellen1, ellen2), isTrue));
  });

  group('what turning a mod on switches off', () {
    test('turning on a Lindverne mod leaves the Eldreda mod on', () {
      expect(switchOff([battle, hoodie, lind], lind), isEmpty);
    });

    test('switching inside one member switches off without asking', () {
      final off = switchOff([battle, maid], maid);
      expect(off, {'battle'});
      expect(switchOffAsks(maid, [battle, maid], off), isFalse);
    });

    test('a mod for all three turning off member mods asks', () {
      final library = [battle, hoodie, lind, gala2];
      final off = switchOff(library, gala2);
      expect(off, {'battle', 'hoodie'});
      expect(switchOffAsks(gala2, library, off), isTrue);
    });

    test('a member mod turning off a mod for all three asks', () {
      final library = [gala, maid];
      final off = switchOff(library, maid);
      expect(off, {'gala'});
      expect(switchOffAsks(maid, library, off), isTrue);
    });

    test('a Sunbringer mod with no member clashes with every member mod and asks', () {
      // A mod installed before members existed has no member stored, so it covers all three.
      final library = [gala, maid, lind, mod('hood2', 'sunbringer', member: 'dracaene')];
      for (final member in library.skip(1)) {
        expect(modsClash(gala, member), isTrue, reason: member.id);
        final off = switchOff(library, member);
        expect(off, {'gala'}, reason: member.id);
        expect(switchOffAsks(member, library, off), isTrue, reason: member.id);
      }
    });

    test('an ordinary agent never asks', () {
      final library = [ellen1, ellen2];
      final off = switchOff(library, ellen2);
      expect(off, {'ellen1'});
      expect(switchOffAsks(ellen2, library, off), isFalse);
    });

    test('with One at a time off nothing is switched off', () {
      expect(switchOff([gala, battle, hoodie, maid], maid, const {'sunbringer': false}), isEmpty);
      expect(switchOff([battle, hoodie, gala2], gala2, const {'sunbringer': false}), isEmpty);
    });

    test('nothing switched off asks nothing', () => expect(switchOffAsks(gala2, [battle, gala2], const {}), isFalse));

    test('only the mods named are read', () {
      // Battle Maid covers another member than the mod for all three, but is not among those turned off.
      expect(switchOffAsks(gala2, [battle, gala, gala2], {'gala'}), isFalse);
      expect(switchOffAsks(gala2, [battle, gala, gala2], {'gala', 'battle'}), isTrue);
    });
  });

  group('memberClashView', () {
    String row(MemberLook r) =>
        '${r.member.id}: ${r.now.map((m) => m.id).join(', ')} -> ${r.after.map((m) => m.id).join(', ')}';

    test('the view shows each of them now and after', () {
      final view = memberClashView([battle, hoodie, gala2], gala2, {'battle', 'hoodie'});
      expect(view.map(row), ['eldreda: battle -> gala2', 'lindverne:  -> gala2', 'dracaene: hoodie -> gala2']);
    });

    test('a member mod over a mod for all three leaves the others on the default look', () {
      final view = memberClashView([gala, maid], maid, {'gala'});
      expect(view.map(row), ['eldreda: gala -> maid', 'lindverne: gala -> ', 'dracaene: gala -> ']);
    });

    test('a mod that stays on shows in both', () {
      final view = memberClashView([battle, hoodie, maid], maid, {'battle'});
      expect(view.map(row), ['eldreda: battle -> maid', 'lindverne:  -> ', 'dracaene: hoodie -> hoodie']);
    });

    test('a mod being moved counts as it was before the move', () {
      // Battle moves from Eldreda to the whole agent: before, it covers Eldreda only; after, all three.
      final moved = battle.copyWith(clearCharacterMember: true, isActive: false);
      final view = memberClashView([battle, hoodie], moved, {'hoodie'}, movedFrom: battle);
      expect(view.map(row), ['eldreda: battle -> battle', 'lindverne:  -> battle', 'dracaene: hoodie -> battle']);
    });

    test('an agent without members has no rows', () {
      expect(memberClashView([ellen1, ellen2], ellen2, {'ellen1'}), isEmpty);
    });
  });
}
