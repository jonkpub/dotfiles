"""Measure isolated, end-to-end search latency without touching real indexes."""
import json
import math
import os
from pathlib import Path
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]


def main():
    with tempfile.TemporaryDirectory() as home:
        home = Path(home).resolve()
        data = home / 'Projects' / 'sample'
        data.mkdir(parents=True)
        env = dict(os.environ, HOME=str(home), WS=str(ROOT / '.build/workstation'))
        for i in range(500):
            (data / f'entry-{i}.md').write_text(f'sample{i} data')
        cmd = [str(ROOT / 'bin/workspace-search')]
        query = [env['WS'], 'monitor', str(ROOT), 'files', 'no', 'no']

        def run(args):
            return subprocess.check_output(args, env=env, text=True, cwd=data)

        start = time.monotonic()
        run(cmd + ['add-text', 'Projects/sample'])
        report = {'index_ms': round(1000 * (time.monotonic() - start)), 'files': 500}
        for kind, term in [('filename', 'index:entry-'), ('content', 'text:sample')]:
            times = []
            for i in range(31):
                n = 410 + i
                start = time.monotonic()
                rows = run(query + [term + str(n)])
                if f'entry-{n}.md' not in rows:
                    raise RuntimeError('Missing expected result')
                if i:
                    times.append((time.monotonic() - start) * 1000)
            report[kind + '_p95_ms'] = round(sorted(times)[math.ceil(.95 * len(times)) - 1], 2)
        # Larger scopes can defer background work under pressure. Time a
        # separate small scope, keeping the 500-file query corpus unchanged.
        data = home / 'Projects' / 'events'
        data.mkdir()
        run(cmd + ['add-text', 'Projects/events'])
        report['event_scope_files'] = 1
        with subprocess.Popen(cmd + ['watch', 'Projects/events'], cwd=data, env=env,
                              stdout=subprocess.PIPE, start_new_session=True) as watcher:
            try:
                import select
                if not select.select([watcher.stdout], [], [], 10)[0] or not watcher.stdout.readline():
                    raise RuntimeError('Watcher did not start')
                start = time.monotonic()
                (data / 'change.md').write_text('freshmarker')
                while 'change.md' not in run(query + ['text:freshmarker']):
                    if time.monotonic() - start > 12:
                        raise RuntimeError('Change not visible after 12 seconds')
                    time.sleep(.05)
                report['change_ms'] = round((time.monotonic() - start) * 1000)
            finally:
                watcher.terminate()
        print(json.dumps(report))


if __name__ == '__main__':
    main()
