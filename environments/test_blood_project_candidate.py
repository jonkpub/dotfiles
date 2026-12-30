"""Run an exact release candidate inside the actual required sandbox in hosted CI."""
import hashlib
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import blood_project_candidate as pc


@unittest.skipUnless(os.environ.get("BLOOD_CANDIDATE_ARCHIVE"),
                     "hosted candidate sandbox gate supplies verified release archive")
class ProjectSandbox(unittest.TestCase):
    def test_native_project_candidate_is_confined(self):
        archive = Path(os.environ["BLOOD_CANDIDATE_ARCHIVE"])
        version = re.fullmatch(r"blood-([0-9]+\.[0-9]+\.[0-9]+)-linux-x86_64.tar.gz",archive.name)[1]
        root = pc.br.ROOT
        sums = dict((name,sha) for sha,name in (line.split() for line in (root/"core/SHA256SUMS").read_text().splitlines()))
        tag = re.search(r"^rev=([0-9a-f]{40})$",(root/"bin/build-blood-tools").read_text(), re.M)[1]
        self.assertEqual(pc.digest(archive),sums[archive.name])
        with tempfile.TemporaryDirectory(dir=os.environ["BLOOD_CANDIDATE_SCRATCH"]) as temp:
            temp=Path(temp).resolve()
            proj=temp/"fixture"; proj.mkdir()
            scratch=temp/"scratch"; scratch.mkdir()
            manifest='Package {\n    name: "fixture"\n    version: "0.1.0"\n    toolchain: "0.0.26"\n    entry: "fixture.main"\n}\n'
            (proj/"package.blood").write_text(manifest)
            (proj/"main.blood").write_text('namespace fixture\npub fn main() -> u8 { 0u8 }\ntest "native" { assert 1u64+1u64 == 2u64 }\n')
            (proj/".gitignore").write_text(".blood/\n")
            def git(*args):
                return subprocess.check_output(["git","-C",str(proj),*args])
            git("init","-q","-b","dev"); git("add",".")
            git("-c","user.name=fixture","-c","user.email=fixture@example.invalid","commit","-qm","fixture")
            output=scratch/"candidate.patch"
            with patch.object(pc.br,"verified_release",return_value=(version,tag,sums)):
                pc.candidate(proj,archive,output,scratch)
            self.assertEqual((proj/"package.blood").read_text(),manifest)
            self.assertFalse(git("status","--porcelain"))
            self.assertIn(f'+    toolchain: "{version}"',output.read_text())
            self.assertEqual(list(scratch.iterdir()),[output])
