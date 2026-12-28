# Update checks

How the app decides that an installed mod has a newer version, how sure it may sound, and what the user can do about it.

| To read about | Go to |
|---|---|
| Why the app only ever suggests | §1 |
| Every possible answer, and a folder with two downloads | §2 |
| How files are compared, and which rules were measured and rejected | §3 |
| Ignoring an update | §4 |
| Checking the whole library, and at startup | §5 |
| How long a result lives, the badge, the results screen, the update dialog | §6 |
| How a file is named on screen | §7 |

Not here: which page and file a mod came from, and how sure that is ([`origin-tracking.md`](origin-tracking.md)), how an update is written ([`applying-updates.md`](applying-updates.md)) and run ([`update-runs.md`](update-runs.md)), and GameBanana's own API ([`gamebanana-api.md`](gamebanana-api.md)).

Two words used throughout: the **base** is the mod a folder is built on, and a **patch** is a second download put on top of it. Each is a **layer** of the folder's record.

---

## 1. Why this is a suggestion system

**GameBanana has no version numbers that can be put in order.** That is how the data is, measured on real mod pages:

- `_sVersion` is free text, and is often **empty on every file of a mod**. The version is then in `_sDescription`, which otherwise names the *variant*.
- Nothing says which of the two a description is. On one page it is the variant (`Main file`, `Glow demo`), and on another the version (`v3.4`, `v3.3`), with ten files that are all still offered.

So nothing can always tell "a newer release of what you have" from "another variant of the same mod". The app says plainly what it can prove, and words the rest carefully.

