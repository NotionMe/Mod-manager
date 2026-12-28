# Dev sandbox

How a development build of Zenith is kept away from the user's own data and mods. Here a "release build" is one built in release mode (`--release`), such as the Zenith the user installs.

## In short

- Every build that isn't a release build, plain `flutter run` included, runs in a sandbox folder of its own.
- The sandbox is `~/.local/share/zenith-dev` on Linux and `%APPDATA%\zenith-dev` on Windows.
- Set it up once with `tools/dev-setup.sh` (Linux) or `tools/dev-setup.ps1` (Windows).
- Running the app for development doesn't use the release build's settings, library or XXMI. There is no switch to turn this off. §8 lists what the sandbox doesn't cover.

## 1. Which build is a development build

Any build except a release build: `flutter run` without `--release`, debug builds and profile builds.

There is no flag or setting to choose. A switch that has to be remembered gets forgotten once, and then development runs on real data.

In code the answer lives in one place, `DevSandbox.isActive` in `lib/utils/dev_sandbox.dart`, which is `!kReleaseMode`. Tests can override it (§5).

A development build shows a small DEV badge in the title bar, so its window can't be mistaken for the release build's. The badge's tooltip names the sandbox folder.

## 2. What is in the sandbox

On Linux the sandbox is `$XDG_DATA_HOME/zenith-dev` when that variable is set, and `~/.local/share/zenith-dev` otherwise. An empty `XDG_DATA_HOME` counts as not set.

| Folder | Holds |
|---|---|
| `app-data/` | What a release build keeps in its app-data folder: `config.json`, loadouts, saved versions, downloads, logs and the shader-fix record |
| `library/` | The development build's mod library |
| `XXMI/` | Its own XXMI Launcher, with ZZMI in `XXMI/ZZMI` |

The app makes any of the three folders that are missing when it starts. Deleting `app-data/` gives a clean first-run setup. Deleting the whole sandbox also means running the setup script again.

## 3. Settings

**A development build keeps its settings only in the sandbox's `app-data/config.json`.**

- A release build also keeps its settings in Flutter's settings store (`SharedPreferences`), a file outside the sandbox. In a development build that store lives in memory only. It is filled from `config.json` at startup.
- Giving the development build's keys a prefix in the same store was rejected: on Linux the plugin rewrites its whole file on every write, so a development build would still write the release build's file.
- A setting that is saved to the store but left out of `config.json` is lost at every restart of a development build. That is a bug in the setting, fixed where it is found ([`configuration.md`](configuration.md) §4).
- A normal restart keeps the library and ZZMI folder and skips the first-run setup.

## 4. The fence

**A development build only uses a library folder and a ZZMI folder inside the sandbox.**

Links are followed before the check, so a link inside the sandbox that points at the real library counts as outside. A folder that doesn't exist yet is judged by its nearest existing parent, so first run can still make `library/`.

| Where | What happens to a folder outside the sandbox |
|---|---|
| Startup, reading `config.json` | Both folders are cleared and the first-run setup opens. A copied or hand-edited `config.json` can't bring a real folder in |
| First run, Choose a different folder (Find ZZMI and the library step) | Refused at the pick, with a message naming the sandbox. Nothing in it is opened or listed |
| First run, Continue | Refused; nothing is saved |
| Settings, changing the library or ZZMI folder | Refused with an error; nothing is saved |

First run also stays inside on its own: it suggests `library/` as the library and looks for ZZMI only in `XXMI/` ([`first-run.md`](first-run.md) §3 and §5).

The game's Mods folder and ZZMI's shader folder are worked out from the ZZMI folder, and they are fenced too. So the ZZMI folder is refused, or cleared at startup, when its `Mods` or `ShaderFixes` is a link that leads out, or when its `d3dx.ini` names a shader folder outside the sandbox. The refusal names that folder.

These checks run at startup and when a folder is saved. A link made by hand while the app runs is caught at the next start.

In code: `DevSandbox.contains` does the check, `ApiService.zzmiFolderOutsideSandbox` adds the Mods and shader folders, `ApiService.refuseOutsideSandbox` throws `OutsideDevSandbox`, and `ApiService.dropPathsOutsideSandbox` clears the folders at startup through `ConfigService.dropPathsWhere`.

### Linked mod folders are skipped

**A mod folder in the sandbox library that leads outside the sandbox through a link doesn't show up in the Library.** The scan skips it and logs a warning.

An update wipes a mod's folder, so such a link would let a development build wipe a real mod. To bring a mod over, copy it in, or install it in the development build from Browse or by dropping it in.

### ReShade stays inside too

**ReShade's folder and the XXMI Launcher's settings are checked again at every job.** A launcher whose settings file is outside the sandbox isn't opened, also when it is the one chosen in Settings, and counts as not there ([`reshade.md`](reshade.md#4-the-launchers-settings)).

