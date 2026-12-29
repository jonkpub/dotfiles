#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
cd "${0:A:h:h}"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/XXXXXX")
cleanup() {
  if [[ -s $scratch/pid ]]; then kill "$(<"$scratch/pid")" 2>/dev/null || :; fi
  rm -r -- "$scratch" </dev/null
}
trap cleanup EXIT
export HOME=${scratch:A}
export PATH="$HOME:$PATH"
source tests/fixtures/prepare-launcher.zsh
launcher_fixture "$PWD"
"$HOME/dotfiles/bin/workspace" dashboard
[[ $(<"$HOME/invoked") == ext:dotfiles/status && ! -e $HOME/leaked ]]
if bin/workspace switchblade --unknown; then exit 1; fi
bin/dev-stack doctor --json | grep -F '"conflicts":[]' >/dev/null
bin/dev-stack provision --json | grep -F '"applied":false' >/dev/null
if bin/dev-stack resolve --apply fake; then exit 1; fi >/dev/null 2>&1
if bin/workspace-action queue install/bogus-0; then exit 1; fi
[[ ! -e $HOME/.local/share/workstation/activity ]]
if [[ -f .build/switchblade-template.wasm ]]; then
  mkdir "$HOME/one" "$HOME/two"
  bin/workspace-pair "$HOME/one"
  bin/workspace-pair "$HOME/two"
  cmp "$HOME/one/plugin.wasm" "$HOME/two/plugin.wasm"
  ! cmp -s "$HOME/one/plugin.wasm" .build/switchblade-template.wasm
  ln -s "$HOME/one" "$HOME/redirect"
  if bin/workspace-pair "$HOME/two" "$HOME/redirect"; then exit 1; fi
fi
if (( EUID != 0 )); then
  mkdir -p "$HOME/.local/share"
  chmod 555 "$HOME/.local/share"
  if bin/workspace setup --apply --no-sync --no-switchblade > "$HOME/check" 2>&1; then exit 1; fi
  chmod 755 "$HOME/.local/share"
  grep -q 'Cannot write .*local/share' "$HOME/check"
fi
print 'Desktop CLI and pairing passed'
