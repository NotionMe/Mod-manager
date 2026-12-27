import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/core/palette.dart';
import 'package:mod_manager_flutter/screens/components/character_tile.dart';
import 'package:mod_manager_flutter/screens/components/question_parts.dart' show QuestionTile;
import 'package:mod_manager_flutter/screens/components/zenith_controls.dart' show DottedGround;

import 'support/localized_harness.dart';

void main() {
  testWidgets("a question window's tile with no mod is the install's ground, 64 by 44 and outlined", (tester) async {
    await pumpLocalized(tester, const Center(child: QuestionTile(characterId: 'ellen')));
    expectBuilt(QuestionTile);
    final palette = ZenithPalette.of(tester.element(find.byType(QuestionTile)));

    final tile = find.byType(CharacterGroundTile);
    expect(tester.getSize(tile), const Size(64, 44));
    final ground = find.descendant(of: tile, matching: find.byType(DottedGround));
    expect(tester.getSize(ground), const Size(64, 44));
    expect(tester.widget<DottedGround>(ground).ground, palette.groundFor(ElementTone.ice));
    expect(tester.widget<DottedGround>(ground).spacing, 7);

    final frame = tester.widget<Container>(find.descendant(of: tile, matching: find.byType(Container)).first);
    final outline = frame.foregroundDecoration! as BoxDecoration;
    expect((outline.border! as Border).top.color, palette.outline);
    expect(outline.borderRadius, BorderRadius.circular(8));
  });

  testWidgets('a tile with no character is the neutral ground', (tester) async {
    await pumpLocalized(tester, const Center(child: QuestionTile()));
    expectBuilt(QuestionTile);
    final palette = ZenithPalette.of(tester.element(find.byType(QuestionTile)));
    expect(tester.widget<DottedGround>(find.byType(DottedGround)).ground, palette.groundFor(ElementTone.neutral));
  });
}
