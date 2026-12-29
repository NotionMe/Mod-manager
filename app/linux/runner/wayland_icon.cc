// Speaks `xdg-toplevel-icon-v1`, which GTK 3 doesn't. See docs/desktop-integration.md §2.
#include "wayland_icon.h"

#include <dlfcn.h>
#include <gdk/gdkwayland.h>
#include <sys/mman.h>
#include <unistd.h>
#include <wayland-client.h>

#include "xdg-toplevel-icon-v1-client-protocol.h"

// The generated protocol code points at this interface, but only its name is used.
extern "C" {
extern const struct wl_interface xdg_toplevel_interface __attribute__((visibility("hidden")));
const struct wl_interface xdg_toplevel_interface = {"xdg_toplevel", 1, 0, nullptr, 0, nullptr};
}

// The handle of the window GTK showed last. Taken once, so it is never used after GTK destroys it.
static xdg_toplevel *latest_toplevel = nullptr;

// Stands in front of libwayland's own function, to see the `xdg_toplevel` that GTK 3 keeps to itself. The linker option in CMakeLists.txt makes GTK call this one.
extern "C" __attribute__((visibility("default"))) int wl_proxy_add_listener(
    struct wl_proxy *proxy, void (**implementation)(void), void *data)
{
  using AddListener = int (*)(struct wl_proxy *, void (**)(void), void *);
  static const AddListener real =
      reinterpret_cast<AddListener>(dlsym(RTLD_NEXT, "wl_proxy_add_listener"));
  if (g_strcmp0(wl_proxy_get_class(proxy), "xdg_toplevel") == 0)
    latest_toplevel = reinterpret_cast<xdg_toplevel *>(proxy);
  return real(proxy, implementation, data);
}

static xdg_toplevel *take_toplevel(GdkWindow *window)
{
  xdg_toplevel *toplevel = latest_toplevel;
  latest_toplevel = nullptr;

  // GTK 3.24.53 and later hand it out themselves.
  using GetToplevel = xdg_toplevel *(*)(GdkWindow *);
  static const GetToplevel get_toplevel = reinterpret_cast<GetToplevel>(
      dlsym(RTLD_DEFAULT, "gdk_wayland_window_get_xdg_toplevel"));
  return get_toplevel != nullptr ? get_toplevel(window) : toplevel;
}

struct Globals
{
  xdg_toplevel_icon_manager_v1 *manager;
  wl_shm *shm;
};

static void on_global(void *data, wl_registry *registry, uint32_t name,
                      const char *interface, uint32_t version)
{
  Globals *globals = static_cast<Globals *>(data);
  if (g_strcmp0(interface, xdg_toplevel_icon_manager_v1_interface.name) == 0)
    globals->manager = static_cast<xdg_toplevel_icon_manager_v1 *>(
        wl_registry_bind(registry, name, &xdg_toplevel_icon_manager_v1_interface, 1));
  else if (g_strcmp0(interface, wl_shm_interface.name) == 0)
    globals->shm = static_cast<wl_shm *>(
        wl_registry_bind(registry, name, &wl_shm_interface, 1));
}

static void on_global_remove(void *data, wl_registry *registry, uint32_t name) {}

static const wl_registry_listener registry_listener = {on_global, on_global_remove};

// `icon` at `size` pixels in memory shared with the desktop, or null.
static wl_buffer *create_buffer(wl_shm *shm, GdkPixbuf *icon, int size)
{
  const int stride = size * 4;
  const int length = stride * size;
  const int fd = memfd_create("zenith-icon", MFD_CLOEXEC);
  if (fd < 0)
    return nullptr;

  wl_buffer *buffer = nullptr;
  void *pixels = MAP_FAILED;
  if (ftruncate(fd, length) == 0)
    pixels = mmap(nullptr, length, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  if (pixels != MAP_FAILED)
  {
    g_autoptr(GdkPixbuf) scaled =
        gdk_pixbuf_scale_simple(icon, size, size, GDK_INTERP_HYPER);
    cairo_surface_t *surface = cairo_image_surface_create_for_data(
        static_cast<guchar *>(pixels), CAIRO_FORMAT_ARGB32, size, size, stride);
    cairo_t *cr = cairo_create(surface);
    gdk_cairo_set_source_pixbuf(cr, scaled, 0, 0);
    cairo_paint(cr);
    cairo_destroy(cr);
    cairo_surface_destroy(surface);
    munmap(pixels, length);

    wl_shm_pool *pool = wl_shm_create_pool(shm, fd, length);
    buffer = wl_shm_pool_create_buffer(pool, 0, size, size, stride, WL_SHM_FORMAT_ARGB8888);
    wl_shm_pool_destroy(pool);
  }
  close(fd);
  return buffer;
}

static void send_icon(const Globals &globals, xdg_toplevel *toplevel, GdkPixbuf *pixbuf)
{
  static const int sizes[] = {32, 64, 128, 256};
  wl_buffer *buffers[G_N_ELEMENTS(sizes)] = {};

  xdg_toplevel_icon_v1 *icon = xdg_toplevel_icon_manager_v1_create_icon(globals.manager);
  for (size_t i = 0; i < G_N_ELEMENTS(sizes); i++)
  {
    buffers[i] = create_buffer(globals.shm, pixbuf, sizes[i]);
    if (buffers[i] != nullptr)
      xdg_toplevel_icon_v1_add_buffer(icon, buffers[i], 1);
  }
  // Shows from the window's next frame, which GTK is about to draw.
  xdg_toplevel_icon_manager_v1_set_icon(globals.manager, toplevel, icon);

  // The protocol wants the buffers to outlive the icon.
  xdg_toplevel_icon_v1_destroy(icon);
  for (wl_buffer *buffer : buffers)
  {
    if (buffer != nullptr)
      wl_buffer_destroy(buffer);
  }
}

static void on_map(GtkWidget *widget, gpointer user_data)
{
  GdkWindow *window = gtk_widget_get_window(widget);
  if (!GDK_IS_WAYLAND_WINDOW(window))
    return;
  xdg_toplevel *toplevel = take_toplevel(window);
  if (toplevel == nullptr)
    return;

  // A queue of its own, so waiting for the answer handles none of GTK's events.
  wl_display *display =
      gdk_wayland_display_get_wl_display(gdk_window_get_display(window));
  wl_event_queue *queue = wl_display_create_queue(display);
  wl_display *wrapper = static_cast<wl_display *>(wl_proxy_create_wrapper(display));
  wl_proxy_set_queue(reinterpret_cast<wl_proxy *>(wrapper), queue);
  wl_registry *registry = wl_display_get_registry(wrapper);
  wl_proxy_wrapper_destroy(wrapper);

  Globals globals = {};
  wl_registry_add_listener(registry, &registry_listener, &globals);
  wl_display_roundtrip_queue(display, queue);

  if (globals.manager != nullptr && globals.shm != nullptr)
    send_icon(globals, toplevel, GDK_PIXBUF(user_data));

  if (globals.manager != nullptr)
    xdg_toplevel_icon_manager_v1_destroy(globals.manager);
  if (globals.shm != nullptr)
    wl_shm_destroy(globals.shm);
  wl_registry_destroy(registry);
  wl_event_queue_destroy(queue);
}

void wayland_icon_attach(GtkWindow *window, GdkPixbuf *icon)
{
  // On every map: hiding a window destroys its `xdg_toplevel`, and the icon with it.
  g_signal_connect_data(window, "map", G_CALLBACK(on_map), g_object_ref(icon),
                        [](gpointer data, GClosure *) { g_object_unref(data); },
                        G_CONNECT_AFTER);
}
