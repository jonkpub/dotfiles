// On-demand only. Launch rescans the same fixed roots; neither paths nor
// command lines are accepted from the caller. Fixture builds cannot launch.
#define _DEFAULT_SOURCE
#include <dirent.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#ifdef __OBJC__
#import <AppKit/AppKit.h>
#import <CommonCrypto/CommonDigest.h>
#else
#include <gio/gio.h>
#endif

#ifdef APPSEARCH_FIXTURE
#define BASE "./fixture"
#define OWNER getuid()
#else
#define BASE ""
#define OWNER 0
#endif

static void digest(const char *text, char hex[65]) {
#ifdef __OBJC__
    unsigned char bytes[32];
    CC_SHA256(text, (CC_LONG)strlen(text), bytes);
    for (int i = 0; i < 32; i++) sprintf(hex + i*2, "%02x", bytes[i]);
#else
    g_autofree char *sum = g_compute_checksum_for_string(G_CHECKSUM_SHA256, text, -1);
    strcpy(hex, sum);
#endif
}

// Root-owned ancestors and leaves only. Bind identity, permissions and
// nanosecond change time, including in-place edits, without reading binaries.
static bool check(const char *path, mode_t kind, int permissions, char *state) {
    struct stat s;
    if (lstat(path, &s) || (s.st_mode & S_IFMT) != kind || s.st_uid != OWNER ||
        (s.st_mode & 0022) || access(path, permissions)) return false;
    if (kind == S_IFREG && permissions == R_OK && (s.st_size <= 0 || s.st_size > 65536)) return false;
    if (!state) return true;
#ifdef __APPLE__
    struct timespec change = s.st_ctimespec;
#else
    struct timespec change = s.st_ctim;
#endif
    size_t n = strlen(state);
    int used = snprintf(state+n, 2048-n, "|%llu:%llu:%o:%lld:%lld:%ld",
        (unsigned long long)s.st_dev, (unsigned long long)s.st_ino, (unsigned)s.st_mode,
        (long long)s.st_size, (long long)change.tv_sec, change.tv_nsec);
    return used > 0 && (size_t)used < 2048-n;
}

static bool clean(const char *s) {
    return s && *s && strlen(s) <= 200 && !strchr(s, '/') &&
        !strchr(s, '\\') && !strpbrk(s, "\r\n\t");
}

static int results;
static bool selected(const char *token, const char *path, const char *name, const char *state) {
    char id[129];
    digest(path, id);
    digest(state, id+64);
    if (token) return !strcmp(token, id);
    printf("%s\t%s\t%s\n", id, name, path);
    results++;
    return false;
}

#ifdef __OBJC__
#define APPS BASE "/System/Applications"
static const char *roots[] = {APPS, APPS "/Utilities", NULL};
static const char *parents[] = {BASE "/System", APPS, NULL};
#define SUFFIX ".app"

static bool inspect(const char *path, const char *query, const char *token) {
    NSString *bundle = [NSString stringWithUTF8String:path];
    NSString *name = bundle.lastPathComponent.stringByDeletingPathExtension;
    if (!name.length || (query && *query && ![name localizedCaseInsensitiveContainsString:
            [NSString stringWithUTF8String:query]])) return false;
    NSString *contents = [bundle stringByAppendingPathComponent:@"Contents"];
    NSString *bin = [contents stringByAppendingPathComponent:@"MacOS"];
    NSString *info = [contents stringByAppendingPathComponent:@"Info.plist"];
    char state[2048] = "";
    if (!check(path, S_IFDIR, R_OK|X_OK, state) ||
        !check(contents.fileSystemRepresentation, S_IFDIR, R_OK|X_OK, state) ||
        !check(bin.fileSystemRepresentation, S_IFDIR, R_OK|X_OK, state) ||
        !check(info.fileSystemRepresentation, S_IFREG, R_OK, state)) return false;
    NSDictionary *plist = [NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:info] error:nil];
    NSString *exe = plist[@"CFBundleExecutable"];
    if (![plist[@"CFBundlePackageType"] isEqual:@"APPL"] ||
        ![plist[@"CFBundleIdentifier"] isKindOfClass:NSString.class] ||
        ![plist[@"CFBundleIdentifier"] length] ||
        ![exe isKindOfClass:NSString.class] || !clean(exe.UTF8String) ||
        exe.UTF8String[0] == '.' || strlen(exe.UTF8String) != [exe lengthOfBytesUsingEncoding:NSUTF8StringEncoding]) return false;
    NSString *binary = [bin stringByAppendingPathComponent:exe];
    if (!check(binary.fileSystemRepresentation, S_IFREG, R_OK|X_OK, state) ||
        !selected(token, path, name.UTF8String, state)) return false;
#ifdef APPSEARCH_FIXTURE
    return true;
