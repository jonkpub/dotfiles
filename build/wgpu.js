// gfx-rs/wgpu-native release archive, checksum from GitHub release metadata.
export default thorn.build({
  name: "wgpu-native",
  version: "29.0.1.1",
  sysroot: true,
  source: {
    url: "https://github.com/gfx-rs/wgpu-native/releases/download/v29.0.1.1/wgpu-linux-x86_64-release.zip",
    sha256: "95a4d90c071005a98d03eab348beaa6b07e16eb00d1dcdb9f8348f75eb97ec5a",
    strip: 0,
  },
  script: `
    mkdir -p "$out/lib"
    cp -R include "$out/"
    cp lib/libwgpu_native.so "$out/lib/"
  `,
})
