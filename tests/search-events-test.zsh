#!/bin/zsh
# Synthetic index command, real OS subscriptions. Shorten only the retry clock.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/search.XXXXXXXX")
export HOME=${tmp:A}
pid=''
cleanup() {
  if [[ -n $pid ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
  rm -r -- "$tmp"
}
trap cleanup EXIT
cd "$HOME"
# Exercise the real policy with fixed load and supply readings.
mkdir -p power/bat
cat > probe <<'SH'
#!/bin/sh
case "$*" in
  '-g batt') cat power/bat/status ;;
  '-n hw.activecpu'|_NPROCESSORS_ONLN) echo 2 ;;
  '-n vm.loadavg') echo "{ $(cat loadavg) }" ;;
  *) exit 1 ;;
esac
SH
chmod +x probe
sed -e 's|/usr/bin/pmset|./probe|g' -e 's|/usr/sbin/sysctl|./probe|g' \
    -e 's|/sys/class/power_supply|./power|g' -e 's|getconf |./probe |g' \
    -e 's|/proc/loadavg|./loadavg|g' "$root/bin/workspace-search" >policy
print '0.30 0.00 0.00' >loadavg
print Charging >power/bat/status
zsh policy budget
if [[ $OSTYPE == darwin* ]]; then print 'Battery Power'; else print Discharging; fi >power/bat/status
if zsh policy budget; then exit 1; fi
print Charging >power/bat/status
print '3.00 0.00 0.00' >loadavg
if zsh policy budget; then exit 1; fi
mkdir scope
touch catalog
cat > index <<'SH'
#!/bin/sh
set -eu
case "$3" in
  watch-path)
    echo check >> checks
    if test -f transient; then rm transient; exit 1; fi
    test ! -f revoked || exit 1
    echo "$HOME/scope"
    exit 0 ;;
  refresh-watch) ./loss stamp >> calls ;;
  *) exit 2 ;;
esac
case "$(cat mode)" in
  fail) exit 1 ;;
  empty) exit 0 ;;
  extra) echo 'Catalog refreshed. 1 new or changed'; echo unexpected ;;
  defer) echo 'Catalog deferred' ;;
  prolonged)
    if [ "$(wc -l <calls)" -lt 4 ]; then echo 'Catalog deferred'
    else echo 'Catalog refreshed. 1 new or changed'; fi ;;
  ok) echo 'Catalog refreshed. 1 new or changed' ;;
esac
SH
chmod +x index
flags=()
if [[ $OSTYPE == darwin* ]]; then flags=(-framework CoreServices -framework CoreFoundation); fi
"${CC:-cc}" -std=c11 -O2 -Wall -Wextra -Werror -DSEARCH_DEFER_MS=600 \
  "$root/native/search-watch.c" "${flags[@]}" -o watch
# Inject kernel flags directly: a queue overflow cannot be forced reliably
# with a fixed number of file creations on a shared machine.
cat > loss.c <<'C'
#define main adapter_main
#include "search-watch.c"
#undef main
#include <assert.h>
int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "stamp")) {
        printf("%lld\n", (long long)now_ms());
        return 0;
    }
    int fds[2];
    assert(!pipe(fds));
    active_fd = fds[0];
#ifdef __APPLE__
    wake_fd = fds[1];
    FSEventStreamEventFlags drop = kFSEventStreamEventFlagMustScanSubDirs |
        kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagUserDropped;
    FSEventStreamEventFlags detach = kFSEventStreamEventFlagRootChanged;
    for (int i = 0; i < 1000; i++) changed(NULL, NULL, 1, NULL, &drop, NULL);
    assert(receive_events() == DIRTY);
    struct pollfd p = {active_fd, POLLIN, 0};
    assert(poll(&p, 1, 0) == 0);
    changed(NULL, NULL, 1, NULL, &drop, NULL);
    changed(NULL, NULL, 1, NULL, &detach, NULL);
    assert(receive_events() == (DIRTY | DETACHED));
#else
    struct inotify_event overflow = {.wd = -1, .mask = IN_Q_OVERFLOW};
    assert(write(fds[1], &overflow, sizeof overflow) == sizeof overflow);
    assert(!fcntl(active_fd, F_SETFL, O_NONBLOCK));
    assert(receive_events() == (DIRTY | REBUILD | CATALOG));
#endif
    return 0;
}
C
"${CC:-cc}" -std=c11 -Wall -Wextra -Werror -I"$root/native" loss.c "${flags[@]}" -o loss
./loss
start() {
  : >calls
  : >checks
  : >err
  : >out
  print "$1" >mode
  ./watch "$HOME/scope" "$HOME/index" "$HOME" scope "$HOME/catalog" >out 2>err &
  pid=$!
}
expect_calls() {
  local i
  for i in {1..240}; do
    [[ $(wc -l <calls) -ge $1 ]] && return 0
    sleep .05
  done
  print -u2 "Expected $1 refreshes in $(<mode) mode, got $(wc -l <calls)"
  cat err >&2
  return 1
}
expect_stop() {
  local i rc=0
  for i in {1..100}; do
    kill -0 "$pid" 2>/dev/null || break
    sleep .05
  done
  if kill -0 "$pid" 2>/dev/null; then print -u2 'Watcher still running'; return 1; fi
  wait "$pid" || rc=$?
  pid=''
  if [[ $rc != 1 || $(wc -l <calls) -ne $1 ]]; then
    print -u2 "Watcher exited $rc in $(<mode) mode after $(wc -l <calls) refreshes; expected exit 1 after $1"
    return 1
  fi
}
for mode in empty extra fail; do
  start "$mode"
  expect_calls 1
  expect_stop 3
  [[ ! -s out ]]
done
# Three policy deferrals used to terminate the foreground watcher.
# A burst of writes must coalesce without shortening the backoff.
start prolonged
expect_calls 1
for i in {1..100}; do print "$i" >scope/change; done
expect_calls 4
# Measure the refreshes themselves. Under load the test process can be
# descheduled across a retry, making a mid-delay sleep/count check racy.
awk 'NR > 1 && $1-last < delay {exit 1}
     {last=$1; delay=NR==1 ? 600 : delay*2}
     END {if (NR != 4) exit 1}' calls
for i in {1..100}; do [[ -s out ]] && break; sleep .02; done
[[ $(wc -l <calls) -eq 4 && $(wc -l <out) -eq 1 ]]
[[ $(grep -c deferred err) -eq 1 ]]
touch revoked
print removed >>catalog
expect_stop 4
rm revoked
start defer
expect_calls 1
# Wait for the child to finish before releasing pressure.
for i in {1..100}; do [[ -s err ]] && break; sleep .02; done
[[ -s err ]]
print ok >mode
expect_calls 2
for i in {1..100}; do [[ -s out ]] && break; sleep .02; done
[[ $(wc -l <out) -eq 1 && $(wc -l <calls) -eq 2 ]]
# A catalog-only write revalidates without starting another scan.
touch transient
print changed >>catalog
for i in {1..100}; do [[ $(wc -l <checks) -ge 2 ]] && break; sleep .02; done
[[ $(wc -l <checks) -eq 2 && $(wc -l <calls) -eq 2 ]]
touch revoked
print removed >>catalog
expect_stop 2
rm revoked
start defer
expect_calls 1
touch revoked
print removed >>catalog
expect_stop 1
rm revoked
start defer
expect_calls 1
rm catalog
expect_stop 1
print 'Search event retries, coalescing, recovery and revocation passed'
