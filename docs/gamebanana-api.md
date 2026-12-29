# GameBanana API

How GameBanana's API works and how to use it: which of the two APIs to call, how to browse, filter and download, what the fields mean, and where it misleads.

| To read about | Go to |
|---|---|
| Which API and which version | §1 |
| Field names, parameters, pages, errors, caching | §2 |
| Which endpoint gives what | §3 |
| Sorting and filtering a list | §4 |
| A mod's fields, its category, tags and images | §5 |
| A mod's files | §6 |
| Adult content | §7 |
| Downloading, resuming, server speeds | §8 |
| Categories | §9 |
| The old API | §10 |
| Every trap in one list, and how to recheck this document | §11 |

Not here: what this app does with it. See [`app-architecture.md`](app-architecture.md) for the client, [`marketplace.md`](marketplace.md) for Browse, [`update-checks.md`](update-checks.md), [`downloads.md`](downloads.md), [`metadata-autofill.md`](metadata-autofill.md), [`origin-tracking.md`](origin-tracking.md) and [`patch-destinations.md`](patch-destinations.md).

**Everything here was seen in the live API**, without an account or cookies, on 2026-08-01 and again on apiv13 on 2026-08-15. Facts found later have their own date. The API has no documentation of its own, so what isn't written here has to be tried out.

The examples use the game id of ZZZ, **`19567`**, a real mod (`698834`) and a real file (`1770600`), and can be pasted into a terminal.

---

## 1. There are two APIs. Use apiv13.

**apiv13 is what GameBanana's own site calls**, and it returns what a whole screen needs in one request. The old Core API filters too poorly to browse with.

