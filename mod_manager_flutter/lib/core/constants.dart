import 'package:flutter/foundation.dart' show kReleaseMode;

/// Constants for the application
class AppConstants {
  // Private constructor to prevent instantiation
  AppConstants._();

  /// The app version, kept in sync with `pubspec.yaml`'s `version:`.
  ///
  /// Single source for everything that has to *say* the version: the badge in
  /// the UI and the `User-Agent` we send to GameBanana. Bumping the release
  /// means updating this alongside `pubspec.yaml` — see CLAUDE.md's checklist.
  static const String appVersion = '3.0.0';

  /// What we identify ourselves as on every outbound request — the JSON client,
  /// the file downloader and the preview-image fetcher alike. One string, so a
  /// version bump can't leave one of them claiming the old release.
  static const String httpUserAgent = 'Zenith/$appVersion';

  /// The app's repository: the Source code link, the base of the issue and releases pages, and the owner and name the
  /// app's update check asks GitHub about (`docs/app-updates.md`).
  static const String repositoryUrl = 'https://github.com/RalkeyOfficial/zenith';

  /// What About's License opens.
  static const String licenseUrl = '$repositoryUrl/blob/main/LICENSE';

  /// The page for a user whose mod can't be saved: a full drive, or a file another program holds open.
  /// It opens as it was at this version's release tag, so it describes the app the user has. A development build is ahead
  /// of the tag its version names, so it opens the one on `main`.
  static const String cantSaveGuideUrl =
      '$repositoryUrl/blob/${kReleaseMode ? 'v$appVersion' : 'main'}/docs/cant-save-a-mod.md';

  /// What Launch game passes the XXMI Launcher until the user edits it: start the game with ZZMI and no launcher
  /// window (`docs/launch-game.md`).
  static const String defaultLaunchArguments = '--nogui --xxmi ZZMI';

  /// Zenless Zone Zero's game id on GameBanana. Every remote request is scoped
  /// to it: <https://gamebanana.com/games/19567>.
  static const int gameBananaGameId = 19567;

  /// GameBanana's "Character Skins" root category for ZZZ.
  ///
  /// Its children are effectively the live character roster, which is what
  /// the marketplace's character filter is built from — fetched at runtime
  /// rather than hardcoded, because new characters arrive with every game patch.
  /// Note the local roster in `utils/zzz_characters.dart` carries **no**
  /// GameBanana ids, so it cannot substitute for this list as a filter source.
  static const int gameBananaCharacterSkinsCategoryId = 30305;

  // UI Scaling
  static const double minScale = 0.8;
  static const double maxScale = 1.5;
  static const int scaleSteps = 7;

  // UI Dimensions
  static const double tabBarTopPadding = 25;
  static const double tabBarWidth = 300;
  static const double tabBarHeight = 42;
  static const double tabBarBorderWidth = 3;

  // Character Card Dimensions
  static const double characterCardWidth = 50;
  static const double characterCardHeight = 50;
  static const double characterCardBorderWidth = 2;
  static const double characterCardBorderWidthSelected = 3;
  static const double characterCardBorderWidthHover = 4;
  static const double characterCardBlurRadius = 12;
  static const double characterCardSpreadRadiusSelected = 2;
  static const double characterCardSpreadRadiusHover = 3;
  static const double characterCardMarginRight = 12;

  // Mod Card Dimensions
  static const double modCardWidth = 320;

  /// Width to decode mod cover images at, for [modCardWidth]-wide cards.
  ///
  /// 2× the card so it stays sharp on a hi-DPI display, and **far** below what
  /// these files actually are. `ImageCache` is bounded by *decoded* bytes (100 MiB
  /// by default), and a cover is a full screenshot: measured on a real library,
  /// 49 covers came to **213 MB decoded at native size** — over twice the limit,
  /// with single images at 14 MB, so about seven cards could evict everything else.
  ///
  /// That cache is shared with the marketplace's network thumbnails, so covers
  /// decoded at native size would flush them on opening the Library, and the
  /// marketplace would download every preview again. Decoding at display size
  /// takes those same 49 covers to roughly 5 MB.
  ///
  /// Also the width of the thumbnail an import writes beside a cover
  /// (`services/cover_thumbnail.dart`), so a card that reads the thumbnail
  /// decodes exactly what it would have decoded from the original, without
  /// reading the original.
  static const int modCardDecodeWidth = 640;

