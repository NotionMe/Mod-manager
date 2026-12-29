import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/models/character_info.dart';
import 'package:zenith/screens/components/mod_details_panel.dart';
import 'package:zenith/screens/components/picture_view.dart';
import 'package:zenith/screens/mod_page/mod_page.dart';
import 'package:zenith/services/gamebanana/gamebanana_client.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/fake_http_transport.dart';
import 'support/library_override.dart';
import 'support/localized_harness.dart';
import 'support/temp_library.dart';

/// The big view of a mod's pictures, and the Library's two ways into it. Browse's is in `gb_detail_view_test.dart`.
void main() {
  Uint8List png(int width, int height) => img.encodePng(img.Image(width: width, height: height));

  final view = find.byType(PictureView);
  final next = find.descendant(of: view, matching: find.byIcon(Icons.chevron_right_rounded));
  final previous = find.descendant(of: view, matching: find.byIcon(Icons.chevron_left_rounded));

  /// Lets real decodes finish, which the test clock doesn't turn.
  Future<void> decode(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
    }
  }

  group('the view', () {
    late List<int> shown;
    setUp(() => shown = []);

    Future<void> open(WidgetTester tester, {int count = 3, int start = 0, Size picture = const Size(400, 200)}) async {
      final pictures = <ViewedPicture>[
        for (var i = 0; i < count; i++)
          (image: MemoryImage(png(picture.width.toInt(), picture.height.toInt())), standIn: null),
      ];
      await pumpLocalized(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showPictureView(context, pictures: pictures, start: start, onShown: shown.add),
            child: const Text('open'),
          ),
        ),
        surfaceSize: const Size(1200, 800),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await decode(tester);
      expect(view, findsOneWidget);
    }

    testWidgets('the side buttons go through the pictures, the last on to the first', (tester) async {
      await open(tester);
      expect(find.text('1 / 3'), findsOneWidget);
      await tester.tap(previous);
      await tester.pumpAndSettle();
      expect(find.text('3 / 3'), findsOneWidget);
      await tester.tap(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(find.text('2 / 3'), findsOneWidget);
      expect(shown, [2, 0, 1], reason: 'the page behind is told of each');
    });

    testWidgets('so do the arrow keys, also after a press on a button', (tester) async {
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('2 / 3'), findsOneWidget);
      await tester.tap(next, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('3 / 3'), findsOneWidget);
    });

    testWidgets('the edge above and below a side button works as the button', (tester) async {
      await open(tester);
      await tester.tapAt(const Offset(1190, 650));
      await tester.pumpAndSettle();
      expect(find.text('2 / 3'), findsOneWidget);
      await tester.tapAt(const Offset(10, 650));
      await tester.pumpAndSettle();
      expect(find.text('1 / 3'), findsOneWidget);
    });

    testWidgets('a single picture has no arrows and no counter, and the arrow keys do nothing', (tester) async {
      await open(tester, count: 1);
      expect(next, findsNothing);
      expect(previous, findsNothing);
      expect(find.text('1 / 1'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(shown, isEmpty);
      expect(view, findsOneWidget);
    });

    testWidgets('a press on the picture keeps it open, one on the empty space closes it', (tester) async {
      // 2:1 in the 1008x704 between the edges, so about 100px above and below are empty.
      await open(tester);
      final area = tester.getCenter(view);
      await tester.tapAt(area);
      await tester.pumpAndSettle();
      expect(view, findsOneWidget);
      await tester.tapAt(area + const Offset(480, 230));
      await tester.pumpAndSettle();
      expect(view, findsOneWidget, reason: 'the picture fills the width between the edges');
      await tester.tapAt(area + const Offset(0, 330));
      await tester.pumpAndSettle();
      expect(view, findsNothing);
    });

    testWidgets('Escape closes it, and so does the ×', (tester) async {
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(view, findsNothing);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(view, findsNothing);
    });

    testWidgets('the wheel zooms, and the next picture starts unzoomed', (tester) async {
      await open(tester);
      final picture = find.descendant(of: view, matching: find.byType(RawImage));
      final before = tester.getRect(picture).width;
      final pointer = TestPointer(1, PointerDeviceKind.mouse)..hover(tester.getCenter(view));
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, -200)));
      await tester.pumpAndSettle();
      expect(tester.getRect(picture).width, greaterThan(before * 1.1));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      await decode(tester);
      expect(tester.getRect(picture).width, closeTo(before, 1));
    });

    testWidgets('loads the pictures either side ahead, and no others', (tester) async {
      final pictures = <ViewedPicture>[for (var i = 0; i < 5; i++) (image: MemoryImage(png(40, 20)), standIn: null)];
      await pumpLocalized(tester, PictureView(pictures: pictures, start: 0, onShown: (_) {}));
      await decode(tester);
      List<int> loaded() => [
        for (final (i, picture) in pictures.indexed)
          if (PaintingBinding.instance.imageCache.containsKey(picture.image)) i,
      ];
      expect(loaded(), [0, 1, 4]);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await decode(tester);
      expect(loaded(), [0, 1, 2, 4]);
    });

    testWidgets('the smaller copy fills the same place until the full picture is there', (tester) async {
      final pictures = <ViewedPicture>[
        (image: FileImage(File('/nonexistent/full.png')), standIn: MemoryImage(png(40, 20))),
      ];
      await pumpLocalized(
        tester,
        PictureView(pictures: pictures, start: 0, onShown: (_) {}),
        surfaceSize: const Size(1200, 800),
      );
      await decode(tester);
      final standIn = find.descendant(of: view, matching: find.byType(RawImage)).first;
      expect(tester.getRect(standIn).width, greaterThan(1000));
      expect(find.byIcon(Icons.broken_image_outlined), findsNothing, reason: 'the copy is still worth showing');
    });
  });

  group('the Library', () {
    late TempLibrary temp;
    setUp(() async => temp = await TempLibrary.create(prefix: 'zzz_picture_view_'));

    ModInfo withPictures() {
      temp.createMod('Winter Maid');
      final folder = temp.modFolder('Winter Maid').path;
      final images = [for (var i = 0; i < 3; i++) (File(p.join(folder, '$i.png'))..writeAsBytesSync(png(64, 40))).path];
      return ModInfo(id: 'Winter Maid', name: 'Winter Maid', characterId: 'ellen', isActive: false, images: images);
    }

    /// The file the page's own main picture shows, the one a press opens.
    String mainPicture(WidgetTester tester) {
      final image = tester.widget<Image>(
        find.descendant(of: find.byType(OpensPictureView), matching: find.byType(Image)).first,
      );
      return p.basename(((image.image as ResizeImage).imageProvider as FileImage).file.path);
    }

    Future<void> goThrough(WidgetTester tester) async {
      expect(mainPicture(tester), '0.png');
      await tester.tap(find.byType(OpensPictureView));
      await tester.pumpAndSettle();
      expect(find.descendant(of: view, matching: find.text('1 / 3')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(view, findsNothing);
      expect(mainPicture(tester), '2.png', reason: 'the picture the big view ended on');
    }

    testWidgets('the details panel opens it and keeps the picture it ended on', (tester) async {
      final mod = withPictures();
      await pumpLocalized(
        tester,
        Align(
          alignment: Alignment.topRight,
          child: ModDetailsPanel(
            mod: mod,
            onClose: () {},
            onOpenPage: (_) {},
            onToggle: () {},
            onFavoriteToggle: () {},
            onEdit: () {},
            onOpenFolder: () {},
            onCheckForUpdate: () {},
            onResolveOrigin: () {},
            onDelete: (_) async {},
            noteWriter: (_, _) async => true,
          ),
        ),
        overrides: <Override>[
          libraryOf([mod]),
          ...temp.overrides,
        ],
        surfaceSize: const Size(1200, 2000),
      );
      await goThrough(tester);
    });

    testWidgets("a mod's page opens it and keeps the picture it ended on", (tester) async {
      final mod = withPictures();
      await pumpLocalized(
        tester,
        LibraryModPage(
          mod: mod,
          initialTab: ModPageTab.history,
          onBack: () {},
          onToggle: () {},
          onFavoriteToggle: () {},
          onEdit: () {},
          onEditKeys: () {},
          onOpenFolder: () {},
          onCheckForUpdate: () {},
          onResolveOrigin: () {},
          onDelete: (_) async {},
          onReinstall: (_) async {},
          onRestore: (_, _) async {},
          onTakeOut: (_, _) async {},
          onStopIgnoring: (_) {},
          noteWriter: (_, _) async => true,
        ),
        overrides: <Override>[
          libraryOf([mod]),
          ...temp.overrides,
          gameBananaClientProvider.overrideWithValue(GameBananaClient(transport: FakeHttpTransport(), maxRetries: 0)),
          modBackupsProvider.overrideWith((ref) async => <String>{}),
          modSnapshotsProvider.overrideWith((ref, uid) async => []),
        ],
        surfaceSize: const Size(1400, 2000),
      );
      expect(find.widgetWithText(PictureCounter, '1 / 3'), findsOneWidget);
      await goThrough(tester);
    });
  });
}
