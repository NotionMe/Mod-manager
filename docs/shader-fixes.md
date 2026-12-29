# Shader fixes: mods that replace the game's shaders

How a mod's shader files get into ZZMI's shader folder while the mod is on, and out of it when it is off.

| To read about | Go to |
|---|---|
| How ZZMI finds a shader file | [§1](#1-how-zzmi-finds-a-shader-replacement) |
| What mods ship, and where an import puts it | [§2](#2-what-mods-ship-and-how-an-install-lays-it-out) |
| Turning a mod on, and when that is refused | [§3](#3-switching-a-mod-on) |
| Turning a mod off | [§4](#4-switching-a-mod-off) |
| What the app remembers | [§5](#5-the-record) |
| Updates, another library, and two copies of a mod | [§6](#6-where-it-runs) |
| What isn't covered | [§7](#7-known-and-not-built) |

Not here: shaders that a mod loads from its own `.ini` (`CustomShader`, `ShaderRegex`). Those are ordinary files of the mod, with one catch ([§7](#7-known-and-not-built)).

The code is `services/shader_fixes/`, the archive layouts in `ArchiveService`, and `screens/components/shader_fixes_notices.dart`.

---

## 1. How ZZMI finds a shader replacement

**ZZMI reads shader files from one folder, and never from `Mods/`.** ZZMI is 3DMigoto, and the folder is the `override_directory` under `[Rendering]` in `d3dx.ini`, relative to the ZZMI folder and normally `ShaderFixes`. This doc calls it ZZMI's shader folder. The user picks the ZZMI folder in Settings ([`configuration.md`](configuration.md#picking-the-zzmi-folder)).

- **It opens a file by its exact name**: `<16-hex hash>-<vs|ps|cs|gs|hs|ds>` and then `_replace.bin`, `.bin`, `_replace.txt` or `.txt`, in that order. It doesn't look in folders below that. Those are there only for `#include`.
- **In `Mods/` it reads only `.ini` files.** So a `ShaderFixes/` in a mod's folder does nothing, and is a safe place for the files while the mod is off.
- **A `.bin` counts only when its modification time is the same as its `.txt`'s.** Otherwise the `.txt` is compiled again. A `.bin` alone is used as it is.
- **ZZMI writes in the folder itself.** With `cache_shaders = 1` it puts a `.bin` next to each `.txt` it compiles, and dumping shaders makes `.txt` files. Not every file there comes from a person.
- **There is one file per hash.** Of two mods that replace the same shader, the last one copied would win.
- **A new file needs a restart of the game.** F10 reloads files that changed, and finds new ones only while hunting is on.

## 2. What mods ship, and how an install lays it out

**Shader files are a part of a mod, and stay in `<mod>/ShaderFixes/`**: one folder in the library, one switch, one update. No mod was found that ships them without an `.ini`:

| Category | Mods looked at | With shader files | Together with an `.ini` | In separate downloads |
|---|---|---|---|---|
| Other/Misc | all 269 | 27 | 26 | 1 |
| UI | all 286 | 9 | 9 | 0 |
| Character Skins | 600 of 4,993, picked at random | 9 | 9 | 0 |
| Bangboo Skins | all 49 | 0 | | |

Measured 2026-09-26, from `_aArchiveFileTree` of every current file.

### A shader folder with another name

**Some authors name the folder differently**, such as `PUT THESE IN SHADERFIXES`. A folder counts as one when all of this is true:

- its name contains "shader", in any case;
- a shader file is directly in it, named as in §1 (`isShaderReplacementName`). ReShade's `Shaders` and `reshade-shaders` have none, and stay as they are;
- no `.ini` is directly in it, since that would be a mod;
- no `.ini` refers to something in it: none in the mod, or in the whole archive for a folder at its root.

The name tells the two kinds apart, and the `.ini` check protects a folder that the mod loads itself. Of 1,224 mods (2026-10-16), 50 folders with another name than `ShaderFixes` had shader files. The 2 with "shader" in the name were both meant for ZZMI. The other 48, such as `ps/`, `vs/` and `res/`, include folders that a mod's own `.ini` loads, and stay as they are.

**The shader files and all folders in it move to `<mod>/ShaderFixes/`.** Other files, such as a readme, stay in the mod under the old name. In ZZMI's shader folder, two mods that each bring a different `readme.txt` could never be on together (§3).

- **A mod that has a `ShaderFixes/` keeps its other folder as it is**, and of several only the first by name moves. Two sets in one folder could hold two files with one name.
- **Nothing is asked.** When the archive has several mods, the folders window ([`importing-mods.md`](importing-mods.md#the-folders-question)) names the folder that the files came from.

### Layouts of an archive

`ArchiveService._prepareDirectoriesForImport` handles these, and then `_moveShaderFoldersIn` for each mod:

| In the archive | Example | Becomes |
|---|---|---|
| `<mod>/ShaderFixes/` | Vivian Summer | the same |
| An `.ini` and `ShaderFixes/` at the root | Remove Character Screen Shadow | one mod, named after the archive |
| `Mods/<mod>/` and `ShaderFixes/` | JiggleForge | `<mod>/ShaderFixes/` |
| An `.ini` in `Mods/`, and `ShaderFixes/` | No Outlines | one mod, named after the archive |
| `ShaderFixes/` and a readme | Censor Remover | one mod with only `ShaderFixes/` |
| Several mods and one `ShaderFixes/` | packs for several characters | each mod without shader files of its own gets a copy |
| `<mod>/PUT THESE IN SHADERFIXES/` next to `<mod>/PICK ONE AND PUT IT IN MODS/<variant>/` | Move Agents in Menu | one mod, with `ShaderFixes/`, its readmes and both variants |

**A shader folder with another name at the root works like a `ShaderFixes/` there**, when there is no real one. Only the first by name does, and any other stays a folder of its own.

- **Several mods each get a copy**, since nothing says which of them needs the files. Giving them to one would tie the others to its switch. The copies are the same, so the mods can be on together, and the files go with the last one (§4).
- **When every mod has shader files already**, the set becomes a mod of its own, `<archive> ShaderFixes`.
- **A mod with only shader files is a mod like any other.** The folders window marks it, and nothing warns about its missing `.ini`.
- **The files' dates are kept** from the archive to the library, or a `.bin` that came along would be worthless (§1).
- **A zip whose names have `\` in them** is unpacked into folders.

### When an installed mod is updated

**An update, a reinstall and a patch unpack in the same way**, so an older mod gets its shader folder sorted at its next update.

One case goes differently: a shader folder at the root that was once installed as a mod of its own. Unpacking now moves it into the mods, so the update finds no folder of that name ([`applying-updates.md`](applying-updates.md) §4).

- **With several other mods in the archive**, the update says that the layout changed, and the user picks the folders once.
- **With one other mod**, that mod's folder looks like the shader folder with a new name. Updating the shader mod alone then writes the other mod's files into it, without asking. Updating both together is refused.

## 3. Switching a mod on

**The shader files are copied before the link is made**, so a refusal leaves the mod off (`ModManagerService.activateMod`). Every file under `<mod>/ShaderFixes/` goes to the same place in ZZMI's shader folder, with its date.

| What is there already | What happens |
|---|---|
| Nothing | The file is copied |
| The same file | It is used as it is, without copying. When another mod placed it, both now hold it. When the app doesn't know it, it is adopted as **external**: the mod uses it, and the app never deletes it. A note says so |
| This mod's own earlier version, not changed since | It is replaced |
| Anything else | **The mod stays off, and nothing is copied** (`ShaderPlacementRefused`). The message names the files, and the mod that placed them if one did |
| A link, also on the way to the file, and also when the file behind it is the same | Refused as well. Writing through it would change a file somewhere else |

- **All or nothing**, since half a shader fix is a broken one.
- **Contents are compared by md5, and names without case.** The folder is listed once for that, since asking Linux for one name would miss a file that differs only in case, and ZZMI under Wine treats those as one.
- **A file the app placed and somebody changed counts as unknown.**
- **A record that another mod placed a file doesn't stand in the way when the file is gone.** When that mod needs the same file, it holds the new copy as well.
- **Without a `d3dx.ini`, a mod with shader files is refused**, since there is no trustworthy place for them. Other mods aren't affected. Settings warns about it.

**It is asked before anything else changes** (`checkActivation`). Otherwise One at a time would turn the character's other mod off for a mod that then doesn't come on. The files of the mods that are about to go off don't count as free, so two mods with a different version of one shader can't be swapped by turning on the second ([`library-screen.md`](library-screen.md) §10).

**When a copy fails halfway, everything this placement did is undone**, as when the link can't be made. The file being written is deleted if it is the app's own, and folders left empty go too. What the mod held before stays: a duplicated folder can still be on.

**Copies and not links**, for two reasons: a link to a file needs Developer Mode on Windows, and ZZMI's `.bin` files would end up in the library.

## 4. Switching a mod off

**The link goes first, and then the shader files.** Deleting a mod does the same before its folder goes. The files are removed from the folder they were placed in, also when Settings has another one by now.

| The file | What happens |
|---|---|
| Another mod that is on holds it, or it is external | It stays, and this mod lets go of it |
| Nobody else holds it, and it is as it was placed | It is deleted, with its `.bin` |
| Somebody changed it | It stays, and the app forgets it |
| It is a link now | It stays, and the app forgets it |
| It can't be deleted, as when the game holds it open on Windows | The app remembers it, and turning the mod on and off again takes it out. When the mod is deleted, it is forgotten |

- **The `.bin` next to a deleted `.txt` goes whatever is in it**, unless someone else holds it. ZZMI writes it, and a `.bin` alone would keep the shader working.
- **An `.ini` that the XXMI Launcher renamed is found again.** At every start the Launcher renames `help.ini`, `mouse.ini`, `upscale.ini` and `3dvision2sbs.ini` in this folder to `DISABLED_<name>.ini`, or `DISABLED_<name>_<n>.ini` when that is taken. When a placed `.ini` is gone, one such copy with the same md5 is deleted, the one with the highest number. With more than one, ZZMI's own had the same bytes, so removing any of them leaves the folder as it was. Any `.ini` is looked for, in case the Launcher's list grows. ZZMI doesn't load these, so the game needs no restart.
- **Folders that become empty are removed**, and never the shader folder itself.
- **Everything else stays**: ZZMI's own files, shader dumps, and what the user copied in.
- **When ZZMI's shader folder is gone, the record is kept**, and the files are removed once it is back.

## 5. The record

**`<appData>/shader_fixes.json` lists every file that the app placed or adopted:** the shader folder, the path in it, its md5, which mods hold it, and whether it is external. It is about this computer, so it isn't in the sidecar, which travels with the mod.

- **A mod is known by its `uid`** ([`metadata-schema.md`](metadata-schema.md)), so renaming it changes nothing. A duplicated folder has the same `uid`. Turning either copy off takes the files away from both.
- **It also has the folder that each mod's files last came from.** That is how a copy on an unplugged drive is still known (§6). It follows a rename, and a change of library that moves the mod. Of two folders with one `uid` it is the last one that was turned on, so the other isn't recognised while its drive is away.
- **An entry counts only for its own shader folder.** In a second ZZMI folder, a file of the same name is unknown.
- **When the record is lost or can't be read, every file in ZZMI's shader folder is unknown.** The next time a mod is turned on, its own files are adopted as external and stay for good. One that has changed since refuses the mod.

## 6. Where it runs

**Everything that turns a mod on or off places or removes its shader files**, since it all goes through `activateMod` and `deactivateMod`: the switches, the bulk actions, One at a time, loadouts, and an update, which turns the mod off while it writes (`ModActivationPort`). Deleting a mod and changing the library do it on their own (`deleteMod`, `relinkLibrary`).

**When a mod's shader files are refused on the way back on after an update, it stays off**, and the same message appears as from the switch. The update doesn't claim otherwise.

**One notice says that the game needs a restart** when placed files changed, and names the mods (`ShaderRestartNoticeHost`). Changes shortly after each other share one.

### Another copy of the same mod

**A link in ZZMI's `Mods` folder can lead to another copy of the mod**, such as one in the previous library. When this mod takes the link's place, that copy's shader files go, so that the game loads only one set. This happens when a mod is turned on, when a mod that is on gets the name of a dead link, and when the library changes ([`configuration.md`](configuration.md#changing-the-mod-library)).

**The other copy's files are taken out only when all of this is true:**

- **Its `uid` is known**, from its folder, or by the path in the record when the folder can't be read (§5). Otherwise nothing is guessed. If its files are in the way, this mod is refused, and the message says that a copy in a folder the app can't read placed them.
- **It is another `uid` than this mod's.** The same `uid` means the same mod, and the files are this mod's as well.
- **No other working link leads to that copy, or to another folder with its `uid`.** When one does, the copy is still on. If its files are in the way, this mod is refused, and the message names the link.

**In what order:**

- **Normally**, this mod's files are placed, the link changes, and then the other copy's files go. So the game always has one set. A file that both have stays.
- **When the other copy's files are in the way**, they have to go first. The app works out beforehand whether anything else would still refuse, and changes nothing if so. A change of library doesn't do this: that link just stays as it was.
- **When it then fails**, the other copy's files are put back from its own folder, each by itself. One whose place is taken isn't overwritten. A warning names the ones that couldn't be put back, as when that folder is on an unplugged drive or the disk is full.

## 7. Known and not built

- **A shader folder in a zip in the archive** isn't found, since an import unpacks one level (Recolored Aegis addon).
- **A folder that is dragged in** is installed as it is. Only archives get the rules of §2.
- **A folder with "shader" in its name that the mod loads through `CustomShader`, `ShaderRegex` or any other key is moved, and the mod no longer finds it.** Only the `filename`, `include` and `include_recursive` lines of an `.ini` protect a folder, and a `filename` in a section that nothing uses doesn't. None was found.
- **Settings' Storage doesn't count the placed copies**, since they are in ZZMI's shader folder.
- **Not yet run on Windows.**
