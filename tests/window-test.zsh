#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
[[ $OSTYPE == darwin* ]] || exit 0
umask 077
cd "${0:A:h:h}"
bin/build-workspace-window
tmp=$(mktemp -d "$PWD/.build/window-test.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
export HOME=$tmp/home
mkdir -p "$HOME/Projects/demo" "$HOME/Downloads" "$HOME/Documents"
cp -R '.build/Workspace Files.app' "$tmp/"
exe="$tmp/Workspace Files.app/Contents/MacOS/workspace-window"
sandbox='(version 1)
(allow default)
(deny network* file-write*)
(deny file-read-data (subpath "/Users") (subpath "/Volumes"))
(allow file-read-data (subpath (param "FIXTURE")))
(allow file-write* (literal "/dev/null"))'
check() {
  /usr/bin/sandbox-exec -D "FIXTURE=$tmp" -p "$sandbox" "$exe" --check "$@"
}
deny() {
  local rc=0
  check "$@" >/dev/null || rc=$?
  [[ $rc == 1 || $rc == 2 ]] || { print -u2 "Expected clean refusal: $1 ($rc)"; exit 1; }
}
folder=$HOME/Projects/demo
base=file://$folder
file="$folder/a ;[2].txt"
url="$base/a%20%3B%5B2%5D.txt"
print 'Never preview automatically' > "$file"
deny select "$url"  # No policy binary.
cp "${WS:-$PWD/.build/workstation}" "$tmp/workstation"
# The metadata-only sandbox may deny executable ancestor inspection. Non-SQL
# operations must still run under the mandatory process no-hydration policy.
# A direct check makes a Blood startup problem visible rather than hiding the
# Cocoa NSTask's stderr; actual window selection/list tests still follow.
window_core() { /usr/bin/sandbox-exec -D "FIXTURE=$tmp" -p "$sandbox" "$tmp/workstation" "$@"; }
[[ $(window_core traversal-policy) == darwin:off ]]
[[ $(window_core links linux) == *AGENTS.md* ]]
touch "$folder/.hidden" "$folder/password" "$folder/key.pem" "$folder/old.icloud" "$HOME/Documents/no"
ln -s "$file" "$folder/link"
ln -s "$folder" "$HOME/Downloads/alias"
mkfifo "$folder/pipe"
direct=$(window_core window-rows item "$file")
row=$(check select "$url")
[[ $row == "$direct" ]]
[[ $row == $'Projects/demo/a ;[2].txt\t'*$'\tFile' ]]
stamp=$(print -r -- "$row" | cut -f2)
[[ ${#stamp} == 20 ]]
rows=$(check list "$base/")
[[ $rows == Projects/demo$'\t'*$'\tFolder\n'"$row" && ${#${(f)rows}} == 2 ]]
touch "$folder/Café.txt"
check select "$base/Caf%C3%A9.txt" >/dev/null
check select "$base/Cafe%CC%81.txt" >/dev/null
# External selection and handoffs are all-or-nothing, in one folder.
other="$base/Caf%C3%A9.txt"
otherStamp=$(check select "$other" | cut -f2)
touch "$HOME/Downloads/outside"
outside="file://$HOME/Downloads/outside"
outsideStamp=$(check select "$outside" | cut -f2)
pair=$(check select "$url" "$other")
[[ $pair == "$row"$'\nProjects/demo/Café.txt\t'"$otherStamp"$'\tFile' ]]
for invalid in "$base" "$outside" "$base/link" "$base/.hidden" "$url" "https://example.invalid"; do
  deny select "$url" "$invalid"
done
batch=("$url" "$stamp" "$other" "$otherStamp")
for i in {1..6}; do touch "$folder/sample$i"; done
while IFS=$'\t' read -r name version kind; do
  if [[ $name == Projects/demo/sample* ]]; then batch+=("file://$HOME/$name" "$version"); fi
done <<< "$(check list "$base")"
[[ ${#batch} == 16 ]]
touch "$folder/ninth"
ninth=$(check select "$base/ninth" | cut -f2)
deny select "$url" "$other" "$base"/sample{1..6} "$base/ninth"
for op in look share drag; do
  check "$op" "${batch[@]}"
  deny "$op" "${batch[@]}" "$base/ninth" "$ninth"
  deny "$op" "$url" "$stamp" "$outside" "$outsideStamp"
  deny "$op" "$url" "$stamp" "$url" "$stamp"
  deny "$op" "$url" "$stamp" "$other"
  deny "$op" "$url" "$stamp" "$base" "$stamp"
done
print 'Changed during review' > "$folder/Café.txt"
deny look "${batch[@]}"
deny share "${batch[@]}"
deny drag "${batch[@]}"
for action in look share drag; do
  check "$action" "$url" "$stamp"
  deny "$action" "$url" wrong
  deny "$action" "$base" "$stamp"
done
# Blood needs only metadata. The native R_OK check must refuse sandbox denial.
restricted="$sandbox"$'\n(deny file-read-data (literal (param "NO_CONTENT")))'
restricted_run() {
  /usr/bin/sandbox-exec -D "FIXTURE=$tmp" -D "NO_CONTENT=$file" -p "$restricted" "$@"
}
[[ $(restricted_run "$tmp/workstation" window-rows item "$file") == "$row" ]]
rc=0
restricted_run "$exe" --check drag "$url" "$stamp" || rc=$?
[[ $rc == 1 ]]
deny delete "$url" "$stamp"
deny list "$url"
deny select "$url" extra
for bad in "$base"/{.hidden,password,key.pem,old.icloud,pipe,link,missing} \
  "$base/../demo" "$base/%2E%2E/demo" "$base/%2F" "$base//password" \
  "$url?x" "$url#x" "file://host$file" "https://example.invalid/" \
  "file://$HOME/Documents/no" "file://$HOME/Downloads/alias" "$file" ''; do
  deny select "$bad"
done
[[ $(<"$file") == 'Never preview automatically' && ! -e "$HOME/.local" ]]
print changed > "$file"
deny look "$url" "$stamp"
deny share "$url" "$stamp"
deny drag "$url" "$stamp"
fresh=$(check select "$url" | cut -f2)
mv "$file" "$folder/previous"
print changed > "$file"
deny drag "$url" "$fresh"
fresh=$(check select "$url" | cut -f2)
ln "$file" "$HOME/Downloads/another"
deny select "$url"
unlink "$HOME/Downloads/another"
chmod 000 "$file"
deny drag "$url" "$fresh"
deny select "$url"
chmod 600 "$file"
mkdir -p "$HOME/.local/share/workstation/features"
touch "$HOME/.local/share/workstation/features/files.off"
deny list "$base"
deny select "$url"
deny share "$outside" "$outsideStamp"
deny look "$outside" "$outsideStamp"
deny drag "$outside" "$outsideStamp"
# Source smoke only: AppKit and system services must never start under --check.
src=$(<native/workspace-window.m)
for part in 'scroll.documentView = table' '@[bar,locations,scroll,self.status,actions]' \
    'field.accessibilityLabel = column.title' 'table.accessibilityHelp' 'table.allowsMultipleSelection = YES' 'table.nextKeyView' \
    'initialFirstResponder = table' 'NSAccessibilityAnnouncementRequestedNotification' \
    'setDraggingSourceOperationMask:NSDragOperationNone forLocal:YES' \
    'setDraggingSourceOperationMask:NSDragOperationCopy forLocal:NO' \
    'applicationShouldTerminateAfterLastWindowClosed:' 'openURLs:' 'dropURLs(info)' \
    'self.buttons[@"Back"]' 'self.buttons[@"Forward"]' 'NSAlertSecondButtonReturn' \
    'actionURLs(@"look", self.reviewed)' 'actionURLs(action, batch)' 'view.autostarts = NO'; do
  [[ $src == *"$part"* ]] || { print -u2 "Missing window behavior: $part"; exit 1; }
done
[[ $src == *'return check(args);'*'[NSApplication sharedApplication]'* ]]
[[ $src == *'if (response != NSAlertSecondButtonReturn) { self.busy = NO; return; }'*'actionURLs(action, batch)'*'initWithItems:urls'* ]]
[[ $src == *'actionURLs(@"look", self.reviewed)'*'self.previewView.previewItem = urls[i]'* ]]
[[ $src == *'Allow One Drag'*'if (response != NSAlertSecondButtonReturn)'*'[self armDrag:batch]'* ]]
[[ $src != *'openURL:'* && $src != *'openFile:'* ]]
print 'Workspace window headless checks passed'
if [[ ${WORKSPACE_APPKIT_TEST:-0} == 1 ]]; then
  export HOME="$tmp/appkit-home"
  mkdir -p "$HOME/Projects/Studio/Archive" "$HOME/Downloads" "$HOME/.local/share/workstation/features"
  touch "$HOME/Projects/Studio/"{Budget.pdf,'Café notes.md','Release plan.txt',.hidden}
  /usr/bin/clang -fobjc-arc -Wall -Wextra -Werror tests/window-appkit.m \
    -framework Cocoa -framework Quartz -o "$tmp/appkit"
  "$tmp/appkit" "$tmp/workstation"
fi
