// Thorn 0.3.12. Use the public binary until the registry carries Blood 0.0.20.
const mac = thorn.platform === "darwin-arm64"
const sysroot = mac ? [] : [thorn.import("./clang.js")]
export default thorn.build({
  name: "workstation-blood",
  version: "0.0.20",
  requires: sysroot,
  source: {
    url: "https://github.com/anomalyco/blood/releases/download/v0.0.20/blood-0.0.20-" +
      (mac ? "macos-arm64" : "linux-x86_64") + ".tar.gz",
    sha256: mac ? "37dc883a2d77a5331526331da3afc10ed796ebaae739c5d676e05614f3cd4d92"
                : "84c56ebaf9043debfb346ecb1e1463bfe58f95ad533884f2b26b890d7d7d91c7",
    strip: 0,
  },
  script: `
    mkdir -p "$out/bin"
    cp -R blood share std-store "$out/bin/"
    test -x "$out/bin/blood"
  `,
})
