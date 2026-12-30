// Private streaming boundary. No dump text, diagnostics or partial results leave here.
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#ifdef CLOUD_INDEX_FIXTURE
#define PROGRAM CLOUD_INDEX_FIXTURE
#define TIME_MS 500
#define BYTE_LIMIT 32768
#else
#define PROGRAM "/usr/bin/fileproviderctl"
#define TIME_MS 10000
#define BYTE_LIMIT (128 * 1024)
#endif

struct snapshot {
    bool expect_domain, domain, pending, total, unreachable, timed_out, end;
    unsigned counts[8];
};

static bool take(const char **p, const char *prefix) {
    size_t n = strlen(prefix);
    if (strncmp(*p, prefix, n)) return false;
    *p += n;
    return true;
}

// No signs, alternate bases, padding, truncation or scanf integer overflow.
static bool counters(const char *p, unsigned *out, const char *const labels[]) {
    for (int i = 0; labels[i]; i++) {
        if (!take(&p, labels[i]) || *p < '0' || *p > '9') return false;
        const char *start = p;
        unsigned n = 0;
        while (*p >= '0' && *p <= '9') {
            if (p - start >= 9 || (p != start && *start == '0')) return false;
            n = n * 10 + (*p++ - '0');
        }
        out[i] = n;
    }
    return !strcmp(p, ")");
}

// An exact timeout in seconds is a missing counter. Don't accept arbitrary
// text, stale numbers or diagnostics with a timeout appended to them.
static bool timed_counter(const char *p, const char *label) {
    if (!take(&p, label) || !take(&p, "<timed out after ")) return false;
    size_t whole = strspn(p,"0123456789");
    if (!whole || whole > 3 || (whole > 1 && p[0] == '0')) return false;
    bool positive = *p != '0';
    p += whole;
    if (*p == '.') {
        size_t frac = strspn(++p,"0123456789");
        if (!frac || frac > 6) return false;
        positive |= strspn(p,"0") < frac;
        p += frac;
    }
    return positive && (!strcmp(p,"s>") || !strcmp(p," seconds>") || !strcmp(p," second>"));
}

static bool consume(struct snapshot *s, const char *line) {
    static const char *const pending[] = {
        "      pending-indexable-count: ", " (updates: ", ", undownloaded: ",
        ", overlap: ", ", deletions: ", NULL
    };
    static const char *const total[] = {
        "      total-indexable-count: ", " (donatable: ", ", deletions: ", NULL
    };
    const char *p = line + strspn(line, " \t");
    // Multiple provider domains precede the indexer's section. Accept
    // counters only under an exact provider header inside that section.
    if (!strcmp(p, "+ indexer:")) {
        if (s->domain || s->expect_domain) return false;
        s->expect_domain = true;
        return true;
    }
    if (s->expect_domain) {
        s->expect_domain = false;
        const char *provider = "domain: com.apple.CloudDocs.iCloudDriveFileProvider/";
        if (!take(&p, provider)) return !strncmp(p, "domain: ", 8);
        if (!*p || strpbrk(p, " \t\r")) return false;
        s->domain = true;
        return true;
    }
    if (!s->domain) return true;
    // File Provider may print a provider-wide summary without any counts
    // before the per-domain indexer. Do not inherit flags from that summary.
    if (!strncmp(line, "domain: ", 8) && !s->pending && !s->total) {
        *s = (struct snapshot){0};
        return true;
    }
    // Stop at the next section. Never enumerate or store individual operations.
    if (!strncmp(line, "  + active ", 11) && line[strlen(line)-1]==':') {
        s->end = true;
        return s->pending && s->total;
    }
    const char *marker = strcasestr(p, "domain");
    while (marker) {
        if (marker == p || strchr(" \t[<({:#-*|", marker[-1])) {
            if (marker == p || strncmp(marker, "Domain=CSSearchQueryErrorDomain", strlen("Domain=CSSearchQueryErrorDomain")))
                return false;
        }
        marker = strcasestr(marker + 6, "domain");
    }
    if (strcasestr(p, "com.apple.CloudDocs")) return false;
    if (strcasestr(p, "indexable-count") || strcasestr(p, "pending-indexable") ||
        strcasestr(p, "total-indexable")) {
        if (s->total) return false;
        const char *const *labels = s->pending ? total : pending;
        if (timed_counter(line, labels[0])) s->timed_out = true;
        else if (!counters(line, s->counts + (s->pending ? 5 : 0), labels)) return false;
        if (s->pending) s->total = true;
        else s->pending = true;
    }
    // Require a single diagnostic line. No inference from unrelated error codes.
    const char *error = strstr(p, "CSSearchQueryErrorDomain");
    if (error && strcasestr(p, "spotlight")) {
        error += strlen("CSSearchQueryErrorDomain");
        error += strspn(error, " \t:=\"");
        if (take(&error, "Code")) error += strspn(error, " \t:=");
        if (take(&error, "-2001") && (!*error || strchr(" \t,;)\"}", *error)))
            s->unreachable = true;
    }
    return true;
}

