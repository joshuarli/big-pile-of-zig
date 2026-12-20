"""Offline Linux fleet probes. Rust only unless --compare-zxsh is supplied."""
import argparse
import ctypes
from datetime import datetime, timezone
import hashlib
import json
import math
import os
from pathlib import Path
import re
import select
import signal
from statistics import median
import subprocess
import sys
import tempfile
import time

STUFF = '3bc0b34cddd332c4b0ceaaaa334e0fff2b743068'
BUILDLIB = '57aabfcf3b933e810193cf271f84a95f17e5ae0f'
RUST = '6aa5a740ab1fb218bad6ec161c96edbfda9d99c8'
FIXTURE = 'bpoz-linux-fixtures'
PAIRS = 6
TITLES = json.dumps({'rows': {'acme/demo': [
    {'number': i, 'title': 'messy title' if i % 2 else 'fix: handle empty input', 'url': 'url', 'draft': False}
    for i in range(1, 65)]}, 'errors': {}}).encode()
REPOMOD = {
    'substitute': (['tools', 'substitute', 'ninja', '--json'], b''),
    'missing': (['tools', 'substitute', 'no-such-fleet-tool', '--json'], b''),
    'titles': (['rule', 'titles'], TITLES),
}
CHILD = 'sleep 20 & echo "$!" > child.pid; wait'
CHECKS = {
    'ready': ('test "$PILOT_SELECTED" = "exact bytes" && ! read line', 'passed'),
    'exit7': ('printf hidden; printf hidden >&2; exit 7', 'failed'),
    'timeout': (CHILD, 'timed out'),
    'term': (CHILD, None),
}


interrupted = 0


def stop(signum: int, frame: object) -> None:
    global interrupted
    if interrupted:
        signal.signal(signum, signal.SIG_DFL)
        signal.raise_signal(signum)
    interrupted = signum


def digest(path: Path) -> str:
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def tools(receipt: dict, rust: Path, candidate: Path | None) -> dict:
    if (receipt['mode'] != 'selection' or receipt['class'] != 'qualifying' or
            receipt['execution'] != 'linux-x86-64-fixture:' + FIXTURE or receipt['target'] != RUST):
        raise ValueError('expected a Linux 6aa5a740 selection receipt')
    selected = [('reference', rust, RUST)]
    if candidate is not None:
        source = receipt['bpoz']
        if source['dirty'] or not re.fullmatch('[0-9a-f]{40}', source['revision']) or receipt['candidate']['origin'] != 'build':
            raise ValueError('expected a clean candidate built by the parity gate')
        selected.append(('candidate', candidate, source['revision']))
    result = {}
    for role, path, revision in selected:
        path = path.resolve(strict=True)
        sha = digest(path)
        if sha != receipt[role]['sha256'] or not os.access(path, os.X_OK):
            raise ValueError(f'{role} executable does not match receipt')
        result[role] = dict(path=str(path), sha256=sha, revision=revision, bytes=path.stat().st_size)
    if candidate is not None and result['candidate']['sha256'] == result['reference']['sha256']:
        raise ValueError('candidate and Rust reference are identical')
    return result


def workload(case: str, source: Path, cwd: Path) -> tuple[list[str], bytes]:
    if case in REPOMOD:
        args, data = REPOMOD[case]
        return [str(source / 'stuff/xsh/repomod/cli.xsh'), *args], data
    command = json.dumps(['/bin/sh', '-c', CHECKS[case][0]])
    config = ('[project]\njobs = 1\n[project.env]\nPILOT_SELECTED = "exact bytes"\n'
              '[profiles.alternate]\nchecks = ["child"]\n[checks.child]\n'
              f'command = {command}\nneeds = []\ntimeout = {1 if case == "timeout" else 10}\n')
    (cwd / 'buildlib.toml').write_text(config)
    return [str(source / 'buildlib/src/buildlib/xsh/buildlib.xsh'), '--', 'check', 'alternate', '--json'], b''


def unique_fields(pairs: list[tuple[str, object]]) -> dict:
    fields = dict(pairs)
    if len(fields) != len(pairs):
        raise ValueError('duplicate JSON fields')
    return fields


