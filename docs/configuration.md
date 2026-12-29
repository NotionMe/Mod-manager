# The app's own settings

Where the settings are stored, what each one means, and how to add one.

| To read about | Go to |
|---|---|
| The two places a setting is stored, and how `config.json` is written | [§1](#1-the-dual-storage-pattern) |
| Every key | [§2](#2-every-key) |
| Which folder counts as ZZMI's | [Picking the ZZMI folder](#picking-the-zzmi-folder) |
| What happens to the links when the library changes | [Changing the Mod library](#changing-the-mod-library) |
| Values that can't be read | [§3](#3-parsing-a-stored-value) |
| Adding a setting | [§4](#4-adding-a-setting) |
| The Settings page | [§5](#5-where-a-setting-is-surfaced) |

Not here: what is stored about a mod, in its own folder ([`metadata-schema.md`](metadata-schema.md)). What would be lost with a mod belongs there, and what is a preference on this computer belongs here. The addons and their settings are in `<appData>/addons.json` ([`addons.md`](addons.md#addonsjson)), and ReShade is in `<appData>/reshade.json` ([`reshade.md`](reshade.md#9-reshadejson)).

---

## 1. The dual-storage pattern

**Every setting is stored twice: in `SharedPreferences`, and in `<appData>/config.json`.** The running app reads the first. The file is the copy a user can open and take along, and `loadFromFile()` reads it back at every start.

The app data folder is `~/.local/share/zenith` on Linux and `%APPDATA%\zenith` on Windows (`PathHelper.getAppDataPath()`). A development build has its own, and keeps its settings only in the file ([`dev-sandbox.md`](dev-sandbox.md)).

```json
{
  "mods_path": "/home/user/mods",
  "zzmi_path": "/path/to/ZZMI",
  "save_mods_path": "/path/to/ZZMI/Mods",
  "active_mods": ["Ellen Swimsuit"],
  "favorite_mods": ["Ellen Swimsuit"],
  "mod_notes": { "Ellen Swimsuit": "Use with the white hairpin." },
  "mod_keys": { "Ellen Swimsuit": { "labels": { "keycoat": "Coat on / off" } } },
  "one_at_a_time": { "cat_ui": true },
  "theme": "system",
  "accent": "violet",
  "own_accent": "#FF8A5C",
  "launch_target": "",
  "launch_arguments": "--nogui --xxmi ZZMI",
  "wine_runner": "/home/user/.local/share/Steam/compatibilitytools.d/GE-Proton10-1/proton",
  "wine_prefix": "/home/user/Games/zzz-prefix",
  "wine_use_umu": true,
  "language": "en",
  "sort_mode": "added",
  "content_filter": "blur",
  "marketplace_sort": "newest",
  "marketplace_hide_installed": false,
  "marketplace_turn_on_after_install": false,
  "import_turn_on_after": false,
  "update_check_on_launch": false,
  "hide_empty_characters": false,
  "one_at_a_time_default": true,
  "snapshots_to_keep": 3,
  "remind_f10": true,
  "app_update_check_on_launch": true,
  "file_logging": true,
  "mod_character_tags": { "Ellen Swimsuit": "ellen" },
  "first_run": false
}
```

**A save never leaves half a file.** It writes `config.json.tmp`, flushed to disk, and renames that over `config.json`. A torn file would fail to load, and every setting would be lost wherever the file is all there is: a development build, or a computer it was taken to.

- **One save at a time.** Turning several mods on saves several times at once. A save reads the settings when it starts, and those asked for while one waits are written together, so the file always ends with the newest state.
- **A leftover `config.json.tmp` is read only when `config.json` is missing**, which is what a rename that stopped halfway can leave. Otherwise the next save writes over it.
- **When the system refuses the rename**, as it can when another program holds the file open, the old file stays and the next save tries again.

Not yet run on Windows. Whether the rename there replaces the old file in one step isn't known.

---

## 2. Every key

The key is the same in both places. A mod is named by its folder in the keys about mods. Renaming a mod in the app moves its entries along, and deleting it removes them.

### Folders and mods

| Key | Holds |
|---|---|
| `mods_path` | The library, the folder with the mods. "Mod library" in Settings |
| `zzmi_path` | The ZZMI folder, with `d3dx.ini`. The links folder and the shader folder are worked out from it. A file from an older version lacks it, and then it is the folder above `save_mods_path` ([`migrations.md`](migrations.md#the-migrations)) |
| `save_mods_path` | The links folder, in code `saveModsPath`. Written for older versions, and read only when there is no `zzmi_path` |
| `active_mods` | The mods that are on |
| `favorite_mods` | The mods with a star |
| `mod_notes` | The user's note on each mod ([`library-screen.md` §11](library-screen.md#11-notes)) |
| `mod_keys` | The user's own names for a mod's hotkeys, by the `.ini` section in lower case. A name that equals the default isn't stored ([`key-editing.md`](key-editing.md) §2) |
| `one_at_a_time` | For each character or category the user switched themselves: whether turning on one mod turns the others off ([`library-screen.md` §10](library-screen.md#10-one-at-a-time-per-character)) |
| `mod_character_tags` | **Legacy.** The character is in the mod's sidecar now. This copy is still written for older versions ([`metadata-schema.md`](metadata-schema.md)) |
| `first_run` | Any save writes `false`, unless the first-run setup was reopened. Then it stays `true` until the setup is done. Only a development build reopens it ([`dev-sandbox.md`](dev-sandbox.md)) |

**Don't rename `mods_path` or `save_mods_path`.** They are on disk in every install.

### Preferences

| Key | Default | Holds |
|---|---|---|
| `theme` | empty, read as `system` | `light`, `system` or `dark` |
| `accent` | empty, read as `violet` | `violet`, `paper`, `lime`, `teal`, or `own` for the colour in `own_accent` |
| `own_accent` | empty | The accent colour the user picked themselves, as `#RRGGBB`. It stays while another accent is on, so they can go back to it |
| `language` | `en` | The language code, `en` or `uk` |
| `sort_mode` | `added` | How **the library** is sorted (`ModSort`) |
| `hide_empty_characters` | `false` | **Hide empty**, in the character list ([`library-screen.md` §2](library-screen.md#2-the-character-list)) |
| `one_at_a_time_default` | `true` | **One active mod per character**, for every character that `one_at_a_time` doesn't name. Categories stay off unless switched |
| `snapshots_to_keep` | `3` | How many saved versions each mod keeps, from 1 to 10 ([below](#snapshots-to-keep)) |
| `remind_f10` | `true` | Whether turning a mod on or off while the game runs says to press F10 ([`notifications.md` §1](notifications.md#1-whether-to-raise-one-at-all)) |
| `import_turn_on_after` | `false` | **Turn on after import**, for the mods an import creates ([`importing-mods.md`](importing-mods.md) §6) |
| `update_check_on_launch` | `false` | Whether every mod is checked for updates at the start ([`update-checks.md` §5.1](update-checks.md#51-checking-at-startup)) |
| `app_update_check_on_launch` | `true` | Whether the app looks for a newer version of itself at the start ([`app-updates.md`](app-updates.md) §1) |
| `file_logging` | `true` | Whether each run writes a log ([`logging.md` §9](logging.md#9-settings)) |

- **`update_check_on_launch` is off because the library is checked only when the user asks for it**, and this setting is the one way to ask in advance. It allows checking only, and never applying an update. The Addons page reads the pages of the addons without a press ([`addons.md`](addons.md#8-checking-for-updates)).
- **`file_logging` is on because a log is worthless when it was off on the run that broke.** It costs little and goes nowhere. It is also the one key read outside `ConfigService`: `log_setup.dart` takes it straight from the file, since the first lines are written before SharedPreferences exists. When that fails, logging is on.

### Browse

| Key | Default | Holds |
|---|---|---|
| `content_filter` | `blur` | What happens to mature mods: `blur`, `show` or `hide` |
| `marketplace_sort` | empty, read as `newest` | How **Browse** is sorted, as a `GbModSort` name. `latestComment`, which the menu doesn't offer, reads as `newest` too |
| `marketplace_hide_installed` | `false` | **Hide installed** ([`marketplace.md` §2](marketplace.md#2-state)) |
| `marketplace_turn_on_after_install` | `false` | **Turn on after installing**, for every install from Browse ([`marketplace.md` §5](marketplace.md#5-what-pressing-install-actually-does)) |

### Launching the game

What these do is in [`launch-game.md`](launch-game.md). The last three are for Linux only.

| Key | Default | Holds |
|---|---|---|
| `launch_target` | empty: the XXMI Launcher next to the ZZMI folder | The file that Launch game starts |
| `launch_arguments` | absent: `--nogui --xxmi ZZMI` | Its arguments. An empty text is a choice and stays empty, so the key is written only once it is set. Reset removes it |
| `wine_runner` | empty: `wine` from PATH | The Wine or Proton to use. A file named `proton` is a Proton, and any other file is a Wine |
| `wine_prefix` | empty: the runner's own | The Wine prefix. Proton started directly has none of its own |
| `wine_use_umu` | `true` | Whether a Proton starts through umu-launcher |

### Picking the ZZMI folder

**The ZZMI folder is the one with `d3dx.ini`, and the picker understands two near misses** (`resolveZzmiFolder`):

| Picked | Used |
|---|---|
| A folder with `d3dx.ini` | That folder |
| A `mods` folder, in any case, next to a `d3dx.ini` | The folder above it |
| A folder with a `ZZMI/` that holds `d3dx.ini`, which is the XXMI Launcher's | That `ZZMI/` |
| Anything else | That folder, with a warning in Settings. It is saved all the same, since mods without shader files work without `d3dx.ini` |

**The links folder is the `mods` folder in it, in any case** (`linksFolderIn`), because ZZMI under Wine doesn't see a difference in case and Linux does. `Mods` wins when there are more, and is the name when there is none. `ConfigService` works it out when the ZZMI folder is set or loaded.

### Changing the Mod library

**When the user picks another library, the links that lead into the old one are pointed at the new one** (`ModManagerService.relinkLibrary`). A library that the user moved or copied so keeps its mods on. The app doesn't move the folder; Change only says where it is now. The pick applies at once, and the library is read again afterwards.

#### Folders that are refused

**The library can't be ZZMI's Mods folder, be in it, or hold it** (`libraryOverlap`). Settings then says which it is and saves nothing (`LibraryOverlapsLinksFolder`). The first run refuses it as well ([`first-run.md`](first-run.md) §5).

| The library | Would mean |
|---|---|
| Is the Mods folder, or a link to it | Every link points at itself, and every mod reads as Folder missing |
| Is in it | ZZMI loads every mod in the library, on or off |
| Holds it | The Mods folder looks like a mod, and turning it on makes a link inside itself |

- **A library in a folder that ZZMI skips is fine.** ZZMI's `d3dx.ini` has `exclude_recursive = DISABLED*`, which skips a folder whose name starts with `DISABLED` in any case, with everything in it. So `Mods/DISABLED_Library` and `Mods/Stash/DISABLED/Library` are allowed.
- **Folders are compared as paths, and with their links resolved when both exist.** `Mods2` next to `Mods` is a different folder.
- **A development build takes only folders in its sandbox**, and checks that first (`OutsideDevSandbox`, [`dev-sandbox.md`](dev-sandbox.md)).

#### Which links follow

**A link follows when it leads to exactly `<old library>/<its own name>`, and the new library has a folder of that name.** It doesn't matter whether the old folder is still there. Every other entry in the links folder stays as it is, and the app never removes a link here.

A mod's shader files follow too ([`shader-fixes.md`](shader-fixes.md)). What happens depends on whether the new folder is the same mod, by its `uid`:

| The new folder | Its shader files |
|---|---|
| **Has the same `uid`: the mod was moved** | They are in place already. Only the folder in the shader record changes |
| **Has another `uid`, or the old one isn't known** | The new copy's are placed first, as when a mod is turned on (§3 there). Once the link follows, the old copy's are taken out, unless another working link still leads to that copy, or its `uid` isn't known |

- **An old folder that can't be read**, as on an unplugged drive, is known by the path in the shader record (§5 there). When the record doesn't have it either, nothing guesses.
- **A link that can't follow stays as it was**, and what its new copy had placed is undone. That never touches the files of a mod that is still on in the old library.
- Files that were placed or taken out raise the restart notice, as turning a mod on does (§6 there).

#### When a link can't follow

**That mod is off in the new library, and the others still follow.** One warning counts and names them. A mod that Windows can't link on a network folder without Developer Mode gets an error of its own, which says so ([`app-architecture.md`](app-architecture.md#links-on-windows)).

#### How a link is replaced

**The new link is made under a temporary name first, so one that can't be made leaves the old one alone.**

- **Linux** renames it over the old one, so the name always leads somewhere.
- **Windows** can't rename over a link. The old one is moved aside, the new one takes its name, and the old one is deleted. When that fails, the old link is renamed back and never made again, since making it could need rights that the app doesn't have. Not yet run on Windows.

**The temporary names are `DISABLED.zenith.relink.<name>` and, on Windows, `DISABLED.zenith.relink-old.<name>`.** ZZMI doesn't load a name that starts with `DISABLED`, so one left behind does no harm. The app skips every name with `DISABLED.zenith.` in front, which the first run uses as well ([`first-run.md`](first-run.md) §6). The next replace of that mod removes these two, and only when they are links.

---

## 3. Parsing a stored value

**A value in `config.json` may be anything**, since users edit the file and other versions of the app write it. A value that isn't understood falls back, and never stops the app from starting.

**Choose what to fall back to for each setting, by what a wrong guess does:**

- `marketplace_sort` falls back to the default. The order is different, and nothing else.
- `content_filter` falls back to **`blur`**, never to another. `show` would uncover adult pictures, and `hide` would empty the page without a word.
- `theme` falls back to **`system`**. This one is common: older versions stored the name of a palette under this key (`dark-blue`), so everyone who upgrades from one gets here.

**Check the type of a new key before storing it** (`config['x'] is bool`), so that a wrong value costs only that setting. Some older keys don't, and a wrong type there ends the load: the keys that `loadFromFile()` reads after it aren't taken from the file. A map drops only the entries that are wrong, except the legacy `mod_character_tags`, which is dropped whole.

**Never read a stored `false` as "nothing stored".** A setting that is on by default would then come back on, however often the user turned it off.

**Store a name of our own, not GameBanana's.** `marketplace_sort` holds `latestModified`, and not the `Generic_LatestModified` that the API wants. Otherwise a rename over there would break every user's setting.

---

## 4. Adding a setting

> ⚠ **Three places, and the second is the one people forget:**
>
> 1. the getter and setter in `ConfigService`,
> 2. the map in `_writeConfigFile()`,
> 3. the reading in `loadFromFile()`.
>
> Without the second, the setting never reaches `config.json`, with no error. A development build has only that file, so it forgets the setting at every restart. A release build still has it in SharedPreferences, so there nobody notices until the file is all that is left.

**Add a test for it to `test/config_service_test.dart`:** write the setting, empty SharedPreferences, and start a new service on the same file (`ConfigService(prefs, configFile: …)`). Without emptying them the test passes even when the file lacks the key. Another test there checks that every key in the file is read back, and so can't see one that was never written.

**A setting that the screen reacts to also needs a provider** in `utils/state_providers.dart`, filled in `ApiService.initialize`. Without that, the saved value does nothing at the next start.

**Keep what the user prefers apart from what is in use now.** `marketplaceSortProvider` is the preference, and `MarketplaceQuery.sort` is the sort of the page in view. The query only reads the preference for its first value. Watching it would throw away the user's page and category at every change.

---

## 5. Where a setting is surfaced

**The Settings page is a list of sections with the section in view next to it** (`screens/settings_screen.dart`). They are one page that scrolls, except Storage ([`disk-usage.md`](disk-usage.md)) and About ([`app-updates.md`](app-updates.md)), which are pages of their own.

| Section | Settings |
|---|---|
| **Game & folders** | The ZZMI folder, the Mod library |
| **Launching** | XXMI Launcher, Launch arguments, and on Linux Use umu-launcher, Proton and Wine prefix |
| **Mods** | One active mod per character, Snapshots to keep, Check for mod updates, Remind me to press F10, Automatic tagging |
| **GameBanana** | Mature content |
| **Storage** | |
| **Appearance** | Theme, accent, language |
| **About** | Check for new versions when Zenith starts ([`app-updates.md`](app-updates.md) §1), Write a log file ([`logging.md` §9](logging.md#9-settings)) |

- **Another screen opens a section with `openSettings`**, which sets `settingsSectionProvider`. The sidebar always opens the first.
- **Every control applies at once.** It sets the provider first, so the app changes right away, and then saves. The two folders are saved first, since a pick can be refused, and only a failure is reported there ([`notifications.md`](notifications.md) §1).
- **A setting carries a line that says what it does**, since a label alone doesn't tell the user what they agree to. Only one whose choices explain themselves, such as the theme, goes without.
- **Each section is a widget in `screens/components/settings/` that takes its writes as parameters.** A test can then press a control and see what it would save. Otherwise the press reaches `ApiService`, which throws in a test without a library of its own.

### The theme is two questions, not one

**`themeModeProvider` is what the user picked, and `isDarkModeProvider` is what the app draws.** Only the first is stored. With *System*, `platformBrightnessProvider` gives the answer, and `MyApp` keeps it up to date for the whole app, so a desktop that turns dark in the evening takes every screen along.

Anything that asks whether the app is dark asks `isDarkModeProvider`. The theme is built from it too, so the two can't disagree.

**The accent is a setting of its own**, and `buildAppTheme` takes both. *Paper* is the one that isn't a single colour: next to white text it would mark nothing. So it fills only the main button and a chosen chip, and everything else stays violet. The swatch of each of the four shows the colour as it is on the current ground.

**The user can also pick a colour of their own, and any colour is allowed.** Zenith keeps it as picked. A theme where it can't be read shows another shade of it, lighter on dark and darker on light, and the picker says so. That shade is worked out per theme and never stored, so switching themes doesn't change the user's choice.

**Dragging in the picker changes the app at once, but saves only once the colour rests.** A drag changes it many times a second, and each save writes the whole file.

### Progress belongs on the control, not over the page

**What takes long shows it where it was started.** The rest of the page stays as it is, since its values are there already.

Automatic tagging is the example. Its button shows the Working state ([`app-architecture.md`](app-architecture.md#a-button-that-is-waiting) §1), though it is usually done too soon for that: a scan of the same kind takes 30 ms for 23 mods ([`origin-tracking.md` §3](origin-tracking.md#3-the-offline-backfill)). It finishes even when the user leaves the page, and says which mods it tagged and where they went. Each tag counts as a change to that folder, so that Undo isn't offered on an update made before it ([`update-runs.md`](update-runs.md) §8).

**Mature content is in two places on purpose**: in Browse, where the user meets it, and here, where they look for it later. Both use `contentFilterProvider` and so always agree.

### Snapshots to keep

**Each mod keeps its newest 1 to 10 saved versions.** The newest is never removed, whatever the number is. The 5 GB budget only steps in when all of them together pass it, and then removes the oldest first ([`applying-updates.md` §5](applying-updates.md#retention)).

A lower number removes nothing yet. The extra versions of every mod go the next time any version is saved, and a note says so while the user can still put the number back.

### What is deliberately not surfaced

| Not in Settings | Why |
|---|---|
| The folder for downloads | It is fixed. An install deletes its archive afterwards ([`downloads.md`](downloads.md)) |
| The 5 GB budget for saved versions | The number of versions is the setting. The budget only keeps a few very large mods from filling the disk ([`applying-updates.md` §5](applying-updates.md#retention)) |
| Updating automatically | Refused ([`applying-updates.md` §7](applying-updates.md#automatic-updating--considered-and-refused)). **Check for mod updates** only checks, and its text has to keep saying so |
| Watching the library folder, and a "Move library" button | The library is read again whenever the window gets the focus. To move it, the user moves the folder and picks it with Change |
