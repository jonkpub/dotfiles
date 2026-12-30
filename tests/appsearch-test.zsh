#!/bin/zsh
# Compile the real selection logic with only synthetic roots and no launch API.
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
root=${0:A:h:h}
ws=${WS:-$root/.build/workstation}
ws=${ws:A}
tmp=$(mktemp -d "$root/.build/apps.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
export HOME=$tmp
mkdir -p .build
helper=$tmp/.build/workspace-appsearch
compile() {
  "${CC:-cc}" -O2 -Wall -Wextra -Werror -DAPPSEARCH_FIXTURE "$root/native/workspace-appsearch.c" "$@" -o "$helper"
}
lookup() { "$ws" monitor "$tmp" files no no "app:$1"; }
launch() { "$ws" control "$tmp" "$1"; }
deny() { if "$@" >/dev/null 2>&1; then print -u2 "unexpected success: $1"; exit 1; fi }
exercise() {
  local page action token
  page=$(lookup 'fixture calc')
  [[ $(print -r -- "$page" | awk -F '\t' 'NR==2 && NF==6 && $2=="Launch Fixture Calc" && $6=="control" {ok=1} END {print ((ok && NR==2) ? "yes":"no")}') == yes ]]
  action=$(print -r -- "$page" | awk -F '\t' 'NR==2 {print $1}')
  token=${action#launchapp-}
  [[ $token =~ '^[0-9a-f]{128}$' ]]
  [[ $("$helper" list '') == "$token"$'\t'* ]]
  [[ $("$ws" monitor "$tmp" apps no no) == *"$action"* ]]
  [[ $("$ws" monitor "$tmp" apps-46697874757265 no no) == *"$action"* ]]
  deny "$helper" list Fixture
  deny "$helper" search ''
  [[ $(launch "$action") == "Launch requested" ]]
  deny launch "${action}a"
  deny launch "launchapp-${(U)token}"
  deny launch "launchapp-${token[2,-1]}"
  deny "$helper" launch "../$exe"
  deny lookup '../fixture'
  [[ $(lookup 'Absent') != *launchapp-* ]]
  mkdir -p .local/share/workstation/features
  touch .local/share/workstation/features/search.off
  [[ $(lookup 'Fixture') == Disabled* ]]
  [[ $("$ws" monitor "$tmp" apps no no) == Disabled* ]]
  deny launch "$action"
  rm .local/share/workstation/features/search.off
  chmod 600 "$exe"
  deny launch "$action"
  [[ $(lookup 'Fixture') != *launchapp-* ]]
  chmod 700 "$exe"
  print change >> "$exe"
  deny launch "$action"
  token=$("$helper" search Fixture | cut -f1)
  [[ ${#token} == 128 ]]
  print ' ' >> "$metadata"
  deny "$helper" launch "$token"
  mv "$exe" "$exe.real"
  ln -s "${exe:t}.real" "$exe"
  [[ -z $("$helper" search Fixture) ]]
}
if [[ $OSTYPE == darwin* ]]; then
  CC=${CC:-cc}
  "$CC" -O2 -Wall -Wextra -Werror -DAPPSEARCH_FIXTURE -x objective-c -fobjc-arc \
    "$root/native/workspace-appsearch.c" -framework AppKit -o "$helper"
  apps=fixture/System/Applications
  bundle="$apps/Fixture Calc.app"
  mkdir -p "$bundle/Contents/MacOS" "$apps/Fixture Calc Fake.app"
  ln -s "${bundle:t}" "$apps/Fixture Calc Link.app"
  exe="$bundle/Contents/MacOS/Calculator"
  metadata="$bundle/Contents/Info.plist"
  print fixture > "$exe"
  chmod 700 "$exe"
  print '<plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>test.fixture.calc</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleExecutable</key><string>Calculator</string>
    </dict></plist>' > "$metadata"
  exercise
  print 'NSWorkspace application selection fixtures passed'
fi
if command -v pkg-config >/dev/null && pkg-config --exists gio-2.0; then
  compile $(pkg-config --cflags --libs gio-2.0)
  apps=fixture/usr/share/applications
  mkdir -p "$apps" fixture/usr/bin
  exe=fixture/usr/bin/calculator
  metadata=$apps/calc.desktop
  print fixture > "$exe"
  chmod 700 "$exe"
  print '[Desktop Entry]\nType=Application\nName=Fixture Calc\nExec=calculator %U' > "$metadata"
  ln -s calc.desktop "$apps/link.desktop"
  for unsafe in 'Exec=sh -c touch' 'Exec=../calculator' 'Exec=calculator;touch' 'Exec=calculator --flag' \
                'Exec=calculator\nHidden=true' 'Exec=calculator\nNoDisplay=true' 'Exec=calculator\nTerminal=true'; do
    print "[Desktop Entry]\nType=Application\nName=Fixture Calc\n$unsafe" > "$apps/bad-$RANDOM.desktop"
  done
  exercise
  print 'GIO application selection fixtures passed'
elif [[ $OSTYPE != darwin* ]]; then
  print -u2 'GIO development files unavailable'
  exit 1
fi