def comparable(case: str, row: dict) -> str:
    """Keep raw samples. Remove only validated per-invocation report metadata."""
    status = {'missing': 1, 'exit7': 1, 'timeout': 1, 'term': -signal.SIGTERM}.get(case, 0)
    stderr = {'missing': "repomod: no owned substitute for 'no-such-fleet-tool'\n",
              'term': 'buildlib: interrupted; stopping checks\n'}.get(case, '')
    if row['status'] != status or row['stderr'] != stderr or row['problems']:
        raise ValueError('unexpected termination, stderr or lifecycle')
    if case == 'term':
        if row['stdout'] or not row['signaled']:
            raise ValueError('expected interrupted check with no report')
        return ''
    report = json.loads(row['stdout'], object_pairs_hook=unique_fields)
    if case in REPOMOD:
        if case == 'missing' and report != []:
            raise ValueError('unexpected substitute')
        if case == 'substitute' and report != [{'kind': 'package:apk', 'matched': 'ninja', 'producer': 'laputa-systems/gluon'}]:
            raise ValueError('missing expected producer')
        if case == 'titles' and (len(report['acme/demo']) != 32 or any(f['kind'] != 'violation' for f in report['acme/demo'])):
            raise ValueError('unexpected title findings')
        return row['stdout']
    observed = datetime.fromisoformat(report.pop('observed_at'))
    if observed.tzinfo != timezone.utc or not row['started'] - 1 <= observed.timestamp() <= row['ended'] + 1:
        raise ValueError('report timestamp outside run')
    if report['target'].pop('cwd') != row['cwd'] or report['ready'] is not (case == 'ready'):
        raise ValueError('wrong project or readiness')
    item, = report['results']
    if item['name'] != 'child' or item['state'] != ('passed' if case == 'ready' else 'failed'):
        raise ValueError('wrong check identity or state')
    duration = item.pop('duration_seconds')
    if type(duration) not in (int, float) or not math.isfinite(duration) or not 0 <= duration <= row['wall_ns'] / 1e9 + 0.01:
        raise ValueError('invalid check duration')
    if item['evidence'] != CHECKS[case][1] or (case == 'timeout' and duration < 0.99):
        raise ValueError('unexpected check outcome')
    return json.dumps(report, sort_keys=True, allow_nan=False)


def reap_leftovers() -> list[int]:
    # A Linux subreaper adopts orphaned checks even in separate sessions.
    leaked = []
    deadline = time.monotonic() + 2
    while time.monotonic() < deadline:
        try:
            pid, _ = os.waitpid(-1, os.WNOHANG)
        except ChildProcessError:
            return leaked
        if not pid and time.monotonic() < deadline - 1.9:
            time.sleep(0.005)
        elif not pid:
            for child in Path('/proc/thread-self/children').read_text().split():
                try:
                    os.kill(int(child), signal.SIGKILL)
                    leaked.append(int(child))
                except ProcessLookupError:
                    pass
            time.sleep(0.005)
    raise RuntimeError('could not reap descendants')


def prepared_bytes(cwd: Path, expected: set[str]) -> int:
    # Fresh HOME per run. Keep cache writes distinct from project and temporary files.
    total = 0
    for path in (cwd / '.cache/xsh/prepared').glob('*'):
        if not path.is_symlink() and path.is_file() and re.fullmatch(
                r'[a-f0-9]{64}\.(xshexe|(?:cli|whole|manifest|command-\d+)\.xshprep)', path.name):
            expected.update(('.cache', '.cache/xsh', '.cache/xsh/prepared', str(path.relative_to(cwd))))
            total += path.stat().st_size
    return total


