# Update runs

How updates are downloaded and written in the background, for many mods at once or just one: what happens in what order, what the app asks, what goes on at the same time and why, and what Undo, Skip, Try again and Cancel do.

| To read about | Go to |
|---|---|
| What a run is, and its steps | §1, §2 |
| Why nothing is confirmed per mod | §3 |
| How many things happen at once, and the measurement behind it | §4 |
| Rows, cards and the badge | §5, §10 |
| Questions to the user | §6 |
| Failures, Try again, Skip, Cancel | §7 |
| Undo | §8 |
| The code | §11 |
| What the user decided, and what isn't confirmed | §14 |
| What has never been checked | §15 |

Not here: what an update does to a folder ([`applying-updates.md`](applying-updates.md)), the update of an addon, which isn't part of a run ([`addons.md`](addons.md#3-the-jobs)), how a file is fetched and queued ([`downloads.md`](downloads.md)), and the notification stack ([`notifications.md`](notifications.md)). The board is `design/v3/boards/UpdateRunToasts.dc.html`. Where it and this doc differ, this doc wins and says why.

## 1. What a run is

**A run is the download jobs that one press puts in the queue**: Update N, one mod's Update, or Reinstall. It has no object of its own. The jobs are the run, and every surface reads the jobs.

**It works in the background.** The press closes its window, and the work goes on while the user does something else.

