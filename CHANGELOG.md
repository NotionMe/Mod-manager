# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Mods that include shader fixes install with them: switching the mod on copies its shader files into ZZMI's ShaderFixes folder, and switching it off takes them back out, including a copy the XXMI Launcher renamed to `DISABLED_…`. A shader file already there with the same contents is used as it is and left in place if the app didn't put it there, while one with different contents keeps the mod off and says which. Mods in one archive that share a ShaderFixes folder each get a copy and can be on together.
- Shader fixes shipped in a folder with another name, such as "PUT THESE IN SHADERFIXES", are recognised on import and installed with the mod, and the import picker says which folder they came from.
- "Sort out where these mods came from" lists the mods with no mod page, folded under their count, each with a button to identify it.
- Mod covers load faster: a card-sized copy is saved beside each newly imported cover, and the mod cards read that instead of decoding the full screenshot every time. Covers added by an older version keep loading as before until they are added again through the edit dialog.
- The Marketplace is a built-in GameBanana browser on Linux and Windows: search by mod name or paste a mod link or id, browse, filter by character and by type, sort, and open a mod for its screenshots, description and file list. A search keeps the filters and sort you have set.
  - A carousel above the grid shows GameBanana's top mods across seven periods, from today to all time, with Install or In library and View mod on each.
  - The character filter picks an agent from a grid of portraits, your own characters first and then every agent A to Z, with a name search and an A–Z rail. Picking Sunbringer asks which of its mods to show: all of them, the ones for all three, or Eldreda's, Lindverne's or Dracaene's.
  - The filter bar stays at the top as you scroll, and the grid loads more mods as you reach the end.
  - Hide installed leaves out the mods you already have, and is remembered.
  - Mature content can be shown, blurred, or hidden entirely, from a menu in the filter bar or in Settings.
  - Cards show the author, how long ago the mod was updated ("just now", "3 days ago"), likes and downloads.
  - A card for a Sunbringer mod marks whether it changes Eldreda, Lindverne, Dracaene or all three, on Browse and on an author's page.
  - A card's Install queues a mod with one file straight away; a mod with several files opens its page to pick one. A mod you have reads In library, or Update ready, with an Update button that opens the update dialog, when this session's update check found a newer file for sure rather than a "Maybe newer" guess.
  - A mod's page shows its screenshots with a grid of thumbnails, its description and tags, the author's update posts, and who made it, when it was updated, its likes and downloads. Its character in the crumbs at the top links back to the grid filtered to that character.
  - The author's name on a mod's page opens the author's page: every Zenless Zone Zero mod they published, how many you have, a row of character tiles that narrows them, Hide installed and a sort of its own. Back returns to the mod you came from, and Escape, Alt+Left or the mouse's back button go back a page anywhere in the Marketplace.
  - On a mod's page you pick the files to install, one or several, each becoming its own mod, named after its variant when two hold a folder of the same name. Nothing is picked for you when a mod has more than one file. Each file shows its size, variant, upload age, and a virus-scan result that isn't clean.
  - A mod's page says which character it installs for, taken from its GameBanana category, and Change picks another for that install. A mod whose category names no character installs under Unassigned, and Change can pick Unassigned too. For Sunbringer it also says whether the mod changes Eldreda, Lindverne, Dracaene or all three, and Change asks which.
  - Turn on after installing switches a mod on as soon as it is in your library, from a mod's page or a card's Install, and is remembered. It waits for a bulk action in All mods to finish first. A mod that can't be turned on stays installed and off, and a warning says so, or says why when its shader files or a network folder stopped it.
  - Save to Downloads folder puts the picked files in your own Downloads folder instead of installing them, with Show in folder once they're there.
  - A mod's page says when the mod is in your library, with Show, and Update when this session's update check found a newer file.
  - The Marketplace marks which mods and which files you have already installed.
  - Marketplace installs arrive with their description, screenshots and character tag filled in from the mod page.
  - Installing a file older than the newest one on its page ignores the newer ones, so the mod isn't flagged for an update straight away; Stop ignoring on its History tab brings them back.
