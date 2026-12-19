"""Smoke-test the staged Windows workshop without a system Python or Node on PATH."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def check(bundle):
    tools = bundle.resolve() / 'tools'
    worker = tools / 'idea' / 'worker.py'
    with tempfile.TemporaryDirectory(prefix='Plana 工坊 ') as folder:
        data = Path(folder) / '新建 工作区'
        env = dict(os.environ, PATH='', PYTHONHOME=folder, PYTHONPATH=folder)

        def ask(*requests):
            payload = b''.join(
                json.dumps(dict(req, id=i)).encode() + b'\n'
                for i, req in enumerate(requests)
            )
            result = subprocess.run(
                [tools / 'python' / 'pythonw.exe', '-B', '-X', 'utf8', '-u',
                 worker, '--data-dir', data],
                input=payload, capture_output=True, cwd=worker.parent, env=env,
                timeout=90,
            )
            replies = [json.loads(line) for line in result.stdout.splitlines()]
            if result.returncode or len(replies) != len(requests):
                raise RuntimeError((result.returncode, result.stderr.decode('utf-8', 'replace')))
            for i, reply in enumerate(replies):
                if reply.get('id') != i or 'value' not in reply:
                    raise RuntimeError(reply.get('error', 'Unexpected workshop response'))
            return [reply['value'] for reply in replies]

        catalog, state, stars = ask(
            {'path': 'ideas/builtin'}, {'path': 'manual/state'},
            {'path': 'constellation/options', 'body': {}},
        )
        if not catalog['total'] or 'options' not in stars:
            raise RuntimeError('Missing starter catalog or star options')
        dealt, = ask({'path': 'manual/deal', 'body': {
            'useOC': False, 'revision': state['revision'],
        }})
        saved, = ask({'path': 'manual/state'})
        if len(dealt['cards']) != 6 or saved['cards'] != dealt['cards']:
            raise RuntimeError('Manual draw was not restored after worker restart')
        print(f"PASS: PATH empty, {catalog['total']} materials, 6 cards, restart, star settings")


if __name__ == '__main__':
    check(Path(sys.argv[1]))
