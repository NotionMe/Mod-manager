import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/l10n/app_localizations.dart';
import 'package:zenith/models/addon.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/screens/addons/addon_clash_dialog.dart';
import 'package:zenith/screens/addons/addon_press.dart';
import 'package:zenith/screens/components/shader_fixes_notices.dart';
import 'package:zenith/services/addons/addon_catalog.dart';
import 'package:zenith/services/addons/addon_outcome.dart';
import 'package:zenith/services/addons/addon_switch.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/notifications.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/addon_archives.dart';
import 'support/addons_page_rig.dart' show filesOf;
import 'support/all_mods_harness.dart' show loadTableFonts;
import 'support/held_write.dart';
import 'support/localized_harness.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

const _rabbit = AddonId.rabbitFx;
const _censor = AddonId.censorRemover;

/// The switch of an addon, over a real library that holds all of them.
void main() {
  late TempLibrary temp;
  late AppLocalizations loc;

  setUpAll(() async {
    loc = AppLocalizations(const Locale('en'));
    await loc.load();
  });

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zenith_addon_switch_');
    File(p.join(temp.root.path, 'd3dx.ini'))
        .writeAsStringSync('[Rendering]\noverride_directory=ShaderFixes\n');
    for (final id in AddonId.values) {
      writeAddonFolder(
        temp.modFolder(addonCatalog[id]!.folderName).path,
        filesOf(id),
      );
    }
    // Gives each folder its uid.
    await temp.service.getModsInfo();
    await temp.addons.write(
      AddonsData(
        installed: {
          for (final id in AddonId.values)
            id: AddonRecord(
              uid: temp.uidOf(addonCatalog[id]!.folderName)!,
              folder: addonCatalog[id]!.folderName,
            ),
        },
      ),
    );
  });

  /// A container that has read the library and the record, with [on] turned on.
  Future<ProviderContainer> opened({
    Set<AddonId> on = const {},
    bool gameRuns = false,
  }) async {
    for (final id in on) {
      expect(
        await temp.service.activateMod(addonCatalog[id]!.folderName),
        isTrue,
      );
    }
    final container = testContainer(
      overrides: [
        ...temp.overrides,
        isGameRunningProvider.overrideWithValue(() async => gameRuns),
      ],
    );
    addTearDown(container.dispose);
    await container.read(libraryProvider.future);
    await container.read(addonsProvider.future);
    return container;
  }

  bool linked(AddonId id) =>
      Link(p.join(temp.saveMods.path, addonCatalog[id]!.folderName))
          .existsSync();

  /// The addons that are on, which the links and the library have to agree about.
  Set<AddonId> areOn(ProviderContainer container) {
    final shown = {
      for (final MapEntry(key: id, value: mod)
          in container.read(addonModsProvider).entries)
        if (mod.isActive) id,
    };
    expect(shown, {
      for (final id in AddonId.values)
        if (linked(id)) id,
    }, reason: 'the library shows what is linked');
    return shown;
  }

  Future<void> press(
    ProviderContainer container,
    AddonId id, {
    required bool turnOn,
    BuildContext? askOver,
  }) => pressAddonSwitch(
    container,
    container.read(notificationsProvider.notifier),
    loc,
    id,
    turnOn: turnOn,
    askOver: askOver,
  );

  /// A page with buttons that turn each addon on and off.
  /// While the game runs it is under the app's host for shader notices.
  Future<ProviderContainer> pumpPage(
    WidgetTester tester, {
    Set<AddonId> on = const {},
    bool gameRuns = false,
  }) async {
    final container = (await tester.runAsync(
      () => opened(on: on, gameRuns: gameRuns),
    ))!;
    await loadTableFonts(tester);
    final page = Builder(
      builder: (context) => Column(
        children: [
          for (final id in AddonId.values)
            for (final turnOn in [true, false])
              FilledButton(
                onPressed: () => unawaited(
                  press(container, id, turnOn: turnOn, askOver: context),
                ),
                child: Text('${turnOn ? 'on' : 'off'}: ${id.key}'),
              ),
        ],
      ),
    );
    await pumpLocalized(
      tester,
      gameRuns ? ShaderRestartNoticeHost(child: page) : page,
      container: container,
    );
    return container;
  }

  Finder button(AddonId id, {bool turnOn = true}) =>
      find.text('${turnOn ? 'on' : 'off'}: ${id.key}');

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tapWithIo(tester, finder);
    await settleIo(tester);
  }

  group('with the addon it clashes with on', () {
    for (final (turningOn, other, texts) in [
      (
        _censor,
        _rabbit,
        [
          'Turn on Censor Remover?',
          'RabbitFX is on. RabbitFX has its own way to remove the censoring, so the two can’t run together. '
              'RabbitFX turns off.',
          'Glow and effects from mods that need RabbitFX stop showing while it’s off.',
          'Keep RabbitFX',
          'Switch to Censor Remover',
        ],
      ),
      (
        _rabbit,
        _censor,
        [
          'Turn on RabbitFX?',
          'Censor Remover is on. RabbitFX has its own way to remove the censoring, so the two can’t run together. '
              'Censor Remover turns off.',
          'RabbitFX removes the censoring only while Remove censoring is on in its settings.',
          'Keep Censor Remover',
          'Switch to RabbitFX',
        ],
      ),
    ]) {
      testWidgets(
        'turning on ${turningOn.key} asks, and Keep changes nothing',
        (tester) async {
          final container = await pumpPage(tester, on: {other});
          await tapAndSettle(tester, button(turningOn));
          expectBuilt(AddonClashDialog);
          for (final text in texts) {
            expect(find.text(text), findsOneWidget, reason: text);
          }

          await tapAndSettle(tester, find.text(texts[3]));

          expect(find.byType(AddonClashDialog), findsNothing);
          expect(areOn(container), {other});
          expect(container.read(notificationsProvider), isEmpty);
        },
      );

      testWidgets('Switch leaves only ${turningOn.key} on', (tester) async {
        final container = await pumpPage(tester, on: {other});
        await tapAndSettle(tester, button(turningOn));
        await tapAndSettle(tester, find.text(texts[4]));

        expect(find.byType(AddonClashDialog), findsNothing);
        expect(areOn(container), {turningOn});
        expect(container.read(notificationsProvider), isEmpty);
      });
    }

    testWidgets('a held Space does not answer the question', (tester) async {
      final container = await pumpPage(tester, on: {_rabbit});
      await tapAndSettle(tester, button(_censor));

      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();

      expectBuilt(AddonClashDialog);
      expect(areOn(container), {_rabbit});
    });

    test('nothing happens when there is nowhere to ask', () async {
      final container = await opened(on: {_rabbit});

      await press(container, _censor, turnOn: true);

      expect(areOn(container), {_rabbit});
      expect(container.read(notificationsProvider), isEmpty);
    });

    testWidgets('one that is being written goes off and stays off', (
      tester,
    ) async {
      final container = await pumpPage(tester, on: {_rabbit});
      late HeldWrite write;
      await tester.runAsync(() async {
        write = holdWrite(container, 'RabbitFX');
        // As a write does, and the library is read again meanwhile.
        await temp.service.deactivateMod('RabbitFX');
        await container.read(libraryProvider.notifier).rescan();
      });

      await tapAndSettle(tester, button(_censor));
      expectBuilt(AddonClashDialog);
      await tapAndSettle(tester, find.text('Switch to Censor Remover'));

      expect(areOn(container), {_censor});
      expect(
        leftOffAfterWrite(container, 'RabbitFX'),
        isTrue,
        reason: 'the write must not turn it back on',
      );
      expect(container.read(notificationsProvider), isEmpty);
      await tester.runAsync(() => write.release());
    });

    testWidgets('a write that starts under the question asks again after it', (
      tester,
    ) async {
      final container = await pumpPage(tester, on: {_rabbit});
      await tapAndSettle(tester, button(_censor));
      late HeldWrite write;
      await tester.runAsync(
        () async => write = holdWrite(container, 'Censor Remover'),
      );

      await tapAndSettle(tester, find.text('Switch to Censor Remover'));
      expect(find.byType(AddonClashDialog), findsNothing);
      expect(areOn(container), {_rabbit}, reason: 'it waits for the write');

      await tester.runAsync(() => write.release());
      await settleIo(tester);
      expectBuilt(AddonClashDialog);
      await tapAndSettle(tester, find.text('Switch to Censor Remover'));
      expect(areOn(container), {_censor});
    });
  });

  group(
    'with a copy of the addon it clashes with on, an ordinary mod still',
    () {
      for (final (turningOn, copy) in [
        (_censor, _rabbit),
        (_rabbit, _censor),
      ]) {
        testWidgets(
          'turning on ${turningOn.key} asks, and Switch turns it off',
          (tester) async {
            final spec = addonCatalog[copy]!;
            await tester.runAsync(() async {
              final was = (await temp.addons.read())!;
              await temp.addons.write(
                was.copyWith(installed: {...was.installed}..remove(copy)),
              );
              await temp.writeOrigin(
                spec.folderName,
                ModOrigin(
                  provenance: OriginProvenance.downloaded,
                  downloads: [
                    ModDownload(
                      modId: spec.modId,
                      modIdConfidence: OriginConfidence.exact,
                      fileId: 1,
                      fileName: copy == _rabbit
                          ? 'v710.zip'
                          : 'censor_remover_v340.zip',
                      versionLabel: 'Main file',
                      versionConfidence: OriginConfidence.exact,
                    ),
                  ],
                ),
              );
            });
            final container = await pumpPage(tester, on: {copy});

            await tapAndSettle(tester, button(turningOn));
            expectBuilt(AddonClashDialog);
            await tapAndSettle(
              tester,
              find.text('Switch to ${addonCatalog[turningOn]!.name}'),
            );

            expect(linked(copy), isFalse);
            expect(areOn(container), {turningOn});
            expect(container.read(notificationsProvider), isEmpty);
          },
        );
      }
    },
  );

  testWidgets('with nothing clashing, nothing is asked', (tester) async {
    final container = await pumpPage(tester);

    await tapAndSettle(tester, button(_rabbit));

    expect(find.byType(AddonClashDialog), findsNothing);
    expect(areOn(container), {_rabbit});
  });

  for (final id in [
    AddonId.hideUid,
    AddonId.agentViewer,
    AddonId.universalHideUi,
  ]) {
    testWidgets('turning on ${id.key} asks nothing, whatever is on', (
      tester,
    ) async {
      final others = {...AddonId.values}..removeAll({id, _censor});
      final container = await pumpPage(tester, on: others);

      await tapAndSettle(tester, button(id));

      expect(find.byType(AddonClashDialog), findsNothing);
      expect(areOn(container), {...others, id});
    });
  }

  test('turning one off asks nothing', () async {
    final container = await opened(on: {_rabbit});

    await press(container, _rabbit, turnOn: false);

    expect(areOn(container), isEmpty);
    expect(container.read(notificationsProvider), isEmpty);
  });

  test('a press on one that is being written waits for the write', () async {
    final container = await opened(on: {_rabbit});
    final write = holdWrite(container, 'RabbitFX');

    final pressed = press(container, _rabbit, turnOn: false);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(areOn(container), {_rabbit});

    await write.release();
    await pressed;
    expect(areOn(container), isEmpty);
  });

  testWidgets(
    'a folder in its place in Mods is named, and nothing is switched',
    (tester) async {
      final inTheWay = Directory(p.join(temp.saveMods.path, 'Censor Remover'))
        ..createSync();
      File(p.join(inTheWay.path, 'mine.ini')).writeAsStringSync('mine');
      final container = await pumpPage(tester, on: {_rabbit});

      await tapAndSettle(tester, button(_censor));

      expect(find.byType(AddonClashDialog), findsNothing);
      expect(areOn(container), {_rabbit});
      final card = container.read(notificationsProvider).single;
      expect(card.kind, NotificationKind.error);
      expect(card.title, 'Censor Remover not turned on');
      expect(card.body, contains(inTheWay.path));
      expect(inTheWay.listSync(), hasLength(1));
    },
  );

  test('refused shader files are said as for any mod', () async {
    File(
        p.join(
          temp.root.path,
          'ShaderFixes',
          '0123456789abcdef-ps_replace.txt',
        ),
      )
      ..parent.createSync()
      ..writeAsStringSync('of someone else');
    final container = await opened();

    await press(container, _censor, turnOn: true);

    expect(areOn(container), isEmpty);
    expect(
      container.read(notificationsProvider).single.title,
      loc.t('mods.shader_fixes.taken_unowned_title'),
    );
  });

  testWidgets(
    'while the game runs it says to press F10, and Undo puts it back',
    (tester) async {
      final container = await pumpPage(tester, gameRuns: true);

      await tapAndSettle(tester, button(_rabbit));
      expect(find.text('RabbitFX is on'), findsOneWidget);
      await tapAndSettle(tester, find.text('Undo'));

      expect(areOn(container), isEmpty);
      // Past the clock of the card.
      await tester.pump(const Duration(minutes: 1));
    },
  );

  group('while the game runs, the notices for a press of', () {
    const restart = 'Restart the game to apply shader changes';

    for (final (what, on, id, turnOn, answer, expected) in [
      ('RabbitFX on', <AddonId>{}, _rabbit, true, null, 'RabbitFX is on'),
      ('RabbitFX off', {_rabbit}, _rabbit, false, null, 'RabbitFX is off'),
      for (final id in [
        AddonId.hideUid,
        AddonId.agentViewer,
        AddonId.universalHideUi,
      ])
        (
          '${addonCatalog[id]!.name} on',
          {_rabbit},
          id,
          true,
          null,
          '${addonCatalog[id]!.name} is on',
        ),
      ('Censor Remover on', <AddonId>{}, _censor, true, null, restart),
      ('Censor Remover off', {_censor}, _censor, false, null, restart),
      (
        'Censor Remover on in place of RabbitFX',
        {_rabbit},
        _censor,
        true,
        'Switch to Censor Remover',
        restart,
      ),
      (
        'RabbitFX on in place of Censor Remover',
        {_censor},
        _rabbit,
        true,
        'Switch to RabbitFX',
        restart,
      ),
    ]) {
      testWidgets(what, (tester) async {
        final container = await pumpPage(tester, on: on, gameRuns: true);
        // What turning them on for the test announced.
        await tester.pump(const Duration(minutes: 1));
        expect(container.read(notificationsProvider), isEmpty);

        await tapAndSettle(tester, button(id, turnOn: turnOn));
        if (answer != null) await tapAndSettle(tester, find.text(answer));
        // The restart notice waits for more changes first.
        await tester.pump(const Duration(seconds: 1));

        final cards = container.read(notificationsProvider);
        expect([for (final card in cards) card.title], [expected]);
        if (expected == restart) expect(cards.single.body, 'Censor Remover');
        await tester.pump(const Duration(minutes: 1));
      });
    }
  });

  group('exactly one ends up on', () {
    test('when two installs finish together', () async {
      final container = await opened();

      final ended = await Future.wait([
        turnOnInstalled(container, _rabbit),
        turnOnInstalled(container, _censor),
      ]);

      expect(areOn(container), {_rabbit});
      expect(ended.first, isA<AddonIsOn>());
      expect(
        ended.last,
        isA<AddonOffBecauseOf>().having((off) => off.other, 'other', _rabbit),
      );
    });

    test('when an install finishes during a press', () async {
      final container = await opened();

      await Future.wait([
        press(container, _rabbit, turnOn: true),
        turnOnInstalled(container, _censor),
      ]);

      expect(areOn(container), hasLength(1));
    });
  });
}
