"""Leave filename indexing to Blood. Only reuse the same socket and process."""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import socket
import stat
import struct
import subprocess
import sys
import tempfile
import time

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from workspace_pair import check_host, installed
VIEWS = frozenset("todos apps files reveal screenshots processes workspaces power health maintenance "
                  "startup dictation status review projects upstreams config integrations toolchain".split())
UNVERIFIED = "Unverified Switchblade instance. Quit it yourself, then run workspace switchblade --start."


def require(ok, message=UNVERIFIED):
    if not ok:
        raise ValueError(message)


def identity(path):
    info = path.lstat()
    return [str(path), info.st_dev, info.st_ino]


def control(path, pid, op, **fields):
    # Each request checks its connected peer, including the final dispatch.
    # No process argument lists, environment blocks or window titles are read.
    with socket.socket(socket.AF_UNIX) as conn:
        conn.settimeout(5)
        conn.connect(str(path))
        if sys.platform == "darwin":
            peer = conn.getsockopt(0, 2)  # SOL_LOCAL, LOCAL_PEERPID
        else:
            creds = conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12)
            peer, uid, _ = struct.unpack("iII", creds)
            require(uid == os.geteuid())
        require(peer == pid)
        conn.sendall(json.dumps({"op": op, **fields}).encode() + b"\n")
        with conn.makefile("rb") as stream:
            data = stream.readline(256 * 1024)
        require(data.endswith(b"\n"))
        reply = json.loads(data)
        require(isinstance(reply, dict) and reply.get("ok") is True, "Launcher command unavailable.")
        return reply.get("data")


def receipt(path):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except FileNotFoundError:
        return None
    with os.fdopen(fd, "rb") as f:
        s = os.fstat(fd)
        require(stat.S_ISREG(s.st_mode) and s.st_uid == os.geteuid() and
                s.st_nlink == 1 and not s.st_mode & 0o077 and s.st_size < 100)
        text = f.read(100)
        require(re.fullmatch(rb"[1-9][0-9]{0,9} [0-9a-f]{64}\n", text))
        return text


def proof(host, index, generation, path, pid):
    s = path.lstat()
    require(stat.S_ISSOCK(s.st_mode) and s.st_uid == os.geteuid() and not s.st_mode & 0o022)
    stamp = ["scoped-v2", pid, identity(host), host.stat().st_ctime_ns, identity(path), s.st_ctime_ns,
             identity(index), generation]
    digest = hashlib.sha256(json.dumps(stamp).encode()).hexdigest()
    return f"{pid} {digest}\n".encode()


def empty_index(folder):
    # --root is mandatory: an absent or empty flag means the whole home.
    # The upstream watcher and Blood have different ignore rules. Keep the
    # SDK's separate filename index empty on both the initial scan and deltas.
    isolated = folder / ".dotfiles-empty"
    isolated.mkdir(mode=0o500, exist_ok=True)
    s = isolated.lstat()
    require(stat.S_ISDIR(s.st_mode) and s.st_uid == os.geteuid() and
            stat.S_IMODE(s.st_mode) == 0o500 and not os.listdir(isolated),
            "Unsafe or nonempty launcher index directory. Retained all files.")
    return isolated


def matches(status, path, version):
    require(status["running"] is True and status["socket"] == str(path)
            and status["version"] == version and status["files"] == 0, UNVERIFIED)


