import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show TextField;
import 'package:zenith/screens/components/mod_card_widget.dart';
import 'package:zenith/screens/components/zenith_switch.dart';

import 'film.dart';
import 'stage.dart';

void main() {
  stageTest('switching outfits in the library', (tester, stage) async {
    Finder switchOf(String mod) => find.descendant(
      of: find.ancestor(of: find.text(mod), matching: find.byType(ModCardWidget)),
      matching: find.byType(ZenithSwitch),
    );
    const besideKnob = Offset(13, 7);

    await tester.tap(stage.character('belle'));
    await stage.wait(60);

    final film = await Film.start(stage, 'library', mouse: const Offset(1010, 690));
    await film.hold(0.8);
    // The character list and the cards, without the sidebar.
    film.look(const Offset(790, 455), 1.35);
    await film.moveTo(switchOf('Belle Cozy Pilot'), 1.0, beside: besideKnob);
    await film.hold(0.2);
    await film.click();
    await film.hold(1.1);

    await film.moveTo(stage.character('burnice'), 0.8, beside: const Offset(40, 6));
    await film.click();
    await film.hold(0.4);
    await film.moveTo(switchOf('Blueberry Candy Burnice'), 0.8, beside: besideKnob);
    await film.click();
    await film.hold(1.1);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await stage.settle();
    await film.hold(0.7);
    for (final typed in ['m', 'mi', 'miy', 'miya', 'miyab', 'miyabi']) {
      await tester.enterText(find.byType(TextField).last, typed);
      await stage.settle();
      await film.hold(0.12);
    }
    await film.hold(0.7);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await stage.settle();
    await film.hold(0.5);
    await film.moveTo(switchOf("Hamster's Miyabi"), 0.7, beside: besideKnob);
    await film.click();
    await film.hold(0.8);
    film.lookAtAll();
    await film.hold(1.8);
    await film.end();
  });
}
