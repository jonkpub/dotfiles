#!/bin/zsh
# Real scanner and access helper, isolated resource policy and slow checker.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
export WS=${WS:-$root/.build/workstation}
export REAL_TAGS=$root/.build/search-tags
tmp=$(mktemp -d "${TMPDIR:-/tmp}/search.XXXXXXXX")
export HOME=${tmp:A}
trap 'chmod 700 "$HOME/Projects/demo"; rm -r -- "$tmp"' EXIT
cd "$HOME"
mkdir -p sim/{bin,.build} Projects/demo
cat >sim/bin/workspace-search <<'SH'
#!/bin/sh
set -eu
test "$1" = budget
echo probe >> "$HOME/probes"
if test -f "$HOME/revoke"; then chmod 000 "$HOME/Projects/demo"; exit 1; fi
test ! -f "$HOME/pressure"
SH
cat >sim/.build/search-tags <<'SH'
#!/bin/sh
set -eu
if test "$1" = --check-stream && test -f "$HOME/slow"; then
    echo $$ > "$HOME/checker"
    touch "$HOME/pressure"
    sleep 2.1
fi
exec "$REAL_TAGS" "$@"
SH
chmod +x sim/bin/workspace-search sim/.build/search-tags
index() { "$WS" search-index "$HOME/sim" "$1" Projects/demo; }
rows() { sqlite3 -batch -bail -init /dev/null "$HOME/.local/share/dev-stack/search.db" 'SELECT count(*) FROM catalog'; }

print initial >Projects/demo/original.md
touch pressure
index add-text
index refresh-watch
[[ ! -e probes && $(rows) == 1 ]]
# Bulk growth in a formerly tiny scope must defer before the access batches.
for i in {1..255}; do print fixture >Projects/demo/$i.md; done
[[ $(index refresh-watch) == 'Catalog deferred' && $(rows) == 1 ]]
index refresh
[[ $(wc -l <probes) -eq 1 && $(rows) == 256 ]]

# Lose budget after the initial successful probe, with a live stream.
rm pressure
touch slow
: >probes
for i in {256..259}; do print added >Projects/demo/$i.md; done
[[ $(index refresh-watch) == 'Catalog deferred' && $(rows) == 256 ]]
[[ $(wc -l <probes) -eq 2 ]]
if kill -0 "$(<checker)" 2>/dev/null; then exit 1; fi
rm pressure slow
index refresh-watch
[[ $(rows) == 260 ]]

# Revoke while the policy command itself is in flight. Purge wins.
touch revoke
[[ $(index refresh-watch) == 'Catalog refreshed. 0 new or changed' && $(rows) == 0 ]]
print 'Search budget growth, interruption, cleanup, recovery and revocation passed'
