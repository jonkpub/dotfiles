// Only aggregate counters cross the pipe to Blood. No shell, log file or
// user-controlled executable. Treat diagnostics and short reads as unknown.
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

// The opt-in pmset scan streams retained history even for short windows.
enum { LIMIT = 256 * 1024 * 1024, TIMEOUT_MS = 40000 };
static time_t begin, end;
static unsigned dated, in_window;
static unsigned sleep_count, wake_count, dark, lid, ac, battery, on, off, locked, unlocked, rejected;

static int digits(const char *s, int n) {
    int x = 0;
    while (n--) {
        if (*s < '0' || *s > '9') return -1;
        x = x * 10 + *s++ - '0';
    }
    return x;
}

// pmset prints local wall time with a per-record numeric UTC offset.
// Round-trip through UTC to reject normalized dates (including leap seconds).
static time_t stamp(const char *s) {
    if (s[4]!='-' || s[7]!='-' || s[10]!=' ' || s[13]!=':' || s[16]!=':' ||
        s[19]!=' ' || (s[20]!='+' && s[20]!='-') || !strchr(" \t",s[25])) return 0;
    int h = digits(s+21,2), m = digits(s+23,2);
    if (h < 0 || h > 14 || m < 0 || m > 59 || (h == 14 && m)) return 0;
    struct tm t = {0};
    if (strptime(s,"%Y-%m-%d %H:%M:%S",&t) != s+19 || t.tm_year < 100 || t.tm_sec > 59) return 0;
    time_t utc = timegm(&t);
    char buf[24];
    if (strftime(buf,sizeof buf,"%Y-%m-%d %H:%M:%S",&t) != 19 || memcmp(buf,s,19)) return 0;
    return utc - (s[20]=='+' ? 1 : -1) * (h*3600 + m*60);
}

static int starts(const char *s, const char *p) { return !strncmp(s,p,strlen(p)); }

static void record(char *s, size_t n) {
    if (memchr(s,0,n)) { rejected++; return; }
    s[n] = 0;
    if (n < 5 || digits(s,4) < 0 || s[4] != '-') return; // banners and continuation lines
    time_t when = n > 25 ? stamp(s) : 0;
    if (!when) { rejected++; return; }
    dated++;
    if (when < begin || when >= end) return;
    in_window++;
    char *kind = s+25;
    kind += strspn(kind," \t");
    char *msg = kind + strcspn(kind," \t");
    if (!*msg) return;
    *msg++ = 0;
    msg += strspn(msg," \t");
    for (char *p=msg; *p; p++) if (*p == '\t' || *p == '\r') *p = ' ';
    size_t len = strlen(msg);
    while (len && msg[len-1]==' ') msg[--len] = 0;
    if (!strcmp(kind,"Notification")) {
        if (!strcmp(msg,"Display is turned on")) on++;
        if (!strcmp(msg,"Display is turned off")) off++;
        if (!strcmp(msg,"Screen is locked")) locked++;
        if (!strcmp(msg,"Screen is unlocked")) unlocked++;
        return;
    }
    if (!strcmp(kind,"Sleep") && starts(msg,"Entering Sleep state due to '")) {
        sleep_count++;
        if (starts(msg,"Entering Sleep state due to 'Clamshell Sleep'")) lid++;
    } else if (!strcmp(kind,"Wake") && (starts(msg,"Wake from ") || starts(msg,"DarkWake to FullWake "))) {
        wake_count++;
    } else if (!strcmp(kind,"DarkWake") && starts(msg,"DarkWake from ")) {
        dark++;
    } else return;
    const char *source = strstr(msg," Using ");
    if (!source) return;
    source += 7;
    size_t nsrc = strcspn(source," (");
    if (nsrc == 2 && starts(source,"AC")) ac++;
    if (nsrc == 4 && (starts(source,"Batt") || starts(source,"BATT"))) battery++;
}

static long long ms(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC,&ts)) exit(1);
    return ts.tv_sec*1000LL + ts.tv_nsec/1000000;
}

static const char *scan(pid_t pid, int out, int err) {
    struct pollfd fds[] = {{out,POLLIN,0},{err,POLLIN,0}};
    char buf[32768], line[65536];
    size_t len = 0, total = 0;
    long long deadline = ms()+TIMEOUT_MS;
    for (;;) {
        long long left = deadline-ms();
        if (left <= 0) return "timeout";
        if (fds[0].fd < 0 && fds[1].fd < 0) {
            int status;
            pid_t done = waitpid(pid,&status,WNOHANG);
            if (done == pid) return WIFEXITED(status) && !WEXITSTATUS(status) ? NULL : "failed";
            if (done < 0) return "failed";
            poll(NULL,0,10);
            continue;
        }
        if (poll(fds,2,(int)left) < 0) { if (errno == EINTR) continue; return "io"; }
        for (int i=0; i<2; i++) {
            if (!fds[i].revents) continue;
            ssize_t got = read(fds[i].fd,buf,sizeof buf);
            if (got < 0) return "io";
            if (!got) {
                if (!i && len) return "partial";
                fds[i].fd = -1;
                continue;
            }
            if (i) return "diagnostic";
            total += got;
            if (total > LIMIT) return "limit";
            for (ssize_t j=0; j<got; j++) {
                if (buf[j]=='\n') { record(line,len); len=0; }
                else if (len < sizeof line-1) line[len++] = buf[j];
                else return "limit";
            }
        }
    }
}

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    for (int i=1;i<3;i++)
        if (!*argv[i] || strlen(argv[i])>10 || argv[i][strspn(argv[i],"0123456789")]) return 2;
    begin = atol(argv[1]); end = atol(argv[2]);
    if (begin <= 0 || end <= begin || end-begin > 604800 || end > time(NULL)+1) return 2;
    int out[2], err[2];
    if (pipe(out) || pipe(err)) return 1;
    pid_t pid = fork();
    if (pid < 0) return 1;
    if (!pid) {
        if (dup2(out[1],1)<0 || dup2(err[1],2)<0) _exit(1);
        close(out[0]); close(out[1]); close(err[0]); close(err[1]);
        char *env[] = {"LC_ALL=C","LANG=C","PATH=/usr/bin:/bin",NULL};
        execle("/usr/bin/pmset","pmset","-g","log",(char *)NULL,env);
        _exit(1);
    }
    close(out[1]); close(err[1]);
    const char *error = scan(pid,out[0],err[0]);
    if (error) {
        if (strcmp(error,"failed")) {
            kill(pid,SIGKILL);
            while (waitpid(pid,NULL,0)<0 && errno == EINTR) {}
        }
        puts(error);
    } else {
        printf("v2 %u %u %u %u %u %u %u %u %u %u %u %u %u\n",in_window,dated,
               sleep_count,wake_count,dark,lid,ac,battery,on,off,locked,unlocked,rejected);
    }
    return 0;
}
