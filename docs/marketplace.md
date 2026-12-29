# The marketplace — the native GameBanana browser

How Browse works: the grid of mods, the pages for a mod and a creator, and what a press on Install sets in motion.

| To read about | Go to |
|---|---|
| Why the app has a browser of its own | §1 |
| Search, filters, sorting | §2 |
| Going back and forth between pages | §3 |
| What Install does, and which character a mod gets | §4, §5 |
| How Browse knows what is already installed | §6 |
| A card, its button and the carousel | §7 |
| The grid, and loading more | §8 |
| A mod's page | §9 |
| Errors and empty lists | §10 |
| Descriptions | §11 |
| A creator's page | §12 |

Not here: how GameBanana's API works ([`gamebanana-api.md`](gamebanana-api.md)), what an install copies from a mod's page ([`metadata-autofill.md`](metadata-autofill.md)), downloading and installing ([`downloads.md`](downloads.md)), and agents made of several characters ([`agent-members.md`](agent-members.md)).

The code is in `screens/marketplace_screen.dart` and `screens/components/marketplace/`.

---

## 1. What it is

**A browser for GameBanana drawn by the app itself, the same on Linux and Windows.** It has a grid, a page for a mod (§9) and a page for a creator (§12). Comments and everything else are behind Open on GameBanana.

**The app downloads the files itself, so it knows exactly what it installs.** The alternatives lose that, or cost too much:

- **Opening the user's own browser and watching the Downloads folder.** The app then only sees a file appear. It doesn't know which mod it is, has to guess when the download is done, and reacts to unrelated downloads.
- **`desktop_webview_window`** opens the site in a separate window and is poor at catching downloads.
- **`webview_cef`** embeds well, but adds over 150 MB of Chromium.

Browsing, downloading and installing have been run against the real GameBanana on Linux. On Windows nothing has been tried, though no code here differs per system.

## 2. State

**Browse has one list at a time, described by one `MarketplaceQuery`**: the search text, the type, the character, the member and the sort. It lives in `utils/marketplace_providers.dart` and not with the app's shared state, since it belongs to one screen. The settings Browse saves (adult content, sort, Hide installed, Turn on after installing) are in `state_providers.dart`, with the app's other settings.

**Setting the same query again does nothing.** Picking the current sort once more doesn't reload the list or scroll to the top.

### Search

**The search box filters the list by title, together with the chips and the sort** (`Generic_Name`). GameBanana's own search is the rejected alternative: it matches any single word in any field, and gave 714 results for the exact title of one mod ([`gamebanana-api.md`](gamebanana-api.md) §3).

- **A search set from elsewhere always shows in the box**, over anything typed and not submitted: the command palette's Search GameBanana ([`command-palette.md`](command-palette.md) §5), Find mods, or Clear search. Changing a chip or the sort never touches what is being typed.
- **A pasted mod link or a bare id shows that one mod**, whatever the filters say, since it names the mod outright. A mod that is gone, or belongs to another game, gives an empty list with Clear search, and not an error. A `/dl/…` link holds a file's id, so it is searched as a name and finds nothing.

### Type and character

**GameBanana takes one category, so the most specific choice is sent**: the member's, else the character's, else the type's (`categoryId`).

- **Picking a character turns the type Character on**, and picking another type clears the character. Clearing the character leaves Character on.
- **The types are the ones GameBanana lists** (`rootCategoriesProvider`). A type the app has no label for shows under its own name, after the others.
- **The characters are GameBanana's list too**, fetched live. The app's own list has no category ids, and an id is the only thing the filter takes. The ones with a mod in the library come first.
- **A known agent has the Library's name everywhere in Browse** (`utils/category_agents.dart`): "Lucy", where GameBanana says "Luciana de Montefio". The picker sorts by that name and its search finds both, and the roster's aliases. A category that is no known agent keeps GameBanana's name. Requests go by the category's id, so the shown name is never sent.
- **Unknown is on the board and not built.** GameBanana has no such category, so the chip could filter nothing.

