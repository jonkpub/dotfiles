const compiler = thorn.import("./build/blood.js")
// Header-only Linux UAPI seed. Bookworm supplies real files where trixie
// uses links outside the include tree, which Blood's FFI guard rejects.
const linux = thorn.platform === "linux-amd64"
const headers = linux ? thorn.unpack({
  name: "linux-headers",
  version: "6.1.176",
  sysroot: true,
  archives: [{
    url: "https://deb.debian.org/debian/pool/main/l/linux/linux-libc-dev_6.1.176-1_amd64.deb",
    sha256: "8bb258735b9dffbb111da778ebdd024750878e435ffd9dfcadcb6762ede6b4cf",
    prefix: "deb",
  }],
}) : null
export default thorn.build({
  name: "workstation-dashboard",
  source: "./.build/inputs/dashboard",
  tools: linux ? [compiler, headers, thorn.import("./build/desktop.js"), thorn.import("./build/wgpu.js")] : [compiler],
  script: `
    mkdir -p "$out/bin"
    blood check app
    blood build dashboard.main -o "$out/bin/dashboard"
    export LD_LIBRARY_PATH=/usr/lib:/usr/lib/x86_64-linux-gnu
    blood test app
    if [ -f /usr/lib/libwgpu_native.so ]; then
      mkdir -p "$out/lib"
      cp /usr/lib/libwgpu_native.so "$out/lib/"
    fi
  `,
})
