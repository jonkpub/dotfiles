#!/usr/bin/env bash
# Cloud provider entry point. No dependency on the order of selected project checkouts.
set -Eeuo pipefail
umask 077
[[ "$HOME" == /* && "$HOME" != / && -d "$HOME" ]] || exit 1
repo=https://github.com/jonkpub/dotfiles.git
root="$HOME/dotfiles"
if [[ -e "$root" || -L "$root" ]]; then
  [[ ! -L "$root" && -d "$root/.git" && $(git -C "$root" remote get-url origin) == "$repo" ]] || { echo 'Unexpected existing ~/dotfiles; stopping.' >&2; exit 1; }
  [[ -z $(git -C "$root" status --porcelain) ]] || { echo 'Existing dotfiles has changes; stopping.' >&2; exit 1; }
  # Never reset or force checkout; a changed/branched checkout is an explicit conflict.
  [[ $(git -C "$root" branch --show-current) == main ]] || { echo 'Expected dotfiles main branch; stopping.' >&2; exit 1; }
  git -C "$root" fetch origin main
  git -C "$root" merge --ff-only FETCH_HEAD
else
  git clone --branch main "$repo" "$root"
fi
exec bash "$root/environments/setup.sh" agent --apply "$@"
