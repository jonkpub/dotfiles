#!/usr/bin/env bash
# Exercise the actual profile installers in an isolated HOME. A candidate
# patch is applied to the clone, not the caller's checkout.
set -euo pipefail
source_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
expected=${1:?expected Blood version required}
patch=${2:-}
[[ $expected =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
if [[ -n $patch ]]; then [[ $patch == /* && -f $patch ]]; fi
export HOME="$(mktemp -d)"
trap 'rm -rf -- "$HOME"' EXIT
export XDG_DATA_HOME="$HOME/.local/share" XDG_CONFIG_HOME="$HOME/.config" XDG_CACHE_HOME="$HOME/.cache" XDG_STATE_HOME="$HOME/.local/state"
git clone --no-hardlinks "$source_root" "$HOME/dotfiles"
cd "$HOME/dotfiles"
if [[ -n $patch && -s $patch ]]; then
  git apply --check "$patch"
  git apply "$patch"
fi
# Reject a missing or wrong patch before downloading/building anything.
grep -Eq "^[0-9a-f]{64}  blood-${expected//./[.]}-linux-x86_64[.]tar[.]gz$" core/SHA256SUMS
bash environments/setup.sh headless --apply --skip-packages
export PATH="$HOME/.local/bin:$PATH"
[[ $(blood --version) == "blood $expected "* ]]
test ! -e "$HOME/AGENTS.md"
test ! -e "$HOME/.zshrc"
test ! -e "$HOME/.gitconfig"
bash environments/verify.sh headless
bash environments/setup.sh agent --apply --skip-packages --provider codex
bash environments/verify.sh agent
[[ $(blood --version) == "blood $expected "* ]]
test -L "$HOME/.codex/AGENTS.md"
test -L "$HOME/AGENTS.md"
test -L "$HOME/.agents/skills/anomaly-stack"
test -L "$HOME/.agents/skills/blood"
test "$(readlink "$HOME/.agents/skills/blood")" = "$HOME/dotfiles/.build/runtime/blood/share/skill"
test "$(cat "$HOME/.agents/skills/blood/.version")" = "$expected"
test -f "$HOME/.agents/skills/blood/SKILL.md"
test ! -e "$HOME/.zshrc"
test ! -e "$HOME/.gitconfig"
printf '%s\n' 'user-owned provider guidance' > "$HOME/.codex/AGENTS.md.preserve"
rm "$HOME/.codex/AGENTS.md"
mv "$HOME/.codex/AGENTS.md.preserve" "$HOME/.codex/AGENTS.md"
bash environments/setup.sh agent --apply --skip-packages --provider codex
grep -Fxq 'user-owned provider guidance' "$HOME/.codex/AGENTS.md"
bash environments/verify.sh agent
dev-stack doctor --json
# A user-owned stale skill must not masquerade as the verified release.
test -L "$HOME/.agents/skills/blood"
rm -- "$HOME/.agents/skills/blood"
mkdir -- "$HOME/.agents/skills/blood"
printf '%s\n' 'user-owned Blood skill' > "$HOME/.agents/skills/blood/SKILL.md"
printf '%s\n' '0.0.0' > "$HOME/.agents/skills/blood/.version"
if bash environments/verify.sh agent; then
  printf '%s\n' 'verification accepted a stale Blood skill' >&2
  exit 1
fi
grep -Fxq 'user-owned Blood skill' "$HOME/.agents/skills/blood/SKILL.md"
