import hashlib
import io
import os
import platform
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import Mock

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "lib"))
import transfuse_install as app


def spec(kind, data, *, directories=("bundle",), files=(("bundle/file", "file", 3, False),)):
    return app.Asset("fixture", len(data), hashlib.sha256(data).hexdigest(), kind, directories, files)


def tar(members):
    result = io.BytesIO()
    with tarfile.open(fileobj=result, mode="w:gz") as archive:
        for name, kind, content in members:
            item = tarfile.TarInfo(name)
            if kind == "dir":
                item.type = tarfile.DIRTYPE
                archive.addfile(item)
            elif kind == "link":
                item.type = tarfile.SYMTYPE
                item.linkname = "../outside"
                archive.addfile(item)
            else:
                item.size = len(content)
                archive.addfile(item, io.BytesIO(content))
    return result.getvalue()


def zip_bytes(members):
    result = io.BytesIO()
    with zipfile.ZipFile(result, "w") as archive:
        for name, mode, content in members:
            item = zipfile.ZipInfo(name)
            item.create_system = 3
            item.external_attr = mode << 16
            archive.writestr(item, content)
    return result.getvalue()


class TransfuseTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="transfuse-tests-")
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name).resolve()
        self.lines = []
        self.fetch = Mock(side_effect=AssertionError("unexpected download"))

    def test_supported_platforms_and_version(self):
        self.assertIs(app.select("Linux", "x86_64"), app.LINUX)
        self.assertIs(app.select("Darwin", "arm64", "15.0"), app.MAC)
        self.assertIs(app.select("Darwin", "arm64", "26.0"), app.MAC)
        for system, machine, version in [
            ("Linux", "aarch64", ""), ("Windows", "x86_64", ""),
            ("Darwin", "x86_64", "26.0"), ("Darwin", "arm64", "14.9"),
            ("Darwin", "arm64", ""),
        ]:
            self.assertIsNone(app.select(system, machine, version))

    def test_preview_and_unsupported_never_fetch_or_write(self):
        app.run(app.LINUX, self.home, fetch=self.fetch, emit=self.lines.append, headless=True)
        self.assertTrue(any("Headless explicit opt-in" in x for x in self.lines))
        self.assertTrue(any("Dry run" in x for x in self.lines))
        app.run(None, self.home, apply=True, accept_license=True, fetch=self.fetch, emit=self.lines.append)
        self.assertTrue(any("Skipped" in x for x in self.lines))
        self.fetch.assert_not_called()
        self.assertEqual(list(self.home.iterdir()), [])

    def test_apply_requires_license_before_any_io(self):
        with self.assertRaisesRegex(ValueError, "accept-license"):
            app.run(app.LINUX, self.home, apply=True, fetch=self.fetch, emit=self.lines.append)
        self.fetch.assert_not_called()
        self.assertEqual(list(self.home.iterdir()), [])

    def test_corrupt_download_rejected_before_destination(self):
        self.fetch.side_effect = None
        self.fetch.return_value = b"not a pinned release"
        with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
            app.run(app.LINUX, self.home, apply=True, accept_license=True,
                    fetch=self.fetch, emit=self.lines.append)
        self.fetch.assert_called_once_with(app.LINUX)
        self.assertEqual(list(self.home.iterdir()), [])

    def test_existing_destination_and_link_are_never_overwritten(self):
        dest = app.destination(self.home, app.LINUX)
        dest.mkdir(parents=True)
        file = dest / "transfuse"
        file.write_bytes(b"existing")
        app.run(app.LINUX, self.home, apply=True, accept_license=True,
                fetch=self.fetch, emit=self.lines.append)
        self.assertEqual(file.read_bytes(), b"existing")
        file.unlink()
        dest.rmdir()
        outside = self.home / "other"
        outside.mkdir()
        (outside / "keep").write_bytes(b"unchanged")
        dest.symlink_to(outside, target_is_directory=True)
        app.run(app.LINUX, self.home, apply=True, accept_license=True,
                fetch=self.fetch, emit=self.lines.append)
        self.assertTrue(dest.is_symlink())
        self.assertEqual((outside / "keep").read_bytes(), b"unchanged")
        self.fetch.assert_not_called()

    def test_redirected_or_writable_parent_denied_before_download(self):
        outside = self.home / "other"
        outside.mkdir()
        (self.home / ".local").symlink_to(outside, target_is_directory=True)
        with self.assertRaises((OSError, ValueError)):
            app.run(app.LINUX, self.home, apply=True, accept_license=True,
                    fetch=self.fetch, emit=self.lines.append)
        (self.home / ".local").unlink()
        bad = self.home / ".local/opt"
        bad.mkdir(parents=True)
        bad.chmod(0o777)
        with self.assertRaises((OSError, ValueError)):
            app.run(app.LINUX, self.home, apply=True, accept_license=True,
                    fetch=self.fetch, emit=self.lines.append)
        bad.chmod(0o700)
        self.fetch.assert_not_called()
        self.assertEqual(list(outside.iterdir()), [])

    def test_exact_tar_layout_only(self):
        good = tar([("bundle", "dir", b""), ("bundle/file", "file", b"abc")])
        self.assertEqual(app.archive_files(spec("tar", good), good), {"file": (b"abc", False)})
        for malformed in [
            [("bundle", "dir", b""), ("bundle/file", "link", b"")],
            [("bundle", "dir", b""), ("bundle/file", "file", b"abcd")],
            [("bundle", "dir", b""), ("bundle/file", "file", b"abc"), ("../outside", "file", b"x")],
            [("bundle", "dir", b""), ("bundle/file", "file", b"abc"), ("bundle/file", "file", b"abc")],
            [("bundle", "dir", b"")],
        ]:
            data = tar(malformed)
            with self.assertRaises(ValueError):
                app.archive_files(spec("tar", data), data)

    def test_exact_zip_layout_only(self):
        good = zip_bytes([("bundle/", 0o40755, b""), ("bundle/file", 0o100644, b"abc")])
        self.assertEqual(app.archive_files(spec("zip", good), good), {"file": (b"abc", False)})
        for malformed in [
            [("bundle/", 0o40755, b""), ("bundle/file", 0o120777, b"abc")],
            [("bundle/", 0o40755, b""), ("bundle/file", 0o100644, b"abcd")],
            [("bundle/", 0o40755, b""), ("bundle/file", 0o100644, b"abc"), ("../file", 0o100644, b"x")],
            [("bundle/", 0o40755, b"")],
        ]:
            data = zip_bytes(malformed)
            with self.assertRaises(ValueError):
                app.archive_files(spec("zip", data), data)

    def test_create_only_install_and_notice_files(self):
        target = self.home / "demo"
        files = {"transfuse": (b"compiled fixture", True),
                 "LICENSE.md": (b"license", False),
                 "THIRD-PARTY-NOTICES.md": (b"notices", False)}
        app.publish(target, files)
        self.assertEqual((target/"transfuse").read_bytes(), b"compiled fixture")
        self.assertEqual(stat.S_IMODE((target/"transfuse").stat().st_mode), 0o700)
        self.assertEqual(stat.S_IMODE((target/"LICENSE.md").stat().st_mode), 0o600)
        with self.assertRaisesRegex(ValueError, "existing application"):
            app.publish(target, {"transfuse": (b"new", True)})
        self.assertEqual((target/"transfuse").read_bytes(), b"compiled fixture")
        self.assertEqual((target/"THIRD-PARTY-NOTICES.md").read_bytes(), b"notices")

    def test_macos_quarantine_precedes_executable_permission(self):
        target = self.home / "mac"
        calls = []
        def quarantine(fd, value):
            mode = os.fstat(fd).st_mode
            self.assertTrue(value.startswith(b"0081;"))
            if stat.S_ISREG(mode):
                self.assertFalse(mode & 0o111)
            calls.append(stat.S_IFMT(mode))
        path = "Transfuse.app/Contents/MacOS/transfuse"
        app.publish(target, {path: (b"fixture", True), "LICENSE.md": (b"terms", False)},
                    mac=True, quarantine_fn=quarantine)
        self.assertEqual(calls, [stat.S_IFREG, stat.S_IFDIR])
        self.assertEqual(stat.S_IMODE((target/path).stat().st_mode), 0o700)

    def test_failed_quarantine_leaves_binary_inert(self):
        target = self.home / "incomplete"
        path = "Transfuse.app/Contents/MacOS/transfuse"
        calls = []
        def reject_bundle(fd, value):
            calls.append(stat.S_IFMT(os.fstat(fd).st_mode))
            if len(calls) == 2:
                raise ValueError("quarantine failed")
        with self.assertRaisesRegex(ValueError, "quarantine failed"):
            app.publish(target, {path: (b"fixture", True)}, mac=True, quarantine_fn=reject_bundle)
        self.assertFalse((target/path).stat().st_mode & 0o111)

    @unittest.skipUnless(sys.platform == "darwin", "requires native macOS xattr")
    def test_native_macos_quarantine_round_trip_no_app_launch(self):
        target = self.home / "native"
        path = "Transfuse.app/Contents/MacOS/transfuse"
        app.publish(target, {path: (b"not an executable", True)}, mac=True)
        for p in (target/path, target/"Transfuse.app"):
            value = subprocess.check_output(["/usr/bin/xattr", "-p", "com.apple.quarantine", str(p)])
            self.assertTrue(value.startswith(b"0081;"))

    @unittest.skipUnless(platform.system() == "Linux" and platform.machine() == "x86_64"
                         and shutil.which("zsh"), "Linux x64 CLI fixture requires zsh")
    def test_workspace_explicit_headless_preview_and_no_default_install(self):
        env = {**os.environ, "HOME": str(self.home), "DISPLAY": "", "WAYLAND_DISPLAY": ""}
        command = [str(ROOT/"bin/workspace"), "apps"]
        preview = subprocess.run(command + ["--only", "transfuse"], env=env,
                                 capture_output=True, text=True, check=True)
        self.assertIn("Headless explicit opt-in", preview.stdout)
        self.assertIn("Dry run", preview.stdout)
        refused = subprocess.run(command + ["--apply", "--only", "transfuse"], env=env,
                                 capture_output=True, text=True)
        self.assertNotEqual(refused.returncode, 0)
        self.assertIn("accept-license", refused.stderr)
        self.assertEqual(list(self.home.iterdir()), [])
        # Existing mock apps ensure grouped apply never downloads anything.
        bin_dir = self.home / ".local/bin"
        bin_dir.mkdir(parents=True)
        for name in ("opencode", "hex", "darkline", "darkline-desktop"):
            tool = bin_dir/name
            tool.write_text("#!/bin/sh\nexit 0\n")
            tool.chmod(0o700)
        grouped = subprocess.run(command + ["--apply"], env=env, capture_output=True, text=True, check=True)
        self.assertIn("Transfuse 0.3.0 is separate", grouped.stdout)
        self.assertFalse(app.destination(self.home, app.LINUX).exists())
        self.assertFalse((self.home/"Transfuse").exists())


if __name__ == "__main__":
    unittest.main()
