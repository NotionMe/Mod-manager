# Applying an update

How the app writes a newer download over an installed mod, what it refuses to do, and how a bad update is undone.

| To read about | Go to |
|---|---|
| What a write does to the folder, and what comes back afterwards | §1 |
| How the app knows a download is a patch | §2 |
| A patch the app has no record of | §3 |
| Which folder of the archive goes where, and archives with several mods | §4 |
| Saved versions, undoing, and what happens when a write breaks | §5 |
| The order of a write, and why | §6 |
| Reinstall, patches, taking a patch out, Make this a patch for… | §6 |
| The Update N list, why nothing updates by itself, and known gaps | §7 |

Not here: whether a mod *has* a newer version ([`update-checks.md`](update-checks.md)), how a run of updates is queued, shown, asked about and undone ([`update-runs.md`](update-runs.md)), what an install copies from a mod page ([`metadata-autofill.md`](metadata-autofill.md)), and the `origin` block a write updates ([`origin-tracking.md`](origin-tracking.md)).

Two words used throughout: the **base** is the mod a folder is built on, and a **patch** is a second download put on top of it. Each is a **layer** of the folder's record.

---

## 1. The mechanism is wipe and write

**The app unpacks the download to a temp folder, checks it, saves a snapshot, deletes everything in the mod's folder except the sidecar, and copies the new version in.** Afterwards the folder holds the new version, any recorded patch, and nothing else of the old one.

The folder itself is never moved or replaced. That gives three things for free:

- **The mod stays linked.** Moving the folder would leave `saveModsPath/<name>` pointing at nothing, which turns the mod off without a word.
- **The folder keeps its name.** An archive's folder is often named differently (`Ellen` → `Ellen v2`), and `config.json` files active mods, favourites and characters under the folder name.
- **A broken download costs nothing.** The wipe runs only after the archive has been unpacked and checked.

`UpdateApplier._wipe` is the delete, and `utils/directory_copy.dart` the copy. A folder dropped onto a mod the user already has is written the same way ([`importing-mods.md`](importing-mods.md) §5).

**The mod is off during the write, and then goes back to how it was.** The game's loader holds files open on Windows, and the delete and the copy would fail against them.

**Unless the user turned it off meanwhile.** With One at a time on, turning on another of the character's mods turns this one off at once, even during a write ([`library-screen.md`](library-screen.md) §10). The write then leaves it off and places no shader files (`turnOffDuringWrite`, `leaveOff`), and the result doesn't mention it, so it can't read as a failure. This holds for every write that turns a mod off and on: an update, a reinstall, a patch put in or taken out, a restore, and a new patch order.

**A write outlives the window that started it.** `prepareUpdate` and `writeUpdate` take no `BuildContext` and read everything through the app's container. A window's `ref` throws once the window is closed, and would turn a write that landed into a failure.

### What goes, what comes back, and the patch layer's own update

**A base update takes everything.** The loader reads every `.ini` in the folder except the ones its `DISABLED*` rule skips ([`library-screen.md`](library-screen.md) §12). So an old `.ini` left behind doubles the hotkeys, and a shader the author dropped is still applied.

