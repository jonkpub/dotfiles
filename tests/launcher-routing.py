"""Opt-in desktop smoke test against an installed Switchblade executable.

Use a private home, synthetic roots, a blocked-off loopback port and a hidden
development host. Only reindex the synthetic store. Never use live settings.
"""
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import socket
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
COMMANDS = {
    "files": ("Search Files", "cmd:search_files"),
    "screenshots": ("Search Screenshots", "cmd:search_screenshots"),
    "power": ("Keep Awake", "cmd:keep_awake"),
}


def main(host, tmp, port):
    base = tmp / "h"
    state = base / "s"
    sock = state / "control.sock"
    if len(os.fsencode(sock)) >= 103:
        raise RuntimeError("Use a shorter private TMPDIR")
    pack = state / "config/extensions/dotfiles"
    tree = base / "repo"
    sources = tree / "integrations/switchblade"
    for path in (tree / "core", tree / "docs", base / "cache", base / "tmp",
                 tree / "lib", sources, pack, state / "cache", state / "share"):
        path.mkdir(parents=True, mode=0o700)
    env = dict(HOME=str(base), PATH="/usr/local/bin:/usr/bin:/bin", LANG="en_US.UTF-8",
               SWITCHBLADE_HOME=str(state), TMPDIR=str(base / "tmp"),
               XDG_CONFIG_HOME=str(base / ".config"), XDG_CACHE_HOME=str(base / "cache"),
               XDG_DATA_HOME=str(base / "share"))
    if sys.platform == "linux":
        for name in ("DISPLAY", "WAYLAND_DISPLAY", "XDG_RUNTIME_DIR", "DBUS_SESSION_BUS_ADDRESS",
                     "XAUTHORITY", "WGPU_BACKEND", "VK_DRIVER_FILES"):
            if name in os.environ:
                env[name] = os.environ[name]
    original = ("# switchblade-overrides v2\nW\t1\nV\t0\nU\t0\nQ\t0\nCS\t0\n"
                "B\t0\nMN\t0\nCT\t0\nFS\t1\nK\tcmd+ctrl+alt+shift+9\n").encode()
    settings = state / "config/overrides.tsv"
    settings.write_bytes(original)
    # Give the synthetic user a nondefault order and a disabled extension
    # card. Pinning commands must leave both preferences alone.
    widgets = state / "config/widgets.tsv"
    order = [("sessions", True), ("summary", False), ("catalog", True),
             ("todos", True), ("apps", False), ("review", False)]
    layout = ("SWITCHBLADE_WIDGETS_V1\nPRICE\tAAPL\n" + "".join(
        f"SLOT\tplugin:dotfiles/{name}\t{int(enabled)}\n" for name, enabled in order
    )).encode()
    widgets.write_bytes(layout)
    script = tree / "lib/workspace-routing.py"
    shutil.copyfile(ROOT / "lib/workspace-routing.py", script)
    launcher = tree / "lib/workspace-launcher.py"
    shutil.copyfile(ROOT / "lib/workspace-launcher.py", launcher)
    shutil.copyfile(ROOT / "lib/workspace_pair.py", tree / "lib/workspace_pair.py")
    shutil.copyfile(ROOT / "lib/private_files.py", tree / "lib/private_files.py")
    # Compare the installed manifest against a copy with this fixture's
    # endpoint. The reserved socket never listens or accepts connections.
    endpoint = b"127.0.0.1:47651"
    mock = f"127.0.0.1:{port}".encode()
    manifest = (ROOT / "integrations/switchblade/switchblade.toml").read_bytes()
    module = (ROOT / ".build/switchblade-template.wasm").read_bytes()
    marker = b"DOTFILES_LOCAL_KEY_V1".ljust(64, b"~")
    assert len(mock) == len(endpoint) and port != 47651
    assert manifest.count(endpoint) == module.count(endpoint) == module.count(marker) == 1
    for location in [sources, pack]:
        (location / "switchblade.toml").write_bytes(manifest.replace(endpoint, mock))
    service = base / ".local/share/workstation/service"
    service.mkdir(parents=True, mode=0o700)
    key = secrets.token_hex(32).encode()
    (service / "key").write_bytes(key)
    updated = module.replace(endpoint, mock)
    (pack / "plugin.wasm").write_bytes(updated.replace(marker, key))
    digest = hashlib.sha256(updated).hexdigest()
    checksum = hashlib.sha256((pack / "switchblade.toml").read_bytes()).hexdigest()
    (service / "plugin.sha256").write_text(f"{digest} {checksum}\n")
    tag, revision, original_digest = (ROOT / ".build/switchblade-sdk").read_text().split()
    assert original_digest == hashlib.sha256(module).hexdigest()
    (tree / ".build").mkdir()
    (tree / ".build/switchblade-sdk").write_text(f"{tag} {revision} {digest}\n")
    token = secrets.token_hex(8)
    for i, parent in enumerate(["core", "docs", "cache", "core/.hidden", "docs/node_modules"]):
        folder = tree / parent
        folder.mkdir(mode=0o700, exist_ok=True)
        (folder / f"fixture{token}{i}.md").write_text("test\n")

    def route(*args, home=False):
        options = ["--home"] if home else ["--pin", *COMMANDS, "--hide-builtins"]
        result = subprocess.run([sys.executable, "-I", script, *options, *args], env=env, cwd=base,
                                timeout=10, capture_output=True)
        if result.returncode:
            raise RuntimeError("Routing operation refused: " + result.stderr.decode()[:120])
        return result.stdout

    def ctl(*args):
        p = subprocess.run([host, "ctl", "--socket", sock, *args], env=env, cwd=base,
                           capture_output=True, timeout=6, check=True)
        result = json.loads(p.stdout)
        assert result["ok"]
        return result["data"]

    def keys(query):
        return [v.get("key") for v in ctl("search", query)]

    def verify(edited, expected=order, saved=layout):
        # A Linux dev host can persist its last Quit action. Start each
        # direct-launch fixture with a fresh session, keeping its settings.
        (state / "dev-session.tsv").unlink(missing_ok=True)
        with (tmp / "host.log").open("wb") as log:
            app = subprocess.Popen([host, "--hidden", "--dev", "--socket", sock,
                                    "--root", tree / "core", "--root", tree / "docs",
                                    "--hotkey", "cmd+ctrl+alt+shift+9"], cwd=base, env=env,
                                   stdin=subprocess.DEVNULL, stdout=log, stderr=log)
        try:
            deadline = time.monotonic() + 14
            while not sock.is_socket():
                assert app.poll() is None and time.monotonic() < deadline, "Host did not start"
                time.sleep(0.05)
            status = ctl("status")
            assert status["running"] and not status["visible"] and status["socket"] == str(sock)
            assert status["clipboard_count"] == 0
            assert status["files"] == 2, ("custom root count", status["files"])
            attempt = subprocess.run([sys.executable, "-I", launcher, host, "--start"],
                                     env=env, capture_output=True, timeout=8)
            assert attempt.returncode and b"Unverified Switchblade" in attempt.stderr
            for slug, (title, builtin) in COMMANDS.items():
                assert "ext:dotfiles/" + slug in keys("Dotfiles " + slug.capitalize())
                supported = sys.platform == "darwin" or slug == "files"
                assert (builtin in keys(title)) == (supported and not edited), (
                    "built-in visibility", slug, edited)
            if edited:
                assert keys("")[:3] == ["ext:dotfiles/" + name for name in COMMANDS], "Missing root pins"
            ctl("mode", "widgets")
            menu = ctl("inspect")
            assert not menu.get("audit_warnings")
            rows = [e for e in menu["elements"] if e["ref"].startswith("row:")]
            assert [(e["key"], e["checked"]) for e in rows[:len(expected)]] == [
                ("widget:plugin:dotfiles/" + name, enabled) for name, enabled in expected
            ], "Widget order or enabled state changed"
            assert not ctl("status")["visible"]
            print("Verified two roots and", "three pins and hidden duplicates" if edited else "original commands")
            ctl("quit")
            assert app.wait(timeout=8) == 0
            assert widgets.read_bytes() == saved
        finally:
            if app.poll() is None:
                app.terminate()
                try:
                    app.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    app.kill()
                    app.wait()

    verify(False)
    baseline = settings.read_bytes()
    token = re.search(rb"^DIGEST ([a-f0-9]{64})$", route(), re.MULTILINE).group(1).decode()
    route("--apply", token, "--quit-confirmed")
    verify(True)
    route("--rollback", token, "--quit-confirmed")
    assert settings.read_bytes() == baseline
    home_token = re.search(rb"^DIGEST ([a-f0-9.]+)$", route(home=True), re.MULTILINE).group(1).decode()
    assert widgets.read_bytes() == layout
    route("--apply", home_token, "--quit-confirmed", home=True)
    verify(False, [("apps", True), ("review", True), ("summary", True),
                   ("sessions", True), ("catalog", True), ("todos", True)], widgets.read_bytes())
    route("--rollback", home_token, "--quit-confirmed", home=True)
    assert widgets.read_bytes() == layout and settings.read_bytes() == baseline
    verify(False)
    # An unmanaged dev host may restore a previous query or visible state.
    # Remove only this test's own dev session after verifying the refusal.
    session = state / "dev-session.tsv"
    session.touch(exist_ok=True)
    attempt = subprocess.run([sys.executable, "-I", launcher, host, "--start"],
                             env=env, capture_output=True, timeout=8)
    assert attempt.returncode and b"development session" in attempt.stderr
    session.unlink()
    try:
        for _ in range(2):  # Cold start and verified reuse.
            subprocess.run([sys.executable, "-I", launcher, host, "--start"],
                           env=env, timeout=18, check=True)
        assert ctl("status")["files"] == 0
        for parent in ["cache", "core/.hidden", "docs/node_modules", "docs"]:
            (tree / parent / "added.md").write_text("test\n")
        (tree / "core/generated").mkdir()
        (tree / "core/generated/output.md").write_text("test\n")
        (tree / "docs/credentials.json").write_text("{}\n")
        assert not any(t.startswith("file:") for t in keys(token))
        # Exercise a full rescan after creating out-of-policy names.
        result = ctl("run", "cmd:reindex_files")
        assert result["key"] == "cmd:reindex_files"
        end = time.monotonic() + 3
        while time.monotonic() < end:
            assert ctl("status")["files"] == 0, "Managed launcher unexpectedly indexed files"
            time.sleep(0.25)
        assert not ctl("status")["visible"]
        print("Managed startup, peer verification, empty native index and rescan passed")
    finally:
        if sock.is_socket():
            ctl("quit")
            end = time.monotonic() + 8
            while sock.is_socket() and time.monotonic() < end:
                time.sleep(0.05)
            assert not sock.is_socket()
    assert widgets.read_bytes() == layout
    print("Real host routing, widget order and exact settings rollback passed")


if __name__ == "__main__":
    if len(sys.argv) != 2 or not Path(sys.argv[1]).is_absolute():
        sys.exit("usage: python3 -I tests/launcher-routing.py ABSOLUTE_HOST_EXECUTABLE")
    os.umask(0o077)
    with tempfile.TemporaryDirectory() as directory, socket.socket() as hold:
        hold.bind(("127.0.0.1", 0))
        main(Path(sys.argv[1]).resolve(strict=True), Path(directory).resolve(), hold.getsockname()[1])