**For an agent with members, the picker also asks whose mods to show** ([`agent-members.md`](agent-members.md) §9):

| Choice | Lists |
|---|---|
| Everything, the default | The agent's category, which includes its members' mods |
| A member | That member's category. A member without one isn't offered |
| The whole agent ("All three") | Only the mods filed under the agent itself |

- **Picking the agent applies Everything at once and keeps the picker open**, so the member is one more press. The change scrolls the grid to the top, which would normally close the picker. For this one pick it stays.
- **The whole agent is worked out by the app**, since GameBanana can't leave out a category's children. It reads every page of the agent's category, at most 20 pages of 50 mods each, and keeps the mods whose own category is the agent's. They are served as one finished page. Filtering page by page would give wrong counts and pages with nothing on them, and the grid would keep asking for more.
- **Picking another character or type clears the member.** The search and the sort keep it.

### Find mods

**Find mods in the Library opens Browse on that character's mods** (`showBrowseFor`), and on the group of the tab or section it was pressed on. The search is cleared, since it could hide some of them, the sort is kept, and any open page is closed.

**Browse opens at once, even when GameBanana's category tree isn't loaded**, so a press never switches the page later on. It is then unfiltered, and the filter follows, unless the user has changed the filters or the open pages meanwhile. Of two presses, a category link (§9) included, the later one wins. Unassigned, the built-in categories and an agent without a category stay unfiltered, and so does everything when the tree can't be loaded.

### Hide installed, adult content, sorting

- **Hide installed** leaves out the mods in the library, and is remembered. The app does it on the loaded pages, so switching it makes no request.
- **The Mature content menu** changes the same setting as Settings does (`content_filter`).
- **Both can leave a page with fewer cards than were fetched**, or none (§8).
- **Six sorts.** `Generic_LatestComment` works on GameBanana and is left out. A stored one reads as the default, so the menu always has something ticked.
- **The default is Newest, by request, against the API doc's advice.** [`gamebanana-api.md`](gamebanana-api.md) §4 recommends `Generic_LatestModified`, since Newest goes by first publication and lets updated mods sink. The choice is remembered (`marketplace_sort`), so the default only counts for a new install. Neither matches the order on the site, which no API offers.

**The carousel shows whenever nothing is searched**, whatever the chips say. With a search, a list of the game's best mods would push the answer down.

## 3. The pages are a stack in an `IndexedStack`, not a conditional

**The grid and every open page stay alive under the page on top.** Going back finds each as it was left: how far it was scrolled, what was loaded, which files were picked. Rebuilding the grid would put a user who had scrolled far back at the top, and remembering a scroll position fails when the grid's height has changed meanwhile.

**`marketplaceRoutesProvider` holds the open pages**, a mod's by mod id and a creator's by member id, and is empty while the grid shows.

- **A mod opened from the grid, or from outside Browse, replaces all open pages** (`openFromGrid`).
- **A page opened from a page goes on top**, unless it is already open. Then the user goes back to it (`open`). So going between an author and their mods never piles up pages.
- **A page that was left by going back is thrown away.** Opened again, it starts afresh.
- **The crumbs name the page below.** Browse goes to the grid, and the crumb after it one page back.
- **The main picture opens in the big view** the Library uses ([`library-screen.md`](library-screen.md) §12). It loads the original there, with the copy already on the page shown until it arrives. A blurred picture opens only once it is revealed.
- **A mod's page is keyed by mod id**, since the picture shown, the picked files and the picked character belong to that mod alone.
- **`marketplaceOpenModProvider` is for callers outside Browse**, such as the update dialog. Writing an id opens that mod, and null goes to the grid.
- **Open on GameBanana on the Addons page keeps the open pages**, and puts the addon's page on top (`open`). The user can go there from Browse, so Back leads to where they were.

