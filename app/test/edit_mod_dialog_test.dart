import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/core/button_feedback.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/gamebanana/gamebanana.dart';
import 'package:zenith/models/keybind_info.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/screens/components/character_pick.dart';
import 'package:zenith/screens/components/member_choice.dart';
import 'package:zenith/screens/components/tags_field.dart';
import 'package:zenith/screens/components/zenith_dialog.dart';
import 'package:zenith/screens/dialogs/edit_mod/edit_mod_dialog.dart';
import 'package:zenith/screens/dialogs/edit_mod/edit_pictures.dart';
import 'package:zenith/screens/dialogs/member_clash_modal.dart';
import 'package:zenith/screens/shell/keycap.dart';
import 'package:zenith/services/gamebanana/gamebanana_client.dart';
import 'package:zenith/services/gamebanana/remote_mod_metadata.dart';
import 'package:zenith/utils/marketplace_providers.dart';
import 'package:zenith/utils/notifications.dart';
import 'package:zenith/utils/state_providers.dart';
import 'package:zenith/utils/zzz_characters.dart';
import 'package:path/path.dart' as p;

import 'support/all_mods_harness.dart';
import 'support/fake_http_transport.dart';
import 'support/fixtures.dart';
import 'support/held_write.dart';
import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/origin_shorthand.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// A widget test with semantics on, which the finders by label need, and off again before the test ends.
void testEdit(String description, Future<void> Function(WidgetTester tester) body) {
  testWidgets(description, (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await body(tester);
    } finally {
      semantics.dispose();
    }
  });
}

