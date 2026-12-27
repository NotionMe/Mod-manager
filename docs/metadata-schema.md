# Mod metadata: the file format

What the app writes about a mod in that mod's own folder: what every field means, how it is read and saved, and how the format changes over time.

| To read about | Go to |
|---|---|
| What goes in a mod's folder and what goes in the app's settings | [§1](#1-where-data-lives-and-why-its-split) |
| Every field, with an example | [§2](#2-metadatajson--the-per-mod-sidecar) |
| A mod's identity, which survives a rename | [`uid`](#uid--the-identity-a-rename-cannot-take-away) |
| Where a mod came from, and its patches | [the `origin` block](#the-origin-block) |
| Which files each download wrote | [the file record](#the-file-record-files-per-download-patch_files-for-the-folder) |
| Saving without losing anything | [save semantics](#save-semantics-three-classes-of-field) |
| Adding a field | [the rules](#rules-when-adding-a-field) |
| The file on disk and the mod in memory | [§3](#3-modmetadata-vs-modinfo) |
| Version numbers and old files | [§4](#4-versioning-and-migration) |

Not here: the app's own settings ([`configuration.md`](configuration.md)), what the app does with the `origin` block ([`origin-tracking.md`](origin-tracking.md)), what an install fills in from a mod page ([`metadata-autofill.md`](metadata-autofill.md)), and the list of every old format the app still reads ([`migrations.md`](migrations.md)).

---

## 1. Where data lives, and why it's split

**What belongs to the mod is in the mod's folder. What belongs to this installation is in the app's folder.**

| Where | Path | Holds |
|---|---|---|
| The mod's sidecar | `<mod>/.zenith/metadata.json` | Description, author, tags, character, pictures, identity, and where the mod came from |
| The app's settings | `<appData>/config.json` | Folder paths, which mods are on, favourites, notes, theme, language and the like ([`configuration.md`](configuration.md)) |
| SharedPreferences | set by the platform | A mirror of `config.json` ([`configuration.md`](configuration.md)) |
| The old picture folder | `<appData>/mod_images/<mod>.png` | Pictures from before the sidecar existed. Read once, moved into the mod's folder, never written ([§4](#the-migration-hook)) |

`<appData>` comes from `PathHelper.getAppDataPath()`:

- Linux: `$XDG_DATA_HOME/zzz-mod-manager`, or `~/.local/share/zzz-mod-manager` when that isn't set;
- Windows: `%APPDATA%\zzz-mod-manager`;
- a development build: `app-data` inside its sandbox, such as `~/.local/share/zenith-dev/app-data` ([`dev-sandbox.md`](dev-sandbox.md)).

### The split rule

> **Belongs to the mod → sidecar. Belongs to this installation → `config.json`.**

The sidecar is inside the mod's folder, so it goes where the mod goes. Rename the folder and the description comes along; zip it for a friend and they get the description, the tags and the pictures.

What belongs to this installation must not travel. Whether a mod is on depends on the links on this computer, and a favourite or a note is this user's opinion.

**So a sidecar can come from a stranger, written by another version of the app.** Treat it as a file format that people exchange, not as private storage.

---

## 2. `metadata.json` — the per-mod sidecar

```
<mod folder>/
└── .zenith/
    ├── metadata.json
    ├── images/                 imported pictures
    │   ├── 01.png
    │   └── 02.jpg
    ├── thumbnails/             card-sized copies of them
    │   ├── 01.png
    │   └── 02.png
    └── layers/                 each download's own version of a shared file
        └── 3f9a0c2e/
            └── Textures/Body.dds.orig
```

```json
{
  "schema_version": 2,
  "uid": "a1b2c3d4e5f60718293a4b5c6d7e8f90",
  "description": "Ellen swimsuit retexture.\n\nSupports **markdown**.",
  "author": "frostbyte",
  "tags": ["swimsuit", "4k"],
  "character_id": "ellen",
  "images": [".zenith/images/01.png", "Preview.png"],
  "origin": {
    "provenance": "downloaded",
    "ingest": { "mode": "separate", "folders": ["Ellen Swimsuit"] },
    "installed_at": "2026-08-01T12:34:56.000Z",
    "downloads": [
      {
        "role": "base",
        "uid": "3f9a0c2e",
        "mod_id": 123456,
        "mod_id_confidence": "exact",
        "name": "Ellen Swimsuit",
        "file_id": 1433843,
        "version_confidence": "exact",
        "archive_md5": "9e107d9d372bb6826bd81d3542a419d6"
      }
    ]
  }
}
```

`schema_version`, `tags` and `images` are always written, the lists even when empty. Every other key is left out when it has no value.

| Field | Type | Meaning |
|---|---|---|
| `schema_version` | number | The version of the format ([§4](#4-versioning-and-migration)). Missing reads as 1 |
| `uid` | text | The folder's identity ([below](#uid--the-identity-a-rename-cannot-take-away)). Written by the app only |
| `description` | text | The description, shown as markdown |
| `author` | text | Who made the mod, as the user wants it shown. Set in Edit info, and by an install from the mod page's submitter ([`metadata-autofill.md`](metadata-autofill.md)). Shown in place of the submitter of a page the app has fetched. Saving it empty removes it |
| `tags` | list of text | The user's tags. An install fills them from the mod page when there are none |
| `character_id` | text | The character or category. Read through `canonicalCharacterId()` |
| `character_member` | text | The member of that character the mod changes, such as `eldreda` for Sunbringer. Missing means the whole agent ([`agent-members.md`](agent-members.md) §4). Not mirrored in `config.json` |
| `images` | list of text | The pictures, relative to the mod's folder. The first is the cover |
| `origin` | object | Where the mod came from ([below](#the-origin-block)). Written by the app only |
| `source_url` | text | A link to the mod's page, from older versions. Only read, to work out the mod's page ([§4.1](#41-a-key-that-is-only-read)) |

Three classes handle the file, split by what they are responsible for:

| Class | Responsible for |
|---|---|
| `ModMetadataService` | Where the file is, and how to read and write it. It has no rules of its own |
| `ModMetadataRepository` | The rules: moving old data in, what "no character" means, which pictures can be stored, recording where a mod came from |
| `ModManagerService` | Building the mod the screens show, out of the sidecar, the links and the settings ([§3](#3-modmetadata-vs-modinfo)) |

**The repository gets everything it needs passed in**, so its rules can be tested on a temporary folder (`test/mod_metadata_repository_test.dart`). It takes the character tags as the narrow `ModCharacterTagStore`, since the whole `ConfigService` writes to the real settings as soon as it is created. Keep it that way: the riskiest rules reach the disk here. Working out a mod's page from an old link is one step further out, in `OriginBackfill`, which decides without touching any file.

### `uid` — the identity a rename cannot take away

**A mod is known by its folder name nearly everywhere, and saved versions are filed under its `uid` instead.** The settings (`active_mods`, `favorite_mods`, `mod_notes`, `mod_keys`, `mod_character_tags`) use the folder name, and renaming a mod in the app moves all five along.

The app doesn't notice a rename in a file manager. Whatever is filed under the old name is lost without a word, and how bad that is depends on what it was:

| Filed under the name | What an outside rename costs |
|---|---|
| Favourite, note, hotkey names, link, character tag | A star, a note, the names given to its hotkeys, a dangling link, and a tag that the sidecar has anyway |
| Saved versions in `<appData>/backups`, if they were filed that way | Every version to go back to, and the disk space too: the newest version of each name is never pruned, so it would stay forever |

The shader files a mod places are filed under its `uid` as well, and so is its place in a loadout ([`loadouts.md`](loadouts.md)).

It is 32 random hex characters, and nothing reads a meaning into it. It isn't made from the name, the date or the `origin` block, since an identity made from something changes when that thing does.

**Only `ModUid` and the scan give one out:**

| When | What happens | Why |
|---|---|---|
| A mod is installed | It always gets a new one | One already in the folder belongs to whoever shared it |
| A scan finds a mod without one | It gets one | Libraries from before it existed |
| A saved version is about to be made, or shader files are about to be placed | It gets one if it has none | Without an identity there is no saved version, and so no write |

- **A `uid` that comes in with a folder is dropped**, like the `origin` block. An install copies `.zenith/` along on purpose, for the description and the pictures. Kept, installing one shared folder twice would give two mods one history, and updating either would prune the other's saved versions.
- **The scan does the whole library**, not only the mods that seem to need it. What needs it comes later: the first saved version, perhaps long after a rename.
- **It doesn't raise `schema_version`**, since a missing one can only mean that the mod hasn't got one yet.

Two limits:

- **A folder copied in a file manager has the same `uid` as the original**, so both share one history, and updating either prunes the other's versions. Nothing detects it. A test pins it (`test/mod_uid_test.dart`).
- **Deleting a sidecar cuts the mod off from its saved versions and its loadouts.** The next scan gives it a new `uid`. The old versions go when the user clears the versions of mods they no longer have, in Settings' Storage section.

### The `origin` block

**A mod's folder is a stack of downloads, plus the few facts that a folder has one of.** The facts about the folder are on `origin` itself, and everything about a download is on its entry in `downloads`.

`ModOrigin` models it, `recordOrigin()` writes it at install, and `updateOrigin()` changes it later. `provenance` and each download's `role` are always written, and so is `mode` when there is an `ingest`. Any other value that equals what a missing key would mean is left out.

| On the folder | Meaning |
|---|---|
| `source` | The site, such as `gamebanana`. One per folder: the app installs no stack from different sites |
| `provenance` | How the folder got here: `downloaded`, `imported_archive` or `imported_folder` |
| `installed_at` | When it was installed. One per folder |
| `installed_at_is_proxy` | `true` when that date was worked out from the files' dates |
| `tracking` | `off` when the user said that the mod isn't from GameBanana; missing means `auto`. It is about the folder and never about one download: the card has one switch for it, and the list of installed mods depends on there being one |
| `ingest` | How the archive became this folder, [below](#how-the-folder-was-made-ingest) |
| `downloads` | The stack, bottom one first. Missing when nothing is known about it |

| On each download | Meaning |
|---|---|
| `role` | `base` for the first, `patch` for the rest ([below](#role-is-written-from-the-position-and-loses-to-it-on-read)) |
| `uid` | The name of this layer within its folder, [below](#a-layers-uid) |
| `mod_id`, `file_id` | The mod's page and the file on it. A page has many files, so it takes both. A patch from a local archive has no page, and is still worth recording |
| `name` | The page's title as last seen, for display only. The install, the tracking dialog and every update check write it. Changed when the page's title changes, and removed when the layer is pointed at another mod. Never used to work out which mod this is ([`origin-tracking.md` §10](origin-tracking.md#where-it-is-shown)) |
| `mod_id_confidence`, `version_confidence` | How sure the app is of the mod and of the file: `exact`, `user`, `inferred`, `assumed_latest` or `unknown`. There are two, since either can be known without the other ([`origin-tracking.md`](origin-tracking.md#1-two-axes-confidence-and-provenance)) |
| `version` | The version |
| `version_label` | The author's own words for a variant, such as "white hair ver". **Never mix it with `version`**, or two variants of one release look like two releases |
| `file_name`, `file_uploaded_at` | The file's name and upload date on its page, for display only ([below](#a-files-name-and-date)) |
| `archive_md5` | The md5 of the archive it came from ([below](#archive_md5-finds-a-file-and-proves-nothing)) |
| `baseline_remote_date` | For `assumed_latest`: only newer files count as an update. Per download, since they arrived at different times |
| `updates_dismissed_until` | The user has seen everything up to this date and doesn't want it ([`update-checks.md`](update-checks.md#4-dismissing-an-update)). A date and not a file, so it stops counting by itself when something newer appears. Per download, so ignoring a patch's update doesn't silence the mod under it. Removed when the layer is pointed at another mod. To silence a folder for good there is `tracking` |
| `files` | The files it wrote ([below](#the-file-record-files-per-download-patch_files-for-the-folder)) |

**Three rules keep a stranger's file from doing harm:**

- **A confidence the app doesn't know reads as `unknown`, never as something stronger.** A later version may invent a stronger one, and this version must not act on a claim it doesn't understand.
- **`ModOrigin.fromJson` never throws, whatever it is given.** A folder from someone else can hold anything in there. An error would make the whole sidecar count as unreadable, and the next scan would then replace it, description, tags and pictures included ([the gap](#known-gap-a-corrupt-sidecar-is-still-replaced-wholesale)).
- **An `origin` block that comes in with a folder is dropped.** It is someone else's claim about which page the mod is from, and it would decide which page is checked and which file the Update button writes over the folder. `recordOrigin()` never reads the old block, so there is no case in which one survives. The description, the tags and the pictures are kept.

#### How the folder was made: `ingest`

| Key | Meaning |
|---|---|
| `mode` | `separate` when one folder of the archive became this mod, `combined` when several were merged into it |
| `folders` | The names of those folders in the archive, without a path. The user can rename the mod, and an update still needs these names to find its way in the new archive |
| `sibling_group` | An id shared by the mods that came from one archive |
| `patch_shaped` | The download was a patch: `.ini` files without the content they refer to, or game files without an `.ini` to load them ([`applying-updates.md` §2](applying-updates.md#2-patch-detection)). It can only be seen at install |
| `patch_files` | The files of every patch together, for older versions ([below](#the-file-record-files-per-download-patch_files-for-the-folder)) |

It is on the folder and not on a download, since the layout is what the mod's own `.ini` paths were written against.

#### A layer's `uid`

**Every download in the stack has a `uid` of its own: 8 hex characters, unique in that folder.** A page can't name a layer. A patch dragged in has no page, and one page can be both the base and a patch.

- It stays with the layer when the patches change order, when the layer is updated, and when it is pointed at another mod. A base replaced by its own update keeps it.
- It is given when a layer is added (`withBase`, `withBaseInserted`, `withLayerOnTop`, `withPatches`). One that another layer in the stack already has is replaced by a new one.
- A value that isn't 8 to 32 lowercase hex characters, or that a lower layer already has, reads as none. The next scan gives that layer a new one ([§4](#the-migration-hook)).

#### A file's name and date

**`file_name` and `file_uploaded_at` are there for a file that its author has deleted.** "You have" takes the name from the page's list of files, and a deleted file isn't in it. With these the update dialogs and the Updates page can still name it. They say that it is no longer on its page only when the update check found it gone ([`update-checks.md`](update-checks.md) §3).

- **Written together with `file_id`** by everything that records a file from a page: an install, an update, a reinstall, a patch placed by either, a file picked in the tracking dialog or recorded by its bulk pass, and a layer named with its file.
- **Removed together with `file_id`** by "I don't know which file", Mark as current, "Update it" from a dropped folder ([`importing-mods.md`](importing-mods.md)), and pointing the layer at another mod.
- A layer from before they existed has none.

#### `archive_md5` finds a file and proves nothing

**It is a key to look a file up by, never a check that a file is safe or genuine.** GameBanana publishes an md5 for each file, so an archive from the user's own disk can be matched to the exact file on the page.

md5 is broken, and two files with the same one can be made on purpose. That does no harm here, since a match only says which file this is. It makes the version `exact`, and it skips no security check and changes nothing about what is unpacked. So never show a match as "verified" or with a shield; the honest words are "byte-identical to file X on the mod page". If a real check is ever wanted, add a sha256 next to it, and don't give this field a new meaning.

### `role` is written from the position, and loses to it on read

**The place in the list decides, and `role` only says it out loud.** The first entry is the base and everything after it is a patch. When a stored `role` disagrees with the place, the place wins and the log says so (tag `sidecar`).

It is stored for the people who open the file, so they can see what the order means. It also makes a hand edit that changed the order show up in the log.

**`base` doesn't mean "a whole mod".** When a patch was installed on its own and nobody has said what it is for, the patch is the bottom of the stack, so it is the base. `patch_shaped` holds the other fact, that what was installed was a patch.

### What the stack replaced, and why

**The app also reads an older shape, which only development builds wrote:** one download in the `origin` block itself, and the others in a `companions` list. `ModOrigin.migrateFlatBlock` reads it as a stack when there is no `downloads` key: base companions first, then the block's own download, then the patch companions. The next save writes a stack.

An ordered list wins over that shape because which download was "the main one" depended on which was installed first. Two identical folders could have mirrored records, and for one of the two, taking the patch out couldn't be expressed at all.

### The file record: `files` per download, `patch_files` for the folder

**Every download lists the files it wrote, spelled as they are on disk.**

```json
"ingest": {
  "mode": "separate",
  "folders": ["Ellen Swimsuit"],
  "patch_files": ["Textures/Body.dds"]
},
"downloads": [
  {
    "role": "base", "mod_id": 585282,
    "files": [
      { "path": "ellen.ini", "role": "added", "bytes": 2048 },
      { "path": "Textures/Body.dds", "role": "added", "bytes": 5242880 }
    ]
  },
  {
    "role": "patch", "mod_id": 605460,
    "files": [
      { "path": "Textures/Body.dds", "role": "replaced", "bytes": 4194304 }
    ]
  }
]
```

A mod with a patch can only be updated because of this. The patch comes out, the new base goes in, and the patch goes back on top, and that takes knowing which files are the patch's. A finished folder looks like any other, so nobody can work it out later. How the lists are used is in [`applying-updates.md` §6](applying-updates.md#which-files-are-the-patchs).

The list is per download because a folder can have two patches, even two from one page ([`origin-tracking.md`](origin-tracking.md#two-layers-of-one-page)). One list for the folder could only take out all of them.

| Field | Meaning |
|---|---|
| `path` | Relative to the mod's folder, with `/`, and **with the spelling on disk**. These paths open and delete files, and on Linux a lower-cased one finds nothing. Ignore case only when comparing |
| `role` | `added`: nothing was there, so the file goes when the download does. `replaced`: something was there, and has to come back |
| `bytes` | The size when it was written, to add up what a download weighs, never to check a file. Missing when it couldn't be read or was zero |

- **On a patch, `replaced` means that the base has a version of the file.** Every patch that lists one path has the same `role` for it, that of the lowest of them. So a patch over another patch's `added` file is `added` too: with both out, nothing is left there. The scan and every write that moves files correct a record that disagrees.
- **A `role` the app doesn't know reads as `replaced`.** Everywhere else an unknown value reads as the weakest claim. Here `added` is the dangerous one, since it allows a delete. A file left behind can be dealt with; the mod's own file, deleted, can't.
- **The list says what the app wrote, so a hand edit can make it wrong.** Check that a file is there before using its entry. One that is gone is reported and skipped, never put back.
- **An empty list means "unknown", never "wrote nothing".** Mods installed before the lists existed have none.

**`patch_files` stays a plain list of paths for good, for versions that read only text there.** Given objects they would see no patch files at all, and wipe out the patch on the next update of the base. So it is written as all the patches' lists together (`derivedPatchFiles`), and new code never reads it as the truth.

- A folder whose patches have no lists keeps the `patch_files` it has, since that may be all there is.
- Taking out the last patch that has a list empties it, since it named that patch's files (`withoutPatchLayer`). When the patch taken out had no list, `patch_files` stays.

### `.zenith/layers/` — each layer's own version of a shared file

**When two downloads have the same file, the version that isn't in use is kept here**, in a folder named after its layer's `uid`, under its real path with `.orig` added. Which version is where, why it is inside the mod's folder, and when it is cleaned up are in [`applying-updates.md` §5](applying-updates.md#every-layers-own-version-is-kept-in-the-folder).

**`layers/moving.json` is the notebook of a change to the patches' order.** It is there while files move, and stays behind when that stopped partway or the file couldn't be deleted. The next write that moves files in the folder first puts back what was left half moved ([`applying-updates.md` §5](applying-updates.md#a-new-patch-order)).

| Key | Meaning |
|---|---|
| `pairs` | Each file whose top layer changes: its `path` as spelled on disk, and the `uid` of the layer on top before (`from`) and after (`to`) |
| `was_on` | Whether the mod was on when it started, so that it can be turned on again. Missing means no |

Development builds kept these versions in `replaced/<page id>/`. The scan converts that ([`migrations.md`](migrations.md)).

### Field rules that aren't obvious from the type

**Pictures**

- **`images` holds relative paths, of two kinds:** a picture the app imported (`.zenith/images/01.png`) and one the mod's author included (`Preview.png`).
- **A picture that is gone from the disk is left out when the mod is loaded**, without an error.
- **`save()` drops a path outside the mod's folder.** Bring the picture in first with `ModMetadataService.importImageFile()`.
- **An imported picture is named by number**, one above the highest there is, and keeps its own extension.
- **An empty `images` doesn't mean that the mod shows no picture.** The app then uses the first of `Preview.png`, `preview.png`, `thumbnail.png` and `icon.png` in the folder (`AppConstants.imageFileNames`). The next save writes that one into `images`, since by then it is a picture of the mod like any other.

**Thumbnails**

- **An imported picture wider than a card gets a small copy** in `thumbnails/`, always a `.png`, `AppConstants.modCardDecodeWidth` wide (`services/cover_thumbnail.dart`). Cards use it through `coverFileFor()`, and use the original when there is none. The gallery and the large view always use the original.
- **It can be lost without harm.** It isn't listed in `images`, a failure to write it is ignored, and it is deleted together with its picture (`removeManagedImage()`).
- **Only an import makes one.** A picture imported by an older version has none until it is added again in Edit info, so having fewer thumbnails than pictures is normal.
- **An author's `Preview.png` never gets one**, since the app puts nothing next to the author's files. Neither does a `.gif` or `.webp`, whose copy would keep a single frame of an animation.

**Character**

- **"No character" is a missing key, never the text `unknown`.** The screens use `unknown` in memory, and every way in turns it into nothing before it is stored: `save()`, `setCharacter()`, and the move of old data. `setCharacter()` also removes the copy in `config.json`.
- **`character_member` goes with the character.** It is stored only when that character's agent lists the member (`storedMember()`), and one the agent doesn't list reads as none. `setCharacter()` without a member files the mod under the whole agent, so a member never moves along to another agent.

### Save semantics: three classes of field

**A save replaces everything the user can edit, and keeps everything else from the file on disk.**

| Class | Fields | On a save |
|---|---|---|
| The user's | `description`, `author`, `tags`, `character_id`, `character_member`, `images` | Replaced, all of them |
| The app's | `schema_version`, `uid`, `origin`, `source_url` | Kept from the file on disk |
| Unknown | Any key at the top level that this version doesn't know | Kept from the file on disk, as it is |

The user's fields are replaced and not merged, since merging can't tell "not changed" from "the user emptied it", and nobody could ever clear a description.

`source_url` is with the app's fields, though users once typed it: nothing sets it any more, and [§4.1](#41-a-key-that-is-only-read) says why it must survive a save.

One method does all three, and is always called on the copy just read from disk:

```dart
final existing = await _service.read(modFolder);
final metadata = (existing ?? const ModMetadata()).replaceUserFields(
  description: …, author: …, tags: …, characterId: …, characterMember: …, images: …,
);
```

- **Every parameter is required.** A new field for the user then breaks the build at every place that saves, which is the point: a forgotten one would be erased by the first edit.
- **To leave a field alone, pass the value that was there.** The autofill does this for everything it doesn't fill (`applyRemoteMetadata()`, [`metadata-autofill.md`](metadata-autofill.md)), and so does `setCharacter()`.

### Unknown keys: `extra` and `knownKeys`

**A key at the top level that this version doesn't know is kept, and written back as it was. One inside `origin` is not**, and goes at the next save. An unknown key may belong to a newer version, or to another tool. `ModMetadata.knownKeys` lists the keys this version knows. `fromJson` puts all others in `extra`, and `toJson` writes them after the known ones, so their place in the file can change. Nothing may depend on the order.

- **`toJson` leaves out every key in `knownKeys` from `extra`, even one it didn't write itself.** Most keys are only written when they have a value. Checked against what was written, an old `description` in `extra` would come back exactly when the user cleared it.
- **`extra` can't be changed in place.** Trying to throws, so an edit can't end up in a map that another copy of the metadata shares.

#### Consequence: an inbound sidecar's unknown keys persist

**What arrives in someone else's sidecar stays for good.** The app keeps what it doesn't know, and nothing cleans it up later. So whatever must not come in has to be dropped at the install. That is why the [`origin` block](#the-origin-block) and the [`uid`](#uid--the-identity-a-rename-cannot-take-away) are replaced there without being looked at.

#### The failure mode this prevents

**Without these rules, an unrelated edit erases data, and it looks random.** Building the sidecar from the mod in memory alone would go like this:

1. A mod is installed, and its sidecar gets a field that only the app writes.
2. The scan builds the mod for the screens, and that field isn't on it.
3. A week later the user edits the description.
4. The save builds a new sidecar from the mod in memory, without the field.
5. The file is written, and the field is gone.

For `origin` that would mean a mod that stops being tracked, a week after anything had to do with tracking.

#### Known gap: a corrupt sidecar is still replaced wholesale

**A sidecar that can't be read counts as missing, and the next scan replaces it, unknown keys and all.** The new one has a new `uid` and little else, so the mod loses its saved versions and its loadouts too. `read()` answers `null` for both. A file with broken JSON is one case, and a file with the wrong type in a plain field, such as a number for `description`, is another.

It is left like this on purpose. A fix needs a choice (refuse to save and tell the user, or keep a copy of the broken file) and a `read()` that tells the two apart. `loadOrMigrate()` takes `null` as "move the old data in", so it has to change as well. Half a fix, like writing a copy during a scan, is worse than none. A test pins it for a save.

#### Rules when adding a field

**A field the user edits:**

1. Add it to `ModMetadata` and `ModInfo`, and to `==` and `hashCode` of `ModInfo`.
2. Add it to `replaceUserFields()` as a required parameter, and fix every save that then fails to build.

**A field only the app writes:**

1. Add it to `ModMetadata`.
2. Carry it in the body of `replaceUserFields()`.
3. Never save it from `ModInfo`.

**Both:**

- Carry it in `copyWith()` and `withOrigin()`. Each builds a new object, so a field left out of one is erased by it, and nothing fails to build.
- Add the key to `ModMetadata.knownKeys`, or it is stored twice, as itself and in `extra`. Add it to the full example in the test `knownKeys matches the full set of typed keys` too, since the test only catches keys that its example has.

### Never-recreate rule

**A write never creates the mod's folder.** `ModMetadataService.write()` and the picture helpers stop when the folder isn't there. Otherwise a mod renamed while its Edit info was open would come back as an empty folder with only a sidecar in it. Keep this check in any new write.

### One read-then-write per folder at a time

**Everything that reads a sidecar, changes it and writes it back does so inside `lockSidecar`.** A write puts the whole file back. Two at once on one folder would keep only the later one's changes: a check that saves a page's title could undo the description the user just saved. Writes start whenever they like (a check in the background, a dialog, a scan), so the callers can't arrange the order themselves.

- Writes to different folders don't wait for each other, and a failed one doesn't hold up the next.
- **Never take the lock again inside it**, not through another method either. The inner call waits for the outer one and the outer for the inner, so it hangs, with nothing in the log.

### A save replaces the file whole

**A save that is cut off leaves the old file whole.** It writes `metadata.json.tmp`, flushes it to disk, and renames it over `metadata.json` (`utils/replace_file.dart`). A `.tmp` left behind is never read, and the next save writes over it.

- **On Windows the rename fails while anything has the file open**, the app's own scan included. The save then tries once more after 100 ms.
- **It takes a folder that can be written to, not a file.** On Linux a read-only `metadata.json` is replaced all the same.
- **`checkWritable` says whether a save would work**, by replacing the file with its own content. An update, a patch going in and a Take out ask this first ([`applying-updates.md`](applying-updates.md) §6).

### Nothing in a sidecar that says nothing

**Every mod gets a sidecar, since every mod gets a `uid`. Nothing else is written just to fill it.** The app puts files in people's mods, so each has to be worth it.

The `uid` is worth it because it can't wait. A mod that got one only at its first saved version could have been renamed before that, and nothing could tell that from a deleted mod.

- A mod whose old link names no mod page gets no `origin` block, and a mod without a character gets no `character_id`.
- "Not from GameBanana / it's my own" is recorded, since it is an answer from the user ([`origin-tracking.md`](origin-tracking.md#what-it-is-allowed-to-write)).
- A scan that finds nothing new to record reads the file and writes nothing.

---

## 3. `ModMetadata` vs `ModInfo`

**`ModMetadata` is the file on disk. `ModInfo` is the mod as the screens see it.** Their fields overlap, so they are easy to mix up:

| | `ModMetadata` | `ModInfo` |
|---|---|---|
| Defined in | `models/mod_metadata.dart` | `models/character_info.dart` |
| Paths | Relative to the mod's folder | Absolute |
| Only here | `schemaVersion`, `sourceUrl`, `extra` | `id`, `name`, `isActive`, `isFavorite`, `keybinds`, `imagePath` |
| Saved | Yes, it is the file | No |

`ModManagerService._buildModInfo()` builds a `ModInfo` from the sidecar, the disk (is the mod linked, do its pictures exist) and `config.json` (favourites, and the character tag when the sidecar has none).

**`ModInfo` has no `toJson` or `fromJson`, and must not get them.** It holds absolute paths and facts about this installation, which [the split rule](#the-split-rule) keeps out of a mod's folder.

`KeybindInfo` and `CharacterKeybinds` do have a `toJson` and a `fromJson`, and nothing uses them: hotkeys are read from the `.ini` files and never stored. They can be deleted.

### `ModInfo.origin` is read-only, and why that was allowed

**The screens can read the `origin` block and the `uid` on `ModInfo`, but changing them there saves nothing.** A save goes through `replaceUserFields()` on the copy from disk, and that takes neither, so no value set in memory can reach the file.

They are on `ModInfo` because every card's status mark is drawn from it. Without them each redraw would read every sidecar again, for something the scan had already read.

- A test pins it: with a different `origin` on the `ModInfo`, a save leaves the file's own block as it was (`test/mod_metadata_repository_test.dart`).
- **A rescan has to notice when `origin` changes.** It replaces the library only when something is different ([`library-screen.md`](library-screen.md) §4). If `origin` weren't compared, a mod that the user just identified would keep its old mark, with no error anywhere. So `ModOrigin` compares every field, and the rescan compares whole `ModInfo` values. **A new field goes into `==` and `hashCode` of its class.** A test catches one forgotten on `ModInfo`, and none does for `ModOrigin` or `ModDownload`.

---

## 4. Versioning and migration

### What `schema_version` means

**It is the version of one sidecar's format, now 2**, the format that has the `origin` block. It isn't the app's version. No code decides anything by it.

- **A file without one is version 1** (`ModMetadata.assumedSchemaVersion`), never the current one. Every version that has the key writes it, so a missing one means the oldest files.
- **Writing an `origin` block sets it to 2** (`withOrigin()`), or leaves it when it is higher, so a newer version's file is never marked down.
- **A 1 says only that no `origin` block was ever written.** Editing an old mod's description keeps the 1, and so does a scan that can't work out the mod's page.

### When to bump it

**Raise it when an older version would misread the file, or when only the version can answer a question that a later reader will ask.**

- **Misreading** is a field that changes its type or its meaning.
- **A new key doesn't need it.** One at the top level is even kept by a version that doesn't know it, and one inside `origin` is lost there at the next save ([`extra`](#unknown-keys-extra-and-knownkeys)). The `uid`s, `character_member` and the file's name and date came in this way.
- **`origin` raised it for the second reason.** Without that, a file with no `origin` could be from before the block existed, or from a version that knows the block and has nothing to put in it. It cost next to nothing.
- **Everything between two releases is one version.** A library goes from 1 to 2 in one step, whatever changed in development builds in between.

**Versions already released delete the keys they don't know.** A mod's `origin` is lost when the user goes back to such a version and edits the mod there, or shares the folder with someone who does. The mod then has to be identified again by hand. Nothing can change those versions, and it is rare enough to accept.

### The migration hook

**Old files are brought up to date one by one, during an ordinary scan**, in `ModMetadataRepository.loadOrMigrate()`. There is no separate upgrade step. Why, and the list of every old shape, are in [`migrations.md`](migrations.md).

```
read the sidecar
├── there     → give it a uid if it has none
│               work out the mod's page from source_url
│               give the layers their uids
└── missing   → move in the old character tag and picture, with a uid
```

A new one has to follow the same two rules:

- **Running it again does no harm.** It runs at every scan, and a mod that is done costs one read.
- **It never needs the network.** A scan runs at every start, online or not.

**When the folder can't be written, the mod still works from what was read.** It then has no `uid`, not even in memory: nothing can be filed under a name that isn't on disk, and the next scan would make up another. The same goes for its layers.

**A mod without a sidecar: moving old data in**

1. Take the character tag from `config.json`, and the picture `<appData>/mod_images/<mod>.png` when there is one.
2. Write the sidecar, with a `uid`. This happens even when there was nothing to take.
3. **Only then delete the old picture.** Until the sidecar names the copy, nothing knows about it, so deleting first could lose the picture.

**After each scan, `sweepLegacyImages` deletes the old pictures that nothing can reach.** Only step 1 reads that folder, so a picture is still needed only when its mod exists and has no sidecar. The others belong to mods that were renamed or deleted, or that have a sidecar by now, and would stay forever. In one real library that was 17 files and 33 MB, and not one belonged to a mod that still existed.

**A mod with a sidecar: working out its page**

A mod from before the `origin` block often has a `source_url`. The scan takes the mod's id out of it and records it as `inferred`, with an estimate of the install date ([`origin-tracking.md`](origin-tracking.md#3-the-offline-backfill)).

**This belongs with the mods that have a sidecar, and nowhere else.** The link is in the sidecar, so on the other branch there is never one to read, and the code would never do anything.

A mod whose link gives nothing is looked at again on every scan. Nothing is written to mark it as done, and looking costs almost nothing.

**A mod with a sidecar: naming its layers**

Every layer gets its `uid` when it is added, so this is only for a layer read without a usable one: from a development build before layers had them, edited by hand, or the same as a lower layer's. It runs after the page is worked out, and corrects the patches' file roles in the same save ([the file record](#the-file-record-files-per-download-patch_files-for-the-folder)).

### 4.1 A key that is only read

**`source_url` is read from old files, and written back only while nothing else says which mod it is.** It was a link the user could edit, next to the `mod_id` that the update check uses. Two answers to one question, and the one that could be edited did nothing. Now the `origin` block answers it, and every link the app shows is made from that (`utils/url_utils.dart`).

Three things about it matter:

- **It stays in `knownKeys`.** Taken out, it would be an unknown key, and those are kept forever.
- **Every save keeps it, like the app's own fields.** The user can save an edit while the scan is still working out that mod's page. A save that dropped the link would take away the only thing there was to work it out from.
- **It goes once the base has a `mod_id`.** Until then it stays, even when it names no mod page, since a later version may be able to read what this one can't.

So the key disappears from a library as its mods get identified.
