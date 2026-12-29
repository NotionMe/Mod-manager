# TODO

Work that is still to be done. Design rules and decisions live in [`docs/`](docs/README.md), never here: when an item is done, the line is removed, and anything worth keeping about it goes into the doc that owns its area.

## Before v3: bugs

"Seen" means it happens in the running app, "test" that a throwaway test shows it, and "read" that it comes from reading the code only. File paths are under `app/lib/`.

- [ ] **Dropping or pasting a mod's own library folder empties that mod** (seen with a paste). The import review has "Update it" selected, and Import saves a copy, wipes the folder and then copies from the same, now empty, folder. The card says "Updated 1 mod". The whole library folder can do it to every mod at once (test). Unlikely, but the damage is extreme: Restore brings the mods back one by one. Refuse a dropped folder that is the library, contains it, or is or lies inside a mod in it, with links followed (`screens/mods_screen.dart`, `_importModsFromFolders`). `services/update_apply/update_applier.dart` must also refuse, before the wipe, a source that is the target or inside it.
- [ ] **Leaving the Library while an archive unpacks cancels the import without a word** (seen). The page owns the import, so another page in the sidebar ends it: no mod, no question, no message. Leaving after the copy also skips "Turn on after import" and the patch results (read). Likely with big archives. Move the import to a host above the page switcher, as `DownloadQueueHost` is.
- [ ] **A second drop, paste or Add mod during an import is ignored without a word** (read, `_isOperationInProgress` in `screens/mods_screen.dart`). Let it wait its turn, or say that an import is still running. Goes together with the item above.
- [ ] **A `.zip` with two dots in a name breaks** (seen). A folder like `Miyabi... but cute` gives "The archive contains no mod folders", and a file like `Body..dds` is left out with only a line in the log. Also for Browse installs and updates. `_sanitizeArchivePath` in `services/archive_service.dart` refuses every name that contains `..`; it should refuse only a path part that is exactly `..`.
- [ ] **The first-time setup can't be finished without XXMI, and doesn't say so** (seen). Someone who installs Zenith before XXMI gets "We didn't find ZZMI in the usual places. Choose its folder." with Continue greyed out. Nothing says that ZZMI comes with the XXMI Launcher or where to get that. After installing it, Back and forward still finds nothing, since the search runs once per start: only a restart or picking the folder by hand works. Say what is missing, link to the XXMI Launcher, and add Search again, like the launching step's `NoProtonCard` (`screens/first_run/find_zzmi_step.dart`, `first_run_flow.dart`).
- [ ] **A Browse install fails when another mod already has that folder name** (test and read). It says only that the mod may already be in the library, deletes the archive, and does the same on every try. Give the new folder a free name (`_distinctName` in `screens/dialogs/install_archive_flow.dart`) unless that folder is this same file, or at least name the mod that is in the way. Skipping a taken name is documented in `docs/importing-mods.md` and `docs/marketplace.md`, so those change too.

## Before v3: smaller bugs

- [ ] **A notification's shadow is cut off square** (seen, clearest in the light theme). `screens/components/notification_overlay.dart`.
- [ ] **In Ukrainian, Chinese mod names show as boxes** (seen on Linux; in English they are fine). Probably the choice of a fallback font by language.
- [ ] **In Ukrainian, two titles break in the middle of a word** (seen): "Налаштування" on the Settings page and "Подробиці" in the details panel.
- [ ] **On Windows the window can be larger than the screen** (read; nothing here is tried on Windows). It always opens at 1400×900, so on a 1080p laptop at 125% or 150% the title bar is partly above the top edge. Limit the size to the screen, or maximise when it doesn't fit (`core/app_window.dart`). KDE maximises it by itself.
- [ ] **The picture counter ("1 / 9") on a mod's page can't be read on a light picture** (seen).
- [ ] **The text on a greyed-out purple button is almost unreadable** (seen, worst in the dark theme), though "Pick a file" is an instruction.
- [ ] **The Updates page says "No newer files since the last check" when only one mod was checked** (read), while its header says "Not checked since Zenith started". The Updates chips go to 0 the same way. `screens/updates/updates_page.dart` and `screens/components/mods_toolbar.dart` should look at whether the whole library was checked.
- [ ] **Browse names some characters differently from the Library** (seen): "Luciana de Montefio" and "Yuzuha Ukinami" in Browse, "Lucy" and "Ukinami Yuzuha" in the Library.

## Before v3: English texts

Keys are in `app/assets/l10n/en.json`. Each change needs its Ukrainian text too.

