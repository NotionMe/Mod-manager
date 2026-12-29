import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/screens/components/picture_view.dart';
import 'package:zenith/screens/components/zenith_switch.dart';

import 'film.dart';
import 'stage.dart';

/// The mod the film installs, downloaded from GameBanana for real. It has to be on the first page of Billy's mods.
const _mod = 'Protogen Billy Kid';

void main() {
  stageTest('finding and installing a mod', (tester, stage) async {
    final install = find.textContaining('Install 1');
    final nextPicture = find.byType(PictureArrow).last;

    // A first visit off camera, so that the pictures are there at once in the film.
    await tester.tap(stage.character('billy'));
    await stage.wait(60);
    await tester.tap(find.text('Find mods'));
    await stage.until(() => stage.shows(find.text(_mod)), 'the search');
    await stage.wait(60);
    await tester.tap(find.text(_mod));
    await stage.until(() => stage.shows(install), 'the mod page');
    for (var i = 0; i < 3; i++) {
      await stage.wait(110);
      await tester.tap(nextPicture);
    }
    await tester.tap(find.text('Characters'));
    await stage.wait(60);

    final film = await Film.start(stage, 'install', mouse: const Offset(1010, 640));
    await film.hold(0.8);
    film.look(const Offset(820, 420), 1.25);
    await film.moveTo(find.text('Find mods'), 0.9, beside: const Offset(4, 5));
    await film.click();
    await stage.until(() => stage.shows(find.text(_mod)), 'the search');
    await stage.wait(60);
    await film.hold(0.9);

    // Onto the cover, above the name.
    await film.moveTo(find.text(_mod), 0.9, beside: const Offset(0, -70));
    await film.click();
    await stage.until(() => stage.shows(install), 'the mod page');
    await stage.wait(60);
    await film.hold(0.8);
    await film.moveTo(nextPicture, 0.7, beside: const Offset(3, 4));
    for (var i = 0; i < 2; i++) {
      await film.click();
      await stage.wait(30);
      await film.hold(0.6);
    }

    await film.moveTo(find.byType(ZenithSwitch).last, 0.7, beside: const Offset(10, 6));
    await film.click();
    await film.hold(0.3);
    await film.moveTo(install, 0.5, beside: const Offset(20, 8));
    await film.click();
    film.look(const Offset(900, 560), 1.3);
    await film.holdUntil(() => stage.shows(find.text('Unpacking')), rounds: 14);
    await film.holdUntil(
      () => stage.shows(find.textContaining('In your library as')) && !stage.shows(find.textContaining('Installing')),
      rounds: 70,
    );
    await stage.settle();
    await film.hold(0.6);
    await film.moveTo(find.text('Show').last, 0.7, beside: const Offset(4, 5));
    await film.click();
    await stage.wait(40);
    film.lookAtAll();
    await film.hold(2.6);
    await film.end();
  });
}
