#!/usr/bin/env bash
set -euo pipefail
# New tools stay explicit; do not replace system security or text utilities.
[[ $(printf 'abc' | bhash --sha256 | awk '{print $1}') == ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad ]] || exit 1
[[ $(printf 'one two\nthree\n' | bwc -l | tr -d '[:space:]') == 2 ]] || exit 1
[[ $(printf 'alpha\n' | bsed 's/alpha/beta/') == beta ]] || exit 1
[[ $(printf 'alpha\n' | blood-sd -F alpha beta) == beta ]] || exit 1
[[ $(printf 'alpha\nbeta\n' | bbat -pp --color=never) == $'alpha\nbeta' ]] || exit 1
loc_fixture=$(mktemp -d)
trap 'rm -rf -- "$loc_fixture"' EXIT
printf 'print(1)\n# comment\n\n' > "$loc_fixture/example.py"
blood-loc --json --threads 1 "$loc_fixture" |
  bjq -e '.total | (.files == 1 and .lines == 3 and .code == 1)' >/dev/null
echo "Blood extended CLI smoke tests passed"
