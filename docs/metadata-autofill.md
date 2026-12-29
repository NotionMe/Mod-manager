# Metadata autofill

What an install from Browse copies from a mod's GameBanana page into the mod: its description, author, character, tags and pictures.

| To read about | Go to |
|---|---|
| Why it never replaces anything | [The one rule](#the-one-rule-fill-what-is-missing-replace-nothing) |
| Each field, and where it comes from | [The fields](#the-fields) |
| Why the character comes from the category | [The character](#the-character) |
| Which pictures, and how many | [The pictures](#the-pictures) |
| Fetching and saving | [Writing it](#writing-it) |

Not here: what the fields look like in the sidecar ([`metadata-schema.md`](metadata-schema.md#2-metadatajson--the-per-mod-sidecar)), which mod and file it is ([`origin-tracking.md`](origin-tracking.md)), and GameBanana's own fields ([`gamebanana-api.md`](gamebanana-api.md#5-the-mod-object)).

---

## The one rule: fill what is missing, replace nothing

**A field that the mod has already is left alone.** A folder can come with a sidecar from its author, and the app keeps the user's part of that. Their text is better than a copy of the page. The rule goes per field, so a mod with a description still gets pictures.

**The tracking dialog has the same fill**, off by default, as "Download the description, images and tags from GameBanana". To replace a description with the page's, Edit info has "Use GameBanana text".

## The fields

| Field | From | Notes |
|---|---|---|
| `description` | `_sText` | Made from HTML into markdown by `html_to_markdown.dart`, which pasting in the editors uses too |
| `author` | `_aSubmitter._sName` | What the user types in Edit info later is never replaced |
| `character_id` | The category | See below |
| `character_member` | The category, when it is a member's | Only together with the character. A mod that has a character keeps its member as well ([`agent-members.md`](agent-members.md) §5) |
| `tags` | `_aTags` | All or nothing. A mod with tags of its own gets none, since a mix would be nobody's choice. **`Software Used` is left out**: it says nothing about the mod, and is common enough to fill the tag filter ([`gamebanana-api.md`](gamebanana-api.md#_atags-has-two-shapes)) |
| `images` | `_aPreviewContent` | The only field that needs downloads. They come from the mod's full page, since a list has only the cover |

**No link to the page is stored.** The `origin` block says which mod it is, and every link is made from that ([`origin-tracking.md`](origin-tracking.md#2-where-an-origin-comes-from)). A second copy could only disagree.

## The character

**The category is where the author filed the mod, picked from a list. A folder's name is a guess.** A Zhao skin called "Zhao Nicole" reads as Nicole by its name.

- **A UI mod goes under UI and an Other/Misc mod under Misc**, the app's own categories. A Bangboo mod gets nothing, since the app has no category for those.
- **All 67 categories under Character Skins give a character, and none of the 4 main categories or the 22 for Bangboo does.** A test checks the 67 and the 4 against a saved copy of GameBanana's lists. When that copy is renewed, it names a character that the app doesn't know.
- **A category of a member** ("Eldreda Sunbringer") gives the agent and the member, and the agent's own gives the whole agent. The app looks it up in the tree of categories ([`gamebanana-api.md`](gamebanana-api.md) §9).
- **When that tree can't be loaded, there is no member.** A mod in an agent's own category still gets the agent by its name. One in a member's category gets nothing from its page, and only the agent from a list.

**An install gives the character to the import, and the fill comes too late for it.** The import would otherwise guess from the name, and the fill leaves a character alone that is there. So `importMods` takes it along (`knownCharacters`, `knownMembers`) and doesn't look at the name. What the user picks under Install for goes before the category ([`marketplace.md`](marketplace.md) §5).

- **Unassigned is passed on as well**, for a page without a character. The name isn't read then either.
- **It replaces a character in a sidecar that came with the mod**, the one place where the page goes before the author. Unassigned doesn't replace it.
- **It goes for the whole archive.** With several mods in it, each starts with that character in the folders window, where the user can change it ([`importing-mods.md`](importing-mods.md) §1).

**Only the tracking dialog's fill sets the character itself**, since no import was told one there.

## The pictures

- **A `Preview.png` that came with the mod stays the cover**, and the page's pictures come after it (`shipped_preview.dart`). One in 16 mods has one.
- **At most ten.** That isn't about the download: whole galleries of 15 and 26 pictures were 2.3 and 5.5 MB, next to 21.9 MB for a usual mod. But users keep one to seven themselves, and 26 in every folder is clutter.
- **They are stored in full size**, at 115 to 310 KB each. Only covers have a smaller one that is worth using ([`gamebanana-api.md`](gamebanana-api.md#images)).

## Writing it

| Part | What it does |
|---|---|
| `services/gamebanana/remote_mod_metadata.dart` | Reads the page. No disk or network |
| `services/metadata_autofill.dart` | `planMetadataAutofill()` decides what may be written. No disk or network |
| `ModMetadataRepository.applyRemoteMetadata()` | Fetches the pictures and saves |

- **An archive that became several mods fetches the pictures again for each**, since each may have a character of its own and is filled by itself.
- **It reads the sidecar again and decides again right before writing**, since the user may have saved something during the download.
- **It never fails an install.** A picture that can't be fetched is skipped, and when nothing is left to write, nothing is written.
- **It saves like Edit info does** (`replaceUserFields()`), which replaces all of the user's fields. So it hands back what was there for each field that it doesn't fill ([`metadata-schema.md`](metadata-schema.md#save-semantics-three-classes-of-field)).
- **Pictures have their own way of downloading**, `services/http/image_fetcher.dart`. `HttpTransport` gives text, and the downloader for mods is made for files of hundreds of MB.

**Measured:** the page took 366 ms, and filling two mods with the same 8 pictures 827 ms.
