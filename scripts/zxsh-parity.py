#!/usr/bin/env python3
"""Run each selected case under Rust XSH and zxsh and compare what they did.

Both interpreters get an equivalent fresh directory, a sanitized environment,
their own session, a watchdog and bounded output. A case passes only when the
exit status, normalized stdout and stderr, the files left in the directory,
and process cleanup all agree. `xsh` and `zxsh` on PATH are tripwires, so a
nested helper that silently invokes either interpreter fails the case.

usage: zxsh-parity.py --candidate ZXSH [--reference XSH] [--case ID ...]
       zxsh-parity.py --sweep --candidate ZXSH [--reference XSH]
       zxsh-parity.py --self-test [--reference XSH]

--sweep runs every .xsh file under the sweep roots at the target, with a
60 s watchdog. Each must either match Rust XSH or be refused by zxsh before
running, with zxsh.unsupported, exit status 2 and no effects, while Rust XSH
itself finishes cleanly; anything else is a divergence and fails the sweep. Every xsh: case in the selection must match.

Without --reference, Rust XSH is built in a worktree at the compatibility
target from apps/zxsh/compat/pins.json. --self-test runs negative controls:
fake candidates that give a wrong result or status, hang, invoke the
reference through PATH, leave a process or a stray file behind, or name a
missing case must each fail, and the reference compared with itself must pass.

Ctrl-C kills the running case's process group, removes the run directory and
exits by SIGINT. Exit status: 0 when every case matched, 1 when any differed,
2 for a usage or setup error.

example: python3 -I scripts/zxsh-parity.py --candidate apps/zxsh/zig-out/bin/zxsh
"""

import argparse
import hashlib
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / 'apps' / 'zxsh'
PINS = APP / 'compat' / 'pins.json'
SELECTION = APP / 'parity' / 'selection.tsv'
SCRATCH = ROOT / '.work' / 'tmp' / 'zxsh-parity'
XSH_REPO = Path(os.environ.get('XSH_REPO', Path.home() / 'repos' / 'laputa-systems' / 'xsh'))
OUTPUT_LIMIT = 4 * 1024 * 1024
DEFAULT_TIMEOUT = 20.0
# Some swept scripts deliberately run for half a minute (`run sleep 30`).
SWEEP_TIMEOUT = 60.0
SYSTEM_PATH = '/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin'
# Every root whose files are safe to run as scripts: snippets, fixtures, and
# native test files, whose top level only imports and declares. Core commands,
# dev tooling, examples and showcases act on the host when run without
# arguments, so they are not swept.
SWEEP_ROOTS = (
    'docs/snippets',
    'tests/fixtures/runtime',
    'tests/fixtures/syntax',
    'tests/fixtures/sema',
    'bench/codemode/contexts/checks',
    'tests/xsh',
    'core/tests',
)


@dataclass(frozen=True)
class Case:
    case_id: str
    source: str
    args: list[str]


@dataclass
class Observation:
    status: int | None
    stdout: bytes
    stderr: bytes
    effects: dict[str, str]
    problems: list[str] = field(default_factory=list)


def die(message: str) -> None:
    print(f'zxsh-parity: {message}', file=sys.stderr)
    raise SystemExit(2)


def load_pins() -> dict[str, str]:
    pins = json.loads(PINS.read_text(encoding='utf-8'))
    for key in ('foundation', 'target'):
        value = pins.get(key, '')
        if len(value) != 40 or any(c not in '0123456789abcdef' for c in value):
            die(f'{PINS}: {key} is not a full commit id')
    return pins


def load_selection(path: Path) -> list[Case]:
    cases: list[Case] = []
    seen: set[str] = set()
    for number, line in enumerate(path.read_text(encoding='utf-8').splitlines(), 1):
        if not line or line.startswith('#'):
            continue
        fields = line.split('\t')
        if len(fields) != 3:
            die(f'{path}:{number}: expected 3 tab-separated fields')
        case_id, source, args = fields
        if case_id in seen:
            die(f'{path}:{number}: duplicate case id {case_id}')
        seen.add(case_id)
        parsed = json.loads(args)
        if not isinstance(parsed, list) or not all(isinstance(a, str) for a in parsed):
            die(f'{path}:{number}: args must be a JSON array of strings')
        if not source.startswith(('xsh:', 'local:')):
            die(f'{path}:{number}: source must start with xsh: or local:')
        cases.append(Case(case_id, source, parsed))
    if not cases:
        die(f'{path}: no cases selected')
    return cases


