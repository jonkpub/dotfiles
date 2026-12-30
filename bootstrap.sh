#!/usr/bin/env bash
# Compatibility entry point for local checkouts. No network or package manager.
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
case ${1:-} in
  --preview) shift; set -- --dry-run "$@" ;;
  --local) shift; set -- --apply "$@" ;;
esac
exec zsh -f "$root/bin/install-core" "$@"
