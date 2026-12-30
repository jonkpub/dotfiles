// Read one approved scope. stdin: absolute directory, device:inode, query,
// then signature<TAB>relative path per line. Only matching ordinals leave.
#define _GNU_SOURCE 1
#include <fcntl.h>
#include <errno.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <sys/xattr.h>
#include <unistd.h>
#ifdef __APPLE__
#include <CoreFoundation/CoreFoundation.h>
#include <sys/mount.h>
#include <sys/resource.h>
#define st_mtim st_mtimespec
#define st_ctim st_ctimespec
#else
#include <linux/magic.h>
#include <sys/vfs.h>
#endif

static int local(int fd) {
    struct statfs fs;
    if (fstatfs(fd, &fs)) return 0;
#ifdef __APPLE__
    return (fs.f_flags & MNT_LOCAL) != 0;
#else
    // No generic Linux placeholder bit. Restrict to known local filesystems.
    switch ((unsigned long)fs.f_type) {
    case EXT4_SUPER_MAGIC: case BTRFS_SUPER_MAGIC: case XFS_SUPER_MAGIC:
    case TMPFS_MAGIC: case F2FS_SUPER_MAGIC: case OVERLAYFS_SUPER_MAGIC:
        return 1;
    default: return 0;
    }
#endif
}

static int available(const struct stat *s) {
#ifdef __APPLE__
    if (s->st_flags & SF_DATALESS) return 0;
#endif
    return (s->st_mode & 0444) != 0;
}

static intmax_t nanos(struct timespec t) {
    __int128 n = (__int128)t.tv_sec * 1000000000 + t.tv_nsec;
    return n < INT64_MIN ? INT64_MIN : n > INT64_MAX ? INT64_MAX : (intmax_t)n;
}

static int current(const struct stat *s, dev_t dev, const char *sig) {
    if (!available(s) || !S_ISREG(s->st_mode) || s->st_nlink != 1 || s->st_dev != dev) return 0;
    char actual[160];
    snprintf(actual, sizeof actual, "%ju:%ju:%ju:%jd:%jd:%u",
             (uintmax_t)dev, (uintmax_t)s->st_ino, (uintmax_t)s->st_size,
             nanos(s->st_mtim), nanos(s->st_ctim), (unsigned)s->st_mode);
    return !strcmp(sig, actual);
}

static int capture;

static int tagged(int fd, const char *term) {
    char buf[16385];
#ifdef __APPLE__
    const char *key = capture ? "com.apple.metadata:kMDItemIsScreenCapture" : "com.apple.metadata:_kMDItemUserTags";
    ssize_t n = fgetxattr(fd, key, buf, sizeof buf-1, 0, 0);
    // Only absence permits a filename hint. Explicit false, wrong types,
    // malformed payloads and read errors all fail closed.
    if (capture && n < 0 && (errno == ENOATTR || errno == ENOTSUP)) return !strcmp(term, "1");
    if (n < 8 || memcmp(buf, "bplist00", 8)) return 0;
    CFDataRef data = CFDataCreate(NULL, (const UInt8 *)buf, n);
    if (!data) return 0;
    CFArrayRef tags = CFPropertyListCreateWithData(NULL, data, kCFPropertyListImmutable, NULL, NULL);
    CFRelease(data);
    if (!tags) return 0;
    int found = 0;
    if (capture) {
        found = CFGetTypeID(tags) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)tags);
    } else if (CFGetTypeID(tags) == CFArrayGetTypeID() && CFArrayGetCount(tags) <= 256) {
        CFStringRef query = CFStringCreateWithCString(NULL, term, kCFStringEncodingUTF8);
        for (CFIndex i = 0; query && i < CFArrayGetCount(tags); ++i) {
            CFStringRef tag = CFArrayGetValueAtIndex(tags, i);
            if (CFGetTypeID(tag) != CFStringGetTypeID()) { found = 0; break; }
            CFIndex len = CFStringGetLength(tag);
            if (len >= 2 && CFStringGetCharacterAtIndex(tag, len-2) == '\n') {
                UniChar color = CFStringGetCharacterAtIndex(tag, len-1);
                if (color >= '0' && color <= '7') len -= 2;
            }
            if (CFStringCompareWithOptions(tag, query, CFRangeMake(0, len),
                    kCFCompareCaseInsensitive | kCFCompareNonliteral) == kCFCompareEqualTo) found = 1;
        }
        if (query) CFRelease(query);
    }
    CFRelease(tags);
    return found;
#else
    if (capture) return 0;
    ssize_t n = fgetxattr(fd, "user.xdg.tags", buf, sizeof buf-1);
    if (n > 0 && !buf[n-1]) --n;
    if (n <= 0 || memchr(buf, 0, n)) return 0;
    buf[n] = 0;
    char *list = buf, *tag;
    while ((tag = strsep(&list, ","))) {
        while (*tag == ' ') ++tag;
        size_t len = strlen(tag);
        while (len && tag[len-1] == ' ') tag[--len] = 0;
        if (!strcasecmp(tag, term)) return 1;
    }
    return 0;
#endif
}

