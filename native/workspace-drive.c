// macOS only. Deliberately narrow: a dedicated 4096-byte public sentinel at
// the root of a read-only, nodev USB HFS+ volume. No discovery by traversal,
// no writes or assertions. A read hint cannot establish platter activity.
// Budgets: 60s for each prompt, 10s per inspection/read, 5s feature checks.
// Continuous time includes sleep. Signals cannot cancel uninterruptible kernel
// I/O; permission/name checks and pread are not one atomic POSIX operation.
#include <CommonCrypto/CommonDigest.h>
#include <sys/mount.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/xattr.h>
#include <fcntl.h>
#include <signal.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>
#include <errno.h>
#ifndef DRIVE_TEST
#include <DiskArbitration/DiskArbitration.h>
#include <IOKit/IOKitLib.h>
#endif

#define SENTINEL "DriveAlive.public"
#define REQUIRED (MNT_LOCAL | MNT_RDONLY | MNT_NODEV)
#define FORBIDDEN (MNT_ROOTFS | MNT_AUTOMOUNTED | MNT_DONTBROWSE | MNT_UNION)
#define RO (O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY | O_NOCTTY)
#define SECOND 1000000000ULL

static char volume[128];
static uint64_t media;
static struct statfs mount_info;
static int root, pinned;

#ifdef DRIVE_TEST
static uint64_t ticks;
static uint64_t now(void) { return ticks; }
static int foreground(void) { return 1; }
static const char *location(void) { return "fixture"; }
static int discover(struct statfs *fs, uint64_t *id) {
    memset(fs, 0, sizeof *fs);
    fs->f_flags = REQUIRED;
    if (getenv("NETWORK")) fs->f_flags &= ~MNT_LOCAL;
    if (getenv("WRITABLE")) fs->f_flags &= ~MNT_RDONLY;
    if (getenv("SYSTEM")) fs->f_flags |= MNT_ROOTFS;
    strcpy(fs->f_fstypename, getenv("PROVIDER") ? "fileprovider" : "hfs");
    *id = getenv("INTERNAL") ? 0 : 1;
    struct stat st;
    if (!lstat("unplug", &st)) ++*id;
    return 1;
}
#else
static uint64_t now(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW); }
static int foreground(void) {
    return isatty(0) && isatty(1) && tcgetpgrp(0) == getpgrp() &&
           tcgetpgrp(1) == getpgrp();
}
static const char *location(void) { return volume; }

static int discover(struct statfs *fs, uint64_t *id) {
    // Never stat a user-supplied mount path before checking the kernel table.
    struct statfs entries[128];
    int n = getfsstat(entries, sizeof entries, MNT_NOWAIT), found = 0;
    if (n <= 0 || n >= 128) return 0;
    for (int i = 0; i < n; i++) {
        if (!strcmp(entries[i].f_mntonname, volume)) {
            *fs = entries[i];
            found++;
        }
    }
    if (found != 1 || (fs->f_flags & REQUIRED) != REQUIRED ||
        (fs->f_flags & FORBIDDEN) || strcmp(fs->f_fstypename, "hfs") ||
        strncmp(fs->f_mntfromname, "/dev/disk", 9)) return 0;

    DASessionRef session = DASessionCreate(NULL);
    if (!session) return 0;
    DADiskRef disk = DADiskCreateFromBSDName(NULL, session, fs->f_mntfromname);
    CFDictionaryRef info = disk ? DADiskCopyDescription(disk) : NULL;
    io_service_t service = disk ? DADiskCopyIOMedia(disk) : IO_OBJECT_NULL;
    CFTypeRef protocol = info ? CFDictionaryGetValue(info, kDADiskDescriptionDeviceProtocolKey) : NULL;
    int ok = service && protocol && CFEqual(protocol, CFSTR("USB")) &&
        CFDictionaryGetValue(info, kDADiskDescriptionDeviceInternalKey) == kCFBooleanFalse &&
        CFDictionaryGetValue(info, kDADiskDescriptionMediaLeafKey) == kCFBooleanTrue &&
        IORegistryEntryGetRegistryEntryID(service, id) == KERN_SUCCESS;
    if (service) IOObjectRelease(service);
    if (info) CFRelease(info);
    if (disk) CFRelease(disk);
    CFRelease(session);
    return ok;
}
#endif