**One signal comes from the author, and most of the accuracy rests on it**: `Mod/<id>/Updates` lists the files of each update post (`_aFileRowIds`). Files a post was published with are variants of each other. A file added to the post later can be a new version ([§3](#two-things-are-removed-from-the-candidate-pool-first)).

**When in doubt, the app says there may be an update.** A false "up to date" hides an update without a word, and then the feature has failed. A false "possibly outdated" costs one look at the file list.

---

## 2. The verdicts

**`services/update_check.dart` turns an origin and a mod page into one verdict**, with no network, disk or widgets.

| Outcome | Means |
|---|---|
| `updateAvailable` | The installed file is no longer offered, or a newer file has the **same variant label**. Both the page and the file have to be confirmed ([§3](#the-cap-that-confidence-imposes)) |
| `possiblyOutdated` | There is something newer, but whether it replaces the user's file is a guess |
| `upToDate` | Nothing published could be newer |
| `versionUnknown` | The page is known, and neither the file nor a date is. The tracking dialog fixes that |
| `untracked` | No page |
| `trackingOff` | The user marked the mod as their own |
| `sourceGone` | The page is private, trashed or withheld, by GameBanana's own flags. A softhold isn't gone, see below |
| `indeterminate` | The page listed no current files, or couldn't be fetched. **Silence isn't an answer**, so this never reads as "nothing newer" |
| `tracksPatchOnly` | The folder holds a patch whose base nobody named, and the patch has nothing newer. That is true of the patch's page and says nothing about the mod |

**`isObsolete` stands beside the verdict.** The author marked the mod as superseded, while it still downloads and can be up to date. That is not "your copy is old", and not `sourceGone`.

**A softhold is checked like any other mod.** GameBanana withholds the mod until its author fixes something, and its page and files stay public. The app says nothing about it, since the user can't do anything. Any other hold is `sourceGone`. None has been seen, and an Update button for files that may not download is worse than a mod wrongly reported gone.

**`Mod/Multi` hides a hold**: it sends the mod's name and leaves everything else empty, with `_bIsWithheld: false` ([`gamebanana-api.md`](gamebanana-api.md#bulk--modmulti)). So a record with no creation date that isn't private or trashed (`isBlankedRecord`) is fetched again from its profile page, one request per such mod. If that fails, the mod is `indeterminate` and counts as not checked.

### The order the checks run in

**Local is tested before anything else**, so an id left over from a wrong link can't overrule the user. The answers that need no request are in `verdictWithoutAsking()`. The bulk pass uses it too, so a mod is never asked about and then given an answer that ignores the response.

### A folder with two identities still gets one verdict

**Every layer with a page is checked, and the folder shows the one answer the user can do most with** (`foldDownloads`), since a card has one badge and a folder counts once ([`origin-tracking.md` §10](origin-tracking.md#10-a-folder-that-holds-two-downloads)). The order is:

1. `updateAvailable`, then `possiblyOutdated`, when not ignored
2. `versionUnknown`
3. `tracksPatchOnly`
4. `indeterminate`
5. `sourceGone`
6. an ignored update
7. `upToDate`

So a folder is called up to date only when every layer with a page is.

- **An ignored update never hides a live one on another layer.** Going by the outcome alone would pick the ignored one, and the folder would look as if it had no update.
- **An ignored update counts as up to date beside the other layers**, so a layer that couldn't be checked wins over it. It ranks just above a plain `upToDate`, so the dialog can still show it.
- **A layer with no page is left out**, such as a patch dragged in from disk. There is nothing to ask, so this isn't silence. It gets no request and no section in the dialog. A folder whose *base* has no page is `untracked`.
- **`tracksPatchOnly` ends once the base is named.**

**The verdict's own fields are those of the layer that won, and `subject` names that layer** by its `DownloadKey` ([`origin-tracking.md`](origin-tracking.md#two-layers-of-one-page)). Mixed with another layer's file list, one mod's update would be shown with another mod's files, and Ignore would write the wrong date. `layers` has every layer's own verdict, for the dialog.

**A page that is both a folder's base and its patch is fetched once**, and each layer compares its own file. Two kinds of file are left out for a layer first:

- a file another layer of the folder has, since it is installed;
- a file with the variant label of another layer of that page, unless this layer has that label too.

Without the first, a base and a fix from its own page would flag each other. Any other newer file is listed for both, which is the safe direction.

**Every caller has to pass the page of every layer**, or the folder reads `indeterminate`.

**An update can be applied to whichever layer it is for** (`update_write_route.dart`, [`applying-updates.md` §6](applying-updates.md#base-first-then-patch--for-both-halves-of-a-mixed-folder)), except for two patches from one page, which can't be told apart ([`origin-tracking.md`](origin-tracking.md#two-layers-of-one-page)). **A verdict about a mod the folder doesn't record is never written.** It would put another mod's files in the folder, and every later check would ask the wrong page. The button isn't shown, and the write refuses as well, since a later edit could break the first.

---

## 3. How the comparison actually works

**The check compares what is on record about the installed file with what the page lists today.** It never reads the mod folder, so it can't know about an edited `.ini`, a swapped texture or a second mod merged in.

- **A verdict is about the page and never about the folder.** "This is the latest file" means the page has nothing newer than the file on record.
- **A mod with no file on record and no matching checksum can only be judged by a recorded date**, and that is never more than *possibly* outdated. Without a date either, it is `versionUnknown`.

### When the installed file is known

Three questions, in this order:

1. **Is that file still offered?** If it was archived or removed, it has been superseded. That is a fact and the strongest answer there is.
2. **Is there a newer file with the same variant label?** `Main file` 7.6 → `Main file` 7.7 is how an update usually looks. Two files *without* a label don't match: that is two times nothing.
3. **Is there anything newer at all?** Then the answer is `possiblyOutdated`. `v3.4` beside an installed `v3.0` is an update and `Glow demo` beside `Main file` isn't, and nothing tells the two apart.

The third question prevents a false "up to date". On the page whose labels are versions, no file is ever archived and no label ever comes back.

**The installed file is found by `file_id`, or else by a checksum that matches `archive_md5`.** A match is as good as knowing it. The check never *records* the match, since asking a question shouldn't change the record. That is the tracking dialog's job. For "I don't know which file" the checksum isn't used, because that is the user's own answer.

**The label on record comes before the one on the page.** When the installed file is gone, there is no longer a page entry to read it from. So picking the recorded file again keeps its label ([`origin-tracking.md`](origin-tracking.md#what-it-is-allowed-to-write)).

**The file's name and upload date are kept for the same reason**, so "You have" can still name a deleted file and say that it is no longer on its page. Only a check that found it gone says that (`UpdateCheck.installedFileGone`). A layer from before those were kept shows its variant label. Without one it says only that the file is no longer on its page, or "unknown" when the check didn't find it gone.

#### Two things are removed from the candidate pool first

**Both only ever take a flag away**, and neither changes the verdict once the installed file is gone. That one is a fact.

**1. Files the author released together with the installed one** (`ReleaseGroups`). They are variants, and never its successor.

- **A post groups the files it was published with**: those uploaded up to 15 minutes after it (`announcedSlack`), and those the page no longer lists, whose date isn't known. A post with no date groups all its files.
- **A file added later isn't grouped.** Authors also put a new version in an old post and delete the old file. Mod 715645 added 1.2.2 to its 1.2.1 post sixteen days later. Read as one release, that would hide the update.
- **While the installed file is still offered, two files of one post uploaded within 24 hours also stay together** (`offeredWindow`). Otherwise a variant added 39 minutes after the post would read as an update. Once the installed file is gone this doesn't apply, so a replacement added the same day isn't hidden.
- **Files published together stay grouped when the installed file is gone.** Its old sibling can't be its replacement. If nothing is left, the check says there is an update and names no file.
- **With no posts, or a post too old for the first page of the feed, nothing is taken away.**

**2. Files with the same `_sVersion` as the installed one, while that is still offered.** Two versions can't be put in order, but an author who gives two files `1.01` has said they are the same version. This catches a `FULL MOD` and an `NSFW MOD` posted nine days apart. Two *empty* versions aren't the same, or most of the site would go quiet.

**Why those thresholds.** Neither can hide more than treating the whole post as one release would. Measured on 317 posts with several files, from 310 ZZZ mods:

- None of the 52 replacements that whole-post grouping hides (in 15 posts) is hidden.
- Siblings are separated in 2 posts, both after the installed file was gone, where the verdict is the same and no file is named.
- Of 14 pairs of an offered file and a later addition, 2 stay quiet, where whole-post grouping keeps all 14 quiet.
- **The 15 minutes must not grow.** A likely replacement came 16 minutes after its post (mod 638693, which can't be verified any more).
- The 24 hours covers variants added up to 10 hours later. A window of 6 hours flags one of them.

**What this still gets wrong:**

- A file uploaded again within 15 minutes of the post isn't named as the replacement (mod 750357, 7 minutes). Checking for the same label was measured too, and names the wrong file on mods that give several variants one label.
- A variant added more than 15 minutes after the post can be offered as the replacement once the installed file is gone, but it is named only when it is the only file or has the same label.
- A variant added more than a day later reads "Maybe newer" (mod 715425, after 36 hours and after 8 days).
- An update added to the installed file's own post within a day, with the old file still offered, stays hidden. None was in the data, so this risk is unmeasured, and not measured as zero.

#### An addon's own file is only an update for the addon

**On the pages of RabbitFX and Censor Remover, the addon's own file is never a candidate for another file of that page.** A RabbitFX demo is only offered another demo, and a separate No Outlines reads as up to date. Written over the demo, the addon's file would be a second RabbitFX, which crashes the game.

- **It applies when the installed file is known**, by its id or its checksum. A file that is gone from the page is known by its name on record.
- **When it isn't known, nothing is left out.** A record with an id and no name, whose file is gone from the page, counts as not known.
- **RabbitFX or Censor Remover as an ordinary mod gets its updates as usual**, also when it is a patch in another mod. Each download in a folder is judged by its own file.

Which file is the addon's own is decided by the rule in [`addons.md`](addons.md#2-the-right-file) (`isAddonFile`).

### When only a date is known

**For "I got it around then", every file newer than the recorded date is a possible update** (`assumed_latest`, `baseline_remote_date`). The answer is never more than `possiblyOutdated`, since nothing says which file is installed.

```
baseline = max(stored baseline, the page's own creation date)
```

**The check applies that floor itself**, because stored dates don't always have it: Mark as current makes no request and can't look the page up. An install date read from files can be years too early ([`origin-tracking.md` §3](origin-tracking.md#3-the-offline-backfill)). It is only a sanity floor and doesn't prevent false updates, since every file is newer than its page.

**When no file is newer, the mod is up to date, whatever the page's own update date says.** Mark as current promises that files uploaded after the day show as an update, and here there are none. A mod whose file is known is judged the same way.

`_tsDateUpdated` moves with every update post, with or without a file. Of 761 ZZZ mods, the latest updated and the most downloaded (2026-12-26), 13 had one more than a day newer than the newest file they still offer. Eight were posts without a file: notes, credits, or how to repair the mod by hand after a game patch. Three were posts about files already uploaded, and two came with a file that has since been archived. None had a newer file to install, and no file on those pages lacked an upload date. `_tsDateModified` says even less, since it also moves when an author fixes a typo.

### Where this stops, and why it stops there

**A rule may take a flag away only when the author stated the fact.** The one exception is [an addon's own file](#an-addons-own-file-is-only-an-update-for-the-addon), on two pages whose files the app knows. What is left, the user settles with one press on Ignore ([§4](#4-dismissing-an-update)). Read this before proposing another rule.

On a real library of 17 mods, two "possibly outdated" flags are left:

- A patch file, `Put it in the folder with the mod (replace it)`, published after the install. The user probably should look at it.
- A second file with no label and no version, uploaded two minutes after the installed one and in no post.

Nothing on the page says what the second one is, so removing it takes a guess. The gap is real: only 27% of the pairs of an older and a newer file have both files in a post. These rules were measured on **300 ZZZ mods** against the author's posts, and rejected:

| Rule | Agrees with the posts | Disagrees | Why not |
|---|---|---|---|
| Uploaded within an hour | 85/106 | 2/277 | See below |
| One filename starts with the other | 13/106 | 38/277 | GameBanana's random `_xxxxx` ending makes names unstable |
| Same filename, apart from the extension | 0/106 | 5/277 | Points the wrong way |
| The new file has no label and the old one has | 8/106 | 6/277 | A coin flip |
| Same file size | 0 | 0 | Never happens, since files are compressed again |

The figures counted a whole post as one release, which also takes in files added later, so they should be measured again.

**The hour measures well and is still rejected.** Anything from 15 minutes to 2 hours gives the same result, and the pairs it got "wrong" were releases split over two posts. But the 99 pairs it adds rest only on "no author uploads twice in one sitting for two reasons". A fix posted minutes after a broken file breaks that, and hides the update without a word. The 24-hour window above is different, since it only joins files the author put in one post.

**"A file that existed when you installed can't be an update" is the strongest one, and is rejected too.** It has no threshold and removes both flags. But it rests on the install date, which for older mods is read from the files. Copying a mods folder can set every date to today. Every published file would then be older, and all updates would go quiet with nothing to show it.

### The cap that confidence imposes

**`updateAvailable` needs both the page and the file at `exact` or `user`.** A matching checksum counts as a known file. Anything weaker becomes `possiblyOutdated` and is marked `isGuess`. A page read from a typed link may be another mod altogether, and then every file compared is the wrong one.

**`isGuess` stays on a clean answer too.** "Probably nothing new" isn't "nothing new".

---

## 4. Dismissing an update

**Ignore says "I have seen what is published up to here, and don't want it"** (`updates_dismissed_until`). It is a **date**, so it ends by itself: the next file the author publishes speaks up again. An ignored file id would last forever, or have to be repeated for each variant.

It isn't Local. That says the mod isn't from GameBanana and silences it for good.

**What it writes:**

- **The date of the newest file listed**, and never today's. A file published between the check and the press would otherwise be ignored unseen.
- **The newest *listed*, and not the one the app marked.** The marked file can be older than another in the list, and the user ignored the whole list. If the check listed no newer file, it is the date the check compared with. When the installed file was deleted and nothing left can replace it, there is no such date, and the newest file on the page is used (`dismissableUpTo`, `newestListed`).
- **On the layer the update is for** (`ModOrigin.withDismissal`). On another layer it would silence nothing and could hide an update of that one.
- **On the Updates page and in the Update N list, on every layer of that mod page that lists the same files** (`ignoreUpdate`). A file without a label is listed for both a base and a patch from one page. With only one of them dated, the other brings the same file straight back, and Ignore looks broken. The update dialog and History act on one layer ([`origin-tracking.md`](origin-tracking.md#two-layers-of-one-page)).

**What it does:**

- **Only the badge goes quiet.** The verdict stays, and the dialog still shows the files. "You ignored this" and "there is nothing new" are different facts, and someone who opens it again often wants to change their mind.
- **The All mods table reads it as Up to date.** An update is usually ignored because it is another variant, so the mod is as up to date as it gets ([`library-screen.md`](library-screen.md) §16).
- **An update with no date is never silenced**, since nothing shows that the dismissal covers it.
- **Stop ignoring takes it back**, in the update dialog or on the History tab.
- **It goes when the folder gets another page**, like everything about the old one.

**Three other writes leave one too:**

- **An update to a file below the newest one listed.** The newer ones were seen and passed over, so the next check shouldn't offer them. Taking the newest clears it (`dismissalAfterTaking`, [`applying-updates.md` §4](applying-updates.md#after-a-successful-update)).
- **An install from Browse of a file below the newest**, for the same reason ([`marketplace.md`](marketplace.md) §5). It is on that layer only, and History shows it with Stop ignoring.
- **A patch put on top by an update run.** The base's own file hasn't changed, so its page would offer the same files again. The base is dated up to the newest listed ([`update-runs.md`](update-runs.md) §6).

---

## 5. Checking the whole library

**Check all for updates runs only when pressed**, except for the opt-in check at startup ([§5.1](#51-checking-at-startup)). The code is `services/bulk_update_check.dart`.

**It reads the addons' pages too**, side by side with the mods, and runs for an addon alone when no mod can be checked. Addons get notifications of their own, since the Updates page doesn't list them: one for updates, whose Review opens the Addons page, and one for installed addons whose page couldn't be read. The check at startup has only the first. When else these pages are read is in [`addons.md`](addons.md#8-checking-for-updates).

**For the mods it has two phases:**

1. **`Mod/Multi`, 50 mods per request.** An 80-mod library takes two requests.
2. **`Mod/<id>/Updates`, one request per mod, only for the mods that were flagged.** Release groups can only take a flag away, so the rest don't need it. If a feed doesn't load, the first answer stands.

**`_aFiles` in `Mod/Multi` holds current and archived files together**, where a mod's page splits them. `GbMod.currentFiles` reads `_bIsArchived` instead, so both work. Read by the key alone, archived files would count as still offered: a replaced file would go unnoticed, and old files would be listed as updates ([`gamebanana-api.md`](gamebanana-api.md#bulk--modmulti)).

**One unknown id fails the whole request**, and older libraries have ids from links typed by hand. So a request refused over `_csvRowIds` is split in half and tried again, down to one id. An id that fails alone is `sourceGone`. That costs about `2·log₂(n)` requests per bad id.

- **An error about any other field stops the pass.** The request itself is wrong then, and every half would fail too.
- **A network error isn't split either.** The rest is reported as not reached.

**"We couldn't look" is kept apart from every verdict** (`failed`). "No updates" and "no updates among the mods we could reach" are different, and mixing them up turns an outage into good news. A folder with one layer that couldn't be reached counts as not reached. It still gets a verdict when only a patch's page is missing, and keeps the one it had when the base's is.

### A mixed folder is two requests and one answer

**A folder is listed under every page its layers have, and each page is fetched once.**

- **Verdicts are worked out only after every page is in.** The pages of one folder can come in different batches, and the last to arrive would otherwise overwrite the first.
- **The report counts folders and not pages**, since those are what the user sees.
- **A page that doesn't exist is kept as a missing record**, so its layer reads `sourceGone` and not "never asked".
- **Phase two asks for the page of the layer that was flagged**, which often isn't the base. The folder's verdict is then worked out again, and can fall back to another layer's.

**Cost on a real 17-mod library:** five requests and 226 ms, or 982 ms for phase one on a cold start. Four mods were flagged first and two at the end, which is what phase two is for. With one dead id added it took 9 requests and 1490 ms, and every other mod still got its answer.

**The pages come back with the verdicts** (`BulkUpdateCheckOutcome.records`), so the tracking screen can ask its questions without another request ([`origin-tracking.md` §7](origin-tracking.md#7-the-bulk-resolution-pass)).

**The check covers the whole library and not only what is on screen.** Mark as current is limited to rows the user can see, because it writes ([`origin-tracking.md` §6](origin-tracking.md#6-assume-current-in-bulk)). A check only draws badges, and they are everywhere: limited to one view, the rest would look checked and clean.

**Check for updates on ticked mods does less.** It reports in a notification, never opens the results screen, and doesn't change "updates checked <ago>", which is about the whole library.

- Its pages are kept apart (`fetchedModPagesProvider`), since the results screen reads the main records as "the library was checked".
- A page fetched since replaces the check's own record only when it isn't older (`keepModPages`). A mod's page and the update dialog can answer from a 10-minute cache, and an older copy would show the old file under an update badge.

### 5.1 Checking at startup

**`update_check_on_launch` runs the same check once per session, after the library has been read. It is off by default**, because the library is checked only when the user asks for it.

**It checks and never installs**, and the setting only ever says *check*. Updating by itself is refused ([`applying-updates.md` §7](applying-updates.md#automatic-updating--considered-and-refused)).

- **It waits for the first scan that has something to check**, and not for a timer.
- **It runs once per session.** Every rename, import and favourite reads the library again, and would otherwise start another. When the setting is off at that first scan, the moment has passed: turning it on later works from the next start (`launchCheckAction`: `wait`, `close`, `run`).
- **It speaks only when it found updates.** "Nothing new" at every start is noise, and "couldn't reach" at every offline start gets the setting turned off. Saying nothing claims nothing. When it found updates and also missed some mods, it reports the updates. The card says the check ran at startup, since nobody pressed for it.
- **It never opens the tracking screen.** A window over an app that was just opened is an interruption. The screen can be opened from the Updates page, and uses the pages this check fetched.

**Both checks live above the page switcher**, so changing pages doesn't stop them, and only one runs at a time (`libraryCheckRunningProvider`).

**Both share one piece of code** (`update_check_run.dart`), which skips the response cache and **adds to the results, never replacing them all**. A mod this check couldn't reach keeps the answer it had.

**Both save the page titles they fetched** (`rememberDownloadNamesFrom`, [`origin-tracking.md` §10](origin-tracking.md#where-it-is-shown)), before the results screen opens.

**A folder that changed while the check ran keeps what it has** (`UpdateCheckStart.changedSince`). The check's answer is about the folder as it was, and would bring back an update the user had just ignored or installed. A folder is left out when:

- a write on it was running at the start, started later, or is still running. Every tracking write goes through `whileWritingMod` for this, since a write that has ended may not have been read back yet. Only the page titles saved by a library check or a mod's page go around it, and those skip a folder that is being written;
- its verdict was set or dropped meanwhile;
- its tracking differs from what the check started with;
- it is gone.

So Ignore, Undo and Update stay on during a check. One case is left: a write that ended just before the check started, whose new record is read only after the check is done. That takes a library scan slower than the check's requests, which is unlikely.

---

## 6. Where a result lives, and what it looks like

**Results last for the session and are never saved.** A verdict from disk would claim something about a page nobody has looked at since. After a restart one press brings them back, or the startup check does.

They are kept by folder name, so renaming a mod drops its verdict until the next check.

### The card

**An update wins over every tracking badge** (`modSlotStatus()`), since it is newer and the user can act on it. Only Local wins over an update. The badges are in [`library-screen.md`](library-screen.md) §6.

**`isGuess` changes the tooltip and never the badge.** The badge follows the outcome.

**The Needs attention filter doesn't count updates.** It is about what is on record, and its number shouldn't change because a check ran.

### The results screen

**A check of the whole library reports in one place:**

| The check found | It shows |
|---|---|
| No questions about tracking | A notification |
| Mods whose tracking can be sorted out | The tracking screen, which has the summary itself |

Addons have notifications of their own ([§5](#5-checking-the-whole-library)), also after the tracking screen is closed. When there is only something to say about addons, the one about the mods is left out.

A window would only be in the way when there is nothing to ask, and a notification behind a window would report one press twice. The notification has Review when there are updates, is a warning when there are none and some mods couldn't be reached, and a plain note otherwise.

The screen is described in [`origin-tracking.md` §7](origin-tracking.md#7-the-bulk-resolution-pass), and can be opened again from the Updates page.

### Where the controls live

The buttons are on the All mods table and the Updates page ([`library-screen.md`](library-screen.md) §16, §17). The rules that belong to the check:

- **The check covers the library, and the grid's Updates filter covers one character**, since that is all the grid shows. The character list's filter finds the characters with updates.
- **The character view's Updates filters turn themselves off when the library has no updates left**, so the user isn't left with an empty grid. It goes by the library and not by the character, or the filter would turn off at every character without updates. The All mods table's filter stays on and says that nothing matches.
- **The Updates filters show no number before a check has run.** "0 updates" isn't the same as "not checked".

### The dialog

**One dialog shows a mod's update**, opened from its badge or from Check for updates in the menu (`mod_update_dialog.dart`). It checks only when there is no verdict yet. Otherwise it fetches just the author's posts, and the name of a page that nothing has named. Saving in the tracking dialog drops the mod's verdict, so it checks again. When the tracking screen does so is in [`origin-tracking.md` §7](origin-tracking.md#nothing-ticked-is-written-until-apply).

**It asks for the same fields as the bulk check** (`fetchModRecord`, `updateCheckProperties`). With two lists, the badge and the dialog could give one mod two answers. The tracking dialogs use the same request and its ten-minute cache.

- **It is a quarter of the size of the mod's page**: 7.7 KB against 31 KB.
- **`DownloadPage` can't be used.** It lacks the creation and update dates, and the obsolete and private flags. A verdict by date would be wrong, and it isn't even smaller (8.1 KB).
- **One request per page of the folder, and never one for all.** One deleted page would fail the others too, and splitting isn't worth it for two or three.

**A folder with two downloads gets a full report for each**, base first: its verdict, the file the user has, the newer files, and its own Ignore and Update. With only the winner shown, "up to date" would say nothing about the patch.

- **Everything is kept per layer**, the picked file included. One shared pick could install the patch's choice over the mod.
- **Two layers of one page also show their file**, since the page's name is the same.
- **Ignoring one layer works out the folder's verdict again**, so an update of the other stays.

**Only Update, and taking out a patch, change a mod's files here.** Update puts the picked file in the download queue and closes the dialog ([`update-runs.md`](update-runs.md) §9).

- **It is there only when there is a file to pick.** When the installed file is gone and nothing is left to replace it, the dialog offers the mod's page.
- **An ignored update can still be installed.** The user ignored the badge and not the file.

**A retry is offered only after a failed check.** Otherwise there is nothing to press for: the dialog either has a fresh answer or checks as it opens. The retry skips the cache, or it could return the same old copy without saying so.

**Ignore is in this dialog, in the Update N list and on the Updates page**, where the user sees both files first. On a badge it would dismiss something unread. The undo is also on the History tab, since bringing a badge back needs no reading first.

- **For a folder with one download, the dialog then shows "Update ignored"** with Undo. If the update was already ignored when the dialog opened, it shows the files as usual, with Stop ignoring it.
- **The words never say "never offered again"**, since the files can still be installed from here. The button isn't called "Not now" either, because it lasts until something newer comes out. Later closes without writing.
- **Without a page in hand, the verdict is changed and not worked out again** (`refoldDismissal`). Opened from a badge, the dialog has none, and the button would otherwise seem to do nothing.
- **After a write, the library is read again however the dialog was closed**, and only once its writes have ended (`ModUpdateWrites`). The badge follows even when the dialog closed first.

**The author's latest post is shown under the files**, when it says something and is newer than the installed file (`LatestUpdatePost`). It is about what the user would get, so older posts aren't shown.

- With no date to compare with, the newest post is shown. A post with no date of its own is left out when the file has one.
- It takes one request per page of the folder, or none when the dialog checked on opening. If it fails, only the post is missing.
- **`_aChangeLog` uses plain keys, `text` and `cat`**, unlike the rest of the API. Read as `_sText` and `_sCat`, every changelog would be empty without an error, so a test covers it.

### One file gets a line; several get a list

**When several files are newer, the dialog lists them all, newest first.** Many ZZZ mods ship an SFW and an NSFW file together, and the user knows best which one they have.

**The app's own pick has a chip with its reason:**

- **"matches your variant"**: the file has the same label as the installed one. This wins over a newer file with another label.
- **"newest published"**: no label matches, so it may well be another variant. That is why it must not look like the first.
- A file the user picks reads **"your choice"**.

The pick starts selected, and Update installs whatever is selected. With several files and no pick, Update waits for the user.

- **Files the check ruled out aren't listed** ([§3](#two-things-are-removed-from-the-candidate-pool-first)).
- **When the installed file is gone, older files are left out too**, unless there is nothing else.
- **If then no label matches and several files are left, none is marked.** The update is certain, and which file replaces it isn't.

### The other mods from the same archive

**Update here writes only this mod. When others came from the same archive, a line in the dialog of a mod with one download says that updating them together from the Updates page downloads the file once** ([`applying-updates.md` §4](applying-updates.md#one-archive-several-mods-one-download)).

- **It promises nothing about those mods.** Whether their folders still match the archive is only known after the download.
- **It counts mods with the same `sibling_group` that are built on this download and don't have the file yet.** All of that is on record.
- **The library is read only when there is a group and an update to show it beside**, so most mods don't pay for it.
- **It is read from disk and not from `libraryProvider`.** A mod that was just installed from the same archive may be missing from the last scan, and it is the one this line is about (`test/modal_freshness_test.dart`).

---

## 7. How a file is named

**Everywhere, a file is shown by its filename, with the author's words and the date in grey below** (`services/gamebanana/file_selection.dart`):

```
v77.zip                                     ← fileDisplayName: the filename
7.7 · Main file · uploaded 2026-06-19       ← fileDisplayDetail plus the date
```

**The filename leads, and not the description**, though the description often tells files apart better. It is free text: one real file's is *"Put it in the folder with the mod (replace it)"*. The filename is what gets downloaded.

- **The date is on the grey line.** Behind the name it reads as part of it. An update often has the same label as the old file, and then the date is what tells them apart.
- **So is the version.** It belongs to a release and not to a file, and is often missing.
- **With nothing from the author, there is no such text** (`fileDisplayDetail` is null).
- **The description is never called a version**, since nothing says whether it is one ([§1](#1-why-this-is-a-suggestion-system)).
