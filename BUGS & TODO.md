# TODO

Work that is still to be done. Design rules and decisions live in [`docs/`](docs/README.md), never here: when an item is done, the line is removed, and anything worth keeping about it goes into the doc that owns its area.

## Requested changes by friend

- [ ] "Add mods" button on the character page opens the file manager where you can select a archive to install instead of opening the "Add mods" informative popup.
- [ ] Allow custom accent colors in the settings

## Fix

- [ ] **The translation test misses keys that nothing uses any more.** `test/l10n_keys_test.dart` checks that every key the code uses exists in `en.json` and `uk.json`, but not the other way round, so a key left behind by deleted UI passes. Its header comment claims it catches those. The fix: add the reverse check, or correct the comment.
- [ ] **A download that only patches mods you already have reports nothing.** When the queue installs a patch into existing mods and creates no new folder, `InstallResult.when` (`models/install_result.dart`) gets an empty success, raises no card, and the Downloads row reads cancelled. Its "Patch applied" card and its warnings are lost. The fix: let a success with no new folders still report its lines, and mark the job done.
- [ ] **Updating one variant of a pack writes the whole pack into it.** Drop "Ellen bikini.zip" holding `Ellen bikini/White/` and `Ellen bikini/Black/`, each with an `.ini`, and install only White. Its record says it came from folder `White`. Link it to its GameBanana page and update it: the new download holds one top folder, `Ellen bikini`, so `planUpdateLayout` (`services/update_apply/update_layout.dart`) takes it for White renamed upstream and writes White and Black into the White mod without asking. An install or update whose download holds more than one mod must always ask. The fix: have the update look inside a lone top folder as the drop does (`variantFoldersOf`) and ask with its variants, in the single-mod update and in the grouped update (`sibling_group.dart`), and let the answer map a folder nested inside the archive.

## Before the v3 release

- [ ] **Put real screenshots in the README.** `README.md` has two marked spots: the Library on a character's page, and Browse with Loadouts or Updates. Take them once the last big v3 feature is in, and leave out mature covers.
