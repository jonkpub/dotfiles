"""Stage-one storage contract tests. No real home or installation is touched."""
import copy
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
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
        self.layout = storage.resolve(ROOT, self.home, "Linux")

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
        mac = storage.resolve(ROOT, self.home, "Darwin", "/ignored")
        self.assertEqual(mac.cache, self.home / "Library/Caches/org.jonkpub.workstation")
        custom = storage.resolve(ROOT, self.home, "Linux", str(self.home / "user-cache"))
        self.assertEqual(custom.cache, self.home / "user-cache/workstation")
        self.assertEqual(list(self.home.iterdir()), [])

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
            lambda r: r["toolchains"].append(copy.deepcopy(r["toolchains"][0])),
            lambda r: r["outputs"].append(copy.deepcopy(r["outputs"][0])),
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

    def test_tracked_source_and_ignored_artifact_ratchets(self):
        report = storage.tracked_size(ROOT)
        self.assertTrue(report["within_target"], report)
        files = subprocess.check_output(["git", "-C", str(ROOT), "ls-files", "-z"]).split(b"\0")
        for file in files:
            parts = file.decode().split("/")
            self.assertFalse(any(p in (".build", ".blood", "node_modules", "__pycache__")
                                 for p in parts), file)
        for target in (".build/runtime/blood/compiler", "core/.blood/store/test",
                       "dashboard/.blood/store/test", "node_modules/example/package.json",
                       "environments/__pycache__/cache.pyc"):
            check = subprocess.run(["git", "-C", str(ROOT), "check-ignore", "--no-index", target],
                                   capture_output=True, text=True)
            self.assertEqual(check.returncode, 0, target)


if __name__ == "__main__":
    unittest.main()
