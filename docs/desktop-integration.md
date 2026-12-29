# Desktop integration

How the app looks to the desktop it runs on: its application id, its icon, and the title bar it draws itself.

| To read about | Go to |
|---|---|
| The id that has to be the same everywhere | [§1](#1-one-id-in-several-places) |
| Where the icon comes from on X11 and Wayland | [§2](#2-where-the-icon-comes-from) |
| Portable and development builds | [§3](#3-the-two-ways-to-run-it) |
| The title bar, resizing, and what never to change | [§4](#4-the-app-draws-its-own-title-bar) |

---

## 1. One id in several places

**`io.github.ralkeyofficial.Zenith` must be the same in all of these. Otherwise a desktop that goes by the desktop entry shows no icon and no name in the taskbar**, and nothing in the app can notice or repair that:

| Where | As |
|---|---|
| `app/linux/CMakeLists.txt` | `APPLICATION_ID` |
| `app/linux/packaging/<id>.desktop` | The file's name, and `Icon=` and `StartupWMClass=` in it |
| The installed icon, `icons/hicolor/256x256/apps/<id>.png` | The file's name |

`linux/packaging/install-desktop-entry.sh` names it too. `test/desktop_entry_test.dart` checks them all.

**The runner puts the id on the window** (`g_set_prgname` in `linux/runner/my_application.cc`), on Wayland as well as on X11.

## 2. Where the icon comes from

**The window brings its own icon, on X11 and on every Wayland desktop that supports it. The rest of Wayland needs the installed desktop entry.**

| Desktop | Where its icon comes from |
|---|---|
| X11 | The window |
| Wayland with `xdg-toplevel-icon-v1`: KDE, labwc, Cinnamon | The window |
| Wayland without it: GNOME, Hyprland, Sway, niri, COSMIC | `<id>.desktop`, found by the window's id. Without that file there is no icon and no name |

The Wayland rows come from the [list of compositors](https://wayland.app/protocols/xdg-toplevel-icon-v1). Only KDE has been tried.

`set_window_icon()` in `linux/runner/my_application.cc` reads `assets/icon.png` next to the program. It is found through `/proc/self/exe`, since a relative path would work only when the app is started from its own folder, as `flutter run` does. On X11 the installed icon goes first, since it has the right size.

### The icon on Wayland

**GTK 3 doesn't speak `xdg-toplevel-icon-v1`, so `linux/runner/wayland_icon.cc` does.** It sends the icon in four sizes each time the window is shown, since hiding a window makes the desktop forget its icon.

- **The protocol needs the window's `xdg_toplevel`, which GTK 3.24.52 and older keep to themselves.** The runner has its own `wl_proxy_add_listener`, which stands in front of libwayland's. GTK calls it for each new window, and the runner remembers the `xdg_toplevel` it is given.
- **GTK calls the runner's version because the program exports it.** Linkers do that by themselves while GTK's libraries are linked in, and an option in `linux/runner/CMakeLists.txt` makes sure of it.
- **When GTK has `gdk_wayland_window_get_xdg_toplevel()`, that is used instead.** It is in GTK's code for 3.24.53.
- **When something is missing, nothing is sent**, and the desktop looks for the desktop entry.
- **The protocol file `xdg-toplevel-icon-v1.xml` is a copy in the runner's folder**, since the `wayland-protocols` package of some distributions is too old to have it. The build makes code from it with `wayland-scanner`.

Rejected:

- **Running through X11 on Wayland**: the window can be blurry on a scaled screen.
- **GTK 4, which speaks the protocol**: Flutter uses GTK 3.

## 3. The two ways to run it

| | Desktop entry | Icon on Wayland |
|---|---|---|
| The portable archive | Only after `packaging/install-desktop-entry.sh` | At once where the desktop supports it, elsewhere after the script |
| `flutter run` | None | Where the desktop supports it |

**The archive has a script because the entry has to name the folder it was unpacked to.** The script fills in `Exec=`, writes in the user's own folders, and `--uninstall` undoes it.

- **Every build has it in its `packaging` folder**, put there by `linux/CMakeLists.txt`.
- **It keeps the app out of the application menu** (`NoDisplay=true`). The desktop still finds the entry by its id, and that is all the icon needs. With `--menu` the app is in the menu as well.
- **After a change to `assets/icon.png`, run it again.** The installed icon is a copy. KDE shows the new one only after logging in again.
- **`flutter run` installs nothing**, since a development build doesn't belong in the user's menu.

## 4. The app draws its own title bar

**`ZenithTitleBar` is the window's only title bar.** It has the name, the search field that opens the command palette ([`command-palette.md`](command-palette.md)), and the window's buttons. It is above every page (`AppFrame`, in `MaterialApp.builder`), since the first run and the loading screen need it too. Those have no search field.

- **Dragging it moves the window, a double-click maximises, and a right-click opens the desktop's window menu**, everywhere but on the search field and the buttons.
- **The search field is next to the drag areas and never inside one.** Those wait about 300 ms for a double-click, and the palette would open late.
- **The bar is above the navigator, so it has no overlay from it.** `AppFrame` has its own, or a tooltip in the bar would fail.
- **A development build has a DEV badge**, which isn't on the board, so it can't be taken for the real app ([`dev-sandbox.md`](dev-sandbox.md)).

### Never undecorate the window on Linux

**Never call `gtk_window_set_decorated(window, FALSE)`, and never remove the runner's hidden `GtkHeaderBar`.** Either one gives a second title bar on KDE under Wayland, or a window that can't be resized.

GTK draws the edge that one resizes by, and only for a window that is *decorated*. On X11 no bar is added. Measured on KDE/KWin 6 with Wayland and GTK 3.24:

| GTK setup | Bar added by the desktop | Can be resized |
|---|---|---|
| `set_decorated(FALSE)` | **28 px** | Yes, by that bar's frame |
| An empty title bar, then `set_decorated(FALSE)` | None | **No** |
| **A hidden header bar, still decorated: what the app does** | None | Yes, by GTK's edge |

- **The runner sets a header bar and hides it.** GTK then keeps drawing the shadow and the edge, and tells KWin that it does so. Flutter fills all that is visible.
- **`TitleBarStyle.hidden` is never set on Linux** (`PlatformService.runnerHidesTitleBar`). There, `window_manager` also limits the mouse to what is inside the window, so GTK's edge around it no longer resizes. The runner has already hidden the bar.
- **GNOME never adds a bar.** There, `set_decorated(FALSE)` gives a bare window without a shadow or an edge.

`test/desktop_entry_test.dart` checks both halves.

### On Windows

**`AppWindow.open` sets `TitleBarStyle.hidden`, which hides Windows' title bar and keeps its edge on every side.** At the top that edge lies over the app's own bar and its buttons, about 8 px high, so a press on the top pixels of Close resizes the window. A maximised window has no edge, and Close works up to the corner. This comes from reading the source of `window_manager`.

**The window opens no larger than the screen's work area**, the screen without the taskbar (`sizeWithin`). A 1080p screen at 125% has room for 1536×816, less than the 1400×900 the app asks for, and a centred window that is too high has its title bar above the top of the screen.

- **Only Windows does this** (`PlatformService.opensOnPrimaryScreen`), since the runner always makes the window on the primary screen there. On Wayland the desktop picks the screen and tells the app afterwards, so the app could size the window for the wrong one.
- **A work area that can't be read, or is smaller than the smallest size the window can have, is ignored.** The window then opens at 1400×900.
- **`workArea`, `setSize` and the app's own sizes are all in logical pixels**, so nothing is converted. This comes from reading the source of `nativeapi`, the package under `window_manager`.

The bar also has a strip of 4 px along the top that resizes (`startResizing`). It is for Linux, next to GTK's edge, and stops before the buttons.

### One class owns the window

**`AppWindow` (`core/app_window.dart`) is the only code that calls `window_manager` and `nativeapi`.** It sizes and shows the window, and tells the rest of the app when the focus comes back, when the window is maximised and when it is asked to close. In a widget test it does nothing, and `test/support/fake_app_window.dart` records what is called on it.

- **A close is refused and handed to `CloseWaitsForWrites`**, which waits for the writes in flight and then ends the app itself.
- **The window menu opens on the press of the right button, not on its release.** Wayland opens it only while a button is down.

### Skia draws the app on Linux

**The runner turns Flutter's Impeller renderer off, because of a bug in Flutter 3.50** ([flutter#196865](https://github.com/flutter/flutter/issues/196865)). Impeller cuts off any gradient longer than 256 px there, with a hard edge, so the first-run screen's glow and the fades on the Updates and author pages come out wrong. It does so on every driver tried: AMD's OpenGL, OpenGL over Vulkan, and software.

[The fix](https://github.com/flutter/flutter/pull/196997) is in Flutter 3.52. **Remove the line from the runner once the app builds with 3.52 or later.**

### What differs from a normal title bar

**Measured on KDE/KWin 6 with Wayland: the window follows the cursor a little late while resizing**, since GTK draws the frame along with the content. That is accepted. A debug build is much worse, so judge it on a profile build.

**Not yet measured:**

- The order and side of the buttons are the app's own, whatever the desktop is set to.
- KDE shows GTK's shadow and not its own, and its setting for the size of the edge does nothing.
- The top corners are square.
- X11 without a compositor shows a thin frame inside the window, and no shadow.
- On Windows 11, pointing at maximise doesn't open the snap layouts. `window_manager` has `MaximizeButtonArea` for it, which the app doesn't use. Win+Z does open them.
- Windows 10 shows a light line of 1 px at the top.

**Nothing here has run on Windows yet.**
