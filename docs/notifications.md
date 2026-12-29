# Notifications: how the app talks to the user in passing

The cards in the bottom-right corner: when to raise one, what it says, how long it stays, and how several share the space.

| To read about | Go to |
|---|---|
| Whether something deserves a card | [§1](#1-whether-to-raise-one-at-all) |
| What goes in the title and what in the body | [§2](#2-the-two-levels) |
| When a card shows a portrait | [§3](#3-the-leading-slot) |
| Which kind to pick, and how long it stays | [§4](#4-the-kinds) |
| The stack, "+N more", decks and hovering | [§5](#5-the-stack-and-the-clock) |
| Cards for work that is running | [§6](#6-working-cards-and-update) |
| "3 mods installed" on one card | [§7](#7-repeats-and-de-duplication) |
| Buttons on a card | [§8](#8-actions-and-the-keycap) |
| Raising one from code, and testing it | [§9](#9-call-site-mechanics), [§10](#10-testing) |

Not here: dialogs (a card never asks a question itself), the wording of a card (`assets/l10n/`), its look (the Notifications board in `design/v3/`), the download queue's cards ([`downloads.md`](downloads.md) §9 and §10), and an update run's cards ([`update-runs.md`](update-runs.md) §5).

**`context.notify` is the only way to raise a card.** It has a method per kind (`working`, `done`, `note`, `updateAvailable`, `needsYou`, `warning` and `error`), and `show` for a kind that is worked out while the app runs. Never use `ScaffoldMessenger`; searching `lib/` for `showSnackBar` must find nothing.

The code is in `utils/notifications.dart` (the queue), `utils/notification_actions.dart` (the buttons), `models/app_notification.dart` and `screens/components/notification_overlay.dart` (the drawing).

---

## 1. Whether to raise one at all

> **A change the user can see reports only its *failure*. A change they cannot see may report its success.**

- **Turning a mod on or marking it a favourite says nothing.** The switch and the star already show it.
- **Deleting says nothing either, unless it fails.** The card disappears, and the user confirmed it in a window. It also keeps red for "it didn't work", and not for both outcomes of one action.
- **These do report success:** a file saved to the Downloads folder, a mod installed (it lands in a tab the user isn't looking at), a saved version restored, Censor Remover's No outlines turned on after its window was closed, and bulk work whose result the user can't see, such as marking several mods as current.

**Long work that nothing else shows gets a Working card** ([§6](#6-working-cards-and-update)). It becomes the result, or just goes when the user can see that it worked:

- downloads and installs, and each job of an update run;
- the bulk actions on All mods ([`library-screen.md`](library-screen.md) §16), Mark all as current on the Updates page, and applying a loadout ([`loadouts.md`](loadouts.md) §5.5);
- restoring a saved version, taking a patch out, putting a mod into another as a patch, writing a base that was downloaded for a patch, and an Undo that puts files back;
- a reinstall reading the mod's page, until its window opens;
- unpacking a dropped or pasted archive, and writing its patches into the mods they are for;
- saving the character of a mod dragged onto the character list.

**Work behind a window that blocks the app gets no card**, since the window reports it.

### The F10 reminder

**While the game runs, turning a mod on or off gives a Note saying to press F10.** The switch shows that the mod is on, and nothing shows that the game hasn't picked it up yet. The app never presses F10 itself ([`mod-reload.md`](mod-reload.md)).

| Raised by | Undo |
|---|---|
| One press of a mod's switch, wherever it is, or Turn on in the command palette ([`command-palette.md`](command-palette.md) §4, §6) | Yes, it presses the switch again. Not when the press turned other mods off, since going back would leave them all off |
| Moving a mod between members of an agent, when that turned other mods off ([`library-screen.md`](library-screen.md) §18) | No |
| Saving changed hotkeys in Edit info | No |
| Turning on Censor Remover's No outlines, when its window was closed before the download ended | No |

**A press that switches the addon Censor Remover ([`addons.md`](addons.md)) doesn't raise it**, also when it goes off because RabbitFX goes on. Its shader files need a restart of the game ([`shader-fixes.md`](shader-fixes.md) §1), and the notice about that covers the whole press.

A bulk action or an install doesn't raise it, since it has a report of its own. **Remind me to press F10** in Settings turns it off. `PlatformService.isGameRunning` says whether the game runs ([`launch-game.md`](launch-game.md)).

## 2. The two levels

> **`title` is what happened. `body` is what it happened to.**

**Both are required.** If the title could be left out, it would be, and every card would be one line that doesn't say which mod.

**The body names the thing, and doesn't describe the work.** After an install the user waits for one fact. A list of what was filled in hides it, and shows what the mod's own card shows a second later.

| | |
|---|---|
| ✅ | `Mod installed` / `Ellen Swimsuit` |
| ❌ | `Mod installed` / `Auto-tagged Ellen, copied 4 fields from the mod page` |

- **With nothing to name, the body is the one next step the user can take**, never the title in other words. With no next step either, the card probably shouldn't be there.
- **An update run is the exception.** Its Done and failure cards name the mod in the title and explain in the body, as the board draws them.
- **A second problem is a second card.** Something the user has to act on goes next to the success with its own title and body. A broken install must not have the colour of a good one, and three problems on three lines are three cards. `NotificationLines` carries such a card, with its own portrait when it is about another mod.
- **Never announce a success that didn't happen.** An install that can't do what the user answered installs nothing and asks again, with the reason ([`origin-tracking.md`](origin-tracking.md#installing-a-patch-into-a-mod-that-already-works) §10). And when everything dropped went into mods the user already had, the import window's report stays away, since "0 mods imported" is worse than nothing.
- **The result comes last.** An install raises its warnings first, and a Working card that becomes a result moves to the newest place. So the lowest card says how it ended.

### Warnings that stay

**A warning normally leaves by itself. With `stays: true` it waits until it is closed**, for two cases:

- **Something is left half done until the user acts.** A rename left the mod off, or a mod put into another as a patch is still there as a mod of its own. Eight seconds is enough to read that and not enough to fix it.
- **The next thing the user does will probably fail.** When names can't be looked up inside umu-launcher's container, the game's anti-cheat will close the game. The user is looking at the game when that warning arrives.

"The mod may be incomplete" doesn't stay: it is about a folder that isn't a mod, so there is nothing to finish.

## 3. The leading slot

**A card about one mod shows its character's portrait, with the kind as a small badge (a Note has none). Any other card shows the kind's icon.** An `icon:` replaces the icon and keeps the kind's colours.

- **A card about several mods has no portrait.** It is about a number, and which face came first would be chance. A bulk report about exactly one mod does have one.
- **A mod without a character's portrait gets the icon**: one filed under a category, or under none. `CharacterAvatar.assetPathFor` answers that before a picture is drawn; otherwise the app would look for a file like `cat_misc.png` on every redraw.
- **A card can't have both `icon` and `characterId`.** An assert catches it, since the icon would win and the portrait would be missing without a reason.
- **The text starts at the same place on every card.** The board gives the icon a narrower slot than the portrait, which moves the text by a few pixels from card to card. In a stack that looks like a mistake.

## 4. The kinds

**The kind is all that the code raising a card decides about its look.** The colours, the icon and the time follow from it (`notificationLook`, `kNotificationDurations`). Otherwise the same event would look different from each screen.

| Kind | Means | Stays |
|---|---|---|
| Working | Work is running | Until that work ends it |
| Done | Something the user asked for is finished | 5 s |
| Note | A plain fact, with nothing at risk | 5 s |
| Update | Newer files of a mod or addon were found, or a newer version of the app | 8 s |
| Needs you | Something waits for the user's answer | Until closed |
| Warning | It worked but not completely, or something needs attention | 8 s, or until closed ([§2](#warnings-that-stay)) |
| Error | It didn't work | Until closed |

**Picking one:**

- Nothing at risk is a Note, even when it sounds like a warning: "the clipboard is empty".
- A plain failure is an Error, even when it sounds mild: "the game did not start".
- A failure after which part of the change did happen is a Warning: "renamed, but left off". So is a download that arrived and held no mod.

**An Error stays because the user has to read it, and maybe act.** A series of them folds into "+N more" and doesn't fill the corner.

### Needs you

**One card stands for every download and update that waits for an answer** ([`downloads.md`](downloads.md) §10, [`update-runs.md`](update-runs.md) §6). With one, it names that download and shows its portrait. With several, it gives the number and their names.

- **A Working card becomes this card** when its download starts to wait, and leaves the deck.
- **Another download starting to wait is news.** The card moves to the newest place, and comes back if the user had closed it. It comes back for a download whose Working card was hidden too.
- **Answer opens the question that has waited longest.** The card stays, since closing that window without an answer leaves the question waiting. "Already installed" has no window of its own, so for that one Answer opens the Downloads panel.
- **Open Downloads** shows all the questions.
- **It goes when nothing waits any more.**

## 5. The stack and the clock

**The app draws its own cards, since Material's snackbar can't do this.** It shows one message at a time, and an install can have three things to say. It is also part of the page, so a window's dimmed background covers it, and many cards are raised from a window.

**The stack is above the `Navigator`** (`NotificationHost`, in `MaterialApp.builder`), so cards show over windows. The only `Overlay` above it is the one `AppFrame` puts around the whole window.

**Three cards show, and older ones fold into "+N more".** Pressing that shows all of them, and "Show fewer" folds them back. It also folds back by itself when three or fewer are left.

- What counts as one is a slot: a card, or a deck of cards.
- **A folded card keeps its clock.** A Done runs out unseen, and an Error waits.

### Decks

**Downloads that run at the same time share one slot, as a deck.** The front card is an ordinary card with a line like "2 more downloading" and the edges of up to two others behind it. A deck of one looks like any card. The code that raises a Working card puts it in one, with `deck:`.

- **There are two decks:** the downloads (`kDownloadsDeck`) and an update run's jobs (`kUpdatesDeck`).
- **Finished cards are in front**, the newest first, since a result is the news. Then come the Working ones, the oldest first.
- **Only Working and Done cards are in a deck.** An error, a warning, a note or a question leaves it, so that it can't end up behind another card.
- **Hovering spreads the deck out**, and it folds back when the pointer leaves the whole stack. Folding when the pointer left the deck would move the next card away from under it.
- **Hide on the front card of a folded deck hides all its Working cards.** Close on a finished one closes only that card, and in a deck that is spread out every button is about its own card.
- **A card behind the front keeps its own clock.**

### The clock

**Each card keeps its own time, and the queue has no timers.** The time has to stop while the user is reading, and only the widget knows where the pointer is. It also means that the queue's tests check a list and don't have to wait.

**The pointer anywhere on the stack stops every clock**, folded cards included.

- One region covers all the cards and the gaps between them. Were each card to stop only its own clock, the third would run out while the user reads the first, and the stack would move under the pointer.
- **Leaving starts the full time again**, and doesn't go on where it stopped. A card also starts again when its kind, title, body or count changes.
- **A card raised while the pointer is there starts held.**
- **When the last card goes, the stack stops being held.** Its region is gone then and never hears the pointer leave, so without this every later card would stay.

**News calls off a card's exit.** When a card is on its way out and is counted again, or gets its result, it stays to be read. A Working card's progress isn't news.

**With reduced motion**, cards and decks change at once, and the spinner and the sweep stand still.

## 6. Working cards, and `update`

**`working(…)` raises a card without a clock and gives back a handle.** `update()` changes the card in place, and `dismiss()` takes it away. Its bar shows `progress` from 0 to 1, or a sweep when nobody knows how much there is.

**Changing its kind turns the card into the result.** The bar goes, the new kind's clock starts, and the card moves to the newest place. "Installing…" becomes "Mod installed", and a character that couldn't be saved becomes its own error, with no second card next to it.

- **One failure gets one card.** When a step has already said why it failed, such as the download of a patch's base, the install's card is dismissed (`InstallResult.failedAsSaid`).
- **When the result shows by itself, dismiss the card.** A dragged mod moves to its new character, so its card just goes.
- **Every parameter of `update()` is optional.** Raising a card says something whole, and an update changes a part of it. Most change the title and keep the mod in the body. A download does it the other way round: its title names the download, and its body says which step it is on.

**Hiding a Working card hides the progress, never the result.** Its close button says "Hide". Updates go on unseen, and the result comes back as a card.

**The handle is always safe to use.** The user can close any card at any time, and `update()` or `dismiss()` on one that is gone does nothing.

**Give the character to `working()` at the start**, and don't look it up for the result. By then the screen that raised the card may be gone.

**An update run has its own rules for its cards**: which job is in front, one counted card for the finished mods, one card for each failure, and one for a stopped run ([`update-runs.md`](update-runs.md) §5).

## 7. Repeats and de-duplication

### Counted cards

**The same good news again is counted on one card: "3 mods installed".** The call passes a `NotificationRepeat` with a key. When a card of the same kind has that key, the new names are added to it, and it moves to the newest place with a new clock. It counts names and not calls, so an archive of three mods and one more make four.

| Key | Counts |
|---|---|
| `install-done` | Mods installed |
| `patch-applied` | Mods that a patch went into, from an install or a drop |
| `shader-adopted` | Mods whose shader files the app took over |
| `update-run-done`, `update-run-reinstalled`, `update-run-patch` | Mods that an update run updated, reinstalled, or put a patch on |

- **The names are always listed, and the number is in the title or the body.** The call passes a counted `title`, a counted `body`, or both. The names go under a counted body. Without one they replace the body, whatever it said.
- **The portrait and the buttons go**, since they were about one mod. A button about the whole list stays (`countedActions`): an update run's Show opens the Downloads panel, where every mod it counts has a row.
- **A result is counted too.** When a Working card's result has the key of a card that is already there, it is added to that one, and the Working card goes.

**Undoing an update counts the card down** (`countDown`): "3 mods updated" becomes "2 mods updated". It keeps its place, and its clock starts again. At one it says "1 mod updated" with that mod's name, and at none it goes.

### The same message twice

**Raising the same kind, title and body again moves the card to the newest place**, and doesn't add a copy. Otherwise a scan that fails eight times in one way fills the corner with one sentence.

- **The icon and the portrait don't count** (`saysTheSameAs`). They picture what the card says, and the newer one is shown.
- **Working cards are never merged.** Two downloads of one mod can say the same thing, and each belongs to its own work.

### The limit

**The stack keeps 20 cards** (`kKeptNotifications`). Past that, the oldest card that has a clock goes. One without a clock is waiting for something, and may be the only word about it, so it goes only when nothing else can.

**An update run's Working cards don't count and are never dropped** (`uncapped`). A run of 25 mods would otherwise lose its first five, and then the card that says what is finished.

## 8. Actions and the keycap

**A card has at most two buttons, and the first is the main one.** Pressing one closes the card, unless it was made with `closes: false`. On a Note neither stands out, since there the button is an extra and not the next step.

**A button works without the screen that raised the card**, which may be gone. It uses a `ProviderContainer` taken when the card was raised, never a `BuildContext`. When it fails, it says so on a new card.

Buttons that several cards have are made in one place, `utils/notification_actions.dart`, so that they say and do the same everywhere:

| Button | What it does | On |
|---|---|---|
| Open folder | Opens the folder in the file manager | Something on disk that the user would have to look for: an archive that couldn't be unpacked, a mod that couldn't be turned on |
| Show in folder | Opens the file manager with the file selected | A file saved to the Downloads folder, since the user will want to pick it up |
| Copy details | Copies the title and the body | An error with a technical message, for a bug report. Nobody can see the clipboard, so a Done card says that it worked |
| Open Settings | Opens the section of Settings that has the setting | Something that a setting fixes. Never from a window, since the page would change behind it, and not in the first run, which has no Settings |
| Try again | Runs the same thing again | See below |
| How to fix it | Opens [`cant-save-a-mod.md`](cant-save-a-mod.md) in the browser, as it was for the app's own version | A full drive, or a mod's file that can't be written |
| Undo | Takes back what was just done | A restore, a patch taken out, a base put under a patch, saving into a loadout or taking a character out of one, the F10 reminder |
| Open Downloads | Opens the Downloads panel | Something that has a row there, such as a failed download |

**Try again is only there when trying again is safe and may work:** an update check that couldn't reach every mod, a download that failed (`offersTryAgain`), and an Undo that failed while its saved version and the mod's folder are still there.

- **Not on an update check that GameBanana stopped for asking too much**, since asking again at once gets the same answer. A download stopped for that does have it, and its row says to wait a few minutes.
- **Not when the file is gone from GameBanana**, and not on an install whose download did arrive, since it would fail in the same way.
- **Not on any other write, a delete or a switch.** It would skip the question that came before it.

Some cards have a button of their own, made elsewhere. These three have rules to know:

- **Restore** (`restoreAction`) puts a saved version back, after a write that left the mod broken or that couldn't be recorded. When it fails, its own card has the button again, unless the saved version or the mod's folder is gone. Repeating it is safe: it asks nothing first.
- **Review**, when a check found newer files, opens the Updates page, or for addons the Addons page.
- **Open**, on the card of an install of one mod, shows that mod in the Characters view with its details open. A mod that has been removed or renamed since gets a Note saying so. When the library couldn't be read, the view shows that error, and doesn't call the mod gone.

**An installed mod's card has no Turn on.** That is decided where the install starts, with Turn on after installing on the mod's page. When that switch couldn't turn the mod on, a warning next to the card says so. When it held back because it would turn off a mod that another member wears, a Note names that mod and does offer Turn on ([`marketplace.md`](marketplace.md) §5): the user asked for it, and the press can ask the question.

**The keyboard can't reach a card yet.** Tab moves within the page or the window in front, and the stack is outside both. The focus ring is drawn like every other button's, where the board draws it closer.

**A key in the text:** a body with `{key}` and `keycap: 'F10'` draws the key there, so each language can put it where its own sentence needs it. The log writes its name.

## 9. Call-site mechanics

- **Keep `context.notify` in a variable before an `await`.** It then works after the widget is gone. It can be read anywhere there is a context, `initState` included.
- **Take the character from the work itself** (`remote.characterId`, `mod.characterId`), and don't look it up when reporting. A mod that was just installed isn't in `modsProvider` until the next scan. Never guess it from the name with `detectCharacterId`.
- **Every card is logged by itself**, when it is raised, counted, or turned into its result. The log has the text the user saw, so it can be laid next to what went wrong ([`logging.md`](logging.md)).

## 10. Testing

- **Use `pumpLocalized`** (`test/support/localized_harness.dart`), which puts the stack where the app has it. A test that reads state back passes `container:`. A `ProviderScope` of its own further down is a second queue that nobody draws, and the test would look at an empty screen.
- **`pumpAndSettle` times out while a Working card is showing**, since its spinner never stops. Pump fixed times, raise the card after the harness has settled, or close it first. A test that leaves a Done or a Note up has to run past its clock.
- **Check a portrait by its `assetName`, never by its pixels.** The picture loads after `pumpAndSettle` is done, so a test of the pixels passes whatever is there.
- **`test/l10n_keys_test.dart` checks the texts:** every `_body` has its `_title`, English and Ukrainian have the same keys, none is empty, and none is left that the code doesn't use. A missing key shows up as its raw name on the screen, without an error.
- **`test/character_assets_test.dart` checks that every character has a portrait**, so one added before its picture fails there.