- Downloads run in the background, two at a time, and install themselves as they land.
  - Downloads resume where they left off and survive the app closing.
  - A download that won't fit is refused before it starts, saying how much is needed and how much is free.
  - Downloads can be paused and resumed, or cancelled. Installing a paused download again resumes it, for the character and Turn on picked this time.
  - Downloads in the sidebar opens a panel from the right, above any open window, grouping downloads under Needs your attention, Updating, In progress, Waiting and Finished, each with its picture, its progress or result, and what can be done with it: pause, resume, cancel, answer, Turn on, Show, Try again, or clear the finished ones.
  - The sidebar's Downloads shows an amber count while downloads wait for your answer, the number in progress otherwise, and a red count when only failed ones are left.
  - Each download shows its progress in a notification, "Installing Ellen Swimsuit" with how far it is, which becomes its "Mod installed" notification as it lands. Downloads running at once are stacked into one notification that reads "2 more downloading" and spreads out under the pointer; a failed one leaves the stack as its own notification.
  - A download that needs your answer (a password, an archive you already have, which folders to install, or where a patch goes) waits in Downloads instead of opening a window over what you're doing, and the next download installs meanwhile. One notification says how many are waiting, with Answer and Open Downloads.
  - Password-protected archives ask for their password, whether downloaded, dropped or pasted into the Library, or fetched for an update. A wrong one asks again and keeps the archive, and the password is never saved or logged.
  - The download of the mod a patch needs, fetched in for you, stays in Downloads until it is written, declined or fails.
- An archive that won't fit when unpacked, beside any others being unpacked at the same time, is refused before unpacking, saying how much is needed and how much is free. The archive is kept, so clearing space and installing again is all it takes.
- A mod that won't fit in your mods folder is refused before anything is copied there, saying how much is needed and how much is free.
- Settings has a Storage section that shows what the app is keeping on disk, as a bar broken down by kind: installed mods, saved versions, leftovers, downloads, covers and metadata, and logs.
  - Pointing at or tabbing to a part of the bar names it and its share, and free space is shown for every disk the app writes to.
  - A Largest mods list shows the five mods that take the most, with their saved versions, and opens a mod's page.
  - Leftovers has Clean up, Downloads and Logs have Clear, and Saved versions has Manage, which lists each mod's saved versions and clears those of mods that are no longer in your library. Each asks first and says what goes.
  - None of them touches your mods or the saved versions of mods you still have, clearing saved versions is skipped while your library folder can't be read, and Covers & metadata can only be opened.
  - They leave your downloads alone while a transfer or install is running or a download waits for your answer, and say so rather than doing it quietly.
- Mods record where they came from, so they can be checked for updates.
  - Existing mods are linked back to their GameBanana page from the source URL they already carry.
  - Mod cards show how well each mod is set up for update checking: "Which file?" or "Base unknown" in blue when there is something to sort out, "Dated only" or "Not tracked" in grey, and "Local" for a mod you marked as your own. A Needs attention filter narrows a character's mods to the ones to sort out.
  - "Update tracking…" in a mod's right-click menu links it to its GameBanana page and records which file you have.
  - The "which mod is this?" search starts with the mod's name read as words, so `Ellen_Joe_Cheongsam` searches for "Ellen Joe Cheongsam".
  - That dialog can settle for the install date instead, or stop asking if the mod isn't from GameBanana.
  - Update tracking can record patches copied in from other GameBanana pages by hand, and sets the order the patches go on: where two patches Zenith installed change the same file, the one you drag on top is the one in the folder.
  - "Mark N as current" in All mods settles the ticked mods that ask "Which file?", using the date each mod was added. It lists them first, each with a box to untick.
  - After a library check, one screen confirms mod pages and fills in versions, and the Updates page opens it again.
- Mods can be checked for updates, one at a time, the ones ticked in All mods, or the whole library, and only when you press it. An amber "Newer file" badge shows what has something newer, or "Maybe newer" when that rests on a guess.
  - Update checks say whether they are sure or guessing.
  - The library check reports mods it couldn't reach separately from mods with nothing new.
  - Files an author published together count as one release, so another variant isn't read as an update. A newer version an author adds to an older update post is still found as the update.
  - An update can be ignored from its dialog, and one click undoes it, there or on the mod's History tab. Ignored files stay installable, and a newer file brings the mark back.
  - Updates filters narrow the character list, and a character's mods, to those with updates.
  - Settings' Mods section can check for updates when the app starts, or only when you press Check, which is how it starts. It never installs anything.
