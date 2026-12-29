import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../utils/colour_code.dart';

/// The accent picked in Settings › Appearance: one of the app's own ([AccentChoice]) or the user's ([OwnAccent]).
sealed class Accent {
  /// What `config.json`'s `accent` key holds.
  String get stored;

  /// Reads the stored `accent` and `own_accent`, falling back to [AccentChoice.violet] for anything this build doesn't
  /// know.
  static Accent parse(Object? accent, Object? own) =>
      accent == OwnAccent.storedName ? OwnAccent.parse(own) ?? AccentChoice.violet : AccentChoice.parse(accent);
}

/// A colour the user picked, as 0xRRGGBB. It is kept as picked, and each theme shows the shade of it that reads there
/// ([ZenithPalette.readable]).
@immutable
class OwnAccent implements Accent {
  const OwnAccent(this.rgb);

  static const storedName = 'own';

  final int rgb;

  @override
  String get stored => storedName;

  Color get color => Color(0xFF000000 | rgb);

  /// What `config.json`'s `own_accent` key holds.
  String get code => colourCode(rgb);

  static OwnAccent? parse(Object? code) {
    final rgb = code is String ? parseColourCode(code) : null;
    return rgb == null ? null : OwnAccent(rgb);
  }

  @override
  bool operator ==(Object other) => other is OwnAccent && other.rgb == rgb;

  @override
  int get hashCode => rgb.hashCode;
}

/// The app's own accents, each stored by its name.
enum AccentChoice implements Accent {
  violet,

  /// Paper-white fills the primary button and a selected chip, ink on the paper theme; everything else the accent
  /// marks stays violet, since paper beside paper-white text would mark nothing.
  paper,
  lime,
  teal;

  @override
  String get stored => name;

  /// Reads a stored value, falling back to [violet] for anything this build doesn't know.
  static AccentChoice parse(Object? value) =>
      values.firstWhere((a) => a.name == value, orElse: () => violet);
}

/// A character's element, which colours the tile its portrait sits on.
///
/// [neutral] is the tile for anything that isn't an agent: the built-in categories and `unknown`.
enum ElementTone { ice, fire, electric, ether, physical, wind, lumiflux, genesisFlare, neutral }

/// The dotted ground behind a character's header and behind a mod with no cover, in its character's element:
/// [background] with [dot]s on a grid, and [stroke] for the outlined initials drawn over it.
@immutable
class ElementGround {
  const ElementGround(this.background, this.dot, this.stroke);

  final Color background;
  final Color dot;
  final Color stroke;

  static ElementGround lerp(ElementGround a, ElementGround b, double t) => ElementGround(
    Color.lerp(a.background, b.background, t)!,
    Color.lerp(a.dot, b.dot, t)!,
    Color.lerp(a.stroke, b.stroke, t)!,
  );
}

/// A background, foreground and optional border that belong together: a badge, a portrait tile.
@immutable
class TonePair {
  const TonePair(this.background, this.foreground, [this.border]);

  final Color background;
  final Color foreground;
  final Color? border;

  static TonePair lerp(TonePair a, TonePair b, double t) => TonePair(
    Color.lerp(a.background, b.background, t)!,
    Color.lerp(a.foreground, b.foreground, t)!,
    Color.lerp(a.border, b.border, t),
  );
}

/// Every colour the app paints with. `core/app_theme.dart` builds the Material theme from it, and a widget that
/// needs a colour Material has no slot for reads it here through [ZenithPalette.of], never from a literal.
///
/// Two grounds, dark ink and light paper, each with four accents and the user's own. [accent] marks what is on or selected, and links.
/// [primary] fills the primary button: the accent, paper-white with the Paper accent on ink and ink with it on paper,
/// and violet darkened to read on paper.
@immutable
class ZenithPalette extends ThemeExtension<ZenithPalette> {
  const ZenithPalette({
    required this.brightness,
    required this.chrome,
    required this.ground,
    required this.card,
    required this.raised,
    required this.hover,
    required this.rowHover,
    required this.rowSelected,
    required this.field,
    required this.dialog,
    required this.menu,
    required this.chip,
    required this.track,
    required this.barTrack,
    required this.divider,
    required this.rowDivider,
    required this.outline,
    required this.line,
    required this.control,
    required this.edge,
    required this.hoverOutline,
    required this.check,
    required this.menuBorder,
    required this.fieldBorder,
    required this.text,
    required this.textProse,
    required this.text2,
    required this.text3,
    required this.accent,
    required this.onAccent,
    required this.primary,
    required this.onPrimary,
    required this.link,
    required this.selected,
    required this.amber,
    required this.red,
    required this.onRed,
    required this.redText,
    required this.windowClose,
    required this.blue,
    required this.overlay,
    required this.dialogShadow,
    required this.tagChip,
    required this.needsPick,
    required this.warnTitle,
    required this.faint,
    required this.folderMap,
    required this.featureCard,
    required this.featureIcon,
    required this.refused,
    required this.refusedNote,
    required this.refusedMap,
    required this.itemWarn,
    required this.badgeUpdate,
    required this.badgeMissing,
    required this.badgeInfo,
    required this.badgeNeutral,
    required this.elements,
    required this.grounds,
    required this.rabbitFxGround,
    required this.reShadeGround,
    required this.panel,
    required this.inset,
    required this.insetLine,
    required this.artworkScrim,
    required this.onArtwork,
    required this.artworkLine,
    required this.artworkTitle,
    required this.artworkBadge,
    required this.toast,
    required this.notification,
    required this.notificationError,
    required this.notificationErrorHover,
    required this.notificationShadow,
    required this.downloadsScrim,
    required this.downloadsShadow,
    required this.commandSurface,
    required this.commandCurrent,
    required this.commandShadow,
    required this.noteMissing,
    required this.attention,
    required this.attentionTile,
    required this.coverageWhich,
    required this.hatch,
    required this.infoWash,
    required this.infoGround,
    required this.sectionSelected,
    required this.sectionHover,
    required this.grip,
    required this.rowLifted,
    required this.dropText,
    required this.chipAdded,
    required this.storageCategories,
  });

