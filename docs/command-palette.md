# The command palette

The palette on the main screen that finds a character, mod, addon, tag, page or action by typing.

| To read about | Go to |
|---|---|
| Ctrl K, and when it doesn't open | [§1](#1-opening-it) |
| What it lists, and when nothing is typed or found | [§2](#2-what-it-lists) |
| What matches, and in what order | [§3](#3-matching-and-ranking) |
| The keys, and when Space turns a mod on or off | [§4](#4-the-keys) |
| What a result does | [§5](#5-what-each-result-does) |
| The actions, and what isn't offered | [§6](#6-the-actions) |
| During an update, a bulk action, a check or a launch | [§7](#7-while-other-work-runs) |
| All mods narrowed to one tag | [§8](#8-the-tag-filter) |
| What hasn't been tried | [§9](#9-not-yet-tried) |

Not here: the character list's filter and All mods' search ([`library-screen.md`](library-screen.md) §2 and §16), and the title bar ([`desktop-integration.md`](desktop-integration.md) §4). The look is in `design/v3/boards/Palette.dc.html`, and the field's in `Main.dc.html`.

The rules for finding and ordering are in `services/palette_search.dart`, and the rest in `screens/components/palette/`.

---

## 1. Opening it

**Ctrl K or a press on the search field in the title bar opens it, and closes it again.** The field takes no keyboard focus, as the window buttons next to it don't.

- **Only the main screen has it.** During loading and first-run setup there is no library to search, so the title bar has no field and Ctrl K does nothing.
- **It opens over a page, and not over a dialog, the right-click menu, a popover, a select in Settings or the Downloads panel.** A dialog owns the keyboard: in Edit info, Ctrl K inserts a link in the description and can be recorded as a key. An action could also change the library while a dialog asks about it.
- **An open drop-down on a page doesn't stop it** (Group by, and Browse's chips and character picker), since those aren't routes. The drop-down closes at the first click.
- **While something is over the palette**, such as the member clash popup, Ctrl K and the field don't close it.
- **It lies under the title bar like every dialog**, so the window can still be moved and closed.

**The palette closes before a result runs.** The host runs it from under the page, so a dialog that it opens lands on the page, and a notification outlives the palette. Only Space on a mod or an addon works while it stays open (§4).

**One handler owns Ctrl K**, the host's `HardwareKeyboard` handler. Flutter gives a key to those handlers and to the focused field, whatever either answers. A second binding in the palette's own field would close it and open it again with one press.

## 2. What it lists

**The groups always have the same order**, and an empty one isn't shown:

| Group | At most | Searched by | Enter |
|---|---|---|---|
| Characters | 5 | The name in the list, the agent's own names and aliases, and those of its members. Every row of the character list counts, also one that Hide empty or a chip hides | The Library on that character |
| Mods | 8 | The mod's name, its character as the Library names it ("Sunbringer · Eldreda"), and its tags | The mod's page |
| Addons | 6 | The addon's name, and what its settings are called, such as No outlines | The Addons page, on its card |
| Tags | 3 | The tag. Each is there once, whatever its case | All mods, narrowed to the tag (§8) |
| Pages | 8 | The sidebar's pages, and Settings' sections | That page |
| Actions | 8 | The action's sentence (§6) | Runs it |

- **It searches what a user knows a thing by.** Descriptions, authors, file names and keys aren't searched. The author is known only once the session has the mod's page.
- **A member's alias finds the agent**, but not the member's mods, whose line has the member's name.
- **A Settings section is searched by its whole row**, such as "Settings · Storage", but listed only when a word names the section. So "settings" gives just the Settings page.
- **When a word matches only a tag, the mod's row shows that tag**, and an addon's row the setting.
- **Addons are found whether they are installed or not**, since a user who looks for one wants to get to its card. The row says so when one isn't installed.
- **An addon in the library that wasn't moved to Addons is still a mod too**, so it has a row in both groups.
- **A mod's or addon's row shows only Active and Update** as badges, since those are what the palette's keys act on. Update means that a check in this session found a newer file. For ReShade it means that Zenith has a newer version, that ReShade's file is gone while it is off, or, while Keep filters off the UI is on, that there is a newer list for it or that its file is gone.

**With nothing typed**, it lists up to three favourite mods (those that are on first, then A to Z), all pages, and the general actions that can run now. It keeps no history. That would be one more thing to store and to clean up, for mods that the favourites and two letters already find.

**With nothing found**, it offers to search GameBanana for the text. Browse opens on that search, with its chips and sort as they were, and a pasted mod link shows that mod. It is offered only then, since next to real results it would bury them, and not after a `>` (§3).

**Before the library is read**, characters have no counts, and mods, tags and the actions that need the library are absent.

## 3. Matching and ranking

**Every word that was typed has to match the start of a word**, in any order, so "maid winter" finds Winter Maid Uniform. Upper and lower case are the same. Accents aren't.

- **A word is a run of letters and digits**, in any script. It also ends where a small letter or a digit meets a capital, and where a letter meets a digit. So "maid" finds `EllenMaidOutfit` and `Ellen+Maid`.
- **The query is split in the same way**, so "[nsfw]" finds `[NSFW] Ellen Maid`.
- **Nothing matches inside a word, and nothing is fuzzy.** "ell" is inside eight names of the roster, such as Belle and Seth Lowell, where the user means Ellen. Fuzzy matching makes every short query noise.

**What comes first in a group** goes by the best place that each word matches (`_score`):

1. **The field.** For a mod: its name, then its character, then a tag. So "Ellen Swimsuit" filed under someone else comes before Ellen's own mods for "ell". For a character: the name in the list, then its own names and aliases, then its members'.
2. **The place in the field:** the whole text, then its first word, then a later word.
3. **For equal matches**, the order in the table below.

| Group | Order |
|---|---|
| Characters | With mods first, then as in the character list |
| Mods | On, then with an update, then favourites, then by name |
| Addons | As on the Addons page |
| Tags | The most mods first, then A to Z |
| Pages | As in the sidebar |
| Actions | As in §6 |

**With several words, their places are added up.** So "maid seed" puts a mod called Maid that is filed under Seed before one called Summer Maid Seed that is filed under someone else. A name of several words, typed in full, doesn't count as the whole text, since each word is matched by itself.

**The order stands still until the query changes, or the library's mods, names, characters, members or tags do.** Turning a mod on or off changes its badge but never moves a row, so Space can't move a row away from under the user.

- **After typing, the first row is the current one.** After a change in the library, the current row stays if it is still listed. Otherwise the first row is current, and Space types a space again (§4).
- **An arrow key, typing or a change in the library scrolls the current row into view**, so Enter doesn't run a row that moved out of sight.

**A query that starts with `>` lists only the general actions**, and the text after it searches them.

## 4. The keys

| Key | Does |
|---|---|
| Up, Down | Moves the current row, and wraps at both ends |
| Enter | Runs the current row and closes (§5) |
| Space | On the row of a mod or an installed addon that was reached with Up or Down: turns it on or off, and the palette stays open. Anywhere else: types a space |
| Escape, Ctrl K | Closes, whatever is typed |
| Tab, Shift+Tab | Nothing: the field keeps the focus |
| A click on a row | The same as Enter on it. Pointing at a row doesn't make it current |
| A click elsewhere in the palette | Nothing: the keys stay with the field |

**Space acts only after an arrow key**, since a query such as "winter maid" needs its space. Typing, deleting or pasting gives Space back to the field. The footer shows the hint only while Space would act, and holding it acts once.

**It is a press of the mod's own switch**, with everything that comes with that: One at a time, waiting for a write, the F10 reminder, and the member clash popup, which opens over the palette ([`agent-members.md`](agent-members.md) §6.1). For an addon it is the switch on its card, with the question when RabbitFX and Censor Remover would both be on.

Rejected: Space that always toggles, as the board's footer reads, since two words could then not be typed. Also another key for it, such as Ctrl+Enter: that would be a second way to do something and stay, which nothing on the board shows.

## 5. What each result does

**Every result runs code that another control already runs.** The palette has no flow of its own.

- **A character** opens in the Library like a click on its row (`characterPickedByUserProvider`), so files that are dropped next go to that character. An open mod's page closes, and the list's chips stay. An agent with members opens on the tab used last, also when a member's name found it.
- **A mod** opens on its page's Overview (`showModPage`), over the Library view that is on screen, or over Characters from another page. Back lands on the mod, selected. For an agent with members, the mod's own tab opens when the one on screen doesn't show it.
- **Space on a mod** is `pressModSwitch`, as for a card, and on an addon `AddonJobPress.turn`.
- **An addon** opens the Addons page ([`addons.md`](addons.md)) with its card in view (`openAddon`).
- **A tag** opens All mods with only that tag set: no search, no other chip, no folded group (`openAllModsFiltered`).
- **A page** follows the sidebar's rule (`goToLibraryView`). Picking a Library view while on the Library closes a mod's page. From another page it returns to what the Library showed. A Settings section opens Settings there (`openSettings`), and Downloads opens its panel.
- **Search GameBanana** opens Browse's grid with the text in its search box (`marketplaceQueryProvider`, `toGrid`).

## 6. The actions

**An action is listed only when it can run now, and asks again when it runs.** The list stands still while the query does (§3), so by then it may no longer apply, and it then does nothing.

### For one character

**These come first, when the query finds just one character, and finds it by its own name or alias.** A member's name offers none, also next to the agent's ("sunbringer eldreda"), since "every mod for Sunbringer" would reach past that member. In this order:

| Action | Listed when | Runs |
|---|---|---|
| Turn on <mod> for <short name> | A mod of the character that is off is listed under Mods, and no bulk action runs. It is the first such mod | `setModOn`: a mod that is on by then stays on |
| Find <full name> mods on GameBanana | It is an agent, not a category or Unassigned | Find mods, as in the character's header (`showBrowseFor`, [`library-screen.md`](library-screen.md) §3), but always on Everything for an agent with members |
| Turn off every mod for <short name> | The character has a mod on, all of those are listed under Mods, and no bulk action or switch press is under way | The selection bar's Disable (`bulkDisable` through `runBulkAction`) |

- **The short name is "Ellen", and the full one "Ellen Joe".**
- **Turn on names its mod, and is never the first row**, so Enter is the user's choice and not a guess.
- **Turn off reaches only the mods that were listed**, as All mods' bulk actions reach only rows that are shown. A character with more mods on than Mods can show doesn't get it. A mod that was turned on since and wasn't listed stays on.

### General

| Action | Listed when | Runs |
|---|---|---|
| Check all for updates | No check runs, and some mod can be checked, an addon other than ReShade is installed, or ReShade's filters are kept off the UI | The header's check (`LibraryActionsHost.checkForUpdates`) |
| Update N mods | Some mod has a newer file to install, and isn't in an update run. A mod can have the Update badge without a file to install | The Update N button's list, where Update starts the run (`openUpdateList`, [`update-runs.md`](update-runs.md) §3) |
| Launch game | The game is closed and not starting | `launchGame` |
| Show favorite mods | Some mod is a favourite | All mods on Favorites |
| Show mods that can't be checked | Some mod needs attention | All mods on Can't be checked |

### Not offered

- **Anything for one mod but its switch**, such as Edit info or Delete. A row for each would bury the results, and Delete would be one Enter from a loose match.
- **Applying a loadout.** Apply shows the whole setup before the press and has no Undo ([`loadouts.md`](loadouts.md) §5.4 and §5.5), and a row can show neither. Loadouts aren't searched by name either, and their page is listed under Pages.
- **Turning off every mod in the library**, for the same reason: one Enter, with no Undo.
- **The mods with a newer file.** That is the Updates page.

## 7. While other work runs

| Under way | What the palette does |
|---|---|
| **A write on a mod**, such as an update | Space waits for the write, as the switch does. "Turn off every mod" leaves that mod as it is and names it. "Update N mods" doesn't count mods that are in a run |
| **A bulk action or a loadout's Apply** | Space on a mod's row reached with an arrow key does nothing, and types nothing. Neither "Turn on" nor "Turn off every mod" is listed |
| **A job on an addon**, such as its update | Space on that addon does nothing, and types nothing, as its card has no switch then. The footer doesn't offer it. While only a setting changes, Space waits for it, unless ReShade is downloading something for that |
| **A switch press that hasn't landed** | "Turn off every mod" isn't listed, and is refused if the press came after the list. Another Space waits its turn |
| **A check for updates** | Check all isn't listed. Update badges appear as results come in |
| **A launch, or the game** | Launch game isn't listed, and the sidebar's button is off |

- **A press that waited and then needs the member clash popup is dropped when the palette has closed**, as the Library drops it when its page is gone.
- **When something fails, the notification is drawn above the palette.**

## 8. The tag filter

**All mods can be narrowed to one tag**, from the palette or by pressing a tag on a mod's details panel or page. A chip with the tag shows it, and pressing the chip clears it. So do "Show all" on an empty table, and anything that opens All mods on a filter.

- **It works together with the search, the chips and the grouping.** The chips keep counting the whole table.
- **Tags are compared without case and outer spaces.** A tag is shown in the first spelling met, as Edit info suggests it (`libraryTagCounts`).
- **A Folder missing row has no tags**, so a tag hides it.
- **Bulk actions reach only the rows that are shown.**

Rejected: finding tags in All mods' search box. "Maid" would then also find mods with "maid" in their name, and not just the mods with that tag.

## 9. Not yet tried

- **On Windows:** Ctrl K, and that Space isn't typed after the palette used it.
- **With a Ukrainian keyboard layout:** Ctrl K is matched by its logical key.
- **In the running app:** the palette was checked in widget tests and renders.
