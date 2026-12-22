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
import resource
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
# The published Linux x86-64 binary nearest to RUST, built and linked for Crabc instead of musl.
# It is two commits later. They change only Lean proof sources, so the runtime sources are those of RUST.
SHIPPED = 'dfc8c4a906ce7ef5a8575ebd26a29bc8726ed4fd'
SHIPPED_SHA256 = '633c29623823c9d6b1305822936ba70320eb9750541f63ce6d946d18d26d26b2'
FIXTURE = 'bpoz-linux-fixtures'
PAIRS = 6
DIST_TARGET = 'x86_64-unknown-linux-musl'
DIST_RUSTFLAGS = (
    '-Zlocation-detail=none -Zunstable-options -Cpanic=immediate-abort '
    '-C target-cpu=x86-64-v3 -C target-feature=+crt-static '
    '-C link-arg=--defsym=__isoc23_sscanf=sscanf -C link-arg=--defsym=__isoc23_strtol=strtol '
    '-C link-arg=--build-id=sha1'
)
DIST_ARGS = [
    'cargo', 'build', '--locked', '--profile', 'dist', '-Z', 'build-std=std', '--target', DIST_TARGET,
    '-p', 'xsh', '-p', 'xshi', '--no-default-features', '--features', 'xsh/net xsh/ssh xsh/tools xsh/allocator-bun',
    '--bin', 'xsh', '--bin', 'xshi',
]
WARM_CASES = ('workflows', 'languages', 'paths', 'aggregate')
# ZXSH stores a program with commands as the whole program, its interface and the command that ran.
ZXSH_ENTRIES = dict(workflows=3, languages=3, paths=1, aggregate=1)
# Launches that share one fresh home, in order. Only MEASURED launches enter the figures.
# The -promote launches are setup, and the -profile launches attribute ZXSH stages.
CACHE_HOMES = (
    ('rust-cold', 'rust-promote', 'rust-warm'),
    ('zxsh-off', 'zxsh-off-profile'),
    ('zxsh-fill', 'zxsh-warm', 'zxsh-warm-profile'),
    ('zxsh-fill-profile',),
    ('shipped-cold', 'shipped-promote', 'shipped-warm'),
)
PROBE_HOMES = (('reference',), ('candidate',), ('shipped',))
MEASURED = ('rust-cold', 'rust-warm', 'zxsh-off', 'zxsh-fill', 'zxsh-warm', 'reference', 'candidate',
            'shipped-cold', 'shipped-warm', 'shipped')
RATIOS = (('zxsh-off', 'rust-cold'), ('zxsh-fill', 'rust-cold'), ('zxsh-off', 'rust-warm'),
          ('zxsh-warm', 'rust-warm'), ('zxsh-warm', 'zxsh-off'), ('candidate', 'reference'),
          ('shipped-cold', 'rust-cold'), ('shipped-warm', 'rust-warm'), ('shipped', 'reference'),
          ('zxsh-off', 'shipped-cold'), ('zxsh-fill', 'shipped-cold'), ('zxsh-off', 'shipped-warm'),
          ('zxsh-warm', 'shipped-warm'), ('candidate', 'shipped'))
ACTION_FILES = [
    *[f'.github/workflows/{job}.yml' for job in ('ci', 'lint', 'release', 'setup')],
    *[f'{action}/action.yml' for action in ('ci-filter', 'forge-restore', 'forge-save', 'kache-restore',
                                          'kache-save', 'release-gate', 'setup')],
]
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


