import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/l10n/app_localizations.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/utils/member_names.dart';

/// The words that name an agent's members and the mods filed under them (`docs/agent-members.md` §3 and §8).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ModInfo mod(String characterId, {String? member}) =>
      ModInfo(id: 'm', name: 'm', characterId: characterId, characterMember: member, isActive: false);

  late AppLocalizations en;
  late AppLocalizations uk;

  setUpAll(() async {
    en = AppLocalizations(const Locale('en'));
    await en.load();
    uk = AppLocalizations(const Locale('uk'));
    await uk.load();
  });

  test('the whole agent is Both, All three, All four, All five, then All {count}', () {
    expect([2, 3, 4, 5, 6].map((n) => wholeAgentLabel(en, n)), ['Both', 'All three', 'All four', 'All five', 'All 6']);
    expect(wholeAgentLabel(en, 3, inline: true), 'all three');
    expect([2, 4, 5, 7].map((n) => wholeAgentLabel(en, n, inline: true)), ['both', 'all four', 'all five', 'all 7']);
  });

  test('Ukrainian uses collective numerals', () {
    expect(wholeAgentLabel(uk, 3), 'Усі троє');
    expect([2, 4, 5, 6].map((n) => wholeAgentLabel(uk, n)), ['Обоє', 'Усі четверо', "Усі п'ятеро", 'Усі 6']);
    expect(wholeAgentLabel(uk, 3, inline: true), 'усі троє');
  });

  test('names join with commas and "and"', () {
    expect(namesList(en, ['Eldreda', 'Lindverne', 'Dracaene']), 'Eldreda, Lindverne and Dracaene');
    expect(namesList(en, ['Eldreda', 'Lindverne']), 'Eldreda and Lindverne');
    expect(namesList(en, ['Eldreda']), 'Eldreda');
    expect(namesList(uk, ['Eldreda', 'Lindverne']), 'Eldreda і Lindverne');
  });

  test('a Sunbringer mod reads Sunbringer · Eldreda or Sunbringer · all three', () {
    expect(filingName(en, 'sunbringer', 'eldreda'), 'Sunbringer · Eldreda');
    expect(filingName(en, 'sunbringer', null), 'Sunbringer · all three');
    expect(
      modCharacterName(mod('sunbringer', member: 'dracaene'), en),
      'Sunbringer · Dracaene',
    );
  });

  test('the name comes in two: the character, then who of it', () {
    expect(filingParts(en, 'sunbringer', 'eldreda'), (character: 'Sunbringer', member: ' · Eldreda'));
    expect(filingParts(en, 'sunbringer', null), (character: 'Sunbringer', member: ' · all three'));
    expect(filingParts(en, 'ellen', 'eldreda'), (character: 'Ellen Joe', member: ''));
    expect(filingParts(uk, 'sunbringer', null), (character: 'Sunbringer', member: ' · усі троє'));
    for (final (loc, member) in [(en, 'lindverne'), (en, null), (uk, 'dracaene')]) {
      final (:character, member: who) = filingParts(loc, 'sunbringer', member);
      expect('$character$who', filingName(loc, 'sunbringer', member));
    }
  });

  test('a stored member the agent does not list reads as the whole agent', () {
    expect(filingName(en, 'sunbringer', 'magus'), 'Sunbringer · all three');
  });

  test("an ordinary agent's mod reads its name alone", () {
    expect(filingName(en, 'ellen', null), 'Ellen Joe');
    expect(filingName(en, 'ellen', 'eldreda'), 'Ellen Joe', reason: "Ellen lists no members, so a stored one means nothing");
    expect(modCharacterName(mod('cat_ui'), en), 'UI');
    expect(modCharacterName(mod('unknown'), en), 'Unassigned');
  });
}
