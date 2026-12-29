// Thorn 0.3.12. Use the public binary until the registry carries Blood 0.0.26.
const mac = thorn.platform === "darwin-arm64"
const sysroot = mac ? [] : [thorn.import("./clang.js")]
export default thorn.build({
  name: "workstation-blood",
  version: "0.0.26",
  requires: sysroot,
  source: {
    url: "https://github.com/anomalyco/blood/releases/download/v0.0.26/blood-0.0.26-" +
      (mac ? "macos-arm64" : "linux-x86_64") + ".tar.gz",
    sha256: mac ? "d057a989731a975d68da322a5cee546b72dff5a0553ae9a7df0bf3cdbe2bf028"
                : "48d8559540831112ae35d5699db990eec5176566eee8e3ac29505fd34e62c1e6",
    strip: 0,
  },
  script: `
    mkdir -p "$out/bin"
    cp -R blood blood-dev share std-store "$out/bin/"
    test -x "$out/bin/blood"
  `,
})
