import 'package:flutter_test/flutter_test.dart';

import 'film.dart';
import 'stage.dart';

void main() {
  stageTest('applying a loadout', (tester, stage) async {
    await tester.tap(stage.character('alice'));
    await stage.wait(60);
    await tester.tap(find.text('Loadouts'));
    await stage.wait(60);
    await tester.tap(find.text('Main squad').first);
    await stage.wait(60);

    final film = await Film.start(stage, 'loadout', mouse: const Offset(700, 640));
    await film.hold(0.8);
    film.look(const Offset(810, 400), 1.3);
    await film.moveTo(find.text('Beach day').first, 0.8, beside: const Offset(30, 8));
    await film.click();
    await film.hold(1.2);
    await film.moveTo(find.text('Apply loadout'), 0.9, beside: const Offset(10, 6));
    await film.click();
    await film.hold(0.3);
    await stage.until(() => !stage.shows(find.textContaining('changing')), 'the loadout');
    await film.hold(1.4);
    await film.moveTo(find.text('Characters'), 0.9, beside: const Offset(12, 6));
    await film.click();
    await stage.wait(20);
    await film.hold(0.9);
    await film.moveTo(stage.character('belle'), 0.5, beside: const Offset(40, 6));
    await film.click();
    await film.hold(0.6);
    film.lookAtAll();
    await film.hold(1.5);
    await film.end();
  });
}
