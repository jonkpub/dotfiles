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
[[ $report == *'PREVIEW ONLY — iCloud Drive'* && $report == *'(2): node_modules, .next'* ]]
[[ $report == *"$area/My App"* && $report == *'Rollback:'* && ! -e "$area/My App" ]]
[[ $(plan "$HOME/Documents/empty" personal) == *'possible iCloud sync'*'(0):'* ]]
blocked ABSOLUTE_PROJECT
blocked ABSOLUTE_PROJECT "$src" personal --apply
blocked ABSOLUTE_PROJECT "$src" ../escape
blocked ABSOLUTE_PROJECT "$src/../My App" personal
blocked ABSOLUTE_PROJECT "$src"$'\n' personal
blocked 'Expected a project' "$drive" personal
blocked 'Expected a project' "$HOME/DocumentsExtra/demo" personal
blocked inaccessible "$src" missing
ln -s "$area" "$HOME/Projects/alias"
blocked link "$src" alias
ln -s "$src" "$drive/alias"
blocked link "$drive/alias/node_modules" personal
mkdir "$area/My App"
blocked collision "$src" personal
rmdir "$area/My App"
ln -s dangling "$area/My App"
blocked collision "$src" personal
unlink "$area/My App"
touch "$src/.target.icloud"
blocked placeholder "$src" personal
unlink "$src/.target.icloud"
ln -s dangling "$src/build"
blocked link "$src" personal
print 'Synthetic cloud preview passed'