def managed(host, index, path, pair, custom):
    version, generation = pair
    marker = path.parent / ".dotfiles-launch"
    previous = receipt(marker)
    if path.is_symlink():
        raise ValueError(UNVERIFIED)
    if path.exists():
        require(previous)
        pid = int(previous.split()[0])
        require(previous == proof(host, index, generation, path, pid))
        try:
            status = control(path, pid, "status")
            matches(status, path, version)
            return pid
        except ConnectionRefusedError:
            pass  # Let the SDK reclaim its own stale socket.
    if custom:
        require(not os.path.lexists(path.parent / "dev-session.tsv"),
                "Switchblade would restore an existing development session. Use a fresh test store.")
    check_host(host, version)
    help_text = subprocess.run([host, "--help"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT, check=True, timeout=5).stdout
    for option in (b"--dev", b"--root"):
        require(re.search(rb"(?m)^[ \t]*" + option + rb"\s", help_text), "Unsupported Switchblade host.")
    # In 0.1.10 the normal updater relaunch drops --root. --dev inhibits
    # it for this process without writing a user preference. Detach from
    # cancellable FileManager1 requests and close inherited descriptors.
    args = [host, "--hidden", "--dev", "--root", index]
    env = {key: val for key, val in os.environ.items() if key in {
        "HOME", "USER", "LOGNAME", "SHELL", "PATH", "LANG", "TMPDIR", "DISPLAY", "WAYLAND_DISPLAY",
        "XAUTHORITY", "DBUS_SESSION_BUS_ADDRESS", "SWITCHBLADE_HOME", "HYPRLAND_INSTANCE_SIGNATURE",
        "SSH_AUTH_SOCK", "WGPU_BACKEND", "VK_DRIVER_FILES", "XDG_CURRENT_DESKTOP", "XDG_RUNTIME_DIR",
        "XDG_DATA_DIRS", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME", "XDG_SESSION_TYPE"
    } or key.startswith("LC_")}
    child = subprocess.Popen(args, cwd=Path.home(), env=env, start_new_session=True,
                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        deadline = time.monotonic() + 8
        while child.poll() is None and time.monotonic() < deadline:
            try:
                status = control(path, child.pid, "status")
            except (FileNotFoundError, ConnectionRefusedError):
                time.sleep(0.05)
                continue
            matches(status, path, version)
            require(status["visible"] is False, "Switchblade did not start hidden.")
            stamp = proof(host, index, generation, path, child.pid)
            require(receipt(marker) == previous)
            with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
                f.write(stamp)
                f.flush()
                os.fsync(f.fileno())
            try:
                os.replace(f.name, marker)
            finally:
                Path(f.name).unlink(missing_ok=True)
            return child.pid
        raise ValueError("Switchblade startup failed.")
    except BaseException:
        if child.poll() is None:
            child.terminate()
        raise


def main(host, mode, view=""):
    require((mode in ("--start", "--show") and not view) or (mode == "--open" and view in VIEWS),
            "Invalid launcher request.")
    require(not os.environ.get("SWITCHBLADE_CONTROL_SOCK"), "Custom control sockets are unsupported.")
    raw_home = os.environ.get("HOME", "")
    custom = os.environ.get("SWITCHBLADE_HOME") or ""
    for raw in (raw_home, custom or raw_home):
        p = Path(raw)
        require(p.is_absolute() and p != Path("/") and raw == str(p.resolve())
                and raw == raw.strip() and raw.isprintable() and "\\" not in raw,
                "Invalid launcher directory.")
    default = Path.home() / ".local/share/switchblade"
    folder = Path(custom) if custom else default
    require(not custom or (Path.home() in folder.parents and folder != default),
            "Use a dedicated Switchblade store below HOME.")
    config = folder / "config" if custom else Path.home() / ".config/switchblade"
    require(folder.resolve() == folder, "Redirected launcher directory.")
    path = folder / "control.sock"
    require(len(os.fsencode(path)) < (104 if sys.platform == "darwin" else 108), "Launcher path too long.")
    pair = installed(config)
    folder.mkdir(parents=True, mode=0o700, exist_ok=True)
    lock = os.open(folder, os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        info = os.fstat(lock)
        require(info.st_uid == os.geteuid() and not info.st_mode & 0o022)
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        index = empty_index(folder)
        pid = managed(Path(host).resolve(strict=True), index, path, pair, custom)
        require(installed(config) == pair)
    finally:
        os.close(lock)
    if mode == "--show":
        control(path, pid, "show")
    elif mode == "--open":
        # Run may fall back to a web search. Require the exact extension
        # command to be present. Never pass file paths or free-form queries.
        target = "ext:dotfiles/" + view
        label = {"status": "System", "todos": "To-dos", "toolchain": "Toolbelt"}.get(view, view.capitalize())
        rows = control(path, pid, "search", query="Dotfiles " + label, limit=50)
        require(any(r.get("kind") == "extension" and r.get("key") == target for r in rows), "Dotfiles command unavailable. Check extension.")
        result = control(path, pid, "run", command=target, reveal=True)
        require(result.get("kind") == "extension" and result.get("key") == target,
                "Check the Switchblade extension and its permissions.")


if __name__ == "__main__":
    os.umask(0o077)
    try:
        main(*sys.argv[1:])
    except RuntimeError as error:
        sys.exit(str(error))
    except ValueError as error:
        sys.exit(str(error) if type(error) is ValueError else "Invalid launcher response.")
    except (OSError, subprocess.SubprocessError, TypeError, KeyError, AttributeError, OverflowError):
        sys.exit("Unable to verify Switchblade. Check its installation, control socket and permissions.")