/// **Edit info**: the one window that renames a mod and changes its cover, author, description, tags and keys
/// (`docs/library-screen.md` §13, `docs/key-editing.md`).
void main() {
  late TempLibrary temp;
  EditResult? result;
  var closed = false;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_edit_info_');
    result = null;
    closed = false;
  });

  const keyIni = '[KeyCoat]\nkey = alt 1\n\n[KeyHair]\nkey = ctrl 2\ncondition = \$a == 1\n';

  ModInfo mod(
    String id, {
    String characterId = 'ellen',
    String? characterMember,
    String? description,
    String? author,
    List<String> tags = const [],
    List<String> images = const [],
    bool isActive = false,
    List<KeybindInfo>? keybinds,
    ModOrigin? origin,
  }) => ModInfo(
    id: id,
    name: id,
    characterId: characterId,
    characterMember: characterMember,
    isActive: isActive,
    description: description,
    author: author,
    tags: tags,
    images: images,
    imagePath: images.isEmpty ? null : images.first,
    keybinds: keybinds,
    origin: origin,
  );

  /// The keys the scan would read for [name], read off the disk the way it does.
  Future<List<KeybindInfo>> keysOf(WidgetTester tester, String name) async =>
      (await tester.runAsync(() => temp.service.getModKeybinds(name)))!;

  /// Lets the dialog's file reads and the client's futures finish. A fake-async zone never turns the real event loop,
  /// and each step of a chain of reads started there resumes only at the next pump, so it takes rounds: the keys'
  /// markers need dozens, which a test that looks at them asks for.
  Future<void> settleIo(WidgetTester tester, {int rounds = 2}) async {
    for (var round = 0; round < rounds; round++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pumpAndSettle();
    }
  }

  Future<ProviderContainer> openEdit(
    WidgetTester tester,
    ModInfo subject, {
    List<ModInfo> others = const [],
    List<Override> overrides = const [],
    Size surfaceSize = const Size(1200, 900),
    Brightness brightness = Brightness.dark,
    EditSection section = EditSection.info,
    int ioRounds = 2,
  }) async {
    await loadTableFonts(tester);
    final container = testContainer(
      overrides: [
        libraryOf([subject, ...others]),
        ...temp.overrides,
        ...overrides,
      ],
    );
    addTearDown(container.dispose);
    await pumpLocalized(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await showEditModDialog(context, subject, section: section);
            closed = true;
          },
          child: const Text('open'),
        ),
      ),
      container: container,
      surfaceSize: surfaceSize,
      brightness: brightness,
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expectBuilt(EditModDialog);
    await settleIo(tester, rounds: ioRounds);
    return container;
  }

  Finder save() => find.widgetWithText(FilledButton, 'Save changes');
  bool saveEnabled(WidgetTester tester) => tester.widget<FilledButton>(save()).onPressed != null;
  Finder nameField() => find.byKey(const ValueKey('edit_name'));
  Finder authorField() => find.byKey(const ValueKey('edit_author'));
  Finder descriptionField() => find.byKey(const ValueKey('edit_description'));

  Future<void> pressSave(WidgetTester tester) async {
    await tapWithIo(tester, save());
    await settleIo(tester);
  }

  Map<String, dynamic> sidecar(String name) =>
      jsonDecode(File(p.join(temp.modFolder(name).path, '.zenith', 'metadata.json')).readAsStringSync())
          as Map<String, dynamic>;

  group('the dialog', () {
    testEdit('shows what the mod has, and Save waits for a change', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(
        tester,
        mod('Winter Maid', description: 'A long coat.', author: 'frostbyte', tags: ['Outfit', 'Maid']),
      );

      expect(find.text('Edit mod info'), findsOneWidget);
      expect(find.text('Winter Maid · Ellen Joe'), findsOneWidget);
      expect(tester.widget<TextField>(nameField()).controller!.text, 'Winter Maid');
      expect(tester.widget<TextField>(authorField()).controller!.text, 'frostbyte');
      expect(tester.widget<TextField>(descriptionField()).controller!.text, 'A long coat.');
      expect(find.text('Outfit'), findsOneWidget);
      expect(find.text('Maid'), findsOneWidget);
      expect(find.text('Ellen Joe'), findsWidgets);
      expect(saveEnabled(tester), isFalse);
      expect(
        find.text("An update replaces key changes with the author's keys. The rest of your edits stay."),
        findsOneWidget,
        reason: 'nothing to save, so the footer is the second sentence alone',
      );
    });

    testEdit('a change enables Save, and Cancel leaves with nothing', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(tester, mod('Winter Maid'));

      await tester.enterText(descriptionField(), 'New text');
      await tester.pump();
      expect(saveEnabled(tester), isTrue);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      expect(result, isNull);
      expect(find.byType(ZenithDialog), findsNothing);
    });

    testEdit('is two columns in a wide window and one in a narrow one', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(tester, mod('Winter Maid'));
      final wideCover = tester.getTopLeft(find.text('Pictures'));
      final wideName = tester.getTopLeft(find.text('Name'));
      expect(wideName.dy, lessThan(wideCover.dy + 40), reason: 'the form beside the cover');
      expect(wideName.dx, greaterThan(wideCover.dx + 200));
      expect(tester.takeException(), isNull);
    });

    testEdit('is one column when the dialog is under 740 wide', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(tester, mod('Winter Maid'), surfaceSize: const Size(700, 900));

      final cover = tester.getTopLeft(find.text('Pictures'));
      final name = tester.getTopLeft(find.text('Name'));
      expect(name.dy, greaterThan(cover.dy + 100), reason: 'the form under the cover');
      expect(name.dx, cover.dx);
      expect(tester.takeException(), isNull);
    });

    testEdit('renders in the paper theme without an error', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(tester, mod('Winter Maid'), brightness: Brightness.light);

      expect(tester.takeException(), isNull);
      expect(find.text('Edit mod info'), findsOneWidget);
    });
  });

  group('Character', () {
    Future<ModInfo> eldredaMod(WidgetTester tester) async {
      temp.createMod('Battle Maid');
      await tester.runAsync(() => temp.service.setModCharacter('Battle Maid', 'sunbringer', member: 'eldreda'));
      return mod('Battle Maid', characterId: 'sunbringer', characterMember: 'eldreda');
    }

    testEdit('an edit that keeps the agent keeps the member', (tester) async {
      await openEdit(tester, await eldredaMod(tester));

      await tester.enterText(descriptionField(), 'Frills.');
      await tester.pump();
      await pressSave(tester);

      expect(sidecar('Battle Maid')['description'], 'Frills.');
      expect(sidecar('Battle Maid')['character_member'], 'eldreda');
      expect(result!.updated.characterMember, 'eldreda');
    });

    testEdit('a mod 2.2.2 filed under Audio reads Unassigned, never the id', (tester) async {
      temp.createMod('Quiet Steps');
      temp.write('Quiet Steps', '.zenith/metadata.json', '{"character_id": "cat_audio"}');
      final scanned = (await tester.runAsync(temp.service.getModsInfo))!.singleWhere((m) => m.id == 'Quiet Steps');
      await openEdit(tester, scanned);

      expect(find.descendant(of: find.byType(CharacterPick), matching: find.text('Unassigned')), findsOneWidget);
      expect(find.textContaining('cat_audio'), findsNothing);
    });

    testEdit('a change of agent drops the member', (tester) async {
      await openEdit(tester, await eldredaMod(tester));

      await tester.tap(find.byType(CharacterPick));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Misc').last);
      await tester.pumpAndSettle();
      await pressSave(tester);

      expect(sidecar('Battle Maid')['character_id'], 'cat_misc');
      expect(sidecar('Battle Maid').containsKey('character_member'), isFalse);
      expect(result!.updated.characterMember, isNull);
    });
  });

  group('Changes', () {
    /// [id] on disk under Sunbringer and [member], linked when [on].
    Future<ModInfo> sunMod(
      WidgetTester tester,
      String id, {
      String? member,
      bool on = false,
      String? description,
    }) async {
      temp.createMod(id);
      temp.write(id, '$id.ini', '[TextureOverrideBody]\n');
      await tester.runAsync(() async {
        await temp.service.setModCharacter(id, 'sunbringer', member: member);
        if (on) await temp.service.activateMod(id);
      });
      return mod(id, characterId: 'sunbringer', characterMember: member, isActive: on, description: description);
    }

    bool linked(String id) => Link(p.join(temp.saveMods.path, id)).existsSync();

    /// The Changes row's button for [label].
    Finder choice(String label) => find.descendant(of: find.byType(MemberChoice), matching: find.text(label));

    bool picked(WidgetTester tester, String label) =>
        isSemantics(isChecked: true).matches(tester.getSemantics(choice(label)), <dynamic, dynamic>{});

    /// Picks Sunbringer as the character.
    Future<void> pickSunbringer(WidgetTester tester) async {
      await tester.tap(find.byType(CharacterPick));
      await tester.pumpAndSettle();
      // The search field has focus, and narrows the long list of agents.
      await tester.enterText(find.byType(TextField).last, 'Sunbringer');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sunbringer').last);
      await tester.pumpAndSettle();
    }

    testEdit('a Sunbringer mod shows Changes with All three and each of them', (tester) async {
      await openEdit(tester, await sunMod(tester, 'Knight Armor'));

      expect(find.text('Changes'), findsOneWidget);
      for (final label in ['All three', 'Eldreda', 'Lindverne', 'Dracaene']) {
        expect(choice(label), findsOneWidget, reason: label);
      }
      expect(picked(tester, 'All three'), isTrue);
      expect(find.text('Knight Armor · Sunbringer · all three'), findsOneWidget, reason: 'the byline names the filing');
    });

    testEdit('picking Eldreda saves character_member eldreda', (tester) async {
      await openEdit(tester, await sunMod(tester, 'Knight Armor'));

      await tester.tap(choice('Eldreda'));
      await tester.pump();
      expect(picked(tester, 'Eldreda'), isTrue);
      expect(find.text('Knight Armor · Sunbringer · Eldreda'), findsOneWidget);
      expect(saveEnabled(tester), isTrue, reason: 'a new pick is a change');

      await pressSave(tester);
      expect(find.byType(MemberClashModal), findsNothing, reason: 'a mod that is off moves without asking');
      expect(sidecar('Knight Armor')['character_member'], 'eldreda');
      expect(result!.updated.characterMember, 'eldreda');
    });

    testEdit('the hint says what turning it on turns off, only while One at a time is on', (tester) async {
      final container = await openEdit(tester, await sunMod(tester, 'Knight Armor'));

      expect(find.text('Turning it on turns off the mods Eldreda, Lindverne and Dracaene wear.'), findsOneWidget);

      await tester.tap(choice('Eldreda'));
      await tester.pump();
      expect(
        find.text('Saving moves it to Eldreda. Turning it on then turns off only Eldreda’s other mods.'),
        findsOneWidget,
      );

      container.read(oneAtATimeProvider.notifier).state = {'sunbringer': false};
      await tester.pump();
      expect(find.textContaining('Turning it on'), findsNothing);
    });

    testEdit('a mod stored under a member is hinted as staying there', (tester) async {
      await openEdit(tester, await sunMod(tester, 'Battle Maid', member: 'eldreda'));

      expect(picked(tester, 'Eldreda'), isTrue);
      expect(find.text('Turning it on turns off only Eldreda’s other mods.'), findsOneWidget);
    });

    testEdit('picking another character resets the pick to the whole agent', (tester) async {
      await openEdit(tester, await sunMod(tester, 'Battle Maid', member: 'eldreda'));

      await tester.tap(find.byType(CharacterPick));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Misc').last);
      await tester.pumpAndSettle();
      expect(find.byType(MemberChoice), findsNothing, reason: 'a type lists no members');

      await pickSunbringer(tester);
      expect(picked(tester, 'All three'), isTrue);
    });

    testEdit('an ordinary agent shows no Changes row', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(tester, mod('Winter Maid'));

      expect(find.text('Changes'), findsNothing);
      expect(find.byType(MemberChoice), findsNothing);
    });

    group('GameBanana', () {
      // 749447 is filed under Sunbringer, 749518 under Eldreda.
      const modId = 749447;
      const memberPage = 749518;
      final page = GbMod.fromJson(parseObject(loadGbFixture('mod_profile_749447')))!;
      final pageText = RemoteModMetadata.fromMod(page, tree: CharacterSkinsTree.empty).description!;

      List<Override> client({int id = modId}) => [
        gameBananaClientProvider.overrideWithValue(
          GameBananaClient(
            transport: FakeHttpTransport()
              ..stub(
                Uri.parse('https://gamebanana.com/apiv13/Mod/$id/ProfilePage'),
                body: loadGbFixture('mod_profile_$id'),
              ),
            maxRetries: 0,
          ),
        ),
        characterSkinsTreeProvider.overrideWith((ref) async => capturedCharacterSkinsTree()),
      ];

      ModOrigin tracked({int id = modId}) => originFixture(modId: id, modIdConfidence: OriginConfidence.exact);

      testEdit("a pick that differs from GameBanana is marked Edited, and Use GameBanana's puts it back", (
        tester,
      ) async {
        await sunMod(tester, 'Hamster', description: pageText);
        await openEdit(
          tester,
          mod('Hamster', characterId: 'sunbringer', description: pageText, origin: tracked()),
          overrides: client(),
        );
        expect(find.text('Edited'), findsNothing, reason: 'the page files it under all three, as it is');

        await tester.tap(choice('Eldreda'));
        await tester.pump();
        expect(find.text('Edited'), findsOneWidget);
        expect(find.text("Use GameBanana's: all three"), findsOneWidget);

        await tester.tap(find.text("Use GameBanana's: all three"));
        await tester.pump();
        expect(picked(tester, 'All three'), isTrue);
        expect(find.text('Edited'), findsNothing);
        expect(saveEnabled(tester), isFalse, reason: 'back where it was');
      });

      testEdit('a page whose member is unknown, the tree having failed, marks nothing', (tester) async {
        await sunMod(tester, 'Hamster', member: 'eldreda', description: pageText);
        await openEdit(
          tester,
          mod(
            'Hamster',
            characterId: 'sunbringer',
            characterMember: 'eldreda',
            description: pageText,
            origin: tracked(),
          ),
          overrides: [
            ...client(),
            characterSkinsTreeProvider.overrideWith((ref) async => throw const SocketException('offline')),
          ],
        );
        expect(find.text('Edited'), findsNothing);
        expect(find.textContaining("Use GameBanana's"), findsNothing);
      });

      testEdit('the page text is offered while the tree is still loading', (tester) async {
        await sunMod(tester, 'Hamster', description: 'My own words');
        await openEdit(
          tester,
          mod('Hamster', characterId: 'sunbringer', description: 'My own words', origin: tracked()),
          overrides: [
            ...client(),
            characterSkinsTreeProvider.overrideWith((ref) => Completer<CharacterSkinsTree>().future),
          ],
        );
        expect(find.text('Use GameBanana text'), findsOneWidget);
      });

      testEdit("an Unassigned mod whose page files it under Eldreda offers Use GameBanana's: Eldreda for Sunbringer", (
        tester,
      ) async {
        temp.createMod('Beefier Eldreda');
        await openEdit(
          tester,
          mod('Beefier Eldreda', characterId: unknownCharacterId, origin: tracked(id: memberPage)),
          overrides: client(id: memberPage),
        );

        await pickSunbringer(tester);
        expect(picked(tester, 'All three'), isTrue);
        expect(find.text('Edited'), findsOneWidget);
        expect(find.text("Use GameBanana's: Eldreda"), findsOneWidget);

        await tester.tap(find.text("Use GameBanana's: Eldreda"));
        await tester.pump();
        expect(picked(tester, 'Eldreda'), isTrue);
        expect(find.text('Edited'), findsNothing);
      });

      testEdit("a page read again that no longer files it under a member takes Use GameBanana's away", (tester) async {
        await sunMod(tester, 'Beefier Eldreda');
        final container = await openEdit(
          tester,
          mod('Beefier Eldreda', characterId: 'sunbringer', origin: tracked(id: memberPage)),
          overrides: client(id: memberPage),
        );
        expect(find.text("Use GameBanana's: Eldreda"), findsOneWidget);

        // The page as the session now holds it files the mod under Other/Misc.
        container.read(fetchedModPagesProvider.notifier).state = {
          memberPage: GbMod.fromJson(parseObject(loadGbFixture('mod_profile_531649')))!,
        };
        await tapWithIo(tester, find.text('Update tracking…'));
        await settleIo(tester);
        await tapWithIo(tester, find.text("Not from GameBanana, or it's my own"));
        await settleIo(tester, rounds: 4);

        expect(find.byType(EditModDialog), findsOneWidget);
        expect(find.textContaining("Use GameBanana's"), findsNothing);
      });
    });

    group('a mod that is on', () {
      Future<ModInfo> install(WidgetTester tester) async {
        final subject = await sunMod(tester, 'Battle Maid', member: 'eldreda', on: true);
        await sunMod(tester, 'Dracie Hoodie', member: 'dracaene', on: true);
        return subject;
      }

      List<ModInfo> others() => [
        mod('Dracie Hoodie', characterId: 'sunbringer', characterMember: 'dracaene', isActive: true),
      ];

      testEdit('Save on a mod that is on asks first, and Cancel returns to the dialog with nothing written', (
        tester,
      ) async {
        await openEdit(tester, await install(tester), others: others());

        await tester.tap(choice('All three'));
        await tester.enterText(descriptionField(), 'Frills.');
        await tester.pump();
        await pressSave(tester);

        expect(find.text('Move Battle Maid?'), findsOneWidget);
        await tapWithIo(tester, find.widgetWithText(TextButton, 'Cancel').last);
        await settleIo(tester);

        expect(find.byType(MemberClashModal), findsNothing);
        expect(find.byType(EditModDialog), findsOneWidget, reason: 'Cancel returns to the dialog');
        expect(closed, isFalse);
        expect(picked(tester, 'All three'), isTrue, reason: 'the pick stays for another try');
        expect(saveEnabled(tester), isTrue);
        expect(sidecar('Battle Maid')['character_member'], 'eldreda');
        expect(sidecar('Battle Maid').containsKey('description'), isFalse, reason: 'nothing is written');
        expect([linked('Battle Maid'), linked('Dracie Hoodie')], [true, true]);
      });

      testEdit('confirmed, Save moves it and turns off the mod it clashes with', (tester) async {
        final container = await openEdit(tester, await install(tester), others: others());

        await tester.tap(choice('All three'));
        await tester.pump();
        await pressSave(tester);
        expect(find.text('Move Battle Maid?'), findsOneWidget);
        await tapWithIo(tester, find.widgetWithText(FilledButton, 'Move Battle Maid'));
        await settleIo(tester);

        expect(closed, isTrue);
        expect(result!.updated.characterMember, isNull);
        expect(sidecar('Battle Maid').containsKey('character_member'), isFalse);
        expect([linked('Battle Maid'), linked('Dracie Hoodie')], [true, false]);
        expect(container.read(modsProvider).firstWhere((m) => m.id == 'Dracie Hoodie').isActive, isFalse);
        expect(container.read(libraryTogglesProvider), 0);
      });

      testEdit('a mod that will not turn off keeps the dialog open with nothing written', (tester) async {
        final subject = await sunMod(tester, 'Battle Maid', member: 'eldreda', on: true);
        await sunMod(tester, 'Dracie Hoodie', member: 'dracaene');
        // A link into another folder is never removed, so Dracie Hoodie can't be turned off.
        final elsewhere = Directory(p.join(temp.root.path, 'other', 'Dracie Hoodie'))..createSync(recursive: true);
        Link(p.join(temp.saveMods.path, 'Dracie Hoodie')).createSync(elsewhere.path);
        final container = await openEdit(tester, subject, others: others());

        await tester.tap(choice('All three'));
        await tester.enterText(descriptionField(), 'Frills.');
        await tester.pump();
        await pressSave(tester);
        await tapWithIo(tester, find.widgetWithText(FilledButton, 'Move Battle Maid'));
        await settleIo(tester);

        expect(find.byType(EditModDialog), findsOneWidget, reason: 'the edits stay for another try');
        expect(closed, isFalse);
        expect(picked(tester, 'All three'), isTrue);
        expect(sidecar('Battle Maid')['character_member'], 'eldreda');
        expect(sidecar('Battle Maid').containsKey('description'), isFalse, reason: 'nothing is written');
        expect(linked('Battle Maid'), isTrue);
        expect(container.read(modsProvider).firstWhere((m) => m.id == 'Battle Maid').characterMember, 'eldreda');
        expect(container.read(notificationsProvider).map((n) => n.title), ['Mod not moved']);
        expect(container.read(libraryTogglesProvider), 0);
      });

      testEdit('a dialog closed while Save waits for a bulk action writes nothing and raises nothing', (tester) async {
        final container = await openEdit(tester, await install(tester), others: others());
        container.read(allModsBulkRunningProvider.notifier).state = true;

        await tester.tap(choice('All three'));
        await tester.pump();
        await pressSave(tester);
        // Every window over the pages closes, as Open mod page after an install does.
        Navigator.of(tester.element(find.byType(EditModDialog))).popUntil((route) => route.isFirst);
        await tester.pumpAndSettle();
        expect(find.byType(EditModDialog), findsNothing);

        container.read(allModsBulkRunningProvider.notifier).state = false;
        await settleIo(tester);

        expect(find.byType(MemberClashModal), findsNothing, reason: 'there is no page to ask on');
        expect(container.read(notificationsProvider), isEmpty);
        expect(sidecar('Battle Maid')['character_member'], 'eldreda');
        expect([linked('Battle Maid'), linked('Dracie Hoodie')], [true, true]);
        expect(container.read(libraryTogglesProvider), 0);
      });

      testEdit('a press waiting behind Save plans on the mod where Save put it', (tester) async {
        final container = await openEdit(tester, await install(tester), others: others());

        await tester.tap(choice('All three'));
        await tester.pump();
        await pressSave(tester);
        expect(find.text('Move Battle Maid?'), findsOneWidget);
        ModInfo? seen;
        unawaited(
          container.read(libraryTogglesProvider.notifier).run('Battle Maid', () async {
            seen = container.read(modsProvider).firstWhere((m) => m.id == 'Battle Maid');
            return true;
          }),
        );
        await tapWithIo(tester, find.widgetWithText(FilledButton, 'Move Battle Maid'));
        await settleIo(tester);

        expect(seen, isNotNull);
        expect(seen!.characterMember, isNull, reason: 'the library holds the move before the next turn runs');
        expect(container.read(modsProvider).firstWhere((m) => m.id == 'Dracie Hoodie').isActive, isFalse);
      });

      testEdit('a move between members that turns off only its own member asks nothing', (tester) async {
        final subject = await sunMod(tester, 'Battle Maid', member: 'eldreda', on: true);
        await sunMod(tester, 'Dracie Hoodie', member: 'dracaene', on: true);
        await sunMod(tester, 'Lind Jacket', member: 'lindverne', on: true);
        final container = await openEdit(
          tester,
          subject,
          others: [
            ...others(),
            mod('Lind Jacket', characterId: 'sunbringer', characterMember: 'lindverne', isActive: true),
          ],
        );

        await tester.tap(choice('Lindverne'));
        await tester.pump();
        await pressSave(tester);

        expect(find.byType(MemberClashModal), findsNothing);
        expect(closed, isTrue);
        expect(sidecar('Battle Maid')['character_member'], 'lindverne');
        expect([linked('Battle Maid'), linked('Lind Jacket'), linked('Dracie Hoodie')], [true, false, true]);
        final library = {for (final m in container.read(modsProvider)) m.id: m};
        expect(library['Lind Jacket']!.isActive, isFalse, reason: 'its own member, turned off without asking');
        expect(library['Dracie Hoodie']!.isActive, isTrue, reason: 'another member is not touched');
        expect(library['Battle Maid']!.characterMember, 'lindverne');
      });
    });
  });

  group('MemberChoice', () {
    testWidgets('a five-member agent shows six buttons', (tester) async {
      const agent = CharacterData(
        id: 'quintet',
        briefName: 'Quintet',
        members: [
          CharacterMember(id: 'q_one', name: 'Uno'),
          CharacterMember(id: 'q_two', name: 'Duo'),
          CharacterMember(id: 'q_three', name: 'Tres'),
          CharacterMember(id: 'q_four', name: 'Quattro'),
          CharacterMember(id: 'q_five', name: 'Cinque'),
        ],
      );
      String? picked = 'q_three';
      await pumpLocalized(
        tester,
        StatefulBuilder(
          builder: (context, setState) =>
              MemberChoice(agent: agent, member: picked, onChanged: (member) => setState(() => picked = member)),
        ),
      );
      expectBuilt(MemberChoice);

      final labels = ['All five', 'Uno', 'Duo', 'Tres', 'Quattro', 'Cinque'];
      for (final label in labels) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      final xs = [for (final label in labels) tester.getCenter(find.text(label)).dx];
      expect(xs, orderedEquals([...xs]..sort()), reason: 'the whole agent first, then the roster order');

      await tester.tap(find.text('All five'));
      await tester.pump();
      expect(picked, isNull, reason: 'the whole agent is no member');
      await tester.tap(find.text('Cinque'));
      await tester.pump();
      expect(picked, 'q_five');
      expect(tester.takeException(), isNull);
    });
  });

  group('Name', () {
    testEdit('a mod already under a refused name can be edited without renaming it', (tester) async {
      temp.createMod('__Ellen');
      await openEdit(tester, mod('__Ellen'));

      await tester.enterText(descriptionField(), 'New text');
      await tester.pump();
      expect(saveEnabled(tester), isTrue);
    });

    testEdit('refuses invalid characters, a taken name in any letter case, and an empty one', (tester) async {
      temp.createMod('Winter Maid');
      temp.createMod('Summer Maid');
      await openEdit(tester, mod('Winter Maid'), others: [mod('Summer Maid')]);

      await tester.enterText(nameField(), 'Win/ter');
      await tester.pump();
      expect(find.text('Name contains invalid characters'), findsOneWidget);
      expect(saveEnabled(tester), isFalse);

      for (final bad in ['.hidden', '__tmp', 'a:b', 'what?']) {
        await tester.enterText(nameField(), bad);
        await tester.pump();
        expect(find.text('Name contains invalid characters'), findsOneWidget, reason: bad);
      }

      for (final bad in ['Winter.', 'CON', 'nul.old']) {
        await tester.enterText(nameField(), bad);
        await tester.pump();
        expect(find.text("Windows can't use this name: it ends in a dot, or is a word it keeps for itself, such as CON"), findsOneWidget, reason: bad);
        expect(saveEnabled(tester), isFalse);
      }

      await tester.enterText(nameField(), 'SUMMER maid');
      await tester.pump();
      expect(find.text('A mod with this name already exists'), findsOneWidget);
      expect(saveEnabled(tester), isFalse);

      await tester.enterText(nameField(), '   ');
      await tester.pump();
      expect(saveEnabled(tester), isFalse);

      await tester.enterText(nameField(), 'Winter Maid Blue');
      await tester.pump();
      expect(find.textContaining('Name contains'), findsNothing);
      expect(saveEnabled(tester), isTrue);
    });

    testEdit('a mod whose folder is being written is not renamed, and the window says why', (tester) async {
      temp.createMod('Winter Maid');
      final container = await openEdit(tester, mod('Winter Maid'));
      holdWrite(container, 'Winter Maid');

      await tester.enterText(nameField(), 'Winter Maid Blue');
      await tester.pump();

      expect(find.textContaining('is being changed by an update'), findsWidgets);
      expect(saveEnabled(tester), isFalse);
      await tapWithIo(tester, save());
      expect(temp.modFolder('Winter Maid').existsSync(), isTrue);
      expect(closed, isFalse);
    });

    testEdit('a write that is running says Save waits, even when the name is unchanged', (tester) async {
      temp.createMod('Winter Maid');
      final container = await openEdit(tester, mod('Winter Maid'));
      holdWrite(container, 'Winter Maid');

      await tester.enterText(descriptionField(), 'text');
      await tester.pump();

      expect(find.textContaining('Save once that'), findsOneWidget);
      expect(saveEnabled(tester), isFalse);
    });

    testEdit('renames the folder last, and the sidecar and the other edits travel with it', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(tester, mod('Winter Maid'));

      await tester.enterText(nameField(), 'Winter Maid Blue');
      await tester.pump();
      await tester.enterText(descriptionField(), 'The blue one');
      await tester.pump();
      await pressSave(tester);

      expect(result?.renamedTo, 'Winter Maid Blue');
      expect(closed, isTrue);
      expect(temp.modFolder('Winter Maid').existsSync(), isFalse);
      expect(sidecar('Winter Maid Blue')['description'], 'The blue one');
    });

    testEdit('a rename that is refused leaves every other edit saved and the folder where it was', (tester) async {
      temp.createMod('Winter Maid');
      expect(await tester.runAsync(() => temp.service.activateMod('Winter Maid')), isTrue);
      // A folder of the new name that is not the mod's link, in ZZMI's Mods folder.
      Directory(p.join(temp.saveMods.path, 'Winter Maid Blue')).createSync();
      final container = await openEdit(tester, mod('Winter Maid', isActive: true));

      await tester.enterText(nameField(), 'Winter Maid Blue');
      await tester.pump();
      await tester.enterText(descriptionField(), 'Edited anyway');
      await tester.pump();
      await pressSave(tester);

      expect(result?.renamedTo, isNull);
      expect(closed, isTrue);
      expect(temp.modFolder('Winter Maid').existsSync(), isTrue);
      expect(sidecar('Winter Maid')['description'], 'Edited anyway');
      final card = container.read(notificationsProvider).single;
      expect(card.kind, NotificationKind.error);
      expect(card.title, "Couldn't rename the mod");
    });
  });

  group('Author', () {
    testEdit('is seeded from the page the session holds when the mod stores none', (tester) async {
      temp.createMod('Winter Maid');
      final origin = originFixture(modId: 100, modIdConfidence: OriginConfidence.exact);
      await openEdit(
        tester,
        mod('Winter Maid', origin: origin),
        overrides: [
          fetchedModPagesProvider.overrideWith(
            (ref) => {
              100: const GbMod(
                idRow: 100,
                name: 'Maid',
                submitter: GbSubmitter(idRow: 1, name: 'Frostbyte'),
              ),
            },
          ),
        ],
      );

      expect(tester.widget<TextField>(authorField()).controller!.text, 'Frostbyte');
    });

    testEdit('is stored when changed, and not copied from the page just by saving', (tester) async {
      temp.createMod('Winter Maid');
      temp.createMod('Summer Maid');
      final origin = originFixture(modId: 100, modIdConfidence: OriginConfidence.exact);
      final overrides = [
        fetchedModPagesProvider.overrideWith(
          (ref) => {
            100: const GbMod(
              idRow: 100,
              name: 'Maid',
              submitter: GbSubmitter(idRow: 1, name: 'Frostbyte'),
            ),
          },
        ),
      ];
      await openEdit(tester, mod('Winter Maid', origin: origin), overrides: overrides);
      await tester.enterText(descriptionField(), 'x');
      await tester.pump();
      await pressSave(tester);
      expect(sidecar('Winter Maid').containsKey('author'), isFalse, reason: 'the page\'s name is shown, not stored');
      expect(result?.updated.author, isNull);

      closed = false;
      await tester.pumpAndSettle();
      await openEdit(tester, mod('Summer Maid', origin: origin), overrides: overrides);
      await tester.enterText(authorField(), 'Someone Else');
      await tester.pump();
      expect(saveEnabled(tester), isTrue);
      await pressSave(tester);
      expect(sidecar('Summer Maid')['author'], 'Someone Else');
      expect(result?.updated.author, 'Someone Else');
    });

    testEdit('an emptied author removes the stored one', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(tester, mod('Winter Maid', author: 'frostbyte'));

      await tester.enterText(authorField(), '');
      await tester.pump();
      await pressSave(tester);

      expect(sidecar('Winter Maid').containsKey('author'), isFalse);
    });
  });

  group('Tags', () {
    Finder tagInput() => find.widgetWithText(TextField, '').last;

    testEdit('Enter and a comma add tags, a repeat in any letter case is dropped, Backspace takes the last out', (
      tester,
    ) async {
      temp.createMod('Winter Maid');
      await openEdit(tester, mod('Winter Maid', tags: ['Outfit']));

      final input = find.descendant(of: find.byType(TagsField), matching: find.byType(TextField));
      await tester.tap(input);
      await tester.enterText(input, 'Maid');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.text('Maid'), findsOneWidget);

      await tester.enterText(input, 'winter, OUTFIT, Coat,');
      await tester.pump();
      expect(find.text('winter'), findsOneWidget);
      expect(find.text('OUTFIT'), findsNothing, reason: 'Outfit is already there');
      expect(find.text('Coat'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(find.text('Coat'), findsNothing, reason: 'Backspace in the empty field takes the last chip out');
      expect(find.text('winter'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Remove tag Maid'));
      await tester.pump();
      expect(find.text('Maid'), findsNothing);
      expect(closed, isFalse, reason: 'Enter in the tag field never saves the dialog');
      expect(tagInput(), findsOneWidget);

      await pressSave(tester);
      expect(sidecar('Winter Maid')['tags'], ['Outfit', 'winter']);
    });

    testEdit('text still in the field when Save is pressed becomes a tag', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(tester, mod('Winter Maid'));

      final input = find.descendant(of: find.byType(TagsField), matching: find.byType(TextField));
      await tester.enterText(input, 'Loose');
      await tester.pump();
      expect(saveEnabled(tester), isTrue, reason: 'typing a tag is a change');
      await pressSave(tester);

      expect(sidecar('Winter Maid')['tags'], ['Loose']);
    });

    testEdit('suggests the tags other mods carry that this one lacks, most used first, three at most', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(
        tester,
        mod('Winter Maid', tags: ['Outfit']),
        others: [
          mod('A', tags: ['Outfit', 'Recolor', 'Accessory']),
          mod('B', tags: ['recolor', 'Accessory', 'Lore']),
          mod('C', tags: ['Recolor', 'Toggleable', 'Zed']),
        ],
      );

      expect(find.text('Suggested'), findsOneWidget);
      expect(find.text('Recolor'), findsOneWidget);
      expect(find.text('Accessory'), findsOneWidget);
      expect(find.text('Lore'), findsOneWidget, reason: 'the third, alphabetical among the single uses');
      expect(find.text('Zed'), findsNothing);
      expect(find.text('Outfit'), findsOneWidget, reason: 'a tag the mod has is not suggested');

      await tester.tap(find.text('Recolor'));
      await tester.pump();
      expect(find.text('Recolor'), findsOneWidget, reason: 'now a chip, no longer a suggestion');
      expect(find.text('Toggleable'), findsOneWidget, reason: 'the next one takes its place');
    });

    testEdit('no suggestion row when no other mod has a tag to offer', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(
        tester,
        mod('Winter Maid', tags: ['Outfit']),
        others: [
          mod('A', tags: ['outfit']),
        ],
      );

      expect(find.text('Suggested'), findsNothing);
    });
  });

  group('Use GameBanana text', () {
    const modId = 531649;
    final profileUrl = Uri.parse('https://gamebanana.com/apiv13/Mod/$modId/ProfilePage');
    final pageText = RemoteModMetadata.fromMod(
      GbMod.fromJson(parseObject(loadGbFixture('mod_profile_531649')))!,
      tree: CharacterSkinsTree.empty,
    ).description!;
    late FakeHttpTransport http;

    setUp(() {
      http = FakeHttpTransport()..stub(profileUrl, body: loadGbFixture('mod_profile_531649'));
    });

    List<Override> client() => [
      gameBananaClientProvider.overrideWithValue(GameBananaClient(transport: http, maxRetries: 0)),
    ];

    ModOrigin tracked({OriginTracking tracking = OriginTracking.auto}) =>
        originFixture(modId: modId, modIdConfidence: OriginConfidence.exact, tracking: tracking);

    testEdit('offers the page\'s text and marks a description that differs, and pressing it replaces the text', (
      tester,
    ) async {
      temp.createMod('RabbitFX');
      await openEdit(
        tester,
        mod('RabbitFX', description: 'My own words', origin: tracked()),
        overrides: client(),
      );

      expect(find.text('Edited'), findsOneWidget);
      expect(find.text('Use GameBanana text'), findsOneWidget);

      await tester.tap(find.text('Use GameBanana text'));
      await tester.pump();

      expect(tester.widget<TextField>(descriptionField()).controller!.text, pageText);
      expect(find.text('Edited'), findsNothing);
      expect(find.text('Use GameBanana text'), findsNothing);
      expect(saveEnabled(tester), isTrue, reason: 'the replacement is staged until Save');

      await pressSave(tester);
      expect(sidecar('RabbitFX')['description'], pageText);
    });

    testEdit('an untouched description has no marker and no button, and an empty one has the button only', (
      tester,
    ) async {
      temp.createMod('RabbitFX');
      await openEdit(
        tester,
        mod('RabbitFX', description: pageText, origin: tracked()),
        overrides: client(),
      );
      expect(find.text('Edited'), findsNothing);
      expect(find.text('Use GameBanana text'), findsNothing);

      await tester.enterText(descriptionField(), '');
      await tester.pump();
      expect(find.text('Edited'), findsNothing, reason: 'an empty field is not an edit of the page');
      expect(find.text('Use GameBanana text'), findsOneWidget);
    });

    testEdit('both are absent while the page loads, and when it cannot be fetched', (tester) async {
      temp.createMod('RabbitFX');
      http = FakeHttpTransport()..enqueueError(profileUrl, const SocketException('offline'));
      final container = await openEdit(
        tester,
        mod('RabbitFX', description: 'Mine', origin: tracked()),
        overrides: client(),
      );

      expect(find.text('Use GameBanana text'), findsNothing);
      expect(find.text('Edited'), findsNothing);
      expect(tester.takeException(), isNull);
      expect(container.read(notificationsProvider), isEmpty, reason: 'no error is raised');
    });

    testEdit('a mod that is not tracked, or has no page, fetches nothing', (tester) async {
      temp.createMod('RabbitFX');
      await openEdit(
        tester,
        mod(
          'RabbitFX',
          description: 'Mine',
          origin: tracked(tracking: OriginTracking.off),
        ),
        overrides: client(),
      );
      expect(http.requests, isEmpty);
      expect(find.text('Use GameBanana text'), findsNothing);
    });

    testEdit('a page the session already holds with its text is not fetched again', (tester) async {
      temp.createMod('RabbitFX');
      final held = GbMod.fromJson(parseObject(loadGbFixture('mod_profile_531649')))!;
      await openEdit(
        tester,
        mod('RabbitFX', description: 'Mine', origin: tracked()),
        overrides: [
          ...client(),
          fetchedModPagesProvider.overrideWith((ref) => {modId: held}),
        ],
      );

      expect(http.requests, isEmpty);
      expect(find.text('Use GameBanana text'), findsOneWidget);
    });
  });

  group('Pictures', () {
    test('a drop takes the pictures and leaves other files, whatever the case of the extension', () {
      final dropped = droppedImages(['/a/1.png', '/a/2.JPG', '/a/3.jpeg', '/a/4.webp', '/a/5.gif', '/a/6.bmp', '/a/mod.ini', '/a/png']);
      expect([for (final image in dropped) image.pickedPath], ['/a/1.png', '/a/2.JPG', '/a/3.jpeg', '/a/4.webp', '/a/5.gif', '/a/6.bmp']);
    });

    late Directory pictures;

    setUp(() {
      pictures = Directory(p.join(temp.root.path, 'pictures'))..createSync();
    });

    File picture(String name, {int seed = 1}) =>
        File(p.join(pictures.path, name))..writeAsBytesSync(List.generate(64, (i) => (i * seed) % 256));

    testEdit('shows the dotted ground and the initials when the mod has no picture', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(tester, mod('Winter Maid'));

      expect(find.text('Pictures'), findsOneWidget);
      expect(find.text('Drop an image here, or paste one with Ctrl+V.'), findsOneWidget);
      expect(find.bySemanticsLabel('Choose an image file'), findsWidgets);
      expect(find.bySemanticsLabel(RegExp('^Picture ')), findsNothing);
    });

    testEdit('a picture picked, one dropped and one pasted join the gallery and are imported on Save', (tester) async {
      temp.createMod('Winter Maid');
      final picked = picture('picked.png');
      final dropped = picture('dropped.jpg', seed: 3);
      FilePickerPlatform.instance = _FakePicker([picked.path]);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('pasteboard'),
        (call) async => call.method == 'image' ? Uint8List.fromList(List.generate(32, (i) => i)) : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('pasteboard'), null),
      );
      await openEdit(tester, mod('Winter Maid'));

      await tester.tap(find.bySemanticsLabel('Choose an image file').first);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Picture 1, the cover'), findsOneWidget);

      final target = tester.widgetList<DropTarget>(find.byType(DropTarget)).single;
      target.onDragDone?.call(
        DropDoneDetails(
          files: [DropItemFile(dropped.path), DropItemFile(p.join(pictures.path, 'notes.txt'))],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pump();
      expect(find.bySemanticsLabel('Picture 2'), findsOneWidget);
      expect(find.bySemanticsLabel('Picture 3'), findsNothing, reason: 'a text file is not a picture');

      // Ctrl+V with focus on a button, not in a text field.
      await tester.tap(find.bySemanticsLabel('Picture 2'));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(find.bySemanticsLabel('Picture 3'), findsOneWidget);

      await pressSave(tester);

      final images = (sidecar('Winter Maid')['images'] as List).cast<String>();
      expect(images, hasLength(3));
      expect(images.first, startsWith('.zenith/images/'));
      for (final image in images) {
        expect(temp.has('Winter Maid', image), isTrue, reason: image);
      }
      expect(result?.updated.imagePath, p.join(temp.modFolder('Winter Maid').path, images.first));
    });

    group('sorting', () {
      /// Winter Maid with [count] pictures of its own: 01.png, 02.png and so on.
      Future<void> openWith(WidgetTester tester, int count) async {
        temp.createMod('Winter Maid');
        final folder = temp.modFolder('Winter Maid').path;
        final images = <String>[];
        for (var i = 1; i <= count; i++) {
          temp.write('Winter Maid', '0$i.png', '$i');
          images.add(p.join(folder, '0$i.png'));
        }
        await openEdit(tester, mod('Winter Maid', images: images));
      }

      /// The picture in place [n], counted from 1. The first is the cover and says so.
      Finder at(int n) => find.bySemanticsLabel(n == 1 ? 'Picture 1, the cover' : 'Picture $n');

      /// The number of the picture shown large, by its remove button.
      int shown(WidgetTester tester) {
        for (var n = 1; n < 12; n++) {
          if (find.widgetWithIcon(EditPictureButton, Icons.close_rounded).evaluate().isEmpty) return 0;
          final button = tester.widget<EditPictureButton>(find.widgetWithIcon(EditPictureButton, Icons.close_rounded));
          if (button.label == 'Remove picture $n') return n;
        }
        return 0;
      }

      Future<List<Object?>> saved(WidgetTester tester) async {
        await pressSave(tester);
        return sidecar('Winter Maid')['images'] as List;
      }

      Future<TestGesture> lift(WidgetTester tester, int n) async {
        final gesture = await tester.startGesture(tester.getCenter(at(n)), kind: PointerDeviceKind.mouse);
        await gesture.moveBy(const Offset(10, 0));
        await tester.pump();
        return gesture;
      }

      Future<void> key(WidgetTester tester, LogicalKeyboardKey key, {bool control = false}) async {
        if (control) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(key);
        if (control) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }

      testEdit('a press shows a picture large and leaves the order alone', (tester) async {
        await openWith(tester, 3);
        expect(shown(tester), 1);
        expect(find.text('Make cover'), findsNothing, reason: 'the cover is already first');

        await tester.tap(at(3));
        await tester.pumpAndSettle();
        expect(shown(tester), 3);
        expect(find.text('Make cover'), findsOneWidget);
        expect(saveEnabled(tester), isFalse, reason: 'nothing changed');
      });

      testEdit('Make cover puts the picture shown first', (tester) async {
        await openWith(tester, 3);
        await tester.tap(at(3));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Make cover'));
        await tester.pumpAndSettle();
        expect(shown(tester), 1);
        expect(await saved(tester), ['03.png', '01.png', '02.png']);
      });

      testEdit('a picture dragged back lands where it is let go', (tester) async {
        await openWith(tester, 5);
        final target = tester.getCenter(at(2));
        final gesture = await lift(tester, 5);
        await gesture.moveTo(target);
        await tester.pumpAndSettle();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(shown(tester), 2, reason: 'the picture dragged is the one shown');
        expect(await saved(tester), ['01.png', '05.png', '02.png', '03.png', '04.png']);
      });

      testEdit('a picture dragged forward onto the add cell goes last', (tester) async {
        await openWith(tester, 4);
        final target = tester.getCenter(find.bySemanticsLabel('Choose an image file').first);
        final gesture = await lift(tester, 1);
        await gesture.moveTo(target);
        await tester.pumpAndSettle();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(await saved(tester), ['02.png', '03.png', '04.png', '01.png']);
      });

      testEdit('the others move aside before the drop', (tester) async {
        await openWith(tester, 3);
        final first = tester.getCenter(at(1));
        final second = tester.getCenter(at(2));
        final gesture = await lift(tester, 3);
        await gesture.moveTo(first);
        await tester.pumpAndSettle();
        final firstPicture = find.byWidgetPredicate(
          (w) => w is Image && w.image is ResizeImage && '${(w.image as ResizeImage).imageProvider}'.contains('01.png'),
        );
        expect(tester.getCenter(firstPicture).dx, closeTo(second.dx, 1));
        expect(
          find.descendant(of: find.byType(EditPictures), matching: find.text('Cover')),
          findsNothing,
          reason: 'the empty place is the cover\'s now',
        );
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.text('Cover'), findsOneWidget);
      });

      testEdit('a press that slips a few pixels is still a press', (tester) async {
        await openWith(tester, 3);
        final gesture = await tester.startGesture(tester.getCenter(at(2)), kind: PointerDeviceKind.mouse);
        await gesture.moveBy(const Offset(5, 0));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(shown(tester), 2);
        expect(saveEnabled(tester), isFalse);
      });

      testEdit('let go away from the pictures, it goes back', (tester) async {
        await openWith(tester, 3);
        final gesture = await lift(tester, 3);
        await gesture.moveTo(tester.getCenter(at(1)));
        await tester.pumpAndSettle();
        await gesture.moveTo(tester.getCenter(nameField()));
        await tester.pumpAndSettle();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(saveEnabled(tester), isFalse);
      });

      testEdit('Escape puts a dragged picture back and leaves the window open', (tester) async {
        await openWith(tester, 3);
        final gesture = await lift(tester, 3);
        await gesture.moveTo(tester.getCenter(at(1)));
        await tester.pumpAndSettle();
        await key(tester, LogicalKeyboardKey.escape);
        await gesture.moveBy(const Offset(4, 4));
        await tester.pumpAndSettle();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.byType(EditModDialog), findsOneWidget);
        expect(saveEnabled(tester), isFalse);

        await key(tester, LogicalKeyboardKey.escape);
        expect(find.byType(EditModDialog), findsNothing, reason: 'with nothing dragged it closes as before');
      });

      testEdit('a picture dropped in from outside during a drag is kept', (tester) async {
        await openWith(tester, 3);
        final target = tester.getCenter(at(1));
        final gesture = await lift(tester, 3);
        await gesture.moveTo(target);
        await tester.pumpAndSettle();
        tester
            .widgetList<DropTarget>(find.byType(DropTarget))
            .single
            .onDragDone
            ?.call(
              DropDoneDetails(
                files: [DropItemFile(picture('new.png').path)],
                localPosition: Offset.zero,
                globalPosition: Offset.zero,
              ),
            );
        await tester.pumpAndSettle();
        await gesture.up();
        await tester.pumpAndSettle();
        final images = await saved(tester);
        expect(images.take(3), ['03.png', '01.png', '02.png']);
        expect(images, hasLength(4));
      });

      testEdit('the arrows go from picture to picture, and with Ctrl they move it', (tester) async {
        await openWith(tester, 5);
        await tester.tap(at(1));
        await tester.pumpAndSettle();
        await key(tester, LogicalKeyboardKey.arrowLeft);
        expect(shown(tester), 1, reason: 'nothing before the first');
        await key(tester, LogicalKeyboardKey.arrowRight);
        expect(shown(tester), 2);
        await key(tester, LogicalKeyboardKey.arrowDown);
        expect(shown(tester), 5);
        expect(saveEnabled(tester), isFalse);

        await key(tester, LogicalKeyboardKey.arrowUp, control: true);
        expect(shown(tester), 2);
        await key(tester, LogicalKeyboardKey.arrowLeft, control: true);
        expect(shown(tester), 1);
        expect(await saved(tester), ['05.png', '01.png', '02.png', '03.png', '04.png']);
      });

      testEdit('Delete takes out the picture shown and shows the next, the one before at the end', (tester) async {
        await openWith(tester, 3);
        await tester.tap(at(2));
        await tester.pumpAndSettle();
        await key(tester, LogicalKeyboardKey.delete);
        expect(shown(tester), 2);
        await key(tester, LogicalKeyboardKey.delete);
        expect(shown(tester), 1);
        await key(tester, LogicalKeyboardKey.delete);
        expect(shown(tester), 0);
        expect(find.bySemanticsLabel(RegExp('^Picture ')), findsNothing);
        expect(await saved(tester), isEmpty);
      });

      testEdit('the keys work after any press on the pictures', (tester) async {
        await openWith(tester, 5);
        final remove = find.widgetWithIcon(EditPictureButton, Icons.close_rounded);
        await tester.tap(remove, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        await key(tester, LogicalKeyboardKey.delete);
        expect(at(4), findsNothing, reason: 'the × took out one of the five and Delete another');

        await key(tester, LogicalKeyboardKey.arrowRight);
        expect(shown(tester), 2);
        await tester.tap(find.text('Make cover'), kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        await key(tester, LogicalKeyboardKey.arrowRight);
        expect(shown(tester), 2);
      });

      testEdit('after the last picture is deleted Ctrl+V still adds one', (tester) async {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('pasteboard'),
          (call) async => call.method == 'image' ? Uint8List.fromList(List.generate(32, (i) => i)) : null,
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('pasteboard'), null),
        );
        await openWith(tester, 1);
        // Reached with Tab, so nothing but the grid has had the keyboard here.
        for (var i = 0; i < 40 && FocusManager.instance.primaryFocus?.debugLabel != 'pictures'; i++) {
          await key(tester, LogicalKeyboardKey.tab);
        }
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'pictures');
        await key(tester, LogicalKeyboardKey.delete);
        expect(at(1), findsNothing);
        await key(tester, LogicalKeyboardKey.keyV, control: true);
        await settleIo(tester);
        expect(at(1), findsOneWidget);
      });

      testEdit('the keyboard outlines the picture, not the whole grid', (tester) async {
        await openWith(tester, 3);
        await tester.tap(at(1));
        await tester.pumpAndSettle();
        await key(tester, LogicalKeyboardKey.arrowRight);
        final rings = find.descendant(of: find.byType(EditPictures), matching: find.byType(KeyboardFocusRing));
        expect(find.descendant(of: rings, matching: at(2)), findsNothing);
      });

      testEdit('Escape held through its repeats only puts the picture back', (tester) async {
        await openWith(tester, 3);
        final gesture = await lift(tester, 3);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.byType(EditModDialog), findsOneWidget);
      });

      testEdit('the first of the pictures added is the one shown', (tester) async {
        await openWith(tester, 2);
        tester.widgetList<DropTarget>(find.byType(DropTarget)).single.onDragDone?.call(
          DropDoneDetails(
            files: [DropItemFile(picture('a.png').path), DropItemFile(picture('b.png', seed: 3).path)],
            localPosition: Offset.zero,
            globalPosition: Offset.zero,
          ),
        );
        await tester.pumpAndSettle();
        expect(at(4), findsOneWidget);
        expect(shown(tester), 3);
      });

      testEdit('the Cover label fits on a thumbnail in every language', (tester) async {
        await openWith(tester, 2);
        final label = find.text('Cover');
        final style = tester.widget<Text>(label).style;
        // The label's room is the thumbnail less the 5px either side of the badge and the 8px either side inside it.
        final room = tester.getSize(at(1)).width - 26;
        for (final language in ['en', 'uk']) {
          final strings = jsonDecode(File('assets/l10n/$language.json').readAsStringSync()) as Map<String, dynamic>;
          final word = ((strings['mods'] as Map)['edit'] as Map)['cover_badge'] as String;
          final painter = TextPainter(text: TextSpan(text: word, style: style), textDirection: TextDirection.ltr)
            ..layout();
          expect(painter.width, lessThanOrEqualTo(room), reason: '$language: $word');
          painter.dispose();
        }
      });

      testEdit('Delete in a text field leaves the pictures alone', (tester) async {
        await openWith(tester, 2);
        await tester.tap(at(2));
        await tester.pumpAndSettle();
        await tester.tap(nameField());
        await tester.pumpAndSettle();
        await key(tester, LogicalKeyboardKey.delete);
        expect(at(2), findsOneWidget);
      });
    });

    testEdit('the × on a picture takes it out, deleting only a managed copy', (tester) async {
      temp.createMod('Winter Maid');
      temp.write('Winter Maid', '.zenith/images/01.png', 'a');
      temp.write('Winter Maid', '.zenith/images/02.png', 'b');
      temp.write('Winter Maid', 'Preview.png', 'c');
      final folder = temp.modFolder('Winter Maid').path;
      final images = [
        p.join(folder, '.zenith/images/01.png'),
        p.join(folder, '.zenith/images/02.png'),
        p.join(folder, 'Preview.png'),
      ];
      await openEdit(tester, mod('Winter Maid', images: images));

      // The × shows while the pointer is over a picture.
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      expect(find.bySemanticsLabel('Remove picture 2'), findsNothing, reason: 'only on hover');
      await gesture.moveTo(tester.getCenter(find.bySemanticsLabel('Picture 2')));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Remove picture 2'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Picture 3'), findsNothing);

      await pressSave(tester);

      expect(sidecar('Winter Maid')['images'], ['.zenith/images/01.png', 'Preview.png']);
      expect(temp.has('Winter Maid', '.zenith/images/02.png'), isFalse);
      expect(temp.has('Winter Maid', '.zenith/images/01.png'), isTrue);
    });

    testEdit('a shipped Preview.png that is taken out only leaves the gallery', (tester) async {
      temp.createMod('Winter Maid');
      temp.write('Winter Maid', 'Preview.png', 'c');
      final images = [p.join(temp.modFolder('Winter Maid').path, 'Preview.png')];
      await openEdit(tester, mod('Winter Maid', images: images));

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(find.bySemanticsLabel('Picture 1, the cover')));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Remove picture 1').last);
      await tester.pump();
      await pressSave(tester);

      expect(sidecar('Winter Maid')['images'], isEmpty);
      expect(temp.has('Winter Maid', 'Preview.png'), isTrue, reason: 'the mod\'s own file stays');
    });

    testEdit('an empty clipboard says so and adds nothing', (tester) async {
      temp.createMod('Winter Maid');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('pasteboard'),
        (call) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('pasteboard'), null),
      );
      final container = await openEdit(tester, mod('Winter Maid'));

      // A press anywhere on the cover puts the keyboard there, off the Name field that had it.
      await tester.tap(find.text('Drop an image here, or paste one with Ctrl+V.'), kind: PointerDeviceKind.mouse);
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();

      expect(container.read(notificationsProvider).single.title, 'Clipboard is empty');
      expect(find.bySemanticsLabel(RegExp('^Picture ')), findsNothing);
    });
  });

  group('Tracking', () {
    testEdit('says where an untracked, a Local and a tracked mod stand', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(tester, mod('Winter Maid'));
      expect(find.text('Not tracked'), findsOneWidget);
      expect(find.text("The app doesn't know where this mod came from, so it can't look for updates."), findsOneWidget);
      expect(find.text('Update tracking…'), findsOneWidget);
    });

    testEdit('a mod marked as your own says it is never checked', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(tester, mod('Winter Maid', origin: originFixture(tracking: OriginTracking.off)));
      expect(find.text('Local'), findsOneWidget);
      expect(find.text('You marked this mod as your own, so it is never checked for updates.'), findsOneWidget);
    });

    testEdit('a tracked mod says newer uploads show up as updates', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(
        tester,
        mod('Winter Maid', origin: originFixture(modId: 100, modIdConfidence: OriginConfidence.exact)),
      );
      expect(find.text('GameBanana'), findsOneWidget);
      expect(find.text('Newer uploads show up as updates.'), findsOneWidget);
    });

    testEdit('a tracked mod whose file and page the session holds names the file and its date', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(
        tester,
        mod(
          'Winter Maid',
          origin: originFixture(
            modId: 100,
            modIdConfidence: OriginConfidence.exact,
            fileId: 7,
            versionConfidence: OriginConfidence.exact,
          ),
        ),
        overrides: [
          fetchedModPagesProvider.overrideWith(
            (ref) => {
              100: GbMod(
                idRow: 100,
                name: 'Maid',
                files: [GbFile(idRow: 7, file: 'WinterMaid_v1.4.zip', dateAdded: DateTime.utc(2026, 9, 28))],
              ),
            },
          ),
        ],
      );

      expect(find.textContaining('WinterMaid_v1.4.zip, uploaded'), findsOneWidget);
      expect(find.textContaining('Newer uploads show up as updates.'), findsOneWidget);
    });
  });

  group('In-game keys', () {
    Finder keysButton(String section, {String file = 'mod.ini', int occurrence = 0}) =>
        find.byKey(ValueKey('key_${file}_${section}_${occurrence}_null'));

    /// The keycaps' fade in [section]'s key field.
    RenderTrailingFade fadeOf(WidgetTester tester, String section) => tester.renderObject<RenderTrailingFade>(
      find.descendant(of: keysButton(section), matching: find.byType(KeycapLine)),
    );

    Future<ProviderContainer> openWithKeys(
      WidgetTester tester, {
      String ini = keyIni,
      List<Override> overrides = const [],
    }) async {
      temp.createMod('Winter Maid');
      temp.write('Winter Maid', 'mod.ini', ini);
      final keybinds = await keysOf(tester, 'Winter Maid');
      return openEdit(tester, mod('Winter Maid', keybinds: keybinds), ioRounds: 40, overrides: overrides);
    }

    Future<void> record(
      WidgetTester tester,
      Finder button,
      LogicalKeyboardKey key, {
      bool ctrl = false,
      bool alt = false,
    }) async {
      await tester.tap(button);
      await tester.pump();
      if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      if (alt) await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(key);
      if (alt) await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    testEdit('lists a row for each key with its label and keycaps', (tester) async {
      await openWithKeys(tester);

      expect(find.text('In-game keys'), findsOneWidget);
      expect(find.textContaining('Changing a key edits'), findsOneWidget);
      expect(find.text('WHAT IT DOES'), findsOneWidget);
      expect(find.text('KEYS'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Coat'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Hair'), findsOneWidget);
      expect(find.text('Alt'), findsOneWidget);
      expect(find.text('Ctrl'), findsOneWidget);
      expect(find.text('Esc'), findsOneWidget);
      expect(find.bySemanticsLabel('Keys for action 1: Alt 1'), findsOneWidget);
      expect(saveEnabled(tester), isFalse);
    });

    testEdit('a mod that binds no keys says so, and has the section anyway', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(tester, mod('Winter Maid'));

      expect(find.text('This mod binds no keys.'), findsOneWidget);
    });

    testEdit('pressing a key button records the next combination, and shows "was" for the old one', (tester) async {
      await openWithKeys(tester);

      await tester.tap(keysButton('KeyCoat'));
      await tester.pump();
      expect(find.text('Press a key combo…'), findsOneWidget);
      expect(find.bySemanticsLabel('Recording keys for action 1'), findsOneWidget);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(find.text('Press a key combo…'), findsOneWidget, reason: 'a modifier alone records nothing');
      await tester.sendKeyEvent(LogicalKeyboardKey.digit5);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      expect(find.text('Press a key combo…'), findsNothing);
      expect(find.text('was Alt 1'), findsOneWidget);
      expect(find.bySemanticsLabel('Keys for action 1: Ctrl 5, changed from Alt 1'), findsOneWidget);
      expect(saveEnabled(tester), isTrue);
      expect(
        find.text(
          'Saving writes 1 changed key to mod.ini. An update replaces key changes with the author\'s keys. The rest of your edits stay.',
        ),
        findsOneWidget,
      );
    });

    testEdit('Tab, Enter and Space are recorded, not acted on', (tester) async {
      await openWithKeys(tester);

      await record(tester, keysButton('KeyCoat'), LogicalKeyboardKey.tab);
      expect(find.bySemanticsLabel('Keys for action 1: Tab, changed from Alt 1'), findsOneWidget);
      expect(closed, isFalse);

      await record(tester, keysButton('KeyHair'), LogicalKeyboardKey.enter);
      expect(find.bySemanticsLabel('Keys for action 2: Enter, changed from Ctrl 2'), findsOneWidget);
      expect(closed, isFalse, reason: 'Enter while recording never saves the dialog');

      await record(tester, keysButton('KeyHair'), LogicalKeyboardKey.space);
      expect(find.bySemanticsLabel('Keys for action 2: Space, changed from Ctrl 2'), findsOneWidget);
    });

    testEdit('Escape cancels the recording and keeps the old value, and does not close the dialog', (tester) async {
      await openWithKeys(tester);

      await tester.tap(keysButton('KeyCoat'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.text('Press a key combo…'), findsNothing);
      expect(find.bySemanticsLabel('Keys for action 1: Alt 1'), findsOneWidget);
      expect(find.byType(EditModDialog), findsOneWidget);
      expect(closed, isFalse);

      // With nothing recording, Escape closes the dialog as it always does.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(closed, isTrue);
    });

    testEdit('a click elsewhere cancels the recording', (tester) async {
      await openWithKeys(tester);

      await tester.tap(keysButton('KeyCoat'));
      await tester.pump();
      await tester.tap(find.text('Edit mod info'));
      await tester.pump();

      expect(find.text('Press a key combo…'), findsNothing);
      expect(find.bySemanticsLabel('Keys for action 1: Alt 1'), findsOneWidget);
    });

    testEdit('a combination too wide for the field fades at its end instead of overflowing', (tester) async {
      await openWithKeys(tester, ini: '[KeyMenu]\nkey = VK_CONTROL VK_SHIFT VK_MENU XB_LEFT_THUMB XB_DPAD_RIGHT\n');

      expect(tester.takeException(), isNull);
      expect(find.bySemanticsLabel('Keys for action 1: Ctrl Shift Alt LS D-pad →'), findsOneWidget);
      expect(fadeOf(tester, 'KeyMenu').fades, isTrue);
      expect(tester.layers.whereType<ShaderMaskLayer>(), isNotEmpty, reason: 'the fade is painted');
    });

    testEdit('a long "was" beside a long combination takes at most half the field, and nothing overflows', (
      tester,
    ) async {
      await openWithKeys(tester, ini: '[KeyMenu]\nkey = VK_CONTROL VK_SHIFT VK_MENU XB_LEFT_THUMB XB_DPAD_RIGHT\n');

      await record(tester, keysButton('KeyMenu'), LogicalKeyboardKey.numpad7, ctrl: true, alt: true);

      expect(tester.takeException(), isNull);
      final was = find.text('was Ctrl Shift Alt LS D-pad →');
      expect(was, findsOneWidget);
      expect(tester.getSize(was).width, lessThanOrEqualTo((210 - 20) / 2));
      expect(fadeOf(tester, 'KeyMenu').fades, isTrue);
    });

    testEdit('a combination that fits shows whole, with no fade', (tester) async {
      await openWithKeys(tester, ini: '[KeyMenu]\nkey = NO_XB_LEFT_THUMB NO_XB_RIGHT_THUMB XB_DPAD_RIGHT\n');

      expect(tester.takeException(), isNull);
      expect(find.text('D-pad →'), findsOneWidget);
      expect(fadeOf(tester, 'KeyMenu').fades, isFalse);
      expect(tester.layers.whereType<ShaderMaskLayer>(), isEmpty);
    });

    testEdit('a key with no name in an .ini is refused inline and nothing is staged', (tester) async {
      await openWithKeys(tester);

      await tester.tap(keysButton('KeyCoat'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlay);
      await tester.pump();

      expect(find.text("That key can't be written to an .ini."), findsOneWidget);
      expect(saveEnabled(tester), isFalse);
    });

    testEdit('the no_ tokens of the old key stay in the new one', (tester) async {
      await openWithKeys(tester, ini: '[KeyCoat]\nkey = ctrl no_shift VK_UP\n');

      await record(tester, keysButton('KeyCoat'), LogicalKeyboardKey.digit4, ctrl: true);
      await pressSave(tester);

      expect(
        temp.read('Winter Maid', 'mod.ini'),
        '[KeyCoat]\n;zenith: key = ctrl no_shift VK_UP\nkey = ctrl no_shift 4\n',
      );
    });

    testEdit('Save writes the key with a marker, keeps every other line, and the label goes to the config', (
      tester,
    ) async {
      await openWithKeys(tester);

      await record(tester, keysButton('KeyCoat'), LogicalKeyboardKey.digit5, ctrl: true);
      await tester.enterText(find.widgetWithText(TextField, 'Hair'), 'Hairpin style');
      await tester.pump();
      await pressSave(tester);

      expect(
        temp.read('Winter Maid', 'mod.ini'),
        '[KeyCoat]\n;zenith: key = alt 1\nkey = ctrl 5\n\n[KeyHair]\nkey = ctrl 2\ncondition = \$a == 1\n',
      );
      expect(result?.keysWritten, isTrue);
      expect(temp.config.modKeyLabels, {
        'Winter Maid': {'keyhair': 'Hairpin style'},
      });
    });

    testEdit('a label equal to the default is not stored, and an emptied one removes the stored one', (tester) async {
      temp.createMod('Winter Maid');
      await tester.runAsync(
        () => temp.config.setModKeyLabels('Winter Maid', {'keycoat': 'Coat on / off', 'keyhair': 'Hairpin style'}),
      );
      temp.write('Winter Maid', 'mod.ini', keyIni);
      final keybinds = await keysOf(tester, 'Winter Maid');
      await openEdit(
        tester,
        mod('Winter Maid', keybinds: keybinds),
        overrides: [
          modKeysProvider.overrideWith(
            (ref) => {
              'Winter Maid': {'keycoat': 'Coat on / off', 'keyhair': 'Hairpin style'},
            },
          ),
        ],
      );

      await tester.enterText(find.widgetWithText(TextField, 'Coat on / off'), 'Coat');
      await tester.pump();
      await tester.enterText(find.widgetWithText(TextField, 'Hairpin style'), '');
      await tester.pump();
      await pressSave(tester);

      expect(temp.config.modKeyLabels, isEmpty);
      expect(result?.keysWritten, isFalse, reason: 'labels write no .ini');
      expect(temp.read('Winter Maid', 'mod.ini'), keyIni);
    });

    testEdit('a key set back to the author\'s own leaves no marker', (tester) async {
      temp.createMod('Winter Maid');
      temp.write('Winter Maid', 'mod.ini', '[KeyCoat]\n;zenith: key = alt 1\nkey = ctrl 5\n');
      final keybinds = await keysOf(tester, 'Winter Maid');
      await openEdit(tester, mod('Winter Maid', keybinds: keybinds), ioRounds: 40);

      expect(find.text('was Alt 1'), findsOneWidget, reason: 'the marker is read from the file');
      await record(tester, keysButton('KeyCoat'), LogicalKeyboardKey.digit1, alt: true);
      await pressSave(tester);

      expect(temp.read('Winter Maid', 'mod.ini'), '[KeyCoat]\nkey = alt 1\n');
    });

    testEdit('Remove stages unbinding the section, and Save comments it out', (tester) async {
      await openWithKeys(tester);

      await tester.tap(find.byTooltip('Remove action 2'));
      await tester.pump();
      expect(find.widgetWithText(TextField, 'Hair'), findsNothing);
      expect(saveEnabled(tester), isTrue);
      await pressSave(tester);

      expect(
        temp.read('Winter Maid', 'mod.ini'),
        '[KeyCoat]\nkey = alt 1\n\n;zenith: [KeyHair]\n;zenith: key = ctrl 2\n;zenith: condition = \$a == 1\n',
      );
    });

    testEdit('Restore the author\'s keys is staged, enabled only when something would change, and Cancel drops it', (
      tester,
    ) async {
      temp.createMod('Winter Maid');
      temp.write(
        'Winter Maid',
        'mod.ini',
        '[KeyCoat]\n;zenith: key = alt 1\nkey = ctrl 5\n\n;zenith: [KeyOld]\n;zenith: key = f4\n',
      );
      final keybinds = await keysOf(tester, 'Winter Maid');
      await openEdit(tester, mod('Winter Maid', keybinds: keybinds), ioRounds: 40);

      TextButton restore() => tester.widget<TextButton>(find.widgetWithText(TextButton, "Restore the author's keys"));
      expect(restore().onPressed, isNotNull, reason: 'a marker and a commented-out section');
      expect(find.widgetWithText(TextField, 'Old'), findsNothing);

      await tester.tap(find.widgetWithText(TextButton, "Restore the author's keys"));
      await tester.pump();

      expect(find.bySemanticsLabel('Keys for action 1: Alt 1'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Old'), findsOneWidget, reason: 'the commented-out section is a row again');
      expect(restore().onPressed, isNull, reason: 'nothing more to restore');
      expect(temp.read('Winter Maid', 'mod.ini'), contains('key = ctrl 5'), reason: 'nothing is written until Save');

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(temp.read('Winter Maid', 'mod.ini'), contains('key = ctrl 5'));
    });

    testEdit('Save after Restore writes the author\'s keys back and uncomments the section', (tester) async {
      temp.createMod('Winter Maid');
      temp.write(
        'Winter Maid',
        'mod.ini',
        '[KeyCoat]\n;zenith: key = alt 1\nkey = ctrl 5\n\n;zenith: [KeyOld]\n;zenith: key = f4\n',
      );
      final keybinds = await keysOf(tester, 'Winter Maid');
      await openEdit(tester, mod('Winter Maid', keybinds: keybinds), ioRounds: 40);

      await tester.tap(find.widgetWithText(TextButton, "Restore the author's keys"));
      await tester.pump();
      await pressSave(tester);

      expect(temp.read('Winter Maid', 'mod.ini'), '[KeyCoat]\nkey = alt 1\n\n[KeyOld]\nkey = f4\n');
    });

    testEdit('Restore is disabled for a mod nobody has changed', (tester) async {
      await openWithKeys(tester);

      expect(tester.widget<TextButton>(find.widgetWithText(TextButton, "Restore the author's keys")).onPressed, isNull);
    });

    testEdit('the footer names the file, and says "and other .ini files" for several', (tester) async {
      temp.createMod('Winter Maid');
      temp.write('Winter Maid', 'a.ini', '[KeyA]\nkey = 1\n');
      temp.write('Winter Maid', 'parts/b.ini', '[KeyB]\nkey = 2\n');
      final keybinds = await keysOf(tester, 'Winter Maid');
      await openEdit(tester, mod('Winter Maid', keybinds: keybinds), ioRounds: 40);

      await record(tester, keysButton('KeyA', file: 'a.ini'), LogicalKeyboardKey.digit5);
      expect(find.textContaining('Saving writes 1 changed key to a.ini.'), findsOneWidget);

      await record(tester, keysButton('KeyB', file: 'parts/b.ini'), LogicalKeyboardKey.digit6);
      expect(find.textContaining('Saving writes your key changes to a.ini and other .ini files.'), findsOneWidget);
    });

    testEdit('two keys changed in one file are counted as keys', (tester) async {
      await openWithKeys(tester);

      await record(tester, keysButton('KeyCoat'), LogicalKeyboardKey.digit5);
      await record(tester, keysButton('KeyHair'), LogicalKeyboardKey.digit6);

      expect(find.textContaining('Saving writes 2 changed keys to mod.ini.'), findsOneWidget);
    });

    testEdit('a file that has become something else since the dialog opened keeps the dialog open, and the others are still written', (
      tester,
    ) async {
      temp.createMod('Winter Maid');
      temp.write('Winter Maid', 'a.ini', '[KeyA]\nkey = 1\n');
      temp.write('Winter Maid', 'b.ini', '[KeyB]\nkey = 2\n');
      final keybinds = await keysOf(tester, 'Winter Maid');
      final container = await openEdit(tester, mod('Winter Maid', keybinds: keybinds), ioRounds: 40);

      await record(tester, keysButton('KeyA', file: 'a.ini'), LogicalKeyboardKey.digit5);
      await record(tester, keysButton('KeyB', file: 'b.ini'), LogicalKeyboardKey.digit6);
      await tester.enterText(find.widgetWithText(TextField, 'B'), 'Bow');
      await tester.pump();
      // Saved in another program as Latin-1 while the dialog was open.
      File(
        p.join(temp.modFolder('Winter Maid').path, 'b.ini'),
      ).writeAsBytesSync([...latin1.encode('[KeyB]\nkey = 2\n; caf'), 0xE9, 0x0A]);
      await pressSave(tester);

      expect(temp.read('Winter Maid', 'a.ini'), contains('key = 5'));
      final card = container.read(notificationsProvider).single;
      expect(card.title, "Some keys weren't saved");
      expect(card.body, contains('b.ini'));
      expect(closed, isFalse, reason: 'the edits are still staged, so the user can try again');
      expect(find.byType(EditModDialog), findsOneWidget);
      expect(saveEnabled(tester), isTrue);
      expect(temp.config.modKeyLabels, isEmpty, reason: 'labels are saved with a save that went through');
    });

    testEdit('a refused file is tried again on Save, and what was written before is not written twice', (tester) async {
      temp.createMod('Winter Maid');
      temp.write('Winter Maid', 'a.ini', '[KeyA]\nkey = 1\n\n;zenith: [KeyOld]\n;zenith: key = 4\n');
      temp.write('Winter Maid', 'b.ini', '[KeyB]\nkey = 2\n');
      final keybinds = await keysOf(tester, 'Winter Maid');
      final container = await openEdit(tester, mod('Winter Maid', keybinds: keybinds), ioRounds: 40);

      // Written twice, a.ini's edits would find KeyA gone and take its block, now the first one, for the old one.
      await tester.tap(find.widgetWithText(TextButton, "Restore the author's keys"));
      await tester.pump();
      await tester.tap(find.byTooltip('Remove action 1'));
      await tester.pump();
      await record(tester, keysButton('KeyB', file: 'b.ini'), LogicalKeyboardKey.digit6);
      await tester.enterText(find.widgetWithText(TextField, 'B'), 'Bow');
      await tester.pump();
      File(
        p.join(temp.modFolder('Winter Maid').path, 'b.ini'),
      ).writeAsBytesSync([...latin1.encode('[KeyB]\nkey = 2\n; caf'), 0xE9, 0x0A]);
      await pressSave(tester);
      expect(closed, isFalse);
      final aAfterFirst = temp.read('Winter Maid', 'a.ini');
      expect(aAfterFirst, ';zenith: [KeyA]\n;zenith: key = 1\n\n[KeyOld]\nkey = 4\n');

      // The card sits over the Save button until it is closed.
      container.read(notificationsProvider.notifier).clear();
      await tester.pumpAndSettle();
      // The file is UTF-8 again.
      File(p.join(temp.modFolder('Winter Maid').path, 'b.ini')).writeAsStringSync('[KeyB]\nkey = 2\n');
      await pressSave(tester);

      expect(closed, isTrue);
      expect(temp.read('Winter Maid', 'a.ini'), aAfterFirst);
      expect(temp.read('Winter Maid', 'b.ini'), '[KeyB]\n;zenith: key = 2\nkey = 6\n');
      expect(temp.config.modKeyLabels, {
        'Winter Maid': {'keyb': 'Bow'},
      });
      expect(result?.keysWritten, isTrue);
    });

    testEdit('Change keys opens with the keys in view', (tester) async {
      temp.createMod('Winter Maid');
      await openEdit(
        tester,
        mod('Winter Maid', description: List.generate(40, (i) => 'line $i').join('\n')),
        section: EditSection.keys,
        surfaceSize: const Size(1200, 700),
      );

      expect(tester.getTopLeft(find.text('In-game keys')).dy, lessThan(700));
    });

    testEdit('while the game runs, saved keys say F10 is needed; otherwise nothing is said', (tester) async {
      final container = await openWithKeys(
        tester,
        overrides: [isGameRunningProvider.overrideWithValue(() async => true)],
      );

      await record(tester, keysButton('KeyCoat'), LogicalKeyboardKey.digit5);
      await pressSave(tester);

      final note = container.read(notificationsProvider).single;
      expect(note.title, 'Winter Maid: keys saved');
      expect(note.keycap, 'F10');
    });

    testEdit('with the game closed, saved keys raise no card', (tester) async {
      final container = await openWithKeys(tester);

      await record(tester, keysButton('KeyCoat'), LogicalKeyboardKey.digit5);
      await pressSave(tester);

      expect(container.read(notificationsProvider), isEmpty);
    });
  });
}

/// Answers the picker with [paths] without opening a window.
class _FakePicker extends FilePickerPlatform {
  _FakePicker(this.paths);

  final List<String> paths;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => [for (final path in paths) _PickedFile(path)];
}

final class _PickedFile extends PlatformFile {
  _PickedFile(String path) : uri = Uri.file(path);

  @override
  final Uri uri;

  @override
  String get name => p.basename(uri.toFilePath());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
