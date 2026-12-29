"""Offline security and command-routing fixtures for explicit Bleed setup."""
import hashlib
import io
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest
from dataclasses import replace
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "lib"))
import bleed_setup as bleed


class BleedSetupTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)

    def fixture(self, members):
        file = self.root / "fixture.tgz"
        with tarfile.open(file, "w:gz") as tar:
            for name, kind, data in members:
                info = tarfile.TarInfo(name)
                info.type = kind
                info.mode = 0o755
                if kind == tarfile.REGTYPE:
                    info.size = len(data)
                    tar.addfile(info, io.BytesIO(data))
                else:
                    if kind in (tarfile.SYMTYPE, tarfile.LNKTYPE):
                        info.linkname = data.decode()
                    tar.addfile(info)
        return file, bleed.Archive("https://invalid.example", file.stat().st_size,
                                   bleed.sha(file), 1, 3, "pinned")

    def test_exact_regular_extraction(self):
        file, spec = self.fixture([("pinned", tarfile.DIRTYPE, b""),
                                  ("pinned/bin/cli", tarfile.REGTYPE, b"cli")])
        dest = self.root / "out"
        bleed.extract(file, spec, dest)
        self.assertEqual((dest / "bin/cli").read_bytes(), b"cli")
        self.assertEqual((dest / "bin/cli").stat().st_mode & 0o777, 0o700)
        with self.assertRaises(FileExistsError):
            bleed.extract(file, spec, dest)

    def test_corrupt_or_unexpected_contents_rejected_before_output(self):
        file, spec = self.fixture([("pinned/cli", tarfile.REGTYPE, b"cli")])
        for changed in (replace(spec, sha256="0"*64), replace(spec, size=1),
                        replace(spec, files=2), replace(spec, expanded=4)):
            with self.subTest(changed=changed):
                with self.assertRaises(ValueError):
                    bleed.extract(file, changed, self.root / "out")
                self.assertFalse((self.root / "out").exists())

    def test_noncanonical_and_link_members_rejected(self):
        for name, kind, data in (
            ("pinned/../escape", tarfile.REGTYPE, b"cli"),
            ("pinned//remote", tarfile.REGTYPE, b"cli"),
            ("other/cli", tarfile.REGTYPE, b"cli"),
            ("pinned/evil\\path", tarfile.REGTYPE, b"cli"),
            ("pinned/link", tarfile.SYMTYPE, b"/tmp"),
            ("pinned/link", tarfile.LNKTYPE, b"pinned/cli"),
            ("pinned/device", tarfile.FIFOTYPE, b""),
        ):
            with self.subTest(name=name):
                file, spec = self.fixture([(name, kind, data)])
                with self.assertRaises(ValueError):
                    bleed.extract(file, spec, self.root / "out")
                self.assertFalse((self.root / "out").exists())
        file, spec = self.fixture([("pinned/cli", tarfile.REGTYPE, b"cli"),
                                  ("pinned/cli", tarfile.DIRTYPE, b"")])
        with self.assertRaises(ValueError):
            bleed.check_archive(file, spec)

    def test_backend_boundary(self):
        self.assertEqual(bleed.combination("Linux", "x86_64", "native"), "linux-native")
        self.assertEqual(bleed.combination("Linux", "aarch64", "docker"), "linux-docker")
        self.assertEqual(bleed.combination("Darwin", "arm64", "native", "27.4"), "mac-native")
        self.assertIsNone(bleed.combination("Darwin", "arm64", "native", "14.5"))
        self.assertIsNone(bleed.combination("Darwin", "x86_64", "native", "27.4"))
        self.assertIsNone(bleed.combination("Linux", "aarch64", "native"))
        self.assertIsNone(bleed.combination("Windows", "x86_64", "docker"))

    def test_native_cache_checkout_preflight(self):
        # Use a known temp parent rather than the repo-managed scratch tree.
        target = self.root / "home" / ".local" / "opt" / "bleed"
        (self.root / ".git").mkdir()
        with self.assertRaisesRegex(ValueError, "inside a Git checkout"):
            bleed.check_native_cache_location(target)
        self.assertFalse(target.exists())

    def test_clean_environment(self):
        with patch.dict(os.environ, {"GH_TOKEN": "synthetic", "SSH_AUTH_SOCK": "/fixture",
                                     "DOCKER_HOST": "tcp://invalid.example", "HOME": "/personal"}):
            env = bleed.clean_env(self.root, self.root, BLOOD_TOOLCHAIN="local")
        self.assertEqual(env["HOME"], str(self.root))
        self.assertEqual(env["BLOOD_TOOLCHAIN"], "local")
        for secret in ("GH_TOKEN", "SSH_AUTH_SOCK", "DOCKER_HOST"):
            self.assertNotIn(secret, env)

    def test_public_fetch_proxy_has_no_credentials(self):
        with patch.dict(os.environ, {
            "HTTPS_PROXY": "http://proxy.invalid:8080",
            "HTTP_PROXY": "http://synthetic:secret@proxy.invalid:8080",
            "ALL_PROXY": "socks5h://proxy.invalid",
            "https_proxy": "https://proxy.invalid/?token=synthetic",
            "GH_TOKEN": "synthetic",
        }, clear=True):
            env = bleed.clean_env(self.root, self.root)
            fetched = bleed.public_fetch_env(env)
        self.assertNotIn("HTTPS_PROXY", env)
        self.assertEqual(fetched["HTTPS_PROXY"], "http://proxy.invalid:8080")
        self.assertEqual(fetched["ALL_PROXY"], "socks5h://proxy.invalid")
        for credential in ("HTTP_PROXY", "https_proxy", "GH_TOKEN"):
            self.assertNotIn(credential, fetched)

    def test_docker_refuses_remote_context(self):
        with patch("bleed_setup.shutil.which", return_value="/usr/bin/docker"):
            for key in ("DOCKER_HOST", "DOCKER_CONTEXT"):
                with patch.dict(os.environ, {key: "synthetic-remote"}):
                    with self.assertRaisesRegex(ValueError, "only a local Unix socket"):
                        bleed.docker_tool()
        with self.assertRaises(ValueError):
            bleed.local_dockerfile("unreviewed recipe")

    def test_actual_entrypoint_preview_and_explicit_apply(self):
        if not shutil.which("zsh"):
            self.skipTest("zsh not installed on this profile")
        env = dict(os.environ, HOME=str(self.root))
        command = [str(ROOT / "bin/workspace"), "apps"]
        preview = subprocess.run(command + ["--only", "bleed", "--backend", "native", "--cli-only"],
                                 env=env, text=True, capture_output=True)
        self.assertEqual(preview.returncode, 0, preview.stderr)
        self.assertIn("Dry run only", preview.stdout)
        missing = subprocess.run(command + ["--apply", "--only", "bleed"],
                                 env=env, text=True, capture_output=True)
        self.assertNotEqual(missing.returncode, 0)
        self.assertIn("explicit --backend is required", missing.stderr)
        self.assertEqual(list(self.root.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
