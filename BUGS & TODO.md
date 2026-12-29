# TODO

Work that is still to be done. Design rules and decisions live in [`docs/`](docs/README.md), never here: when an item is done, the line is removed, and anything worth keeping about it goes into the doc that owns its area.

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
