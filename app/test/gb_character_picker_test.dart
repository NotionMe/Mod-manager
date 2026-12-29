import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/core/palette.dart';
import 'package:zenith/models/gamebanana/gamebanana.dart';
import 'package:zenith/screens/components/character_avatar.dart';
import 'package:zenith/screens/components/marketplace/gb_character_picker.dart';
import 'package:zenith/screens/components/marketplace/members_step.dart';
import 'package:zenith/screens/components/member_step_box.dart';
import 'package:zenith/screens/shell/keycap.dart';
import 'package:zenith/services/gamebanana/remote_mod_metadata.dart';
import 'package:zenith/utils/marketplace_providers.dart';
import 'package:zenith/utils/state_providers.dart';
import 'package:zenith/utils/zzz_characters.dart';

import 'support/fixtures.dart';
import 'support/localized_harness.dart';

/// The Browse page's character picker on its own: the chip's looks, and the popover's search, letters, own
/// characters, picks and placement, against the live Character Skins roster.
void main() {
  final roster = parseBareList(loadGbFixture('categories_30305'), GbCategoryNode.fromJson);
  // By the Library's names, which is what the picker shows and sorts by.
  final sorted = [
    for (final node in roster) characterById(RemoteModMetadata.characterIdForCategory(node.name)!)!.fullName,
  ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  GbCategoryNode node(String name) => roster.firstWhere((n) => n.name == name);
  MarketplaceQuery picked(String name, {int? id}) =>
      const MarketplaceQuery().withCharacter(MarketplaceCharacter(id ?? node(name).idRow, name));

  Future<ValueNotifier<MarketplaceQuery>> pumpPicker(
    WidgetTester tester, {
    MarketplaceQuery initial = const MarketplaceQuery(),
    Map<String, LibraryGroupCounts> counts = const {},
    Size size = const Size(1200, 800),
    List<GbCategoryNode> Function(int id)? children,
    ScrollController? page,
  }) async {
    final query = ValueNotifier(initial);
    addTearDown(query.dispose);
    final picker = Padding(
      padding: const EdgeInsets.fromLTRB(32, 20, 32, 0),
      child: Align(
        alignment: Alignment.topLeft,
        child: ValueListenableBuilder(
          valueListenable: query,
          builder: (context, q, _) => GbCharacterPicker(
            query: q,
            onChanged: (next) {
              query.value = next;
              // As Browse does: a new query is read from the top.
              if (page != null && page.hasClients) page.jumpTo(0);
            },
          ),
        ),
      ),
    );
    await pumpLocalized(
      tester,
      page == null
          ? picker
          : SingleChildScrollView(
              controller: page,
              child: Column(children: [const SizedBox(height: 200), picker, const SizedBox(height: 2000)]),
            ),
      overrides: [
        categoryChildrenProvider.overrideWith(
          (ref, id) async => children?.call(id) ?? (id == kCharacterSkinsCategoryId ? roster : <GbCategoryNode>[]),
        ),
        libraryGroupCountsProvider.overrideWithValue(counts),
      ],
      surfaceSize: size,
    );
    expectBuilt(GbCharacterPicker);
    return query;
  }

  Finder popover() => find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Pick a character');

  Finder tile(String name) => find.descendant(of: popover(), matching: find.text(name));

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.byType(GbCharacterPicker));
    await tester.pumpAndSettle();
    expect(popover(), findsOneWidget);
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.descendant(of: popover(), matching: find.byType(TextField)), text);
    await tester.pumpAndSettle();
  }

  group('the chip', () {
    testWidgets('reads "Any character" on a person disc, with no ×', (tester) async {
      await pumpPicker(tester);
      expect(tester.getSize(find.byType(GbCharacterPicker)), const Size(200, 30));
      expect(find.text('Any character'), findsOneWidget);
      final face = find.ancestor(of: find.byIcon(Icons.person_outline_rounded), matching: find.byType(Container));
      expect(tester.getSize(face.first), const Size(22, 22));
      expect(find.byIcon(Icons.close_rounded), findsNothing);
      expect(find.byIcon(Icons.expand_more_rounded), findsOneWidget);
    });

    testWidgets('a picked agent shows their portrait, their name and an ×, painted as selected', (tester) async {
      await pumpPicker(tester, initial: picked('Ellen Joe'));
      expect(find.text('Ellen Joe'), findsOneWidget);
      final portrait = tester.widget<Image>(find.byType(Image));
      expect((portrait.image as AssetImage).assetName, CharacterAvatar.assetPathFor('ellen'));
      expect(tester.getSize(find.byType(Image)), const Size(22, 22));
      final clear = find.ancestor(of: find.byIcon(Icons.close_rounded), matching: find.byType(Container)).first;
      expect(tester.getSize(clear), const Size(22, 22));
      expect(tester.getRect(clear).right, moreOrLessEquals(tester.getRect(find.byType(GbCharacterPicker)).right - 4));

      final chip = tester.widget<Container>(
        find.descendant(of: find.byType(GbCharacterPicker), matching: find.byType(Container)).first,
      );
      final fill = (chip.decoration! as BoxDecoration).color;
      expect(fill, ZenithPalette.dark(AccentChoice.violet).selected.background);
    });

    testWidgets("a picked agent reads the Library's name, GameBanana's staying on the query", (tester) async {
      final query = await pumpPicker(tester, initial: picked('Luciana de Montefio'));
      expect(find.text('Lucy'), findsOneWidget);
      expect(find.text('Luciana de Montefio'), findsNothing);
      expect(query.value.categoryId, 30344);
    });

    testWidgets('a picked category with no roster agent shows its initials on a neutral disc', (tester) async {
      await pumpPicker(tester, initial: picked('Nobody Known', id: 1));
      expect(find.text('Nobody Known'), findsOneWidget);
      expect(find.text('NK'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      final disc = find.ancestor(of: find.text('NK'), matching: find.byType(Container)).first;
      expect(tester.getSize(disc), const Size(22, 22));
      final palette = ZenithPalette.dark(AccentChoice.violet);
      expect(
        (tester.widget<Container>(disc).decoration! as BoxDecoration).color,
        palette.element(ElementTone.neutral).background,
      );
    });

    testWidgets('the × clears the character and leaves Character on, without opening the popover', (tester) async {
      final query = await pumpPicker(tester, initial: picked('Ellen Joe'));
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(query.value.character, isNull);
      expect(query.value.typeId, kCharacterSkinsCategoryId);
      expect(popover(), findsNothing);
      expect(find.text('Any character'), findsOneWidget);
    });
  });

  group('the popover', () {
    testWidgets('opens under the chip at 720×440, with the search focused and every agent A to Z', (tester) async {
      await pumpPicker(tester);
      await open(tester);

      final chip = tester.getRect(find.byType(GbCharacterPicker));
      final panel = tester.getRect(popover());
      expect(panel.size, const Size(720, 440));
      expect(panel.left, chip.left);
      expect(panel.top, chip.bottom + 6);

      final field = tester.widget<EditableText>(find.descendant(of: popover(), matching: find.byType(EditableText)));
      expect(field.focusNode.hasFocus, isTrue);
      expect(find.text('Type a name'), findsOneWidget);
      expect(find.textContaining('picks the first', findRichText: true), findsOneWidget);
      expect(find.text('Enter'), findsOneWidget);
      expect(find.text('Every agent, A to Z'), findsOneWidget);
      expect(find.text('Your characters'), findsNothing, reason: 'the library has no mods');

      // The first tile, painted: a 60px face, and eight to a row at this width.
      final first = tester.getRect(tile(sorted[0]));
      final eighth = tester.getRect(tile(sorted[7]));
      final ninth = tester.getRect(tile(sorted[8]));
      expect(eighth.top, first.top);
      expect(ninth.top, greaterThan(first.top));
      final face = find.descendant(
        of: find.ancestor(of: tile(sorted[0]), matching: find.byType(Column)).first,
        matching: find.byType(ClipRRect),
      );
      expect(tester.getSize(face), const Size(60, 60));
    });

    testWidgets('typing filters by any part of a name, and Enter picks the first', (tester) async {
      final query = await pumpPicker(tester);
      await open(tester);
      await type(tester, 'ell');

      final matches = sorted.where((n) => n.toLowerCase().contains('ell')).toList();
      expect(matches.length, greaterThan(1));
      expect(find.text('${matches.length} found'), findsOneWidget);
      for (final name in matches) {
        expect(tile(name), findsOneWidget);
      }
      expect(tile('Anby Demara'), findsNothing);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(query.value.character?.name, matches.first);
      expect(query.value.typeId, kCharacterSkinsCategoryId);
      expect(popover(), findsNothing);
    });

    testWidgets("an agent goes by the Library's name, in the grid and on the rail, and is asked for by category id", (
      tester,
    ) async {
      final query = await pumpPicker(tester);
      await open(tester);
      for (final (shown, upstream) in const [
        ('Lucy', 'Luciana de Montefio'),
        ('Nekomata', 'Nekomiya Mana'),
        ('Tsukishiro Yanagi', 'Yanagi Tsukishiro'),
        ('Ukinami Yuzuha', 'Yuzuha Ukinami'),
      ]) {
        expect(tile(shown), findsOneWidget, reason: shown);
        expect(tile(upstream), findsNothing, reason: upstream);
      }

      await tester.tap(find.text('U'));
      await tester.pumpAndSettle();
      expect(find.text('Starting with U'), findsOneWidget);
      await tester.tap(tile('Ukinami Yuzuha'));
      await tester.pumpAndSettle();
      expect(query.value.categoryId, node('Yuzuha Ukinami').idRow);
      expect(find.text('Ukinami Yuzuha'), findsOneWidget, reason: 'the chip');
    });

    testWidgets('an unknown category keeps its own name', (tester) async {
      await pumpPicker(
        tester,
        children: (id) => id == kCharacterSkinsCategoryId ? const [GbCategoryNode(idRow: 1, name: 'Nobody Known')] : [],
      );
      await open(tester);
      expect(tile('Nobody Known'), findsOneWidget);
    });

    testWidgets("the search finds an agent by the Library's name, GameBanana's and an alias", (tester) async {
      await pumpPicker(tester);
      await open(tester);
      for (final (text, found) in const [
        ('lucy', 'Lucy'),
        ('montefio', 'Lucy'),
        ('ukinami yuz', 'Ukinami Yuzuha'),
        ('yuzuha uki', 'Ukinami Yuzuha'),
        ('soldier 0 anby', 'Soldier 0 - Anby Demara'),
        ('sanby', 'Soldier 0 - Anby Demara'),
      ]) {
        await type(tester, text);
        expect(find.text('1 found'), findsOneWidget, reason: text);
        expect(tile(found), findsOneWidget, reason: text);
      }
    });

    testWidgets('Tab goes from the search to the tiles, then to the rail', (tester) async {
      await pumpPicker(tester);
      await open(tester);
      Rect focused() => FocusManager.instance.primaryFocus!.rect;

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(focused().contains(tester.getCenter(tile(sorted[0]))), isTrue);

      for (var i = 1; i < sorted.length; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      }
      await tester.pumpAndSettle();
      expect(focused().contains(tester.getCenter(tile(sorted.last))), isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(focused().contains(tester.getCenter(find.text('A'))), isTrue);
    });

    testWidgets('says so when nothing matches', (tester) async {
      await pumpPicker(tester);
      await open(tester);
      await type(tester, 'zzzz');
      expect(find.text('0 found'), findsOneWidget);
      expect(find.text('No agent matches “zzzz”.'), findsOneWidget);
    });

    testWidgets('a letter filters to names starting with it, and a second press lifts it', (tester) async {
      await pumpPicker(tester);
      await open(tester);
      await type(tester, 'ell');

      await tester.tap(find.text('Z'));
      await tester.pumpAndSettle();
      expect(find.text('Starting with Z'), findsOneWidget);
      final zs = sorted.where((n) => n.startsWith('Z')).toList();
      for (final name in zs) {
        expect(tile(name), findsOneWidget);
      }
      expect(tile('Ellen Joe'), findsNothing);
      final field = tester.widget<TextField>(find.descendant(of: popover(), matching: find.byType(TextField)));
      expect(field.controller!.text, isEmpty, reason: 'a letter clears the typed name');

      await tester.tap(find.text('Z'));
      await tester.pumpAndSettle();
      expect(find.text('Every agent, A to Z'), findsOneWidget);

      await tester.tap(find.text('Z'));
      await tester.pumpAndSettle();
      await type(tester, 'a');
      expect(find.text('Starting with Z'), findsNothing, reason: 'typing clears the letter');
    });

    testWidgets('a letter no name starts with is inert', (tester) async {
      expect(sorted.where((n) => n.startsWith('F')), isEmpty);
      await pumpPicker(tester);
      await open(tester);
      await tester.tap(find.text('F'));
      await tester.pumpAndSettle();
      expect(find.text('Every agent, A to Z'), findsOneWidget);
      expect(find.text('Starting with F'), findsNothing);
    });

    testWidgets('"Your characters" lists only the agents with mods, and hides while filtering', (tester) async {
      final ellen = RemoteModMetadata.characterIdForCategory('Ellen Joe')!;
      final miyabi = RemoteModMetadata.characterIdForCategory('Hoshimi Miyabi')!;
      await pumpPicker(
        tester,
        counts: {
          ellen: const LibraryGroupCounts(mods: 2),
          miyabi: const LibraryGroupCounts(mods: 1),
          'cat_ui': const LibraryGroupCounts(mods: 4),
        },
      );
      await open(tester);

      final heading = tester.getRect(find.text('Your characters'));
      final every = tester.getRect(find.text('Every agent, A to Z'));
      expect(heading.top, lessThan(every.top));
      // Above the A to Z grid, and in it.
      expect(tile('Ellen Joe'), findsNWidgets(2));
      expect(tile('Hoshimi Miyabi'), findsNWidgets(2));
      expect(tile('Anby Demara'), findsOneWidget);
      final yours = tester.getRect(tile('Ellen Joe').first);
      expect(yours.top, lessThan(every.top));

      await type(tester, 'a');
      expect(find.text('Your characters'), findsNothing);

      await type(tester, '');
      await tester.tap(find.text('E'));
      await tester.pumpAndSettle();
      expect(find.text('Your characters'), findsNothing);
    });

    testWidgets('pressing the picked tile clears the pick; another picks it', (tester) async {
      final query = await pumpPicker(tester, initial: picked('Ellen Joe'));
      await open(tester);
      await tester.tap(tile('Ellen Joe'));
      await tester.pumpAndSettle();
      expect(query.value.character, isNull);
      expect(query.value.typeId, kCharacterSkinsCategoryId, reason: 'Character stays on');
      expect(popover(), findsNothing);

      await open(tester);
      await tester.tap(tile('Anby Demara'));
      await tester.pumpAndSettle();
      expect(query.value.character?.name, 'Anby Demara');
      expect(query.value.character?.id, node('Anby Demara').idRow);
    });

    testWidgets('closes on Esc, on a click outside, and on the chip', (tester) async {
      await pumpPicker(tester);
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(popover(), findsNothing);

      await open(tester);
      await tester.tapAt(const Offset(1100, 700));
      await tester.pumpAndSettle();
      expect(popover(), findsNothing);

      await open(tester);
      await tester.tap(find.text('Any character'));
      await tester.pumpAndSettle();
      expect(popover(), findsNothing);
    });

    testWidgets('fits a narrow, short window, the whole rail included', (tester) async {
      // The window's least height.
      const size = Size(560, 500);
      await pumpPicker(tester, size: size);
      await open(tester);
      expect(tester.takeException(), isNull);

      final chip = tester.getRect(find.byType(GbCharacterPicker));
      final panel = tester.getRect(popover());
      expect(panel.left, chip.left);
      expect(panel.right, lessThanOrEqualTo(size.width - 32));
      expect(panel.width, size.width - 32 - chip.left);
      expect(panel.bottom, lessThanOrEqualTo(size.height));
      expect(panel.top, chip.bottom + 6);
      expect(tester.getRect(find.text('Z')).bottom, lessThanOrEqualTo(panel.bottom));
      expect(tester.getRect(find.text('A')).top, greaterThan(panel.top));

      // Fewer columns, none narrower than 76px.
      final first = tester.getRect(tile(sorted[0]));
      final rowMates = sorted.takeWhile((n) => tester.getRect(tile(n)).top == first.top).length;
      expect(rowMates, lessThan(8));
      expect(rowMates, greaterThan(1));
      final cell = find.ancestor(of: tile(sorted[0]), matching: find.byType(SizedBox)).first;
      expect(tester.getSize(cell).width, greaterThanOrEqualTo(76));
    });
  });

  group('an agent with members', () {
    Finder step() => find.byType(MembersStep);
    Finder option(String label) => find.descendant(of: step(), matching: find.text(label));
    Finder onChip(String text) => find.descendant(
      of: find.byType(GbCharacterPicker),
      matching: find.byWidgetPredicate((w) => w is Text && w.data == text && w.maxLines == 1),
    );
    bool stepHasFocus() =>
        FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<MembersStep>() != null;

    Future<ValueNotifier<MarketplaceQuery>> pickSunbringer(WidgetTester tester) async {
      final query = await pumpPicker(tester, children: capturedCategoryChildren);
      await open(tester);
      await type(tester, 'sunbr');
      await tester.tap(tile('Sunbringer'));
      await tester.pumpAndSettle();
      return query;
    }

    testWidgets('clicking Sunbringer picks it and offers Everything, All three and each of them', (tester) async {
      final query = await pickSunbringer(tester);
      expect(query.value.character, const MarketplaceCharacter(52084, 'Sunbringer'));
      expect(query.value.typeId, kCharacterSkinsCategoryId);
      expect(query.value.member, isNull, reason: 'Everything is set at once');
      expect(popover(), findsOneWidget, reason: 'the picker stays open on the step');

      expect(find.text('Show Sunbringer mods for'), findsOneWidget);
      const labels = ['Everything', 'All three', 'Eldreda', 'Lindverne', 'Dracaene'];
      // In reading order, whether or not the row wraps.
      final places = [for (final label in labels) tester.getTopLeft(option(label))];
      for (var i = 1; i < places.length; i++) {
        final (before, after) = (places[i - 1], places[i]);
        expect(after.dy > before.dy || (after.dy == before.dy && after.dx > before.dx), isTrue, reason: labels[i]);
      }
      expect(stepHasFocus(), isTrue);
      expect(find.textContaining('move', findRichText: true), findsOneWidget);
      expect(find.textContaining('picks the first', findRichText: true), findsNothing);
      final group = find.descendant(of: step(), matching: find.byIcon(Icons.group_rounded));
      expect(group, findsOneWidget, reason: "the whole agent's option carries the group mark");
    });

    testWidgets('picking Eldreda closes the picker and the pill reads Sunbringer · Eldreda', (tester) async {
      final query = await pickSunbringer(tester);
      await tester.tap(option('Eldreda'));
      await tester.pumpAndSettle();
      expect(popover(), findsNothing);
      expect(query.value.character?.id, 52084);
      expect(query.value.member, const MarketplaceMember(52085, 'Eldreda'));
      expect(onChip('Sunbringer · Eldreda'), findsOneWidget);

      // Reopened, the step shows again with the field focused, and the whole agent is one more pick.
      await open(tester);
      expect(step(), findsOneWidget);
      expect(stepHasFocus(), isFalse);
      await tester.tap(option('All three'));
      await tester.pumpAndSettle();
      expect(query.value.member, const MarketplaceMember(null, ''));
      expect(query.value.wholeAgentOnly, isTrue);
      expect(onChip('Sunbringer · all three'), findsOneWidget);
    });

    testWidgets('the page going back to the top on the pick moves the popover with the chip', (tester) async {
      final page = ScrollController();
      addTearDown(page.dispose);
      final query = await pumpPicker(
        tester,
        children: capturedCategoryChildren,
        page: page,
        size: const Size(1200, 1000),
      );
      page.jumpTo(150);
      await tester.pump();
      await open(tester);
      await type(tester, 'sunbr');
      await tester.tap(tile('Sunbringer'));
      await tester.pumpAndSettle();

      expect(page.offset, 0);
      expect(query.value.character?.id, 52084);
      expect(popover(), findsOneWidget);
      final chip = tester.getRect(find.byType(GbCharacterPicker));
      expect(tester.getRect(popover()).top, chip.bottom + 6);
      expect(tester.getSize(popover()).height, 536, reason: 'the step adds its height');

      // A scroll of the user's own still closes it.
      page.jumpTo(100);
      await tester.pumpAndSettle();
      expect(popover(), findsNothing);
    });

    testWidgets('clicking away keeps Everything', (tester) async {
      final query = await pickSunbringer(tester);
      await tester.tapAt(const Offset(1100, 760));
      await tester.pumpAndSettle();
      expect(popover(), findsNothing);
      expect(query.value.character?.id, 52084);
      expect(query.value.member, isNull);
      expect(onChip('Sunbringer'), findsOneWidget);
    });

    testWidgets('arrow keys move and Enter picks', (tester) async {
      final query = await pickSunbringer(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(popover(), findsOneWidget, reason: 'moving picks nothing yet');
      expect(query.value.member, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(popover(), findsNothing);
      expect(query.value.member, const MarketplaceMember(52085, 'Eldreda'));
    });

    testWidgets('← from Everything wraps round to the last option', (tester) async {
      final query = await pickSunbringer(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(popover(), findsNothing);
      expect(query.value.member?.label, 'Dracaene');
    });

    testWidgets('Enter in the search on Sunbringer picks it with Everything and opens the step', (tester) async {
      final query = await pumpPicker(tester, children: capturedCategoryChildren);
      await open(tester);
      await type(tester, 'sunbr');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(query.value.character, const MarketplaceCharacter(52084, 'Sunbringer'));
      expect(query.value.member, isNull, reason: 'Everything is set at once');
      expect(popover(), findsOneWidget, reason: 'the picker stays open on the step');
      expect(step(), findsOneWidget);
      expect(stepHasFocus(), isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(query.value.member, const MarketplaceMember(52085, 'Eldreda'));
    });

    testWidgets('the search drops its accent border while the step has the keyboard', (tester) async {
      final palette = ZenithPalette.dark(AccentChoice.violet);
      Color fieldBorder() {
        final field = tester.widget<TextField>(find.descendant(of: popover(), matching: find.byType(TextField)));
        return field.decoration!.enabledBorder!.borderSide.color;
      }

      await pickSunbringer(tester);
      expect(stepHasFocus(), isTrue);
      expect(fieldBorder(), palette.fieldBorder);

      await tester.tap(find.descendant(of: popover(), matching: find.byType(TextField)));
      await tester.pumpAndSettle();
      expect(stepHasFocus(), isFalse);
      expect(fieldBorder(), palette.accent);
    });

    testWidgets("the step is the board-sized box, not the install picker's compact one", (tester) async {
      await pickSunbringer(tester);
      final box = tester.widget<MemberStepBox<MarketplaceMember?>>(find.byType(MemberStepBox<MarketplaceMember?>));
      expect(box.compact, isFalse);
    });

    testWidgets("the step's box is the board's ground, its border the accent mixed into the board's line", (tester) async {
      await pickSunbringer(tester);
      BoxDecoration box() => tester
          .widget<Container>(find.descendant(of: step(), matching: find.byType(Container)).first)
          .decoration! as BoxDecoration;
      final accent = ZenithPalette.dark(AccentChoice.violet).accent;
      expect(box().color, const Color(0xFF111316));
      expect((box().border! as Border).top.color, accent, reason: 'focused');

      await tester.tap(find.descendant(of: popover(), matching: find.byType(TextField)));
      await tester.pumpAndSettle();
      expect((box().border! as Border).top.color, Color.lerp(const Color(0xFF26292F), accent, 0.3));
    });

    testWidgets('with a member picked the chip sizes to its words, from 200 to 300px', (tester) async {
      // A short label, since the test font draws every letter a full square wide.
      const short = MarketplaceMember(52085, 'Ed');
      await pumpPicker(tester, initial: picked('Sunbringer').withMember(short));
      expect(onChip('Sunbringer · Ed'), findsOneWidget);
      final width = tester.getSize(find.byType(GbCharacterPicker)).width;
      expect(width, greaterThan(200));
      expect(width, lessThan(300));
    });

    testWidgets('a member label too short for 200px keeps the chip at 200px', (tester) async {
      await pumpPicker(tester, initial: picked('S', id: 52084).withMember(const MarketplaceMember(52085, 'E')));
      expect(onChip('S · E'), findsOneWidget);
      expect(tester.getSize(find.byType(GbCharacterPicker)).width, 200);
    });

    testWidgets("the step's hint sets its keys and words 6px apart, and Enter 4px further", (tester) async {
      await pickSunbringer(tester);
      Rect key(String label) => tester.getRect(
        find.descendant(of: step(), matching: find.byWidgetPredicate((w) => w is Keycap && w.label == label)),
      );
      Rect word(String text) => tester.getRect(find.descendant(of: step(), matching: find.text(text)));
      expect(key('→').left - key('←').right, 6);
      expect(word('move').left - key('→').right, 6);
      expect(key('Enter').left - word('move').right, 10);
      expect(word('picks').left - key('Enter').right, 6);
    });

    testWidgets('a member label too long for 300px stops the chip at 300px', (tester) async {
      const long = MarketplaceMember(52085, 'Eldreda of the very long and winding member name');
      await pumpPicker(tester, initial: picked('Sunbringer').withMember(long));
      expect(tester.getSize(find.byType(GbCharacterPicker)).width, 300);
    });

    testWidgets('an agent without member categories picks at once', (tester) async {
      final query = await pumpPicker(
        tester,
        children: (id) => id == kCharacterSkinsCategoryId ? roster : const <GbCategoryNode>[],
      );
      await open(tester);
      await type(tester, 'sunbr');
      await tester.tap(tile('Sunbringer'));
      await tester.pumpAndSettle();
      expect(popover(), findsNothing);
      expect(query.value.character?.id, 52084);
      expect(query.value.member, isNull);

      // So does an agent without members.
      await open(tester);
      expect(step(), findsNothing, reason: 'no member categories, no step');
      await tester.tap(tile('Ellen Joe'));
      await tester.pumpAndSettle();
      expect(popover(), findsNothing);
      expect(query.value.character?.name, 'Ellen Joe');
    });

    testWidgets("a five-member agent's step lists Everything, the whole agent and five more", (tester) async {
      const names = ['Aria', 'Brielle', 'Coda', 'Dulcie', 'Ember'];
      final quintet = CharacterData(
        id: 'starling_quintet',
        briefName: 'Starling Quintet',
        attribute: AgentAttribute.ether,
        members: [for (final name in names) CharacterMember(id: name.toLowerCase(), name: name)],
      );
      CharacterSkinsTree tree({Set<String> without = const {}}) => CharacterSkinsTree(
        agents: const [GbCategoryNode(idRow: 900, name: 'Starling Quintet')],
        membersOf: {
          900: [
            for (var i = 0; i < names.length; i++)
              if (!without.contains(names[i])) GbCategoryNode(idRow: 901 + i, name: '${names[i]} Starling Quintet'),
          ],
        },
      );
      MarketplaceMember? picked;
      Future<void> pumpStep(CharacterSkinsTree tree) => pumpLocalized(
        tester,
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 720,
            child: MembersStep(
              agent: quintet,
              tree: tree,
              character: const MarketplaceCharacter(900, 'Starling Quintet'),
              member: null,
              onPick: (member) => picked = member,
            ),
          ),
        ),
      );

      await pumpStep(tree());
      expectBuilt(MembersStep);
      expect(find.text('Show Starling Quintet mods for'), findsOneWidget);
      for (final label in ['Everything', 'All five', ...names]) {
        expect(option(label), findsOneWidget, reason: label);
      }
      await tester.tap(option('Coda'));
      expect(picked, const MarketplaceMember(903, 'Coda'));

      await pumpStep(tree(without: {'Dulcie'}));
      expect(option('Dulcie'), findsNothing, reason: 'a member GameBanana has no category for is left out');
      expect(option('Ember'), findsOneWidget);
    });
  });
}
