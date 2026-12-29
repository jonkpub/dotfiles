#!/usr/bin/env python3
"""Explicit, create-only Transfuse release install; never execute the app."""

import argparse
import ctypes
import hashlib
import io
import os
import platform
import plistlib
import shutil
import stat
import struct
import sys
import tarfile
import time
import urllib.parse
import urllib.request
import uuid
import zipfile
from dataclasses import dataclass
from pathlib import Path

# Run this entry point with Python isolated mode; import only the audited
# descriptor-relative filesystem helper from this same trusted checkout.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import private_files as private

VERSION = "0.3.0"
SOURCE_COMMIT = "30321dee70bab6da0f7aff62c67afc8c9de8fc13"
RELEASE = f"https://github.com/s-kris/transfuse/releases/tag/v{VERSION}"
LICENSE = f"https://github.com/s-kris/transfuse/blob/{SOURCE_COMMIT}/LICENSE.md"
ASSET_BASE = f"https://github.com/s-kris/transfuse/releases/download/v{VERSION}/"
NOTICE = "Big Time Public License 2.0.2: verify eligible personal/noncommercial or small-business use first."
QUARANTINE = b"com.apple.quarantine"


@dataclass(frozen=True)
class Asset:
    filename: str
    size: int
    sha256: str
    kind: str
    directories: tuple
    # Exact release paths, installed relative paths, uncompressed size, executable.
    files: tuple


LINUX = Asset(
    "transfuse-linux-x86_64.tar.gz", 3808077,
    "b7b9d1b55df81bbd3ce7d421701fa3559a30e44379b1eeb8f4c24607dedfa48c", "tar",
    ("transfuse",),
    (
        ("transfuse/LICENSE.md", "LICENSE.md", 6784, False),
        ("transfuse/THIRD-PARTY-NOTICES.md", "THIRD-PARTY-NOTICES.md", 4576, False),
        ("transfuse/libwgpu_native.so", "libwgpu_native.so", 7675432, True),
        ("transfuse/transfuse", "transfuse", 1690856, True),
    ),
)
MAC = Asset(
    "transfuse-mac-arm64.zip", 936690,
    "cc8e65e3793b50d486c42d55786414554647ff1ce872d09e7ff661303095ac4d", "zip",
    ("Transfuse.app", "Transfuse.app/Contents", "Transfuse.app/Contents/_CodeSignature",
     "Transfuse.app/Contents/MacOS"),
    (
        ("LICENSE.md", "LICENSE.md", 6784, False),
        ("THIRD-PARTY-NOTICES.md", "THIRD-PARTY-NOTICES.md", 4576, False),
        ("Transfuse.app/Contents/_CodeSignature/CodeResources",
         "Transfuse.app/Contents/_CodeSignature/CodeResources", 2200, False),
        ("Transfuse.app/Contents/MacOS/transfuse", "Transfuse.app/Contents/MacOS/transfuse", 1800496, True),
        ("Transfuse.app/Contents/Info.plist", "Transfuse.app/Contents/Info.plist", 596, False),
    ),
)


def select(system, machine, mac_version=""):
    if system == "Linux" and machine == "x86_64":
        return LINUX
    if system == "Darwin" and machine == "arm64":
        major = mac_version.split(".")[0]
        if major.isdigit() and int(major) >= 15:
            return MAC
    return None


def destination(home, asset):
    parent = home / ("Applications" if asset.kind == "zip" else ".local/opt")
    name = f"Transfuse-{VERSION}" if asset.kind == "zip" else f"transfuse-{VERSION}"
    return parent / name


class ReleaseRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        url = urllib.parse.urlsplit(newurl)
        if url.scheme != "https" or url.hostname not in {
            "github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"
        } or url.username or url.password or url.port not in (None, 443):
            raise ValueError("unexpected release download redirect")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def download(asset):
    opener = urllib.request.build_opener(ReleaseRedirect())
    request = urllib.request.Request(ASSET_BASE + asset.filename,
                                     headers={"User-Agent": "dotfiles-transfuse-install"})
    with opener.open(request, timeout=45) as reply:
        data = reply.read(asset.size + 1)
    return data


