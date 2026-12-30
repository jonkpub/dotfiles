"""Synthetic native-host environment and permission fixtures; no live launcher."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/"lib"))
import workspace_pair as pair


CANARIES = ("GH_TOKEN","GITHUB_TOKEN","OPENAI_API_KEY","AZURE_API_KEY",
            "SSH_AUTH_SOCK","GPG_AGENT_INFO","HTTP_PROXY","HTTPS_PROXY",
            "LD_PRELOAD","DYLD_INSERT_LIBRARIES","PYTHONPATH","LC_SECRET",
            "SWITCHBLADE_CONTROL_SOCK","DOTFILES_AUTH_CANARY")


class NativeEnvironment(unittest.TestCase):
    def test_metadata_and_real_synthetic_native_probe(self):
        with tempfile.TemporaryDirectory() as home, patch.dict(os.environ,
                {**{key:"fixture-only" for key in CANARIES},
                 "HOME":home,"XDG_CONFIG_HOME":"/not-the-fixture",
                 "PATH":"/not-the-fixture","DISPLAY":":fixture"}):
            p=Path(home).resolve()/"fake-native"
            script="#!/bin/sh\nset -eu\n"
            for key in CANARIES:
                script+=f'test -z "${{{key}+x}}"\n'
            script+='''test "$HOME" = "$SWITCHBLADE_HOME"
test "$HOME" = "$TMPDIR"
test "$XDG_CONFIG_HOME" = "$HOME/config"
test "$XDG_DATA_HOME" = "$HOME/data"
test "$XDG_CACHE_HOME" = "$HOME/cache"
test "$XDG_STATE_HOME" = "$HOME/state"
test "$PATH" = "/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin"
test -z "${DISPLAY+x}"
printf '%s\\n' "$HOME"
'''
            p.write_text(script);p.chmod(0o700)
            for args in (("--version",),("--help",),("ext","validate","fixture")):
                result=pair.native_probe(p,*args,stdout=subprocess.PIPE)
                scratch=Path(result.stdout.decode().strip())
                self.assertNotEqual(scratch,Path(home).resolve())
                self.assertFalse(scratch.exists())

    def test_gui_least_privilege_context(self):
        with patch.dict(os.environ,{**{key:"fixture-only" for key in CANARIES},
                        "DISPLAY":":fixture","XDG_RUNTIME_DIR":"/fixture-runtime",
                        "SWITCHBLADE_HOME":"/fixture/launcher","PATH":"/bad-path"}):
            env=pair.native_env("/fixture",gui=True)
            self.assertEqual(env["HOME"],"/fixture")
            self.assertEqual(env["DISPLAY"],":fixture")
            self.assertEqual(env["XDG_RUNTIME_DIR"],"/fixture-runtime")
            self.assertEqual(env["SWITCHBLADE_HOME"],"/fixture/launcher")
            self.assertEqual(env["PATH"],pair.SYSTEM_PATH)
            for key in CANARIES:
                self.assertNotIn(key,env)

    def key_helper(self, mode, path):
        return subprocess.run([sys.executable,"-I",str(ROOT/"lib/workspace-private-key.py"),mode,str(path)],
                              capture_output=True,check=False)

    def test_private_key_helper_refuses_nonprivate_parent_and_file(self):
        with tempfile.TemporaryDirectory() as home:
            root=Path(home).resolve()/"state";root.mkdir(mode=0o700)
            key=root/"key"
            self.assertEqual(self.key_helper("--create",key).returncode,0)
            result=self.key_helper("--read",key)
            self.assertEqual(result.returncode,0)
            self.assertEqual(len(result.stdout),64)
            self.assertEqual(result.stdout,key.read_bytes())
            key.chmod(0o644)
            self.assertNotEqual(self.key_helper("--read",key).returncode,0)
            self.assertEqual(self.key_helper("--read",key).stdout,b"")
            key.chmod(0o600)
            root.chmod(0o755)
            self.assertNotEqual(self.key_helper("--read",key).returncode,0)

    def test_paired_wasm_exclusive_private_write(self):
        with tempfile.TemporaryDirectory() as home:
            root=Path(home).resolve()
            pack=root/"pack";pack.mkdir(mode=0o700)
            template=root/"unpaired.wasm"
            marker=b"DOTFILES_LOCAL_KEY_V1".ljust(64,b"~")
            template.write_bytes(b"\0asm"+marker);template.chmod(0o600)
            cmd=[sys.executable,"-I",str(ROOT/"lib/workspace-private-key.py"),"--pair",str(template),str(pack)]
            fixture=b"a"*64
            r=subprocess.run(cmd,input=fixture,capture_output=True)
            self.assertEqual(r.returncode,0);self.assertNotIn(fixture,r.stdout+r.stderr)
            paired=pack/"plugin.wasm"
            self.assertEqual(paired.read_bytes(),b"\0asm"+fixture)
            self.assertEqual(paired.stat().st_mode & 0o777,0o600)
            r=subprocess.run(cmd,input=b"b"*64,capture_output=True)
            self.assertNotEqual(r.returncode,0);self.assertEqual(paired.read_bytes(),b"\0asm"+fixture)
            paired.unlink()
            paired.symlink_to(template)
            r=subprocess.run(cmd,input=b"b"*64,capture_output=True)
            self.assertNotEqual(r.returncode,0)
            self.assertEqual(template.read_bytes(),b"\0asm"+marker)

    @unittest.skipUnless(sys.platform=="darwin","requires native Darwin ACL")
    def test_darwin_allow_acl_held_before_key_bytes_and_plugin_publish(self):
        with tempfile.TemporaryDirectory() as home:
            state=Path(home).resolve()/"state";state.mkdir(mode=0o700)
            key=state/"key"
            pack=Path(home).resolve()/"dotfiles";pack.mkdir(mode=0o700)
            for name in pair.names:
                f=pack/name;f.write_bytes(b"synthetic");f.chmod(0o600)
            def acl(path,rule):
                subprocess.run(["/bin/chmod","+a",rule,str(path)],check=True)
            def strip(path):
                subprocess.run(["/bin/chmod","-N",str(path)],check=True)
            try:
                acl(state,"everyone allow list")
                r=self.key_helper("--create",key)
                self.assertNotEqual(r.returncode,0);self.assertEqual(r.stdout,b"")
                self.assertFalse(key.exists())
                strip(state)
                self.assertEqual(self.key_helper("--create",key).returncode,0)
                acl(key,"everyone allow read")
                self.assertEqual(key.stat().st_mode & 0o777,0o600)
                r=self.key_helper("--read",key)
                self.assertNotEqual(r.returncode,0);self.assertEqual(r.stdout,b"")
                strip(key)
                acl(pack,"everyone allow list")
                with self.assertRaises(ValueError): pair.plugin(pack)
                strip(pack)
                acl(pack/"plugin.wasm","everyone allow read")
                with self.assertRaises(ValueError): pair.plugin(pack)
            finally:
                for path in (key,state,pack/"plugin.wasm",pack):
                    if path.exists(): strip(path)

    def test_paired_plugin_never_allows_group_or_other_access(self):
        with tempfile.TemporaryDirectory() as home:
            p=Path(home).resolve()/"dotfiles";p.mkdir(mode=0o700)
            for name in pair.names:
                f=p/name;f.write_bytes(b"synthetic");f.chmod(0o600)
            pair.plugin(p)
            p.chmod(0o755)
            with self.assertRaises(RuntimeError): pair.plugin(p)
            p.chmod(0o700)
            for name in pair.names:
                f=p/name;f.chmod(0o644)
                with self.assertRaises(RuntimeError): pair.plugin(p)
                f.chmod(0o600)
            pair.plugin(p)


if __name__=="__main__":
    unittest.main()
