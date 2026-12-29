"""Test private write primitives with isolated, ordinary fixture content."""
import importlib.util
import os
from pathlib import Path
import stat
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("private_files", ROOT / "lib/private_files.py")
pf = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pf)


class PrivateFiles(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.home = self.root / "home with spaces"
        self.home.mkdir(mode=0o700)

    def test_complete_exclusive_publication(self):
        with pf.directory(str(self.home)) as fd:
            pf.publish(fd, "private.md", b"first")
            with self.assertRaises(FileExistsError):
                pf.publish(fd, "private.md", b"second")
        target = self.home / "private.md"
        self.assertEqual(target.read_bytes(), b"first")
        self.assertEqual(stat.S_IMODE(target.stat().st_mode), 0o600)
        self.assertEqual(list(self.home.iterdir()), [target])

    def test_symlink_hardlink_and_shared_ancestor_refusal(self):
        target = self.home / "target"
        sentinel = self.root / "sentinel"
        sentinel.write_bytes(b"fixture")
        target.symlink_to(sentinel)
        self.assertEqual(pf.adapter_state(str(target), b"marker"), "unsafe")
        target.unlink()
        os.link(sentinel, target)
        self.assertEqual(pf.adapter_state(str(target), b"marker"), "unsafe")
        target.unlink()
        self.home.chmod(0o777)
        self.assertEqual(pf.adapter_state(str(target), b"marker"), "unsafe")
        self.assertEqual(sentinel.read_bytes(), b"fixture")

    def test_regular_backup_bytes_and_distinct_names(self):
        target = self.home / "preferences"
        backups = self.home / "state" / "backups"
        for original in (b"first preferences", b"second preferences"):
            target.write_bytes(original)
            pf.merge_adapter(str(target), str(backups), "claude", b"marker", b"marker\n")
            self.assertEqual(target.read_bytes(), original + b"\nmarker\n")
        names = list(backups.iterdir())
        self.assertEqual(len(names), 2)
        self.assertEqual({p.read_bytes() for p in names}, {b"first preferences", b"second preferences"})
        for p in names:
            self.assertEqual(stat.S_IMODE(p.stat().st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(backups.stat().st_mode), 0o700)

    def test_backup_refusal_does_not_append(self):
        target = self.home / "preferences"
        target.write_bytes(b"original")
        outside = self.root / "outside"
        outside.mkdir()
        backups = self.home / "backups"
        backups.symlink_to(outside)
        with self.assertRaises(OSError):
            pf.merge_adapter(str(target), str(backups), "claude", b"marker", b"marker\n")
        self.assertEqual(target.read_bytes(), b"original")
        self.assertEqual(list(outside.iterdir()), [])

    def test_managed_map_refresh_preserves_unmanaged_map(self):
        marker = b"managed"
        target = self.home / "map"
        target.write_bytes(b"unmanaged\n")
        with self.assertRaises(ValueError):
            pf.write_map(str(target), marker, "managed", b"new")
        self.assertEqual(target.read_bytes(), b"unmanaged\n")
        target.write_bytes(marker + b"\nold")
        pf.write_map(str(target), marker, "managed", marker + b"\nnew")
        self.assertEqual(target.read_bytes(), marker + b"\nnew")

    def test_project_uses_new_private_target_only(self):
        target = self.home / "Projects" / "labs" / "fixture"
        pf.project(str(target))
        self.assertFalse(target.exists())
        pf.project(str(target), apply=True, content=b"readme")
        self.assertEqual((target / "README.md").read_bytes(), b"readme")
        with self.assertRaises(ValueError):
            pf.project(str(target), apply=True, content=b"different")
        self.assertEqual((target / "README.md").read_bytes(), b"readme")


if __name__ == "__main__":
    unittest.main()
