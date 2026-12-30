#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
cd "${0:A:h:h}"
sandbox="$(mktemp -d "${TMPDIR:-/tmp}/schedule.XXXXXXXX")"
sandbox="${sandbox:A}"
trap 'rm -rf -- "$sandbox"' EXIT
export HOME="$sandbox/home"
mkdir -p "$HOME" "$sandbox/bin"
for name in systemctl launchctl; do
  print -r -- '#!/bin/sh
echo "$@" >> "$HOME/calls"
exit 0' > "$sandbox/bin/$name"
done
print -r -- '#!/bin/sh
echo "$TEST_OS"' > "$sandbox/bin/uname"
chmod +x "$sandbox"/bin/*
export PATH="$sandbox/bin:$PATH"
for TEST_OS in Linux Darwin; do
  export TEST_OS
  if [[ "$TEST_OS" == Linux ]]; then
    file="$HOME/.config/systemd/user/org.jonkpub.dev-stack.timer"
  else
    file="$HOME/Library/LaunchAgents/org.jonkpub.dev-stack.plist"
  fi
  bin/schedule-stack --check >/dev/null
  [[ ! -e "$file" ]]
  bin/schedule-stack --apply >/dev/null
  [[ -f "$file" ]]
  bin/schedule-stack --apply >/dev/null
  bin/schedule-stack --remove >/dev/null
  [[ ! -e "$file" ]]
  print 'user-owned' > "$file"
  if bin/schedule-stack --apply >/dev/null 2>&1; then exit 1; fi
  grep -qx 'user-owned' "$file"
done
export TEST_OS=Linux
file="$HOME/.config/autostart/org.jonkpub.dev-stack.desktop"
for name in setsid flock timeout; do
  print -r -- '#!/bin/sh
echo "$@" >> "$HOME/portable"
exit 0' > "$sandbox/bin/$name"
  chmod +x "$sandbox/bin/$name"
done
bin/schedule-stack --check --portable >/dev/null
[[ ! -e "$file" ]]
bin/schedule-stack --apply --portable >/dev/null
grep -q -- 'schedule-stack" --watch' "$file"
grep -q -- '--watch' "$HOME/portable"
bin/schedule-stack --watch
grep -q -- 'schedule.lock .*--loop' "$HOME/portable"
bin/schedule-stack --remove >/dev/null
[[ ! -e "$file" ]]
print 'schedule fixtures: PASS'
