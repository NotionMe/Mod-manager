# First run

What the app asks the first time it starts, before there is a library: an opening screen, and then four steps on Windows or five on Linux.

| To read about | Go to |
|---|---|
| The steps, and when something is saved | [§1](#1-the-steps-and-when-anything-is-written) |
| The language and the welcome | [§2](#2-the-opening-screen-and-welcome) |
| Where the app looks for ZZMI | [§3](#3-find-zzmi) |
| Proton, umu and the prefix, on Linux | [§4](#4-set-up-launching-linux-only) |
| The folder for the library | [§5](#5-pick-a-library-folder) |
| Moving mods from ZZMI's folder into the library | [§6](#6-bring-in-mods-you-already-have) |
| What it leaves alone | [§7](#7-what-is-not-done) |

Not here: what the settings mean ([`configuration.md`](configuration.md), [`launch-game.md`](launch-game.md)). The look is on the boards `OnboardingWelcome` (the opening screen), `OnboardingIntro` (step 1), `Onboarding` (Find ZZMI), `OnboardingLaunch`, `OnboardingLibrary` and `OnboardingImport` in [`design/v3/`](../design/v3/README.md).

The code is in `screens/first_run/`, and in `services/zzmi_search.dart`, `wine_prefixes.dart`, `library_folder.dart` and `bring_in.dart`.

---

## 1. The steps and when anything is written

| Step | Windows | Linux |
|---|---|---|
| Welcome | 1 | 1 |
| Find ZZMI | 2 | 2 |
| Set up launching | | 3 |
| Pick a library folder | 3 | 4 |
| Bring in mods you already have | 4 | 5 |

- **Back is the only way back, and keeps every answer.** The list of steps can't be clicked.
- **A step can be left while a file picker is open**, since that is a window of its own. What is picked after that is ignored.

**Nothing is saved before Continue on the library step.** Any save writes `first_run: false` ([`configuration.md`](configuration.md) §2), so after an earlier one, quitting halfway would skip the rest of the setup next time.

**Continue then saves everything, in this order** (`writeFirstRunSetup`):

1. The library is checked against ZZMI's `Mods` folder, and made.
2. The ZZMI folder and the library are saved.
3. The language.
4. The launching settings, each of them, also those that were skipped or not touched. A second Continue after Back therefore saves what the screen shows.

**The folders are saved first**, since any save ends first run. If the language went first and the folders then failed, the setup would be over without a folder.

- **Every failure stays on the step.** A library that is refused shows the reason under the folder. Anything else gets a card that names what wasn't saved, and what comes before it in the list is saved. A setting whose own save only answers false isn't noticed.
- **No links are moved**, unlike a change of library in Settings, as there was no library before. That also goes for a second Continue.

**On the last step the settings are already saved.** Quitting there starts the app as usual next time, and mods that weren't moved are still in ZZMI's `Mods` folder and load as before.

**A development build that opened the setup again** writes `first_run: true` until the setup ends, so quitting at any point opens it once more ([`dev-sandbox.md`](dev-sandbox.md)).

## 2. The opening screen and Welcome

**The language starts as the system's, or English when the app doesn't have it.** Only the opening screen asks for it. It changes at once, and is saved with the rest.

- **The fan of agents is decoration**: no pointer, no focus, and nothing for a screen reader. It is dealt once per run of the app.
- **The example of turning a mod on and off** in step 1 touches no files.

## 3. Find ZZMI

### Where it looks

**A folder counts when it has a `d3dx.ini`** (`resolveZzmiFolder`, [`configuration.md`](configuration.md#picking-the-zzmi-folder)). The search only reads, and looks in the places below and no deeper. It runs the first time the step opens, and again when the user asks for it.

| What | Where |
|---|---|
| **XXMI Launcher on Windows** | `%APPDATA%\XXMI Launcher`, its quick install |
| **XXMI Launcher on Linux** | `~/Games/XXMI Launcher`, `~/XXMI Launcher`, and in every Wine prefix `drive_c/XXMI*` and `drive_c/users/*/AppData/Roaming/XXMI Launcher` |
| **Twintail Launcher's own ZZMI** | `extras/xxmi/zzmi` in `~/.local/share/twintaillauncher`, in `~/.var/app/app.twintaillauncher.ttl/data/twintaillauncher` (Flatpak), or in `%APPDATA%\twintaillauncher` |
| **The old ZZMI without a launcher** | A folder with `3DMigoto Loader.exe` and `d3dx.ini`, when it is where a launcher could be |

- **A launcher's folder has `Resources/Bin/XXMI Launcher.exe`.** Its ZZMI folder is `importer_folder` under `Importers › ZZMI › Importer` in `XXMI Launcher Config.json`, from the launcher's folder unless it is a full path. When the config doesn't say, it is `ZZMI/`.
- **On Linux a Windows path in there**, such as `Z:/home/…`, goes through the prefix's drive letters. If that fails it is `ZZMI/` as well.
- **A folder is listed once**, by its real path, even when it is found in two ways.

**The Wine prefixes on Linux** (`findWinePrefixes`), each a folder with `drive_c` or `pfx/drive_c`:

| Program | Folders |
|---|---|
| Steam | `steamapps/compatdata/*/pfx`, in every library in `libraryfolders.vdf` |
| Heroic | `~/Games/Heroic/Prefixes/*/*` |
| umu | `~/Games/umu/*` |
| Bottles | `bottles/*`, native and Flatpak |
| Lutris | `~/Games/*` |
| Twintail | `compatibility/prefixes/*/pfx`, native and Flatpak |

**A development build looks only in its sandbox's `XXMI/`** ([`dev-sandbox.md`](dev-sandbox.md)). A ZZMI folder that turns out to be outside, by a link or the launcher's config, is skipped before anything in it is read.

### What a card says

- **Its title is the kind of install.** Two of one kind differ only by their paths.
- **Its mods** are the folders and links in its `Mods` folder, without hidden ones and the app's own temporary ones (`DISABLED.zenith.`).
- **When it was last used:**
  - **With XXMI**, the last `ApplicationEvents.Launch()` line in `XXMI Launcher Log.txt` while ZZMI was the loaded package. XXMI counts its launches in the same way (`get_launch_counters_from_log`): a `Loaded package:` line for another importer makes that one the current one. The time is local, and a line without one is skipped.
  - **For the old ZZMI**, the date of `d3d11_log.txt`. Its own `d3dx.ini` turns that log on, so it is written at every run.
  - **For Twintail's ZZMI, and without either of these, the card doesn't say.** No other file is written at every run.

**Recommended is the one used last**, when at least two are found and one of them has a time. The step starts with that one selected, or with the only one. Otherwise nothing is selected, and Continue waits.

**Choose a different folder** adds a card and selects it, or selects the one that is there already. It is read as in Settings, so XXMI's own folder or the `Mods` folder will do as well ([`configuration.md`](configuration.md#picking-the-zzmi-folder)). A folder without a `d3dx.ini` is accepted, with the warning that shader fixes can't be installed. A development build refuses a folder outside its sandbox.

**When nothing is found, the step links to the XXMI Launcher's latest release**, since that is what installs ZZMI, and the user can check again without restarting the app. A folder picked by hand stays in the list and stays selected.

**When the search fails, it counts as finding nothing.** Choosing a folder still works.

## 4. Set up launching (Linux only)

**Every row is a setting from Settings › Launching ([`launch-game.md`](launch-game.md)), filled in with what was found.**

| Row | Starts as |
|---|---|
| **XXMI Launcher** | The one next to the chosen ZZMI folder, which is saved as nothing, as after Settings' Reset. With none there, the launch button asks for it the first time it is pressed. A picked one is saved as `launch_target` |
| **Proton** | The recommended build, or else the newest of the others ([which builds are shown](#which-builds-are-shown)). Wine builds aren't listed: they are chosen in Settings. A picked folder needs a `proton` file |
| **Use umu-launcher** | On when `umu-run` is found. Without it the switch is off and can't be used, and Proton is started directly |
| **Wine prefix** | See below. A picked one gets the same warnings as in Settings |
| **Launch arguments** | The default. Left like that, they are saved as nothing, which also clears a text from an earlier Continue, so the default can still change with the app |

**The prefix must be the one with the game**, since XXMI starts the game in its own prefix. The board suggests a new folder, which would have no game in it. So the app suggests (`suggestWinePrefix`):

1. **The prefix that the ZZMI folder is in.**
2. **The prefix where the game ran last**, by the date of its `Player.log` in `drive_c/users/*/AppData/LocalLow/miHoYo/ZenlessZoneZero/`, among those of §3.
3. **None**, with a note to choose it. Continue still works.

When `drive_c` is in a `pfx` folder, the folder above `pfx` is suggested, which both umu and Proton expect.

- **Continue waits** until a build is selected, and the searches for umu and the prefix are done.
- **Skip saves the default for every row**, which also undoes what an earlier Continue kept.
- **A search that fails counts as finding nothing.** Without any Proton, Continue waits until Check again finds a build or the user picks a Proton folder. Skip still works.

### Which builds are shown

**Only the newest build of each family has a row: Proton-GE, DWProton and Proton-Cachy.** Many systems have dozens of builds, and the older ones are rarely the right choice. The rest is folded away under one line that counts them. Folded out, they stand under their family, newest first, with Valve's own and unknown builds last under Other.

**One build is marked Recommended: the newest of the three.** The three families have the fix for this game in umu-protonfixes, and run ZZZ with mods. Old builds of them don't have the fix, such as GE-Proton 8. Settings marks the same one and uses the same order.

- **An older build that was picked keeps its own row** when the list is folded again, also after another is picked.
- **Without any of the three**, the newest other build has the row, and nothing is recommended.
- **A family is known by the folder's name**, in any case: `GE-Proton…`, `dwproton…`, and `proton-cachyos…` or `cachyos-…`. For another name, such as `Proton-GE Latest`, it is the release in the build's `version` file (`1797275376 GE-Proton11-19`). A Wine build never has one, whatever it is called.
- **The release is shown under a name without a version in it.**
- **Of two folders with the same release, the one without a version in its name goes first**, since such a folder is kept up to date by what installed it.
- **DWProton is among them although Twintail refuses to start XXMI on any runner with "dw" in its name.** `dwproton-11.0-15` runs ZZZ with mods.
- **The newest has the highest numbers in its name, or in its release when the name has none**, compared one by one: `GE-Proton11-17-x86_64` is 11, 17. The families number differently, so between them this is only a rough order. A build without a version comes last. So does Proton Hotfix, whose release starts with a date.

## 5. Pick a library folder

**The suggestion is `ZZZ Mods` in the home folder**, or `ZZZ Mods (2)` and so on when the name is taken by something that isn't a folder. It is made only at Continue. A development build suggests its sandbox's `library/`, reads nothing in the home folder, and refuses any folder outside.

- **When the suggested folder, or one that the user picks, has mods that the app recorded, it is offered as an earlier library**, and used as it is, with its notes and update tracking. One such record (`<mod>/.zenith/metadata.json`) is enough. The card counts its folders, characters and size.
- **Every folder is read again when the step opens**, since an earlier Continue may have made one.
- **The free space is the drive's**, found by the nearest folder on the path that exists.
- **A folder that overlaps ZZMI's `Mods` folder is refused**, with the reason, and Continue waits (`libraryOverlap`, [`configuration.md`](configuration.md#folders-that-are-refused)).

**Two lines of the board are different in the app, since they weren't true.** Each mod has its own folder, and not each character. And the library can be changed later in Settings, but not moved: the user moves the folder, and points the app at it.

## 6. Bring in mods you already have

**This moves the mods in ZZMI's `Mods` folder into the library, and puts a link where each was.** The game then loads exactly what it did before.

**It lists every real folder there**, grouped by the character that an import would guess, and all ticked. Links, loose files, names that start with `.` and the app's own temporary folders aren't listed. An unticked mod stays as it is.

- **A folder that starts with `DISABLED` comes in off**, since ZZMI doesn't load it ([`configuration.md`](configuration.md) §2). Any other comes in on.
- **The list is read each time the step opens**, and nothing can be moved until it is there. An older list could be of another ZZMI folder.
- **A `Mods` folder that can't be read says so**, with Try again. An empty list would hide the mods in it. One that doesn't exist has nothing to bring in.
- **Sizes come after the list**, one folder at a time, so a large folder doesn't hold up the step.

**The ticked mods are moved one by one** (`bringInMods`): each gets a name, is moved and recorded, and is turned on again if it was on.

### The name in the library

**The folder's name, changed where the library or ZZMI would refuse it** (`libraryNameFor`), so that every mod shows up under the name that the step gave:

- Every `DISABLED` at the start goes, with the spaces, dots, `_` and `-` after it.
- So do dots and `__` at the start, which would hide it, and dots at the end.
- `\ / < > : " | ? *` become spaces. A device name such as `CON` gets a `_` in front, and an empty name becomes `Mod`.
- **A name that the library or the `Mods` folder has already** gets ` (2)` and so on, without looking at case. The link then never takes something else's place. When a thousand numbers are taken, the folder stays.

### The move

**On the same file system it is a rename**, which keeps links in the folder.

**To another one, such as another drive or partition, it is a copy, and at no moment is the mod in neither place:**

1. A folder with a link anywhere in it stays, since a copy can't make links again. So does one that doesn't fit.
2. It is copied to a hidden name in the library, `.zenith-bringing-in.…`, and then renamed. The game still loads the original.
3. The original gets a `DISABLED.zenith.` name, which ZZMI doesn't load, and is then deleted.

| When | Then |
|---|---|
| The copy fails | It is deleted, and the original stays |
| The original can't be renamed | The copy is deleted, and the original stays. When the copy can't be deleted either, the mod is in both places, off in the library, and All set says so |
| The original is already gone | The copy is the mod |
| The original can't be deleted at the end | It stays under its `DISABLED` name, and the log has it |
| The app stops while copying | The original still loads. The hidden copy is deleted when the list is next read, before the next moves, or when the library is first read after a start |
| The app stops after the copy is in the library | Before the original has its `DISABLED` name, it still loads, and the copy is off in the library. After that the mod is in the library, and the original stays under that name. Nothing cleans up either |

**Only a folder directly in the library whose name starts with `.zenith-bringing-in.` is cleaned up like that**, and never during a move.

### Recorded and turned on

- **The record is what an import writes**: a `uid`, the character and the automatic tags.
- **A mod that was on is turned on in the usual way**, with its shader files ([`shader-fixes.md`](shader-fixes.md) §3). One at a time doesn't count here, since the game loaded them all before.
- **When that is refused or fails**, the mod is in the library and off.

### Stopping, and what is reported

- **Stop finishes the mod it is on**, and leaves the rest in ZZMI's folder. Closing the window does the same. There is no Back once the moves start.
- **A folder that can't be moved stays**, such as one that the game holds open on Windows.
- **All set names every mod** that stayed, that Stop left, or that is off now and was on, with the reason.
- **Skip ends the setup** without moving anything.
- **Every move and every failure is logged with both paths.**

## 7. What is not done

- **Wine builds, gamescope and scripts** are set up in Settings.
- **The app never changes XXMI's config, and never moves or copies an XXMI install.**
- **The search doesn't go through other folders.** A ZZMI somewhere else is chosen by hand.
