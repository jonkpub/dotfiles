#!/bin/zsh
# Synthetic producer only. Never run the installed adapter.
emulate -LR zsh
setopt errexit nounset pipefail
[[ $OSTYPE == darwin* ]] || exit 0
umask 077
cd "${0:A:h:h}"
[[ -x .build/workstation && ! -L .build ]]
tmp=$(mktemp -d "$PWD/.build/index-test.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/.build"
reader="$tmp/.build/workspace-cloud-index"
cat > "$tmp/producer" <<'PRODUCER'
#!/bin/zsh -f
[[ $# == 3 && $1 == dump && $2 == -l && $3 == com.apple.CloudDocs.iCloudDriveFileProvider ]] || exit 2
cd "${0:A:h}" || exit 1
print -u2 'PRIVATE STDERR'
/bin/cat data || exit 1
case $(<mode) in
  fail) exit 3 ;;
  closed) exec 1>&-; exec /bin/sleep 10 ;;
  hang) exec /bin/sleep 10 ;;
esac
exit 0
PRODUCER
chmod +x "$tmp/producer"
"${CC:-cc}" -O2 -Wall -Wextra -Werror "-DCLOUD_INDEX_FIXTURE=\"$tmp/producer\"" \
  native/workspace-cloud-index.c -o "$reader"

domain=$'  + indexer:\ndomain: com.apple.CloudDocs.iCloudDriveFileProvider/masked'
pending='      pending-indexable-count: 3 (updates: 2, undownloaded: 0, overlap: 0, deletions: 1)'
total='      total-indexable-count: 2 (donatable: 1, deletions: 1)'
valid="$domain"$'\nPRIVATE /example\n'"$pending"$'\n'"$total"
error='Spotlight PRIVATE Error Domain=CSSearchQueryErrorDomain Code=-2001 "PRIVATE"'
print ok > "$tmp/mode"
report() {
  .build/workstation cloud-index "$tmp" 2>&1
}
reject() {
  if "$reader" > "$tmp/out" 2>&1; then return 1; fi
  [[ ! -s "$tmp/out" && $(report) == 'File Provider indexing: unavailable' ]]
}
print -rl -- "$valid" "$error" > "$tmp/data"
[[ $("$reader" 2>&1) == '3 2 0 0 1 2 1 1 1' ]]
result=$(report)
[[ $result == *'Pending: 3 (updates: 2,'* && $result == *'Total: 2 (donatable: 1,'* &&
   $result == *'index unreachable (-2001)'* && $result == *'time unknown'* &&
   $result == *'do not measure sync, uploads, downloads or unique files'* && $result != *PRIVATE* ]]
print -rl -- "$valid" 'Spotlight' 'CSSearchQueryErrorDomain -2001' \
  'Spotlight CSSearchQueryErrorDomain -20010' > "$tmp/data"
[[ $("$reader" 2>&1) == '3 2 0 0 1 2 1 1 0' && $(report) != *Spotlight* ]]
# Only the matching provider's indexer stanza may supply counts. Stop before item records.
print -rl -- 'domain: (masked)' '  + indexer:' 'domain: Another.Provider/id' "$pending" \
  "$valid" '      + spotlight donation progress: <error: CSSearchQueryErrorDomain -2001 "PRIVATE">' \
  '  + active tasks:' 'domain: ignored' > "$tmp/data"
[[ $("$reader") == '3 2 0 0 1 2 1 1 1' ]]
print -rl -- "$domain" "$error" 'domain: masked' "$valid" > "$tmp/data"
[[ $("$reader") == '3 2 0 0 1 2 1 1 0' ]]
print -rl -- "$domain" '      pending-indexable-count: <timed out after 5s>' "$total" "$error" > "$tmp/data"
[[ $("$reader") == 'timeout 1' && $(report) == *'Counters: timed out'*'time unknown'* ]]
for value in '5 seconds' '0.25s' '1 second'; do
  print -rl -- "$domain" "$pending" "      total-indexable-count: <timed out after $value>" > "$tmp/data"
  [[ $("$reader") == 'timeout 0' ]]
done
for value in 'no' '5s> PRIVATE' '5.1234567s' '0s' '5' '1.2.3s' '00s'; do
  print -rl -- "$domain" "      pending-indexable-count: <timed out after $value>" "$total" > "$tmp/data"
  reject
done
print -rl -- "$valid" '  + active tasks:' 'PRIVATE' > "$tmp/data"
print fail > "$tmp/mode"
reject
print hang > "$tmp/mode"
[[ $("$reader") == 'section 3 2 0 0 1 2 1 1 0' ]]
result=$(report)
[[ "$result" == *'Full diagnostic completion unverified.'* && "$result" != *PRIVATE* ]]
print ok > "$tmp/mode"
print -rl -- '  + indexer:' 'domain: com.apple.CloudDocs.iCloudDriveFileProvider.other/id' "$pending" "$total" > "$tmp/data"
reject
for bad in '' "$pending" "$domain" "$domain"$'\n'"$pending" "$valid"$'\n'"$domain" \
    "$valid"$'\n'"$total" "$valid"$'\n'"$pending" "$valid"$'\nDomain: PRIVATE' \
    "$domain"$'\n'"$pending"$'\ndomain PRIVATE\n'"$total" \
    "$valid"$'\n[domain PRIVATE]' "$valid"$'\n      pending-indexable-entries: 1' \
    "${valid/3/-3}" "${valid/3/0003}" "${valid/3/999999999999999999999}" \
    "${valid/updates/changed}" "${valid/donatable/changed}" "$valid PRIVATE"; do
  print -r -- "$bad" > "$tmp/data"
  reject
done
printf '%s' "$valid" > "$tmp/data"
reject
printf '%s\n\0PRIVATE\n' "$valid" > "$tmp/data"
reject
printf '%s\n%17000s\n' "$valid" PRIVATE > "$tmp/data"
reject
printf '%s\n%12000s\n%12000s\n%12000s\n' "$valid" PRIVATE PRIVATE PRIVATE > "$tmp/data"
reject
print -r -- "$valid" > "$tmp/data"
for mode in fail hang closed; do
  print -r -- "$mode" > "$tmp/mode"
  start=$SECONDS
  reject
  (( SECONDS - start < 5 ))
done
rm "$tmp/producer"
reject
rm "$reader"
[[ $(report) == 'File Provider indexing: unavailable' ]]
print 'Cloud index aggregate, privacy, malformed input and process bounds passed'
