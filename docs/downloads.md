# Downloads

How the app fetches mod archives, lines them up, asks what it needs to know before installing them, and shows all of it in the Downloads panel.

| To read about | Go to |
|---|---|
| The parts, and why a transfer runs on an isolate of its own | §1, §2 |
| Writing to disk, resuming, space checks, the timeout, hashing | §3 to §6 |
| The queue, and who finishes a download | §7, §8 |
| Files saved to the user's Downloads folder, and what is swept at launch | §8 |
| The wait window, the notification cards | §9 |
| Install questions, and closing the app during a write | §10 |
| Pause | §11 |
| Archives with a password | §12 |
| The panel's rows and the sidebar badge | §13, §14 |

Not here: GameBanana's side of a download ([`gamebanana-api.md`](gamebanana-api.md) §8), choosing a file in Browse ([`marketplace.md`](marketplace.md) §5), what an import asks and records ([`importing-mods.md`](importing-mods.md)), writing an update ([`applying-updates.md`](applying-updates.md)), and update runs ([`update-runs.md`](update-runs.md)).

A **named base** comes up often: when the user installs a patch, they can name the mod it patches, and the app downloads that mod too.

---

## 1. The shape

**Three parts, each knowing nothing of the one above it:**

| Part | What it does |
|---|---|
| `DownloadQueue` | Decides what runs, in which order, and keeps the state of every download (§7) |
| `DownloadService` | One transfer: space check, resuming, stall timeout, the final name. It returns a `DownloadHandle` with progress, the end result and `cancel()` |
| `DownloadPump` | Moves the bytes from the connection to the file |

**The pump works in two steps**, because the service has to judge the status and headers before a byte is written.

- `IsolateDownloadPump` is the real one, with one short-lived isolate per connection.
- `InlineDownloadPump` runs on the main isolate. Tests use it, and the app falls back to it when an isolate can't be started.

The code is in `services/download/`, apart from the JSON client, since a download needs streaming, byte ranges and backpressure.

## 2. The pump runs on a spawned isolate, and that is worth 3 → 17 MB/s

**On the main isolate a download can't go faster than about 3 MB/s, whatever the network.** That isolate also runs Flutter's UI, and each read from the connection costs about 2.3 ms there. Data comes in pieces of about 8 KB, which the app can't change. The app's own code is about 1% of that time, so there is nothing to speed up in it.

Measured and ruled out as causes: the backpressure pauses, hashing, debug or release, the file system, the `User-Agent`, and drawing frames. Windows should behave the same, but that is **inferred and not measured**.

### The measurements

Release build, GameBanana's servers, a 27 MB file (mod `700727`, file `1777422`), six rounds in changing order, timed from the first byte:

| What ran | Speed | ms per piece |
|---|---|---|
| `DownloadService`, **main isolate** | 2.84–2.97 MB/s | **2.62–2.74** |
| Only reading and writing, own isolate | 12.5–16.2 MB/s | 0.48–0.62 |
| The same with md5 and backpressure | 8.9–16.6 MB/s | 0.47–0.87 |
| `DownloadService`, **own isolate** | 8.5–14.2 MB/s | 0.55–0.91 |

- **The main isolate's speed hardly moves**, while the others vary by a factor of two. That steadiness shows a fixed cost and not a slow network.
- **The three other rows overlap**, so hashing, backpressure and the rest of the service cost nothing that can be measured.
- **About 5× is the fair figure for the transfer.** Fewer than about five rounds mislead, since servers vary.

### End to end a user sees less, and the difference is not ours

Each download first spends 0.73–0.98 s on connecting, through GameBanana's two redirects. For a 27 MB file the whole gain is then about 3.9×. For a 1.24 GB file the wait doesn't matter. Never compare a figure from the table with one that includes connecting.

### What the worker owns

**The isolate writes the file itself and reports only a byte count**, every 200 ms. Sending the data to the main isolate would bring back the cost this avoids, and still look right, since the file would be correct.

- **The stall timer restarts only when the count goes up**, because reports come in even when nothing moves.
- **It stops when the last byte is in**, before the file is flushed. Flushing a gigabyte takes time, and a finished download must not time out.

