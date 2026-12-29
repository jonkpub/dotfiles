#!/usr/bin/env python3
"""Explicit optional Bleed build from a verified source pin; never starts it."""
import argparse
import hashlib
import json
import os
import platform
import re
import shutil
import stat
import subprocess
import sys
import tarfile
import urllib.parse
import urllib.request
from dataclasses import dataclass
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import private_files as private

COMMIT = "c49a9debf5bdc23a3f47447fec9e63d8336f5436"
TREE = "196a72a58d32f84a1ca38c3d5469300be0b3cb67"
SOURCE_URL = f"https://codeload.github.com/R44VC0RP/bleed/tar.gz/{COMMIT}"
SOURCE_SHA = "42ee1db1cb71edf383dd7b2e5f2dbced5c556c5237fc975ec85f8741ae448749"
LOCK_SHA = "01744359719d98eddb5a842e025be1ca9a649185f4f31217f3699695c9b4cabe"
DOCKERFILE_SHA = "04d2c14e042e4aa62afe1341b121ec4d3c2d1c699efd8d0e669a7703c2e487a2"
LOCAL_DOCKERFILE_SHA = "0223aca6f4b0e6b27c09493e852bc99f1533207482095aa6ce9c5160c04b83d6"
UBUNTU_INDEX = "sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09"
BLOOD = "0.0.25"
MIN_FREE = 4 * 1024**3


@dataclass(frozen=True)
class Archive:
    url: str
    size: int
    sha256: str
    files: int
    expanded: int
    prefix: str = ""


SOURCE = Archive(SOURCE_URL, 12990743, SOURCE_SHA, 331, 25439586, f"bleed-{COMMIT}")


def compiler(name, size, digest, count, expanded):
    return Archive(
        f"https://github.com/anomalyco/blood/releases/download/v{BLOOD}/blood-{BLOOD}-{name}.tar.gz",
        size, digest, count, expanded)


COMPILERS = {
    "linux-native": compiler("linux-x86_64", 140098080,
                             "0c5e90877eda2a174500dbe02f37b35b0c5e771a7e60919b3eb42cb517fd7e84",
                             69, 269433495),
    "mac-native": compiler("macos-arm64", 136220119,
                           "d480f13c805a11a829297fd5dcc9cb0cef71fbcbbacae87725dd3edaabdbe566",
                           67, 249311328),
}


class HTTPSRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        url = urllib.parse.urlsplit(newurl)
        if url.scheme != "https" or url.hostname not in {
            "codeload.github.com", "github.com", "release-assets.githubusercontent.com",
            "objects.githubusercontent.com"
        } or url.username or url.password or url.port not in (None, 443):
            raise ValueError("unapproved archive redirect")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def fetch(archive, output):
    """Bound download; verify complete bytes before extraction or execution."""
    digest = hashlib.sha256()
    count = 0
    opener = urllib.request.build_opener(HTTPSRedirect())
    request = urllib.request.Request(archive.url, headers={"User-Agent": "dotfiles-bleed-setup"})
    with opener.open(request, timeout=60) as reply, output.open("xb") as file:
        while chunk := reply.read(1024 * 1024):
            count += len(chunk)
            if count > archive.size:
                raise ValueError("archive exceeds pinned size")
            digest.update(chunk)
            file.write(chunk)
    if count != archive.size or digest.hexdigest() != archive.sha256:
        raise ValueError("archive size or SHA-256 mismatch")
    return output


def check_archive(path, spec):
    """Recheck on-disk bytes, then validate all members before extracting."""
    if path.stat().st_size != spec.size:
        raise ValueError("archive size mismatch")
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for data in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(data)
    if h.hexdigest() != spec.sha256:
        raise ValueError("archive SHA-256 mismatch")
    members = []
    seen = set()
    count = size = 0
    with tarfile.open(path, "r:gz") as tar:
        for member in tar:
            names = member.name.split("/")
            if any(n in ("", ".", "..") or re.search(r"[\x00-\x1f\x7f\\]", n) for n in names):
                raise ValueError("noncanonical archive member")
            if spec.prefix:
                if names[0] != spec.prefix:
                    raise ValueError("unexpected source archive root")
                names = names[1:]
            relative = "/".join(names)
            if relative in seen:
                raise ValueError("duplicate archive member")
            seen.add(relative)
            if member.isdir():
                if member.size:
                    raise ValueError("unexpected archive directory size")
            elif member.type in (tarfile.REGTYPE, tarfile.AREGTYPE) and relative:
                count += 1
                size += member.size
                if count > spec.files or size > spec.expanded:
                    raise ValueError("archive exceeds pinned expansion")
            else:
                raise ValueError("archive links, devices and special entries refused")
            members.append((member.name, relative, member.isdir(), member.mode))
            if len(members) > spec.files * 3:
                raise ValueError("archive contains too many entries")
    if count != spec.files or size != spec.expanded:
        raise ValueError("unexpected archive file count or expanded size")
    return members