  final Brightness brightness;

  /// Title bar, sidebar and status bar.
  final Color chrome;

  /// Behind every page.
  final Color ground;

  /// Cards, mod tiles, list rows.
  final Color card;

  /// Secondary buttons, keycaps, a selected row.
  final Color raised;

  /// A raised surface under the pointer.
  final Color hover;

  /// A row, a menu item or a sidebar entry under the pointer.
  final Color rowHover;

  /// The current sidebar entry.
  final Color rowSelected;

  /// Inputs and grouped settings rows.
  final Color field;

  final Color dialog;

  /// Menus and dropdowns.
  final Color menu;

  /// An unselected chip.
  final Color chip;

  /// The track of a switch that is off.
  final Color track;

  /// The empty part of a bar: the Largest mods bars and the storage meter's placeholder.
  /// Drawn on [field] and [card], so it is a step off both on paper, where [raised] is the same colour as [field].
  final Color barTrack;

  /// Between the chrome and the page.
  final Color divider;

  /// Between the rows of a group.
  final Color rowDivider;

  /// Around cards, groups and dialogs.
  final Color outline;

  /// Chips, badges and separators inside a surface.
  final Color line;

  /// Around buttons and fields.
  final Color control;

  /// Around a switch and a keycap, and a card under the pointer.
  final Color edge;

  /// Around a card of a pick list under the pointer, such as a loadout in the Loadouts list: a step under [edge].
  final Color hoverOutline;

  /// Around a checkbox or a radio button that is off.
  final Color check;

  final Color menuBorder;
  final Color fieldBorder;

  /// Headings and anything the eye lands on first.
  final Color text;

  /// Running text: descriptions, notes, values in a list.
  final Color textProse;

  /// Secondary text and idle controls.
  final Color text2;

  /// Hints, captions and labels.
  final Color text3;

  final Color accent;
  final Color onAccent;
  final Color primary;
  final Color onPrimary;

  /// Link text, the accent darkened a step on paper.
  final Color link;

  /// A selected chip or option.
  final TonePair selected;

  /// Updates.
  final Color amber;

  /// Missing folders and anything destructive.
  final Color red;
  final Color onRed;

  /// Red as an icon or text, such as a destructive action on a plain button: lighter than [red] on ink and darker on
  /// paper, so it reads at 16px.
  final Color redText;

  /// The title bar's close button under the pointer, with white on it.
  final Color windowClose;

  /// Where a mod came from, and other plain information.
  final Color blue;

  /// The scrim behind a dialog.
  final Color overlay;

  /// The shadow a dialog and a context menu cast.
  final Color dialogShadow;

  /// A tag in Edit info's tag box.
  final Color tagChip;

  /// A character pill that still needs a choice: Import's "Choose a character or type".
  final TonePair needsPick;

  /// The heading of a [needsPick] warning card and the links on it, such as first run's "No Proton found".
  final Color warnTitle;

  /// Text and marks quieter than [text3], such as first run's "Nothing here, so the game skips it" and an Off dot.
  final Color faint;

  /// The ground of first run's map of the library and ZZMI's Mods folder.
  final Color folderMap;

  /// A card of first run's "Also in Zenith" grid.
  final Color featureCard;

  /// The ground its icon tile tints with the accent.
  final Color featureIcon;

  /// A folder first run refuses as the library: its card, radio and the line that says why.
  final TonePair refused;

  /// The box under the refused map that says what to pick instead, and the refused folder's tile.
  final TonePair refusedNote;

  /// The map of a refused library: its ground, the sentence under the library and its border.
  final TonePair refusedMap;

  /// The border of an Import row that needs the user's attention, such as one that duplicates a mod you have.
  final Color itemWarn;

  final TonePair badgeUpdate;
  final TonePair badgeMissing;
  final TonePair badgeInfo;
  final TonePair badgeNeutral;

  /// Portrait tiles, one per [ElementTone].
  final Map<ElementTone, TonePair> elements;

  /// Dotted grounds, one per [ElementTone].
  final Map<ElementTone, ElementGround> grounds;

  /// RabbitFX's and ReShade's dotted grounds on the Addons page. The other addons have one of [grounds].
  final ElementGround rabbitFxGround;
  final ElementGround reShadeGround;

  /// A column beside the page: the Library's character list and details panel.
  final Color panel;

  /// A box set into a popover under its search, such as the Browse picker's "Show Sunbringer mods for" step.
  final Color inset;

  /// The line an [inset] box's border mixes the accent into while it doesn't have the keyboard.
  final Color insetLine;

  /// Behind a control drawn over a mod's cover art, which is dark or light whatever the theme.
  final Color artworkScrim;

  /// A control drawn on [artworkScrim].
  final Color onArtwork;

  /// The border of a badge drawn on [artworkScrim]: the design's `.b-off`.
  final Color artworkLine;

  /// A heading drawn on [artworkScrim], such as the mature veil's "Mature content".
  final Color artworkTitle;

  /// The ground of a badge over cover art: the design's `.b-off`, a shade denser than [artworkScrim].
  final Color artworkBadge;

  /// A badge over cover art, the same in both themes since the art under it is.
  TonePair get badgeOverArt => TonePair(artworkBadge, onArtwork, artworkLine);

  /// A bar floating over the page, such as the All mods table's selection actions.
  final TonePair toast;

