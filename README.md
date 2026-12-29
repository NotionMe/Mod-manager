<div align="center">

<img src="design/readme/banner.png" alt="Zenith. Dress up New Eridu. Every outfit you've ever downloaded, one switch away." width="100%">

**A mod manager for Zenless Zone Zero, on Linux and Windows.**

[![Runs on Linux and Windows](design/readme/badge-platform.svg)](#install)
[![Works with ZZMI](design/readme/badge-zzmi.svg)](https://github.com/SpectrumQT/XXMI-Launcher)
[![Licence: GPL-3.0](design/readme/badge-licence.svg)](LICENSE)

[**Download**](https://github.com/RalkeyOfficial/zenith/releases/latest) · [What's new](CHANGELOG.md) · [Report a problem](https://github.com/RalkeyOfficial/zenith/issues/new)

</div>

---

It starts with one outfit for Ellen. A few weeks later there are sixty folders in your `Mods` folder, three of them are fighting over the same character, one is called `mod_final_v2 (1)`, and you have no idea which of them had an update.

Zenith sorts that out. All your mods live in one library, filed under the agent they belong to. **Flip a switch and the outfit is in the game. Flip it back and it's gone.**

<img src="design/readme/library.webp" alt="Switching outfits in the library: one click puts a mod on Belle and takes the old one off, then the same for Burnice, and Ctrl K jumps to Miyabi." width="100%">

## Why you'll like it

### A wardrobe for every agent

Pick an agent, see everything you have for them, and choose what they wear today. The new outfit takes the place of the old one, so nothing clashes.

Feel like changing everyone? Save the whole squad's look as a **loadout**, and switch between beach day and black tie with one press.

<img src="design/readme/loadout.webp" alt="Applying the Beach day loadout: one press changes the outfits of six characters." width="100%">

### GameBanana, built in

Find a mod, look through the screenshots, press Install, and it's in your library under the right agent. No browser, no unpacking, no hunting for the right folder.

<img src="design/readme/install.webp" alt="Finding a mod for Billy Kid on GameBanana inside Zenith, looking through its pictures and installing it. It ends up on Billy's page, switched on." width="100%">

Already have a pile of downloads? Drop them on the window, and Zenith works out who they're for.

### Updates that can't ruin your day

Zenith tells you when a mod has a newer version, and nothing changes until you say so. If you liked the old one better, you can have it back.

Even the fixes and recolours you put on top of a mod survive the update.

### Made for playing, not for managing

- **Forgot which key takes the jacket off?** Zenith shows every mod's keys, and lets you change the ones you don't like.
- **Know what you want?** Press Ctrl K, type a few letters, and you're there.
- **Ready to play?** Start the game straight from Zenith, on Linux too.

## Install

You need Zenless Zone Zero with ZZMI, the part that loads mods into the game. The [XXMI Launcher](https://github.com/SpectrumQT/XXMI-Launcher) installs it for you.

### Windows 10 or later

> [!WARNING]
> **Zenith 3.0.0 hasn't been tested on Windows yet.** It's made to work there, but so far it has only been tried out on Linux, so you may run into problems. If you do, please [report them](https://github.com/RalkeyOfficial/zenith/issues/new).

1. Download the `windows-x64` ZIP from [Releases](https://github.com/RalkeyOfficial/zenith/releases/latest).
2. Extract it anywhere you like.
3. Run `zenith.exe`. It doesn't need administrator rights.

### Linux (x86_64)

1. Download the `linux-x86_64` archive from [Releases](https://github.com/RalkeyOfficial/zenith/releases/latest).
2. Extract it anywhere you like.
3. Run `zenith`.

To add Zenith to your application menu, run this once from the extracted folder. On some Wayland desktops, such as GNOME, it also gives the window its icon.

```bash
./packaging/install-desktop-entry.sh --menu
```

## Your first five minutes

1. **Let it find ZZMI.** Zenith looks in the usual places, on Linux also in the Wine prefixes of Steam, Heroic, Lutris and Bottles. If it comes up empty, you point it to the folder.
2. **Pick a home for your library.** Any folder will do, as long as it isn't inside ZZMI's `Mods` folder.
3. **Bring in the mods you already have.** They move into the library, sorted by agent, and stay on or off as they were.
4. **Switch something on and press <kbd>F10</kbd> in the game.** That's the key that makes ZZMI load your changes, and the one step Zenith can't do for you.

## How it works

ZZMI loads whatever is in its `Mods` folder. Zenith keeps your mods somewhere else, and puts a link in there for each one that's on:

```
Your library                      What the game sees (ZZMI/Mods)
├── Ellen Swimsuit    on    ───►  Ellen Swimsuit   (a link to your library)
├── Ellen Maid        off
├── Miyabi Kimono     on    ───►  Miyabi Kimono    (a link to your library)
└── Burnice Casual    off
```

That's why even a 2 GB mod is on instantly, and takes no extra space.

## Questions

**I switched a mod on and nothing happened.**
Press F10 in the game. If that doesn't help, check in **Settings › Game & folders** that the ZZMI folder is the one your game uses.

**What if I stop using Zenith?**
Your library is plain folders. Remove Zenith and every mod is still there, ready to be copied into ZZMI by hand.

**An update ruined my mod.**
Open the mod, go to **History** and press **Restore**.

**It says a mod can't be saved.**
[This page](docs/cant-save-a-mod.md) explains why that happens and how to fix it.

**Can I get banned for using mods?**
Mods aren't something HoYoverse supports, so use them at your own risk. Zenith only manages the files, and can't make that risk smaller.

**Something else is broken.**
[Tell me about it](https://github.com/RalkeyOfficial/zenith/issues/new), and attach the newest `zenith_…` log from **Settings › About › Open log folder**. Your username is already taken out of it. On Linux, `game_launch.log` in the same folder still has it.

## Build it, change it

Zenith is made with Flutter. [`docs/building.md`](docs/building.md) gets you from source to a running app, and [`docs/`](docs/README.md) explains how everything works inside and why. Ideas, bug reports and pull requests are all welcome.

## Licence

Zenith is free software under the [GNU General Public License v3.0](LICENSE): use it, change it and share it, as long as what you share stays free too. Parts made by others are listed in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

<div align="center">
<br>

Made by **RalkeyOfficial**, for every Proxy with too many outfits.

<sub>Not affiliated with HoYoverse or GameBanana. Zenless Zone Zero and its characters belong to HoYoverse, and mods belong to their authors.</sub>

</div>
