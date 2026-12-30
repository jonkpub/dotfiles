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
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
LISTEN = "127.0.0.1"


def exercise(home, executable, port):
    env = dict(os.environ, HOME=str(home))
    key = secrets.token_hex(32)
    credential = home / "key"
    credential.write_text(key)
    credential.chmod(0o600)
    chosen = home / "Projects" / "Café '1'.txt"
    chosen.parent.mkdir()
    chosen.write_text("never preview me")
    command = [executable, "serve", ROOT, "--key-stdin"]
    key_helper = [sys.executable, "-I", ROOT / "lib/workspace-private-key.py", "--read", credential]

    def denied_file():
        p = subprocess.run(key_helper, env=env, capture_output=True, timeout=3)
        assert p.returncode and not p.stdout and key.encode() not in p.stderr

    def denied_input(value):
        p = subprocess.run(command, input=value, env=env, capture_output=True, timeout=3)
        assert p.returncode and key.encode() not in p.stdout + p.stderr

    credential.chmod(0o644)
    denied_file()
    credential.chmod(0o600)
    alias = home / "extra-link"
    os.link(credential, alias)
    denied_file()
    alias.unlink()
    credential.rename(alias)
    credential.symlink_to(alias)
    denied_file()
    credential.unlink()
    alias.rename(credential)
    credential.write_text("z" * 64)
    denied_file()
    denied_input(b"z" * 64)
    denied_input(b"a" * 65)
    denied_input(b"a" * 63)
    credential.write_text(key)
    old = subprocess.run([executable, "serve", ROOT, credential], env=env,
                         capture_output=True, timeout=3)
    assert old.returncode and key.encode() not in old.stdout + old.stderr
    validated = subprocess.check_output(key_helper, env=env, timeout=3)
    assert validated==key.encode()
    child = subprocess.Popen(command, env=env, stdin=subprocess.PIPE,
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    child.stdin.write(validated)
    child.stdin.close()
    child.stdin = None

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
        assert len(tiles) == 20 and all(len(row) == 6 for row in tiles)
        assert {row[0] for row in tiles if row[5] != "go"} == {"sync"}
        badges = {row[0]: row[3] for row in tiles}
        assert len(badges) == 20
        assert list(badges)[:4] == ["health", "toolchain", "attention", "sync"]
        assert badges["health"] == "3/3 enabled"
        assert badges["current"] == "0 sources" and badges["attention"] != "0 sources"
        assert "No verified sources" in call("GET", "current")
        assert "Never synced" in call("GET", "attention")
        assert badges["files"] == "1 file" and badges["power"] == "No hold"

        def lookup(term, scope="find"):
            return call("GET", f"{scope}-" + term.encode().hex())

        def selection(term, scope, kind):
            data = lookup(term, scope)
            assert "never preview me" not in data and "sample excerpt" not in data
            row = data.splitlines()[1].split("\t")
            assert len(row) == 6 and row[0].startswith("browse-0-") and row[5] == "go"
            meta = row[4].split("|")
            assert len(meta) == 5 and meta[0] == "preview" and meta[4] == kind
            assert len(meta[1]) == 64 and meta[2].isdigit() and "T" in meta[3]
            return meta[1] + "-" + row[0][9:]

        # Filenames can be searched from Root, but neither typed prefixes
        # nor a GET grants access to the contents of a filename-only file.
        key_one = selection("Café", "names", "ask")
        assert key_one == selection("Café", "find", "ask")
        assert "not-indexed.txt" not in lookup("walk:not-indexed", "names")
        assert "No current matches" in lookup("app:Calendar", "names")
        peek, inspect = "peek-" + key_one, "preview/" + key_one
        for method, route in [("GET", peek), ("POST", inspect)]:
            call(method, route, 403, secret="invalid")
            call("GET" if method == "POST" else "POST", route, 403)
            call(method, route + "-00", 403)
        assert call("GET", peek) == "Unavailable"
        assert call("POST", inspect) == "Preview\tnever preview me"
        call("POST", "preview/" + "0" * 64 + "-" + key_one.split("-")[1], 503)
        assert call("GET", peek) == "Unavailable"
        chosen.chmod(0)
        call("POST", inspect, 503)
        chosen.chmod(0o600)
        invoke("search-index", ROOT, "refresh", "Projects")
        key_one = selection("Café", "find", "ask")
        for name, route in (("search", "card-files"), ("files", "card-files"), ("power", "card-power")):
            invoke("feature", name, "off")
            assert call("GET", route) == f"Paused\t{name.title()}"
            assert "\t1 paused\t" in call("GET", "status")
            if name in ("search", "files"):
                assert lookup("Café").startswith("Disabled")
                assert lookup("Café", "names").startswith("Disabled")
                call("POST", "preview/" + key_one, 503)
                call("GET", "peek-" + key_one, 503)
            if name == "search":
                assert call("GET", "apps").startswith("Disabled")
            invoke("feature", name, "on")
        fixture = chosen.with_name("sample.md")
        fixture.write_text("sample excerpt\n" + "ø" * 400)
        blocked = chosen.with_name("blocked.txt")
        blocked.write_text("a" * 500 + "\npassword: fixture")
        long_name = "weekly-" + "a" * 168 + ".txt"
        chosen.with_name(long_name).write_text("weekly summary")
        reports = [chosen.with_name(f"report-{i:02}.txt") for i in range(18)]
        for report in reports:
            report.write_text("Draft report")
        invoke("search-index", ROOT, "remove", "Projects")
        invoke("search-index", ROOT, "add-text", "Projects")
        reports[0].write_text("Changed since indexing")
        reports[1].chmod(0)
        try:
            def visible_reports(source):
                return [line.split("\t")[1] for line in lookup("report-", source).splitlines()[1:]]

            assert visible_reports("names") == [report.name for report in reports[2:7]]
            assert visible_reports("find") == [report.name for report in reports[2:]]
            for report in reports[2:10]:
                report.write_text("Changed before second query")
            assert visible_reports("names") == [report.name for report in reports[10:15]]
            assert visible_reports("find") == [report.name for report in reports[10:]]
        finally:
            reports[1].chmod(0o600)
        for source in ("names", "find"):
            long_key = selection(long_name, source, "indexed")
            assert call("GET", "peek-" + long_key) == "Preview\tweekly summary"
        indexed = selection("sample", "find", "indexed")
        excerpt = call("GET", "peek-" + indexed)
        assert excerpt.startswith("Preview\tsample excerpt ") and len(excerpt.encode()) <= 428
        sensitive = selection("blocked", "find", "indexed")
        assert call("GET", "peek-" + sensitive) == "Unavailable"
        assert call("POST", "preview/" + sensitive) == "Unavailable"
        invoke("search-index", ROOT, "remove", "Projects")
        invoke("search-index", ROOT, "add", "Projects")
        assert call("GET", "peek-" + indexed) == "Unavailable"
        assert "sample.md" not in lookup("text:excerpt")
        fixture.write_text("replaced")
        call("POST", "preview/" + indexed, 503)
        assert "sample.md" not in lookup("sample")
        assert "sample.md" not in lookup("sample", "names")
        key_two = selection("Café", "names", "ask")
        invoke("search-index", ROOT, "remove", "Projects")
        call("POST", "preview/" + key_two, 503)
        call("GET", "peek-" + key_two, 503)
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
