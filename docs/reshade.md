# ReShade

How Zenith installs ReShade, has the XXMI Launcher load it into the game, and keeps its filters off the game's UI.

| To read about | Go to |
|---|---|
| Why it isn't a mod, and what follows from that | [§1](#1-an-addon-that-isnt-a-mod) |
| Its files, and which are the player's | [§2](#2-the-files) |
| The fixed versions, and moving to a newer one | [§3](#3-the-fixed-versions) |
| What changes in the launcher's settings, and Keep and Reset | [§4](#4-the-launchers-settings) |
| Install and what stops it, on and off, update, Repair, uninstall | [§5](#5-the-jobs) |
| The key that opens ReShade's menu | [§6](#6-the-menu-key) |
| Keep filters off the UI | [§7](#7-keep-filters-off-the-ui) |
| What is known about bans | [§8](#8-bans) |
| What Zenith remembers | [§9](#9-reshadejson) |

Not here: the other addons ([`addons.md`](addons.md)), and how the launcher and the game are started ([`launch-game.md`](launch-game.md)). The look is the `Addons` board in [`design/v3/`](../design/v3/).

The code is `services/addons/reshade/`, `screens/addons/reshade_settings.dart`, and `ReShadeState` in `utils/addon_providers.dart`.

**Filters over the game and keeping them off the UI were tried in the game on Linux, and both worked.** That was with ReShade 6.9.1 and REST as Zenith installs them, and XXMI Launcher 2.5.0. Nothing has been tried on Windows.

---

## 1. An addon that isn't a mod

**ReShade draws filters over the game, for colour, light and sharpness.** It is a library that has to be loaded into the game, and ZZMI doesn't load it. The XXMI Launcher does, so ReShade is on while the launcher's settings list it.

- **It has no folder in the library and no link**, no sidecar, no saved versions and no way back to an older version. Its files are in `ZZMI/ReShade`.
- **It isn't in `addons.json`**, apart from a list of the UI that wasn't supported (§7). It has a record of its own ([§9](#9-reshadejson)).
- **It takes effect at the next start of the game**, never with F10.
- **Its state is read from the disk and never remembered**, since the player can change the launcher's settings too. It is read again after every job, when the Addons page or ReShade's settings open, when the game starts or closes, and with every scan of the library.
- **A loadout, Vanilla and One at a time leave it as it is**, as with every addon. It clashes with none of them.

Code for addons that are mods goes over `AddonId.mods`. `AddonId.values` has ReShade in it as well.

## 2. The files

**Everything is in `ZZMI/ReShade`, and nothing goes into the game's folder.**

| In `ZZMI/ReShade` | What it is | An update |
|---|---|---|
| `ReShade64.asi` | ReShade itself, `ReShade64.dll` in its installer | Replaces it |
| `reshade-shaders/Shaders` and `Textures` | The filters | To a newer ReShade: replaces those that come with it, and leaves every other file. Otherwise it only puts back those that are gone |
| `ReShade.ini` | ReShade's settings | Leaves it, and makes it again when it is gone |
| `Presets/` | The player's presets, and an empty `Default.ini` at first | Leaves it |
| `Cache/` | What ReShade compiled | Leaves it |

**The player's are the settings, the presets and the filters they add.**

**Only an update to a newer ReShade replaces the filters that came with the install.** Repair, Keep filters off the UI and an update for something else leave those that are there and put back the missing ones, since a player can have changed one. `Textures/lut.png` is the likely one: the filter `LUT.fx` reads the picture with that name, so a player's own goes in its place. An update to a newer ReShade does replace it. While an older ReShade is in place, Repair and Keep filters off the UI are such an update too. REST's filters are always replaced (§7).

**The ending `.asi` keeps ReShade's own files in its folder.** ReShade looks at the name of its library. As `ReShade64.dll` it would use the folder of the game's program.

## 3. The fixed versions

**Zenith says which versions it installs, and doesn't look for newer ones.** ReShade is loaded into the game, so a version that wasn't tried could keep the game from working. The user can't see that beforehand either.

| What | From | Checked by |
|---|---|---|
| ReShade 6.9.1, and the build of it that loads add-ons | [reshade.me](https://reshade.me) | SHA-256 |
| Filters: crosire's `reshade-shaders`, CeeJayDK's `SweetFX` | GitHub, one commit of each | The commit in the link. GitHub makes these archives on request, so their bytes can change |
| REST Enhanced 1.7.8.680, only for §7 | Its releases on GitHub | SHA-256 |
| The list of the UI, only for §7 | GameBanana, mod 649933 | Its name and its shape. This is the one part without a fixed version |

- **None of these is bundled with Zenith.** Each part is downloaded from its own place. ReShade's author asks for that on [reshade.me](https://reshade.me): don't share the binaries or shader files, and link to the website. The tests use small made-up files for the same reason.
- **No downloaded program is ever run.** ReShade's installer is unpacked with 7-Zip.
- **A download with another checksum isn't unpacked**, and the job ends.
- **The downloads show on the card and not in Downloads** ([`downloads.md`](downloads.md#7-the-queue)). An install is a bit over 4 MB.

### Moving to a newer ReShade

1. Change `reShadeVersion` in `reshade_files.dart`. The links and file names are made from it.
2. Change the size and SHA-256 of both builds in `reShadeSourcesProvider`, in `reshade_fetch.dart`.
3. Change the filters' commits and REST there too, when they have to move along.
4. Change the version in the table above.

**The card then offers Update to everyone with an older ReShade.** It compares only ReShade's own version. A new REST alone reaches nobody until they press Install, Update or Repair for another reason, or change Keep filters off the UI. New commits of the filters alone only reach new installs, since filters that are there stay until ReShade's own version changes (§2).

**Try all of this in the game before a release:**

- ReShade's menu opens with its key, and every filter compiles.
- Mods still load, and F10 still works.
- No file of ReShade's appears in the game's folder.
- The menu key can be changed. Zenith writes `KeyOverlay` itself (§6).
- Keep filters off the UI works both ways, also in fights and menus. REST has to fit the new ReShade, and Zenith writes REST's settings file itself (§7).
- An update from the version before keeps the presets, the settings and the player's own filters.

## 4. The launcher's settings

**The XXMI Launcher can load extra libraries into the game, and four values of its settings say which.** They are in `XXMI Launcher Config.json`, under `Importers › ZZMI › Importer`. In the launcher they are Inject Libraries under Advanced Settings, and XXMI DLL Injection Mode.

| Value | While ReShade is on | Why |
|---|---|---|
| `extra_libraries` | The lines below, and then the player's own | What is loaded, in this order |
| `extra_libraries_enabled` | `true` | The one switch for the whole list. Lines of the player's own load too while ReShade is on |
| `extra_libraries_signature` | Empty after a change, until the launcher fills it in | It belongs to the exact text of the list, and only the launcher makes it |
| `xxmi_dll_inject_mode` | `DIRECT` | ZZMI is then loaded from the list, in its place there. With `HOOK`, the usual mode, the launcher loads ZZMI in another way |

```
ZZMI/d3dcompiler_47.dll
ZZMI/ReShade/ReShade64.asi
ZZMI/d3d11.dll
```

- **`d3dcompiler_47.dll` is ZZMI's own copy of the compiler for ReShade's filters.** It is listed only when the game runs through Wine or Proton, since Windows has one.
- **`d3d11.dll` is ZZMI.** Without that line the launcher loads ZZMI before everything in the list, and ReShade was tried in the order above.
- **The lines start with the ZZMI folder as the launcher has it**, which can also be a full path.

**Only `LauncherConfig.write` changes that file.** It reads the file again right before the write, replaces the four values, and leaves every other byte as it was. When one of the values is missing, nothing is written.

**The launcher is the one chosen in Settings, or else the one next to the ZZMI folder**, as for Launch game ([`launch-game.md`](launch-game.md#what-it-starts)). It has to use the same ZZMI folder, or its settings say nothing about this ReShade.

### Keep and Reset

**When the list changed outside the launcher, the launcher asks at its next start whether to Keep or Reset it.** It sees that from the signature. The check is there to catch other programs that change the list, and Zenith is one. So Zenith never signs the list, and the card says to press Keep.

- **Keep** signs the list, and the launcher doesn't ask again until the list changes.
- **Reset** empties it. ReShade then reads as off, and turning it on lists it again.
- **The launcher also asks about a list that is off.** So turning ReShade off before Keep was pressed takes its lines out again.

### Why the launcher and the game have to be closed

**The launcher writes its whole settings file from memory**, so a change made while it is open would be lost. The game has ReShade's files in use, and ReShade writes its `ReShade.ini` itself.

| The job | Needs closed |
|---|---|
| Install, on, off, update, Repair, uninstall | The launcher and the game |
| Changing the menu key or Keep filters off the UI | The game. These don't touch the launcher's settings |

**A job that downloads looks at the start, and again right before it changes anything.** When Zenith can't look for the launcher, that counts as open (`PlatformService.isLauncherRunning`). A guess could lose settings. That look hasn't been tried with the launcher really open.

## 5. The jobs

**None of the jobs asks anything, and ReShade has one job at a time**, as every addon ([`addons.md`](addons.md#3-the-jobs)). Everything is downloaded and checked first, and put together in `ZZMI/.zenith-reshade`. That folder is deleted at the end of the job, and so are the downloads.

### Install, and what stops it

**The folder goes into place, then the record is written, and the launcher's settings come last.** When one of these fails, the ones before it are taken back. If the folder can't be deleted then, ReShade is installed and off, and can be uninstalled. After an install that works, it is on.

An install is refused, with nothing downloaded, when:

| Found | Why |
|---|---|
| The launcher or the game is open | §4 |
| No launcher uses this ZZMI folder, or it has no settings yet because it was never started | Nothing would load ReShade |
| A launcher older than 2.4.1, or one that doesn't say its version | Since 2.4.1, XXMI DLL Injection Mode is a setting of its own ([release notes](https://github.com/SpectrumQT/XXMI-Launcher/releases/tag/v2.4.1)). ReShade was tried with 2.5.0 |
| A line in the launcher's list whose file name has `reshade` in it, also when the list is off | Two ReShades in one game |
| A `ZZMI/ReShade` that isn't in Zenith's record | Zenith didn't make it, so it never writes in it |
| `ReShade64.dll`, `dxgi.dll` or `d3d11.dll` next to the game, with the name of ReShade's author in it | The names that ReShade's own installer uses. Other programs use them too, so the content decides |

**For the last one Zenith looks into the game's folder, and only reads there.** The folder is the one in the launcher's settings. When it isn't set or can't be reached, this check is skipped.

### On and off

**Turning it on lists ReShade, and turning it off gives the launcher its earlier settings back.** What the player changed there since stays: a line they added or removed, or another mode.

- **When Zenith's lines are the only ones and the launcher has signed them, off only disables the list.** Turning ReShade on again then brings no new question.
- **When the player has lines of their own, off takes Zenith's out.** The launcher asks again after the next on.
- **ReShade can't go on while `ReShade64.asi` is missing.**

### Update

**Update is offered when:**

- this Zenith has a newer ReShade than the record says;
- `ReShade64.asi` is gone while ReShade is off;
- with Keep filters off the UI on, there is a newer list of the UI, or REST's own file is gone.

**It puts ReShade in place again, and REST while that is in use.** The filters that come with ReShade are replaced only when its version is a newer one. Otherwise just the missing ones come back. What is the player's always stays (§2). When a file can't be placed or the record can't be written, the old files come back.

### A missing file, and Repair

**When a listed file isn't there, the launcher refuses to start the game.** So a `ReShade64.asi` that disappears doesn't only cost the filters. A virus scanner can take it, or the player deletes the folder.

- **The card says so and offers Repair**, which is an update that needs no newer version. Without one, the filters that are there stay. It also works when the whole folder is gone.
- **Turning ReShade off works too**, and the game then starts without it.
- **Zenith looks for the file right before it lists it**, since a scanner can take it moments after an install.

### Uninstall

**The launcher gets its settings back first, and then the folder goes to the trash, presets included.** It asks nothing. The order matters: a folder that is gone and still listed would keep the game from starting.

- **When the trash refuses, ReShade is still installed, and off.** Delete for good is offered, as for a mod ([`deleting-mods.md`](deleting-mods.md#3-when-the-trash-cant-take-it)).
- **Without a launcher that uses this ZZMI folder, nothing is changed or deleted**, since Zenith can't tell whether ReShade is still listed. The user can delete the folder by hand.

## 6. The menu key

**ReShade's menu opens with F11 after an install.** ReShade's own choice is Home, which many keyboards don't have. The player picks filters and presets in that menu, so the card names the key.

- **It is `KeyOverlay` under `[INPUT]` in `ReShade.ini`**: the Windows code of the key, and then Ctrl, Shift and Alt as 0 or 1. So `122,1,0,0` is Ctrl and F11.
- **It is recorded with the button from Edit info** ([`key-editing.md`](key-editing.md#3-recording)). A combination with the Windows key is refused, since ReShade has no place for it.
- **Only that value changes.** A missing line is added, and a missing `ReShade.ini` comes back with the settings of a first start.
- **Zenith shows the key in the file**, also one that was set in ReShade's menu. Without a line it shows Home, which ReShade then uses.

## 7. Keep filters off the UI

**ReShade draws its filters over the finished picture, so they cover menus and buttons too.** This setting has them drawn right before the game draws its UI. It is off at first, since it needs a build of ReShade with a higher risk (§8). A window says so before it is turned on.

Three things make it work:

- **ReShade's build with full add-on support.** The normal build loads no add-ons. It takes the same name, `ReShade64.asi`, so the launcher's list stays the same and the launcher doesn't ask again.
- **REST** (ReShade Effect Shader Toggler, in the version called REST Enhanced), an add-on for ReShade. It draws the filters right before the first shader on a list.
- **The list of the shaders that draw the game's UI**, from UIFIX, a file on GameBanana's mod 649933.

### The list

**The file is the one current file named `uifix` and digits**, with or without the short code that GameBanana may add. The same page has a preset, which isn't used. When no file fits, or more than one does, the list isn't supported.

**It has to have this shape** (`uiShadersIn`), in its `ReshadeEffectShaderToggler.ini`:

- one group at most, by `AmountGroups` under `[General]`;
- under `[Group0_PixelShaders]`, an `AmountHashes` of at least 1, and that many `ShaderHash` lines, each a number.

**Zenith takes only the numbers and writes REST's settings itself** (`restIni`), for every filter. UIFIX's own settings are for ten filters. Its licence, CC BY-NC-ND, is also why the file is downloaded and never comes with Zenith.

**A game update can change the UI's shaders.** Filters may then cover the UI again until UIFIX has a newer list. The card shows that as an Update. When the page is read is in [`addons.md`](addons.md#8-checking-for-updates).

### On and Off

| | Turned on | Turned off |
|---|---|---|
| `ReShade64.asi` | The build that loads add-ons | The normal, signed build |
| `ReshadeEffectShaderToggler.addon64` and `.ini` | Placed | Removed |
| REST's filters in `reshade-shaders/Shaders` | Placed | Removed |
| All other filters, `ReShade.ini`, the presets, the launcher's settings | Unchanged | Unchanged |

- **Both directions need the internet**, since Off has to download the normal build again.
- **The setting changes as a whole or not at all.** When a file can't be placed, or a virus scanner takes ReShade or REST right away, everything is as it was.
- **Off removes only the files that Zenith placed**, from the list in the record. When the player has a file of their own with a name that REST needs, nothing is changed, and the message names that file.
- **What the player saved in REST's own menu is lost with Update, Repair and Off.** REST saves it in the same `.ini` that has the list, which Zenith writes anew or removes.
- **Uninstall forgets the setting.** After a folder that was deleted by hand, an install keeps it.

### A list that can't be used

| | Can't be fetched | Isn't supported |
|---|---|---|
| **Turning the setting on** | It stays off, and can be tried again | It stays off, with Report on GitHub |
| **Update** | ReShade is put in place with the list from the record. While there still is an update, the card says that the download failed and offers Try again | ReShade is put in place with the list from the record, with Report on GitHub on the card |
| **Repair, or an install after the folder was deleted** | The list from the record is used, and nothing is said | As for Update |

**An update never waits for the list**, since a missing `ReShade64.asi` stops the game and an old list doesn't. A file with another shape is remembered in `addons.json` and not offered again, as for other addons ([`addons.md`](addons.md#when-no-file-fits)).

**When only REST's file is gone after an Update or Repair, the rest stays in place.** The game then works, with filters over the UI. The job reads as failed, and the card offers Update.

## 8. Bans

**Nobody can promise that an account is safe with ReShade, and Zenith never says that it is.** The card says so before an install, and a window says more before Keep filters off the UI is turned on.

| Source | Says |
|---|---|
| [HoYoverse's Fair Use Statement](https://www.hoyolab.com/article/30585630) for the game, July 2024 | "Any plug-ins, boosters, and other third-party tools that affect the fairness of the game are strictly prohibited", up to a permanent ban. It doesn't name ReShade or mods |
| [ReShade's author, at the release of 5.0](https://reshade.me/releases/7749-5-0) | The normal, signed build has add-ons mostly disabled so that it stays safe in multiplayer games. The build with full add-on support isn't whitelisted by anti-cheat providers, is for singleplayer games only, and may cause bans in multiplayer games |
| The XXMI Launcher, beside its XXMI DLL Injection Mode | `HOOK` is potentially less prominent for anti-cheats than `DIRECT`, the mode that Zenith sets for ReShade |

**Not known:** whether the game looks for ReShade, whether it tells the two builds apart, and whether anyone was banned for either.

- **The normal build is the default** because it is the one that ReShade's author calls safe in multiplayer games.
- **That build gives filters no depth information when it detects a multiplayer game.** Whether it takes this game for one isn't known, and filters that need depth haven't been tried.

## 9. `reshade.json`

**`<appData>/reshade.json` says where Zenith installed ReShade, and what the launcher's settings were before.** Without it Zenith couldn't tell its own ReShade from someone else's, or give the launcher its settings back.

```json
{
  "schema_version": 1,
  "installed": {
    "/path/to/ZZMI": {
      "version": "6.9.1",
      "original": { "list": "", "signature": "", "enabled": false, "mode": "HOOK" },
      "ui": {
        "list_file": 1617403,
        "shaders": [1234567890],
        "files": ["ReshadeEffectShaderToggler.addon64", "ReshadeEffectShaderToggler.ini"]
      }
    }
  }
}
```

- **There is one record for each ZZMI folder**, by its path without links. With another ZZMI folder in Settings, the ReShade in the first one stays as it is.
- **`original` has the launcher's four values from before the first install.** An install after the folder was deleted by hand keeps them.
- **`ui` is `null` while filters may cover the UI.** Otherwise it has GameBanana's id of the list's file, the shaders on it, and the files that are there only for this setting, which Off removes.
- **A file that can't be read is never written over.** The card then shows an error and no buttons, and every job is refused.