- [ ] **"Other" in the setup is a group that doesn't exist**; the Library calls it "Unassigned". `first_run.bring_in.unknown_sub` and `first_run.bring_in.other`.
- [ ] **The patch message points to "backups"**, which the app doesn't have. It should say the mod's History. `mods.snackbar.patch_applied_body`, `patch_applied_many_single` and `_plural`.
- [ ] **"Mods folder" is used for the library**, but it is the name of ZZMI's folder. Say "Mod library". `marketplace.install_missing_path_title`, `mods.import_failed.library_title`, `no_space_title` and `copy_body`, `mods.update_apply.mod_missing`, `storage.reclaim.skipped_library_images` and `skipped_library_versions`.
- [ ] **The setup promises update checks that are off by default.** `first_run.welcome.updates` → "One press checks every mod's GameBanana page for a newer file. Settings can do it at every start." The README says something similar under "Updates that can't ruin your day".
- [ ] **"Automatic tagging" gives mods a character, not tags**, and v3 has real tags too. `settings.auto_tag`: `title` → "Sort mods by name", `run_action` → "Detect characters for all mods", and the same for `summary`, `no_mods_title` and `error_title`. `mods.dialog.saving_tag` → "Moving…". `CHANGELOG.md` and `docs/migrations.md` use the old name.
- [ ] **`settings.auto_tag.no_mods_body` is often untrue**: it says every mod has a character, also when some don't and their names just say nothing. → "No mod without a character has a name that says who it's for."
- [ ] **The Proton setting describes something else than its list**, which also holds Wine and builds from Heroic, Lutris and Bottles. `settings.launch.runner` → "Wine or Proton"; `runner_hint` and `runner_hint_umu` to match.
- [ ] **"Local" is not an option anywhere.** `library.updates.origin_footer` tells the user to mark a mod as Local, but the choice reads "Not from GameBanana, or it's my own" (`mods.resolve.not_gamebanana`). → "Local: not from GameBanana, or my own"
- [ ] **"no variant text" means nothing to a user.** `library.history.no_variant` and `marketplace.file_no_variant`. → "no description"
- [ ] **Small wrong claims:** `settings.mods.update_check_hint` → "Only mods linked to a GameBanana page can be checked."; `settings.mods.update_check_press` → "Only when I press Check for updates"; `marketplace.mature_blurred` → "Blurred by your settings", since blur is the default.
- [ ] **One name for each thing:**
  - Snapshot, saved version, saved copy → Snapshot, the most used.
  - Enable and Disable (`library.all.enable`, `disable`) → Turn on, Turn off.
  - "One active mod per character" (`settings.mods.one_at_a_time`) → One at a time.
  - "Needs attention" (`library.grid.needs_attention`) → Can't be checked, as in All mods.
  - Remove patch and Take out → pick one.
  - Hotkey (`downloads.update.hotkeys_*`) → Key.
  - "the manager" (`storage.hero_label`, `storage.only_counts`) → Zenith.
  - "Check for update" (`library.page.check_update`) → Check for updates.
  - "Resolve…" (`mods.bulk_resolve.untracked_resolve`) → Update tracking…
  - "under a minute" and "about a minute" in the setup → pick one.
- [ ] **Sentences that read wrong:**
  - `mods.resolve.dated_since_title` → "You've had it since {date}"
  - `addons.adopt.one` and `several` → "Move it here, and Zenith sets it up and keeps it apart from what clashes."
  - `mods.update.version_unknown_hint` → "Say which file you have, and Zenith can tell whether a newer one is out."
  - "byte-identical", in five texts → "exactly the same".
- [ ] **Text that is always English:** the time left ("1h 5m", `utils/byte_format.dart`) and the mouse buttons in a mod's keys (`services/key_combo.dart`).

## Before v3: Ukrainian texts

Keys are in `app/assets/l10n/uk.json`. A native speaker should look at these, above all the first.

- [ ] **"Uploaded" is translated with "завантажено", which also means "downloaded"** in many texts. "Опубліковано" is already used elsewhere. Among them `library.updates.uploaded`, `library.details.uploaded` and `uploaded_on`, `mods.update.uploaded`, `library.page.file_uploaded`, `marketplace.file_uploaded`, `mods.edit.tracking_plain` and `tracking_file`, `mods.resolve.step2_note`, `mods.assume_current.by_then` and `after`, `mods.update.guess_caveat`.
- [ ] **`mods.reinstall.step1` says the snapshot is already made**, before anything is pressed. → "Тека в нинішньому вигляді зберігається як знімок."
- [ ] **`mods.update.compare_link` says "compare snapshots"** where it means screenshots. → "порівняти скриншоти"
- [ ] **"The mod it patches" says "the mod it repairs"** in `mods.update_apply.writing_base_title`, `mods.update_apply.base_window_closed_title`, `downloads.base_installed` and `downloads.question.patch`. → "патчить"
- [ ] **One word for each thing:** "Редагувати відомості" for Edit info, "обрані" for favorites, "тека" and not "папка", "Різне" for Misc also in Browse (`marketplace.type_misc`), "застосунок" and not "додаток".
- [ ] **Grammar:** "на півдорозі" in `first_run.bring_in.moving_note`; "мода" and not "моду" as the genitive, in `mods.snackbar.open_folder_failed_title`, `mods.import.name_aria`, `mods.import.update_note`, `mods.delete.body` and `storage.item.orphan`; "файлу" in `mods.patch_install.destination_match_single`; "не показала" in `library.all.couldnt_check_tooltip`; "уже в Завантаженнях" in `downloads.update.not_added_in_run_single`.

## Before v3: to decide

Matters of taste, not bugs.

- [ ] **The Updates bar is only half full when all 30 mods are checked**, because it always has 60 pills. It reads as half done.
- [ ] **Going back differs:** Browse goes back with Esc, Alt+Left and the mouse's back button; a mod's page in the Library doesn't.
- [ ] **All mods has no on/off switch in a row.**

## Later

- [ ] **March 2027: look again at the window icon on Wayland.** Zenith catches a window handle that GTK 3 keeps to itself, to send its own icon. GTK 3.24.53 is expected in March 2027 and hands that handle out (`gdk_wayland_window_get_xdg_toplevel`). Check that it is released, that Zenith then uses it, and that the icon still shows. The workaround can go once the distributions we support have that version. Also check whether Flutter has moved to GTK 4, which sends the icon by itself: then all of our own code for it can go.

## Ideas

- [ ] **Let the first-time setup install the desktop entry.** On Linux, the setup could offer to add Zenith to the application menu, which now takes `packaging/install-desktop-entry.sh --menu` in a terminal. It would also give the window its icon on Wayland desktops that go by the entry, such as GNOME. To decide: on or off by default, how to remove it again (Settings?), and what happens when the user moves Zenith's folder, since the entry names it.