#else
    __block bool done = false, ok = false;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:[NSURL fileURLWithPath:bundle]
        configuration:NSWorkspaceOpenConfiguration.configuration
        completionHandler:^(NSRunningApplication *app, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                ok = app != nil && error == nil;
                done = true;
            });
        }];
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:4];
    while (!done && limit.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    return ok;
#endif
}
#else
#define APPS BASE "/usr/share/applications"
#define BIN BASE "/usr/bin"
static const char *roots[] = {APPS, NULL};
static const char *parents[] = {BASE "/usr", BASE "/usr/share", BIN, NULL};
#define SUFFIX ".desktop"
#define GROUP "Desktop Entry"

static bool inspect(const char *path, const char *query, const char *token) {
    char state[2048] = "";
    if (!g_utf8_validate(path, -1, NULL) || !check(path, S_IFREG, R_OK, state)) return false;
    g_autoptr(GKeyFile) entry = g_key_file_new();
    if (!g_key_file_load_from_file(entry, path, G_KEY_FILE_NONE, NULL)) return false;
    g_autofree char *type = g_key_file_get_string(entry, GROUP, "Type", NULL);
    if (g_strcmp0(type, "Application") || g_key_file_has_key(entry, GROUP, "OnlyShowIn", NULL) ||
        g_key_file_has_key(entry, GROUP, "NotShowIn", NULL) ||
        g_key_file_has_key(entry, GROUP, "Path", NULL)) return false;
    const char *flags[] = {"Hidden", "NoDisplay", "Terminal", NULL};
    for (int i = 0; flags[i]; ++i) {
        g_autofree char *v = g_key_file_get_value(entry, GROUP, flags[i], NULL);
        if (v && strcmp(v, "false")) return false;
    }
    g_autofree char *name = g_key_file_get_string(entry, GROUP, "Name", NULL);
    if (!clean(name)) return false;
    if (query) {
        g_autofree char *fold = g_utf8_casefold(name, -1);
        g_autofree char *term = g_utf8_casefold(query, -1);
        if (!strstr(fold, term)) return false;
    }
    // Accept only a single installed program and an optional empty file/URL
    // slot. Never pass Exec, desktop actions or a D-Bus ID through to GIO.
    g_autofree char *exec = g_key_file_get_value(entry, GROUP, "Exec", NULL);
    if (!exec || !g_regex_match_simple("\\A(/usr/bin/)?[A-Za-z0-9_][A-Za-z0-9_.+-]*( %[fFuU])?\\z", exec, 0, 0))
        return false;
    char *slot = strchr(exec, ' ');
    if (slot) *slot = 0;
    g_autofree char *probe = g_key_file_get_string(entry, GROUP, "TryExec", NULL);
    const char *leaf = exec[0]=='/' ? exec+9 : exec;
    if (probe && strcmp(probe, leaf) && !(g_str_has_prefix(probe, "/usr/bin/") && !strcmp(probe+9, leaf))) return false;
    g_autofree char *binary = g_build_filename(BIN, leaf, NULL);
    if (!check(binary, S_IFREG, R_OK|X_OK, state) || !selected(token, path, name, state)) return false;
#ifdef APPSEARCH_FIXTURE
    return true;
#else
    g_autoptr(GAppInfo) app = g_app_info_create_from_commandline(binary, name, G_APP_INFO_CREATE_NONE, NULL);
    return app && g_app_info_launch(app, NULL, NULL, NULL);
#endif
}
#endif

static int run(int argc, char **argv) {
    if (argc != 3) return 2;
    const char *query = NULL, *token = NULL;
    const bool list = !strcmp(argv[1], "list") && !*argv[2];
    if (list) query = "";
    else if (!strcmp(argv[1], "search") && clean(argv[2]) && strlen(argv[2]) <= 96) query = argv[2];
    else if (!strcmp(argv[1], "launch") && strlen(argv[2]) == 128 &&
             strspn(argv[2], "0123456789abcdef") == 128) token = argv[2];
    else return 2;
#ifdef __OBJC__
    if (query && ![NSString stringWithUTF8String:query]) return 2;
#else
    if (query && !g_utf8_validate(query, -1, NULL)) return 2;
#endif
    for (int i = 0; parents[i]; ++i)
        if (!check(parents[i], S_IFDIR, X_OK, NULL)) return 1;
    for (int i = 0; roots[i]; ++i) {
        if (!check(roots[i], S_IFDIR, R_OK|X_OK, NULL)) continue;
        DIR *dir = opendir(roots[i]);
        if (!dir) continue;
        struct dirent *e;
        for (int n = 0; n < 2048 && results < (list ? 48 : 12) && (e = readdir(dir)); ++n) {
            const char *file = e->d_name;
            if (*file == '.' || !clean(file) || !strrchr(file, '.') || strcmp(strrchr(file, '.'), SUFFIX)) continue;
            char path[512];
            snprintf(path, sizeof path, "%s/%s", roots[i], file);
            if (token) {
                char id[65];
                digest(path, id);
                if (strncmp(id, token, 64)) continue;
            }
            if (inspect(path, query, token)) {
                closedir(dir);
                puts("launched");
                return 0;
            }
        }
        closedir(dir);
    }
    return token ? 1 : 0;
}

int main(int argc, char **argv) {
#ifdef __OBJC__
    @autoreleasepool { return run(argc, argv); }
#else
    return run(argc, argv);
#endif
}
