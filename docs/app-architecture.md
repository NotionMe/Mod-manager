# App architecture: the layers of `lib/`

How `app/lib/` is put together, and the parts that every screen uses.

| To read about | Go to |
|---|---|
| Which folder holds what, and where the pages live | [§1](#1-layers) |
| Text sizes, colours and buttons | [Text](#text), [Colours](#colours), [Buttons](#buttons) |
| How descriptions are drawn | [§2](#2-markdown-rendering) |
| The services, the bundled 7-Zip, Linux and Windows | [§3](#3-the-service-layer) |
| Who owns the library, and when it is read again | [The library](#the-library-is-a-provider-and-the-root-of-everything-about-it) |
| The code that talks to GameBanana | [§4](#4-the-gamebanana-client-servicesgamebanana-serviceshttp) |

Not here: GameBanana's own API ([`gamebanana-api.md`](gamebanana-api.md)), and everything with a doc of its own ([`README.md`](README.md) lists them). The rules that must never be missed are in [`CLAUDE.md`](../app/CLAUDE.md).

---

## 1. Layers

| Where | Holds |
|---|---|
| `main.dart` | The start of the app and `MainScreen`: the sidebar, the page in view and the status bar |
| `screens/` | The pages, dialogs and their parts |
| `services/` | Everything the app does that isn't drawing |
| `models/` | The data |
| `utils/state_providers.dart` | The app's state, as Riverpod providers. New state for the whole app goes here |
| `core/` | Sizes, colours, buttons and constants. `AppConstants.appVersion` is what the app and its requests to GameBanana say as its version |

**The title bar is above every page**, in `MaterialApp.builder` (`AppFrame`), the first-run screen included, since nothing else can move the window ([`desktop-integration.md`](desktop-integration.md)).

**A page is thrown away when the user leaves it.** `destinationProvider` says which page is shown, and nothing keeps the others alive. So a page may never hold the only copy of something that another part needs. The library is the main case ([§3](#the-library-is-a-provider-and-the-root-of-everything-about-it)).

Characters, All mods and Updates are one page with three views, so moving between those keeps it ([`library-screen.md`](library-screen.md) §1).

### Text

**Every text takes its size from the theme, never from a `fontSize:`.** A size written in a screen isn't seen when the scale changes, and the screen slowly drifts away from the rest. `core/type_scale.dart` is the one place with sizes. Markdown has a scale of its own (`MarkdownScale`, [§2](#2-markdown-rendering)), and a badge may be sized to the icon it sits on.

- `bodyMedium` is text to read, `bodySmall` explains it, and `labelSmall` is for a badge or a counter. `ZenithType` has the few styles that Material has no name for, such as file paths and keys.
- **Text inside a button or chip uses that part's own style.** The theme's styles carry a colour of their own (`inherit: false`), so another one would replace the button's text colour.
- **The fonts come with the app**, one file per weight. The app never fetches a font, and a variable font doesn't follow `FontWeight`. Each font's licence is registered in `core/font_licenses.dart`.
- **Emoji, Chinese and Japanese come from the system**, by the names in `kFallbackFonts`. The emoji font is first, since the Chinese ones have some emoji without colour. With the app in Ukrainian, a Linux system may otherwise answer with an old bitmap font that Flutter draws as boxes. A system without any of these fonts still picks one itself, and so does Windows.
- Tests draw with the app's own theme, so a layout test measures the real text.

### Colours

**Every colour comes from `ZenithPalette.of(context)` or the theme's colour scheme, never from a `Color(0x…)`.** `core/palette.dart` defines them, for the dark and the light ground and each accent. `core/app_theme.dart` builds the theme.

- **Colours on top of a mod's picture are the same in both themes** (`artworkScrim`, `onArtwork` and the like), since the picture is.
- **On the light ground the accent has two forms.** Text, icons and the focus ring use one dark enough to read (`primary` in the colour scheme). The main button has fills of its own, from the `ButtonStates` board.
- **The Paper accent only fills the main button and a chosen chip**, and is violet everywhere else ([`configuration.md`](configuration.md) §5).
- **The user's own accent can be any colour**, so `ZenithPalette.readable` finds the shade of it that reads at 4.5:1 on each ground. Every other shade the palette needs is mixed from that one.
- **The switch is the app's own** (`ZenithSwitch`), since Material's can't change its size.

### Buttons

**The theme draws hover, press, working and focus for every button**, as the `ButtonStates` board has them (`core/button_feedback.dart`). A screen only has to keep out of the way:

| When a style sets | Also do | Otherwise |
|---|---|---|
| A foreground colour, with `styleFrom` | `overlayColor: Colors.transparent` | Material's own ink shows, and the app's feedback doesn't |
| A `shape` | Pass it through `pressShape`, or use `smallButtonStyle` | Only the label shrinks when pressed, and not the button |

**Why it isn't Material's own ink.** That fades in over 200 ms, and starts from the button's `pressed` state. In a scrolling list this comes 100 ms late or only at the release, so a quick click would show nothing. The app starts at the pointer's press.

**Why the shape shrinks, and not the button.** A theme can't put a transform around a button. Material paints the fill and the border from the shape, so the shape is what the app can scale.

Three kinds of button differ:

- **A `SegmentedButton`** passes only part of a style on to its segments, so it uses Material's highlights in the same colours.
- **Get started in the first run** has a press of its own on its board, so it turns the shared one off (`press: false`).
- **A notification's buttons** have a hover fill of their own, so they turn the shared one off (`hover: false`).

#### A button that is waiting

**A button that waits for the disk, the network or the game shows that itself**, through `WorkingAction` (`core/button_working.dart`). Its action wraps the wait in the `WorkSpan` it is given.

- **The spinner takes the place of the label.** On a button whose icon is a `WorkingIcon`, it takes the icon's place and the label stays.
- **A question comes first, outside the span.** Waiting for the user isn't work.
- **It shows after 200 ms and then for at least 500 ms**, so that a short wait doesn't flicker. The result isn't held back for it.
- **Only the button that was pressed shows it.** While a check runs, the other check buttons are off.
- **When the wait is over and the action still has work to do, the button is off.** One that looks ready and ignores a press would seem broken.
- **A button that hands its work to the download queue doesn't need it**, since it is done at once.
- **Launch game draws its own wait**, from the state of the game, which goes on after the press is done ([`launch-game.md`](launch-game.md#whether-the-game-is-running)).

#### The keyboard's focus ring

**The ring shows only for the keyboard.** A click hides it, and the next key brings it back, unless that is only a modifier such as Shift (`KeyboardFocusHighlight`). Flutter alone doesn't do this for a mouse on a desktop: a click leaves the focus where Tab put it, and the ring would stay there.

**It is drawn in the nearest `Overlay`, on top of the page.** A button with this feedback clips to its own shape, which would cut the ring off, and a screen that sets a border would replace it. A few things follow:

- The ring is clipped to every scroll view that the button is in.
- A button can move without knowing it, so its place is measured again after each frame while the ring shows. That asks for no extra frames.
- The ring can outlive its button by a frame, so the place is read from the button's render object. Looking it up through the element throws by then.
- **A button that may have no `Overlay` above it sets the ring as its own border** (`focusRingOr`, with `clipBehavior: Clip.none`), as a notification's buttons do. A `SegmentedButton` goes in a `KeyboardFocusRing`.

## 2. Markdown rendering

**`utils/markdown_style.dart` is the only place that says how markdown looks.** Every description is drawn through `utils/markdown_description.dart`, which uses it. A second style sheet anywhere is a bug.

It works around the library in two places that look like mistakes:

- `fitContent` has to be `false`, or every block becomes as narrow as its text.
- A code block takes over the background of inline `code`, unless it is given a `syntaxHighlighter`.

**Empty lines keep their height.** GameBanana's authors write a new paragraph as `<br><br>`, and space things out with more of them. Markdown would make six as tall as two. So there are two sizes: `blockSpacing` between any two blocks, and `pPadding` to bring a paragraph up to a whole empty line.

## 3. The service layer

| Service | Does |
|---|---|
| `ModManagerService` | Everything about mods: reading the library, making and removing links, importing, finding characters, hotkeys |
| `ConfigService` | The settings ([`configuration.md`](configuration.md)) |
| `ApiService` | A shortcut to both for the screens: the settings, and turning mods on and off. In spite of its name it makes no requests |
| `IniParserService` | Lists the `.ini` files that ZZMI loads from a folder, and reads the hotkeys from them ([`library-screen.md`](library-screen.md) §12) |
| `ArchiveService` | Unpacks archives: `.zip` by itself, and `.rar`, `.7z` and a zip with a password with 7-Zip |

**Reach `ModManagerService` through `modManagerServiceProvider`, never through `ApiService.getModManagerService`.** A test replaces the provider to give a screen a library of its own, and a call around it wouldn't see that. Work that outlives its screen reads the provider from the app's `ProviderContainer`, since a `WidgetRef` throws once its widget is gone.

GameBanana is reached through a provider too, since a static service can't be given a fake connection.

Nothing here tells the running game to reload its mods, and [`mod-reload.md`](mod-reload.md) says why.

### The bundled 7-Zip

**The portable builds bring their own 7-Zip.** Most mods on GameBanana are `.rar` or `.7z`, and a portable build can't count on one being installed.

**The bundled one is used first** (`ArchiveService._locateBundled7Zip`), from the app's folder or a `tools/` in it. After that comes one on the system: `7z`, `7za`, `7zr` on Linux, and `7z` or `7-Zip\7z.exe` in Program Files on Windows.

- **Never bundle `7za`.** It is a smaller build that can't read `.rar`, so it would be found, run, and fail on just the files it is there for. The same goes for `7zr`, and for the `7za` in Arch's `7zip` package.
- **Windows ships `7z.exe` with its `7z.dll`**, from the normal installer.
- **Linux ships `7zzs`**, which needs no libraries from the system. A portable build doesn't know which ones are there. It is 3.6 MB, against 2.9 MB for `7zz`.
- **The version is fixed in both workflows** (`build-linux.yml`, `build-windows.yml`), since 7-zip.org has no address for "the latest". Both builds fail when the 7-Zip can't read `.rar` (`Rar5`).
- **Its licence (LGPL) is next to it**, as `tools/7-Zip-License.txt`.

No Dart package does this: `archive` can't open a `.7z` or a `.rar`, `rar` doesn't work on Linux or Windows, and `unrar` reads only `.rar`.

Not checked in a finished build. The Linux download was run by hand and lists `Rar5`; the Windows step and the installer's part haven't been run.

### The platform abstraction

**What the app does differently on Linux and Windows goes behind a method on `PlatformService`.** `PlatformServiceFactory.getInstance()` gives the one for this system. Never test `Platform.isX` in new code: add a method, and write it for both. Only the search for a system 7-Zip, the app data path and the log test it themselves.

Among other things, it makes the links that turn mods on (plain symlinks on Linux), compares paths, finds ZZMI and Wine, starts the game and looks whether it or the XXMI Launcher runs ([`launch-game.md`](launch-game.md)), measures free space, opens folders and web pages, and moves mods to the trash ([`deleting-mods.md`](deleting-mods.md) §2).

#### Links on Windows

**A mod is turned on with a symlink, or with a junction when Windows refuses the symlink for want of rights**, which it does without Developer Mode. Any other failure is reported as it is. A symlink that fails on a drive with exFAT, for example, would otherwise be hidden behind a junction.

**A mod on a network folder needs Developer Mode.** A junction can only lead to a local folder, so the link is refused and the old one stays (`NetworkLinkRefused`). It is the only link failure that is thrown and not answered with `false`, so that the user can be told what to do. Every place that turns a mod on says it, and so does a change of library.

- **Links go through Windows' own functions, never through `cmd`**, which would read `&`, `^` or `%` in a folder's name as a command. "Open folder" goes through `ShellExecuteW`, since `explorer.exe` splits a path at a comma.
- **Paths can be longer than 260 characters** (`longPathForm`). A symlink's target is written plainly where it fits, since that is the text Explorer shows.
- **A symlink is tried again without its "no admin rights needed" flag only when Windows doesn't know that flag** (Windows 10 before build 14972).
- **A mod on a mapped drive is linked by its network name and not by the drive's letter.** The game is started with admin rights and may not see the user's letters. When the name can't be read, the letter is used and logged. Paths are compared in the same way, so such a link still counts as the mod's own.
- **Dart leaves the `\\` off when it reads such a link back**, and the app puts it back.

The calls are in `services/windows/`, behind `WindowsLinkCalls` and `WindowsTrashCalls`, so that the logic can be tested on Linux with a fake. Not yet run on Windows.

### Pure units beside the services

**These hold rules, and touch no file or network themselves, so the rules can be tested on their own.** Each has a doc with its reasons.

| Unit | Answers | Doc |
|---|---|---|
| `installed_mods_index.dart` | Do I already have this mod or file? | [origin-tracking](origin-tracking.md) §9 |
| `origin_status.dart` | What may a card's status mark show? | [origin-tracking](origin-tracking.md) §4 |
| `origin_summary.dart` | What is recorded already, and how surely? | [origin-tracking](origin-tracking.md) |
| `origin_resolution.dart` | Which published file is probably yours? | [origin-tracking](origin-tracking.md) |
| `bulk_resolution.dart` | The same for a whole library | [origin-tracking](origin-tracking.md) §7 |
| `update_check.dart` | Is there a newer version, and how sure is that? | [update-checks](update-checks.md) |
| `bulk_update_check.dart` | The same for a whole library, 50 mods to a request, through functions it is given | [update-checks](update-checks.md) |
| `metadata_autofill.dart` | What may an install copy from a mod's page? | [metadata-autofill](metadata-autofill.md) |
| `palette_search.dart` | What does the command palette find, and in what order? | [command-palette](command-palette.md) |

Two parts next to them do touch the disk: `update_apply/` and `backup/` write and undo an update ([applying-updates](applying-updates.md)), and `folder_contents.dart` lists a mod's folder for patch detection and for updates, so that they all compare the same thing. It always leaves out `.zenith/`, since a patch would look complete if the app's own pictures counted as its files.

`addons/` does the jobs on the addons that are mods ([addons](addons.md)), and `addons/reshade/` those on ReShade, the XXMI Launcher's settings included ([reshade](reshade.md)). Both run through `addon_work.dart`, which allows one job at a time for each addon.

### The library is a provider, and the root of everything about it

**`libraryProvider` reads the library and holds it: every mod, once.** Everything else about the library is worked out from it, so a change made on one page shows on all of them. `modsProvider` is the plain list for code that can't wait, and `installedModsIndexProvider` knows what is installed.

**`ordinaryModsProvider` is that list without the addons ([addons](addons.md))**, and what shows, counts, switches or updates mods reads it: the character list, All mods, Updates, the loadouts. Code that is about folders reads `modsProvider`, such as finding one mod by its id or checking whether a name is taken.

**Three rules. Breaking one gives a wrong answer and no error:**

- **No screen holds the library.** Its page is gone while the user is in Browse, which is just when mods are installed. A question about where a patch should go would then miss the mod that arrived a minute ago.
- **Whoever changes the folder invalidates `libraryProvider`**, never only something built from it. `ref.invalidate(installedModsIndexProvider)` alone works everything out again from the old list.
- **A question asked during an install reads the disk** and not the provider, since nothing has been invalidated yet. That is where a patch goes (`test/modal_freshness_test.dart`), and the sibling preview.

**Reading again is cheap, so don't design around it.** The app does it every time the user returns to the window. Measured on made-up libraries of 100 files a mod, in a debug build:

| Mods | First time | After that | Longest hold on the window |
|---|---|---|---|
| 100 | 70 ms | 30 ms | 5 ms |
| 300 | 220 ms | 92 ms | 15 ms |
| 1000 | 700 ms | 310 ms | 50 ms |

`installedModsIndexProvider` adds less than 1 ms.

- **Hotkeys are read on another isolate** (`readKeybinds`). The first time, every `.ini` is parsed, and that would freeze the window for about 0.4 seconds at 1000 mods.
- **A rescan that finds nothing new changes nothing**, so the grid isn't drawn again. It compares whole `ModInfo` values ([`library-screen.md`](library-screen.md) §4).
- **A `rescan()` never runs next to another scan.** It waits for the one that is running and then scans once more, or joins one that started in the meantime. The running one may have read the folder before the caller's change. `rescan()` returns when the result is there, since that is what the caller reads next.
- **A scan never overwrites a newer change.** A rename or a delete puts its result in the list directly (`put`), and an install invalidates it, which starts a new scan at once. A scan that was already running then is thrown away, and the folder is read again until nothing has come in between.
- **A development build skips a mod whose folder leads outside the sandbox**, and logs it ([`dev-sandbox.md`](dev-sandbox.md)).

## 4. The GameBanana client (`services/gamebanana/`, `services/http/`)

**`GameBananaClient` is the only way to ask GameBanana something.** It only reads, and only JSON; downloading a file is [`downloads.md`](downloads.md). Get it from `gameBananaClientProvider` and never make one, since all of them have to share the cache. Read [`gamebanana-api.md`](gamebanana-api.md) before writing a request.

**One method per endpoint, and nothing else:** `browseMods`, `searchMods`, `topSubs`, `modProfile`, `modsMulti`, `modUpdates` and `categories`. That keeps the work small when the API changes. Two things that look forgotten aren't:

- **A mod's files come with `modProfile`** (`GbMod.files`, `archivedFiles`). A call of their own would ask twice for the same thing.
- **A link is turned into an id in `utils/gamebanana_url.dart`**, outside the client. The scan needs that without a connection ([`origin-tracking.md`](origin-tracking.md#3-the-offline-backfill)). A `/dl/<id>` link has the id of a file, so it gives no mod.

| Part | Does |
|---|---|
| `HttpTransport` | The one connection to the network for JSON. Tests replace it and never go online. It is built on `package:http`, which has no way to switch certificate checks off |
| `ImageFetcher` | Fetches a small picture. It answers `null` on any failure: a gallery with one picture less is better than an install that fails after the mod has arrived |
| `GameBananaEndpoints` | Builds the addresses, one per method above, so that they can be tested without a connection |
| `GameBananaResponseCache` | Keeps answers in memory, for as long as the server says, or 10 minutes when it says nothing |
| `GameBananaErrorMapper` | Turns a status and a body into a `GbException`. Only a 429, a 503 and an empty answer are tried again. A 400 never is, since it means that our address is wrong |
| `models/gamebanana/` | GameBanana's data as it is sent, with names in `Gb`. `ModInfo` and `ModMetadata` are ours |
| `content_filter.dart` | Shows, blurs or hides mature mods |
| `file_selection.dart` | Picks the file to install, when that is certain |

- **`ImageFetcher` is separate from `HttpTransport`** because the latter gives text, and every test fakes it. It isn't the downloader either: a preview is some 115 to 310 KB, and needs only a plain request.
- **A refresh the user asks for must skip the cache.** Otherwise it gives back the same page for ten minutes. Skip it for that request only.
- **`GbMod` needs only its id, and `null` means "not in this answer", never "none".** The lists, the mod's page and `Mod/Multi` each send a different part of a mod. `files == null` wasn't asked for, and `[]` is a mod without files.
- **`Mod/<id>/DownloadPage` isn't used.** It lacks four of the six fields that an update check reads. `Mod/Multi` with one id has them all and is smaller (7.7 KB against 8.1 KB). Its answer is still in `test/gamebanana/gb_parse_test.dart`, as evidence of an API that nobody documents.
- **`content_filter.dart` is all there is between the user and mature mods**, since the API doesn't filter. A setting that can't be read counts as blur: "show" would uncover pictures, and "hide" would empty the page without a word. It works on what was already fetched, so changing it needs no request, and a page can show fewer mods than it fetched.
- **An install chooses a file beforehand only when the mod has exactly one that isn't archived.** The version field is usually empty, and a mod's files are often a main file with patches and demos ([`gamebanana-api.md`](gamebanana-api.md) §6). With more than one, any choice would be a guess, and the screen says why there is none. The update dialog has a rule of its own ([`update-checks.md`](update-checks.md)).
