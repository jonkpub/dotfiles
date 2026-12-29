#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
cd "${0:A:h:h}"
sandbox="$(mktemp -d "${TMPDIR:-/tmp}/workstation.XXXXXXXX")"
sandbox="${sandbox:A}"
trap 'rm -rf -- "$sandbox"' EXIT
export HOME="$sandbox/home with spaces"
mkdir -p "$HOME/.agents/skills/anomaly-stack"
touch "$HOME/.agents/skills/anomaly-stack/"{SKILL,SYSTEM_MAP}.md

bin/refresh-system-map
map="$HOME/.local/share/workstation/SYSTEM_MAP.md"
grep -Fxq '## Anomaly development' "$map"
grep -Fq 'Prefer Blood tools' "$map"
grep -Fq 'anomaly-stack (ecosystem map:' "$map"
grep -Fq 'bpack ' "$map"

if [[ "$(uname -s)" == Linux ]]; then
  bin/agent-exchange --json | grep -Fq '"state":"missing"'
  [[ ! -e "$HOME/.local/share/workstation/agent-exchange" ]]
  bin/agent-exchange --apply
  bin/agent-exchange --json | grep -Fq '"state":"ready"'
  for child in Inbox Outbox Manifests; do
    [[ -d "$HOME/.local/share/workstation/agent-exchange/$child" ]]
  done
fi
mkdir "$sandbox/outside"
ln -s "$sandbox/outside" "$HOME/Projects"
if bin/new-agent-project --kind scratch --name example --apply; then exit 1; fi
[[ -z "$(ls -A "$sandbox/outside")" ]]
print 'workstation integration: PASS'