  /// A notification card.
  final TonePair notification;

  /// A notification card that reports an error.
  final TonePair notificationError;

  /// An action on an error notification under the pointer.
  final Color notificationErrorHover;

  /// The shadow a notification card casts.
  final Color notificationShadow;

  /// The scrim over the page behind the Downloads panel and the command palette, lighter than a dialog's [overlay].
  final Color downloadsScrim;

  /// The shadow the Downloads panel casts over the page to its left, and the one under the Storage meter's tooltip,
  /// About's logo and the Library's hint bar while a card drags.
  final Color downloadsShadow;

  /// The command palette's ground.
  final Color commandSurface;

  /// The command palette's current row.
  final Color commandCurrent;

  /// The shadow the command palette casts over the page.
  final Color commandShadow;

  /// The note that explains a missing mod folder.
  final TonePair noteMissing;

  /// A row that waits for the user's answer, such as a download in the Downloads panel's Needs your attention group:
  /// its ground, the warm text that says why, and its border.
  final TonePair attention;

  /// The tile leading an [attention] row, behind its icon.
  final TonePair attentionTile;

  /// A coverage cell for a mod asking "Which file?".
  final Color coverageWhich;

  /// Diagonal stripes for something not tracked: [TonePair.background] between [TonePair.foreground] stripes.
  final TonePair hatch;

  /// The top of an information card's wash, fading into [card].
  final Color infoWash;

  /// The ground of a question on a page that can wait, inside [badgeInfo]'s border.
  final Color infoGround;

  /// The section on show in Settings' list of sections, and the one under the pointer.
  final Color sectionSelected;
  final Color sectionHover;

  /// The dots of a drag handle at rest.
  final Color grip;

  /// The ground of a row lifted to be dragged.
  final Color rowLifted;

  /// The line on a drop target under a dragged card, such as a member tile's "Move it here", on its accent fill.
  final Color dropText;

  /// A chip for a mod a change turns on (the boards' `.mc.add`).
  /// On ink it is the accent 14% into the card, its text the accent mixed 60% into white, ringed 45%; on paper it is the accent tone pair, as [dropText] is.
  final TonePair chipAdded;

  /// The six categories of Settings' Storage section, in the canvas's order: installed mods, saved versions,
  /// leftovers, downloads, covers & metadata, logs. The same in both themes, as the canvas draws them.
  final List<Color> storageCategories;

  /// The accent washed into the card, behind something focused.
  Color get accentWash => Color.lerp(card, accent, 0.14)!;

  /// The accent washed 8% into the card, behind the picked row of a list of files.
  Color get rowPicked => Color.lerp(card, accent, 0.08)!;

  TonePair get badgeOn => TonePair(accent, onAccent);

  /// A badge that is on without being filled (the boards' `.b-on`): the accent 16% into the card, ringed 45%.
  TonePair get badgeTracked => TonePair(Color.lerp(card, accent, 0.16)!, text, Color.lerp(card, accent, 0.45));

  /// Accent text on the ink ground whatever the accent: the accent mixed 70% into white. The Paper accent's
  /// [selected] is ink on a paper fill, so its foreground cannot be used where there is no fill. Meant for the dark
  /// palette, such as the name on a creator page's tile that is on.
  Color get accentOnInk => Color.lerp(accent, Colors.white, 0.3)!;

  /// The tile behind a Done notification's icon: the accent washed into the card.
  TonePair get notificationDoneTile => TonePair(Color.lerp(notification.background, accent, 0.16)!, accent);

  TonePair element(ElementTone tone) => elements[tone]!;

  ElementGround groundFor(ElementTone tone) => grounds[tone]!;

  /// The app's palette, or the default dark one where no app theme is installed (a bare test harness).
  static ZenithPalette of(BuildContext context) =>
      Theme.of(context).extension<ZenithPalette>() ?? ZenithPalette.dark(AccentChoice.violet);

  static const List<Color> _storageCategories = [
    Color(0xFF3987E5),
    Color(0xFFD95926),
    Color(0xFF199E70),
    Color(0xFFC98500),
    Color(0xFFD55181),
    Color(0xFF008300),
  ];

  factory ZenithPalette.forBrightness(Brightness brightness, Accent accent) =>
      brightness == Brightness.dark ? ZenithPalette.dark(accent) : ZenithPalette.light(accent);

  /// The rainbow on the tile for the user's own accent, from the top clockwise.
  static const List<Color> ownAccentTile = [
    Color(0xFFFF6B6B),
    Color(0xFFFFD24D),
    Color(0xFF6BE585),
    Color(0xFF4DC9FF),
    Color(0xFF8F7BFF),
    Color(0xFFFF6BD0),
    Color(0xFFFF6B6B),
  ];

  /// The shade of [color] that reads as text in the theme of [brightness], at 4.5:1: lighter on ink or darker on
  /// paper, with its hue and strength kept. A colour that reads already stays as it is.
  static Color readable(Color color, Brightness brightness) {
    final onInk = brightness == Brightness.dark;
    final ground = (onInk ? const Color(0xFF101114) : const Color(0xFFEFEAE4)).computeLuminance();
    bool reads(Color shade) {
      final luminance = shade.computeLuminance();
      return (math.max(luminance, ground) + 0.05) / (math.min(luminance, ground) + 0.05) >= 4.5;
    }

    final picked = HSLColor.fromColor(color);
    var shade = color;
    for (var step = 1; step <= 100 && !reads(shade); step++) {
      final lightness = picked.lightness + (onInk ? step : -step) / 100;
      shade = picked.withLightness(lightness.clamp(0.0, 1.0)).toColor();
    }
    return shade;
  }

