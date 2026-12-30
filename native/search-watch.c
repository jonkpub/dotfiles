// Foreground event adapter for one approved search location. Only wakeups cross
// the boundary. Blood reconciles against the filesystem even after event loss.
#define _GNU_SOURCE 1
#ifdef __APPLE__
#define _DARWIN_C_SOURCE 1
#endif
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdint.h>
#include <time.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#ifdef __APPLE__
#include "../core/traversal_guard.h"
#include <limits.h>
#endif
extern char **environ;
static char **args;
static struct stat original;

static int same_root(void) {
    struct stat current;
    return !lstat(args[1], &current) && S_ISDIR(current.st_mode) &&
#ifdef __APPLE__
        !(current.st_flags & SF_DATALESS) &&
#endif
        (current.st_mode & 0444) && (current.st_mode & 0111) &&
        !access(args[1], R_OK | X_OK) && original.st_dev == current.st_dev && original.st_ino == current.st_ino;
}

// Blood revalidates scope identity before indexing. Reconcile even when the
// root has disappeared so unavailable content is removed from the index.
static int run_index(int validate) {
    int fds[2];
    if (pipe(fds)) return 1;
    char *cmd[] = {args[2], "search-index", args[3], validate ? "watch-path" : "refresh-watch", args[4], NULL};
    pid_t pid;
    posix_spawn_file_actions_t actions;
    int err = posix_spawn_file_actions_init(&actions);
    if (!err) {
        err = posix_spawn_file_actions_addclose(&actions, fds[0]) ||
              posix_spawn_file_actions_adddup2(&actions, fds[1], STDOUT_FILENO) ||
              posix_spawn_file_actions_addclose(&actions, fds[1]) ||
              posix_spawn(&pid, cmd[0], &actions, NULL, cmd, environ);
        posix_spawn_file_actions_destroy(&actions);
    }
    close(fds[1]);
    if (err) { close(fds[0]); return 1; }
    char result[8192] = {0};
    size_t used = 0;
    while (used < sizeof result - 1) {
        ssize_t n = read(fds[0], result + used, sizeof result - 1 - used);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
        used += (size_t)n;
    }
    close(fds[0]);
    int status;
    while (waitpid(pid, &status, 0) < 0) if (errno != EINTR) return 1;
    if (!WIFEXITED(status) || WEXITSTATUS(status) != 0 || !same_root()) return 1;
    if (validate) return used != strlen(args[1]) + 1 || result[used-1] != '\n' ||
        memcmp(result, args[1], used-1);
    if (used == sizeof "Catalog deferred\n" - 1 && !strcmp(result, "Catalog deferred\n")) return 2;
    unsigned long long updated;
    int end = 0;
    if (sscanf(result, "Catalog refreshed. %llu new or changed%n", &updated, &end) != 1 ||
        !end || used != (size_t)end + 1 || result[end] != '\n') return 1;
    fputs(result, stdout);
    fflush(stdout);
    return 0;
}

// Only pending work has a deadline. Never extend it for incoming edits.
#ifndef SEARCH_DEFER_MS
#define SEARCH_DEFER_MS 30000
#endif
enum { DIRTY = 1, REBUILD = 2, CATALOG = 4, DETACHED = 8, FAILED = 16 };
static int active_fd;

static int64_t now_ms(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts)) exit(1);
    return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

#ifdef __APPLE__
#include <CoreServices/CoreServices.h>
#include <dispatch/dispatch.h>
#include <stdatomic.h>

// Keep draining FSEvents even while Blood is busy. One pipe byte covers
// all outstanding flags, including a root loss behind a burst of edits.
static atomic_uint pending;
static int wake_fd;
static void notify(unsigned bits) {
    if (atomic_fetch_or(&pending, bits)) return;
    while (write(wake_fd, "!", 1) < 0) if (errno != EINTR) _exit(1);
}

static int receive_events(void) {
    char byte;
    while (read(active_fd, &byte, 1) < 0) if (errno != EINTR) return FAILED;
    return atomic_exchange(&pending, 0);
}

static void catalog_changed(void *context) {
    unsigned long flags = dispatch_source_get_data(context);
    notify(flags & (DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE)
        ? FAILED : CATALOG);
}