def case_bytes(case: Case, target: str) -> bytes | None:
    """The unchanged case source, or None when it does not exist."""
    kind, _, rel = case.source.partition(':')
    if kind == 'local':
        path = APP / 'parity' / rel
        return path.read_bytes() if path.is_file() else None
    shown = subprocess.run(
        ['git', '-C', str(XSH_REPO), 'show', f'{target}:{rel}'],
        capture_output=True,
        check=False,
    )
    return shown.stdout if shown.returncode == 0 else None


def tripwires(directory: Path, log: Path) -> None:
    directory.mkdir(parents=True)
    for name in ('xsh', 'zxsh'):
        tool = directory / name
        tool.write_text(
            '#!/bin/sh\n'
            f'printf "%s\\n" "{name} $*" >> "{log}"\n'
            f'echo "zxsh-parity: tripwire {name} was invoked" >&2\n'
            'exit 97\n',
            encoding='utf-8',
        )
        tool.chmod(0o755)


def snapshot(directory: Path, script: str) -> dict[str, str]:
    effects: dict[str, str] = {}
    for path in sorted(directory.rglob('*')):
        rel = path.relative_to(directory).as_posix()
        if rel == script or rel == 'tmp' or rel.startswith('tmp/'):
            continue
        if path.is_symlink():
            effects[rel] = 'symlink ' + os.readlink(path)
        elif path.is_dir():
            effects[rel] = 'dir'
        else:
            effects[rel] = 'file ' + hashlib.sha256(path.read_bytes()).hexdigest()
    return effects


def read_bounded(stream, problems: list[str], name: str) -> bytes:
    data = stream.read(OUTPUT_LIMIT + 1)
    if len(data) > OUTPUT_LIMIT:
        problems.append(f'{name} exceeded {OUTPUT_LIMIT} bytes')
        data = data[:OUTPUT_LIMIT]
    return data