static long long now_ms(void) {
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC, &t)) return -1;
    return t.tv_sec * 1000LL + t.tv_nsec / 1000000;
}

static bool collect(int fd, pid_t child, struct snapshot *s, long long deadline) {
    struct pollfd stream = { .fd = fd, .events = POLLIN };
    char buf[8192], line[16384];
    size_t used = 0, bytes = 0;
    for (;;) {
        long long now = now_ms();
        if (now < 0 || now >= deadline) return false;
        if (stream.fd < 0) {
            // EOF is not success: the producer may still hang or exit nonzero.
            int status;
            pid_t done = waitpid(child, &status, WNOHANG);
            if (done == child)
                return WIFEXITED(status) && !WEXITSTATUS(status) && s->pending && s->total;
            if (done < 0) return false;
            poll(NULL, 0, 10);
            continue;
        }
        if (poll(&stream, 1, (int)(deadline - now)) <= 0) return false;
        ssize_t n = read(fd, buf, sizeof buf);
        if (n < 0 || (bytes += (size_t)n) > BYTE_LIMIT) return false;
        if (!n) {
            if (used) return false;
            stream.fd = -1;
        }
        for (ssize_t i = 0; i < n; i++) {
            if (buf[i] == '\n') {
                line[used] = 0;
                if (!consume(s, line)) return false;
                if (s->end) return true;
                used = 0;
            } else {
                if (!buf[i] || used == sizeof line - 1) return false;
                line[used++] = buf[i];
            }
        }
    }
}

int main(int argc, char **argv) {
    (void)argv;
    int fds[2];
    long long start = now_ms();
    if (argc != 1 || start < 0 || pipe(fds) || fds[0] <= STDERR_FILENO) return 1;
    pid_t child = fork();
    if (child < 0) return 1;
    if (!child) {
        close(fds[0]);
        int sink = open("/dev/null", O_RDWR);
        if (sink < 0 || dup2(sink, 0) < 0 || dup2(sink, 2) < 0 || dup2(fds[1], 1) < 0)
            _exit(1);
        close(sink);
        close(fds[1]);
        execl(PROGRAM, PROGRAM, "dump", "-l", "com.apple.CloudDocs.iCloudDriveFileProvider", (char *)NULL);
        _exit(1);
    }
    close(fds[1]);
    struct snapshot s = {0};
    bool ok = collect(fds[0], child, &s, start + TIME_MS);
    bool section_only = false;
    if (!ok || s.end) {
        // Do not drain item records. Give a short producer time to exit and
        // reject a failed exit. A deliberate stop is reported separately.
        int status;
        pid_t done;
        if (ok) poll(NULL, 0, 30);
        do done = waitpid(child, &status, WNOHANG); while (done < 0 && errno == EINTR);
        if (done == 0) {
            bool stopped = kill(child, SIGKILL) == 0;
            do done = waitpid(child, &status, 0); while (done < 0 && errno == EINTR);
            section_only = stopped && done == child && WIFSIGNALED(status) && WTERMSIG(status) == SIGKILL;
        }
        if (done != child || (!section_only && (!WIFEXITED(status) || WEXITSTATUS(status)))) ok = false;
        if (!ok) return 1;
    }
    close(fds[0]);
    if (section_only) printf("section ");
    if (s.timed_out) printf("timeout ");
    else for (int i = 0; i < 8; i++) printf("%u ", s.counts[i]);
    printf("%d\n", s.unreachable);
    return 0;
}
