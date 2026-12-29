#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
cd "${0:A:h:h}"
tmp=$(mktemp -d)
export HOME=${tmp:A}
trap 'rm -r -- "$tmp" </dev/null' EXIT
ws=$PWD/.build/workstation
report=$(bin/workspace health --text)
[[ $report == 'System Health'* && $report == *'Local CLI'* && $report == *'Preview rollback'* ]]
bin/workspace health --rollback | grep -F 'feature-search-off' >/dev/null
[[ ! -e $HOME/.local/share/workstation/features ]]
for feature in files power search; do
  "$ws" control "$PWD" feature-$feature-off >/dev/null
  [[ $(bin/workspace feature "$feature" status) == "$feature off" ]]
  [[ $(bin/workspace health --rollback) == *"feature-$feature-on"* ]]
  "$ws" control "$PWD" feature-$feature-on >/dev/null
  [[ $(bin/workspace feature "$feature" status) == "$feature on" ]]
done
for bad in hideopencode-0 hideopencode-9999999999 hideopencode-1-2 feature-unknown-off feature-files-pause feature-files-off-extra; do
  if "$ws" control "$PWD" "$bad" >/dev/null 2>&1; then exit 1; fi
done
for bad in 0 121 bad; do
  if bin/workspace health --sample "$bad" >/dev/null 2>&1; then exit 1; fi
done
bin/workspace health --sample 1 |awk -F '\t' 'NF!=6 {exit 1} NR>1 && ($1!=1 || $3~/\// || $4<1) {exit 1} END{if (NR<2) exit 1}'
for bad in 0 301 -1 bad; do
  if bin/workspace health --interval "$bad" >/dev/null 2>&1; then exit 1; fi
done
bin/workspace health --interval 1 |awk -F '\t' '
  NR==1 && $5!="cpu_percent" {exit 1}
  NF>1 && NR>1 {
    if (NF!=5 || $1<900 || $2~/\// || $3<1 || $4 !~ /^[0-9]+$/ || $5 !~ /^[0-9]+\.[0-9][0-9]$/) exit 1
    if ($2=="Blood") core=1
  }
  /^Matched / {matched=1}
  END {if (!core || !matched) exit 1}'
print 'Health, resource sampling and feature rollback passed'
