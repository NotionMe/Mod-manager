# The library screen — the character view, the All mods table, the Updates page and their surfaces

The rules and decisions behind the Library: what each view shows, what each control does, and why. The boards in [`design/v3/`](../design/v3/) own how it looks, and `assets/l10n/` owns the wording.

| To read about | Go to |
|---|---|
| The character view | §1–§5, §7, §11, §12, and §18 for an agent with members |
| The All mods table and its bulk actions | §16 |
| The Updates page | §17 |
| A mod's own page and its History tab | §15 |
| The status badge | §6 |
| What turning a mod on does | §10 |
| The dialogs | §13, §14, and §9 for Mark as current |

Not here: what each tracking state means and what each answer may write ([`origin-tracking.md`](origin-tracking.md) §4–§5), how a verdict is reached ([`update-checks.md`](update-checks.md)), and how an update is written to disk ([`applying-updates.md`](applying-updates.md)).

---

## 1. The page

**The Library is one page with three views**: Characters, All mods and Updates, picked in the sidebar. Moving between them keeps the page, and a mod's page (§15) can open over any of them.

**Addons are in none of the three, nor in their counts** ([`addons.md`](addons.md#1-what-an-addon-is)). They have a page of their own.

The character view has the character list, the character on screen with their mods, and the details panel for the selected mod. The panel sits beside the mods while that leaves them at least 420px, room for one column of cards, and over them otherwise.

- **The header and the filters scroll away with the mods**, so a window at the minimum size still shows mods. Only the tiles of an agent with members stay (§18).
- **Everything another surface needs is in a provider**, because the sidebar's pages are disposed on every switch ([`app-architecture.md`](app-architecture.md) §1): the character on screen (`selectedCharacterIdProvider`), the selected mod (`selectedModIdProvider`) and both filters.
- **The selection outlives a change of character.** The panel shows only mods of the character on screen, so picking another character closes it and going back opens it again.
- **Opening, closing or moving the panel must not move the page in the widget tree.** Under a different parent the page would be rebuilt on every press of a card, losing its scroll position and every card's state. The page is always the first child of the same stack, and the panel keeps its own state through a `GlobalKey`.

**Ctrl+V imports the folders and the .zip, .7z and .rar archives whose paths are on the clipboard**, through the same review as a drop ([`importing-mods.md`](importing-mods.md)).

- While a text field has the caret, Ctrl+V is that field's paste. A click outside the field gives focus back to the page, so the next Ctrl+V imports again.
- The page takes focus back only from its own route. Focus at the root of the app means the window is inactive, and Flutter returns it to the field or dialog that had it; a dialog over the page keeps its focus.
- A pasted, dropped or picked archive is deleted once its mod is installed: the library has the mod by then.

**Add mod and the last card of the grid open the desktop's file window**, for one or more archives, which then go through the same review. A folder can only be dropped or pasted, since a file window picks files or folders and not both.

## 2. The character list

**Every agent is listed, with or without mods**, so a character is always found in the same place and every row is somewhere to drop a mod. The two built-in categories, UI and Misc, and Unassigned come first: there are only three of them, and after the agents they would be 69 rows down.

- **A name** is the full name where that is the short name made longer ("Ellen Joe"), and the short name otherwise: "Flora" is what Seed is called in the story, not what players call her (`CharacterData.fullName`).
- **Element, faction and role** come from the roster, `utils/zzz_characters.dart`. Sub-attributes (Frost, Honed Edge, Auric Ink) are recorded as the attribute they belong to.
- **A Proxy is marked by its own flag**, `isProxy`, never by a missing attribute: an agent whose attribute isn't announced yet has none either.
- **The filter field** also matches the roster's detection aliases. The Updates chip counts rows, not mods.

**Unassigned** holds the mods with no character, and the ones whose id neither the roster nor the categories know, such as an id left behind by a roster rename (`libraryGroupOf`). The canvas calls it "Unknown", which would misdescribe it.

**A mod is filed by the character stored for it, never by a guess from its name.** "Zhao Nicole" reads as Nicole, and a mod the user dropped on Unassigned must stay there. An import works a character out from the name once and saves it, where the user sees the result.

**Hide empty** hides every row with no mods, is off by default and is remembered (`hide_empty_characters`). It is a switch and not a chip because it is a lasting preference, where a chip is a quick look.

- A line under the agents says how many agents it hides, with a link that turns it off. It counts only agents the field and chips would otherwise show.
- The row on screen stays, so deleting a character's last mod doesn't take their row out from under their page.
- When all that the field matches are hidden categories, the list says that only rows without mods match, since "No character matches" would be false.
- Until the first scan returns, the line isn't shown and the sidebar's count stays the roster: every row looks empty then, and turning the switch off over an unread library would be a mistake.

**A card dropped on a row files the mod there**; Unassigned clears its character. An agent with members asks which one first (§18).

- A drag starts after 8 pixels of movement, or the touch slop for a finger (`ThresholdDraggable`). A plain `Draggable` starts after about 1px, which turns a slightly sloppy click into a drag. On a touch screen, a drag that starts on a card moves the card and doesn't scroll the page.
- The character is written in the mod's sidecar, inside its folder, so the write marks the folder as being written (`retagMod`) and an update run's Undo is not offered over it ([`update-runs.md`](update-runs.md) §8).

**With nothing picked**, the page opens on the first row with a mod, agents before categories (`libraryGroupIds`), and on the first agent when the library is empty.

## 3. A character's header

**The size is each mod's own files**, the folder minus its sidecar, as Settings' Storage section counts Mods ([`disk-usage.md`](disk-usage.md)). It is measured off the UI isolate, and only for the mods on screen (`modSizeProvider`): about half a millisecond a mod. The total shows once every one of them is measured, so it never grows while it is read.

**Find mods opens Browse on that agent**, with the search cleared and the sort kept (`showBrowseFor`).

- An agent with members opens on the tab on screen (§18).
- Unassigned, the built-in categories and an agent GameBanana has no category for open Browse unfiltered.
- While GameBanana's category tree loads, Browse opens unfiltered and the filter follows, unless the user has searched, picked a chip or opened a mod meanwhile. Of two presses during the load, the later one wins. If the tree can't be loaded, Browse stays unfiltered.

**A mod dropped or pasted on a character the user picked is filed under that character**, whatever its name says: where they dropped it is their answer.

- Picked means clicked in the character list or picked in the command palette ([`command-palette.md`](command-palette.md) §5). A character the app put on screen by itself doesn't count: filing five archives for five agents under it would be the app's guess.
- On a character the app put there, on Unassigned and on the All mods table, the character is worked out from each mod's name. The drop tile says which of the two will happen.

## 4. A rescan only reaches the grid if the library came back different

**Most scans change one mod or nothing, so `rescan()` keeps the list it holds when the new one is equal.** Everything built from the list is rebuilt only when the library is really replaced.

- **What scans:** opening the Library, the window regaining focus (§12), and an action whose result only a fresh read shows: an import, a move to another character, a bulk action, a write to where a mod came from, a reinstall, a restore, a patch taken out, saved keys, a switch that failed, a rename that left the mod off, and saved Settings. An install or an update invalidates `libraryProvider`, which reads it again.
- **What doesn't:** a toggle or rename that works, an edit, a favourite and a delete. They update the list in place.

**The comparison is `ModInfo`'s own value equality, never a hand-written list of fields.** A field left out of such a list fails silently. Without `origin`, sorting out a mod's tracking writes the file correctly and the badge still stays on the card. Without `keybinds`, an edited hotkey keeps showing the old key.

Everything inside the origin block counts too, which is why `ModOrigin` has `==`. `test/library_change_test.dart` fails when a field is added to `ModInfo` without an equality case.

### Two keys decide whether a rebuild is felt

**A key answers "is this the same thing?", never "has this thing changed?"** Changing state in a key turns every update into a teardown.

- **The character page is keyed on the character id.** With the mod count in the key, the fade that means "a different character now" would play on every import, delete or move.
- **A card is keyed on its folder id.** With `isActive` in the key, every toggle would throw away the card's state, the hover under the pointer included. `test/mod_card_identity_test.dart` pins that the state survives.

## 5. The card

- **A press selects the mod**, which opens the details panel. The switch turns it on and off, the star favourites it, and a right-click or ⋯ opens the menu (§5.1).
- **Switching and starring report only a failure** ([`notifications.md`](notifications.md) §1), since the switch and the star already show a success.
- **The line under the name** is the author and "file from <date>" once this session holds the mod's page (§12) and a file is on record, and "added <date>" otherwise. The card never fetches to find out.
- **A file on record is one confirmed, or one worked out and accepted in the tracking screen** (`namesFile`). Every surface names the two alike: the user agreed to the second one, and that it was guessed doesn't matter to them. A mod with only a date on record names no file.
- **The card works from the keyboard and a screen reader**: Tab reaches it, Enter or Space selects it, and a badge that can be pressed is a button of its own.
- **The drop tile at the end of the grid** is left out of a filtered grid, where it would look like a result, unless the character has no mods at all.

### 5.1 The context menu

One menu, opened from a card or a table row (`dialogs/mod_context_menu.dart`).

Some entries show only when they can work:

- **Check for updates** needs a GameBanana page on record.
- **Reinstall this file…** needs a file on record (`canReinstall`).
- **Make this a patch for…** needs a folder that records at most one download (`canMakePatch`, [`applying-updates.md`](applying-updates.md#making-an-installed-mod-a-patch)).
- **Remove patch** has one entry per patch the app can take out.

Space, F, E and Del act on the mod while the menu is open, whichever row is highlighted, and only then: on a focused card or row, Enter and Space select it. The menu has to take focus when it opens, since Material's menus don't and a key pressed straight away would do nothing.

An entry's action runs once the menu has closed, so a dialog it opens is never over the menu.

## 6. The status badge

**One badge, one state, never a stack** (`ModStatusSlot`). `modSlotStatus()` weighs the tracking state against the last check's verdict, so what wins is decided in one place.

| State | Badge | Colour | Press |
|---|---|---|---|
| an update, confirmed | Newer file | amber | the update dialog |
| an update, resting on a guess | Maybe newer | amber | the update dialog |
| page known, file not (`versionUnknown`) | Which file? | blue | the tracking dialog |
| a patch whose base mod nobody named (`secondIdentityUnknown`) | Base unknown | blue | the tracking dialog |
| a date on record and no file (`versionGuessed`, `assumed_latest`) | Dated only | grey | the tracking dialog |
| no page known (`untracked`) | Not tracked | grey | the tracking dialog |
| marked by the user as their own (`tracking: "off"`) | Local | grey | nothing |
| a file worked out and accepted (`versionGuessed`, `inferred`) | none | | |
| known exactly (`none`) | none | | |

**Amber is an update, blue asks for something, grey states a fact.** Most of an older library is grey. A loud mark on every card would teach the user to stop seeing the badge, the blue ones included.

- **The two update badges follow the outcome, never `isGuess`.** A mod known exactly, whose author published a newer file under another label, is `possiblyOutdated` with `isGuess` false. Read off `isGuess`, the card would say "Newer file" while the update dialog says "possibly outdated".
- **Local is not Not tracked.** Local is the user's own answer to "where is this from". `tracking: "off"` is tested before everything else, so a Local mod never shows an update or asks for anything.
- **`versionGuessed` covers two answers, and only one has a badge.** Mark as current records a date and no file, which is Dated only. A worked-out file is named like a confirmed one (§5) and can be reinstalled like one. Only the update check still tells them apart: an update found against a worked-out file is a "Maybe newer" unless the archive's checksum matched ([`update-checks.md`](update-checks.md) §3).
- **Base unknown is a state of its own**, since "Which file?" would be false: the app knows exactly which file such a patch is, and the unknown is the other mod in the folder.

**The needs-attention set is Which file?, Base unknown and Not tracked** (`modInfoNeedsAttention`). One rule feeds the character view's Needs attention filter (§7), the table's Can't be checked filter (§16) and the Updates page's section (§17). Each of the three can be settled by the user, so the count can reach zero; a filter that never can is noise.

Mark as current doesn't settle Base unknown, since a date for one layer leaves the other asking. Naming the base mod does (§14, [`origin-tracking.md`](origin-tracking.md) §6).

## 7. The row above the grid

**This row is about one character**: the filter chips, One at a time (§10) and the sort. What acts on the whole library is on the All mods table and the Updates page.

- **One filter is on at a time**, and the counts are for the character on screen, or for the tab of an agent with members (§18).
- **Needs attention shows only while a mod here needs it**, or while it is on.
- **The Updates chips show 0 only once the whole library was checked** (`updatesChipCount`), here, in the character list and on the All mods table. Before that they show a number only when there is an update to count: "0 updates" and "not checked" are different claims.
- **Both Updates filters switch themselves off when the whole library has no updates left.** Going by the character's own count, the filter would vanish whenever the user looked at someone without updates. The listener is in `LibraryActionsHost`, above the pages, since the last update is often dealt with on the All mods table.

## 8. Check results are session state

**A verdict is never saved to disk** (`modUpdateChecksProvider`). Restored later, it would claim something about a page nobody has looked at since. The records behind the verdicts (`modUpdateRecordsProvider`) are kept for the session too, so the tracking screen, the card and the panel can use them without a request.

**A check reports in one place.** With nothing to settle it raises a notification; otherwise it opens the tracking screen, which states the summary itself. A notification behind a dialog is read by nobody. The button stops showing the check as running before the dialog opens, so nothing seems to be going on behind it.

**Checks and the tracking screen run in `LibraryActionsHost`, above the page switcher.** A check of a large library takes seconds, and owned by a page it would lose its results as soon as the user looked elsewhere. While one runs (`libraryCheckRunningProvider`), every control that would start another is disabled.

## 9. Bulk "assume current" lists every mod it writes

This is **Mark N as current** in the All mods table's selection bar (§16) and **Mark all as current…** on the Updates page (§17). It takes each mod's file to be the one that was newest on its page on the day the mod was added. What it may write is [`origin-tracking.md`](origin-tracking.md) §6; the code is `services/bulk_assume_current.dart` and `dialogs/assume_current_dialog.dart`.

**The user must have seen every mod it rewrites.** So the confirmation lists each one with a box, all ticked, and only the mods left ticked are written.

- **In the table it covers only ticked rows that are shown**, as every bulk action there does (§16). The button is there while one of them asks Which file? and has a date added.
- **On the Updates page it covers every mod asking Which file?**, the set the card above the button counts.
- **Mods it will leave alone are listed too**, so "12 mods" is never read as all of them: the ones not linked to GameBanana, with no date added, or whose base mod or patch file is still to be named.
- **A caveat about mods copied in from another folder** shows only when a date about to be written is a stand-in for the real one.

## 10. One at a time, per character

The **One at a time** switch above a character's mods decides what turning one of them on does. On, it turns the character's other mods off. Off, any number stay on together.

For an agent with members, "the other mods" are only the ones that clash: a mod for one member clashes with that member's mods and with mods for the whole agent, so an Eldreda mod and a Lindverne mod stay on together ([`agent-members.md`](agent-members.md) §6).

**It belongs to the character, not to the app.** One outfit per agent is the usual case, but a category holds mods made to stack, such as a HUD mod beside a font mod. One switch for the whole app would have to be flipped on the way into every such group and back on the way out.

- **The default** for agents is Settings' **One active mod per character** (`one_at_a_time_default`, on until changed). For the two built-in categories it is always off.
- **Unassigned has no switch**: its mods can be for anyone, so there are no "others".
- **One at a time never turns an addon off, and turning an addon on doesn't use it.** Addons have a rule of their own ([`addons.md`](addons.md#5-the-clash)).
- **Stored in `config.json` as `one_at_a_time`**, a map from the character's or category's id to a bool, only for the ones the user has switched. It holds the user's explicit choice and not "differs from the default", so a default changed later leaves it meaning what it meant.
- **Flipping the switch changes nothing on disk.** It counts the next time a mod is turned on. Turning all but one off at once would mean the app picking which one to keep.
- **A choice that can't be saved is reported**, and the switch stays where it was.

### Asking first

**A press asks first when it would turn off a mod that covers other members than its own mod does** (`confirmMemberClash`, [`agent-members.md`](agent-members.md) §6.1): a mod for the whole agent over member mods, or a member's mod over one for the whole agent. A card whose switch would ask says so on hover (`asksFirstProvider`).

- Every press that turns a mod on asks this way, at its turn in the queue of presses (§16). So does moving a mod that is on to another member (§18). If the page is gone by then, the press does nothing.
- Turn on after installing runs in the background and can't ask, so it leaves such a mod off, with a note that has Turn on ([`marketplace.md`](marketplace.md) §5).
- Bulk Enable leaves it off with a warning (§16): a popup in the middle of many mods is worse than a list of what was left off.

### Turning a mod on

Every enable from the library takes one path, `ApiService.enableMod`:

1. A dry run (`checkActivation`), so a refused enable is raised before anything changes.
2. The character's other active mods that clash are turned off (`modsToSwitchOff`, `modsClash`).
3. The mod is turned on.

A failure in step 2 stops the enable, since going on would leave two mods on under a switch that says one. A failure anywhere is reported, and the page reads the disk again to show what is really on. A mod on a network folder that Windows can't link without Developer Mode is reported with that reason ([`app-architecture.md`](app-architecture.md)).

**Step 2 also turns off a mod whose folder is being written.** Turning off is only the link and the shader files, and waiting would hold up the mod the user did press. The write then leaves that mod off when it ends ([`applying-updates.md`](applying-updates.md) §1). Its link may already be gone, which is no failure.

**A limit: two mods with different shader files at the same path can't be swapped by turning the second on.** The dry run sees the path held by the first and refuses, naming it. Turning the first off by hand and then the second on works. Lifting the limit means having the dry run treat files held only by mods about to go off as free ([`shader-fixes.md`](shader-fixes.md)).

### When a mod counts as on

**A mod is on when the link named after it in ZZMI's mods folder points at its own folder in the library** (`isModActive`): by path, or at the same real folder when the library path itself goes through a link. Any other link of that name reads as off, since the game isn't loading this copy.

- **Turning it on replaces such a link without asking.** The new link is made under a temporary name first, so a turn-on that fails leaves the old link as it was. That name starts with `DISABLED`, so ZZMI never loads it if the replace stops partway. Linux renames it over the old link. Windows can't, so it moves the old one aside and puts it back if the swap fails ([`configuration.md`](configuration.md#changing-the-mod-library)).
- **Turning it off or deleting it removes only its own link**, never another one of that name.

### Renaming a mod that is on

The folder is renamed first and the link moved after.

- **A dead link of the new name is replaced.** A live link or a folder of that name refuses the rename, so two mods never share a name in ZZMI's mods folder. If the dead link's copy had shader files placed, they are taken out once the new link is made ([`shader-fixes.md`](shader-fixes.md) §6).
- **A mod whose folder is being written can't be renamed**, and Edit info says why.
- **A folder that can't be renamed**, such as one with a file open in the game, leaves the mod and its link as they were.
- **A link that can't be made under the new name renames the folder back**, so the mod keeps its old name and stays on.
- **When the folder can't be renamed back either**, the mod keeps its new name and is off, with its shader files taken out, and the error says so.

## 11. Notes

A **Note** is free text the user writes about a mod for themselves. It is in the details panel and on the Note tab of a mod's page (§15).

**It is stored in `config.json` as `mod_notes`, by mod folder name, never in the sidecar.** The sidecar travels with the folder when it is zipped or shared ([`metadata-schema.md`](metadata-schema.md) §1), so a note there would arrive in someone else's library, and restoring a snapshot would bring back an old note.

- Renaming the mod in the app moves the note, and deleting the mod removes it.
- A folder renamed outside the app leaves its note under the old name, where it comes back if the name does.
- The note saves itself when typing pauses, when the user clicks elsewhere, and when its field closes or changes mod. Text that is empty once trimmed removes the entry.
- It is published to `modNotesProvider` before it is written, so a field rebuilt meanwhile shows what was typed.
- Only a failed save is reported ([`notifications.md`](notifications.md) §1), including one made as the panel closed.

## 12. The details panel

`components/mod_details_panel.dart`. It sits beside the grid so a mod can be compared with the others. The parts it shares with a mod's page are in `components/mod_detail_parts.dart`.

**It never fetches.** Mods are selected in passing all the time, and that shouldn't cost a request. So the author, the file's name and its upload date show only once this session holds the mod's page (`knownModPagesProvider`): after an update check, an install, a dialog or the mod's page fetched it. The file's facts also need a file on record (§5).

- **The mod's name is 17px where the canvas draws 18px**: the type scale has no 18px, and one line isn't worth a new size.
- **Uploaded says "nothing newer" or "a newer file is out" for the base mod only.** A patch's verdict is never put on the base mod's file.
- **Check for updates can be pressed only for a mod that can be checked**, so not for a Local mod or one with no page. For those, Tracking's link is the way in.
- **An update is ignored in the update dialog or on the Updates page (§17)**, which both show the file you have beside the newer one, so the finding is read before it is waved away ([`update-checks.md`](update-checks.md) §6).
- **The author** is the one stored with the mod, else the submitter of the page the session holds. Every surface follows this rule.
- **The big view is one for the whole app** (`components/picture_view.dart`). The panel, a mod's page and Browse open it on the picture they show, and keep the one it ends on. Every set of arrows goes from the last picture on to the first. A press on the picture doesn't close it, since zooming and panning would close it by accident, and each whole side is its button, so a near miss doesn't either.
- **The path copies itself in full when pressed**, and says so, since the clipboard can't be seen.

**Made of N mods** lists a folder that holds more than one download, base first and patches on top ([`origin-tracking.md`](origin-tracking.md) §10). A row's name is the page's when it is in hand, else the one saved with the layer (`ModDownload.name`), else the id. It is never the folder name for a layer with an id: a patch installed as its own folder is named after the patch's archive.

### In-game keys

**Keys come from the `.ini` files ZZMI loads.** ZZMI's `d3dx.ini` sets `exclude_recursive = DISABLED*`, so a file or folder whose name starts with `DISABLED`, in any letter case, adds no keys. Neither does `desktop.ini` or anything in `.zenith/`. Edit info writes into the file a key was read from, so it never edits a file the game ignores ([`key-editing.md`](key-editing.md)).

- Files are read in order of their path in the mod folder.
- `no_` tokens name a modifier that must *not* be held, so they are left out of what is shown.
- A key has the user's own label where there is one (`mod_keys`, [`key-editing.md`](key-editing.md) §2), and its section's name otherwise.

**The keys follow the files, whatever changed them.** They are kept with a stamp of those files: each one's path, size, modification time and status-change time. Every scan takes the stamp again and parses the files only when it differs.

- **Stamps are compared for equality, never for which is newer**: a Restore or an unpacked archive puts back old times.
- **A file modified within 2 seconds of the read is parsed again on the next scan.** FAT and exFAT keep times to 2 seconds, so an edit of the same size, such as `VK_1` to `VK_2`, could leave the stamp as it was.
- **Keys parsed while a file changed under them are not kept**, nor are keys the app dropped while they were being read.
- **The app's own writes of a folder also drop its keys outright**, whether or not they succeeded: an update, a Reinstall, a patch installed or taken out, a Restore, and a reorder that moved files. This isn't redundant with the stamp, which could miss them: a Restore puts back old times, and NTFS can give a new file the times of the one it replaced.
- **A folder that can't be read keeps the keys it had**, as on an unmounted drive. Keys are kept per library folder, so a mod of the same name in another library shows its own.

**The library is scanned again when the window regains focus**, so keys edited in another program show on return.

## 13. Dialogs

**New dialogs are drawn on one card**, `components/zenith_dialog.dart`: `ZenithDialog.sectioned` for a form or a list, `ZenithDialog.compact` for a question.

- A body too tall for the window scrolls inside the card, and the header and footer stay.
- `busy` holds the close button, Escape and a click outside while work runs that closing would not stop.
- Enter presses the primary action only from a single-line text field, never from a field of several lines or a button.

Some older ones are still a plain `AlertDialog`, such as a restore's confirmation, Take out and the archive password. So is the bulk resolution dialog, which is shaped by `components/dialog_section.dart`. Its `DialogNotice(emphasis: true)` is the one "read this" state: use it **at most once per view**, or it stops being emphasis.

### Edit info

`dialogs/edit_mod/` is the one window for a mod's name, pictures, author, character, description, tags and in-game keys. **Nothing is written until Save**, and the whole save holds the mod's folder as an update does.

- **The rename runs last**, after every other edit is written. So a rename that fails leaves those edits saved and the folder where it was, and says why. The name is checked as it is typed, against what a folder can't be called and the names other mods have in any letter case.
- **Dragging sorts the pictures, and the first is the cover.** The order is the one the details panel and the mod's page show. A click only shows a picture large, so looking at one never changes the order.
- **A drag can be taken back.** Escape or a drop away from the pictures leaves the order as it was, and that Escape doesn't close the window.
- **The pictures are one stop for Tab.** The arrows go from picture to picture, Ctrl with an arrow moves the one shown, and Delete takes it out.
- **A picture taken out is deleted only when it is a copy the app made** in `.zenith/images/`. A `Preview.png` the mod shipped only leaves the gallery.
- **Author stores only a changed value**, so saving copies nothing from a page. Emptied, it is removed from the sidecar.
- **Use GameBanana text** puts the page's description back, for a tracked mod with a base mod page. The page's text is converted the way an install converts it, so an untouched description compares equal and isn't marked Edited. When the page can't be fetched, the button and the mark stay away and nothing is raised.
- **In-game keys** are [`key-editing.md`](key-editing.md).
- **A file dropped on the pictures is taken by Edit info alone.** Every enabled drop target receives every drop, so the Library page's own is off while a dialog or menu is over it. The exception is while an import runs: the dialog is then most likely its question, and a drop waits its turn ([`importing-mods.md`](importing-mods.md) §1).

**Changes** picks the member, for an agent with members (§18). It starts on what the mod records, and picking another character goes back to the whole agent.

- For a tracked mod, a pick that differs from the page's category is marked Edited, with a button that puts the page's back. While GameBanana's category tree can't be read, neither shows.
- **A Save that moves a mod inside its agent runs as a move does** (§18): in the switch presses' turn, after a running bulk action, planned on the library as it is then.
- For a mod that is on, the popup asks first when the move would turn off a mod that covers another member (§10). It asks before anything is written, and Cancel returns to the dialog with nothing saved. A mod that won't turn off does the same. The library takes in the move before the turn ends, so a press waiting behind the Save plans on where the mod now is.
- For a mod that is off, or a move to another agent, nothing is asked and nothing is switched.

### Import, update and patch dialogs

- **The import review** opens for every drop, paste or pick with Add mod, before anything is copied ([`importing-mods.md`](importing-mods.md)). The Importing card stays up while the import writes.
- **The update dialog** (`dialogs/mod_update_dialog.dart`) opens from every single Update button, Browse's included. Update puts one job in the download queue and closes the dialog: a run of one ([`update-runs.md`](update-runs.md) §9). A layer already in the run adds nothing, and a Note says so.
  - It says what happens to the folder, and a patch layer's Update says something else: it empties nothing, and the mod under it stays as it is.
  - The app's own pick starts selected. With no pick to start from, Update waits for one ([`update-checks.md`](update-checks.md) §6).
  - For a mod whose archive also installed other mods, it says that updating them together from the Updates page downloads the file once, since this Update writes only this mod.
  - **Open on GameBanana opens the page of the layer the update is for**, so each layer of a mixed folder has its own. It is still offered after an Ignore.
- **Reinstall asks first** (`dialogs/reinstall_dialog.dart`), naming the file it will write again. Pressing it is the consent and queues one job ([`applying-updates.md`](applying-updates.md) §6).
- **Make this a patch for…** (`dialogs/make_patch_modal.dart`) starts with nothing picked, and its button waits until a pick is complete and passed its check. What each answer writes is [`applying-updates.md`](applying-updates.md#making-an-installed-mod-a-patch).
- **A restore's confirmation says it removes what was added to the folder since**, the user's own files included (`restoreSnapshotFlow`, §15).

## 14. The tracking dialog

Update tracking… (`dialogs/resolve_origin_dialog.dart`, its parts in `resolve_origin_view.dart`, board `TrackingModal`). What each step asks and may write is [`origin-tracking.md` §5](origin-tracking.md#the-steps), and the order of the patches is [§10 there](origin-tracking.md#the-order-of-the-patches). These rules are the dialog's own:

- **It states what is on record before offering to change it.** The recorded file is preselected, and a recorded date opens as its card. Every selected row says what put it there, so "on record" and "our best guess" can't be confused.
- **"I don't know which file" is disabled when no date can be worked out**, with the reason as its tooltip.
- **The content filter turns `hide` into `blur`, never into leaving a mod out.** Dropping a flagged mod from a search for a mod the user already owns would make it impossible to track, with no hint why.
- **Both lists have a fixed height and scroll inside themselves**, so what is under them stays in reach. One captured page has six current files beside eight archived ones.
- **The search box and the file list are shared widgets** (`components/resolve/`), since a second screen asks the same questions about the other download in a folder. Two copies is how "on record" would come to mean two things.
- **Naming another download is a step on top of the dialog, not a section in it** (`dialogs/companion_resolve_dialog.dart`). Inline, a second search and file list would push the last answers out of reach. What it may write is [`origin-tracking.md` §10](origin-tracking.md#10-a-folder-that-holds-two-downloads).
- **A patch has a × only when the app has no list of its files**, which takes it off the record and moves nothing. For the others, a note says where the patch can be taken out, if anywhere.
- **While a patch row is dragged, the pointer only picks the place**: the row is drawn where it would land and the list keeps its height, so nothing under it moves.

**Whether there is something to save is asked of the write path** (`_hasSomethingToSave`, `OriginResolution.pickFile`), never worked out again in the dialog:

- Picking a worked-out file again looks like nothing changed, but it is the confirmation that file waits for.
- A difference in `file_name` or `file_uploaded_at` alone doesn't count: they are copies for display, and the user would see no change.
- Nor does a `version` or `version_label` the page has since lost: picking the recorded file again keeps them ([`origin-tracking.md`](origin-tracking.md#what-it-is-allowed-to-write)).

**Tests go through `ResolveOriginGateway`.** Other dialogs call `ApiService` directly, but it builds a `ConfigService` that writes the developer's **real** `config.json`, so a test that only mounted this dialog would overwrite their library paths and favourites.

## 15. A mod's page

One mod with more room than the panel has (`mod_page/mod_page.dart`, `mod_page_history.dart`): Overview, In-game keys, History and Note. It opens from the details panel, a row of the All mods table or a name on the Updates page.

**It shows in place of the view it opened from, as state and not as a route** (`openModPageProvider`). The view stays mounted under it, so going back finds the grid scrolled where it was, or the table as it was left.

- The hidden view takes no drop and no Ctrl+V: an import there would land where the user can't see it.
- Leaving the Library and coming back shows the same mod. Back, the breadcrumb, Escape, or a Library row pressed while the Library is showing closes the page. Going back and forward with the keyboard and the mouse is in [`navigation.md`](navigation.md).
- The page keeps the key it opened with (`ModPageRequest.pageKey`), so a rename doesn't send it back to its first tab or fetch again. A mod deleted or gone from a scan closes it.

**Opening it fetches**, unlike the panel: opening this page is asking to look at the mod. It fetches the page of each download in the folder and the base mod's update posts, once, and the panel and the card can use them after.

- A Local mod, or one with no page, fetches nothing. A page that fails to load leaves its facts out, with only a log line.
- Changing the tracking while the page is open fetches again, and an answer that lands after such a change is dropped.

**The panel's note field stays alive under the page**, so each field takes the note the other saved, except while it is being typed in. Otherwise the panel would save its old text over the new note.

**It departs from the canvas in four places:**

- "Leaves her on the default look" assumes a pronoun, so the app says "leaves the default look". For an agent with members it names who wears the mod.
- "Manager data holds your note, the source link and version history" isn't true: the note is in `config.json` (§11), the link is built from the mod id, and snapshots are in `<appData>/backups`.
- "An update keeps the file it replaces" isn't either: a snapshot is of the whole folder.
- "Ignored on <date> · these files won't be offered again" is wrong twice: the sidecar stores the upload date the ignore covers up to, and the files are offered again.

### History

- **Installed files** lists the file in use, then each snapshot, newest first (`modSnapshotsProvider`). A snapshot is named by the file its own copy of the sidecar recorded, when its page is in hand, and otherwise by when and why it was saved. The 5 GB budget can remove one inside the count the user set, so the line above promises nothing beyond the setting ([`applying-updates.md`](applying-updates.md) §5).
- **Patches on top** lists the patches in order. Take out shows for every patch `removablePatches` lists, wherever it sits and whether or not it has a page. One with no list of its files says why it can't be taken out ([`origin-tracking.md`](origin-tracking.md) §10).
- **Ignored update** has one row per download with an ignored update. **Stop ignoring** takes it back (`stopIgnoringUpdate`) and folds the session's verdict again, since a rescan alone would leave the badge quiet until the next check. It acts on that row's own layer: a patch can share its base's page ([`origin-tracking.md`](origin-tracking.md#two-layers-of-one-page)).
- **Ignore itself is only in the update dialog and on the Updates page (§17)**, never on a card or a badge, for the reason in §12. Taking it back is offered here too, since that only brings the badge back.

**One write at a time.** `whileWritingMod` marks a mod as being written, in `modWritesInProgressProvider`. An update, a Reinstall, a restore, a patch installed, taken out or reordered, a save in Edit info, a move to another character and Stop ignoring all go through it. The page names a check saves (`ModDownload.name`) don't: they only leave out a mod being written. History's buttons are held until it ends, since a second write would snapshot the folder half done. The flows read the app's container and not the page's `ref`, so leaving the Library mid-write still reports the result.

**A restore and a patch taken out both offer Undo on their result**, the warning of a partial removal included, since both saved a snapshot first. Undo writes that snapshot back through the same restore.

- Undo waits for a write already running in the folder. Skipping would lose the button along with the warning.
- When the snapshot is gone, or the folder was renamed or deleted, it says so and writes nothing under the old name.
- A Take out that fails still reads the library and the snapshots again, since one that stopped partway may have moved files.

**An update run's Undo uses these same two writes**, without their questions ([`update-runs.md`](update-runs.md) §8). They are in `services/mod_rollback.dart`, which takes no `BuildContext`.

## 16. The All mods table

**Every mod in the library in one table, except the addons**, for the questions about the whole library: what is on, what has an update, what can't be checked, what to clear out.

`all_mods/all_mods_view.dart` is the view. `all_mods_rows.dart` decides which rows there are and in what order, with no widgets, so it can be tested alone. `all_mods_bulk.dart` holds the bulk actions. The filter, search, sort, grouping and ticks are providers, since the page is disposed on every switch.

### The sidebar's rows

- **All mods** counts the mods in the library without the addons, with no number until the first scan returns.
- **Updates** opens the Updates page (§17) and counts the mods the last check flagged, with no number at zero.
- **Addons** counts the addons that are on, also one that is off only while it is updated. It has no number until the first scan returns, or while `addons.json` can't be read.

### The header

- **Characters are the agents with a mod.** The categories and Unassigned aren't counted.
- **The size comes from one walk of the library** (`librarySizesProvider`, [`disk-usage.md`](disk-usage.md) §4), since measuring per mod (§3) would take an isolate for each. The library is walked again when a mod is added, removed or its origin changes, and not for a toggle or a favourite.
- **"Updates checked <ago>" needs a check of the whole library that finished this session** (`libraryCheckedAtProvider`). A check of the ticked mods, or one that stopped, doesn't set it: that would say the library was checked when part of it was.
- **Update N counts the mods with a newer file to install that aren't in a run yet** (`modsToUpdateProvider`). That can be fewer than the sidebar's count, since a verdict with no file to name has nothing to install. It can be pressed during a check and during a run, where it adds the mods not in it yet ([`applying-updates.md`](applying-updates.md) §7, [`update-runs.md`](update-runs.md)).

### Search, filters and grouping

- **The search matches the name and the character or type**, a member's name included. The author isn't searched: it is known only once the session holds the page, and nobody looks a mod up that way.
- **Chip counts are over the whole table**, before the search. A Folder missing row isn't a mod, so it is counted on its own chip only. Folder missing and Can't be checked are hidden at zero unless they are on.
- **Can't be checked is the needs-attention set** (§6).
- **The table can be narrowed to one tag**, from the command palette or a tag pressed on a mod ([`command-palette.md`](command-palette.md) §8). It works together with the search, the chips and the grouping, and the chips' counts stay the whole table's. Anything that opens the table on a filter clears it (`openAllModsFiltered`).
- **The Updates filter stays on when the last update is ignored**, unlike the character view's (§7). The table then says nothing matches and offers to clear the filters.
- **Groups follow the character list's order** (`libraryGroupIds`). Sorting on the Status column does what grouping by status would.
- **A folded group's rows count as not shown**: select-all, a Shift range and the bulk actions leave them alone. Folds last for the session (`allModsCollapsedProvider`).

### The columns

**The Updates column gives the check's verdict wherever the app could check the mod, and what the tracking asks for where it couldn't** (`updatesCellOf`). It isn't the card's badge (§6), which shows an update over every state but Local.

| The mod | The cell | Press |
|---|---|---|
| marked as the user's own (`tracking: "off"`) | Local | nothing |
| no page known (`untracked`) | Not tracked | the tracking dialog |
| page known, file not (`versionUnknown`) | Which file? | the tracking dialog |
| a patch whose base nobody named (`secondIdentityUnknown`) | Base unknown, or the live update of the patch's own page | the tracking dialog, or the update dialog |
| a known file, a worked-out one or a date only, not checked this session | "—" | nothing |
| … with an update | Newer file or Maybe newer | the update dialog |
| … with nothing newer, or an ignored update | Up to date | nothing |
| … whose page is private, trashed, or withheld by more than a softhold | Not on GameBanana, saying why on hover | nothing |
| … whose check had nothing to judge by (`indeterminate`) | Couldn't check, saying why on hover | nothing |

- **Which file? always asks**, even beside an update: the check can't judge a file nobody named. Base unknown gives way to a live update, since the patch's page is one the app could check.
- **Up to date is never shown without a verdict.** A mod not checked this session, or renamed since ([`update-checks.md`](update-checks.md) §6), reads "—". So does one whose verdict is about tracking it no longer has.
- **An ignored update reads Up to date.** It was ignored because it isn't the user's file, a different variant for example, so the mod is as up to date as it gets. The History tab still lists it (§15).
- **A mod marked as current reads Up to date**, with a tooltip saying it was checked by the day it was added.
- **For a folder of two downloads the verdict is the folder's** ([`update-checks.md`](update-checks.md) §2). A layer that couldn't be checked makes the cell Couldn't check. A patch from a local folder has no page to ask, so it is left out.

**Sorting:** a press on a heading sorts, a second reverses, a third goes back to the default, newest added first (`AllModsSort`).

- Updates sorts by need: Newer file, Maybe newer, Which file?, Base unknown, Not tracked, Not on GameBanana, Couldn't check, Up to date, Local.
- A row with no value goes last whichever way the column runs. Ties fall back to the name, so the order never shuffles between rebuilds.

**In a narrow window columns drop** in the order Added, Size, Updates, Character / type, once the Mod column would be narrower than 200px.

### The rows

- **A row pressed opens the mod's page** (§15), since the table has no panel. A right-click or ⋯ opens the same menu as the card's (§5.1).
- **Shift-click ticks or clears every row from the last box pressed.** The heading's box covers the rows shown.
- **Only the rows on screen are built**, so a large library costs no more than a screenful.

### Folder missing rows

**A Folder missing row is a link in ZZMI's mods folder whose target is missing and whose name is no mod in the library** (`deadModLinksProvider`, `PlatformService.listDeadModLinks`), for example a mod on an unplugged drive. The links are read again after every scan, even one that finds the library unchanged, since plugging a drive in changes only the links.

- **The app never removes a dead link by itself or offers to** ([`disk-usage.md`](disk-usage.md) §8). It works again when the drive is back, and removing it would lose the fact that the mod was on. So the row can't be ticked or pressed: the fix is to bring the folder back.
- **The link changes in three cases**: the user turns on a mod of that name, renames a mod that is on to that name (§10), or changes to a library that has that mod ([`configuration.md`](configuration.md#changing-the-mod-library)).
- **A dead link named like a library mod has no row of its own.** That mod's row already reads as off (§10).
- **The path shown is the target made absolute** (`PlatformService.readModLinkTarget`), the same form the on check compares.
- **On Windows junctions and directory symlinks both count as links.** Not yet run on Windows.

### The selection bar

**Every bulk action acts only on the ticked rows the table shows.** A mod ticked and then filtered out stays ticked, but no action touches it until it is shown again. Changing a filter between ticking and pressing is how a user would otherwise delete or rewrite mods they can't see. A tick follows its mod through a rename and goes with it on a delete.

The bar shows labels or icons depending on the window and on how many mods are shown, not on what is ticked, so it doesn't change shape while ticking.

- **Turn on** turns each mod on as its switch would (§10), with two exceptions, each with a warning of its own:
  - **Two or more ticked mods that clash under One at a time are all left off.** Turning them on in turn would leave whichever came last, which is the app choosing.
  - **A mod whose switch would ask first is left off** ([`agent-members.md`](agent-members.md) §6.2). This is checked again at each mod's turn.
- **Check for updates** checks only the ticked mods (`LibraryActions.checkMods`). It never opens the tracking screen, and its pages go to `fetchedModPagesProvider` and not to the check's records (§8): a record there means the whole library was checked.
- **Mark N as current** is §9. **Add to loadout** is [`loadouts.md`](loadouts.md) §6.
- **Delete** asks first, and can take the mods' snapshots too, which is ticked by default. Each mod goes to the system trash as a single delete does ([`deleting-mods.md`](deleting-mods.md)). A mod the trash can't take stays and is named; Delete for good isn't offered in bulk.

**Turn on, Turn off and Delete report only what didn't happen**, since the table shows the rest ([`notifications.md`](notifications.md) §1). The others report their outcome. Enable, Disable, Delete and Mark N as current show a Working card while they run.

**A page already held is replaced by a fetched one unless the fetched one is older**, by its newest file or last update. This holds for every page the app fetches: most read through the response cache, which the whole-library check skips, so a page fetched later can still be the older one.

### Presses, bulk actions and writes at the same time

**A bulk action skips a ticked mod whose folder is being written** (`modWritesInProgressProvider`, §15), and one warning names the skipped mods, which stay ticked. Waiting would hold the whole action for someone else's write, and acting would race it. This goes for Enable, Disable, Delete and Mark N as current; Check for updates and Add to loadout write nothing that conflicts.

- Only the ticked mod itself counts. An Enable that turns off *another* mod being written goes ahead (§10), unless that would ask first.
- Page names a check saves (`ModDownload.name`) leave out a mod being written, silently: the next fetch saves them.

**One bulk action runs at a time** (`allModsBulkRunningProvider`). The flag outlives the page, so leaving and coming back doesn't free the buttons.

**A switch and a bulk Enable never run together**, since under One at a time the two could leave two mods on. Switches are disabled while a bulk action runs, and the bulk actions, the Loadouts page's Apply and its saves are disabled until a press lands (`libraryTogglesProvider`, `watchBulkActionBlocked`).

**Switch presses run one at a time, in the order made**, each on the library as the press before it left it.

- **A switch is never disabled by a press**, its own or another's: a disabled switch drops keyboard focus, so the next Space would reach the card.
- A press asks for the opposite of what its switch showed, so pressing the same switch twice quickly does nothing more. No press is dropped, not even during an import.
- **A press on a mod being written waits for that write**, then runs. Turning the mod on or off in the middle would race the write, or link a half-written folder.
- **The wait is outside the queue**, so presses on other mods go ahead. Keeping the order would hold every other switch for the length of the write. Under One at a time, a later press on another mod can then land first, and the mod whose write ended stays on.
- **A write that starts while a press is asking first (§10) sends the press back**: it waits for the write, then asks again on the library as it is then (`askMemberClash`).

### Sort these out on Updates

While Can't be checked is on, a link under the table opens the Updates page (§17), where those mods can be settled.

### Drop and paste

A drop or paste on the table works each mod's character out from its name (§3).

## 17. The Updates page

**It answers three questions**: how much of the library the app can check for updates, which mods have a newer file, and what it takes to check the rest.

`updates/updates_page.dart` is the page. `updates_coverage.dart` sorts the library into its states and newer files, with no widgets, so it can be tested alone. The header has the table's Check all for updates and Update N (§16).

### Coverage

The line says "N of your M mods checked for updates". The bar under it is always full, and each group of mods takes its share of it (`coverageSpans`), so a library that is all checked is one solid bar. The mods not checked yet are its grey part.

- **Checked means checked this session** (`answeredByCheck`): the session holds an answer from the mod's page, which is an update, up to date, or the page being gone. Like the verdicts (§8) this is never saved, so a restart starts again.
- **Checked is a known file**: downloaded by the app, named by the user, or worked out and accepted. The last isn't shown apart, since it changes nothing the user does.
- **Dated only counts as checked** once a check has compared the mod by the day it was added. One just marked as current isn't checked until the next check.
- **A folder counts as checked only when every layer in it can be** (`modOriginStatus`). A known base under a patch whose file isn't known is Which file?.
- **A page the check can't compare leaves the mod not checked**, unless another of its pages has an update.
- **An update from the list keeps its mod checked** (`verdictAfterTaking`). It goes back to not checked only when the next check's answer can't be told: a patch went in or came out, or another layer has an update of its own.
- **Which file?, Base unknown and Not tracked show without a check**, since they come from the mod's tracking.
- **Local mods aren't in M**, since they would keep the line short of all of them for good. The legend counts them separately, so M can be read against the All mods count.
- **The bar turns from grey to checked as the check runs.** Pages are fetched 50 at a time, and each batch says which folders it has every page of (`libraryCheckProgressProvider`).

### Newer files

**Every mod the last check flagged** (`UpdateCheck.hasUpdate`), newest upload first: the same set as the sidebar's count.

- **An empty list says that nothing newer was found only once the whole library was checked** (`libraryCheckedAtProvider`). Before that it asks for a check, also when some mods were checked on their own.
- **You have** names the installed file, or says it was marked as current, or that it is no longer on its page ([`update-checks.md`](update-checks.md) §3).
- **Newer** names the file the update dialog would pick, or counts them when no single file is the successor. When the installed file was taken down and only files released with it are left, it says the page changed. An upload date shown is always a file's.
- **Ignore writes what the update dialog's Ignore writes** (`ignoreUpdate`): a dismissal on the layer whose page has the update, up to the newest file the check reported, so anything uploaded later shows up again ([`update-checks.md`](update-checks.md) §4).
- **Both buttons are disabled while the folder is being written**, and stay on during a check, whose results leave a folder written meanwhile as it is ([`update-checks.md`](update-checks.md) §5).

### A mod in an update run

**The status takes the place of Ignore and Update**, read from the mod's job (`updateJobOfModProvider`), never from a copy. What each step means is [`update-runs.md`](update-runs.md) §2, §5 and §10. A reinstall's row uses a reinstall's words.

| Status | Link beside it |
|---|---|
| Waiting to update, Downloading, Checking what is in the file, Installing | none |
| Waiting, behind the mod that stopped the run | none; Continue and Cancel all are in the Downloads panel ([`update-runs.md`](update-runs.md) §7) |
| Needs you | Answer |
| Updated, or Patch added | Undo while its rule allows it ([`update-runs.md`](update-runs.md) §8) |
| Undone, or Couldn't undo with why | none |
| Skipped, with why | Undo when the file went into another mod as a patch, by the same rule |
| Download failed, with why | Try again, where the Downloads panel offers it |
| Couldn't update, with why | Restore, if the write left the mod broken |

- **Ignore and Update come back** once the mod's part in the job has ended and it still has an update, as after a skip, a failure or an Undo.
- **Checking has no bar**, since unpacking doesn't report how far along it is.
- **A reason is never cut short**: it ends with what to do.
- **What the write did stands under the status, and only what is true**: the snapshot it saved, the hotkeys that changed, and the folders of the archive it didn't install.
- **The row shows the mod's own result**, not the job's. In a job of several mods where one failed, the others read Updated. A mod skipped at its own question reads Skipped at once, without waiting for the job.

**The rows outlive their verdicts.** A write removes the mod's update mark, so the row is drawn from the mark it removed (`UpdateReport.removedMarks`) and stays until **Clear finished**, which leaves Browse downloads alone. A failed job stays until it is removed in the Downloads panel.

A mod whose verdict goes away by something else during its job, such as an Ignore, leaves this list. How its job ended is read in the Downloads panel.

### Can't be checked

**The needs-attention set (§6), with the ways to settle it.** Hide folds the section for the session only: it is a to-do list, and seeing it again after a restart is the point.

- **Which file?** offers **Mark all as current…** (§9) and **Pick the files one by one**. The first is disabled when none of them can be marked: none has a date added, or each asks which file of a patch.
- **Not tracked and Base unknown** offer **Sort out tracking…**.
- **See them** opens the All mods table on Can't be checked, with every other filter cleared (`openAllModsFiltered`).

Pick the files one by one and Sort out tracking… open the tracking screen ([`origin-tracking.md`](origin-tracking.md) §7), and run the check first when the session has nothing to show. The screen also opens by itself after a whole-library check that turns up something to ask.

### Drop and paste

Ctrl+V imports as on the All mods table (§16). A drop on this page does nothing.

### Undoing a marking

**After Mark all as current…, a card offers Check them now and Undo.** `lastMarkingProvider` holds what was written, until nothing is left to undo, the next marking, or the app closing.

**Undo puts each mod's base back as it was, where it still holds what the marking wrote** (`undoAssumeCurrent`). A mod given a file since, or marked again, is left alone: the user has answered it another way.

- **A mod being written is skipped, and a failed write is reported.** Both stay in the marking, so Undo can be pressed again. A folder that is gone leaves the marking.
- **Undo works during a check**, whose results leave a folder Undo wrote as it is.
- **The verdict reached by date goes with the date.** In a mixed folder only the base's verdict goes, so a patch's own update stays. A base whose page was gone or couldn't be compared keeps its verdict, since no file would change it.
- **The base's verdict is the layer with the base role** (`UpdateCheck.baseLayer`), never the first in the list. A base with no page is left out of a check, and the first layer is then a patch.

## 18. An agent with members

An agent the game models as several characters, such as Sunbringer, has a row of tiles under its header (`MemberTabsBar`, board `Members`): Everything, the whole agent, then each member. What a member is and what clashes is [`agent-members.md`](agent-members.md); this section is the page.

- **Each tile says what it wears now** (`memberTilesProvider`), so "what does each of them look like in game" is answered without opening anything. A mod for the whole agent shows on every member's tile, and a member's own mod comes before it.
- **Pressing a tile shows only its mods** (`currentTabModsProvider`). The chips, their counts and the sort work inside it (§7).
- **A mod with a member the agent doesn't list** shows under the whole agent, as it clashes ([`agent-members.md`](agent-members.md) §4).
- **Everything shows a section per group**, and leaves out one the chip empties. A section's title says whose mods they are, so a card has no marker for its member.
- **The tiles stay in view as the grid scrolls**, so what each member wears, and the places to drop a mod, are always there.
- **The page opens on the tile used last for that agent** this session, and on Everything the first time (`memberTabsProvider`). It isn't saved: a tab is a way of looking, not a setting. Showing a mod from elsewhere, such as a notification, switches tab only when the open one doesn't have it (`showModInCharacters`).
- **Find mods opens Browse on the tab's or the section's group** ([`marketplace.md`](marketplace.md)). A group GameBanana has no category for opens on Everything.

### Moving a mod

**Drag its card onto a tile** (`moveMod`), or onto the agent's row in the character list (§2), which asks for whom. Everything takes no drop, since it is a way of looking and not a place. The board's "Esc cancels." is left out, since a card's drag has no cancel key.

- **Moving a mod that is off only changes its member.**
- **Moving a mod that is on turns it on where it lands** ([`agent-members.md`](agent-members.md) §6.2). With One at a time on, what clashes there goes off, and the popup asks first where a switch would (§10). Cancel leaves the mod where it was.
- **A move runs in the switch presses' turn** (§16), on the library as it is then. A write that starts on the mod while the popup is open sends the move back to wait and ask again. A move made during a bulk action waits for it to end, since that action plans on its own copy of the library.
- **A mod that can't be turned off, or a write that fails, fails the move**, and the library is read again.
- **A move that turned other mods off gives the F10 reminder**, with no Undo ([`notifications.md`](notifications.md) §1).
- **A move to another agent switches nothing off**, whichever member is picked.

### Adding a mod

**On an agent the user picked (§3), a drop or paste is added for the tab on screen.** On Everything, the member comes from the mod's name, and the review asks when the name gives none.

**On an agent the user didn't pick**, the mod's name decides the agent, and the tab counts only when the name finds this one. The review shows the answer and can change it ([`importing-mods.md`](importing-mods.md) §2).

**Files dropped on a tile are added for that tile**, whatever the tab, the name or whether the agent was picked: the tile is the user saying where. Files dropped on Everything count as dropped anywhere else on the page. The drop target reports only a point, so the tile is found by a hit test there (`memberTabAt`).
