# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [3.0.0] - 2026-12-29

### Added

- **Browse**: a built-in GameBanana browser on Linux and Windows. Search and filter mods, look at their pages and authors, and install them. Mature content can be shown, blurred or hidden.
- **Downloads** run in the background and install themselves. You can pause them, and one that needs something from you, such as a password, waits in the Downloads panel. After a restart, press Install again and a download goes on where it stopped.
- **Update checks**: Zenith remembers which GameBanana page and file a mod came from and shows when there is a newer file. It checks when you press the button, or at every start if you turn that on in Settings.
- **Updates** for one mod or several at once, in the background. Zenith saves the old version first and keeps the last three, so you can undo an update or go back later. Your own changes to a mod, such as files you added or hotkeys you changed, are only kept in those saved versions.
- **Patches**: a mod that changes another mod can be installed on top of it, gets its own updates and can be taken out again.
- **Loadouts** save which mods are on as a set. One press turns that set on and every other mod off.
- **Addons**: Zenith now supports RabbitFX, Censor Remover, HideUID, Agent Viewer, Universal Hide UI and ReShade directly. It installs, sets up and updates them for you, and keeps them from clashing.
- **Shader fixes** that come with a mod are put in ZZMI's `ShaderFixes` folder when you turn the mod on, and taken out when you turn it off.
- **Launch game** starts the game through the XXMI Launcher. On Linux you can choose the Proton build and Wine prefix, and on Plasma, GNOME and Hyprland the screen stays on while you play.
- **All mods** replaces the ALL tab. It lists your whole library in one table that you can search, sort and filter, and where you can turn on, update or delete several mods at once.
- **Pictures** open in a big view that goes from one to the next, in the Library and in Browse.
- **Mod pages** show a mod's pictures, keys, saved versions and a note of your own.
- **Edit info** changes a mod's name, pictures and their order, author, tags, description and in-game keys in one window, and can restore the author's keys.
- **Back and forward** work as in a web browser, with Alt+Left and Alt+Right or the mouse's side buttons.
- **Command palette**: Ctrl K finds characters, mods, tags and pages, and can turn a mod on or off.
- Folders and archives you drop or paste are shown for review first, so you can change a mod's name and character. A mod you already have can be updated or kept beside the new one.
- New characters: Cecilia, Claret, Hugie, Kafka, Phoenix, Robin, Roxy, Severian and Sunbringer.
- Mods for Sunbringer are sorted by who they change: Eldreda, Lindverne, Dracaene or all three.
- Settings shows how much disk space your mods, saved versions and downloads take, and can clean up what isn't needed.
- Zenith checks for enough disk space before it downloads, installs or updates a mod.
- Password-protected archives can be installed. 7-Zip comes with the app, so RAR and 7z archives work right away.
- A reminder to press F10 when you turn a mod on or off while the game runs.
- Zenith checks for a new version of itself when it starts, and shows a notification with a button to the download page. You can turn that off in Settings.
- A log file for bug reports, with your username left out.

### Changed

- The app is now called Zenith instead of ZZZ Mod Manager. Your settings move along the first time you start it.
- Zenith is licensed under the GPL-3.0.
- A new look, in dark or light, with four accent colours or one of your own. It follows your system until you pick one.
- The Library lists every agent with their portrait, how many mods they have and how many are on.
- Clicking a mod opens its details beside the list. Its switch turns it on and off. You can drag it to another character without holding it first.
- The Single/Multi switch is now **One at a time**, and each character has their own.
- Deleting a mod moves it to the system trash.
- Settings asks for your ZZMI folder instead of the links folder, and calls the mods folder the **Mod library**. If your links were in another folder, turn those mods on again once.
- Settings is split into sections, and changes apply at once.
- The first-run setup finds your ZZMI folder and brings in the mods that are already there. On Linux it also sets up launching the game. You only see it on a new install.
- A mod without a saved character is listed under Unassigned, instead of under a character guessed from its folder name. **Find characters for all mods** in Settings sorts them by name in one go.
- **Add mod** opens a file window where you pick one or more archives to install.
- When an archive holds several folders, you pick which ones to install. Nothing is ticked for you.
- The newest mods are listed first by default.
- The Library follows changes in the mod folder when you return to the app.
- When you choose another mod library, mods that are in both stay on. ZZMI's own `Mods` folder can't be the library.
- Filtering by tag is in the command palette, one tag at a time.
- Notifications are cards in the corner, in front of any open window, that say which mod they are about. Errors stay until you close them.
- A mod's description, pictures and tracking are kept in a `.zenith` folder inside the mod, instead of `.zzz-mod-manager`. Existing folders are renamed for you.
- On Linux, choosing a file or folder opens your desktop's own window, without zenity, kdialog or qarma.

### Removed