- Updates can be installed from the update dialog: its Update starts the update in the background, as Update N does, and closes, and the dialog says what the update does beside the button, a patch's update in its own words. The mod keeps its name, character tag, favourite star and on/off state.
  - The dialog lists every newer file to pick from, marks the one it would pick, and says whether the pick is the app's or yours; with none to start from, Update waits until you pick one.
  - Updating replaces the mod's files with the new version's. Old files are removed.
  - An update empties the mod folder before writing the new version, so nothing of the old one is left loading. Anything you added to the folder by hand goes with it, and the saved copy still has all of it.
  - Every update saves a copy of the mod first, and Restore on the mod's History tab puts it back. The confirmation says that anything added to the folder since is removed.
  - An update, a restore, a patch installed into a mod you have or taking a patch out stops before changing anything when there isn't room on the disk to save that copy first.
  - An update, a patch or taking a patch out also stops before changing anything when the mod's own data can't be saved, because the drive is full or another program has the file open, and How to fix it opens a guide.
  - An update, a reinstall or a patch that goes wrong while its files go in puts the old ones back and says why. If that fails too, the mod is turned off and Restore tries again.
  - Closing the app while an update, a restore, a patch installed into a mod you have or taking a patch out is writing waits for it to finish, up to 30 seconds.
  - Saved versions survive renaming a mod, including renaming its folder outside the app.
  - Deleting a mod asks whether its saved versions go too, with their count and size, and keeps them listed under Settings' Storage when they stay.
  - "Reinstall this file…" in a mod's right-click menu, or Reinstall on its History tab, empties the folder and puts the author's files back, without changing which version you have. It is offered once the mod names the file you have, and not for a mod marked Local. A card names the file and says what will happen first; the reinstall then runs in the background like an update, asks only what the card could not say, is called a reinstall on its row, in Downloads, in its questions and in its notifications, and keeps an update you ignored ignored. A reinstall whose mod changed version while it waited is skipped.
  - A mod whose file has been taken off GameBanana says so instead of quietly reinstalling a different version.
  - The dialog shows the author's latest update post when it is newer than your file, with a link to the mod's page in the Marketplace.
  - The update dialog and each mod in the Update N list have a button that opens the mod's GameBanana page in your browser.
  - A file its author deleted from GameBanana is still named under "You have", with its variant and upload date, and marked as no longer on its page.
  - Hotkeys the new version moved are listed after an update.
  - You're told what an update will do before it runs.
  - An update whose archive has several folders, with no record of which is the mod or a record that no longer matches, asks which folders are the mod and remembers the answer.
  - Mods that came bundled in one archive, picked together in Update N, download the archive once instead of once per mod, and one the app can't place says why on its row.
  - The update dialog says how many other mods came from the same archive, and that updating them together from the Updates page downloads it once.
- Update several mods at once: Update N beside Check all for updates on All mods and Updates lists every mod with a newer file, you pick the file for each, and the updates run in the background while you keep using the app, shown on each mod's row on the Updates page, in Downloads and in the notifications. When an update needs you (an archive's password, which of its folders is the mod, a download shaped like a patch, which goes on top of the mod or into another mod you pick and is never written over the mod, or a patch in the folder nothing records), it waits until you answer from its row, from Downloads or from the notification's Answer.
  - A mod with exactly one newer file starts picked; with several, nothing is picked for you.
  - Ignore on a mod's card writes at once and Undo takes it back, there or on the mod's History tab.
  - Finished updates are counted on one notification, "3 mods updated", whose Show opens Downloads; a download put on top of its mod as a patch has its own, "Patch added to <mod>", and so do reinstalls, "<mod> reinstalled".
  - A finished mod's row on the Updates page and in Downloads says which file is kept as a snapshot, which hotkeys changed (opening a list of each key before and after) and which of the download's folders were not installed, and Undo puts the mod back as it was, or takes out a patch the update added, as long as nothing else has changed the folder since.
  - A mod that fails says why on its row and in a notification of its own, and the others go on; a download that failed has Try again there and in Downloads, unless GameBanana no longer has the file. A failure every update would share, such as a full disk, stops the rest, which read "Waiting" with the reason, and one notification names the mod that stopped them and why; Continue, there or in Downloads, sets them going again once you have made room.
  - Cancel all in Downloads stops every update that can stop; one already installing finishes, and says so.
  - The list warns when the picked files and a saved copy of each picked mod may not fit on the disk, without stopping you.
  - A mod whose folder is being changed by something else when its turn comes, that left the library, whose update you ignored meanwhile or that was updated meanwhile is skipped and not written, and so is a patch meant for a mod the same update already changed, which says so.
  - Only one update list opens at a time, and pressing Update N while updates run adds the mods not already updating; a mod already updating, whose file is already in another download or that left the library is not added, and a notification says which and why.
  - The button counts the mods that have a file to install, which can be fewer than the Updates count in the sidebar.
