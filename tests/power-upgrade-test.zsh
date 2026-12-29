#!/bin/zsh
# Run the pre-upgrade owner against the compatible power-state protocol.
# Only fake observations and assertion leases are allowed, even on failure.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
[[ $OSTYPE == darwin* ]] || exit 0
unset WORKSPACE_POWER_NOTIFY WORKSPACE_TRIAL_PAUSE
zmodload zsh/datetime
source_root=${0:A:h:h}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/power-upgrade.XXXXXXXX")
tmp=${tmp:A}
root=$tmp/test-root
host=$root/bin/workspace-host
ws=$root/.build/workstation
export HOME=$tmp PATH="$tmp:$PATH"
dir=$HOME/.local/share/workstation/service/power
mkdir -p "$root/bin" "$root/.build" "$dir"
cp "${WS:-$source_root/.build/workstation}" "$ws"
trap 'touch "$HOME/release"; if [[ -x $host ]]; then "$host" stop || true; fi; sleep 0.2; rm -r -- "$tmp"' EXIT
install_fixture() {
  sed -e 's@/usr/bin/pgrep@trial-pgrep@g' -e 's@/usr/bin/pmset@trial-pmset@g' \
    -e 's@/usr/bin/caffeinate@/usr/bin/false@g' \
    -e 's@^touch "$dir/ready"@print $$ > "$HOME/owner-pid"; touch "$dir/ready"@' \
    > "$host.new"
  chmod +x "$host.new"
  mv "$host.new" "$host"
}
cat > "$tmp/trial-pgrep" <<'SH'
#!/bin/sh
echo 157
SH
cat > "$tmp/trial-pmset" <<'SH'
#!/bin/sh
if [ -f "$HOME/block" ]; then
  touch "$HOME/blocked"
  i=0
  while [ "$i" -lt 80 ]; do
    i=$((i+1))
    [ -f "$HOME/release" ] && break
    sleep 0.05
  done
  touch "$HOME/returned"
fi
echo 'Listed by owning process:'
echo ' pid 157(Amphetamine): [0] PreventUserIdleSystemSleep'
echo 'No kernel assertions.'
SH
cat > "$root/.build/workspace-assertion" <<'SH'
#!/bin/sh
echo "held $1" >> "$HOME/leases"
if [ "${2:-}" = --ack ]; then echo held; fi
cat
echo released >> "$HOME/leases"
SH
chmod +x "$tmp"/trial-* "$root/.build/workspace-assertion"
rpc() { "$host" rpc "$ws" "$1"; }
resume() { "$host" power-resume "$ws"; }
report() { "$host" power-trial; }
stats() { "$host" power-stats; }
wait_for() {
  for _ in {1..40}; do
    if "$@"; then return 0; fi
    sleep 0.05
  done
  return 1
}
gone() { [[ $("$host" list) == '[]' ]]; }
released() { [[ $(tail -1 "$HOME/leases") == released ]]; }
interrupt() {
  local pid=$(<"$HOME/owner-pid")
  [[ $pid == <2-> && $(ps -p "$pid" -o command=) == *"$host owner $ws"* ]]
  kill -"$1" "$pid"
  wait_for gone
}
# This is the unmodified a7235bd:bin/workspace-host, kept as non-executable
# test data so an exported or shallow checkout tests the real old protocol.
legacy=$source_root/tests/fixtures/workspace-host-v2.txt
[[ -f "$legacy" && ! -L "$legacy" &&
    $(shasum -a 256 < "$legacy" | awk '{print $1}') == 829d1b8641fdf1c807ffa5a1372556ad1be411fa8c4aaf3f111e948c85e56a01 ]]
old_owner() {
  install_fixture < "$legacy"
  rpc display-comparezweek
  old_pid=$(<"$HOME/owner-pid")
  saved=$("$ws" power-state "$root" week)
  read -r wid expected begin expiry <<< "$saved"
  [[ $expected == display && $expiry == $((begin+604800)) && $(stats) == 'off 1 1 1 0 '* ]]
  install_fixture < "$source_root/bin/workspace-host"
  resume
  [[ $(<"$HOME/owner-pid") == $old_pid && ! -e $dir/power-trial ]]
  [[ $("$ws" monitor "$root" power no no) == *'timing unavailable'* ]]
}
# The old owner unlinks sessions on TERM. Totals alone cannot authorize
# a new week or reconstruct its deadline.
check_upgrade() {
  old_owner
  interrupt TERM
  wait_for test ! -e "$dir/sessions"
  resume
  [[ ! -e $dir/power-trial && $(stats) == 'off 0 1 1 0 '* ]]
  old_owner
  rpc awake-forever
  [[ $(<"$HOME/leases") == 'held awake' ]]
  interrupt KILL
  wait_for grep -q released "$HOME/leases"
  resume
  resume
  [[ $("$ws" power-state "$root" week) == "$saved" ]]
  [[ $(report) == "running $saved "*' 1 0 2 2 1 legacy' ]]
  [[ $(stats) == "off 1 2 2 1 $begin" ]]
  [[ $("$ws" monitor "$root" power no no) == *'Legacy totals have no sample timestamps'* ]]
  [[ $(<"$HOME/leases") == $'held awake\nreleased' ]]
  "$host" stop
  print 'Legacy upgrade, expiry evidence and crash recovery passed'
}
check_upgrade

# Missing Downloads is an unavailable sensor. An empty, accessible
# Downloads folder is a confirmed negative. Neither votes while paused.
rpc awake-comparezdownloads
[[ $(stats) == 'off 1 0 0 1 '* ]]
"$host" stop
mkdir "$HOME/Downloads"
rpc awake-comparezdownloads
id=$("$host" list | sed -E 's/.*"id":([0-9]+).*/\1/')
[[ $id == <1-> ]]
before=$(stats)
[[ $before == 'off 1 1 1 0 '* ]]
rpc "pause-$id"
[[ $(stats) == "$before" ]]
rpc "pause-$id"
[[ $(stats) == 'off 1 2 2 0 '* ]]
"$host" stop

# A blocked observation must not retain the lease after owner SIGKILL.
: > "$HOME/leases"
rpc awake-forever
rpc awake-forever
touch "$HOME/block"
rpc awake-comparezforever &
client=$!
wait_for test -e "$HOME/blocked"
interrupt KILL
wait_for released
[[ ! -e $HOME/returned && $(grep -c '^held' "$HOME/leases") == 1 ]]
touch "$HOME/release"
wait_for test -e "$HOME/returned"
wait "$client" && exit 1
resume
[[ $(stats) == 'off 0 '* && $(grep -c '^released' "$HOME/leases") == 1 ]]
print 'Paused comparison and lease EOF passed'
