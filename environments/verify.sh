#!/usr/bin/env bash
set -euo pipefail
[[ $# == 1 && ( $1 == headless || $1 == agent ) ]] || exit 2
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
for name in blood-toolchain workstation; do "$root/bin/tools" "$name" --verify; done
export PATH="$HOME/.local/bin:$PATH"
tools=$HOME/Projects/personal
bash "$tools/blood-toolchain/environments/verify.sh" "$1"
for name in workspace dev-stack; do
  [[ -L $HOME/.local/bin/$name && $(readlink "$HOME/.local/bin/$name") == "$tools/workstation/bin/$name" ]]
done
dev-stack doctor --json
workspace configs --json
if [[ $1 == agent ]]; then
  [[ $(opencode --version) == 'opencode v2.6.7' ]]
  [[ -f $HOME/AGENTS.md && -f $HOME/.agents/skills/anomaly-stack/SKILL.md ]]
  [[ -f $HOME/.local/share/workstation/SYSTEM_MAP.md && -f $HOME/.local/share/workstation/BLOOD_CONTEXT.md ]]
fi
