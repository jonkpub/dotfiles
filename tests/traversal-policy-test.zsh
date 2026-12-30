#!/bin/zsh
# Actual linked Blood policy readback plus isolated simulated failure binary.
# Never create File Provider placeholders or inspect real user data.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
ws=${WS:-$root/.build/workstation}
tmp=$(mktemp -d)
tmp=${tmp:A}
trap 'rm -r -- "$tmp" </dev/null' EXIT
"${CC:-cc}" -std=c11 -Wall -Wextra -Werror "$root/tests/fixtures/traversal-guard-faults.c" -o "$tmp/faults"
"$tmp/faults"
export HOME=$tmp/home
mkdir -p "$HOME/Projects/demo" "$HOME/dotfiles/.build" "$HOME/fake-bin"
print 'fixture' > "$HOME/Projects/demo/local.txt"
if [[ $OSTYPE == darwin* ]]; then
    [[ $("$ws" traversal-policy) == darwin:off ]]
    [[ $("$ws" sqlite-policy) == darwin:verified ]]
    "$root/bin/build-workspace-window"
    window="$root/.build/Workspace Files.app/Contents/MacOS/workspace-window"
    [[ $("$window" --traversal-policy) == darwin:off ]]
    # Actual Cocoa readback and Blood local browsing succeed; the separate
    # existing window suite exercises Cocoa selection/list operations.
    [[ $("$ws" monitor "$HOME/dotfiles" files no no) == *Projects* ]]
    for name in bfd fd fdfind; do
        print '#!/bin/zsh\nprint invoked >> "$HOME/finder-ran"\nexit 99' > "$HOME/fake-bin/$name"
        chmod 700 "$HOME/fake-bin/$name"
    done
    result=$(PATH="$HOME/fake-bin:$PATH" "$ws" monitor "$HOME/dotfiles" files no no walk:fixture)
    [[ $result == *'child policy unverified'* ]]
    [[ ! -e "$HOME/finder-ran" ]]
    # SQLite is the same Blood binary in a separately guarded child, linked
    # against the system C library. Verify the actual local SQL boundary and
    # the exact protocol (pipe text, NULL/empty, transactions, FTS5, busy wait).
    dbdir="$HOME/.local/share/dev-stack"
    mkdir -p "$dbdir"
    chmod 700 "$HOME/.local" "$HOME/.local/share" "$dbdir"
    db="$dbdir/monitor.db"
    query() { print -rn -- "$2" | "$ws" sqlite-exec "$1" "$db"; }
    [[ $(query write "CREATE TABLE sample(x TEXT); INSERT INTO sample VALUES('one'); CREATE VIRTUAL TABLE probe USING fts5(body); INSERT INTO probe VALUES('fixture'); SELECT NULL,'a|b',42; SELECT 'x',NULL;") == $'|a|b|42\nx|' ]]
    [[ $(query read "SELECT count(*) FROM sample; SELECT count(*) FROM probe WHERE probe MATCH 'fixture';") == $'1\n1' ]]
    if query write "BEGIN IMMEDIATE; INSERT INTO sample VALUES('uncommitted'); SELECT invalid_column FROM sample; COMMIT;"; then exit 1; fi
    [[ $(query read 'SELECT count(*) FROM sample;') == 1 ]]
    if query read "INSERT INTO sample VALUES('read-only');"; then exit 1; fi
    if query write "ATTACH DATABASE '$tmp/escaped.db' AS escaped;"; then exit 1; fi
    [[ ! -e "$tmp/escaped.db" ]]
    query write 'VACUUM;' >/dev/null
    if print -rn 'CREATE TABLE escaped(x);' | "$ws" sqlite-exec write "$dbdir/other.db"; then exit 1; fi
    [[ ! -e "$dbdir/other.db" ]]
    ln -s "$tmp/nonexistent" "$db-wal"
    if query read 'SELECT count(*) FROM sample;'; then exit 1; fi
    unlink "$db-wal"
    mv "$db" "$dbdir/saved.db"
    ln -s "$dbdir/saved.db" "$db"
    if query read 'SELECT count(*) FROM sample;'; then exit 1; fi
    unlink "$db"
    mv "$dbdir/saved.db" "$db"
    ln "$db" "$dbdir/hard.db"
    if query read 'SELECT count(*) FROM sample;'; then exit 1; fi
    unlink "$dbdir/hard.db"
    chmod 755 "$dbdir"
    if query read 'SELECT count(*) FROM sample;'; then exit 1; fi
    chmod 700 "$dbdir"
    # The standard home deny-delete ACL is safe; grants not reflected in mode
    # bits on the DB, private parent, or executable/ancestor must be refused.
    /bin/chmod +a 'everyone deny delete' "$HOME"
    [[ $(query read 'SELECT count(*) FROM sample;') == 1 ]]
    /bin/chmod +a 'everyone allow write' "$db"
    if query read 'SELECT count(*) FROM sample;'; then exit 1; fi
    /bin/chmod -a 'everyone allow write' "$db"
    /bin/chmod +a 'everyone allow add_file' "$dbdir"
    if query read 'SELECT count(*) FROM sample;'; then exit 1; fi
    /bin/chmod -a 'everyone allow add_file' "$dbdir"
    mkdir -m 700 "$tmp/exe"
    cp "$ws" "$tmp/exe/workstation"
    chmod 700 "$tmp/exe/workstation"
    [[ $("$tmp/exe/workstation" sqlite-policy) == darwin:verified ]]
    /bin/chmod +a 'everyone allow write' "$tmp/exe/workstation"
    # The global process guard is still active, but this untrusted executable
    # must not route SQLite work or accept a forged inherited self identity.
    [[ $("$tmp/exe/workstation" traversal-policy) == darwin:off ]]
    [[ $("$tmp/exe/workstation" links linux) == *AGENTS.md* ]]
    if WORKSTATION_SQL_SELF="$ws" "$tmp/exe/workstation" sqlite-policy >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
    grep -Fq 'Guarded SQLite process identity unavailable' "$tmp/err"
    if print -rn "INSERT INTO sample VALUES('unsafe');" | WORKSTATION_SQL_SELF="$ws" "$tmp/exe/workstation" sqlite-exec write "$db"; then exit 1; fi
    [[ $(query read 'SELECT count(*) FROM sample;') == 1 ]]
    mkdir -p "$tmp/unsafe-home/Projects/demo"
    if HOME="$tmp/unsafe-home" WORKSTATION_SQL_SELF="$ws" "$tmp/exe/workstation" search-index "$root" add Projects/demo; then exit 1; fi
    [[ ! -e "$tmp/unsafe-home/.local" ]]
    /bin/chmod -a 'everyone allow write' "$tmp/exe/workstation"
    /bin/chmod +a 'everyone allow add_file' "$tmp/exe"
    if "$tmp/exe/workstation" sqlite-policy >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
    grep -Fq 'Guarded SQLite process identity unavailable' "$tmp/err"
    /bin/chmod -a 'everyone allow add_file' "$tmp/exe"
    [[ $("$tmp/exe/workstation" sqlite-policy) == darwin:verified ]]
    /bin/chmod -a 'everyone deny delete' "$HOME"
    ln -s "$HOME" "$tmp/home-alias"
    if print -rn 'SELECT count(*) FROM sample;' | HOME="$tmp/home-alias" "$ws" sqlite-exec read "$tmp/home-alias/.local/share/dev-stack/monitor.db"; then exit 1; fi
    python3 - "$db" "$ws" <<'PYBUSY'
