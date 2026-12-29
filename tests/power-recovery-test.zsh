#!/bin/zsh
# Journal recovery never uses real assertions or inspects any running app.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
unset WORKSPACE_POWER_NOTIFY
[[ $OSTYPE == darwin* ]] || exit 0
zmodload zsh/datetime
source_root=${0:A:h:h}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/power-recovery.XXXXXXXX")
tmp=${tmp:A}
export HOME=$tmp PATH="$tmp:$PATH"
root=$tmp/test-root
host=$root/bin/workspace-host
ws=$root/.build/workstation
dir=$HOME/.local/share/workstation/service/power
mkdir -p "$root/bin" "$root/.build" "$dir"
cp "${WS:-$source_root/.build/workstation}" "$ws"
sed -e 's@/usr/bin/osascript@trial-note@g' -e 's@/usr/bin/pgrep@trial-pgrep@g' -e 's@/usr/bin/pmset@trial-pmset@g' \
  -e 's@^touch "$dir/ready"@print $$ > "$HOME/owner-pid"; touch "$dir/ready"@' \
  "$source_root/bin/workspace-host" >"$host"
trap '"$host" stop || true; sleep 0.2; rm -r -- "$tmp"' EXIT
cat > "$tmp/trial-note" <<'SH'
#!/bin/sh
echo "$2" >> "$HOME/notices"
SH
chmod +x "$tmp/trial-note"
cat > "$tmp/trial-pgrep" <<'SH'
#!/bin/sh
echo 157
SH
cat > "$tmp/trial-pmset" <<'SH'
#!/bin/sh
if [ -e "$HOME/slow" ]; then sleep 3; fi
echo 'Listed by owning process:'
echo ' pid 157(Amphetamine): [0x5a] 00:10:12 PreventUserIdleDisplaySleep named: "test"'
echo 'No kernel assertions.'
SH
cat > "$root/.build/workspace-assertion" <<'SH'
#!/bin/sh
touch "$HOME/unexpected"
exit 1
SH
chmod +x "$host" "$root/.build/workspace-assertion" "$tmp"/trial-*
seed() {
  begin=$1 expiry=$(($1 + 604800))
  print -r -- "[{\"id\":789,\"mode\":\"compare\",\"reason\":\"week\",\"scope\":\"display\",\"started\":$begin,\"deadline\":$expiry},{\"id\":654,\"scope\":\"awake\",\"started\":$begin,\"deadline\":0,\"reason\":\"forever\"}]" > "$dir/sessions"
  print "awake 2 12 1 4 $begin" > "$dir/power-stats"
}
resume() { "$host" power-resume "$ws"; }
report() { "$host" power-trial; }
stats() { "$host" power-stats; }
panel() { "$ws" monitor "$root" power no no; }
interrupt() {
  local pid=$(<"$HOME/owner-pid")
  [[ $pid == <2-> && $(ps -p "$pid" -o command=) == *"$host owner $ws"* ]]
  kill -"$1" "$pid"
  for _ in {1..40}; do
    [[ $(report) == interrupted\ * ]] && return 0
    sleep 0.05
  done
  return 1
}

# Legacy data has totals but no last sample time. Preserve the deadline,
# explicitly mark an unknown gap, and discard every other stale session.
seed $((EPOCHSECONDS-900))
resume
[[ $(stats) == "off 1 13 1 5 $begin" ]]
[[ $(report) == "running 789 display $begin $expiry "*' 1 0 13 1 5 legacy' ]]
[[ $("$host" list) != *forever* && $(panel) == *'Seven-day comparison · running'* ]]
resume
[[ $(stats) == "off 1 13 1 5 $begin" ]]
# A live lock does not prove that the owner is sampling on schedule.
cp "$dir/power-trial" "$HOME/current"
print "running 789 display $begin $expiry $((EPOCHSECONDS-100)) 1 0 13 1 5 legacy" > "$dir/power-trial"
[[ $(report) == stale\ * && $(panel) == *'Seven-day comparison · stale'* ]]
mv "$HOME/current" "$dir/power-trial"
interrupt TERM
[[ $(stats) == "off 0 13 1 5 $begin" && $(panel) == *interrupted* ]]
mkdir -p "$dir/../../features"
touch "$dir/../../features/power.off"
resume
[[ $(report) == interrupted\ * ]]
unlink "$dir/../../features/power.off"
resume
[[ $(report) == "running 789 display $begin $expiry "*' 2 '*' 14 1 6 legacy' ]]
interrupt KILL
resume
[[ $(report) == "running 789 display $begin $expiry "*' 3 '*' 15 1 7 legacy' ]]
interrupt TERM
"$host" stop
resume
[[ $(report) == ended\ * && $("$host" list) == '[]' ]]