def extract(path, spec, root):
    """Only the approved regular files into a newly created private root."""
    members = check_archive(path, spec)
    root.mkdir(mode=0o700)
    with tarfile.open(path, "r:gz") as tar:
        for name, relative, directory, mode in members:
            if not relative:
                continue
            target = root / relative
            if directory:
                target.mkdir(mode=0o700, parents=True, exist_ok=True)
                continue
            target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            member = tar.getmember(name)
            with tar.extractfile(member) as src, target.open("xb") as dst:
                shutil.copyfileobj(src, dst, length=1024 * 1024)
            target.chmod(0o700 if mode & 0o111 else 0o600)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def local_dockerfile(original):
    """Verified upstream recipe, excluding the optional external model stage."""
    if hashlib.sha256(original.encode()).hexdigest() != DOCKERFILE_SHA:
        raise ValueError("unrecognized upstream Dockerfile")
    start = original.index("# Pinned ZhengPeng7/BiRefNet_lite")
    end = original.index("FROM ubuntu:24.04 AS builder")
    result = original[:start] + original[end:]
    model_copy = (
        "# Copy the pinned ~43 MiB model before /out/dist so its layer stays cached across code-only deploys.\n"
        "COPY --from=models --chown=65532:65532 /models/birefnet-lite-q8.bin /app/dist/data/models/birefnet-lite-q8.bin\n"
    )
    if result.count(model_copy) != 1 or result.count("FROM ubuntu:24.04") != 2:
        raise ValueError("upstream Dockerfile layout changed")
    result = result.replace(model_copy, "").replace(
        "FROM ubuntu:24.04", f"FROM ubuntu:24.04@{UBUNTU_INDEX}")
    if "huggingface.co" in result or "--from=models" in result or " AS models" in result:
        raise ValueError("unexpected optional model stage retained")
    if hashlib.sha256(result.encode()).hexdigest() != LOCAL_DOCKERFILE_SHA:
        raise ValueError("derived Docker recipe differs from reviewed pin")
    return result


def combination(system, machine, backend, mac_version=""):
    if system == "Darwin" and machine == "arm64" and backend == "native":
        major = mac_version.split(".")[0]
        if major.isdigit() and int(major) >= 15:
            return "mac-native"
    if system == "Linux" and machine in ("x86_64", "aarch64") and backend == "docker":
        return "linux-docker"
    if system == "Linux" and machine == "x86_64" and backend == "native":
        return "linux-native"
    return None


def native_tools(kind):
    if kind == "mac-native":
        paths = ("/opt/homebrew/opt/llvm@22/bin/clang", "/opt/homebrew/opt/lld@22/bin/wasm-ld")
        expected = 22
    else:
        paths = (shutil.which("clang-19") or shutil.which("clang"),
                 shutil.which("wasm-ld-19") or shutil.which("wasm-ld"))
        expected = 19
    if any(not p or not os.path.isfile(p) or not os.access(p, os.X_OK) for p in paths):
        raise ValueError("missing pinned-major clang/wasm-ld prerequisites; install independently")
    for path in paths:
        result = subprocess.run([path, "--version"], capture_output=True, text=True, check=True, timeout=10)
        if not re.search(rf"(?:clang version|LLD) {expected}\.", result.stdout + result.stderr, re.IGNORECASE):
            raise ValueError(f"expected LLVM/lld major {expected}; no toolchain changes made")
    return paths


def docker_tool():
    docker = shutil.which("docker")
    if not docker:
        raise ValueError("Docker unavailable; no packages or daemon installed")
    # Deliberately avoid remote contexts and credential-bearing configuration.
    if os.getenv("DOCKER_HOST") or os.getenv("DOCKER_CONTEXT"):
        raise ValueError("clear explicit Docker host/context; only a local Unix socket is allowed")
    candidates = (Path("/var/run/docker.sock"), Path(f"/run/user/{os.getuid()}/docker.sock"))
    for path in candidates:
        try:
            if stat.S_ISSOCK(path.stat().st_mode) and os.access(path, os.R_OK | os.W_OK):
                return docker, "unix://" + str(path.resolve())
        except OSError:
            pass
    raise ValueError("no accessible local Docker Unix socket; do not use sudo or a remote daemon")


def clean_env(build_home, tmp, **settings):
    return {"HOME": str(build_home), "TMPDIR": str(tmp), "PATH": os.defpath,
            "LANG": "C.UTF-8", "GIT_CONFIG_NOSYSTEM": "1", **settings}