static int enabled(void) {
    char path[PATH_MAX];
    struct stat st;
    const char *home = getenv("HOME");
    if (!foreground() || !home || *home != '/' || !home[1] ||
        snprintf(path, sizeof path, "%s/.local/share/workstation/features/power.off", home)
            >= (int)sizeof path) return 0;
    return fstatat(AT_FDCWD, path, &st, AT_SYMLINK_NOFOLLOW_ANY) < 0 && errno == ENOENT;
}

static int mounted(int initial) {
    struct statfs fs;
    uint64_t id = 0;
    if (!discover(&fs, &id) || !id || (fs.f_flags & REQUIRED) != REQUIRED ||
        (fs.f_flags & FORBIDDEN) || strcmp(fs.f_fstypename, "hfs")) return 0;
    if (initial) {
        media = id;
        mount_info = fs;
        return 1;
    }
    return id == media && !memcmp(&fs.f_fsid, &mount_info.f_fsid, sizeof fs.f_fsid) &&
           !strcmp(fs.f_mntfromname, mount_info.f_mntfromname);
}

static int same(int fd, const struct stat *s) {
    struct stat t;
    return !fstat(fd, &t) && t.st_dev == s->st_dev && t.st_ino == s->st_ino &&
        t.st_gen == s->st_gen && t.st_flags == s->st_flags && t.st_mode == s->st_mode &&
        t.st_nlink == s->st_nlink && t.st_size == s->st_size &&
        !memcmp(&t.st_ctimespec, &s->st_ctimespec, sizeof t.st_ctimespec);
}

static int on_volume(int fd) {
#ifdef DRIVE_TEST
    (void)fd;
    return 1;
#else
    struct statfs fs;
    return !fstatfs(fd, &fs) && (fs.f_flags & REQUIRED) == REQUIRED &&
        !(fs.f_flags & FORBIDDEN) && !strcmp(fs.f_fstypename, "hfs") &&
        !strcmp(fs.f_mntonname, volume) &&
        !strcmp(fs.f_mntfromname, mount_info.f_mntfromname) &&
        !memcmp(&fs.f_fsid, &mount_info.f_fsid, sizeof fs.f_fsid);
#endif
}

static struct stat preview;
static int inspect(int initial) {
    struct stat dir, file;
    if (!enabled() || !mounted(0) || !on_volume(root) ||
        lstat(location(), &dir) || !S_ISDIR(dir.st_mode) ||
        (dir.st_flags & (UF_HIDDEN | SF_DATALESS)) || !same(root, &dir) ||
        fstatat(root, SENTINEL, &file, AT_SYMLINK_NOFOLLOW) ||
        !S_ISREG(file.st_mode) || file.st_dev != dir.st_dev || file.st_nlink != 1 ||
        (file.st_mode & 07777) != 0444 || file.st_size != 4096 ||
        file.st_blocks < 8 || (file.st_flags & ~UF_NODUMP)) return -1;
    if (initial) preview = file;
    // Reopen for every sample: a held fd alone can outlive access revocation.
    int fd = openat(root, SENTINEL, RO);
    if (fd < 0) return -1;
    if (!same(fd, &file) || !same(fd, &preview) || !on_volume(fd) ||
        (!initial && !same(pinned, &file)) || flistxattr(fd, NULL, 0, 0) != 0 ||
        fcntl(fd, F_NOCACHE, 1) || fcntl(fd, F_RDAHEAD, 0) ||
        !enabled()) {
        close(fd);
        return -1;
    }
    return fd;
}

static int prompt(const char *text, char *out, size_t size) {
    if (!enabled()) return 0;
#ifndef DRIVE_TEST
    if (tcflush(0, TCIFLUSH)) return 0;
#endif
    puts(text);
    alarm(60);
    uint64_t deadline = now() + 60 * SECOND;
    size_t i = 0;
    while (i + 1 < size) {
        char c;
        struct pollfd input = { .fd = 0, .events = POLLIN };
        int ready = poll(&input, 1, 5000);
        if (ready < 0 || now() >= deadline || !enabled()) return 0;
        if (!ready) continue;
        if (!(input.revents & POLLIN) || read(0, &c, 1) != 1) return 0;
        if (c == '\n') {
            out[i] = 0;
            alarm(10);
            return i > 0;
        }
        if (c < ' ' || c > '~') return 0;
        out[i++] = c;
    }
    return 0;
}