def archive_files(asset, data):
    """Strict allowlist; no archive extraction APIs, links, duplicate or extra entries."""
    if len(data) != asset.size or hashlib.sha256(data).hexdigest() != asset.sha256:
        raise ValueError("release size or SHA-256 mismatch; nothing installed")

    files = {name: (target, size, executable) for name, target, size, executable in asset.files}
    expected = set(files) | set(asset.directories)
    seen = set()
    result = {}

    def member(name, directory, regular, size, read):
        if name not in expected or name in seen:
            raise ValueError("unexpected or duplicate archive member")
        seen.add(name)
        if name in asset.directories:
            if not directory or size:
                raise ValueError("unexpected archive directory type")
            return
        target, expected_size, executable = files[name]
        if not regular or size != expected_size:
            raise ValueError("unexpected archive file type or size")
        content = read(expected_size + 1)
        if len(content) != expected_size:
            raise ValueError("incomplete archive file")
        result[target] = (content, executable)

    if asset.kind == "tar":
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as archive:
            for entry in archive:
                if entry.name in files and not entry.isfile():
                    raise ValueError("archive contains a non-regular file")
                def read(n):
                    with archive.extractfile(entry) as stream:
                        return stream.read(n)
                member(entry.name, entry.isdir(), entry.isfile(), entry.size, read)
    elif asset.kind == "zip":
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            for entry in archive.infolist():
                mode = entry.external_attr >> 16
                def read(n):
                    with archive.open(entry) as stream:
                        return stream.read(n)
                member(entry.filename.removesuffix("/"),
                       entry.is_dir() and stat.S_ISDIR(mode),
                       not entry.is_dir() and stat.S_ISREG(mode),
                       entry.file_size, read)
    else:
        raise ValueError("unknown release archive kind")
    if seen != expected:
        raise ValueError("archive is missing release files")
    return result


def verify_payload(asset, files):
    if asset is LINUX:
        for name in ("transfuse", "libwgpu_native.so"):
            data = files[name][0]
            if data[:6] != b"\x7fELF\x02\x01" or struct.unpack_from("<H", data, 18)[0] != 62:
                raise ValueError("expected Linux x86-64 ELF")
    elif asset is MAC:
        binary = files["Transfuse.app/Contents/MacOS/transfuse"][0]
        if binary[:4] != b"\xcf\xfa\xed\xfe" or struct.unpack_from("<I", binary, 4)[0] != 0x0100000c:
            raise ValueError("expected macOS arm64 Mach-O")
        info = plistlib.loads(files["Transfuse.app/Contents/Info.plist"][0])
        if (info.get("CFBundleIdentifier"), info.get("CFBundleExecutable"),
                info.get("CFBundleShortVersionString"), info.get("LSMinimumSystemVersion")) != (
                "uk.co.humanintellectlabs.transfuse", "transfuse", VERSION, "15.0"):
            raise ValueError("unexpected macOS application metadata")
    else:
        raise ValueError("unknown release platform")


def quarantine(fd, value):
    """Set and read back quarantine through the opened Darwin descriptor.

    The upstream bundle is ad-hoc signed, not notarized. Python extraction
    must not drop the normal quarantine boundary. Never clear attributes,
    open the app, change Gatekeeper, or re-sign the downloaded binary.
    """
    if sys.platform != "darwin":
        raise ValueError("Darwin quarantine unavailable")
    lib = ctypes.CDLL(None, use_errno=True)
    lib.fsetxattr.argtypes = (ctypes.c_int, ctypes.c_char_p, ctypes.c_void_p,
                            ctypes.c_size_t, ctypes.c_uint32, ctypes.c_int)
    lib.fsetxattr.restype = ctypes.c_int
    lib.fgetxattr.argtypes = lib.fsetxattr.argtypes
    lib.fgetxattr.restype = ctypes.c_ssize_t
    if lib.fsetxattr(fd, QUARANTINE, value, len(value), 0, 0) != 0:
        raise OSError(ctypes.get_errno(), "could not preserve macOS quarantine")
    observed = ctypes.create_string_buffer(len(value))
    if lib.fgetxattr(fd, QUARANTINE, observed, len(value), 0, 0) != len(value) or observed.raw != value:
        raise ValueError("macOS quarantine readback failed")


def present(target):
    with private.directory(str(target.parent), missing=True) as parent:
        return parent is not None and private.exists(parent, target.name)


