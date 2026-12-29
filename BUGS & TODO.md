# TODO

Work that is still to be done. Design rules and decisions live in [`docs/`](docs/README.md), never here: when an item is done, the line is removed, and anything worth keeping about it goes into the doc that owns its area.

## Before v3: to decide

Matters of taste, not bugs.

- [ ] **The Updates bar is only half full when all 30 mods are checked**, because it always has 60 pills. It reads as half done.
- [ ] **Going back differs:** Browse goes back with Esc, Alt+Left and the mouse's back button; a mod's page in the Library doesn't.
- [ ] **All mods has no on/off switch in a row.**

## Later

- [ ] **March 2027: look again at the window icon on Wayland.** Zenith catches a window handle that GTK 3 keeps to itself, to send its own icon. GTK 3.24.53 is expected in March 2027 and hands that handle out (`gdk_wayland_window_get_xdg_toplevel`). Check that it is released, that Zenith then uses it, and that the icon still shows. The workaround can go once the distributions we support have that version. Also check whether Flutter has moved to GTK 4, which sends the icon by itself: then all of our own code for it can go.

## Ideas

- [ ] **Let the first-time setup install the desktop entry.** On Linux, the setup could offer to add Zenith to the application menu, which now takes `packaging/install-desktop-entry.sh --menu` in a terminal. It would also give the window its icon on Wayland desktops that go by the entry, such as GNOME. To decide: on or off by default, how to remove it again (Settings?), and what happens when the user moves Zenith's folder, since the entry names it.