# Expiry while the owner was down: charge the missing interval only through
# the original deadline. Never take an extra sample or restart the week.
seed $((EPOCHSECONDS-604900))
print "running 789 display $begin $expiry $((expiry-240)) 2 180 12 1 4" > "$dir/power-trial"
[[ $(report) == overdue\ * ]]
resume
[[ $(report) == "expired 789 display $begin $expiry $((expiry-240)) 3 420 12 1 7" ]]
[[ $(stats) == "off 0 12 1 7 $begin" && $(panel) == *'Seven-day comparison · expired'* ]]
# Shorten the fixture's remaining lifetime without changing the 7-day span.
# The owner's own timer should finalize it and emit one opt-in notification.
[[ ! -e $HOME/notices ]]
export WORKSPACE_POWER_NOTIFY=1
seed $((EPOCHSECONDS-604797))
resume
[[ $(report) == running\ * ]]
for _ in {1..70}; do
  [[ $(report) == expired\ * && -s $HOME/notices && $(<"$HOME/notices") == *'comparison expired'* ]] && break
  sleep 0.1
done
[[ $(report) == "expired 789 display $begin $expiry "*' 1 0 13 1 5 legacy' ]]
[[ $(grep -c 'comparison expired' "$HOME/notices") == 1 ]]
[[ $(grep -c 'Comparison interrupted' "$HOME/notices") == 1 ]]
[[ $("$host" list) == '[]' ]]
[[ ! -e $HOME/unexpected ]]
print 'Legacy migration, TERM, SIGKILL, disabled recovery, offline stop and expiry gaps passed'

# Returning after the deadline cannot add a check. Simulate death before
# the next tick removes the expired session, then replay startup twice.
unset WORKSPACE_POWER_NOTIFY
seed $((EPOCHSECONDS-604798))
print "running 789 display $begin $expiry $((expiry-181)) 0 0 12 1 4" > "$dir/power-trial"
cp "$dir/sessions" "$HOME/late-sessions"
touch "$HOME/slow"
resume
[[ $(report) == "expired 789 display $begin $expiry $((expiry-181)) 1 181 12 1 7" ]]
for _ in {1..50}; do
  [[ ! -e $dir/ready ]] && break
  sleep 0.05
done
[[ ! -e $dir/ready ]]
unlink "$HOME/slow"
cp "$HOME/late-sessions" "$dir/sessions"
resume
resume
[[ $(stats) == "off 0 12 1 7 $begin" && $(report) == expired\ * ]]

# Corrupt records cannot be interpreted as a pre-upgrade journal.
seed $((EPOCHSECONDS-900))
line="running 789 display $begin $expiry $((begin+10)) 1 10 12 1 4"
for bad in "$line extra" "$line"$'\n'"$line" "${line/12 1 4/12 13 4}" \
    "${line/12 1 4/12 1 99999999999999999999}" "${line/$((begin+10))/$expiry}"; do
  print -r -- "$bad" > "$dir/power-trial"
  if report; then exit 1; fi
done
if resume; then exit 1; fi
[[ $(<"$dir/power-trial") == "$bad" && ! -e $dir/ready ]]
# A different session cannot claim a running report, even with valid totals.
print -r -- "${line/789 display/799 display}" > "$dir/power-trial"
if resume; then exit 1; fi
[[ $(<"$dir/power-trial") == "running 799 "* && ! -e $dir/ready ]]
print -r -- "$line" > "$dir/power-trial"
print '[]' > "$dir/sessions"
resume
[[ $(report) == "ended 789 display $begin $expiry "*' 12 1 '* ]]
[[ ! -e $HOME/unexpected ]]
print 'Late observation, expiry replay, corrupt records and interrupted stop passed'

# Automatic recovery refuses malformed evidence. Explicit offline stop must
# preserve damaged reports, drop all old sessions and let new ones start.
seed $((EPOCHSECONDS-900))
print 'bad trial' > "$dir/power-trial"
print 'bad stats' > "$dir/power-stats"
if resume; then exit 1; fi
[[ -f $dir/sessions && ! -e $HOME/unexpected ]]
"$host" stop
[[ ! -e $dir/sessions && ! -e $dir/power-trial && ! -e $dir/power-stats ]]
[[ $(cat "$dir"/invalid-trial.*) == 'bad trial' && $(cat "$dir"/invalid-stats.*) == 'bad stats' ]]
resume
[[ $("$host" list) == '[]' && ! -e $HOME/unexpected ]]
cat > "$root/.build/workspace-assertion" <<'SH'
#!/bin/sh
sleep 0.4
echo "$1" >> "$HOME/grants"
echo held
exec cat >/dev/null
SH
"$host" rpc "$ws" awake-15
[[ $(<"$HOME/grants") == awake && $("$host" list) != *compare* && ! -e $dir/power-trial ]]
"$host" stop
[[ $("$host" list) == '[]' ]]
print 'Explicit reset of malformed diagnostics and manual lease recovery passed'
