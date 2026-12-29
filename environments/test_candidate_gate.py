"""Check that clean-home CI tests the candidate, never silently the base."""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).with_name('test-clean-home.sh')

class CandidateGate(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.repo = self.root/'repo'
        self.repo.mkdir()
        (self.repo/'environments').mkdir()
        (self.repo/'core').mkdir()
        shutil.copyfile(SCRIPT, self.repo/'environments/test-clean-home.sh')
        self.sums = self.repo/'core/SHA256SUMS'
        self.sums.write_text('a'*64+'  blood-0.0.1-linux-x86_64.tar.gz\n')
        (self.repo/'environments/setup.sh').write_text('echo candidate-setup-reached\nexit 73\n')
        self.git('init', '-q')
        self.git('add', '.')
        self.git('-c', 'user.name=fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-qm', 'fixture')

    def git(self, *args):
        return subprocess.check_output(['git', '-C', str(self.repo), *args])

    def run_gate(self, version, *args):
        return subprocess.run(['bash', str(self.repo/'environments/test-clean-home.sh'), version, *map(str,args)],
                              env={**os.environ, 'TMPDIR':str(self.root)},
                              capture_output=True, text=True, timeout=20)

    def test_wrong_pin_rejected_before_setup(self):
        result = self.run_gate('0.0.2')
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn('candidate-setup-reached', result.stdout)

    def test_candidate_patch_applied_inside_clone(self):
        self.sums.write_text('b'*64+'  blood-0.0.2-linux-x86_64.tar.gz\n')
        patch = self.root/'candidate.patch'
        patch.write_bytes(self.git('diff', '--binary'))
        result = self.run_gate('0.0.2', patch)
        self.assertEqual(result.returncode, 73, result.stderr)
        self.assertIn('candidate-setup-reached', result.stdout)
        self.assertEqual(self.git('show','HEAD:core/SHA256SUMS'), ('a'*64+'  blood-0.0.1-linux-x86_64.tar.gz\n').encode())

    def test_empty_patch_current_pin_reaches_setup(self):
        patch = self.root/'empty.patch'
        patch.touch()
        result = self.run_gate('0.0.1', patch)
        self.assertEqual(result.returncode, 73, result.stderr)

    def test_missing_patch_fails(self):
        result = self.run_gate('0.0.1', self.root/'absent.patch')
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn('candidate-setup-reached', result.stdout)