  factory ZenithPalette.dark(Accent accent) {
    const violet = Color(0xFFA98BFF);
    const paper = Color(0xFFF3EFEB);
    const ink = Color(0xFF15161C);
    const card = Color(0xFF121316);
    final accentColor = switch (accent) {
      AccentChoice.violet || AccentChoice.paper => violet,
      AccentChoice.lime => const Color(0xFFC8F031),
      AccentChoice.teal => const Color(0xFF5FE1D9),
      OwnAccent(:final color) => readable(color, Brightness.dark),
    };
    const onAccent = Color(0xFF0B0C0E);
    final isPaper = accent == AccentChoice.paper;
    return ZenithPalette(
      brightness: Brightness.dark,
      chrome: const Color(0xFF0A0B0D),
      ground: const Color(0xFF0B0C0E),
      card: card,
      raised: const Color(0xFF1A1C20),
      hover: const Color(0xFF24272C),
      rowHover: const Color(0xFF17191D),
      rowSelected: const Color(0xFF1C1F24),
      field: const Color(0xFF101114),
      dialog: const Color(0xFF0F1012),
      menu: const Color(0xFF17191D),
      chip: const Color(0xFF15171A),
      track: const Color(0xFF22252A),
      barTrack: const Color(0xFF1A1C20),
      divider: const Color(0xFF1E2024),
      rowDivider: const Color(0xFF1A1C20),
      outline: const Color(0xFF23262B),
      line: const Color(0xFF2A2D33),
      control: const Color(0xFF363A42),
      edge: const Color(0xFF3A3E46),
      hoverOutline: const Color(0xFF353941),
      check: const Color(0xFF4A4E57),
      menuBorder: const Color(0xFF33363D),
      fieldBorder: const Color(0xFF2F3239),
      text: const Color(0xFFECEDEE),
      textProse: const Color(0xFFC9CCD2),
      text2: const Color(0xFFA9ADB5),
      text3: const Color(0xFF80858F),
      accent: accentColor,
      onAccent: onAccent,
      primary: isPaper ? paper : accentColor,
      onPrimary: isPaper ? ink : onAccent,
      link: accentColor,
      selected: isPaper
          ? const TonePair(paper, ink, paper)
          : TonePair(
              Color.lerp(card, accentColor, 0.14)!,
              Color.lerp(accentColor, Colors.white, 0.3)!,
              Color.lerp(card, accentColor, 0.45),
            ),
      amber: const Color(0xFFFFB547),
      red: const Color(0xFFFF6B5B),
      onRed: const Color(0xFF160605),
      redText: const Color(0xFFFF8A7D),
      windowClose: const Color(0xFFC4352B),
      blue: const Color(0xFF6CB6FF),
      overlay: const Color(0xB8040506),
      dialogShadow: const Color(0x99000000),
      tagChip: const Color(0xFF1E2125),
      needsPick: const TonePair(Color(0xFF1F1708), Color(0xFFFFC870), Color(0xFF6A4C14)),
      warnTitle: const Color(0xFFFFE2B0),
      faint: const Color(0xFF5C616B),
      folderMap: const Color(0xFF0E0F12),
      featureCard: const Color(0xFF111215),
      featureIcon: const Color(0xFF16181B),
      refused: const TonePair(Color(0xFF1C0F0E), Color(0xFFFF8A7A), Color(0xFF7A2A24)),
      refusedNote: const TonePair(Color(0xFF2A1311), Color(0xFFFFD3CC), Color(0xFF7A2A24)),
      refusedMap: const TonePair(Color(0xFF0E0F12), Color(0xFFFFB4A8), Color(0xFF3A1A17)),
      itemWarn: const Color(0xFF3D3216),
      badgeUpdate: const TonePair(Color(0xFF3A2A0C), Color(0xFFFFC870), Color(0xFF6A4C14)),
      badgeMissing: const TonePair(Color(0xFF3A1512), Color(0xFFFF9A8E), Color(0xFF6B2620)),
      badgeInfo: const TonePair(Color(0xFF0F2236), Color(0xFF9CCBFF), Color(0xFF1F4468)),
      badgeNeutral: const TonePair(Color(0xFF1A1C20), Color(0xFFA9ADB5), Color(0xFF2A2D33)),
      elements: const {
        ElementTone.ice: TonePair(Color(0xFF12303D), Color(0xFF9FE1FA)),
        ElementTone.fire: TonePair(Color(0xFF3D1A10), Color(0xFFFFA27A)),
        ElementTone.electric: TonePair(Color(0xFF14244A), Color(0xFF8DB8FF)),
        ElementTone.ether: TonePair(Color(0xFF331741), Color(0xFFEBA0FF)),
        ElementTone.physical: TonePair(Color(0xFF382F10), Color(0xFFF5D46A)),
        ElementTone.wind: TonePair(Color(0xFF0F2F24), Color(0xFF8EEBBF)),
        ElementTone.lumiflux: TonePair(Color(0xFF3A1626), Color(0xFFFFA3C7)),
        ElementTone.genesisFlare: TonePair(Color(0xFF42140C), Color(0xFFFF8566)),
        ElementTone.neutral: TonePair(Color(0xFF1E2126), Color(0xFFA9ADB5)),
      },
      grounds: const {
        ElementTone.ice: ElementGround(Color(0xFF0E1D25), Color(0xFF1F4556), Color(0xFF2A5568)),
        ElementTone.fire: ElementGround(Color(0xFF25130D), Color(0xFF552B19), Color(0xFF6E3820)),
        ElementTone.electric: ElementGround(Color(0xFF0F1730), Color(0xFF243F73), Color(0xFF2F5290)),
        ElementTone.ether: ElementGround(Color(0xFF21112A), Color(0xFF4E275E), Color(0xFF643478)),
        ElementTone.physical: ElementGround(Color(0xFF221E0D), Color(0xFF4F4519), Color(0xFF665A22)),
        ElementTone.wind: ElementGround(Color(0xFF0C1F18), Color(0xFF1D4A38), Color(0xFF27604A)),
        ElementTone.lumiflux: ElementGround(Color(0xFF24101A), Color(0xFF55253D), Color(0xFF6E304F)),
        ElementTone.genesisFlare: ElementGround(Color(0xFF2A0E09), Color(0xFF611F14), Color(0xFF7D281A)),
        ElementTone.neutral: ElementGround(Color(0xFF14161A), Color(0xFF2C3038), Color(0xFF3A3E46)),
      },
      rabbitFxGround: const ElementGround(Color(0xFF1D1029), Color(0xFF432459), Color(0x24FFFFFF)),
      reShadeGround: const ElementGround(Color(0xFF15171A), Color(0xFF2C3038), Color(0x24FFFFFF)),
      panel: const Color(0xFF0D0E10),
      inset: const Color(0xFF111316),
      insetLine: const Color(0xFF26292F),
      artworkScrim: const Color(0xA60B0C0E),
      onArtwork: const Color(0xFFC9CCD2),
      artworkLine: const Color(0xFF2A2D33),
      artworkTitle: const Color(0xFFECEDEE),
      artworkBadge: const Color(0xBF0B0C0E),
      toast: const TonePair(Color(0xFF1E2125), Color(0xFFECEDEE), Color(0xFF353941)),
      notification: const TonePair(Color(0xFF1B1D21), Color(0xFFECEDEE), Color(0xFF30333A)),
      notificationError: const TonePair(Color(0xFF1E1514), Color(0xFFECEDEE), Color(0xFF5A2620)),
      notificationErrorHover: const Color(0xFF3A2220),
      notificationShadow: const Color(0x73000000),
      downloadsScrim: const Color(0x99040506),
      downloadsShadow: const Color(0x80000000),
      commandSurface: const Color(0xFF111214),
      commandCurrent: const Color(0xFF1E2125),
      commandShadow: const Color(0xA6000000),
      noteMissing: const TonePair(Color(0xFF1A0F0D), Color(0xFFE8C4BF), Color(0xFF3A2420)),
      attention: const TonePair(Color(0xFF17120A), Color(0xFFE6D3B3), Color(0xFF5A4215)),
      attentionTile: const TonePair(Color(0xFF2A1F0A), Color(0xFFFFC870)),
      coverageWhich: const Color(0xFF3D7BC0),
      hatch: const TonePair(Color(0xFF16181B), Color(0xFF2A2D33)),
      infoWash: const Color(0xFF0D1926),
      infoGround: const Color(0xFF0D1622),
      sectionSelected: const Color(0xFF16181C),
      sectionHover: const Color(0xFF141619),
      grip: const Color(0xFF5A5F69),
      rowLifted: const Color(0xFF16171B),
      dropText: Color.lerp(accentColor, Colors.white, 0.25)!,
      chipAdded: TonePair(
        Color.lerp(card, accentColor, 0.14)!,
        Color.lerp(accentColor, Colors.white, 0.4)!,
        Color.lerp(card, accentColor, 0.45),
      ),
      storageCategories: _storageCategories,
    );
  }

