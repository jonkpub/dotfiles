#!/bin/zsh
# Only a private bus and a disposable mock launcher.
emulate -LR zsh
setopt errexit nounset pipefail
if [[ $OSTYPE != linux* ]]; then
  print 'SKIP: Linux FileManager1'
  exit 0
fi
export adapter=${0:A:h:h}/.build/workspace-reveal
[[ -x $adapter ]]
exec dbus-run-session -- zsh -f -s <<'SESSION'
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
tmp=$(mktemp -d)
export HOME=${tmp:A}
[[ -d $HOME && $HOME == /* ]]
cd "$HOME"
trap 'if [[ -n ${pid:-} ]]; then kill "$pid" 2>/dev/null || :; wait "$pid" || :; fi; rm -rf -- "$tmp"' EXIT
cat >workspace <<'MOCK'
#!/bin/sh
printf '%s\n' "$@" >>"$HOME/calls"
echo "$3"
echo "$3" >&2
case "$3" in
  /fixture/denied) exit 1 ;;
  /fixture/stall)
    trap 'touch "$HOME/withdrawn"; exit 1' TERM
    sh -c 'trap "touch \"$HOME/child-terminated\"; exit 1" TERM; sleep 30; touch "$HOME/late"'
    ;;
esac
MOCK
chmod 700 workspace
name=org.freedesktop.FileManager1
endpoint=(--session --dest "$name" --object-path /org/freedesktop/FileManager1)
call() {
  gdbus call "${endpoint[@]}" --timeout 15 --method "$name.$1" "$2" 'startup-token'
}
deny() {
  local message
  if message=$(call "$2" "$3" 2>&1); then return 1; fi
  [[ $message == *"org.freedesktop.DBus.Error.$1:"* && $message != *'/fixture/'* ]]
}

"$adapter" "$HOME/workspace" >log 2>&1 &
pid=$!
gdbus wait --session --timeout 4 "$name"
if timeout 3 "$adapter" "$HOME/workspace"; then exit 1; else [[ $? == 1 ]]; fi
xml=$(gdbus introspect "${endpoint[@]}" --xml)
[[ $xml == *ShowItems* && $xml == *ShowFolders* && $xml != *ShowItemProperties* ]]

deny InvalidArgs ShowItems '[]'
for uri in https://example.invalid/a file://remote/fixture/a file:relative \
           file:////remote/a file:///fixture/%00 file:///fixture/%0A \
           file:///fixture/%2F file:///fixture/%ZZ 'file:///fixture/a#b' 'file:///fixture/a?b'; do
  deny InvalidArgs ShowItems "['file:///fixture/ok', '$uri']"
done
many=()
repeat 16; do many+=("'file:///fixture/item'"); done
deny InvalidArgs ShowFolders "[${(j:,:)many},'file:///fixture/extra']"
[[ ! -e calls ]]

call ShowItems "['file:///fixture/a%20b', 'file:///fixture/%24%28touch%20oops%29']" >/dev/null
[[ ! -e oops && $(<calls) == $'reveal\n--items\n/fixture/a b\n/fixture/$(touch oops)' ]]
: >calls
call ShowFolders "['file://localhost/fixture/folder']" >/dev/null
[[ $(<calls) == $'reveal\n--folders\n/fixture/folder' ]]
deny AccessDenied ShowItems "['file:///fixture/denied']"
: >calls
call ShowItems "[${(j:,:)many}]" >/dev/null
[[ $(wc -l <calls) -eq 18 && ! -s log ]]
deny Timeout ShowItems "['file:///fixture/stall']"
[[ -e withdrawn && -e child-terminated && ! -e late ]]
call ShowItems "['file:///fixture/next']" >/dev/null
[[ $(tail -1 calls) == /fixture/next ]]
print 'FileManager1 private bus: ok'
SESSION