- An install that turns out to be a patch says so, and remembers it for later.
  - Installing a patch asks where it goes: a new mod made of the mod it patches with the patch on top, which downloads that mod first, or straight into a mod you already have, picked from a searchable list with cover images.
  - That list puts the folders holding the files the patch replaces first, and each one says how many it holds.
  - When the patch's page names a mod you already have, that mod goes to the top of the list.
  - A patch that can't go into the mod you picked installs nothing and asks again, saying why.
  - A folder holding a patch plus the mod it patches can be told about both, and both are checked for updates.
  - Checking such a folder for updates reports on both mods in full — each with its own verdict, its own before-and-after and its own Update button.
  - Its details panel lists the mods it is made of by name, base first and patches on top, with each one's file, author and upload date once the app has its page. The tracking dialog lists the patches on top. Which one you installed first makes no difference to how any of it reads.
  - A patch can be taken back out, from "Remove patch…" in the mod's right-click menu or with Take out on the mod's History tab, wherever it is in the order and whether it came from GameBanana or was dragged in: the files it added are deleted and the ones it replaced go back to the version under it. It saves a copy of the mod first, tells you what it will do before it does it, and says so when the version under one of its files was never saved.
  - Updating a patch takes its old version back out: the version under it returns wherever the new patch no longer replaces a file, anything the old patch added and the new one doesn't goes, and a file a patch above it changes too stays that patch's.
  - A patch you dragged in yourself is remembered too, under the name of the archive or folder you dropped, so it survives an update to the mod under it and can be taken out like any other, though it has no page to check for updates.
  - A second patch from the same GameBanana page goes on top of the first as a patch of its own, and the first stays as it is. While both are in the mod neither can be updated, and the update window says to take one out first.
- Every install records the files it wrote, with their sizes.
  - An update to either mod in such a folder can be installed: the base mod goes in and the patch is put back over the top. Folders you merged by hand say so first, since the app can't tell which files are which.
- The app writes a log file for each run, keeping the last seven, with your username removed and file paths shortened.
  - Each log opens with your system details: OS, distro, display server, and which required tools are installed and at what version.
  - Settings › About has a switch to turn the log file off, a button to open its folder, and one to copy a summary to the clipboard for a bug report, beside the app data folder and a line of system info.
- Installing an archive you have installed before asks first.
- **All mods** in the Library lists every mod in one table, saying how many mods and characters there are, how many are on, how much space they take and when updates were last checked, with a button to check them all.
  - It can be searched by name or character, filtered to mods that are on, off, have an update, are favourites, can't be checked or have their folder missing, and grouped by character, with groups that fold away.
  - Columns for each mod's character, whether it is on, its updates, its size and when it was added. Pressing a heading sorts by it, a second press reverses the order, and a third goes back to newest added first.
  - The Updates column says whether a mod has a newer file, is up to date, is no longer on GameBanana or couldn't be checked, and asks which file you have, which mod a patch went on, or where an untracked mod comes from. Updates sorts the mods that need something first.
  - Pressing a mod opens its page, and right-clicking opens its menu.
  - Ticked mods, with Shift-click for a range, can be turned on or off, checked for updates, marked as current or deleted together. Only the mods the table is showing are acted on.
  - Turning on ticked mods of one character that would turn each other off, with One at a time on, leaves them off, and says which characters.
  - Enable, Disable, Delete and Mark as current skip a ticked mod that is being updated, patched or restored, and the notice names it so it can be done again.
  - Deleting several mods lists them first, with their total size, how many are on and how many saved versions go with them.
  - A link in ZZMI's Mods folder whose mod folder is missing, such as one on an unplugged drive, is listed as Folder missing and left in place.
- **Updates** in the Library is a page of its own: how many of your mods have been checked for updates, as a strip that builds up as a check runs, then each mod with a newer file beside the file you have, with Ignore and Update, and the mods that can't be checked yet with the ways to sort them out.
  - "Mark all as current…" settles every mod that asks "Which file?" at once, and Undo, there until the app closes, puts them back.
  - The mods that can't be checked fold away with Hide until the app closes.
