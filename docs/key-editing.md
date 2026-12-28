# Editing a mod's in-game keys

The In-game keys in Edit info: where the rows come from, how a key is recorded, how a change gets into the mod's `.ini`, and how the author's own keys can be put back.

| To read about | Go to |
|---|---|
| The rows, and how a key is shown | [§1](#1-the-rows) |
| The names a user gives them | [§2](#2-labels) |
| Pressing a key to record it | [§3](#3-recording) |
| What happens to the file | [§4](#4-writing-a-change) |
| Putting the author's keys back, and removing a key | [§5](#5-the-authors-keys) |
| Why keys can't be added | [§6](#6-no-add-a-key) |
| What an update does | [§7](#7-an-update) |

Not here: the rest of Edit info ([`library-screen.md`](library-screen.md) §13), and which `.ini` files ZZMI loads ([`library-screen.md`](library-screen.md) §12).

---

## 1. The rows

**A row is a `[Key…]` section with a `key` value, in an `.ini` that ZZMI loads.** A file that isn't UTF-8 gives none. They are the same keys, in the same order, as in the details panel and on the mod's page, all from `IniParserService`. A file that ZZMI skips is never read here, so it is never written either.

**A section is known by its file, its name, and which one of that name it is** (`KeybindInfo.file` and `.occurrence`). So two files that both have a `[KeySwap]` give two rows, and an edit goes to the right one.

**A key is shown as keycaps** (`keyCaps`), the same in all three places and in the list of keys that an update changed:

- **A key shows what is printed on it**: `VK_PRIOR` is Page Up, `VK_OEM_1` is `;`, `VK_NUMPAD5` is Num 5. Only the shown name changes, and the `.ini` keeps its own spelling. Punctuation follows a US keyboard, as recording does.
- A key without such a name is shown as it is, without `VK_`.
- `no_` tokens such as `no_shift` are left out: they name what must *not* be held.
- **A controller button shows what is on the pad**: `XB_A` is A, `XB_LEFT_THUMB` is LS. `XB1_` to `XB4_` are the same for one controller. The names come from ZZMI's `d3dx.ini`, and one that isn't known is shown as it is. Controller buttons can't be recorded.

## 2. Labels

**A label is what the user calls the key**, and shows in all three places. Without one it is the section's name without `Key`: `KeyHair` is "Hair". The author picked that name for the file, not for people to read.

**Labels are in `config.json` (`mod_keys`), never in the sidecar**: `{ "<mod folder>": { "labels": { "<section, lower case>": "Coat on / off" } } }`. They are this user's own words, and the sidecar goes along when a mod is shared.

- **An empty label, or one that equals the default, isn't stored.**
- **A label stays through an update**, and shows for each section that is still there. One whose section is gone is kept, in case it comes back. Renaming the mod in the app moves the labels, and deleting it removes them. After a rename outside the app they stay under the old name.
- **Two sections with the same name in different files share a label.** That is rare, and with a label per file, all would be lost when an update moves a section to another file.

## 3. Recording

**The keys are a button and not a text field. Pressing it starts recording, and the next key is the new one.**

- **While it records, every key is recorded**, also Tab, Enter and Space. Escape cancels and doesn't close the dialog. A click somewhere else cancels too.
- **Ctrl, Alt, Shift and the Windows key are recorded with the key they are held for**, in that order: `ctrl alt VK_F1`. By themselves they record nothing. Mouse buttons can't be recorded.
- **The name is 3DMigoto's**, from `VKMappings` in its `vkeys.h`: a letter or digit is itself in lower case, and the rest is `VK_…`. `key_combo.dart` has the list. 3DMigoto takes more than one spelling, and the app always writes the same.
- **A key without a name of its own is looked up by its place on the keyboard.** With Shift held, a digit arrives as another character, and a Ukrainian layout gives Cyrillic letters. The game goes by the Latin letter in that place, whatever the layout.
- **A key that has no name at all is refused**, with a message in the field, and nothing changes.
- **`no_` tokens can't be recorded, so the old ones stay**, except one that is about a modifier in the new combination. `no_modifiers` goes when any is held.
- **The same combination in another spelling is no change** (`sameCombo`).

**The same button records the key of ReShade's menu** (`KeyComboButton`), in ReShade's settings. A combination with the Windows key is refused there, since ReShade can't have one ([`reshade.md`](reshade.md#6-the-menu-key)).

**Not verified in the game: the name `windows`.** No mod at hand uses it.

## 4. Writing a change

**Nothing is written until Save. Then `ini_key_editor.dart` changes the lines it must, and leaves every other byte as it was.**

- The file's byte-order mark and each line's own ending stay.
- On a `key = value ; comment` line only the value changes.
- **A file that isn't UTF-8 is refused**, since writing it back would damage it.
- **The new text goes to a temporary file, which then replaces the old one.** After a crash there is the old file or the new one, never half of one. A `.ini` that is a link becomes a normal file by this.
- **A path that leads out of the mod's folder is refused.** Links aren't looked through for that, so a file in a linked folder is written where the link goes.
- **No saved version is made**, since the marker of §5 is the way back.

**The parser and the editor read a file in the same way**, or a row could point at another section than the editor finds. That goes for the byte-order mark, for line endings (a `\r` alone isn't one), and for a section with two `key` lines, where both take the last one.

**The `.ini` files are saved first, and when one is refused, nothing else in the dialog is saved**, since the next try would do that twice. A file is refused when it isn't UTF-8, can't be written, or no longer has the section or its `key` line. Save names it and the dialog stays open, with every edit still there. The other `.ini` files are still written, and the next Save skips them.

**The save counts as writing the mod** (`whileWritingMod`), so an update or a restore can't run at the same time ([`library-screen.md`](library-screen.md) §15). When an `.ini` was written, also by a save that was then refused, the library is read again. After a save that worked, a note says to press F10, if the game runs and that reminder is on.

## 5. The author's keys

**The first time that a key is changed, the app writes the old one in the line above it:**

```ini
;zenith: key = VK_UP
key = VK_DOWN
```

That is the author's key, as far as the app can know. A change by hand before that looks the same ([`applying-updates.md`](applying-updates.md) §5). Later changes leave the marker alone, and setting the key back to it removes it. 3DMigoto skips comments.

**Why it is in the `.ini`, and not in the sidecar or a copy of the file:**

- **It goes where the file goes**: along with a rename, a zip, a snapshot, a restore.
- **It is gone when the file is replaced.** An update brings the author's keys back, and a record elsewhere would then be about a file that no longer exists.
- **A user who deletes the line by hand takes the claim away as well.** A stored value couldn't notice.

**Removing a key (the X) turns its whole section into comments**, each line with `;zenith: ` in front. The game no longer sees it, and what it switched stays at its default. Rejected: deleting the lines, since the author's section would be lost, and an empty `key`, since it isn't known what 3DMigoto does with one.

**Restore the author's keys** puts each key back to its marker, or to what it was when the dialog opened if it has none. Removed rows come back, also those from an earlier Save. Like any edit it is written at Save. A key that was changed only by hand has no marker, so it stays as it is. One with a marker goes back to it, also when it was last changed by hand. The button works only when it would change something.

**"was …"** on a row is the author's key, or the one from when the dialog opened if there is no marker.

## 6. No "Add a key"

**The board has a button for it, and the app doesn't, on purpose.** A key works because the rest of the mod's `.ini` uses the variable that it switches, and the app can't make that up. A section written by the app would do nothing, and a row that is only a note would claim something that isn't true.

## 7. An update

**An update replaces the mod's `.ini` files, so in those the author's keys are back and the markers are gone.** Edit info says so. The files of a recorded patch are put back as they were, with their key changes, and an update of only the patch leaves the mod's own `.ini` files alone ([`applying-updates.md`](applying-updates.md) §1). The finished update names the keys that moved ([`applying-updates.md`](applying-updates.md) §5). Labels stay (§2).
