import unittest
from unittest.mock import patch
from urllib.parse import quote
import subprocess
import json
import os
from pathlib import Path
import shutil
import tempfile

from branch_policy import DEV_REF, PolicyError, gh_api, run

REPO = "owner/project"
PREFIX = f"repos/{REPO}"
TIP = "1" * 40
OTHER = "2" * 40


def ref(name, sha=TIP):
    return {"ref": f"refs/heads/{name}", "object": {"sha": sha, "type": "commit"}}


class Fixture:
    def __init__(self, stable="main"):
        self.repo = {"full_name": REPO, "owner": {"login": "owner", "type": "User"},
                     "fork": False, "archived": False, "disabled": False,
                     "default_branch": stable, "permissions": {"push": True}}
        self.user = {"login": "owner"}
        self.rows = []
        self.tip = TIP
        self.calls = []
        self.post_error = False
        self.post_race = None
        self.empty = False
        self.output = []

    def api(self, endpoint, method="GET", fields=None):
        self.calls.append((endpoint, method, fields))
        if endpoint == "user" and method == "GET":
            return self.user
        if endpoint == PREFIX and method == "GET":
            return self.repo
        if endpoint == f"{PREFIX}/git/matching-refs/heads/dev" and method == "GET":
            return list(self.rows) if isinstance(self.rows, list) else self.rows
        if endpoint == f"{PREFIX}/git/ref/heads/{quote(self.repo['default_branch'], safe='/')}" and method == "GET":
            if self.empty:
                raise PolicyError("empty")
            return ref(self.repo["default_branch"], self.tip)
        if endpoint == f"{PREFIX}/git/refs" and method == "POST":
            if any(row["ref"] == DEV_REF for row in self.rows):
                raise AssertionError("attempt to modify existing dev")
            assert fields == {"ref": DEV_REF, "sha": self.tip}
            if self.post_race:
                self.rows.append(ref("dev", self.post_race))
                raise PolicyError("raced creation")
            if self.post_error:
                raise PolicyError("write refused")
            self.rows.append(ref("dev", self.tip))
            return self.rows[-1]
        raise AssertionError(f"unexpected API call: {endpoint}, {method}")

    def run(self, apply=False, expected=None, repo=REPO, base=None):
        return run(repo, apply, expected, base, api=self.api, emit=self.output.append)

    def writes(self):
        return [row for row in self.calls if row[1] != "GET"]