def sample(case: str, source: Path, tool: dict, cwd: Path) -> dict:
    cwd.mkdir()
    (cwd / 'tmp').mkdir()
    argv, data = workload(case, source, cwd)
    env = dict(PATH='/usr/local/bin:/usr/bin:/bin', HOME=str(cwd), TMPDIR=str(cwd / 'tmp'),
               LC_ALL='C.UTF-8', REPOMOD_CATALOG=str(source / 'stuff/fleet/catalog.toml'))
    marker = cwd / 'child.pid'
    problems = []
    signaled = False
    with tempfile.TemporaryFile() as stdin, tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        stdin.write(data)
        stdin.seek(0)
        started = time.time()
        start = time.perf_counter_ns()
        proc = subprocess.Popen([tool['path'], *argv], cwd=cwd, env=env, start_new_session=True,
                                stdin=stdin, stdout=out, stderr=err)
        try:
            fd = os.pidfd_open(proc.pid)
            try:
                while True:
                    remaining = 30 - (time.perf_counter_ns() - start) / 1e9
                    if remaining <= 0:
                        problems.append('watchdog expired')
                        proc.kill()
                        break
                    waiting = case == 'term' and not signaled
                    if select.select([fd], [], [], min(0.005, remaining) if waiting else remaining)[0]:
                        break
                    if waiting and marker.exists() and marker.stat().st_size:
                        os.kill(proc.pid, signal.SIGTERM)
                        signaled = True
            finally:
                os.close(fd)
            _, status, usage = os.wait4(proc.pid, 0)
            wall = time.perf_counter_ns() - start
            proc.returncode = os.waitstatus_to_exitcode(status)
        finally:
            if proc.returncode is None:
                proc.kill()
                proc.wait()
            survivors = reap_leftovers()
            if survivors:
                problems.append(f'live descendants after exit: {survivors}')
        ended = time.time()
        out.seek(0)
        err.seek(0)
        stdout, stderr = out.read(1 << 20), err.read(1 << 20)
        if out.read(1) or err.read(1):
            problems.append('output limit exceeded')
    expected = {'tmp'} if case in REPOMOD else {'tmp', 'buildlib.toml'}
    if case in ('timeout', 'term'):
        expected.add('child.pid')
        if not marker.exists() or not marker.read_text().strip().isdigit():
            problems.append('child did not start')
    cache_bytes = prepared_bytes(cwd, expected)
    files = sorted(str(p.relative_to(cwd)) for p in cwd.rglob('*'))
    if files != sorted(expected):
        problems.append(f'unexpected files: {files}')
    return dict(status=proc.returncode, signaled=signaled, problems=problems, files=files, cwd=str(cwd),
                started=started, ended=ended, wall_ns=wall, cpu_ns=round((usage.ru_utime + usage.ru_stime) * 1e9),
                maxrss_bytes=usage.ru_maxrss * 1024, inblock=usage.ru_inblock, oublock=usage.ru_oublock,
                cache_bytes=cache_bytes, stdin_bytes=len(data), stdout=stdout.decode(), stderr=stderr.decode())


def measure(root: Path) -> int:
    if ctypes.CDLL(None).prctl(36, 1, 0, 0, 0) != 0:  # PR_SET_CHILD_SUBREAPER
        raise RuntimeError('Linux child subreaper unavailable')
    meta = json.loads((root / 'inputs.json').read_text())
    if digest(Path(__file__)) != meta['script_sha256']:
        raise ValueError('script changed in fixture')
    roles = meta['tools']
    for tool in roles.values():
        if digest(Path(tool['path'])) != tool['sha256']:
            raise ValueError('executable changed in fixture')
    summary = {}
    differences = []
    with (root / 'samples.jsonl').open('x') as stream:
        for case in (*REPOMOD, *CHECKS):
            rows = {role: [] for role in roles}
            errors = []
            for i in range(PAIRS):
                outputs = []
                for role in list(roles)[::1 if i % 2 == 0 else -1]:
                    if interrupted or (root / 'stop').exists():
                        return 1
                    row = sample(case, root / 'source', roles[role], root / 'work' / f'{case}-{i}-{role}')
                    rows[role].append(row)
                    print(json.dumps(dict(case=case, pair=i, role=role, **row)), file=stream, flush=True)
                    try:
                        outputs.append(comparable(case, row))
                    except (ValueError, TypeError, KeyError) as problem:
                        errors.append(f'{case} {i} {role}: {problem}')
                if len(set(outputs)) > 1:
                    errors.append(f'{case} {i}: different output')
            if errors:
                differences.extend(errors)
                print(errors, file=sys.stderr, flush=True)
                continue
            stats = {role: {k: median(row[k] for row in samples) for k in ('cpu_ns', 'wall_ns', 'maxrss_bytes', 'cache_bytes')}
                     for role, samples in rows.items()}
            if 'candidate' in roles:
                ratios = [z['cpu_ns'] / r['cpu_ns'] for z, r in zip(rows['candidate'], rows['reference'], strict=True)]
                stats['cpu_ratio'] = dict(median=median(ratios), minimum=min(ratios), maximum=max(ratios))
            summary[case] = stats
            print(case, stats, flush=True)
    (root / 'pending.json').write_text(json.dumps(dict(**meta, cases=summary, differences=differences), indent=2) + '\n')
    return int(bool(differences))