def production_tool(path: Path, build: dict, receipt: dict) -> dict:
    path = path.resolve(strict=True)
    locked = receipt['reference']['provenance']['build']['cargo_lock_sha256']
    argv = build['argv']
    if (build['xsh_commit'] != RUST or build['target'] != DIST_TARGET or build['profile'] != 'dist'
            or build['libc'] != 'musl' or build['cflags'] != '-march=x86-64-v3' or build['rustflags'] != DIST_RUSTFLAGS
            or not re.fullmatch('[0-9a-f]{64}', locked) or build['cargo_lock_sha256'] != locked
            or not isinstance(build['rustc'], str) or not build['rustc'].strip()
            or not isinstance(argv, list) or not all(isinstance(arg, str) for arg in argv)
            or [arg for arg in argv if not re.fullmatch(r'-j[1-9]\d*|--offline', arg)] != DIST_ARGS):
        raise ValueError('expected a locked Linux dist build at the parity Rust revision')
    sha = digest(path)
    if (not os.access(path, os.X_OK) or sha != build['sha256'] or sha == receipt['reference']['sha256']
            or sha == receipt.get('candidate', {}).get('sha256')):
        raise ValueError('expected a distinct Rust dist executable matching its receipt')
    return dict(path=str(path), sha256=sha, revision=RUST, bytes=path.stat().st_size, build=build)


def shipped_tool(path: Path) -> dict:
    path = path.resolve(strict=True)
    if digest(path) != SHIPPED_SHA256:
        raise ValueError(f'expected the Linux x86-64 executable of XSH release-{SHIPPED}')
    if not os.access(path, os.X_OK):
        raise ValueError(f'{path} is not executable')
    return dict(path=str(path), sha256=SHIPPED_SHA256, revision=SHIPPED, bytes=path.stat().st_size)


def workload(case: str, source: Path, cwd: Path) -> tuple[list[str], bytes]:
    buildlib = source / 'buildlib'
    cli = str(source / 'stuff/xsh/repomod/cli.xsh')
    if case == 'workflows':
        request = dict(operation='files', checkout=str(buildlib), repository='laputa-systems/buildlib',
                       fork=False, changed=[])
        return [cli, 'rule', 'workflows'], json.dumps(request).encode()
    if case == 'languages':
        return [cli, 'rule', 'check', '--rule', 'language-tags', '--repository', 'laputa-systems/buildlib',
                '--checkout', str(buildlib), '--tag', 'python'], b''
    if case in ('paths', 'aggregate'):
        args = ['paths', str(buildlib / 'ci-filter/example-table.txt'), 'TODO.md'] if case == 'paths' else ['aggregate']
        return [str(buildlib / 'src/buildlib/xsh/ci_filter.xsh'), '--', *args], b''
    if case in REPOMOD:
        args, data = REPOMOD[case]
        return [cli, *args], data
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
    status = {'missing': 1, 'exit7': 1, 'timeout': 1, 'term': -signal.SIGTERM, 'aggregate': 1}.get(case, 0)
    stderr = {'missing': "repomod: no owned substitute for 'no-such-fleet-tool'\n",
              'term': 'buildlib: interrupted; stopping checks\n', 'aggregate': 'not ok: ci-filter failure\n'}.get(case, '')
    if row['status'] != status or row['stderr'] != stderr or row['problems']:
        raise ValueError('unexpected termination, stderr or lifecycle')
    if case == 'term':
        if row['stdout'] or not row['signaled']:
            raise ValueError('expected interrupted check with no report')
        return ''
    if case in ('paths', 'aggregate'):
        if row['stdout'] != ('code=false\ngroups={"code":false}\n' if case == 'paths' else ''):
            raise ValueError('wrong CI action output')
        return row['stdout']
    report = json.loads(row['stdout'], object_pairs_hook=unique_fields)
    if case == 'workflows':
        if report != dict(paths=ACTION_FILES, problems=[]):
            raise ValueError('unexpected workflow inventory')
        return row['stdout']
    if case == 'languages':
        finding, = report
        if (finding['rule'] != 'language-tags' or finding['repository'] != 'laputa-systems/buildlib' or
                finding['message'] != 'XSH source is present but the catalog has no xsh tag'):
            raise ValueError('unexpected language findings')
        return row['stdout']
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


def role_of(launch: str) -> str:
    if launch.startswith('shipped'):
        return 'shipped'
    return 'candidate' if launch.startswith(('zxsh-', 'candidate')) else 'reference'


