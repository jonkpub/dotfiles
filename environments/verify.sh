#!/usr/bin/env bash
set -euo pipefail
[[ $# == 1 && ( $1 == headless || $1 == agent ) ]] || exit 2
export PATH="$HOME/.local/bin:$PATH"
[[ $(blood --version) == 'blood 0.0.26 '* ]]
[[ $(thorn --version) == 'thorn 0.3.12' ]]
[[ $(casket --version) == 'casket 0.1.0' ]]
[[ $(node --version) == v24.22.3 ]]
for tool in blood thorn casket node npm blood-tools bgrep bfd bdu bjq bawk bdiff bsort bcsv btoml bpm bhash bwc bsed blood-sd blood-loc bbat; do command -v "$tool"; "$tool" --version; done
[[ $(printf 'x\ny\n' | bgrep -n '^y$') == '2:y' ]]
[[ $(printf '{"v":[2,3]}\n' | bjq -r '.v | add') == 5 ]]
bash "$(dirname -- "${BASH_SOURCE[0]}")/verify-blood-cli.sh"
if [[ $1 == agent ]]; then
  version=$(XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}" XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}" XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}" XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}" opencode --version)
  printf '%s\n' "$version"
  [[ "$version" == 'opencode v2.6.7' ]]
  [[ -f "$HOME/AGENTS.md" && -f "$HOME/.agents/skills/anomaly-stack/SKILL.md" && -f "$HOME/.local/share/workstation/SYSTEM_MAP.md" ]]
  expected_skill_version=$(blood --version | awk '{print $2}')
  [[ -f "$HOME/.agents/skills/blood/SKILL.md" && -f "$HOME/.agents/skills/blood/.version" && $(cat "$HOME/.agents/skills/blood/.version") == "$expected_skill_version" ]] || {
    printf 'Blood skill does not match compiler; existing skill is untouched.\n' >&2
    exit 1
  }
fi
