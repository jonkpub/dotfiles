"""Black-box search checks. All file paths and approvals live under a fresh HOME."""
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
WS = ROOT / ".build/workstation"
TEXT = "Projects/atlas"
NAMES = "Projects/public"


def exercise(home):
    env = dict(HOME=str(home), WS=str(WS), PATH=os.environ["PATH"], LC_ALL="C")
    failures = []
    checks = hits = essential = relevant = slots = 0

    def run(*args):
        return subprocess.check_output(args, cwd=home, env=env, text=True,
                                       encoding="utf-8", timeout=30).splitlines()

    def catalog(*args):
        run(ROOT / "bin/workspace-search", *args)

    def put(rel, body=""):
        path = home / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(body, encoding="utf-8")
        os.utime(path, (1700000000, 1700000000))
        return rel

    def check(query, expected=(), distractors=()):
        nonlocal checks, hits, essential, relevant, slots
        checks += 1
        header, *rows = run(WS, "monitor", ROOT, "files", "no", "no", query)
        if not header.startswith(("Indexed search\t", "Saved search\t")) or not rows:
            raise ValueError(f"Unexpected panel for {query}: {header}")
        actual = []
        for row in rows:
            action, title, rel, kind, hint, verb = row.split("\t")
            if len(rows) == 1 and (action, title) == ("files", "No current matches"):
                break
            if not action.startswith("browse-") or title != Path(rel).name:
                raise ValueError(f"Unexpected row for {query}: {row}")
            actual.append(rel)
        wanted = set(expected)
        hits += len(wanted.intersection(actual))
        essential += len(wanted)
        missing = wanted.difference(actual)
        extra = set(actual).difference(wanted, distractors)
        if missing or extra or len(actual) != len(set(actual)):
            failures.append(f"#{checks} {query}: missing={sorted(missing)} "
                            f"unexpected={sorted(extra)} rows={actual}")
        if distractors:
            score = len(wanted.intersection(actual[:5]))
            relevant += score
            slots += 5
            print(f"{query}: P@5={score}/5, candidates returned={len(actual)}")
            if score != 5 or not set(distractors).intersection(actual):
                failures.append(f"{query}: expected five relevant hits and competition: {actual}")

    # Five relevant filenames (exact stem or prefix) vs shorter incidental
    # substrings. Fuzzy also admits non-contiguous matches.
    reports = [put(f"{TEXT}/{name}.md") for name in
               ("orbit", "orbit plan", "orbit notes", "orbit review", "orbital map")]
    noise = [put(f"{NAMES}/{n}orbit.md") for n in range(8)]
    loose = [put(f"{NAMES}/{n}o-r-b-i-t.md") for n in range(6)]
    defs = [put(f"{TEXT}/lib{n}.rs", "fn trace_path() {}") for n in range(5)]
    calls = [put(f"{TEXT}/app{n}.rs", "trace_path();") for n in range(8)]
    put(f"{NAMES}/shadow.rs", "fn trace_path() {}")
    note = put(f"{TEXT}/review/decision.md", "blue heron")
    twin = put(f"{NAMES}/decision.md", "blue heron ambertoken")
    outside = put(f"{TEXT}-copy/outsider.md", "blue heron")
    (home / TEXT / "outsider.md").symlink_to(home / outside)
    put(f"{TEXT}/.hidden/outsider.md", "blue heron")
    shot = put(f"{NAMES}/Screenshots/Screenshot 01.png")
    put(f"{NAMES}/portrait.png")
    put(f"{NAMES}/Screenshot instructions.md")
    put(f"{TEXT}-copy/Screenshot 02.png")
    if sys.platform == "darwin":
        key = "com.apple.metadata:kMDItemIsScreenCapture"
        for rel, attr, flag in [(shot, key, True),
                                (put(f"{NAMES}/illustration.png"), key, False),
                                (put(f"{NAMES}/poster.png"), key + "Copy", True)]:
            run("/usr/bin/xattr", "-wx", attr,
                        plistlib.dumps(flag, fmt=plistlib.FMT_BINARY).hex(), rel)

    catalog("add-text", TEXT)
    catalog("add", NAMES)
    catalog("save", "birds", "text:blue heron")
    catalog("save", "captures", "shots:")
    check("index:ORBIT", reports, noise)
    check("fuzzy:orbit", reports, noise + loose)
    check("symbol:trace_path", defs, calls)
    check("index:decision", [note, twin])
    check("path:atlas/review", [note])
    check("index:outsider")
    check("text:ambertoken")
    check("text:blue heron", [note])
    check("saved:birds", [note])
    check("shots:", [shot])
    # On macOS only the metadata survives; elsewhere retain the directory clue.
    folder = NAMES if sys.platform == "darwin" else f"{NAMES}/Screenshots"
    renamed = f"{folder}/diagram.png"
    (home / shot).rename(home / renamed)
    check("saved:captures")
    catalog("refresh", NAMES)
    check("shots:diagram", [renamed])
    check("saved:captures", [renamed])

    for path, mode in [(home / note, 0), ((home / note).parent, 0o111)]:
        original = path.stat().st_mode & 0o777
        path.chmod(mode)
        try:
            check("index:decision", [twin])
            check("saved:birds")
            catalog("refresh", TEXT)
            check("text:blue heron")
        finally:
            path.chmod(original)
        check("saved:birds")
        catalog("refresh", TEXT)
        check("saved:birds", [note])

    catalog("remove", TEXT)
    check("saved:birds")
    check("index:decision", [twin])
    catalog("add", TEXT)
    check("index:decision", [note, twin])
    check("saved:birds")
    check("symbol:trace_path")
    print(f"{checks} checks; essential recall={hits}/{essential}; "
          f"top-five relevant={relevant}/{slots}; failed checks={len(failures)}")
    if failures:
        raise SystemExit("\n".join(failures))


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        exercise(Path(tmp).resolve())
