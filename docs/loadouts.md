# Loadouts

A loadout is a saved setup of which mods are on, applied with one press. This doc has what a loadout stores, what saving and applying do, and what happens to mods that are gone, being written or clashing.

| To read about | Go to |
|---|---|
| Why it exists, and what it is | [§1](#1-why), [§2](#2-what-a-loadout-is) |
| What was left out on purpose | [§2.1](#21-rejected), [§9](#9-left-out) |
| How it is stored | [§3](#3-storage) |
| Saving, and its Undo | [§4](#4-saving) |
| Applying: order, One at a time, mods that can't be applied | [§5](#5-applying) |
| Taking a character out, and Add to loadout | [§6](#6-changing-a-loadout-without-applying-it) |
| When a loadout reads Applied | [§7](#7-what-a-loadout-reads-as) |
| Copies of one folder, and two ticked mods that clash | [§8](#8-copies-and-clashes) |

The look is in [`design/v3/`](../design/v3/): the `LoadoutsSnapshot` board, and the `AllMods` board for Add to loadout. The `Loadouts` board is an alternative that wasn't built (§2.1).

Checked in widget tests and renders, not yet in the running app or on Windows.

---

## 1. Why

**A user has themed sets of mods, and now and then switches from one to another.** By hand that means a visit to every character. A loadout makes it one press.

## 2. What a loadout is

**A loadout is a name and a set of mods: the ones that were on when it was saved. Applying it makes that set the whole setup.** Its mods go on and all others go off, except addons. A character without a mod in the set gets the default look.

- **Vanilla is built in.** It has no mods, so applying it turns every mod off, except addons. To make it yourself you would first have to do just that. It isn't in the file, is always last in the list, and can't be renamed, copied, saved into, deleted or added to.
- **Characters aren't stored as such.** Where a mod is shown comes from the library, so a mod that was moved to another character shows there.
- **An agent with members** has one mod per member in it where One at a time is on ([`agent-members.md`](agent-members.md) §6).
- **Addons and loadouts are separate.** A loadout never switches an addon, a save leaves addons out, and a mod that became an addon after a save is ignored in that loadout. Other mods need their addon to work, whatever the outfit. Which mods are addons is in [`addons.md`](addons.md#1-what-an-addon-is).

### 2.1 Rejected

- **Editing a loadout in a list with tick boxes** (the `Loadouts` board). The Library already does this, with pictures, and the rules of One at a time would have to be built twice. To change a loadout, apply it, switch mods in the Library, and save again. §6 has two small edits that don't need that.
- **Leaving characters alone that aren't in the loadout.** Going from Halloween to Summer would leave Halloween mods on wherever Summer has none. Now the result never depends on what was on before. It does mean that a loadout can't be put on top of what is on. That could still come as a setting per loadout.
- **A loadout based on another** ("Summer is Everyday plus these 8"). It is more to build and to explain.

**The price: each loadout has its own copy of what it shares with others.** Give a character another everyday mod, and a loadout from before that brings the old one back until it is saved again. The save window shows that change before it is made.

## 3. Storage

- **A mod is stored by its `uid`** ([`metadata-schema.md`](metadata-schema.md)). That stays the same when it is renamed, updated, reinstalled, restored, or put back from the trash. A folder's name doesn't.
- **Its name, character and member are stored as well**, as they were at the save. They are for a mod that is no longer in the library, so it can still be named. The name also picks between copies (§8).
- **A mod without a `uid`** (its sidecar couldn't be written) can't be in a loadout. The save window and Add to loadout name it and go on with the rest.
- **The file is `<appData>/loadouts.json`**, with its own `schema_version`, and is written like `config.json` ([`configuration.md`](configuration.md)). It is apart from that file, since one wrong value there can stop the rest from being read ([`configuration.md`](configuration.md#3-parsing-a-stored-value)).
- **A `loadouts.json` that can't be read is never written over.** The page says so, and every change is refused until it can be read.

## 4. Saving

**A save takes every mod that is on, in every character and category, Unassigned included, but no addons (§2).** It makes a new loadout or replaces the set of an existing one, and never changes the game.

- **The save window shows first what goes in and what goes out**, per character. Characters that stay the same are only counted.
- **Characters that weren't in the loadout yet are always taken in.** Otherwise applying it right after the save would turn their mods off.
- **A mod that is being written is saved as it will be afterwards.** An update turns its mod off for a while, and the save would miss it.
- **Neither save can be pressed before the library's first scan, during a bulk action (Apply included), or while a switch press is busy.** The setup is empty or half done then.
- **A name can't be empty, or that of another loadout**, whatever the capitals, since Add to loadout's menu shows only names. Vanilla's name is free, as it isn't in that menu.

### Undo

**Saving into a loadout can be undone from its notification**, since the old set would otherwise be lost. A new loadout has no Undo: deleting it does the same.

- **The old set is kept in memory, until that notification goes.**
- **A save that changes nothing writes nothing**, and has no Undo. The names and characters stored with the mods count as a change.
- **Any later change to the set takes the notification away**: another save, a character taken out, or an Add to loadout that changes something. So does deleting the loadout. Renaming it doesn't.

## 5. Applying

**Apply makes the loadout's set the whole setup.** It works from the library as it is at the press.

### 5.1 Order and what is touched

- **First every mod that has to go off is turned off, and then every mod that has to go on is turned on.** A mod of the set that is on already isn't touched. Two mods with different shader files in the same place can't be swapped the other way round, since the second is refused while the first is on ([`library-screen.md`](library-screen.md) §10).
- **Turning the others off leaves dead links alone**, and every link that isn't the mod's own ([`library-screen.md`](library-screen.md) §16). Turning a mod on replaces a dead link of its name, as its switch does.
- **Each mod goes on as from the Library**, with the same checks (`ApiService.enableMod`).

### 5.2 One at a time and members

**Apply puts back what was saved, whatever One at a time says.** That setting decides what else goes off when the user turns a mod on. Apply decides nothing: the user saved this set. So two mods of one character that were on together are on together again, also when One at a time has been turned on for that character since.

- **The question about members isn't asked**, for the same reason ([`agent-members.md`](agent-members.md) §6).
- **Mods that can't be on together on the disk are the exception**: different shader files in the same place. The second is refused and reported, with the files and the mod that has them.

### 5.3 Mods that can't be applied

- **A mod that isn't in the library** is skipped and named in a warning. **It stays in the loadout**, since it may come back from the trash or with its drive. To take it out, save again or take out its character (§6).
- **A mod of the set that is being written, and that its write will leave off,** is skipped and named, as with Enable for many mods. Turning it on would load half a mod. One that its write turns on again needs nothing.
- **A mod that is being written and should go off** is left off by its write when that ends. That goes for each one outside the set, also when it reads off, since a write turns its mod off for a while and on again at the end.

### 5.4 Everything is shown before the press

**The page lists every mod that Apply would switch, also of characters outside the loadout.** A bulk action in All mods changes only rows that the user ticked and can see. Apply goes further, so the page has to show it. The changes come first, or a single one would be lost at the end of a long list.

### 5.5 Running it

- **Apply is a bulk action like those of All mods** ([`library-screen.md`](library-screen.md) §16). It can't be pressed while another one or a switch press is busy, and the switches of the mods are disabled until it ends. It keeps running, and still reports, after the user leaves the page. Work that would turn on or move a mod by itself waits for it (`bulkActionEnded`).
- **It can't be pressed before the library's first scan, or when it would change nothing.**
- **It waits until `addons.json` is read, and does nothing when that file can't be read**, except name it in an error. It could turn off an addon otherwise.
- **It has no Undo.** That would need a loadout of the setup before, which the user didn't save. The page shows every change first.
- **It reports what failed, and not what worked** ([`notifications.md`](notifications.md)). It names the mods that couldn't be switched, that were refused, that are gone, and that were skipped because they were being written (§5.3).

## 6. Changing a loadout without applying it

**Taking a character out** removes its mods from the set, so applying gives that character the default look. For an agent with members, that is the whole agent. It asks nothing first, so it has an Undo like that of a save (§4).

**Add to loadout**, in All mods' selection bar, adds the ticked mods to a loadout from a menu. It turns nothing on or off. The loadout isn't on screen, so it follows the rules of Enable for many mods, with the loadout's set in the place of what is on:

| A ticked mod | What happens |
|---|---|
| Clashes under One at a time with a mod in the loadout | Goes in, and the other goes out, and is named |
| Clashes under One at a time with another ticked mod | Both stay out, with a warning (§8 has one exception) |
| Would take out a mod that covers other members | Stays out, with a warning ([`agent-members.md`](agent-members.md) §6.2) |
| Is in the loadout already | Stays as it is. When that goes for all of them, a note says so |

- **It reports what it did, also when all went well**, since the user can't see the loadout.
- **Without a saved loadout the button is disabled**, and says why. Vanilla doesn't count. **With a `loadouts.json` that can't be read it can be pressed**, and then names the file (§3).
- **It is greyed out during a bulk action or a switch press**, like the other buttons there.

**Renaming, duplicating and deleting** are in the loadout's menu. Deleting asks first, and then shows the loadout below it, or Vanilla.

## 7. What a loadout reads as

- **Applied shows on every loadout whose set is what is on now**, leaving out mods that aren't in the library. It is worked out each time and not stored. So switching a mod by hand takes it away, and two loadouts with the same set both have it.
- **The list counts a loadout's characters and mods, and nothing else.** The board also has "8 change" there. That counts characters outside the loadout too, so "7 characters · 10 mods · 8 change" would read as 8 of 7. The loadout's own page has that number.

## 8. Copies and clashes

**A folder copied in a file manager has the same `uid` as the first, and a loadout has a `uid` once.**

- **The copy with the folder name that was saved is the loadout's**, and otherwise the first in the library (`standInsOf`). The others are outside the set, so Apply turns them off.
- **A save takes the first copy that is on.** The save window names the others that are on as left out.
- **Add to loadout takes the first copy that its rules allow.** Only that one can put mods out of the loadout.

**Two ticked mods that clash, with one of them in the loadout already:** that one stays, and only the other is left out.

## 9. Left out

- **Applying from the command palette** ([`command-palette.md`](command-palette.md) §6): Apply shows everything before the press, and has no Undo.
- **Exporting or sharing a loadout.**