def group_alive(pgid: int) -> bool:
    try:
        os.killpg(pgid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def observe(binary: Path, case: Case, script_name: str, script: bytes, workdir: Path, timeout: float) -> Observation:
    workdir.mkdir(parents=True)
    (workdir / 'tmp').mkdir()
    (workdir / script_name).write_bytes(script)
    wires = workdir.parent / f'{workdir.name}-path'
    wire_log = workdir.parent / f'{workdir.name}-tripwire.log'
    tripwires(wires, wire_log)
    env = {
        'PATH': f'{wires}:{SYSTEM_PATH}',
        'HOME': str(workdir),
        'TMPDIR': str(workdir / 'tmp'),
        'LANG': 'C.UTF-8',
        'LC_ALL': 'C.UTF-8',
    }
    problems: list[str] = []
    with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        child = subprocess.Popen(
            [str(binary), script_name, *case.args],
            cwd=workdir,
            env=env,
            stdin=subprocess.DEVNULL,
            stdout=out,
            stderr=err,
            start_new_session=True,
            restore_signals=True,
        )
        status: int | None = None
        try:
            status = child.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            problems.append(f'timed out after {timeout:g}s')
            os.killpg(child.pid, signal.SIGKILL)
            child.wait()
        except BaseException:
            os.killpg(child.pid, signal.SIGKILL)
            child.wait()
            raise
        deadline = time.monotonic() + 1.0
        while group_alive(child.pid) and time.monotonic() < deadline:
            time.sleep(0.02)
        if group_alive(child.pid):
            problems.append('left processes running after exit')
            os.killpg(child.pid, signal.SIGKILL)
        out.seek(0)
        err.seek(0)
        stdout = read_bounded(out, problems, 'stdout')
        stderr = read_bounded(err, problems, 'stderr')
    if wire_log.exists():
        problems.append('invoked an interpreter through PATH: ' + wire_log.read_text(encoding='utf-8').strip())
    if status is not None and status < 0:
        status = 128 - status
    for needle, replacement in ((str(binary).encode(), b'<xsh-bin>'), (str(workdir).encode(), b'<cwd>')):
        stdout = stdout.replace(needle, replacement)
        stderr = stderr.replace(needle, replacement)
    return Observation(status, stdout, stderr, snapshot(workdir, script_name), problems)


def compare(reference: Observation, candidate: Observation) -> list[str]:
    differences: list[str] = []
    for problem in reference.problems:
        differences.append(f'reference {problem}')
    for problem in candidate.problems:
        differences.append(f'candidate {problem}')
    if reference.status != candidate.status:
        differences.append(f'exit status {reference.status} != {candidate.status}')
    for name in ('stdout', 'stderr'):
        want = getattr(reference, name)
        got = getattr(candidate, name)
        if want != got:
            differences.append(f'{name} differs:\n--- reference\n{want.decode(errors="replace")}--- candidate\n{got.decode(errors="replace")}')
    if reference.effects != candidate.effects:
        differences.append(f'effects differ: {reference.effects} != {candidate.effects}')
    return differences


def run_cases(reference: Path, candidate: Path, cases: list[Case], target: str, run_dir: Path, timeout: float) -> dict[str, list[str]]:
    results: dict[str, list[str]] = {}
    for case in cases:
        script = case_bytes(case, target)
        if script is None:
            results[case.case_id] = [f'missing: {case.source} does not exist at {target}']
            continue
        name = Path(case.source.partition(':')[2]).name
        base = run_dir / case.case_id.replace('/', '__')
        ref = observe(reference, case, name, script, base / 'reference', timeout)
        cand = observe(candidate, case, name, script, base / 'candidate', timeout)
        results[case.case_id] = compare(ref, cand)
    return results


def refused_unsupported(candidate: Observation) -> bool:
    return (
        candidate.status == 2
        and b'err[zxsh.unsupported]' in candidate.stderr
        and not candidate.effects
        and not candidate.problems
    )


def sweep(reference: Path, candidate: Path, target: str, run_dir: Path, timeout: float, selected: list[Case]) -> int:
    listed = subprocess.run(['git', '-C', str(XSH_REPO), 'ls-tree', '-r', '--name-only', target, *SWEEP_ROOTS],
                            capture_output=True, text=True, check=True).stdout.split()
    # core/tests/data holds helper scripts that act when run; only the test
    # files themselves are swept there.
    paths = [path for path in listed if path.endswith('.xsh')
             and (not path.startswith('core/tests/') or Path(path).name.startswith('test-'))
             and not path.startswith('core/tests/data/')]
    verdicts: dict[str, str] = {}
    divergent: list[str] = []
    for path in paths:
        case = Case(f'xsh/{path.removesuffix(".xsh")}', f'xsh:{path}', [])
        script = case_bytes(case, target)
        assert script is not None
        base = run_dir / path.replace('/', '__')
        ref = observe(reference, case, Path(path).name, script, base / 'reference', timeout)
        cand = observe(candidate, case, Path(path).name, script, base / 'candidate', timeout)
        differences = compare(ref, cand)
        if not differences:
            verdicts[path] = 'match'
        elif refused_unsupported(cand) and not ref.problems:
            verdicts[path] = 'unsupported'
        else:
            verdicts[path] = 'divergent'
            divergent.append(f'{path}\n  ' + '\n  '.join(d.replace('\n', '\n  ') for d in differences))
    unmatched = [c.source for c in selected if c.source.startswith('xsh:') and verdicts.get(c.source[4:]) != 'match'
                 and c.source[4:] in verdicts and not c.args]
    for entry in divergent:
        print(f'DIVERGENT {entry}')
    for source in unmatched:
        print(f'SELECTED BUT NOT MATCHING {source}')
    counts = {name: sum(1 for v in verdicts.values() if v == name) for name in ('match', 'unsupported', 'divergent')}
    print(f'zxsh-parity: sweep of {len(paths)} XSH files at {target}: '
          f'{counts["match"]} match, {counts["unsupported"]} refused as unsupported, {counts["divergent"]} divergent')
    return 1 if divergent or unmatched else 0


def report(results: dict[str, list[str]]) -> int:
    failed = 0
    for case_id, differences in results.items():
        if differences:
            failed += 1
            print(f'FAIL {case_id}')
            for difference in differences:
                print('  ' + difference.replace('\n', '\n  '))
        else:
            print(f'ok   {case_id}')
    print(f'zxsh-parity: {len(results) - failed} of {len(results)} case(s) matched')
    return 1 if failed else 0


def reference_binary(target: str) -> Path:
    """Rust XSH built in a dedicated worktree at the compatibility target."""
    worktree = ROOT / '.work' / 'tmp' / 'xsh-oracle' / f'rev-{target}'
    if not (worktree / '.git').exists():
        worktree.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(['git', '-C', str(XSH_REPO), 'worktree', 'add', '--detach', str(worktree), target], check=True,
                       stdout=subprocess.DEVNULL)
    head = subprocess.run(['git', '-C', str(worktree), 'rev-parse', 'HEAD'], capture_output=True, text=True, check=True).stdout.strip()
    if head != target:
        die(f'reference worktree {worktree} is at {head}, expected {target}')
    rustc = subprocess.run(['rustc', '-vV'], cwd=worktree, capture_output=True, text=True, check=True).stdout
    host = next(line.split(': ', 1)[1] for line in rustc.splitlines() if line.startswith('host: '))
    # The verification profile is the one XSH's own native suite runs.
    subprocess.run(['cargo', 'build', '--locked', '--profile', 'verification', '--target', host, '-p', 'xsh', '--bin', 'xsh'],
                   cwd=worktree, check=True, stdout=subprocess.DEVNULL)
    return worktree / 'target' / host / 'verification' / 'xsh'


def fake(directory: Path, name: str, body: str) -> Path:
    path = directory / name
    path.write_text('#!/bin/sh\n' + body, encoding='utf-8')
    path.chmod(0o755)
    return path


def self_test(reference: Path, target: str, run_dir: Path) -> int:
    """Each control must produce its expected verdict; any other outcome
    means the runner can no longer tell a wrong candidate from a right one."""
    controls = run_dir / 'controls'
    controls.mkdir(parents=True)
    probe = Case('control/hello', 'local:cases/control-hello.xsh', [])
    missing = Case('control/missing', 'xsh:docs/snippets/does-not-exist.xsh', [])
    candidates = {
        'identical': (reference, probe, None),
        'wrong-result': (fake(controls, 'wrong', 'echo wrong\n'), probe, 'stdout differs'),
        'wrong-status': (fake(controls, 'status', f'"{reference}" "$@"; exit 9\n'), probe, 'exit status'),
        'hang': (fake(controls, 'hang', 'exec sleep 600\n'), probe, 'timed out'),
        'nested-reference': (fake(controls, 'nested', 'exec xsh "$@"\n'), probe, 'invoked an interpreter through PATH'),
        'leftover-process': (fake(controls, 'leftover', f'sleep 600 &\nexec "{reference}" "$@"\n'), probe, 'left processes running'),
        'stray-effect': (fake(controls, 'effect', f'touch stray\nexec "{reference}" "$@"\n'), probe, 'effects differ'),
        'missing-case': (reference, missing, 'missing'),
    }
    failures = 0
    for label, (candidate, case, expected) in candidates.items():
        results = run_cases(reference, candidate, [case], target, run_dir / label, timeout=3.0)
        differences = results[case.case_id]
        joined = '\n'.join(differences)
        if expected is None:
            ok = not differences
        else:
            ok = expected in joined
        print(f'{"ok  " if ok else "FAIL"} control {label}: {"match" if not differences else differences[0].splitlines()[0]}')
        if not ok:
            failures += 1
    if failures:
        print(f'zxsh-parity: {failures} control(s) did not produce their expected verdict', file=sys.stderr)
        return 1
    print(f'zxsh-parity: all {len(candidates)} controls produced their expected verdicts')
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--candidate', type=Path)
    parser.add_argument('--reference', type=Path)
    parser.add_argument('--selection', type=Path, default=SELECTION)
    parser.add_argument('--case', action='append', default=[])
    parser.add_argument('--self-test', action='store_true')
    parser.add_argument('--sweep', action='store_true')
    parser.add_argument('--timeout', type=float, default=DEFAULT_TIMEOUT)
    options = parser.parse_args()
    pins = load_pins()
    target = pins['target']
    reference = (options.reference or reference_binary(target)).resolve()
    SCRATCH.mkdir(parents=True, exist_ok=True)
    run_dir = Path(tempfile.mkdtemp(prefix='run.', dir=SCRATCH))
    try:
        if options.self_test:
            return self_test(reference, target, run_dir)
        if options.candidate is None:
            die('--candidate is required')
        cases = load_selection(options.selection)
        if options.sweep:
            return sweep(reference, options.candidate.resolve(), target, run_dir, max(options.timeout, SWEEP_TIMEOUT), cases)
        if options.case:
            wanted = set(options.case)
            unknown = wanted - {c.case_id for c in cases}
            if unknown:
                die(f'unknown case id(s): {", ".join(sorted(unknown))}')
            cases = [c for c in cases if c.case_id in wanted]
        print(f'zxsh-parity: target {target}; reference {reference}; candidate {options.candidate}')
        return report(run_cases(reference, options.candidate.resolve(), cases, target, run_dir, options.timeout))
    finally:
        shutil.rmtree(run_dir, ignore_errors=True)


def cli() -> int:
    try:
        return main()
    except KeyboardInterrupt:
        print('zxsh-parity: interrupted; no result recorded', file=sys.stderr)
        signal.signal(signal.SIGINT, signal.SIG_DFL)
        os.kill(os.getpid(), signal.SIGINT)
        return 130


if __name__ == '__main__':
    raise SystemExit(cli())