- Automatic mod reload (F10). Under Proton, a key press from the app doesn't reliably reach the game, so press F10 in the game.
- The Marketplace's embedded browser on Windows and the watched Downloads folder on Linux. Browse replaces both.
- Details, Rename, Edit keybinds and Open source page from the right-click menu. A mod's details panel and Edit info have them.
- The Source link box in the Edit window. **Update tracking…** in the right-click menu sets a mod's page. Links to other sites are no longer shown.
- The Library's Refresh button, collapsing the sidebar, the pencil for a description in a mod's details, and the tags and ↗ button on mod cards.
- The Texture and Audio categories. Mods in them are now listed under Unassigned.
- `Run_As_Admin.bat` in the Windows download, since Zenith doesn't need administrator rights.

### Fixed

- Downloads check the website's security certificate, which was turned off.
- On Windows, a mod folder with `&`, `^` or `%` in its name can no longer start another program or link to the wrong folder.
- Importing a folder no longer follows symbolic links out of it.
- Installing a mod can no longer delete the folder its archive was in.
- Settings, descriptions, tags and characters are no longer lost when the app closes or crashes while saving.
- Closing the app waits for mod files that are still being written.
- Mods are no longer turned off when your mod library is missing at launch, such as on a drive that isn't mounted yet.
- Renaming a mod that is on can no longer turn it off or remove another mod's link, and Zenith says why when it fails.
- A mod whose link points to another folder no longer shows as on.
- An import goes on when you open another page, and a second drop or paste during one waits its turn.
- Dropping several archives at once handles each one by itself, and an archive with several variants asks which to install.
- Zip archives made with Windows paths unpack into the right folders, and an archive that fails to unpack no longer leaves files behind.
- Files and folders in a zip archive with two dots in a row in their name are no longer left out.
- Zenith says why when an import fails or when a mod's folder can't be written to.
- On Windows, mods on a network drive work in the game, or Zenith says that Developer Mode is needed.
- On Windows, opening a folder with a comma in its path opens the right one.
- On Windows, the window no longer opens larger than the screen.
- A mod can no longer get a name that Windows refuses, or one that puts its files somewhere else.
- Keys from `.ini` files that the game ignores are no longer shown or changed. A key you change shows right away, and keys and controller buttons are named as on the keyboard or pad, such as Page Up and LS.
- A switch pressed while another mod is being turned on or off is no longer ignored.
- Zenith remembers the theme you pick.
- Descriptions keep the blank lines their author put in them.
- With Zenith in Ukrainian on Linux, Chinese mod names no longer show as boxes.
- Mod cards no longer slide in again when you import or delete a mod, or jump when you switch one on or off.
- Ukrainian texts with a number in them use the right form of the noun.
- Large libraries no longer freeze the window at startup, and covers use less memory.
- Mod images that old versions left behind are cleaned up, which can free hundreds of megabytes.
- The app shows its own icon and name in the taskbar, and no longer has two title bars on Wayland. On some Wayland desktops, such as GNOME, the icon needs `packaging/install-desktop-entry.sh` once.

## [2.2.2] - 2026-07-19

### Fixed

- Importing a single-folder mod no longer fails with a false "Mods already exist or an error occurred" and installs nothing. A list-aliasing bug in the shared import resolver emptied the folder list before the copy, breaking the common single-folder import on both the mod import button/drag-drop and the Marketplace.

## [2.2.1] - 2026-07-19

### Changed

- The multi-folder selection flow and the "no `.ini`" check are now shared between the Marketplace and the mod import button/drag-drop, so both paths always behave identically (the Marketplace previously lacked the selection dialog).

### Fixed

- Auto-installing a multi-folder download from the Marketplace now opens the same folder-selection dialog as the upload button and drag/drop, instead of silently installing every folder (e.g. `previews`) as its own mod.
- An archive whose root holds a `.ini` next to resource folders (e.g. `res/`, `buffer/`, `name.ini`) now installs as one mod instead of treating each folder as separate and dropping the `.ini`. Applies to both the Marketplace and the mod import button/drag-drop.
- Imports now warn when a resulting mod contains no `.ini` at all, catching incomplete/broken mods early.

## [2.2.0] - 2026-07-18

### Added

- Importing an archive (or dropping) with multiple folders now opens a selection dialog: pick which folders to install, and choose whether each becomes its own mod or they combine into one mod (for a mod plus a dependency folder). Real mods (folders with a `.ini`) are pre-selected over auxiliary folders like `previews`, fixing multi-folder zips installing junk as separate mods.
- Right-click → "Open in file explorer" opens a mod's folder in the system file manager.
- Right-click → "Delete" permanently removes a mod (folder, active link, and saved state) after a confirmation dialog.
- The mod details dialog lets you edit the description inline (pencil → edit → save) without opening the full Edit dialog.
- Pasting rich text into either description editor (Ctrl+V) converts it to markdown, preserving bold, italic, inline code, headers, links, and lists. Falls back to plain-text paste when the clipboard has no HTML.
- Markdown formatting shortcuts in both description editors: Ctrl+B/I/E wrap the selection in bold/italic/inline-code (toggling off if already wrapped, or inserting a selected placeholder with no selection), Ctrl+K makes a link, and Ctrl+1/2/3 toggle a heading on the current line.

