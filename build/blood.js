// Thorn 0.3.12. Use the public binary until the registry carries Blood 0.0.28.
const mac = thorn.platform === "darwin-arm64"
const sysroot = mac ? [] : [thorn.import("./clang.js")]
export default thorn.build({
  name: "workstation-blood",
  version: "0.0.28",
  requires: sysroot,
  source: {
    url: "https://github.com/anomalyco/blood/releases/download/v0.0.28/blood-0.0.28-" +
      (mac ? "macos-arm64" : "linux-x86_64") + ".tar.gz",
    sha256: mac ? "67037f4b13d6e8eacfd9f320dac2a02f9f6fe393263bed06d02ba281db2d9ee1"
                : "6722f48ec0407017595c0539682077132385607710f1657e3766884a6483365b",
    strip: 0,
  },
  script: `
    mkdir -p "$out/bin"
    cp -R blood blood-dev share std-store "$out/bin/"
    test -x "$out/bin/blood"
  `,
})
