import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/l10n/app_localizations.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/screens/components/mod_switch_press.dart';
import 'package:mod_manager_flutter/utils/notifications.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';
import 'package:path/path.dart' as p;

import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// The switch's press, shared by the Library's switches and the command palette's Space and Turn on
/// (`docs/command-palette.md` §5).
void main() {
  late TempLibrary temp;
  late AppLocalizations loc;

  setUpAll(() async {
    loc = AppLocalizations(const Locale('en'));
    await loc.load();
  });

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_switch_press_');
  });

  void installMod(String name) {
    temp.createMod(name);
    temp.write(name, '$name.ini', '[TextureOverrideBody]\nps-t0 = R\n');
  }

  bool linked(String name) => Link(p.join(temp.saveMods.path, name)).existsSync();

  ModInfo mod(String name, {String characterId = 'ellen', String? member, bool active = false}) =>
      ModInfo(id: name, name: name, characterId: characterId, characterMember: member, isActive: active);

  ProviderContainer containerOver(List<ModInfo> mods) {
    final container = testContainer(overrides: [...temp.overrides, libraryOf(mods)]);
    addTearDown(container.dispose);
    return container;
  }

  NotificationCenter notify(ProviderContainer container) => container.read(notificationsProvider.notifier);

  bool isOn(ProviderContainer container, String id) => container.read(modsProvider).firstWhere((m) => m.id == id).isActive;

  test('setModOn names the state: asked twice to turn a mod on, it turns it on once and leaves it on', () async {
    installMod('Ellen Maid');
    final container = containerOver([mod('Ellen Maid')]);

    await Future.wait([
      setModOn(container, notify(container), loc, 'Ellen Maid', turnOn: true),
      setModOn(container, notify(container), loc, 'Ellen Maid', turnOn: true),
    ]);

    expect(linked('Ellen Maid'), isTrue, reason: 'a press-style second call would have turned it back off');
    expect(isOn(container, 'Ellen Maid'), isTrue);
    expect(temp.config.activeMods, ['Ellen Maid']);
  });

  test('pressModSwitch asks for the opposite of the mod it is given', () async {
    installMod('Ellen Maid');
    final container = containerOver([mod('Ellen Maid')]);

    await pressModSwitch(container, notify(container), loc, mod('Ellen Maid'));
    expect(linked('Ellen Maid'), isTrue);
    expect(isOn(container, 'Ellen Maid'), isTrue);

    await pressModSwitch(container, notify(container), loc, container.read(modsProvider).single);
    expect(linked('Ellen Maid'), isFalse, reason: 'pressed again on the mod as it is now, it turns off');
    expect(isOn(container, 'Ellen Maid'), isFalse);
  });

  test('both do nothing while a bulk action runs', () async {
    installMod('Ellen Maid');
    final container = containerOver([mod('Ellen Maid')]);
    container.read(allModsBulkRunningProvider.notifier).state = true;
    final queued = <int>[];
    container.listen(libraryTogglesProvider, (_, next) => queued.add(next));

    await setModOn(container, notify(container), loc, 'Ellen Maid', turnOn: true);
    await pressModSwitch(container, notify(container), loc, mod('Ellen Maid'));

    expect(linked('Ellen Maid'), isFalse);
    expect(isOn(container, 'Ellen Maid'), isFalse);
    expect(queued, isEmpty, reason: 'nothing was queued');
  });

  testWidgets('a press that needs the member clash popup does nothing when the context it opens over is gone', (
    tester,
  ) async {
    await tester.runAsync(() async {
      installMod('Battle Maid');
      installMod('Sunbringer Gala');
      await temp.service.activateMod('Battle Maid');
    });
    final battle = mod('Battle Maid', characterId: 'sunbringer', member: 'eldreda', active: true);
    final gala = mod('Sunbringer Gala', characterId: 'sunbringer');
    final container = containerOver([battle, gala]);

    late BuildContext gone;
    await pumpLocalized(
      tester,
      Builder(
        builder: (context) {
          gone = context;
          return const Text('page');
        },
      ),
      container: container,
    );
    expectBuilt(Text);
    await pumpLocalized(tester, const SizedBox.shrink(), container: container);
    expect(gone.mounted, isFalse);

    await tester.runAsync(() => pressModSwitch(container, notify(container), loc, gala, askOver: gone));
    await tester.pumpAndSettle();

    expect(linked('Sunbringer Gala'), isFalse);
    expect(linked('Battle Maid'), isTrue, reason: "Eldreda's mod is not switched off without the question");
    expect([for (final m in container.read(modsProvider)) if (m.isActive) m.id], ['Battle Maid']);
  });
}
