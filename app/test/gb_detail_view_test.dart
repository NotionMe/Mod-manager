import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/core/palette.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/gamebanana/gamebanana.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/screens/components/character_pick.dart';
import 'package:zenith/screens/components/marketplace/gb_detail_view.dart';
import 'package:zenith/screens/components/page_crumbs.dart';
import 'package:zenith/screens/components/picture_view.dart';
import 'package:zenith/screens/components/zenith_controls.dart';
import 'package:zenith/screens/components/zenith_switch.dart';
import 'package:zenith/screens/dialogs/install_archive_flow.dart';
import 'package:zenith/screens/dialogs/mod_update_dialog.dart';
import 'package:zenith/services/download/download_handle.dart';
import 'package:zenith/services/download/download_job.dart';
import 'package:zenith/services/download/download_queue.dart';
import 'package:zenith/services/download/download_request.dart';
import 'package:zenith/services/gamebanana/content_filter.dart';
import 'package:zenith/services/installed_mods_index.dart';
import 'package:zenith/services/update_check.dart';
import 'package:zenith/utils/marketplace_providers.dart';
import 'package:zenith/utils/state_providers.dart';
import 'package:zenith/utils/zzz_characters.dart';
import 'package:path/path.dart' as p;

import 'support/all_mods_harness.dart' show loadTableFonts;
import 'support/fixtures.dart';
import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/origin_shorthand.dart';
import 'support/recording_queue.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// A mod's page in Browse: the crumbs, the gallery, the author's update posts, and the panel that decides what an
/// install carries, the character, the files and whether the new mods are turned on.
void main() {
  GbImage image(String name) => GbImage.fromJson({
    '_sBaseUrl': 'https://images.gamebanana.com/img/ss/mods',
    '_sFile': '$name.jpg',
    '_sFile100': '100-_$name.jpg',
    '_sFile220': '220-_$name.jpg',
    '_sFile800': '800-_$name.jpg',
  })!;

  const ellen = GbCategoryRef(idRow: 30306, name: 'Ellen Joe');
  const skins = GbCategoryRef(idRow: 30305, name: 'Character Skins');
  const threeFiles = [
    GbFile(idRow: 11, file: 'first.zip'),
    GbFile(idRow: 12, file: 'second.zip'),
    GbFile(idRow: 13, file: 'third.zip'),
  ];

  GbMod mod({
    int imageCount = 4,
    List<GbFile> files = threeFiles,
    GbCategoryRef? category = ellen,
    GbCategoryRef? superCategory = skins,
    String? text = '<p>Some description</p>',
    List<String> tags = const [],
    GbVisibility visibility = GbVisibility.show,
  }) => GbMod(
    idRow: 700727,
    name: 'A Mod',
    text: text,
    visibility: visibility,
    category: category,
    superCategory: superCategory,
    files: files,
    tags: tags,
    images: [for (var i = 0; i < imageCount; i++) image('img$i')],
  );

  /// Every queue press, as the files, the character, the intent and the member.
  late List<(List<int>, String?, DownloadIntent, String?)> queued;

  setUp(() => queued = []);

  Future<ProviderContainer> pumpDetail(
    WidgetTester tester, {
    GbMod? profile,
    GbMod Function()? readProfile,
    Size surfaceSize = const Size(1400, 1400),
    InstalledModsIndex installed = InstalledModsIndex.empty,
    Future<List<GbUpdate>> Function()? updates,
    CharacterPicker? pickCharacter,
    TurnOnAfterInstallWriter? turnOnWriter,
    VoidCallback? onBack,
    ContentFilterMode filter = ContentFilterMode.show,
    List<Override> extra = const [],
    Future<void> Function(ProviderContainer container)? beforeMount,
  }) async {
    final container = testContainer(overrides: [
      modProfileProvider(700727).overrideWith((ref) async => readProfile?.call() ?? profile ?? mod()),
      modUpdatesProvider(700727).overrideWith((ref) => (updates ?? () async => const <GbUpdate>[])()),
      contentFilterProvider.overrideWith((ref) => filter),
      // Overridden rather than left to load: unoverridden it reaches for `ApiService`, which resolves to an error
      // silently, and every "no badge" assertion would then pass for the wrong reason.
      installedModsIndexProvider.overrideWith((ref) async => installed),
      ...extra,
    ]);
    addTearDown(container.dispose);
    await beforeMount?.call(container);
    await pumpLocalized(
      tester,
      GbDetailView(
        modId: 700727,
        onBack: onBack ?? () {},
        onQueue: (mod, files, {required characterId, required characterMember, required intent}) =>
            queued.add(([for (final f in files) f.idRow], characterId, intent, characterMember)),
        onOpenInBrowser: (_) {},
        pickCharacter: pickCharacter ?? (context, {required currentId, currentMember}) async => null,
        turnOnWriter: turnOnWriter ?? (_) async {},
      ),
      container: container,
      surfaceSize: surfaceSize,
    );
    expectBuilt(GbDetailView);
    return container;
  }

  /// The url the large picture is showing: the only 800px request on screen.
  String heroUrl(WidgetTester tester) {
    for (final img in tester.widgetList<Image>(find.byType(Image))) {
      final provider = img.image;
      if (provider is ResizeImage && provider.width == 800) {
        return (provider.imageProvider as NetworkImage).url;
      }
    }
    fail('no 800px hero image found');
  }

  /// An icon inside the large picture, which keeps the crumbs' own back chevron out of it.
  Finder inHero(IconData icon) =>
      find.descendant(of: find.byKey(const ValueKey('gallery_hero')), matching: find.byIcon(icon));

  Finder crumb(String label) => find.descendant(of: find.byType(PageCrumbs), matching: find.text(label));

  group('the crumbs', () {
    testWidgets('read Browse / the category / the mod, and Browse goes back', (tester) async {
      var wentBack = 0;
      await pumpDetail(tester, onBack: () => wentBack++);
      expect(crumb('Browse'), findsOneWidget);
      expect(crumb('Ellen Joe'), findsOneWidget);
      expect(crumb('A Mod'), findsOneWidget);
      expect(find.descendant(of: find.byType(PageCrumbs), matching: find.text('Open on GameBanana')), findsOneWidget);

      await tester.tap(crumb('Browse'));
      expect(wentBack, 1);
      await tester.tap(find.byTooltip('Back'));
      expect(wentBack, 2);
    });

    testWidgets('the character crumb filters the grid by it and goes back', (tester) async {
      var wentBack = false;
      final container = await pumpDetail(tester, onBack: () => wentBack = true);

      await tester.tap(crumb('Ellen Joe'));
      await tester.pumpAndSettle();

      final query = container.read(marketplaceQueryProvider);
      expect(query.character, const MarketplaceCharacter(30306, 'Ellen Joe'), reason: 'a Character Skins child');
      expect(query.typeId, 30305, reason: 'which turns Character on');
      expect(wentBack, isTrue);
    });

    testWidgets("a known agent goes by the Library's name, on the crumb and the tag, and is filtered by category id", (
      tester,
    ) async {
      final container = await pumpDetail(
        tester,
        profile: mod(category: const GbCategoryRef(idRow: 30344, name: 'Luciana de Montefio')),
      );
      expect(find.text('Luciana de Montefio'), findsNothing);
      expect(find.widgetWithText(ZenithBadge, 'Lucy'), findsOneWidget);

      await tester.tap(crumb('Lucy'));
      await tester.pumpAndSettle();
      final query = container.read(marketplaceQueryProvider);
      expect(query.categoryId, 30344);
      expect(query.character?.shownName, 'Lucy');
    });

    testWidgets('a root category sets the type chip', (tester) async {
      final container = await pumpDetail(
        tester,
        profile: mod(category: const GbCategoryRef(idRow: 30702, name: 'Bangboo Skins'), superCategory: null),
      );
      await tester.tap(crumb('Bangboo Skins'));
      await tester.pumpAndSettle();
      expect(container.read(marketplaceQueryProvider).typeId, 30702);
      expect(container.read(marketplaceQueryProvider).character, isNull);
    });

    testWidgets('is plain text when the record carries no id', (tester) async {
      var wentBack = false;
      final container = await pumpDetail(
        tester,
        profile: mod(category: const GbCategoryRef(name: 'Unknown Category'), superCategory: null),
        onBack: () => wentBack = true,
      );
      expect(find.descendant(of: find.byType(PageCrumbs), matching: find.byType(ZenithLink)), findsOneWidget,
          reason: 'Browse is the only link');
      await tester.tap(crumb('Unknown Category'));
      await tester.pumpAndSettle();
      expect(wentBack, isFalse);
      expect(container.read(marketplaceQueryProvider).categoryId, isNull);
    });

    test('a captured profile carries _aSuperCategory for a skin, and none for a mod filed under a root', () {
      final skin = GbMod.fromJson(parseObject(loadGbFixture('mod_profile_rated')))!;
      expect(skin.category?.name, 'Ellen Joe');
      expect(skin.superCategory?.idRow, kCharacterSkinsCategoryId);

      final misc = GbMod.fromJson(parseObject(loadGbFixture('mod_profile_531649')))!;
      expect(misc.category?.name, 'Other/Misc');
      expect(misc.superCategory, isNull);
    });
  });

  group('the gallery', () {
    testWidgets('the arrows step forward and back, the last on to the first', (tester) async {
      await pumpDetail(tester, profile: mod(imageCount: 3));
      expect(heroUrl(tester), contains('img0'));

      await tester.tap(inHero(Icons.chevron_left_rounded));
      await tester.pumpAndSettle();
      expect(heroUrl(tester), contains('img2'));

      await tester.tap(inHero(Icons.chevron_right_rounded));
      await tester.pumpAndSettle();
      expect(heroUrl(tester), contains('img0'));
    });

    testWidgets('a press on the main picture opens it at full size, and the page follows the big view', (tester) async {
      await pumpDetail(tester, profile: mod(imageCount: 3));
      final onPage = {for (final img in tester.widgetList<Image>(find.byType(Image))) img.image}.whereType<ResizeImage>();
      for (final picture in tester.widget<OpensPictureView>(find.byType(OpensPictureView)).pictures) {
        final standIn = picture.standIn! as ResizeImage;
        expect(
          onPage.any((drawn) => drawn.imageProvider == standIn.imageProvider && drawn.width == standIn.width),
          isTrue,
          reason: 'the copy shown first is one the page already loaded',
        );
      }

      await tester.tap(find.byType(OpensPictureView));
      await tester.pumpAndSettle();
      List<String> urls() => [
        for (final img in tester.widgetList<Image>(
          find.descendant(of: find.byType(PictureView), matching: find.byType(Image)),
        ))
          switch (img.image) {
            ResizeImage(:final NetworkImage imageProvider) => imageProvider.url,
            final NetworkImage full => full.url,
            _ => '',
          },
      ];
      final first = mod(imageCount: 3).images.first;
      expect(urls(), [first.urlAtLeast(800), first.fullUrl], reason: "the page's own copy, then the original");

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(urls().last, contains('img1'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(PictureView), findsNothing);
      expect(heroUrl(tester), contains('img1'));
    });

    testWidgets('a blurred picture opens large only once revealed', (tester) async {
      await pumpDetail(
        tester,
        profile: mod(imageCount: 2, visibility: GbVisibility.warn),
        filter: ContentFilterMode.blur,
      );
      expect(find.byType(OpensPictureView), findsNothing);
      await tester.tap(find.text('Click to reveal'));
      await tester.pumpAndSettle();
      expect(find.byType(OpensPictureView), findsOneWidget);
    });

    testWidgets('lays the thumbnails out six to a row at 16:10, wrapping past six', (tester) async {
      await pumpDetail(tester, profile: mod(imageCount: 8));
      final hero = tester.getRect(find.byKey(const ValueKey('gallery_hero')));
      final rects = [for (var i = 0; i < 8; i++) tester.getRect(find.byKey(ValueKey('gallery_thumb_$i')))];

      expect(hero.width / hero.height, closeTo(16 / 9, 0.01));
      for (final r in rects) {
        expect(r.width / r.height, closeTo(16 / 10, 0.01));
      }
      expect(rects.take(6).map((r) => r.top).toSet(), hasLength(1), reason: 'the first six share a row');
      expect(rects[6].top, greaterThan(rects[0].bottom), reason: 'the seventh starts the next');
      expect(rects[1].left - rects[0].right, closeTo(8, 0.1));
      expect(rects[5].right, lessThanOrEqualTo(hero.right + 0.01));
      expect(rects[5].right, closeTo(hero.right, 1), reason: 'six cells and five gaps fill the row');
    });

    testWidgets('the picture shown carries the accent outline, the others are faded', (tester) async {
      await pumpDetail(tester, profile: mod(imageCount: 3));
      Opacity opacity(int i) => tester.widget<Opacity>(
        find.descendant(of: find.byKey(ValueKey('gallery_thumb_$i')), matching: find.byType(Opacity)),
      );
      Decoration? outline(int i) => tester
          .widget<Container>(
            find.descendant(of: find.byKey(ValueKey('gallery_thumb_$i')), matching: find.byType(Container)).first,
          )
          .foregroundDecoration;

      expect(opacity(0).opacity, 1);
      expect(opacity(1).opacity, 0.55);
      final border = (outline(0) as BoxDecoration).border as Border;
      expect(border.top.color, ZenithPalette.dark(AccentChoice.violet).accent);
      expect(border.top.width, 2);
      expect(outline(1), isNull);

      await tester.tap(find.byKey(const ValueKey('gallery_thumb_2')));
      await tester.pumpAndSettle();
      expect(heroUrl(tester), contains('img2'));
      expect(opacity(2).opacity, 1);
      expect(opacity(0).opacity, 0.55);
    });

    testWidgets('a mod with no pictures shows the empty hero alone', (tester) async {
      await pumpDetail(tester, profile: mod(imageCount: 0));
      expect(find.byKey(const ValueKey('gallery_hero')), findsOneWidget);
      expect(find.byType(OutlinedInitials), findsOneWidget);
      expect(find.byKey(const ValueKey('gallery_thumb_0')), findsNothing);
    });

    testWidgets('a single picture has no arrows and no thumbnails', (tester) async {
      await pumpDetail(tester, profile: mod(imageCount: 1));
      expect(inHero(Icons.chevron_left_rounded), findsNothing);
      expect(inHero(Icons.chevron_right_rounded), findsNothing);
      expect(find.byKey(const ValueKey('gallery_thumb_0')), findsNothing);
    });
  });

  group('About this mod', () {
    testWidgets('holds the description, the tags in the form the library stores, and where they came from', (
      tester,
    ) async {
      await pumpDetail(tester, profile: mod(tags: const ['Software Used: Blender', 'Ellen: school uniform']));
      expect(find.text('About this mod'), findsOneWidget);
      expect(find.text('Software Used: Blender'), findsOneWidget);
      expect(find.text('Ellen: school uniform'), findsOneWidget);
      expect(find.text('Text and images come from the GameBanana page.'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Ellen: school uniform')).dy,
        greaterThan(tester.getTopLeft(find.text('Some description')).dy),
        reason: 'the tags sit under the description',
      );
    });

    testWidgets('a captured profile renders its own tags', (tester) async {
      final tagged = GbMod.fromJson(parseObject(loadGbFixture('mod_profile_tagged')))!;
      await pumpDetail(tester, profile: tagged, surfaceSize: const Size(1400, 4000));
      expect(tagged.tags, isNotEmpty, reason: 'the fixture must carry tags');
      for (final tag in tagged.tags) {
        expect(find.text(tag), findsOneWidget, reason: tag);
      }
    });

    testWidgets('is absent for a mod with neither text nor tags', (tester) async {
      await pumpDetail(tester, profile: mod(text: null));
      expect(find.text('About this mod'), findsNothing);
    });
  });

  group('Updates', () {
    final captured = parseEnvelope(loadGbFixture('mod_updates_549029'), GbUpdate.fromJson).records;

    testWidgets("lists a captured feed's posts, newest first, with their changelog one line each", (tester) async {
      await pumpDetail(tester, updates: () async => captured.reversed.toList(), surfaceSize: const Size(1400, 2000));

      expect(find.text('Updates'), findsOneWidget);
      final newest = tester.getTopLeft(find.text('Version 1.5')).dy;
      final older = tester.getTopLeft(find.text('Full release | SFW Variants')).dy;
      expect(newest, lessThan(older), reason: 'sorted newest first whatever order the feed came in');
      expect(find.text('Leotard, OG Dress and Tights added'), findsOneWidget);
      expect(find.text('2.1 Compatible'), findsOneWidget);
      // The older post has no changelog, so its text stands in, without its markup.
      expect(find.text('SFW Variants finally released from Patreon, thank you all for your support~'), findsOneWidget);
      expect(find.textContaining('<p>'), findsNothing);
      final ages = tester.widgetList<Text>(find.textContaining(' ago')).map((t) => t.data);
      expect(ages, contains(matches(RegExp(r'^\d+ (year|month)s? ago$'))));
    });

    testWidgets('the title column is 110 wide', (tester) async {
      await pumpDetail(tester, updates: () async => captured);
      expect(tester.getSize(find.ancestor(of: find.text('Version 1.5'), matching: find.byType(SizedBox)).first).width, 110);
    });

    testWidgets('is not drawn when the feed fails', (tester) async {
      await pumpDetail(tester, updates: () async => throw const GbNetworkException('offline'));
      expect(find.text('Updates'), findsNothing);
      expect(find.byKey(const ValueKey('updates_section')), findsNothing);
      expect(find.text("Couldn't reach GameBanana."), findsNothing, reason: 'no error for a section nobody asked about');
    });

    testWidgets('is not drawn for a mod with no posts', (tester) async {
      await pumpDetail(tester);
      expect(find.text('Updates'), findsNothing);
    });
  });

  group('the panel', () {
    testWidgets('badges the type and the category, and counts likes and downloads', (tester) async {
      await pumpDetail(
        tester,
        profile: GbMod(
          idRow: 700727,
          name: 'A Mod',
          category: ellen,
          superCategory: skins,
          likeCount: 1612,
          downloadCount: 18000,
          submitter: const GbSubmitter(idRow: 1, name: 'lacequeen'),
          files: const [GbFile(idRow: 1, file: 'one.zip', filesize: 214 * 1024 * 1024)],
        ),
      );
      final panel = find.byKey(const ValueKey('install_panel'));
      expect(find.descendant(of: panel, matching: find.widgetWithText(ZenithBadge, 'Character')), findsOneWidget);
      expect(find.descendant(of: panel, matching: find.widgetWithText(ZenithBadge, 'Ellen Joe')), findsOneWidget);
      expect(find.text('1.6k likes'), findsOneWidget);
      expect(find.text('18.0k downloads'), findsOneWidget);
      expect(find.text('by lacequeen'), findsOneWidget);
      // The one current file's size sits with the counts, and again on its row.
      expect(find.text('214 MB'), findsNWidgets(2));
    });

    testWidgets('names a Bangboo mod by its type chip', (tester) async {
      await pumpDetail(
        tester,
        profile: mod(
          category: const GbCategoryRef(idRow: 30710, name: 'Eous'),
          superCategory: const GbCategoryRef(idRow: 30702, name: 'Bangboo Skins'),
        ),
      );
      expect(find.widgetWithText(ZenithBadge, 'Bangboo'), findsOneWidget);
    });
  });

  testWidgets('a page read again without the ticked file goes back to its default pick', (tester) async {
    var files = threeFiles;
    final container = await pumpDetail(tester, readProfile: () => mod(files: files));
    await tester.tap(find.text('second.zip'));
    await tester.pump();
    expect(find.text('Install 1 file'), findsOneWidget);

    files = const [GbFile(idRow: 14, file: 'only.zip')];
    container.invalidate(modProfileProvider(700727));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Install 1 file'));
    expect(queued.single.$1, [14]);
  });

  group('Install for', () {
    testWidgets("shows the GameBanana category's character, and the job carries it", (tester) async {
      await pumpDetail(tester, profile: mod(files: const [GbFile(idRow: 11, file: 'only.zip')]));
      final card = find.byKey(const ValueKey('install_for'));
      expect(find.descendant(of: card, matching: find.text('Ellen Joe')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('Picked from the GameBanana category')), findsOneWidget);

      await tester.tap(find.text('Install 1 file'));
      expect(queued.single.$1, [11]);
      expect(queued.single.$2, 'ellen');
      expect(queued.single.$3, DownloadIntent.install);
    });

    testWidgets('Change overrides it for this page, and the job carries the pick', (tester) async {
      String? askedWith;
      await pumpDetail(
        tester,
        profile: mod(files: const [GbFile(idRow: 11, file: 'only.zip')]),
        pickCharacter: (context, {required currentId, currentMember}) async {
          askedWith = currentId;
          return (id: 'anby', member: null);
        },
      );
      await tester.tap(find.byKey(const ValueKey('install_for')));
      await tester.pumpAndSettle();

      expect(askedWith, 'ellen');
      final card = find.byKey(const ValueKey('install_for'));
      expect(find.descendant(of: card, matching: find.text('Anby Demara')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('Picked by you')), findsOneWidget);

      await tester.tap(find.text('Install 1 file'));
      expect(queued.single.$2, 'anby');
    });

    testWidgets("picking the category's own character goes back to it", (tester) async {
      var answer = 'anby';
      await pumpDetail(
        tester,
        pickCharacter: (context, {required currentId, currentMember}) async => (id: answer, member: null),
      );
      await tester.tap(find.byKey(const ValueKey('install_for')));
      await tester.pumpAndSettle();
      answer = 'ellen';
      await tester.tap(find.byKey(const ValueKey('install_for')));
      await tester.pumpAndSettle();
      expect(find.text('Picked from the GameBanana category'), findsOneWidget);
    });

    testWidgets('a category with no character installs under Unassigned, never a guess from the folder name', (
      tester,
    ) async {
      // "Zhao Nicole" reads as Nicole to the folder-name matcher; the page says Unassigned, so the sidecar must too.
      late TempLibrary temp;
      late File zip;
      await tester.runAsync(() async {
        temp = await TempLibrary.create();
        final downloads = Directory.systemTemp.createTempSync('zzz_detail_zip_');
        addTearDown(() => downloads.deleteSync(recursive: true));
        final archive = Archive();
        final ini = '[TextureOverrideBody]\nhash = 1\n'.codeUnits;
        archive.addFile(ArchiveFile('Zhao Nicole/mod.ini', ini.length, ini));
        zip = File(p.join(downloads.path, 'Zhao Nicole.zip'))..writeAsBytesSync(ZipEncoder().encode(archive));
      });
      const file = GbFile(idRow: 11, file: 'Zhao Nicole.zip');
      const page = GbMod(
        idRow: 700727,
        name: 'Zhao Nicole',
        visibility: GbVisibility.show,
        category: GbCategoryRef(idRow: kBangbooSkinsCategoryId, name: 'Bangboo Skins'),
        files: [file],
      );
      await pumpDetail(tester, profile: page);

      final card = find.byKey(const ValueKey('install_for'));
      expect(find.descendant(of: card, matching: find.text('No character in the GameBanana category')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('Unassigned')), findsOneWidget);
      await tester.tap(find.text('Install 1 file'));
      expect(queued.single.$2, unknownCharacterId, reason: 'said on the job, not left for the import to fill');

      // The job, as the queue hands it to the install: the flow over the temp library.
      late BuildContext context;
      late WidgetRef ref;
      await pumpLocalized(
        tester,
        Consumer(
          builder: (c, r, _) {
            context = c;
            ref = r;
            return const SizedBox.shrink();
          },
        ),
        overrides: [...temp.overrides, libraryOf(const [])],
      );
      await tester.runAsync(() async {
        await runArchiveInstall(
          context,
          ref,
          DownloadJob(
            seq: 1,
            request: DownloadRequest(url: Uri.parse('https://gamebanana.com/dl/11')),
            intent: DownloadIntent.install,
            subject: 'Zhao Nicole',
            file: file,
            mod: page,
            characterId: queued.single.$2,
            state: DownloadJobState.installing,
            result: DownloadResult(file: zip, totalBytes: zip.lengthSync()),
          ),
        );
      });
      await tester.pumpAndSettle();

      final sidecar = temp.read('Zhao Nicole', '.zenith/metadata.json');
      expect(sidecar, isNotNull, reason: 'the mod was installed');
      final character = (jsonDecode(sidecar!) as Map<String, dynamic>)['character_id'] as String?;
      expect(isUnassignedCharacterId(character), isTrue, reason: 'not $character');
    });

    for (final (category, parent, id, name) in const [
      (GbCategoryRef(idRow: 30396, name: 'Character UI'), GbCategoryRef(idRow: kUiCategoryId, name: 'UI'), 'cat_ui', 'UI'),
      (GbCategoryRef(idRow: kMiscCategoryId, name: 'Other/Misc'), null, 'cat_misc', 'Misc'),
    ]) {
      testWidgets('a mod of ${category.name} installs under $name, without waiting for the category tree', (tester) async {
        await pumpDetail(
          tester,
          profile: mod(
            files: const [GbFile(idRow: 11, file: 'only.zip')],
            category: category,
            superCategory: parent,
          ),
          extra: [characterSkinsTreeProvider.overrideWith((ref) => Completer<CharacterSkinsTree>().future)],
        );
        final card = find.byKey(const ValueKey('install_for'));
        // The tile draws UI's name as its initials too.
        expect(find.descendant(of: card, matching: find.text(name)), findsWidgets);
        expect(find.descendant(of: card, matching: find.text('Unassigned')), findsNothing);
        expect(find.descendant(of: card, matching: find.text('Picked from the GameBanana category')), findsOneWidget);
        await tester.tap(find.text('Install 1 file'));
        expect(queued.single.$2, id);
        expect(queued.single.$4, isNull);
      });
    }

    testWidgets("a Bangboo category whose name holds an agent's term installs under Unassigned, not that agent", (
      tester,
    ) async {
      await pumpDetail(
        tester,
        profile: mod(
          files: const [GbFile(idRow: 11, file: 'only.zip')],
          category: const GbCategoryRef(idRow: 30711, name: "Von Lycaon's Bangboo"),
          superCategory: const GbCategoryRef(idRow: 30702, name: 'Bangboo Skins'),
        ),
      );
      final card = find.byKey(const ValueKey('install_for'));
      expect(find.descendant(of: card, matching: find.text('No character in the GameBanana category')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('Unassigned')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.textContaining('Lycaon')), findsNothing);
      await tester.tap(find.text('Install 1 file'));
      expect(queued.single.$2, unknownCharacterId);
    });

    testWidgets('Change offers Unassigned, and picking it on a page with a character puts the job there', (
      tester,
    ) async {
      await pumpDetail(
        tester,
        profile: mod(files: const [GbFile(idRow: 11, file: 'only.zip')]),
        pickCharacter: (context, {required currentId, currentMember}) async => (id: unknownCharacterId, member: null),
      );
      await tester.tap(find.byKey(const ValueKey('install_for')));
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('install_for'));
      expect(find.descendant(of: card, matching: find.text('Unassigned')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('Picked by you')), findsOneWidget);
      await tester.tap(find.text('Install 1 file'));
      expect(queued.single.$2, unknownCharacterId);
    });

    testWidgets("the picker it opens lists Unassigned among the categories, and a mod's own editor does not", (
      tester,
    ) async {
      String? picked;
      await pumpLocalized(
        tester,
        Builder(
          builder: (context) => Column(
            children: [
              TextButton(
                onPressed: () async => picked = (await pickInstallTarget(context, currentId: 'ellen'))?.id,
                child: const Text('install'),
              ),
              TextButton(
                onPressed: () => showCharacterPicker(context, currentId: 'ellen'),
                child: const Text('edit'),
              ),
            ],
          ),
        ),
      );
      await tester.tap(find.text('install'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unassigned'));
      await tester.pumpAndSettle();
      expect(picked, unknownCharacterId);

      await tester.tap(find.text('edit'));
      await tester.pumpAndSettle();
      expect(find.text('TYPES'), findsOneWidget);
      expect(find.text('Unassigned'), findsNothing);
    });

    group('a mod filed under a member', () {
      // Filed under "Eldreda Sunbringer", with two current files.
      final eldreda = GbMod.fromJson(parseObject(loadGbFixture('mod_profile_749518')))!;
      const firstFile = ValueKey('file_1914876');
      final noUpdates = modUpdatesProvider(749518).overrideWith((ref) async => const <GbUpdate>[]);
      final capturedTree = characterSkinsTreeProvider.overrideWith((ref) async => capturedCharacterSkinsTree());
      Finder onCard(String text) =>
          find.descendant(of: find.byKey(const ValueKey('install_for')), matching: find.text(text));

      testWidgets("a member mod's type reads Character, though its profile names the agent as its parent",
          (tester) async {
        await pumpDetail(tester, profile: eldreda, extra: [noUpdates, capturedTree]);
        expect(find.widgetWithText(ZenithBadge, 'Character'), findsOneWidget);
        expect(find.widgetWithText(ZenithBadge, 'Sunbringer'), findsNothing);
      });

      testWidgets("a member mod's crumb names the agent, a tag names the member, and the crumb shows Sunbringer's "
          'Eldreda mods', (tester) async {
        final container = await pumpDetail(tester, profile: eldreda, extra: [noUpdates, capturedTree]);
        expect(crumb('Sunbringer'), findsOneWidget);
        expect(crumb('Eldreda Sunbringer'), findsNothing);
        expect(find.widgetWithText(ZenithBadge, 'Eldreda'), findsOneWidget);
        expect(find.widgetWithText(ZenithBadge, 'Eldreda Sunbringer'), findsNothing);
        await tester.tap(crumb('Sunbringer'));
        await tester.pumpAndSettle();
        final query = container.read(marketplaceQueryProvider);
        expect((query.typeId, query.character?.id, query.member?.categoryId), (kCharacterSkinsCategoryId, 52084, 52085));
      });

      testWidgets("a member mod's category crumb pressed while the tree loads waits for it", (tester) async {
        final tree = Completer<CharacterSkinsTree>();
        var wentBack = false;
        final container = await pumpDetail(
          tester,
          profile: eldreda,
          extra: [noUpdates, characterSkinsTreeProvider.overrideWith((ref) => tree.future)],
          onBack: () => wentBack = true,
        );
        await tester.tap(crumb('Eldreda Sunbringer'));
        await tester.pump();
        expect(wentBack, isFalse);

        tree.complete(capturedCharacterSkinsTree());
        await tester.pumpAndSettle();
        final query = container.read(marketplaceQueryProvider);
        expect((query.typeId, query.character?.id, query.member?.categoryId), (kCharacterSkinsCategoryId, 52084, 52085));
        expect(wentBack, isTrue);
      });

      testWidgets('a page opened while the crumb waits for the tree stays', (tester) async {
        final tree = Completer<CharacterSkinsTree>();
        var wentBack = false;
        final container = await pumpDetail(
          tester,
          profile: eldreda,
          extra: [noUpdates, characterSkinsTreeProvider.overrideWith((ref) => tree.future)],
          onBack: () => wentBack = true,
        );
        final before = container.read(marketplaceQueryProvider);
        await tester.tap(crumb('Eldreda Sunbringer'));
        await tester.pump();
        container.read(marketplaceRoutesProvider.notifier).open(const MarketplaceModRoute(749518));

        tree.complete(capturedCharacterSkinsTree());
        await tester.pumpAndSettle();
        expect(container.read(marketplaceRoutesProvider), [const MarketplaceModRoute(749518)]);
        expect(container.read(marketplaceQueryProvider), before);
        expect(wentBack, isFalse);
      });

      testWidgets(
          "a member mod's page reads Install for Sunbringer · Eldreda, picked from the GameBanana category",
          (tester) async {
        await pumpDetail(tester, profile: eldreda, extra: [noUpdates, capturedTree]);
        expect(onCard('Sunbringer · Eldreda'), findsOneWidget);
        expect(onCard('Picked from the GameBanana category'), findsOneWidget);

        await tester.tap(find.byKey(firstFile));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('file_1914877')));
        await tester.pump();

        await tester.tap(find.text('Install 2 files'));
        expect(queued.single.$2, 'sunbringer');
        expect(queued.single.$4, 'eldreda');
      });

      testWidgets('Change to Lindverne queues Lindverne', (tester) async {
        (String, String?)? askedWith;
        var answer = (id: 'sunbringer', member: 'lindverne' as String?);
        await pumpDetail(
          tester,
          profile: eldreda,
          extra: [noUpdates, capturedTree],
          pickCharacter: (context, {required currentId, currentMember}) async {
            askedWith = (currentId, currentMember);
            return answer;
          },
        );
        await tester.tap(find.byKey(const ValueKey('install_for')));
        await tester.pumpAndSettle();
        expect(askedWith, ('sunbringer', 'eldreda'));
        expect(onCard('Sunbringer · Lindverne'), findsOneWidget);
        expect(onCard('Picked by you'), findsOneWidget);
        await tester.tap(find.byKey(firstFile));
        await tester.pump();
        await tester.tap(find.text('Install 1 file'));
        expect(queued.single.$2, 'sunbringer');
        expect(queued.single.$4, 'lindverne');
        queued.clear();

        // The whole agent reads as the word for all of them.
        answer = (id: 'sunbringer', member: null);
        await tester.tap(find.byKey(const ValueKey('install_for')));
        await tester.pumpAndSettle();
        expect(askedWith, ('sunbringer', 'lindverne'));
        expect(onCard('Sunbringer · all three'), findsOneWidget);
        await tester.tap(find.text('Install 1 file'));
        expect(queued.single.$4, isNull);

        // Eldreda again is the category's own filing.
        answer = (id: 'sunbringer', member: 'eldreda');
        await tester.tap(find.byKey(const ValueKey('install_for')));
        await tester.pumpAndSettle();
        expect(onCard('Sunbringer · Eldreda'), findsOneWidget);
        expect(onCard('Picked from the GameBanana category'), findsOneWidget);
      });

      testWidgets('a pick of another agent through Change sends no member', (tester) async {
        await pumpDetail(
          tester,
          profile: eldreda,
          extra: [noUpdates, capturedTree],
          pickCharacter: (context, {required currentId, currentMember}) async => (id: 'anby', member: null),
        );
        await tester.tap(find.byKey(const ValueKey('install_for')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(firstFile));
        await tester.pump();
        await tester.tap(find.text('Install 1 file'));
        expect(queued.single.$2, 'anby');
        expect(queued.single.$4, isNull);
      });

      testWidgets('the install picker asks what an agent with members changes', (tester) async {
        CharacterChoice? picked;
        await pumpLocalized(
          tester,
          Builder(
            builder: (context) => TextButton(
              onPressed: () async => picked = await pickInstallTarget(context, currentId: 'ellen'),
              child: const Text('install'),
            ),
          ),
        );
        await tester.tap(find.text('install'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'sunbr');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sunbringer'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Dracaene'));
        await tester.pumpAndSettle();
        expect(picked, (id: 'sunbringer', member: 'dracaene'));
      });

      testWidgets("Change on a member mod's page shows Eldreda's step at once, and closing it keeps Eldreda",
          (tester) async {
        await pumpDetail(tester, profile: eldreda, extra: [noUpdates, capturedTree], pickCharacter: pickInstallTarget);
        await tester.tap(find.byKey(const ValueKey('install_for')));
        await tester.pumpAndSettle();
        expect(find.byType(InstallMembersStep), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(InstallMembersStep), findsNothing);
        expect(onCard('Sunbringer · Eldreda'), findsOneWidget);
        expect(onCard('Picked from the GameBanana category'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('install_for')));
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(of: find.byType(InstallMembersStep), matching: find.text('Lindverne')));
        await tester.pumpAndSettle();
        expect(onCard('Sunbringer · Lindverne'), findsOneWidget, reason: 'one click changes the member');
        expect(onCard('Picked by you'), findsOneWidget);
      });

      testWidgets('Install for and Install wait for the category tree', (tester) async {
        final tree = Completer<CharacterSkinsTree>();
        var asked = 0;
        await pumpDetail(
          tester,
          profile: eldreda,
          extra: [noUpdates, characterSkinsTreeProvider.overrideWith((ref) => tree.future)],
          pickCharacter: (context, {required currentId, currentMember}) async {
            asked++;
            return (id: 'anby', member: null);
          },
        );
        await tester.tap(find.byKey(firstFile));
        await tester.pump();
        expect(onCard('Loading…'), findsOneWidget);
        expect(onCard('Unassigned'), findsNothing, reason: 'a filing not yet known is not shown as Unassigned');
        expect(onCard('Change'), findsNothing);
        await tester.tap(find.text('Install 1 file'));
        await tester.tap(find.byKey(const ValueKey('install_for')));
        await tester.pumpAndSettle();
        expect(asked, 0, reason: 'no Change while the filing is worked out');
        expect(queued, isEmpty, reason: 'Install waits until the filing is known');

        await tester.tap(find.text('Save to Downloads folder'));
        expect(queued.single.$3, DownloadIntent.keepArchive, reason: 'an archive files nothing, so it never waits');
        queued.clear();

        tree.complete(capturedCharacterSkinsTree());
        await tester.pumpAndSettle();
        expect(onCard('Sunbringer · Eldreda'), findsOneWidget);
        await tester.tap(find.text('Install 1 file'));
        expect(queued.single.$2, 'sunbringer');
        expect(queued.single.$4, 'eldreda');
      });

      testWidgets("an ordinary agent's mod installs at once while the tree loads", (tester) async {
        await pumpDetail(
          tester,
          profile: mod(files: const [GbFile(idRow: 11, file: 'only.zip')]),
          extra: [characterSkinsTreeProvider.overrideWith((ref) => Completer<CharacterSkinsTree>().future)],
        );
        expect(onCard('Ellen Joe'), findsOneWidget);
        expect(onCard('Loading…'), findsNothing);
        await tester.tap(find.text('Install 1 file'));
        expect(queued.single.$2, 'ellen');
        expect(queued.single.$4, isNull);
      });

      testWidgets('a tree that failed earlier is asked again, and files the mod by it', (tester) async {
        var offline = true;
        await pumpDetail(
          tester,
          profile: eldreda,
          extra: [
            noUpdates,
            categoryChildrenProvider.overrideWith((ref, id) async {
              if (offline) throw StateError('offline');
              return capturedCategoryChildren(id);
            }),
          ],
          // Browse opened offline: the tree holds its failure before the page opens.
          beforeMount: (container) async {
            await expectLater(container.read(characterSkinsTreeProvider.future), throwsA(anything));
            offline = false;
          },
        );
        await tester.pumpAndSettle();

        expect(onCard('Sunbringer · Eldreda'), findsOneWidget);
        await tester.tap(find.byKey(firstFile));
        await tester.pump();
        await tester.tap(find.text('Install 1 file'));
        expect(queued.single.$2, 'sunbringer');
        expect(queued.single.$4, 'eldreda');
      });
    });
  });

  group('the files and the button', () {
    testWidgets('nothing is picked when the mod publishes several current files', (tester) async {
      await pumpDetail(tester);
      final button = tester.widget<FilledButton>(find.byKey(const ValueKey('install_button')));
      expect(button.onPressed, isNull);
      expect(find.text('Pick a file'), findsOneWidget);
      expect(find.textContaining('becomes'), findsNothing, reason: 'no footnote with nothing picked');
      expect(find.text('Save to Downloads folder'), findsNothing);
    });

    testWidgets('the one file is picked when the mod publishes one', (tester) async {
      await pumpDetail(tester, profile: mod(files: const [GbFile(idRow: 11, file: 'only.zip')]));
      expect(find.text('Install 1 file'), findsOneWidget);
      final button = tester.widget<FilledButton>(find.byKey(const ValueKey('install_button')));
      expect(button.onPressed, isNotNull);
      expect(tester.getSize(find.byKey(const ValueKey('install_button'))).height, 44);
    });

    testWidgets('several picked read as several files, each its own mod', (tester) async {
      await pumpDetail(tester);
      await tester.tap(find.byKey(const ValueKey('file_12')));
      await tester.tap(find.byKey(const ValueKey('file_11')));
      await tester.pump();

      expect(find.text('Install 2 files'), findsOneWidget);

      await tester.tap(find.text('Install 2 files'));
      expect(queued.single.$1, [11, 12], reason: 'in list order');
      expect(queued.single.$2, 'ellen');
      expect(queued.single.$3, DownloadIntent.install);
    });

    testWidgets('an older file is pickable once shown', (tester) async {
      await pumpDetail(
        tester,
        profile: GbMod(
          idRow: 700727,
          name: 'A Mod',
          category: ellen,
          superCategory: skins,
          files: threeFiles,
          archivedFiles: const [GbFile(idRow: 9, file: 'old.zip', isArchived: true)],
        ),
      );
      await tester.tap(find.text('Show 1 older file'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('file_9')));
      await tester.pump();
      await tester.tap(find.text('Install 1 file'));
      expect(queued.single.$1, [9]);
    });

    testWidgets('a picked older file keeps its row when the older files are hidden, until it is let go', (
      tester,
    ) async {
      await pumpDetail(
        tester,
        profile: GbMod(
          idRow: 700727,
          name: 'A Mod',
          category: ellen,
          superCategory: skins,
          files: threeFiles,
          archivedFiles: const [
            GbFile(idRow: 9, file: 'old.zip', isArchived: true),
            GbFile(idRow: 8, file: 'older.zip', isArchived: true),
          ],
        ),
      );
      await tester.tap(find.text('Show 2 older files'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('file_9')));
      await tester.pump();
      await tester.tap(find.text('Hide older files'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('file_9')), findsOneWidget, reason: 'Install counts it, so it stays in view');
      expect(find.byKey(const ValueKey('file_8')), findsNothing);
      expect(find.text('Install 1 file'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('file_9')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('file_9')), findsNothing);
      expect(find.text('Pick a file'), findsOneWidget);
    });

    testWidgets('Save to Downloads folder queues the picks as archives', (tester) async {
      await pumpDetail(tester);
      await tester.tap(find.byKey(const ValueKey('file_13')));
      await tester.pump();
      await tester.tap(find.text('Save to Downloads folder'));
      expect(queued.single.$1, [13]);
      expect(queued.single.$2, 'ellen');
      expect(queued.single.$3, DownloadIntent.keepArchive);
    });
  });

  group('Turn on after installing', () {
    testWidgets('shows the saved setting, and pressing it saves the other', (tester) async {
      final written = <bool>[];
      await pumpDetail(
        tester,
        turnOnWriter: (on) async => written.add(on),
        extra: [marketplaceTurnOnAfterInstallProvider.overrideWith((ref) => true)],
      );
      expect(tester.widget<ZenithSwitch>(find.byType(ZenithSwitch)).value, isTrue);

      await tester.tap(find.byType(ZenithSwitch));
      await tester.tap(find.text('Turn on after installing'));
      expect(written, [false, false]);
    });
  });

  group('In your library', () {
    ModInfo installedMod(String id) => ModInfo(
      id: id,
      name: id,
      characterId: 'ellen',
      isActive: false,
      origin: originFixture(
        provenance: OriginProvenance.downloaded,
        source: 'gamebanana',
        modId: 700727,
        modIdConfidence: OriginConfidence.exact,
      ),
    );

    testWidgets('is absent for a mod the library does not have', (tester) async {
      await pumpDetail(tester);
      expect(find.textContaining('In your library'), findsNothing);
    });

    testWidgets('names the folder, and Show opens it in the Characters view', (tester) async {
      final mod = installedMod('Remielle Swim');
      final container = await pumpDetail(
        tester,
        installed: InstalledModsIndex.fromMods([mod]),
        extra: [libraryOf([mod])],
      );
      expect(find.text('In your library as Remielle Swim'), findsOneWidget);
      expect(find.text('Update'), findsNothing, reason: 'no newer file was found this session');

      await tester.tap(find.text('Show'));
      await tester.pumpAndSettle();
      expect(container.read(destinationProvider), AppDestination.characters);
      expect(container.read(selectedModIdProvider), 'Remielle Swim');
    });

    testWidgets('counts several folders', (tester) async {
      await pumpDetail(
        tester,
        installed: InstalledModsIndex.fromMods([installedMod('Ellen A'), installedMod('Ellen B')]),
      );
      expect(find.text('In your library as 2 mods'), findsOneWidget);
    });

    testWidgets('offers Update for a folder with a confirmed newer file, opening its update dialog', (tester) async {
      final origin = originFixture(
        source: 'gamebanana',
        modId: 700727,
        modIdConfidence: OriginConfidence.user,
        fileId: 1696178,
        versionConfidence: OriginConfidence.user,
        provenance: OriginProvenance.downloaded,
      );
      late TempLibrary temp;
      await tester.runAsync(() async {
        temp = await TempLibrary.create();
        temp.createMod('Ellen');
        await temp.writeOrigin('Ellen', origin);
      });
      final mod = ModInfo(id: 'Ellen', name: 'Ellen', characterId: 'ellen', isActive: false, origin: origin);
      await pumpDetail(
        tester,
        installed: InstalledModsIndex.fromMods([mod]),
        extra: [
          ...temp.overrides,
          libraryOf([mod]),
          modUpdateChecksProvider.overrideWith(
            (ref) => {
              'Ellen': UpdateCheck(
                outcome: UpdateOutcome.updateAvailable,
                candidate: GbFile(idRow: 1732269, dateAdded: DateTime.utc(2026, 6, 19)),
              ),
            },
          ),
        ],
      );

      await tester.tap(find.widgetWithText(ZenithLink, 'Update'));
      await tester.pumpAndSettle();
      expect(tester.widget<ModUpdateDialog>(find.byType(ModUpdateDialog)).mod.id, 'Ellen');
    });

    testWidgets("its update window's Update puts the update in the queue, through the press Update N uses",
        (tester) async {
      final origin = originFixture(
        source: 'gamebanana',
        modId: 700727,
        modIdConfidence: OriginConfidence.user,
        fileId: 1696178,
        versionConfidence: OriginConfidence.user,
        provenance: OriginProvenance.downloaded,
      );
      final mod = ModInfo(id: 'Ellen', name: 'Ellen', characterId: 'ellen', isActive: false, origin: origin);
      final newer = GbFile(idRow: 1732269, file: 'ellen.zip', dateAdded: DateTime.utc(2026, 6, 19));
      final queue = RecordingQueue(adds: {'Ellen'});
      await pumpDetail(
        tester,
        installed: InstalledModsIndex.fromMods([mod]),
        extra: [
          libraryOf([mod]),
          downloadQueueProvider.overrideWith(() => queue),
          modUpdateChecksProvider.overrideWith(
            (ref) => {
              'Ellen': UpdateCheck(
                outcome: UpdateOutcome.updateAvailable,
                candidate: newer,
                newerFiles: [newer],
                subject: const DownloadKey.base(700727),
              ),
            },
          ),
        ],
      );

      await tester.tap(find.widgetWithText(ZenithLink, 'Update'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('update_apply')));
      await tester.pumpAndSettle();

      expect(find.byType(ModUpdateDialog), findsNothing);
      final press = queue.pressed.single.single;
      expect(press.task.primary.modId, 'Ellen');
      expect(press.task.primary.layer, const DownloadKey.base(700727));
      expect(press.file.idRow, newer.idRow);
    });
  });

  testWidgets('fits the 800px window, the panel under the main column', (tester) async {
    // The app's fonts: the test font draws every glyph a full em wide, which no layout is chosen for.
    await loadTableFonts(tester);
    await pumpDetail(tester, surfaceSize: const Size(584, 3000), profile: mod(imageCount: 6));
    expect(tester.takeException(), isNull);
    final panel = tester.getRect(find.byKey(const ValueKey('install_panel')));
    final hero = tester.getRect(find.byKey(const ValueKey('gallery_hero')));
    expect(panel.top, greaterThan(hero.bottom));
    expect(panel.width, 584 - 64);
  });
}