Rejected: collecting 1 MB blocks in the isolate and writing them on the main one. It gives most of the speed with less change, but replaces a proven way to slow the connection down with one of our own, which would fail unseen (§3).

## 3. Backpressure is load-bearing, and fails invisibly on fast storage

**The connection is paused until each piece is on disk.** Without that, everything a slow disk can't keep up with piles up in memory. A file can be 1.24 GB.

**On a fast disk a mistake here doesn't show.** At 20 MB/s memory use was the same with and without it (217 MB). With a disk slowed on purpose it grew by 57 MB without the pause and by 15 MB with it.

Both pumps use the same function for this (`pumpResponseToFile`). Stopping, errors and reports differ between them, so `test/download/pump_contract_test.dart` runs the same cases on both against a local server.

## 4. The transport and the resume policy

**Two settings in `IoDownloadTransport` must stay as they are:**

- `autoUncompress = false`, or the file length and every byte range are wrong.
- No `badCertificateCallback`. The isolate builds its own connection, so it can't be pointed at a test server with its own certificate. Its TLS is therefore untested, on purpose: a way around that check would be worse.

**`resume_policy.dart` decides whether a partial file can go on.** A `200` in answer to a request for the rest means **start over**. Adding it to the partial file would join two copies into a broken archive that still looks fine.

A partial file is `<name>.part` with a small record beside it. It is used only when that record has the same address and the size fits.

## 4.1 The space preflights

**Every write of an install is refused beforehand when it certainly won't fit.** There are three, often on three different drives: the download, the unpacking and the copy into the library. Writing over an installed mod has a fourth, its snapshot ([`applying-updates.md`](applying-updates.md) §5).

**A write is refused only on known numbers.** Refusing one that would have fit is worse than running out of space, so an unknown size or unknown free space skips the check.

### The transfer

**Checked before connecting**, so the user reads "2.1 GB needed, 700 MB free" while still looking at the button, and not a write error twenty minutes later. GameBanana's `_nFilesize` is exact to the byte. What a partial file already has is taken off.

**Other running transfers count too**, for what they still have to fetch. Two files of 900 MB each fit in 1 GB, and together they don't. So the figure in the message can be larger than the file.

**Free space comes from `PlatformService.freeSpaceBytes`**, since Dart has no call for it:

- Linux: `df -kP`, which also works with busybox and toybox.
- Windows: `GetDiskFreeSpaceExW`. No command there gives a usable number, and PowerShell would take half a second each time. It reads the space available to the user, which a disk quota can make smaller.

### The unpack

**The archive is unpacked into the system's temp folder, which on most Linux desktops is memory** (tmpfs). `ArchiveService.extractArchive` checks it, for updates too.

**The unpacked size is read from the archive without unpacking**: from a zip's own index (8 ms for 360 MB), or for a rar or 7z from 7-Zip's listing (`7z l -slt`, 2 ms). Only the plain `Size` field counts, since `Packed Size` and `Physical Size` are about the archive.

**An incomplete listing counts as an unknown size.** Cut off, it still parses and exits 0, and adds up to too little. So the reader says when it was cut off (`ProbeResult.truncated`), at 32 MB, more than any real mod needs.

**Other running unpacks count too** (`UnpacksInFlight`), as for transfers.

- What each still has to write is measured before the free space is read. Anything written in between is then counted twice, which errs towards refusing.
- Checks run one at a time, so two unpacks started together can't both pass on the same free space. This is covered by a test, and not tried in the running app or on Windows.
- Unpacked folders that are waiting aren't added, since they are already off the free space.

**A refusal writes nothing.** An install's archive stays until the next launch and the message says where, so the user can make room and drop it into the Library without downloading again. An update's archive is deleted ([`update-runs.md`](update-runs.md) §11).

**A failed unpack deletes the `zzz_archive_extract_*` folder it made.** A folder the caller passed in is left alone. After success the caller deletes that whole folder, and never just a mod folder's parent: an archive can hold `Mods/<mod>`, a level deeper.

### The copy into the library

