import importlib.util
import tempfile
import subprocess
import sys
import os
import json
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location('provider', Path(__file__).with_name('provider.py'))
provider = importlib.util.module_from_spec(spec)
spec.loader.exec_module(provider)


class ProviderTests(unittest.TestCase):
    def report(self, available=(), system='Linux', machine='x86_64', glibc=True, uid=1000, sudo_ok=False):
        return provider.inspect(which=lambda name: '/bin/' + name if name in available else None,
                                system=system, machine=machine, glibc=glibc, uid=uid, sudo_ok=sudo_ok)

    def test_ambiguous_and_unknown(self):
        self.assertEqual(provider.select(self.report(['codex','opencode']), 'auto')[0], 'unknown')
        self.assertEqual(provider.select(self.report(), 'auto')[0], 'unknown')
        self.assertEqual(provider.select(self.report(['codex']), 'auto'), ('codex','unconfirmed installed-client hint'))
        self.assertEqual(provider.select(self.report(['codex']), 'antigravity'), ('antigravity','explicit'))

    def test_package_modes_and_platform(self):
        all_tools = ['git','curl','bash','zsh','shasum','tar','clang','cc','python3','sqlite3']
        self.assertEqual(self.report(all_tools)['package_mode'], 'skip')
        self.assertEqual(self.report(['apt-get'], uid=0)['package_mode'], 'apt-get')
        self.assertEqual(self.report(['dnf'],sudo_ok=True)['package_mode'], 'dnf')
        self.assertEqual(self.report(['pacman'],sudo_ok=False)['package_mode'], 'manual')
        self.assertFalse(self.report(machine='aarch64')['supported_headless'])
        self.assertFalse(self.report(glibc=False)['supported_headless'])

    def test_bridges_idempotent_and_preserve(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            (home/'AGENTS.md').write_text('shared')
            for name, path in [('codex','.codex/AGENTS.md'), ('opencode','.config/opencode/AGENTS.md'), ('antigravity','.gemini/GEMINI.md')]:
                self.assertIn('bridged', provider.bridge(home, name))
                target = home/path
                old = target.read_text()
                self.assertIn('preserved', provider.bridge(home, name))
                self.assertEqual(target.read_text(), old)
            (home/'.codex/AGENTS.md').unlink()
            (home/'.codex/AGENTS.md').write_text('private')
            self.assertIn('preserved', provider.bridge(home,'codex'))
            self.assertEqual((home/'.codex/AGENTS.md').read_text(),'private')
            self.assertIn('no provider',provider.bridge(home,'cursor'))

    def test_shared_branch_policy_reaches_provider_context_bridges(self):
        # Agent profile setup links home AGENTS.md to the tracked source; cloud
        # providers use the same canonical .agent install, then these bridges.
        # Test the real policy text, not a duplicated provider-specific copy.
        root = Path(__file__).resolve().parent.parent
        shared = root / 'AGENTS.md'
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            (home / 'AGENTS.md').symlink_to(shared)
            for name, relative in (('codex', '.codex/AGENTS.md'),
                                   ('opencode', '.config/opencode/AGENTS.md')):
                with self.subTest(provider=name):
                    self.assertIn('bridged', provider.bridge(home, name))
                    adapter = home / relative
                    self.assertEqual(adapter.resolve(), shared)
                    self.assertIn('## Repository branches', adapter.read_text())
                    self.assertIn('workspace branches OWNER/REPO', adapter.read_text())
            self.assertIn('bridged', provider.bridge(home, 'antigravity'))
            self.assertIn('@~/AGENTS.md', (home / '.gemini/GEMINI.md').read_text())
            self.assertIn('## Repository branches', (home / 'AGENTS.md').read_text())
            self.assertIn('no provider', provider.bridge(home, 'cursor'))
            self.assertIn('AGENTS.md', provider.GUIDANCE['cursor'])
            self.assertFalse((home / '.cursor').exists())

    def test_cli_auto_bridge_does_not_write(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            (home/'AGENTS.md').write_text('shared')
            output = subprocess.check_output([sys.executable, str(Path(__file__).with_name('provider.py')),
                                               'bridge','--json'],
                                              env={**os.environ,'HOME':os.path.realpath(tmp)}, text=True)
            self.assertIn('does not authorize',json.loads(output)['context_result'])
            self.assertEqual([p.name for p in home.iterdir()],['AGENTS.md'])

    def test_redirected_directory_never_written(self):
        with tempfile.TemporaryDirectory() as tmp, tempfile.TemporaryDirectory() as outside:
            home = Path(tmp); (home/'AGENTS.md').write_text('shared')
            (home/'.codex').symlink_to(outside, target_is_directory=True)
            self.assertIn('redirected',provider.bridge(home,'codex'))
            self.assertFalse((Path(outside)/'AGENTS.md').exists())


if __name__ == '__main__':
    unittest.main()