class BranchPolicyTests(unittest.TestCase):
    def test_preview_is_read_only_for_main_and_master(self):
        for stable in ("main", "master"):
            with self.subTest(stable=stable):
                f = Fixture(stable)
                f.run()
                self.assertEqual(f.writes(), [])
                self.assertEqual(f.rows, [])
                self.assertIn(f"create dev from {stable} at {TIP}", f.output[0])
                self.assertIn("dry run", f.output[-1])

    def test_create_once_and_verify(self):
        for stable in ("main", "master"):
            with self.subTest(stable=stable):
                f = Fixture(stable)
                f.run(True, TIP)
                self.assertEqual(f.writes(), [(f"{PREFIX}/git/refs", "POST", {"ref": DEV_REF, "sha": TIP})])
                self.assertEqual(f.rows, [ref("dev")])
                self.assertEqual(f.calls[-1][0], f"{PREFIX}/git/matching-refs/heads/dev")
                self.assertIn("no default branch change requested", f.output[-1])
                f.run(True)
                self.assertEqual(len(f.writes()), 1)

    def test_existing_dev_never_advanced(self):
        f = Fixture()
        f.rows = [ref("dev", OTHER)]
        f.run(True)
        self.assertEqual(f.rows, [ref("dev", OTHER)])
        self.assertEqual(f.writes(), [])
        self.assertIn("unchanged", f.output[-1])

    def test_only_exact_ref_matches_dev(self):
        f = Fixture()
        f.rows = [ref("development", OTHER)]
        f.run(True)
        self.assertEqual(f.rows, [ref("development", OTHER), ref("dev")])

    def test_occupied_namespace_refused(self):
        f = Fixture()
        f.rows = [ref("dev/feature")]
        with self.assertRaisesRegex(PolicyError, "namespace"):
            f.run(True)
        self.assertEqual(f.writes(), [])

    def test_wrong_authenticated_account_no_repository_lookup(self):
        f = Fixture()
        f.user = {"login": "other"}
        with self.assertRaisesRegex(PolicyError, "owner"):
            f.run(True)
        self.assertEqual(f.calls, [("user", "GET", None)])

    def test_unowned_or_redirected_repo_refused(self):
        for change in (
            {"owner": {"login": "owner", "type": "Organization"}},
            {"owner": {"login": "other", "type": "User"}},
            {"full_name": "owner/renamed"},
        ):
            with self.subTest(change=change):
                f = Fixture()
                f.repo.update(change)
                with self.assertRaisesRegex(PolicyError, "owned personally"):
                    f.run(True)
                self.assertEqual(f.writes(), [])

    def test_unavailable_repo_refused(self):
        for flag in ("fork", "archived", "disabled"):
            for value in (True, None):
                with self.subTest(flag=flag, value=value):
                    f = Fixture()
                    f.repo[flag] = value
                    with self.assertRaises(PolicyError):
                        f.run(True)
                    self.assertEqual(f.writes(), [])

    def test_nonstandard_default_requires_explicit_base_and_pinned_sha(self):
        for stable in ("lilybranch", "feature/coastal-learning-world", "integration/aurora", "integration/multi-game"):
            with self.subTest(stable=stable):
                f = Fixture(stable)
                with self.assertRaisesRegex(PolicyError, "nonstandard default"):
                    f.run()
                with self.assertRaisesRegex(PolicyError, "nonstandard default"):
                    f.run(True)
                with self.assertRaisesRegex(PolicyError, "exact default"):
                    f.run(True, TIP, base="other")
                with self.assertRaisesRegex(PolicyError, "requires --expect"):
                    f.run(True, base=stable)
                with self.assertRaisesRegex(PolicyError, "stable tip changed"):
                    f.run(True, OTHER, base=stable)
                f.run(base=stable)
                self.assertIn(f"create dev from {stable} at {TIP}", f.output[-2])
                self.assertEqual(f.writes(), [])
                f.run(True, TIP, base=stable)
                self.assertEqual(f.rows, [ref("dev")])
                self.assertEqual(len(f.writes()), 1)
                self.assertIn("no default branch change requested", f.output[-1])

    def test_existing_dev_reported_even_when_default_is_nonstandard(self):
        for stable in ("integration/aurora", "dev", None):
            with self.subTest(stable=stable):
                f = Fixture(stable)
                f.rows = [ref("dev", OTHER)]
                f.run(True)
                self.assertEqual(f.rows, [ref("dev", OTHER)])
                self.assertEqual(f.writes(), [])
                self.assertIn("unchanged", f.output[-1])

    def test_nonstandard_default_url_ref_escaped_safely(self):
        f = Fixture("integration/feature#5")
        f.run(True, TIP, base="integration/feature#5")
        self.assertIn((f"{PREFIX}/git/ref/heads/integration/feature%235", "GET", None), f.calls)
        self.assertEqual(f.rows, [ref("dev")])

    def test_invalid_default_or_base_refused(self):
        for branch in ("", "x/?query", "x/../trunk", "x/.git", "x//y", "x.lock",
                       "-x", "x@{y", "x y", "x\ny", "x\\y"):
            with self.subTest(branch=branch):
                f = Fixture(branch)
                with self.assertRaises(PolicyError):
                    f.run(True, TIP, base=branch)
                self.assertEqual(f.calls, [])
        f = Fixture("x/../trunk")
        with self.assertRaisesRegex(PolicyError, "valid default branch"):
            f.run(True)
        self.assertEqual(f.writes(), [])

    def test_empty_refused(self):
        f = Fixture()
        f.empty = True
        with self.assertRaises(PolicyError):
            f.run(True)
        self.assertEqual(f.writes(), [])

    def test_stale_preview_and_missing_write_permission_refused(self):
        f = Fixture()
        with self.assertRaisesRegex(PolicyError, "stable tip changed"):
            f.run(True, OTHER)
        self.assertEqual(f.writes(), [])
        f.repo["permissions"] = {"push": False}
        with self.assertRaisesRegex(PolicyError, "push permission"):
            f.run(True)
        self.assertEqual(f.writes(), [])

    def test_conflicting_race_refused_without_retry(self):
        f = Fixture()
        f.post_race = OTHER
        with self.assertRaises(PolicyError):
            f.run(True)
        self.assertEqual(f.rows, [ref("dev", OTHER)])
        self.assertEqual(len(f.writes()), 1)
        self.assertIn("no further changes", f.output[-1])

    def test_matching_race_reported_as_uncertain_not_created(self):
        f = Fixture()
        f.post_race = TIP
        f.run(True)
        self.assertEqual(len(f.writes()), 1)
        self.assertIn("response uncertain", f.output[-1])
        self.assertNotIn("verified", f.output[-1])

    def test_refused_post_no_retries(self):
        f = Fixture()
        f.post_error = True
        with self.assertRaises(PolicyError):
            f.run(True)
        self.assertEqual(len(f.writes()), 1)
        self.assertEqual(f.rows, [])

    def test_invalid_inputs_never_call_api(self):
        for target in ("owner", "https://github.com/owner/project", "owner/..", "owner/a/b",
                       "owner/a?token=leak", "owner/project\n", "../repo", "owner/foo%2fbar"):
            with self.subTest(target=target):
                f = Fixture()
                with self.assertRaises(PolicyError):
                    f.run(True, repo=target)
                self.assertEqual(f.calls, [])
        for apply, sha in ((False, TIP), (True, "short")):
            f = Fixture()
            with self.assertRaises(PolicyError):
                f.run(apply, sha)
            self.assertEqual(f.calls, [])

    def test_malformed_refs_refused(self):
        for rows in ([{"ref": DEV_REF}], [ref("dev"), ref("dev")], {}, [None]):
            f = Fixture()
            f.rows = rows
            with self.assertRaises(PolicyError):
                f.run(True)
            self.assertEqual(f.writes(), [])
        f = Fixture()
        f.tip = "not-a-commit"
        with self.assertRaises(PolicyError):
            f.run(True)
        self.assertEqual(f.writes(), [])

    @unittest.skipUnless(shutil.which("zsh"), "workspace requires zsh")
    def test_workspace_entry_point_with_disposable_mock_github(self):
        # Exercise the installed entry point and its actual child process.
        # The fake gh stores state only inside a disposable HOME.
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            bin_dir = home / ".local/bin"
            bin_dir.mkdir(parents=True)
            fake = bin_dir / "gh"
            fake.write_text('''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
path = Path(os.environ["HOME"]) / "fake-state.json"
args = sys.argv[1:]
assert args[:4] == ["api", "--hostname", "github.com", "--method"]
method, endpoint = args[4:6]
state = json.loads(path.read_text()) if path.exists() else []
tip = "1" * 40
dev = {"ref": "refs/heads/dev", "object": {"sha": tip, "type": "commit"}}
if method == "GET" and endpoint == "user":
    result = {"login": "owner"}
elif method == "GET" and endpoint == "repos/owner/project":
    result = {"owner": {"login": "owner", "type": "User"}, "full_name": "owner/project",
              "default_branch": "master", "fork": False, "archived": False,
              "disabled": False, "permissions": {"push": True}}
elif method == "GET" and endpoint == "repos/owner/project/git/matching-refs/heads/dev":
    result = state
elif method == "GET" and endpoint == "repos/owner/project/git/ref/heads/master":
    result = {"ref": "refs/heads/master", "object": {"sha": tip, "type": "commit"}}
elif method == "POST" and endpoint == "repos/owner/project/git/refs":
    assert not state and args[6:] == ["-f", "ref=refs/heads/dev", "-f", "sha=" + tip]
    path.write_text(json.dumps([dev]))
    result = dev
else:
    raise RuntimeError("unexpected endpoint")
print(json.dumps(result))
''')
            fake.chmod(0o700)
            workspace = Path(__file__).resolve().parent.parent / "bin/workspace"
            env = dict(os.environ, HOME=directory)
            command = [str(workspace), "branches", REPO]
            preview = subprocess.run(command, env=env, capture_output=True, text=True, check=True)
            self.assertIn("dry run only", preview.stdout)
            self.assertFalse((home / "fake-state.json").exists())
            applied = subprocess.run(command + ["--apply", "--expect", TIP], env=env,
                                     capture_output=True, text=True, check=True)
            self.assertIn("dev verified", applied.stdout)
            self.assertEqual(json.loads((home / "fake-state.json").read_text()), [ref("dev")])
            repeated = subprocess.run(command + ["--apply"], env=env, capture_output=True, text=True, check=True)
            self.assertIn("unchanged", repeated.stdout)

    @patch("branch_policy.subprocess.run")
    def test_api_cli_pins_github_and_uses_no_shell(self, mock):
        mock.return_value = subprocess.CompletedProcess([], 0, stdout=json.dumps({"ok": True}))
        self.assertEqual(gh_api("repos/owner/project/git/refs", "POST", {"ref": DEV_REF, "sha": TIP}), {"ok": True})
        mock.assert_called_once_with(
            ["gh", "api", "--hostname", "github.com", "--method", "POST",
             "repos/owner/project/git/refs", "-f", f"ref={DEV_REF}", "-f", f"sha={TIP}"],
            capture_output=True, text=True, timeout=30, check=True,
        )

    @patch("branch_policy.subprocess.run")
    def test_cli_error_reports_without_leaking_output(self, mock):
        mock.side_effect = subprocess.CalledProcessError(1, ["gh"], output="private", stderr="secret-example")
        with self.assertRaises(PolicyError) as caught:
            gh_api("user")
        self.assertNotIn("secret-example", str(caught.exception))


if __name__ == "__main__":
    unittest.main()
