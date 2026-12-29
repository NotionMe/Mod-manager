# CLAUDE.md — the Flutter app

Loads when working on files under `app/`. Repo-wide rules (language policy, changelog conventions) live in the [root `CLAUDE.md`](../CLAUDE.md).

This file is rules and pointers only. Every subject below has a doc in [`../docs/`](../docs/README.md) that owns its reasoning — read the relevant one before changing anything it covers.

| Doc | Owns |
|---|---|
| [`app-architecture.md`](../docs/app-architecture.md) | The layers of `lib/` — service layer, platform abstraction, the GameBanana client, markdown rendering |
| [`gamebanana-api.md`](../docs/gamebanana-api.md) | GameBanana's remote protocol. Read before writing any request — the surface is undocumented upstream, so guessing costs more than looking |
| [`downloads.md`](../docs/downloads.md) | Fetching archives — the isolate pump, resume, backpressure, the stall timeout, the background queue, Pause, the install questions that wait in Downloads, archive passwords, the Downloads panel and its sidebar badge |
| [`marketplace.md`](../docs/marketplace.md) | The native browser screens — grid, mod page, creator page, the page stack, what an install does |
| [`library-screen.md`](../docs/library-screen.md) | The Library's character view, All mods table and Updates page — character list, card, status badge, the table and its bulk actions, the coverage bar and newer files, One at a time, notes, details panel, a mod's page and its History tab, its dialogs |
| [`loadouts.md`](../docs/loadouts.md) | Saved setups of which mods are on — stored by `uid` in `loadouts.json`, never written over when unreadable; save with Undo, Apply as the whole setup, taking a character out, Add to loadout |
| [`addons.md`](../docs/addons.md) | RabbitFX, Censor Remover, HideUID, Agent Viewer and Universal Hide UI — how the right file is known, copies already in the library, which two clash, where each setting is kept, `d3dx_user.ini` |
| [`reshade.md`](../docs/reshade.md) | ReShade, the addon that isn't a mod — its files, the fixed versions and moving to a newer one, the four values in the XXMI Launcher's settings, Keep and Reset, what an install refuses, Repair, keeping filters off the UI, bans, `reshade.json` |
| [`navigation.md`](../docs/navigation.md) | Going back and forward — Alt+arrows, the mouse's side buttons, Escape, what counts as a step, why a new menu uses `EscapableMenuAnchor` |
| [`command-palette.md`](../docs/command-palette.md) | The Ctrl K palette and the title bar's search field — what it searches and in what order, why Space toggles only after an arrow key, the actions it runs and the code they share, the tag filter |
| [`notifications.md`](../docs/notifications.md) | What the app tells the user — whether to speak at all, the two levels, the kinds, the card and the stack |
| [`metadata-schema.md`](../docs/metadata-schema.md) | The sidecar file format |
| [`migrations.md`](../docs/migrations.md) | Reading data an older version wrote — every migration and tolerance; there is no `migrations/` folder and it says why |
| [`origin-tracking.md`](../docs/origin-tracking.md) | Where a mod came from — the folder as a stack of downloads, confidence model, backfill, resolve flow |
| [`metadata-autofill.md`](../docs/metadata-autofill.md) | What an install copies from a mod page |
| [`update-checks.md`](../docs/update-checks.md) | Whether a mod has a newer version |
| [`applying-updates.md`](../docs/applying-updates.md) | How an update is written over an installed mod |
| [`update-runs.md`](../docs/update-runs.md) | Every update and reinstall as a job of a run in the background, one mod's included, an addon's excepted — the jobs, the download, unpack and install lanes and their limits, the measurement behind those limits, the questions, Undo, the halt, Cancel all |
| [`importing-mods.md`](../docs/importing-mods.md) | Dropping and pasting mods — the order of the questions, the review step, Keep both, Update it (a local update and the record it leaves), Turn on after import |
| [`key-editing.md`](../docs/key-editing.md) | Edit info's in-game keys — the rows, labels in `config.json`, recording a combination, the `.ini` editor's guarantees, the `;zenith:` marker behind "Restore the author's keys", why there is no Add a key |
| [`shader-fixes.md`](../docs/shader-fixes.md) | Mods that replace the game's shaders — how their `ShaderFixes/` is copied into ZZMI's shader folder while on, and taken back out |
| [`patch-destinations.md`](../docs/patch-destinations.md) | Which mod folder a patch goes into — the signals and their measurements; ranked, never narrowed or preselected |
| [`logging.md`](../docs/logging.md) | What the app records about itself — levels, tags, the rotating file, redaction |
| [`mod-reload.md`](../docs/mod-reload.md) | Why the app does not press F10 for you — what was measured, and why the feature is removed rather than fixed |
| [`desktop-integration.md`](../docs/desktop-integration.md) | The window itself — the application id, the desktop entry, where the icon comes from, and the drawn title bar and what keeps the window resizable |
| [`launch-game.md`](../docs/launch-game.md) | The sidebar's Launch game button — the XXMI Launcher and its arguments, how each platform starts it (Wine or Proton on Linux), what it refuses, the locks that keep the screen awake while the game runs, how the app knows that the game runs, and the launch log |
| [`disk-usage.md`](../docs/disk-usage.md) | What the app is keeping on disk — Settings' Storage section's categories, apparent size vs free space, the shared directory walk, and what the reclaim may delete |
| [`deleting-mods.md`](../docs/deleting-mods.md) | Deleting a mod — the system trash on each platform, the order of the steps, the saved-versions checkbox, what happens when the trash can't take it, and the bulk Delete |
| [`first-run.md`](../docs/first-run.md) | The first-run setup — the steps per platform, the ZZMI search, the launching step and which Proton builds it shows, the library folder, bringing in mods already in ZZMI's Mods folder |
| [`configuration.md`](../docs/configuration.md) | The app's own settings, and the Settings page's sections |
| [`dev-sandbox.md`](../docs/dev-sandbox.md) | The development build's sandbox — its folder, settings kept only there, the fence on library and ZZMI folders, the setup scripts, the Claude Code deny rules |
| [`app-updates.md`](../docs/app-updates.md) | The app's own update check — at the start and by hand, what it asks GitHub, what it never does |

