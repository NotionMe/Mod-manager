# Addons

An addon is something for the game that the app knows by name, and installs, updates and sets up itself. Five of them are mods: RabbitFX, Censor Remover, HideUID, Agent Viewer and Universal Hide UI. The sixth, ReShade, isn't one.

**This doc is about the five that are mods.** ReShade works in another way, and has a doc of its own: [`reshade.md`](reshade.md). Below, "addon" means one of the five unless ReShade is named.

| To read about | Go to |
|---|---|
| What an addon is, and what the app remembers | [§1](#1-what-an-addon-is) |
| Which file is the right one, and when no file is | [§2](#2-the-right-file) |
| Install, update, going back and uninstall | [§3](#3-the-jobs) |
| Addons that are already in the library as ordinary mods | [§4](#4-copies-already-in-the-library) |
| RabbitFX and Censor Remover, which can't both be on | [§5](#5-the-clash) |
| A second RabbitFX | [§6](#6-a-second-rabbitfx) |
| The settings, where each is kept, and `d3dx_user.ini` | [§7](#7-the-settings) |
| When the addons' pages are read | [§8](#8-checking-for-updates) |

Not here: ReShade ([`reshade.md`](reshade.md)), an addon in Browse ([`marketplace.md`](marketplace.md#an-addon-is-never-installed-from-here)), in an import ([`importing-mods.md`](importing-mods.md)) and in the palette ([`command-palette.md`](command-palette.md)). The look is the `Addons` board in [`design/v3/`](../design/v3/).

The code is `services/addons/`, `screens/addons/` and `utils/addon_providers.dart`. RabbitFX, its settings and the switch between it and Censor Remover were tried in the real app on Linux, and RabbitFX in the game. Censor Remover and No outlines haven't been tried in the game. Installing HideUID, Agent Viewer and Universal Hide UI, changing their settings and using them in the game were tried on Linux as well, but not updating, moving or uninstalling them. Nothing has been tried on Windows.

---

## 1. What an addon is

**An addon is a mod folder in the library like any other, and `<appData>/addons.json` says which folders are addons.** So links, shader files, saved versions and updates work as for any mod. In this doc an ordinary mod is one that isn't an addon.

| Addon | What it is for | Page |
|---|---|---|
| RabbitFX | Other mods need it for glow and effects. It can also remove the censoring | 531649 |
| Censor Remover | Removes the censoring, and with a setting the outlines too | 527935 |
| HideUID | Hides the player's UID, on the screen and in photos | 553291 |
| Agent Viewer | Moves, turns and zooms agents in the menu, with a green screen for screenshots | 600543 |
| Universal Hide UI | Hides the game's whole interface with a key. It has no settings | 565870 |

**The app sets addons up itself because a mistake is costly.** Two copies of RabbitFX crash the game, RabbitFX and Censor Remover don't work together, and some pages also have files that aren't the addon. RabbitFX also ships with its shader cache off. Without the cache the game stutters at every new shader, in every session, and turning it on by hand means copying a file out of `DISABLED`. The settings of HideUID and Agent Viewer are lines in a file, which an update by hand would lose.

- **An addon is known by its mod's `uid`**, so its folder can have any name. A folder copied in a file manager has the same `uid`. Then the one with the folder name on record is the addon.
- **Addons aren't in the Library's views and counts, the Updates page, loadouts or One at a time.** Code that shows, counts, switches or updates mods reads `ordinaryModsProvider` ([`app-architecture.md`](app-architecture.md)).
- **Only the Addons page changes an addon's own files**, since only it puts the settings back. So an addon has no Edit info, patches or tracking. The app writes its sidecar as for any mod. An update, restore or patch that was already waiting when a mod became an addon leaves it alone ([`update-runs.md`](update-runs.md#skip-reasons)).

### `addons.json`

**The file lists which mods are addons, and the settings chosen for each.** It also lists the files this version of the app couldn't use (§2), ReShade's list of the UI included, and the copies that were there when the user pressed Not now (§4).

- **A file that can't be read is never written over**, as with `loadouts.json`. Addons count as ordinary mods then, the Addons page shows an error in place of the cards, and a loadout can't be applied ([`loadouts.md`](loadouts.md#5-applying)).
- **An addon that this version doesn't know is kept in the file** and is an ordinary mod here. So going back to an older Zenith loses nothing.
- **An addon whose folder is gone keeps its settings**, for when it is installed again. Uninstall forgets them.

## 2. The right file

**The app picks the file by a fixed rule, and never guesses.** The user isn't asked, since they can't know which of a page's files is the addon.

| File | Name, without a short code that GameBanana may add | Also |
|---|---|---|
| RabbitFX | `v` and digits | The description is "Main file" |
| Censor Remover | `censor_remover_v`, then digits and `_` | |
| No Outlines, a setting of Censor Remover | `no_outlines` | |
| HideUID | Starts with `hideuid`, without `cnrel` | The newest that fits |
| Agent Viewer | `agentviewer_v` or `agent_viewer_v`, then digits and `_` | The newest that fits |
| Universal Hide UI | `universal_hide_ui_v`, then digits and `_` | |

**Exactly one current file has to fit, except for HideUID and Agent Viewer.** Their pages may offer several versions at once, and the other files they have had are named differently: HideUID for the game's Chinese release, and a preview of Agent Viewer that turns agents in another way and resets the saved rotations. So the newest file that fits is the addon. For the others a second file that fits could be anything.

After the download, the archive has to hold one folder with what the app needs (`matchesAddonShape`):

- **RabbitFX:** a `RabbitFX.ini` with its namespace and a `$censor` that the game saves, and `DISABLED/ShaderCacheSettings.ini`.
- **Censor Remover:** a folder with shader files.
- **No Outlines:** a `no-outlines.ini`.
- **HideUID:** a `Config.ini` with its namespace, a line for each of its settings, and the `$config_flags` that joins them. Version 2.5 doesn't have that one.
- **Agent Viewer:** a `Config.ini` with its namespace, the colour and the two speeds, and a `KeyBindings.ini`.
- **Universal Hide UI:** a `universal_hide_ui.ini` with its namespace.

**Without these, the app doesn't support the version.** The same check on a folder in the library says whether its settings can be changed.

### When no file fits

**The version isn't supported, and nothing changes.** The author changed something that the app relies on. The installed version keeps working.

- **Report on GitHub opens an issue that is filled in**, with the addon, its version, the app's version and the names of the files. It has nothing about the user, who sends it themselves.
- **A file that turned out to be different is remembered, with the app's version.** It isn't offered again until the page has another file or the app is updated. A No Outlines file isn't remembered this way.
- **A download that fails is something else.** It says nothing about the version, and can be tried again.

## 3. The jobs

**One press does a whole job, and none of the jobs asks anything.** The rule for the file has already answered what an update or install would ask.

- **Everything is downloaded, unpacked, checked and given its settings before the library changes.** So a file that can't be used never gets there.
- **Each addon has one job at a time**, and a press during it does nothing. Only the settings of HideUID and Agent Viewer wait for the one before them, so several can be pressed quickly and none is lost. A job goes on when the page is left.
- **Install and Move here are off until the library and the ZZMI folder are chosen.** The other jobs, except Uninstall, stop with a message when one of the two is missing.

**Install** gives the folder a name of its own, such as `RabbitFX (2)` when the first is taken.

- **A folder that can't be recorded as an addon is removed again.** Otherwise it would be an ordinary RabbitFX that the app doesn't know about.
- **What the game saved for an earlier install is dropped** (§7), so Remove censoring and the `9` key start as the author ships them. Only what Agent Viewer saved stays. Its poses take work to make, and may come from a copy that the player installed by hand.
- **It is turned on, unless the addon it clashes with is on** (§5). When it can't be turned on, it stays installed and off, and a notification says why.
- **Nothing is installed while the library has a copy** (§4).

**Update** saves the current version, writes the new one over it and leaves the addon on or off as it was ([`applying-updates.md`](applying-updates.md)). The settings are put into the new version first. It is also offered when the installed copy fails the check in §2, because it is an older version or was unpacked one folder too deep. Keys that the player changed in the addon's files aren't kept, and the row in Downloads lists them, as for any mod.

**Go back** restores the newest saved version that is older than the installed one. Going back saves the version it replaces, so without that rule a second press would go forward again. The settings stay as they are now. If they can't be put in, the restore is undone. An unsupported version comes back as it was saved.

**Uninstall** moves the folder to the trash, and forgets the saved versions, the settings and what the game saved, Agent Viewer's poses included, so that nothing of it is left. When the trash refuses, nothing changes, and Delete for good is offered as for any mod ([`deleting-mods.md`](deleting-mods.md#3-when-the-trash-cant-take-it)).

## 4. Copies already in the library

**An addon that was installed as an ordinary mod can be moved to the addons.** Move here then takes the place of Install.

### What counts as a copy

**The mod's record decides first, and its folder only when the record doesn't say.**

1. **Another page on record** is never a copy.
2. **The addon's page and a confirmed file** go by the rule in §2. So a demo from RabbitFX's page isn't a copy.
3. **The archive's MD5.** When a file on the addon's page has the same one, that file goes by the rule in §2.
4. **The folder:**
   - Censor Remover is one with shader files, and only when its own page is on record. Many mods have shader files.
   - Any other addon is one with an `.ini` that ZZMI loads and that has the addon's namespace. The mod must have nothing else in it: no `.ini` outside the addon's own folder, no other addon, and no models or textures. Otherwise moving it would turn that whole mod into the addon. Universal Hide UI is a single file, so there it must be the only `.ini`.

**The Chinese release's HideUID and the preview of Agent Viewer stay ordinary mods**, since their files don't fit the rule. Their namespaces are the addon's own, so one whose record doesn't say which file it is counts as a copy.

**A folder is read once for all the addons**, and again only when its files change.

**Of several copies, the one that is on is moved, or else the newest.** The others stay ordinary mods. Not now hides the banner until the library has a copy that wasn't there yet, and the card keeps offering the move.

### What a move does

**The folder stays where it is, with its name, and on or off as it was.** A version is saved first, and a failure before the record is written puts everything back.

- **The shader cache is turned on.** RabbitFX ships with it off, so off doesn't show that the user chose it.
- **Every other setting stays as it is in the copy**, such as a colour that the player wrote in Agent Viewer's `Config.ini`. An older HideUID, such as 2.5, keeps its settings in another way, so it gets the defaults.
- **A `ShaderCacheSettings.ini` that was dragged out of `DISABLED` gets a copy put back there.** That is how it is turned on by hand, and without the file in `DISABLED` the version would count as unsupported.
- **A copy of an unsupported version is moved with its files unchanged.** Update then puts the settings in.
- **A separate No Outlines mod becomes the setting of Censor Remover**, on when it was on. Its folder goes to the trash and its saved versions stay. When the trash refuses, it stays as an ordinary mod that is off, since the game would load the file twice otherwise.
- **When RabbitFX and Censor Remover would both be on, Censor Remover goes off** (§5).

## 5. The clash

**RabbitFX and Censor Remover don't work together**, since each has its own way to remove the censoring. So turning on one of them while the other is on asks which stays on. The other three addons clash with nothing.

- **The user chooses, since each choice costs something.** Without RabbitFX, other mods lose their glow and effects. With it, the censoring is removed only while Remove censoring is on.
- **The other one can also be a copy that wasn't moved** (§4). It also counts as on while an update has turned it off for a moment.
- **Only turning on an addon asks.** A copy that wasn't moved is an ordinary mod. The Library, a loadout or an import can turn it on beside the addon it clashes with, and nothing is asked.
- **An install and a move don't ask.** An install leaves the new addon off. A move keeps RabbitFX on, since other mods need it.
- **All switches of addons go through one queue.** Otherwise RabbitFX and Censor Remover, turned on at the same time, could each find the other one off.
- **Before it asks, the app looks for a real folder with the addon's name in ZZMI's `Mods`.** With one there the addon can't be turned on, and the answer would turn the other one off for nothing.

## 6. A second RabbitFX

**While RabbitFX is on, its card warns about any other one that the game loads**, because two crash the game. It looks in the mods that are on, and in folders that someone put in ZZMI's `Mods` by hand.

- **It goes by an `.ini` that ZZMI loads and that has RabbitFX's namespace**, at any depth. One in a `DISABLED` folder doesn't count.
- **It only warns.** The other one can be a part of a mod that the user wants, so what to do is up to them.
- **It reads one folder at a time, off the UI thread.** A mod without a RabbitFX is read again only when its files change.

## 7. The settings

**The settings window shows what is on disk, and not what the app remembers.** The player can change some of it in the game, and the files by hand. So a switch moves only once the change is there.

| Setting | At first | What is written, in order | The game picks it up |
|---|---|---|---|
| RabbitFX: Shader cache | On | 1. A copy of `DISABLED/ShaderCacheSettings.ini` in RabbitFX's folder, or that copy is removed. 2. `addons.json` | With F10, or at the next start |
| RabbitFX: Remove censoring | As it ships | 1. The value that `$censor` starts with, in `RabbitFX.ini`. 2. The saved value in `d3dx_user.ini` | At the next start. In the game, `\` switches it |
| Censor Remover: No outlines, turned on | Off | 1. A downloaded `no-outlines.ini` in Censor Remover's folder. 2. The saved value in `d3dx_user.ini`, when the game is closed. 3. `addons.json` | With F10, or at the next start. In the game, `9` switches it |
| Censor Remover: No outlines, turned off | | 1. The file is removed. 2. `addons.json` | With F10, or at the next start |
| HideUID: what it hides, and whether it goes on after F6 | All on but the name on photos | 1. `$config_flags` in `Config.ini`. 2. `addons.json` | With F10, or at the next start |
| Agent Viewer: green screen colour, movement speed, rotation speed | As it ships | 1. `$red`, `$green`, `$blue`, `$stepSizePos` and `$stepSizeRot` in `Config.ini`. 2. `addons.json` | With F10, or at the next start |

**When a step fails, the addon's folder is put back as it was.** The setting then stays as it was.

- **Remove censoring isn't in `addons.json`**, since the game keeps it. An update keeps the value that the game uses now.
- **A change in an `.ini` touches only the values that differ**, and every other byte stays.
- **What HideUID hides is worked out from its line**, and not compared with the ways the app writes it. HideUID's page tells players to write that line themselves.
- **HideUID's and Agent Viewer's settings can be changed while the game runs**, since the game doesn't save them.
- **A setting changed by hand in `Config.ini` after a move is overwritten by the next update**, which puts in the settings from `addons.json`. A change in the settings window before that records everything the file has.
- **The settings of an unsupported version can't be changed** until it is updated.
- **Turning Censor Remover itself on or off needs a restart of the game**, because it is made of shader files ([`shader-fixes.md`](shader-fixes.md) §1). For the others, F10 is enough.

### `d3dx_user.ini`

**ZZMI keeps the saved values of every mod in `d3dx_user.ini`, and a saved value beats the one in the mod's own `.ini`.** That is why changing only `RabbitFX.ini` isn't enough.

**The app writes it only while the game is closed.** While the game runs, ZZMI writes the whole file itself, so a change made then would be lost.

**A key pressed in the game is only saved once the player presses F10.** After `\` and then Alt+F4, the file was unchanged and the next start had the old value. After `\`, F10 and Alt+F4 it had the new one (tried with RabbitFX on 2026-12-28). Agent Viewer's keys save their poses in the same file, so the same should hold for them, but that hasn't been tried.

- **Remove censoring can't be changed while the game runs**, and the window names the key that does it in the game. If the game starts just before the write, `RabbitFX.ini` is put back.
- **No outlines can be changed while the game runs**, since F10 loads or drops its file. When the player had switched it off with `9` before, that saved value stays, and `9` switches it back on.
- **An install or uninstall during the game leaves the saved values.** The next install with the game closed drops them (§3).

## 8. Checking for updates

**Opening Addons for the first time in a session reads the GameBanana pages of all five addons, installed or not, without a press.** This changes nothing. Without it the page couldn't say whether a version is supported, or recognise every copy (§4). A failure isn't reported, since nobody asked. When none of them could be read, the next visit tries again.

**After that, all five are read again by Check now and by a check of the whole library** ([`update-checks.md`](update-checks.md#5-checking-the-whole-library)). Before every download, the addon's own page is read again.

**ReShade has no page like that, and Zenith itself says which version it installs** ([`reshade.md`](reshade.md#3-the-fixed-versions)). Only Keep filters off the UI needs a page, for its list of the game's UI. So that page is read at the same times, but only while the setting is on.

**A new file is an update unless its bytes are the same as the installed archive's.** An author who uploads the same file again gives nobody an update.