static int run(unsigned seconds) {
    char selected[160];
    if (!prompt("Select /Volumes/NAME/" SENTINEL " (public, 4096 bytes, mode 0444, read-only USB HFS+). Enter full path:", selected, sizeof selected)) return 1;
    char *leaf = strrchr(selected, '/');
    if (!leaf || strcmp(leaf + 1, SENTINEL) || strncmp(selected, "/Volumes/", 9)) return 1;
    *leaf = 0;
    const char *name = selected + 9;
    if (!*name || *name == ' ' || strlen(selected) >= sizeof volume ||
        strspn(name, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 _-") != strlen(name)) return 1;
    strcpy(volume, selected);
    if (!mounted(1) || (root = open(location(), RO | O_DIRECTORY)) < 0 ||
        (pinned = inspect(1)) < 0) return 1;

    // One-use challenge bound to the selected path, mount, file and duration.
    struct { uint64_t nonce, device, inode, registry, lease; } plan = {
        0, preview.st_dev, preview.st_ino, media, seconds
    };
    arc4random_buf(&plan.nonce, sizeof plan.nonce);
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    char challenge[33], answer[40];
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    CC_SHA256_Update(&ctx, &plan, sizeof plan);
    CC_SHA256_Update(&ctx, volume, (CC_LONG)strlen(volume));
    CC_SHA256_Final(hash, &ctx);
    for (int i = 0; i < 16; i++) snprintf(challenge + i*2, 3, "%02x", hash[i]);
    printf("Foreground: read 4096 bytes now and every 60s for %us. Ctrl-C stops. Cache hint only; disk activity unknown.\n", seconds);
    printf("Confirm selected sentinel is non-private and local by typing: %s\n", challenge);
    if (!prompt("Confirm within 60s:", answer, sizeof answer) || strcmp(answer, challenge)) return 1;

    uint64_t end = now() + seconds * SECOND, next = 0;
    while (now() < end) {
        if (!enabled()) return 1;
        if (now() >= next) {
            alarm(10);
            int fd = inspect(0);
            if (fd < 0) return 1;
            if (now() >= end) { close(fd); break; }
            unsigned char buf[4096] __attribute__((aligned(4096)));
            ssize_t n = pread(fd, buf, sizeof buf, 0);
            close(fd);
            if (n != sizeof buf) return 1;
            next = now() + 60 * SECOND;
#ifdef DRIVE_TEST
            puts("sample");
#endif
        }
        alarm(15);
#ifdef DRIVE_TEST
        char step;
        if (read(0, &step, 1) != 1) return 1;
        ticks += (step == 's' ? 5 : 60) * SECOND;
#else
        uint64_t t = now(), wake = next < end ? next : end;
        if (wake > t) {
            uint64_t delta = wake - t < 5 * SECOND ? wake - t : 5 * SECOND;
            struct timespec wait = { delta / SECOND, delta % SECOND };
            if (nanosleep(&wait, NULL)) return 1;
        }
#endif
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 2 || !*argv[1] || strlen(argv[1]) > 4 ||
        strspn(argv[1], "0123456789") != strlen(argv[1])) return 2;
    unsigned seconds = atoi(argv[1]);
    if (!seconds || seconds > 3600 || seconds % 60) return 2;
    setbuf(stdout, NULL);
    sigset_t unblock;
    sigemptyset(&unblock);
    sigaddset(&unblock, SIGINT);
    sigaddset(&unblock, SIGALRM);
    if (sigprocmask(SIG_UNBLOCK, &unblock, NULL)) return 1;
    signal(SIGINT, SIG_DFL);
    signal(SIGALRM, SIG_DFL);
    alarm(10);
#ifndef DRIVE_TEST
    if (!getuid() || getuid() != geteuid() ||
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                       IOPOL_MATERIALIZE_DATALESS_FILES_OFF) ||
        getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS)
            != IOPOL_MATERIALIZE_DATALESS_FILES_OFF) return 1;
#endif
    int rc = run(seconds);
    if (rc) fputs("Drive Alive declined or stopped.\n", stderr);
    return rc;
}
