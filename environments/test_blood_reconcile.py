import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import blood_reconcile as br
from refresh_blood_pin import REPO, PLATFORMS


class ReleaseContext(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(dir=br.ROOT.parent)
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.home = self.root/"home"
        self.home.mkdir(mode=0o700)
        self.tag = "v0.0.28"
        self.rev = "a"*40
        self.assets = []
        for i, p in enumerate(PLATFORMS, 1):
            name = f"blood-0.0.28-{p}.tar.gz"
            self.assets.append({"name": name, "digest": "sha256:"+str(i)*64,
                                "browser_download_url": f"{REPO}/releases/download/{self.tag}/{name}"})
        self.release = {"tag_name": self.tag, "assets": self.assets, "draft": False, "prerelease": False}
        self.sums = "".join(f"{a['digest'][7:]}  {a['name']}\n" for a in self.assets)

    def discovery(self, sums=None):
        with patch.object(br.pin, "fetch", side_effect=[json.dumps(self.release).encode(), (self.sums if sums is None else sums).encode()]), \
             patch.object(br.subprocess, "check_output", return_value=f"{self.rev} refs/tags/{self.tag}\n"):
            return br.verified_latest()

    def test_discovery_verifies_platforms_and_tag(self):
        self.assertEqual(self.discovery(), ("0.0.28", self.rev))
        self.assets[0]["digest"] = "sha256:"+"f"*64
        with self.assertRaises(ValueError):
            self.discovery()

    def test_duplicate_checksum_and_prerelease(self):
        with self.assertRaises(ValueError):
            self.discovery(self.sums+self.sums)
        self.release["prerelease"] = True
        with self.assertRaises(ValueError):
            self.discovery()

    def test_generation_updates_only_managed_context(self):
        with patch.object(br.Path, "home", return_value=self.home), \
             patch.object(br, "verified_latest", return_value=("0.0.28", self.rev)), \
             patch.object(br, "render", return_value="## Blood release reconciliation\n"):
            text, healthy = br.refresh(write=False)
            self.assertTrue(healthy)
            self.assertFalse((self.home/".local").exists())
            br.refresh()
            path = self.home/".local/share/workstation/BLOOD_CONTEXT.md"
            self.assertEqual(path.read_text(), text)
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            path.write_text("user guidance")
            with self.assertRaises(ValueError):
                br.refresh()
            self.assertEqual(path.read_text(), "user guidance")

    def test_failed_metadata_is_unverified(self):
        with patch.object(br, "verified_latest", side_effect=OSError), \
             patch.object(br, "render", return_value="unverified\n") as render:
            _, healthy = br.refresh(write=False)
            self.assertFalse(healthy)
            render.assert_called_once_with("", "", "")

    def test_project_uses_committed_not_dirty_pin(self):
        project = self.root/"project"
        project.mkdir()
        def git(*args):
            return subprocess.check_output(["git", "-C", str(project), *args])
        git("init", "-q", "-b", "main")
        (project/".blood-version").write_text("0.0.23\n")
        git("add", ".blood-version")
        git("-c","user.name=fixture","-c","user.email=fixture@example.invalid","commit","-qm","pin")
        (project/".blood-version").write_text("0.0.28\n")
        self.assertEqual(br.tracked_pin(project), "0.0.23")
        git("rm", "-f", ".blood-version")
        (project/".blood-version").symlink_to("/etc/passwd")
        git("add", ".blood-version")
        git("-c","user.name=fixture","-c","user.email=fixture@example.invalid","commit","-qm","symlink")
        self.assertEqual(br.tracked_pin(project), "unknown")

    def test_native_manifest_pin_and_conflict(self):
        project = self.root/"native"
        project.mkdir()
        def git(*args):
            return subprocess.check_output(["git", "-C", str(project), *args])
        git("init", "-q", "-b", "main")
        (project/"package.blood").write_text('Package {\\n    toolchain: "0.0.26"\\n}\\n'.replace("\\n","\n"))
        git("add", "package.blood")
        git("-c","user.name=fixture","-c","user.email=fixture@example.invalid","commit","-qm","native")
        self.assertEqual(br.tracked_pin(project), "0.0.26")
        (project/".blood-version").write_text("0.0.28\n")
        git("add", ".blood-version")
        git("-c","user.name=fixture","-c","user.email=fixture@example.invalid","commit","-qm","conflict")
        self.assertEqual(br.tracked_pin(project), "unknown")

    def test_darwin_project_scan_is_lexically_held(self):
        with patch.object(br.sys,"platform","darwin"), patch.object(br.Path,"resolve",side_effect=AssertionError("must not resolve")):
            self.assertEqual(br.tracked_pin("/not-an-authorized-provider"),"unknown")

    def test_foreign_skill_even_matching_metadata_not_verified(self):
        skill = self.home/".agents/skills/blood"
        skill.mkdir(parents=True)
        (skill/".version").write_text("0.0.28\n")
        self.assertEqual(br.skill_version(self.home),"")
        (skill/".version").unlink()
        skill.rmdir()
        target = self.home/".blood/toolchains/v0.0.28/share/skill"
        target.mkdir(parents=True)
        (target/".version").write_text("0.0.28\n")
        skill.symlink_to(target)
        self.assertEqual(br.skill_version(self.home),"0.0.28")

    def test_installed_cli_symlinks_resolve_source(self):
        for name in ("blood-reconcile", "blood-project-candidate"):
            alias = self.root/name
            alias.symlink_to(br.ROOT/"bin"/name)
            result = subprocess.run([str(alias),"--help"], text=True, capture_output=True, timeout=10)
            self.assertEqual(result.returncode,0,result.stderr)
            self.assertIn("usage:",result.stdout)

    def test_normalize_fails_closed(self):
        for bad in ("00.1.2", "0.0.28-rc.1", "1.2", "3.4.5\n# injection"):
            self.assertEqual(br.normalize(bad), "")


if __name__ == "__main__":
    unittest.main()