**Leaving Browse for another page of the app throws its widgets away**, but not the open pages, the listing or the mods loaded. The grid also opens at the place it was left (`marketplaceGridPlaceProvider`), unless it shows another listing by then. An addon's Install leaves Browse, so the user would otherwise lose their place by pressing it.

### Escape, Alt+Left and the mouse's back button

**They go back one page, but only while Browse is on screen with nothing over it.** A dialog or the Downloads panel handles its own Escape.

- **Whatever has the focus gets a key first** (`addLateKeyEventHandler`): a text field its Escape and Alt+Left, an open menu its Escape. A `Focus` around the screen wouldn't work, since a click on a card or a link focuses nothing and the key would never arrive.
- **A menu takes the focus when it opens** (`_EscapableMenuAnchor`). Otherwise a menu opened by a click would leave Escape to the page, which would go back with the menu still open. It also makes Arrow Down and Arrow Up go into the menu, and not to the page behind it.
- **While a menu is open, Alt+Left and the back button go nowhere.** A press outside closes the menu, as any click does.
- **The back button works anywhere over Browse's pages**, but not over the sidebar or the title bar. It has been tried only in tests, and not with a real mouse.

### Two things that break silently

- **Hidden pages can't be reached with Tab** because `IndexedStack` takes care of that. Nothing else here does, and `test/indexed_stack_focus_test.dart` guards it.
- **The library is read again only after Browse's first frame.** The Library page is still fading out then and listens to `libraryProvider`. Invalidating it during that build throws. `ref.invalidate` isn't allowed in `initState` either, unlike `read`, `refresh` and `listenManual`, and nothing in its signature says so. `test/marketplace_screen_test.dart` covers both. Until the new read is in, the badges go by the last one.

## 4. Where remote identity reaches the origin block

**A download knows its mod, file, version and variant before the first byte**, so where the mod came from is recorded as `exact`. [`origin-tracking.md`](origin-tracking.md) §2 has every way a mod gets such a record.

## 5. What pressing Install actually does

**Install puts each picked file in the download queue and is done.** Each file is a job of its own and becomes a mod of its own. Save to Downloads folder does the same with files to keep.

**The install itself is done by `DownloadQueueHost`, above the pages** ([`downloads.md`](downloads.md) §8), because Browse is thrown away when the user goes to another page. What only Browse has travels with the job: the mod's page, the character and member, and Turn on after installing. All are fixed at the press.

### Which character it gets

**The one shown on the mod's page, told to the import.** It starts as the character of the mod's category, and the user can change it (§9). The user's pick beats the category, and the category beats the folder's name:

- The category is the author's own statement. A folder's name is a guess: a Zhao skin called `Zhao Nicole` reads as Nicole.
- It has to be told beforehand (`knownCharacters`). Filling in from the page afterwards only fills what is empty, and the guess would already be there.
- **Unassigned is told too**, and then the folder's name isn't read either. Only a dropped or pasted mod without a character picked goes by its name.
- An archive with several folders starts on this answer and can file each one differently ([`importing-mods.md`](importing-mods.md) §1).

**The category's character comes from GameBanana's tree of character categories** (`RemoteModMetadata.filingForMod`, `characterSkinsTreeProvider`). A mod under "Eldreda Sunbringer" is Sunbringer's, for Eldreda, and one under "Sunbringer" is for the whole agent.

- **A category that isn't in the tree counts only for a Character Skins mod**, by its name. A UI or Other/Misc mod goes under the app's own UI or Misc, whatever its category is called. A Bangboo mod goes under Unassigned, since the app has no category for it, and so does one whose type is unknown.
- **Without the tree, a member's mod can't be filed fully**: from a list it finds the agent and no member, and from its page neither. The next mod page, card Install, Refresh or Try again asks for the tree again.

### A file that isn't the newest

**It is installed with the newer ones marked as ignored.** The user saw them listed and chose this one, so the next check shouldn't report it. The mod records `updates_dismissed_until` as the newest upload date on the page ([`update-checks.md`](update-checks.md) §4). Anything newer is flagged as usual, and the mod's History has Stop ignoring. This goes for a patch put into a mod too, on the patch's own layer.