def public_fetch_env(env):
    """Keep only credential-free proxy routes for public Git dependency fetch."""
    result = dict(env)
    for key in ("HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy",
                "ALL_PROXY", "all_proxy"):
        value = os.getenv(key, "")
        if not value:
            continue
        parsed = urllib.parse.urlsplit(value)
        if (parsed.scheme in {"http", "https", "socks5", "socks5h"}
                and parsed.hostname and not parsed.username and not parsed.password
                and parsed.path in ("", "/") and not parsed.query and not parsed.fragment):
            result[key] = value
    # Keep ordinary TLS peer verification, no auth headers, tokens, custom
    # Git configuration or SSH agent. The compiler build itself receives no
    # proxy settings after the dependency cache has been populated.
    return result


def run_command(args, cwd, env, timeout=1800, capture=False):
    return subprocess.run([str(a) for a in args], cwd=cwd, env=env,
                          timeout=timeout, check=True, text=True,
                          capture_output=capture)


def check_native_cache_location(target):
    # Blood rejects a package cache under any enclosing Git checkout. Avoid
    # downloading a large compiler only to fail the same predictable check.
    for parent in target.parents:
        if os.path.lexists(parent / ".git"):
            raise ValueError("native build destination lies inside a Git checkout; choose a non-checkout HOME")


def create_target(target):
    with private.directory(str(target.parent), create=True) as parent:
        if private.exists(parent, target.name):
            raise FileExistsError("existing version directory kept; inspect it before retrying")
        os.mkdir(target.name, 0o700, dir_fd=parent)
        fd = os.open(target.name, private.DIR, dir_fd=parent)
        try:
            private.verify_dir(fd, destination=True)
        finally:
            os.close(fd)


def already_present(target):
    with private.directory(str(target.parent), missing=True) as parent:
        return parent is not None and private.exists(parent, target.name)


def build_native(kind, target, source, tools, cli_only=False):
    archive = COMPILERS[kind]
    compiler_tar = fetch(archive, target / "blood.tar.gz")
    toolchain = target / "compiler"
    extract(compiler_tar, archive, toolchain)
    blood = toolchain / "blood"
    if not blood.is_file() or not (toolchain/"std-store/sysroot.k2").is_file():
        raise ValueError("pinned compiler layout is incomplete")
    compiler_tar.unlink()  # own verified download, not a user file
    home = target / "build-home"
    tmp = target / "build-tmp"
    home.mkdir(mode=0o700)
    tmp.mkdir(mode=0o700)
    cache = target / "cache"
    cache.mkdir(mode=0o700)
    store = target / "store"  # outside the source tree
    tool_path = os.pathsep.join([str(Path(p).parent) for p in tools] + [os.defpath])
    env = clean_env(home, tmp, PATH=tool_path, BLOOD_TOOLCHAIN="local",
                    BLOOD_CC=tools[0], BLOOD_WASM_LD=tools[1], BLOOD_CACHE_DIR=str(cache))
    version = run_command([blood, "--version"], source, env, 15, capture=True).stdout.strip()
    if not version.startswith(f"blood {BLOOD} "):
        raise ValueError("unexpected Bleed compiler version")
    run_command([blood, "pkg", "fetch"], source, public_fetch_env(env), 300)
    if sha(source/"package.lock") != LOCK_SHA:
        raise ValueError("package fetch changed the pinned lock")
    run_command([blood, "--frozen", "pkg", "fetch"], source, public_fetch_env(env), 300)
    output = target / "dist"
    # Equivalent upstream development recipe, explicit isolated store and
    # frozen builds. It omits wasm-opt and the large optional cutout model.
    build = [blood, "--db", store, "--frozen", "build"]
    # Build the exact CLI first; explicit --cli-only avoids the editor build.
    run_command(build + ["server.main", "--opt", "1", "--lto", "off", "-o", target/"bleed"], source, env)
    if not cli_only:
        work = source / "target"
        work.mkdir(mode=0o700)
        run_command(build + ["site_build.main", "--opt", "1", "--lto", "off", "-o", work/"site_build"], source, env)
        run_command(build + ["editor.root", "--emit", "cdylib", "--target", "wasm32-unknown-unknown",
                             "--opt", "1", "--lto", "thin", "-o", work/"editor.wasm"], source, env)
        run_command([work/"site_build", "--check-wasm", work/"editor.wasm"], source, env)
        run_command([work/"site_build", output], source, env)
        if not (output/"app.html").is_file() or not (output/"editor.wasm").is_file():
            raise ValueError("browser build outputs missing")
    if sha(source/"package.lock") != LOCK_SHA or not (target/"bleed").is_file():
        raise ValueError("build outputs or lock verification failed")
    run_command([target/"bleed", "--help"], source, env, 30, capture=True)
    return {"binary": "bleed", "dist": None if cli_only else "dist", "compiler": version}


