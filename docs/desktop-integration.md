# Desktop integration

How the app looks to the desktop it runs on: its application id, its icon, and the title bar it draws itself.

| To read about | Go to |
|---|---|
| The id that has to be the same everywhere | [§1](#1-one-id-in-several-places) |
| Where the icon comes from on X11 and Wayland | [§2](#2-where-the-icon-comes-from) |
| Installed, portable and development builds | [§3](#3-the-three-ways-to-run-it) |
| The title bar, resizing, and what never to change | [§4](#4-the-app-draws-its-own-title-bar) |

---

## 1. One id in several places

**`io.github.notionme.ZzzModManager` must be the same in all of these. Otherwise the window loses its icon and its name in the taskbar**, and nothing in the app can notice or repair that:

| Where | As |
|---|---|
| `mod_manager_flutter/linux/CMakeLists.txt` | `APPLICATION_ID` |
| `mod_manager_flutter/linux/packaging/<id>.desktop` | The file's name, and `Icon=` and `StartupWMClass=` in it |
| The installed icon, `icons/hicolor/256x256/apps/<id>.png` | The file's name |

`linux/packaging/install-desktop-entry.sh`, `PKGBUILD` and the Linux build workflow name it too. `test/desktop_entry_test.dart` checks them all.

**The runner puts the id on the window** (`g_set_prgname` in `linux/runner/my_application.cc`), on Wayland as well as on X11.

## 2. Where the icon comes from

**On X11 the window carries its icon. On Wayland it doesn't**: the desktop takes the window's id, looks for `<id>.desktop`, and uses the `Icon=` in there. So on Wayland, a build without an installed desktop entry has no icon and no name, whatever the app does.

`set_window_icon()` tries two things:

1. **The icon theme, by the id.** That is for an installed build, and gives the right size.
2. **The file next to the program**, for a portable build. That helps only on X11. It is found through `/proc/self/exe`, since a relative path would work only when the app is started from its own folder, as `flutter run` does.

## 3. The three ways to run it

| | Desktop entry and icon | Icon on Wayland |
|---|---|---|
| The AUR package | Installed by the package | Yes |
| The portable archive | Installed by `packaging/install-desktop-entry.sh`, which the user runs once | After that |
| `flutter run` | None | No, unless one of the above is installed |

**The archive needs a script because the entry has to name the folder it was unpacked to.** The script fills in `Exec=`, writes in the user's own folders, and `--uninstall` undoes it.

- **It keeps the app out of the application menu** (`NoDisplay=true`). The desktop still finds the entry by its id, and that is all the icon needs. With `--menu` the app is in the menu as well.
- **After a change to `assets/icon.png`, run it again.** The installed icon is a copy, and goes before the app's own file, also under `flutter run`. KDE shows the new one only after logging in again.
- **`flutter run` installs nothing**, since a development build doesn't belong in the user's menu.

**Rejected for now: `xdg-toplevel-icon-v1`**, with which a window on Wayland can bring its own icon as plain pixels, without any installed file. KWin 6 has it, but GTK 3 doesn't, and that is what Flutter uses. GTK 3 only gets maintenance, so that won't change. We would have to speak the protocol ourselves in `linux/runner/`: code made with `wayland-scanner`, `wayland-protocols` as a new package to build with, the window's surface from `gdk_wayland_window_get_wl_surface()`, and the icon in `wl_shm` buffers. It would save portable users the script. The desktop entry would still be needed for desktops without it.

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

The bar also has a strip of 4 px along the top that resizes (`startResizing`). It is for Linux, next to GTK's edge, and stops before the buttons.

### One class owns the window

**`AppWindow` (`core/app_window.dart`) is the only code that calls `window_manager`.** It sizes and shows the window, and tells the rest of the app when the focus comes back, when the window is maximised and when it is asked to close. In a widget test it does nothing, and `test/support/fake_app_window.dart` records what is called on it.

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