- **Loadouts** save which mods are on as a named set and apply it with one press, turning its mods on and every other mod off; a loadout's page shows what that changes for each character first, and Vanilla turns every mod off. A loadout can be saved into again with Undo, renamed, duplicated, deleted, or have a character taken out with Undo.
- **Addons**: Zenith now supports RabbitFX, Censor Remover, HideUID, Agent Viewer and Universal Hide UI directly. It installs, sets up and updates them for you, and keeps them from clashing.
- **Add to loadout** in All mods adds the ticked mods to a saved loadout without turning anything on or off.
- The Library lists every agent with their portrait on their element's colour, and how many mods they have and how many are on. Rows with no mods yet are dimmed, and the UI, Texture, Audio and Misc categories and unassigned mods sit above the agents. A filter field and chips narrow the list, and "Hide empty" hides the rows with no mods, remembered between runs.
- A character's page opens with their portrait, element, faction and role, and how many mods they have, how many are on and how much space they take.
- A character's mods can be filtered to the active ones.
- Find mods opens Browse on that character's mods, and on Sunbringer's page on the mods of the tab or section it is pressed on.
- Each mod has a Note in its details panel, saved as you type and kept only on this computer.
- Each mod has a page in the Library, opened from its details panel, its row in All mods or its name on the Updates page: its pictures one at a time, its buttons, and Overview, In-game keys, History and Note tabs, with where it is stored and linked beside them. History lists the file in use and each saved version with Reinstall and Restore, says how many saved versions each mod keeps with a link to that setting, the author's latest update post, the patches on top with what each changed, and an ignored update. Opening the page looks the mod up on GameBanana, so its file, author and dates show without an update check.
- A mod dropped or pasted onto a character you picked by clicking it in the list is filed under that character; on All mods, or pasted on the Updates page, its character is worked out from its name.
- Settings › Appearance has an **Accent** choice: violet, paper, lime or teal. Paper colours the main button and selected chips and keeps violet for links and switches.
- **Launch game** in the sidebar starts the XXMI Launcher beside your ZZMI folder with `--nogui --xxmi ZZMI`.
- **Launch game** shows when the game is starting or running, also when it was started outside Zenith, and can't be pressed until it has closed.
- A game that closes right after **Launch game** started it is reported. On Linux so is one that never opens, and **Open log** shows what Wine or Proton printed.
- Settings › Launching › **XXMI Launcher** picks another file, and **Launch arguments** changes what it passes.
- On Linux, Settings › Launching › **Proton** lists the builds installed by Steam, Heroic, Lutris and Bottles by name, marking Proton-GE, Proton-Cachy and DWProton builds as Recommended, and **Wine prefix** picks the prefix. Proton runs through umu-launcher, or directly when that is switched off.
- On Plasma, GNOME and Hyprland with hypridle, while a game started with **Launch game** runs, the screen stays on and the computer doesn't go to sleep on its own, even after the app is closed.
- On Linux, **Launch game** warns when names can't be looked up inside umu-launcher's container, which makes the game's anti-cheat close the game.
- The sidebar shows whether ZZMI is where Settings says, how many mods are on, and a reminder to press F10 in game after changes.
- RAR and 7z mods install with no setup: 7-Zip ships with the app, and the Arch package installs it.
- The Arch package pulls in what "open mod page" and "open mod folder" need, and lists xdotool and ydotool as optional.
- Claret, Phoenix, Roxy and Severian are in the character list, with portraits, and mods named after them are sorted to them on import.
- Kafka, Robin and Sunbringer are in the character list, with portraits, and mods named after them are sorted to them on import. Sunbringer's element is Genesis Flare, with a reddish-orange tile.
- Sunbringer's mods record whether they change Eldreda, Lindverne, Dracaene or all three: a mod from GameBanana takes it from its category, and a mod named after one of them is filed under that one.
- With One at a time on, Sunbringer's mods for Eldreda, Lindverne and Dracaene can be on together, and turning on a mod that would turn off a mod for another of them asks first, showing what each of them wears now and after; Enable on ticked mods and Turn on after installing leave such a mod off and say which.
- Sunbringer's Library page has a tab for Everything, for all three and for each of them, each saying what that one wears now; dragging a mod onto a tab moves it there, and dropping it on Sunbringer's row in the character list asks whether it is for all three or for one of them.
- A Sunbringer mod's character reads "Sunbringer · Eldreda" or "Sunbringer · all three" wherever it is named.
- Edit info and the import window ask what a Sunbringer mod changes: all three, or Eldreda, Lindverne or Dracaene. Files dropped on one of Sunbringer's tabs start on that one.
- Hugie and Cecilia are in the character list, with portraits, and mods named after them are sorted to them on import. Cecilia is also found as Lady Cersea or Cece.
- Repeated notifications are counted on one card, such as "3 mods installed".
- When an update check finds newer files, its notification has a Review button that opens the Updates page.
- The notification for an installed mod has an Open button that shows it in the Library.
- Notifications offer what to do next: Open folder, Copy details on an error, Open Settings when a setting needs fixing, Try again after an update check that couldn't reach some mods, and Open Downloads.
- Restoring a previous version and taking a patch out have an Undo on their notification.
- Turning several mods on or off, deleting them, marking them as current, restoring a version, taking a patch out, fetching a mod page for Reinstall, writing an update, and unpacking or patching a dropped mod show a progress notification while they run.
- A download that fails says so in a notification, with Try again unless GameBanana no longer has the file.
- Settings' Mods section has **Snapshots to keep**, from 1 to 10 saved versions per mod and three until changed.
- Settings' Mods section has **One active mod per character**, which sets the default for every character you haven't switched yourself.
- **Remind me to press F10** says "Ellen Swimsuit is on, press F10 in game to apply the change" after you turn a mod on or off while the game is running, with an Undo.
- Settings › About shows the version and links to the source code, the issue tracker and the license, and **Check for updates** asks GitHub for a newer release when pressed. Nothing is downloaded or installed.
- A command palette on Ctrl K, also opened from the search field in the title bar, finds characters, mods, tags, pages and actions, opens what it finds, and turns a mod on or off from the keyboard.
- Edit info edits a mod's name, cover, author, tags, description and in-game keys in one window.
  - Name renames the folder; the mod keeps its on or off state, favourite, note and place in the list.
  - Author is stored with the mod and shown on its card, panel and page; an install fills it from the mod page.
  - "Use GameBanana text" puts the mod page's description in, and "Edited" marks one that differs from it.
  - Keys are changed by pressing the new combination; a key can be removed, and "Restore the author's keys" puts back what the author shipped.
  - The labels given to keys are shown in the panel and on the page; they are kept with the app, not the mod's folder.

