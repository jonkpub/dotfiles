import importlib.util
import json
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / 'environments/agentctl.py'
spec = importlib.util.spec_from_file_location('agentctl', SCRIPT)
agentctl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(agentctl)


class ContractTests(unittest.TestCase):
    def test_exact_common_json(self):
        data = agentctl.manifest()
        for provider in ('cursor', 'antigravity'):
            self.assertEqual(json.loads(agentctl.render(provider, data)), data)
        self.assertFalse((ROOT / '.cursor/environment.json').exists())

    def test_setup_commands_identical(self):
        data = agentctl.manifest()
        for provider in ('codex', 'opencode', 'shell'):
            self.assertEqual(agentctl.render(provider, data).strip(), data['install'])
        self.assertEqual(subprocess.check_output([sys.executable, str(SCRIPT), 'install'], text=True).strip(), data['install'])
        subprocess.run(['bash', '-n', '-c', data['install']], check=True)

    def test_cli_outputs_parse_without_install(self):
        for provider in ('cursor', 'antigravity'):
            result = subprocess.check_output([sys.executable, str(SCRIPT), 'render', provider], text=True)
            self.assertEqual(json.loads(result), agentctl.manifest())


if __name__ == '__main__':
    unittest.main()
