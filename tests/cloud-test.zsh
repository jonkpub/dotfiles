#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
cd "${0:A:h:h}"
tmp=$(mktemp -d)
trap 'rm -r -- "$tmp" </dev/null' EXIT
export HOME=${tmp:A}
cat > "$HOME/ps" <<'PS'
#!/bin/sh
[ "$*" = '-A -o pcpu= -o rss= -o comm=' ] || exit 1
echo check >> "$HOME/calls"
echo '5.1 1024 /private/example/bird'
echo '2.0 1024 cloudd'
echo '1.0 1024 cloudd'
echo '0.3 1024 fileproviderd'
echo '9.9 1024 unrelated-process'
PS
chmod +x "$HOME/ps"
export PATH="$HOME:$PATH"
report=$(.build/workstation monitor "$PWD" health no no)
[[ $(<"$HOME/calls") == check ]]
[[ $report == *'bird 5.1% · cloudd 3.0% · fileproviderd 0.3%'* ]]
[[ $report == *'8.4% CPU'* && $report == *'4 processes · 4 MiB RSS'* ]]
[[ $report != *example* && $report != *unrelated-process* ]]
.build/workstation sample 1 | awk -F '\t' '
  NR==2 && NF==6 && $3=="Cloud providers" && $4==4 && $5=="8.4" && $6==4096 {ok=1}
  END {exit !(NR==2 && ok)}'
print 'Cloud health snapshot and aggregate sampling passed'