- Dropped or pasted mods open a review before anything is copied: each one's character and name, editable, with "Update it" or "Keep both" for a mod you already have, and "Turn on after import".
  - A patch with the same name as a mod you have doesn't replace it: Zenith asks which mod the patch goes into.
  - "Update it" writes the dropped files into the mod you have, after saving a copy of it; the mod keeps its folder, link and settings, and its GameBanana page, and asks "Which file?" afterwards.
- Closing the app while mod files are still being written shows a "Finishing up" window until they are done, and the app then closes by itself.
- Development builds keep their settings, library and XXMI in a sandbox of their own, apart from an installed Zenith.

### Changed

- The Importing window while a mod is copied is drawn like the other windows.
- Picking which folders of an archive to install asks each new mod's name and character, filled in with what the app knows.
- Picking which folders of an archive to install ticks nothing for you: each folder says what it holds and its size, folders of only images are pointed out as previews, only one of the folders that are versions of the same patch can be picked, and Don't install ends the download.
- Delete moves a mod's folder to your system trash instead of removing it from the disk. If the drive has no trash, nothing is deleted until you choose "Delete for good…". Delete in All mods does the same, and both ask whether the mod's snapshots go too.
- The right-click menu lists a mod's actions with their keys: Space turns it on or off, F favourites it, E opens Edit info and Del deletes it, while the menu is open. It also has Make this a patch for…, which puts a mod into another mod you have as a patch, or installs the mod it patches from GameBanana underneath it, and one Remove patch entry per patch.
- Dialogs, and the choice of a mod's character in them, share one new look: a card with a header and footer, and a searchable list of characters and types.
- The app has a new look: a dark ink background with a violet accent, or a light paper theme, set in the Geist and Unbounded typefaces, with a new app and window icon.
- The same kind of text is the same size on every screen.
- A button reached with Tab shows an accent ring around it.
- Zenith is licensed under the GPL-3.0.
- The app is called Zenith. Your settings move to the new `zenith` app data folder the first time it starts.
- A mod's description, pictures and tracking are kept in a `.zenith` folder inside the mod, instead of `.zzz-mod-manager`. Existing folders are renamed when the library is read.
- A mod with no character saved for it is listed under Unassigned, instead of being sorted to a character guessed from its folder name every time the library is read.
- The Default sort is **Recently added**: a character's mods are listed newest first, with mods that have no install date last.
- Ctrl+V on the Library imports .zip, .7z and .rar archives whose paths are on the clipboard, as well as folders.
- Notifications are cards in the bottom-right corner, above the status bar. Up to three show at once and older ones fold into "+N more"; any can be closed, and hovering pauses their countdowns.
- Every notification says what happened and what it happened to. One about one mod shows its character's portrait with a small badge for what happened (none for a plain note); one about several mods shows an icon.
- Errors stay until you close them.
- Enabling, favouriting, renaming, retagging and deleting report only when they fail.
- Notifications are drawn above dialogs instead of behind them.
- Install confirmations name the mod that arrived, and anything you need to act on comes as its own warning beside it.
- Mod descriptions are better spaced, and consistently styled everywhere they're shown.
- Descriptions keep the paragraph spacing their author gave them.
- Downloaded archives land in the app's own downloads folder and are deleted once installed. Anything left over is cleared when you next start the app.
- The title bar shows the Zenith logo and its own window buttons. Dragging it moves the window, a double-click maximises it, and a right-click opens the window menu.
- The ALL tab is All mods in the sidebar, a table of every mod, with a search.
- Mods are filtered by tag on All mods, one tag at a time, picked in the command palette, instead of from a menu above the mods.
- The sidebar is laid out in Library and GameBanana sections. Characters shows how many agents there are, All mods how many mods, and Updates opens the Updates page.
- Pressing a mod card selects it and opens its details; the switch on the card turns it on and off.
- Dragging a mod card in the Library starts as soon as the card moves, rather than after holding it for half a second.
- A mod's details are a panel beside the mods instead of a dialog, showing its pictures, description, tags that open All mods filtered by them, in-game keys, where it came from, when it was added, its size and its folder, with Open folder, Check for updates and Delete.
- Controller buttons in a mod's keys read as the pad names them (LS, RB, D-pad ↓, Start) instead of 3DMigoto's `XB_` spelling.
- The Single/Multi switch is **One at a time**, a switch per character: with it on, turning a mod on turns that character's other mods off. It starts on for agents and off for the UI, Texture, Audio and Misc categories, and is remembered.
- The favourites filter is a Favorites chip beside the other filters above a character's mods, and one filter applies at a time.
- A status bar along the bottom shows the ZZMI folder, how many links are active, and the version.
- Settings offers Light, System or Dark in place of the dark-mode switch. System is what the app starts on, and it follows your desktop's own light or dark setting for as long as you leave it there.
- The GameBanana link in a mod's details panel opens the page it's tracked against, so a mod you linked through "Update tracking…" has it without you typing a link.
- Settings and first-run setup ask for the ZZMI folder instead of the links folder.
- First-run setup opens on a full-screen welcome with the language select, then guides you through five steps on Linux and four on Windows, the first a live demo of turning a mod on and off and what else Zenith does.
- First-run setup finds ZZMI for you in the XXMI Launcher, Twintail Launcher and, on Linux, the Wine prefixes of Steam, Heroic, umu, Bottles, Lutris and Twintail, and marks the install used most recently.
- On Linux, first-run setup sets up launching: the XXMI Launcher beside ZZMI, a Proton build with the recommended ones first, umu-launcher and the Wine prefix the game runs in.
- First-run setup suggests `ZZZ Mods` in your home folder for the library, shows the drive's free space, and picks up a library from an earlier install.
- First-run setup brings in the mods already in ZZMI's Mods folder: each is moved into your library, sorted by character, and linked back, so the game loads the same ones as before.
- The "Mods folder" setting is called "Mod library".
- Settings is a list of sections, Game & folders, Launching, Mods, GameBanana, Storage, Appearance and About, in place of one long page.
- Picking a folder in Settings applies at once, with no Save button.
- A links folder that isn't ZZMI's Mods folder gives way to the Mods folder beside it, so mods linked there show as off until they are switched on again.
- The Library reads the mod folder again whenever you return to the app's window, so mods added and `.ini` keys edited outside the app show up without a refresh.
- Changing the Mod library points the links of mods it also has at the new folder, so they stay on.
- ZZMI's Mods folder, a folder within it that ZZMI loads, or one that holds it can't be chosen as the Mod library.
- On Linux, choosing a file or folder opens your desktop's own dialog. The app no longer needs zenity, kdialog or qarma for it.

