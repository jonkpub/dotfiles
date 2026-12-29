#!/bin/zsh
# Run the real owner with fake providers. This test never creates an OS assertion.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
source_root=${0:A:h:h}
tmp=$(mktemp -d)
tmp=${tmp:A}
export HOME=$tmp PATH="$tmp:$PATH"
root=$tmp/test-root
host=$root/bin/workspace-host
ws=$root/.build/workstation
mkdir -p "$root/bin" "$root/.build"
cp "${WS:-$source_root/.build/workstation}" "$ws"
sed -e 's@/usr/bin/pgrep@trial-pgrep@g' -e 's@/usr/bin/pmset@trial-pmset@g' -e 's@/usr/sbin/scutil@trial-scutil@g' "$source_root/bin/workspace-host" >"$host"
trap '"$host" stop || true; sleep 0.2; rm -r -- "$tmp"' EXIT
cat > "$tmp/trial-pgrep" <<'SH'
#!/bin/sh
echo 157
SH
cat > "$tmp/trial-scutil" <<'SH'
#!/bin/sh
[ "$3" = Work ] && echo Connected
SH
cat > "$tmp/nmcli" <<'SH'
#!/bin/sh
echo 'wireguard:Work'
SH
cat > "$tmp/trial-pmset" <<'SH'
#!/bin/sh
case "$2" in
  batt) echo ' Battery 3%; discharging';;
  assertions)
    echo 'Listed by owning process:'
    echo ' pid 23(Other): [0] PreventUserIdleDisplaySleep'
    case "$(cat "$HOME/observed")" in
      awake) echo ' pid 157(Amphetamine): [0] PreventUserIdleSystemSleep';;
      display) echo ' pid 157(Amphetamine): [0] PreventUserIdleDisplaySleep';;
      broken) exit 1;;
    esac;;
esac
SH
cat > "$root/.build/workspace-assertion" <<'SH'
#!/bin/sh
echo "$1" >>"$HOME/active"
exec /bin/cat
SH
chmod +x "$host" "$root/.build/workspace-assertion" "$tmp"/trial-* "$tmp/nmcli"
power_start() { "$ws" power-start "$root" "$1" >/dev/null; }
power_stop() { "$ws" control "$root" stop >/dev/null; sleep 0.1; }
panel() { "$ws" monitor "$root" power no no "$@"; }
stats() { "$host" power-stats; }
[[ $(stats) == 'off 0 0 0 0 0' ]]
[[ $(panel 'vpn Work') == *'awake-vpn576f726b'* ]]
[[ $(panel 'below 10') == *'awake-below10'* ]]
"$host" vpn Work
if "$host" vpn Wrong; then exit 1; fi
if [[ $OSTYPE != darwin* ]]; then
  if power_start 'drive 15' 2>/dev/null; then exit 1; fi
  if power_start 'compare ac' 2>/dev/null; then exit 1; fi
  print 'Unsupported power modes rejected'
  exit 0
fi
print awake > "$HOME/observed"
power_start 'compare below 10 + vpn Work'
[[ $(stats) == 'off 1 1 0 0 '* ]]
[[ $(panel) == *'1 checked · 0 differences'* ]]
[[ $(panel history) == *'expected awake, observed awake'* ]]
[[ ! -e "$HOME/active" ]]
power_start 'compare display forever'
[[ $(stats) == 'off 2 2 1 0 '* ]]
[[ ! -e "$HOME/active" ]]
power_stop
power_start 'compare week'
[[ $(stats) == 'off 1 1 0 0 '* && $(panel) == *'10080 min left'* ]]
if power_start 'compare forever' 2>/dev/null; then exit 1; fi
[[ ! -e "$HOME/active" && $(panel) != *'Extend by 15 minutes'* ]]
power_stop
print broken > "$HOME/observed"
power_start 'compare forever'
[[ $(stats) == 'off 1 0 0 1 '* ]]
power_start 'drive 15'
[[ $(stats) == 'awakedisk 2 '* ]]
power_start 'display forever'
[[ $(stats) == 'displaydisk 3 '* ]]
[[ $(<"$HOME/active") == $'awakedisk\ndisplaydisk' ]]
id=$(panel | awk -F'\t' '$1~/^end-/ && $3~/Disks/ {print substr($1,5)}')
[[ $id == <-> ]]
"$ws" control "$root" "end-$id" >/dev/null
[[ $(stats) == 'display 2 '* ]]
power_stop
[[ $(stats) == 'off 0 0 0 1 '* ]]
[[ $("$host" power-history | wc -l) -le 64 ]]
if "$host" power-history | grep -iE 'Work|576f726b|vpn|below|battery'; then exit 1; fi
print 'Comparison never inhibited sleep, mixed drive sessions and anonymous history passed'
