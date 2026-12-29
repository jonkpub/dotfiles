#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
ws=${WS:-${0:A:h:h}/.build/workstation}
tmp=$(mktemp -d)
tmp=${tmp:A}
trap 'rm -r -- "$tmp" </dev/null' EXIT
export HOME=$tmp
root=$tmp/dotfiles
mkdir -p "$root/.build" "$HOME/Projects/demo" "$HOME/Downloads" "$HOME/Documents"
# Selection needs only the adapter presence check; no native actions run.
: > "$root/.build/workspace-file-io"
token() { print -rn -- "$1" | od -v -An -tx1 | tr -d ' \n'; }
panel() { "$ws" monitor "$root" "$1" no no; }
control() { "$ws" control "$root" "$1" >/dev/null; }
reject() { if "$@" >/dev/null 2>&1; then print -u2 "Unexpected success: $1"; exit 1; fi; }
id() { panel "$1" | awk -F'\t' -v name="$2" '$2==name { print $1; found=1 } END { if (!found) exit 1 }'; }

a=$(token Projects/demo)
b=$(token Downloads)
first=$(token 'Projects/demo/Café.txt')
print example > "$HOME/Projects/demo/Café.txt"
print second > "$HOME/Downloads/second"
for i in {1..65}; do : > "$HOME/Projects/demo/item$i"; done

# Follow actual launcher rows. Both tabs remember their own sort and page.
tabs=$(id "browse-s1-$a" 'Open second tab')
downloads=$(id "$tabs" Downloads)
sorted=$(id "$downloads" 'Sort by date modified')
back=$(id "$sorted" 'Switch tabs')
[[ $back == "browse-s1-$a-t0-$b" ]]
[[ $(id "$back" 'Switch tabs') == $sorted ]]
[[ $(id "$back" 'Previous page') == "browse-s0-$a-t0-$b" ]]
[[ $(id "$back" 'Close other tab') == "browse-s1-$a" ]]
[[ $(id "$downloads" Up) == $tabs ]]
[[ ! -e "$HOME/.local" ]]
reveal=$(id "browse-0-$first-t0-$b" 'Reveal in folder')
[[ $(id "$reveal" 'Copy folder path') == "copy-$a" ]]
[[ $(id "$reveal" Café.txt) == "browse-0-$first-t0-$b" ]]

# A pair too long for the action limit must still offer the entire child
# token, with an explicit single-tab label.
empty=""
segment=${(l:190::x:)empty}
deep="Projects/$segment/$segment"
leaf=${(l:115::y:)empty}
mkdir -p "$HOME/$deep" "$HOME/Downloads/$leaf"
deep_tabs=$(id "browse-0-$(token "$deep")" 'Open second tab')
deep_downloads=$(id "$deep_tabs" Downloads)
[[ $(id "$deep_downloads" "$leaf") == "browse-0-$(token "Downloads/$leaf")" ]]
[[ $(panel "$deep_downloads") == *'Single tab'* ]]
reject panel "browse-k0-$first"

ln -s "$HOME/Documents" "$HOME/Projects/link"
for bad in 'Projects/../Documents' 'Projects/link' 'Projects/.ssh' 'Projects/demo/password' '/etc'; do
  reject panel "browse-0-$b-0-$(token "$bad")"
  reject panel "browse-k0-$(token "$bad")-0-$b"
done
for bad in "s01-$a" "n-$a" "home-1" "k100001-$a" "0-ff" "0-$a-0-$b"; do
  reject panel "browse-0-$b-$bad"
done
reject panel "browse-k0-$(token Documents)"

: > "$HOME/Projects/demo/.env"
: > "$HOME/Projects/demo/token.txt"
ln "$HOME/Downloads/second" "$HOME/Projects/demo/hardlink"
ln -s "$HOME/Downloads/second" "$HOME/Projects/demo/redirect"
pick=$(id "browse-0-$a-t0-$b" 'Select files')
rows=$(panel "$pick")
[[ $rows != *hardlink* && $rows != *redirect* && $rows != *.env* && $rows != *token.txt* ]]
[[ $(id "$pick" 'Next page') == "browse-k1-$a-t0-$b" ]]
unlink "$HOME/Projects/demo/hardlink"
mark=$(id "$pick" 'Select Café.txt')
[[ $mark == filemark-$first-v* ]]
print changed >> "$HOME/Projects/demo/Café.txt"
reject control "$mark"
control "$(id "$pick" 'Select Café.txt')"
clear=$(id "$pick" 'Clear selection')
other=$(id "$pick" 'Switch tabs')
pick2=$(id "$other" 'Select files')
control "$(id "$pick2" 'Select second')"
reject control "$clear"
[[ $(panel "$pick") == *'2 of 16 selected'* ]]
[[ $(id "$pick" 'Review 2 selected files') == browse-n-* ]]
control "$(id "$pick" 'Deselect Café.txt')"
control "$(id "$pick2" 'Clear selection')"
[[ $(panel "$pick") == *'0 of 16 selected'* ]]
mv "$HOME/Downloads" "$HOME/old"
ln -s "$HOME/old" "$HOME/Downloads"
reject panel "$pick"
reject panel "$pick2"
"$ws" feature files off >/dev/null
[[ $(panel "$back") == Disabled* ]]
reject control "$mark"
print 'Navigation and selection fixtures passed'
