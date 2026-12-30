// Optional Linux idle inhibitor. No GUI, new session bus, or service activation.
// Tie the D-Bus cookie to this connection and the caller's lease pipe.
#include <gio/gio.h>
#include <glib-unix.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#define SCREENSAVER "org.freedesktop.ScreenSaver"
#define OBJECT "/org/freedesktop/ScreenSaver"
#define BUS "org.freedesktop.DBus"
#define BUS_PATH "/org/freedesktop/DBus"
static GMainLoop *loop;
static int failed;
static gboolean eof(gint fd, GIOCondition events, gpointer data) {
    (void)fd; (void)events; (void)data;
    g_main_loop_quit(loop);
    return G_SOURCE_REMOVE;
}
static void provider_gone(GDBusConnection *bus, const gchar *name, gpointer data) {
    (void)bus; (void)name; (void)data;
    failed = 1;
    g_main_loop_quit(loop);
}
static GVariant *call(GDBusConnection *bus, const char *service, const char *path,
                      const char *iface, const char *method, GVariant *args,
                      const char *result) {
    return g_dbus_connection_call_sync(bus, service, path, iface, method, args,
        G_VARIANT_TYPE(result), G_DBUS_CALL_FLAGS_NO_AUTO_START, 700, NULL, NULL);
}
static int compatible(GDBusConnection *bus, const char *owner) {
    GVariant *reply = call(bus, owner, OBJECT, "org.freedesktop.DBus.Introspectable",
                           "Introspect", NULL, "(s)");
    if (!reply) return 0;
    const char *xml;
    g_variant_get(reply, "(&s)", &xml);
    GDBusNodeInfo *info = g_dbus_node_info_new_for_xml(xml, NULL);
    g_variant_unref(reply);
    if (!info) return 0;
    GDBusInterfaceInfo *iface = g_dbus_node_info_lookup_interface(info, SCREENSAVER);
    int valid = iface && g_dbus_interface_info_lookup_method(iface, "Inhibit") &&
                         g_dbus_interface_info_lookup_method(iface, "UnInhibit");
    g_dbus_node_info_unref(info);
    return valid;
}
int main(int argc, char **argv) {
    if (argc != 2 || (strcmp(argv[1], "--probe") && strcmp(argv[1], "--hold"))) return 2;
    const char *address = g_getenv("DBUS_SESSION_BUS_ADDRESS");
    if (!address || !g_str_has_prefix(address, "unix:") || strchr(address, ';')) return 1;
    GDBusConnection *bus = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, NULL);
    if (!bus) return 1;
    GVariant *reply = call(bus, BUS, BUS_PATH, BUS, "GetNameOwner",
                           g_variant_new("(s)", SCREENSAVER), "(s)");
    if (!reply) return 1;
    const char *owner;
    g_variant_get(reply, "(&s)", &owner);
    if (!g_dbus_is_unique_name(owner)) return 1;
    if (!strcmp(argv[1], "--probe")) return !compatible(bus, owner);
    // Address the exact service, never a replacement that reused its name.
    loop = g_main_loop_new(NULL, FALSE);
    guint watch = g_bus_watch_name_on_connection(bus, owner, G_BUS_NAME_WATCHER_FLAGS_NONE,
                                                NULL, provider_gone, NULL, NULL);
    GVariant *held = call(bus, owner, OBJECT, SCREENSAVER, "Inhibit",
        g_variant_new("(ss)", "Dotfiles", "Display session"), "(u)");
    if (!held) return 1;
    guint32 cookie;
    g_variant_get(held, "(u)", &cookie);
    g_variant_unref(held);
    if (!g_unix_fd_add(STDIN_FILENO, G_IO_IN | G_IO_HUP | G_IO_ERR | G_IO_NVAL, eof, NULL)) return 1;
    if (puts("held") == EOF || fflush(stdout)) return 1;
    g_main_loop_run(loop);
    if (!failed) {
        GVariant *released = call(bus, owner, OBJECT, SCREENSAVER, "UnInhibit",
                                  g_variant_new("(u)", cookie), "()");
        if (released) g_variant_unref(released); else failed = 1;
    }
    g_bus_unwatch_name(watch);
    g_main_loop_unref(loop);
    g_variant_unref(reply);
    g_object_unref(bus);
    return failed;
}
