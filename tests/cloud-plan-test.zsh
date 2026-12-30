#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
cd "${0:A:h:h}"
[[ $OSTYPE == darwin* ]] || { print 'SKIP: macOS iCloud preview'; exit 0; }
export HOME=$(mktemp -d "$PWD/.build/cloud-plan.XXXXXXXX")
[[ -n $HOME && -d $HOME ]] || exit 1
trap 'rm -r -- "$HOME" </dev/null' EXIT
plan() { bin/workspace cloud-plan "$@" }
blocked() {
    local reason=$1
    shift
    if plan "$@" >"$HOME/out" 2>"$HOME/err"; then
        print -u2 'unexpected preview'
        exit 1
    fi
    [[ ! -s $HOME/out ]] && grep -Fq "$reason" "$HOME/err" || exit 1
}

drive="$HOME/Library/Mobile Documents/com~apple~CloudDocs"
src="$drive/My App"
area="$HOME/Projects/personal"
mkdir -p "$src/node_modules/dist" "$src/.next" "$area" "$HOME/Documents/empty"
ln -s dangling "$src/node_modules/build"
mkfifo "$src/ignore"
report=$(plan "$src" personal)
[[ $report == *'PREVIEW ONLY — iCloud Drive'* && $report == *'LEXICAL ONLY'* && $report == *'UNVERIFIED'* && $report != *'Vacant destination'* ]]
[[ $report == *"$area/My App"* && $report == *'Rollback:'* && ! -e "$area/My App" ]]
[[ $(plan "$HOME/Documents/empty" personal) == *'possible iCloud sync'*'not inspected'* ]]
blocked ABSOLUTE_PROJECT
blocked ABSOLUTE_PROJECT "$src" personal --apply
blocked ABSOLUTE_PROJECT "$src" ../escape
blocked ABSOLUTE_PROJECT "$src/../My App" personal
blocked ABSOLUTE_PROJECT "$src"$'\n' personal
blocked 'Expected a project' "$drive" personal
blocked 'Expected a project' "$HOME/DocumentsExtra/demo" personal
# Existing/missing paths, links, placeholders and collisions are not probed.
# Identical lexical results prove the preview cannot report them inspected.
[[ $(plan "$src" missing) == *'UNVERIFIED'* ]]
ln -s "$area" "$HOME/Projects/alias"
[[ $(plan "$src" alias) == *'UNVERIFIED'* ]]
ln -s "$src" "$drive/alias"
[[ $(plan "$drive/alias/node_modules" personal) == *'UNVERIFIED'* ]]
mkdir "$area/My App"
[[ $(plan "$src" personal) == "$report" ]]
rmdir "$area/My App"
ln -s dangling "$area/My App"
[[ $(plan "$src" personal) == "$report" ]]
unlink "$area/My App"
touch "$src/.target.icloud"
[[ $(plan "$src" personal) == "$report" ]]
unlink "$src/.target.icloud"
ln -s dangling "$src/build"
[[ $(plan "$src" personal) == "$report" ]]
print 'Synthetic lexical cloud preview passed (no metadata or path claims)'
