# Mod origin tracking

How the app works out which mod page and which file a mod folder came from, how sure it is, and what it may do with each level of certainty.

| To read about | Go to |
|---|---|
| How sure the app can be, and what that allows | §1 |
| Which routes write an origin, and with what certainty | §2 |
| What is recovered for older mods, without asking | §3 |
| The card's badge and the Needs attention filter | §4 |
| The tracking dialog, and what each answer writes | §5 |
| Mark as current, for many mods at once | §6 |
| The tracking screen for the whole library | §7 |
| How an origin is written safely | §8 |
| "Do I already have this mod?" | §9 |
| A mod with patches: layers, order, adding, taking out, installing | §10 |

Not here: the fields on disk ([`metadata-schema.md`](metadata-schema.md#the-origin-block)), the description, pictures and tags an install fills in ([`metadata-autofill.md`](metadata-autofill.md)), how an update or a patch is written into a folder ([`applying-updates.md`](applying-updates.md)), and GameBanana's own API ([`gamebanana-api.md`](gamebanana-api.md)).

Two words used throughout: the **base** is the mod a folder is built on, and a **patch** is a second download put on top of it. Each is a **layer** of the folder's record.

---

## 1. Two axes: confidence and provenance

**Confidence is how sure the app is which remote file this is. Provenance is how the folder got here.** They are separate, because a hand-imported archive whose checksum matches a published one is known exactly, though the app never downloaded it.

Confidence, strongest first:

| Tier | Means | Reached by |
|---|---|---|
| `exact` | The app knows the file | A download, or an archive hash that matches a published checksum |
| `user` | The user said so | Confirming a page or picking a file |
| `inferred` | Worked out by the app | A link in `source_url`; for a file, one the tracking screen worked out and the user accepted ([§7](#7-the-bulk-resolution-pass)) |
| `assumed_latest` | "I don't know which, I got it around then" | That answer in the tracking dialog, or Mark as current |
| `unknown` | Nothing on record | A manual import; the default |

Provenance is `downloaded`, `imported_archive` or `imported_folder`.

- **Which mod and which file are separate questions**, each with its own confidence (`mod_id_confidence`, `version_confidence`). The page can often be read from an old link. The file almost never can, since the archive is deleted after unpacking.
- **A verdict speaks plainly only when both are `exact` or `user`.** Anything weaker may badge, suggest and ask, but an update found on it is only "possibly outdated" ([`update-checks.md`](update-checks.md#the-cap-that-confidence-imposes)).
- **`exact` is no licence to overwrite.** It says which file this is, and nothing about what else is in the folder. Updates are applied only when the user presses for it ([`applying-updates.md` §7](applying-updates.md#automatic-updating--considered-and-refused)).
- **Not knowing is a permanent state, and not a migration to finish.** Old libraries, dropped folders and mods from other sites are rightly untracked. So the state has its own badge, and settling it is always available instead of a one-time wizard.
- **The guessing can stay careful, since one update settles it.** A mod whose page is known becomes `exact` on both the first time it updates through the app.

---

## 2. Where an origin comes from

| Route | Writes | Confidence |
|---|---|---|
| **Download from Browse** | The page, the file, its version, label, name and upload date, `provenance: downloaded`, `archive_md5`, and `updates_dismissed_until` for a file below the newest its page offers | **`exact`** on both |
| **Install of an addon** ([`addons.md`](addons.md#3-the-jobs)) | The page, the file, its version, label, name and upload date, `provenance: downloaded` and `archive_md5` | **`exact`** on both |
| **Imported archive** | `provenance: imported_archive`, `ingest`, `installed_at`, `archive_md5` | `unknown` on both |
| **Imported folder** | `provenance: imported_folder`, `ingest`, `installed_at` | `unknown` on both |
| **Offline backfill** ([§3](#3-the-offline-backfill)) | `source`, `mod_id`, `installed_at` | `inferred` page, no file |
| **Tracking dialog** ([§5](#5-the-resolve-dialog)) | The page, the file or a date, or `tracking: "off"` | `user`, or `exact` on a hash match |
| **Applied update** | What a download writes, for the layer that was written ([`applying-updates.md`](applying-updates.md#after-a-successful-update)) | **`exact`** on both |

**A download is `exact` because nothing is guessed**: the user picked this file of this mod, and the app fetched that file id. An addon's file is picked by a fixed rule, and is just as certain.

**A manual import carries no remote identity.** It can still become `exact` later, when its `archive_md5` matches a file on the page the user names.

**An origin block that comes in with an imported folder is dropped.** A folder passed around on Discord brings someone else's claim about which page to check and which file to write over it. The description, pictures and tags are kept, since sharing those is what a sidecar is for ([`metadata-schema.md`](metadata-schema.md#the-origin-block)).

**`mod_id` is the only record of which mod a folder is, and every link is built from it** (`modPageUrl`).

- It is the **base's** id, since a patch doesn't change which mod the folder is. Where a screen lists the layers, each name links to its own layer's page, since an id is nothing a person can act on. The update dialogs open the page of the layer the update is about.
- A wrong page is corrected in the tracking dialog, so the update check follows. A second, editable link beside the id could disagree with it.
- **The old `source_url` key is read and never written.** It is the backfill's only input, and leaves a sidecar once the block names a mod ([`metadata-schema.md` §4.1](metadata-schema.md#41-a-key-that-is-only-read)).

---

## 3. The offline backfill

**For a mod from before the origin block, the app recovers the page from the link in its sidecar, and an install date from its files.** It runs during an ordinary library scan, with no request and no question ([`metadata-schema.md`](metadata-schema.md#the-migration-hook)). `services/origin_backfill.dart` decides, and `utils/install_date_proxy.dart` reads the folder.

- **It never replaces something better.** A page at `exact` or `user` stays. A weaker one came from this same link, so it follows the link when that changes. A Local mod is skipped: the user decided that, maybe because the link was wrong.
- **Pointing at another mod clears what described the old one**: the file, its version, label, name and date, the baseline date and the dismissal. Otherwise the block would say that mod B ships a file of mod A. `archive_md5` stays, since it is a fact about the archive and can be matched on the new page.
- **Nothing found means nothing written**, no empty origin block and no "already tried" mark. Trying again costs one string parse.

| Field | Value | Why |
|---|---|---|
| `source` | `gamebanana` | The only service the parser knows |
| `mod_id` | From `/mods/<id>` or `/mods/download/<id>` | A `/dl/<id>` link holds a file id, which is another number space |
| `mod_id_confidence` | `inferred` | The link was typed by hand and may be wrong |
| `installed_at` | The oldest file's date, with `installed_at_is_proxy: true` | See below |
| `provenance` | `imported_folder` | It isn't known, so it takes the weakest value. Nothing depends on it |
| The file and its version | **not written** | Nothing local is left to match. Folder names and `.ini` comments hold ZZMI and game versions that look like mod versions, and a wrong version is worse than none |
| `ingest.sibling_group` | **not written** | Can't be recovered, see below |

**The install date is a stand-in, and can be years too early.** A folder's own date moves with every `.ini` edit, which would hide updates, so the oldest file is the safest answer. The app's own `.zenith/` is left out. An import keeps each file's date from the archive, which the game's shader files need ([`shader-fixes.md`](shader-fixes.md) §1), so the oldest file often has the author's build date. Anything that compares dates has to read `installed_at_is_proxy`.

**It costs almost nothing, and only once per mod.** On a real library of 23 mods and 748 files, the first scan took 30 ms and later ones 7 ms. The folder is read only after a page was found. A folder that can't be written is remembered for the session, or it would be read again on every scan.

**It reads the sidecar again just before writing**, and adds only its own keys. Reading the folder takes time, and a scan runs after every toggle, so writing back the earlier copy could undo a description the user just saved.

**Known limit: mods from one archive can't be tied together afterwards.** Nothing on disk records it, so such a library gets no grouped updates and downloads a shared archive once per mod. Two mods with the same `mod_id` are common (twice in a 23-mod library) and must not be read as a group: that would write one mod's files over another ([`applying-updates.md` §4](applying-updates.md#one-archive-several-mods-one-download)).

---

## 4. The status slot and the "needs attention" filter

**One function turns an origin into the one thing a card may show** (`modOriginStatus`, `services/origin_status.dart`), and the Needs attention filter uses the same one, so the badge and the filter can't disagree. The badges themselves are in [`library-screen.md`](library-screen.md) §6.

| Status | When |
|---|---|
| `untracked` | No block, or no page |
| `secondIdentityUnknown` | A folder recorded as a patch, with no base named |
| `versionUnknown` | The page is known and the file isn't, for the base or for a patch with a page |
| `versionGuessed` | The base's file is at `assumed_latest` or `inferred` |
| `none` | The file is at `user` or `exact`, or the mod is Local |

**The badge speaks whenever tracking isn't complete, and louder when the user can fix it cheaply.**

- **Only `versionUnknown` and `secondIdentityUnknown` ask for something.** `assumed_latest` and `inferred` are answers the user already gave or accepted. Asking again would make the work impossible to finish.
- **`versionGuessed` is its own state** so that a mod waved through by Mark as current can be told from one whose file was picked. Only the date half has a badge. A worked-out file is one the user accepted, so the card says nothing, while the update check still words its findings more carefully ([`update-checks.md`](update-checks.md) §3).
- **The weak state is marked and never the strong one.** A mark for "properly linked" would grow to cover every card and then stay as noise. These marks shrink as the user works.
- **The grey badges differ in their words**, since shades of grey can't be told apart at that size or by everyone.
- **A Local mod never asks for anything.** Its `tracking: "off"` wins over every other fact in the block.
- **A page that is gone has no state, and nothing about it is stored.** The update check says so each time it asks. A stored mark would stay after a private page came back. A softhold is different: its files are public, and it is checked like any mod ([`update-checks.md`](update-checks.md#2-the-verdicts)).

**The filter keeps the three states the user can settle**: `untracked`, `versionUnknown` and `secondIdentityUnknown`.

- **Untracked mods are in, though their badge is quiet.** The badge asks how loud a card should be, and the filter asks what is still open. Without them, an old library would have an empty filter.
- **`versionGuessed` is out.** The count going down is how the user sees that Mark as current worked.

---

## 5. The resolve dialog

**What the backfill can't recover, the user settles in the tracking dialog**, one mod at a time (`screens/dialogs/resolve_origin_dialog.dart`, board `TrackingModal`). Two folders from one page each need their own visit. Doing many at once is the tracking screen's job ([§7](#7-the-bulk-resolution-pass)).

How the dialog behaves as a window is in [`library-screen.md`](library-screen.md) §14.

### The steps

1. **GameBanana page.** With no page, a search that starts with the folder's name and also takes a pasted link. With one, its address, Search instead, and a card with what the page has. A page that won't load says so, with Try again.
2. **Which file from that page is in this folder?** One pick, or "I don't know which file". The board draws ticks, but a layer records one file. A second file of the page goes in as a patch, in step 3. A file another layer already records is greyed with "Already in this folder".
3. **Patches in this folder**, for a folder whose page is known: the patches on top in their order, which the user can change ([§10](#the-order-of-the-patches)), and Add a patch from GameBanana ([§10](#adding-a-patch-by-hand)). It shows while the page loads and when it fails, since it reads only the record.

Under the steps are a download of the missing description, pictures and tags, off by default ([`metadata-autofill.md`](metadata-autofill.md)), and "Not from GameBanana, or it's my own".

**A folder recorded as a patch with no base** has a card in step 3 to name the mod it patches ([§10](#naming-what-a-patch-applies-to)). Adding another patch is disabled until then: the bottom layer is the base, so a layer put on top would make the first patch read as the base. Once a base is named, steps 1 and 2 are about the base. Step 3 lists the folder's own patch first, fixed in place, and offers "This is just one mod after all".

**Everything is one write, at Save or Start tracking**, the install date included. When none is on record, the dialog takes the oldest file's date ([§3](#3-the-offline-backfill)), since the backfill never reads a folder without a link. Cancel writes nothing.

- **Start tracking waits for step 2**, a file or "I don't know which file". A page alone gives the update check nothing to compare. A mod already tracked can save a new page alone, which clears the old page's file.
- **The button is live only when something differs from the record**, and the line beside it says what is still missing.
- **With no page loaded, Save writes step 3's changes only.**
- **With "This is just one mod after all" staged, steps 1 and 2 are locked** and go back to what is on record, since Save then writes only step 3. "Keep it" undoes it, and the user picks again.
- **A page that arrives after another was picked is ignored**, so its files are never listed or saved under the other page.
- **"Not from GameBanana" writes only `tracking: off`.** A Local mod's dialog shows only that and Track this mod again, and fetches nothing.

### What it says is already recorded

**The dialog says what is on record, and why each selected row is selected** (`summarizeOrigin()`). "On record" and a guess look different, since the doubt is never *that* a row is selected but what put it there. The recorded file comes before any suggestion.

- **A recorded date is quoted as the update check uses it**: the stored date, or the day the page was made if that is later ([`update-checks.md`](update-checks.md)). A new answer quotes the date it will record, never today's.
- **The record counts only while step 1 names its page.** After Search instead, the recorded file and date belong to another mod.

### What it is allowed to write

**What each answer may claim is decided in `services/origin_resolution.dart`**, apart from the dialog and with its own tests.

| Answer | Writes |
|---|---|
| Confirm or pick a page | `mod_id` at **`user`**. A *different* page clears the file, version, label, file name and date, the baseline date and the dismissal, and takes the new page's name. `archive_md5` and `files` stay, since they describe the files on disk |
| Pick a file | The file, version (`_sVersion`), label (`_sDescription`), name and upload date at **`user`**. It is **`exact`** when the archive's hash matches, or when this file was already recorded at `exact`. All five are replaced together, so an old variant's label never stands under a new file |
| "I don't know which file" | `assumed_latest` and a `baseline_remote_date`: the install date, or the day the page was made if later (`datedBaseline`). The file and what describes it are cleared, since the check reads a file before a date. `archive_md5` stays, but isn't matched for such a layer ([`update-checks.md`](update-checks.md#when-only-a-date-is-known)) |
| "Not from GameBanana, or it's my own" | `tracking: "off"`. The page stays, so turning it back on is an undo |

- **Picking the recorded file again never lowers its confidence.** The dialog selects that row itself, so pressing Save would otherwise turn a downloaded file from `exact` into `user`, and only a new download or a matching hash could bring `exact` back. It does raise a file from `inferred` to `user`, which is the confirmation that tier waits for.
- **It also keeps the recorded version and label when the page has lost them.** An author blanking the text doesn't change what the file was, and the check finds a deleted file's successor by its label ([`update-checks.md`](update-checks.md) §3).
- **Only a download or a matching hash gives `exact`.** The user saying yes is `user`.
- **A suggestion is shown with its reason and never selected.** Files are ranked by a matching hash, then a matching folder name, then the newest file that existed at the install. A file uploaded later can't be the installed one. Only two things start selected: a hash match, and the only file of a page.
- **Current and archived files are ranked together.** An old install is more often a superseded file (`rankResolveCandidates`).
- **The dialog reads the same record as the update check** (`Mod/Multi`), and shares its ten-minute cache, so opening one after the other costs no request ([`update-checks.md` §6](update-checks.md#6-where-a-result-lives-and-what-it-looks-like)). The full page is fetched only at Save, when the description and pictures are to be downloaded. If that fails, the answer is still saved.
- **The date is never before the day the page was made.** The install date can be years too early ([§3](#3-the-offline-backfill)). This is only a sanity floor and hides no false updates: every file is newer than its page. Mark as current doesn't apply it ([§6](#6-assume-current-in-bulk)).
- **"Not from GameBanana" writes an origin block even for a mod that had none**, with no page in it ([`metadata-schema.md`](metadata-schema.md#nothing-in-a-sidecar-that-says-nothing)). No block means "not looked at yet", which is what the user is switching off.
- **A pasted `/dl/` link can't name a mod**, since GameBanana doesn't say which mod a file id belongs to ([`gamebanana-api.md`](gamebanana-api.md#a-file-id-cannot-be-turned-back-into-a-mod-id)). The dialog says that, and doesn't search for the link as a name.
- **The search starts with the folder's name, with underscores as spaces** (`searchSeedFromName`), since `Ellen_Joe_Cheongsam` finds nothing. Hyphens, dots and version numbers stay, because page titles have them too.

---

## 6. "Assume current" in bulk

**Mark N as current gives "I got it around then" to many mods in one press**, for the ticked mods in the All mods table or the Updates page's list ([`library-screen.md`](library-screen.md) §9, §17). It makes **no requests**, and turns a library that could never report an update into one that can. `services/bulk_assume_current.dart` decides, and `assume_current_dialog.dart` confirms and writes.

- **It acts only on mods with a page on record.** Finding a page for the rest means matching a folder name against a search. A wrong match accepted in bulk would later let an update write another mod's files over this one. That stays one mod at a time, with the user's yes.
- **Each mod is checked again against the sidecar as it is at the write.** One that no longer asks "Which file?" is left alone. Otherwise a mod whose file was picked meanwhile would go from a known file back to a date. Pressing the button twice before the rescan meets the same check. That counts as declined and not as failed.
- **The confirmation lists every mod it will write, each with a tick.** The user has to have seen the set. It starts from the ticked rows the table shows, so a hidden mod is never written, and it names what it leaves alone and why.
- **A folder whose question is about another layer is left out** (`bulkAssumeCurrentEligible`): one with no base named, and one with a patch whose file is unknown. The date written is the base's. It would leave the question open, and could replace a known file with a date.
- **A mod with no install date is listed as skipped.** Every route that could work one out has already tried, so its folder has no files to read a date from.
- **The date isn't checked against the page's own date**, since that needs a request. The update check does it when it compares, and the confirmation says that the dates may be off.

On a copy of a real library (17 mods with a sidecar, 10 to write) the whole pass took 13 ms.

---

## 7. The bulk resolution pass

**After checking the whole library, one screen asks everything the check turned up** (`services/bulk_resolution.dart`, `bulk_resolution_dialog.dart`). It costs no request: the check has already fetched each mod's name and its whole file list, archived files included ([`update-checks.md` §5](update-checks.md#5-checking-the-whole-library)). That is also why there is no separate migration screen.

**It opens in two ways:**

- **By itself after a check of the whole library that the user pressed**, when there is a question to ask (`hasWork`). The check at startup never opens it. Mods without a page don't count, or a user who keeps a few untracked on purpose would get a window after every check.
- **From the Updates page**, with Pick the files one by one or Sort out tracking… ([`library-screen.md`](library-screen.md) §17). An untracked mod is then enough (`listsAnything`), since the button is on the card that lists them. It uses the records of the last check (`modUpdateRecordsProvider`, kept for the session). With none, or with nothing to show from them, it runs a check first, unless nothing in the library is tracked. Without this way in, closing the screen by accident would mean waiting for the next check.

**Both ways say the same thing.** The number of updates is that of the whole library. The "couldn't be checked" line counts each folder once, and includes pages that are gone: the check counts those as answered, so they would otherwise appear nowhere (`BulkResolutionPlan.goneIds`, `unreachable`).

### What each row may be asked

**One row per mod, with up to two questions**, and both answers are written in one call:

| Question | When | What ticking it writes |
|---|---|---|
| Is this the right page? | The page is below `user` | The page at `user` |
| Which file? | The file is `unknown` and the page has files | The file and what describes it, at the tier below |

**Rows are grouped by their first question**, the page before the file, and each mod appears once. On an old library nearly every mod has both questions, so a group per question would list everything twice.

**A mod whose page is gone gets no row.** There is no file list to pick from, and confirming a page nobody can read means nothing. Nothing is written about it, so it is asked again if the page returns.

**Untracked mods are never written in bulk**, for the reason in [§6](#6-assume-current-in-bulk). They are listed under their count, each with a Resolve… button that opens the tracking dialog:

- **One at a time, chosen by the user**, with no "next" and no "all". A queue would turn separate confirmations back into a bulk pass.
- **Saved as that dialog closes, and not by Apply.** The row says so, and the screen's Cancel then reads Close, since leaving undoes nothing.
- **Each press reads the mod from disk first**, since the screen's own copy is from when it opened.
- **A settled row stays**, marked done and without a button. A page, "Not from GameBanana" and a named base each settle it. It isn't checked for updates on the spot: checking again gives the same answer, and working it out from the records in hand would skip the release feeds that remove false updates.

### Nothing ticked is written until Apply

**The page starts unticked, and a worked-out file starts ticked.** The file is something the app can defend from the page in hand. The page came from a link somebody pasted, and only the user can say whether it is right. A tick already there would be a rubber stamp. Confirm all is there for someone who has read the list.

Writing the safe answers at once with an undo is rejected. The user pressed "check for updates", which says nothing about changing records, and a bulk write acts only on a set the user has seen ([§6](#6-assume-current-in-bulk)).

**Apply clears the check result of each mod it writes, unless that found an update.** The update dialog doesn't check again while a result is stored, so it would show an answer about the old record. A found update is kept: this screen never changes a mod's page, so the update is still real, and dropping it would remove its badge. The tracking dialog can change the page, so a save there always clears it.

### What the pass may answer by itself

**Two answers arrive ticked:**

- **A file whose checksum matches `archive_md5`**, written at `exact`.
- **The only file of a page, uploaded at or before the install**, written at **`inferred`**. The user agreed to a plan and didn't recognise a file, so its updates stay "possibly outdated".

**The install date matters there.** If a page's only file is newer than the install, the user's file was deleted and this one is certainly not it. Recording it would report an old mod as up to date.

**A matching folder name isn't enough.** It is shown as a suggestion with its reason. Whatever the user picks from the list is written at `user`.

### What confirms an identity, and what must not

**The tick confirms the page, and so does a file at `user` or `exact`.** Picking a file from this mod's own list says more than ticking its name, and a matching checksum is proof.

**A file at `inferred` doesn't.** The app ticked that one itself. If it confirmed the page, pressing Save with "is this the right page?" left unticked would still raise a pasted link to `user`, on the one screen where the user chose not to confirm it.

Reinstall is offered on such a mod all the same, since it waits for the user's yes and saves a copy first ([`applying-updates.md`](applying-updates.md) §6).

### Two things it re-checks, and one it does not

**Every answer is applied to the sidecar as it is at the write**, since the plan may be out of date:

- A worked-out file is dropped when a file was recorded meanwhile.
- A mod given another page meanwhile drops the whole row.
- **A dropped file doesn't drop the confirmed page.** They are separate answers.

### The comparison is name to name

**There is no picture beside the page's name**, because the app couldn't tell which ones to blur. `Mod/Multi` doesn't return the content rating ([`gamebanana-api.md`](gamebanana-api.md#bulk--modmulti)). The one hint, a ready-made blurred copy, is missing on a mod whose own page says `hide` (541825, in a 57-mod library). A wrong link shows in the names anyway, and every row links to the page.

### Cost, measured on a real library

For 57 mods, with one request of 111 KB:

- **As the library is, all settled:** no rows, in 0.4 ms, and the screen doesn't open.
- **The same library without its answers, as an old one would be:** 57 rows in 2.8 ms. For 24 of them the file was already worked out, and 33 needed a pick.

---

## 8. The write path

**An answer changes the block and never replaces it** (`ModMetadataRepository.updateOrigin`), so the archive's hash, the layout and the provenance survive. Only an install replaces it (`recordOrigin`).

**The change is made to the sidecar as it is on disk at that moment**, and not to the copy the dialog opened with. A dialog waits on a page and then on a person, and the sidecar can change meanwhile. A change that no longer makes sense returns null, and nothing is written.

**The answer is one of four** (`OriginWriteResult`): `written`, `declined`, `folderMissing` or `writeFailed`. The user is told which, since "your tracking changed while this dialog was open" and "the folder may be read-only" need different things from them. Nothing tries a failed write again. Every surface writes through the same `OriginWriter`, so tests can pass a function instead of a library.

**A change to the layers is made only on the layers the dialog opened on.** A patch installed meanwhile would otherwise be recorded twice, or be replaced by the base that was meant to go under it.

---

## 9. Reading it back: the installed-mods index

**`services/installed_mods_index.dart` answers "do I already have this mod, or this file?"** from the scanned library, with no request and no disk access. It has three keys, because they answer three questions:

| Key | Question | Where it shows |
|---|---|---|
| `mod_id` | Is this mod in my library, maybe as another file? | The badge on a Browse card, the notice on its page |
| `file_id` | Is this the very file I installed? | The row in the file list |
| `archive_md5` | Was my archive the same, byte for byte? | The row in the file list, and the check for importing something twice |

- **Every lookup returns all matching folders.** One page as two folders is common. It doesn't make them a group ([§3](#3-the-offline-backfill)).
- **A Local mod is left out by page and file, and kept by hash.** Its page may be wrong, so it mustn't badge someone else's mod. Its hash is a fact about the archive.
- **A file match and a hash match are worded differently.** The first says what was installed, and the second only that the bytes are the same.
- **Every layer is indexed**, so a patch's own page also shows that the user has it.

**Nothing may count on file knowledge being there.** In a real 23-mod library every mod had a `mod_id` from its link, and none had a `file_id` or an `archive_md5`. Those come only from installs by the app or from the user's answers.

---

## 10. A folder that holds two downloads

**A folder with a patch in it is recorded as a stack, `origin.downloads`, bottom first.** The first layer is what the folder is, and each one above is written over what is below it. **A layer's place is its role**, so nothing else has to say which one is the patch.

There is no limit on the number of patches.

**A folder never holds two independent mods.** They would share one on/off state, one snapshot and one set of `.ini` files, and two downloads that don't overlap have no order to be layers in.

### Why not a main download with others beside it

**One main download plus a list of companions records the install order, and not the folder.** Patch a mod, and the mod is the main one. Install the patch first and name the mod later, and the patch is. The files are the same and the records are mirror images, so every reader has to undo that. "Take this patch out" then has nothing to point at in one of the two. In a stack both folders have the same record.

Sidecars in that older shape are still read (`migrateFlatBlock`), and the next save writes a stack. The flat `ingest.patch_files` is kept in step for older builds (`derivedPatchFiles`, [`metadata-schema.md`](metadata-schema.md)).

### What a layer is

**A layer says which remote file it is, how sure that is, and which files it wrote** (`ModDownload`). Every layer has the same fields.

What a folder has only one of is on `ModOrigin` itself: the service, how it got here, the install date, the archive's layout, and whether it is tracked at all. Tracking per layer would be a second switch on one card.

**`mod_id` may be missing on any layer.** A patch from a local archive has no page, but the app knows which files it wrote. So it comes back after a base update and can be taken out. It just can't be checked for updates.

### Two layers of one page

**A patch from its base's own page is a patch like any other.** About one in twelve of the 150 most downloaded ZZZ character pages has one, usually a lone `.ini` fix or a texture.

**A layer is found by its page and by whether it is the base or a patch** (`DownloadKey`), since a page can be both in one folder. Dismissals and check results use that key. Writes that add a layer or take one out use its `uid`.

**A page can also be two patches of one folder.** Pages often carry several patches, and nothing tells a newer version of one from another, so each install goes on top as its own layer. Those two share a key, so whatever goes by the key stays on the safe side (`ModOrigin.namesTwoLayers`):

- **Neither can be updated while both are there.** Writing a newer file into the wrong one would put one patch over the other. The update window says why, Update N leaves the mod out, and a run or a write that meets it is refused (`UpdateWriteRoute.twoPatchesOfPage`). Taking one out is the way to update the other.
- **Ignore and Stop ignoring apply to both.**
- **Take out works on the one chosen**, by its `uid`.
- **The update window and History show the same check result on both.**

No real mod has been seen to need this, so updating by `uid` isn't built.

How layers of one page are kept apart:

- **Checks:** the page is fetched once, and each layer compares its own file ([`update-checks.md`](update-checks.md) §2). A layer isn't offered a file another layer has, or one with the variant label of another layer of the page, unless this layer has that label too. Any other newer file is offered to both, which is the safe direction.
- **Ignoring:** an Ignore in the update window or History is for the layer it was pressed on. One for the whole folder, on the Updates page, also covers the other layers of the page that list the same files ([`update-checks.md`](update-checks.md) §4). Otherwise the file just ignored would come straight back from the other layer.
- **Refused:** a file the folder already holds, never a page. It is greyed in every picker, and the writes refuse it too.
- **Shown:** both have the page's name, so each also names its file.

A layer keeps its key through an update. The key changes only when a base is named under a patch or the bottom layer is taken off, and both drop the folder's check result.

### It lives inside `origin`, and that is what keeps it additive

**`downloads` is a key inside `origin`, and `origin` stays an object.** Anything that expects an object there reads an array as no origin at all, and the mod would silently become untracked ([`metadata-schema.md`](metadata-schema.md#the-origin-block)).

**Two stacks with the same layers in another order aren't equal**, since the order means something, and a rescan has to notice it.

### Parse rules

- **A layer that says nothing is kept.** Its place still counts: without it, the patch above would become the base. Only an entry that isn't an object is dropped.
- **A role that disagrees with its place loses**, and that is logged.
- **One bad entry costs only itself.**
- **A layer with no `uid` and the same page and file as one below it is dropped.** The lower one stays, since its files are the ones the upper would have written over. A layer with a `uid` was written by the app and always stays.
- **A layer has no stack of its own.**
- **An empty list isn't written.**

### Where it is shown

**The stack is shown in its own order everywhere, base first**: in the tracking dialog's step 3, the update dialog, the details panel and the mod's page ([`library-screen.md`](library-screen.md) §12, §15). No screen works out which layer is the patch or sorts them. Dart's `List.sort` isn't stable, so equal layers could otherwise swap for no reason.

**A folder with one download shows no list.** It would only repeat the mod's own name, and "nothing else here" is more than the app knows.

**Each layer keeps its page's title as `name`**, so its list can be read after a restart without a request. Whatever fetches the page writes it: an install, the tracking dialog and every update check (`rememberDownloadNames`), and only when the title changed.

**`name` is for display only.** Which mod a layer is, `mod_id` says, and nothing matches or ranks by the name. A renamed page shows its old title until the next check reaches it.

Every screen picks the name the same way (`downloadName`):

1. the page, if it was fetched this session;
2. the saved `name`;
3. the id, "GameBanana mod #564819";
4. for a base with no id, the folder's name; for a patch with no id, "Patch from a local file".

**The folder's name comes last**, since a folder made by installing a patch is named after the patch's archive, and would put the patch's name on the base.

**What a screen may fetch for a missing page differs:**

- **The details panel never fetches**, since selecting a mod shouldn't cost a request.
- **The tracking dialog** makes one small request per patch page. It is talking to GameBanana anyway.
- **The update dialog** looks a name up only when it didn't run its own check. After a check, a missing name means the request failed, and asking again would fail again.

**A row names its file, upload date and author only when the session holds the page.** The details panel and the mod's page also leave the file out when only a date is on record. How the app knows a file ("the file you chose") is never shown there, since it doesn't say which file it is.

**The update dialog gives each layer a full report** and not a row, since a check is about each mod in the folder ([`update-checks.md`](update-checks.md#the-dialog)).

### Naming what a patch applies to

**Only the user can say which mod a patch in a folder belongs to.** They put it together, maybe from a source the app never saw, so nothing can be worked out and no bulk pass can offer it.

**It is a step of its own, opened from "Name the mod it patches" in step 3** (`companion_resolve_dialog.dart`, `underneath`). It has the same search and file list as steps 1 and 2.

- **It writes when that step closes**, and not at Save. It is a decision about another mod, and a user who had to press Save as well could close the dialog thinking it was done.
- **It writes what steps 1 and 2 hold along with it**, so nothing answered there is lost. Until step 2 has an answer, picked or on record, the card waits. A file the dialog had only suggested would otherwise be written without the user picking it.
- **Afterwards steps 1 and 2 are about the base.** The same page only raises its confidence, and another page clears its file ([§5](#what-it-is-allowed-to-write)). Its files are ranked without the folder's name or install date, since both are the patch's.

| Answer | Writes |
|---|---|
| Pick a page | A layer put in **at the bottom**, `mod_id` at **`user`**. The app didn't download these files, so it is never `exact`. The layer that was there becomes the patch |
| Pick a file | The file on that layer at `user`. A hash match doesn't count here: the hash is of the patch's archive |
| "I don't know which file" | `assumed_latest`, with **the day the page was made**. The folder's install date is the patch's |
| "This is just one mod after all" (step 3) | Takes the base off and clears `patch_shaped`. It also clears `ingest.patch_files`, unless a patch left has its own list: it named the folder's own files as the patch's, and the next update would put the old files back over the new |

- **Any page can be the base**, the patch's own included. Only a file the folder already holds is refused.
- **The page's date is read when the answer is written.** A date kept from an earlier pick could belong to another mod, and one that is too late hides updates without a word.

**A patch the app installed never goes through this step.** Both its page and its file are already `exact`, and a search could point it at a page its files never came from.

### Adding a patch by hand

**Add a patch from GameBanana records a patch the user copied into the folder, so its updates are found too.** Nothing is downloaded and no file moves, and the step says so. It is the same step, placed `onTop`.

- **It records at `user`, or at `assumed_latest`** with the day the page was made. It has no hash and no list of files, since the app wrote none.
- **It needs a file or "I don't know which file"** before Add works. A page alone would read "Which file?" for good, since no later screen asks that about a patch.

It refuses, before anything is staged:

- **a file any layer has**, and step 2 refuses the patches' files in turn;
- **a page already recorded as a patch.** Two patches of one page can't be updated ([above](#two-layers-of-one-page)), and this one would only be a record. The base's own page is fine;
- **any patch in a folder with no base named**, since the first patch would then read as the base ([§5](#the-steps)).

**Adding, removing and reordering are staged and written by Save.** Removals are written first, so that step 2 can pick a file a removed patch held.

**A patch without a list of its files has a ×, which only takes it off the record.** Such a record doesn't protect the patch: a base update can't put its files back. Step 3 says so, and the update asks first, only when no patch in the folder has a list. Beside one that has, neither warns, and only the snapshot keeps the files ([`applying-updates.md` §3](applying-updates.md#3-a-mod-with-no-file-record)).

**A patch whose files the app knows has no ×**, because the record is what brings the patch back after a base update. Forgetting it while its files stay is worse than doing nothing. A note says what to do:

- **With its own list**, it can be taken out from the History tab ([below](#taking-a-patch-out)). The tracking dialog never deletes files itself.
- **From before each layer had a list**, its files are in `ingest.patch_files`, which belongs to the patch directly on the base. It can't be taken out, and the note says why. Without its record, the next base update would put files back that belong to no layer. Without that list too, it would delete the patch without asking. A patch named by hand is never this one, since it wrote no files, so it keeps its ×.

A × never clears `patch_shaped`: that the folder was installed as a patch stays true (`ModOrigin.needsBase`).

### The order of the patches

**Where two patches change the same file, the one on top is the one in the folder.** Step 3 lists them bottom first, and the user can drag a row by its handle or use ↑ and ↓ on it. Save moves the files so the folder is as if the patches had been installed in that order. How that write works, and why it needs no snapshot, is in [`applying-updates.md`](applying-updates.md#a-new-patch-order).

- **Before Save, a line says what will be swapped**: "Saving puts {a}'s version of {file} in place of {b}'s." It shows only when a file changes, and the write uses the same planner (`planReorder`). Save is the consent, and nothing else is asked.
- **A patch copied in by hand moves no files**, since the app has no list of them. Its row says so, and its place is what the user says about the folder.
- **A move that needs a missing copy snaps back**, naming the copy, and that taking the patch out and installing it again fixes it. Nothing is downloaded to fill the gap, since a page can be gone.
- **A new order can wait for the record**: patches that have no `uid` yet can't be planned. The save is declined and asks to open the dialog again.
- **While something else is writing the folder, such a save is disabled** and the line beside it says what is running. It is checked again at the press. A save that only changes the record goes through.

**A failure stays in the dialog, and the folder is read again:**

- **"Update tracking not saved"**: everything is as it was. A file couldn't be moved, a copy was gone, the folder couldn't be read, or its tracking changed meanwhile. The new order stays staged unless a copy it needs is gone, which snaps it back.
- **"Patch order partly changed"**: some files couldn't be put back. The mod stays off, so the game doesn't load half of each order. The dialog plans no moves then, since a plan against the record would refuse the very Save that repairs the folder. Pressing Save tries again, and turns the mod back on if it was on before.

**The first patch can't move in two cases**, both because it is known by being directly on the base: the folder's own patch in a folder recorded as a patch, and the patch that an older `ingest.patch_files` belongs to.

### Taking a patch out

**Take out removes a patch's files and its record together** (`removePatchFlow`, [`applying-updates.md`](applying-updates.md#taking-a-patch-back-out)). It is on the right-click menu, the History tab and the update dialog, for every patch with a list of its files (`removablePatches`). Without the list, nothing says which files are the patch's, and guessing would delete the mod's.

**A record can outlive its patch**, when the user deleted the files by hand. It then keeps a second page being checked, and offers to write back files the user removed. If all its files are gone, Take out only drops the record and says so.

**It asks first, and gives the counts**: what goes, what comes back, and what can't be put back. A delete button reads as if the mod's own files go, and none do. Installing the patch again records it again.

**No screen offers to forget an installed patch and leave its files.** The next base update would delete them without a warning.

### The install asks too, at the moment it finds a patch

**An install that finds a patch asks where it goes before it copies anything** (`patch_install_prompt.dart`). Settling it later would mean understanding a warning, finding the folder in the library and opening its badge.

| Answer | What the install does |
|---|---|
| A new mod, with the mod it patches and one of its files | **Downloads and unpacks the base first**, then makes the folder with the base and the patch over it. The base is recorded at `exact`. So is the patch from Browse. A dropped one is recorded by the name it was dropped as, with its archive's hash, which can match later |
| Into a mod in the library | No new folder ([below](#installing-a-patch-into-a-mod-that-already-works)) |
| Declined | Nothing is copied |

**These are two questions.** Where the files go is a folder in the library. Which mod it patches is a mod page, since that mod may not be installed: many people find the patch first. A library mod answers both, since its own origin is the base.

**A patch is never installed without its base.** Such a folder does nothing in the game, and what the app takes for a patch is one ([`applying-updates.md` §2](applying-updates.md#2-patch-detection)).

- **Install waits until the mod and one of its files are picked.** The only file of a page is picked with the mod.
- **An addon's own file can't be picked as the base** (`BaseChoice.refusalOf`). The base is copied into the patch's folder, which would make a second RabbitFX beside the addon ([`addons.md`](addons.md#6-a-second-rabbitfx)). Other files of an addon's page can.
- **A base that is cancelled, fails or is declined installs nothing of the patch.** A failure is said once, on the card of the step that failed, and the user's own cancel isn't mentioned. Other mods from the archive still install. A Browse download that held only the patch ends without Try again, since its own download didn't fail.
- **A base the patch can't be placed on is a refusal**: the question comes back with the reason.
- **A folder name already in use is found before the download**, and its card says so.
- **The record is written after the files.** One that named a base the folder doesn't hold would be checked and updated, and nothing would show that it was never there.

**The library answer isn't offered** when several folders are being combined into one mod, or when the library is empty. Both say why.

**One prompt per install, and not per folder.** An archive can hold several patches, and a window for each is a queue to clear.

**A dropped archive or folder gets the same prompt** (`patch_install_flow.dart`). The only difference is that its layer has no page, so it can't be checked for updates. Its files are known, so it can come back after a base update and be taken out.

**A dropped patch's card says Not tracked, and not Base unknown.** With no page for either half there is nothing to check, so naming the base would gain nothing yet. The filter still counts it, and the dialog asks for the base once the folder has a page.

**In the library list, the search matches everything a row shows**, the variant label included. A list that shows a word and doesn't find it looks broken. The covers are there because people recognise a mod by its picture first. They are decoded at the row's size (`ModThumb`), since a cover is a full screenshot and the list can scroll through the whole library.

### Installing a patch into a mod that already works

**The patch goes on top of the mod the user picked**, at `exact` from Browse and with no page when it was dropped. The mod's own layer stays as it is. It is written like an update, with a snapshot first ([`applying-updates.md`](applying-updates.md#the-same-order-for-a-patch-installed-into-a-mod)).

**The patch always wins over the base**, whichever was installed first. That is what the user installed it for.

**A mod with no record first gets a base layer with no page** (`LayerRecords.ready` with `underPatch`). The files the patch covers are kept under the layer they belong to, so there has to be one. It reads the same as no record: the mod is still untracked, and naming its page later fills in that layer. So it does no harm when the write stops after it, or when the patch is taken out.

**Two placements are refused, and nothing is written:**

- **No file in the patch matches one in the mod.** It is almost certainly the wrong mod.
- **The mod holds the matching files twice** (`sfw/body.dds` and `nsfw/body.dds`). No install makes that, so it was merged by hand. No answer would be right, and writing into it makes it worse. The message says that the folder is what needs sorting out.

**The question then comes back with the reason on the refused answer** (`patchRefusalFor`), and so it does when the mod was gone by then. The window checks each pick as it is made, so this is rare. A mod recorded as a patch with no base is greyed in the list, since the patch below would then read as the base.

**Nothing is selected for the user.** The mods are ordered by how well they match, with the reason shown ([`patch-destinations.md`](patch-destinations.md)).

### An update that turns out to be a patch

**An update whose file is shaped like a patch asks the same question**, since writing it as a base would clear the folder ([`update-runs.md`](update-runs.md) §6).

| Answer | What is recorded |
|---|---|
| On top of the mod the update is for | A layer on top with its page and file at `exact`. The base keeps its file, and gets a dismissal up to the newest file the check listed, so the same file isn't offered again |
| Into a different mod | The same layer on that mod. The mod the update was for records nothing and keeps its update |

A patch from the same page that is already there stays, and the new one goes on top of it. A folder that got a layer loses its check result, since that names the layers it read.

### A mod made a patch by hand

**Make this a patch for… records the same two shapes from a mod already in the library** ([`applying-updates.md`](applying-updates.md#making-an-installed-mod-a-patch)):

| Answer | What is recorded |
|---|---|
| Put it into a mod you already have | A layer on top of that mod, with the mod's own page, file, hash, confidences and dismissal, the files it placed, and a new `uid`. A Local mod, or one with no page, becomes a layer with no page, named as the mod was |
| Install the mod it patches from GameBanana | That mod's file at the bottom at `exact`, with the files written and its layout. The mod's own layer is above it with the files put back, `patch_shaped` is set, and there is no `sibling_group` |

The second answer refuses an addon's own file, as [an install does](#the-install-asks-too-at-the-moment-it-finds-a-patch).

Every layer has a `uid` and a list of its files, so the patch can be taken out again. A Local mod stays Local after the second answer, so nothing in it is checked until the user turns tracking on. The window says so before the press. Both folders lose their check results.
