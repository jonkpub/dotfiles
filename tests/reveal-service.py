#!/usr/bin/env python3
"""Exercise the authenticated handoff with a disposable HOME and pairing.

Use --isolated when a live service may be running. It builds the identical
Blood sources in a temporary directory with just the listener port changed.
"""
import argparse
import http.client
import os
from pathlib import Path
import secrets
import shutil
import socket
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
LISTEN = "127.0.0.1"


def exercise(home, executable, port):
    env = dict(os.environ, HOME=str(home))
    key = secrets.token_hex(32)
    credential = home / "local.key"
    credential.write_text(key)
    credential.chmod(0o600)
    chosen = home / "Projects" / "Café '1'.txt"
    chosen.parent.mkdir()
    chosen.write_text("never preview me")
    command = [executable, "serve", ROOT, credential]
    def denied():
        p = subprocess.run(command, env=env, capture_output=True, timeout=3)
        assert p.returncode and key.encode() not in p.stdout + p.stderr

    credential.chmod(0o644)
    denied()
    credential.chmod(0o600)
    alias = home / "extra-link"
    os.link(credential, alias)
    denied()
    alias.unlink()
    credential.rename(alias)
    credential.symlink_to(alias)
    denied()
    credential.unlink()
    alias.rename(credential)
    credential.write_text("z" * 64)
    denied()
    credential.write_text(key)
    child = subprocess.Popen(command, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    def call(method, op, code=200, secret=key, **extra):
        headers = {"X-Workspace-Key": secret, **extra}
        conn = http.client.HTTPConnection(LISTEN, port, timeout=3)
        try:
            conn.request(method, "/v1/" + op, headers=headers)
            response = conn.getresponse()
            assert response.status == code, (method, op.split("/")[0], code, response.status)
            assert response.getheader("Cache-Control") == "no-store"
            return response.read().decode()
        finally:
            conn.close()

    def invoke(*args):
        return subprocess.check_output([executable, *args], env=env, text=True).strip()

    try:
        deadline = time.monotonic() + 5
        while True:
            assert child.poll() is None, "Is another listener running? Use --isolated."
            try:
                call("GET", "reveal", 403, secret="invalid")
                break
            except ConnectionRefusedError:
                if time.monotonic() > deadline:
                    raise
                time.sleep(.025)
        assert child.poll() is None
        # Home cards are authenticated, read-only and aggregate only. Use
        # one synthetic scope and verify neither names nor text escape.
        for route in ("card-files", "card-power"):
            call("GET", route, 403, secret="invalid")
            call("POST", route, 403)
        assert call("GET", "card-power") == "No hold\t0 sessions"
        assert call("GET", "card-files") == "No catalog\tAdd a location"
        invoke("search-index", ROOT, "add", "Projects")
        assert call("GET", "card-files") == "1 file\t1 location"
        (chosen.parent / "not-indexed.txt").write_text("only visible after refresh")
        assert call("GET", "card-files") == "1 file\t1 location"
        tiles = [row.split("\t") for row in call("GET", "status").splitlines()[1:]]
        assert len(tiles) == 16 and all(len(row) == 6 for row in tiles)
        assert {row[0] for row in tiles if row[5] != "go"} == {"sync"}
        badges = {row[0]: row[3] for row in tiles}
        assert badges["files"] == "1 file" and badges["power"] == "No hold"
        for name, route in (("search", "card-files"), ("files", "card-files"), ("power", "card-power")):
            invoke("feature", name, "off")
            assert call("GET", route) == f"Paused\t{name.title()}"
            invoke("feature", name, "on")
        invoke("search-index", ROOT, "remove", "Projects")
        first, second = secrets.token_hex(16), secrets.token_hex(16)
        token = invoke("reveal", ROOT, "items", chosen)
        initial = f"reveal/{first}{token}"
        other = f"reveal/{second}{token}"
        call("GET", initial, 403)
        call("POST", initial, 403, Origin="https://example.invalid")
        call("POST", initial, 403, Host="example.invalid")
        call("POST", "reveal/" + first + "00", 503)
        call("POST", "reveal/" + first + "ff", 503)
        call("POST", "reveal/" + first + "ffg", 403)
        assert call("POST", initial) == "queued"
        call("POST", other, 503)
        call("POST", "withdraw/" + second)
        assert call("GET", "receipt/" + first) == "waiting"
        assert call("GET", "receipt/" + second) == "expired"
        selected = call("GET", "reveal")
        assert chosen.name in selected and "\tSelected\t" in selected
        assert str(home) not in selected and "never preview me" not in selected
        assert "No pending request" in call("GET", "reveal")
        call("POST", other, 503)
        assert call("GET", "receipt/" + first) == "received"
        assert call("POST", "withdraw/" + first) == "cleared"
        assert call("POST", other) == "queued"
        assert call("POST", "withdraw/" + second) == "cleared"
        assert "No pending request" in call("GET", "reveal")

        for change in ("replace", "revoke", "deny", "link"):
            token = invoke("reveal", ROOT, "items", chosen)
            assert call("POST", f"reveal/{first}{token}") == "queued"
            if change == "replace":
                chosen.rename(home / "before")
                chosen.write_text("changed")
            elif change == "revoke":
                invoke("feature", "files", "off")
            elif change == "deny":
                chosen.chmod(0)
            else:
                chosen.unlink()
                chosen.symlink_to(home / "before")
            call("GET", "reveal", 503)
            assert call("GET", "receipt/" + first) == "rejected"
            call("POST", "withdraw/" + first)
            assert "No pending request" in call("GET", "reveal")
            if change == "revoke":
                invoke("feature", "files", "on")
            elif change == "deny":
                chosen.chmod(0o600)
        assert child.poll() is None
    finally:
        child.terminate()
        out, err = child.communicate(timeout=5)
        for value in (key, chosen.name, str(home)):
            assert value.encode() not in out + err, "sensitive output"
    print("Authenticated Reveal: single consumption, receipts, revocation and withdrawal passed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--isolated", action="store_true")
    args = parser.parse_args()
    os.umask(0o077)
    with tempfile.TemporaryDirectory() as scratch:
        home = Path(scratch).resolve()
        port = 47651
        executable = ROOT / ".build" / "workstation"
        with socket.socket() as probe:
            probe.bind((LISTEN, 0 if args.isolated else port))
            port = probe.getsockname()[1]
        if args.isolated:
            source = home / "core"
            source.mkdir()
            for module in (ROOT / "core").glob("*.blood"):
                shutil.copyfile(module, source / module.name)
            service = source / "service.blood"
            service.write_text(service.read_text().replace("47651", str(port)))
            executable = home / "fixture"
            subprocess.run(["blood", "build", "-o", executable], cwd=source, check=True)
        exercise(home, executable, port)


if __name__ == "__main__":
    main()
