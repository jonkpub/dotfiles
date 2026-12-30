#!/usr/bin/env bash
# Desktop is offline. The two explicit Linux targets compose pinned tools.
set -euo pipefail
umask 077
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
usage() { echo 'Usage: bash environments/setup.sh desktop|headless|agent [--apply] [--skip-packages] [--provider NAME]'; }
die() { echo "environment: $*" >&2; exit 1; }
case ${1:-} in
  desktop|headless|agent) profile=$1; shift ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac
apply=no; packages=auto; provider=${ANOMALY_AGENT_PROVIDER:-auto}
while (( $# )); do
  case "$1" in
    --apply) apply=yes ;;
    --skip-packages) packages=no ;;
    --provider) shift; provider=${1:?missing provider} ;;
    *) usage >&2; exit 2 ;;
  esac
  shift
done
case $provider in auto|unknown|cursor|codex|opencode|antigravity) ;; *) die 'unknown provider' ;; esac
if [[ $profile == desktop ]]; then
  [[ $packages == auto ]] || die 'desktop leaves packages alone'
  if [[ $apply == yes ]]; then exec bash "$root/bootstrap.sh" --apply; fi
  exec bash "$root/bootstrap.sh" --preview
fi
python3 -I "$root/environments/provider.py" guide --provider "$provider"
[[ $(uname -sm) == 'Linux x86_64' ]] && getconf GNU_LIBC_VERSION >/dev/null || die 'requires glibc Linux x86-64'
if [[ $profile == agent && $root != "$HOME/dotfiles" ]]; then die 'agent requires ~/dotfiles'; fi
echo "Target: $profile. Install CLI tools, the Blood compiler, Thorn, Casket and the workstation CLI."
if [[ $profile == agent ]]; then echo 'Also install OpenCode, link missing context and skills, and generate private reports.'; fi
tools=$HOME/Projects/personal
for repo in blood-toolchain workstation; do "$root/bin/tools" "$repo" --checkout-only; done
if [[ $apply != yes ]]; then echo 'Preview only. Pass --apply to provision.'; exit 0; fi
for repo in blood-toolchain workstation; do "$root/bin/tools" "$repo" --checkout-only --apply; done
args=("$profile" --apply)
if [[ $packages == no ]]; then args+=(--skip-packages); fi
bash "$tools/blood-toolchain/environments/setup.sh" "${args[@]}"
export PATH="$HOME/.local/bin:$PATH"
"$root/bin/tools" workstation --apply
if [[ $profile == agent ]]; then
  "$tools/workstation/bin/workspace" apps --apply --only opencode
  for dir in "$HOME/.agents" "$HOME/.agents/skills"; do
    [[ -d $dir && ! -L $dir ]] || die "unexpected directory: $dir"
  done
  link_context() {
    if [[ ! -e $2 && ! -L $2 ]]; then ln -s -- "$1" "$2"; fi
    if [[ ! -L $2 || $(readlink "$2") != "$1" ]]; then echo "Preserved $2; review $1 manually."; fi
  }
  link_context "$root/skills/anomaly-stack" "$HOME/.agents/skills/anomaly-stack"
  link_context "$root/AGENTS.md" "$HOME/AGENTS.md"
  DOTFILES_SOURCE_DIR="$root" "$tools/workstation/bin/refresh-system-map" --apply
  python3 -I "$root/environments/provider.py" bridge --provider "$provider"
fi
exec bash "$root/environments/verify.sh" "$profile"
