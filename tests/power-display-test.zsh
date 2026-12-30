#!/bin/zsh
# A private fake logind and session provider exercise explicit display grants.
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
cp "$source_root/bin/workspace-host" "$host"
trap '"$host" stop || true; sleep 0.2; rm -r -- "$tmp"' EXIT
if (( $+commands[pkg-config] )) && pkg-config --exists gio-unix-2.0; then
  cc -Werror -Wall -Wextra "$source_root/native/workspace-display.c" $(pkg-config --cflags --libs gio-unix-2.0) -o "$tmp/check"
  if DBUS_SESSION_BUS_ADDRESS='' "$tmp/check" --probe; then exit 1; fi
  if DBUS_SESSION_BUS_ADDRESS="unix:path=$tmp/absent" "$tmp/check" --hold; then exit 1; fi
fi
if [[ $OSTYPE == darwin* ]]; then
  # Run just the Linux owner path against a synthetic power-state on macOS.
  sed -e 's/\$OSTYPE/$MOCK_OS/g' "$host" >"$host.linux"
  chmod 755 "$host.linux"
  mv "$host.linux" "$host"
  export MOCK_OS=linux-gnu
fi
cat >"$tmp/systemd-inhibit" <<'SH'
#!/bin/sh
[ "$1" = '--what=idle:sleep' ] || exit 2
shift 4
exec "$@"
SH
cat >"$root/.build/workspace-display" <<'SH'
#!/bin/sh
case "$1" in
  --probe) [ -f "$HOME/support" ];;
  --hold)
    [ -f "$HOME/grant" ] || exit 1
    echo held
    echo acquired >>"$HOME/events"
    cat
    echo released >>"$HOME/events";;
  *) exit 2;;
esac
SH
chmod +x "$tmp/systemd-inhibit" "$root/.build/workspace-display"
export DBUS_SESSION_BUS_ADDRESS="unix:path=$tmp/absent"
if [[ $OSTYPE != darwin* ]]; then
  if "$ws" power-start "$root" 'display 15' 2>/dev/null; then exit 1; fi
  [[ $("$ws" monitor "$root" power no no) == *'Display inhibition unavailable'* ]]
  touch "$tmp/support"
  [[ $("$ws" monitor "$root" power no no) == *'display-15'* ]]
fi
run() { "$host" rpc "$ws" "$1"; }
run awake-30
if run display-15; then exit 1; fi
[[ $("$host" power-stats) == 'awake 1 '* ]]
[[ $("$host" list) != *'"display"'* ]]
touch "$tmp/grant"
run display-15
[[ $("$host" power-stats) == 'display 2 '* ]]
"$host" stop
[[ $(<"$tmp/events") == $'acquired\nreleased' ]]
[[ $("$host" power-stats) == 'off 0 '* ]]
print 'Scoped display grant, prior session preservation on refusal and lease release passed'
