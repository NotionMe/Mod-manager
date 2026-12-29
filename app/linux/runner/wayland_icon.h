#ifndef RUNNER_WAYLAND_ICON_H_
#define RUNNER_WAYLAND_ICON_H_

#include <gtk/gtk.h>

// Puts `icon`, a square picture, on `window` every time it is shown on Wayland. Does nothing on X11, and on a desktop without `xdg-toplevel-icon-v1`.
void wayland_icon_attach(GtkWindow *window, GdkPixbuf *icon);

#endif  // RUNNER_WAYLAND_ICON_H_