static int directory(int parent, const char *name, dev_t dev, int scoped) {
    struct stat s;
    if (!*name || !strcmp(name, ".") || !strcmp(name, "..") ||
        fstatat(parent, name, &s, AT_SYMLINK_NOFOLLOW) || !S_ISDIR(s.st_mode) ||
        !available(&s) || !(s.st_mode & 0111) || (scoped && s.st_dev != dev)) return -1;
    int fd = openat(parent, name, O_RDONLY|O_NONBLOCK|O_NOFOLLOW|O_DIRECTORY|O_CLOEXEC);
    if (fd < 0) return -1;
    struct stat opened;
    if (fstat(fd, &opened) || !available(&opened) || !(opened.st_mode & 0111) ||
        faccessat(fd, ".", R_OK|X_OK, AT_EACCESS) || opened.st_dev != s.st_dev ||
        opened.st_ino != s.st_ino || !local(fd)) { close(fd); return -1; }
    return fd;
}

static int match(int base, dev_t dev, char *path, const char *sig, const char *term) {
    int dir = dup(base);
    if (dir < 0) return 0;
    char *part;
    while ((part = strsep(&path, "/")) && path) {
        int next = directory(dir, part, dev, 1);
        close(dir);
        if (next < 0) return 0;
        dir = next;
    }
    int found = 0;
    struct stat st;
    if (part && *part != '.' && !fstatat(dir, part, &st, AT_SYMLINK_NOFOLLOW) && current(&st, dev, sig)) {
        int fd = openat(dir, part, O_RDONLY|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC|O_NOCTTY);
        if (fd >= 0) {
            found = !fstat(fd, &st) && current(&st, dev, sig) && local(fd) && tagged(fd, term) &&
                    !fstat(fd, &st) && current(&st, dev, sig) &&
                    !fstatat(dir, part, &st, AT_SYMLINK_NOFOLLOW) && current(&st, dev, sig);
            close(fd);
        }
    }
    close(dir);
    return found;
}

static int line(char *buf, int size) {
    if (!fgets(buf, size, stdin)) return 0;
    char *end = strchr(buf, '\n');
    if (!end) return 0;
    *end = 0;
    return 1;
}

// Filename, snapshot label and content preflight. Never open a target file.
// Validate ancestors as well: an execute-only directory is not list consent.
static int readable(char *path) {
    if (*path != '/') return 0;
    int parent = open("/", O_RDONLY|O_DIRECTORY|O_CLOEXEC);
    if (parent < 0) return 0;
    char *part;
    ++path;
    while ((part = strsep(&path, "/")) && path) {
        int next = directory(parent, part, 0, 0);
        close(parent);
        if (next < 0) return 0;
        parent = next;
    }
    struct stat st;
    int ok = part && *part != '.' && !fstatat(parent, part, &st, AT_SYMLINK_NOFOLLOW) &&
             available(&st) && ((S_ISREG(st.st_mode) && st.st_nlink == 1) ||
             (S_ISDIR(st.st_mode) && (st.st_mode & 0111))) &&
             !faccessat(parent, part, S_ISDIR(st.st_mode) ? R_OK|X_OK : R_OK, AT_EACCESS);
    close(parent);
    return ok;
}

int main(int argc, char **argv) {
#ifdef __APPLE__
    if (setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                       IOPOL_MATERIALIZE_DATALESS_FILES_OFF)) return 1;
#endif
    if (argc == 2 && !strcmp(argv[1], "--check")) {
        char path[4096];
        while (line(path, sizeof path)) puts(readable(path) ? "1" : "0");
        return !feof(stdin) || ferror(stdin);
    }
    if (argc == 2 && !strcmp(argv[1], "--check-stream")) {
        char path[4096];
        unsigned ordinal = 0;
        while (line(path, sizeof path)) {
            if (printf("%u:%d\n", ordinal++, readable(path)) < 0 || fflush(stdout)) return 1;
        }
        return !feof(stdin) || ferror(stdin);
    }
    capture = argc == 2 && !strcmp(argv[1], "--capture");
    if (argc != 1 && !capture) return 1;
    char absolute[4096], identity[64], term[128], row[512];
    if (!line(absolute, sizeof absolute) || absolute[0] != '/' ||
        !line(identity, sizeof identity) || !line(term, sizeof term)) return 1;
    char *path = absolute+1, *part;
    int base = open("/", O_RDONLY|O_DIRECTORY|O_CLOEXEC);
    while (base >= 0 && (part = strsep(&path, "/"))) {
        int next = directory(base, part, 0, 0);
        close(base);
        base = next;
    }
    struct stat st;
    char id[64];
    if (base >= 0 && !fstat(base, &st)) {
        snprintf(id, sizeof id, "%ju:%ju", (uintmax_t)st.st_dev, (uintmax_t)st.st_ino);
        if (strcmp(identity, id)) { close(base); base = -1; }
    } else if (base >= 0) return 1;
    // Drain stdin even on revocation or after filling the result page.
    unsigned index = 0, hits = 0;
    while (line(row, sizeof row)) {
        char *rel = row, *sig = strsep(&rel, "\t");
        if (base >= 0 && hits < 80 && rel && match(base, st.st_dev, rel, sig, term)) {
            printf("%u\n", index);
            ++hits;
        }
        ++index;
    }
    if (base >= 0) close(base);
    return !feof(stdin) || ferror(stdin);
}