| | **apiv13** | **Core API (legacy)** |
|---|---|---|
| Base | `https://gamebanana.com/apiv13` | `https://api.gamebanana.com` |
| Documented | **No**, there is no `/apidocs` page | **Yes**, at <https://api.gamebanana.com/>, and it can list its own fields ([§10](#10-the-legacy-core-api)) |
| Used by | GameBanana's own site | Other apps, older tools |
| Filtering | 4 filters and 7 sorts ([§4](#4-sorting-and-filtering)) | 1 filter and 3 sorts |
| Shape | A response per screen (`ProfilePage`, `DownloadPage`) | You pick the fields (`?fields=a,b,c`) |

### Versions, and why v13 rather than v11 or v12

**v11, v12 and v13 all answer today**, and v11 announces no end date. But the site itself no longer uses v11's image field, and such a field can break without notice.

**The only differences found are the image field and `_sPayType`:**

| | v11 | v12 | v13 |
|---|---|---|---|
| `_aPreviewMedia` | ✅ | ✅ | ❌ removed |
| `_aPreviewContent` | ❌ | ✅ | ✅ |
| `_sPayType` (`free` / `freemium`) | ❌ | ✅ | ✅ |

Sorts, filters, the `_nPerpage` limit, the error format, `DownloadPage`, `Mod/Categories`, `Game/<id>/ProfilePage`, `Subfeed`, `_aFiles` and downloads were compared and are the same. An unknown route is answered differently ([§2](#errors)).

**Skip v12.** It is a step in between that carries both image fields and has nothing v13 lacks. The images themselves are in [§5](#images).

### No authentication, for anything we do

**Reading needs no key, no OAuth and no login.** That covers browsing, mod pages, file lists and **downloads**, adult mods included ([§7](#7-nsfw-and-content-ratings)). The Core API's `App/Authenticate` is for apps that act as a user, to post or like.

---

## 2. Conventions you need before reading any response

### Field-name prefixes are types

| Prefix | Type | Example |
|---|---|---|
| `_id…` | row id (int) | `_idRow` |
| `_s…` | string | `_sName`, `_sProfileUrl` |
| `_n…` | number | `_nLikeCount`, `_nFilesize` |
| `_b…` | boolean | `_bIsObsolete` |
| `_a…` | array or object | `_aFiles`, `_aSubmitter` |
| `_ts…` | **Unix time in seconds** | `_tsDateAdded` |
| `_ds…` | date as a *string* | `_dsReleaseDate` |
| `_csv…` | comma-separated input parameter | `_csvProperties` |
| `_h…` | height in pixels | `_hFile220` |

Two exceptions:

- **`_nStatus` is a string**: `"0"` on ordinary mods, `"6"` on the one withheld mod looked at.
- **A `_ts…` of `0` means "never"**, not 1970.

### Request parameters

Everything goes in the query. Array parameters use PHP's brackets and **must be URL-encoded**:

```bash
# _aFilters[Generic_Game]=19567
curl 'https://gamebanana.com/apiv13/Mod/Index?_aFilters%5BGeneric_Game%5D=19567&_nPerpage=5'
```

The common ones are `_nPage` (counts from 1), `_nPerpage`, `_sSort`, `_aFilters[…]` and `_csvProperties`.

**An unknown parameter is ignored without a word.** `_sPeriod`, `_nPeriod`, `_sTimePeriod`, `_sRange` and `_sDateRange` all gave `200` on `Mod/Index`, with exactly the same bytes as without them. Only the parameters it knows are checked, such as `_aFilters[…]`, `_sSort` and `_nPerpage`. So a request that succeeds doesn't prove that a parameter works: change its value and see whether the results change.

### Pagination

```json
{ "_aMetadata": { "_nRecordCount": 5149, "_nPerpage": 50, "_bIsComplete": false },
  "_aRecords": [ … ] }
```

- `_nRecordCount` is the number of matches over all pages.
- `_bIsComplete: false` means that there are more pages.
- **`_nPerpage` goes up to 50 on `Index` and `Subfeed`.** Asking for 100 is an error (`INVALID_PERPAGE`).
- **Search gives at most 15 and doesn't say so.** Read the number back from `_aMetadata`, and don't trust the one you asked for.
- **`Mod/<id>/Updates` gives 5 unless asked for more.**
- **`TopSubs` and `Mod/Categories` ignore `_nPerpage`** and return everything.
- **`Mod/Multi`, `Mod/Categories` and `TopSubs` return a bare array**, without `_aMetadata` and `_aRecords`. One parser for all responses doesn't fit.

### Errors

The HTTP status gives the kind, and the body the detail:

```json
{ "_sErrorCode": "INPUT_ERRORS",
  "_aErrorData": { "_sSort": { "_sErrorCode": "UNKNOWN_SORT",
                               "_sErrorMessage": "Sort alias not recognized" } } }
```

Codes seen: `NO_SUCH_RECORD` (404), `INPUT_ERRORS` (400, with a reason per parameter), `UNKNOWN_FILTER`, `INVALID_FILTER_VALUE`, `UNKNOWN_SORT`, `UNKNOWN_PROPERTY`, `VALUE_NOT_ALLOWED`, `INVALID_PERPAGE`.

**An error never lists the values that are allowed.** That is why [§4](#4-sorting-and-filtering) does.

**A missing mod gives `404`** on `Mod/<id>/ProfilePage`, `/DownloadPage` and `/Updates`, with `{"_sErrorCode": "NO_SUCH_RECORD", "_sErrorMessage": "This Mod doesn't exist"}`. `Mod/Multi` gives `400` instead ([§3](#bulk--modmulti)).

**An unknown *route* gives `200` and an HTML page on v13**, which a JSON client sees as a parse error. v11 and v12 give `404` with `{"_sErrorCode": "NO_SUCH_ROUTE"}`.

**A `200` can be completely empty, and that passes.** Two requests in a row for `Mod/712159/ProfilePage` gave `200`, `content-type: application/json` and a body of **zero bytes**. A minute later the same address gave 14,926 bytes of good JSON. `/Updates` did the same for that mod, while other mods answered normally, so it is no rate limit.

- **Try again, and don't report a changed format.** Parsing the empty body gives "Unexpected end of input", which suggests the wrong thing. There is no `Retry-After`.
- **Never cache it**, or any body that couldn't be parsed. A cache of ten minutes would turn a short fault into a page that stays broken for ten minutes, however often the user tries again.

### Caching and rate limits

**One address can answer with two sets of headers**, depending on whether Cloudflare has a copy (2026-10-23):

| | From GameBanana itself | From Cloudflare's copy |
|---|---|---|
| When | The first one or two requests | After that |
| `cf-cache-status` | `BYPASS` | `MISS`, then `HIT` with an `age` |
| `content-type` | `application/json; charset=UTF-8` | **`text/html; charset=UTF-8`**, around the same JSON |
| `cache-control` | **none** | `public, max-age=600` |

This was the same on v11, v12 and v13, for `Mod/<id>/ProfilePage`, `/DownloadPage`, `/Updates`, `Mod/Index`, `Mod/Multi`, `Mod/Categories`, `Game/<id>/ProfilePage`, `Subfeed`, `TopSubs` and `Wip/<id>/ProfilePage`.

- **Read the body as JSON in UTF-8, whatever the header says.**
- **Give your cache a time of its own**, since the header may be missing. Ten minutes matches Cloudflare's copy.

**No rate limit is published.** There is no `RateLimit-*` header, and no `Retry-After` on normal answers. 30 requests at the same time all gave `200`. Be careful anyway: back off on `429` and `503`, limit bulk work and let it be cancelled, and cache a lot.

**Send a `User-Agent` with the app's name and version**, and don't pose as a browser.

---

## 3. The endpoints that matter

| Endpoint | Returns |
|---|---|
| `GET /apiv13/Game/<gameId>/ProfilePage` | The game, **its sections and its top mod categories** ([§9](#9-sections-and-categories-how-to-build-a-filter-tree)) |
| `GET /apiv13/Mod/Categories?_idGameRow=<id>&_sSort=…` | A game's top categories |
| `GET /apiv13/Mod/Categories?_idCategoryRow=<id>&_sSort=…` | A category's **subcategories** |
| `GET /apiv13/Mod/Index?_aFilters[…]&_sSort=…` | Mods, filtered and sorted. The one to browse with |
| `GET /apiv13/Game/<gameId>/Subfeed` | The game's activity feed |
| `GET /apiv13/Game/<gameId>/TopSubs` | **The best of seven periods**, 3 for each ([§3.1](#31-top-submissions--gameidtopsubs)) |
| `GET /apiv13/Util/Search/Results?_sModelName=Mod&_sSearchString=…` | Text search |
| `GET /apiv13/Mod/<id>/ProfilePage` | Everything about one mod |
| `GET /apiv13/Mod/<id>/DownloadPage` | A mod's files, without its dates |
| `GET /apiv13/Mod/<id>/Updates` | The author's update posts |
| `GET /apiv13/Mod/Multi?_csvRowIds=…&_csvProperties=…` | **Many mods in one request, with the fields you choose** |
| `GET /apiv13/File/<id>` | One file, without the mod it belongs to ([§6](#a-file-id-cannot-be-turned-back-into-a-mod-id)) |

### Browsing — `Mod/Index`

**The list to browse with, since it can be filtered and sorted:**

```bash
# UI mods for ZZZ, most liked first
curl 'https://gamebanana.com/apiv13/Mod/Index?_aFilters%5BGeneric_Game%5D=19567\
&_aFilters%5BGeneric_Category%5D=30395&_sSort=Generic_MostLiked&_nPerpage=20&_nPage=1'
```

Its records are the short form of a mod ([§5](#5-the-mod-object)), enough for a card and not for a mod's page. It ignores `_csvProperties`.

### `Subfeed` vs `Index`

**`Game/<id>/Subfeed` takes no filters, and only `default` as its sort.** It does take `_sName`, which is what the search box on a game's page sends (`Subfeed?_sSort=default&_sName=…`). It covers **every kind of submission**, so Questions and Tools come back beside mods. It suits a "what's new" strip. For anything the user can control, use `Index`.

### Three ways to look a mod up by name

Tried with the exact title of one ZZZ mod:

| Request | Matches | Results |
|---|---|---|
| `Mod/Index` with `_aFilters[Generic_Name]=contains,<text>` | The text anywhere in the **title**, in any case. Mods only. Combines with a category and a sort | 1 |
| `Game/<id>/Subfeed?_sName=<text>` | The same, over every kind of submission. No filters or sort | 1 |
| `Util/Search/Results?_sSearchString=<text>` | **Any one word** of the text, in the title, description, readme, tags, studio, submitter or credits | 714 |

Use the first to find a title. The third is for loose matching, such as on a folder's name.

### 3.1 Top submissions — `Game/<id>/TopSubs`

**The only source of "best of this week"**:

```bash
curl 'https://gamebanana.com/apiv13/Game/19567/TopSubs'
```

It returns a **bare array of 21 entries, three for each of seven periods**, named in `_sPeriod`: `today`, `week`, `month`, `3month`, `6month`, `year` and `alltime`.

- **It takes no parameters.** `_nPerpage` and `_sPeriod` are ignored.
- **`Mod/Index` can't replace it.** That has no filter on dates, and like counts elsewhere are totals since the mod was published.

An entry has its own shape:

| Field | Notes |
|---|---|
| `_sModelName` | **Not always `Mod`.** Every kind of submission is ranked, so a work in progress can win a period ([§3.2](#32-wips--wip)) |
| `_idRow` | An id within that model. Only a `Mod` entry's id can be opened with `Mod/<id>/ProfilePage` |
| `_sPeriod` | The period it won |
| `_sName`, `_sProfileUrl` | |
| `_aPreviewContent.screenshot` | The cover. `_sFile` is an 800 px version here and not the original, with `_sFile220` beside it |
| `_sInitialVisibility` | On every entry ([§7](#7-nsfw-and-content-ratings)) |
| `_aSubmitter`, `_nLikeCount`, `_nPostCount` | |
| `_aRootCategory` | The top category only, so it doesn't name the character. `Mod/Multi` with `_aCategory` does ([below](#bulk--modmulti)) |
| `_sDescription` | A short line of text, on only 2 or 3 of the 21 |

**Most of ZZZ's entries are adult**: 20 of 21 were `warn` or `hide` on 2026-08-05, and 19 on 2026-08-15. A client that leaves those out shows almost nothing here, so it shouldn't show headings over empty rows.

### 3.2 WIPs — `Wip`

**A WIP (work in progress) is a creator's progress post**: screenshots, how far it is, and only sometimes a file. It is a model of its own beside `Mod` (`_sModelName` is `Wip`, and the site writes "WiP"), with its own routes, ids and pages (`https://gamebanana.com/wips/<id>`). Measured on ZZZ on 2026-10-23:

```bash
curl 'https://gamebanana.com/apiv13/Wip/Index?_aFilters%5BGeneric_Game%5D=19567&_nPerpage=50'
curl 'https://gamebanana.com/apiv13/Wip/104523/ProfilePage'
curl 'https://gamebanana.com/apiv13/Wip/Multi?_csvRowIds=104523,104264&_csvProperties=_idRow,_aFiles'
```

**An id means nothing without its model.** WIP 104523 is ZZZ's "Void Hunter Eldreda", and mod 104523 is a map for Counter-Strike: Source, "de_urbanwarfare". Ask `Mod/<id>/ProfilePage` for a WIP's id and it gives `200` with that other mod, and nothing shows the mistake. The other way round fails (`Wip/698834/ProfilePage` is a `404`), but only because WIP ids are lower: ZZZ's highest was 104523.

- **It has the same routes as a mod.** `Wip/Index` takes `_aFilters[Generic_Game]` and gives pages (224 ZZZ WIPs). `Wip/<id>/ProfilePage`, `Wip/<id>/DownloadPage` and `Wip/Multi` work like those under `Mod/`, on v11 and v13. A missing id gives `404` with `NO_SUCH_RECORD`, "This WiP doesn't exist".
- **Its page is a mod's page without the install fields.** It has `_sName`, `_aSubmitter`, `_aGame`, `_aTags`, `_aPreviewContent.screenshots` (images under `img/ss/wips`), `_sInitialVisibility` and the usual counts. It has no `_sVersion`, `_tsDateUpdated`, `_aRequirements` or `_aContentRatings`.
- **Fields only a WIP has:** `_sDevelopmentState` (`In Development`, `Completed`, `On Hold`, `Canceled`), its key `_akDevelopmentState` (`indev`, `comp`, `onhold`, `cancel`), and `_iCompletionPercentage`.
- **Its category is a `WipCategory`.** ZZZ has two, `Skins` (`2389`) and `Other/Misc` (`2383`), so it doesn't name a character.
- **Most have nothing to install.** 37 of the 224 have `_aFiles`, 61 files in all, with ordinary `/dl/<fileId>` links. The others give `_aFiles: null` on `Wip/Multi`, and leave the key out on `ProfilePage` and `DownloadPage`. `_bHasFiles` says `true` for all 224 in the list, so it is no use.
- **A finished WIP links to what it became.** `_aFinishedWork._aFinishedWorksOnGameBanana` gives `_sName`, `_sModelName` and `_sProfileUrl`, but no `_idRow`: the id is the last part of the address. 63 of the 224 had one, for 61 mods and 2 tools. Links to other sites are in `_aRemoteFinishedWorkUrls`.

On that day 1 of `TopSubs`' 21 entries was a WIP, in `today`, and the other 20 were mods. No other model has been seen there.

### Search — `Util/Search/Results`

```bash
curl 'https://gamebanana.com/apiv13/Util/Search/Results?_sModelName=Mod\
&_sSearchString=ellen&_idGameRow=19567&_nPage=1'
```

**This is the site's `/search` page, and it matches any one word of the text**, so a whole title returns hundreds of mods that share a word with it.

- `_sModelName` is what to search: `Mod`, `Sound`, `Thread`, `Member` and so on.
- **`_idGameRow` limits it to one game.** `Index` uses a filter for that, and neither takes the other's form.
- **At most 15 per page**, whatever is asked.
- `_csvFields` picks where to look: `name`, `description`, `article`, `attribs`, `studio`, `owner`, `credits`. `_csvFields=name` took 714 results down to 33. It still matches single words, so to find a title use `Index`'s name filter ([above](#three-ways-to-look-a-mod-up-by-name)).
- `_sOrder` sorts: `best_match`, `popularity`, `date`, `udate`.

### Mod detail — `Mod/<id>/ProfilePage`

**One request has everything a mod's page shows.** Its top-level keys:

```
_idRow _sName _sText _sVersion _sProfileUrl _sDownloadUrl _sLicense _sCommentsMode
_sPayType _sInitialVisibility _nStatus
_tsDateAdded _tsDateModified _tsDateUpdated
_aGame _aCategory _aSuperCategory _aSubmitter _aTags _aCredits _aContributingStudios
_aPreviewContent _aFiles _aArchivedFiles _aEmbeddables _aLicenseChecklist _aFeaturings
_aContentRatings _aRequirements _bAdvancedRequirementsExist _aWithholdNotice
_nLikeCount _nViewCount _nDownloadCount _nPostCount _nThanksCount _nSubscriberCount
_nUpdatesCount _bHasUpdates _nAllTodosCount _bHasTodos
_bIsObsolete _bIsPrivate _bIsTrashed _bIsWithheld _bIsPorted _bCreatedBySubmitter
_bAcceptsDonations _bAccessorIsSubmitter _bFollowLinks _bGenerateTableOfContents
_bShowRipePromo
```

Pages fetched since October 2026 also have `_aMetadata`, `_sLang` and usually `_aAiUsage`, the author's statement on the use of AI (`{"art":"no","concept":"no"}`).

**A key with nothing to say is often left out** instead of being empty. That happens with `_tsDateUpdated`, `_aSuperCategory`, `_aArchivedFiles`, `_aContentRatings` and `_aRequirements`.

#### `_aRequirements` — the author's own dependency list

**The site's "Dependencies and prerequisites required to use this Mod", and the field where an author can name another mod.** It is a list of `[label, url]`. Both are free text, and either can be empty:

```jsonc
// Mod 605460, a patch, naming the mod it patches
"_aRequirements": [["Pulchra - Bottom Heavy", "https://gamebanana.com/mods/585282"]]

// Mod 531649, the ordinary case: a tool on another site
"_aRequirements": [["XXMI", "https://github.com/SpectrumQT/XXMI-Launcher"]]

// A label without a link is common too, even for a graphics setting
"_aRequirements": [["Character Quality -> High", ""]]
```

**Only the address can be read by a program, and only when it is a GameBanana mod.** Among ZZZ mods:

| Mods | Have any requirement | Link to a GameBanana mod |
|---|---|---|
| 100 recently changed | 16% | 6%, *all* to one shader tool (531649) |
| 68 the size of a patch (≤ 12 MB) | 18% | 9%: four of six to the mod being patched, two to a shared normal-map fix |

So use it as a hint and not as a fact. `_bAdvancedRequirementsExist` only says that the author used the site's structured editor.

### The file lists alone — `Mod/<id>/DownloadPage`

**`_aFiles` and `_aArchivedFiles`, at a quarter of `ProfilePage`'s size, but not enough to check for updates.** It lacks `_tsDateAdded`, `_tsDateUpdated`, `_bIsObsolete` and `_bIsPrivate`, and also `_idRow`. Besides the files it has `_bIsTrashed`, `_bIsWithheld`, `_sLicense`, `_sSubmitterInstructions` (HTML), the owner's name in `_aOwner`, and the donation fields.

**`Mod/Multi` for one id is complete and smaller.** For two mods:

| | Mod 1 | Mod 2 |
|---|---|---|
| `Mod/Multi`, one id, ten fields | 7.7 KB | 11.3 KB |
| `DownloadPage` | 8.1 KB | 11.8 KB |
| `ProfilePage` | 31.3 KB | 47.6 KB |

### Releases and changelogs — `Mod/<id>/Updates`

**The author's update posts, in pages**: `_idRow`, `_sName` (a title such as `Version 1.5`, often the closest thing to a real version number), `_tsDateAdded`, `_sProfileUrl`, and the text in `_sText`.

**`_aFileRowIds` is the field that matters most.** It lists the files that belong to the post. Two files that went up with it are the author's word that they are variants of one release, and not an old and a new version. No comparison of `_sVersion` and `_sDescription` can tell that. A file added to the post later can be either.

```jsonc
// mod 549029, "Version 1.5"
"_aFileRowIds": [1484606, 1484607]   // SFW and NSFW, two minutes apart, one release
// mod 675945, "Orginal Proportions added"
"_aFileRowIds": [1701141, 1701140, 1701139, 1701164]  // three variants and a re-upload
```

In the second, 1701139 is the `.rar` of "Original (CBT) Proportions w/glasses", now deleted. The author put it up again under the same label as the `.zip` 1701164, 46 minutes after the `.rar` and 39 minutes after the post.

Measured over the 1533 posts of 310 ZZZ mods:

- **`_aFileRowIds` keeps deleted files.** 317 posts list more than one file, and 229 of those list at least one that the mod's page no longer has.
- **The post's own `_aFiles` has exactly the ones still listed**, current or archived, as full records with the same `_tsDateAdded` as on the page. So the post gives a deleted file's id and not its date. `File/<id>` does give that ([§6](#a-file-id-cannot-be-turned-back-into-a-mod-id)). When none is left the key is absent: 1012 of the 1533 posts.
- **A file can be added after the post went up.** That changes the post's `_tsDateModified`: 73 late files, all from at or before that time. Authors do this to put a new version in an old post, often deleting the old file (mod 715645 added 1.2.2 to its post for 1.2.1 sixteen days later), or to replace a broken file minutes to hours after posting. A post that was never edited has `_tsDateModified` 0.
- **A file can be in two posts.** Mods 558182, 569655 and 630328 each have one.

So **the files of one post aren't always one release**.

Also good to know:

- **Five posts per page unless you ask for more**, and a busy mod has 50 (`531649`). The first page is enough to learn about the newest release.
- **`_bHasFiles` can't be trusted.** It says `false` on posts that do have files.
- **`Update/<id>/ProfilePage`** gives one post, with `_aFiles` under the same rule.
- **The shape differs between mods.** One feed has `_aChangeLog` (`[{text, cat}]`) and no `_sVersion`, and another the reverse. Read it leniently.
- **`_aPreviewContent` is a stock picture**, `DefaultEmbeddables/Update.jpg`, and not one of the update.

### Bulk — `Mod/Multi`

**Many mods in one request, with only the fields you ask for:**

```bash
curl 'https://gamebanana.com/apiv13/Mod/Multi?_csvRowIds=698834,605830\
&_csvProperties=_idRow,_sName,_sVersion,_tsDateUpdated,_aFiles,_bIsObsolete'
```

It returns a bare **array**, in the order asked. 60 ids in one address are known to work. **It is the right call for a single mod too**, when you only need some fields ([sizes above](#the-file-lists-alone--modiddownloadpage)).

**Which fields it takes:**

| Accepted | Refused with `UNKNOWN_PROPERTY` (400) |
|---|---|
| `_idRow`, `_sName`, `_sProfileUrl`, `_sVersion`, `_aSubmitter` | `_sInitialVisibility` |
| `_tsDateAdded`, `_tsDateUpdated` and the other dates | `_aArchivedFiles`, though its files do come ([below](#what-to-know-about-modmulti)) |
| `_bIsObsolete`, `_bIsPrivate`, `_bIsTrashed`, `_bIsWithheld` | `_bHasFiles` |
| `_aFiles`, `_nDownloadCount` | `_sPayType` |
| `_aCategory`, `_aRootCategory`, `_aSuperCategory` (the last two 2026-12-02) | `_aPreviewMedia` on v13 |
| `_aPreviewContent` | `_aPreviewContent` on v11 |

#### What to know about `Mod/Multi`

- **It has what a list lacks**: the download count, the files, and `_aCategory` with its id, for a whole page of mods at once (2026-10-21). `_aCategory` is the mod's own category: the character for a skin, or the top category for a mod filed directly under one. A day-old mod gives `_nDownloadCount: 0`, a real zero.
- **It can't say whether a mod is adult**, though it can give its cover. The blurred copy of a cover, `_sFile220Sfw`, isn't a substitute: mod `541825`, in a library of 57, is `hide` on its page and has none ([§7](#7-nsfw-and-content-ratings)).
- **`_aFiles` has current *and* archived files together**, where a mod's page keeps them apart. For mod `531649` it gave 14, against 6 and 8 on the page, with the same ids. Read `_bIsArchived`, which both responses fill in, and never the key a file came under.
- **A withheld mod comes back empty and isn't marked as withheld.** For three withheld ZZZ mods (`581980`, `586490`, `643580`) `Multi` gave `_idRow` and `_sName`, `null` for `_aFiles`, `_sVersion`, the dates and `_bIsObsolete`, and `_bIsWithheld: false`. It also gives `null` for `_nDownloadCount` and `_aCategory` (`581980`, 2026-10-21). Their `ProfilePage` is complete and says `_bIsWithheld: true`.
  - **The sign is a `null` `_tsDateAdded`**, since every published mod has that date. Ask for the `ProfilePage` then.
  - Adult content isn't the cause: five `hide` mods that aren't withheld came back complete.
  - A trashed mod is empty too, but does say `_bIsTrashed`.
- **One unknown id fails the whole request**: `400`, `INPUT_ERRORS`, with `NO_SUCH_RECORD` under `_csvRowIds`. The message names only the *first* bad id, so there may be more. To find them, split the list in half and try again, down to single ids. Do that only when `_aErrorData` names `_csvRowIds`: any other error comes back for every half too.

---

## 4. Sorting and filtering

**These lists were found by trying**, since an error never names the allowed values.

### `_sSort` on `Mod/Index`

| Alias | Order |
|---|---|
| `Generic_MostLiked` | Most likes |
| `Generic_MostDownloaded` | Most downloads |
| `Generic_MostViewed` | Most views |
| `Generic_Newest` | Newest submissions |
| `Generic_Oldest` | Oldest submissions |
| `Generic_LatestModified` | Recently updated |
| `Generic_LatestComment` | Recent discussion |

Refused: `Generic_LatestAdded`, `Generic_Alphabetical`, `Generic_Featured`, `Generic_Random`, `Generic_MostFollowed`, `Generic_MostPosts`, and every lowercase form (`new`, `popular`, `updated`, …).

#### `Generic_Newest` is *submitted*, not *updated* — and it hides live mods

**It sorts by `_tsDateAdded`, the day a mod was first published**, so a mod updated an hour ago stays at its old place. One submitted on 2026-05-10 and updated on 2026-08-05 was **more than 420 mods down** in `Generic_Newest`, and on page 1 of `Generic_LatestModified`. For "what's new", use `Generic_LatestModified`.

#### There is no "ripe" sort, and this is the gap that will confuse you

**The website sorts by its own "ripe" ranking, and neither API is known to offer it.** So a list from `Mod/Index` can't match the order on the site, and a mod that stands out there can seem to be missing.

- **apiv13 refused nine likely names** with `UNKNOWN_SORT`: `Generic_Ripe`, `Ripe`, `Generic_MostRipe`, `Generic_Ripest`, `Generic_Hot`, `Generic_Trending`, `Generic_Popular`, `Generic_Best`, `Generic_Relevance`. That is no proof, since it can't list its own sorts.
- **The Core API lists its sorts, and has only `["id", "name", "udate"]`.** That says nothing about apiv13, whose seven aren't in that list either.

What comes closest:

| To get | Use | But |
|---|---|---|
| What the site shows first | `Game/<id>/Subfeed` | New and updated mixed, **no filters or sort**. The mod 420 down in `Generic_Newest` was 3rd here |
| Mods being worked on | `Mod/Index` with `Generic_LatestModified` | The order differs from the site |
| What is popular now | [`Game/<id>/TopSubs`](#31-top-submissions--gameidtopsubs) | 21 entries, and no list to filter |

### `_aFilters` on `Mod/Index`

| Filter | Value | Notes |
|---|---|---|
| `Generic_Game` | game id | `19567` for ZZZ. Always send it |
| `Generic_Category` | category id | Any level, and **always with its subcategories** ([below](#a-category-filter-includes-the-subcategories)) |
| `Generic_Submitter` | member id | Everything by one author ([below](#mods-by-one-author)) |
| `Generic_Name` | `contains,<text>` or `equals,<text>` | Part of the title, or all of it ([below](#the-name-filter)) |

Refused: `Generic_Tag`, `Generic_ContentRating`, `Generic_HasFiles`, `Generic_Featured`, `Generic_Section`, `Generic_RootCategory`. **So tags and adult content can only be filtered after fetching.**

#### A category filter includes the subcategories

That is so at every level. Sunbringer (`52084`) gives all 15 of its mods, 11 of which are filed under one of its members (2026-12-02). **There is no filter for a category without its children.** For that, read every page and keep the records whose `_aSubCategory` is the category itself.

The count can differ a little from the category's `_nItemCount`: 4591 against 4589 for Character Skins.

#### Mods by one author

Measured on 2026-10-21:

- `Generic_Submitter` combines with `Generic_Game`, `_sSort` and `_nPerpage=50`, and `_nRecordCount` is then the author's number of mods for the game.
- **An unknown member gives `200` and an empty page**, the same as a member without mods for the game. They can't be told apart. A value that isn't a number gives `400 INVALID_FILTER_VALUE`.
- **Only `_sAvatarUrl` can be relied on in `_aSubmitter`.** Both lists that were saved have it. One also has `_sHdAvatarUrl` and the other `_sUpicUrl`, and neither has `_sUserTitle`.

#### The name filter

- **The operator comes first, then a comma, then the text.** Text without one, `starts,…` and an empty text give `INVALID_FILTER_VALUE`.
- `contains` finds the text anywhere in the title, in any case.
- **Spaces around the text count**, so trim it.
- **A comma in the text means "or"**: `contains,ZZMI,Censor` finds titles with either.

### `_sSort` on `Mod/Categories`

**It is required, and takes only these two.** The `Generic_*` names are refused, and so is the value it falls back on by itself (`most_items`), so leaving it out is always an error.

| Alias | Order |
|---|---|
| `a_to_z` | By name |
| `count` | Most items first |

---

## 5. The mod object

**A list gives a short record and `ProfilePage` the full one.** "List" below means `Mod/Index` and `Util/Search/Results`.

| Field | Where | Meaning |
|---|---|---|
| `_idRow` | both | **The mod's id**, and the thing to remember it by |
| `_sName` | both | Title |
| `_sProfileUrl` | both | The page for people, `https://gamebanana.com/mods/<id>` |
| `_sVersion` | both | The author's version (`"v3.1.0"`, `"1.1"`). Free text, **not** semver, and often an empty string |
| `_sText` | profile | The description, in **HTML** and not markdown |
| `_tsDateAdded` | both | First published |
| `_tsDateUpdated` | both | The last update post, with or without a new file: of 761 ZZZ mods, 13 had one more than a day newer than the newest file they still offer, 9 of them for a post with no file (2026-12-26). So it can't say that there is a newer file. **Absent on a mod that was never updated**, so it can't stand in for `_tsDateAdded`. The two are often far apart |
| `_tsDateModified` | both | Last edit of *any* kind, trivial ones included |
| `_aSubmitter` | both | `_idRow`, `_sName`, `_sProfileUrl`, `_sAvatarUrl` |
| `_aRootCategory` | list | The **top** category, "Character Skins" for a skin |
| `_aSubCategory` | list | The **mod's own** category, for ZZZ usually the character. Absent on a mod filed directly under a top one |
| `_aCategory`, `_aSuperCategory` | profile, `Multi` | The mod's own category and the one above it ([below](#three-spellings-of-category)) |
| `_aTags` | both | The author's tags, in **two shapes** ([below](#_atags-has-two-shapes)). Often empty |
| `_aPreviewContent` | both | Images, in **two shapes** ([below](#images)) |
| `_sPayType` | both | `free` or `freemium` (43 and 7 of 50). Not on v11 |
| `_nLikeCount`, `_nViewCount`, `_nPostCount` | both | In a list, likes and posts can be absent, probably when there are none: of 78 saved records 7 have no `_nPostCount` and 1 no `_nLikeCount`, and none has a `0` |
| `_nDownloadCount` | profile, `Multi` | **Not in a list** |
| `_bHasFiles` | list | Meant to say whether there is something to download. It was `true` on every record saved, and is wrong on WIPs and update posts ([§3](#3-the-endpoints-that-matter)) |
| `_bIsObsolete` | both | The author says it is superseded. That is **not** the same as gone |
| `_bIsPrivate`, `_bIsTrashed` | profile, `Multi` | Removed or hidden. Read these, and don't guess from a 404 |
| `_bIsWithheld` | profile | Held by GameBanana over a rule the author has to fix. `_aWithholdNotice` says since when (`_tsDateWithheld`), which rules (`_aRulesViolated`) and the kind (`_sType`). The only kind seen is `softhold`, where the page and files stay public. **`Mod/Multi` says `false`** and gives an empty record ([§3](#bulk--modmulti)) |
| `_bHasUpdates`, `_nUpdatesCount` | profile | Whether `Mod/<id>/Updates` has anything. `false` and `0` when it hasn't |
| `_sInitialVisibility` | both | How to treat adult content ([§7](#7-nsfw-and-content-ratings)) |
| `_bHasContentRatings` | list | Whether it has ratings, and not which |
| `_aContentRatings` | profile | Which ratings. Absent on a mod without any |

### Which fields a listing actually omits

- **`_nDownloadCount`.** One `Mod/Multi` for the page's ids gets it. A client must keep "not given" apart from zero, or it shows "0 downloads" on a mod with 40,000.
- **`_aContentRatings`.** A list only has `_bHasContentRatings`, so a card can say *that* a mod is rated, and only its page can say why ("Skimpy Attire").
- **`_aFiles` and `_aArchivedFiles`.** On a profile, `_aArchivedFiles` is **absent, and not empty**, when there are none ([§6](#6-files--_afiles-and-_aarchivedfiles)).
- **All images but the cover.** The rest need the profile.

### Three spellings of "category"

| Response | The mod's own category | Above it |
|---|---|---|
| `Mod/Index`, `Util/Search/Results` | `_aSubCategory` | `_aRootCategory` |
| `Mod/<id>/ProfilePage` | `_aCategory` | `_aSuperCategory` |
| `Mod/Multi` | `_aCategory` | `_aRootCategory` or `_aSuperCategory`, whichever you ask for |

**When a mod is filed directly under a top category, one key is absent**: `_aSubCategory` in a list, `_aSuperCategory` on a profile. So look for the own category first, and then the one above.

**A list doesn't give a category's id.** It is only in the address in `_sProfileUrl` (`https://gamebanana.com/mods/cats/30341`), and has to be read from there. It matters, because `Generic_Category` takes nothing else. The profile and `Mod/Multi` do give `_idRow`.

**What is "above" differs too.** Mod `749518` is filed under "Eldreda Sunbringer" (`52085`), a member of the agent Sunbringer, and `749447` under "Sunbringer" itself (`52084`), a child of Character Skins (`30305`) (2026-12-02):

| Response | `749518` | `749447` |
|---|---|---|
| Profile | `_aCategory` 52085, `_aSuperCategory` 52084 | `_aCategory` 52084, `_aSuperCategory` 30305 |
| List | `_aSubCategory` "Eldreda Sunbringer", `_aRootCategory` "Character Skins" | `_aSubCategory` "Sunbringer", `_aRootCategory` "Character Skins" |
| `Mod/Multi` | `_aCategory` 52085, `_aRootCategory` 30305, `_aSuperCategory` 52084 | `_aCategory` 52084, `_aRootCategory` 30305, `_aSuperCategory` 30305 |

`_aSuperCategory` is one step up, and `_aRootCategory` is always the top. Every response names the mod's own category, so go by its id.

**Under Character Skins, the category is the best statement of who a mod is for.** The author picked it from a list, while the title and tags are free text.

- **Its name is the character's full name in the game**: "Ellen Joe", "Anby Demara", "Von Lycaon", "Soldier 0 Anby".
- **A member's category is named `<member> <agent>`**, "Eldreda Sunbringer", so the name holds both ([§9](#9-sections-and-categories-how-to-build-a-filter-tree)).
- **These aren't characters**: the four top categories ("Character Skins", "Bangboo Skins", "Other/Misc", "UI") and the 22 under Bangboo Skins ("Avocaboo", "Eous", "Sharkboo", …).

### `_aTags` has two shapes

| Response | Shape |
|---|---|
| `Mod/Index`, `Util/Search/Results` | text: `"Software Used: Blender"` |
| `Mod/<id>/ProfilePage` | objects: `{"_sTitle": "Software Used", "_sValue": "Blender"}` |

**Code that knows only the text form finds no tags on a profile**, and no error either.

**Tags aren't keywords.** Authors fill in both halves as they like: `{"Ellen", "Chained school uniforms"}`, `{"cheongsam", "ellen"}`. The most common title is `Software Used`, which is about the author's tools. Of 20 saved records 4 had any tag, and 3 of the 6 different values were about software.

### Images

**`_aPreviewContent` replaces v11's `_aPreviewMedia`, and is the main change in v13.** GameBanana's announcement calls it "unifying image and thumbnail URLs into a single system".

```jsonc
// apiv11                                  // apiv13
"_aPreviewMedia": {                        "_aPreviewContent": {
  "_aImages": [{                             "screenshots": [{   // in a list: "screenshot", one object
    "_sType": "screenshot",                    "_sBaseUrl": "https://images.gamebanana.com/img/ss/mods",
    "_sBaseUrl": "…/img/ss/mods",              "_sFile":    "6a6d7bb20324f.jpg",
    "_sFile":    "6a6d7bb20324f.jpg",          "_sFile220": "sgi_common_thumbs_6a6d7bb20324f_220.webp",
    "_sFile220": "220-90_6a6d7bb20324f.jpg",   "_hFile220": 137,
    "_wFile220": 220, "_hFile220": 137,        "_sFile220Sfw": "…_220_sfw.webp",  // see §7
  }]                                           "_hFile220Sfw": 137,
}                                            }]
                                           }
```

An image's address is `_sBaseUrl`, a slash, and one of the file names. An image can also have a `_sCaption`.

- **The key differs by response.** A profile has `screenshots`, an array with every image. Every list (`Mod/Index`, `Util/Search/Results`, `Subfeed`, `TopSubs`) has `screenshot`, **one object**. Code that reads one of them finds no images in the other, without an error. The same goes for code written for v11.
- **A list has only the cover**: 50 images for 50 records, where v11 sent 420.
- **`_sFile` is the original JPEG, and the smaller sizes are WebP.** Over 8 covers those were 81 KB against v11's 127 KB, 64%. The old JPEG addresses still work.
- **`_wFileNNN` is gone**, and was always equal to `NNN` (534 of 534). `_hFileNNN` is there for every size (388 of 388), except in `TopSubs`, which gives no heights.
- **`_sType` is gone**, as the key says what it is.

### The ladder is not uniform, and cannot be reconstructed

**Which sizes exist differs per image, so look for the `_sFileNNN` keys and never make up a name.** A made-up name often looks right. In most saved v13 responses a smaller size has the original's name in it (`6a6d7bb20324f.jpg` → `sgi_common_thumbs_6a6d7bb20324f_530.webp`), but for 54 of 341 it is unrelated (`66a8054aa3360.jpg` → `sgi_common_thumbs_f971c2553300cb0be23b4b50b45fc62f_530.webp`), sometimes without the size at the end. For a size that isn't there, take another.

Seen on 150 covers in lists and 55 images on profiles (2026-08-15):

| | `_sFile` | 100 | 220 | 530 | 800 |
|---|---|---|---|---|---|
| Cover, in a list | 150/150 | — | 150/150 | 150/150 | — |
| Cover, on a profile | 5/5 | — | 5/5 | 5/5 | — |
| Other image, on a profile | 50/50 | 50/50 | — | — | — |

**A cover has 220 and 530, and any other image has only 100 and the original.** On v11 a cover had 100 as well.

**The originals are small downloads**: 15 images were 2.3 MB and 26 were 5.5 MB, about 115 to 310 KB each. They are compressed JPEGs, but of several megapixels, so it is decoding that needs a limit.

- Pick the size by how large it will be shown.
- Limit decoding separately, since the size you get isn't always the one you asked for.
- A small size that is already on screen can stand in while a larger one loads. Both requests have to be made the same way to share a cache entry.

---

## 6. Files — `_aFiles` and `_aArchivedFiles`

**A mod has many files**: variants, extras and older versions. `_aArchivedFiles` holds the superseded ones, which **can still be downloaded**. Both have the same shape:

| Field | Meaning |
|---|---|
| `_idRow` | **The file's id**, the one in `/dl/<id>`. Remember this and not the name |
| `_sFile` | File name (`remielleswimlite.rar`). Sometimes with a short code of five hex characters added, as in `v614_cac91.zip` |
| `_nFilesize` | Bytes. **Exactly the `Content-Length` of the download** (checked on four files), so it can be used for a space check and for progress |
| `_tsDateAdded` | When it was uploaded, the date to compare for updates |
| `_sVersion` | **This file's version**, apart from the mod's. Absent when the author gave none |
| `_sDescription` | The author's label (`"Full Mod"`, `"white hair ver"`). Meant for the variant. Can be absent |
| `_sDownloadUrl` | `https://gamebanana.com/dl/<fileid>` |
| `_sMd5Checksum` | **md5 of the archive**, to recognise a file the user already has |
| `_nDownloadCount` | Downloads of this file |
| `_bIsArchived` | `true` for a superseded file. **Go by this and not by the array it came in**, since `Mod/Multi` puts both kinds in `_aFiles` ([§3](#bulk--modmulti)) |
| `_sAvState`, `_sAvResult` | Virus scan (`done`, `clean`) |
| `_sAnalysisState`, `_sAnalysisResult`, `_sAnalysisResultVerbose` | A first check of the contents (`done`, `ok`, and a sentence) |

**`_aArchivedFiles` is absent, and not `[]`, when a mod has none.** So "none" and "not in this response" look the same: know which response you are reading. Look in both lists, because an older install matches an archived file far more often than a current one.

### A file id cannot be turned back into a mod id

**No route on either API says which mod a file belongs to** (2026-08-08). So a pasted `gamebanana.com/dl/<fileid>` link helps only when the mod is already known, to pick the file from its lists. A client that takes pasted links should say so, and not search for the link as if it were a name.

| Tried | Result |
|---|---|
| `File/<id>` | The whole file record, even `_aArchiveFileTree` with everything inside the archive. No mod. **It answers for deleted files too**, date included (six tried). `_bIsArchived` is `false` for those, so nothing says that the file was deleted |
| `File/Multi?_csvRowIds=…&_csvProperties=…` | Takes only `_idRow`, `_sModelName` and `_sProfileUrl`. `_aSubmission`, `_aMod`, `_idModRow` and `_aOwner` are `UNKNOWN_PROPERTY` |
| `File/<id>/ProfilePage` | `200`, a lot of PHP warnings, and `{_idRow, _nStatus, _bIsPrivate}` |
| A file's `_sProfileUrl` | Broken: `https://gamebanana.com//<id>`, without the section |
| The Core API's `Data/AllowedFields?itemtype=File` | Nothing better. `sModManagerDownloadUrl()` is `gamebanana.com/mmdl/<id>`, with the file's id again |

### `_sVersion` and `_sDescription` are not reliably version-vs-variant

**Authors write the version in either field, or in neither:**

- **`_sVersion` is often absent, sometimes on *every* file of a mod.** One profile has ten current files without a version, with `_sDescription` `"v3.4"`, `"v3.3"`, `"v3.2"` and so on.
- **`_sDescription` can be anything**: a variant (`"Full Mod"`), a role (`"RabbitFX Fixer EXE Version"`, `"Glow demo"`) or a version (`"v3.4"`). Nothing says which.
- **A mod's current files are often not one release.** One profile offers a `"Main file"` at 7.7, two patch tools at 1.0 and three demos without a version.

So:

- **Don't sort files by version.** The date is no substitute, since it picks the demo when that was uploaded last.
- **Never pick a file for the user when there are several.** No combination of fields tells which is the main one.
- **An md5 match says which file it is, and not that it is safe.** md5 is broken as a security check, so don't call a match "verified". Say "exactly the same as file X on the mod page". `_sAvResult` is the field that says something about safety.

---

## 7. NSFW and content ratings

**The API hides nothing and has no filter for it.** Adult mods are in the lists, and their pages and files are open without an account. GameBanana only says how a mod should be shown, and leaves it to the client:

| Field | Values |
|---|---|
| `_sInitialVisibility` | `show`: as normal. `warn`: behind a warning. `hide`: not unless asked |
| `_bHasContentRatings` | Whether there are ratings (lists) |
| `_aContentRatings` | Which ones (profile), such as `{"sc":"Sexual Content","nu":"Full Nudity","sa":"Skimpy Attire","pn":"Partial Nudity","st":"Sexual Themes"}` |
| `_sFile220Sfw` | A pixelated copy of the cover, in `_aPreviewContent` |

**For ZZZ this is a large share**: 25 of 45 recent submissions had ratings, and one page of 6 records had three `show`, one `warn` and two `hide`.

- **`_sInitialVisibility` is in every list**, so filtering takes no extra request. `Mod/Multi` refuses it ([§3](#bulk--modmulti)).
- **Treat a missing value as `warn`.** It has been on every record so far. If it ever goes, treating it as `show` would uncover adult images without anyone noticing.
- **Filtering happens after fetching**, so `_nRecordCount` and the number of pages count the hidden mods too. A page can end up with fewer items, or none.

### `_sFile220Sfw` — GameBanana now censors the image for you

**A ready-made pixelated copy, of the same size as the 220 one**: 220×137 for the image checked, and 2.8 KB against 12.3 KB. With it, the real image isn't downloaded until the user asks. GameBanana announced it with apiv13 as "content-warning overlays and pixelation for mature content in previews".

- **Only the 220 size has one**, out of 388 sizes looked at. There is none for 100, 530 or the original.
- **It is a different image and not another size.** Code that collects every `_sFile…` key would show the pixelated one to people who want to see everything.
- **It doesn't tell whether a mod is adult.** In 150 recent covers it was on all 88 `hide` and `warn` ones (70 and 18) and none of the 62 `show` ones. But mod `541825` is `hide`, rated `{sa, nu}`, and has none in a list, on its profile or in `Mod/Multi`. It is an older mod, so the copies may not have been made for everything. Go by `_sInitialVisibility`.

---

## 8. Downloading a file

**`_sDownloadUrl` works without a session, referer or cookies**, for archived files too:

```
GET https://gamebanana.com/dl/1770600
  → 302  https://files.gamebanana.com/mods/remielleswimlite.rar
  → 302  https://filecacheNN.gamebanana.com/mods/remielleswimlite.rar
  → 200/206  application/x-rar-compressed
```

- **Follow both redirects**, which go to other hosts. A client that doesn't gets an empty `302`. Dart's `HttpClient` follows them by itself.
- **There is no `Content-Disposition`**, so the file name comes from `_sFile`.
- **`HEAD` works on `/dl/<id>`** with all headers, to check the size or whether the file exists.
- 8 downloads started at the same time all gave `206`.

### How big do files actually get?

694 files of 238 ZZZ mods (2026-08-01):

| median | p75 | p90 | p95 | p99 | max |
|---|---|---|---|---|---|
| 21.9 MB | 42.8 MB | 95.7 MB | 150.1 MB | 358.9 MB | **1244.7 MB** |

9.5% are over 100 MB, 1.4% over 250 MB, and two are over 1 GB. **Most are quick, but a download can't be treated as a short operation.** Dart reads the size of a file over 1 GB correctly (`1244723883`).

### Resume works, and it works from the `/dl/` link

**Ask for the original `/dl/` link again with a `Range` header.** The address after the redirects never has to be saved.

- **`Range: bytes=N-` survives both redirects** and gives `206` with a correct `Content-Range: bytes N-M/total`. `bytes=N-M` works too.
- **Past the end it gives `416`** with `Content-Range: bytes */<total>`.
- **The `ETag` is the same on every server, so `If-Range` is safe.** It is nginx's `hex(mtime)-hex(size)`: `"6a6d2f6d-271697ec"` is a size of `655792108`. `Last-Modified` is the same everywhere too.
- **The result is correct**, checked twice on a file of 655 MB. With three interruptions (`curl -C -`) it was byte for byte the same as a download in one go. With four (Dart's `HttpClient`) its md5 was the published `_sMd5Checksum`. Resuming cost no speed (17–20 MB/s throughout).

**The md5 can be worked out while downloading, at no measurable cost**, and always matched `_sMd5Checksum`. If the archive is deleted after unpacking, that is the only chance: the md5 can't be recovered from the unpacked files, and it later tells *which* file on the page this was.

### Throughput is per-node, and some nodes are badly degraded

**The speed depends on the server ("node") that a download gets, and it changes within minutes.** These are samples, and not lasting properties of a node. They were measured with `curl` or a separate script, except the one rate marked as from the app. Don't compare a speed in the app with these, since how a program reads the data can limit it far more ([`downloads.md`](downloads.md) §2).

| Seen | Speed |
|---|---|
| A healthy node, first session | 14–22 MB/s (655 MB in about 35 s) |
| One Linux machine, through a VPN, 2026-11-29 | 12–17 MB/s |
| `filecache43`, for every file it served | 0.83 MB/s, falling to about 0.08 within the hour |
| One node, a later session | From 2.4 to 26 MB/s within ten minutes |
| `filecache31`, mod `704111`, the same file | About 0.6 MB/s in the app one minute and 12 the next, while `curl` got 10.35 and 12.14 |

- **It is the node, and not the file or the client.** A file that was slow from `filecache43` came at 10 MB/s from `filecache30` and `filecache38`.
- **More connections don't help.** Four at once on a slow node gave about 2 MB/s together.
- **Trying again may or may not give another node.** In the first session every file kept its node, in 10 of 10 tries, and mod `704111` always came from `filecache31`. A second session couldn't repeat that. On 2026-11-29 six files each came from two or three nodes (one from `filecache43`, then 36, then 43, and another from 35, 39 and 20), while another file stayed on one slow node.

**Other nodes often have the file too** (2026-11-29, two probes):

- `jane_vacation_v2.rar` was asked from 15 nodes. The 13 between `filecache20` and `filecache54` gave `206`, though its link led to only one or two of them. `filecache10` and `filecache60` gave `404`. Not every number in between was tried.
- The first megabyte of another file had the same md5 on two nodes.
- `velinauniform_2a1a8.zip`, six seconds from each: `filecache35` 0.45 MB/s, `filecache20` 0.7, `filecache52` 1.5, `filecache45` 4.5, `filecache53` 16.3, `filecache38` 18 (all 101 MB in 5.6 s). Earlier that day `filecache38` gave the same file at 0.25 MB/s.
- **GameBanana documents none of this**, and node names written into a client will stop working.

What this means for a downloader:

- **Never limit the total time.** The 1.24 GB file takes about 25 minutes from a slow node, or longer. Only stop when *no* data has come in for a while.
- **A slow download is worth trying again later**, from where it stopped. Even the same node can be fast a minute later.
- **One slow download says nothing about the client.**

---

## 9. Sections and categories (how to build a filter tree)

**`Game/<id>/ProfilePage` is where navigation starts.**

- **`_aSections`** has the areas of a game: `Mod`, `Sound`, `Wip`, `Thread`, `Blog`, `Concept`, `Poll`, `Project`, `Question`, `Contest` and more. Each has `_sModelName`, `_nItemCount`, `_nCategoryCount` and `_sUrl`.
- **`_aModRootCategories`** has the top mod categories. For ZZZ (2026-08-01):

| Id | Name | Mods | Subcategories |
|---|---|---|---|
| `30305` | Character Skins | 4589 | 67 (2026-12-02) |
| `30702` | Bangboo Skins | 46 | 22 |
| `29874` | Other/Misc | 259 | 1 |
| `30395` | UI | 253 | 1 |

For what is under one:

```bash
curl 'https://gamebanana.com/apiv13/Mod/Categories?_idCategoryRow=30305&_sSort=a_to_z'
```

This gives a **bare array** of `_idRow`, `_sName`, `_nItemCount`, `_nCategoryCount`, `_sUrl`, `_sIconUrl` and `_bIsObsolete`. `_nPerpage` is ignored: all 67 come at 50 and at 5 alike (2026-12-02).

**The children of Character Skins are ZZZ's characters**: "Ellen Joe" (`30341`), "Hoshimi Miyabi" (`30579`), "Anby Demara" (`30336`) and so on, each with its number of mods. New ones come with every game update, so fetch the list and cache it.

**An agent made of several characters has a level more.** Sunbringer (`52084`, with `_nCategoryCount` 3) has a category for each member: "Eldreda Sunbringer" (`52085`), "Lindverne Sunbringer" (`52086`) and "Dracaene Sunbringer" (`52087`). So a mod's category isn't always a direct child of Character Skins. To know its agent, also fetch the children of each child with a `_nCategoryCount` above zero, and look the mod's own category up in that tree. How each response names it is in [§5](#three-spellings-of-category).

**Filtering by character needs the category's id**, because `Generic_Category` takes nothing else, and `Generic_Name` looks at a mod's title ([§4](#4-sorting-and-filtering)). A list of names isn't enough. To have the filter ready offline, save the ids with the names.

---

## 10. The legacy Core API

Documented at <https://api.gamebanana.com/>. It is weak for browsing, and good for two things.

**It lists what you can ask for**, though only for *itself*:

```bash
curl 'https://api.gamebanana.com/Core/Item/Data/AllowedItemTypes'
curl 'https://api.gamebanana.com/Core/Item/Data/AllowedFields?itemtype=Mod'   # 56 fields
curl 'https://api.gamebanana.com/Core/List/Section/AllowedSorts?itemtype=Mod'
curl 'https://api.gamebanana.com/Core/List/Section/AllowedFilters?itemtype=Mod'
```

The last two give `["id", "name", "udate"]` and `["userid"]`. apiv13's sorts and filters are in neither, so **what is missing here may still exist there**.

**It returns exactly the fields you name:**

```bash
curl 'https://api.gamebanana.com/Core/Item/Data?itemtype=Mod&itemid=698834\
&fields=name,Files().aFiles(),Nsfw().bIsNsfw()&format=json_min'
```

- The answer is an **array in the order of `fields`**, and not an object.
- Fields that are methods end in `()`.
- `Files().aFiles()` gives the same file records as apiv13, md5 included, but **keyed by file id**.
- `Nsfw().bIsNsfw()` is a plain yes or no, sometimes handier than `_sInitialVisibility`.

It also has `Core/List/New` (newest submissions), `Core/Member/Identify`, `Core/Item/IdentifyById`, and RSS feeds under `Rss/`.

---

## 11. Gotchas

**Things that look right and aren't, or fail without an error:**

- **An unknown parameter is ignored** and the request succeeds. Check that the results change ([§2](#request-parameters)).
- **A wrong model gives a wrong mod.** A WIP's id sent to `Mod/` gives `200` and an unrelated mod. In `TopSubs`, read `_sModelName` before `_idRow` ([§3.2](#32-wips--wip)).
- **Images are under `screenshots` on a profile and `screenshot` in a list.** The wrong key gives no images ([§5](#images)).
- **Tags are objects on a profile and text in a list.** The wrong shape gives no tags ([§5](#_atags-has-two-shapes)).
- **A withheld mod is empty in `Mod/Multi`**, with `_bIsWithheld: false` ([§3](#bulk--modmulti)).
- **`_aFiles` in `Mod/Multi` includes archived files.** Read `_bIsArchived` ([§3](#bulk--modmulti)).
- **`_aArchivedFiles` is absent when there are none** ([§6](#6-files--_afiles-and-_aarchivedfiles)).
- **Search gives 15 per page at most**, whatever you ask, and matches single words ([§3](#search--utilsearchresults)).
- **`Index` ignores `_csvProperties`.** Only `Multi` uses it.
- **`_sFile220Sfw` is a censored image and not another size** ([§7](#7-nsfw-and-content-ratings)).
- **`_bHasFiles` isn't reliable** ([§5](#5-the-mod-object)).
- **A `200` can be empty**, or HTML when the route doesn't exist ([§2](#errors)).
- **JSON can come as `text/html`** ([§2](#caching-and-rate-limits)).

**Easy to get wrong:**

- **`Generic_Newest` is by first publication**, so updated mods sink. The site's own order isn't available ([§4](#4-sorting-and-filtering)).
- **`Mod/Categories` fails without `_sSort`** ([§4](#_ssort-on-modcategories)).
- **Search takes `_idGameRow` and `Index` takes `_aFilters[Generic_Game]`.**
- **`Generic_Name` needs `contains,` or `equals,`** in front ([§4](#the-name-filter)).
- **Three endpoints return a bare array** ([§2](#pagination)).
- **A list lacks the download count, the ratings, the files and all images but the cover** ([§5](#which-fields-a-listing-actually-omits)).
- **"Category" has several names**, and a list hides its id in an address ([§5](#three-spellings-of-category)).
- **A category filter includes its subcategories** ([§4](#a-category-filter-includes-the-subcategories)).
- **Never make up the name of an image size** ([§5](#the-ladder-is-not-uniform-and-cannot-be-reconstructed)).
- **Never sort files by version, or pick one of several** ([§6](#_sversion-and-_sdescription-are-not-reliably-version-vs-variant)).
- **A file's id doesn't lead to its mod** ([§6](#a-file-id-cannot-be-turned-back-into-a-mod-id)).
- **`_sText` is HTML.** Convert it before showing it as markdown.
- **A `_ts…` of `0` means never, and `_nStatus` is a string** ([§2](#field-name-prefixes-are-types)).
- **A slow download is usually the server** ([§8](#throughput-is-per-node-and-some-nodes-are-badly-degraded)).
- **Errors never list the allowed values.** Use [§4](#4-sorting-and-filtering), since guesses are rarely right.

**Nothing here is promised by GameBanana.** Every endpoint and field a client depends on can change without warning, so use as few as possible.

### Re-verifying this document

**After a change in the API, try these first:**

- a made-up `_sSort` and a made-up `_aFilters[…]` key, for the error format;
- `_nPerpage=100`, for the limit;
- one `Mod/<id>/ProfilePage`, for the field names;
- a part of a file from a `/dl/` link, for downloading and resuming:

```bash
# expect: 206 + "content-range: bytes 1000-.../<total>"
curl -sSI -L -r 1000-2000 'https://gamebanana.com/dl/1770254' \
  -H 'User-Agent: Zenith/3.0.0' | grep -Ei 'HTTP/|content-range|etag'
```

**Then look for a new version**, which is only ever announced in a blog post. Go up until a `404`, and compare the keys of one profile with those of the version before:

```bash
for v in 13 14 15; do
  printf 'apiv%s ' "$v"
  curl -so /dev/null -w '%{http_code}\n' "https://gamebanana.com/apiv$v/Mod/698834/ProfilePage"
done
# then, for two versions that both answered 200:
diff <(curl -s https://gamebanana.com/apiv11/Mod/698834/ProfilePage | python3 -c 'import json,sys;print("\n".join(sorted(json.load(sys.stdin))))') \
     <(curl -s https://gamebanana.com/apiv13/Mod/698834/ProfilePage | python3 -c 'import json,sys;print("\n".join(sorted(json.load(sys.stdin))))')
```

**The speeds and sizes in [§8](#8-downloading-a-file) go out of date soonest.** Before relying on §8, try its other claims again: `Range` support, the number of redirects, the same `ETag` everywhere, and whether a file keeps its node, on which two sessions disagree.