static void changed(ConstFSEventStreamRef stream, void *info, size_t count, void *paths,
                    const FSEventStreamEventFlags flags[], const FSEventStreamEventId ids[]) {
    (void)stream; (void)info; (void)paths; (void)ids;
    // Every batch, including MustScanSubDirs and user/kernel drops, requests
    // one full reconciliation. Never trust a partial list of paths.
    unsigned bits = DIRTY;
    for (size_t i = 0; i < count; i++)
        if (flags[i] & kFSEventStreamEventFlagRootChanged) bits |= DETACHED;
    notify(bits);
}

static int subscribe(void) {
    int p[2];
    if (pipe(p) || fcntl(p[0], F_SETFD, FD_CLOEXEC) || fcntl(p[1], F_SETFD, FD_CLOEXEC)) return 1;
    active_fd = p[0];
    wake_fd = p[1];
    int db = open(args[5], O_EVTONLY | O_CLOEXEC | O_NOFOLLOW);
    if (db < 0) return 1;
    dispatch_queue_t queue = dispatch_queue_create("search-watch", DISPATCH_QUEUE_SERIAL);
    dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, db,
        DISPATCH_VNODE_WRITE | DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE, queue);
    if (!source) return 1;
    dispatch_set_context(source, source);
    dispatch_source_set_event_handler_f(source, catalog_changed);
    dispatch_resume(source);
    CFStringRef path = CFStringCreateWithFileSystemRepresentation(NULL, args[1]);
    if (!path) return 1;
    const void *entries[] = {path};
    CFArrayRef paths = CFArrayCreate(NULL, entries, 1, &kCFTypeArrayCallBacks);
    CFRelease(path);
    if (!paths) return 1;
    FSEventStreamRef stream = FSEventStreamCreate(NULL, changed, NULL, paths,
        kFSEventStreamEventIdSinceNow, 0.15, kFSEventStreamCreateFlagWatchRoot |
        kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagIgnoreSelf);
    CFRelease(paths);
    if (!stream) return 1;
    FSEventStreamSetDispatchQueue(stream, queue);
    return !FSEventStreamStart(stream);
}
#elif defined(__linux__)
#include <ftw.h>
#include <sys/inotify.h>
static int catalog_wd, root_wd;
static int add_dir(const char *path, const struct stat *st, int type, struct FTW *where) {
    if (type == FTW_DNR) return where->level ? FTW_SKIP_SUBTREE : FTW_STOP;
    if (type != FTW_D) return FTW_CONTINUE;
    const char *base = path + where->base;
    if (st->st_dev != original.st_dev) return FTW_SKIP_SUBTREE;
    if (where->level && (base[0] == '.' || !strcmp(base,"node_modules") ||
        !strcmp(base,"target") || !strcmp(base,"vendor") || !strcmp(base,"dist") ||
        !strcmp(base,"build") || !strcmp(base,"generated"))) return FTW_SKIP_SUBTREE;
    unsigned int mask = IN_CREATE | IN_DELETE | IN_CLOSE_WRITE | IN_MOVE | IN_ATTRIB |
                        IN_ONLYDIR | IN_DONT_FOLLOW | IN_DELETE_SELF | IN_MOVE_SELF;
    int wd = inotify_add_watch(active_fd, path, mask);
    if (!where->level) root_wd = wd;
    return wd < 0 ? FTW_STOP : FTW_CONTINUE;
}

static int subscribe(void) {
    if (active_fd >= 0) close(active_fd);
    active_fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if (active_fd < 0) return 1;
    catalog_wd = inotify_add_watch(active_fd, args[5],
        IN_DONT_FOLLOW | IN_MODIFY | IN_DELETE_SELF | IN_MOVE_SELF);
    root_wd = -1;
    return catalog_wd < 0 || nftw(args[1], add_dir, 16,
        FTW_PHYS | FTW_MOUNT | FTW_ACTIONRETVAL) || root_wd < 0;
}

