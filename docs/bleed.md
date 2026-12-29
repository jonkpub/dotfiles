# Bleed: optional local design workspace

[Bleed](https://bleed.build) is a browser-based graphics/design editor with
editable layouts, vector/raster work, live shaders and design tooling. For
agent work, prefer the pinned [MIT source](https://github.com/R44VC0RP/bleed/tree/c49a9debf5bdc23a3f47447fec9e63d8336f5436)
and local CLI over connecting a hosted account. The source commit
`c49a9debf5bdc23a3f47447fec9e63d8336f5436` is unsigned; the verified Git tree is
`196a72a58d32f84a1ca38c3d5469300be0b3cb67`. The dotfiles setup verifies an
independent SHA-256 pin for the exact source archive, package lock and Blood
0.0.25 compiler archive (native). It does not trust a moving branch, install
the upstream agent skill, vendor its code, or change the workstation's Blood
0.0.26 pin. Source and upstream notices stay in the private versioned install.

## Explicit setup only

```sh
workspace apps --only bleed
workspace apps --only bleed --backend native --cli-only
workspace apps --apply --only bleed --backend native --cli-only
```

This is never part of desktop/headless/agent bootstrap, the grouped app
installer or the automatic integration picker. The default command only
previews. Applying requires an explicit backend and downloads/builds source
into a new private directory at
`~/.local/opt/bleed-c49a9debf5bd-{native,native-cli,docker}`. It needs network
for source/compiler/package fetching and several GiB of build space. Existing
version directories are kept, including incomplete builds; a native install
requires a HOME outside any enclosing Git checkout because Blood refuses
package caches inside checkouts. Public package fetch may reuse a standard
credential-free HTTPS proxy, but not Git authentication or personal settings.
Inspect a failed build explicitly before retrying. Nothing starts
automatically; no shell aliases, credentials, service config, room links
or MCP registration.

- **Linux x64 native** requires existing compatible Clang and wasm-ld 19
  (verified with 19.1.7), Python 3, Git and ordinary build tools. The
  `--cli-only` build needs no display or Docker. The full native build omits
  optional wasm-opt optimization and the larger neural cutout model.
- **Mac arm64, macOS 15+ native** follows the upstream source recipe with
  existing Homebrew `llvm@22` and `lld@22`; `binaryen` is optional upstream
  for optimized browser builds. Install any missing prerequisites separately
  after approval. The script never invokes Homebrew or modifies system
  compiler paths. The exact source and compiler have passed a native CLI
  build, document inspection, CPU PNG rendering and MCP inspection on
  Apple silicon with LLVM/LLD 22.1.0 (private prerequisites); the full
  native WASM editor and site build also passed. The helper's complete Mac
  installation still requires verification. The upstream native AppKit app
  was independently assembled, ad-hoc signed, installed and verified offline
  with a local loopback HTTP smoke test; this helper does not install it.
- **Linux x64/arm64 Docker** is the officially documented platform route.
  Explicitly apply with `--backend docker` if an accessible local Docker
  Unix socket exists. Remote host/context selections, sudo, daemon installs
  and automatic service starts are refused. The generated recipe is reviewed
  against the pinned upstream Dockerfile, pins Ubuntu 24.04's multiarch
  manifest `sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09`
  and omits the optional ~43 MiB BiRefNet model stage/external fetch. The
  upstream Dockerfile pins the Blood compiler downloads. Apt dependencies
  remain upstream's distro packages, so this is not bit-reproducible. The
  build leaves an **untagged local image ID** in the version directory; no
  existing image tag is overwritten. The Docker path has not been built in
  the current environment because Docker is unavailable.

The compiler archive SHA-256 values match [Blood's v0.0.25 publisher manifest](https://github.com/anomalyco/blood/releases/tag/v0.0.25).
The source archive pin is
`42ee1db1cb71edf383dd7b2e5f2dbced5c556c5237fc975ec85f8741ae448749`; the lock
pin is `01744359719d98eddb5a842e025be1ca9a649185f4f31217f3699695c9b4cabe`.
The derived no-large-model Dockerfile pin is
`0223aca6f4b0e6b27c09493e852bc99f1533207482095aa6ce9c5160c04b83d6`.
These are integrity and provenance checks, not a signing or audit claim.

## Local testable design workflow

Use a private, disposable directory with a synthetic design and no real user
documents. On Linux x64, the exact explicit `workspace apps
--apply --only bleed --backend native --cli-only` entry point has built the
source-pinned native CLI in a disposable HOME, checked the lock and produced
a build receipt. The following fixture operations have been exercised: new
editable design, document inspection, CPU PNG render, local MCP initialize
and tools/list. The exact Linux source also passed the native site builder,
WASM editor build and import allowlist, producing the complete browser dist.
Actual interactive browser/GPU rendering quality remains a separate gate.

```sh
umask 077
fixture="$(mktemp -d)"
mkdir "$fixture/projects" "$fixture/home"
bleed="$HOME/.local/opt/bleed-c49a9debf5bd-native-cli/bleed"
env -i HOME="$fixture/home" PATH=/usr/bin:/bin "$bleed" \
  new "$fixture/showcase.bleed" --sample showcase
env -i HOME="$fixture/home" PATH=/usr/bin:/bin "$bleed" \
  --file "$fixture/showcase.bleed" exec doc.info
env -i HOME="$fixture/home" PATH=/usr/bin:/bin "$bleed" \
  --file "$fixture/showcase.bleed" render --renderer cpu -o "$fixture/showcase.png"
```

Inspect the PNG and keep the editable file separate from exported images.
Use `agent.commands`/`agent.schema` only on the actual reviewed build to learn
its API; do not assume the hosted service's command set is identical.

For an explicitly authorized local synthetic MCP fixture, invoke the exact
binary with a bound file and a disposable projects directory:

```sh
env -i HOME="$fixture/home" PATH=/usr/bin:/bin "$bleed" \
  --file "$fixture/showcase.bleed" mcp --renderer cpu --projects-dir "$fixture/projects"
```

This is a manual stdio invocation, **not agent registration, a filesystem
sandbox or an egress block**. Only send reviewed local document operations in
a controlled client. Do not allow project_connect, project_share, arbitrary
project_open, remote URLs or other external actions. To expose tools to an
agent, first enforce separate filesystem and network isolation, a tool/path
allowlist and applicable confirmation controls; prompt rules alone do not
enforce these boundaries.

For a reproducible agent edit, copy the fixture, bind MCP to that copy, and
call the reviewed local `text_set` tool with
`{"id":"n_1:68","text":"BLEED EDIT OK"}`. Close the stdio process, then
reopen the saved copy and verify the edit in a fresh process:

```sh
cp "$fixture/showcase.bleed" "$fixture/edit.bleed"
# Run the same isolated MCP invocation above with --file "$fixture/edit.bleed".
# After the text_set call and process exit:
env -i HOME="$fixture/home" PATH=/usr/bin:/bin "$bleed" \
  --file "$fixture/edit.bleed" exec node.get '{"id":"n_1:68"}'
env -i HOME="$fixture/home" PATH=/usr/bin:/bin "$bleed" \
  --file "$fixture/edit.bleed" exec doc.info
env -i HOME="$fixture/home" PATH=/usr/bin:/bin "$bleed" \
  --file "$fixture/edit.bleed" render --renderer cpu -o "$fixture/edited.png"
```

This exact synthetic copy/edit/save/reopen/render sequence passed on Linux
and Mac. The document digest changed, the original file remained unchanged,
and the edited CPU preview changed 3,626 pixels in the title bounding box.
Review the editable file and image before considering a real project edit.

The optional Docker image can provide stronger fixture isolation: once an
explicit local build succeeds, read the exact image ID from the build receipt
and launch only the selected local commands, with no network and only a
private synthetic fixture mount:

```sh
image="$(cat "$HOME/.local/opt/bleed-c49a9debf5bd-docker/image.id")"
docker run --rm --network none --read-only --cap-drop ALL \
  --security-opt no-new-privileges --tmpfs /tmp:rw,noexec,nosuid,nodev,size=32m \
  --user "$(id -u):$(id -g)" --env HOME=/tmp --workdir /work \
  --mount "type=bind,src=$fixture,dst=/work" "$image" \
  new /work/showcase.bleed --sample showcase
```

Run `docker` only against the verified local context, with no personal home
or credential mounts. The explicit Docker recipe is source-reviewed but its
runtime fixture is not yet verified. No container is started by setup.

## Local browser, not hosted pairing

A full native build includes a local `dist` and CLI. If the user wants the
browser editor, explicitly start the built binary with
`serve --host 127.0.0.1 --port 48995 --dist PATH_TO_PRIVATE_DIST --allowed-origins http://127.0.0.1:48995`
and open only
`http://127.0.0.1:48995/app`. Do not expose the listener publicly, bind
0.0.0.0 on the host, use a reverse proxy, or send real project data to hosted
services. Stop the server afterward. A local browser is not inherently
network-isolated; avoid optional remote fonts/models and enforce egress
rules when the document must remain offline.

Upstream describes encrypted browser rooms/drops and snapshot fragments.
Anyone possessing a room/drop URL with its key can access the shared design;
snapshot fragments can embed entire small designs. Remote browser binding
codes grant read, comment or edit access. The hosted
`https://bleed.build/mcp` bridge performs encryption on the service's side
and can read agent requests during pairing. The local `bleed mcp` keeps pairing
keys local but can still connect to remote projects. Do not use or share any
of these mechanisms by default, or regard traffic encryption as proof that
the hosted server cannot see plaintext. No external share, remote project
pairing, hosted MCP registration or feedback submission is part of this
integration.
