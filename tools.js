// The optional utilities share the compiler and sysroot with the planner.
const compiler = thorn.import("./build/blood.js")
export default thorn.build({
  name: "workstation-tools",
  source: "./.build/inputs/tools",
  tools: [compiler],
  script: `
    mkdir -p "$out/bin"
    for app in blood-tools bgrep bfd bdu bjq bawk2 bdiff bsort bcsv btoml bpm; do
      name="$app"
      entry="$app"
      if [ "$app" = bawk2 ]; then name=bawk; fi
      if [ "$app" = blood-tools ]; then entry=blood_tools; fi
      blood build "$entry.main" --opt 0 -o "$out/bin/$name"
      "$out/bin/$name" --version
    done
  `,
})
