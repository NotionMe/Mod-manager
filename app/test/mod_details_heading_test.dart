import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenith/core/constants.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/screens/components/character_list.dart';
import 'package:zenith/screens/components/mod_details_panel.dart';
import 'package:zenith/screens/shell/app_sidebar.dart';

import 'support/all_mods_harness.dart' show loadTableFonts;
import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/text_lines.dart';

/// The details panel's heading shares its row with the buttons, and stays on one line beside them.
void main() {
  final mod = ModInfo(id: 'Ellen Maid', name: 'Ellen Maid', characterId: 'ellen', isActive: false);

  // The panel is as wide as the Library page when that is narrower, which it is in the smallest window.
  for (final width in [
    ModDetailsPanel.defaultWidth,
    AppConstants.minWindowWidth - AppSidebar.width - CharacterList.width,
  ]) {
    for (final (locale, heading) in const [(Locale('uk'), 'ДЕТАЛІ'), (Locale('en'), 'DETAILS')]) {
      testWidgets('is one line at ${width.toInt()}px, in ${locale.languageCode}', (tester) async {
        await loadTableFonts(tester);
        await pumpLocalized(
          tester,
          Align(
            alignment: Alignment.topLeft,
            child: ModDetailsPanel(
              width: width,
              mod: mod,
              onClose: () {},
              onOpenPage: (_) {},
              onToggle: () {},
              onFavoriteToggle: () {},
              onEdit: () {},
              onOpenFolder: () {},
              onCheckForUpdate: () {},
              onResolveOrigin: () {},
              onDelete: (_) async {},
            ),
          ),
          overrides: [
            libraryOf([mod]),
          ],
          locale: locale,
        );
        expectBuilt(ModDetailsPanel);
        expect(tester.takeException(), isNull);
        expect(linesOf(tester, heading), 1);
      });
    }
  }
}