## 5. Tests

`flutter test` doesn't make release builds, so without help every test would be a development build.

`test/flutter_test_config.dart` makes every test a release build, with its app data in a new temp folder. So tests reach neither the real app data nor the sandbox. A test that needs a development build asks for one with `DevSandbox.overrideForTests`.

## 6. Setting up a new checkout

1. **Run the setup script**: `tools/dev-setup.sh` on Linux, or `powershell -ExecutionPolicy Bypass -File tools\dev-setup.ps1` on Windows. It makes the sandbox folders and downloads the latest XXMI Launcher (portable) and the latest ZZMI package into `XXMI/`. Running it again skips anything already there. On Linux it needs `curl`, `unzip` or `bsdtar`, and Wine to start the launcher.
2. **Start the sandbox's XXMI Launcher once and set the game folder in it.** The script starts it for you, through Wine on Linux, each time it runs until the game folder is set. The launcher then adds its own libraries to ZZMI. The game won't load mods until this is done. The app's first-run setup works without it.
3. **Run the app** from `app/`: `flutter run -d linux` or `flutter run -d windows`. First run finds the sandbox's ZZMI and suggests the sandbox's library. On Linux, the launching step takes the Proton build and the Wine prefix.

The scripts are run by hand, never by `flutter run`, and a release build needs neither. Nothing copies the real XXMI folder, since it holds the user's real mods.

**Why the script places ZZMI itself:** XXMI Launcher decides that ZZMI is installed only from the version in `ZZMI/Core/ZZMI/main.ini`, and keeps no other record. So a placed package reads as installed, and later updates go through the launcher as usual. The launcher still downloads and checks its own libraries itself, in step 2.

`dev-setup.ps1` has not been run on Windows yet.

## 7. Claude Code deny rules

**`.claude/settings.json` in this repo stops Claude Code from reaching the release build's known folders.** The fence in the app is the main wall; these rules only stop direct access.

- **Read and Edit** are denied in these folders:
  - `~/.local/share/zenith`, the release build's data;
  - `~/.local/share/io.github.ralkeyofficial.Zenith`, its Flutter settings store. When that folder doesn't exist, the store is in `zenith` instead, since Flutter then looks for a folder with the program's name;
  - `~/.local/share/zzz-mod-manager`, the data of 2.x until the first start moves it;
  - `~/.local/share/io.github.notionme.ZzzModManager`, `~/.local/share/com.example.mod_manager_flutter` and `~/.local/share/mod_manager_flutter`, the stores under older app ids;
  - `~/Games/XXMI Launcher` and `~/XXMI Launcher`, XXMI's usual install folders.
- **Bash commands that name those folders** are denied. The patterns include the parent folder, so the repo's own names stay searchable. The sandbox, `zenith-dev`, is next to `zenith` and stays reachable.
- **Running a release build** is denied: `flutter run --release` and the built bundle under `build/linux/x64/release/bundle`. A release build reads the real config and prints its log to the terminal.

The rules name the Linux folders only. They live only in this repo file, never in personal or global Claude settings, and name no personal paths. The user's library has no rule, because its location is different for everyone.

## 8. What the sandbox doesn't cover

- **Bash rules match the command's text only.** A command that doesn't name a folder, such as `find ~ -name config.json`, still gets through. This is accepted.
- **Save to Downloads folder saves to your real Downloads folder**, since that is the system's and not the app's. It only adds files there and never overwrites one.
- **Launch game runs the real game**, in the real Wine prefix, with the sandbox's XXMI and mods. Anything done through it happens to the real game install.
- **An install of ReShade looks into the real game's folder**, the one set in the sandbox's launcher, for another ReShade. It only reads there, and only `ReShade64.dll`, `dxgi.dll` and `d3d11.dll`.
- **Launch settings aren't fenced**: the Wine or Proton runner, the Wine prefix and the launch target. Files dragged in to import aren't fenced either.
- **The fence checks the library, the ZZMI folder and its Mods and shader folders, not every entry inside them.** A single file inside an accepted XXMI or ZZMI folder that links outside, such as the launcher's config or log, is read through the link. A link made while the app runs is only caught at the next start (§4). The Find ZZMI step counts the mods in a sandbox install's Mods folder before Continue checks it, so a `Mods` link that leads out has its entries counted.
- **Bring mods in as mod folders.** Never copy files from the release build's app-data folder into the sandbox. For example, `shader_fixes.json` holds absolute shader folders, and the app deletes files in them. Only the folders in `config.json` are checked at startup.
- **Deleted mods go to the system trash**, the same trash as the user's own files.
- **It isn't process isolation.** The app and Claude Code still run as the user.
