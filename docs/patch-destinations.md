# Patch destinations

Which of the user's mods a patch goes into, and how the app orders that list.

| To read about | Go to |
|---|---|
| What the order is for | [§1](#1-the-problem) |
| What the order goes by, with the measurements | [§2](#2-the-signals) |
| What the list may and may not do | [§3](#3-the-rule-order-the-list-and-do-nothing-else) |
| How to measure it again | [§4](#4-measuring-it-again) |
| The files of the code | [§5](#5-where-it-lives) |

Not here: how the app sees that a download is a patch ([`applying-updates.md`](applying-updates.md) §2), where its files go in the folder (§6 there), and what is recorded ([`origin-tracking.md`](origin-tracking.md) §10).

---

## 1. The problem

**The user knows which mod a patch is for, but has to find it in the whole library.** In the library that this was measured on, that is one of 71 folders, 16 of them for the same character. So the likely ones should be first. The danger is a list that puts the wrong mod first with confidence, which is worse than no order at all.

The list is in the patch window, when an install or an update finds a patch, and in Make this a patch for…, for a mod that is installed already.

## 2. The signals

### The names of the files

**A patch has the names of the files it replaces, so a mod with those names is likely the one** (`destinationFingerprint`). For a patch with `.ini` files these are the files that they refer to. For one without, they are the game files that it brings. Only names are compared and not folders, since an author doesn't know where the user has the file.

Measured on the 71 folders, with a patch made from each mod in turn (§4):

| | Patch with `.ini` (67) | Patch without (68) |
|---|---|---|
| The right mod is first, alone | 61 (91%) | 56 (82%) |
| It is first, or shares that place | 64 | 68 |
| It is in the first three, when all mods that share its place count as before it | 67 | 64 |
| How many share the first place | Usually 1, at most 2 | Usually 1, at most 8 |

It works because names in ZZZ mods say a lot, such as `EllenHairADiffuse.dds`. The three misses are variants of one mod.

### What the author says it needs

**A mod's page can list what it needs (`_aRequirements`, [`gamebanana-api.md`](gamebanana-api.md)), and for a patch that is sometimes the mod it is for.** It is usually right, but rare:

| Measured on | Lists anything | Links a mod on GameBanana |
|---|---|---|
| 100 mods that were changed lately | 16% | 6%, all of them shader tools |
| 68 mods of a patch's size (12 MB or less) | 18% | 9%: four of six the mod it patches, two a shared fix |

**So in an install it goes first in the order, and is shown as the author's claim.** A mod counts when one of its recorded downloads is from a page that the author links. The windows of an update and of Make this a patch for… order by the names of the files only.

### The character: measured, and not used

**It adds nothing.** In every case the mods that shared the first place were already of the same character, and only 56 of the 71 had a character at all. It could help only when no file name matches, and a patch that was dropped in has no page to say its character.

## 3. The rule: order the list, and do nothing else

**A perfect match doesn't mean that the right mod is in the list.** Users often find a patch before the mod. With the right mod taken out of the library, the best wrong one still scores:

| Score | With `.ini` (67) | Without (68) |
|---|---|---|
| 100% | 3 | 12 |
| 90% or more | 8 | 12 |
| Under 50% | 44 | 44 |

So:

- **Every mod is in the list, also those without any match.** Only addons ([`addons.md`](addons.md)) aren't, since nothing but the Addons page writes into their folders. A mod that became one after the answer is left alone too. Nothing else is filtered out. If there is ever a filter, it is one that the user sees and can switch off.
- **Nothing is selected for the user**, and the button waits for a choice. A wrong first row would otherwise go through unseen.
- **A row at the top says why it is there**, as what was seen and not as a verdict: "Holds 2 of the 3 files this patch replaces". Other rows say nothing, or the reason would mean nothing.
- **"Same author" and "Same character" are hints that never change the order.** The second is shown only on a row that has nothing else, and never for UI, Misc or another category, which aren't characters.
- **A mod that can't take the patch is grey, with the reason, and never hidden**: a mod recorded as a patch without its base, or one that has this same file already. A missing row would look like the app doesn't know the mod.
- **In an install and in Make this a patch for…, a choice is checked at once.** When no file fits, or a file fits in two places, the reason shows under the list and the button stays off. An update's window doesn't check it, and the update then fails ([`update-runs.md`](update-runs.md) §6).
- **A mod with a patch from the same page already says so**: the new one goes on top, and neither can be updated while both are there.

**A question that is asked again opens on the user's own earlier answers.** When an answer was refused, its reason shows and no mod is picked.

**An update is the exception to "nothing is selected".** The mod being updated is above the list and preselected, since the user picked this file for it. The list below has the other mods ([`update-runs.md`](update-runs.md) §6).

## 4. Measuring it again

**`test/patch_destination_corpus_test.dart` measures the order on real mods.** It is skipped unless it is given a library. Use the development build's own and never the user's ([`dev-sandbox.md`](dev-sandbox.md)), and install the mods there first:

```bash
ZZZ_LIBRARY=~/.local/share/zenith-dev/library \
ZZZ_CHARACTER_TAGS=~/.local/share/zenith-dev/app-data/config.json \
  flutter test test/patch_destination_corpus_test.dart
```

**It makes the patches from the mods themselves**: their `.ini` files, or three of their game files. There is no set of real patches with the mods they are for.

**So the numbers are on the high side.** A real author may have worked from another version, with other names. Some `.ini` patches show that, with scores of 43% to 96% on their own mod, and those still came in the first three. A patch without `.ini` always matches its own mod fully here, so its 82% is the best case.

**The requirements** were counted from a sample of `Mod/Index` and one `ProfilePage` for each mod, about 150 requests, by the links to `gamebanana.com/mods/<id>`.

**The rules for what a patch is** have their own: `test/patch_detection_corpus_test.dart`, with `ZZZ_PATCH_CORPUS`.

## 5. Where it lives

| File | What it has |
|---|---|
| `services/patch_destination_ranking.dart` | The names and the order, without touching a disk |
| `services/library_file_index.dart` | The names of the files in each mod |
| `services/patch_refusal.dart` | Why a mod can't take the patch. `checkPatchPlacement` also gives the places that the write then uses |
| `screens/dialogs/patch_install_flow.dart` | `rankPatchDestinations`, which brings it together |
| `screens/dialogs/patch_modal.dart` | The patch window |
| `screens/dialogs/patch_install_prompt.dart` | What the question is about, and its answers |
| `screens/dialogs/make_patch_modal.dart`, `make_patch_flow.dart` | Make this a patch for…, ordered by the mod's own files |
| `screens/components/library_mod_picker.dart` | The list, for both windows |
| `screens/components/base_picker.dart` | Finding the mod that the patch is for on GameBanana, and which of its files |
| `models/gamebanana/gb_requirement.dart` | `_aRequirements`, and which links count as a mod |

**The names come from the same look at the files that said it is a patch** (`PlannedPatchScan.contents`). A second look could find something else, since those folders may still be written to.