**Checked before copying**, so a full drive never leaves half a mod that looks installed. The size is measured from the unpacked folders, and only from those that will be copied, since a mod the library already has is skipped.

**An import says why it installed nothing** (`ImportResult`). Only a real duplicate comes back without a failure. A full drive, a library that can't be written to and a missing library setting each have their own message. Reported as a duplicate, they would send the user looking for a mod that isn't there.

## 5. The timeout is a stall timeout, never a total duration

**A download stops only when no data comes in for 60 seconds, however long the whole of it takes** (`stallTimeout`). One from a slow server can rightly take 25 minutes. That is also why the panel shows a speed, which tells a slow download from a dead one, and lets the user cancel.

**A slow download isn't moved to another server, and no list of bad servers is kept.** Other servers did answer for the same file in two tests, at 0.45 to 18 MB/s ([`gamebanana-api.md`](gamebanana-api.md) §8), so it could work. Three things speak against it:

- A server's speed changes within minutes, so a list is soon wrong.
- That other servers have the file was seen for two files, and GameBanana doesn't promise it.
- It goes around GameBanana's own load balancing.

What helps is that other downloads go on beside a slow one (§7).

## 6. Hashing

**The md5 is worked out while downloading, at no cost**, or by reading the file once for an import by hand or a resumed download (`services/archive_hash.dart`). It is used to **recognise** an archive and says nothing about safety, so a match is never called "verified".

## 7. The queue

**`DownloadQueue` runs every transfer of a file from GameBanana, except ReShade's list of the UI**, and `queue_policy.dart` holds its rules as plain functions. It exists because a download can take 25 minutes, far too long to block the app.

**Two at a time, so that one slow file doesn't hold up the rest.** It isn't for speed: more connections to one file didn't make it faster. Each also costs an isolate. Trying again is no sure way to get another server.

| Kind | Limit |
|---|---|
| Installs and saved files | 2 at once (`kDownloadConcurrency`) |
| Update runs | 3 at once, in a pool of their own, and only while few enough are ahead ([`update-runs.md`](update-runs.md) §4.1) |
| A named base, an addon | Starts at once, even over the limit, and then counts towards the 2 |

So at most six connections, or eleven while all five addons are downloaded as well. A named base skips the line because the user is waiting for it in a window, and shouldn't wait for downloads it has nothing to do with. An addon's file ([`addons.md`](addons.md)) is at most a few hundred kilobytes.

