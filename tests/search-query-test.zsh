#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
export WS=${WS:-$root/.build/workstation}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/search.XXXXXXXX")
export HOME=${tmp:A}
trap 'rm -r -- "$tmp"' EXIT
catalog() { "$root/bin/workspace-search" "$@"; }
lookup() { "$WS" monitor "$root" files no no "$1"; }
mkdir -p "$HOME/Projects/demo/src" "$HOME/Downloads"
cd "$HOME/Projects/demo/src"
print 'fn stream_items() -> u64 { 1 }' > Report.blood
print 'stream_items()' > caller.rs
print ignored > Résumé.md
print ignored > "foo%bar.md"
print 'fn stream_items() {}' > "$HOME/Downloads/hidden.rs"
catalog add-text Projects/demo
catalog add Downloads
[[ $(lookup fuzzy:rpt) == *Report.blood* ]]
[[ $(lookup fuzzy:réé) == *Résumé.md* ]]
[[ $(lookup fuzzy:f%b) == *foo%bar* ]]
[[ $(lookup fuzzy:%_) == *'No current matches'* ]]
[[ $(lookup path:demo/src) == *caller.rs* ]]
code=$(lookup symbol:stream_items)
[[ $code == *Report.blood*caller.rs* && $code != *hidden.rs* ]]
[[ $(catalog saved) == 'No saved searches' ]]
catalog save reports fuzzy:rpt
[[ $(catalog saved) == reports ]]
[[ $(lookup saved:reports) == *Report.blood* ]]
if catalog save reports index:wrong 2>/dev/null; then exit 1; fi
if catalog save loop saved:reports 2>/dev/null; then exit 1; fi
if catalog save invalid 'text:password=fixture' 2>/dev/null; then exit 1; fi
if catalog save invalid 'ordinary filename' 2>/dev/null; then exit 1; fi
if catalog save '../invalid' index:rpt 2>/dev/null; then exit 1; fi
catalog remove Projects/demo
[[ $(lookup saved:reports) == *'No current matches'* ]]
catalog forget reports
[[ $(catalog saved) == 'No saved searches' ]]
if lookup saved:reports 2>/dev/null; then exit 1; fi
print 'Saved, path, code symbol and fuzzy search tests passed'
