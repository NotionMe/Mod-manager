import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/core/constants.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/utils/member_tabs.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/all_mods_harness.dart' show loadDisplayFont, loadTableFonts;
import 'support/mods_screen_harness.dart';
import 'support/temp_library.dart';

/// Sunbringer's Library page, tile row and all, at every width down to a page 200px wide, in the app's own fonts,
/// at the top and at the end of each tab: nothing on it may overflow. The window's minimum isn't enforced on every
/// compositor, so the sweep goes below `AppConstants.minWindowWidth`, whose page is about 300px.
void main() {
  late TempLibrary temp;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_member_tabs_narrow_');
  });

  ModInfo sun(String name, {String? member, bool on = false}) =>
      ModInfo(id: name, name: name, characterId: 'sunbringer', characterMember: member, isActive: on);

  // The Members board's large library: 77 mods, 10 for all three, 40 for Eldreda, 15 for Lindverne, 12 for Dracaene.
  final mods = [
    for (var i = 0; i < 10; i++) sun('Gala Night $i'),
    sun('Battle Maid', member: 'eldreda', on: true),
    for (var i = 0; i < 39; i++) sun('Long Hair Edit $i', member: 'eldreda'),
    for (var i = 0; i < 15; i++) sun('Formal Coat $i', member: 'lindverne'),
    sun('Dracie Hoodie', member: 'dracaene', on: true),
    for (var i = 0; i < 11; i++) sun('Twin Tails $i', member: 'dracaene'),
  ];

  testWidgets('nothing on the page overflows, down to a page 200px wide', (tester) async {
    await loadDisplayFont(tester);
    await loadTableFonts(tester);
    const height = AppConstants.minWindowHeight;
    final container = await pumpModsScreen(
      tester,
      temp,
      mods,
      selected: 'sunbringer',
      surfaceSize: const Size(AppConstants.minWindowWidth + 400, height),
    );
    container.read(characterPickedByUserProvider.notifier).state = true;
    await tester.pumpAndSettle();

    // Each distinct error once, by where it was thrown, with the first width it was seen at.
    final errors = <String, String>{};
    var at = '';
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      final report = details.toString();
      final where = RegExp(r'file://\S+?\.dart:\d+:\d+').firstMatch(report)?.group(0) ?? report;
      errors.putIfAbsent(where, () => '$at\n$report');
    };
    try {
      // The harness draws the character list (280px) beside the page, so the page is the width less 280.
      for (final tab in const [
        MemberTab.everything(),
        MemberTab.whole(),
        MemberTab.member('eldreda'),
        MemberTab.member('lindverne'),
        MemberTab.member('dracaene'),
      ]) {
        pickMemberTab(container, 'sunbringer', tab);
        for (var width = AppConstants.minWindowWidth + 400; width >= 280 + 200; width -= 2) {
          at = '$tab, page ${width - 280}px wide';
          await tester.binding.setSurfaceSize(Size(width, height));
          pagePosition(tester).jumpTo(0);
          await tester.pump();
          // The end of the page too, where the later section heads and the drop card are built. A lazy sliver's
          // extent is an estimate until it is built, so jump again until it settles.
          at = '$tab, page ${width - 280}px wide, scrolled to the end';
          for (var i = 0; i < 3; i++) {
            final position = pagePosition(tester);
            if (position.pixels == position.maxScrollExtent && i > 0) break;
            position.jumpTo(position.maxScrollExtent);
            await tester.pump();
          }
          final end = pagePosition(tester);
          expect(end.pixels, end.maxScrollExtent, reason: '$at: the end was reached');
        }
      }
    } finally {
      FlutterError.onError = previous;
    }
    expect(errors, isEmpty, reason: errors.values.join('\n\n'));
  });
}