**ReShade's downloads don't go through the queue**, the list included ([`reshade.md`](reshade.md#3-the-fixed-versions)). The queue is built on GameBanana's files, and most of these aren't. They use `DownloadService` directly, one after another, beside whatever the queue runs. They show on ReShade's card, and never in the Downloads panel.

**The same file is never downloaded twice at once** (`activeJobForFile`, by GameBanana file id). Two transfers would write to one `.part` and break it. `retry` checks this too, since a failed row stays in the list and the user may have pressed Download again meanwhile. Ended downloads don't count, so a new press after a failure works.

**The queue isn't saved.** Restored, it would start downloading at launch. The `.part` files stay, so asking for a file again goes on where it stopped.

Not verified: two large archives arriving during browsing, an install during another transfer, and anything on Windows.

## 8. Where a download ends, and who finishes it

**The queue only moves bytes. `DownloadQueueHost` does the rest**, since unpacking and reporting need translated text and dialogs. What happens is fixed when the user presses the button (`DownloadIntent`):

| Intent | Who finishes it |
|---|---|
| `install` | The host, through `dialogs/install_archive_flow.dart` (§10) |
| `keepArchive` | The host, which moves the file to the user's Downloads folder ([below](#a-file-the-user-asked-to-keep-goes-to-their-downloads-folder)) |
| `callerHandles` | The flow that waits for it: a named base's, `fetchNamedBase` (§13), or an addon's, `AddonFetch` |
| `update` | The host, through the update run's lanes ([`update-runs.md`](update-runs.md) §11) |

**Everything the install needs is stored with the job at that press**, since the page may be closed by the time the file is in: the file, the mod's page, the character and member to file it under, and Turn on after installing. Pressing Install or Save again on a paused file replaces the choices, and whether it installs or saves, since the last press is what the user wants (`pressedAgain`).

**The host sits above the pages, in `main.dart`.** Pages are thrown away when the user goes to another, and an install owned by Browse would stop there with the archive on disk. It must be *below* the `Navigator`, unlike `NotificationHost`, since a dialog needs one above it.

**A finished install settles its job even when the host is gone**, through the app's container. A job left at `installing` would block every later install and Storage's cleanup. Only Turn on after installing and the result card are skipped then.

**One install at a time.** Two would unpack and write into the library through the same service, and could race. An update's write takes the same slot. An install that waits for an answer gives it up. Turn on after installing is part of the install, and waits for a bulk action of the All mods table to end ([`marketplace.md`](marketplace.md) §5).

### The filename, and why it must not reach the mod

**A finished download never overwrites a file.** A taken name becomes `mod (2).rar`. The file already there may be waiting for its own install, which would then unpack the wrong archive.

**The mod is named after the name that was asked for** (`DownloadResult.requestedName`), and not the name on disk. An archive without a folder inside becomes a folder named after the archive, and would otherwise be called `mod (2)`. Cutting ` (2)` off again is no solution, since `Ellen (2024)` is a real name. A dropped archive keeps its own name.

### A file the user asked to keep goes to their Downloads folder

**Save to Downloads folder is for people who want the file itself**: to look inside, install it by hand, keep it or pass it on. All of that happens outside the app, so the file goes where a browser would put it, and the app never touches it again.

- **It downloads like any other and moves only when complete** (`saveArchiveTo`). When the folder is on another drive, a `.part` shows there during the copy. Closing the app waits for that.
- **It keeps the author's filename**, or gets `(2)` when that is taken.
- **The system says where the folder is** (`getSystemDownloadsPath`), so a moved or translated one is found. The Windows part hasn't been run on Windows.
- **Show in folder** opens the file manager with the file selected, or just the folder when that isn't possible.
- **If it can't be saved, the error says why**, and the app's copy is deleted. Rejected: a button to pick another folder. It is a second way for something rare, with errors of its own.

Rejected: asking for a folder every time, which most people would answer with Downloads; a setting, for a button used rarely; and a list of kept files in the app.

### Completed archives are swept at launch

**At launch the app deletes every complete archive in its own downloads folder** (`sweepCompleted`). Installing, cancelling and saving already remove theirs. What is left failed to unpack, waited for a password when the app closed, or was never installed.

**Launch is the only safe moment**, since nothing is queued or installing yet. Later it could delete the archive of a running install.

**`.part` files stay**, since they can be resumed. One not written to for 7 days goes at the first download of a later session (`sweep`).

An archive kept after a failed unpack is therefore gone after a restart. The message that names its place is right only for that session.

## 9. What the user sees

**Three places, each with its own question:**

| Place | Answers |
|---|---|
| The wait window | "You are waiting for this, and it is still going." Only for a named base |
| The notification card | "Something is happening in the background, and this is how far it is." |
| The panel | "What exactly, and let me change it." |

### The wait modal: one window from the press to the write

**One window covers a named base's download and its unpacking** (`ProgressModal`). A window that closes means "done". Closing after the download and opening something else seconds later would look like an interruption, and unpacking can take long.

- **The flow decides when it closes, and not the download** (`ProgressHold`). Only the flow knows when the next thing is ready to show.
- **While unpacking there is no Cancel and no percentage.** Unpacking can't be stopped halfway and doesn't report progress.

An install has no such window. It runs in the background, and a window opening minutes after the press would land over whatever the user is doing.

### The Working progress notification

**Every download in the queue has a card until it ends, and they share one place in the stack**, so five downloads don't push out an error. The deck, hiding and counting are in [`notifications.md`](notifications.md) §5 to §7, and an update run's cards in [`update-runs.md`](update-runs.md) §5. What the queue adds:

- **The title names the download and stays, and the body says which step it is on**, as the board draws it.
- **A card turns into its result as soon as that download ends**, without waiting for the others.
- **A failure, a warning and a question leave the deck** as cards of their own, since they have to be read.
- **A failed transfer offers Try again only while that works** (`offersTryAgain`), and always Open Downloads. The card with Try again goes when the row stops offering it.
- **Only a download that had a card gets a failure card.** A link that can't be read is reported by the button, and the failure of a named base or an addon by its own flow.
- **A cancelled or paused download takes its card away.**
- **No speed or time left on the card.** The panel has the speed.
- **Hiding a card hides the progress and never the result.** A hidden card isn't raised again by the next update.

### The panel

**The sidebar's Downloads row opens it**, since a download outlives the page it was started on.

- **Finished rows stay until they are cleared.** Otherwise the only record of a failure would disappear by itself.
- **An install failure says what failed in the install** (`InstallFailure`). "Download failed" would blame the part that worked.
- **`aggregateProgress` counts bytes and not files**, and shows no figure while a size is unknown.
- **Cancel deletes what it stops**: the partial file, the archive or the unpacked folders. The row goes without an error, so an error always means that something went wrong.
- **An install, or an update that is being unpacked or written, can't be cancelled.** The queue itself refuses, because cancelling deletes the archive that is being read.

## 10. Install questions wait in Downloads

**An install never opens a window by itself.** When it needs an answer it stops, waits in the panel under Needs your attention, and lets the next install go on. A window opening by itself would come minutes after the press, over something else, and hold up every other install.

**Four questions, asked in this order** (`InstallQuestion`):

| Question | When | Answered with |
|---|---|---|
| Password | The archive is encrypted, seen before anything is unpacked (§12) | Enter password |
| Already installed | The library has a mod from an archive with the same md5 | Install anyway, on the row itself |
| Several folders | More than one mod folder came out of the archive, or its only folder holds variants ([`importing-mods.md`](importing-mods.md#the-folders-question)). With an `.ini` beside the folders, the whole archive is one mod | Pick folders… |
| A patch | A folder looks like a patch for another mod (`scanPlannedMods`) | Choose… |

**Don't install ends any of them.** It deletes what was kept and removes the row. For a password the row has Open mod page instead, since authors put it there, and Don't install is in the window.

An update run's questions wait in the same group ([`update-runs.md`](update-runs.md) §6). Their "no" is Skip update, which keeps the row as skipped.

- **Already installed is asked and never decided.** Saying no for the user makes a download disappear, and installing the same archive again is a way to repair a mod. The words are "byte-identical", never "verified".
- **The folders window ticks nothing.** It says what each folder holds, and hints at one with only images. Several folders are each a mod by default, or one mod together, and the window also asks names and characters ([`importing-mods.md`](importing-mods.md) §1).
- **Versions of one patch can't be ticked together** (`patchVersionsOf`): when no folder in the archive has an `.ini`, folders that hold a file of the same name. One would overwrite the other.
- **A patch goes into a mod the user has, or becomes a new mod with its base named** ([`patch-destinations.md`](patch-destinations.md)). A patch is only installed over its base ([`origin-tracking.md`](origin-tracking.md) §10).
- **An answer that can't be carried out is asked again**, with the reason and the earlier answers filled in: the mod is gone, or the patch matches nothing in it or two places. Nothing has been installed then. A base downloaded for it is deleted, since the new answer may name another.

### Where the install splits

**Only the middle one of three steps asks anything:**

1. **Prepare**, in the install slot: unpack, then test for each question. The first one that applies stops the job at `waiting` and frees the slot.
2. **The answer**, in a window the host opens. Questions that follow from it are asked right away, since the user is there. After a password the archive has to be unpacked first, so a later question waits again.
3. **Finish**, in the slot, ahead of jobs that haven't waited: check the patch answers, download any named base, import, write the patches, turn on, and report. The answers are checked here because the library can change while a question waits.

**Closing a window without an answer leaves the question waiting.** It is neither a yes nor a no.

### What is kept, and when it goes

- **Waiting for a password keeps the archive**, since nothing is unpacked yet.
- **Any other question keeps the unpacked folders** and not the archive. On most Linux desktops they take up memory while they wait. Rejected: keeping the archive and unpacking again after the answer, which makes the user wait at the moment they act.
- **The temp folder goes when the job ends**, and stays when the finish asks again. `deleteExtraction` finds the `zzz_archive_extract_*` folder above the mod folders and deletes that.
- **Storage's cleanup leaves the temp folder alone while a job waits, installs or updates**, with a reason of its own for a waiting one. Its folder can be older than the cleanup's one-hour limit ([`disk-usage.md`](disk-usage.md) §8).
- **Closing the app loses waiting jobs and their answers**, without asking. The archive goes at the next launch (§8), and unpacked folders go with Storage's cleanup.

**Closing the app waits up to 30 seconds for a write to finish** (`WritesInFlight`, `kCloseWaitForWrites`). A stopped download can be resumed, and a stopped write leaves a broken mod.

| Waited for | Not waited for |
|---|---|
| Everything through `whileWritingMod`: updates, reinstalls, restores, patches, Edit info, Ignore, tracking | Turning a mod on or off, renaming, deleting |
| Imports, and what is filled in from the mod's page after one | A character, favourite, tag or note changed outside Edit info |
| Recording and pruning snapshots, and recording a new folder as a patch | What a library scan writes by itself |
| Saving a file to the Downloads folder | Page titles saved by a check, except the update dialog's own |

- **No new write starts after that** (`WritesInFlight.close`), but a running one can finish all its steps. The queue takes on no new install or update either.
- **An install already running goes on, and can't start a new write**, unless it was started from inside a running one.
- **The window stays open and takes no input.** After half a second it says that the app is finishing up (`ClosingCover`). There is no "Close anyway", which would leave a broken mod.
- **Writing the last log lines gets 250 ms**, so a drive that hangs can't keep the app open.

This works in the running app on Linux and hasn't been tried on Windows.

### The drop asks directly

**A dropped or pasted mod asks its questions in windows right away**, since the user is there. It uses the same windows for folders, patches and passwords (`_importModsFromFolders` in `mods_screen.dart`).

- **Passwords come first**, for every locked archive, before anything is unpacked. Declining one leaves that archive out, and so does a no to "already installed".
- **Closing the folders window ends the whole import**, since there is no row to come back to.
- **Each archive is listed once**, and the listing goes on to the unpack (`listArchive`, `extractArchive(listing:)`). It is listed again with its password only when the first listing couldn't read it, as with encrypted file names.
- **After the user declined, there is no "Nothing to import".** They know.
- **A patch answer that can't be carried out opens the window again** before anything is copied. If the window can't be shown any more, the patches are left out, that is said, and the rest is installed.

**A named base asks for its password over its wait window.** Don't install, or closing that window, ends the download. Open mod page also closes the windows and goes to Browse. If another download is fetching the same file, it says "Already downloading": that job deletes the archive when it is done.

## 11. Pause

**Pause stops the transfer and keeps the partial file. Resume goes on from there**, through the resume rules of §4.

- **Only installs and saved files can be paused.** A named base has a window with Cancel, and an update and an addon have Cancel only ([`update-runs.md`](update-runs.md) §2).
- **The slot is freed**, and Resume puts the download first in line.
- **A download whose last byte comes in as Pause is pressed just finishes.**
- **Resume waits until the stop is done**, or two transfers would write to one `.part`. The queue also listens only to the job's current transfer, so the last reports of the old one can't overwrite the new.
- **A resumed file is hashed by reading it again**, since the md5 of the first part is lost.
- **Its card goes, and Resume brings one back.** A spinner would claim that work is going on.
- **The sidebar still counts it**, and Storage's cleanup leaves its partial alone.
- **After closing the app, the partial stays for 7 days** from its last write. Asking for the same file goes on from it.

Rejected: keeping the connection open while paused. It holds the connection and its isolate, the stall timer would have to stop, and the server closes it at some point anyway.

## 12. Archive passwords

### What 7-Zip and `package:archive` do with one

Measured with 7-Zip 26.04 on Linux, run from Dart the way the app does, and with `package:archive` 4.8.3, on archives made by 7-Zip.

**Unpacking with 7-Zip** (`7z x`, with its input closed). Plain archives exit 0 in every case:

| Archive | No `-p` | Right password | Wrong or empty password |
|---|---|---|---|
| 7z, contents encrypted | **255**, nothing written | 0 | **2**, nothing written |
| 7z, file names encrypted too | **255**, nothing written | 0 | **2**, `Cannot open encrypted archive` |
| zip, ZipCrypto or AES | **255**, an empty file left behind | 0 | **2**, every file left empty |

**Listing with 7-Zip** (`7z l -slt`):

| Archive | Input open | Input closed | Empty `-p` |
|---|---|---|---|
| Plain | 0, `Encrypted = -` | 0 | 0 |
| 7z contents encrypted, or a zip | 0, `Encrypted = +` | 0, the same | 0, the same |
| 7z, file names encrypted | **hangs until the 10 s timeout** | **255**, in 2 ms | **2** |
| Damaged, or not an archive | not run | not run | **2** |

With the right password, a 7z with encrypted file names lists normally.

**`package:archive` lists and unpacks an encrypted zip:**

- The size is in the list, and bit 0 of each file's flags says that it is encrypted.
- ZipCrypto and AES both unpack with the right password. A wrong or missing one throws a `FormatException`.

**A `ProcessException` prints the whole command line, password included.**

Not measured: rar, passwords outside ASCII, and anything on Windows, where arguments are quoted differently.

### Detecting one

- **7z and rar: by the listing the space check already runs.** Exit 0 with an `Encrypted = +` means the files are locked, and 255 means the names are too. Exit 2 means the file can't be opened, which is an ordinary failure. Only codes and one field are used, and not 7-Zip's English. Rar should work the same, which is unmeasured.
- **Zip: by the flag in its own index**, without 7-Zip.
- **If the listing said nothing, an unpack that exits 255** needs a password too.
- **`ProcessProbe` closes the input of every program it runs.** Left open, a program that asks for something hangs until the timeout.
- **An encrypted zip is unpacked by 7-Zip.** Without 7-Zip it fails like a rar, with a message that names 7-Zip. `package:archive` could unpack it too, and isn't used for it: every locked archive then takes one path, with one set of exit codes to tell a wrong password from a damaged file.

### Asking for it

- **What is typed stays visible.** The password is copied from a public page, so seeing a typo matters more than hiding it.
- **Open mod page leaves the question waiting**, so the user can fetch the password and come back.
- **The password is tried in the install slot, after the window has closed.** For most archives only the unpack tells whether it is right, and that takes as long as the archive is large.

### Passing it to 7-Zip

- **As `-p<password>`, one argument, without a shell.** A wrong one then exits at once. Other users of the computer could see it in the process list. That costs nothing, since it is printed on the mod's page. Rejected: typing it into 7-Zip's input. That works, but depends on 7-Zip asking exactly once, and can hang like the listing above.
- **An archive with encrypted names is listed again with the password**, so the space check has a size and a wrong password is found before anything is written.
- **The password never reaches the log.** The log's own filter can't recognise one ([`logging.md`](logging.md) §5). So the arguments are never logged, and a `ProcessException` is caught at the call, which logs only its message and code. The log says `password: true`.

### A wrong one, and never storing it

- **A wrong password asks again and keeps the archive.** Each try unpacks into a new folder, since a zip leaves empty files behind. 7-Zip can't tell a wrong password from a damaged archive, so the row only says that the password didn't open it.
- **A password is never saved.** It is on the job until its unpack ends, whatever comes of that (`dropPassword`). Rejected: remembering it per mod. That saves one paste and leaves a store of passwords the user never sees.

## 13. The panel

**The panel opens over everything, dialogs included**, as a route on the root `Navigator`, with the title bar still usable. So Open Downloads on a card always shows it. A question opened from a row lands above it. Rejected: a menu beside the sidebar, which would open behind a dialog.

- **Show and Open mod page close it**, since they take the user elsewhere (`downloadsPanelCloseRequestProvider`).
- **Clear finished takes only the Finished group.** A failed update is under Needs your attention, and leaves with its own Remove from the list.

**Five groups, in this order, each shown only when it has rows:**

| Group | Holds |
|---|---|
| Needs your attention | Every question, and every failed update |
| Updating | The update run's live jobs, in the order of work, with Cancel all and Continue ([`update-runs.md`](update-runs.md) §4.6, §7). It stays without rows while it has one of those buttons |
| In progress | Everything else that has started. A paused download keeps its place, so Resume is where Pause was. It also stays here while a resumed one waits for a slot |
| Waiting | Downloads that haven't started |
| Finished | The rest, newest first, failed downloads included |

**What `rowActions` gives each row**, two controls at most:

| State | Controls |
|---|---|
| `queued` | Remove from queue |
| `running` | Pause and Cancel, or only Cancel for an update, a named base or an addon |
| `paused` | Resume, Cancel |
| `downloaded`, waiting for the install slot | Cancel |
| `waiting` | The answer, and Don't install or Skip update (§10) |
| `installing`, `updating` | None, as it can't be stopped safely. An update that is unpacked and waits to be written has Cancel |
| `done`, one mod installed | Turn on, or Show once it is on |
| `done`, several mods installed | None, since both are about one mod |
| `done`, a named base, an addon or a patch put into a mod | Show |
| `done`, a saved file | Show in folder |
| `failed` | Try again when that can work (`offersTryAgain`), else Remove from the list. An update has both when it can be tried again, and can also have Restore and How to fix it |

- **Try again is only for a failed transfer** whose file GameBanana still has and nothing else is fetching. When the install failed, the file was fine, and downloading it again changes nothing.
- **Turn on works like the Library's switch**, questions and refusals included ([`library-screen.md`](library-screen.md) §10). It isn't offered while the mod is being written.
- **The row names the file and the author's variant text**, since two files of one mod have the same title.
- **"for Ellen Joe" is only shown for a character** while downloading. Once installed, the row always says where the mod is filed, Unassigned included, since that is where to look for it.
- **The picture is the mod page's**, or the mod's own cover for an update. One the content filter would hide is blurred, since the user asked for this mod.
- **A patch put into a mod the user has is filed where that mod is**, whatever character its own page names. When no patch of the download went in, the download failed: its card says why, and its row has the card's title.
- **A cancelled or declined download leaves the list**, and a failure stays, since it has something to tell.

**Different from the board, on purpose:** both sizes have their unit ("900 KB of 1.2 GB"), since they can differ, and times read as in the rest of the app ("9 minutes ago").

### An update run's rows

**What a row says while it waits, works or has ended follows the rules of [`update-runs.md`](update-runs.md)**: its place in line (§4.6), the finished line (§5), questions (§6), failures (§7), Undo (§8) and skip reasons (§10). What is particular to the panel:

- **A held job says why it waits**: an install that has to finish first, the user's answers, or the reason the run stopped.
- **After Cancel all, a write that is still going says that it will finish.**
- **A job for several mods has a line for each**, with its own result and its own Undo, since each folder has its own snapshot. There is no Undo for the whole job.
- **Finished rows have Undo and no Show.**

### The named base's download

**A named base stays in the panel until its write has ended**, and not just its download, since the user can still say no. The panel is the record of what changed this session. A base is downloaded this way for a patch that is installed or dropped, and for Make this a patch for….

- **When its bytes are in, it goes to `updating`**, and the flow reports its steps.
- **Every way out ends the job** (`FetchedBase.end`): installed, removed when the user said no, or failed with the flow's own message.
- **A failure has no Try again**, since the flow that would use the file has ended.

Rejected: leaving it out of the panel. Other rows would then wait for a download nobody can see.

## 14. The sidebar badge

**One badge at a time, the first that applies:**

1. **Downloads waiting for an answer**: an amber count. Only this one needs the user.
2. **Downloads going on or waiting for a slot, paused ones included**: a plain count.
3. **Failed downloads**: a red count, until they are cleared.

- **A failure comes after the running count**, since it already has a card that stays. Once nothing runs, the badge keeps it findable.
- **Update jobs count in the same way.** The board puts questions and failures in one amber count. Here amber only means that an answer is needed.
- Rejected: changing the row's icon to a warning. It can't say how many.
