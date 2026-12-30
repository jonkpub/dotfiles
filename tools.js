// The optional utilities share the compiler and sysroot with the planner.
const compiler = thorn.import("./build/blood.js")
export default thorn.build({
  name: "workstation-tools",
  source: "./.build/inputs/tools",
  tools: [compiler],
  script: `
    mkdir -p "$out/bin"
    for app in blood-tools bgrep bfd bdu bjq bawk2 bdiff bsort bcsv btoml bpm bhash bwc bsed blood-sd blood-loc bbat bfzf bmd bbench bsqlite; do
      name="$app"
      entry="$app"
      if [ "$app" = bawk2 ]; then name=bawk; fi
      case "$app" in blood-tools) entry=blood_tools;; bsqlite) entry=bsqlitecli;; blood-sd) entry=blood_sd;; blood-loc) entry=blood_loc;; esac
      blood build "$entry.main" --opt 0 -o "$out/bin/$name"
      "$out/bin/$name" --version
    done
  `,
})
