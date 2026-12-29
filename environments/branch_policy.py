#!/usr/bin/env python3
"""Plan or create the dev branch of one explicitly named, personally owned GitHub repo."""

import argparse
import json
import re
import subprocess
import sys

STABLE = {"main", "master"}
DEV_REF = "refs/heads/dev"
SHA = re.compile(r"[0-9a-f]{40}")
REPO = re.compile(r"([A-Za-z0-9](?:[A-Za-z0-9-]{0,37}[A-Za-z0-9])?)/([A-Za-z0-9_.-]{1,100})")


class PolicyError(Exception):
    pass


def gh_api(endpoint, method="GET", fields=None):
    # Don't use the current checkout, selected GH_HOST, or a remote URL to
    # infer a target. Never print command output on failure (it may contain
    # private account details). The operator supplies auth via normal gh login.
    args = ["gh", "api", "--hostname", "github.com", "--method", method, endpoint]
    for key, value in (fields or {}).items():
        args.extend(["-f", f"{key}={value}"])
    try:
        result = subprocess.run(args, capture_output=True, text=True, timeout=30, check=True)
        return json.loads(result.stdout)
    except (OSError, subprocess.SubprocessError, ValueError) as exc:
        raise PolicyError("GitHub API unavailable or refused the request; check gh authentication and access") from exc


def as_commit_ref(row, expected):
    if not isinstance(row, dict) or row.get("ref") != expected:
        raise PolicyError("unexpected GitHub ref response")
    obj = row.get("object")
    if not isinstance(obj, dict) or obj.get("type") != "commit" or not isinstance(obj.get("sha"), str) or not SHA.fullmatch(obj["sha"]):
        raise PolicyError("expected a complete commit SHA for the branch")
    return obj["sha"]


def dev_state(api, prefix):
    rows = api(f"{prefix}/git/matching-refs/heads/dev")
    if not isinstance(rows, list) or any(not isinstance(row, dict) or not isinstance(row.get("ref"), str) for row in rows):
        raise PolicyError("unexpected GitHub matching-refs response")
    exact = [row for row in rows if row["ref"] == DEV_REF]
    if len(exact) > 1:
        raise PolicyError("ambiguous dev branch")
    if exact:
        return as_commit_ref(exact[0], DEV_REF)
    if any(row["ref"].startswith(DEV_REF + "/") for row in rows):
        raise PolicyError("dev/ branch namespace is already occupied; refusing to alter it")
    return None


def run(repository, apply=False, expected=None, api=gh_api, emit=print):
    match = REPO.fullmatch(repository)
    if not match or match.group(2) in (".", ".."):
        raise PolicyError("name exactly one GitHub repository as OWNER/REPO")
    if expected is not None and (not apply or not SHA.fullmatch(expected)):
        raise PolicyError("--expect requires --apply and a full lowercase commit SHA")
    owner, _ = match.groups()
    # Explicit naming is the per-repository allowlist. Require the authenticated
    # personal owner, not collaborator, organization access or inherited fork.
    user = api("user")
    if not isinstance(user, dict) or not isinstance(user.get("login"), str) or user["login"].casefold() != owner.casefold():
        raise PolicyError("authenticate gh as the explicitly named repository owner")
    prefix = f"repos/{repository}"
    repo = api(prefix)
    if not isinstance(repo, dict):
        raise PolicyError("unexpected GitHub repository response")
    identity = repo.get("owner")
    if (
        not isinstance(identity, dict)
        or identity.get("type") != "User"
        or not isinstance(identity.get("login"), str)
        or identity["login"].casefold() != owner.casefold()
        or not isinstance(repo.get("full_name"), str)
        or repo["full_name"].casefold() != repository.casefold()
    ):
        raise PolicyError("repository is not owned personally by the authenticated account")
    if any(repo.get(flag) is not False for flag in ("fork", "archived", "disabled")):
        raise PolicyError("fork, archived, disabled or unknown repository state; refusing changes")
    stable = repo.get("default_branch")
    if not isinstance(stable, str) or stable not in STABLE:
        raise PolicyError("default stable branch must already be main or master; refusing to rename it")
    existing = dev_state(api, prefix)
    if existing:
        emit(f"{repository}: dev already exists at {existing}; unchanged")
        return
    # An empty repository has no stable commit, even if default_branch names one.
    tip = as_commit_ref(api(f"{prefix}/git/ref/heads/{stable}"), f"refs/heads/{stable}")
    emit(f"{repository}: create dev from {stable} at {tip}")
    if not apply:
        emit("dry run only; use --apply to create dev (optionally --expect with this SHA)")
        return
    if expected is not None and expected != tip:
        raise PolicyError("stable tip changed since the planned SHA; preview again")
    perms = repo.get("permissions")
    if not isinstance(perms, dict) or perms.get("push") is not True:
        raise PolicyError("GitHub did not confirm push permission")
    # POST creates a ref exclusively; no updates, force, resets, branch renames,
    # changes to the default branch, push of local files, or branch protection.
    # If response is lost or another actor creates dev, reconcile without retry.
    try:
        created = api(f"{prefix}/git/refs", "POST", {"ref": DEV_REF, "sha": tip})
        if as_commit_ref(created, DEV_REF) != tip:
            raise PolicyError("GitHub returned a different created branch tip")
    except PolicyError:
        found = dev_state(api, prefix)
        if found:
            emit(f"{repository}: dev now exists at {found}; creation response uncertain, no further changes")
            if found == tip:
                return
        raise
    found = dev_state(api, prefix)
    if found != tip:
        raise PolicyError("dev creation response received, but exact branch tip not verified; no further changes")
    emit(f"{repository}: dev verified at {found}; {stable} remains the default")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("repository", metavar="OWNER/REPO", help="explicit GitHub target; no bulk discovery")
    parser.add_argument("--apply", action="store_true", help="create the missing remote dev ref")
    parser.add_argument("--expect", metavar="SHA", help="require stable to match a previously planned tip")
    args = parser.parse_args()
    try:
        run(args.repository, args.apply, args.expect)
    except PolicyError as exc:
        print(f"branch policy: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
