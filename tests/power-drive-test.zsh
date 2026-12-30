#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
[[ $OSTYPE == darwin* ]] || exit 0
cd "${0:A:h:h}"
tmp=$(mktemp -d "$PWD/drive-test.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
export TMPDIR=$tmp
cc -Wall -Wextra -Werror native/workspace-drive.c -framework DiskArbitration \
  -framework IOKit -framework CoreFoundation -o "$tmp/compile-only"
cc -Wall -Wextra -Werror -DDRIVE_TEST native/workspace-drive.c -o "$tmp/test"
cd "$tmp"
python3 -I - <<'PY'
import os, signal, subprocess, tempfile
from pathlib import Path
target = "/Volumes/Synthetic/DriveAlive.public"
secret = "synthetic-content"
def create(f):
    f.write_bytes(secret.encode().ljust(4096, b'x'))
    f.chmod(0o444)
def case(mode, selected=target, seconds="120"):
    with tempfile.TemporaryDirectory(dir=".") as tmp:
        home = Path(tmp).resolve()
        folder = home / "fixture"
        folder.mkdir()
        flag = home / ".local/share/workstation/features/power.off"
        flag.parent.mkdir(parents=True)
        f = folder / "DriveAlive.public"
        create(f)
        env = {"HOME":str(home),mode:"1"}
        if mode == "off": flag.touch()
        if mode == "hardlink": os.link(f, folder / "other")
        if mode == "alias":
            f.chmod(0o644)
            subprocess.run(["/usr/bin/xattr","-wx","com.apple.FinderInfo","00"*8+"80"+"00"*23,str(f)],check=True)
            f.chmod(0o444)
        if mode == "hidden": os.chflags(f, 0x8000)
        if mode == "private": f.chmod(0o600)
        if mode == "sparse":
            f.unlink()
            with f.open("wb") as handle: handle.truncate(4096)
            f.chmod(0o444)
        if mode == "symlink":
            f.rename(folder / "other")
            f.symlink_to("other")
        if mode == "fifo":
            f.unlink()
            os.mkfifo(f)
        if mode == "directory-link":
            folder.rename(home / "other")
            folder.symlink_to("other")
        with subprocess.Popen([str(Path("test").absolute()),seconds],cwd=home,env=env,
                              text=True,stdin=-1,stdout=-1,stderr=subprocess.STDOUT) as p:
            if mode in ("off","invalid"):
                out = p.communicate(timeout=3)[0]
            else:
                out = p.stdout.readline()
                assert out.startswith("Select"), (mode,out)
                p.stdin.write(selected+"\n")
                p.stdin.flush()
                if mode in ("ok","deny","replace","unplug","revoked","disable","interrupt","mid","root"):
                    out += p.stdout.readline()
                    line = p.stdout.readline()
                    assert "typing: " in line, (mode,out,line)
                    token = line.split()[-1]
                    out += line + p.stdout.readline()
                    if mode == "replace":
                        f.unlink()
                        create(f)
                    if mode == "deny": token = "wrong"
                    p.stdin.write(token+"\n")
                    p.stdin.flush()
                    if mode not in ("deny","replace"):
                        assert p.stdout.readline() == "sample\n"
                        if mode == "interrupt": p.send_signal(signal.SIGINT)
                        if mode == "revoked": f.chmod(0)
                        if mode == "unplug": (home / "unplug").touch()
                        if mode == "disable": flag.touch()
                        if mode == "mid":
                            f.unlink()
                            create(f)
                        if mode == "root":
                            folder.rename(home / "other")
                            folder.mkdir()
                            create(f)
                    out += p.communicate("ssmm" if mode == "ok" else "sm", timeout=3)[0]
                else:
                    out += p.communicate(timeout=3)[0]
                    assert "typing:" not in out, (mode,out)
            assert secret not in out and "Synthetic" not in out
            assert out.count("sample\n") == int(mode == "ok"), (mode,out)
            assert p.returncode == (0 if mode == "ok" else -signal.SIGINT if mode == "interrupt" else 2 if mode == "invalid" else 1), (mode,p.returncode,out)
for kind in "ok deny replace mid root unplug revoked disable interrupt off hardlink alias hidden private sparse symlink fifo directory-link INTERNAL NETWORK WRITABLE PROVIDER SYSTEM".split():
    case(kind)
for path in ("/tmp/file",target+"/more",target.replace("Synthetic",".hidden"),target.replace("Synthetic","A/B"),target.replace("public","personal")):
    case("badpath",path)
for n in ("0","-1","1","59","3601","60000","60s"): case("invalid",seconds=n)
print("Drive Alive synthetic checks passed")
PY
