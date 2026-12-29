# Agents with members

Some agents are several characters in the game. Sunbringer is one agent made of three: Eldreda, Lindverne and Dracaene. The app calls these its members.

| To read about | Go to |
|---|---|
| Why the app needs members at all | [§1](#1-why) |
| What a member is, and which agents have them | [§2](#2-what-a-member-is), [§3](#3-the-roster) |
| What a mod stores, and where that comes from | [§4](#4-what-a-mod-records), [§5](#5-where-the-member-comes-from) |
| Which mods can be on together, and when the app asks | [§6](#6-what-clashes) |
| Members in the Library, the dialogs and Browse | [§7](#7-the-library), [§8](#8-edit-info-import-and-naming-a-mod), [§9](#9-browse) |
| What was left out or rejected | [§10](#10-left-out), [§11](#11-rejected) |
| What was measured on GameBanana | [§12](#12-measured-on-gamebanana) |

Not here: how each screen works. That is in [`library-screen.md`](library-screen.md) §18, [`importing-mods.md`](importing-mods.md) §2 and [`marketplace.md`](marketplace.md) §2. The look is on the boards `Members`, `MemberClashModal`, `Browse`, `BrowseMod`, `EditModal`, `ImportModal` and `AllMods` in [`design/v3/`](../design/v3/).

Checked in widget tests and renders, not yet in the running app.

---

## 1. Why

**Without members, two things go wrong:**

- **A mod named after a member isn't recognised.** "Beefier Eldreda" (GameBanana 749518) would land in Unassigned: only "Sunbringer" is known, and the mod's category on GameBanana, "Eldreda Sunbringer", is below Sunbringer's and not directly under Character Skins.
- **One at a time turns off too much.** A Lindverne mod would turn off an Eldreda mod that can stay on, and nothing would say that a mod for all three replaces the mods of each.

## 2. What a member is

**A member is a model of its own in the game.** In 9 Sunbringer mods by 6 authors, every `TextureOverride` hash belongs to exactly one member, and the sections name it, as in `TextureOverrideEldredaBodyBlend`. So:

- An Eldreda mod and a Lindverne mod can be on together.
- An Eldreda mod clashes with every mod that changes Eldreda, also one for all three.
- A mod for all three has one `.ini` per member (749604), or is a page with one archive per member (749447).

**Members come from the game, so they are in the roster and a user never makes them.** Nothing in the app names Sunbringer: every roster entry that lists members works like this, and the screens are made for 2 to 5 of them. Orphie & Magus isn't one, since Magus is Orphie's gun: one character and one model.

## 3. The roster

**An agent's `CharacterData` lists its members in order**, each a `CharacterMember`:

| Field | What it is |
|---|---|
| `id` | Unique in the whole roster, such as `eldreda`. Mods store it, so it never changes |
| `name` | "Eldreda" |
| `aliases` | Other names to recognise it by, such as `dracie` for Dracaene |
| Short label | For the marker in Browse. The first two letters of the name, unless set by hand because two members would have the same |
| `hasPortrait` | Whether there is an `assets/characters/<id>.png`. Without one the member shows its initials, as all three of Sunbringer's do for now |

**The whole agent is called by the number of its members**: "Both", "All three", "All four", "All five", then "All 6". The word itself differs, so each number has a string of its own instead of a plural form (`wholeAgentLabel`).

## 4. What a mod records

**A mod records one member, or none, which means the whole agent.** It is `character_member` in the sidecar, next to `character_id` ([`metadata-schema.md`](metadata-schema.md)).

- **Never two of three.** GameBanana can't file a mod that way either. Such a mod goes under the whole agent and clashes a little more than it has to.
- **A member that the mod's agent doesn't list reads as none**, for example after a change to the roster (`storedMember`).
- **A mod from before members existed is under the whole agent** until the user moves it. Sunbringer came out on 2026-11-26, so there are few, and looking them up on GameBanana would cost more than moving them.
- **`mod_character_tags` in `config.json` has only the character.** A mod read from there alone is under the whole agent, which clashes too much rather than too little.

## 5. Where the member comes from

**The member is stored once and never guessed again from the name during a scan**, as for the character ([`library-screen.md`](library-screen.md) §2).

| How the mod comes in | Its member |
|---|---|
| **Installed from GameBanana** | Its category's. A mod under "Eldreda Sunbringer" gets Eldreda, and one under "Sunbringer" gets the whole agent. Install for on the mod's page can change it. An author who files it wrong gets it filed wrong, and the user moves it |
| **Dropped or pasted** | The tile or tab it was dropped on, or the member in its name. When neither says, the review waits for the user ([`importing-mods.md`](importing-mods.md#which-member-it-changes)) |
| **Find characters in Settings**, for mods in Unassigned, and **mods brought in on first run** | The member in the name. A name with only the agent gives the whole agent. These can't ask, and that choice clashes too much rather than too little |
| **Linked to its page later** | Its category's, and only when the mod had no character ([`metadata-autofill.md`](metadata-autofill.md)) |

**A mod's category is looked up in a tree of Character Skins** (`CharacterSkinsTree`): its children, one per agent, and the member categories below an agent that has them. One level isn't enough: "Eldreda Sunbringer" is below "Sunbringer", which is below Character Skins. A member's category is matched by name to the agent's members, and one that the roster doesn't know gives the whole agent. What happens without the tree is in [`marketplace.md`](marketplace.md) §5.

**An agent is recognised by its members' names and aliases too**, so "Dracie" finds Sunbringer. Whole words count before parts of words, and each time an agent's own names go before any member's: "Dracaene Roxy 2.5" is Roxy's, as on GameBanana ([`importing-mods.md`](importing-mods.md#the-character)).

**Only names are used, never the `.ini` files.** Their sections would tell the member reliably, but such a guess from contents once matched "NormalMap" to Norma.

## 6. What clashes

**Two mods clash when they are for the same agent and share a member** (`modsClash`). A mod without a member has all of them. Mods of an agent without members always clash with each other, and so do two mods in one category.

**One at a time is one switch for the agent, and works per member**: turning a mod on turns off the mods that clash with it. With the switch off, nothing is turned off and nothing asks.

### 6.1 The confirm popup

**Turning a mod on asks first when it would turn off a mod that covers something else** (`switchOffAsks`, `MemberClashModal`):

- a mod for the whole agent that turns off a member's mod;
- a member's mod that turns off a mod for the whole agent. A mod is on or off as a whole, so the other members then lose it as well.

The popup names the mods that go off, and shows what each member wears now and after. Cancel changes nothing.

**Between two mods of the same member nothing is asked**, since the mod that goes off is on the screen. That is like any other agent.

### 6.2 Every way a mod is turned on

**The rule is the same wherever a press turns a mod on**: a card's switch, the mod's page, the right-click menu, the command palette ([`command-palette.md`](command-palette.md) §4 and §6), and Turn on after import. What differs is where nobody can be asked:

| Where | A mod that would ask |
|---|---|
| **Turn on after installing**, which runs in the background | Stays off, and turns nothing off. A note with Turn on asks ([`marketplace.md`](marketplace.md) §5) |
| **Turn on for many mods** | Stays off, and a warning names it. A list of what was left off is better than a popup halfway ([`library-screen.md`](library-screen.md) §16) |
| **Add to loadout**, which turns nothing on | Is left out of the loadout, and a warning names it ([`loadouts.md`](loadouts.md) §6) |
| **Applying a loadout** | Is turned on. This puts back a set that the user saved, and turns off everything else ([`loadouts.md`](loadouts.md) §5.2) |

**Moving a mod that is on to another member of its agent, or to the whole agent, turns it on there**, with the same rules and the popup ([`library-screen.md`](library-screen.md) §18). Cancel leaves it where it was. In Edit info the popup comes on Save, before anything is written, and Cancel goes back to the dialog. A move to another agent turns nothing off.

## 7. The Library

**The character list has one row for the agent, and its page has a tile for each member**, with Everything and the whole agent first. How they work, and how a mod is moved, is in [`library-screen.md`](library-screen.md) §18.

**Tiles, because they hold up with many mods**: 35 for one character today, and later perhaps 40 for Eldreda and over 100 for Sunbringer. As sections on one page, Dracaene started six window heights down.

## 8. Edit info, import and naming a mod

- **Edit info and the import review have a row of buttons** for the whole agent and each member. With five members they would need the picker of §9.
- **In Edit info, a pick that isn't GameBanana's is marked as edited**, and can go back to GameBanana's. An update never changes it.
- **The folders window has the install picker**, with its step for the member.
- **Wherever a mod's character is named, its member is too**: "Sunbringer · Eldreda" or "Sunbringer · all three" (`filingName`).

## 9. Browse

- **Both character pickers get a step for the member**: Browse's, which filters, and the install picker, which files. Browse's has Everything as well. The install picker's hasn't, since a mod can't be filed under Everything (§4). What each does is in [`marketplace.md`](marketplace.md) §2 and §9.
- **Browse's step shows only when GameBanana has categories for the members**, in the roster's order. A single press on the agent works as for any other.
- **A card has a marker for the mod's member**, or for the whole agent, also while the list is filtered to that member: the marker belongs to the mod. A creator's page has it too.

## 10. Left out

- **Guessing a member per file or per folder on an install.** From a page of the agent with one file per member (749447), or an archive with a folder per member, every mod starts as the page says: for the whole agent. Telling them apart by file name would second-guess the author. The user can pick the member under Install for, or per mod in the folders window when an archive has several, or move the mods later.
- **Finding a member by typing its name in Browse's picker.** The Library's filter does find the agent by it, and All mods' search finds "Sunbringer · Eldreda".
- **Telling members apart by `.ini` hashes.** They change with the game's patches, and a table of them would be one more thing to keep up to date.

## 11. Rejected

| Idea | Why not |
|---|---|
| Three separate agents | A mod for all three would have no place, or three |
| Only recognising the names | It leaves the clashes to the user |
| Sections on the Library page, also ones that fold | The last member is far down in a library of real size |
| Chips for the members on the Library page | What a member wears would be apart from where it is picked, and a chip is a small place to drop a mod |
| Chips for the members in Browse's filter bar | The bar went to a second row |
| A second drop-down in Browse | Two controls for one choice, which also wraps sooner in a narrow window |

## 12. Measured on GameBanana

Measured on 2026-12-02. The answers are in `test/fixtures/gamebanana/`, and how the API works is in [`gamebanana-api.md`](gamebanana-api.md) §9.

- **Of the 67 categories under Character Skins, only Sunbringer has categories of its own.**
- **Authors file loosely.** Of the 4 mods under Sunbringer itself, 2 are only for Eldreda, and 1 mod for all three is under Eldreda.