def stage(repo: Path, revision: str, destination: Path) -> None:
    destination.mkdir(parents=True)
    with tempfile.TemporaryFile(dir=destination.parent) as archive:
        subprocess.run(['git', '-C', repo, 'archive', revision], stdout=archive, check=True)
        archive.seek(0)
        subprocess.run(['tar', '-xf', '-', '-C', destination], stdin=archive, check=True)


def main() -> int:
    if len(sys.argv) == 3 and sys.argv[1] == '--measure':
        return measure(Path(sys.argv[2]))
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False,
        epilog='Example: python3 -I scripts/zxsh-fleet.py --receipt selection.json --xsh bin/xsh '
               '--stuff ../stuff --buildlib ../buildlib --compare-zxsh bin/zxsh. '
               'Writes .work/tmp receipts. Exit 0 for agreement, 1 for failure, 2 for usage. '
               'Ctrl-C stops after the current sample (130), press twice to force exit.')
    for name, help_text in [('receipt', 'Linux parity selection receipt'), ('xsh', 'Rust executable'),
                            ('stuff', 'Stuff Git repository'), ('buildlib', 'Buildlib Git repository')]:
        parser.add_argument('--' + name, type=Path, required=True, help=help_text)
    parser.add_argument('--compare-zxsh', type=Path, help='also run this experimental candidate')
    args = parser.parse_args(sys.argv[1:] or ['-h'])
    script = Path(__file__).resolve()
    subprocess.run(['git', 'ls-files', '--error-unmatch', script], check=True, stdout=subprocess.DEVNULL)
    subprocess.run(['git', 'diff', '--quiet', 'HEAD', '--', script], check=True)
    revision = subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip()
    selected = tools(json.loads(args.receipt.read_bytes()), args.xsh, args.compare_zxsh)
    scratch = Path('.work/tmp').resolve()
    scratch.mkdir(parents=True, exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix='zxsh-fleet-', dir=scratch))
    print(root, flush=True)
    (root / 'work').mkdir()
    stage(args.stuff, STUFF, root / 'source/stuff')
    if interrupted:
        return 1
    stage(args.buildlib, BUILDLIB, root / 'source/buildlib')
    load = subprocess.run(['perf-gate-ready']).returncode
    if load not in (0, 75):
        raise RuntimeError('cannot establish host load')
    meta = dict(tools=selected, script_revision=revision, script_sha256=digest(script), fixture=FIXTURE,
                stuff=STUFF, buildlib=BUILDLIB, pairs=PAIRS, receipt_sha256=digest(args.receipt), busy=load == 75)
    (root / 'inputs.json').write_text(json.dumps(meta, indent=2) + '\n')
    if interrupted:
        return 1
    with subprocess.Popen(['docker', 'exec', '--user', '1000:1000', '--workdir', Path.cwd(),
                          '--env', 'HOME=/home/compat', FIXTURE, 'python3', '-I', script, '--measure', root], start_new_session=True) as run:
        while run.poll() is None:
            if interrupted:
                (root / 'stop').touch()
                run.wait()
                return 1
            time.sleep(0.1)
    if load == 0 and subprocess.run(['perf-gate-ready', '-1']).returncode:
        raise RuntimeError('discarding measurements due to overlapping load')
    pending = root / 'pending.json'
    if not interrupted and pending.exists():
        pending.replace(root / 'summary.json')
    elif run.returncode == 0:
        raise RuntimeError('missing summary')
    return int(run.returncode != 0)


if __name__ == '__main__':
    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP, signal.SIGQUIT):
        signal.signal(sig, stop)
    try:
        sys.exit(main())
    except (OSError, ValueError, RuntimeError, KeyError, TypeError, subprocess.CalledProcessError) as error:
        if not interrupted:
            print(f'zxsh-fleet: {error}', file=sys.stderr)
        sys.exit(1)
    finally:
        if interrupted:
            print('zxsh-fleet interrupted, retained samples are diagnostic only', file=sys.stderr)
            signal.signal(interrupted, signal.SIG_DFL)
            signal.raise_signal(interrupted)
