<div align="center">

<img src="mod_manager_flutter/assets/brand/logo-detailed.png" alt="Zenith logo" width="140">

# Zenith

**Mod manager for Zenless Zone Zero, on Linux and Windows**

[Download](https://github.com/RalkeyOfficial/zenith/releases/latest) · [What's new](CHANGELOG.md) · [Report a problem](https://github.com/RalkeyOfficial/zenith/issues/new)

</div>

Your mods live in one library, sorted by character, and the game only sees the ones you switch on. Zenith works with [ZZMI](https://github.com/SpectrumQT/XXMI-Launcher), so the mods you already have keep working.

<!-- Screenshot 1: the Library on a character's page, dark theme, 1400×900 or larger. -->
> *Screenshot to come: the library.*

## What it does

- **Turns mods on and off with a switch.** The mod isn't copied, so even a 2 GB one is on instantly.
- **Finds and installs mods for you.** Browse GameBanana inside the app, or drop a `.zip`, `.7z` or `.rar` on the window.
- **Tells you when a mod has a newer file**, and keeps the old version so you can go back.
- **Keeps patches on top of a mod.** Updating the mod later doesn't lose them.
- **Switches everyone's outfit at once** with saved loadouts.
- **Shows each mod's in-game keys** and lets you change them.

<!-- Screenshots 2 and 3: Browse, and Loadouts or Updates. -->
> *Screenshots to come: Browse and Loadouts.*

## Install

You need Zenless Zone Zero with ZZMI, which the [XXMI Launcher](https://github.com/SpectrumQT/XXMI-Launcher) installs for you.

**Windows 10 or later:** download the `windows-x64` ZIP from [Releases](https://github.com/RalkeyOfficial/zenith/releases/latest), extract it and run `mod_manager_flutter.exe`. It doesn't need administrator rights.

**Linux (x86_64):** download the `linux-x86_64` archive from [Releases](https://github.com/RalkeyOfficial/zenith/releases/latest), extract it and run `mod_manager_flutter`. To give the window its icon on Wayland, and to add Zenith to your application menu, run this once from the extracted folder:

```bash
./packaging/install-desktop-entry.sh --menu
```

## First start

A short setup finds your ZZMI, asks where to keep your library, and offers to bring in the mods you already have. On Linux it also sets up launching the game through Proton or Wine.

After that, pick a character, switch a mod on, and **press F10 in the game** to load the change.

## How it works

```
Your library                      What the game loads (ZZMI/Mods)
├── Maid Uniform      on    ───►  Maid Uniform  (a link to your library)
├── Office Look       off
└── Winter Kimono     on    ───►  Winter Kimono (a link to your library)
```

Turning a mod on adds a link, and turning it off removes that link. The mod itself never moves. Some mods also replace the game's shaders: Zenith copies those few files into ZZMI while the mod is on, and takes them out again when it goes off.

Your library is plain folders, so if you remove Zenith, every mod is still there.

## Something wrong?

- **A mod doesn't show up in the game.** Press F10 in the game. If that doesn't help, check in **Settings › Game & folders** that the ZZMI folder is the one your game uses.
- **A mod can't be saved.** See [When a mod can't be saved](docs/cant-save-a-mod.md).
- **Anything else.** [Report it](https://github.com/RalkeyOfficial/zenith/issues/new) and attach the newest log: **Settings › About › Open log folder**. Your username is removed from it.

## Building and contributing

[`docs/building.md`](docs/building.md) has the steps for both systems, and [`docs/`](docs/README.md) explains how the app works inside. Pull requests are welcome.

## Licence

Zenith is free software under the [GNU General Public License v3.0](LICENSE). Parts made by others are listed in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

Made by RalkeyOfficial. Not affiliated with HoYoverse or GameBanana. Zenless Zone Zero and its characters belong to HoYoverse, and mods belong to their authors.
