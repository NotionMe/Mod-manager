# TODO

Work that is still to be done. Design rules and decisions live in [`docs/`](docs/README.md), never here: when an item is done, the line is removed, and anything worth keeping about it goes into the doc that owns its area.

## Requested changes by friend

- [ ] "Add mods" button on the character page opens the file manager where you can select a archive to install instead of opening the "Add mods" informative popup.
- [ ] Allow custom accent colors in the settings

## Fix

- [ ] **The translation test misses keys that nothing uses any more.** `test/l10n_keys_test.dart` checks that every key the code uses exists in `en.json` and `uk.json`, but not the other way round, so a key left behind by deleted UI passes. Its header comment claims it catches those. The fix: add the reverse check, or correct the comment.

## Before the v3 release

- [ ] **Put real screenshots in the README.** `README.md` has two marked spots: the Library on a character's page, and Browse with Loadouts or Updates. Take them once the last big v3 feature is in, and leave out mature covers.