def cache_env(launch: str, record: Path) -> dict[str, str]:
    """Rust caches by default and reads a relative XSH_PREPARED_CACHE as off.
    ZXSH caches only when that is on, and never when a Rust receipt is requested."""
    if launch.startswith(('rust-', 'shipped-')):
        return dict(XSH_PREPARED_CACHE_RECEIPT=str(record))
    env = dict(XSH_PREPARED_CACHE='on') if launch.startswith(('zxsh-fill', 'zxsh-warm')) else {}
    if launch.endswith('-profile'):
        env['ZXSH_PREP_PROFILE_FILE'] = str(record)
    return env


def prepared_files(cwd: Path, launch: str) -> dict[str, list[int]]:
    """Cache files this launch may leave behind. Any other file stays a side-effect failure."""
    if launch.startswith(('zxsh-fill', 'zxsh-warm')):
        area, names = '.cache/zxsh/prepared', r'[a-f0-9]{64}\.zxshprep|\.exe-id-v1'
    elif role_of(launch) != 'candidate':
        area, names = '.cache/xsh/prepared', r'[a-f0-9]{64}\.(xshexe|(?:cli|whole|manifest|command-\d+)\.xshprep)'
    else:
        return {}
    result = {}
    for path in sorted((cwd / area).glob('*')):
        if not path.is_symlink() and path.is_file() and re.fullmatch(names, path.name):
            info = path.stat()
            result[str(path.relative_to(cwd))] = [info.st_size, info.st_ino, info.st_mtime_ns]
    return result


def check_rust_cache(row: dict, launch: str) -> None:
    receipt = row['cache_record']
    if (not isinstance(receipt, dict) or receipt['receipt'] != 'xsh-prepared-cache' or receipt['version'] != 1 or
            receipt['pid'] != row['pid'] or receipt['policy'] != 'default' or receipt.get('canceled') or
            row['cache_bytes'] <= 0):
        raise ValueError('missing or invalid Rust prepared cache receipt')
    state = launch.split('-')[1]
    entries = [receipt['entry'], *receipt.get('preparations', [])]
    for entry in entries:
        if state == 'cold':
            if entry['lookup'] != 'miss' or entry['store'] != 'stored':
                raise ValueError('expected a cold Rust cache fill')
        elif entry['lookup'] != 'hit' or entry['proof'] != ('promoted' if state == 'promote' else 'trusted'):
            raise ValueError('expected a Rust prepared cache hit')
    if state != 'cold' and (any(receipt['modules'][k] for k in ('disabled', 'miss', 'rejected')) or receipt['units']['built']):
        raise ValueError('a warm Rust launch prepared a loaded module')


def check_zxsh_cache(case: str, row: dict, launch: str) -> None:
    """ZXSH has no per-process receipt. A miss republishes its entries by rename, so entries
    with the same inode and mtime were not refilled. The profiled launch that follows in the
    same home must then report the hit and its verification."""
    before, after = row['cache_before'], row['cache_files']
    state = launch.removeprefix('zxsh-').removesuffix('-profile')
    if state == 'off':
        if before or after:
            raise ValueError('expected no ZXSH prepared cache')
    elif sorted(Path(name).suffix for name in after) != ['', *['.zxshprep'] * ZXSH_ENTRIES[case]]:
        raise ValueError(f'expected {ZXSH_ENTRIES[case]} ZXSH prepared entries and the executable identity')
    elif state == 'fill' and before:
        raise ValueError('expected a fresh ZXSH cache fill')
    elif state == 'warm' and before != after:
        raise ValueError('a ZXSH prepared entry was refilled')
    if launch.endswith('-profile'):
        profile = row['cache_record']
        status = dict(off='disabled', fill='miss', warm='hit')[state]
        if not isinstance(profile, dict) or profile['cache_status'] != status or profile['verify_cpu_ns'] <= 0:
            raise ValueError(f'expected a verified ZXSH launch with cache status {status}')
        prepared = profile['parse_cpu_ns'] or profile['check_cpu_ns'] or profile['lower_cpu_ns']
        if state == 'warm' and (profile['cache_decode_cpu_ns'] <= 0 or prepared):
            raise ValueError('expected ZXSH to decode a prepared entry and prepare nothing')


