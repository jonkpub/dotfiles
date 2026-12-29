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

static int refresh(void) {
    struct stat current;
    if (lstat(args[1], &current) || !S_ISDIR(current.st_mode) ||
        original.st_dev != current.st_dev || original.st_ino != current.st_ino) return 1;
    char *cmd[] = {args[2], "search-index", args[3], "refresh-watch", args[4], NULL};
    pid_t pid;
    if (posix_spawn(&pid, cmd[0], NULL, NULL, cmd, environ)) return 1;
    int status;
    while (waitpid(pid, &status, 0) < 0) if (errno != EINTR) return 1;
    return !WIFEXITED(status) || WEXITSTATUS(status) != 0;
}

#ifdef __APPLE__
#include <CoreServices/CoreServices.h>
#include <dispatch/dispatch.h>

static void changed(ConstFSEventStreamRef stream, void *info, size_t count, void *paths,
                    const FSEventStreamEventFlags flags[], const FSEventStreamEventId ids[]) {
    (void)stream; (void)info; (void)paths; (void)ids;
    for (size_t i = 0; i < count; i++) {
        if (flags[i] & kFSEventStreamEventFlagRootChanged) exit(1);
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
        kFSEventStreamEventIdSinceNow, 0.35, kFSEventStreamCreateFlagWatchRoot |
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
    (void)st;
    if (type != FTW_D) return FTW_CONTINUE;
    const char *base = path + where->base;
    if (where->level && (base[0] == '.' || !strcmp(base,"node_modules") ||
        !strcmp(base,"target") || !strcmp(base,"vendor") || !strcmp(base,"dist") ||
        !strcmp(base,"build") || !strcmp(base,"generated"))) return FTW_SKIP_SUBTREE;
    unsigned int mask = IN_CREATE | IN_DELETE | IN_CLOSE_WRITE | IN_MOVE | IN_ATTRIB |
                        IN_ONLYDIR | IN_DONT_FOLLOW | IN_DELETE_SELF | IN_MOVE_SELF;
    return inotify_add_watch(active_fd, path, mask) < 0 ? FTW_STOP : FTW_CONTINUE;
}

static int watch(void) {
    for (;;) {
        active_fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
        if (active_fd < 0 || nftw(args[1], add_dir, 16,
            FTW_PHYS | FTW_MOUNT | FTW_ACTIONRETVAL) || refresh()) return 1;
        struct pollfd p = {active_fd, POLLIN, 0};
        while (poll(&p, 1, -1) < 0) if (errno != EINTR) return 1;
        if (!(p.revents & POLLIN)) return 1;
        // Rebuild all watches before the next reconciliation. Old events, including
        // overflow, are covered by the full directory comparison in refresh().
        usleep(250000);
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
