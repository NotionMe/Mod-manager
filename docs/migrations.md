# Reading data an older version wrote

What the app does with sidecars, settings and folders in an older shape. What the shapes are now is in [`metadata-schema.md`](metadata-schema.md) and [`configuration.md`](configuration.md).

| To read about | Go to |
|---|---|
| Why there is no `migrations/` folder | [The rule](#the-rule-old-data-is-read-not-upgraded) |
| What is converted | [The migrations](#the-migrations) |
| What is only accepted as it is | [Tolerances](#tolerances-which-are-not-migrations) |
| What is cleaned up | [Cleanups](#cleanups) |
| What can still go wrong | [Known gaps](#known-gaps) |

---

## The rule: old data is read, not upgraded

**The code that reads a format understands every shape it ever had.** The scan writes most new shapes right away, and the rest are written at the next save. There are no numbered scripts, and nothing records what has run, since there is no moment at which it is done:

- **Each mod has its own sidecar**, as old as the last version that wrote it.
- **Old data keeps coming**: a mod from a friend, a zip, or a backup can bring an old sidecar tomorrow.
- **The library may be read-only.** An upgrade that has to finish first would lock the user out.

So every migration below is:

| It is | Because |
|---|---|
| **Safe to repeat** | It runs at every scan, for good |
| **Offline** | A scan runs at the start, perhaps without a network |
| **Never fatal** | A mod in a folder that can't be written still has to work, from memory |

Most of them are in `ModMetadataRepository.loadOrMigrate()`, which runs for each mod at each scan. [`metadata-schema.md` §4](metadata-schema.md#the-migration-hook) explains its two branches, for a mod with a sidecar and one without.

## The migrations

**A user can have these:**

| What | From → to | How |
|---|---|---|
| The character in `config.json` and the image in `mod_images/` → a sidecar | builds between 1.0.0 and 2.0.0 → 2.0.0 | For a mod without a sidecar. The old image is deleted only after the sidecar is written, since the copy is worth nothing until the sidecar names it |
| `source_url` → an `origin` block at `inferred` | 2.2.2 → 3.0.0 | For a mod with a sidecar (`OriginBackfill`, [`origin-tracking.md`](origin-tracking.md#3-the-offline-backfill)). It writes only when it found something. Nothing else reads the key. **A save keeps it until the mod has a `mod_id`**, since it is all that the backfill has to go by ([`metadata-schema.md` §4.1](metadata-schema.md#41-a-key-that-is-only-read)) |
| The app data folder `zzz-mod-manager` → `zenith` | 2.2.2 → 3.0.0 | One rename at the start, before the log opens (`PathHelper.moveOldAppData`). Only when `zenith` has no `config.json` yet. **When it can't be moved, the app uses the old folder for that run** and tries again at the next start, so it never opens as if it were new. Flutter's settings store isn't moved: its place goes by the app id, and `config.json` fills the new one ([`configuration.md`](configuration.md#1-the-dual-storage-pattern)) |
| `<mod>/.zzz-mod-manager/` → `<mod>/.zenith/` | 2.2.2 → 3.0.0 | One rename of the folder (`ModMetadataService.adoptOldDir`), at the scan, at an import and before every write. A saved version gets it when it is listed, so a restore puts the data in the right place. **While the rename is refused, the mod can't be saved**, since a write would make a second folder beside the old one ([below](#the-old-data-folder)) |
| Every mod gets a `uid` | 2.2.2 → 3.0.0 | On both branches ([`metadata-schema.md`](metadata-schema.md#uid--the-identity-a-rename-cannot-take-away)) |
| `save_mods_path` → `zzmi_path` | 2.2.2 → 3.0.0 | Without a `zzmi_path`, the ZZMI folder is the one above `save_mods_path`, and the next save writes it (`ConfigService.zzmiPath`). `save_mods_path` is still written, so that an older app finds its links. A links folder that isn't called `Mods` gives way to the `Mods` next to it, since ZZMI loads only that one unless `d3dx.ini` was edited. The links in the old one are then no longer the app's ([`configuration.md`](configuration.md#picking-the-zzmi-folder)) |

**From development builds only.** These shapes were never released:

| What | How |
|---|---|
| A flat `origin` block with `companions` → the `downloads` stack | `ModOrigin.migrateFlatBlock` |
| Every layer of the stack gets a `uid` | After the backfill. **Keep this one**: a `uid` that is damaged or appears twice is read as none, whatever wrote it, and this names the layer again |
| A patch's roles → relative to the base | Together with the layer uids, and before every write that moves files. Each patch takes the role of the lowest patch with that path ([`metadata-schema.md`](metadata-schema.md#the-file-record-files-per-download-patch_files-for-the-folder)) |
| `.zenith/replaced/<the patch's page id>/` → `layers/<the base's uid>/` | Only when `replaced/` exists, and after the two above. A file is moved only when one patch records its path, as `replaced`, and the file is from that patch's folder. It is then the base's version. Any other is dropped and logged, since nothing says which version it is. A Take out later says that the file was never saved. If the conversion stops halfway, the next scan goes on with it |

### The old data folder

**The name `.zzz-mod-manager` is known for good**, since a shared folder or a saved version can bring it at any time:

- **A folder that can't be written keeps the old name, and is read from there.** So a read-only library still shows its descriptions and pictures.
- **A picture's path is read as being in the folder the sidecar is in**, whichever name the sidecar has written. The rename is then the only step, and stopping halfway breaks nothing.
- **Both names are left out wherever the app looks at a mod's own files** (`AppConstants.isModMetadataDir`): in updates, patch detection and keys. Only the sizes count a leftover old folder as mod files.
- **When a mod has both, `.zenith/` counts** and the other stays as it is. That happens after going back to 2.2.2 for a while.

## Tolerances, which are not migrations

**These let an old or unknown shape through as it is.** They are listed because removing one looks harmless and isn't.

| What | Rule |
|---|---|
| A sidecar without a `schema_version` | It is version **1**, never the current one, which would put the newest number on the oldest file (`ModMetadata.assumedSchemaVersion`) |
| Keys in a sidecar that this version doesn't know | At the top level they are kept (`ModMetadata.extra`), so an older app doesn't remove what a newer one wrote. **Inside `origin` they are not**, and go at the next save. **2.2.2 does remove them**, so going back to it loses data |
| `ingest.patch_files` | It stays a list of plain text **for good**. A version that reads only text there would otherwise see no patch files, and lose the patch at the next update of its base |
| A layer without `file_name` and `file_uploaded_at` | Read as none, until the next install, update, reinstall or pick in the tracking dialog records a file. The name comes from the page as long as the file is on it, and otherwise it reads "No longer on its page", or its `version_label` ([`metadata-schema.md`](metadata-schema.md#the-origin-block)) |
| An `InstalledFileRole` that isn't known | It is `replaced`, never `added`, since `added` allows a delete |
| A key in `config.json` that is missing or not known | A missing one keeps what `SharedPreferences` has, or its default when that has nothing. An unknown one is left out at the next save |
| A sidecar without a `character_member` | The mod is for the whole agent. The user can move it ([`agent-members.md`](agent-members.md) §4) |
| A `character_member` that the agent doesn't have | Read as the whole agent (`storedMember`). It leaves the file at the next save of what the user can edit. One that isn't text leaves at any save |
| A mod that 2.2.2 filed under Texture or Audio | It has no character, and is in **Unassigned** (`_legacyCharacterIds`). Automatic tagging and the fill from a mod page can give it one, as for any other. The old id leaves the file at the next save of what the user can edit. The app has no such categories: nobody makes texture mods, and audio is modded in a way it doesn't support |
| A mod without a saved character | It is in **Unassigned**. 2.2.2 guessed one from the folder's name at each scan. Settings › Automatic tagging does that for all of them at once and saves it ([`library-screen.md`](library-screen.md#2-the-character-list)) |

## Cleanups

**These remove what can't be reached any more.** They are needed because some data goes by a folder's name, and the app can't see a rename outside it.

| What | When |
|---|---|
| Images in `mod_images/` that no mod uses (`sweepLegacyImages`) | After every scan |
| Characters in `mod_character_tags` for mods that are gone (`cleanupInvalidTags`) | After every scan |
| Kept files (`layers/`, `replaced/`) that come along in an imported folder (`LayerStore.discardAll`) | At the import |

A rename doesn't lose saved versions, since they go by `uid` ([`applying-updates.md`](applying-updates.md#snapshots-live-outside-modspath)). Those of deleted mods are for the user to clear ([`disk-usage.md`](disk-usage.md) §9).

## Known gaps

- **A value of the wrong type in an older key of `config.json` ends the reading there**, and the keys after it aren't taken from the file ([`configuration.md`](configuration.md#3-parsing-a-stored-value)). Where the app has no other copy, as in a development build, the next save writes defaults over them. The file has no `schema_version` that could warn of it. **Never change the type of a key.**
- **`favorite_mods`, `mod_notes`, `mod_keys` and `active_mods` keep mods that were deleted outside the app.** A new mod with the same folder name gets the old star, note and key names. In `active_mods` it does nothing, since a mod is on when its link says so.