  /// The paper theme. The accents are darkened to read on paper, except in the primary button's fill (the canvas's
  /// `ButtonStates`): violet's darkened accent with white text, ink with paper text for the Paper accent, and lime's
  /// and teal's own bright accent with ink text, which reads on it where white would not. The user's own accent is one
  /// colour everywhere, with white text.
  factory ZenithPalette.light(Accent accent) {
    const ink = Color(0xFF15161C);
    const paper = Color(0xFFF3EFEB);
    const card = Color(0xFFF8F5F1);
    final (primary, onPrimary) = switch (accent) {
      AccentChoice.violet => (const Color(0xFF6B45D9), const Color(0xFFFFFFFF)),
      AccentChoice.paper => (ink, paper),
      AccentChoice.lime => (const Color(0xFFC8F031), const Color(0xFF0B0C0E)),
      AccentChoice.teal => (const Color(0xFF5FE1D9), const Color(0xFF0B0C0E)),
      OwnAccent(:final color) => (readable(color, Brightness.light), const Color(0xFFFFFFFF)),
    };
    const violetSelected = TonePair(Color(0xFFE6DEFB), Color(0xFF3D2496), Color(0xFFB9A6F0));
    final (accentColor, link, selected) = switch (accent) {
      AccentChoice.violet || AccentChoice.paper => (
        const Color(0xFF6B45D9),
        const Color(0xFF5A35C8),
        accent == AccentChoice.paper ? const TonePair(ink, paper, ink) : violetSelected,
      ),
      AccentChoice.lime => (
        const Color(0xFF4D6A00),
        const Color(0xFF415A00),
        const TonePair(Color(0xFFE1E6D4), Color(0xFF2E4000), Color(0xFFAEBC8C)),
      ),
      AccentChoice.teal => (
        const Color(0xFF00736D),
        const Color(0xFF00625D),
        const TonePair(Color(0xFFD4E7E6), Color(0xFF00453F), Color(0xFF8CC0BD)),
      ),
      // The shares that lime's and teal's colours above come to.
      OwnAccent() => (
        primary,
        Color.lerp(primary, Colors.black, 0.15)!,
        TonePair(
          Color.lerp(card, primary, 0.14)!,
          Color.lerp(primary, Colors.black, 0.4)!,
          Color.lerp(card, primary, 0.45),
        ),
      ),
    };
    // Paper's selected is paper on an ink fill, while its accent is violet's, so it takes violet's.
    final accentTone = accent == AccentChoice.paper ? violetSelected : selected;
    return ZenithPalette(
      brightness: Brightness.light,
      chrome: const Color(0xFFE8E2DB),
      ground: const Color(0xFFEFEAE4),
      card: const Color(0xFFF8F5F1),
      raised: const Color(0xFFFBF9F6),
      hover: const Color(0xFFE9E3DC),
      rowHover: const Color(0xFFF2EDE7),
      rowSelected: const Color(0xFFF8F5F1),
      field: const Color(0xFFFBF9F6),
      dialog: const Color(0xFFF4F0EB),
      menu: const Color(0xFFFDFBF8),
      chip: const Color(0xFFF8F5F1),
      track: const Color(0xFFE2DBD3),
      barTrack: const Color(0xFFE2DBD3),
      divider: const Color(0xFFDCD5CD),
      rowDivider: const Color(0xFFE9E3DC),
      outline: const Color(0xFFDCD5CD),
      line: const Color(0xFFD3CBC2),
      control: const Color(0xFFCBC3BA),
      edge: const Color(0xFFBDB4AA),
      hoverOutline: const Color(0xFFCCC4BB),
      check: const Color(0xFF9C948B),
      menuBorder: const Color(0xFFD3CBC2),
      fieldBorder: const Color(0xFFD3CBC2),
      text: ink,
      textProse: const Color(0xFF2E2D33),
      text2: const Color(0xFF55525A),
      text3: const Color(0xFF6E6A72),
      accent: accentColor,
      onAccent: const Color(0xFFFFFFFF),
      primary: primary,
      onPrimary: onPrimary,
      link: link,
      selected: selected,
      amber: const Color(0xFF9A5B00),
      // The canvas's danger fill; text in red on paper takes the darker [redText].
      red: const Color(0xFFD2392B),
      onRed: const Color(0xFFFFFFFF),
      redText: const Color(0xFFC2361F),
      windowClose: const Color(0xFFC4352B),
      blue: const Color(0xFF1D63B8),
      overlay: const Color(0x6615161C),
      dialogShadow: const Color(0x6615161C),
      tagChip: const Color(0xFFE9E3DC),
      needsPick: const TonePair(Color(0xFFFBF1DF), Color(0xFF7A4600), Color(0xFFE8C98E)),
      warnTitle: const Color(0xFF5E3600),
      faint: const Color(0xFF8A847F),
      folderMap: const Color(0xFFF4F0EB),
      // No board draws first run on paper, so the feature cards take the card and the chip.
      featureCard: const Color(0xFFF8F5F1),
      featureIcon: const Color(0xFFF2EDE7),
      refused: const TonePair(Color(0xFFFBEDEA), Color(0xFFC2361F), Color(0xFFEDB7AD)),
      refusedNote: const TonePair(Color(0xFFF8DDD8), Color(0xFF7A2A1C), Color(0xFFEDB7AD)),
      refusedMap: const TonePair(Color(0xFFF4F0EB), Color(0xFF9E2A17), Color(0xFFEDC6BE)),
      itemWarn: const Color(0xFFF0DFBF),
      badgeUpdate: const TonePair(Color(0xFFF8E6C4), Color(0xFF7A4600), Color(0xFFE8C98E)),
      badgeMissing: const TonePair(Color(0xFFF8DDD8), Color(0xFF9E2A17), Color(0xFFEDB7AD)),
      badgeInfo: const TonePair(Color(0xFFDCE9F8), Color(0xFF1B4F8F), Color(0xFFB5CDEB)),
      badgeNeutral: const TonePair(Color(0xFFF8F5F1), Color(0xFF55525A), Color(0xFFDCD5CD)),
      elements: const {
        ElementTone.ice: TonePair(Color(0xFFCFE6EF), Color(0xFF1D5A73)),
        ElementTone.fire: TonePair(Color(0xFFF5D7C9), Color(0xFF93370F)),
        ElementTone.electric: TonePair(Color(0xFFD5DFF6), Color(0xFF284A9E)),
        ElementTone.ether: TonePair(Color(0xFFEAD7F1), Color(0xFF76278F)),
        ElementTone.physical: TonePair(Color(0xFFEFE3BC), Color(0xFF6E5600)),
        ElementTone.wind: TonePair(Color(0xFFD3ECDF), Color(0xFF1C6644)),
        ElementTone.lumiflux: TonePair(Color(0xFFF4D6E2), Color(0xFF8C2353)),
        ElementTone.genesisFlare: TonePair(Color(0xFFF8D0C5), Color(0xFFA32A12)),
        ElementTone.neutral: TonePair(Color(0xFFE4DED7), Color(0xFF55525A)),
      },
      grounds: const {
        ElementTone.ice: ElementGround(Color(0xFFDCEAF0), Color(0xFFB9D4DF), Color(0xFF9DC0CF)),
        ElementTone.fire: ElementGround(Color(0xFFF3DFD5), Color(0xFFE2BBA8), Color(0xFFD4A08A)),
        ElementTone.electric: ElementGround(Color(0xFFDDE3F4), Color(0xFFBCC8EA), Color(0xFF9FB0DE)),
        ElementTone.ether: ElementGround(Color(0xFFEBDDF1), Color(0xFFD3B8E0), Color(0xFFC29ED4)),
        ElementTone.physical: ElementGround(Color(0xFFEEE6CC), Color(0xFFDACB98), Color(0xFFC9B676)),
        ElementTone.wind: ElementGround(Color(0xFFD9EEE3), Color(0xFFB2DBC5), Color(0xFF91CBAB)),
        ElementTone.lumiflux: ElementGround(Color(0xFFF4DCE5), Color(0xFFE5B6C8), Color(0xFFD697B0)),
        ElementTone.genesisFlare: ElementGround(Color(0xFFF6D8CF), Color(0xFFEBB2A2), Color(0xFFDF9580)),
        ElementTone.neutral: ElementGround(Color(0xFFE6E0D9), Color(0xFFD0C8BF), Color(0xFFBDB4AA)),
      },
      rabbitFxGround: const ElementGround(Color(0xFFE7DCF3), Color(0xFFCBB6E4), Color(0x2415161C)),
      // No board draws it on paper, so it takes the neutral ground.
      reShadeGround: const ElementGround(Color(0xFFE6E0D9), Color(0xFFD0C8BF), Color(0x2415161C)),
      panel: const Color(0xFFECE6E0),
      // No board draws an inset on paper, so it takes the card and its line.
      inset: const Color(0xFFF8F5F1),
      insetLine: const Color(0xFFD3CBC2),
      artworkScrim: const Color(0xA60B0C0E),
      onArtwork: const Color(0xFFC9CCD2),
      artworkLine: const Color(0xFF2A2D33),
      artworkTitle: const Color(0xFFECEDEE),
      artworkBadge: const Color(0xBF0B0C0E),
      toast: const TonePair(Color(0xFFFDFBF8), Color(0xFF1B1A18), Color(0xFFD8D0C6)),
      notification: const TonePair(Color(0xFFFDFBF8), Color(0xFF1B1A18), Color(0xFFD8D0C6)),
      notificationError: const TonePair(Color(0xFFFBEDEA), Color(0xFF1B1A18), Color(0xFFEDC6BE)),
      notificationErrorHover: const Color(0xFFECC4BC),
      notificationShadow: const Color(0x6615161C),
      downloadsScrim: const Color(0x6615161C),
      downloadsShadow: const Color(0x6615161C),
      commandSurface: const Color(0xFFF6F3EE),
      commandCurrent: const Color(0xFFFBF9F6),
      commandShadow: const Color(0x6615161C),
      noteMissing: const TonePair(Color(0xFFFBEDEA), Color(0xFF7A2A1C), Color(0xFFEDC6BE)),
      attention: const TonePair(Color(0xFFFBF1DF), Color(0xFF6B4510), Color(0xFFE8C98E)),
      attentionTile: const TonePair(Color(0xFFF4E0B8), Color(0xFF7A4600)),
      coverageWhich: const Color(0xFF5B93D6),
      hatch: const TonePair(Color(0xFFF2EDE7), Color(0xFFD3CBC2)),
      infoWash: const Color(0xFFE4EDF8),
      infoGround: const Color(0xFFEEF4FB),
      sectionSelected: const Color(0xFFF8F5F1),
      sectionHover: const Color(0xFFF2EDE7),
      grip: const Color(0xFF8A847F),
      rowLifted: const Color(0xFFFDFBF8),
      dropText: accentTone.foreground,
      chipAdded: accentTone,
      storageCategories: _storageCategories,
    );
  }

