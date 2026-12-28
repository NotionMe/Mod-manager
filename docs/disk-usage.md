# Disk usage

What Settings' Storage section measures, and what its buttons may delete.

| To read about | Go to |
|---|---|
| What each number counts | [§1](#1-the-six-categories), [§2](#2-sizes-are-file-lengths), [§3](#3-nothing-there-and-couldnt-look) |
| How a folder is measured | [§4](#4-measuring-a-folder), [§5](#5-saved-versions-come-from-the-manifests) |
| Free space, and when numbers are read again | [§6](#6-free-space), [§7](#7-when-numbers-are-read-again) |
| What a button takes, and when it refuses | [§8](#8-what-the-buttons-delete) |
| Saved versions of mods that are gone | [§9](#9-saved-versions-without-a-mod) |
| The list of largest mods | [§10](#10-largest-mods) |

Not here: what each folder is for. That is in [`downloads.md`](downloads.md), [`applying-updates.md`](applying-updates.md) §5, [`metadata-schema.md`](metadata-schema.md), [`logging.md`](logging.md) and [`configuration.md`](configuration.md).

The code is in `services/storage/` and `screens/components/storage/`.

---

## 1. The six categories

| Category | Where | Measured by |
|---|---|---|
| Mods | `<modsPath>/<mod>/`, without the sidecar | A walk through the library |
| Covers & metadata | `<modsPath>/<mod>/.zenith/` | The same walk |
| Saved versions | `<appData>/backups/` | Adding up the manifests (§5) |
| Downloads | `<appData>/downloads/` | The size of each file |
| Logs | `<appData>/logs/` | The size of each file |
| Leftovers | `<appData>/mod_images/` and `<systemTemp>/zzz_archive_extract_*` | The size of each file, and a walk for each folder |

**No file is counted twice.** The sidecar is inside the mod's folder, so its size is taken off the folder's. Otherwise the parts would add up to more than the total. `StorageScanner` keeps the walk, so the second category that asks gets it for free.

## 2. Sizes are file lengths

**A size is the sum of the lengths of the files, and free space is what the system says. The two don't add up**, and on a compressed or copy-on-write drive they can be far apart. A snapshot there may cost almost nothing.

- **Nothing promises how much space a button frees**, also not its confirmation.
- **Afterwards the report gives the free space that was really gained**, on the drive with the app's data. When that can't be read or didn't grow, it gives the sum of the lengths.
- **A file with several hard links counts once for each.** Dart's `FileStat` has no link count, so this can't be fixed.

## 3. Nothing there, and couldn't look

**`StorageRead` keeps the two apart**: `ok`, `partial`, `unreadable`, `absent` and `notConfigured`. "0 B" next to Mods would read as "your mods are gone". A category that wasn't measured isn't drawn in the meter.

- **`partial` means that something couldn't be read**, so the number is a minimum and the section says "at least". The total is then a minimum as well.
- **The check before an import is stricter** (`ModManagerService._bytesUnder`): it answers null and not a smaller number. A total that misses a folder would allow a copy that fills the disk.

## 4. Measuring a folder

**`utils/directory_size.dart` is the one walk for everything that needs a size**, such as snapshots, the space checks before an import or an update, this section, and first run ([`first-run.md`](first-run.md) §5 and §6). The All mods table and this section's Mods each measure the whole library in one go, with `measureLibrarySync` ([`library-screen.md`](library-screen.md#16-the-all-mods-table) §16).

- **An error counts for one file or folder**, and doesn't stop the walk. A mod deleted meanwhile would otherwise end it, and half a total would look like the answer.
- **It never leaves the folder or goes round in circles.** A link is skipped, and each folder's real path is checked before going in. Mods are turned on with links, so following them could count a mod twice. A bind mount on Linux isn't noticed, and its files are counted.
- **It is synchronous and runs in an isolate.** An async walk would put hundreds of thousands of steps on the UI's isolate. `Isolate.run` can't be stopped, so there is no Cancel.
- **A mod's folder that is a link counts no bytes** and shows as "Linked elsewhere", never as 0 B.

## 5. Saved versions come from the manifests

**Each snapshot recorded its size when it was made, and those are added up.** Measuring gigabytes again would tell nothing new. The manifests also give the names and the number of versions.

- **The manifests themselves aren't counted**, and changing `<appData>/backups` by hand makes the number wrong.
- **A folder without a manifest isn't a snapshot**, and isn't in this number or in Manage. A delete or a capture that stopped halfway leaves one ([`applying-updates.md`](applying-updates.md) §5). It still takes space, and its mod still reads as having saved versions, since that check looks only at the folders' names. It goes with the mod's saved versions, or with the button of §9 when the mod is gone.

## 6. Free space

**The library is often on another disk than the app's data, so free space isn't a part of the meter.** With one drive there is one line, and with more there is a line for each, named after what is on it.

- **Two places with exactly the same free space count as one drive.** Dart has no way to tell on every system, and one line too few is better than an invented drive.
- **It is asked of the app data folder, the library and the temp folder.** For the app's data that is `<appData>` itself and not a folder in it, since Windows needs one that exists.

## 7. When numbers are read again

**Opening the section, or returning to the window while it is open, reads everything again except the library.** Going in and out mustn't measure gigabytes each time. Rescan does that, and says how long ago it was done.

- **The section says when the library has changed since**, by comparing the names of the folders it measured with the mods in the library. A link that leads nowhere doesn't count, as the library never has it.
- **The numbers outlive the page** (`storageCategoryProvider` isn't `autoDispose`). The section is thrown away when the user switches page, and a walk then still finishes and is there on return.
- **None of the providers that measure watches `libraryProvider`.** They live as long as the app, so every switch of a mod would start a walk through gigabytes, for a user who may never have opened Storage.

## 8. What the buttons delete

**`planReclaim` decides what may go and touches no disk**, so the rules can be tested without setting up a real race. `ReclaimService` lists and deletes. It also finds out what only the disk can tell: which partial downloads are broken or old, which images are still used, and whether the library can be read.

### What each button takes

| Button | Takes |
|---|---|
| Leftovers: Clean up | Images in `mod_images` that no mod uses, since the mod is gone or has its own sidecar, and folders that archives were unpacked to |
| Downloads: Clear | Finished archives, and partial downloads that are broken or untouched for a week |
| Logs: Clear | Every log but the running one |
| Saved versions: Manage, Clear versions of mods you no longer have | Saved versions without a mod (§9) |

- **The library and the sidecars aren't in the list of targets** (`ReclaimTarget`), so no button can reach them. Covers & metadata therefore has no Clear: a sidecar has the mod's origin and the user's own covers, which can't be fetched again.
- **A button touches only its own stores**, and the rules below hold whichever button asks.
- **Each asks first, and says what goes.** While one runs, the others can't be pressed, since a second would plan with files that the first is deleting.
- **One notification reports it**, with a line and a reason for each store that was left alone.
- **Logs keeps nothing but the running log.** The app already keeps only the last 7 by itself, so a Clear that kept some would often do nothing.

### Dead links are never deleted

**A link in ZZMI's mods folder whose target is missing isn't garbage, and the app never removes it or offers to, here or anywhere.** The library may be on a drive that isn't mounted, and the link works again when it is back. Removing it would lose the fact that the mod was on, for good.

Such a link changes only when the user turns on a mod of that name, gives that name to a mod that is on ([`library-screen.md`](library-screen.md) §10), or changes to a library that has that mod ([`configuration.md`](configuration.md#changing-the-mod-library)). The All mods table shows it, as Folder missing.

### Refused while something is running

**A finished archive looks the same as one that is about to be installed**, so a button refuses its whole target while anything could need it:

| Under way | Refused |
|---|---|
| A download that isn't finished with, also one that is waiting to be installed | Finished archives and partial downloads |
| An archive being unpacked (`UnpacksInFlight`), or a download being installed or updating a mod | Those, and the unpacked folders. An install or update uses its folder until it ends. A dropped archive isn't in the queue, so the queue alone isn't enough |
| A download waiting for an answer | Those, and the unpacked folders, which it holds as long as it waits ([`downloads.md`](downloads.md) §10) |

- **Choosing "only the files that no download needs" can't be done.** A download gets its final name when it lands, so nobody can tell whether `mod (2).rar` will be its.
- **A partial download looks safe and isn't.** A paused one can be older than a week and about to go on.
- **This is asked again right before deleting.** A new download is never held up for it: at worst, a file has to be downloaded again.

### Rules that prevent losing data

- **Old images and saved versions go only when the library could be read.** A mod without a sidecar still has its cover in `mod_images`, and saved versions belong to a mod by its `uid`. If the list were empty by mistake, all of them would look like nobody's.
  - **An unreadable library gives an empty list and no error.** So the app checks that a ZZMI folder is set, and that the library folder is set, exists and can be listed. It then reads the library anew. A folder that passes and is empty is believed, and then everything counts as nobody's.
  - **A link in the library to a missing folder refuses both.** That mod isn't in the list, and may come back with its drive. Names that start with `.` or `__` don't count.
- **Of the logs, only files with a log's name go**, and the [launch log](launch-game.md#the-launch-log) (`isClearableLog`). Users are sent to that folder, and may have put something of their own in it.
- **The running log never goes.** On Windows it can't be deleted. On Linux it can, and the app would go on writing into a file that nobody can find.
- **An unpacked folder goes only when nothing in it was written for an hour.** The folder's own date doesn't tell: it stands still while files are written deeper down. An hour, since a large archive can take that long, and a second copy of the app may be doing it. For a dropped archive this is also the only protection after the unpack, while the user answers its questions and it is copied.

**What is accepted:** a download that starts at just the wrong moment. No button touches the library or ZZMI's mods folder, and for all but saved versions the worst result is another download.

## 9. Saved versions without a mod

**When a mod is deleted outside the app, or its sidecar is, nothing else can reach its saved versions.** Their dialog opens from the mod, and there is none. The newest version of each mod is always kept, so they would stay and count towards the 5 GB limit forever.

**So a button deletes them, and only that button.** They are the only thing a button deletes that can't be fetched again, and the confirmation says so. A mod that was moved away and is put back after that has lost its history. That is accepted, since it takes three steps on purpose.

**Manage lists the saved versions per mod**, the largest first. Twenty are shown and the rest is one row, but every mod that the button would take is always listed.

- **A mod is marked as gone only once the library is read and measured**, since an empty list would mark them all. Without a ZZMI folder, or with a library that can't be listed, they are all marked, and the button refuses.
- **The button is there unless the library wasn't measured, or every saved version has its mod.** It can still refuse, for the reasons in §8.

**Deleting a mod without its snapshots leaves them here on purpose.** The `uid` stays in the folder in the trash, so putting it back brings its history back, until this button is pressed ([`deleting-mods.md`](deleting-mods.md) §4).

## 10. Largest mods

**The five mods that take the most: their installed files plus their saved versions**, without covers and metadata.

- **The two are joined by the `uid`**, so a mod without one has no saved versions.
- **A linked folder** shows "Linked elsewhere" and counts only its saved versions.
- **A mod that takes nothing isn't listed**, and without a measured library there is no list.
- **Pressing one opens its page** in the Library, or the Addons page for an addon ([`addons.md`](addons.md)).
