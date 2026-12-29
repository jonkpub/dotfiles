#!/usr/bin/env bash
set -euo pipefail
# New tools stay explicit; do not replace system security or text utilities.
[[ $(printf 'abc' | bhash --sha256 | awk '{print $1}') == ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad ]]
[[ $(printf 'one two\nthree\n' | bwc -l | tr -d '[:space:]') == 2 ]]
[[ $(printf 'alpha\n' | bsed 's/alpha/beta/') == beta ]]
[[ $(printf 'alpha\n' | blood-sd -F alpha beta) == beta ]]
[[ $(printf 'alpha\nbeta\n' | bbat -pp --color=never) == $'alpha\nbeta' ]]
loc_fixture=$(mktemp -d)
trap 'rm -rf -- "$loc_fixture"' EXIT
printf 'print(1)\n# comment\n\n' > "$loc_fixture/example.py"
blood-loc --json --threads 1 "$loc_fixture" | node -e 'const t=JSON.parse(require("node:fs").readFileSync(0,"utf8")).total; if(t.files!==1 || t.lines!==3 || t.code!==1) process.exit(1)'
echo "Blood extended CLI smoke tests passed"
