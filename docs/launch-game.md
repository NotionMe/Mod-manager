# Launch game

How the sidebar's **Launch game** button starts the game with mods, on Windows and on Linux.

| To read about | Go to |
|---|---|
| Which program it starts | [What it starts](#what-it-starts), [Arguments](#arguments) |
| Starting it on Windows | [Windows](#windows) |
| Wine, Proton and umu-launcher | [Linux](#linux) |
| The game's window opens and closes at once | [When the game closes itself under umu](#when-the-game-closes-itself-under-umu) |
| Why the screen stays on during the game | [Keeping the screen awake](#keeping-the-screen-awake) |
| What the user is told | [What the button reports](#what-the-button-reports) |
| Knowing that the game runs, a launch that goes wrong, and the log | [Whether the game is running](#whether-the-game-is-running) |
| What isn't built or tried | [Not done](#not-done) |

Not here: F10, which the user presses in the game ([`mod-reload.md`](mod-reload.md)), and how the first run finds these settings ([`first-run.md`](first-run.md) §4).

---

## What it starts

**The button starts the XXMI Launcher, never the game itself.** XXMI is what puts ZZMI into the game. Started in any other way, the game has no mods.

**With nothing chosen, it is the launcher next to the ZZMI folder.** An XXMI install normally has this layout: `<XXMI>/ZZMI`, and `<XXMI>/Resources/Bin/XXMI Launcher.exe` (`xxmiLauncherBeside`). The names are matched in exact case, since XXMI's installer writes them.

- **The user can choose another file**, in Settings › Launching › XXMI Launcher (`launch_target`), and Reset goes back. When the chosen file is gone, the button says so. It never starts the other one instead.
- **With no launcher at all, the button asks for one**, saves the answer and starts the game. The user doesn't have to visit Settings first.
- **The path is used exactly as it was picked**, with its links and without tidying it up. XXMI finds its settings from the path it was started with, and some setups run it through a link in the game folder.

**The button doesn't use the entries for the game in Heroic, Lutris, Steam or Bottles**, and doesn't read the game's folder from XXMI's settings. That would be a second copy of what the user has set up already. All of them end in the same call, XXMI with its arguments in the game's prefix, and the app makes that call itself. The app reads that folder for one other thing: an install of ReShade looks there for another ReShade ([`reshade.md`](reshade.md#install-and-what-stops-it)).

## Arguments

**Launch arguments in Settings is one line of text** (`launch_arguments`), and is `--nogui --xxmi ZZMI` until the user changes it ([`configuration.md`](configuration.md#launching-the-game)). It is saved on Enter or when the field loses the focus, and the button uses what is in the field, saved or not.

- `--nogui` starts the game without XXMI's window. XXMI closes a few seconds after the game is up.
- `--xxmi ZZMI` picks Zenless Zone Zero. XXMI remembers it as its choice.
- With no arguments, XXMI's own window opens, and the user starts the game from there.
- XXMI passes an argument it doesn't know on to the game.

Two things to know about XXMI: its exit code is 0 whatever happens, so it says nothing. And when it has an update, it asks about that first, in a window of its own.

## Windows

**The launcher is started with `ShellExecuteW`, as a double-click does it**, from its own folder.

- XXMI asks for administrator rights. `Process.start` fails on that with error 740, and `ShellExecuteW` shows Windows' question.
- The path isn't part of a command line. With `cmd /c start`, a folder named `R&D` would break it.

Any type of file can be chosen. A `.lnk` or a `.bat` starts as with a double-click, and gets the arguments.

## Linux

**XXMI is a Windows program, so it needs Wine or Proton. It starts the game in its own prefix, so that has to be the prefix the game is installed in.**

Three settings say how. They show where `PlatformService.launchesThroughWine` is true:

| Setting | Key | Is |
|---|---|---|
| **Use umu-launcher** | `wine_use_umu` | On by default. Only matters to a Proton |
| **Proton** | `wine_runner` | The build to run it with ([the list](#the-list-of-builds)) |
| **Wine prefix** | `wine_prefix` | The game's prefix ([its layouts](#the-prefix)) |

### What is run

| The build | Program | Before the exe | Environment |
|---|---|---|---|
| Not chosen | `wine`, from PATH | | `WINEPREFIX`, when there is a prefix, and [`WINEDEBUG`](#the-launch-log) |
| A Proton, umu on | `umu-run` | | `PROTONPATH` (the folder with `proton`), `GAMEID=umu-zenlesszonezero`, and `WINEPREFIX` when there is a prefix |
| A Proton, umu off | its `proton` script | `waitforexitandrun` | `STEAM_COMPAT_DATA_PATH` (the prefix), `STEAM_COMPAT_CLIENT_INSTALL_PATH=~/.steam/steam`, `STEAM_COMPAT_INSTALL_PATH` (the exe's folder), `SteamAppId=0`, `SteamGameId=0` |
| Any other file | that file, as a Wine | | `WINEPREFIX`, when there is a prefix, and `WINEDEBUG` |

A file is a Proton when it is named `proton`. After the exe come the launch arguments. It runs in the exe's own folder, as XXMI's own shortcut does, with the app's environment.

**Use the same Wine or Proton as the game's own launcher.** A prefix is upgraded to whatever ran in it last.

### Proton through umu-run

**This is the default, since a Proton build is made for the libraries in Steam's runtime and not for the system's.** umu-run starts it in that container: sniper (`steamrt3`) for Proton 10, and `steamrt4` for Proton 11. Steam runs Proton that way, Heroic and Lutris do by default, and GE-Proton supports nothing else.

**The id `umu-zenlesszonezero` is what lets the game start.** Under umu, GE-Proton and builds like it start the game through `umu.exe` in place of Proton's `steam.exe`, and the game's anti-cheat (`mhypbase`) crashes on that after a second. With the id, umu-protonfixes applies its fix for this game: `UMU_USE_STEAM=1`, which goes back to `steam.exe`, with `WINE_DISABLE_VULKAN_OPWR=1` and the game's drive. GE-Proton 10, dwproton, Proton-CachyOS and UMU-Proton have the fix. GE-Proton 7 and 8 don't.

- **umu-run has to be installed**: `umu-launcher` on Arch, or a package from its GitHub releases.
- **Its first run needs internet.** It downloads the runtime to `~/.local/share/umu`, about 195 MB for sniper or 165 MB for steamrt4. Later runs ask for an update and wait for it, and work offline as well.
- **The container sees only some folders:** home, `/mnt`, `/media`, `/run/media`, `/opt` and `/srv`. A game or a library anywhere else, such as in `/games`, is missing there. Mods linked into it most likely don't load, which hasn't been tried.

### Proton started directly

**With umu off, Proton starts with the command Heroic uses without umu.** Nothing has to be installed or downloaded and every folder is visible, but it runs on the system's libraries. It always uses `steam.exe`, so it doesn't need the fix. Not yet confirmed from the app.

**It needs a game id, and the app passes `0`**, as Heroic does, which means no fix for a game. GE-Proton, dwproton and CachyOS's build contain protonfixes. Without `UMU_ID`, `SteamAppId` or `SteamGameId`, that takes the last digits in the prefix's path for the id. A path without digits, such as Heroic's `Prefixes/HoyoPlay`, then stops Proton before XXMI starts.

### The prefix

**An empty prefix means the runner's own.** Wine and umu-run have one, though the game isn't in umu's (`~/Games/umu/umu-zenlesszonezero`). Proton started directly has none, so without a prefix the button refuses to start it.

A prefix folder comes in three layouts, and a runner given the wrong one builds a new prefix without the game in it:

| Layout | Made by | Wine | umu-run | Proton directly |
|---|---|---|---|---|
| `drive_c`, no `pfx` | Wine, Lutris, and Heroic for a Wine game | ✅ | ✅ | ❌ |
| `drive_c`, with `pfx` linking back to the folder | umu, and so Heroic by default for a Proton game | ✅ | ✅ | ✅ |
| Only a real `pfx/`, with `drive_c` in it | Steam, and Heroic without umu | ❌ choose the `pfx` folder | ✅ | ✅ |

**Settings warns about a ❌, and about a folder with neither, but doesn't refuse it.** Nothing else would tell the user. It looks again each time Settings opens.

### The list of builds

**The list names builds as Steam, Heroic and Lutris do** (`dwproton-11.0-5`), since people remember the version and not the folder. System Wine is first, then the Protons in the order of first run ([`first-run.md`](first-run.md#which-builds-are-shown)), then the Wines by name, with numbers compared as numbers. The folder button picks a build from anywhere else, which is then in the list too. A chosen build that isn't found stays in the list.

`findWineRunners` (`services/wine_runners.dart`) looks each time Settings opens:

| Kind | Where |
|---|---|
| Proton (`<build>/proton`) | Steam's `compatibilitytools.d`, in `~/.local/share/Steam`, `~/.steam/root`, `~/.steam/steam` and Flatpak Steam's folder |
| | `steamapps/common/Proton*` in every Steam library (`libraryfolders.vdf`) |
| | `/usr/share/steam/compatibilitytools.d`, for a distribution's packages |
| | `~/.config/heroic/tools/proton`, also of Flatpak Heroic, and `~/.local/share/lutris/runners/proton` |
| Wine (`<build>/bin/wine`) | `~/.config/heroic/tools/wine`, also of Flatpak Heroic, `~/.local/share/lutris/runners/wine` and `~/.local/share/bottles/runners` |

- **A build that is found by two paths is listed once.** `~/.steam/root` usually links to `~/.local/share/Steam`.
- **Flatpak Heroic's builds are the same as the normal ones** and run outside it. Those of Bottles from Flathub are left out, since they may need libraries that only its Flatpak has.
- **One build is marked Recommended**, the same as in first run.

### How the arguments are split

**The text is split into words by the app, without a shell** (`splitCommandArguments`). Nothing is expanded, `$` included.

- Spaces separate words.
- `'…'` is taken as it is.
- In `"…"`, only `\"` and `\\` are special. `""` is an empty word.
- Outside quotes, a backslash takes the next character as it is.
- A quote that isn't closed runs to the end.

### A script instead of the launcher

**A setup that these settings can't describe, such as gamescope or a Flatpak, can be a script.** Choose it as the launcher. It has to be executable, runs in its own folder, and gets the arguments but nothing about Wine.

**Refused, for anything but an `.exe`:** a file that isn't executable, and `.bat`, `.cmd`, `.lnk`, `.msi` and `.desktop`. The Windows ones go by name because a disk shared with Windows marks every file as executable. A `.desktop` file can't be given arguments, and they would be lost without a word.

## When the game closes itself under umu

**Symptom:** through umu-run, the game's window opens and closes about a second later. Proton started directly works. `driverError.log` in the game's folder says `initDriver Failed: Error [4,643,0]`.

**Cause: names can't be looked up inside umu's container.** The game's anti-cheat, `mhypbase`, looks up a name on the network when it starts. When that works, it runs without its kernel driver. When it doesn't, it loads the driver (`HoYoKProtect.sys`), Wine can't (`ZwLoadDriver failed to create driver …\HoYoProtect: c0000355` in a Proton log), and the game exits.

**DNS can work on the desktop and not in the container**, for two reasons:

- The container asks the servers in `/etc/resolv.conf` itself. Most desktops ask systemd-resolved (`nss-resolve`), which the container doesn't have, so what works outside says nothing about inside.
- It uses only the first three `nameserver` lines.

So it breaks when the first three servers don't answer. On one machine that came from two things together: a systemd-resolved drop-in with `DNS=127.0.0.1` and `DNSStubListener=no`, left by a DNS filter that was gone, and a VPN (Mullvad) that blocks the router's DNS. Without the stub listener, resolved's servers are listed in an order that can change, so the same setup can work one day and fail the next. Restarting systemd-resolved once moved a working server from fourth to second, and lookups worked again with nothing fixed. The runtime's version makes no difference.

**To check it by hand** (`steamrt3` for a Proton 10 build):

```
~/.local/share/umu/steamrt4/_v2-entry-point --verb=waitforexitandrun -- getent hosts sdk.hoyoverse.com
```

It prints addresses when DNS works in the container, and nothing when it doesn't.

**To fix it**, make the first servers in `/etc/resolv.conf` answer, which with systemd-resolved means turning its stub listener on `127.0.0.53` on, or turn umu off in Settings.

### The app's own check

**The app runs that command at every start through umu-run, and warns when it fails.** The warning says what is wrong and what to do, and stays until it is closed, since the user is looking at the game.

- **It never delays or stops the game.** It runs after the game has started, and takes about 0.4 seconds.
- **It counts as failed when getent finds no name (exit code 2) or takes over 20 seconds.** The container waits 5 seconds for a server that doesn't answer, again for each query, so a slow setup needs that time.
- **Anything else says nothing**: a build without a manifest or with a runtime that umu doesn't know, a runtime that isn't there yet, as on umu's first run, or a container that doesn't start. The result is in the log.

**Which runtime it is** comes from `require_tool_appid` in the build's `toolmanifest.vdf`, by the table that umu itself has (`RUNTIME_VERSIONS` in `umu_runtime.py`), such as `1628350` for `steamrt3` and `4183110` for `steamrt4`. umu's folder is `$UMU_FOLDERS_PATH/umu`, else `$XDG_DATA_HOME/umu` (`$HOST_XDG_DATA_HOME` in a Flatpak), else `~/.local/share/umu`.

### What it isn't

Each of these was tried, and the game still closed: the ids `umu-0` and `umu-4162040`, `WINE_DISABLE_VULKAN_OPWR=1`, umu's `lsteamclient=d`, the container's variables, and its `os-release`. `UMU_NO_RUNTIME=1` doesn't take Proton out of the container, so failing with it proves nothing.

Not known: which name the anti-cheat looks up. A DNS filter that blocks HoYoverse might therefore stop the game without umu as well.

## Keeping the screen awake

**On Linux, a game started from the button keeps the screen on and the computer from falling asleep by itself, for as long as it runs, even when the app is closed.** A desktop looks only at the keyboard, mouse and touch, so with a controller it thinks nobody is there. Plasma would sleep after 15 minutes. Sleep that the user asks for, by the menu or the lid, still works.

**Every desktop looks at a different lock, so the app starts three programs that hold one each** (`awakeLocks`):

| Program | Works on |
|---|---|
| `systemd-inhibit --what=idle` | Plasma, for the screen only, and Hyprland's hypridle, for everything |
| `gnome-session-inhibit --inhibit idle` | GNOME, for the screen and sleep. It doesn't look at logind's lock |
| `kde-inhibit --power --screenSaver` | Plasma. Its automatic sleep looks only at the power lock, and the screen lock is for a Plasma without logind. Plasma shows it as "Running Script", since `kde-inhibit` picks that name itself |

A program that isn't installed is skipped, and a lock that no desktop looks at does nothing.

**They run next to the game, not around it.** Around it, a missing umu-run would fail inside the lock program, and the button couldn't say what went wrong. `systemd-inhibit` doesn't even start its command when it can't reach logind.

### When the lock ends

**Each program runs a small script (`awakeScript`) that waits for the game to end.** It looks every 5 seconds whether the runner is still there, and then waits for the prefix with `wineserver -w`.

**The second wait is needed because Wine and a direct Proton end when XXMI does**, a few seconds into the game. Proton's `waitforexitandrun` waits for the prefix before it starts XXMI, not after. `wineserver -w` ends with the last program in the prefix, so a launcher in the tray keeps the lock too. umu-run stays as long as the game, so there the first wait is enough.

| The build | Waits for |
|---|---|
| A Wine | the `wineserver` next to it |
| A Proton, umu off | `files/bin/wineserver` in the build, for `<prefix>/pfx` |
| Not chosen, or when the one above isn't there | `wineserver` from PATH. Any version works, since it only waits for a lock file |
| A Proton, umu on, or a script | nothing more. A script that ends with XXMI so loses its lock early |

The runner's process id and the `wineserver` are given to the script as arguments, never pasted into its text.

**Measured** on Plasma 6.8 with umu-run and dwproton 11: XXMI ends within 9 seconds and the game goes on. Plasma counts the locks after about 5 seconds, and all of them are gone within 5 seconds after the game. The other desktops come from reading their source, and neither they nor Wine or a direct Proton have been tried.

### Rejected

- **A lock that the app holds itself**, over D-Bus as Heroic does: it ends when the app is closed, and the game should outlive the app.
- **logind's `sleep` lock**, which would stop every desktop's automatic sleep: logind then also refuses sleep that the user asks for.
- **KWin's game controller plugin**, which counts the controller as activity: when it thinks no app uses the controller, it makes it a mouse and keyboard. It would think so here, since it looks at `/dev/input/event*` and the game under Proton reads `/dev/hidraw*`.

## What the button reports

**Only a failure is reported.** A game that starts speaks for itself. These are the failures of the start; what goes wrong later is in [When a launch goes wrong](#when-a-launch-goes-wrong).

| `LaunchOutcome` | The user is told |
|---|---|
| `started` | Nothing, except the warning about [DNS under umu](#the-apps-own-check) |
| `notFound` | The launcher is gone, with its path |
| `unsupported` | This file can't be started, and what to choose instead |
| `runnerMissing` | Which program couldn't be run |
| `prefixRequired` | Proton without umu needs a prefix |
| `failed` | The game couldn't be started |

- **One start at a time**, from the button or from the command palette ([`command-palette.md`](command-palette.md) §6), and none while the game runs.
- **The app never waits for the game**, and closing the app doesn't close it.

## Whether the game is running

**The button shows it, and can only be pressed while the game is closed** (`gameStateProvider`). The command palette lists Launch game only then.

| Button | When |
|---|---|
| Launch game | The game is closed |
| Starting… | From the press until the game is there, for a minute at most |
| Game running | The game is there |

**The app looks for the game itself, and doesn't follow what it started** (`GameWatch`). So a game started from Heroic counts too, and so does one that was open before the app.

- **It looks every 5 seconds, and every second while a game is awaited or has just opened** (`GameWatchHost`). One look takes about 11 ms in a debug build, with 510 processes on Linux.
- **After a minute without a game the button can be pressed again.** The launcher may be asking about an update, or the user may have closed it, and the app can't see which. A game that comes later is still found.

### How it looks

**`PlatformService.isGameRunning` looks for a process of `ZenlessZoneZero.exe`**, which it is under Wine too. The F10 reminder asks it as well, when a mod is switched ([`notifications.md`](notifications.md) §1).

- **Never look for `zzz`**, which is also in the app's own name.
- **Linux** reads `/proc/<pid>/cmdline` and wants that name as the first argument, or as the second one after another program such as Wine. The second has to be a path, unless the first is a program whose name starts with `wine`. So `less ZenlessZoneZero.exe.log` doesn't count, and neither does a search for the bare name. Tried with the real game through umu-run, and not yet under Wine or a direct Proton. The whole look runs on another isolate. Asynchronous reads on the UI's isolate take 2.4 seconds in a debug build, since each one waits for its turn there.
- **Windows** asks `tasklist`.
- **When it can't look, the answer is no.** The button can then be pressed, and no reminder comes. An addon's settings may then be written to `d3dx_user.ini` while the game runs, and the game writes its own values over them ([`addons.md`](addons.md#d3dx_userini)).
- **The XXMI Launcher is looked for in the same way** (`isLauncherRunning`), before a change in its settings for ReShade. There a look that fails is an error and not a no, since the change could be lost ([`reshade.md`](reshade.md#why-the-launcher-and-the-game-have-to-be-closed)).

### When a launch goes wrong

**The app reports two endings, only for a game that it started itself:**

| The user is told | When |
|---|---|
| The game closed right after it started | The game was there for less than 10 seconds |
| The game didn't open | Everything the launch started has stopped, and there was no game. Also after the minute that the button waits, since umu's first run may download for longer |

**The second one is for Linux.** It waits for the runner and for the [screen locks](#when-the-lock-ends), which wait for the prefix. Without them, a Wine that has exited would look like a failure while XXMI is still updating itself. A script gives no answer, since it may end before the game comes.

**Neither is reported when the [DNS warning](#the-apps-own-check) has said why.** The second one isn't either when `--nogui` isn't among the arguments, since the user then closed XXMI's window.

### The launch log

**On Linux, what the launcher, Wine and Proton print goes to `<appData>/logs/game_launch.log`.** The report above opens it with Open log.

- **It is about the last launch only.** Each one empties the file first.
- **It has no size limit**, so a Wine gets `WINEDEBUG=fixme-all`, unless the user has set that variable: Wine prints its `fixme` lines all through the game. Proton prints none of its own accord: ten minutes of play through umu-run gave 3 KB. Wine isn't measured.
- **The programs write to the file themselves**, through a small shell line that then becomes the program (`DetachedStarter`). Through a pipe held by the app, closing the app could end the game.
- **It is not censored**, unlike the app's own log: it has the user's folders in it, and so the account name. Settings says so at the switch.
- **Turning off the log file in Settings turns this one off too**, and Clear old logs in Storage deletes it.
- **There is none on Windows**, where XXMI starts with rights that the app doesn't have.

## Not done

- **Not yet run on Windows.** When the user says no to the question for rights, it most likely reports `failed`.
- **No lock on Windows.** Whether the game has one of its own isn't checked.
- **No lock on a desktop that only knows Wayland's idle-inhibit**, such as sway with swayidle: that needs a window of the app. XFCE, Cinnamon, MATE and others have one only when they look at one of the three.