def sample(case: str, source: Path, tool: dict, cwd: Path, launch: str) -> dict:
    if not cwd.exists():
        cwd.mkdir()
        (cwd / 'tmp').mkdir()
    argv, data = workload(case, source, cwd)
    env = dict(PATH='/usr/local/bin:/usr/bin:/bin', HOME=str(cwd), TMPDIR=str(cwd / 'tmp'),
               LC_ALL='C.UTF-8', REPOMOD_CATALOG=str(source / 'stuff/fleet/catalog.toml'))
    record = cwd.with_name(f'{cwd.name}-{launch}.json')
    env.update(cache_env(launch, record))
    cache_before = prepared_files(cwd, launch)
    if case == 'aggregate':
        env['CI_NEEDS'] = '{"ci-filter":{"result":"failure"}}'
    marker = cwd / 'child.pid'
    problems = []
    signaled = False
    with tempfile.TemporaryFile() as stdin, tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        stdin.write(data)
        stdin.seek(0)
        # Linux carries the forking process's peak across exec, so this is a floor on the child's reading.
        launcher_rss = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss * 1024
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
    expected = {'tmp', 'buildlib.toml'} if case in CHECKS else {'tmp'}
    if case in ('timeout', 'term'):
        expected.add('child.pid')
        if not marker.exists() or not marker.read_text().strip().isdigit():
            problems.append('child did not start')
    cache_files = prepared_files(cwd, launch)
    for name in cache_files:
        expected.update([name, *(str(parent) for parent in Path(name).parents if parent != Path('.'))])
    files = sorted(str(p.relative_to(cwd)) for p in cwd.rglob('*'))
    if files != sorted(expected):
        problems.append(f'unexpected files: {files}')
    cache_record = json.loads(record.read_bytes(), object_pairs_hook=unique_fields) if record.exists() else None
    return dict(status=proc.returncode, signaled=signaled, problems=problems, files=files, cwd=str(cwd),
                pid=proc.pid, cache_record=cache_record, cache_before=cache_before, cache_files=cache_files,
                started=started, ended=ended, wall_ns=wall, cpu_ns=round((usage.ru_utime + usage.ru_stime) * 1e9),
                maxrss_bytes=usage.ru_maxrss * 1024, launcher_maxrss_bytes=launcher_rss, inblock=usage.ru_inblock, oublock=usage.ru_oublock,
                cache_bytes=sum(info[0] for info in cache_files.values()), stdin_bytes=len(data), stdout=stdout.decode(), stderr=stderr.decode())


def spread(values: list) -> dict:
    return dict(median=median(values), minimum=min(values), maximum=max(values))


def cpu_ratios(rows: dict) -> dict:
    return {f'{top}/{base}': spread([a['cpu_ns'] / b['cpu_ns'] for a, b in zip(rows[top], rows[base], strict=True)])
            for top, base in RATIOS if top in rows and base in rows}


