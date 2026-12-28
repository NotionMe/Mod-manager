# Addons

An addon is a mod that the app knows by name, and installs, updates and sets up itself. There are two: RabbitFX and Censor Remover.

| To read about | Go to |
|---|---|
| What an addon is, and what the app remembers | [§1](#1-what-an-addon-is) |
| Which file is the right one, and when no file is | [§2](#2-the-right-file) |
| Install, update, going back and uninstall | [§3](#3-the-jobs) |
| Addons that are already in the library as ordinary mods | [§4](#4-copies-already-in-the-library) |
| What happens when both would be on | [§5](#5-the-clash) |
| A second RabbitFX | [§6](#6-a-second-rabbitfx) |
| The settings, where each is kept, and `d3dx_user.ini` | [§7](#7-the-settings) |
| When the addons' pages are read | [§8](#8-checking-for-updates) |

Not here: an addon in Browse ([`marketplace.md`](marketplace.md#an-addon-is-never-installed-from-here)), in an import ([`importing-mods.md`](importing-mods.md)) and in the palette ([`command-palette.md`](command-palette.md)). The look is the `Addons` board in [`design/v3/`](../design/v3/).

The code is `services/addons/`, `screens/addons/` and `utils/addon_providers.dart`. RabbitFX, its settings and the switch between the two were tried in the real app on Linux, and RabbitFX in the game. Censor Remover and No outlines haven't been tried in the game, and nothing has on Windows.

---

## 1. What an addon is

**An addon is a mod folder in the library like any other, and `<appData>/addons.json` says which folders are addons.** So links, shader files, saved versions and updates work as for any mod. In this doc an ordinary mod is one that isn't an addon.

| Addon | What it is for | Page |
|---|---|---|
| RabbitFX | Other mods need it for glow and effects. It can also remove the censoring | 531649 |
| Censor Remover | Removes the censoring, and with a setting the outlines too | 527935 |

**The app sets addons up itself because a mistake is costly.** Two copies of RabbitFX crash the game, the two addons don't work together, and their pages also have files that aren't the addon. RabbitFX also ships with its shader cache off. Without the cache the game stutters at every new shader, in every session, and turning it on by hand means copying a file out of `DISABLED`.

- **An addon is known by its mod's `uid`**, so its folder can have any name. A folder copied in a file manager has the same `uid`. Then the one with the folder name on record is the addon.
- **Addons aren't in the Library's views and counts, the Updates page, loadouts or One at a time.** Code that shows, counts, switches or updates mods reads `ordinaryModsProvider` ([`app-architecture.md`](app-architecture.md)).
- **Only the Addons page changes an addon's own files**, since only it puts the settings back. So an addon has no Edit info, patches or tracking. The app writes its sidecar as for any mod. An update, restore or patch that was already waiting when a mod became an addon leaves it alone ([`update-runs.md`](update-runs.md#skip-reasons)).

### `addons.json`

**The file lists which mods are addons, and the settings chosen for each.** It also lists the files this version of the app couldn't use (§2), and the copies that were there when the user pressed Not now (§4).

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

**Exactly one current file has to fit.** After the download, the archive has to hold one folder with what the settings need (`matchesAddonShape`):

- **RabbitFX:** a `RabbitFX.ini` with its namespace and a `$censor` that the game saves, and `DISABLED/ShaderCacheSettings.ini`.
- **Censor Remover:** a folder with shader files.
- **No Outlines:** a `no-outlines.ini`.

**Without these, the app doesn't support the version.** The same check on a folder in the library says whether its settings can be changed.

### When no file fits

**The version isn't supported, and nothing changes.** The author changed something that the app relies on. The installed version keeps working.

- **Report on GitHub opens an issue that is filled in**, with the addon, its version, the app's version and the names of the files. It has nothing about the user, who sends it themselves.
- **A file that turned out to be different is remembered, with the app's version.** It isn't offered again until the page has another file or the app is updated. A No Outlines file isn't remembered this way.
- **A download that fails is something else.** It says nothing about the version, and can be tried again.

## 3. The jobs

**One press does a whole job, and none of the jobs asks anything.** The rule for the file has already answered what an update or install would ask.

- **Everything is downloaded, unpacked, checked and given its settings before the library changes.** So a file that can't be used never gets there.
- **Each addon has one job at a time**, and a press during it does nothing. A job goes on when the page is left.
- **Install and Move here are off until the library and the ZZMI folder are chosen.** The other jobs, except Uninstall, stop with a message when one of the two is missing.

**Install** gives the folder a name of its own, such as `RabbitFX (2)` when the first is taken.

- **A folder that can't be recorded as an addon is removed again.** Otherwise it would be an ordinary RabbitFX that the app doesn't know about.
- **What the game saved for an earlier install is dropped** (§7), so Remove censoring and the `9` key start as the author ships them.
- **It is turned on, unless the other addon is on** (§5). When it can't be turned on, it stays installed and off, and a notification says why.
- **Nothing is installed while the library has a copy** (§4).

**Update** saves the current version, writes the new one over it and leaves the addon on or off as it was ([`applying-updates.md`](applying-updates.md)). The settings are put into the new version first. It is also offered when the installed version is too old for the settings.

**Go back** restores the newest saved version that is older than the installed one. Going back saves the version it replaces, so without that rule a second press would go forward again. The settings stay as they are now. If they can't be put in, the restore is undone. An unsupported version comes back as it was saved.

**Uninstall** moves the folder to the trash, and forgets the saved versions, the settings and what the game saved. When the trash refuses, nothing changes, and Delete for good is offered as for any mod ([`deleting-mods.md`](deleting-mods.md#3-when-the-trash-cant-take-it)).

## 4. Copies already in the library

**A RabbitFX or Censor Remover that was installed as an ordinary mod can be moved to the addons.** Move here then takes the place of Install.

### What counts as a copy

**The mod's record decides first, and its folder only when the record doesn't say.**

1. **Another page on record** is never a copy.
2. **The addon's page and a confirmed file** go by the rule in §2. So a demo from RabbitFX's page isn't a copy.
3. **The archive's MD5.** When a file on the addon's page has the same one, that file goes by the rule in §2.
4. **The folder:**
   - RabbitFX is one with an `.ini` that ZZMI loads and that has RabbitFX's namespace. The mod must have nothing else in it: no `.ini` outside RabbitFX's own folder, and no models or textures.
   - Censor Remover is one with shader files, and only when its own page is on record. Many mods have shader files.

**A mod with RabbitFX inside it, beside its own files, isn't a copy.** Moving it would turn that whole mod into the addon.

**Of several copies, the one that is on is moved, or else the newest.** The others stay ordinary mods. Not now hides the banner until the library has a copy that wasn't there yet, and the card keeps offering the move.

### What a move does

**The folder stays where it is, with its name, and on or off as it was.** A version is saved first, and a failure before the record is written puts everything back.

- **The shader cache is turned on.** RabbitFX ships with it off, so off doesn't show that the user chose it. Other settings stay as they are.
- **A `ShaderCacheSettings.ini` that was dragged out of `DISABLED` gets a copy put back there.** That is how it is turned on by hand, and without the file in `DISABLED` the version would count as unsupported.
- **A copy of an unsupported version is moved with its files unchanged.** Update then puts the settings in.
- **A separate No Outlines mod becomes the setting of Censor Remover**, on when it was on. Its folder goes to the trash and its saved versions stay. When the trash refuses, it stays as an ordinary mod that is off, since the game would load the file twice otherwise.
- **When both addons would be on, Censor Remover goes off** (§5).

## 5. The clash

**RabbitFX and Censor Remover don't work together**, since each has its own way to remove the censoring. So turning on an addon while the other one is on asks which stays on.

- **The user chooses, since each choice costs something.** Without RabbitFX, other mods lose their glow and effects. With it, the censoring is removed only while Remove censoring is on.
- **The other one can also be a copy that wasn't moved** (§4). It also counts as on while an update has turned it off for a moment.
- **Only turning on an addon asks.** A copy that wasn't moved is an ordinary mod. The Library, a loadout or an import can turn it on beside the other addon, and nothing is asked.
- **An install and a move don't ask.** An install leaves the new addon off. A move keeps RabbitFX on, since other mods need it.
- **All switches of addons go through one queue.** Two at the same time could each find the other one off.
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

**When a step fails, the addon's folder is put back as it was.** The setting then stays as it was.

- **Remove censoring isn't in `addons.json`**, since the game keeps it. An update keeps the value that the game uses now.
- **A change in an `.ini` touches one value**, and every other byte stays.
- **The settings of an unsupported version can't be changed** until it is updated.
- **Turning Censor Remover itself on or off needs a restart of the game**, because it is made of shader files ([`shader-fixes.md`](shader-fixes.md) §1). For RabbitFX, F10 is enough.

### `d3dx_user.ini`

**ZZMI keeps the saved values of every mod in `d3dx_user.ini`, and a saved value beats the one in the mod's own `.ini`.** That is why changing only `RabbitFX.ini` isn't enough.

**The app writes it only while the game is closed.** While the game runs, ZZMI writes the whole file itself, so a change made then would be lost.

**A key pressed in the game is only saved once the player presses F10.** After `\` and then Alt+F4, the file was unchanged and the next start had the old value. After `\`, F10 and Alt+F4 it had the new one (tried on 2026-12-28).

- **Remove censoring can't be changed while the game runs**, and the window names the key that does it in the game. If the game starts just before the write, `RabbitFX.ini` is put back.
- **No outlines can be changed while the game runs**, since F10 loads or drops its file. When the player had switched it off with `9` before, that saved value stays, and `9` switches it back on.
- **An install or uninstall during the game leaves the saved values.** The next install with the game closed drops them.

## 8. Checking for updates

**Opening Addons for the first time in a session reads the addons' two GameBanana pages, without a press.** This changes nothing. Without it the page couldn't say whether a version is supported, or recognise every copy (§4). A failure isn't reported, since nobody asked. When neither page could be read, the next visit tries again.

**After that, they are read again by Check now, by a check of the whole library, and before every download** ([`update-checks.md`](update-checks.md#5-checking-the-whole-library)).

**A new file is an update unless its bytes are the same as the installed archive's.** An author who uploads the same file again gives nobody an update.