  @override
  ZenithPalette copyWith({Color? accent, Color? onAccent, Color? primary, Color? onPrimary}) => ZenithPalette(
    brightness: brightness,
    chrome: chrome,
    ground: ground,
    card: card,
    raised: raised,
    hover: hover,
    rowHover: rowHover,
    rowSelected: rowSelected,
    field: field,
    dialog: dialog,
    menu: menu,
    chip: chip,
    track: track,
    barTrack: barTrack,
    divider: divider,
    rowDivider: rowDivider,
    outline: outline,
    line: line,
    control: control,
    edge: edge,
    hoverOutline: hoverOutline,
    check: check,
    menuBorder: menuBorder,
    fieldBorder: fieldBorder,
    text: text,
    textProse: textProse,
    text2: text2,
    text3: text3,
    accent: accent ?? this.accent,
    onAccent: onAccent ?? this.onAccent,
    primary: primary ?? this.primary,
    onPrimary: onPrimary ?? this.onPrimary,
    link: link,
    selected: selected,
    amber: amber,
    red: red,
    onRed: onRed,
    redText: redText,
    windowClose: windowClose,
    blue: blue,
    overlay: overlay,
    dialogShadow: dialogShadow,
    tagChip: tagChip,
    needsPick: needsPick,
    warnTitle: warnTitle,
    faint: faint,
    folderMap: folderMap,
    featureCard: featureCard,
    featureIcon: featureIcon,
    refused: refused,
    refusedNote: refusedNote,
    refusedMap: refusedMap,
    itemWarn: itemWarn,
    badgeUpdate: badgeUpdate,
    badgeMissing: badgeMissing,
    badgeInfo: badgeInfo,
    badgeNeutral: badgeNeutral,
    elements: elements,
    grounds: grounds,
    rabbitFxGround: rabbitFxGround,
    reShadeGround: reShadeGround,
    panel: panel,
    inset: inset,
    insetLine: insetLine,
    artworkScrim: artworkScrim,
    onArtwork: onArtwork,
    artworkLine: artworkLine,
    artworkTitle: artworkTitle,
    artworkBadge: artworkBadge,
    toast: toast,
    notification: notification,
    notificationError: notificationError,
    notificationErrorHover: notificationErrorHover,
    notificationShadow: notificationShadow,
    downloadsScrim: downloadsScrim,
    downloadsShadow: downloadsShadow,
    commandSurface: commandSurface,
    commandCurrent: commandCurrent,
    commandShadow: commandShadow,
    noteMissing: noteMissing,
    attention: attention,
    attentionTile: attentionTile,
    coverageWhich: coverageWhich,
    hatch: hatch,
    infoWash: infoWash,
    infoGround: infoGround,
    sectionSelected: sectionSelected,
    sectionHover: sectionHover,
    grip: grip,
    rowLifted: rowLifted,
    dropText: dropText,
    chipAdded: chipAdded,
    storageCategories: storageCategories,
  );