### A folder name that is taken

**A mod whose folder name is taken goes in as `Name (variant)`, then `Name (variant) (2)`.** The variant is the file's label, else its file name, else a number. The mod that has the name is left alone. Files of one mod often hold a folder of the same name, and so do mods of different authors.

- **The same archive asks first.** One that the library has already, by its md5, waits in Downloads ([`downloads.md`](downloads.md) §10). Install anyway then gives a second mod beside the first.
- **An addon's name is left out**, also when the addon is still an ordinary mod ([`addons.md`](addons.md#what-counts-as-a-copy)). A second RabbitFX would crash the game. An install that added nothing says so.
- **A patch that gets a base of its own is refused when its name is taken** ([`importing-mods.md`](importing-mods.md#the-patch-question)), except when an earlier download of the same page installed that name and its row is still in Downloads.

### Turn on after installing

**The host turns each new mod on after the install, one by one, as the Library's switch would** ([`library-screen.md`](library-screen.md) §10). The setting is remembered (`marketplace_turn_on_after_install`) and also counts for a card and the carousel.

- **With One at a time on, the last of several files of one character ends up on.**
- **It waits for a running bulk action of the All mods table**, which it could otherwise upset. It holds the install slot meanwhile.
- **A mod whose turning on would ask first stays off**, such as an Eldreda mod while a mod for all three is on. The install runs in the background and can't ask. A note says what would be turned off, and its Turn on asks.
- **A failure to turn on is a warning and not an error**, since the install worked. It names the mods that failed. A mod refused for its shader files or a network folder gets the Library's own message for that instead.

### An addon is never installed from here

**Install on an addon's page opens the Addons page ([`addons.md`](addons.md)) and downloads nothing.** `enqueueMarketplaceFile` is the one place that every install from a mod's page goes through, and it refuses. The buttons only word it. So a new button can't put a second RabbitFX in the library.

- **It goes by the page**, so the other files on it, such as demos, can't be installed either.
- **Save to Downloads folder works for every file**, since it installs nothing.
- **The addon's own file can't be picked as the base of a patch** (`BaseChoice.refusalOf`), which would copy the addon into another mod. The page's other files can.

### Install on a card

**A card installs directly only when the mod has exactly one current file** (`installSoleFile`). Otherwise it opens the mod's page: a file is never picked for the user ([`gamebanana-api.md`](gamebanana-api.md) §6). The carousel does the same.

1. **The mod's page is fetched first**, since the install needs it and a list has neither the description nor the images. The card reads Queued meanwhile.
2. **The files are checked again on that page.** If it can't be loaded, or no longer has just that one file, it opens instead.
3. **The press counts even when the user leaves Browse**, as it runs on the app's container. Only opening the page as a fallback needs Browse as it was at the press. Otherwise nothing happens, and the button is still there.

## 6. Where the origin block is first *read*

**Browse marks what the user already has, by mod on the card and by file on the mod's page.** Those are different questions, and the file is known less often ([`origin-tracking.md`](origin-tracking.md) §9).

**An archive the library already has is asked about before it is installed**, by one lookup (`installsOfArchiveNow`): in Downloads for a download ([`downloads.md`](downloads.md) §10), and in a window for a drop or paste.

## 7. The card

**The cover and the name open the mod's page. The rest of the card does nothing**, so a click beside the button isn't a surprise.

### The button

The first that applies:

| When | Button | Does |
|---|---|---|
| A download of the mod is active, or its page is being fetched for one | **Queued** | Nothing. Downloads has it |
| A folder of the mod has a confirmed newer file | **Update** | Opens the Library's update dialog, for the first such folder |
| The mod is in the library | **In library** | Shows it in the Library |
| Otherwise | **Install** | §5 |

**For an addon the card says what the Addons page would** (`watchOwnedAs`), and Queued isn't used:

| The addon | Button | Does |
|---|---|---|
| Installed, with an update | **Update** | Opens Addons |
| Installed | **In Addons** | Opens Addons |
| In the library as an ordinary mod, not moved to Addons | As for any mod | As for any mod, but Update opens Addons |
| Not installed, also when a demo from its page is | **Install** | Opens Addons |

Hide installed, the badge and the creator page's count go by the same.

- **Update goes by this session's checks**, the same as the Library's. They are never saved and the startup check is off by default, so no Update can also mean that nobody looked ([`update-checks.md`](update-checks.md) §5.1).
- **Only a confirmed newer file counts.** "Possibly outdated" is a guess, and stays in the Library. An update the user ignored doesn't count either.
- **An update is written over the mod, with its snapshot and questions** ([`applying-updates.md`](applying-updates.md)), and never installed as a new mod.

### Downloads and files come from a second request

**A list has no download counts and no files, so each page is followed by one `Mod/Multi`** (`modEnrichmentProvider`), and the carousel has one of its own.

- **If it fails, nothing is said and nothing retries.** The cards work without it: no count, and Install opens the mod's page.
- **A withheld mod comes back empty and is left out**, so it doesn't read as a mod without files.
- **A new mod's zero is real and is shown.** A missing count isn't.

### What is on the cover

- **What the library has** (Installed, or Update ready), **Obsolete** when the author says so, and the **character**. They show over a blurred cover too, since owning a mod isn't adult content. In a narrow card the character's name is cut short and then left out, and the others always show whole.
- **For an agent with members, a marker says whose mod it is** (`MemberMarker`), also while the list is filtered to that member. A screen reader hears "Sunbringer, Eldreda". Until the tree is loaded the card shows GameBanana's name of the member's category without a marker, since a member's mod would otherwise read as the whole agent's. Refresh and Try again ask for a failed tree again.
- **A blurred cover can't be revealed on the card.** A click opens the mod's page, which can.
- **On a creator's page the byline names the character**, as the author is the same on every card.

### The carousel

**It shows GameBanana's best mods per period** (`TopSubs`), with Install, In library or In Addons, and View mod.

- **Only mods are shown.** That list also ranks works in progress, and a WIP's id opened as a mod's would show an unrelated mod ([`gamebanana-api.md`](gamebanana-api.md) §3.2).
- **It has no Update or Queued**, as on the board.
- **It stands still while a page is open over the grid.**
- Its reveal and its dots work with Tab, Enter and Space.

## 8. Layout and paging

**One scroll view holds the title, the carousel, the filter bar and the grid**, with the filter bar staying at the top. It is a `PinnedHeaderSliver`, because the bar can wrap onto a second line and other kinds need its height beforehand.

**A card's height is worked out from its width, and never set as an aspect ratio** (`GbCardGridDelegate`). The text under the cover needs the same height at any width, so with a ratio a narrow card would overflow.

- **The cover takes what is left** (`Expanded`), which works out as 4:3. The two only work together. `test/gb_mod_card_test.dart` covers it.
- **The name and byline have a fixed line height.** A Chinese title is drawn in another font with taller letters, and would overflow by a pixel (`test/gb_mod_card_fallback_font_test.dart`).

### Loading more

**The next page is asked for when less than one screen is left below**, and added to the grid (`marketplaceFeedProvider`). A mod that is already there is left out, since a list moves while it is read. The list ends when GameBanana says so, when the count is reached, or at an empty page.

These four keep it working:

- **It is also checked after every frame that built the grid.** Hide installed and the content filter can leave so few cards that there is nothing to scroll.
- **The grid is laid out again when the number of cards changes.** Otherwise it keeps its old height and asks for page after page.
- **A page that comes in after the query changed is dropped.**
- **Nothing loads under a first page that failed.** Riverpod keeps the old list beside the error, and the new query's cards would be mixed into it.

**Every page after the first goes past the client's ten-minute cache.** A cached one could be older than the page above it. The first page may come from the cache, so switching back to a chip is instant. Refresh fetches it anew, and keeps the cards on screen meanwhile.

## 9. The mod page

**`GbDetailView` shows the mod on one side and what you can do with it on the other.** The order and look are the board's (`BrowseMod`).

**About the mod:**

- **Notices**: the mod is gone, obsolete or adult, with the reasons and a reveal.
- **The images**, or the character's initials when it has none.
- **The description and tags**, left out when it has neither. A tag has the same form here as on the installed mod. The page also shows the `Software Used` tags, which an install leaves out ([`metadata-autofill.md`](metadata-autofill.md)).
- **Updates**: the author's newest five posts. It is a summary, and the rest is on GameBanana.

**What you can do:**

- **In your library** shows when a folder of the mod is there, with Show, and Update when there is a confirmed newer file.
- **Install for** is the character or category the mod will get (§5), with Change. The pick holds as long as the page is open, and picking what the category says counts as going back to it.
- **Files** has one row per current file. **One is only ticked beforehand when it is the only one.** Older files are behind a link and can be picked too. A picked one stays in sight when they are hidden again, since Install counts it. A virus scan is mentioned only when it isn't clean.
- **Turn on after installing**, **Install** and **Save to Downloads folder**.

**While the category tree loads, or is asked for again, Install and Change wait**, except for an ordinary agent's mod and a UI or Misc one. Without the tree a member's mod maps to no agent, or to its agent without the member, and would be filed there. So any mod that files under nothing yet waits, a Bangboo mod too. Save to Downloads folder never waits, since it files nothing.

**Change opens the character picker, Unassigned included.** For an agent with members it also has a step for the member ([`agent-members.md`](agent-members.md) §9):

- It offers the whole agent and each member. There is no Everything, since a mod is filed under one answer.
- **Closing the picker without a press changes nothing.** After a press on an agent, closing it takes what the step shows: the whole agent for a new one, and the same member for the one it already had.

**The author's name opens the creator's page** (§12).

**On an addon's page a box leads to the Addons page**, in place of Install for, Turn on after installing and Install. It says whether the addon is installed, has an update, or is in the library as an ordinary mod. The files stay, for Save to Downloads folder, which is there before one is picked, since nothing else on the page would say what the files are for.

### The character crumb is a link

**It filters the grid by the mod's category**, usually "every other mod for this character". On a mod opened from a creator's page, the creator is in its place, and goes back there.

**It sets the chips** (`MarketplaceQuery.showingCategory`), since they are what the grid goes by:

| The mod's category | Sets |
|---|---|
| A character | That character |
| A member | The agent with that member |
| A top category, Character Skins included | Its type, and clears the character |
| Under another type, such as one Bangboo | That type, since no chip names the Bangboo |

- **A press while the tree loads waits for it**, on the same terms as Find mods (§2).
- **Without a category id it is plain text.** A link that filters by nothing is worse than no link.
- **A member's mod names its agent as the category above**, and not Character Skins. The tree is asked for the type (`typeIdOf`), here and for the type badge.

## 10. What the pages say when they have nothing to show

**One function decides what an error means (`gb_failure.dart`), and one widget shows it (`gb_state_view.dart`)**, for the grid, a mod's page and a creator's page.

### Five kinds of failure

| Kind | The user is told to |
|---|---|
| `offline` | Check the connection. By far the most common |
| `rateLimited` | Wait a moment (`429` and `503`) |
| `emptyResponse` | Try again. GameBanana sent an empty answer, which passes |
| `notFound` | Give up on this mod |
| `generic` | Try again. Anything else, our own bugs included |

**Only `notFound` has no Try again** (`GbFailure.canRetry`). It is the one failure that is still there in an hour. The button is absent and not greyed out, since there is nothing to fix first.

### No message from the wire reaches the screen

**GameBanana's messages are English that can't be translated, so an error carries only its kind** (`GbFailure`). There is no place to put a message, even by accident. The details are in the log, written once by the client. A line in the widget would be repeated on every rebuild.

The text keys are written out in full in the code, because `test/l10n_keys_test.dart` finds them by searching for them.

### The empty states carry the control that acts on them

**"No results", "your filter hid them" and "you have them all" are told apart**, or the user goes looking for a mod that was never there. They show only once the last page is in.

| Why it is empty | Offers |
|---|---|
| Nothing found by a search | Clear search |
| Nothing found otherwise | Nothing, as no button could help |
| The content filter hid at least one | Blur them instead |
| Hide installed hid them all | Show installed |

- **"You have every one of these installed" needs Hide installed to have hidden every one.** A mod the content filter hid isn't known to be installed, so a mix names both.
- **The filter goes from hide to blur, and never to show**, as in the tracking screen ([`library-screen.md`](library-screen.md) §14). Blur answers the complaint without undoing a deliberate choice.
- **It writes through `ContentFilterWriter`**, so that a test can't change the developer's own settings through `ApiService`.

**When loading fails:**

- **A new search, chip or sort** replaces the grid with the error.
- **Refresh** leaves the cards as they were.
- **A next page** keeps the cards, with "Couldn't load more" and Try again below. Nothing retries by itself, or a dead connection would be asked again on every frame.

### What is deliberately silent, and stays so

- **The carousel, and the Updates on a mod's page, are absent** while they load, when they fail and when they are empty. They stand beside the real content, and the user can't do anything about them.
- **The type chips are absent** when their list fails, and the character picker says only that it couldn't load. The grid fails at the same time and already says so.
- **The second request for counts and files** says nothing (§7).
- **Images have no spinner**, since a grid full of them flickers.
- **The last crumb of a mod's page becomes `#<modId>`** when the page couldn't be loaded, and doesn't stay at "Loading…".

## 11. Descriptions

**GameBanana's descriptions are HTML and the app's are markdown**, so they are converted by `utils/html_to_markdown.dart`. The description editor's paste uses the same code, so the two can't drift apart.

## 12. The creator page

**`GbCreatorView` lists every ZZZ mod of one author**, with how many there are and how many the user has. It opens from the author's name on a mod's page, so the name and avatar are there before the list is.

**A row of tiles filters by character or type** (`utils/creator_cast.dart`), the largest group first:

- **A Character Skins mod counts under its character**, by the name the Library uses, and a member's mod under its agent. A category that isn't a known character gets a tile under its own name.
- **Any other mod counts under its type**, so all Bangboo skins share a tile. The type is decided first, so a Bangboo category with an agent's name in it isn't taken for the agent (`test/creator_cast_test.dart`).
- **It works without the category tree**, because it reads the list's records: those name Character Skins as the top category, and a member's category has the agent's name in it. A mod's page doesn't, so this can't be used on one.
- **Each category name is worked out once and remembered** (`utils/category_agents.dart`), since every loaded mod is asked for on each build.

**All pages are loaded, up to 20 of 50 mods each**, because the tiles and counts are about everything the author made.

- **The first page shows at once**, and the numbers fill in as the rest comes in.
- **At 1000 mods it stops and says so.** The rest is on GameBanana.
- **A page that fails stops the loading**, keeps what is there and waits for Try again.
- **These pages may come from the cache**, unlike Browse's: they are all fetched within moments, so none is older than another.

**The content filter comes first, and a mod it hides counts nowhere**, not in the header and not on a tile. Hide installed only narrows the grid, so a tile still counts the mods the user has. "Show all" counts what pressing it will show.

**The sort starts as Browse's and is never saved.** Changing it fetches the list again, since the app sorting by itself could differ from GameBanana's order. The tiles and counts stay as they were until the new list is complete, or holds as many mods. Otherwise every number would drop and climb back.

**With nothing to show** it says why, as Browse does (§10): it failed, the author has no ZZZ mods, or a filter hid them.
