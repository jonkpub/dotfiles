const compiler = thorn.import("./build/blood.js")
export default thorn.build({
  name: "workstation",
  source: "./.build/inputs/core",
  tools: [compiler],
  script: `
    mkdir -p "$out/bin"
    export BLOOD_DB="$PWD/.workstation-db"
    blood check
    blood test
    blood build -o "$out/bin/workstation"
    "$out/bin/workstation" links linux | grep -q AGENTS.md
  `,
})
