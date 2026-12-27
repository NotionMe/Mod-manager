import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/utils/bulk_enable_plan.dart';

/// What a bulk Enable on the All mods page turns on, and what it leaves for the user to choose.
void main() {
  ModInfo mod(String name, {String characterId = 'ellen', String? member, bool active = false}) =>
      ModInfo(id: name, name: name, characterId: characterId, characterMember: member, isActive: active);

  List<String> ids(Iterable<ModInfo> mods) => [for (final m in mods) m.id];

  /// With Settings' One active mod per character on, as it starts. The library is the selection unless given.
  BulkEnablePlan plan(
    List<ModInfo> selected, [
    Map<String, bool> choices = const {},
    bool agentsDefault = true,
    List<ModInfo>? library,
  ]) =>
      planBulkEnable(selected, library ?? selected, choices, agentsDefault: agentsDefault);

  test('two mods of one agent with One at a time on are both left off', () {
    // Which one to keep is the user's choice, never the app's.
    final result = plan([mod('a'), mod('b')]);

    expect(result.enable, isEmpty);
    expect(result.leftOff.keys, ['ellen']);
    expect(ids(result.leftOff['ellen']!), ['a', 'b']);
  });

  test('one mod per agent is enabled', () {
    final result = plan([mod('a'), mod('b', characterId: 'miyabi')]);

    expect(ids(result.enable), ['a', 'b']);
    expect(result.leftOff, isEmpty);
  });

  test('a category, One at a time off by default, enables together', () {
    final result = plan([mod('hud', characterId: 'cat_ui'), mod('font', characterId: 'cat_ui')]);

    expect(ids(result.enable), ['hud', 'font']);
    expect(result.leftOff, isEmpty);
  });

  test("an agent whose One at a time the user switched off enables together", () {
    final result = plan([mod('a'), mod('b')], const {'ellen': false});

    expect(ids(result.enable), ['a', 'b']);
  });

  test("with Settings' default off, an agent the user hasn't switched enables together", () {
    final result = plan([mod('a'), mod('b')], const {}, false);

    expect(ids(result.enable), ['a', 'b']);
    expect(result.leftOff, isEmpty);
  });

  test("with Settings' default off, an agent the user switched on is still left off", () {
    final result = plan([mod('a'), mod('b')], const {'ellen': true}, false);

    expect(result.enable, isEmpty);
    expect(ids(result.leftOff['ellen']!), ['a', 'b']);
  });

  test('a mod already on is left as it is, and does not count against the others', () {
    final result = plan([mod('on', active: true), mod('b')]);

    expect(ids(result.enable), ['b']);
    expect(result.leftOff, isEmpty);
  });

  test('the left-off agent does not hold back another', () {
    final result = plan([mod('a'), mod('b'), mod('c', characterId: 'miyabi')]);

    expect(ids(result.enable), ['c']);
    expect(result.leftOff.keys, ['ellen']);
  });

  group('an agent with members', () {
    final gala = mod('gala', characterId: 'sunbringer', active: true);
    final maid = mod('maid', characterId: 'sunbringer', member: 'eldreda');
    final maid2 = mod('maid2', characterId: 'sunbringer', member: 'eldreda');
    final lind = mod('lind', characterId: 'sunbringer', member: 'lindverne');
    final gala2 = mod('gala2', characterId: 'sunbringer');
    final battle = mod('battle', characterId: 'sunbringer', member: 'eldreda', active: true);

    test('bulk Enable: Eldreda and Lindverne together', () {
      final result = plan([maid, lind]);

      expect(ids(result.enable), ['maid', 'lind']);
      expect(result.leftOff, isEmpty);
      expect(result.asksFirst, isEmpty);
    });

    test('bulk Enable: Eldreda with all three ticked', () {
      final result = plan([maid, gala2]);

      expect(result.enable, isEmpty);
      expect(result.leftOff.keys, ['sunbringer']);
      expect(ids(result.leftOff['sunbringer']!), ['maid', 'gala2']);
      expect(result.asksFirst, isEmpty);
    });

    test('bulk Enable: Eldreda while all three is on', () {
      final result = plan([maid], const {}, true, [gala, maid]);

      expect(result.enable, isEmpty);
      expect(result.leftOff, isEmpty);
      expect(ids(result.asksFirst), ['maid']);
    });

    test('two ticked mods of one member are left off, and a ticked mod of another member still goes on', () {
      final result = plan([maid, maid2, lind]);

      expect(ids(result.enable), ['lind']);
      expect(ids(result.leftOff['sunbringer']!), ['maid', 'maid2']);
    });

    test('a mod of the member that is on goes on and switches it off without asking', () {
      final result = plan([maid], const {}, true, [battle, maid]);

      expect(ids(result.enable), ['maid']);
      expect(result.asksFirst, isEmpty);
    });

    test('with One at a time off, every ticked mod goes on', () {
      final result = plan([maid, gala2, lind], const {'sunbringer': false}, true, [gala, maid, gala2, lind]);

      expect(ids(result.enable), ['maid', 'gala2', 'lind']);
      expect(result.leftOff, isEmpty);
      expect(result.asksFirst, isEmpty);
    });
  });
}
