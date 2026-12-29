const compiler = thorn.import("./build/blood.js")
export default thorn.build({
  name: "workstation",
  source: "./.build/inputs/core",
  tools: [compiler],
  script: `
    mkdir -p "$out/bin"
    # Blood 0.0.23+ rejects workspace stores beneath the source tree.
    # Thorn supplies a private writable TMPDIR outside that tree.
    export BLOOD_DB="$TMPDIR/workstation-db"
    blood check
    blood test
    blood build -o "$out/bin/workstation"
    "$out/bin/workstation" links linux | grep -q AGENTS.md
  `,
})
