#!/usr/bin/env python3
"""Isolated stand-in for the Switchblade control socket."""
import json
import os
from pathlib import Path
import socket
import sys

home = Path(__file__).resolve().parent
if any(key in os.environ for key in ("GH_TOKEN","OPENAI_API_KEY","SSH_AUTH_SOCK",
                                     "DOTFILES_AUTH_CANARY","PYTHONPATH")):
    (home / "native-env-leaked").touch()
    sys.exit(77)
if sys.argv[1:] in (["--version"],["--help"]):
    if Path.home()==home or Path.home()!=Path(os.environ["SWITCHBLADE_HOME"]):
        (home / "native-home-leaked").touch()
        sys.exit(78)
elif Path.home()!=home:
    (home / "native-home-leaked").touch()
    sys.exit(78)
if sys.argv[1:] == ["--version"]:
    print("switchblade 1.2.4 (stable)" if (home / "wrong-version").exists() else "switchblade 1.2.3 (stable)")
    sys.exit(0)
if sys.argv[1:] == ["--help"]:
    print("  --dev     disable updater")
    if not (home / "unsupported").exists():
        print("  --root DIR")
    sys.exit(0)
if sys.argv[1:3] != ["--hidden", "--dev"] or sys.argv[3::2] != ["--root"]:
    (home / "unexpected").touch()
    sys.exit(1)
with (home / "args").open("a") as stream:
    print(*sys.argv[1:], sep="\n", file=stream)
where = Path(os.environ["SWITCHBLADE_HOME"]) / "control.sock"
os.umask(0o077)
with socket.socket(socket.AF_UNIX) as listener:
    listener.bind(str(where))
    listener.listen()
    # Negative probes never reach accept(). Leave time for the full set
    # on emulated Linux; the test's EXIT trap terminates this fixture.
    listener.settimeout(180)
    (home / "pid").write_text(str(os.getpid()))
    try:
        while True:
            conn, _ = listener.accept()
            with conn:
                conn.settimeout(3)
                data = json.loads(conn.makefile("rb").readline(1024))
                op = data["op"]
                response = {}
                if op == "status":
                    response = {"running": True, "socket": str(where), "version": "1.2.3",
                                "files": int((home / "nonempty").exists()), "visible": False}
                elif op == "show":
                    (home / "shown").touch()
                elif op == "search" and data["query"] in ("Dotfiles Reveal", "Dotfiles System", "Dotfiles Apps",
                                                          "Dotfiles Review", "Dotfiles To-dos", "Dotfiles Toolbelt"):
                    suffix = "x" if (home / "missing").exists() else ""
                    kind = "command" if (home / "bad-kind").exists() else "extension"
                    label = data["query"].split()[1].lower()
                    target = {"system": "status", "to-dos": "todos", "toolbelt": "toolchain"}.get(label, label)
                    response = [{"kind": kind, "key": "ext:dotfiles/" + target + suffix}]
                elif op == "run" and data["command"] in ("ext:dotfiles/reveal", "ext:dotfiles/status", "ext:dotfiles/apps",
                                                         "ext:dotfiles/review", "ext:dotfiles/todos",
                                                         "ext:dotfiles/toolchain") and data["reveal"]:
                    (home / "invoked").write_text(data["command"])
                    response = {"kind": "extension", "key": data["command"]}
                else:
                    (home / "leaked").touch()
                    sys.exit(1)
                conn.sendall(json.dumps({"ok": True, "data": response}).encode() + b"\n")
    finally:
        where.unlink(missing_ok=True)
