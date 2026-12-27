# ZZZ Mod Manager

> Modern mod manager for Zenless Zone Zero with symbolic link management

[🇺🇦 Українська версія](./README.uk.md)

![License](https://img.shields.io/badge/license-MIT-blue.svg)
![Platform](https://img.shields.io/badge/platform-Linux%20%7C%20Windows-lightgrey.svg)
![Flutter](https://img.shields.io/badge/Flutter-3.50+-02569B.svg)

## 📋 Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Screenshots](#screenshots)
- [Installation](#installation)
- [Quick Start](#quick-start)
- [Reloading Mods In Game](#-reloading-mods-in-game)
- [Usage](#usage)
- [Configuration](#configuration)
- [Building from Source](#building-from-source)
- [Troubleshooting](#troubleshooting)
- [Contributing](#contributing)
- [License](#license)

## 🎯 Overview

ZZZ Mod Manager is a modern, user-friendly mod manager for Zenless Zone Zero built with Flutter. It provides a clean interface for managing character mods using symbolic links, making it easy to enable/disable mods without moving files around.

The application uses symbolic links to manage mods, which means:
- ✅ No file copying - instant mod activation/deactivation
- ✅ Saves disk space
- ✅ Original mod files remain untouched in their location
- ✅ Safe and reversible operations

## ✨ Features

### Core Features

- **🎮 Mod Management**: Easy enable/disable mods with a single click
- **👥 Category-based Organization**: Organize mods by character or by non-character categories (UI, Texture, Audio, Misc)
- **🏷️ Auto-Tagging**: Automatic character detection from folder and `.ini` names
- **📦 Multiple Import Methods**:
  - Drag & Drop folders and .zip, .7z or .rar archives
  - Paste them with Ctrl+V
- **🔄 One at a Time**: A switch per character decides whether turning a mod on turns that character's other mods off
- **🎨 Modern UI**: Clean Material Design 3 interface
- **🌓 Dark/Light Theme**: Automatic theme switching
- **🧹 Auto-Cleanup**: Clears tags left behind by mods that are gone. A link whose mod folder is missing is left alone, since the folder may be on a drive that isn't mounted yet

### Advanced Features

- **📊 Mod Status Display**: Visual indication of active/inactive mods
- **🖼️ Character Avatars**: 60 character portraits included
- **🔍 Smart Tag Detection**: Recognizes all ZZZ characters
- **💾 Persistent Settings**: Saves your preferences and active mods
- **🪟 Window Management**: Customizable window size and position
- **📱 Responsive Design**: Adapts to different screen sizes

### Organization & Editing

- **🔎 Sort & Filter**: Sort a character's mods (Recently added / Name A–Z / Z–A, remembered across launches) and filter them to the active ones, those with updates, or favorites
- **🗂️ Character List**: Every agent is listed, after the UI, Texture, Audio and Misc categories and unassigned mods, with how many mods each has and how many are on
- **📝 Mod Metadata**: Per-mod description, tags, a link to its GameBanana page, and a note of your own
- **🖼️ Image Gallery**: Multiple images per mod (paste or add files, set a cover)
- **🔍 Details Panel**: A panel beside the mods with the selected mod's pictures, description, tags, in-game keys, where it came from, size and folder
- **⌨️ Keybinds**: View and edit a mod's keybinds parsed from its `.ini`
- **✏️ Rename**: Rename a mod from within the app
- **⭐ Favorites**: Star mods and filter to favorites
- **🛒 Marketplace**: Browse and download mods from GameBanana in-app

### Platform

- **🐧 Linux** and **🪟 Windows**

## 📸 Screenshots

*(The application features a modern dark/light theme interface with character cards, mod listings, and easy-to-use controls)*

## 📥 Installation

### Method 1: AUR (Arch Linux)

```bash
# Using yay
yay -S zzz-mod-manager-git

# Using paru
paru -S zzz-mod-manager-git

# Manual installation
git clone https://aur.archlinux.org/zzz-mod-manager-git.git
cd zzz-mod-manager-git
makepkg -si
```

### Method 2: Manual Installation

1. **Install dependencies**:
```bash
sudo pacman -S flutter gtk3 glib2 libx11 libxi
```

2. **Clone the repository**:
```bash
git clone https://github.com/NotionMe/Mod-manager.git
cd Mod-manager/mod_manager_flutter
```

3. **Install Flutter dependencies**:
```bash
flutter pub get
```

4. **Build the application**:
```bash
flutter build linux --release
```

5. **Run the application**:
```bash
./build/linux/x64/release/bundle/mod_manager_flutter
```

6. **Give it its icon and taskbar entry** (optional, and Wayland needs it):
```bash
./linux/packaging/install-desktop-entry.sh
```

A Wayland compositor doesn't read an icon from the window — it looks up the
app's desktop entry, so without one the window shows a placeholder icon and an
anonymous taskbar entry. This writes the entry under your home directory, needs
no root, and undoes itself with `--uninstall`.

**It does not add the app to your application launcher.** The entry is written
`NoDisplay=true`, which gives the window its icon without listing it in menus;
pass `--menu` if you want it listed. The AUR package installs a normal listed
entry, and the portable tarball ships this same script in `packaging/`.

## 🚀 Quick Start

### First Launch - Setup

When you launch the application for the first time, it opens on a welcome screen where you pick the language, **English** or **Українська** (Ukrainian), which applies at once. Get started begins a short setup, five steps on Linux and four on Windows:

1. **Welcome**: a live demo of how turning a mod on and off works, and what else the app does.
2. **Find ZZMI**: the app looks for ZZMI in the usual places (the XXMI Launcher, Twintail Launcher, and on Linux the Wine prefixes of Steam, Heroic, umu, Bottles and Lutris) and lists what it finds. If it isn't found, choose the folder of your ZZMI install, the one with `d3dx.ini` in it. Active mods are linked into its `Mods` folder, which is where 3DMigoto/XXMI loads mods **FROM**.
3. **Set up launching** (Linux only): the XXMI Launcher, the Proton build, umu-launcher and the Wine prefix the game runs in, filled in from what the app found. You can skip it and do it in Settings later.
4. **Pick a library folder**: where you **STORE** your mods. The app suggests `ZZZ Mods` in your home folder, picks up a library from an earlier install, and refuses a folder inside ZZMI's `Mods` folder.
5. **Bring in mods you already have**: mods already sitting in ZZMI's `Mods` folder are moved into your library, sorted by character, with a link left in their place, so the game keeps loading the same ones as before. Untick any you want to leave where they are, or skip the step.

**💡 How it works:**
```
Mod library                        →     ZZMI folder/Mods (Active Mods)
├── Ellen_BeachOutfit/             →     [symlink] → Ellen_BeachOutfit/
├── Miyabi_Kimono/                        (inactive, no link)
├── Burnice_Casual/                →     [symlink] → Burnice_Casual/
└── Jane_SchoolGirl/                      (inactive, no link)
```
- Activating a mod = Creating a symbolic link in the ZZMI folder's Mods → the mod in your library
- Deactivating a mod = Removing the symbolic link
- Your original files in the mod library stay untouched! ✅

When it's done, **Open my library** takes you to the main screen.

### After Initial Setup

1. **Import mods**:
   - Use Drag & Drop to add mod folders to your mod library
   - Or press Ctrl+V to paste paths
   - The app will automatically detect character names from folder names

2. **Activate mods**:
   - Flip the switch on a mod card to enable/disable it
   - Enabled mods get a symbolic link created in your ZZMI folder's Mods
   - Use the **One at a time** switch above a character's mods to choose whether one or several can be on
   - Press F10 in game to load the change

3. **Organize by characters**:
   - Pick a character in the character list to see their mods
   - Drag a mod onto another row of the list to move it there
   - The app auto-tags mods based on folder names

### Understanding the Two Folders

#### 📁 Mod library
- **Purpose**: Permanent storage for ALL your mods
- **Location**: Anywhere you want (external drive, separate partition, etc.)
- **Contents**: All downloaded mods, organized as you like
- **Safety**: Your original files never change
- **Example structure**:
  ```
  /home/user/MyZZZMods/
  ├── Ellen_BeachOutfit/
  │   ├── EllenBeach.ini
  │   ├── textures/
  │   └── ...
  ├── Miyabi_Kimono/
  │   ├── MiyabiKimono.ini
  │   └── ...
  └── Burnice_Casual/
      └── ...
  ```

#### 🔗 ZZMI folder's Mods (Active Mods - Links Only)
- **Purpose**: Where 3DMigoto loads mods FROM during gameplay
- **Location**: Inside your XXMI/3DMigoto installation
- **Contents**: Symbolic links ONLY (no actual files)
- **Managed by**: This mod manager (don't manually edit!)
- **Example structure**:
  ```
  /path/to/XXMI-Launcher/ZZMI/Mods/
  ├── Ellen_BeachOutfit → /home/user/MyZZZMods/Ellen_BeachOutfit/
  ├── Burnice_Casual → /home/user/MyZZZMods/Burnice_Casual/
  └── (links to active mods only)
  ```

**Why this system?**
- ✅ No file duplication - saves disk space
- ✅ Instant enable/disable - just create/remove links
- ✅ Safe - original files never modified
- ✅ Organized - keep your library separate from active mods
- ✅ Flexible - keep your mod library anywhere you like

## ⚡ Reloading Mods In Game

**Press F10 in the game after changing mods.** 3DMigoto does not watch the mods
folder, so nothing you toggle here is picked up until that key arrives. It is the
default binding XXMI ships, and you can confirm it in your ZZMI `d3dx.ini`:

```ini
reload_fixes = no_modifiers VK_F10
```

The mod manager does **not** press F10 for you. It was built and removed: an
injected keypress does not reliably reach a game running under Proton, and no
external tool is required any more. See
[`docs/mod-reload.md`](docs/mod-reload.md) for what was measured.

## 📖 Usage

### Adding Mods

#### Method 1: Drag & Drop
1. Open your file manager
2. Select one or more mod folders
3. Drag them into the mod manager window
4. Wait for import to complete

#### Method 2: Paste (Ctrl+V)
1. Copy a mod folder path (Ctrl+C in file manager)
2. Switch to mod manager
3. Press Ctrl+V
4. Wait for import to complete

Pick the character in the character list, then drop or paste onto their page, and the mod is filed under them; anywhere else, its character is worked out from its name. A pasted or dropped archive is deleted once its mod is installed. **Add mod** on a character's page explains both.

### Managing Mods

#### One at a Time

Each character has a **One at a time** switch above their mods:

- **On**: Only one of the character's mods can be active
  - Turning a mod on turns the character's other mods off
  - On by default for every agent, which suits outfit replacements

- **Off**: Several of the character's mods can be active together
  - Off by default for the UI, Texture, Audio and Misc categories, whose mods are often made to stack

The switch is remembered per character. Unassigned mods have no switch.

#### Activating/Deactivating Mods

1. Flip the switch on a mod card to toggle its status
2. Press a card to select it and open its details beside the mods
3. The symbolic link is created/removed automatically
4. Press F10 in the game to load the change

**Right-click a mod** for more actions: Details, Edit, Rename, Open in file explorer, Open source page, Edit keybinds, Check for updates, Update tracking, favorite/unfavorite, and Delete.

### Character Tags

Tags help organize mods by character. The system automatically detects characters from folder names:

- `Ellen_School_Girl` → Tagged as "Ellen" ✅
- `miyabi_winter_outfit` → Tagged as "Miyabi" ✅
- `Burnice-Casual` → Tagged as "Burnice" ✅

**Manual assignment**: right-click a mod → **Edit** and pick a character or a non-character category (UI, Texture, Audio, Misc) from the searchable picker. You can also drag a mod onto a character or category in the character list.

**Bulk auto-tagging**: Go to Settings → Mods → Automatic tagging → "Detect tags for all mods" to tag every mod that has no character yet.

### Filtering Mods

- Pick a character or category in the character list to show its mods; mods with no character are under **Unassigned**
- Type in the field above the list to find a character by name, or use its chips to keep only the rows with mods, with a mod on, or with an update
- Use the chips above the grid to show a character's **Active** mods, those with **Updates**, or **Favorites**, and the menu beside them to **sort** (Recently added / Name A–Z / Z–A)

## ⚙️ Configuration

Configuration is stored in: `~/.local/share/zzz-mod-manager/config.json`

### Settings Panel

Open **Settings** from the sidebar. Every change applies as you make it:

- **Game & folders**: Your ZZMI install, whose `Mods` folder active mods are linked into, and where your mod library is stored
- **Launching**: The XXMI Launcher, its arguments and, on Linux, umu-launcher, Proton and the Wine prefix
- **Mods**: One active mod per character, how many saved versions each mod keeps, when to check for mod updates, the F10 reminder and automatic character detection
- **GameBanana**: How Browse shows mature content
- **Storage**: What the app keeps on disk, and cleaning it up
- **Appearance**: Theme (Dark/Light/System), accent colour and language (English/Ukrainian)
- **About**: The version, an update check, and where to find the logs for a bug report

### Advanced Configuration

You can manually edit `config.json`:

```json
{
  "mods_path": "/path/to/MyZZZMods",
  "zzmi_path": "/path/to/XXMI-Launcher/ZZMI",
  "save_mods_path": "/path/to/XXMI-Launcher/ZZMI/Mods",
  "active_mods": ["mod1", "mod2"],
  "theme": "dark-blue",
  "language": "en",
  "mod_character_tags": {
    "mod_folder_name": "character_id"
  },
  "first_run": false
}
```

## 🔨 Building from Source

### Prerequisites

- Flutter SDK 3.50 or higher
- Linux (tested on Arch Linux)
- GTK 3
- GLib 2
- libX11
- libXi

### Build Steps

```bash
# Clone the repository
git clone https://github.com/NotionMe/Mod-manager.git
cd Mod-manager/mod_manager_flutter

# Get dependencies
flutter pub get

# Run in development mode
flutter run -d linux

# Build release version
flutter build linux --release

# The executable will be in:
# build/linux/x64/release/bundle/mod_manager_flutter
```

### Windows

Windows is supported (`flutter build windows --release`). See
[BUILD_WINDOWS_GUIDE.md](./BUILD_WINDOWS_GUIDE.md) for the full build, installer,
and portable-package steps.

### Build AUR Package

```bash
cd /path/to/Mod-manager
makepkg -si
```

## 🐛 Troubleshooting

### Mods Not Showing Up

1. **Check paths in Settings**:
   - Verify the ZZMI folder points to your ZZMI install
   - Verify the Mod library contains your mods

2. **Check folder structure**:
   - Mods should be in individual folders
   - Each folder should contain mod files (INI, DDS, etc.)

3. **Changes made outside the app**:
   - The app reads the library again each time you open the Library and each time you come back to its window, so a mod added or changed outside the app shows up then. A mod's keys follow edits to its `.ini` files the same way.

### Mods Not Activating in Game

1. **Verify 3DMigoto is working**:
   - Check if other mods work
   - Look for the 3DMigoto overlay (usually top-left)

2. **Check symbolic links**:
   ```bash
   ls -la /path/to/Mods/
   # Look for symbolic links (shown with ->)
   ```

3. **Press F10 in game**:
   - 3DMigoto only reloads when F10 is pressed inside the game
   - Check `reload_fixes = no_modifiers VK_F10` is in your ZZMI `d3dx.ini`

### Application Crashes

1. **Check logs**:
   ```bash
   journalctl -xe
   ```

2. **Run from terminal** to see errors:
   ```bash
   zzz-mod-manager
   ```

3. **Clear config** (backup first!):
   ```bash
   mv ~/.local/share/zzz-mod-manager/config.json ~/.local/share/zzz-mod-manager/config.json.bak
   ```

### Permission Issues

```bash
# Ensure you have write permissions to mod directories
chmod -R u+w /path/to/ZZMI/Mods
chmod -R u+w /path/to/MyZZZMods
```

## 🤝 Contributing

Contributions are welcome! Please feel free to submit a Pull Request.

### How to Contribute

1. Fork the repository
2. Create your feature branch (`git checkout -b feature/AmazingFeature`)
3. Commit your changes (`git commit -m 'Add some AmazingFeature'`)
4. Push to the branch (`git push origin feature/AmazingFeature`)
5. Open a Pull Request

### Development Guidelines

- Follow Dart/Flutter best practices
- Maintain the existing code style
- Add comments for complex logic
- Test your changes thoroughly
- Update documentation as needed

## 📝 License

This project is licensed under the MIT License - see the LICENSE file for details.

## 🙏 Acknowledgments

- Built with [Flutter](https://flutter.dev/)
- Icons and assets from the Zenless Zone Zero community
- Thanks to all contributors and users

## 📞 Support

- **Issues**: [GitHub Issues](https://github.com/NotionMe/Mod-manager/issues)
- **Discussions**: [GitHub Discussions](https://github.com/NotionMe/Mod-manager/discussions)
- **Email**: c.ubohyi.stanislav@student.uzhnu.edu.ua

## 🔗 Links

- [GitHub Repository](https://github.com/NotionMe/Mod-manager)
- [AUR Package](https://aur.archlinux.org/packages/zzz-mod-manager-git)
- [Zenless Zone Zero](https://zenless.hoyoverse.com/)

---

**Enjoy modding!** 🎮✨
