"""Stage-one storage contract tests. No real home or installation is touched."""
import copy
import json
import os
import stat
from contextlib import redirect_stderr
from io import StringIO
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "lib"))
import workspace_storage as storage


class StorageTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name).resolve()
        self.home = self.base / "home"
        self.home.mkdir(mode=0o700)
        self.layout = storage.resolve(ROOT, self.home, "Linux") if sys.platform.startswith("linux") else None

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux metadata scan only")
    def test_layout_is_read_only_and_explicit(self):
        layout = self.layout
        self.assertEqual(layout.install, self.home / ".local/opt/workstation")
        self.assertEqual(layout.toolchains, layout.install / "toolchains")
        self.assertEqual(layout.active, layout.install / "active.json")
        self.assertEqual(layout.cache, self.home / ".cache/workstation")
        self.assertEqual(layout.scratch, layout.cache / "scratch")
        self.assertEqual(layout.legacy_service_data, self.home / ".local/share/workstation")
        self.assertEqual(layout.legacy_sync_data, self.home / ".local/share/dev-stack")
        self.assertEqual(list(self.home.iterdir()), [])
        with self.assertRaisesRegex(ValueError, "non-Linux filesystem scan held"):
            storage.resolve(ROOT, self.home, "Darwin", "/ignored")
        custom = storage.resolve(ROOT, self.home, "Linux", str(self.home / "user-cache"))
        self.assertEqual(custom.cache, self.home / "user-cache/workstation")
        self.assertEqual(list(self.home.iterdir()), [])

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux metadata scan only")
    def test_redirected_home_cache_or_overlapping_roots_fail_closed(self):
        outside = self.base / "outside"
        outside.mkdir()
        alias = self.home / "redirect"
        alias.symlink_to(outside, target_is_directory=True)
        for cache in (str(outside), str(alias), str(self.layout.legacy_service_data),
                      str(ROOT), "relative"):
            with self.subTest(cache=cache), self.assertRaises(ValueError):
                storage.resolve(ROOT, self.home, "Linux", cache)
        with self.assertRaises(ValueError):
            storage.resolve(ROOT, alias, "Linux")
        with self.assertRaises(ValueError):
            storage.resolve(ROOT, self.home, "Windows")
        self.assertEqual(list(outside.iterdir()), [])

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux metadata scan only")
    def test_inventory_no_follow_no_duplicate_and_no_write(self):
        root = self.layout.cache
        root.mkdir(parents=True, mode=0o700)
        file = root / "input"
        file.write_bytes(b"x" * 4096)
        os.link(file, root / "hardlink")
        target = self.base / "private"
        target.mkdir()
        (target / "unread-data").write_bytes(b"private fixture")
        (root / "redirect").symlink_to(target, target_is_directory=True)
        os.mkfifo(root / "fifo", mode=0o600)
        report = storage.inventory(root)
        self.assertFalse(report["complete"])
        self.assertEqual(report["linked"], 2)
        self.assertEqual(report["symlinks"], 1)
        self.assertEqual(report["entries"], 4)
        # Root inode + one regular inode; never count the redirected target.
        self.assertEqual(report["allocated"], (root.stat().st_blocks + file.stat().st_blocks) * 512)
        self.assertTrue((target / "unread-data").is_file())
        self.assertEqual(len(list(root.iterdir())), 4)

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux metadata scan only")
    def test_inventory_budget_and_scratch_separation(self):
        cache = self.layout.cache
        scratch = self.layout.scratch
        scratch.mkdir(parents=True, mode=0o700)
        (scratch / "stage").write_bytes(b"s" * 8192)
        (cache / "download").write_bytes(b"d" * 4096)
        with patch.dict(storage.CAPS, {"desktop": {"cache": 1, "installed": 1, "scratch": 1}}):
            report = storage.describe(self.layout, "desktop")
        self.assertTrue(report["managed"]["cache"]["complete"])
        self.assertTrue(report["managed"]["scratch"]["complete"])
        self.assertEqual(report["managed"]["cache"]["entries"], 1)
        self.assertEqual(report["managed"]["scratch"]["entries"], 1)
        self.assertGreater(report["over_budget"]["cache"], 0)
        self.assertEqual(report["plan"]["candidates"], [])
        self.assertTrue((cache / "download").is_file())
        self.assertTrue((scratch / "stage").is_file())

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux metadata scan only")
    def test_unsafe_or_limited_inventory_never_claims_capacity(self):
        root = self.layout.cache
        root.mkdir(parents=True, mode=0o700)
        (root / "one").write_bytes(b"one")
        (root / "two").write_bytes(b"two")
        limited = storage.inventory(root, max_entries=1)
        self.assertFalse(limited["complete"])
        self.assertEqual(limited["entries"], 1)
        chmod = root / "shared"
        chmod.mkdir(mode=0o700)
        chmod.chmod(0o777)
        self.addCleanup(chmod.chmod, 0o700)
        report = storage.describe(self.layout, "desktop")
        self.assertFalse(report["managed"]["cache"]["complete"])
        self.assertIsNone(report["over_budget"]["cache"])
        self.assertEqual(report["plan"]["candidates"], [])

    def receipt(self):
        obj = {
            "schema": 1, "generation": "0" * 64,
            "source": {"commit": "1" * 40, "tree": "2" * 40},
            "platform": {"os": "linux", "arch": "x86_64", "abi": "glibc"},
            "inputs": {".agent": "3" * 64, "thorn.lock": "4" * 64},
            "toolchains": [{"name": "blood", "version": "0.0.26",
                            "kind": "managed-archive", "sha256": "5" * 64}],
            "outputs": [{"path": "bin/workstation", "sha256": "6" * 64,
                         "size": 100, "mode": 0o755}],
        }
        obj["generation"] = storage.manifest_id(obj)
        return obj

    def test_receipt_is_deterministic_and_strict(self):
        receipt = self.receipt()
        self.assertEqual(storage.validate_receipt(receipt), receipt)
        reordered = dict(reversed(list(receipt.items())))
        self.assertEqual(storage.manifest_id(reordered), receipt["generation"])
        for alteration in (
            lambda r: r.update(secret="example"),
            lambda r: r["source"].update(commit="not-a-sha"),
            lambda r: r["platform"].update(abi="musl"),
            lambda r: r["inputs"].update({"../outside": "a"*64}),
            lambda r: r["inputs"].update({".AGENT": "a"*64}),
            lambda r: r["inputs"].update({".agent/child": "a"*64}),
            lambda r: r["toolchains"].append(copy.deepcopy(r["toolchains"][0])),
            lambda r: r["outputs"].append(copy.deepcopy(r["outputs"][0])),
            lambda r: r["outputs"].append({**r["outputs"][0], "path": "BIN/Workstation"}),
            lambda r: r["outputs"].append({**r["outputs"][0], "path": "bin"}),
            lambda r: r["outputs"].append({**r["outputs"][0], "path": "bin/workstation/child"}),
            lambda r: r["outputs"][0].update(path="/etc/passwd"),
            lambda r: r["outputs"][0].update(path="bin/../workstation"),
            lambda r: r["outputs"][0].update(path="service/key"),
            lambda r: r["inputs"].update({".env": "a"*64}),
            lambda r: r["outputs"][0].update(mode=0o777),
            lambda r: r["outputs"][0].update(size=-1),
            lambda r: r.update(schema=True),
        ):
            obj = self.receipt()
            alteration(obj)
            obj["generation"] = storage.manifest_id(obj)
            with self.subTest(alteration=alteration), self.assertRaises(ValueError):
                storage.validate_receipt(obj)
        receipt["outputs"][0]["size"] += 1
        with self.assertRaisesRegex(ValueError, "generation digest mismatch"):
            storage.validate_receipt(receipt)
        schema = json.loads((ROOT / "config/workstation/storage-receipt.schema.json").read_text())
        self.assertEqual(set(schema["required"]), set(self.receipt()))
        self.assertFalse(schema["additionalProperties"])

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux metadata scan only")
    def test_real_entrypoints_are_read_only(self):
        if not shutil.which("zsh"):
            self.skipTest("zsh not present on profile")
        env = {**os.environ, "HOME": str(self.home)}
        env.pop("XDG_CACHE_HOME", None)
        command = [str(ROOT / "bin/workspace")]
        for args in (["storage", "plan", "--json"],
                     ["storage", "status", "--profile", "agent", "--json"],
                     ["cache", "gc", "--plan", "--json"]):
            r = subprocess.run(command + args, env=env, capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stderr)
            report = json.loads(r.stdout)
            self.assertEqual(report["phase"], "diagnostics-only")
            self.assertEqual(report["plan"]["candidates"], [])
        for args in (["cache", "gc", "--apply"], ["cache", "gc"],
                     ["storage", "plan", "--apply"]):
            bad = subprocess.run(command + args, env=env, capture_output=True, text=True)
            self.assertNotEqual(bad.returncode, 0)
        self.assertEqual(list(self.home.iterdir()), [])
        # A private service key and an unrelated language store are not
        # inventoried or printed, even when present. Never read their contents.
        private_data = self.layout.legacy_service_data
        private_data.mkdir(parents=True)
        (private_data / "key").write_text("synthetic-dont-read")
        cargo = self.home / ".cargo"
        cargo.mkdir()
        (cargo / "user-data").write_text("synthetic-user-owned")
        report = subprocess.run(command + ["storage", "plan", "--json"], env=env,
                                capture_output=True, text=True)
        self.assertEqual(report.returncode, 0, report.stderr)
        self.assertNotIn("synthetic-dont-read", report.stdout)
        self.assertNotIn("synthetic-user-owned", report.stdout)
        self.assertNotIn("user-data", report.stdout)
        self.assertEqual((private_data / "key").read_text(), "synthetic-dont-read")
        self.assertEqual((cargo / "user-data").read_text(), "synthetic-user-owned")

    def test_actual_workspace_shebang_skips_user_zshenv(self):
        zsh = Path("/bin/zsh")
        if not zsh.is_file():
            self.skipTest("workspace shebang interpreter unavailable")
        dotdir = self.base / "zdotdir"
        dotdir.mkdir()
        (dotdir / ".zshenv").write_text('print -r -- loaded > "$ZDOTDIR/marker"\n')
        marker = dotdir / "marker"
        env = {**os.environ, "HOME": str(self.home), "ZDOTDIR": str(dotdir)}
        env.pop("XDG_CACHE_HOME", None)
        # Negative control: the fixture really is loaded without -f.
        control = subprocess.run([str(zsh), "-c", ":"], env=env,
                                 capture_output=True, text=True)
        self.assertEqual(control.returncode, 0, control.stderr)
        self.assertTrue(marker.is_file(), "fixture .zshenv not loaded by unguarded zsh")
        marker.unlink()
        run = subprocess.run([str(ROOT / "bin/workspace"), "storage", "plan", "--json"],
                             env=env, capture_output=True, text=True)
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertEqual(json.loads(run.stdout)["phase"], "diagnostics-only")
        self.assertFalse(marker.exists())
        self.assertEqual(list(self.home.iterdir()), [])

    def test_fake_darwin_shell_lexical_no_external_tools_or_probe(self):
        zsh = shutil.which("zsh")
        if not zsh:
            self.skipTest("zsh not present on profile")
        trap = self.base / "traps"
        trap.mkdir()
        marker = self.base / "called-external"
        for name in ("python3", "git", "stat", "du", "bdu", "find", "realpath", "readlink", "uname"):
            f = trap / name
            f.write_text("#!/bin/sh\nprintf called > " + str(marker) + "\nexit 99\n")
            f.chmod(0o700)
        absent = self.base / "nonexistent home"
        env = {**os.environ, "HOME": str(absent), "PATH": str(trap)}
        for args in (["storage", "plan", "--json"], ["storage", "status", "--json"],
                     ["cache", "gc", "--plan", "--json"]):
            command = [zsh, "-fc", 'OSTYPE=darwin; source "$1" "${@:2}"',
                       "fixture", str(ROOT / "bin/workspace"), *args]
            r = subprocess.run(command, env=env, text=True, capture_output=True)
            self.assertEqual(r.returncode, 0, r.stderr)
            report = json.loads(r.stdout)
            self.assertIsNone(report["paths"]["source"])
            self.assertEqual(report["paths"]["cache"], str(absent / "Library/Caches/org.jonkpub.workstation"))
            self.assertTrue(all(x is None for x in report["over_budget"].values()))
            self.assertTrue(all(not x["complete"] and x["allocated"] is None
                                for x in report["managed"].values()))
            self.assertEqual(report["plan"]["candidates"], [])
        self.assertFalse(marker.exists())
        self.assertFalse(absent.exists())

    def test_direct_darwin_python_refuses_before_path_or_scan(self):
        with patch.object(storage.platform, "system", return_value="Darwin"), \
             patch.object(storage.Path, "home", side_effect=AssertionError("home lookup")), \
             patch.object(storage.Path, "resolve", side_effect=AssertionError("resolve")), \
             patch.object(storage, "inventory", side_effect=AssertionError("inventory")), \
             patch.object(storage, "tracked_size", side_effect=AssertionError("git")), \
             patch.object(sys, "argv", ["storage", "storage", "plan"]), redirect_stderr(StringIO()):
            self.assertEqual(storage.main(), 1)

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux metadata scan only")
    def test_new_command_creates_no_python_cache_or_other_files(self):
        if not shutil.which("zsh"):
            self.skipTest("zsh not present on profile")
        checkout = self.base / "checkout"
        (checkout / "bin").mkdir(parents=True)
        (checkout / "lib").mkdir()
        shutil.copy2(ROOT / "bin/workspace", checkout / "bin/workspace")
        for name in ("workspace_storage.py", "private_files.py"):
            shutil.copy2(ROOT / "lib" / name, checkout / "lib" / name)
        before = sorted(str(p.relative_to(checkout)) for p in checkout.rglob("*"))
        env = {**os.environ, "HOME": str(self.home),
               "PYTHONPYCACHEPREFIX": str(self.base / "unexpected")}
        env.pop("XDG_CACHE_HOME", None)
        run = subprocess.run([str(checkout / "bin/workspace"), "storage", "plan", "--json"],
                             env=env, capture_output=True, text=True)
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertIn("error", json.loads(run.stdout)["source"]["tracked"])
        self.assertEqual(before, sorted(str(p.relative_to(checkout)) for p in checkout.rglob("*")))
        self.assertEqual(list(self.home.iterdir()), [])
        self.assertFalse((self.base / "unexpected").exists())

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux metadata scan only")
    def test_mount_and_global_budget_holds(self):
        root = self.home / "owned"
        root.mkdir()
        child = root / "child"
        child.mkdir()
        (child / "fixture").write_text("data")
        synthetic_mounts = [(self.home, 1, "ext4"), (child, 2, "ext4")]
        with self.assertRaisesRegex(ValueError, "nested mount"):
            storage.admitted_mount(child, self.home, synthetic_mounts)
        with self.assertRaisesRegex(ValueError, "provider mount"):
            storage.admitted_mount(root, root, [(root, 3, "fuse.sshfs")])
        held = storage.inventory(child, anchor=self.home, mounts=synthetic_mounts)
        self.assertFalse(held["complete"])
        self.assertIsNone(held["allocated"])
        # A nested same-device bind/provider mount known to mountinfo is
        # skipped before stat, not merely rejected after descriptor opening.
        fd = os.open(root, os.O_RDONLY | os.O_DIRECTORY)
        try:
            actual_mount = storage.mount_id(fd)
        finally:
            os.close(fd)
        real_stat = os.stat
        def no_child_probe(path, *args, **kwargs):
            if path == "child" and kwargs.get("dir_fd") is not None:
                raise AssertionError("nested mount metadata probed")
            return real_stat(path, *args, **kwargs)
        with patch.object(storage.os, "stat", side_effect=no_child_probe):
            preheld = storage.inventory(root, anchor=self.home,
                        mounts=[(self.home, actual_mount, "ext4"),
                                (child, actual_mount + 1, "ext4")])
        self.assertFalse(preheld["complete"])
        self.assertIn("before metadata probe", preheld["reason"])
        exhausted = storage.inventory(root, budget=storage.Budget(seconds=-1))
        self.assertFalse(exhausted["complete"])
        self.assertIsNone(exhausted["allocated"])
        budget = storage.Budget(entries=1)
        with patch.object(storage.os, "listdir", side_effect=AssertionError("eager list")):
            first = storage.inventory(root, budget=budget)
            second = storage.inventory(child, budget=budget)
        self.assertFalse(first["complete"])
        self.assertFalse(second["complete"])
        self.assertIsNone(second["allocated"])

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux metadata scan only")
    def test_catches_file_identity_change_and_same_device_mount(self):
        root = self.home / "owned"
        root.mkdir()
        file = root / "item"
        file.write_text("before")
        actual = storage.mount_id
        def changed(fd):
            if stat.S_ISREG(os.fstat(fd).st_mode):
                file.write_text("after")
            return actual(fd)
        with patch.object(storage, "mount_id", side_effect=changed):
            result = storage.inventory(root)
        self.assertFalse(result["complete"])
        def different_mount(fd):
            value = actual(fd)
            return value + 1 if stat.S_ISREG(os.fstat(fd).st_mode) else value
        with patch.object(storage, "mount_id", side_effect=different_mount):
            result = storage.inventory(root)
        self.assertFalse(result["complete"])
        self.assertIn("nested mount", result["reason"])

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux subprocess scan only")
    def test_bounded_child_pipes_and_deadline_reap(self):
        python = sys.executable
        env = {"PATH": os.defpath, "LANG": "C"}
        actual_popen = subprocess.Popen
        children = []
        def record(*args, **kwargs):
            proc = actual_popen(*args, **kwargs)
            children.append(proc)
            return proc
        # Both pipes are read concurrently; this fits exactly.
        result = storage.bounded_command(
            [python, "-I", "-B", "-c", "import os; os.write(2,b'e'*65536); os.write(1,b'x'*4096)"],
            env=env, timeout=3, stdout_limit=4096)
        self.assertEqual(len(result), 4096)
        with self.assertRaisesRegex(ValueError, r"local subprocess failed \(exit 73\)") as failure:
            storage.bounded_command(
                [python, "-I", "-B", "-c", "import sys; sys.stderr.write('private sentinel'); sys.exit(73)"],
                env=env, timeout=3, stdout_limit=4096)
        self.assertNotIn("private sentinel", str(failure.exception))
        commands = (
            ("import os; os.write(1,b'x'*(5*1024*1024))", 3, "output limit"),
            ("import os; os.write(2,b'x'*(128*1024))", 3, "output limit"),
            ("import os,time; os.write(1,b'x'); time.sleep(30)", 0.2, "deadline"),
            ("import os,time; os.close(1);os.close(2); time.sleep(30)", 0.2, "deadline"),
            ("import subprocess,sys; subprocess.Popen([sys.executable,'-c','import time; time.sleep(30)'])", 0.3, "deadline"),
        )
        with patch.object(storage.subprocess, "Popen", side_effect=record):
            start = time.monotonic()
            for body, timeout, message in commands:
                with self.subTest(message=message), self.assertRaisesRegex(ValueError, message):
                    storage.bounded_command([python, "-I", "-B", "-c", body],
                                            env=env, timeout=timeout, stdout_limit=4 * storage.MIB)
                self.assertIsNotNone(children[-1].returncode, "child not reaped")
                self.assertTrue(children[-1].stdout.closed)
                self.assertTrue(children[-1].stderr.closed)
            self.assertLess(time.monotonic() - start, 7)

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux metadata scan only")
    def test_git_only_exact_local_store_and_no_lazy_fetch(self):
        repo = self.base / "repo"
        repo.mkdir()
        def git(*args):
            return subprocess.check_output(["git", "-C", str(repo), *args],
                                           stderr=subprocess.DEVNULL, text=True).strip()
        git("init", "-q")
        (repo / "source").write_text("fixture")
        git("add", "source")
        git("-c", "user.name=fixture", "-c", "user.email=fixture@example.invalid",
            "commit", "-qm", "fixture")
        nested = repo / "nested"
        nested.mkdir()
        with patch.object(storage, "bounded_command", side_effect=AssertionError("Git must not run")):
            self.assertIn("error", storage.tracked_size(nested))
        linked = self.base / "linked"
        linked.mkdir()
        (linked / ".git").write_text("gitdir: " + str(repo / ".git"))
        with patch.object(storage, "bounded_command", side_effect=AssertionError("Git must not run")):
            self.assertIn("error", storage.tracked_size(linked))
        original_run = storage.bounded_command
        def verify_env(*args, **kwargs):
            e = kwargs["env"]
            for key, value in {"GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": "",
                               "GIT_TERMINAL_PROMPT": "0", "GIT_NO_REPLACE_OBJECTS": "1",
                               "GIT_PROTOCOL_FROM_USER": "0"}.items():
                self.assertEqual(e[key], value)
            self.assertIn("--git-dir=" + str(repo / ".git"), args[0])
            return original_run(*args, **kwargs)
        with patch.object(storage, "bounded_command", side_effect=verify_env):
            self.assertEqual(storage.tracked_size(repo)["files"], 1)
        include = self.base / "untrusted-config"
        git("config", "--local", "include.path", str(include))
        def config_only(*args, **kwargs):
            self.assertIn("config", args[0])
            self.assertIn("--no-includes", args[0])
            self.assertIn("--name-only", args[0])
            return verify_env(*args, **kwargs)
        with patch.object(storage, "bounded_command", side_effect=config_only):
            self.assertIn("error", storage.tracked_size(repo))
        git("config", "--local", "--unset", "include.path")
        common = repo / ".git/commondir"
        common.write_text(str(self.base / "untrusted-common"))
        with patch.object(storage, "bounded_command", side_effect=AssertionError("Git must not run")):
            self.assertIn("error", storage.tracked_size(repo))
        common.unlink()
        # Actual missing-blob partial-clone fixture, with a deliberately
        # unusable remote. Detection must hold before Git can do a lazy fetch.
        blob = git("rev-parse", "HEAD:source")
        (repo / ".git/objects" / blob[:2] / blob[2:]).unlink()
        git("config", "remote.origin.promisor", "true")
        git("config", "remote.origin.url", "https://invalid.example/no-network")
        with patch.object(storage, "bounded_command", side_effect=config_only):
            self.assertIn("error", storage.tracked_size(repo))
        git("config", "--unset", "remote.origin.promisor")
        with patch.object(storage, "bounded_command", side_effect=verify_env):
            self.assertIn("error", storage.tracked_size(repo))
        promisor = repo / ".git/objects/pack/fixture.promisor"
        promisor.write_text("")
        with patch.object(storage, "bounded_command", side_effect=AssertionError("Git must not run")):
            self.assertIn("error", storage.tracked_size(repo))
        promisor.unlink()
        alternate = repo / ".git/objects/info/alternates"
        alternate.write_text(str(self.base / "untrusted"))
        with patch.object(storage, "bounded_command", side_effect=AssertionError("Git must not run")):
            self.assertIn("error", storage.tracked_size(repo))

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux metadata scan only")
    def test_tracked_source_and_ignored_artifact_ratchets(self):
        # Runtime diagnostics deliberately hold a checkout whose provenance,
        # mounts or Git metadata cannot be admitted (including runner clones).
        # Successful diagnostic admission is tested on the isolated fixture
        # above. Never weaken that boundary just to measure a CI ratchet.
        report = storage.tracked_size(ROOT)
        if "within_target" in report:
            self.assertTrue(report["within_target"], report)
        else:
            self.assertIn("held", report.get("error", ""))
        # The test runner already chose this exact trusted source checkout.
        # Measure the committed source independently of diagnostic admission;
        # no network, lazy object fetch, replacement refs or inherited Git env.
        env = {"PATH": os.defpath, "LANG": "C", "GIT_OPTIONAL_LOCKS": "0",
               "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull,
               "GIT_NO_LAZY_FETCH": "1", "GIT_TERMINAL_PROMPT": "0",
               "GIT_ALLOW_PROTOCOL": "", "GIT_PROTOCOL_FROM_USER": "0",
               "GIT_NO_REPLACE_OBJECTS": "1", "GIT_CEILING_DIRECTORIES": str(ROOT.parent)}
        command = ["git", "-c", f"safe.directory={ROOT}", "-C", str(ROOT)]
        def local(*args):
            return storage.bounded_command(command + list(args), env=env, timeout=5,
                                           stdout_limit=4 * storage.MIB)
        self.assertEqual(Path(os.fsdecode(local("rev-parse", "--show-toplevel").strip())), ROOT)
        tree = local("ls-tree", "-r", "-l", "-z", "HEAD")
        total = 0
        for entry in tree.split(b"\0"):
            if not entry:
                continue
            metadata = entry.split(b"\t", 1)[0].split()
            if len(metadata) == 4 and metadata[1] == b"blob":
                total += int(metadata[3])
        self.assertGreater(total, 0)
        self.assertLessEqual(total, storage.SOURCE_LIMIT)
        files = local("ls-files", "-z").split(b"\0")
        for file in files:
            parts = file.decode().split("/")
            self.assertFalse(any(p in (".build", ".blood", "node_modules", "__pycache__")
                                 for p in parts), file)
        for target in (".build/runtime/blood/compiler", "core/.blood/store/test",
                       "dashboard/.blood/store/test", "node_modules/example/package.json",
                       "environments/__pycache__/cache.pyc"):
            check = subprocess.run(command + ["check-ignore", "--no-index", target],
                                   env=env, capture_output=True, text=True, timeout=5)
            self.assertEqual(check.returncode, 0, target)


if __name__ == "__main__":
    unittest.main()