### Removed

- `Run_As_Admin.bat` in the Windows download. Zenith doesn't need administrator rights.
- The list of auto-detected characters after an import, since the review shows each one first.
- Details, Rename, Edit keybinds and Open source page from the right-click menu; Edit info is where a mod is renamed and its keys are changed.
- The embedded webview (Windows) and the Downloads-folder watcher (Linux), replaced by the built-in browser.
- F10 auto-reload — the F10 button, the auto-reload toggle and the "Automatic mod reload" settings section — because a keypress the app sends never reaches a game running under Proton, so it only ever claimed to work. Press F10 in the game; xdotool is no longer needed.
- The Source link box in a mod's Edit dialog. Which mod page a mod belongs to is set by "Update tracking…" now, which is also what decides where updates are checked.
- Collapsing the sidebar.
- The Library's Refresh button.
- The ↗ button on mod cards. A mod's GameBanana page opens from its details panel.
- Editing a description from a mod's details. Edit info edits it.
- Tags on mod cards. A mod's tags are in its details panel.

### Fixed

- Zip archives whose paths were written with Windows separators now extract into their folders instead of as files with `\` in their names.
- Enabled mods are no longer switched off when the mods folder is missing at launch, for example on a drive that is not mounted yet.
- Mod images left in the app's own data folder by versions before 2.0.0 are cleared once they're inside the mod they belong to, instead of being kept twice forever. A library upgraded long ago can get hundreds of megabytes back.
- The app shows its own icon and name in the taskbar and window switcher instead of a blank placeholder.
  - On Wayland the window no longer carries two stacked title bars.
  - The portable build gets its icon on Wayland by running `packaging/install-desktop-entry.sh` once. It stays out of your application launcher unless you pass `--menu`.
- A missing 7-Zip is reported as a missing tool rather than a broken archive.
- An archive that fails to unpack no longer leaves its half-unpacked files in the system's temp folder.
- Importing a folder no longer follows symbolic links out of it.
- A mod whose folder can't be written to is named instead of failing quietly.
- An import that fails says what went wrong — no mods folder set, the copy failed, no room — instead of reporting that the mods are already in your library.
- Editing a mod's hotkey updates the library straight away instead of after a tab switch.
- Ukrainian counted messages use the right form of the noun.
- Importing or deleting a mod no longer replays the "switched character" animation across the grid.
- Turning a mod on or off no longer rebuilds its card, so it keeps its hover lift.
- A mod's switch pressed while another mod is still turning on or off, or while an import runs, is no longer ignored; it takes effect once the one before it is done.
- "Detect tags for all mods" reports what it tagged in a notification, and no longer blanks the Settings page behind a blocking dialog.
- Cover images are decoded at the size they're shown, cutting the app's image memory.
- Certificate validation is no longer disabled when downloading mods.
- Installing a mod no longer risks deleting the folder its archive was sitting in.
- Metadata written by a newer version of the app is no longer erased when you edit a mod's description, tags or character.
- Saving a mod with no character no longer records "unknown" as its character.
- The theme you pick is still there the next time you start the app.
- A mod's keys leave out `.ini` files the game ignores (names starting with `DISABLED`, and `desktop.ini`), and Edit info never writes into them.
- A mod whose link points at another folder's copy reads as off, instead of on while the game loads the other copy, and turning it off no longer removes that link.
- Renaming a mod that is on no longer deletes a working link of the new name in ZZMI's Mods folder; the rename is refused instead.
- Renaming a mod whose folder can't be renamed, such as one with a file open in the game, says so instead of saying the name is taken, and a mod that is on stays on.
- Renaming a mod that is on, when its link can't be made under the new name, keeps its old name and leaves it on, and says so, instead of renaming it and turning it off.
- On Windows, a mod whose folder name contains `&`, `^` or `%` can no longer start another program or be linked to the wrong folder.
- The app's settings file is no longer left half-written, losing your folders and which mods are on, when the app is closed while saving it or two changes save at once.
- A mod can no longer be given a name Windows refuses, one ending in a dot or a word such as `CON`.
- Installing several folders as one mod refuses a name a mod can't have, such as one with `/` in it, instead of putting the files somewhere else.
- A mod's description, tags and character are no longer lost when the app is closed or crashes while saving them.
- Closing the app while a mod is being installed waits up to 30 seconds for the files and the record being written, instead of cutting them off half-written; what the install had not started yet, such as filling in its description and pictures, is left undone.
- On Windows, opening a folder whose path contains a comma opens that folder instead of another one.
- On Windows without Developer Mode, turning on a mod in a library on a network folder says it needs Developer Mode, instead of failing without a reason or leaving a link that leads nowhere.
- On Windows with Developer Mode on, a mod in a library on a mapped network drive is linked to the network share rather than the drive letter, so the game started through the launcher finds it.
- Dropping or pasting several archives or folders at once no longer asks "Select what to install" as if they were parts of one mod: each archive that holds several mods is asked about on its own, Don't install leaves out only that archive, and items that hold one mod go straight to the review.
- A dropped or pasted mod whose one folder holds several variants in subfolders, each with its own `.ini`, asks which of them to install instead of installing them all as one mod.
- The window no longer freezes for a moment at startup while the in-game keys of a large library are read.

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
