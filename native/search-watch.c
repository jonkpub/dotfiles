// Foreground event adapter for one approved search location. Only wakeups cross
// the boundary. Blood reconciles against the filesystem even after event loss.
#define _GNU_SOURCE 1
#include <errno.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
extern char **environ;
static char **args;
static struct stat original;

static int same_root(void) {
    struct stat current;
    return !lstat(args[1], &current) && S_ISDIR(current.st_mode) &&
        original.st_dev == current.st_dev && original.st_ino == current.st_ino;
}

// Blood revalidates scope identity before indexing. Reconcile even when the
// root has disappeared so unavailable content is removed from the index.
static int reconcile(void) {
    int fds[2];
    if (pipe(fds)) return 1;
    char *cmd[] = {args[2], "search-index", args[3], "refresh-watch", args[4], NULL};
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
    char result[256] = {0};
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
    if (!strcmp(result, "Catalog deferred\n")) return 2;
    fputs(result, stdout);
    fflush(stdout);
    return 0;
}

static int refresh(void) {
    unsigned tries = 0;
    for (;;) {
        int rc = reconcile();
        if (!rc) return 0;
        if (rc == 2) {
            if (!tries) fputs("Search refresh deferred by resource policy.\n", stderr);
            tries = 1;
            sleep(30);
        } else if (same_root() && tries++ < 2) {
            // The file may have been renamed during the walk.
            usleep(150000);
        } else return 1;
    }
}

#ifdef __APPLE__
#include <CoreServices/CoreServices.h>
#include <dispatch/dispatch.h>

static void changed(ConstFSEventStreamRef stream, void *info, size_t count, void *paths,
                    const FSEventStreamEventFlags flags[], const FSEventStreamEventId ids[]) {
    (void)stream; (void)info; (void)paths; (void)ids;
    for (size_t i = 0; i < count; i++) {
        if (flags[i] & kFSEventStreamEventFlagRootChanged) {
            (void)reconcile();
            exit(1);
        }
    }
    if (refresh()) exit(1);
}

static int watch(void) {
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
    FSEventStreamSetDispatchQueue(stream, dispatch_get_main_queue());
    if (!FSEventStreamStart(stream) || refresh()) return 1;
    dispatch_main();
}
#elif defined(__linux__)
#include <ftw.h>
#include <poll.h>
#include <sys/inotify.h>
static int active_fd;
static int add_dir(const char *path, const struct stat *st, int type, struct FTW *where) {
    if (type == FTW_DNR) return FTW_SKIP_SUBTREE;
    if (type != FTW_D) return FTW_CONTINUE;
    const char *base = path + where->base;
    if (st->st_dev != original.st_dev) return FTW_SKIP_SUBTREE;
    if (where->level && (base[0] == '.' || !strcmp(base,"node_modules") ||
        !strcmp(base,"target") || !strcmp(base,"vendor") || !strcmp(base,"dist") ||
        !strcmp(base,"build") || !strcmp(base,"generated"))) return FTW_SKIP_SUBTREE;
    unsigned int mask = IN_CREATE | IN_DELETE | IN_CLOSE_WRITE | IN_MOVE | IN_ATTRIB |
                        IN_ONLYDIR | IN_DONT_FOLLOW | IN_DELETE_SELF | IN_MOVE_SELF;
    return inotify_add_watch(active_fd, path, mask) < 0 ? FTW_STOP : FTW_CONTINUE;
}

static int watch(void) {
    for (;;) {
        if (!same_root()) { (void)reconcile(); return 1; }
        active_fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
        if (active_fd < 0 || nftw(args[1], add_dir, 16,
            FTW_PHYS | FTW_MOUNT | FTW_ACTIONRETVAL) || refresh()) return 1;
        // Retain watches on ordinary edits. Rebuild the directory set after
        // topology changes, moved roots, invalidated watches or queue overflow.
        int rebuild = 0;
        while (!rebuild) {
            struct pollfd p = {active_fd, POLLIN, 0};
            while (poll(&p, 1, -1) < 0) if (errno != EINTR) return 1;
            if (!(p.revents & POLLIN)) return 1;
            usleep(120000);
            // Bound drain time even while another process writes continuously.
            for (int batch = 0; batch < 64 && !rebuild; batch++) {
                _Alignas(struct inotify_event) char buf[16384];
                ssize_t n = read(active_fd, buf, sizeof buf);
                if (n < 0 && errno == EINTR) continue;
                if (n < 0 && errno == EAGAIN) break;
                if (n <= 0) return 1;
                for (size_t off = 0; off < (size_t)n; ) {
                    const struct inotify_event *event = (const void *)(buf + off);
                    if (event->mask & (IN_ISDIR | IN_IGNORED | IN_Q_OVERFLOW |
                                      IN_UNMOUNT | IN_DELETE_SELF | IN_MOVE_SELF))
                        rebuild = 1;
                    off += sizeof *event + event->len;
                }
            }
            if (!rebuild && refresh()) return 1;
        }
        close(active_fd);
    }
}
#else
#error "search-watch needs FSEvents or inotify"
#endif

int main(int argc, char **argv) {
    if (argc != 5 || argv[1][0] != '/' || argv[2][0] != '/' || argv[3][0] != '/' ||
        lstat(argv[1], &original) || !S_ISDIR(original.st_mode)) return 2;
    args = argv;
    return watch();
}
