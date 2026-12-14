import importlib.util
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

root = Path('/Users/josh/repos/big-pile-of-zig')
spec = importlib.util.spec_from_file_location('zxsh_parity', root / 'scripts/zxsh-parity.py')
parity = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = parity
spec.loader.exec_module(parity)

target = '2c92eebef38921a7177569b86d12e3c5a4bd7936'
path = 'core/tests/test-uu-cat.xsh'
test_id = path + '::test_uu_cat_no_options_big_input'
zxsht = (root / '.work/zig-cache/3c8a122ab5b2e028519f2add88b060136036f28b5b2701fca8df66b51d2b212f/o/5051d3d5c022174e5a32b58e90a9ac5b/zxsht').resolve()
zxsh = zxsht.with_name('zxsh')
tree = parity.TargetTree.at(target)
files = tree.native_files(path)
base = root / '.work/tmp/uu-cat-frontier-probe'
shutil.rmtree(base, ignore_errors=True)
base.mkdir(parents=True)

def run_one(index: int, exact: bool) -> tuple[int, float, str]:
    workdir = base / f'work-{index}-{"exact" if exact else "full"}'
    tools = base / f'path-{index}-{"exact" if exact else "full"}'
    parity.stage(workdir, files)
    tools.mkdir()
    (tools / 'xsht').symlink_to(zxsht)
    (tools / 'xsh').symlink_to(zxsh)
    env = {'PATH': f'{tools}:{parity.SYSTEM_PATH}', 'HOME': str(workdir), 'TMPDIR': str(workdir), 'LANG': 'C.UTF-8', 'LC_ALL': 'C.UTF-8'}
    command = [str(zxsht), 'test', path, '--stop-on-unsupported']
    if exact:
        command = [str(zxsht), 'test', '--stop-on-unsupported', '--exact-id', test_id]
    started = time.monotonic()
    try:
        result = subprocess.run(command, cwd=workdir, env=env, stdin=subprocess.DEVNULL, capture_output=True, timeout=60)
        elapsed = time.monotonic() - started
        text = (result.stdout + result.stderr).decode('utf-8', 'replace')
        return result.returncode, elapsed, text
    except subprocess.TimeoutExpired as e:
        return 124, time.monotonic() - started, ((e.stdout or b'') + (e.stderr or b'')).decode('utf-8', 'replace')
    finally:
        parity.discard(workdir)
        parity.discard(tools)

failures = []
for i in range(20):
    status, elapsed, text = run_one(i, True)
    bad = status != 0 or 'FAILED' in text or '/dev/fd/1: Bad file descriptor' in text
    print(f'exact {i + 1}/20: status {status}, {elapsed:.2f}s, {"bad" if bad else "pass"}', flush=True)
    if bad:
        failures.append((f'exact-{i}', status, text[-3000:]))
for i in range(50):
    status, elapsed, text = run_one(i, False)
    bad = status != 0 or 'FAILED' in text or '/dev/fd/1: Bad file descriptor' in text
    print(f'full {i + 1}/50: status {status}, {elapsed:.2f}s, {"bad" if bad else "pass"}', flush=True)
    if bad:
        failures.append((f'full-{i}', status, text[-3000:]))
print(f'probe failures: {len(failures)}')
for label, status, text in failures:
    print('---', label, status)
    print(text)
raise SystemExit(1 if failures else 0)