def build_docker(target, source, tools, machine):
    docker, host = tools
    config = target/"docker-config"
    config.mkdir(mode=0o700)
    home = target/"build-home"
    tmp = target/"build-tmp"
    home.mkdir(mode=0o700)
    tmp.mkdir(mode=0o700)
    env = clean_env(home, tmp, DOCKER_BUILDKIT="1")
    command = [docker, "--host", host, "--config", config]
    run_command(command + ["info", "--format", "{{.ServerVersion}}"], source, env, 20, capture=True)
    file = target/"Dockerfile.local"
    file.write_text(local_dockerfile((source/"Dockerfile").read_text()))
    image_id = target/"image.id"
    # No mutable tag to overwrite; retain the exact local image ID and label.
    run_command(command + ["build", "--platform", "linux/amd64" if machine == "x86_64" else "linux/arm64",
                           "--label", f"org.opencontainers.image.revision={COMMIT}",
                           "--iidfile", image_id, "-f", file, source], source, env, 3600)
    ident = image_id.read_text().strip()
    if not re.fullmatch(r"sha256:[0-9a-f]{64}", ident):
        raise ValueError("Docker build did not return an image ID")
    revision = run_command(command + ["image", "inspect", ident, "--format",
                                     '{{index .Config.Labels "org.opencontainers.image.revision"}}'],
                           source, env, 20, capture=True).stdout.strip()
    if revision != COMMIT:
        raise ValueError("Docker image revision label differs from pinned source")
    return {"image_id": ident}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--backend", choices=("native", "docker"))
    parser.add_argument("--cli-only", action="store_true", help="native headless fixture build; skip browser assets")
    args = parser.parse_args()
    if args.cli_only and args.backend != "native":
        parser.error("--cli-only requires --backend native")
    os.umask(0o077)
    system, machine, mac_version = platform.system(), platform.machine(), platform.mac_ver()[0]
    print(f"Bleed · https://github.com/R44VC0RP/bleed/tree/{COMMIT} (MIT, unsigned source commit)")
    print(f"Source archive SHA-256: {SOURCE_SHA}; Blood compiler {BLOOD}; locked packages")
    print("Optional only: no automatic service, browser, model download, sharing, pairing or MCP registration.")
    print("Linux Docker: local Unix socket only, pinned Ubuntu base, optional large model excluded.")
    print("Native Linux x64: clang/wasm-ld 19; Apple silicon macOS 15+: Homebrew llvm@22 and lld@22.")
    print("Builds need network for pinned source/compiler/dependencies and at least 4 GiB free; no prerequisite installation.")
    if not args.apply:
        for backend in (args.backend,) if args.backend else ("native", "docker"):
            kind = combination(system, machine, backend, mac_version)
            if kind:
                print(f"Plan: {backend} -> ~/.local/opt/bleed-{COMMIT[:12]}-{backend}" + ("-cli" if args.cli_only else ""))
        print("Dry run only. Choose --backend native or docker and --apply explicitly.")
        return 0
    target = None
    try:
        if not args.backend:
            raise ValueError("explicit --backend is required with --apply")
        kind = combination(system, machine, args.backend, mac_version)
        if not kind:
            raise ValueError("unsupported host/backend; no changes")
        home = Path.home()
        if home == Path("/") or not home.is_absolute() or home.resolve(strict=True) != home:
            raise ValueError("expected canonical non-root HOME")
        target = home/".local/opt"/(f"bleed-{COMMIT[:12]}-{args.backend}" + ("-cli" if args.cli_only else ""))
        if kind.endswith("native"):
            check_native_cache_location(target)
        if already_present(target):
            raise ValueError("version directory already exists; kept unchanged, not reverified")
        if shutil.disk_usage(home).free < MIN_FREE:
            raise ValueError("insufficient free space for isolated build")
        tools = native_tools(kind) if kind.endswith("native") else docker_tool()
        create_target(target)
        source = target/"source"
        archive = fetch(SOURCE, target/"source.tar.gz")
        extract(archive, SOURCE, source)
        if sha(source/"package.lock") != LOCK_SHA or sha(source/"Dockerfile") != DOCKERFILE_SHA:
            raise ValueError("source manifests differ from reviewed pin")
        archive.unlink()
        result = build_native(kind, target, source, tools, args.cli_only) if kind.endswith("native") else build_docker(target, source, tools, machine)
        (target/"BUILD-RECEIPT.json").write_text(json.dumps({"source": COMMIT, "tree": TREE,
                                                            "backend": args.backend, **result}, indent=2)+"\n")
        print(f"Built pinned Bleed in {target}; not started or connected.")
        print(json.dumps(result))
    except (OSError, ValueError, subprocess.SubprocessError, tarfile.TarError) as exc:
        print(f"bleed setup: {exc}", file=sys.stderr)
        if target and target.exists():
            print(f"Existing or partial version directory kept for inspection: {target}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