def publish(target, files, *, mac=False, quarantine_fn=quarantine):
    """Create one new version directory; retain existing paths and notices.

    Descriptor-relative writes reuse the workstation's trust boundary. The
    executable is enabled only after all bytes and macOS quarantine verify.
    No overwrite, shell launch, PATH symlink, or personal request-store access.
    """
    with private.directory(str(target.parent), create=True) as parent:
        if private.exists(parent, target.name):
            raise ValueError("destination appeared; existing application kept")
        os.mkdir(target.name, 0o700, dir_fd=parent)
        root = os.open(target.name, private.DIR, dir_fd=parent)
        dirs = {"": root}
        executable_fds = []
        try:
            private.verify_dir(root, destination=True)
            value = f"0081;{int(time.time()):x};dotfiles;{uuid.uuid4()}".encode("ascii")
            for path, (data, executable) in files.items():
                components = path.split("/")
                if any(part in ("", ".", "..") for part in components):
                    raise ValueError("invalid installation file")
                prefix = ""
                for name in components[:-1]:
                    child = (prefix + "/" + name).lstrip("/")
                    if child not in dirs:
                        os.mkdir(name, 0o700, dir_fd=dirs[prefix])
                        fd = os.open(name, private.DIR, dir_fd=dirs[prefix])
                        dirs[child] = fd
                        private.verify_dir(fd, destination=True)
                    prefix = child
                fd = os.open(components[-1],
                             os.O_WRONLY | os.O_CREAT | os.O_EXCL | private.FILE,
                             0o600, dir_fd=dirs[prefix])
                try:
                    private.verify_acl(fd)
                    os.fchmod(fd, 0o600)
                    private.write_all(fd, data)
                    if executable:
                        if mac:
                            quarantine_fn(fd, value)
                        executable_fds.append(fd)
                        fd = None
                finally:
                    if fd is not None:
                        os.close(fd)
            if mac:
                quarantine_fn(dirs["Transfuse.app"], value)
            for fd in executable_fds:
                os.fchmod(fd, 0o700)
                os.fsync(fd)
            # Check publication identity against the retained root descriptor.
            if private.identity(os.stat(target.name, dir_fd=parent, follow_symlinks=False)) != private.identity(os.fstat(root)):
                raise ValueError("application directory changed during installation")
        except (OSError, ValueError):
            # Make any created executable inert on failure; never delete or
            # replace a raced path. The partial directory is explicit.
            for fd in executable_fds:
                try:
                    os.fchmod(fd, 0o600)
                except OSError:
                    pass
            raise
        finally:
            for fd in executable_fds:
                os.close(fd)
            for fd in reversed(list(dirs.values())):
                os.close(fd)


def run(asset, home, *, apply=False, accept_license=False, fetch=download, emit=print, headless=False):
    emit(f"Transfuse {VERSION} · {RELEASE}")
    emit(f"Source commit: {SOURCE_COMMIT}")
    emit(NOTICE)
    emit(f"License: {LICENSE}")
    if accept_license and not apply:
        raise ValueError("--accept-license requires --apply")
    if asset is None:
        emit("Skipped: supported platforms are Linux x64 and Apple silicon macOS 15+; no changes")
        return
    target = destination(home, asset)
    emit(f"Verified release target: {target}")
    emit("No launch, sign-in, MCP registration, request-store access or existing-app replacement.")
    if asset.kind == "zip":
        emit("Ad-hoc signed, not notarized; normal macOS security checks still apply.")
    else:
        emit("Linux desktop needs curl, Vulkan, FreeType, HarfBuzz, Fontconfig; import also needs zenity.")
        if headless:
            emit("Headless explicit opt-in: isolated synthetic MCP fixtures only; desktop requires a display.")
    if not apply:
        emit("Dry run only. Apply explicitly with --accept-license after reviewing eligibility.")
        return
    if not accept_license:
        raise ValueError("explicit --accept-license is required for eligible use")
    if home == Path("/") or not home.is_absolute() or home.resolve(strict=True) != home:
        raise ValueError("expected canonical non-root HOME")
    if present(target):
        emit("Existing destination kept unchanged; not reverified.")
        return
    if shutil.which("curl") is None:
        raise ValueError("system curl is required; no packages installed")
    data = fetch(asset)
    files = archive_files(asset, data)
    verify_payload(asset, files)
    try:
        publish(target, files, mac=asset.kind == "zip")
    except (OSError, ValueError) as error:
        raise ValueError(f"installation refused or incomplete; inspect {target} before retrying ({error})") from error
    emit("Pinned archive verified, installed with original notices. Application not started.")
    emit(f"Manual application: {target / ('Transfuse.app' if asset.kind == 'zip' else 'transfuse')}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--accept-license", action="store_true",
                        help="explicitly confirm your use qualifies under upstream terms")
    args = parser.parse_args()
    os.umask(0o077)
    try:
        run(select(platform.system(), platform.machine(), platform.mac_ver()[0]), Path.home(),
            apply=args.apply, accept_license=args.accept_license,
            headless=not (os.getenv("DISPLAY") or os.getenv("WAYLAND_DISPLAY")))
    except (OSError, ValueError, tarfile.TarError, zipfile.BadZipFile, plistlib.InvalidFileException) as exc:
        print(f"transfuse: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
