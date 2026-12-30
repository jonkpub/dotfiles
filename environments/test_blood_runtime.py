import os
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch

import blood_runtime as runtime


@unittest.skipUnless(sys.platform in {"linux","darwin"}, "native atomic exchange required")
class Activation(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.current = self.root/"blood"
        self.stage = self.root/"stage"
        self.stage.mkdir()
        self.candidate = self.stage/"blood"
        self.fixture(self.current, "0.0.26")
        self.fixture(self.candidate, "0.0.28")
        self.skill = self.root/"skill"
        self.skill.symlink_to(self.current/"share/skill")
        self.project = self.root/"project.blood-version"
        self.project.write_text("0.0.23\n")

    def fixture(self, path, version):
        (path/"share/skill").mkdir(parents=True)
        (path/"share/skill/.version").write_text(version+"\n")
        (path/"blood").write_text('#!/bin/sh\nprintf "blood '+version+' (fixture)\\n"\n')
        (path/"blood").chmod(0o700)

    def test_activation_rollback_and_pinned_project(self):
        slot = runtime.activate(self.current, self.candidate, "0.0.26", "0.0.28")
        shutil.rmtree(self.stage)
        self.assertEqual(runtime.version(self.current), "0.0.28")
        self.assertEqual((self.skill/".version").read_text(), "0.0.28\n")
        self.assertEqual(runtime.version(slot), "0.0.26")
        self.assertEqual(self.project.read_text(), "0.0.23\n")
        with self.assertRaises(ValueError):
            runtime.activate(self.current, slot, "0.0.26", "0.0.28")
        runtime.exchange(self.current, slot)
        self.assertEqual(runtime.version(self.current), "0.0.26")
        self.assertEqual((self.skill/".version").read_text(), "0.0.26\n")
        self.assertEqual(runtime.version(slot), "0.0.28")

    def test_interruption_before_exchange_resumes(self):
        with patch.object(runtime, "exchange", side_effect=OSError("interrupted")):
            with self.assertRaises(OSError):
                runtime.activate(self.current, self.candidate, "0.0.26", "0.0.28")
        self.assertEqual(runtime.version(self.current), "0.0.26")
        self.fixture(self.candidate, "0.0.28")
        slot = runtime.activate(self.current, self.candidate, "0.0.26", "0.0.28")
        self.assertEqual(runtime.version(slot), "0.0.26")

    def test_cooperating_activation_lock_refuses_concurrent_switch(self):
        with runtime.activation_lock(self.current.parent):
            with self.assertRaises(BlockingIOError):
                runtime.activate(self.current,self.candidate,"0.0.26","0.0.28")
        self.assertEqual(runtime.version(self.current),"0.0.26")

    def test_setup_lock_needs_matching_live_descriptor(self):
        with runtime.activation_lock(self.root,".blood-setup.lock") as fd:
            runtime.verify_setup_lock(self.root,fd)
            with self.assertRaises(ValueError):
                runtime.verify_setup_lock(self.root,0)

    def test_conflicting_slot_held(self):
        slot = self.root/"blood-previous.0.0.26"
        self.fixture(slot, "0.0.25")
        with self.assertRaises(ValueError):
            runtime.activate(self.current, self.candidate, "0.0.26", "0.0.28")
        self.assertEqual(runtime.version(self.current), "0.0.26")
        self.assertEqual(runtime.version(slot), "0.0.25")


if __name__ == "__main__":
    unittest.main()
