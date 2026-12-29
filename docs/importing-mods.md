# Importing mods

What happens from the moment a folder or archive is dropped, pasted or picked with Add mod until its mod is in the library.

| To read about | Go to |
|---|---|
| Which question comes when | [§1](#1-the-order-of-the-flow) |
| The names and characters the user checks | [§2](#2-the-review) |
| A mod of the same name is there already | [§3](#3-a-mod-the-user-already-has), [§4](#4-keep-both) |
| Writing a drop into a mod the user has | [§5](#5-update-it) |
| Turning the new mods on | [§6](#6-turn-on-after-import) |
| What the user sees during and after | [§7](#7-the-importing-dialog-and-the-report) |

Not here: installing from Browse ([`marketplace.md`](marketplace.md) §5), updating from GameBanana ([`applying-updates.md`](applying-updates.md)), and where a patch goes ([`origin-tracking.md`](origin-tracking.md) §10).

---

## 1. The order of the flow

**A drop on the Library or on All mods, Ctrl+V and Add mod all go through the same steps:**

1. **Collect** the folders and the `.zip`, `.7z` and `.rar` archives. Anything else is ignored. The library's own folders are left out ([below](#the-librarys-own-folders)).
2. **Passwords.** A locked archive asks for its password before anything is unpacked. Without one, that archive is left out.
3. **Unpack** every archive to a temporary folder. A wrong password asks again. The Working card is gone before step 4.
4. **Already installed.** An archive that the library has already, by its md5, asks whether to install it again.
5. **Folders.** An item that holds several mods asks which of them to install ([below](#the-folders-question)).
6. **Review.** One row for each mod that will be made ([§2](#2-the-review)).
7. **Patch.** A folder that looks like a patch asks where it goes ([below](#the-patch-question)).
8. **Write**, with the Importing dialog up. First the new mods, then each Update it ([§5](#5-update-it)), then the patches that get a base of their own. The dialog then closes, and patches into mods the user has are written behind a Working card.
9. **Turn on** the new mods, when the switch is on ([§6](#6-turn-on-after-import)).
10. **Report** ([§7](#7-the-importing-dialog-and-the-report)).

**Nothing is written to the library before step 8.** Cancelling a question before that leaves it as it was.

**The import doesn't belong to the page it was dropped on.** `ImportHost` runs it above the pages, so it goes on when the user opens another page, and its questions open over whatever page is on screen. [`downloads.md`](downloads.md) §8 says why a page can't own it.

**One import runs at a time.** Another drop, paste or Add mod waits its turn, and a card says so. It starts when the one before it has ended and its last window is closed, also when that one failed or was cancelled.

- **It keeps the character, tile or tab it was made on**, whatever is on screen when it starts.
- **Files dropped while an import has a window open wait as well**, when a character or All mods is under that window. No other page takes files. Paste and Add mod can't be reached from there.

**An archive is deleted only once its mod is in.** When its patch or its Update it failed or couldn't be recorded, it stays for another try.

**Why this order:** the folders question decides how many rows the review has. The review decides each mod's final name, which the patch question then uses.

**A download from Browse has no review.** The user picked the mod's page and a file, which gives the character, and the archive gives the name.

### The library's own folders

**A folder that is the library's own can't be imported** (`isFromLibrary`). Update it would empty a mod's folder and then copy from that same, empty folder. The rest of the drop goes on, and one card names what was left out.

It is the library's own when, by its path or by where its links lead:

- it is the library, is in it, or holds it; or
- one of the entries directly in it is a link into the library. ZZMI's `Mods` folder is like that, with a link for each mod that is on.

A folder that can't be read isn't left out. The write then checks its sources itself ([§5](#5-update-it)).

### The folders question

**It is asked for each dropped item, and only when that item holds more than one mod:**

- an archive that unpacks to more than one mod folder. One with an `.ini` at its top is one mod, whatever folders are next to it; or
- a folder of variants: no `.ini` that ZZMI loads at its top, and two or more folders in it that each have one. Those folders are what the window offers. This goes for a dragged folder and for the only folder in an archive, dropped or downloaded. One mod split into parts, such as body and hair, looks the same, so it is asked about too.

Any other folder is one mod. Each answer is about its own item, so one drop can make one mod out of several folders and separate mods as well.

- **The user picks the folders, and whether they become separate mods or one.** For a folder of variants, One mod with all of them ticked installs the whole folder, with the files next to them.
- **Don't install** leaves that item out, and its archive stays. Closing the window ends the whole drop.
- **It also asks each new mod's name and character.** The name starts as the folder's, or as the archive's for One mod. The character starts as the page's for a download, and as the review's guess for a drop.
- **On a drop, the review starts with these answers.** A character that the window showed stays when the name is changed. Where it showed none, the review guesses from the new name.
- **On a download these answers are final**, since no review follows.
- **An empty name, a name that isn't allowed, and the same name twice are refused.** A download also refuses a typed name that the library has, and for a pack of variants the folder's own name too, since names such as White or SFW recur between packs. Any other folder whose own name is taken is left out by the install, which says so only when nothing else was installed. When it comes from a page that a mod of that name was installed from in this session, it goes in as `Name (variant)`.

### The patch question

**A patch the user's answer can't be carried out for asks again**, with the reason in the window. That happens when the picked mod is gone, or the patch matches nothing in it, or it holds the files twice.

- **A mod that the patch needs is downloaded first**, in a window that waits for it. When the patch can't go into that file, the question comes back too.
- **A download the user cancels says nothing.** One that fails says so on its own card.
- **A new mod whose name is taken isn't downloaded**, and says so.
- **When the question can't be asked, the patches are left out** and named.

**A row set to Update it isn't asked about.** The user has already said what that folder is for.

## 2. The review

**Every drop gets the review, even a single folder with nothing wrong.** The name and the character are guesses, and the user would otherwise see them only once the mod is in. Skipping it would mean deciding which guesses are good enough, and when they are right it is one press on Enter.

**A row is a mod that will be made, not a folder that was dropped.** Three folders installed as one mod are one row.

| Part | Rule |
|---|---|
| Source | The name of the archive or folder, and the size of what will be copied. For an archive that is the unpacked size, so that all rows compare |
| Character | See [below](#the-character) |
| Changes | Only for an agent with members: the whole agent or one of them. See [below](#which-member-it-changes) |
| Name | The name of the mod's folder. It starts as the one given in the folders window, or as the folder's own, and is checked while the user types |

**A name can't have `\ / < > : " | ? *`, start with `.` or `__`, or be one that Windows refuses**: ending in a dot, or a device such as `CON` or `nul.old`. That goes for Linux as well, since a library may be shared. A row that updates a mod keeps that mod's name, whatever it is.

**Import works once every row has a character, says what it changes where that is asked, and has a good name of its own.** Until then a line names the first row that is missing something, and how many more are missing the same.

**A name is compared with the whole library, without looking at case.** All mods are in one folder, so another character's mod is in the way as well. When the library has both `Foo` and `foo`, a row matches the one spelled the same. A third spelling matches neither, since picking one would be chance, and is a new mod.

### The character

**A row that updates a mod starts with that mod's character and member**, and so does a patch with a whole mod's name ([§3](#3-a-mod-the-user-already-has)). What the user chose in the folders window still comes first.

For any other row, the first of these that gives an answer:

1. The one chosen in the folders window.
2. The one the user dropped on: a character they picked, or a tile of an agent, except Everything.
3. The guess from the mod's name, and then from the archive's (`detectCharacter`).
4. None. The row waits for the user, who may also pick Unassigned.

**The guess looks for whole words first, and then for parts of words.** Each time, an agent's own names come before its members', and longer names first. So "Dracie" and "Beefier Eldreda" find Sunbringer by a member, and "Dracaene Roxy 2.5" is Roxy's.

### Which member it changes

For an agent with members ([`agent-members.md`](agent-members.md) §5), the first of these:

1. **The one chosen in the folders window.**
2. **The tile the files were dropped on**, whatever the name says, and the whole agent's tile means the whole agent. It gives the character too ([`library-screen.md`](library-screen.md) §18). Everything isn't a place but a view, so it counts as the rest of the page.
3. **The tab in view**, for a drop anywhere else on the agent's page or a paste. Everything gives no answer. On an agent the user didn't pick, the tab counts only when the name finds that agent.
4. **The member in the name**, and the row says that it was guessed from it.
5. **None, and Import waits.** The whole agent isn't the default: turning such a mod on turns off the mods of every member, and that is for the user to choose.

**A guessed member counts only for the guessed agent.** Picking another character drops the member, and going back brings the guess back. Once the user picks a member, the row no longer gives the name as the reason.

## 3. A mod the user already has

**A row with the name of a mod in the library offers Update it and Keep both.** It says where that mod is filed and when it was installed. **Update it is chosen beforehand.**

The user decided that. A name is only a guess, and a guess shouldn't lead to a write. But the user is there and dropped the files, a mod with the same name is most likely a new version, and the snapshot is the way back.

**A row with the name of an addon ([`addons.md`](addons.md)) is left out of the import.** It offers neither Update it nor Keep both, and says that the addon is updated on the Addons page. A second RabbitFX would crash the game, and Update it would lose the addon's settings.

- **The other rows are imported as usual**, and the counts are without it. It needs no character. When it is the only row, there is nothing to import and Import can't be pressed.
- **The dropped file stays on the disk**, also an archive with other mods in it that were imported.
- **Under another name it is an ordinary row**, when that name is free.
- **This is checked again right before the write**, since an addon can have been installed meanwhile. The row is then skipped with a card, and the other rows go on.

**A mod that is being written right now can't be updated**, so only Keep both is there, with the reason. This is checked again right before the write, since an update can have started elsewhere. **The row is then skipped, and not turned into Keep both**: a card says so, and the other rows go on. Keep both would be a second decision, made for the user.

**A patch with the name of a whole mod gets neither.** Patches are often named after their mod, and Update it would leave that mod with only the patch's files. The row says that it won't replace the mod, takes over its character, and the patch question then asks where it goes. As a new mod with a base of its own it becomes `Name (2)`, and is still recorded by the name in the row.

Whether something is a patch is read from its files (`scanPlannedMods`). When the mod in the library is itself only a patch, the dropped one is a new version of it, and Update it is offered as usual.

## 4. Keep both

**The dropped mod gets the first free name of `Name (2)`, `Name (3)` and so on**, and the row shows which. A name is free when neither the library nor another row has it. The mod that was there isn't touched.

## 5. Update it

**Update it is an update like any other** ([`applying-updates.md`](applying-updates.md) §1), with the dropped folder in place of a download. The mod's folder stays where it is and is written anew. It isn't swapped for the dropped one.

1. The mod is turned off while it is written.
2. **A snapshot of the whole folder is taken.** Without one, nothing is written.
3. **Everything but the sidecar is deleted.** Nothing is kept because it looks like the user's own. What they changed by hand is in the snapshot.
4. **The dropped files are copied in.** When several folders make up one mod, each goes into a subfolder named after it, and two with the same name become `Name` and `Name (2)`. A `.zenith/` among them is never copied, since it would replace the user's own data with a stranger's.
5. **A recorded patch is put back.** When it has no clear place, nothing is written at all. A patch whose files were never recorded goes with the old version, and the row says so before.
6. The mod is turned on again if it was on.

The mod keeps its name, favourite, note, character, cover, tags and description. Its `.ini` files are the author's again, so keys that were changed in Edit info are back to theirs, as after any update.

**Files that come from the mod's own folder are refused**, with nothing changed ([`applying-updates.md`](applying-updates.md#6-the-order-and-why-it-is-the-safety-argument)).

**The layout is what the user just answered**, and not the one recorded at the first install. A dropped folder has no archive to compare with that. The new layout is recorded, and a later update from GameBanana uses it.

**The mod moves to another character or member only when the user picks it**, in the row or in the folders window. A guess from the name never moves it, and neither does the page it was dropped on.

- **To another character:** nothing is turned on or off, as when its card is dropped on the character list.
- **To another member of its agent:** it is turned on there when it is on ([`agent-members.md`](agent-members.md) §6.2), with the question that can come with that ([`library-screen.md`](library-screen.md) §18). When the user cancels that question, the mod keeps its member. The update is done either way.

### 5.1 What the mod is recorded as afterwards

**Which mod it is stays, and which file it is goes.** The write changes the files. It says nothing about the page that the user said they belong to.

| | In the `origin` block | Why |
|---|---|---|
| **Kept** | The layers, with their mod ids, names and how sure those are | The user or a download confirmed them. Without them the mod would no longer be checked for updates, and its patches couldn't be put back |
| | `tracking`, Local included | The user said so |
| | `updates_dismissed_until` | It is about what the page has published |
| | Each patch's record, with where its files are now | As in any update |
| **Cleared** | Of the bottom layer: `file_id`, `version`, `version_label`, `file_name`, `file_uploaded_at`, `baseline_remote_date`, and how sure the version is | They describe the old files |
| | `ingest.sibling_group` | An update of that group would write its archive over this folder |
| **Written new** | `provenance`: `imported_archive` or `imported_folder` | Where the files came from |
| | `installed_at`: now | A real date, so `installed_at_is_proxy` goes |
| | Of the bottom layer: `files`, and `archive_md5`, which is the dropped archive's, or gone for a folder | |
| | `ingest` | The layout that was written |

**A tracked mod then reads as "Which file?"**, and the user answers that as for any mod. With an archive, the tracking dialog can point at the file by its md5, when the page lists one that matches. That finds a file and proves nothing about it. An untracked mod stays untracked.

**The app never picks the file by the name or by a version in it.** A wrong file would make the next check say something wrong and sound sure.

### 5.2 What was rejected

| Idea | Why not |
|---|---|
| Leave the record as it was | The card would name a file that isn't there any more, and offer an update that the user has just done by hand |
| Keep the file, marked `inferred` | A name isn't enough to say which file it is. Reinstall would still be offered, and would write the old file over the new one |
| Clear the whole `origin` block | It loses the mod's page, its update check and its patches, for nothing |
| Write only files with the same name | Files that the new version dropped would stay and load ([`applying-updates.md`](applying-updates.md) §1) |
| Choose Keep both beforehand | Safer, but the user decided otherwise ([§3](#3-a-mod-the-user-already-has)) |

## 6. Turn on after import

**A switch in the review, off until the user turns it on, and remembered** (`import_turn_on_after`, [`configuration.md`](configuration.md)). It is about the mods that the import made, Keep both's included. A mod that was updated goes back to how it was.

**Each mod is turned on as its switch does it**, one after the other. One at a time applies, a mod that would turn off mods of other members asks first ([`library-screen.md`](library-screen.md) §10), and a refusal for shader files or a network folder says so. A mod that can't be turned on is in the library and off, and a warning names it.

## 7. The Importing dialog and the report

**The Importing dialog blocks the app while it writes**, since the library isn't finished then. It says how many mods are written, and doesn't cover the patches that go into mods the user has (§1). Neither Escape nor a click next to it closes it.

- **New mods** are counted in a window at the end, after they are turned on. The cards below come before that.
- **An updated mod** gets a card, since it looks the same in the grid as before. When it failed, the card says why.
- **New mods that couldn't be copied**, for want of space or rights, get a card of their own, so that a good update doesn't hide it.