**It never starts by itself.** The user chose each mod and each file ([§3](#3-consent)). Updating without anyone asking stays refused ([`applying-updates.md`](applying-updates.md) §7).

A layer of a mod, its base or a patch on top, is in at most one job at a time. A job can write more than one folder:

- **One mod, one file** is the ordinary job.
- **Mods that share an archive** are one job, with one download, one unpack and one write per folder. Two transfers of one file would share a `.part` and corrupt it ([`downloads.md`](downloads.md) §7).
- **A base and a patch of one folder** are two jobs. The second waits for the first, since both write the same folder.

## 2. The phases, and what each means in the app

| Phase | Job state | What is happening |
|---|---|---|
| Waiting | `queued` | In line for a download, or held back ([§4.1](#41-the-model)). |
| Downloading | `running` | Bytes are arriving. There is no rate for the first second, so it reads "Connecting..." until there is one. |
| Checking | `downloaded`, then `updating` with the step `unpacking`, then `unpacked` | The archive is unpacked and compared with the folder, and then waits for its turn to be written. |
| Needs you | `waiting` | Only the user can answer what was found ([§6](#6-questions)). |
| Installing | `updating` with the step `writing` | The mod is turned off, its folder is saved as a snapshot and emptied but for the sidecar, the new files are copied in, a recorded patch is put back, and the mod is turned on again if it was on. Then old snapshots are pruned and the new origin is recorded. |
| Finished | `done` | `updated`, `patchAdded`, `reinstalled`, `skipped` or `undone`. The last two stay in the list as rows ([§9](#9-what-stays-in-the-list)). |

**No surface claims progress the app doesn't have.** The board shows a percentage for Installing, but the write copies a folder and reports nothing until it ends. So the app shows a moving bar and names the step that is true, which the applier reports as it passes: saving the snapshot, replacing the files, linking. Checking has no bar either.

- **"Linking it in" shows only for a mod that was on.** The board shows it for every mod, but a mod that is off has nothing to link.
- **The write's step is on the job** (`DownloadJob.writing`), and only the mod being written shows it.
- **An update can't be paused**, only cancelled (§14, item 12).

## 3. Consent

**A run applies each update without asking about it first.** The press, the file picked for each mod and the text beside the button are the consent. For a repair, the Reinstall card is.

What a confirmation per mod would say goes to one of three places:

| What it would say | Where it goes |
|---|---|
| The archive is locked, its folders don't tell which is the mod, it is shaped like a patch, or the folder holds a patch nothing records | **A question**, which stops that job ([§6](#6-questions)) |
| A snapshot is saved, everything in the folder is replaced, hand edits and rebound keys included | The text beside the Update button, or on the Reinstall card. A patch's update empties nothing, so it has its own line. |
| Which hotkeys changed, which folders of the archive weren't installed | The finished row ([§5](#5-the-surfaces)) |
| The old version is the way back | Undo on the finished row, and History |

**Why that is enough.** The argument against writing unattended is that the losses don't announce themselves ([`applying-updates.md`](applying-updates.md) §7). Here every case that can hurt a folder without the user noticing still stops and asks. Changed hotkeys show on the finished row, before the user finds out in the game. Undo sits on that same row, and the snapshot is always made.

A run nobody watches needs more safeguards than a write in front of the user. They are [§4.4](#44-what-must-be-true-before-a-run-goes-unwatched).

## 4. How many things happen at once

### 4.1 The model

**Three downloads, one unpack and one install at a time.** The numbers are constants in `queue_policy.dart`, with no setting.

| Stage | Limit | What it means |
|---|---|---|
| Download | **D = 3** | Update jobs downloading at once, in a pool of their own. Browse downloads keep their own two, so five connections at most, or six while a named base downloads ([`downloads.md`](downloads.md) §7). |
| Lookahead | **L = 3 archives or 1 GiB** | How far downloads may run ahead of the installs. One job is always admitted. |
| Unpack | **U = 1**, and one unpacked archive waiting | So the temp folder holds about two archives, however long the run. |
| Install | **I = 1** | One chain for the writes of runs and of Browse installs. |

U and I can't be raised by changing the constant: `DownloadQueueHost` runs one loop per lane and awaits each job.

**What the install chain doesn't cover.** A restore, a patch put in or taken out, a reorder of patches, Edit info, the library's own imports and a dropped patch's base write mod folders outside it. What protects a folder between those and a run is the skip described below. Whether prune needs a mutex is open.

#### Order

**Smallest file first**, by the size GameBanana lists, so the first mods are done within seconds and a 1.2 GB file doesn't hold up the rest. The files of one press are all in line before any starts (`enqueueUpdates`). A file that lists no size counts as 0.

- **A stalled download goes to the end of the line once**, keeping its partial file. A second stall fails it, since a dead file would otherwise go round for as long as the run lasts. Try again also sends a job to the end, and gives it a stall to spare: `deferred` and `stalled` are two flags.
- **The lookahead stops at the first job it refuses.** Behind it only stalled or retried jobs could still fit, and stopping keeps those from passing a large file for ever.
- **The unpack and install lanes take a job that has waited on a question first**, then the smaller, then the one asked for first. Between an update and a Browse install, size doesn't count.

#### What the lookahead counts

**An archive is ahead from the start of its download until its install ends**, or its job is skipped, failed or removed. That includes one waiting on a question. A download starts only while at most three are ahead, itself included, and their listed sizes come to at most 1 GiB (1024³ bytes).

- **One job is always admitted when nothing is ahead**, so a 1.2 GB file runs alone at the end.
- **One unanswered question keeps such a file out**, however small its own job, and everything sent to the end of the line waits behind it.
- **A job waiting for its folder isn't counted** (below), unless it waits on a question.

For five mods of 20, 40, 80, 200 and 300 MB: the first three download together. The 20 MB one lands first and is unpacked and installed while the others arrive. The 200 MB download starts once that install has ended, and the 300 MB one after the next. `test/download/queue_policy_test.dart` pins the definition.

#### One write at a time per folder

**A folder's jobs run one after the other, from the download on.** A job whose folder has an earlier job still going is passed over in line and takes no place. A press asks for its bases before its patches, so a base and a patch picked together are written base first.

- This costs the patch's download overlapping the base's write, and buys an order that can't deadlock.
- Rejected: holding the folder only from the unpack or the write. The smaller patch would download first and wait for its base. A 900 MB base and a 150 MB patch are over 1 GiB together, so the base would never be admitted.
- Rejected: only leaving held jobs out of the lookahead. Every patch of a long run would then download ahead of its base, without a limit.
- **A held job takes no place, even landed or unpacked.** This happens when a pick joins the file of an earlier job. The earlier job needs the places the held one would take.
- That earlier job may then be previewed while a later job writes its folder. It is safe only because I = 1: its own write starts later and previews again. With more than one install, the folder has to be held from the unpack too.

**A folder something else is writing is skipped, never waited for**, with the reason on its row. So an update can't land over a restore pressed while it queued.

- `whileWritingMod` is only a mark: a counter and a set of folder ids. It blocks no second writer, and not every writer is known to use it, so a run can't rely on it for its own order.
- The mark is checked for each folder immediately before its write, and once before the write stage. A job of several folders writes the free ones and leaves the marked ones out.

#### One job per file

**A pick joins the update job that is already fetching its file**, or that has landed and not been unpacked or waited on a question. A pick for a file further along, or that a Browse download is fetching, adds nothing.

- **An update and a reinstall never join**, since the job's kind would decide for both: the update would be refused, or the reinstall skipped as already updated.
- **A job of several folders has a result per mod**: written, skipped, refused or failed. A pick the archive's group doesn't list is refused, never dropped silently. The job as a whole is failed when any mod failed, else updated when any was written.

### 4.2 What is chosen, and what it rests on

**The network is the only slow and unpredictable stage, and only downloading different files at once gets around a slow server.** So downloads overlap and writes don't. The user confirmed the values (§14, F).

- **GameBanana's servers differ a lot.** A healthy one gave 12 to 22 MB/s and a degraded one 0.08 to 0.83 MB/s, which is up to 25 minutes for 1.24 GB. One server's speed swung tenfold within minutes. Four connections to one file on a degraded server got only about 2 MB/s.
- **A retry may land on another server or not.** The choice was fixed per file in one session and not in a later one.
- **Several transfers at once were never refused.** At three, four and six at once there was no 429 and no 5xx. Together they moved at most about 20 MB/s, and never less than the best of them alone. GameBanana publishes no limit, so these are samples.
- **The write is small.** In a run of ten mods on an SSD it took about 1% of the download time ([§4.5](#45-what-would-change-it)).
- **More unpacks or installs would buy little.** Installing is bound by the disk, and a zip is unpacked on one thread and wholly in memory. The median archive is 21.9 MB, p90 95.7 MB, p99 358.9 MB and the largest 1244.7 MB.
- **One install bounds the damage.** A killed app or a full disk leaves at most one folder half written.

Rejected:

- **One update at a time, downloading only the next one ahead**: it leaves the network idle behind a slow server, the one case where overlap pays.
- **Several installs at once**: more half-written folders after a crash, little gain on one disk, and not shown safe ([§4.3](#43-stage-by-stage-what-the-code-allows-today)).
- **A setting**: more to test and maintain, for values measured on one machine.

### 4.3 Stage by stage: what the code allows today

This is for anyone who wants to raise a limit. "At once" means two updates of two different mod folders.

**Safe at once:**

| Stage | Why |
|---|---|
| Download | The space check counts every transfer in flight (`_requireSpaceFor`). |
| Unpacking a 7z or rar | Each has its own folder and its own `7z` process. |
| The unpack's space check | It counts what the other unpacks still have to write, one check at a time (`unpacks_in_flight.dart`). |
| Preview | It only reads. |
| Taking a snapshot | One group per mod. A failed one deletes what it made, and one without a manifest isn't listed (`snapshot_service.dart`). |
| Emptying and copying | Inside that mod's own folder. |
| The write mark and the rescan | Counted per folder. A rescan during a scan joins it and walks once more. |
| The shader record | Its read and write are one step (`ShaderFixesService._serialised`). |
| `config.json` | One save at a time, written aside and renamed. |

**Not safe, or not shown to be:**

| Stage | What is true |
|---|---|
| Unpacking a zip | It is read whole into memory and decoded on the UI isolate. A second one gains no speed and doubles the memory. |
| Two installs in different folders | [`downloads.md`](downloads.md) §8 says they would race. That is stated, not shown. Unknown are the links in ZZMI's mods folder and One at a time's turn-offs with two writes at once, and the rescan ending on the right list. |
| Prune beside a snapshot being taken | By reading, it can't delete one being copied, since that has no manifest yet. But the 5 GB budget doesn't see it, so it can be over by that snapshot until the next prune. |
| Closing the app | A write still going 30 seconds after the close is killed. With more installs, more are killed. |
| Windows | Neither the queue nor turning off a mod whose files the game holds open has ever been run there. |

An update needs about twice the mod's size beyond the library, on up to three volumes: the archive in `<appData>/downloads`, the unpacked files in the temp folder and the snapshot in `<appData>/backups`.

**What would show two installs to be safe**, and it still needs a Windows session:

- two `UpdateApplier.apply` calls at once, checking both folders, snapshots, sidecars and the shader record;
- `prune()` while another mod's snapshot is being taken;
- two `activateMod` calls for one character with One at a time on;
- overlapping `whileWritingMod` calls.

### 4.4 What must be true before a run goes unwatched

Items 1 to 4 and 6 guard every write in the app. Item 5 is the run's own.

1. **No snapshot, no write.** A snapshot that won't fit refuses the write, with both figures (`SpaceShortfall`).
2. **A failed snapshot deletes what it made**, so a partial one can't be a mod's newest.
3. **The unpack's space check counts the other unpacks in flight.** Unpacked folders that wait are on the disk already, so the free space it reads has them taken off.
4. **Closing the app waits for the write in flight**, at most 30 seconds, and never for downloads or questions. An interrupted download resumes; a write killed part-way loses a folder. From the press on, no new write starts (`WritesInFlight.closing`).
5. **A failure every later job would share stops the run.** See below.
6. **`config.json` is written aside and renamed over the old one.**

**What stops the run:**

- too little space at the download, the unpack or the snapshot, or a download that can't write to the disk;
- a snapshot that can't be taken;
- a write that broke, even when the old files were put back, unless a file in use or one that may not be changed broke it;
- a write that couldn't be put back, whatever broke it;
- a record that couldn't be saved after the files went in;
- a write stage that threw, since how far it got isn't known.

Everything else is one mod's own and stops nothing: a stall, a file removed from GameBanana, a locked archive, one that isn't an archive, folders that can't be matched, a sidecar held open before the write.

**How a stop works.** It is set on every job of the run that hasn't ended (`DownloadJob.halt`), and each stage checks it before taking a job. A transfer or an unpack already going finishes and waits at the next stage. A job added or retried meanwhile is held too. Continue and Cancel all both lift it.

### 4.5 What would change it

| If this turns out true | Then |
|---|---|
| Installing takes at least half the download time on an SSD, and two installs pass the tests of §4.3 and a kill test | Two installs, for different folders |
| One download stream is far below the user's line | Four downloads |
| Three transfers at once are throttled | Back to two |
| Zips are unpacked off the UI isolate | A second unpack |
| On Windows, installs are bound by something other than the disk, such as antivirus scanning | More installs at once |
| A spinning disk struggles | One install is right |

**A fourth download needs L raised too.** A running download counts as ahead, so with L = 3 there are never more than three.

**The app logs how long each stage took** (`update stage ended`, [`logging.md`](logging.md)), so any real run is a new measurement.

**What was measured**, on 2026-11-29: one Linux machine with two NVMe SSDs on btrfs, 16 threads, 60 GB of RAM, and Wi-Fi through a WireGuard VPN.

- **Transfers at once**, outside the app, six files of 71 to 107 MB. One stream ran at 12 to 17 MB/s from a healthy server, 5.3 and 8.1 from a middling one and 0.25 to 0.8 from a degraded one. Three together moved 10.6, 20.1 and 19.5 MB/s in three rounds, and six moved 14.7. Each healthy stream lost speed beside the others: one file went from 14.8 MB/s alone to 5.2 among three.
- **The ceiling of about 20 MB/s is GameBanana's per client or the VPN's.** The line itself did 32 MB/s for one stream to another host, so this machine can't tell which.
- **A run of ten mods in the app**, a profile build, about 970 MB together. It took 1022 s, the last 8.4 minutes of them one 93 MB file at about 0.1 MB/s. Four of nine downloads landed on degraded servers. One failed without a response, and its Try again wrote the mod in 39 s.
- **By stage**: downloads 1905.5 s, unpacks and previews 14.0 s, writes 18.4 s. Counting only the five downloads from good servers, writes were 22% of the download time. The highest for one job was 41%: 8.3 s for 452 files after a 20.3 s download.
- **No job waited for the unpack or install lane.** The lookahead held six downloads back, about 14 s in all. No log line records that wait: it shows only as a download starting when an earlier write ends.
- **One span isn't logged**: the write stage reads and previews the folder again before its clock starts, 0.05 to 0.43 s per job.

These writes came from a warm cache on btrfs, where a copy may share blocks: a 778 MB snapshot took 0.40 s. On ext4, NTFS, a cold cache or a hard disk they can be several times slower.

**It changes no limit.** Writes are far below half the download time. A fourth download is ruled out by the ceiling, and going back to two wouldn't help, since three were never slower than the best one alone. The remaining conditions haven't been met.

### 4.6 What the limits do to the surfaces

- **Each downloading row has its own speed.** With three at once each is lower, and their sum is the line.
- **A waiting row says what it waits for**: its turn, an install, or the user's answers ([§10](#10-states-the-board-does-not-draw)).
- **The front card is the job furthest along**: installing, then unpacking, then the furthest download, then the first in line, and last the jobs a stop holds. The board ranks downloading above unpacking; the app doesn't, since an unpacking job is further along.

## 5. The surfaces

**Every surface reads the jobs, and none holds a copy.** What the Updates page shows for each status is [`library-screen.md`](library-screen.md) §17, and the Downloads panel is [`downloads.md`](downloads.md) §9 to §14.

**The Downloads panel.** Needs your attention has each question and each failed update, so a failed update isn't in Finished, where a failed download is. Updating has the live jobs in the order of work. Finished has the ended ones, with Undo.

**The sidebar.** The Downloads row's amber count is for jobs that need an answer, and its red one for failures. The board puts both in one amber count; the app's rule wins ([`downloads.md`](downloads.md) §14). The Updates row's count drops the moment a write removes a mod's update mark.

### Cards

**One deck holds a Working card per job**, separate from the Browse downloads' deck.

- **Every job that hasn't ended has a card, however long the run.** The deck is outside the stack's limit of 20, so its cards are never dropped and don't push others out ([`notifications.md`](notifications.md) §7).
- **A card the user hides stays hidden for that job.** The other jobs keep theirs.
- **Words about several jobs say "reinstall" only when all of them are reinstalls** (`onlyReinstalls`).

**Finished mods are counted on one card**, "3 mods updated", whose Show opens the Downloads panel. A patch put on top and a reinstall each have a counted card of their own, since "updated" would be wrong for both: a patch replaced no file, and a reinstall wrote the same one. `updateDoneRepeatOf` decides which card a mod is on, for the write and for its Undo.

**A failure has its own card**, with Try again where the rule offers it ([§7](#7-failure-try-again-skip-remove-from-the-list-cancel)).

- It goes once its job is no longer failed. One with Try again also goes once the rule no longer offers it, so no card has a button that does nothing. The panel's row still shows the failure.
- When a shared archive's download fails, each mod has a card, and Try again on any of them retries the whole job.

**All questions share one Needs you card**, for updates and installs together.

**A stopped run has one card, "Updates stopped"**, in place of the failure card of the mod that stopped it. It names the mod and why, and stays until the user closes it or the stop ends.

- When the stop ends and the user hasn't closed it, that mod's own failure card takes its place. Pressing the card's Continue isn't closing it. The host has to know that from the press: with reduced motion the card is already gone when it looks.
- Every other failed mod of that job keeps its own card.

**A long run takes few of the stack's slots**, since the deck, the questions and each kind of finished card are one slot each. The board folds the finished card first. The app keeps the stack's rule, oldest first ([`notifications.md`](notifications.md) §5): questions and errors are the ones that stay and can pile up.

### The finished row

**It says what the write did, and only what is true** (`UpdateFinishedFacts`), the same on the Updates page and in the panel:

- **The outcome.**
- **The snapshot it saved**, by the upload date of the old file, read from the mark the write removed. A patch put on top replaced no file, so it has no such line.
- **How many hotkeys changed**, opening a list of each one before and after. It is the only place the user finds out before the game does. For a file put into another mod it covers that mod's folder, and names it.
- **The folders of the archive nothing took.** This is worked out for the whole job, and the panel says it once. Worked out per mod, it would name a folder another mod of the job did take.

A mod that One at a time turned off during its write isn't mentioned: the write doesn't know whether the mod was on before, and the line could be false.

## 6. Questions

**A question is a decision only the user can make.** Nothing has been written while it waits: the folder is untouched, the mod stays on, and it isn't marked as being written.

| Question | Asked in |
|---|---|
| The archive's password | The password window ([`downloads.md`](downloads.md) §12), again after a wrong one |
| Which of the archive's folders is the mod: nothing is recorded and there are several, or the record no longer matches | The folders window |
| Which one folder is the patch: the file is for a patch, and its archive has several | The folders window, with one pick |
| Where a download shaped like a patch goes | The patch window |
| The folder holds a patch nothing records, which the update would remove | A small window, or Update anyway on the panel's row |

The same questions can come up again at the write ([below](#staleness-at-the-write)).

**A reinstall asks the same questions in its own words.** Everywhere else too, a reinstall says "reinstall" where an update would say "update".

### How questions queue

**A job that finds a question leaves the lanes and lets the others go on.** Questions wait in the order they were found. One window is open at a time, and the next one is offered on the Needs you card, never forced.

- **Closing a window leaves its question waiting.** Only Skip ends it.
- **After an answer the job goes ahead of those that haven't waited.** If it finds another question within 20 seconds, that window opens at once. Later than that it waits like any other: a window opening minutes after the answer would land over whatever the user went on to do.
- **An answer counts only for the question its window was opened for** (`UpdateWait.asking`, a number the queue gives each stop). If that one was answered or skipped elsewhere meanwhile, the answer is dropped.
- **A question in hand can't be opened twice.** From its press until its answer or Skip is stored, another press for it does nothing.
- **A window opens only if its question still waits once what it shows has been read.** An install's question blocks other windows during that reading, and an update's doesn't.
- **An answer is kept with the unpacked files, per mod** (`UpdateRunKept.answers`), so a later preview doesn't ask it again. A new question is still asked.

**A question is about one mod** (`UpdateWait.modId`). In a job of several, only that mod's row reads Needs you, and Skip skips only that mod. When no other mod is left the job ends, and each mod keeps its own reason. Skip on the password or the folders question ends the whole job: the password is about the archive, and the folders question is about the job's first mod, whose preview decides for all. Only the user's own Skip is logged as declining.

**Before a question opens, and before the unpack, the job checks whether the update was ignored or written meanwhile, or the mod became an addon** ([§10](#skip-reasons)). Such a mod is skipped and asks nothing. Its download isn't stopped, since the queue reads no sidecars.

Answer on the Needs you card opens the oldest question. For an install's "already installed" question it opens the Downloads panel, since answering from the card would install without the user reading that row.

### The patch question

**A file shaped like a patch is never written as a base update.** That write empties the folder first, so only the patch's files would be left (`test/update_applier_patch_shaped_wipe_test.dart`). Both answers place it as a patch layer instead (`applyPatchInto`):

- **Put it on top of this mod.** It is preselected, although a suggestion normally never is ([`patch-destinations.md`](patch-destinations.md) §3): the user picked this file for this mod, so it isn't a guess.
- **Add it to a different mod you have**, with nothing picked.

**On top of its own mod**, the base's record still names the old file, so the next check would offer the same file again. So the write also records on the base what Ignore would (`UpdateCheck.dismissableUpTo`).

- The value is taken from the check at the press (`UpdateMod.dismissUpTo`), so it can't dismiss more than Ignore would.
- `dismissalAfterTaking` doesn't work here: it returns null when the newest file is the one taken, which is the usual case.
- The patch layer records its own `dismissalAfterTaking`, like any layer written.
- `test/update_check_test.dart` covers what is offered after: not this file and nothing the check listed, but any base file published later.

**Into a different mod**, the other folder gets the layer and loses its verdict, which was about its old layers. The original mod is skipped, keeps its update and has nothing dismissed: a dismissal there would silence an update the user never took. If the other mod is in the same job, its own result stands.

**A folder takes one placement per job**, the first in the job's order. A second patch from the same page would cover half of the first and end the first one's Undo. So the later one writes nothing, and its mod is skipped and keeps its update. The same goes for a folder the job left broken. When it is the skipped mod's own folder, its row names whose write changed it (`UpdateModResult.changedBy`); otherwise it would read as if its own update went in.

**What can't be placed is refused, and nothing is written:**

- The folder has nothing the patch matches, or two places for one file. The mod the update was for fails.
- More than one of the archive's folders belongs in the mod. That isn't asked, since no answer could solve it, and placing only the first would drop the rest silently.

### The folders question

**Nothing is ticked for the user.** Folders have hints, such as having the mod's name or holding only images, but a hint ticks nothing: that would be a guess that writes. The ticked folders together replace what the mod has. An install's folders window ticks nothing either.

**For a patch's own update, only one folder can be picked**, and it replaces what the patch put in the mod. Two versions of a patch hold files of the same names, so the second would go over the first unseen.

- **It is asked at every update whose archive has several folders.** A patch's record doesn't say which folder it came from.
- **A folder of pictures counts as well.** Placed as the patch, it would take the patch's own files out, since the new version doesn't ship them.
- **A patch put in as several folders together can't be updated whole this way.** That is rare: it only happens with a base fetched along with the patch, or through Make this a patch for….

### While nobody is looking

**A waiting question keeps its place under the lookahead**, but doesn't hold the unpack lane. The mods behind it go on, except a later job of its own folder. With three questions waiting, or 1 GiB, no new download starts, so the user never finds more than that on return.

### Staleness at the write

**At the write, the job reads the mod again and previews against the folder as it is now**, since hours may have passed. A changed answer is a new question. A folder that is gone is skipped, and nothing is written.

### A restart

**The queue isn't saved, so a restart loses it**: the answers and the finished rows. A `.part` stays, and resumes if the file is asked for again within 7 days. Unpacked folders and finished archives are cleaned up later ([`downloads.md`](downloads.md) §10). Telling a half-written folder from a finished one after a crash would need a journal, which isn't designed.

## 7. Failure, Try again, Skip, Remove from the list, Cancel

**One mod failing doesn't stop the others**, unless every later job would fail the same way ([§4.4](#44-what-must-be-true-before-a-run-goes-unwatched)).

| Control | What it does | Where |
|---|---|---|
| Try again | Fetches the file again, at the end of the line | Failed downloads only: the panel's row, the Updates row, the card |
| Remove from the list | Takes the failed row away; nothing is undone | The panel's failed row |
| Skip | Writes nothing and leaves the update offered. It isn't Ignore, which the user does on purpose ([`update-checks.md`](update-checks.md) §4). When it ends the job, the archive and the unpacked files are deleted; otherwise they stay for the job's other mods | A question |
| Cancel | Takes a job out of the line, or stops its download and deletes the partial file | The panel's row |
| Cancel all | Cancels every job it can and ends a stop | The panel's Updating heading, with more than one live job or on a stopped run |
| Continue | Starts the jobs a stop holds | The Updating heading and the "Updates stopped" card |

**Try again follows one rule**, `offersTryAgain`, which every surface and the queue's own `retry` read:

- **Only when the download itself failed.** After that the file has arrived, and fetching it again changes nothing.
- **Not when GameBanana no longer has the file** (404 or 410). The app reads the mod's page again instead (`rereadGoneFilePage`), so the next Update offers what is there now.
- **Also after too little space or a rate limit** (429), since without the button the user would have to find the file again.
- **Not while another job fetches the same file.**
- **Not while another job of one of its folders hasn't ended**, earlier or later. A retried job keeps its place in the order asked for, so it would preview a folder a later job is writing.

**Continue doesn't restart the job that stopped the run.** That job has ended, and its download may be what filled the disk. It has its own Try again if the rule offers one.

**Cancel all does it in one step**, so no job is picked up on the way.

- Jobs that are unpacked and waiting, or waiting on a question, are cancelled and what they hold is deleted.
- **An unpack or a write in progress finishes.** The unpacked files are then deleted, and a write is kept. A failure of either stops nothing.
- **Such a job keeps its mod and its file until it ends** (`stopOnSettle`). Without that, Update N would offer the mod while its write still lands, and the row would lose that write's Undo. A new download of the file could be deleted by the old job's cleanup.

**The heading's count and its list differ on purpose.** The count includes jobs waiting on a question, since Cancel all stops them, and leaves out those it already reached. The list does the opposite: questions are drawn under Needs your attention, and a reached job is still working.

Closing the app ends the run; what it waits for is [§4.4](#44-what-must-be-true-before-a-run-goes-unwatched).

## 8. Undo

**Undo is on the finished row, and asks nothing**: the change is right there, and it saves a snapshot first, so an Undo can itself be undone from History.

**There are two kinds**, the same writes as History's Restore and Take out (`services/mod_rollback.dart`):

- **A restore of the snapshot**, for a base update, a reinstall, and a new version of a patch. It puts the old files and the old record back, and removes what was added since. Taking a patch's new version out instead would remove the old version with it.
- **Taking the patch out**, for every patch the run put on top as a new layer. It removes that layer by its `uid` and leaves the rest of the folder alone, so an earlier patch from the same page is back as it was. It also puts the dismissal of §6 back to what it was at the press (`UpdateMod.heldDismissedUntil`).

Further:

- **The update is offered again after an Undo.** The job kept the mark its write removed (`UpdateReport.removedMarks`) and puts it back, unless a check has stored a newer verdict since.
- **A job of several mods has one Undo per folder**, and none for all. That includes the written mods of a job that failed for another one.
- **A patch put into another mod** has its Undo on the row of the mod it was meant for.
- **The mod stays on or off as it is.**
- Finished cards count an undone mod off (`NotificationCenter.countDown`).

### When Undo is offered

**Only while nothing else has written the folder since.** A restore removes files added later, so after another write it would erase that work without a word. Then History is the way back.

One rule decides (`updateUndoProblem`, through `updateUndoProvider`), and all of these have to hold:

- the job is still in the list, and the mod isn't undone yet;
- nothing is writing the folder now;
- the folder is in the library under the same id, with the uid its snapshot was filed under;
- the folder's write counter (`modWritesStartedProvider`) is where the job's write left it;
- the job's snapshot is still there and is the folder's newest, with no other as new;
- the folder's snapshots have been read. While they are being read, Undo isn't offered.

**Every write takes the counter as it starts and keeps it** (`whileWritingModCounted`). Read when the stage ends, it would hide another write in between. With one count per folder, a later write of the same job would overwrite it. A write that started while another was running has no count, and so no Undo.

The counter catches every write that goes through `whileWritingMod`. The snapshot rule catches one that took a snapshot without it.

### The press

**The press checks the rule again**, from the disk and not from the cached lists: the folder, its uid, its snapshots. It marks the folder as being written before it reads, so no write slips in between, and takes its own mark off the counter.

**A press that can't go through reads "Couldn't undo", with why.** What the write did stays under it, so a changed hotkey is still visible.

- No card is raised, since the user is looking at the row.
- The press moved the counter, so Undo isn't offered again. History is the way.
- If another write is running on the folder, nothing is said and the row only loses Undo. A stored reason would stay long after that write has ended.
- A patch taken out only part-way still loses its record, so its update is offered again too, and the row says it stopped part-way.
- A rescan that fails after a restore that worked isn't a failure: the library is read again later.

After an Undo, a patch that went into another mod says it came out of that mod, never that this mod is back on its old file: this mod never changed.

## 9. What stays in the list

**A finished row stays until Clear finished or a restart.** A row that left by itself would take the only record of a failure, and the only Undo, with it. A cancelled job leaves; a skipped or undone one stays.

- **The Updates page keeps an updated mod's row** even though its update mark is gone. The sidebar's count drops at once.
- **Clear finished leaves failed updates.** Only Remove from the list takes those.
- **The Updates page's "2 of 3 updated" and its Clear finished leave reinstalls out.** A reinstall has a row there only when its mod also has an update, so the count could describe a row that isn't there. The panel lists and clears it.

### Pressing Update during a run

**It adds to the run.** Update N counts only the mods not in it yet, and one mod's Update can still be pressed.

- **A pick that adds nothing says why**, one Note per reason (`UpdateNotAdded`): already in the run, its file in another download, or its mod no longer in the library. One shared reason would be wrong for the most common case, a second press.
- **A later press comes after the earlier one**, even a base after its patch. The base's write puts the recorded patch back, so the folder comes out the same.

### Mods that share an archive

**The run writes only the mods the user picked.** Others from the same archive keep their update. A picked mod is refused when the file isn't what its folder is built on, when its folders no longer match, or when two mods claim one folder. One already on the picked file is skipped, not refused.

**The archive's whole group is checked even for a single mod.** A new release can put two mods' folders into one, and without the check the pressed mod would get both mods' files ([`applying-updates.md`](applying-updates.md) §4). It needs only the records, so the other mods' folders aren't read. A reinstall and a companion's write skip this check.

### One mod's Update, and Reinstall

**Both are a run of one**, through the same press as Update N.

- **An ignored update can still be installed from the update window.** The press carries the dismissal the layer held (`heldDismissedUntil`), so only an Ignore made *after* it skips the job. The window's own Ignore writes without a rescan, so its press uses what the window wrote and not the library's older copy.
- **A reinstall dismisses nothing.** Its job has no list of published files, and its write keeps the dismissal the layer has (`keepDismissal`). Otherwise, reinstalling a mod with an update waiting would ignore that update, or clear an Ignore the user made.
- **A reinstall whose layer now names another file is skipped.** Writing the pressed file would undo a restore or an update that landed while it waited.

**The named base isn't a job of a run** (`fetchNamedBase`): the base that a patch being installed names, or that Make this a patch for… installs. The user is waiting for it, so it has its own window and downloads in the foreground, past the download cap.

## 10. States the board does not draw

- **An unrecorded patch.** The question says that updating removes the patch from the folder, and not only that a saved copy has it.
- **An archive with no mod folder in it.** A failure, not a question: there is nothing to pick.
- **An unpack that fails.** The archive is kept and the row says where, so the user can unpack it by hand.
- **A write stopped before it changed anything**: no snapshot could be made, the sidecar is open elsewhere, a patch's folder can't be read whole, or an earlier reorder of the mod's patches still can't be finished. The row says nothing was changed. In the last case it says the mod is left off ([`applying-updates.md` §5](applying-updates.md#every-layers-own-version-is-kept-in-the-folder)).
- **A write that breaks.** The old files are put back at once ([`applying-updates.md`](applying-updates.md#a-write-that-breaks-is-rolled-back)). Only when that fails too is the mod left broken and off, with Restore on its row and card. Once the mod is whole again by any route, nothing calls it broken any more (`DownloadQueue.markMended`).
- **The files went in and the record didn't.** The run stops, and the mod keeps its update.
- **How to fix it** opens [`cant-save-a-mod.md`](cant-save-a-mod.md) for what the user has to clear: a full drive, a file open elsewhere, a sidecar that can't be changed, a record that wasn't saved. A card holds two buttons, so it takes the place of Open Downloads there.
- **A stopped run.** Each held row names the mod that stopped it. The reason alone would read as the row's own. When a write stage threw, that is the mod it was writing; when the whole job failed, the job's first mod.
- **A job held by the lookahead** says whether it waits for an install or for the user's answers. The second is when every job ahead of it waits on a question, so nothing moves until the user answers.
- **A shared archive** is one row in the panel. Once it has ended, it has a line per mod, with that mod's result and Undo.

### Skip reasons

**Every skip says why.** The write first compares the mod's verdict and sidecar with what the press saw:

| Reason | When |
|---|---|
| Skipped by the user | Skip on its question |
| Ignored meanwhile | A dismissal written or raised since the press covers the picked file |
| Already updated | The layer now names the picked file, or names another file than at the press and nothing offers the update any more. So an older file isn't written over a newer one. |
| Already updated along with another mod | Another job of the run wrote it |
| Being changed | Something else is writing the folder, or wrote it after the stage read it |
| No longer in the library, or renamed | Its uid is gone, or under another folder name |
| Patch added to another mod | The user's answer (§6) |
| Already changed by this update | The one-placement rule (§6) |
| An addon now | The mod was moved to the addons since the press. Only the Addons page writes an addon, since it puts the addon's settings back. The job's other mods are still written. |
| The patch was going into an addon | The mod the user chose in §6 became an addon since. The update stays. |
| Its file changed | A reinstall whose layer names another file than at the press. For a reinstall this replaces Ignored meanwhile and Already updated; the other reasons apply to it too. |

**A layer whose record hasn't changed is written even without a verdict**: a base written earlier in the run drops the verdict of the whole folder, its patch's included.

**Where a reason is read.** No skip raises a card. The Downloads panel always has it, on a line per mod. The Updates page has it only while the mod is still listed there: an ignored, updated, removed or renamed mod, and one that is an addon now, has left that list. A mod skipped at its own question keeps that reason, whatever happens to the rest of its job.

### The space warning

**The Update N list warns when the picks may not fit.** It disables nothing, since the exact need isn't known before the unpack, where the real checks are.

- **The need** is a snapshot of every picked folder, plus the archives that can wait at once: the three largest files up to 1 GiB, or the largest alone if it is bigger. Those are the lookahead's own constants. A file shared by several picks counts once.
- **The free space** is that of the app's data folder, where both land. The temp folder and the library may be on other drives and aren't read, which is why it says "may".
- It is read once, as the list opens (`update_space.dart`). Until then, or if it can't be read, nothing is said.
- One mod's Update and Reinstall have no warning: their one file is checked a moment later.

## 11. Architecture

**The state is the queue's list of jobs**, with the intent `DownloadIntent.update`. Its task (`UpdateTask`, `services/download/update_job.dart`) has the mods it writes, what each layer's record held at the press, and the published files. Failures, skip reasons and questions are typed values. Their words are in one place, `screens/components/update_run_words.dart`, which also decides a job's phase (`updatePhaseOf`).

**The work is done by `DownloadQueueHost`**, above the page switcher and below the `Navigator`. Nothing that outlives a press belongs to a page.

**An update has three parts**, like an install:

1. **`prepareUpdate`** (`update_prepare.dart`), in the unpack lane, unpacks and previews. It returns what has to be asked and never asks. With `unpacked:` it previews again without unpacking.
2. **The answer** (`answerUpdate`), from a window the host opens.
3. **`writeUpdate`** (`update_write.dart`), in the install lane, writes and returns an `UpdateReport`. It asks `skipWhen` about each folder just before writing it.

None of them takes a `BuildContext` or says anything in words.

| Part | Where |
|---|---|
| The press: Update N, one mod's Update and Reinstall | `pressUpdates`, `enqueuePress` (`update_press.dart`) |
| The mods Update N offers | `modsToUpdateProvider` |
| The limits, and why a job is held | `queue_policy.dart`: `updateAdmissions`, `updateHolds`, `nextUpdateToUnpack`, `nextForInstallChain` |
| The queue's operations | `enqueueUpdates`, `settleUpdate`, `answerUpdate`, `skipUpdate`, `markUndone`, `markUndoFailed`, `continueUpdates`, `cancelAllUpdates` |
| What each control may do | `DownloadJob.cancellable`, `offersTryAgain`, `updateRunControls` |
| The two stages the host drives | `prepareUpdateJob`, `writeUpdateJob` (`update_run_stages.dart`) |
| Opening questions | `downloadQuestionsProvider` |
| Undo | `undoUpdate` (`update_undo_action.dart`), the rule in `update_undo.dart` |
| The write itself | `UpdateApplier` |

Rules the code relies on:

- **The admissions and the words on a waiting row read the same walk of the line** (`updateHolds`), so a row can't say "downloads next" for a job that is held back.
- **A layer is always a `DownloadKey`, never null for the base**, so a second press for a layer is recognised (`UpdateMod.sameLayerAs`).
- **The press is logged as the consent** (`update.run`, `update.reinstall`), with the number of picks left out.
- **A failure while the write stage is still reading is that job's own.** A throw from the write stops the run.
- **The placement of a patch checks for other writes against the count the job's own write took**, so its own write isn't mistaken for someone else's.
- **A job that only placed a patch in another mod still carries the report**, since Undo needs its snapshot and files (`UpdateStageSkipped.report`).
- **The host reads a job's result a moment after it ended**, since ending the job and attaching each mod's result are two steps.
- **A run's report also has what Undo needs** (`undo`, an `UpdateUndoRecord` per mod), which placements it made and which folders were left out. A named base's doesn't.

**What an ended job leaves on disk.** Its unpacked files and its archive are both deleted, with one exception: an archive that couldn't be unpacked is kept. A refusal for lack of space isn't that case, and its archive goes.

**Tests.** The host is tested with stand-in stages (`updatePreparer`, `updateWriter`; `test/update_run_host_test.dart`), the limits as pure functions (`test/download/queue_policy_test.dart`), the queue's operations in `test/download/update_run_queue_test.dart`, and the stages against real temp libraries (`test/update_run_stages_test.dart`).

## 14. Decisions settled and decisions not yet confirmed

### Settled by the user

A. **No confirmation per mod** ([§3](#3-consent)). The cases that lose something still ask.
B. **The limits are constants, with no setting.** A measured run may change one ([§4.5](#45-what-would-change-it)).
C. **The tracking dialog is independent of update runs.**
D. **Every job keeps its Working card**, outside the stack's limit ([§5](#5-the-surfaces)).
E. **Cancel for one job is only in the Downloads panel**, not on the Updates row, as the board draws it.
F. **The values of [§4.1](#41-the-model)**, confirmed with the measurement of [§4.5](#45-what-would-change-it). Two installs at once stay a follow-up that needs Windows.

### Taken from the recommendation, not yet confirmed by the user

1. "Put it on top of this mod" is preselected, and records a dismissal on the base ([§6](#the-patch-question)).
2. What Undo does and when it is offered ([§8](#8-undo)).
3. One Needs you card for all questions, where the board has one each ([§5](#cards)).
4. One mod's Update and Reinstall are a run of one, and the named base isn't ([§9](#9-what-stays-in-the-list)).
5. An unrecorded patch is a question.
6. Update N can be pressed during a run.
7. Skip leaves the update offered, and isn't Ignore.
8. Closing the app waits for a write, with a limit ([§4.4](#44-what-must-be-true-before-a-run-goes-unwatched)).
9. Finished rows stay until Clear finished or a restart.
10. Mods of a shared archive that weren't picked aren't written.
11. A failure every job would share stops the run, with Continue and Cancel all.
12. Updates can't be paused. Pause is added only if it is wanted.

Everything else in this doc was decided while building it, and the user hasn't confirmed it either.

### The patch window during an install

These choices are the install's and not a run's, and the board draws none of them:

- With a mod in the library, it starts on "Add it to a mod you already have", with nothing picked.
- "Install it as a new mod, with the mod it patches" can't be confirmed until both that mod and one of its files are picked, since a patch is installed only over its base. The board has both picked already.
- A mod that can't take the patch is greyed with its reason.
- Hints such as "Same author" never reorder the list ([`patch-destinations.md`](patch-destinations.md) §3).

## 15. Not verified

**In the running app, one run has been seen**: ten mods on Linux, with nothing asked and nothing stopped, and one Try again ([§4.5](#45-what-would-change-it)). Everything else has run only in tests: the questions, a stopped run, Cancel all, Continue, the space warning, Undo, and one mod's Update and Reinstall.

Not checked at all:

- **Anything on Windows**: the queue, turning off a mod whose files are held open, and more than one transfer at once.
- **The app's window staying open while a write finishes, on Windows.** It works on Linux ([`downloads.md`](downloads.md) §10).
- **A patch put on top, against GameBanana's real pages**: what is offered afterwards is tested only on a made-up one.
- **Two writes at once** ([§4.3](#43-stage-by-stage-what-the-code-allows-today)), and prune beside a snapshot being taken.
- **The measurement on other machines**: a hard disk, a cold cache, a file system other than btrfs, or no VPN. GameBanana's behaviour rests on samples from a few sessions.
- **A write that lands between the write stage's check and a folder's write.** Only a race reaches it.
- **The space warning against a real free-space reading.** Its tests use a stand-in.
- **A reinstall through the host with its real stages**, and the named base outside widget tests.
- **A 7z in a run**, except one locked archive in the tests.