import sqlite3,subprocess,sys,time
path,binary=sys.argv[1:]
conn=sqlite3.connect(path)
conn.execute('BEGIN IMMEDIATE')
start=time.monotonic()
try:
    p=subprocess.run([binary,'sqlite-exec','write',path],input=b"INSERT INTO sample VALUES('busy');",capture_output=True,timeout=9)
    elapsed=time.monotonic()-start
    assert p.returncode and elapsed >= 4.5, (p.returncode,elapsed)
finally:
    conn.rollback();conn.close()
PYBUSY
    [[ $(query read 'SELECT count(*) FROM sample;') == 1 ]]
    # A forged environment value must not become the executable. Real indexed
    # search uses the kernel-derived self child, not PATH sqlite3 or a marker.
    print '#!/bin/zsh\nprint invoked >> "$HOME/fake-sql-ran"\nexit 99' > "$HOME/fake-bin/sqlite3"
    chmod 700 "$HOME/fake-bin/sqlite3"
    WORKSTATION_SQL_SELF="$HOME/fake-bin/sqlite3" PATH="$HOME/fake-bin:$PATH" "$ws" search-index "$root" add Projects/demo >/dev/null
    [[ $(WORKSTATION_SQL_SELF="$HOME/fake-bin/sqlite3" PATH="$HOME/fake-bin:$PATH" "$ws" monitor "$root" files no no index:local) == *local.txt* ]]
    [[ ! -e "$HOME/fake-sql-ran" ]]
    for name in git btoml; do
        print '#!/bin/zsh\nprint invoked >> "$HOME/fake-project-ran"\nexit 99' > "$HOME/fake-bin/$name"
        chmod 700 "$HOME/fake-bin/$name"
    done
    if PATH="$HOME/fake-bin:$PATH" "$ws" monitor "$root" enroll no no "$HOME/Projects/demo"; then exit 1; fi
    if PATH="$HOME/fake-bin:$PATH" "$ws" monitor "$root" sync no yes; then exit 1; fi
    [[ ! -e "$HOME/fake-project-ran" ]]
else
    [[ $("$ws" traversal-policy) == linux:unchanged ]]
fi
if [[ ${1:-} == --failure-build ]]; then
    export HOME="$tmp/failure-home"
    mkdir -p "$HOME/Projects/demo" "$HOME/dotfiles/.build"
    # Compile the exact unchanged Blood source against an alternate fake C
    # shim in a disposable synthetic project. The production binary has no
    # environment override. Test both set and readback failure before requests.
    cp -R "$root/core" "$tmp/core"
    cat > "$tmp/core/traversal_guard.c" <<'C'
#include <stdlib.h>
#include <string.h>
static int which(const char *name) { const char *v=getenv("TEST_POLICY_FAULT"); return v && !strcmp(v,name); }
int workspace_traversal_enable(void) { return !which("set"); }
int workspace_traversal_readback(void) { return !which("readback"); }
C
    (cd "$tmp/core" && BLOOD_DB="$tmp/fake-cache" blood build -o "$tmp/fail-workstation")
    for failure in set readback; do
        if TEST_POLICY_FAULT=$failure "$tmp/fail-workstation" monitor "$HOME/dotfiles" files no no >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
        grep -Fq 'No verified no-hydration process policy' "$tmp/err"
        [[ ! -s "$tmp/out" ]]
        if TEST_POLICY_FAULT=$failure "$tmp/fail-workstation" search-index "$HOME/dotfiles" add Projects/demo >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
        grep -Fq 'No verified no-hydration process policy' "$tmp/err"
        [[ ! -e "$HOME/.local/share/dev-stack/search.db" ]]
        if TEST_POLICY_FAULT=$failure "$tmp/fail-workstation" cloud-plan "$HOME/Documents/missing" personal >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
        grep -Fq 'No verified no-hydration process policy' "$tmp/err"
    done
fi
print 'Native traversal policy, exact readback, and simulated failure fixtures passed'