**The app doesn't try to work out which old files to keep.** That needs a record most folders don't have, plus exceptions, and every exception is a place a stale file can survive. So a file the user merged in, a texture they swapped and an `.ini` they edited all go with the old version, and the snapshot has them ([§5](#5-snapshots)). The trade is on purpose: a mod broken by a leftover is the app's fault, while a hand edit lost to an update the user pressed can be taken back from the saved copy.

**Only a recorded patch comes back.** A patch usually replaces files: its `.ini` or texture has the same name as the mod's own. A folder with a patch in it therefore looks like any other, and only the patch's record of the files it wrote tells the two apart. After the new base is in, those files are copied back from the snapshot ([§6](#base-first-then-patch--for-both-halves-of-a-mixed-folder)). A recorded file the user had deleted is named and not restored.

**A patch's own update doesn't wipe**, since the base has to stay. It takes one folder of the archive, and asks which when there are several ([`update-runs.md`](update-runs.md#the-folders-question)). `UpdateApplier.applyPatchInto` writes file by file:

- **Each file goes where the patch's version belongs.** That is the folder when the patch is the topmost layer with that path. When another patch above it has the path too, it is this patch's own store ([§5](#every-layers-own-version-is-kept-in-the-folder)), so updating a lower patch never writes over the one on top.
- **Files the last version recorded and the new one doesn't ship come out** (`dropped_files.dart`), the way Take out does it ([§6](#taking-a-patch-back-out)). This compares two lists and guesses nothing.

Three of those dropped files are left alone:

| What | Why |
|---|---|
| A file the new patch's own `.ini` still names, but the archive didn't bring | Removing it would break a working mod |
| A recorded file that is already gone | The user deleted it, which is an edit and not damage |
| A path where the version under it was never kept | Deleting it would leave a hole where the mod's file used to be |

The first and the last stay in the patch's record, so every file in the folder still belongs to a layer.

**A mod's `ShaderFixes/` is an ordinary folder here**, and the wipe takes it too. The game reads shaders from its own folder, where the app copies them while the mod is on ([`shader-fixes.md`](shader-fixes.md)). The mod goes off before the write and on after it, so those copies follow the new version.

### Comparison paths are normalised; filesystem paths are not

**Paths are compared in lower case, and files are opened by their real name.** The loader ignores case, so comparing has to as well. But `FolderContents.actualPaths` maps each lower-case path back to the name on disk, and anything that opens a file or shows a name goes through it.

Most authors ship names like `Ellen.ini`. On Linux, deleting `ellen.ini` removes nothing and gives no error, and a message naming it names a file the user doesn't have. `update_applier_test.dart` covers mixed case, since fixtures in lower case can't show the difference.

### Excluded from the copy: `.zenith/`

**The archive's own `.zenith/` is never copied in.** Anyone who shares a folder they managed with this app ships one, and copying it would replace the user's description, pictures, tags and mod page with a stranger's.

An install does it differently on purpose: it keeps the stranger's description and pictures and replaces only the origin block. An update wants nothing from it.

---

## 2. Patch detection

**A patch replaces files instead of adding a mod.** It comes in two shapes, and each has its own rule in `services/patch_detection.dart`:

| Shape | What it ships | The test |
|---|---|---|
| **`.ini` patch** | An `.ini` and no assets | Its `.ini` references files that are absent, and **not one referenced file is present** |
| **Asset patch** | Assets and **no `.ini`** | It has a file that only an `.ini` can load, and no `.ini` |

**Neither rule can answer for the other shape**, so each declines the other's input. `assessPatchShape` looks at what the `.ini` files reference, and an asset patch has none. `assessAssetPatch` looks at what the download carries, and two rules answering for one folder would come to disagree.

**Both rest on a fact about the download itself**, with no threshold and no comparison with the library. Keep that if either is ever changed.

`services/ini_resources.dart` collects what the `.ini` files ask for, and `services/patch_scan.dart` reads the folder for the install paths.

### Why it is not "references a file it does not ship"

**That rule is wrong for this game.** Over 29 real ZZZ archives it found one real patch and six false ones, and missed the one archive with "Patch" in its name.

A ZZZ character has several parts (body, hair, wings), and the extraction tools write an `.ini` that covers all of them. An author who replaces only the wings ships only the wings, while the `.ini` still references the rest. Those references never load, and the game's own data stays in place. So a "partial mod" is the normal case:

| Archive | Referenced | Present | Verdict |
|---|---:|---:|---|
| `Nicole Casual Wear (Updated Ini's 3.0)`: 5.8 KB, five `.ini` files, no assets | 52 | **0** | patch |
| `Remielle combat wings replaced` (GameBanana 701954) | 36 | 8 | partial mod |
| `HK416 - Zhu Yuan` | 13 | 5 | partial mod |
| `UI Functions Default Theme` | 193 | 3 | partial mod |
| `Belle's Blank Case and Patch` | 16 | 16 | complete mod |

**A ratio doesn't work either.** The six false ones had 0%, 2%, 18%, 22%, 32% and 92% of their references present, so no cutoff separates them from patches. Whether the download brought *anything* it references does.

**An included `.ini` doesn't count as present.** It is the patch's own structure and not content. Otherwise the `Nicole` archive, whose files include each other, stops looking like a patch.

`test/patch_detection_corpus_test.dart` runs the rule over a folder of unpacked archives when `ZZZ_PATCH_CORPUS` points at one, so the table can be checked again. The archives are hundreds of megabytes and not in the repo, so the test skips by default.

### A declaration is not a requirement

**Only a file whose section is referenced is required.** A `[Resource…]` section with a `filename` only defines a resource. The loader opens the file when something else references the section:

```ini
Resource\ZZMI\Diffuse = ref ResourceMiyabiBodyADiffuse   ; the reference

[ResourceMiyabiBodyADiffuse]                             ; the definition
filename = MiyabiBodyADiffuse.dds
```

Definitions nobody references are common: authors start from a full template and delete only the overrides they don't need. In one complete, working mod (`Miyabi Transfer Student`, GameBanana 700727), 31 sections name a file, 29 are referenced and shipped, and the 2 that aren't referenced are the only two missing. Counting definitions called that mod a patch. Its `.ini` is a fixture, `test/fixtures/ini/miyabi_student.ini`.

The patch test still works, since a patch's `.ini` is the working `.ini` of the mod it patches: what it defines, it references.

**Every word of every other line's value counts as a possible reference**, not only known forms such as `ref X`, `ps-t0 = X` and `this = X`. A stray match does no harm, but a form missing from a list would silently drop a file that is needed. Only the last part after a `\` is compared, since a reference can carry a namespace (`ref \author\mod\ResourceBody`) that the definition doesn't.

### What is not a reference at all

| Not a reference | Why |
|---|---|
| A section with no `filename` | It describes a run-time buffer. Counting these would call every mod a patch. |
| A value with `$`, `*` or `?` | A variable or wildcard. That it couldn't be resolved doesn't mean the file is absent. |
| An absolute path | It says nothing about this folder |
| A path that climbs out of the folder | Refused, as in archives |

- **All `.ini` files of a folder are read together.** Mods that define in one file and override in another are ordinary, and would read as broken file by file.
- **Paths and section names are compared without case on every platform**, as the loader does.
- **`include` and `include_recursive` are always references**, of a file and of a folder. `namespace` renames sections and changes no path.

### What the reference filter is still for

It doesn't decide the verdict, but two things need it:

- the count of missing files the warning quotes (`PatchAssessment.missing`);
- a patch's own update, which keeps a file the new `.ini` still names ([§1](#what-goes-what-comes-back-and-the-patch-layers-own-update)). Without the filter, a dead definition would keep a file nothing loads.

### The asset patch: an asset with no `.ini` is waiting for someone else's

**The game reaches a `.dds`, `.buf`, `.ib` or `.vb` only through an `.ini`.** So assets that come without one are meant to land beside a mod that has one. A real example is a 6.7 MB archive with exactly one `.dds`, for a mod of 17 files that has a `.dds` of the same name.

**Pictures don't count as assets.** A `.png` or `.jpg` in a mod is nearly always a screenshot, and counting them would call a `previews` folder a patch. A patch that ships a screenshot beside its texture is still a patch.

#### The rejected alternative, and why it lost

**Comparing the download with the library**: a download that brings nothing the user doesn't already have must be a patch. It loses because:

- **It depends on the install order.** People often download a patch before the mod it patches. With nothing to compare against, it was reported as an incomplete mod, which points at the wrong fix.
- **One shared filename gives a wrong answer**, in either direction.
- **It reads the whole library on every install**, at 0.51 ms per mod.
- **It can only suggest a folder**, while what gets recorded is a mod page, which the user has to name anyway ([`origin-tracking.md` §10](origin-tracking.md#the-install-asks-too-at-the-moment-it-finds-a-patch)).

The price of the rule in use is that a broken download of only assets is called a patch. That is the milder mistake: the user is told it can't work on its own and asked what it belongs to, which is true either way, and they can decline.

### Two uses, one implementation

- **At install.** Both install paths ask before they copy, through one scan (`scanPlannedMods`) and one flow (`patch_install_flow.dart`), so they can't judge one folder differently. The patch question replaces the "may be incomplete" warning, since both answer the same question. The scan runs after the user picked folders, because being a patch is a property of the mod that results. The only difference is that a downloaded patch has a mod page and file, and one dragged in has neither.
- **Before an update.** A download shaped like a patch stops the update with a question, since the wipe would leave only the patch's files ([`update-runs.md`](update-runs.md) §6). Only the `.ini` rule is used here. The folder already has its `.ini`, so assets without one say nothing.

**Neither rule can see a patch that is already inside a folder.** Nothing is missing, so nothing looks wrong. This loss is accepted, since the mod's own update usually has the same fix.

---

## 3. A mod with no file record

**A mod installed before the app recorded file lists updates like any other.** A base update doesn't read the base's record: it empties the folder and writes the new version.

**A patch without a list of its files can't be put back**, so it goes with the old version, and only the snapshot has it. The folder looks complete either way, so the update stops and asks first, Update anyway or Skip, when the record names a patch and no patch in the folder has a list.

**In two cases nothing is asked:** when another patch in the folder does have a list, and when the app was never told about the patch, since nothing shows that it is there.

Working out which files were the old version's, from the `.ini` files or anything else, is rejected for the reason in [§1](#what-goes-what-comes-back-and-the-patch-layers-own-update): the snapshot has the user's edits, and nothing has the fix for a stale file.

---

## 4. Replaying the install layout

**An update never asks a question it has the answer to.** An archive can hold several folders, and the install asked which ones to use and whether to combine them. The answer is in `origin.ingest`, and an update repeats it. Asking again would make the user guess what they answered before, and a different answer would quietly rearrange their mod.

`services/update_apply/update_layout.dart` decides, and it either knows where everything goes or stops. It never picks something plausible.

| Recorded | Archive | Result |
|---|---|---|
| nothing | one folder | that folder → the mod folder |
| nothing | several | **stop**: `layoutUnknown` |
| `separate`, one folder | a folder of that name | it → the mod folder |
| `separate`, one folder | one folder with another name | it → the mod folder (the author renamed it) |
| `separate`, one folder | several, none matching | **stop**: `layoutChanged` |
| `combined`, N folders | all N present | each → its recorded subfolder |
| `combined`, N folders | any missing | **stop**: `layoutChanged` |

- **No record is the common case.** Only installs by this app write it, and the offline backfill can't work it out.
- **A renamed folder is fine for one folder and not for several.** With three old and three new names there is no telling which became which, and a wrong guess writes textures over buffers.
- **A combined install keeps its recorded subfolder names**, since the mod's `.ini` paths were written against them.
- **Folders that aren't part of this mod are named on the finished row**, such as `previews/` or another mod's.

**When the archive's only folder is a pack of variants, the table is about the variants inside** (`variantFoldersOf`: no `.ini` at its top, and two or more folders that each have one). Otherwise the pack would pass for the mod's own folder with a new name, and every variant would land in a mod made from one.

- **A mod that is the whole pack keeps taking the whole folder.** The app sees that from the mod's own folder, which then holds several variants too. A reinstall also goes by the recorded name, since the mod's folder may be damaged.
- **Variants the user turned off with `DISABLED` don't count.** With one left on, the update asks, since taking the whole pack would turn the others back on.
- **An author who turns one mod into a pack is asked about**, since nothing says which variant the user wants.
- **Ticking every variant takes the whole folder**, with the files next to them, and records it as the whole pack.

**A stop asks once, in the folders window** (`pickUpdateFolders`). It shows what the mod has now and the archive's folders.

- One ticked folder becomes the mod itself. Several become subfolders with their own names, as in a combined install (`ingestFromPick`).
- The answer is recorded (`ingestAfterUpdate`), so the next update repeats it.
- **Nothing is ticked.** Folders only have hints, such as sharing the mod's name. Having an `.ini` says nothing: in an archive of several mods each folder has one, and ticking them all would fold the other mods into this one.
- The pick goes through the check for shared archives below, like a recorded layout.

What Skip and closing the window do is in [`update-runs.md`](update-runs.md) §6. For a named base, closing it ends the fetch.

### One archive, several mods, one download

**Mods installed from one archive can be updated from one download.** Picking several of them in the Update N list makes one job, which writes each picked mod in turn. `sibling_group.dart` decides which can be written.

**Neither question is answered by a folder name:**

| Question | Answer | Why not the obvious one |
|---|---|---|
| Which mods came from one archive? | `ingest.sibling_group` | The same page and file isn't enough: two mods installed separately from one page have that too, and the offline backfill makes such pairs ([`origin-tracking.md` §3](origin-tracking.md#3-the-offline-backfill)) |
| Which folder of the archive is which mod? | `ingest.folders` | Users rename mod folders, and the sidecar survives that |

**A group is a record and not a guess**, which is why it may drive a write: the app saw one archive become these folders. So a library from before the record has no groups and never will.

"Sibling" also has another meaning nearby. A *sibling variant* is another file on the same mod page, and only quiets a verdict ([`update-checks.md` §3](update-checks.md#3-how-the-comparison-actually-works)). Writing one into the other is what the refusals below prevent.

| Refusal | What it means |
|---|---|
| `notBase` | The folder isn't built on this download, or doesn't record it |
| `alreadyCurrent` | It already has this file. A run shows this as skipped and not as a failure |
| `layoutChanged` | Its recorded folder isn't in the archive, and there are several to pick from |
| `sourceCollision` | Two mods claim the same folder of the archive |

**A collision refuses every mod that claims the folder**, the one the user pressed included. On its own each mod would match its folder and write it, and one mod's files would land in two. It also catches an archive that went from three folders to one, where each mod alone would take the rename rule above and all get the same folder.

So the group is read even when one mod is updated. That needs only the records, and the other mods' folders aren't read. A repair and the write of a patch layer don't look for the group.

- **Each folder is written on its own**: turned off, saved, written, turned on. One that fails leaves the others updated.
- **Old snapshots are pruned after each folder.** Three large mods add three full copies, and one prune at the end could leave the store over its budget meanwhile. A mod's newest snapshot is never pruned, so this can't delete what was just saved.
- **Only a folder that took the write loses its update mark.** One the user didn't pick, or whose write failed, still has an update to take.
- **When every mod is refused, each row says what stopped it.**

What the rows say per mod and per archive is in [`update-runs.md`](update-runs.md) §5.

### After a successful update

**Only the layer that was written gets a new record** (`ModOrigin.updatedTo`). It is found by its page and by whether it is the base or a patch (`DownloadKey`), since one page can be both in one folder. Two patches of one page can't be told apart that way, so an update of either is refused ([`origin-tracking.md`](origin-tracking.md#two-layers-of-one-page)). A base update also brings the patches' file lists up to date ([§6](#which-files-are-the-patchs)).

- **Both confidences become `exact`**: the user picked this file, and the app wrote it.
- **`baseline_remote_date` is cleared.** It is a guess by date, and an exact file is now known.
- **`updates_dismissed_until` is cleared**, since the user took the update. But when the list held newer files than the one taken, the user saw those and passed them over. The write then records a dismissal up to the newest of them, as Ignore would, so the next check doesn't offer them again (`dismissalAfterTaking`).
- **`file_name` and `file_uploaded_at` become the new file's**, so "You have" can name it after its author deletes it ([`metadata-schema.md`](metadata-schema.md#the-origin-block)).
- **`tracking` stays.** It is the user's own choice.

**Only a base update changes what the record says about the folder itself:**

- **`provenance` becomes `downloaded`**, even for a folder first imported by hand.
- **`installed_at` becomes now.** A patch on top doesn't change it, or the base would look newer than it is and its updates could be missed.
- **`ingest` records the layout just used**, so a mod that had none repeats it next time. A patch's archive has other folder names, and recording those would make the next base update use the wrong layout.

---

## 5. Snapshots

### Every apply snapshots, unconditionally

**No snapshot, no write.** An update can lose a rebound key, a hand edit or a patch nothing recorded, and can't tell those from changes the author meant. That is acceptable only while there is a way back, so there is no setting for it.

The snapshot is also where a recorded patch is copied back from, and what a broken write is undone with. Two writes in this doc take none: a new patch order, which destroys nothing ([below](#a-new-patch-order)), and restoring a mod that a write left broken, which already has its good copy. Key edits in Edit info take none either ([`key-editing.md`](key-editing.md)).

### A write that breaks is rolled back

**A failed update, reinstall or patch leaves the mod as it was.** When the wipe, the copy or putting the patch back fails, the snapshot's files are put back (`SnapshotService.putBack`) and the mod is turned on again if it was on (`UpdateApplyFailure.rolledBack`).

- The write's own files go first. On a full drive they are the room the old files need.
- A file that is still the old one is left alone, since the game may be holding it open.
- The layers' kept files are put back too. The mod's record needs nothing, since a write records only after its files.
- The snapshot is then deleted. It equals the folder, and one for every failed try would push out older versions.

**When putting back fails as well, the mod is broken and stays off** (`UpdateApplyFailure.copy`), since the game would load part of each version. The files that could go back are back, and the message has Restore.

**A broken mod is remembered on disk.** `broken.json`, beside the good snapshot, holds whether the mod was on and a hash of its files' names, sizes and times (`SnapshotService.markBroken`). The mod counts as broken while its files still match. Once anything in the folder changed, it is an ordinary folder again, whose files are worth a copy.

- **No snapshot is ever taken of a broken mod.** A half-written folder is worth nothing, and its copy could push the good version out.
- **Restore and History finish the rollback**, and turn the mod on if it was on before the write that broke it.
- **The next write puts the old files back first** (`readyLayers`), whichever write it is. If that fails again, nothing is written.
- **A mod the user turned on since wins.** With One at a time on, the restored mod stays off and the message says so (`leftOffAfterWrite`).

**A restore that breaks halfway leaves the mod broken in the same way**, with its own safety copy as the version to go back to. Pressing Restore again takes no further copy.

The message says what broke the write when the app knows (`WriteStop`): the drive is full, or a file is open in another program or can't be changed. Otherwise it says that it doesn't know.

### A write needs room for its snapshot, and a failed one leaves nothing

**A snapshot that won't fit is refused before anything is copied, and the write with it** (`SnapshotService.take`). The folder stays as it was.

- **It refuses only on two real numbers.** Free space it can't read lets the copy go ahead. A folder it could only partly read is still refused when that part alone is too big.
- **The free space is that of the backups folder**, asked the same way as for a download ([`downloads.md`](downloads.md) §4.1).
- **A full drive has its own result** (`snapshotNoRoom`, a `SpaceShortfall`), so the message can say so. A row of an update run names both sizes.
- **The size is the files' own size.** A drive that shares unchanged data between copies might have had room after all ([`disk-usage.md`](disk-usage.md)).

**A half-made snapshot is never listed.** A copy that fails deletes what it made. This matters most for the newest one: it is never pruned, so a half one would push out the last good version, and restoring it would delete every file it lacks.

**The manifest is written last, and a folder without one isn't a snapshot.** That covers a copy cut off by a crash or a power cut.

- History, retention and the Storage figure skip such a folder. It goes when the mod's saved versions are deleted, or once the mod is gone, with the space reclaimed in Settings ([`disk-usage.md`](disk-usage.md) §5).
- Deleting a snapshot removes its manifest first, so a delete that stops halfway leaves nothing that is listed either.
- A manifest that is there but can't be read still lists the snapshot, since the copy before it finished.

### Every layer's own version is kept, in the folder

**When two layers have the same file, the folder keeps both versions**: one in place, the other in that layer's store. Every layer has a `uid` in the record ([`metadata-schema.md`](metadata-schema.md)), and its store is named after it:

```
<mod>/.zenith/layers/<layer uid>/Textures/Body.dds.orig
```

Taking a patch out, changing the order of patches and updating a lower patch all need one layer's version of a few files, maybe years later. A snapshot can't promise that: only a mod's newest is safe from pruning.

**One rule says where every version is.** The topmost layer that records a path has its version in the folder. Every other layer that records it has its version in its own store. The base counts as recording a path when a patch there says `replaced`.

The copy in the folder is the one that counts, since it has the user's changes in it, `;zenith:` key edits included. One planner (`services/layer_moves.dart`) decides the moves for every write, and `services/layer_store.dart` makes them:

| Write | What moves |
|---|---|
| A patch installed on top | The file under each path is kept in its owner's store, then the new file is written |
| A patch's own update | A path a layer above records is written into the patch's store. Any other goes into the folder, and when the path is new to the patch, what was there is kept for its owner |
| Take out | Where the patch was on top, the version under it comes out of its store, or the file is deleted when nothing is under it. Elsewhere only the patch's copy goes |
| A new patch order | At each path whose top changes, the old top's file goes into its store and the new top's comes out |
| A base update | The new base's file at a shared path goes into the base's store, and the top patch's file comes back from the snapshot ([§6](#base-first-then-patch--for-both-halves-of-a-mixed-folder)) |

**Why a store belongs to the layer that owns the file**, and not to the patch that covered it: "what was under this patch when it landed" goes wrong as soon as the order changes or a lower layer updates. "This layer's version" can't. It is the `uid` and not the page, since a patch dragged in has no page, and one folder can hold two patches from one page.

**Why it is inside the mod's folder.** Renaming, moving, zipping or deleting the folder then takes the stores along with no extra work. Which version belongs to which layer is a fact about the folder and not about this installation ([`metadata-schema.md` §1](metadata-schema.md)).

**Why every stored file ends in `.orig`.** A stored `.ini` would otherwise be loaded and double the hotkeys. ZZMI's `d3dx.ini` loads every `.ini` under `Mods` and skips only `DISABLED*` and `desktop.ini`, so it selects by extension. Mods in the wild rely on that too, shipping `Belle.ini.back` beside the live file. This rests on that configuration and those mods, not on reading 3DMigoto's source. If a loader matched more loosely, a patched mod would show doubled hotkeys.

The rules that keep it right:

- **Keeping a file replaces what the owner had in its store.** The owner's current version is the one in the folder.
- **A version comes back by a rename**, so it leaves its store only once it is in place. Keeping one is a copy when a patch goes on top, so the original stays where it is. A base update and a new order rename it into the store.
- **A store that can't be written doesn't stop an install.** The snapshot is still there. Every plan therefore asks what the stores hold, and doesn't trust the record to say.
- **A missing copy is never invented or downloaded again.** A new order that needs one doesn't start, and the tracking dialog names it. A Take out leaves that file as the patch left it, and its question says so.
- **A file the user deleted stays deleted.**
- **A new file goes into the folders the mod already has**, however they are spelled. A patch's `textures/New.dds` lands in the mod's `Textures/`. On Linux a second `textures/` would hold a file the game doesn't find.
- **A store that no layer names is deleted**, at install and by every write that takes a snapshot (`LayerStore.discardUnnamed`). An imported folder can bring stores without the record that explains them. A Take out of files already gone, or a write that stopped before its record, can leave one behind too.

#### A new patch order

**It takes no snapshot.** It moves files between the folder and the stores by renaming them, so it needs no room and every version still exists afterwards. Dragging the patches back and saving undoes it. A snapshot would be a full copy of the mod for a few moved files, and at three saved versions, three new orders would push out the copy from before the last update.

So it has no Undo and no success card, and a failure stays in the tracking dialog ([`origin-tracking.md` §10](origin-tracking.md#the-order-of-the-patches)).

**Every Save that changes the order of patches with files runs as this write**, even when the dialog's own plan moves nothing. The dialog read the folder when it opened, and that may be out of date. The write plans again, and stops before moving anything when:

- a copy it needs is gone;
- the layers aren't the ones the dialog opened on;
- the folder or the stores can't be read whole, since an unlisted file would read as one the user deleted.

With nothing to move it writes the record alone. Otherwise:

1. The mod is turned off, and a journal is written (`layers/moving.json`): each path, the layer on top before and after, and whether the mod was on.
2. At each path, the old top's file goes into its store, and then the new top's comes out.
3. The record is written, the journal deleted, and the mod turned back on.

**A rename that fails, or a record that can't be written, puts everything back**, and the old order stays.

**When putting back fails too, or the app stops halfway, the journal stays and the mod stays off**, since the game would load part of each order. The tracking dialog warns about it and plans no moves meanwhile.

**The next write that moves files in the folder finishes the job first** (`LayerRecords.ready`): a Save, an update, a patch or a Take out. It turns the mod off before it does, as for any write.

- A path whose new order is already in the record is left alone. Every other path is put back from the files that are there, and a half-copied `.zenith-moving` file is removed.
- When a file is in the folder and both copies are still stored, a move stopped before deleting its source. Its bytes say which: the same as the new top's copy means that one had arrived, and the same as the old top's means it never left.
- When nothing is left to put back, the journal goes, and the mod is turned on again if the journal says it was on, unless One at a time turned it off during that write. A journal that doesn't say leaves it off.
- If a path still can't be put back, the write stops before changing anything. It says that files from an earlier change to the patch order couldn't be put back, and leaves the mod off.

### Snapshots live outside `modsPath`

**A snapshot inside the mod's folder would be loaded by the game**, through the mod's link, and double its hotkeys. It is an exact copy, so renaming its files, as the stores do, isn't possible.

```
<appData>/backups/
  a1b2c3d4e5f60718293a4b5c6d7e8f90/   ← the mod's uid, never its name
    20260809-142530-000/
      manifest.json     ← what this is, taken when, of what version
      files/            ← the mod folder, exactly, sidecar included
```

**Snapshots are filed under the mod's `uid`** ([`metadata-schema.md`](metadata-schema.md)), so renaming a mod loses nothing, even in a file manager where the app doesn't see it. Filed under the name, a rename would hide every saved version from History and still keep the newest forever. It also makes cleaning up safe: a `uid` no folder has belongs to a deleted mod, where an unknown name could be a mod the user renamed.

- **The app gives the folder its `uid` before every snapshot** (`ModUid.ensure`). If it can't, there is no snapshot and so no write. That only happens when the sidecar can't be written.
- **A restore therefore never changes which mod a folder is.** The sidecar in every snapshot already has the `uid`. In the other order, the first restore would cut the mod off from all its saved versions.
- **The sidecar is part of the snapshot.** Without it, a restored folder would be checked for updates against a file it no longer holds.
- **The manifest is beside `files/`**, so a restore can copy `files/` back as it is.

The folder names mean nothing to a person, so each manifest has the mod's name for screens to show. `manifest.json` is a format of its own:

| Field | What |
|---|---|
| `mod` | The mod's name when the snapshot was taken, for display only |
| `mod_uid`, `taken_at`, `size_bytes`, `file_count` | |
| `reason` | `before_update`, `before_restore` or `before_patch_removal`. The last has its own value so that History doesn't show an update that never happened |
| `version`, `version_label` | Optional: the version before the write |

### Retention

**Each mod keeps its newest N snapshots, and all mods together at most 5 GB.** The user sets N in Settings, from 1 to 10, and it starts at **3**. The budget is fixed. `services/backup/retention.dart` decides what goes, per `uid`:

| Tier | What | When it is deleted |
|---|---|---|
| 0 | The newest snapshot of each mod | **Never** |
| 1 | Beyond the count | Always |
| 2 | Inside the count, but not the newest | Only when over the budget, oldest first |

- **Age doesn't count.** What an update cost often shows only at the next game, maybe several updates later. A user who wants to go back that far raises the number.
- **Why there is a budget too.** The median archive is about 22 MB, so three copies cost most libraries nothing. But the largest are 1.24 GB, and a few of those fill a disk. A count can't limit that.
- **Over the budget with only the newest left, the plan says so** (`RetentionPlan.overBudgetBytes`) and deletes nothing more. One 1.2 GB mod would otherwise lose its only way back.
- **Pruning runs after every write that leaves a snapshot behind**, one that left the mod broken included. A write that was rolled back has deleted its own. After a failed restore nothing is pruned, since that could delete the version being restored.
- **A lower number deletes nothing by itself.** It takes effect the next time a snapshot is taken.

### Rollback

**The History tab of the mod's page lists the snapshots, each with a Restore** ([`library-screen.md`](library-screen.md) §15). If the user had to find `<appData>/backups/` in a file manager, the snapshot would be no real answer.

**A restore saves a snapshot first**, so it can be undone too. Then it copies the old files back and removes everything added since, files the user put there included, and its question says so.

- **A file whose name differs only in letter case counts as added since.** On Linux `Ellen.ini` and `ellen.ini` are two files, and the game loads both. On a disk that ignores case they are one file, the restored one, and it stays.
- **The sidecar comes back too**, so the record matches the files.
- **The stores become the ones in the snapshot.** Anything else under `layers/` is deleted, a leftover journal included.
- **A mod that is an addon now isn't restored**, also not from an older card's Undo or Restore. Only the Addons page puts its settings back too ([`addons.md`](addons.md#3-the-jobs)).
- **A snapshot without its manifest is refused**, before the safety copy. A half-deleted snapshot would otherwise delete stores the folder needs.

**The list is read again whenever a snapshot was taken, also when the write failed.** A failed write sends the user to History, and for a mod updated for the first time the cached list would be empty at just that moment.

### What survives of "preserve the user's `.ini` edits"

**Rebound keys aren't carried over an update, whether edited by hand or in Edit info** ([`key-editing.md`](key-editing.md)). The author's file replaces the user's, and the finished row lists the hotkeys that changed. Carrying them over is rejected:

- **There is nothing to compare with.** After an install, the `.ini` holds the author's text and every later change, and nothing marks which is which. A merge would report each of the author's own changes as a conflict.
- **A hash taken at install doesn't help.** It says that a file changed, and not whether that was a rebound key, a patch or a merged mod.
- **Writing a key back takes four guesses:** whether the `.ini` still exists under that name, whether the hotkey still has the same section, whether its other settings still fit the old key, and whether the key is now used elsewhere. A wrong guess writes a broken `.ini`, which is worse than retyping a key.

**The list shows only what changed** (`keybind_changes.dart`), comparing the snapshot with the folder. A list of every hotkey can't be read without remembering the old ones, and it would show up after every update, so people would learn to skip it.

- Hotkeys are matched by section name, without case, since the key itself is what changed.
- Keys are compared without `VK_` and in any order, so `VK_F7` and `F7`, or `ctrl F7` and `F7 ctrl`, are the same.
- Keys are shown by what is printed on them ([`key-editing.md`](key-editing.md)). When only `no_` tokens changed, both sides are shown as the `.ini` has them, since they would read the same otherwise.
- Hotkeys the new version added aren't listed, since the user didn't lose them.

---

## 6. The order, and why it is the safety argument

**Every step can still be refused without harm until the write itself, and the write begins with a snapshot.** Every update is a job of an update run ([`update-runs.md`](update-runs.md)), one mod's Update and Reinstall included, except an addon's ([`addons.md`](addons.md#3-the-jobs)):

1. **Download** to `<appData>/downloads`. Nothing in the library changes.
2. **Unpack** to a temp folder, and check that it has folders. When that fails, the archive is kept and the message says where.
3. **Preview** the layout and look for a patch. Everything that can only be asked before the wipe is found here.
4. **Consent and questions.** The press is the consent, and the text beside the button says what an update does. Whatever only the user can answer stops the job ([`update-runs.md`](update-runs.md) §3, §6).
5. **Check where the new files are and that the record can be saved, then turn off → snapshot → wipe → copy → put the patch back → turn on.**
6. **Prune old snapshots, record the new origin, and read the library again.**

`prepareUpdate` does steps 2 and 3, and `writeUpdate` steps 5 and 6. `writeUpdate` writes the preview it is given, so a run's write stage (`writeUpdateJob`) previews the folder once more just before calling it. The named base doesn't. The code is in `services/update_apply/`. It knows nothing about dialogs, and its tests use real temp folders: the point is what happens to files, and a fake file system would only test itself.

**Why step 5 checks where the new files are.** The wipe would delete them when they are in the mod's own folder. So a source that is that folder, is in it or holds it is refused first, with links followed (`UpdateApplyFailure.sourceInMod`). Nothing is changed, not even a mod that an earlier write left broken.

**Why step 5 checks the record before the mod is turned off.** New files without their record are worse than no update: the mod reads as the old version, gets the same update offered again, and a patch can't be taken out properly. So a sidecar that is open elsewhere, can't be changed or has no room stops the write before the mod is turned off (`checkWritable`, `UpdateApplyFailure.recordBlocked`, `diskFull`). This holds for a patch too. The app can't clear any of these itself, so the message links to [`cant-save-a-mod.md`](cant-save-a-mod.md).

**The save in step 6 can still fail.** The message then says that the files are in but couldn't be saved, and the mod keeps its update mark. The way on is to restore the old files from History and update again. A write over a record that names the old files could take a moved patch file for a deleted one, or keep the patch's file as the mod's original. The app doesn't put anything back by itself, since that writes to the disk that just refused a write.

**The write reports three steps** through `onStep`: saving the snapshot, replacing the files, and linking the mod in. The last is reported only for a mod that goes back on. An error in the callback is logged and ignored, since the mod is already off by then.

**The applier itself doesn't refuse a patch written as a base.** It would leave only the patch's files, plus a recorded patch (`test/update_applier_patch_shaped_wipe_test.dart`). A run stops such a download with a question before it gets there. Make this a patch for… can reach it, when the base it installs is itself shaped like a patch. Nothing is lost there, since everything the folder held is the patch that is put back.

### The named base

**A base that a patch names is the one download with a window of its own** (`named_base_flow.dart`). An install fetches one for the patch being installed, and Make this a patch for… for the mod it goes under. The user named it a moment before, so nothing else is asked and no window reports the write. A failure is a card.

It comes in two calls, so the caller can check what it fetched before anything is written:

- **`fetchNamedBase` downloads and unpacks**, and asks for the password and the folders over its wait window. It returns the unpacked base, or why there is none. *Declined* is the user ending it: Cancel, a declined question, or Open mod page. *Failed* is everything else, each with its own card, such as a file another download is already fetching. Until the caller ends the fetched base (`FetchedBase.end`) its row stays in progress. Ending it deletes the archive and the unpacked files.
- **`writeFetchedBase` writes it under a folder that already exists**, in the order above. Make this a patch for… uses it. An install makes its own folder instead ([below](#base-first-then-patch--for-both-halves-of-a-mixed-folder)).

`writeFetchedBase` returns one of four outcomes (`NamedBaseOutcome`): written; written but not recorded; refused, with nothing changed; or failed. A refusal because the record can't take a base has its own words (`baseUnderRefused`): the folder changed after the press. After a failure that may have moved files, the library is read again.

**A window closed during the unpack or the write changes nothing**: the write finishes and the row says what happened. One closed while its folders question is open ends the fetch, with nothing written.

**The fetch doesn't use the mod's recorded layout.** That describes the patch's archive, and would pick the wrong folders from the base's.

### The same order, for a repair

**"Reinstall this version…" is an update to the file the mod already has** (`reinstall_flow.dart`). It is a run of one, so it gets the same snapshot, wipe and patch put back. Only the words differ, since "Updated" would read as if something newer went in.

It has its own entry because an update is offered only when there is something newer. A repair is wanted when there isn't: after a game patch, a deleted file, or an edit that went wrong.

**It asks once, on its own card** (`ReinstallDialog`), after reading the mod's page, so it can name the file and say what will happen. Reinstall is the consent. After that the job stops only for what the card couldn't know: the password, the folders, a download shaped like a patch, or a patch nothing records.

**It dismisses nothing, and keeps an Ignore the user made** ([`update-runs.md`](update-runs.md) §9). A reinstall that waited is skipped when the layer names another file by then, since a restore or an update landed meanwhile.

**It is offered for every tracked mod whose base has a file on record** (`canReinstall`), on the right-click menu and the History tab alike. A patch can't be reinstalled on its own; it is put back on top, as after any update of the base.

- **A file the app worked out counts.** The Library already calls it the user's file, so a missing button would look like a fault. A wrong one is undone with Undo or from History.
- **A mod page read from the mod's source link counts too.** That link is the user's own word and not the app's guess, and the card still waits for a yes. *Settled by the user.*
- **A date without a file doesn't**, since it names nothing to download. Nor does a mod marked Local.

Two things it is not:

- **Not a merge.** The folder is emptied as for any update, so a second mod merged in by hand is only in the snapshot afterwards.
- **Not a fallback to the newest file.** When the author has deleted the file, the app says so. Fetching the current one would be an update under another name. It does accept an **archived** file (`fileWithId`), since the version on disk is archived as soon as the author publishes anything.

### The same order, for a patch installed into a mod

**Putting a patch into an installed mod writes over a folder the user is using, so it follows the same order** (`UpdateApplier.applyPatchInto`): turn off, snapshot, place, turn on. No snapshot means no write.

**Only the copy differs.** An update writes whole folders by the recorded layout. A patch replaces **single files, each where the mod already has a file of that name** (`patch_placement.dart`), since two authors don't agree on folders. So:

- **The archive's outer folder never ends up inside the mod**, where it would hold a second live `.ini`. What is copied is the files, never the folder around them.
- **A first install removes nothing.** The patch's own update does ([§1](#what-goes-what-comes-back-and-the-patch-layers-own-update)).
- **The archive's own sidecar is skipped**, as for an update.

When the files can't be placed without guessing, nothing is written and the patch question comes back with the reason ([`origin-tracking.md` §10](origin-tracking.md#installing-a-patch-into-a-mod-that-already-works)).

The mod then loses its check result, since that doesn't know the new layer. A write that failed keeps it.

### Base first, then patch — for both halves of a mixed folder

**The base decides where files live, and the patch is placed onto it**, whichever of the two was updated:

```
the BASE  updated → written by §4's layout, then the patch put back on top
the PATCH updated → placed over the base, by file name
```

**Without that, a patch stops working and nothing says so:**

```
folder holds the patch:  Body.dds                  (the patch author's layout)
base archive ships:      ellen.ini, Textures/Body.dds

base written, patch left where it was:
    Body.dds           ← the patch, which nothing loads
    Textures/Body.dds  ← the base, which is what ellen.ini loads
```

Nothing is missing and the folder looks complete. For the same reason, a patch's update can't use the folder's layout.

**The layer's place in the stack decides which of the two it is** (`update_write_route.dart`). Going by which download the sidecar called the main one is rejected: the same folder then answered differently depending on which half was installed first.

**The patch is copied back from the snapshot**, which is already a full copy. `applyBaseThenPatch` notes which patch files the folder holds, wipes, writes the base, and puts them back.

- **Where they go is settled before anything is deleted** (`placementOverBase`), so a patch that can't be placed stops the write while it is still in place. The check before a press and the write's own are the same function.
- **A patch file that can't be copied back fails the update**, which is rolled back whole. A mod with half its patch is neither version. A file the user had deleted is no failure.
- **A patch's own files aren't places for each other.** A patch with `day/glow.dds` and `night/glow.dds` leaves two files of one name, so its next version finds two places for each. A file whose path the installed version recorded goes back there (`resolvePatchPlacement`'s `own`). Anything else is refused, a renamed folder included, since a wrong guess puts a texture where the `.ini` doesn't look. The way on is to take the patch out and install the new version.
- **A patch file takes the spelling of the base's file** (`spellingOver`). A second spelling beside it would load both.

**A base can go under a folder that has none on record** (`writeUpdate`'s `baseUnder`): one that records only its own download, or nothing.

- **The new base gets its `uid` before the write**, though the record comes after the files. The write files the base's versions under that `uid`, treats every layer already there as a patch above it, and empties no store. Filed under the folder's own layer instead, the base's files would belong to the patch, and taking the patch out would give nothing back.
- **The record then gets the base at the bottom** at `exact` and sets `patch_shaped`. The folder's own layer gets the files put back, and a folder without a record gains such a layer. `sibling_group` is dropped, since it named the archive of the download that is no longer at the bottom.
- **A record with more than one layer refuses the write**, with nothing changed (`baseUnderRefused`), since it already has its base. This is decided once, from the record as read before anything moves.
- **A base from the patch's own page is fine**: they are two layers ([`origin-tracking.md`](origin-tracking.md#two-layers-of-one-page)). Only the very file the folder holds is refused, at the press.

**An install makes its folder base first.** For "as a new mod, with the mod it patches", no folder is made until the base is downloaded and unpacked. Then (`ModManagerService.importPatchOverBase`):

1. The new folder is made, with the base written into it by its layout.
2. The patch is placed over it by file name, and each base file it covers is kept in the base's store.
3. One record of both layers is written, after the files.

No snapshot is taken, since the folder holds nothing of the user's. If any step fails the folder is removed, so an install never leaves a folder with only the patch. A name already in use is found before the download. One taken after that is found again right before the folder is made, and that folder is left alone: only a folder this write made is ever removed.

### Which files are the patch's

**Every write records the files it put in the folder**, per layer, and an ordinary install does too ([`metadata-schema.md`](metadata-schema.md)). `ingest.patch_files` is the list of every layer above the base together.

**Each entry says `added` or `replaced`.** On a patch, `replaced` means that the base has a version of that file. A patch that goes over another patch's `added` file is `added` too, since taking both out leaves nothing there. Nothing can tell afterwards, so it has to be recorded at the write.

- **Recorded, and not downloaded again when needed.** A patch's page can be private or gone by the time the base updates. This also works offline, and the patch's archive needn't be kept.
- **With the spelling on disk**, since these paths open files.
- **It says what the app wrote.** A path that is gone is reported and skipped, never restored.

**A base update puts back the files of every patch in the folder.** What that does to the records:

- **Each patch records only the files that came from its own list** (`UpdateApplyResult.placedFrom`), since the new layout often moves them. One whose files were all gone records none. A single patch gets every file placed, which also gives a patch from before the lists its first one.
- **Only the base's store is emptied.** The new base's file at each path a patch records goes into it. The patches' own versions don't depend on the base, so their stores stay, renamed where a path moved.
- **`added` and `replaced` are set again** by what the new base has at that path.
- **A path whose top patch's file was gone leaves every patch's record**, with the copies other patches held of it.

**The list and `patch_shaped` are carried across every update** (`ingestAfterUpdate`). Otherwise one update would turn a folder the app knows is two downloads into one it thinks is one.

A folder with a patch and **no** list still gets its update, after a question ([§3](#3-a-mod-with-no-file-record)). It is offered, since the user wants the update and the snapshot can undo it. It is asked, since the loss can't be seen otherwise.

### Taking a patch back out

**Take out is the reverse, in the same order**: turn off, snapshot, change, turn on. No snapshot means no write, and a mod whose record can't be saved is refused first. `UpdateApplier.removePatch` does it, with the planner of [§5](#every-layers-own-version-is-kept-in-the-folder).

| For each file the patch recorded | What happens |
|---|---|
| The patch is on top, and a layer under it has a copy | **That copy comes back** |
| The patch is on top, and nothing is under it | **Deleted** |
| The patch is on top, and the copy under it was never kept | **Left as the patch made it**, which the question says beforehand |
| Another patch above it has the file too | **Left alone**; only this patch's stored copy goes |
| Not in the folder | **Left alone** and named |

- **Copies come back before anything is deleted.** If a step fails, the patch's file is then still there, where the other order could leave a hole.
- **The patch leaves the record even when some files couldn't be moved.** The folder no longer holds that patch, and keeping the record would go on offering updates for it. The leftovers are named on screen, and so is a record that couldn't be written.
- **Its store goes too, whatever failed.** It holds only the patch's own versions. A copy that couldn't come back is still in the lower layer's store.
- **Any patch can come out, wherever it sits.** One whose files are all covered by others changes nothing in the folder, but still takes a snapshot, since its stored copies go.
- **A patch that is no longer in the record is refused**, and the message says it isn't in the folder any more.

**Never the bottom layer.** That would leave a patch with nothing to patch. What the user wants there is deleting the mod.

**Only a patch with a list of its files**, from GameBanana or dragged in. For one merged by hand nothing says which files are its, so the entry isn't there. Such a patch is only a record, and step 3 of the tracking dialog can take that off without moving a file ([`origin-tracking.md` §10](origin-tracking.md#adding-a-patch-by-hand)).

- A base update asks about a patch without a list only when no patch in the folder has one. So taking the last such record off ends the question.
- A patch from before each layer had its own list has its files in `ingest.patch_files`. Step 3 keeps it on record, so that list never names files no layer has.

**It is offered in three places**: the card's right-click menu, the History tab, and the update window beside the patch's own layer. The last matters most, since people often notice a patch they no longer want when an update for it is offered. All three ask `removablePatches`, so they always offer the same set.

**Every Take out drops the folder's check result**, the tracking dialog's included. It names the layers, so it would go on naming the patch that came out. An Undo of a patch in an update run does the same write, and puts back the mark the run removed ([`update-runs.md`](update-runs.md) §8).

### Making an installed mod a patch

**"Make this a patch for…", in a mod's right-click menu, is for a patch the app didn't recognise.** Such a patch installs as an ordinary mod, and does nothing in the game until it is in the folder of the mod it patches ([§2](#2-patch-detection)). The window (`make_patch_modal.dart`, board `MakePatchModal`) has the two answers an install's patch window has. Nothing is picked for the user, and each answer lists what it will do.

**It is offered for a mod with at most one download on record** (`canMakePatch`). A folder with a mod and a patch is already two, and making it a patch of a third would take it apart.

**The press is refused while either mod is being written or is in an update job that hasn't ended** (`folderInRun`). A waiting update would otherwise find its folder gone, or its layer under a patch.

#### Put it into a mod you already have

**The mod's files go into the picked mod as a patch, and the mod's own folder then goes to the trash.** Nothing is removed before the other mod is written and recorded. In order (`putPatchInto`, `make_patch_flow.dart`):

1. **Both folders are marked as being written**, the mod's own for the whole of it. Update runs skip them, and closing the app waits.
2. **Everything is read again from disk.** Both folders are still the ones the window showed, neither is busy, the mod still records at most one download, the target can still take it, and the files still have their places. The mod's folder must read whole and hold files of its own: a patch with files missing, or with none, would otherwise be followed by the trash. A failed check changes nothing and says why.
3. **The target is written like any mod that gets a patch** (`placePatchLayer`, which update runs use too), snapshot first. A file with no match goes to its own path. The mod's sidecar is never read as one of its files.
4. **The patch is recorded on top**, with its page, file, version and confidences, so its update check moves along. A mod that is Local or has no page becomes a layer with no page, which isn't checked for updates.
5. **Only when that is all done, the mod is turned off and its folder goes to the trash**, with its saved versions kept ([`deleting-mods.md`](deleting-mods.md)). It is turned off first because a trash that refuses turns a mod back on, and the game would load its files twice. A mod that can't be turned off is kept and not trashed.

**It has no Undo.** Restoring the target would take the patch out, but can't bring the mod's folder back. The trash does that, and the folder then has its history again.

**A mod that can't take the patch is greyed, or refused when picked, with the reason:**

- **Greyed:** a patch with nothing named under it, since the bottom layer has to be a base, and a mod that already holds this very file.
- **Refused:** a mod with no file of the same name, which is almost certainly the wrong one, and one that holds the matching files twice, merged by hand.
- When the mod's own folder can't be read whole or holds no files, every pick is refused.
- A target that already has a patch from the same page takes this one too, but neither can then be updated ([`origin-tracking.md`](origin-tracking.md#two-layers-of-one-page)). The window says so.

| Outcome | What the user is told |
|---|---|
| Written, recorded, folder in the trash | Done, with Show |
| A check at the press failed | Error, with the reason; nothing changed |
| No snapshot could be taken | Error; nothing changed |
| The write broke and the target was put back | Error, with the reason and How to fix it or Copy details; both mods as they were |
| The write broke and the target couldn't be put back | Error, with Restore for the target; the target is off, the mod untouched |
| Written, but the record couldn't be saved | Error, with Restore; the mod's folder kept |
| Written and recorded, but the trash refused | A warning that stays, the mod left off, with Open folder, and Delete for good… where the platform has no trash |
| Written and recorded, but the mod couldn't be turned off | A warning that stays, saying it is still on, with Open folder; the mod's folder kept |

#### Install the mod it patches from GameBanana

**The mod's folder stays, and the mod it patches is written underneath it.** It is the named base ([above](#the-named-base)) with the whole folder as the patch: download, unpack, snapshot, wipe, the base by its layout, and the mod's files put back over it by name.

- **The press checks the folder again**, as the first answer does. A folder that can't be read whole or holds no files is refused before the download, since there would be no patch to put back.
- **The mod's own file can't be picked as its base.** Another file of the same page can.
- **A base that holds the mod's files twice is refused** after the download, with nothing changed.
- **A base with no matching file name is written anyway**, with the mod's files at their own paths beside it. The user picked it, and Undo takes it back.
- **The record is written after the files**, so a cancelled download, a declined password or a failed unpack leaves nothing to take back. The snapshot brings files and record back together.

The folder keeps its name, description, pictures and place, and stays on or off. The result is a Done card with Undo. A record that couldn't be saved is an Error with Restore.

---

## 7. Updating several mods, and what is refused

### Automatic updating — considered and refused

**An update is applied only by a run the user started, from a press that names the mods and the files.** Updating with no press is refused. That is a rule and not a gap.

**An update writes over a mod in use, and ZZZ modding has no standard.** Folders are often two downloads deep, `.ini` files are written by hand, and authors change their layout between releases. When it goes wrong, someone has to look at the folder and work out what happened. That person has to have asked for this update of this mod, and not find out days later that a mod they had since edited was replaced.

**An addon's Update is the exception: it isn't part of a run, and the user picks no file.** The app has a fixed rule for which file is the addon's, and checks what is in the archive before it writes ([`addons.md`](addons.md#2-the-right-file)). That stands in for the files the user picked. It still takes a press on that addon, and a snapshot is saved first.

**A run that goes on in the background isn't automatic in this sense** ([`update-runs.md`](update-runs.md) §3). The user pressed the button, every case that can hurt a folder unnoticed still stops and asks, and the rows say what happened to each mod.

Three things don't make up for the missing press:

- **Knowing the file exactly.** `exact` says which file this is. It says nothing about what is in the folder, such as a second mod merged in by hand.
- **The snapshot.** The way back exists, but nothing tells the user they need it.
- **One mod at a time.** One `exact` verdict can cover every mod of an archive ([§4](#one-archive-several-mods-one-download)), so one decision nobody made would rewrite them all.

**Checking is different, and can be automatic**: it reads a page and draws a badge. It is opt-in ([`update-checks.md` §5.1](update-checks.md#51-checking-at-startup)).

### Updating several mods

**Update N opens one list of the mods with a newer file to install.** It is on All mods and on the Updates page, and isn't called "Update all" because the user picks the file for each mod. Pressing Update starts the picks as a run in the background and closes the list. What happens from there is [`update-runs.md`](update-runs.md).

**The press is the consent.** The list's footer says that each update saves the current files as a snapshot and replaces the folder, hand edits and rebound keys included. It also warns when the picks may not fit ([`update-runs.md`](update-runs.md) §10).

**The list** (`UpdateModal`) has one card per folder, on the layer that has the update.

- **It is fixed when it opens.** An ignored mod no longer counts as having an update, so a live list would drop its card before Undo could be pressed.
- **Nothing is picked for the user, except when there is one newer file.** With several, the app's own candidate only has a chip ("matches your variant", "newest published"): a guess may inform and never drive.
- **Ignore works at once**, as on the Updates page, for the layer and every layer of the same page that lists the same files. Undo takes back exactly that. Closing the list doesn't undo it.
- **N can be lower than the sidebar's Updates count.** A verdict with no file to name, such as "its page changed", has nothing to install.
- **Only one list is open at a time.** A run doesn't disable Update N, which counts the mods that aren't in the run yet.

**A job skips a mod that something changed since the press**, such as another write or an Ignore ([`update-runs.md`](update-runs.md) §10). This has one limit, since it goes by the check result, which a restore leaves alone. When a restore brings back a file newer than the picked one, or one with no record, the job still writes the picked file over it. The restored version is then in History, since the write saves a snapshot first.

### Known gaps

- **Mods installed before the app recorded archives never update from one download** ([§4](#one-archive-several-mods-one-download)).
- **Reinstalling several mods of one archive downloads it once for each.** A reinstall is about one folder and doesn't look for the group.
- **A patch without a list of its files is lost to the next base update.** The update asks first only when it knows about the patch ([§3](#3-a-mod-with-no-file-record)). The snapshot has the files, but the app can't rebuild the folder from them.
- **A folder that holds two downloads is only fully checked once the user says what else is in it.** When the patch was installed first, the record names only the patch. `ingest.patch_shaped` then stops the app from calling the folder up to date (`UpdateOutcome.tracksPatchOnly`), and naming the other mod puts it at the bottom of the stack, so both pages are checked ([`origin-tracking.md`](origin-tracking.md#10-a-folder-that-holds-two-downloads)). The app can't offer this for a folder already mixed by hand, since nothing in it shows that there are two.
- **Skipping an update at its question costs the download.** The archive is deleted, as it is for a declined named base. Keeping every declined archive would fill a folder the user doesn't manage, at up to 1.24 GB each.
- **Not checked on Windows.** That includes turning the mod off because the game holds its files open: no update has yet run against such a file.