### Changed

- Slimmed the mod right-click menu: removed the "Add image" and "Activate/Deactivate" entries (still available via the Edit dialog and the card's toggle switch respectively).
- Refactored the mods screen: split the 4500-line `mods_screen.dart` into focused component, dialog, and util files (no behaviour change) for readability and maintenance.
- Editorial actions (rename, edit, favorite, delete) now update the list in place instead of rescanning every mod, so they stay fast no matter how many mods you have.

### Fixed

- `> [!INFO]` in mod descriptions now renders as an info callout (a note-style alias) instead of a plain blockquote — `INFO` isn't a real GitHub alert, but people commonly reach for it over `NOTE`.
- Soldier 0 Anby auto-categorises from the community nicknames "sanby" and "anbys".
- Saving the Edit dialog after the mod was renamed (or deleted) no longer recreates a ghost folder containing only metadata; it now reports that the mod no longer exists and skips the save.

## [2.1.0] - 2026-06-27

### Added

- Mod descriptions render as markdown in the details dialog, with embedded links that open in the browser and GitHub-style alert callouts (`> [!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]`).

### Changed

- The description editor in the mod Edit dialog is now a much taller, fixed-height text box.

### Fixed

- Qingyi's misspelled character id (`quinqiy` → `qingyi`) is corrected, so Qingyi mods auto-categorise instead of landing in Unknown; existing tags are remapped automatically.
- Auto-categorisation recognises characters whose folder name differs from their id (e.g. "Zhu Yuan" vs `zhuyuan`) via the shared name/alias detector, instead of a raw id substring match.
- Downloaded mods persist their detected character to disk like folder imports, so the category survives a rename (the download path previously only showed it in a notification).
- Character auto-detection no longer scans `.ini` contents, which mis-tagged mods (e.g. "norma" inside "NormalMap"); it now uses the mod folder name and the source archive name.

## [2.0.0] - 2026-06-27

### Added

- Rename mods from within the app (right-click → Rename); the folder moves and its active link, favorite, and category state are preserved.
- Non-character categories (UI, Texture, Audio, Misc) alongside the character roster, assignable via a searchable picker with a character-portrait grid.
- The ALL tab groups mods into collapsible per-character and per-category sections in roster order; other tabs stay a flat grid.
- A toolbar to search, sort (Default / Name A–Z / Z–A), filter by tags (Any/All match), and show favorites only; the sort choice persists across launches.
- Multiple images per mod, managed in the Edit dialog (paste or add files, pick the cover, staged until Save); the details dialog shows the full gallery.
- A read-only mod details dialog (right-click → Details) with the gallery, character, description, tags, source link, and keybinds in one place.
- Editable description and tags in the mod Edit dialog, persisted to the in-folder metadata (description previously could not be saved at all).
- A per-mod source link (GameBanana or any URL); when set, right-click → "Open source page" opens it in the browser.
- Per-mod metadata is stored inside each mod's folder (`.zzz-mod-manager/metadata.json`), so it travels with the mod and survives renames; legacy data migrates on first scan.
- `CLAUDE.md`, `TODO.md`, and `CHANGELOG.md` added to the repository.

### Changed

- Character roster updated to the current game version: corrected names (e.g. Lycaon, Soldier 0 - Anby, Ju Fufu) plus 18 new characters, all driven by a single list with brief and real names.
- Redesigned mod cards: an on/off toggle switch (replacing the ✓/✕ badge that misread as "delete"), info and source-link buttons, and a name + tag-chip footer; deeper metadata moved to the details dialog.
- Mod cards scale from their centre with a straight-up lift on hover, and the grid gained top padding so the top row is no longer clipped.
- The right-click "Keybinds" action is now "Edit keybinds" (localized) and shows key combos in their exact `.ini` form for editing accuracy.

### Fixed

- The window opens at its proper size from the first frame on Linux, instead of appearing as a tiny square and then growing (which mis-centered content).
- Character portraits resolve by asset filename, so characters whose image differs from their id (e.g. Billy) show the real portrait instead of a placeholder.
- Scrollbar crash when switching mods tabs — two lists briefly shared one `ScrollController`; each list now owns its own.
- Saving a mod edit is near-instant: keybinds are cached per mod instead of re-parsing every mod's `.ini` files on each save.
- The "Add mods" and keybinds dialogs now respect the EN/UK language toggle (they were hardcoded to one language).
- The keybinds modal lists every bind: capitalised `Key =` sections were dropped, so lookup is now case-insensitive and the count badge counts actual binds.

### Removed

- The Favorites sidebar tab — the toolbar's favorites-only filter covers the same need (the per-mod star and the filter are unchanged).

## [1.0.0] - 2025-10-01

- Initial release.
