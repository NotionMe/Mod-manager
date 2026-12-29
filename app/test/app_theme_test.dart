import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/core/app_theme.dart';
import 'package:zenith/core/palette.dart';
import 'package:zenith/core/type_scale.dart';

/// The theme is built from the palette and the type scale; these pin the values a user would see go wrong.
void main() {
  group('palette', () {
    test('the primary button is the accent on ink, and on paper takes the ButtonStates fills', () {
      final dark = buildAppTheme(brightness: Brightness.dark, accent: AccentChoice.violet);
      expect(dark.colorScheme.primary, const Color(0xFFA98BFF));
      expect(dark.colorScheme.onPrimary, const Color(0xFF0B0C0E));
      expect(dark.scaffoldBackgroundColor, const Color(0xFF0B0C0E));
      expect(ZenithPalette.light(AccentChoice.violet).accent, const Color(0xFF6B45D9));

      const onPaper = {
        AccentChoice.violet: (Color(0xFF6B45D9), Color(0xFFFFFFFF)),
        AccentChoice.paper: (Color(0xFF15161C), Color(0xFFF3EFEB)),
        AccentChoice.lime: (Color(0xFFC8F031), Color(0xFF0B0C0E)),
        AccentChoice.teal: (Color(0xFF5FE1D9), Color(0xFF0B0C0E)),
      };
      for (final MapEntry(key: accent, value: (fill, text)) in onPaper.entries) {
        final light = buildAppTheme(brightness: Brightness.light, accent: accent);
        // The fills are the button's alone: older screens read the scheme's primary as text, so on paper it is the
        // readable accent.
        final p = ZenithPalette.light(accent);
        expect(light.colorScheme.primary, p.accent, reason: accent.name);
        expect(light.colorScheme.onPrimary, p.onAccent, reason: accent.name);
        expect(p.primary, fill, reason: accent.name);
        final style = light.filledButtonTheme.style!;
        expect(style.backgroundColor!.resolve({}), fill, reason: accent.name);
        expect(style.foregroundColor!.resolve({}), text, reason: accent.name);
      }
    });

    test('the theme carries the palette for what Material has no slot for', () {
      final theme = buildAppTheme(brightness: Brightness.dark, accent: AccentChoice.teal);
      final palette = theme.extension<ZenithPalette>()!;
      expect(palette.accent, const Color(0xFF5FE1D9));
      expect(palette.amber, const Color(0xFFFFB547));
      expect(palette.elements.keys, unorderedEquals(ElementTone.values));
    });

    test('the paper accent fills the primary button and a selected chip, and leaves links and on-states violet', () {
      final dark = ZenithPalette.dark(AccentChoice.paper);
      expect(dark.primary, const Color(0xFFF3EFEB));
      expect(dark.selected.background, const Color(0xFFF3EFEB));
      expect(dark.accent, ZenithPalette.dark(AccentChoice.violet).accent);
      expect(dark.link, ZenithPalette.dark(AccentChoice.violet).link);

      final light = ZenithPalette.light(AccentChoice.paper);
      expect(light.selected.background, const Color(0xFF15161C));
      expect(light.accent, ZenithPalette.light(AccentChoice.violet).accent);
      expect(light.link, const Color(0xFF5A35C8));
    });

    test("the Downloads panel's scrim and shadow, the command palette and a badge over art take the artboards' values", () {
      final dark = ZenithPalette.dark(AccentChoice.violet);
      // `Downloads`: rgba(4,5,6,.6) behind the panel, rgba(0,0,0,.5) for its shadow.
      expect(dark.downloadsScrim, const Color(0x99040506));
      expect(dark.downloadsShadow, const Color(0x80000000));
      // `Palette`: #111214 for the dialog, #1E2125 for the current row, rgba(0,0,0,.65) for its shadow.
      expect(dark.commandSurface, const Color(0xFF111214));
      expect(dark.commandCurrent, const Color(0xFF1E2125));
      expect(dark.commandShadow, const Color(0xA6000000));
      // `.b-off` on Browse and BrowseCreator: rgba(11,12,14,.75), the same over art in either theme.
      for (final palette in [dark, ZenithPalette.light(AccentChoice.violet)]) {
        expect(palette.badgeOverArt.background, const Color(0xBF0B0C0E));
      }
      // The dialog boards: rgba(4,5,6,.72) scrim, rgba(0,0,0,.6) shadow.
      expect(dark.overlay, const Color(0xB8040506), reason: "a dialog's scrim is not the panel's");
      expect(dark.dialogShadow, const Color(0x99000000));
      expect(dark.artworkScrim, const Color(0xA60B0C0E), reason: 'the veil and the arrows over art keep theirs');
    });

    test("the dialog boards' tag chip, need-a-choice pill and duplicate border are in both palettes", () {
      final dark = ZenithPalette.dark(AccentChoice.violet);
      expect(dark.tagChip, const Color(0xFF1E2125));
      expect(dark.needsPick.background, const Color(0xFF1F1708));
      expect(dark.needsPick.foreground, dark.badgeUpdate.foreground);
      expect(dark.needsPick.border, dark.badgeUpdate.border);
      expect(dark.itemWarn, const Color(0xFF3D3216));
      final light = ZenithPalette.light(AccentChoice.violet);
      expect(light.needsPick.foreground, light.badgeUpdate.foreground);
      expect(light.needsPick.border, light.badgeUpdate.border);
      expect(light.dialogShadow, light.downloadsShadow);
      final mid = dark.lerp(light, 0.5);
      expect(mid.itemWarn, Color.lerp(dark.itemWarn, light.itemWarn, 0.5));
      expect(dark.copyWith(accent: light.accent).tagChip, dark.tagChip);
    });

    test('accent text on ink is the accent mixed 70% into white, violet with the Paper accent', () {
      expect(ZenithPalette.dark(AccentChoice.teal).accentOnInk, ZenithPalette.dark(AccentChoice.teal).selected.foreground);
      expect(ZenithPalette.dark(AccentChoice.paper).accentOnInk, ZenithPalette.dark(AccentChoice.violet).accentOnInk);
    });

    test("the Turns on chip keeps the board's value on ink and reads at AA on paper", () {
      final dark = ZenithPalette.dark(AccentChoice.violet);
      expect(dark.chipAdded.background.toARGB32(), 0xFF272437);
      expect(dark.chipAdded.foreground.toARGB32(), 0xFFCBB9FF);
      for (final accent in AccentChoice.values) {
        final light = ZenithPalette.light(accent);
        final (fg, bg) = (light.chipAdded.foreground.computeLuminance(), light.chipAdded.background.computeLuminance());
        final ratio = (math.max(fg, bg) + 0.05) / (math.min(fg, bg) + 0.05);
        expect(ratio, greaterThanOrEqualTo(4.5), reason: accent.name);
        expect(light.chipAdded.foreground, light.dropText, reason: '${accent.name} takes the accent tone pair');
      }
    });

    test('a loadout card under the pointer takes its own border, a step under the edge', () {
      expect(ZenithPalette.dark(AccentChoice.violet).hoverOutline, const Color(0xFF353941));
      final light = ZenithPalette.light(AccentChoice.violet);
      expect(light.hoverOutline.computeLuminance(), lessThan(light.outline.computeLuminance()));
      expect(light.hoverOutline.computeLuminance(), greaterThan(light.edge.computeLuminance()));
    });

    test('an unknown stored accent falls back to violet', () {
      expect(Accent.parse('teal', ''), AccentChoice.teal);
      expect(Accent.parse('teal', '#FF8A5C'), AccentChoice.teal);
      expect(Accent.parse('dark-blue', '#FF8A5C'), AccentChoice.violet);
      expect(Accent.parse(null, null), AccentChoice.violet);
      expect(Accent.parse('own', '#FF8A5C'), const OwnAccent(0xFF8A5C));
      expect(Accent.parse('own', ''), AccentChoice.violet);
      expect(Accent.parse('own', 'orange'), AccentChoice.violet);
    });

    test("the user's own accent is one colour everywhere, as picked where it reads", () {
      const orange = Color(0xFFFF8A5C);
      final dark = ZenithPalette.dark(const OwnAccent(0xFF8A5C));
      expect([dark.accent, dark.primary, dark.link], everyElement(orange));
      const blue = Color(0xFF1B3FA0);
      final light = ZenithPalette.light(const OwnAccent(0x1B3FA0));
      expect([light.accent, light.primary], everyElement(blue));
    });

    test("the user's own accent reads in both themes, whatever its colour", () {
      double contrast(Color a, Color b) {
        final (x, y) = (a.computeLuminance(), b.computeLuminance());
        return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
      }

      for (var hue = 0.0; hue < 360; hue += 15) {
        for (final saturation in [0.0, 0.3, 0.7, 1.0]) {
          for (final value in [0.0, 0.2, 0.5, 0.8, 1.0]) {
            final picked = HSVColor.fromAHSV(1, hue, saturation, value).toColor();
            final accent = OwnAccent(picked.toARGB32() & 0xFFFFFF);
            for (final brightness in Brightness.values) {
              final p = ZenithPalette.forBrightness(brightness, accent);
              for (final (what, text, ground) in [
                ('the accent on the page', p.accent, p.ground),
                ('the accent on a settings card', p.accent, p.field),
                ('a link', p.link, p.ground),
                ('text on the accent', p.onAccent, p.accent),
                ('text on the main button', p.onPrimary, p.primary),
                ('a chosen chip', p.selected.foreground, p.selected.background),
              ]) {
                expect(contrast(text, ground), greaterThanOrEqualTo(4.49), reason: '$what, ${accent.code} $brightness');
              }
            }
          }
        }
      }
    });
  });

  group('type scale', () {
    testWidgets('roles survive localization with their fonts and sizes', (tester) async {
      late ThemeData resolved;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark, accent: AccentChoice.violet),
          home: Builder(
            builder: (context) {
              resolved = Theme.of(context);
              return const SizedBox();
            },
          ),
        ),
      );

      final text = resolved.textTheme;
      expect(text.bodyMedium!.fontSize, 13);
      expect(text.bodyMedium!.fontFamily, kUiFont);
      expect(text.bodyMedium!.color, const Color(0xFFECEDEE));
      expect(text.headlineSmall!.fontFamily, kDisplayFont);
      expect(text.displayMedium!.fontWeight, FontWeight.w800);
      expect(ZenithType.of(tester.element(find.byType(SizedBox))).mono.fontFamily, kMonoFont);
      final listTitle = ZenithType.of(tester.element(find.byType(SizedBox))).listTitle;
      expect((listTitle.fontFamily, listTitle.fontSize, listTitle.fontWeight), (kDisplayFont, 22, FontWeight.w700));
    });

    testWidgets('every style names the fonts for emoji and Chinese', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark, accent: AccentChoice.violet),
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  Text('role', style: Theme.of(context).textTheme.headlineMedium),
                  Text('own style', style: ZenithType.of(context).pageTitle),
                  FilledButton(onPressed: () {}, child: const Text('button')),
                ],
              ),
            ),
          ),
        ),
      );
      for (final text in ['role', 'own style', 'button']) {
        final drawn = tester.widget<RichText>(find.descendant(of: find.text(text), matching: find.byType(RichText)));
        expect(drawn.text.style!.fontFamilyFallback, kFallbackFonts, reason: text);
      }
    });
  });

  group('controls', () {
    testWidgets('a text field is 36px tall, as the design draws it, with or without icons', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark, accent: AccentChoice.violet),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const TextField(),
                    Builder(
                      builder: (context) => TextField(style: Theme.of(context).textTheme.bodyMedium),
                    ),
                    const TextField(
                      decoration: InputDecoration(
                        prefixIcon: Icon(Icons.search, size: 18),
                        suffixIcon: IconButton(onPressed: null, icon: Icon(Icons.close)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      for (final field in find.byType(TextField).evaluate()) {
        expect(tester.getSize(find.byWidget(field.widget)).height, 36);
      }
    });

    // Hover, press and the keyboard focus ring are in button_feedback_test.dart.
    testWidgets('a button keeps its fill and border under the pointer and pressed', (tester) async {
      final palette = ZenithPalette.dark(AccentChoice.violet);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark, accent: AccentChoice.violet),
          home: Scaffold(body: Center(child: OutlinedButton(onPressed: () {}, child: const Text('Default')))),
        ),
      );
      Material material() =>
          tester.widget<Material>(find.descendant(of: find.byType(OutlinedButton), matching: find.byType(Material)));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(find.byType(OutlinedButton)));
      await mouse.down(tester.getCenter(find.byType(OutlinedButton)));
      await tester.pumpAndSettle();
      expect(material().color, palette.raised);
      expect((material().shape! as OutlinedBorder).side, BorderSide(color: palette.control));
      await mouse.up();
      await mouse.removePointer();
    });
  });
}