  @override
  ZenithPalette lerp(ZenithPalette? other, double t) {
    if (other == null) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return ZenithPalette(
      brightness: t < 0.5 ? brightness : other.brightness,
      chrome: c(chrome, other.chrome),
      ground: c(ground, other.ground),
      card: c(card, other.card),
      raised: c(raised, other.raised),
      hover: c(hover, other.hover),
      rowHover: c(rowHover, other.rowHover),
      rowSelected: c(rowSelected, other.rowSelected),
      field: c(field, other.field),
      dialog: c(dialog, other.dialog),
      menu: c(menu, other.menu),
      chip: c(chip, other.chip),
      track: c(track, other.track),
      barTrack: c(barTrack, other.barTrack),
      divider: c(divider, other.divider),
      rowDivider: c(rowDivider, other.rowDivider),
      outline: c(outline, other.outline),
      line: c(line, other.line),
      control: c(control, other.control),
      edge: c(edge, other.edge),
      hoverOutline: c(hoverOutline, other.hoverOutline),
      check: c(check, other.check),
      menuBorder: c(menuBorder, other.menuBorder),
      fieldBorder: c(fieldBorder, other.fieldBorder),
      text: c(text, other.text),
      textProse: c(textProse, other.textProse),
      text2: c(text2, other.text2),
      text3: c(text3, other.text3),
      accent: c(accent, other.accent),
      onAccent: c(onAccent, other.onAccent),
      primary: c(primary, other.primary),
      onPrimary: c(onPrimary, other.onPrimary),
      link: c(link, other.link),
      selected: TonePair.lerp(selected, other.selected, t),
      amber: c(amber, other.amber),
      red: c(red, other.red),
      onRed: c(onRed, other.onRed),
      redText: c(redText, other.redText),
      windowClose: c(windowClose, other.windowClose),
      blue: c(blue, other.blue),
      overlay: c(overlay, other.overlay),
      dialogShadow: c(dialogShadow, other.dialogShadow),
      tagChip: c(tagChip, other.tagChip),
      needsPick: TonePair.lerp(needsPick, other.needsPick, t),
      warnTitle: c(warnTitle, other.warnTitle),
      faint: c(faint, other.faint),
      folderMap: c(folderMap, other.folderMap),
      featureCard: c(featureCard, other.featureCard),
      featureIcon: c(featureIcon, other.featureIcon),
      refused: TonePair.lerp(refused, other.refused, t),
      refusedNote: TonePair.lerp(refusedNote, other.refusedNote, t),
      refusedMap: TonePair.lerp(refusedMap, other.refusedMap, t),
      itemWarn: c(itemWarn, other.itemWarn),
      badgeUpdate: TonePair.lerp(badgeUpdate, other.badgeUpdate, t),
      badgeMissing: TonePair.lerp(badgeMissing, other.badgeMissing, t),
      badgeInfo: TonePair.lerp(badgeInfo, other.badgeInfo, t),
      badgeNeutral: TonePair.lerp(badgeNeutral, other.badgeNeutral, t),
      elements: {
        for (final tone in ElementTone.values)
          tone: TonePair.lerp(elements[tone]!, other.elements[tone]!, t),
      },
      grounds: {
        for (final tone in ElementTone.values)
          tone: ElementGround.lerp(grounds[tone]!, other.grounds[tone]!, t),
      },
      rabbitFxGround: ElementGround.lerp(rabbitFxGround, other.rabbitFxGround, t),
      reShadeGround: ElementGround.lerp(reShadeGround, other.reShadeGround, t),
      panel: c(panel, other.panel),
      inset: c(inset, other.inset),
      insetLine: c(insetLine, other.insetLine),
      artworkScrim: c(artworkScrim, other.artworkScrim),
      onArtwork: c(onArtwork, other.onArtwork),
      artworkLine: c(artworkLine, other.artworkLine),
      artworkTitle: c(artworkTitle, other.artworkTitle),
      artworkBadge: c(artworkBadge, other.artworkBadge),
      toast: TonePair.lerp(toast, other.toast, t),
      notification: TonePair.lerp(notification, other.notification, t),
      notificationError: TonePair.lerp(notificationError, other.notificationError, t),
      notificationErrorHover: c(notificationErrorHover, other.notificationErrorHover),
      notificationShadow: c(notificationShadow, other.notificationShadow),
      downloadsScrim: c(downloadsScrim, other.downloadsScrim),
      downloadsShadow: c(downloadsShadow, other.downloadsShadow),
      commandSurface: c(commandSurface, other.commandSurface),
      commandCurrent: c(commandCurrent, other.commandCurrent),
      commandShadow: c(commandShadow, other.commandShadow),
      noteMissing: TonePair.lerp(noteMissing, other.noteMissing, t),
      attention: TonePair.lerp(attention, other.attention, t),
      attentionTile: TonePair.lerp(attentionTile, other.attentionTile, t),
      coverageWhich: c(coverageWhich, other.coverageWhich),
      hatch: TonePair.lerp(hatch, other.hatch, t),
      infoWash: c(infoWash, other.infoWash),
      infoGround: c(infoGround, other.infoGround),
      sectionSelected: c(sectionSelected, other.sectionSelected),
      sectionHover: c(sectionHover, other.sectionHover),
      grip: c(grip, other.grip),
      rowLifted: c(rowLifted, other.rowLifted),
      dropText: c(dropText, other.dropText),
      chipAdded: TonePair.lerp(chipAdded, other.chipAdded, t),
      storageCategories: [
        for (var i = 0; i < storageCategories.length; i++) c(storageCategories[i], other.storageCategories[i]),
      ],
    );
  }
}