## How mods work

Two configured paths drive everything: `modsPath` (where mod folders live — the library) and `saveModsPath` (the game's mods folder, where links go, worked out from the configured ZZMI folder `zzmiPath`).
Activating a mod creates a link `saveModsPath/<mod>` → `modsPath/<mod>`; deactivating removes it. A mod is on only while the link of its name points at its own folder: any other link of that name reads off, is replaced when the mod is turned on (and left as it was when the new link can't be made), and is never removed by turning it off.
The app never removes a dead link on its own: the folder may be on an unmounted drive, and the mod is active again once it returns. Such a link changes only when the user turns on a mod of that name, when a mod that is on is renamed to that name while the link is dead (a working link of that name refuses the rename), or when it follows a library change to a library that has that mod ([`configuration.md`](../docs/configuration.md#changing-the-mod-library)).

One at a time is per character (`oneAtATimeProvider`, `isOneAtATime`, with Settings' `oneAtATimeDefaultProvider` as the default for agents): with it on, turning a mod on turns off the character's mods that clash with it (`modsToSwitchOff`). Every enable from the library goes through `ApiService.enableMod`, dry run first ([`library-screen.md`](../docs/library-screen.md) §10).

Characters and built-in categories (`cat_ui`, `cat_misc`) share one id namespace, stored in `ModInfo.characterId`.
Anything resolving a character from an id must handle both, plus the `unknown` placeholder.

## Development workflow

Do not rebuild for every change. Launch once with `flutter run -d linux` from this directory, then push edits into the running app via hot reload.
Use `flutter build` only for packaging/release, never for dev iteration.

In an active `flutter run` session (same terminal):

- `r` — hot reload (keeps app state). Sufficient for widget/UI edits, including localization strings and dialog layouts.
- `R` — hot restart (resets state). Needed for changes to `main()`, Riverpod providers, model classes (`ModInfo`, `KeybindInfo`), and `static`/top-level fields.
- Full relaunch for: new/changed assets in `pubspec.yaml` (l10n JSON, images), added packages, native/plugin changes, and anything under `linux/` (compiled in).

Parsed keybinds (`IniParserService`) are produced during a folder scan and cached in provider state, so after editing the parser hot restart (`R`) and re-scan.
Mod metadata/scan logic lives in services held as singletons via `ApiService`; changes there generally need `R`.

`flutter doctor`: only Flutter and Linux toolchain matter here; the Android toolchain and Chrome/web ✗ marks are expected.

System dependencies (Linux dev): the C++ toolchain (`clang`, `cmake`, `ninja`, `pkg-config`) + `gtk3`, `wayland`, `libx11` and `libxi` for building; and `7z` (Arch: `7zip`, not the older `p7zip` port) for archive imports. `7za` and `7zr` are found as a fallback but cannot read `.rar`.

Clipboard HTML (paste-as-markdown) is read natively: Linux via the GTK clipboard in the runner (`linux/runner/my_application.cc`, channel `zenith/clipboard`), Windows via `pasteboard`. No external CLI tool.

## Rules that must not be missed

Platform
- Never branch on `Platform.isX` for platform-specific behaviour in business logic. Add a method to `PlatformService` and implement it in both `LinuxPlatformService` and `WindowsPlatformService`.

The window — full reasoning in [`desktop-integration.md`](../docs/desktop-integration.md)
- The app draws its own title bar, `ZenithTitleBar`, above every page. On Wayland, hiding the system bar the wrong way breaks edge resize: never call `gtk_window_set_decorated(window, FALSE)` and never remove the runner's hidden `GtkHeaderBar`, which is what keeps the window decorated. Never set `TitleBarStyle.hidden` on Linux either: it takes away the edge that resizes.
- Only `AppWindow` (`core/app_window.dart`) calls `window_manager`.
- The application id is one string in three places: `APPLICATION_ID` in `linux/CMakeLists.txt`, the `linux/packaging/<id>.desktop` filename, and the installed icon's filename. Keep all three in sync.

Widgets
- Material widgets come from `package:material_ui/material_ui.dart`, never `package:flutter/material.dart`: the two don't share a theme.

Text — full reasoning in [`app-architecture.md`](../docs/app-architecture.md) §1
- Never write a `fontSize:` literal. Sizes are roles on `Theme.of(context).textTheme`, and `core/type_scale.dart` is the only place the scale is set. The exceptions are markdown's `MarkdownScale` and a badge sized to the icon it sits on.
- Never write a `Color(0x…)` literal in new code. Colours come from `ZenithPalette.of(context)` or the theme's colour scheme, and `core/palette.dart` is the only place one is defined. Screens not yet rebuilt for v3 still hold literals; they go when the screen is rebuilt.

Shader fixes — full reasoning in [`shader-fixes.md`](../docs/shader-fixes.md)
- Never overwrite or delete a file in ZZMI's shader folder that the app did not place. An enable whose target is taken is refused whole.
- What the app placed is recorded in `<appData>/shader_fixes.json`, never in the sidecar.

Addons — full reasoning in [`addons.md`](../docs/addons.md)
- Only the jobs in `services/addons/` change an addon's own files, since only they put its settings back. A write of a mod's files that waited in a queue or for an answer checks `addonOfMod` right before it. The sidecar is written as for any mod.
- Never write `d3dx_user.ini` except through `editD3dxUserIni`: while the game runs ZZMI writes the whole file itself, and a change made then is lost.
- Never write the XXMI Launcher's settings except through `LauncherConfig.write`, and only while the launcher and the game are closed. Zenith never signs the list of libraries ([`reshade.md`](../docs/reshade.md) §4).
- Never bundle ReShade, its filters, REST or the UI list, not even as a test fixture, and never run ReShade's installer. Zenith deletes or overwrites only what it placed in `ZZMI/ReShade`.

Sidecars — full reasoning in [`metadata-schema.md`](../docs/metadata-schema.md) §2
- Every read-then-write of a sidecar runs inside `lockSidecar`, and a locked section never takes the lock again: it is not re-entrant, so a nested call hangs with no error.

Characters
- Name detection is `detectCharacter` in `utils/zzz_characters.dart`: names are matched whole-word before substring, and within each pass an agent's own names and aliases before any member's, longest first. Adding a character is a roster entry there and a portrait in `assets/characters/`. Adding a member is a roster entry, plus its portrait in `assets/characters/` only when it has one (a member with a portrait also sets `hasPortrait`). Nothing else holds names.
- `assets/characters/<name>.png` is spelled in exactly two places, `CharacterAvatar.assetPathFor` for an agent and `CharacterAvatar.memberAssetPathFor` for a member. Each returns null when there is no portrait, and that check must run before an `Image` is built.
- Never derive a character from `detectCharacterId(name)` as a fallback — it is a substring guess, and "Zhao Nicole" resolves to Nicole.

Claims the UI may make
- An archive md5 match is a matching key, never an integrity claim — never render a match as "verified".
- An update rewrites a mod folder in place: snapshot first, then everything but the sidecar is deleted and the new version written, with a recorded patch put back on top. The folder is never moved or replaced, and nothing decides which old files to keep ([`applying-updates.md`](../docs/applying-updates.md)). Taking a patch out follows the same snapshot-first rule.
- A mod folder is a stack of downloads (`origin.downloads`, bottom-most first); position is the role, never a separate stored flag ([`origin-tracking.md`](../docs/origin-tracking.md)).
- An `InstalledFileRole` we do not recognise resolves to `replaced`, never `added`.
- A layer's kept version of a file is renamed, never stored under its real name — files kept in `.zenith/layers/` take a `.orig` suffix ([`applying-updates.md`](../docs/applying-updates.md) §5).
- An update is applied only by a run the user started, from a press that names the mods and the files they picked. An addon's Update is a press of its own and picks its file by a fixed rule ([`addons.md`](../docs/addons.md) §2). Automatic updating, with no press, is refused rather than unbuilt; checking is automatable and opt-in ([`applying-updates.md`](../docs/applying-updates.md) §7, [`update-runs.md`](../docs/update-runs.md) §3, [`update-checks.md`](../docs/update-checks.md) §5.1).
- Guesses may inform, never drive. A suggestion is never preselected, and nothing but a checksum match ever reaches `exact`.
- The app never presses F10 for the user — built, measured, removed ([`mod-reload.md`](../docs/mod-reload.md)).

Notifications — full rules in [`notifications.md`](../docs/notifications.md)
- Never call `ScaffoldMessenger`. `context.notify.<kind>(…)` is the only way.
- A change the user can see reports only its failure; a change they cannot see may report its success.
- Every notification is `title` = what happened, `body` = what it happened to. Both required. An update run's Done and failure cards are the one exception, the mod in the title ([`notifications.md`](../docs/notifications.md) §2).
- The kind is the only thing a call site decides — colour, icon and duration come from it in one place. The one exception is `stays`, which keeps a warning until it is closed.

Diagnostics — full rules in [`logging.md`](../docs/logging.md)
- Never `print` or `debugPrint`. `final _log = Logger('<tag>')` at the top of the file; `avoid_print` is on and `test/no_prints_test.dart` catches the other one.
- Message says what happened, fields say what it happened to. No interpolated values in the message, and an exception goes in `error:`, never in the string.
- Never pre-censor a path — redaction runs at the sink, on the rendered line.
- Mutations are itemised, reads are not: a symlink logs a line, a 71-mod scan at most one.

Timeouts
- Download timeouts are stall timeouts, never a total duration. A legitimate transfer over a degraded CDN node runs ~25 minutes and must be allowed to.

## State

`utils/state_providers.dart` is the central registry — add global state there, not ad-hoc.
Two exceptions: `utils/marketplace_providers.dart` holds the marketplace's browsing session, which is one screen's state rather than the app's, and `utils/addon_providers.dart` holds which mods are addons, the job running on each, their pages and ReShade's state.
`modsProvider` is the whole library, addons included. A screen that shows, counts, switches or updates mods reads `ordinaryModsProvider`, which leaves them out.

Widgets and dialogs reach `ModManagerService` through `modManagerServiceProvider`, never `ApiService.getModManagerService` — the provider is the one seam a test overrides.
A flow that outlives its widget reads it through the app's `ProviderContainer`, since a `WidgetRef` throws once its widget is gone.

The library is `libraryProvider` and belongs to no screen. It owns the scan; `modsProvider` is its plain-list view, `installedModsIndexProvider` derives from it, and so does the Library's character list (`libraryGroupCountsProvider`, `currentCharacterSkinsProvider`).
So: whoever changes a mod folder invalidates `libraryProvider`, never only something derived from it — invalidating the index alone rebuilds it from the same cached scan.
One walk of the folder at a time: a `rescan()` during a running scan waits for it and then walks once more, since the running one may predate the caller's change. A scan never overwrites an edit (`put`) or an invalidate that came in while it was walking; it walks again instead, until a walk ends with nothing come in. The read an invalidate starts does the same, rather than keeping the edit's list.
The sidebar's pages (`AppDestination`) are keyed `AnimatedSwitcher` children with no keep-alive, so the inactive page's `State` is disposed and nothing a page owns may be the only copy of something another surface needs.
A provider in the root container is not disposed with it, which is how the Storage section's scan survives leaving Settings without a host widget.
A question asked mid-install reads the disk instead — nothing has invalidated anything yet (`test/modal_freshness_test.dart`).

Work that outlives the press that started it must not be owned by a tab. Its `BuildContext` dies on the next tab switch, silently and mid-await.
Mount a host above the switcher instead — `DownloadQueueHost` in `main.dart` is the pattern, and `downloads.md` §8 is why.

Riverpod's own retry is off (`noProviderRetry`): a load that failed stays failed until the user asks again. A provider's `.future` throws the failure itself, while `ref.watch(provider)` on a failed one and `requireValue` throw it inside a `ProviderException`.

## Localization

Custom JSON i18n (not ARB/gen-l10n). Strings live in `assets/l10n/en.json` and `uk.json` as nested objects; look up with `context.loc.t('navigation.mods')`.
`localeProvider` holds the active locale; English and Ukrainian are supported.

A missing key renders as the raw dotted path, with no exception. Both files must stay at exact parity — `test/l10n_keys_test.dart` enforces that, plus `_single`/`_plural` and `_title`/`_body` sibling pairs, and fails on a key nothing in `lib/` uses.
Keys built by interpolation are invisible to that test; register their prefix in `interpolatedKeyPrefixes`. A key picked by a ternary or held in a record is found by its scan of every key-shaped string in `lib/`.
The test checks code against the JSON files, never the reverse: a key left behind by deleted UI passes. When removing UI, diff the files' keys against the `loc.t('…')` literals in `lib/` too.

Caveat copy ("possibly outdated", "a best guess, not a guarantee") is the feature, so it is a translated key, never English interpolated into a sentence.

A counted string goes through `loc.plural(base, count)`, never a hand-written `count == 1 ? _single : _plural` — English has two plural forms and Ukrainian three. `l10n/plural_rules.dart` owns the rule.
- `_few` is optional and exists only in `pluralFewLocales`; a locale without one falls back to `_plural`.
- `_single` is not "exactly one" — Ukrainian reaches it at 1, 21, 31, 101, so one whose `_plural` names a count must name one too: "1 mod" or "this mod" is wrong at 21.

Much of the codebase still has legacy Ukrainian comments and strings. Per the root `CLAUDE.md`, write all new and edited code in English regardless.

## Testing

A test makes its container with `testContainer` (`test/support/test_container.dart`), never `ProviderContainer`: it has the app's retry setting, and lets a test replace what its harness overrides.

Widget tests need `test/support/localized_harness.dart`, never a plain `MaterialApp`. `AppLocalizations.delegate` loads its JSON from the asset bundle asynchronously, and `pumpAndSettle` does not wait for real async I/O —
it returns once no frames are scheduled, long before a bundle read finishes, so the result renders an empty box forever with no exception and every assertion passes vacuously.
The harness preloads via `runAsync`; call `expectBuilt(...)` after pumping so that failure can never be silent. The same trap applies to `Image.asset`: assert about the `AssetImage`'s `assetName`, never about pixels.

Dialogs that write must take a seam. `ApiService` is static and lazily builds a `ConfigService` against the developer's real `<appData>/config.json`; `test/flutter_test_config.dart` makes that throw, and `test/support/temp_library.dart` installs a real library in a temp directory instead — these flows are the file writes. A `LoadoutStore`, `AddonStore` or `ReShadeStore` with no path throws the same way, so a test overrides `loadoutStoreProvider`, `addonStoreProvider` or `reShadeStoreProvider` with one over a temp directory; `TempLibrary.overrides` has the last two.

Build a rule on a real captured API response, never a hand-written mock: real profiles carry the null `_sVersion`s and contradictory fields that change a design, and a tidy fixture makes a wrong rule look right.
Pin a surprising upstream fact as a canary test (every live character category maps to a roster id; listings carry `_sInitialVisibility`), so its disappearance fails a test rather than the UI.

Press a handler that touches files with `tapWithIo`: a `testWidgets` body runs in a fake-async zone that never turns the real event loop, so the handler never resumes and its dialog is never built. Only `runAsync` turns it.

## App-data locations

`PathHelper.getAppDataPath()`: Linux `~/.local/share/zenith`, Windows `%APPDATA%\zenith`.
Holds `config.json`, `shader_fixes.json`, `loadouts.json`, `addons.json`, `reshade.json`, `mod_images/`, `downloads/`, `backups/` and `logs/`.

A development build uses `<root>/app-data` instead. The root is `~/.local/share/zenith-dev` (Linux, `$XDG_DATA_HOME/zenith-dev` when set) or `%APPDATA%\zenith-dev` (Windows), and also holds `library/` and `XXMI/` ([`dev-sandbox.md`](../docs/dev-sandbox.md)).
