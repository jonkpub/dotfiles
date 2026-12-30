#!/bin/zsh
# The SDK's watcher must never fall back to the host's default HOME walk.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
repo=${0:A:h:h}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/XXXXXX")
tmp=${tmp:A}
cleanup() {
  if [[ -s $tmp/pid ]]; then kill "$(<"$tmp/pid")" 2>/dev/null || :; fi
  rm -rf -- "$tmp"
}
trap cleanup EXIT
export HOME=$tmp PATH="$tmp:$PATH"
source "$repo/tests/fixtures/prepare-launcher.zsh"
launcher_fixture "$repo"
export GH_TOKEN=fixture-only OPENAI_API_KEY=fixture-only SSH_AUTH_SOCK=/fixture-not-a-socket
export DOTFILES_AUTH_CANARY=fixture-only PYTHONPATH=/fixture-not-a-python-path
root=$HOME/dotfiles
store=$SWITCHBLADE_HOME
index=$store/.dotfiles-empty
pack=$store/config/extensions/dotfiles
state=$HOME/.local/share/workstation/service
start() { "$root/bin/workspace-switchblade" "$@"; }
reject() { if start "$@" >/dev/null 2>&1; then exit 1; fi; }
reject --start anything
touch "$HOME/unsupported"
reject --start
rm "$HOME/unsupported"
touch "$HOME/wrong-version"
reject --show
rm "$HOME/wrong-version"
touch "$store/dev-session.tsv"
reject --start
rm "$store/dev-session.tsv"
for alias in "$store/" "$store " "$store\\" "$HOME/.local/share/switchblade" "$HOME"; do
  SWITCHBLADE_HOME="$alias" reject --start
done
SWITCHBLADE_CONTROL_SOCK=$tmp/other reject --start
[[ ! -e $HOME/pid && ! -e $HOME/unexpected ]]
if [[ -d $index ]]; then rmdir "$index"; fi
ln -s "$HOME" "$index"
reject --start
unlink "$index"
mkdir "$index"
touch "$index/unexpected"
chmod 500 "$index"
reject --start
chmod 700 "$index"
rm "$index/unexpected"
reject --start
chmod 500 "$index"
start --start
[[ -f $HOME/pid && ! -e $HOME/shown ]]
start --show
print -rl -- --hidden --dev --root "$index" > "$tmp/expected"
cmp "$HOME/args" "$tmp/expected"
[[ -f $HOME/shown && ! -e $HOME/unexpected ]]
rm "$HOME/shown"
# Host replies are insufficient. Verify the socket, process, template,
# pairing, manifest and empty directory again before dispatch.
marker=$store/.dotfiles-launch
mv "$marker" "$marker.old"
reject --show
reject --open status
reject --start
sed -E 's/^[0-9]+ /1 /' "$marker.old" > "$marker"
reject --show
mv -f "$marker.old" "$marker"
# macOS can require write access to a directory for rename. Only
# the fixture moves it; both launcher probes still see mode 0500.
chmod 700 "$index"
mv "$index" "$store/old"
mkdir -m 500 "$index"
reject --show
rmdir "$index"
mv "$store/old" "$index"
chmod 500 "$index"
for item in "$state/plugin.sha256" "$state/key" "$pack/"{plugin.wasm,switchblade.toml} "$root/.build/switchblade-sdk"; do
  cp "$item" "$tmp/copy"
  print changed >> "$item"
  reject --open reveal
  cat "$tmp/copy" > "$item"
done
for problem in missing bad-kind nonempty; do
  touch "$HOME/$problem"
  reject --open reveal
  rm "$HOME/$problem"
done
[[ ! -e $HOME/shown && ! -e $HOME/invoked && ! -e $HOME/leaked ]]
start --show
[[ -f $HOME/shown ]]
cmp "$HOME/args" "$tmp/expected"
mv "$pack/plugin.wasm" "$tmp/prior"
cp "$tmp/prior" "$pack/plugin.wasm"
reject --show
[[ ! -e "$HOME/native-env-leaked" && ! -e "$HOME/native-home-leaked" ]]
print 'Managed launcher: empty native index, version, peer, extension and receipt checks passed'