def throughput(rows: dict) -> dict:
    """A pair contains one measured launch of each repeated operation, excluding setup and profiling."""
    result = {}
    for launch, samples in rows.items():
        cpu = sum(row['cpu_ns'] for row in samples)
        wall = sum(row['wall_ns'] for row in samples)
        count = len(samples) * len(WARM_CASES)
        result[launch] = dict(invocations=count, cpu_ns=cpu, wall_ns=wall,
                              per_cpu_second=count * 1e9 / cpu, per_wall_second=count * 1e9 / wall)
    return dict(result, cpu_ratios=cpu_ratios(rows))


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
    production = 'production_receipt_sha256' in meta
    totals = {}
    with (root / 'samples.jsonl').open('x') as stream:
        for case in (*(WARM_CASES if production else REPOMOD), *CHECKS):
            homes = [home for home in (CACHE_HOMES if case in WARM_CASES else PROBE_HOMES) if role_of(home[0]) in roles]
            rows = {launch: [] for home in homes for launch in home}
            errors = []
            for i in range(PAIRS):
                outputs = {}
                for home in homes[::1 if i % 2 == 0 else -1]:
                    for launch in home:
                        if interrupted or (root / 'stop').exists():
                            return 1
                        role = role_of(launch)
                        row = sample(case, root / 'source', roles[role], root / 'work' / f'{case}-{i}-{home[0]}', launch)
                        rows[launch].append(row)
                        print(json.dumps(dict(case=case, pair=i, role=role, launch=launch, **row)), file=stream, flush=True)
                        try:
                            outputs[launch] = comparable(case, row)
                            if launch.startswith(('rust-', 'shipped-')):
                                check_rust_cache(row, launch)
                            elif launch.startswith('zxsh-'):
                                check_zxsh_cache(case, row, launch)
                        except (ValueError, TypeError, KeyError) as problem:
                            errors.append(f'{case} {i} {launch}: {problem}')
                odd = [launch for launch, output in outputs.items() if output != next(iter(outputs.values()))]
                if odd:
                    errors.append(f'{case} {i}: different output from {next(iter(outputs))}: {", ".join(odd)}')
            if errors:
                differences.extend(errors)
                print(errors, file=sys.stderr, flush=True)
                continue
            measured = {launch: samples for launch, samples in rows.items() if launch in MEASURED}
            stats = {launch: {k: spread([row[k] for row in samples])
                              for k in ('cpu_ns', 'wall_ns', 'maxrss_bytes', 'launcher_maxrss_bytes', 'cache_bytes')}
                     for launch, samples in measured.items()}
            stats['cpu_ratios'] = cpu_ratios(measured)
            stats['profiles'] = {launch: {k: spread([row['cache_record'][k] for row in samples])
                                          for k, v in samples[0]['cache_record'].items() if isinstance(v, int)}
                                 for launch, samples in rows.items() if launch.endswith('-profile')}
            summary[case] = stats
            print(case, {launch: stats[launch]['cpu_ns'] for launch in measured}, stats['cpu_ratios'], flush=True)
            if case in WARM_CASES:
                for launch, samples in measured.items():
                    batch = totals.setdefault(launch, [dict(cpu_ns=0, wall_ns=0) for _ in range(PAIRS)])
                    for total, row in zip(batch, samples, strict=True):
                        for metric in total:
                            total[metric] += row[metric]
    if production and not differences:
        summary['aggregate_throughput'] = throughput(totals)
        print('aggregate_throughput', summary['aggregate_throughput'], flush=True)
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
    parser.add_argument('--production-xsh', type=Path, help='compare prepared cache modes of repeated fleet operations against Rust dist')
    parser.add_argument('--production-receipt', type=Path, help='dist build JSON required with --production-xsh')
    parser.add_argument('--shipped-xsh', type=Path, help='with --production-xsh, also run the published Crabc-linked Rust binary')
    args = parser.parse_args(sys.argv[1:] or ['-h'])
    if bool(args.production_xsh) != bool(args.production_receipt):
        parser.error('--production-xsh and --production-receipt must be supplied together')
    if args.shipped_xsh and not args.production_xsh:
        parser.error('--shipped-xsh requires --production-xsh')
    script = Path(__file__).resolve()
    subprocess.run(['git', 'ls-files', '--error-unmatch', script], check=True, stdout=subprocess.DEVNULL)
    subprocess.run(['git', 'diff', '--quiet', 'HEAD', '--', script], check=True)
    revision = subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip()
    receipt = json.loads(args.receipt.read_bytes(), object_pairs_hook=unique_fields)
    selected = tools(receipt, args.xsh, args.compare_zxsh)
    extra = {}
    if args.production_xsh:
        build = json.loads(args.production_receipt.read_bytes(), object_pairs_hook=unique_fields)
        extra = dict(verification=selected['reference'], production_receipt_sha256=digest(args.production_receipt))
        selected['reference'] = production_tool(args.production_xsh, build, receipt)
        if args.shipped_xsh:
            selected['shipped'] = shipped_tool(args.shipped_xsh)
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
                stuff=STUFF, buildlib=BUILDLIB, pairs=PAIRS, receipt_sha256=digest(args.receipt), busy=load == 75, **extra)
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
    if not interrupted and run.returncode == 0:
        if not pending.exists():
            raise RuntimeError('missing summary')
        pending.replace(root / 'summary.json')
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