  /// Width to decode a mod cover at when it is a **list row thumbnail** rather
  /// than a card.
  ///
  /// Same argument as [modCardDecodeWidth] and it bites harder here: a picker
  /// scrolling a whole library decodes far more covers than a grid of cards
  /// does, at a fraction of the size. 2× a 48px row.
  static const int modThumbnailDecodeWidth = 96;
  static const double modCardBorderRadius = 12;
  static const double modCardBorderWidthActive = 2;
  static const double modCardBorderWidthInactive = 1;
  static const double modCardBlurRadiusActive = 12;
  static const double modCardBlurRadiusInactive = 8;
  static const double modCardSpreadRadiusActive = 1;
  static const double modCardPadding = 16;
  static const double modCardImageHeight = 280;

  // Drag and Drop
  /// How far a pressed card moves before it is picked up; less, and the press is a click.
  static const double dragStartDistance = 8;
  static const double dragFeedbackOpacity = 0.35;

  // Colors
  static const int primaryColor = 0xFF0EA5E9;
  static const int secondaryColor = 0xFF06B6D4;
  static const int activeModBorderColor = 0xFF6366F1;
  static const int activeModCountColor = 0xFF10B981;

  // Animation Durations
  static const Duration defaultAnimationDuration = Duration(milliseconds: 300);
  static const Duration fastAnimationDuration = Duration(milliseconds: 150);
  static const Duration slowAnimationDuration = Duration(milliseconds: 500);

  // Debounce delays
  static const Duration modToggleDebounceDelay = Duration(milliseconds: 200);
  static const Duration characterSelectionDebounceDelay = Duration(milliseconds: 100);
  static const Duration modeSwitchDebounceDelay = Duration(milliseconds: 100);

  // Layout Spacing
  static const double defaultPadding = 16;
  static const double smallPadding = 8;
  static const double tinyPadding = 4;
  static const double defaultMargin = 12;
  static const double smallMargin = 6;

  // File Names
  static const List<String> imageFileNames = [
    'Preview.png',
    'preview.png',
    'thumbnail.png',
    'icon.png',
  ];

  /// The extensions of the files taken as pictures, lower-cased with their dot.
  static const Set<String> imageExtensions = {'.png', '.jpg', '.jpeg', '.webp', '.gif', '.bmp'};

  // Paths (note: assetsCharactersPath is relative to Flutter assets bundle)
  static const String assetsCharactersPath = 'assets/characters/';
  static const String assetsIconPath = 'assets/icon.png';
  // Note: For mod_images path, use PathHelper.getModImagesPath() instead
  // of a hardcoded constant, as it needs to work in different environments
  static const String configFileName = 'config.json';

  // Per-mod metadata, stored inside each mod's own folder so it travels with
  // the mod (shareable, rename-safe). Layout: <mod>/.zenith/metadata.json,
  // <mod>/.zenith/images/* and, beside each imported image, its
  // card-sized copy under <mod>/.zenith/thumbnails/*.
  static const String modMetadataDirName = '.zenith';

  /// What [modMetadataDirName] was called up to 2.2.2 (`docs/migrations.md`). A library, a shared folder or a saved
  /// version can still bring one.
  static const String oldModMetadataDirName = '.zzz-mod-manager';

  /// Whether [name], an entry directly in a mod folder, is the app's own folder and no part of the mod, in any letter
  /// case.
  static bool isModMetadataDir(String name) {
    final lower = name.toLowerCase();
    return lower == modMetadataDirName || lower == oldModMetadataDirName;
  }

  static const String modMetadataFileName = 'metadata.json';
  static const String modMetadataImagesDirName = 'images';
  static const String modMetadataThumbnailsDirName = 'thumbnails';

  // Window dimensions
  static const double minWindowWidth = 800;
  static const double minWindowHeight = 500;
  static const double defaultWindowWidth = 1400;
  static const double defaultWindowHeight = 900;
}