static int receive_events(void) {
    int bits = 0;
    // Bound drain time even while another process writes continuously.
    for (int batch = 0; batch < 64; batch++) {
        _Alignas(struct inotify_event) char buf[16384];
        ssize_t n = read(active_fd, buf, sizeof buf);
        if (n < 0 && errno == EINTR) continue;
        if (n < 0 && errno == EAGAIN) break;
        if (n <= 0) return FAILED;
        for (size_t off = 0; off < (size_t)n; ) {
            const struct inotify_event *event = (const void *)(buf + off);
            unsigned lost = IN_IGNORED | IN_UNMOUNT | IN_DELETE_SELF | IN_MOVE_SELF;
            if (event->wd == catalog_wd)
                bits |= (event->mask & lost) ? FAILED : CATALOG;
            else if (event->wd == root_wd && (event->mask & lost))
                bits |= DETACHED;
            else if (event->mask & IN_Q_OVERFLOW)
                bits |= CATALOG | REBUILD | DIRTY;
            else if (event->mask & (lost | IN_ISDIR))
                bits |= REBUILD | DIRTY;
            else bits |= DIRTY;
            off += sizeof *event + event->len;
        }
    }
    return bits;
}
#else
#error "search-watch needs FSEvents or inotify"
#endif

static int watch(void) {
    active_fd = -1;
    if (subscribe()) return 1;
    int64_t due = now_ms(), check = 0;
    unsigned retries = 0, deferred = 0, validation_retries = 0;
    int rebuild = 0;
    for (;;) {
        int64_t next = check && (validation_retries || !due || check < due) ? check : due;
        int64_t delay = next - now_ms();
        struct pollfd p = {active_fd, POLLIN, 0};
        int ready = poll(&p, 1, !next ? -1 : delay > 0 ? (int)delay : 0);
        if (ready < 0 && errno == EINTR) continue;
        if (ready < 0 || (p.revents & ~POLLIN)) return 1;
        int bits = ready ? receive_events() : 0;
        if (bits & FAILED) return 1;
        if ((bits & DETACHED) || !same_root()) {
            (void)run_index(0);
            return 1;
        }
        int64_t now = now_ms();
        if ((bits & CATALOG) && !check) check = now + 120;
        if ((bits & DIRTY) && !due) due = now + 150;
        if (bits & REBUILD) rebuild = 1;
        // A catalog write alone must never trigger another write. Recheck
        // approval before traversing the tree to rebuild inotify watches.
        // A transient catalog read failure must not lose pending work.
        // Pause all scans until validation succeeds, including on new edits.
        if (validation_retries && now < check) continue;
        int refresh = due && now >= due;
        if ((check && now >= check) || (refresh && rebuild)) {
            if (run_index(1)) {
                if (!same_root() || validation_retries >= 2) goto failed;
                validation_retries++;
                check = now_ms() + 150;
                continue;
            }
            validation_retries = 0;
            check = 0;
        }
        if (!refresh) continue;
        if (rebuild && subscribe()) goto failed;
        rebuild = 0;
        int rc = run_index(0);
        if (!rc) {
            retries = deferred = 0;
            due = 0;
        } else if (rc == 2) {
            // Policy deferral is not a failed scan. A laptop can run on
            // battery for hours. Retain one pending reconciliation, keep
            // listening for revocation and stop the timer on success.
            if (!deferred) fputs("Search refresh deferred by resource policy.\n", stderr);
            due = now_ms() + ((int64_t)SEARCH_DEFER_MS << deferred);
            if (deferred < 2) deferred++;
            retries = 0;
        } else {
            if (!same_root() || retries >= 2) goto failed;
            due = now_ms() + 150;
            retries++;
        }
    }
failed:
    // The root may have vanished halfway through the walk.
    if (!same_root()) (void)run_index(0);
    return 1;
}

int main(int argc, char **argv) {
#ifdef __APPLE__
    if (!workspace_traversal_enable_impl()) return 2;
    // The invoking shell cannot inherit the Blood child's policy. Recheck the
    // same canonical path restriction in this guarded native process instead.
    char canonical[PATH_MAX];
    if (argc != 6 || argv[1][0] != '/' || !realpath(argv[1], canonical) || strcmp(argv[1], canonical)) return 2;
#endif
    if (argc != 6 || argv[5][0] != '/' || !argv[4][0] ||
        argv[1][0] != '/' || argv[2][0] != '/' || argv[3][0] != '/' ||
        lstat(argv[1], &original) || !S_ISDIR(original.st_mode)) return 2;
#ifdef __APPLE__
    if (original.st_flags & SF_DATALESS) return 2;
#endif
    args = argv;
    int rc = watch();
    fputs("Search watch stopped. Check location approval and refresh manually.\n", stderr);
    return rc;
}
