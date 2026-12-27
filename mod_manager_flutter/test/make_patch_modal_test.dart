import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/core/palette.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/mod_download.dart';
import 'package:mod_manager_flutter/models/mod_origin.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/screens/components/question_parts.dart';
import 'package:mod_manager_flutter/screens/dialogs/make_patch_modal.dart';
import 'package:mod_manager_flutter/services/gamebanana/gamebanana_client.dart';
import 'package:mod_manager_flutter/services/gamebanana/gamebanana_endpoints.dart';
import 'package:mod_manager_flutter/services/bulk_update_check.dart';
import 'package:mod_manager_flutter/services/patch_refusal.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/fake_http_transport.dart';
import 'support/fixtures.dart';
import 'support/localized_harness.dart';

/// Make this a patch for…'s window: nothing picked for the user, each card saying what its answer does once a pick is
/// complete, and the press refused while a folder it would write is busy (`docs/applying-updates.md`, Making an
/// installed mod a patch).
void main() {
  final endpoints = GameBananaEndpoints(gameId: 19567);
  const baseModId = 528481;
  const baseModName = 'Megalodon Maid Ellen';

  FakeHttpTransport transport() => FakeHttpTransport()
    ..stub(endpoints.search(baseModName), body: gbSearchOfMultiRecords(const [baseModId]))
    ..stub(endpoints.modProfile(baseModId), body: jsonEncode((jsonDecode(gbMultiRecordFixture(baseModId)) as List).single))
    ..stub(endpoints.modsMulti(const [baseModId], updateCheckProperties), body: gbMultiRecordFixture(baseModId));

  ModOrigin record({int page = 300, int file = 30, OriginTracking tracking = OriginTracking.auto, List<ModDownload> extra = const []}) =>
      ModOrigin(
        provenance: OriginProvenance.downloaded,
        source: 'gamebanana',
        tracking: tracking,
        downloads: [
          ModDownload(uid: '0aa00001', modId: page, modIdConfidence: OriginConfidence.exact, fileId: file),
          ...extra,
        ],
      );

  ModInfo mod({bool on = false, ModOrigin? origin}) =>
      ModInfo(id: 'Ellen Fix', name: 'Ellen Fix', characterId: 'ellen', isActive: on, origin: origin ?? record());

  ModInfo target(String name, {bool on = false, ModOrigin? origin}) => ModInfo(
        id: name,
        name: name,
        characterId: 'ellen',
        isActive: on,
        origin: origin ?? record(page: 100, file: 10),
      );

  MakePatchAnswer? answered;
  var returned = false;

  Future<void> open(
    WidgetTester tester, {
    ModInfo? subject,
    List<ModInfo>? library,
    Future<MakePatchTargetCheck> Function(ModInfo target)? check,
    Set<String> writing = const {},
  }) async {
    answered = null;
    returned = false;
    final the = subject ?? mod();
    await pumpLocalized(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            answered = await showMakePatchModal(
              context,
              MakePatchQuestion(
                mod: the,
                fileCount: 2,
                library: library ?? [the, target('Ellen Suit'), target('Ellen Maid')],
                check: check ?? (_) async => (refused: null, added: 1, replacing: 1),
              ),
            );
            returned = true;
          },
          child: const Text('open'),
        ),
      ),
      overrides: [
        gameBananaClientProvider.overrideWithValue(GameBananaClient(transport: transport(), maxRetries: 0)),
        modWritesInProgressProvider.overrideWith((ref) => writing),
      ],
      surfaceSize: const Size(1440, 1000),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expectBuilt(MakePatchModal);
  }

  List<String> rows(WidgetTester tester) => [for (final row in tester.widgetList<PickRow>(find.byType(PickRow))) row.title];

  FilledButton primary(WidgetTester tester) => tester.widget<FilledButton>(find.byKey(const ValueKey('make-patch-go')));

  String primaryLabel(WidgetTester tester) =>
      tester.widget<Text>(find.descendant(of: find.byKey(const ValueKey('make-patch-go')), matching: find.byType(Text))).data!;

  String status(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('make-patch-status'))).data!;

  ChoiceCard card(WidgetTester tester, String key) => tester.widget<ChoiceCard>(find.byKey(ValueKey(key)));

  /// The What happens box's steps, in order.
  List<String> steps(WidgetTester tester) => [
        for (final text in tester.widgetList<Text>(
            find.descendant(of: find.byKey(const ValueKey('make-patch-what')), matching: find.byType(Text))))
          text.data!,
      ].skip(1).where((line) => int.tryParse(line) == null).toList();

  Future<void> pick(WidgetTester tester, String name) async {
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
  }

  testWidgets('it opens on its first card with nothing picked, and the mod itself is not in the list', (tester) async {
    await open(tester);

    expect(find.text('Make Ellen Fix a patch'), findsOneWidget);
    expect(find.text('Ellen Joe · 2 files · off'), findsOneWidget);
    expect(card(tester, 'make-patch-into').selected, isTrue);
    expect(card(tester, 'make-patch-base').selected, isFalse);
    expect(rows(tester), unorderedEquals(['Ellen Suit', 'Ellen Maid']));
    expect([for (final row in tester.widgetList<PickRow>(find.byType(PickRow))) row.selected], everyElement(isFalse));
    expect(status(tester), 'Pick the mod it patches');
    expect((primary(tester).onPressed, primaryLabel(tester)), (null, 'Make it a patch'));
    expect(find.byKey(const ValueKey('make-patch-what')), findsNothing, reason: 'nothing happens until something is picked');
  });

  group('the header badge', () {
    /// The badge's label, fill, border and text colour as painted.
    ({String label, Color fill, Color? border, Color? text}) painted(WidgetTester tester) {
      final badge = find.byKey(const ValueKey('make-patch-badge'));
      final box = tester.widget<Container>(find.descendant(of: badge, matching: find.byType(Container)).first).decoration!
          as BoxDecoration;
      final label = tester.widget<Text>(find.descendant(of: badge, matching: find.byType(Text)));
      return (label: label.data!, fill: box.color!, border: (box.border as Border?)?.top.color, text: label.style?.color);
    }

    testWidgets("a mod with a page that is not Local wears the board's blue Tracked on GameBanana", (tester) async {
      await open(tester);
      final info = ZenithPalette.of(tester.element(find.byType(MakePatchModal))).badgeInfo;
      expect(painted(tester), (label: 'Tracked on GameBanana', fill: info.background, border: info.border, text: info.foreground));
    });

    testWidgets('a Local mod is neutral, its page or not', (tester) async {
      await open(tester, subject: mod(origin: record(tracking: OriginTracking.off)));
      final neutral = ZenithPalette.of(tester.element(find.byType(MakePatchModal))).badgeNeutral;
      expect(painted(tester), (label: 'Local', fill: neutral.background, border: neutral.border, text: neutral.foreground));
    });

    testWidgets('a mod with no record is neutral and not tracked', (tester) async {
      await open(tester, subject: ModInfo(id: 'Ellen Fix', name: 'Ellen Fix', characterId: 'ellen', isActive: false));
      final neutral = ZenithPalette.of(tester.element(find.byType(MakePatchModal))).badgeNeutral;
      expect(painted(tester), (label: 'Not tracked', fill: neutral.background, border: neutral.border, text: neutral.foreground));
    });
  });

  testWidgets('with no other mod in the library the first card is disabled and the second chosen', (tester) async {
    await open(tester, library: [mod()]);

    final into = card(tester, 'make-patch-into');
    expect((into.onTap, into.description), (null, 'There are no other mods in your library to put it into.'));
    expect(card(tester, 'make-patch-base').selected, isTrue);
    expect(status(tester), 'Find the mod it patches');
  });

  testWidgets('a pick is checked, and a refused one says why and keeps the button disabled', (tester) async {
    await open(tester,
        check: (target) async => target.name == 'Ellen Suit'
            ? (refused: PatchRefused(PatchRefusal.wrongMod, target.name), added: 0, replacing: 0)
            : (refused: null, added: 1, replacing: 1));

    await pick(tester, 'Ellen Suit');
    expect(find.textContaining('Nothing in Ellen Fix matches a file in Ellen Suit'), findsOneWidget);
    expect(status(tester), 'Pick another mod');
    expect(primary(tester).onPressed, isNull);
    expect(find.byKey(const ValueKey('make-patch-what')), findsNothing);

    await pick(tester, 'Ellen Maid');
    expect(primary(tester).onPressed, isNotNull);
    expect(primaryLabel(tester), 'Put it into Ellen Maid');
    expect(find.byKey(const ValueKey('make-patch-status')), findsNothing);
  });

  group('What happens, for a pick that can take it', () {
    testWidgets('a mod with a page, its counts, and the box painted as the board draws it', (tester) async {
      await open(tester, check: (_) async => (refused: null, added: 3, replacing: 1));
      await pick(tester, 'Ellen Suit');

      expect(steps(tester), [
        'Ellen Suit is kept as a snapshot first.',
        "Ellen Fix's files go on top of it: 3 new, 1 replacing a file it has. The originals are kept, so the patch can be taken out again.",
        "Ellen Fix's own folder goes to the trash. It's listed in Ellen Suit's History as a patch, and its tracking moves with it.",
        'Ellen Suit stays off.',
      ]);

      final palette = ZenithPalette.of(tester.element(find.byType(MakePatchModal)));
      final box = tester.widget<Container>(find.byKey(const ValueKey('make-patch-what'))).decoration! as BoxDecoration;
      expect((box.color, (box.border! as Border).top.color), (palette.ground, palette.outline));
      expect(tester.getSize(find.descendant(of: find.byKey(const ValueKey('make-patch-what')), matching: find.byType(NumberBox)).first),
          const Size(20, 20));
      expect(primary(tester).onPressed, isNotNull);

      await tester.tap(find.byKey(const ValueKey('make-patch-go')));
      await tester.pumpAndSettle();
      expect((answered as PutInto).target.id, 'Ellen Suit');
    });

    testWidgets('a part with no files is left out', (tester) async {
      await open(tester, check: (_) async => (refused: null, added: 0, replacing: 2));
      await pick(tester, 'Ellen Suit');
      expect(steps(tester)[1], startsWith("Ellen Fix's files go on top of it: 2 replacing files it has."));
    });

    testWidgets('a Local mod is not checked for updates in its new place', (tester) async {
      await open(tester, subject: mod(origin: record(tracking: OriginTracking.off)));
      await pick(tester, 'Ellen Suit');
      expect(steps(tester)[2], endsWith("It's listed in Ellen Suit's History as a patch. With no GameBanana page here, it isn't checked for updates."));
    });

    testWidgets('a Local target checks neither', (tester) async {
      final local = target('Ellen Suit', origin: record(page: 100, file: 10, tracking: OriginTracking.off));
      await open(tester, library: [mod(), local]);
      await pick(tester, 'Ellen Suit');
      expect(steps(tester)[2], endsWith('Ellen Suit is Local, so neither is checked for updates.'));
    });

    testWidgets('a mod that is on going into one that is off says so, and its link goes too', (tester) async {
      await open(tester, subject: mod(on: true));
      await pick(tester, 'Ellen Suit');
      expect(steps(tester)[2], startsWith("Ellen Fix's own folder goes to the trash, and its link in ZZMI/Mods is removed."));
      expect(steps(tester)[3], "Ellen Suit stays off, so the patch isn't in the game until you turn it on.");
    });

    testWidgets('a target holding a patch from the same page is noted once, and picking it is still allowed', (tester) async {
      final patched = target('Ellen Suit',
          origin: record(page: 100, file: 10, extra: const [ModDownload(uid: '0bb00001', modId: 300, fileId: 31)]));
      await open(tester, library: [mod(), patched]);
      await pick(tester, 'Ellen Suit');
      expect(find.textContaining('Ellen Suit has a patch from this page'), findsOneWidget);
      expect(primary(tester).onPressed, isNotNull);
    });

    testWidgets("a mod already holding the mod's own file is greyed and can't be picked", (tester) async {
      final holding = target('Ellen Suit',
          origin: record(page: 100, file: 10, extra: const [ModDownload(uid: '0bb00001', modId: 300, fileId: 30)]));
      await open(tester, library: [mod(), holding, target('Ellen Maid')]);
      expect(tester.widget<PickRow>(find.widgetWithText(PickRow, 'Ellen Suit')).onTap, isNull);
    });
  });

  group('install the mod it patches', () {
    Future<void> toBase(WidgetTester tester) async {
      await tester.tap(find.text('Install the mod it patches from GameBanana'));
      await tester.pumpAndSettle();
      final field = find.descendant(of: find.byKey(const ValueKey('make-patch-base')), matching: find.byType(TextField));
      await tester.enterText(field, baseModName);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tap(find.text(baseModName).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('base-file-select')));
      await tester.pumpAndSettle();
    }

    testWidgets('a mod and a file is the answer, and the steps say the folder keeps its name', (tester) async {
      await open(tester);
      await toBase(tester);
      expect(primary(tester).onPressed, isNull, reason: 'no file is picked for the user');
      await tester.tap(find.text('v33.zip').last);
      await tester.pumpAndSettle();

      expect(status(tester), startsWith('1 download, '));
      expect(primaryLabel(tester), 'Download and combine');
      expect(steps(tester), [
        "Ellen Fix's folder is kept as a snapshot first.",
        "v33.zip is downloaded and goes underneath Ellen Fix's files, in the same folder. Where both have a file, Ellen Fix's wins.",
        "It keeps the name Ellen Fix and is made of $baseModName, with Ellen Fix's files on top. Both are tracked, so updates to either are found.",
        'It stays off, in the same place in your library.',
      ]);

      await tester.tap(find.byKey(const ValueKey('make-patch-go')));
      await tester.pumpAndSettle();
      final answer = answered! as CombineWithBase;
      expect((answer.modId, answer.file.idRow, answer.name), (baseModId, 1344799, baseModName));
    });

    testWidgets("the mod's own file is greyed in the file menu", (tester) async {
      await open(tester, subject: mod(origin: record(page: baseModId, file: 1462303)));
      await toBase(tester);

      final held = find.text('v34.zip').last;
      expect(tester.widget<Opacity>(find.ancestor(of: held, matching: find.byType(Opacity)).first).opacity, .5);
      await tester.tap(held, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(primary(tester).onPressed, isNull, reason: 'its own file is not a base for it');
    });
  });

  testWidgets('a mod being written refuses the press and says why', (tester) async {
    await open(tester, writing: {'Ellen Fix'});
    await pick(tester, 'Ellen Suit');
    expect(status(tester), "Ellen Fix is being changed or updated. Try again when that's done.");
    expect(primary(tester).onPressed, isNull);
  });

  testWidgets('Cancel answers nothing', (tester) async {
    await open(tester);
    await pick(tester, 'Ellen Suit');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect((returned, answered), (true, null));
  });
}
