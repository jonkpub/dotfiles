// Foreground only. Blood checks scope and policy for the entire batch.
#include <gio/gio.h>
#include <glib-unix.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <string.h>
#include <unistd.h>

extern char **environ;
#define NAME "org.freedesktop.FileManager1"
#define OBJECT "/org/freedesktop/FileManager1"
#define BUS "org.freedesktop.DBus"
#define LIMIT 16
#define METHOD(name) "<method name='" name "'><arg type='as' direction='in'/>" \
                     "<arg type='s' direction='in'/></method>"
static const char xml[] = "<node><interface name='" NAME "'>"
    METHOD("ShowItems") METHOD("ShowFolders") "</interface></node>";

static GDBusMethodInvocation *pending;
static guint deadline;
static GPid request_pid;
static gboolean timed_out, stopping;
static GMainLoop *loop;

static char *local_path(const char *uri) {
    if (strlen(uri) > 12320 || g_ascii_strncasecmp(uri, "file:/", 6) ||
        strpbrk(uri, "?#")) return NULL;
    g_autofree char *host = NULL;
    g_autofree char *path = g_filename_from_uri(uri, &host, NULL);
    if ((host && *host && g_ascii_strcasecmp(host, "localhost")) ||
        !path || path[0] != '/' || path[1] == '/' || strlen(path) >= 4096 ||
        !g_utf8_validate(path, -1, NULL)) return NULL;
    for (const char *p = path; *p; p++)
        if (g_ascii_iscntrl(*p)) return NULL;
    return g_steal_pointer(&path);
}

// Spawn each request in a fresh process group. A timeout must cancel the
// launcher discovery loop too. Let the CLI withdraw its private receipt before
// reporting failure; a stuck cleanup is still bounded.
static gboolean force_stop(gpointer data) {
    (void)data;
    deadline = 0;
    if (request_pid > 1) kill(-request_pid, SIGKILL);
    return G_SOURCE_REMOVE;
}

static gboolean expire(gpointer data) {
    (void)data;
    timed_out = TRUE;
    if (request_pid > 1) kill(-request_pid, SIGTERM);
    deadline = g_timeout_add(2250, force_stop, NULL);
    return G_SOURCE_REMOVE;
}

static gboolean shutdown_request(gpointer data) {
    (void)data;
    stopping = TRUE;
    if (!request_pid) g_main_loop_quit(loop);
    else if (!timed_out) {
        g_source_remove(deadline);
        expire(NULL);
    }
    return G_SOURCE_REMOVE;
}

static void finished(GPid pid, gint status, gpointer data) {
    (void)data;
    if (deadline) g_source_remove(deadline);
    if (timed_out && pid > 1) kill(-pid, SIGKILL);
    g_spawn_close_pid(pid);
    request_pid = 0;
    if (timed_out)
        g_dbus_method_invocation_return_error_literal(pending, G_DBUS_ERROR,
            G_DBUS_ERROR_TIMEOUT, "Reveal timed out");
    else if (status == 0)
        g_dbus_method_invocation_return_value(pending, NULL);
    else
        g_dbus_method_invocation_return_error_literal(pending, G_DBUS_ERROR,
            G_DBUS_ERROR_ACCESS_DENIED, "Reveal unavailable or denied");
    pending = NULL;
    if (stopping) g_main_loop_quit(loop);
}

static void reveal(GDBusConnection *bus, const char *sender, const char *object,
                   const char *interface, const char *method, GVariant *params,
                   GDBusMethodInvocation *call, gpointer launcher) {
    (void)bus; (void)sender; (void)object; (void)interface;
    g_autoptr(GVariant) uris = g_variant_get_child_value(params, 0);
    gsize count = g_variant_n_children(uris);
    g_auto(GStrv) args = g_new0(char *, LIMIT + 4);
    args[0] = g_strdup(launcher);
    args[1] = g_strdup("reveal");
    args[2] = g_strdup(!strcmp(method, "ShowItems") ? "--items" : "--folders");
    if (!count || count > LIMIT) goto invalid;
    for (gsize i = 0; i < count; i++) {
        const char *uri;
        g_variant_get_child(uris, i, "&s", &uri);
        if (!(args[i + 3] = local_path(uri))) goto invalid;
    }

    // One child at a time. Direct exec semantics, including on ENOEXEC.
    posix_spawn_file_actions_t actions;
    if (request_pid || stopping || posix_spawn_file_actions_init(&actions)) goto unavailable;
    posix_spawnattr_t attr;
    if (posix_spawnattr_init(&attr)) {
        posix_spawn_file_actions_destroy(&actions);
        goto unavailable;
    }
    pid_t pid;
    int failed = posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP) ||
                 posix_spawnattr_setpgroup(&attr, 0) ||
                 posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDWR, 0) ||
                 posix_spawn_file_actions_adddup2(&actions, 0, 1) ||
                 posix_spawn_file_actions_adddup2(&actions, 0, 2) ||
                 posix_spawn(&pid, launcher, &actions, &attr, args, environ);
    posix_spawnattr_destroy(&attr);
    posix_spawn_file_actions_destroy(&actions);
    if (failed) goto unavailable;
    request_pid = pid;
    timed_out = FALSE;
    pending = call;
    deadline = g_timeout_add(9000, expire, NULL);
    g_child_watch_add(pid, finished, NULL);
    return;

invalid:
    g_dbus_method_invocation_return_error_literal(call, G_DBUS_ERROR,
        G_DBUS_ERROR_INVALID_ARGS, "Expected 1 to 16 local file URIs");
    return;
unavailable:
    g_dbus_method_invocation_return_error_literal(call, G_DBUS_ERROR,
        G_DBUS_ERROR_FAILED, "Reveal unavailable");
}

int main(int argc, char **argv) {
    if (argc != 2 || argv[1][0] != '/' ||
        !g_file_test(argv[1], G_FILE_TEST_IS_REGULAR) || access(argv[1], X_OK)) return 2;
    const char *address = g_getenv("DBUS_SESSION_BUS_ADDRESS");
    if (!address || !g_str_has_prefix(address, "unix:") || strchr(address, ';')) return 1;
    alarm(5); // Bound session bus authentication as well as RequestName.
    g_autoptr(GDBusConnection) bus = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, NULL);
    if (!bus) return 1;
    g_autoptr(GDBusNodeInfo) info = g_dbus_node_info_new_for_xml(xml, NULL);
    static const GDBusInterfaceVTable handlers = { .method_call = reveal };
    if (!info || !g_dbus_connection_register_object(bus, OBJECT, info->interfaces[0],
            &handlers, argv[1], NULL, NULL)) return 1;

    // RequestName: DO_NOT_QUEUE only. Require PRIMARY_OWNER before dispatch.
    g_autoptr(GVariant) reply = g_dbus_connection_call_sync(bus, BUS,
        "/org/freedesktop/DBus", BUS, "RequestName", g_variant_new("(su)", NAME, 4u),
        G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NO_AUTO_START, 1000, NULL, NULL);
    guint32 owner;
    if (!reply) return 1;
    g_variant_get(reply, "(u)", &owner);
    if (owner != 1) return 1;
    alarm(0);
    loop = g_main_loop_new(NULL, FALSE);
    g_unix_signal_add(SIGTERM, shutdown_request, NULL);
    g_unix_signal_add(SIGINT, shutdown_request, NULL);
    g_main_loop_run(loop);
    g_main_loop_unref(loop);
    return 0;
}
