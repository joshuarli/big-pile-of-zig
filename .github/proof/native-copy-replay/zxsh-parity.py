#!/usr/bin/env python3
"""Run each selected case under Rust XSH and zxsh and compare what they did.

Both interpreters get an equivalent fresh directory, a sanitized environment,
their own session, a watchdog and output bounded while they run. A case
matches only when the termination (exit status or signal), normalized stdout
and stderr, every file left in the directory and its temporary tree, and
process cleanup all agree. `xsh` and `zxsh` on PATH are tripwires, so a
nested helper that silently invokes either interpreter fails the case.

usage: zxsh-parity.py --candidate ZXSH [--reference XSH [--reference-provenance JSON]] [--case ID ...]
       zxsh-parity.py --sweep --candidate ZXSH [--reference XSH ...]
       zxsh-parity.py --self-test [--native ZXSHT] [--reference XSH ...]
       zxsh-parity.py --native ZXSHT --witnesses Z<n>

Verdicts:
  match        the candidate did what the reference did
  differ       the candidate did something else
  invalid      the reference's own run cannot serve as an oracle: it timed
               out, crashed (died by a signal or panicked), overflowed its
               output, left processes, invoked an interpreter through PATH,
               or could not load a module the case needs. A nonzero exit a
               negative language test expects is a valid outcome, not this.
  unsupported  (--sweep only) zxsh refused the file before running it:
               exit 2, empty stdout, a zxsh.unsupported diagnostic, no
               effects, while the reference run is valid
  unmeasured   (--sweep only) listed in SWEEP_UNMEASURED with a reason: its
               imports exist only in the Rust test that drives it

--sweep runs every .xsh file under the sweep roots at the target with a 60 s
watchdog. A file must match or be unsupported; anything else fails the sweep,
as does a selected xsh: case that does not match. Native test files run as
scripts: only their top level runs, so a match there executes no test body
and is counted separately. The core commands are not run: each is checked
with the reference's `xsht check` and the `zxsht check` beside the
candidate (or --trace-tool), and must check the same or be unsupported.

Without --reference, Rust XSH is built in a worktree at the compatibility
target from apps/zxsh/compat/pins.json, and the run qualifies. A supplied
--reference qualifies only with --reference-provenance, a JSON file whose
"revision" is the target; otherwise the run is exploratory. A BPOZ checkout
with any change, untracked files included, also makes it exploratory, and so
does a candidate the build graph did not produce: build.zig passes
--candidate-from-build when its own artifact is the candidate (or the
--native or --frontier zxsht), so a qualifying receipt names the exact tree it ran from.

Each run writes a receipt (revisions, case-set and binary digests, host and
execution class, per-case verdicts) to .work/tmp/zxsh-parity/receipts/, and
bounded evidence for every case that did not match to
.work/tmp/zxsh-parity/evidence/RUN/. ZXSH_PARITY_EXECUTION names the
execution class (default `native`), such as `linux-arm64-container`.

--self-test runs negative controls: fake candidates and references whose
verdict is known in advance. Each must produce it, and the reference compared
with itself must match. With --native it also verifies which nested checks
the supplied zxsht reports as preparation refusals.

Ctrl-C or SIGTERM kills the running case's session, removes the run
directory and exits by that signal. Exit status: 0 when every case matched, 1 when any did not,
2 for a usage or setup error.

example: python3 -I scripts/zxsh-parity.py --candidate apps/zxsh/zig-out/bin/zxsh
"""

import argparse
import contextlib
import datetime
import errno
import fcntl
import hashlib
import io
import json
import os
import platform
import posixpath
import re
import selectors
import shutil
import shlex
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import time
import tomllib
from collections import Counter
from collections.abc import Iterable, Iterator
from dataclasses import dataclass, field, replace
from enum import StrEnum
from functools import cache, cached_property
from pathlib import Path
from typing import Literal, NoReturn
from unittest.mock import patch

if sys.version_info < (3, 11):
    sys.exit(f'zxsh-parity: needs Python 3.11 or later; {sys.executable} is {platform.python_version()}')

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from zxsh_native import DARWIN, LINUX, LINUX_TRIPLE, NativeScope, check_linux_scratch, host_platform, reference_worktree, require_musl, verify_reference

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / 'apps' / 'zxsh'
PINS = APP / 'compat' / 'pins.json'
SELECTION = APP / 'parity' / 'selection.tsv'
# Committed progress baselines.
PROGRESS = APP / 'compat' / 'progress'
FRONTIER = PROGRESS / 'frontier.tsv'
PASSING = PROGRESS / 'passing.txt'
# How long `zxsht check` may take on one native file and its closure.
CHECK_TIMEOUT = 60.0
TEST_TIMEOUT = 60.0
UNSUPPORTED_SUFFIX = ' is not supported by zxsh yet'
REFUSED_CALL = '{a: map.empty()}'
REFUSED_NAME = 'map.empty'
REFUSED_NAMED_CALL = 'set.from(items: [1])'
SCRATCH = ROOT / '.work' / 'tmp' / 'zxsh-parity'
XSH_REPO = Path(os.environ.get('XSH_REPO', Path.home() / 'repos' / 'laputa-systems' / 'xsh'))
# Per stream, enforced while the process runs.
OUTPUT_LIMIT = 4 * 1024 * 1024
DEFAULT_TIMEOUT = 20.0
# Some swept scripts deliberately run for half a minute (`run sleep 30`).
SWEEP_TIMEOUT = 60.0
# After the interpreter exits, how long its process group may take to go away.
SETTLE = 1.0
# Effect observation bounds: entries walked, bytes hashed per regular file.
SNAPSHOT_ENTRIES = 10_000
SNAPSHOT_FILE_BYTES = 16 * 1024 * 1024
# Bytes of each stream kept as evidence for a case that did not match.
EVIDENCE_BYTES = 64 * 1024
SYSTEM_PATH = '/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin'
RESERVED_ENV = ('PATH', 'HOME', 'TMPDIR', 'LANG', 'LC_ALL')
# How diagnostics on stderr are compared: `structure` (the owner's choice
# for now) compares codes, locations, error kinds and call paths and ignores
# their wording; `exact` compares bytes. --diagnostics overrides it.
DIAGNOSTICS = 'structure'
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
NATIVE_TEST_ROOTS = ('tests/xsh/', 'core/tests/')
# Swept files whose imports exist only in the Rust test that drives them, so
# neither interpreter can load them standalone. Each is listed, not run.
_GUARDED = 'its Rust test resolves imports in tests/fixtures/modules/guarded-requirements'
SWEEP_UNMEASURED = {
    'docs/snippets/tour/14-top-cpu.xsh': 'snapshot() samples live /proc/PID/stat twice and ranks CPU tick deltas; paired runs cannot share the same process and scheduling state',
    'tests/fixtures/runtime/exported-effect-union.xsh': 'imports a module its Rust test writes in memory',
    'tests/fixtures/runtime/guarded-correspondence.xsh': _GUARDED,
    'tests/fixtures/runtime/guarded-requirements-forwarding.xsh': _GUARDED,
    'tests/fixtures/runtime/guarded-requirements-local-forwarding.xsh': _GUARDED,
    'tests/fixtures/runtime/guarded-requirements-preload.xsh': _GUARDED,
    'tests/fixtures/runtime/guarded-requirements-render.xsh': _GUARDED,
}

# Sweep files that print the wall clock. The reference and the candidate read
# it a moment apart, so a `date` line is compared as present, not by value.
SWEEP_WALL_CLOCK = {
    'docs/snippets/spec/43-env-strings.xsh',
}
# Sweep files whose children write to one inherited stderr at the same time.
# The reference's own runs order and interleave those bytes differently, so
# stderr is compared as the bytes written, in any order.
SWEEP_CONCURRENT_STDERR = {
    'docs/snippets/spec/35-spawn-wait.xsh',
}
# The retry example names a public example host. DNS NXDOMAIN/NODATA
# replies are not interpreter behavior and can change between invocations.
# Keep the real curl and unchanged script, and make only the external failure
# deterministic: this deliberately invalid proxy is rejected before any
# network connection. Both arms still compare every output byte and exit.
SWEEP_FIXED_ENV = {
    'docs/snippets/tour/25-retry-curl.xsh': {
        'https_proxy': 'http://[',
        'HTTPS_PROXY': 'http://[',
        'ALL_PROXY': 'http://[',
        'NO_PROXY': '',
    },
}
BACKUP_SCRIPT = 'docs/snippets/tour/07-backup.xsh'
TAR_PARENT = (b'tar: ', b"Removing leading `/' from member names", b'\n',
              b'tar: ', b'/var/lib/app: Cannot stat', b': No such file or directory', b'\n')
TAR_CHILD = (b'tar (child): ', b'/backups/app.tgz: Cannot open', b': No such file or directory', b'\n',
             b'tar (child): ', b'Error is not recoverable: exiting now', b'\n')
TAR_BROKEN_PIPE = b'tar: /backups/app.tgz: Cannot write: Broken pipe\n'


def backup_stderr(data: bytes) -> bytes:
    # GNU tar and its compressor share stderr until the parent reports the child status.
    offsets = {(0, 0, 0)}
    for _ in range(len(TAR_PARENT) + len(TAR_CHILD)):
        following = set()
        for parent, child, pos in offsets:
            if parent < len(TAR_PARENT) and data.startswith(TAR_PARENT[parent], pos):
                following.add((parent + 1, child, pos + len(TAR_PARENT[parent])))
            if child < len(TAR_CHILD) and data.startswith(TAR_CHILD[child], pos):
                following.add((parent, child + 1, pos + len(TAR_CHILD[child])))
        offsets = following
    for _, _, pos in offsets:
        if data.startswith(TAR_BROKEN_PIPE, pos):
            pos += len(TAR_BROKEN_PIPE)
        if data.startswith(b'tar: Child returned status 2\n', pos):
            return b''.join(TAR_PARENT + TAR_CHILD) + data[pos:]
    return data


WALL_CLOCK_LINE = re.compile(rb'^[A-Z][a-z]{2} [A-Z][a-z]{2} [ \d]\d \d\d:\d\d:\d\d [A-Z]{3,5} \d{4}$', re.MULTILINE)


# Modes whose cases run the reference's xsht and the candidate's zxsht.
TOOL_MODES = ('xsht-trace', 'xsht-test', 'xsht-lint', 'xsht-check', 'xsht-cli')


@dataclass(frozen=True)
class Case:
    case_id: str
    source: str
    args: list[str]
    env: dict[str, str] = field(default_factory=dict)
    mode: Literal['script', 'darwin-script', 'linux-musl-script', 'missing-module', 'xsht-trace', 'xsht-test', 'xsht-lint', 'xsht-check',
                  'xsht-cli', 'xsh-test-helper'] = 'script'


@dataclass(frozen=True)
class Termination:
    """How a process ended: a normal exit with a status, or death by a signal.
    The two never compare equal, whatever the shell's 128+N convention says."""
    kind: str
    value: int

    def __str__(self) -> str:
        return f'{self.kind} {self.value}'


@dataclass
class Observation:
    termination: Termination | None
    stdout: bytes
    stderr: bytes
    effects: dict[str, str]
    problems: list[str] = field(default_factory=list)
    wall_seconds: float = 0.0
    watchdog_only: bool = False

    runner_pid: int | None = None

    def exited(self, status: int) -> bool:
        return self.termination == Termination('exit', status)


@dataclass
class Outcome:
    verdict: str
    differences: list[str]
    reference: Observation | None = None
    candidate: Observation | None = None


def die(message: str) -> NoReturn:
    print(f'zxsh-parity: {message}', file=sys.stderr)
    raise SystemExit(2)


def remove_tree(path: Path) -> list[str]:
    """Remove `path` and everything under it, first giving the owner full
    access to every directory in it, top-down, so a case that sealed a
    directory cannot keep its run root alive. Symlinks are removed, never
    followed. Walk relative to directory descriptors so neither PATH_MAX
    nor the open-file limit bounds the depth. Returns a removal error, if any."""

    directory_flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    try:
        fd = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
    except FileNotFoundError:
        return []
    except OSError as error:
        return [f'cannot remove {path}: {error}']

    pending: list[tuple[str, os.stat_result, Iterator[str]]] = []
    names = iter((path.name,))
    try:
        while True:
            name = next(names, None)
            if name is None:
                if not pending:
                    return []
                name, parent, names = pending.pop()
                parent_fd = os.open('..', directory_flags, dir_fd=fd)
                try:
                    if not os.path.samestat(parent, os.fstat(parent_fd)):
                        raise OSError(errno.ESTALE, 'directory moved during removal', name)
                except OSError:
                    os.close(parent_fd)
                    raise
                os.close(fd)
                fd = parent_fd
                os.rmdir(name, dir_fd=fd)
                continue
            try:
                info = os.stat(name, dir_fd=fd, follow_symlinks=False)
                if not stat.S_ISDIR(info.st_mode):
                    os.unlink(name, dir_fd=fd)
                    continue
                if info.st_mode & stat.S_IRWXU != stat.S_IRWXU:
                    os.chmod(name, stat.S_IMODE(info.st_mode) | stat.S_IRWXU,
                             dir_fd=fd, follow_symlinks=False)
                parent = os.fstat(fd)
                child = os.open(name, directory_flags, dir_fd=fd)
            except FileNotFoundError:
                continue
            os.close(fd)
            fd = child
            if not os.path.samestat(info, os.fstat(fd)):
                raise OSError(errno.ESTALE, 'directory replaced during removal', name)
            pending.append((name, parent, names))
            names = iter(os.listdir(fd))
    except OSError as error:
        return [f'cannot remove {path}: {error}']
    finally:
        os.close(fd)


def discard(path: Path) -> bool:
    """Remove a run or work directory, reporting what remains."""
    problems = remove_tree(path)
    for problem in problems:
        print(f'zxsh-parity: {problem}', file=sys.stderr)
    return not problems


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
        if len(fields) not in (3, 4, 5):
            die(f'{path}:{number}: expected 3 to 5 tab-separated fields')
        case_id, source, args = fields[:3]
        if case_id in seen:
            die(f'{path}:{number}: duplicate case id {case_id}')
        seen.add(case_id)
        parsed = json.loads(args)
        if not isinstance(parsed, list) or not all(isinstance(a, str) for a in parsed):
            die(f'{path}:{number}: args must be a JSON array of strings')
        env = json.loads(fields[3]) if len(fields) >= 4 else {}
        if not isinstance(env, dict) or not all(isinstance(k, str) and isinstance(v, str) for k, v in env.items()):
            die(f'{path}:{number}: env must be a JSON object of strings')
        if any(k in RESERVED_ENV for k in env):
            die(f'{path}:{number}: env may not override {", ".join(RESERVED_ENV)}')
        if not source.startswith(('xsh:', 'local:')):
            die(f'{path}:{number}: source must start with xsh: or local:')
        kind, _, source_path = source.partition(':')
        if kind == 'local' and posixpath.isabs(source_path):
            die(f'{path}:{number}: local source must be relative to apps/zxsh/parity: {source_path}')
        if len(fields) == 5:
            mode = fields[4]
            if mode not in ('darwin-script', 'linux-musl-script', 'missing-module', *TOOL_MODES, 'xsh-test-helper') or (kind == 'xsh' and mode != 'xsht-test'):
                die(f'{path}:{number}: expected an authored case mode or xsht-test for a pinned test')
        else:
            mode = 'script'
        cases.append(Case(case_id, source, parsed, env, mode))
    if not cases:
        die(f'{path}: no cases selected')
    return cases


@dataclass(frozen=True)
class Link:
    """A staged symbolic link, `target` relative to the link's directory."""
    target: str


@dataclass(frozen=True)
class Directory:
    """An empty directory required by a staged fixture."""


@dataclass(frozen=True)
class Executable:
    data: bytes


@dataclass(frozen=True)
class GitCheckpoint:
    """A shallow object store for the frozen corpus, with no host alternates or remotes."""
    commit: str

    def stage(self, path: Path) -> None:
        path.mkdir()
        env = {'PATH': SYSTEM_PATH, 'GIT_CONFIG_NOSYSTEM': '1', 'GIT_CONFIG_GLOBAL': os.devnull,
               'GIT_ALLOW_PROTOCOL': 'file', 'GIT_NO_REPLACE_OBJECTS': '1'}
        for args in (['init', '--quiet', '--template='],
                     ['fetch', '--quiet', '--depth=1', '--no-tags', '--no-write-fetch-head',
                      str(XSH_REPO.resolve()), self.commit],
                     ['cat-file', '-e', self.commit + '^{commit}']):
            result = subprocess.run(['git', *args], cwd=path.parent, env=env, capture_output=True)
            if result.returncode:
                die(f'cannot stage XSH checkpoint {self.commit}: git {args[0]}: {result.stderr.decode(errors="replace")}')


Staged = bytes | Link | Directory | Executable | GitCheckpoint


def stage(workdir: Path, files: dict[str, Staged]) -> None:
    for rel, data in files.items():
        path = workdir / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        if isinstance(data, Link):
            path.symlink_to(data.target)
        elif isinstance(data, GitCheckpoint):
            data.stage(path)
        elif isinstance(data, Directory):
            path.mkdir(exist_ok=True)
        elif isinstance(data, Executable):
            path.write_bytes(data.data)
            path.chmod(0o755)
        else:
            path.write_bytes(data)


def case_bytes(case: Case, target: str) -> bytes | None:
    """The unchanged case source, or None when it does not exist."""
    kind, _, rel = case.source.partition(':')
    if kind == 'local':
        path = APP / 'parity' / rel
        return path.read_bytes() if path.is_file() else None
    return TargetTree.at(target).read(rel)


# Nested test scripts can begin their first `use` on the raw string's opening line.
USE = re.compile(rb'(?:^[ \t]*|\br"""[ \t]*)(?:export[ \t]+)?use[ \t]+([A-Za-z_][A-Za-z0-9_-]*(?:\.[A-Za-z_][A-Za-z0-9_-]*)*)', re.M)
# A relative `p"..."` or `fp"..."` literal; only those naming target files are staged.
PATH_LITERAL = re.compile(rb'(?<![A-Za-z0-9_])f?p"([^"/\n][^"\n]*)"')
XSH_OPERAND = re.compile(
    rb'(?<![A-Za-z0-9_./-])(?:"?xsh"?|\$\{ctx\.xsh_bin\})(?:[ \t]+|[ \t]*\r?\n[ \t]+)'
    rb'(?:--[ \t]+)?"?([A-Za-z0-9_][A-Za-z0-9_./-]*\.xsh)"?'
)
XSHT_INVOCATION = re.compile(
    rb'(?<![A-Za-z0-9_./-])"?xsht"?[ \t]+(check|lint|fmt|test|trace|ast|highlight|desugar|profile)[ \t]+([^\n;|]*)'
)
XSHT_ARGUMENT = re.compile(rb'"[^"\n]*"|[^ \t"}]+')
XSHT_SCRIPT = re.compile(rb'(?:\./)?[A-Za-z0-9_][A-Za-z0-9_./-]*\.xsh')
XSHT_OPTION_VALUES = frozenset({
    b'--compare-with', b'--candidate-root', b'--only', b'--timeout', b'--events-jsonl',
    b'--trace-limit', b'--trace-format', b'--trace-file', b'--trace-top-syscalls',
    b'--json', b'--folded', b'--threshold',
})
CWD_BINDING = re.compile(rb'^[ \t]*let[ \t]+([A-Za-z_][A-Za-z0-9_]*)[ \t]*=[ \t]*fs\.cwd\(\)\?[ \t]*$', re.M)
CORE_DIR = re.compile(r'^\{(?:[A-Za-z_]\w*\.)*ctx\.core_dir(\.parent\(\))?\}/')
TEST_BENCH = 'dev/tests/test-bench.xsh'
TEST_ROUTE = 'bench/codemode/harness_xsh/tests/test-route.xsh'
TEST_CHECK_INVENTORY = 'formal/tests/scripts/test-check-inventory.xsh'
TEST_CHECK_FRESH = 'formal/tests/scripts/test-check-fresh.xsh'
TEST_ORCHESTRATION = 'bench/codemode/harness_xsh/tests/test-orchestration.xsh'
TEST_LUNA_QUEUE = 'bench/codemode/harness_xsh/tests/test-luna-queue.xsh'
TEST_CHECK_WORKFLOWS = 'dev/tests/test-check-workflows.xsh'
TEST_CORE_CASES = 'dev/tests/test-core-cases.xsh'
TEST_FROZEN_WITNESSES = 'dev/tests/test-performance-corpus-frozen-witnesses.xsh'
TEST_GATES = 'dev/tests/test-gates.xsh'
TEST_HOST_TRACE = 'tests/xsh/host-trace-corpus.xsh'
TEST_FS = 'tests/xsh/stdlib/fs.xsh'
TEST_LIFECYCLE = 'dev/tests/test-lifecycle.xsh'
TEST_STDLIB_PORT = 'dev/tests/test-stdlib-port.xsh'
TEST_TOOLING_TEST = 'tests/xsh/tooling-test.xsh'
DEV_FIXTURES = {
    'tests/xsh/tooling-trace.xsh': (
        'tests/fixtures/runtime/observed-module.xsh',
        'tests/fixtures/runtime/par-map-rendezvous.xsh',
        'tests/fixtures/runtime/trace-many-calls.xsh',
    ),
    TEST_ROUTE: ('bench/codemode/harness_xsh/tests/muse-reply.jsonl', 'bench/codemode/harness/fixtures.py',
                 'bench/codemode/harness/service.mjs', 'bench/codemode/harness_xsh/fixture_host.py'),
    TEST_CHECK_FRESH: (
        'formal/scripts/check-fresh.xsh',
        'formal/scripts/check-sandbox.xsh',
        'formal/coverage.json',
        'formal/lakefile.toml',
        'formal/lean-toolchain',
        'formal/Xsh.lean',
        'formal/Xsh/Collections/KeyOrder.lean',
    ),
    'tests/xsh/stdlib/net_sockets.xsh': (
        'core/tests/fixtures/http-tls/ca.pem',
        'core/tests/fixtures/http-tls/leaf.key',
        'core/tests/fixtures/http-tls/leaf.pem'),
    'dev/tests/test-aeneas-mutate.xsh': ('xsht-config.ini',),
    'dev/tests/test-consolidation-fixtures.xsh': (
        'dev/performance/consolidation-fixtures.xsh',
        'bench/consolidation/xsh/json.xsh'),
    'dev/tests/test-consolidation-harness.xsh': (
        'bench/consolidation/versions.lock.json',
        'dev/performance/consolidation-exec.xsh',
        'dev/performance/consolidation-run.xsh'),
    'dev/tests/test-performance-core-bench.xsh': (
        'dev/performance/core_reference.py',
        'dev/performance/cli/core_bench.xsh',
        'dev/performance/core_trace.xsh',
        'core/wc.xsh',
        'core/sort.xsh',
        'core/awk.xsh'),
    'dev/tests/test-performance-focused.xsh': (
        'bench/consolidation/xsh/json.xsh',
        'dev/performance/focused_driver.xsh',
        'dev/performance/focused.xsh'),
    'dev/tests/test-performance-par-map.xsh': (
        'dev/performance/par_map/artifact-hashes.xsh',
        'dev/performance/par_map/setup-one.xsh', 'dev/performance/par_map/setup-many.xsh'),
    'dev/tests/test-performance-workloads.xsh': (
        'bench/stdlib-port/cold_trivial.xsh',
        'bench/stdlib-port/cold_template.xsh',
        'bench/stream-stage-cost.xsh',
        'bench/consolidation/xsh/json.xsh',
        'bench/consolidation/xsh/directory.xsh',
        'bench/consolidation/xsh/spawn.xsh'),
    'dev/tests/test-tokei-scenario.xsh': ('dev/performance/tokei_driver.xsh',),
    'dev/tests/test-device-numbers.xsh': ('xsht-config.ini',),
    'dev/tests/test-jq-score.xsh': ('showcase/jq.xsh',),
    'dev/tests/test-locale-metadata.xsh': ('src/modules/locale/data.json',),
    'dev/tests/test-performance-abstraction.xsh': (
        'dev/performance/abstraction/local-return-b.xsh', 'dev/performance/abstraction/record-b.xsh',
        'dev/performance/abstraction/import-b.xsh'),
    'dev/tests/test-performance-corpus-erase-sites.xsh': ('dev/performance/corpus/erase_sites.xsh',),
    'dev/tests/test-performance-corpus-spans.xsh': (
        'dev/performance/corpus/apply_spans.xsh', 'dev/performance/corpus/append_probes.xsh'),
    'dev/tests/test-performance-corpus-tools.xsh': (
        'dev/performance/corpus/compare_tree.xsh', 'dev/performance/corpus/typing/cohort.xsh',
        'dev/performance/corpus/typing/validate.xsh', 'dev/performance/corpus/typing/view_digest.xsh'),
    TEST_FROZEN_WITNESSES: (
        'dev/performance/corpus/frozen_witnesses.xsh', 'dev/performance/corpus/effect-facts-targets.tsv',
        'dev/performance/corpus/effect-facts-r6.tsv'),
    'dev/tests/test-performance-worker-dag.xsh': (
        'dev/performance/worker_dag/driver.xsh', 'dev/performance/worker_dag/worker.xsh'),
    'dev/tests/test-performance-pinned-launch.xsh': ('dev/performance/pinned_launch/launch.sh',),
    'dev/tests/test-performance-profile-bench.xsh': ('bench/stdlib-port/cold_trivial.xsh',),
    'dev/tests/test-performance-fingerprint.xsh': (
        'dev/performance/cli/fingerprint.xsh', 'dev/performance/fingerprint/confined-read.xsh',
        'dev/performance/fingerprint/confined-stream.xsh', 'dev/performance/fingerprint/path-hash.xsh',
        'dev/performance/fingerprint/spool.xsh', 'dev/performance/fingerprint/stream.xsh'),
    'dev/tests/test-util-linux-check.xsh': (
        'core/tests/test-lslocks.xsh', 'core/tests/test-lsipc.xsh', 'core/tests/test-lsmem.xsh',
        'core/tests/test-mountpoint.xsh', 'core/tests/test-namei.xsh'),
}
REPOSITORY_CONTRACTS = 'dev/tests/test-repository-contracts.xsh'
REPOSITORY_CONTRACT_FIXTURES = frozenset({
    'dev/checks/ignored-options-baseline.json', 'dev/checks/kernel-reads-baseline.json',
    'dev/checks/upstream.lock.json', 'dev/checks/surface.json', 'dev/checks/inventory.json',
    'core/aliases.json',
    'core/tests/origins/exclusions.json', 'core/tests/origins/freeze.json', 'core/tests/origins/exceptions.json',
})


@contextlib.contextmanager
def git_objects() -> Iterator[subprocess.Popen[bytes]]:
    command = ['git', '-C', str(XSH_REPO), 'cat-file', '--batch']
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
        yield process
    if process.returncode:
        raise subprocess.CalledProcessError(process.returncode, command)


class TargetTree:
    """Files of the XSH repository at one revision, read through git."""
    trees: dict[str, 'TargetTree'] = {}
    readers = contextlib.ExitStack()

    def __init__(self, target: str):
        self.target = target
        listed = subprocess.run(['git', '-C', str(XSH_REPO), 'ls-tree', '-r', '-z', target],
                                capture_output=True, text=True, check=True).stdout
        entries = [entry.split('\t', 1) for entry in listed.split('\0') if entry]
        self.paths = set(path for _, path in entries)
        self.symlinks = set(path for meta, path in entries if meta.startswith('120000 '))
        self.executables = set(path for meta, path in entries if meta.startswith('100755 '))
        self.blobs: dict[str, bytes] = {}
        self.objects = self.readers.enter_context(git_objects())

    @classmethod
    def at(cls, target: str) -> 'TargetTree':
        if target not in cls.trees:
            cls.trees[target] = TargetTree(target)
        return cls.trees[target]

    def read(self, rel: str) -> bytes | None:
        if rel not in self.paths:
            return None
        if rel not in self.blobs:
            query = f'{self.target}:{rel}'
            requests, replies = self.objects.stdin, self.objects.stdout
            assert requests is not None and replies is not None
            requests.write(os.fsencode(query) + b'\n')
            requests.flush()
            header = replies.readline().split()
            if len(header) != 3:
                raise ValueError(f'git could not read {query}: {header!r}')
            _, kind, raw_size = header
            size = int(raw_size)
            contents = replies.read(size)
            if len(contents) != size or replies.read(1) != b'\n':
                raise ValueError(f'incomplete git object for {query}')
            if kind != b'blob':
                contents = subprocess.run(['git', '-C', str(XSH_REPO), 'show', query],
                                          capture_output=True, check=True).stdout
            self.blobs[rel] = contents
        return self.blobs[rel]

    def project(self, entry: str) -> tuple[str | None, list[str]]:
        """The nearest xsht-config.ini at or above `entry` and its module roots."""
        directory = posixpath.dirname(entry)
        while True:
            config = posixpath.join(directory, 'xsht-config.ini') if directory else 'xsht-config.ini'
            if config in self.paths:
                roots = module_path(self.read(config).decode('utf-8'))
                return config, [posixpath.normpath(posixpath.join(directory, root)) for root in roots or ['.']]
            if not directory:
                return None, []
            directory = posixpath.dirname(directory)

    def staged(self, rel: str) -> Staged:
        """Stage a path with its recorded link target or executable bit."""
        data = self.read(rel)
        assert data is not None, rel
        if rel in self.symlinks:
            return Link(os.fsdecode(data))
        if rel in self.executables:
            return Executable(data)
        return data

    @cache
    def imports(self, path: str) -> tuple[str, ...]:
        return tuple(match.group(1).decode().replace('.', '/') + '.xsh'
                     for match in USE.finditer(self.read(path) or b''))

    @cached_property
    def directories(self) -> dict[str, list[str]]:
        descendants: dict[str, list[str]] = {}
        for path in self.paths:
            for slash in re.finditer('/', path):
                descendants.setdefault(path[:slash.end()], []).append(path)
        return descendants

    def closure(self, entry: str) -> dict[str, Staged]:
        """Every user module `entry` imports, transitively, resolved as XSH
        resolves them: beside the importing file, then through the project
        module roots. XSH_MODULE_PATH is never set. The project config is
        included when there is one, so the roots resolve the same way."""
        config, roots = self.project(entry)
        staged: dict[str, Staged] = {}
        pending = [entry]
        while pending:
            importer = pending.pop()
            for relative in self.imports(importer):
                for base in [posixpath.dirname(importer), *roots]:
                    path = posixpath.normpath(posixpath.join(base, relative))
                    if path in self.paths:
                        if path != entry and path not in staged:
                            data = self.staged(path)
                            staged[path] = data
                            pending.append(path)
                            if isinstance(data, Link):
                                linked = posixpath.normpath(posixpath.join(posixpath.dirname(path), data.target))
                                if linked not in self.paths and linked != posixpath.dirname(path):
                                    die(f'{path}: link target {data.target} is neither a file of the case tree nor the staged parent')
                                if linked in self.paths and linked != entry and linked not in staged:
                                    staged[linked] = self.staged(linked)
                                    pending.append(linked)
                        break
        if staged and config is not None:
            staged[config] = self.read(config)
        return self.with_test_roots(staged)

    def with_test_roots(self, staged: dict[str, Staged]) -> dict[str, Staged]:
        """xsht test refuses a project whose `test_roots` name a directory
        that does not exist, so the ones of a staged tree config are staged
        empty."""
        config = staged.get('xsht-config.ini')
        if not isinstance(config, bytes) or 'xsht-config.ini' not in self.paths:
            return staged
        roots = config_list(config.decode('utf-8'), 'test_roots')
        return {**{root: Directory() for root in roots if f'{root}/' in self.directories}, **staged}

    def native_files(self, entry: str) -> dict[str, Staged]:
        return self.with_test_roots(self.native_closure(entry))

    def native_closure(self, entry: str) -> dict[str, Staged]:
        """The native test, its imports, and the fixtures their path literals
        name. TestContext paths resolve relative to the original test file."""
        if entry not in self.paths:
            die(f'native test file {entry} is not at {self.target}')
        staged = self.closure(entry)
        staged[entry] = self.staged(entry)
        test_dir = posixpath.dirname(entry)
        for path in tuple(staged):
            if path.endswith('.xsh'):
                staged.update(self.source_fixtures(path, test_dir))
        for path in DEV_FIXTURES.get(entry, ()):
            staged[path] = self.staged(path)
            if path.endswith('.xsh'):
                staged.update(self.closure(path))
        if entry == TEST_ROUTE:
            staged.update((path, self.staged(path)) for path in self.paths
                          if path.startswith(('bench/codemode/tasks/dev/', 'bench/codemode/tasks/held/'))
                          or (posixpath.dirname(path) == 'bench/codemode/contexts' and path.endswith('.md'))
                          or (posixpath.dirname(path) == 'bench/codemode/harness_xsh' and path.endswith('.xsh')))
        if entry in (TEST_ORCHESTRATION, TEST_LUNA_QUEUE):
            staged.update((path, self.staged(path)) for path in self.paths
                          if path.startswith(('bench/codemode/tasks/dev/', 'bench/codemode/tasks/pre/'))
                          or (posixpath.dirname(path) == 'bench/codemode/contexts' and path.endswith('.md')))
        if entry == TEST_FROZEN_WITNESSES:
            corpus = self.read('dev/performance/corpus/frozen_witness_corpus.xsh') or b''
            commits = re.findall(rb'^export const CHECKPOINT = "([0-9a-f]{40})"$', corpus, re.M)
            if len(commits) != 1:
                die(f'expected one frozen corpus checkpoint at {self.target}')
            staged['.git'] = GitCheckpoint(commits[0].decode())
            staged.update((path, self.staged(path)) for path in self.directories['dev/performance/corpus/witnesses/'])
        if entry == 'dev/tests/test-performance-matrix.xsh':
            matrix = self.read('dev/performance/matrix.xsh') or b''
            for name in re.findall(rb'"((?:bench|core|dev)/[^"\s:]+\.xsh)(?::\d+)?"', matrix):
                path = name.decode()
                if path in self.paths:
                    staged[path] = self.staged(path)
            staged.update((path, self.staged(path)) for path in self.directories['dev/performance/oracle_mutants/'])
        if entry == REPOSITORY_CONTRACTS:
            staged.update((path, self.staged(path)) for path in self.paths if
                          path in REPOSITORY_CONTRACT_FIXTURES or
                          (path.endswith('.xsh') and (posixpath.dirname(path) == 'core' or
                                                      path.startswith(('core/tests/', 'tests/xsh/')))))
        if entry == TEST_BENCH:
            staged.update(self.closure('dev/main.xsh'))
            for path in ('dev/main.xsh', 'dev/images.lock', 'dev/performance/anchors.json', 'Cargo.toml',
                         'rust-toolchain.toml', 'xsht-config.ini', 'dev/tests/test-consolidation-fixtures.xsh',
                         'dev/tests/test-consolidation-harness.xsh', 'dev/tests/test-consolidation-prepare.xsh',
                         'dev/tests/test-stdlib-port.xsh'):
                staged[path] = self.staged(path)
        if entry == TEST_CHECK_INVENTORY:
            staged.update((path, self.staged(path)) for path in self.paths if
                          path == 'xsh-lean.md' or path.startswith(('formal/', 'dev/verify/aeneas/')) or
                          (path.startswith(('src/', 'crates/xsh-registry/src/')) and path.endswith('.rs')))
        if entry == TEST_CHECK_WORKFLOWS:
            staged.update((path, self.staged(path)) for path in self.paths if path.startswith('.github/workflows/'))
            for path in ('dev/main.xsh', 'Makefile'):
                staged[path] = self.staged(path)
        if entry == TEST_CORE_CASES:
            script = 'dev/performance/core-cases.xsh'
            staged.update(self.closure(script))
            staged[script] = self.staged(script)
        if entry == TEST_GATES:
            lane = self.read('dev/gate_lane.xsh') or b''
            inputs = {name.decode() for name in re.findall(rb'"([^"\s]+\.xsh)::', lane)}
            for applet in re.findall(rb'"core/([^/"\s]+\.xsh)"', self.read(entry) or b''):
                inputs.add('core/tests/test-' + applet.decode())
            manifest = tomllib.loads((self.read('Cargo.toml') or b'').decode())
            for member in ['', *manifest['workspace']['members']]:
                inputs.add(posixpath.join(member, 'Cargo.toml'))
                inputs.add(posixpath.join(member, 'src/lib.rs'))
                tests = posixpath.join(member, 'tests')
                inputs.update(path for path in self.directories.get(tests + '/', ())
                              if posixpath.dirname(path) == tests and path.endswith('.rs'))
            staged.update((path, self.staged(path)) for path in sorted(inputs & self.paths))
        if entry == TEST_HOST_TRACE:
            staged.update((path, self.staged(path)) for path in self.paths if path.startswith('formal/corpus/host/'))
        if entry == TEST_FS:
            staged['docs/SPEC.md'] = self.staged('docs/SPEC.md')
            staged['.git'] = Directory()
        if entry == TEST_LIFECYCLE:
            staged['Dockerfile.test'] = self.staged('Dockerfile.test')
            staged['.work/tmp'] = Directory()
        if entry == TEST_STDLIB_PORT:
            for script in ('dev/performance/stdlib-port-parity.xsh', 'dev/performance/stdlib-port-run.xsh'):
                staged.update(self.closure(script))
                staged[script] = self.staged(script)
            staged.update((path, self.staged(path)) for path in self.paths if path.startswith('bench/stdlib-port/'))
        if entry == TEST_TOOLING_TEST:
            for script in ('tests/xsh/basic.xsh', 'tests/xsh/stdlib/dns.xsh'):
                staged.update(self.closure(script))
                staged[script] = self.staged(script)
        return staged

    @cache
    def source_fixtures(self, source_path: str, test_dir: str) -> dict[str, Staged]:
        staged: dict[str, Staged] = {}
        source = self.read(source_path) or b''
        cwd_prefixes = ('{fs.cwd()?}/', *(f'{{{name.decode()}}}/' for name in CWD_BINDING.findall(source)))
        for match in PATH_LITERAL.finditer(source):
            literal = match.group(1).decode('utf-8', 'replace')
            for prefix in cwd_prefixes:
                if literal.startswith(prefix):
                    literal = literal[len(prefix):]
                    break
            for parent, base in (('{ctx.file.parent()}/', test_dir), ('{ctx.file.parent().parent()}/', posixpath.dirname(test_dir))):
                if literal.startswith(parent):
                    literal = posixpath.normpath(posixpath.join(base, literal[len(parent):]))
                    break
            from_core = CORE_DIR.match(literal)
            if from_core:
                base = posixpath.dirname(test_dir)
                if from_core.group(1):
                    base = posixpath.dirname(base)
                literal = posixpath.normpath(posixpath.join(base, literal[from_core.end():]))
            prefix = literal.split('{', 1)[0]
            if from_core and literal != prefix:
                pattern = '[^/]*'.join(re.escape(part) for part in re.split(r'\{[^{}]*\}', literal))
                fixture = re.compile(pattern + r'(?:/.*)?')
                named = [path for path in self.paths if fixture.fullmatch(path)]
            elif literal != prefix or prefix.endswith('/'):
                directory = prefix.rsplit('/', 1)[0] + '/'
                named = self.directories.get(directory, [])
            else:
                named = [prefix] if prefix in self.paths else self.directories.get(prefix + '/', [])
            for path in named:
                if path not in staged:
                    staged[path] = self.staged(path)
                    if path.endswith('.xsh'):
                        staged.update(self.closure(path))
        for path in tuple(staged):
            parts = path.split('/')
            for depth in range(1, len(parts)):
                links = '/'.join(parts[:depth]) + '.links.tsv'
                if links in self.paths and links not in staged:
                    staged[links] = self.staged(links)
        operands = [match.group(1) for match in XSH_OPERAND.finditer(source)]
        joined_lines = re.sub(rb'\\\r?\n', b' ', source)
        for invocation in XSHT_INVOCATION.finditer(joined_lines):
            command, arguments = invocation.groups()
            args = iter(XSHT_ARGUMENT.findall(arguments))
            for arg in args:
                if arg in XSHT_OPTION_VALUES:
                    next(args, None)
                    continue
                if arg.startswith(b'-'):
                    continue
                literal = arg.strip(b'"')
                if XSHT_SCRIPT.fullmatch(literal):
                    operands.append(literal)
                if command in (b'trace', b'profile'):
                    break
        for operand in operands:
            script = posixpath.normpath(operand.decode('utf-8', 'replace'))
            if script in self.paths and script != source_path and script not in staged:
                staged[script] = self.staged(script)
                staged.update(self.closure(script))
        return staged


class LocalTree(TargetTree):
    """The authored cases under apps/zxsh/parity/, read from disk. Symbolic
    links are listed in links.tsv (path, target relative to its directory)
    because git checkouts cannot hold them on every filesystem."""

    def __init__(self):
        root = APP / 'parity'
        self.target = 'local'
        self.links = dict(line.split('\t') for line in (root / 'links.tsv').read_text(encoding='utf-8').splitlines())
        self.paths = {p.relative_to(root).as_posix() for p in root.rglob('*') if p.is_file()} | self.links.keys()
        self.blobs = {}
        self.root = root

    def read(self, rel: str) -> bytes | None:
        if rel in self.links:
            rel = posixpath.normpath(posixpath.join(posixpath.dirname(rel), self.links[rel]))
        return (self.root / rel).read_bytes() if rel in self.paths else None

    def staged(self, rel: str) -> Staged:
        if rel in self.links:
            return Link(self.links[rel])
        return (self.root / rel).read_bytes()


@cache
def local_tree() -> LocalTree:
    return LocalTree()


@cache
def module_path(config: str) -> tuple[str, ...]:
    return config_list(config, 'module_path')


def config_list(config: str, name: str) -> tuple[str, ...]:
    """The entries of `name` in a config's top section: one value, then
    indented continuation lines."""
    entries: list[str] = []
    collecting = False
    for line in config.splitlines():
        if line.startswith('['):
            break
        if collecting and line[:1] in (' ', '\t') and line.strip() and not line.strip().startswith('#'):
            entries.append(line.strip())
            continue
        collecting = False
        key, separator, value = line.partition('=')
        if separator and key.strip() == name:
            collecting = True
            if value.strip():
                entries.append(value.strip())
    return tuple(entries)


def staging(case: Case, target: str, script: bytes) -> tuple[str, dict[str, Staged]]:
    """The script operand and every file to stage. A case without user
    modules is staged under its basename; one with modules keeps its path
    relative to the repository, with its closure beside it."""
    kind, _, rel = case.source.partition(':')
    tree = TargetTree.at(target) if kind == 'xsh' else local_tree()
    if case.mode == 'xsht-cli':
        name = Path(rel).name
        prefix = posixpath.join(posixpath.dirname(rel), 'fixtures') + '/'
        fixtures = {path.removeprefix(prefix): tree.staged(path) for path in tree.paths if path.startswith(prefix)}
        return name, {**fixtures, name: script}
    modules = tree.closure(rel)
    if modules:
        return rel, {**modules, rel: script}
    name = Path(rel).name
    return name, {name: script}


FIXTURE_TOOLS: dict[str, tuple[str, ...]] = {
    'python3': ('--version',),
    'python3.15': ('--version',),
    'openssl': ('version',),
}


@dataclass(frozen=True)
class FixtureTool:
    path: Path | None
    version: str | None


def resolve_fixture_tools(names: dict[str, tuple[str, ...]]) -> dict[str, FixtureTool]:
    """The programs the reference's tests launched by name when it recorded
    their outcomes (apps/zxsh/compat/reference/README.md), found on the
    invoking PATH. python3 is the interpreter running this script."""
    found: dict[str, FixtureTool] = {}
    for name, version_args in names.items():
        located = sys.executable if name == 'python3' else shutil.which(name)
        if located is None:
            found[name] = FixtureTool(None, None)
            continue
        path = Path(located).resolve()
        try:
            result = subprocess.run([str(path), *version_args], stdin=subprocess.DEVNULL, capture_output=True,
                                    text=True, errors='replace', timeout=DEFAULT_TIMEOUT)
            lines = (result.stdout.strip() or result.stderr.strip()).splitlines()
            version = lines[0] if lines else None
        except (OSError, subprocess.SubprocessError):
            version = None
        found[name] = FixtureTool(path, version)
    return found


@cache
def fixture_tools() -> dict[str, FixtureTool]:
    return resolve_fixture_tools(FIXTURE_TOOLS)


def describe_fixture_tools(tools: dict[str, FixtureTool]) -> dict[str, dict[str, str | None]]:
    return {name: {'path': None if tool.path is None else str(tool.path), 'version': tool.version}
            for name, tool in tools.items()}


def fixture_tools_needed(files: dict[str, Staged], names: Iterable[str]) -> list[str]:
    """The fixture tools a staged tree launches by bare name."""
    sources = [data.data if isinstance(data, Executable) else data for rel, data in files.items()
               if rel.endswith('.xsh') and isinstance(data, (bytes, Executable))]
    return sorted(name for name in names
                  if any(re.search(rb'(?<![\w./-])' + re.escape(name.encode()) + rb'(?![\w.-])', source)
                         for source in sources))


def linked_fixture_tools(needed: list[str], tools: dict[str, FixtureTool]) -> dict[str, Path]:
    return {name: tools[name].path for name in needed if tools[name].path is not None}


def missing_fixture_tools(needed: list[str], tools: dict[str, FixtureTool]) -> list[str]:
    return [name for name in needed if tools[name].path is None]


def print_fixture_tools(tools: dict[str, FixtureTool]) -> None:
    print('zxsh-parity: fixture tools: ' + '; '.join(
        f'{name} {"missing" if tool.path is None else f"{tool.path} ({tool.version})"}' for name, tool in tools.items()))


def fixture_tool_failure(label: str, missing: list[str]) -> str:
    return (f'{label} launches the fixture tool(s) {", ".join(missing)}, which the invoking PATH lacks; '
            f'put them on PATH and rerun')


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


def describe_file(path: str, rel: str, problems: list[str]) -> str:
    """A regular file's digest, read through a descriptor that is checked to
    be a regular file, so a path swapped for a FIFO is never read."""
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError as error:
        problems.append(f'could not observe {rel}: errno {error.errno}')
        return 'unreadable'
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode):
            problems.append(f'{rel} changed kind during observation')
            return 'incomplete'
        if info.st_size > SNAPSHOT_FILE_BYTES:
            problems.append(f'{rel} exceeds the {SNAPSHOT_FILE_BYTES}-byte observation limit')
            return 'incomplete'
        digest = hashlib.sha256()
        remaining = SNAPSHOT_FILE_BYTES + 1
        while remaining > 0:
            chunk = os.read(fd, min(remaining, 1 << 20))
            if not chunk:
                break
            digest.update(chunk)
            remaining -= len(chunk)
        if remaining == 0:
            problems.append(f'{rel} exceeds the {SNAPSHOT_FILE_BYTES}-byte observation limit')
            return 'incomplete'
        return f'file {stat.S_IMODE(info.st_mode):04o} {digest.hexdigest()}'
    finally:
        os.close(fd)


def snapshot(directory: Path, problems: list[str]) -> dict[str, str]:
    """Every entry under `directory`, including the temporary tree, by kind.
    Nothing is opened except regular files; symbolic links are not followed."""
    effects: dict[str, str] = {}
    pending = [directory]
    walked = 0
    while pending:
        current = pending.pop()
        try:
            entries = sorted(os.scandir(current), key=lambda e: e.name)
        except OSError as error:
            effects[Path(current).relative_to(directory).as_posix() + '/'] = f'unlistable {error.errno}'
            continue
        for entry in entries:
            walked += 1
            if walked > SNAPSHOT_ENTRIES:
                problems.append(f'left more than {SNAPSHOT_ENTRIES} entries')
                return effects
            rel = Path(entry.path).relative_to(directory).as_posix()
            mode = entry.stat(follow_symlinks=False).st_mode
            if stat.S_ISLNK(mode):
                effects[rel] = 'symlink ' + os.readlink(entry.path)
            elif stat.S_ISDIR(mode):
                effects[rel] = f'dir {stat.S_IMODE(mode):04o}'
                pending.append(Path(entry.path))
            elif stat.S_ISREG(mode):
                effects[rel] = describe_file(entry.path, rel, problems)
            elif stat.S_ISFIFO(mode):
                effects[rel] = 'fifo'
            elif stat.S_ISSOCK(mode):
                effects[rel] = 'socket'
            elif stat.S_ISCHR(mode):
                effects[rel] = 'char-device'
            elif stat.S_ISBLK(mode):
                effects[rel] = 'block-device'
            else:
                effects[rel] = f'other {stat.S_IFMT(mode):o}'
    return effects


def group_alive(pgid: int) -> bool:
    try:
        os.killpg(pgid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def kill_group(pgid: int) -> None:
    try:
        os.killpg(pgid, signal.SIGKILL)
    except ProcessLookupError:
        pass


def session_groups(session: int) -> set[int]:
    try:
        processes = subprocess.run(['/bin/ps', '-A', '-o', 'pid,stat'], capture_output=True,
                                   env={'LC_ALL': 'C'}, text=True, check=True, timeout=SETTLE)
    except subprocess.SubprocessError as error:
        raise ValueError(f'cannot inspect process session {session}: {error}') from error
    groups = set()
    for line in processes.stdout.splitlines()[1:]:
        pid_text, state = line.split(maxsplit=1)
        if state.startswith('Z'):
            continue
        pid = int(pid_text)
        try:
            pgid = os.getpgid(pid)
            if os.getsid(pid) == session:
                groups.add(pgid)
        except ProcessLookupError:
            pass
    return groups


def stop_session(child: subprocess.Popen) -> bool:
    """Native test runners put nested commands in separate groups within the session."""
    kill_group(child.pid)
    deadline = time.monotonic() + SETTLE
    while groups := session_groups(child.pid):
        for group in groups:
            kill_group(group)
        if time.monotonic() >= deadline:
            return False
        time.sleep(0.02)
    try:
        child.wait(timeout=max(0.0, deadline - time.monotonic()))
    except subprocess.TimeoutExpired:
        return False
    return True


@dataclass
class ProcessOutput:
    status: int | None
    stdout: bytes
    stderr: bytes
    wall_seconds: float
    watchdog_only: bool


def collect(child: subprocess.Popen, timeout: float, problems: list[str]) -> ProcessOutput:
    """Reads both streams while the child runs, stopping it as soon as either
    exceeds OUTPUT_LIMIT or the watchdog fires. Returns its wait status."""
    assert child.stdout is not None and child.stderr is not None
    buffers = {child.stdout: bytearray(), child.stderr: bytearray()}
    names = {child.stdout: 'stdout', child.stderr: 'stderr'}
    selector = selectors.DefaultSelector()
    started = time.monotonic()
    deadline = started + timeout
    exited_at: float | None = None
    timed_out = False
    cleanup_verified = False
    overflow = False

    def drain(wait: float) -> None:
        nonlocal overflow
        for key, _ in selector.select(wait):
            stream = key.fileobj
            try:
                chunk = os.read(stream.fileno(), 65536)
            except BlockingIOError:
                continue
            if not chunk:
                selector.unregister(stream)
                continue
            room = OUTPUT_LIMIT + 1 - len(buffers[stream])
            buffers[stream] += chunk[:max(room, 0)]
            if not overflow and len(buffers[stream]) > OUTPUT_LIMIT:
                problems.append(f'{names[stream]} exceeded {OUTPUT_LIMIT} bytes while running')
                overflow = True

    try:
        for stream in buffers:
            os.set_blocking(stream.fileno(), False)
            selector.register(stream, selectors.EVENT_READ)
        while True:
            drain(0.02)
            now = time.monotonic()
            if child.poll() is not None and exited_at is None:
                exited_at = now
            if overflow:
                break
            if not selector.get_map():
                if exited_at is not None:
                    break
            if exited_at is not None and now - exited_at > SETTLE:
                break
            if exited_at is None and now > deadline:
                problems.append(f'timed out after {timeout:g}s')
                timed_out = True
                break
        if timed_out or overflow:
            cleanup_verified = stop_session(child)
            if not cleanup_verified:
                problems.append('left processes running after forced cleanup')
        else:
            settled = time.monotonic() + SETTLE
            while not overflow and group_alive(child.pid) and time.monotonic() < settled:
                drain(0.02)
            # Capture and archive probes deliberately outlive the leader in
            # separate groups. Keep them inside the original watchdog.
            sibling_deadline = min(deadline, time.monotonic() + 3 * SETTLE)
            siblings = session_groups(child.pid)
            while siblings and not overflow and not group_alive(child.pid) and time.monotonic() < sibling_deadline:
                drain(0.05)
                siblings = session_groups(child.pid)
            if group_alive(child.pid) or siblings:
                problems.append('left processes running after exit')
                if not stop_session(child):
                    problems.append('left processes running after forced cleanup')
        end = time.monotonic() + SETTLE
        while selector.get_map() and time.monotonic() < end:
            drain(0.02)
    except BaseException as error:
        try:
            if not stop_session(child):
                error.add_note('processes survived forced cleanup')
        except (OSError, ValueError, subprocess.SubprocessError) as cleanup_error:
            error.add_note(f'could not verify process cleanup: {cleanup_error}')
        raise
    finally:
        selector.close()
        for stream in buffers:
            stream.close()
    status = child.poll()
    ended_at = exited_at if exited_at is not None else now
    return ProcessOutput(status, bytes(buffers[child.stdout][:OUTPUT_LIMIT]),
                         bytes(buffers[child.stderr][:OUTPUT_LIMIT]), ended_at - started,
                         timed_out and cleanup_verified and not overflow)


def observe(binary: Path, case: Case, operand: str, files: dict[str, Staged], workdir: Path, timeout: float,
            tools: dict[str, Path] | None = None) -> Observation:
    """Runs `binary operand ARGS` in a fresh `workdir` holding `files`, with
    each of `tools` on PATH under its name. Its effects are the entries that
    differ from that staged tree afterwards."""
    workdir.mkdir(parents=True)
    (workdir / 'tmp').mkdir()
    stage(workdir, files)
    problems: list[str] = []
    staged = snapshot(workdir, problems)
    wires = workdir.parent / f'{workdir.name}-path'
    wire_log = workdir.parent / f'{workdir.name}-tripwire.log'
    tripwires(wires, wire_log)
    if case.mode == 'xsht-test':
        (wires / 'xsht').symlink_to(binary.resolve())
    for name, tool in (tools or {}).items():
        (wires / name).symlink_to(tool)
    env = {
        'XSH_PREPARED_CACHE': 'off',
        **case.env,
        'PATH': f'{wires}:{SYSTEM_PATH}',
        'HOME': str(workdir),
        'TMPDIR': str(workdir / 'tmp'),
        'LANG': 'C.UTF-8',
        'LC_ALL': 'C.UTF-8',
    }
    child = subprocess.Popen(
        [str(binary), 'test', *case.args] if case.mode == 'xsht-test'
        else [str(binary), *(operand if arg == '{file}' else arg for arg in case.args)] if case.mode == 'xsht-cli'
        else [sys.executable, '-I', operand, str(binary), *case.args] if case.mode == 'xsh-test-helper'
        else [str(binary), 'lint', *case.args, operand] if case.mode == 'xsht-lint'
        else [str(binary), 'check', *case.args, operand] if case.mode == 'xsht-check'
        else [str(binary), *(['trace'] if case.mode == 'xsht-trace' else []), operand, *case.args],
        cwd=workdir,
        env=env,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        start_new_session=True,
        restore_signals=True,
    )
    result = collect(child, timeout, problems)
    status, stdout, stderr = result.status, result.stdout, result.stderr
    if wire_log.exists():
        problems.append('invoked an interpreter through PATH: ' + wire_log.read_text(encoding='utf-8').strip())
    termination = None
    if status is not None:
        termination = Termination('signal', -status) if status < 0 else Termination('exit', status)
    for needle, replacement in ((str(binary).encode(), b'<xsh-bin>'), (str(workdir).encode(), b'<cwd>')):
        stdout = stdout.replace(needle, replacement)
        stderr = stderr.replace(needle, replacement)
    after = snapshot(workdir, problems)
    effects = {rel: kind for rel, kind in after.items() if staged.get(rel) != kind}
    effects.update({rel: 'removed' for rel in staged if rel not in after})
    return Observation(termination, stdout, stderr, effects, problems)


def reference_invalid(reference: Observation, missing_module: bool = False, *, expected_signal: int | None = None) -> list[str]:
    """Why the reference run cannot serve as an oracle, if it cannot."""
    reasons = [f'reference {problem}' for problem in reference.problems]
    if (reference.termination is not None and reference.termination.kind == 'signal'
            and reference.termination.value != expected_signal):
        reasons.append(f'reference crashed: killed by signal {reference.termination.value}')
    if reference.exited(101) and b'panicked at' in reference.stderr:
        reasons.append('reference crashed: it panicked')
    if not missing_module and b'err[check.unknown-module]' in reference.stderr and b'module search tried' in reference.stderr:
        reasons.append('reference setup failure: a module the case imports was not staged')
    return reasons


DIAGNOSTIC = re.compile(rb'^err\[([^\]]+)\]: ')
LOCATION = re.compile(rb'^  \S+:(\d+:\d+)$')
RUNTIME = re.compile(rb'^err: (?:([A-Za-z][A-Za-z0-9_.-]*): )?')
AT = re.compile(rb'^at \S+:(\d+:\d+-\d+:\d+)$')
FRAME = re.compile(rb'^  \d+\. (proc|pure|test) (\S+) at \S+:(\d+:\d+-\d+:\d+)$')


def diagnostic_skeleton(stderr: bytes) -> tuple[bytes, list[tuple]]:
    """Stderr split where the first diagnostic starts: what the program wrote
    before it, kept whole, and the structure of what follows. The structure
    is each diagnostic's code and line:column, each runtime error's kind,
    each `at` range and each call-path frame; message text, labels,
    excerpts, notes and help are left out."""
    lines = stderr.split(b'\n')
    start = next((i for i, line in enumerate(lines) if DIAGNOSTIC.match(line) or RUNTIME.match(line)), len(lines))
    skeleton: list[tuple] = []
    expect_location = False
    for line in lines[start:]:
        if m := DIAGNOSTIC.match(line):
            skeleton.append(('diagnostic', m.group(1)))
            expect_location = True
            continue
        if expect_location and (m := LOCATION.match(line)):
            skeleton.append(('location', m.group(1)))
            expect_location = False
            continue
        if m := RUNTIME.match(line):
            skeleton.append(('runtime', m.group(1) or b'-'))
        elif m := AT.match(line):
            skeleton.append(('at', m.group(1)))
        elif m := FRAME.match(line):
            skeleton.append(('frame', m.group(1), m.group(2), m.group(3)))
    return b'\n'.join(lines[:start]), skeleton


# `xsht lint` ends stderr with the files it read and its wall and thread
# times; zxsht prints no such line. The findings before it are compared.
LINT_SUMMARY = re.compile(rb'^xsht lint: \d+ files? in [^\n]*\n', re.M)
# `xsht check` ends stderr with the same line; its file count and stages are
# compared, its wall and thread times are not.
CHECK_SUMMARY = re.compile(rb'^xsht check: \d+ files? in [^\n]*$', re.M)
SECONDS = re.compile(rb'\d+\.\d+s')


def check_timing_free(stderr: bytes) -> bytes:
    return CHECK_SUMMARY.sub(lambda line: SECONDS.sub(b'_s', line.group(0)), stderr)


TEST_HEADER = re.compile(rb'^running (\d+) tests?$')
TEST_RESULT = re.compile(rb'^(\S+ \.\.\. (?:ok|FAILED|TIMEOUT|skipped: .*?))(?: \d+(?:\.\d+)?(?:ns|\xc2\xb5s|us|ms|s))?$')


def test_report(stdout: bytes) -> bytes:
    """`xsht test` stdout without what only describes the run: the
    `running N tests` line, each result's wall time and the order in which
    concurrent tests finished. Each run of result lines is sorted; every
    other line is kept in place. A header whose count disagrees with the
    result lines leaves the report unchanged, so it still differs."""
    lines = stdout.split(b'\n')
    header = TEST_HEADER.match(lines[0]) if lines else None
    if header:
        lines = lines[1:]
    kept: list[bytes] = []
    results: list[bytes] = []
    count = 0
    for line in lines:
        if m := TEST_RESULT.match(line):
            results.append(m.group(1))
            count += 1
            continue
        kept.extend(sorted(results))
        results = []
        kept.append(line)
    kept.extend(sorted(results))
    if header and int(header.group(1)) != count:
        return stdout
    return b'\n'.join(kept)


def differences(reference: Observation, candidate: Observation, *, trace: bool = False,
                tests: bool = False, lint: bool = False, check: bool = False) -> list[str]:
    found = [f'candidate {problem}' for problem in candidate.problems]
    if reference.termination != candidate.termination:
        found.append(f'termination {reference.termination} != {candidate.termination}')
    for name in ('stdout', 'stderr'):
        want = getattr(reference, name)
        got = getattr(candidate, name)
        if want == got:
            continue
        if name == 'stdout' and tests and test_report(want) == test_report(got):
            continue
        if name == 'stderr' and check:
            want, got = check_timing_free(want), check_timing_free(got)
            if want == got:
                continue
        if name == 'stderr' and lint:
            want, got = LINT_SUMMARY.sub(b'', want), LINT_SUMMARY.sub(b'', got)
            if want == got:
                continue
        if name == 'stderr' and DIAGNOSTICS == 'structure' and diagnostic_skeleton(want) == diagnostic_skeleton(got):
            if not trace or want.partition(b'\ntrace summary\n')[1:] == got.partition(b'\ntrace summary\n')[1:]:
                continue
        found.append(f'{name} differs:\n--- reference\n{want.decode(errors="replace")}--- candidate\n{got.decode(errors="replace")}')
    if reference.effects != candidate.effects:
        found.append(f'effects differ: {reference.effects} != {candidate.effects}')
    return found


def refused_unsupported(candidate: Observation) -> bool:
    """zxsh refused the file while preparing it: nothing ran."""
    return (
        candidate.exited(2)
        and candidate.stdout == b''
        and candidate.stderr.startswith(b'err[')
        and b'err[zxsh.unsupported]' in candidate.stderr
        and not candidate.effects
        and not candidate.problems
    )


def module_searches(stderr: bytes) -> list[bytes]:
    return re.findall(rb'^ +[-]+ (module search tried [^\r\n]+)', stderr, flags=re.M)


def judge(reference: Observation, candidate: Observation, allow_unsupported: bool, missing_module: bool = False,
          *, trace: bool = False, tests: bool = False, lint: bool = False, check: bool = False) -> Outcome:
    invalid = reference_invalid(reference, missing_module)
    if missing_module and (not reference.exited(2) or b'err[check.unknown-module]' not in reference.stderr
                           or not module_searches(reference.stderr)):
        invalid.append('reference did not report the expected missing module and search paths')
    if invalid:
        return Outcome('invalid', invalid, reference, candidate)
    found = differences(reference, candidate, trace=trace, tests=tests, lint=lint, check=check)
    if missing_module and module_searches(reference.stderr) != module_searches(candidate.stderr):
        found.append(f'module search differs: {module_searches(reference.stderr)!r} != {module_searches(candidate.stderr)!r}')
    if not found:
        return Outcome('match', [], reference, candidate)
    if allow_unsupported and refused_unsupported(candidate):
        return Outcome('unsupported', found, reference, candidate)
    return Outcome('differ', found, reference, candidate)


def run_case(reference: Path, candidate: Path, case: Case, target: str, base: Path, timeout: float,
             allow_unsupported: bool, fixtures: dict[str, FixtureTool] | None = None, *,
             wall_clock: bool = False, concurrent_stderr: bool = False) -> Outcome:
    script = case_bytes(case, target)
    if script is None:
        return Outcome('invalid', [f'missing: {case.source} does not exist at {target}'])
    if case.mode == 'darwin-script' and platform.system() != 'Darwin':
        return Outcome('needs_environment', ['Needs environment: this witness must run on Darwin'])
    if case.mode == 'linux-musl-script':
        if platform.system() != 'Linux':
            return Outcome('needs_environment', ['Needs environment: this witness requires Linux musl'])
        try:
            require_musl(candidate)
        except ValueError as exc:
            return Outcome('needs_environment', [f'Needs environment: {exc}'])
    operand, files = staging(case, target, script)
    if case.mode == 'xsht-test' and case.source.startswith('xsh:'):
        operand = case.source.removeprefix('xsh:')
        files = TargetTree.at(target).native_files(operand)
    elif case.mode == 'xsht-test':
        parts = Path(case.source.partition(':')[2]).parts
        if 'tests' in parts[:-1]:
            index = parts.index('tests')
            operand = Path(*parts[index:]).as_posix()
            files = {operand: script}
            ignore_file = Path(*parts[:index + 1], '.fdignore').as_posix()
            if (ignore := local_tree().read(ignore_file)) is not None:
                files['tests/.fdignore'] = ignore
        else:
            operand = f'tests/{Path(operand).name}'
            files = {operand: script}
    fixtures = fixture_tools() if fixtures is None else fixtures
    needed = fixture_tools_needed(files, fixtures)
    missing = missing_fixture_tools(needed, fixtures)
    if missing:
        return Outcome('invalid', [fixture_tool_failure(case.case_id, missing)])
    linked = linked_fixture_tools(needed, fixtures)
    ref = observe(reference, case, operand, files, base / 'reference', timeout, linked)
    cand = observe(candidate, case, operand, files, base / 'candidate', timeout, linked)
    if wall_clock:
        for observation in (ref, cand):
            observation.stdout = WALL_CLOCK_LINE.sub(b'<wall clock>', observation.stdout)
    if concurrent_stderr and sorted(ref.stderr) == sorted(cand.stderr):
        cand.stderr = ref.stderr
    if case.source == 'xsh:' + BACKUP_SCRIPT and backup_stderr(ref.stderr) == backup_stderr(cand.stderr):
        cand.stderr = ref.stderr
    cli_command = case.args[0] if case.mode == 'xsht-cli' and case.args else None
    return judge(ref, cand, allow_unsupported, case.mode == 'missing-module', trace=case.mode == 'xsht-trace',
                 tests=case.mode == 'xsht-test' or cli_command == 'test',
                 lint=case.mode == 'xsht-lint' or cli_command == 'lint',
                 check=case.mode == 'xsht-check' or cli_command == 'check')


@dataclass(frozen=True)
class SourceState:
    """The BPOZ checkout a run compares from: its commit, that commit's tree,
    and every change against it, untracked files included."""
    revision: str
    tree: str
    changes: tuple[str, ...]


def source_state(directory: Path) -> SourceState:
    status = subprocess.run(['git', '-C', str(directory), 'status', '--porcelain', '--untracked-files=all'],
                            capture_output=True, text=True, check=True).stdout
    return SourceState(git(directory, 'rev-parse', 'HEAD'), git(directory, 'rev-parse', 'HEAD^{tree}'),
                       tuple(status.splitlines()))


CandidateOrigin = Literal['none', 'build', 'supplied']
ReceiptMode = Literal['native', 'frontier', 'frontier-control', 'self-test', 'sweep', 'selection']


def run_class(target: str, reference_provenance: dict | None, source: SourceState, origin: CandidateOrigin) -> str:
    """A run qualifies only against a reference built at the target, from a
    checkout identical to its commit, with no candidate or one built from it."""
    qualifies = (reference_provenance is not None and reference_provenance.get('revision') == target
                 and not source.changes and origin != 'supplied')
    return 'qualifying' if qualifies else 'exploratory'


def candidate_record(tool: Path, origin: CandidateOrigin, mode: ReceiptMode) -> dict[str, str]:
    record = {'path': str(tool), 'sha256': digest(tool), 'origin': origin}
    if mode in ('native', 'frontier', 'sweep') and origin == 'build':
        sibling = 'zxsht' if mode == 'sweep' else 'zxsh'
        record[f'{sibling}_sha256'] = digest(tool.with_name(sibling))
        record['xsh_test_helper_sha256'] = digest(tool.with_name('xsh-test-helper'))
    return record


class Receipt:
    """What a run compared, with what, and what it found. Written before the
    run directory is removed; failing evidence is copied beside it."""

    def __init__(self, mode: ReceiptMode, target: str, reference: Path, reference_provenance: dict | None,
                 candidate: Path | None, case_set: str, origin: CandidateOrigin):
        self.started = datetime.datetime.now(datetime.timezone.utc)
        self.run_id = self.started.strftime('%Y%m%dT%H%M%SZ') + f'-{mode}-{os.getpid()}'
        self.evidence = SCRATCH / 'evidence' / self.run_id
        source = source_state(ROOT)
        self.data = {
            'run': self.run_id,
            'mode': mode,
            'class': run_class(target, reference_provenance, source, origin),
            'bpoz': {'revision': source.revision, 'tree': source.tree, 'dirty': bool(source.changes),
                     'changes': list(source.changes)},
            'target': target,
            'case_set': case_set,
            'host': {'system': platform.system(), 'release': platform.release(), 'machine': platform.machine()},
            'execution': os.environ.get('ZXSH_PARITY_EXECUTION', 'native'),
            'diagnostics': DIAGNOSTICS,
            'reference': {'path': str(reference), 'sha256': digest(reference), 'provenance': reference_provenance},
            'fixture_tools': describe_fixture_tools(fixture_tools()),
            'candidate': None if candidate is None else candidate_record(candidate, origin, mode),
            'counts': {},
            'cases': [],
        }

    def record(self, case_id: str, outcome: Outcome) -> dict:
        entry: dict = {'id': case_id, 'verdict': outcome.verdict}
        if outcome.verdict not in ('match', 'unsupported'):
            directory = self.evidence / case_id.replace('/', '__')
            directory.mkdir(parents=True, exist_ok=True)
            (directory / 'differences.txt').write_text('\n'.join(outcome.differences) + '\n', encoding='utf-8')
            for label, observation in (('reference', outcome.reference), ('candidate', outcome.candidate)):
                if observation is None:
                    continue
                (directory / f'{label}.stdout').write_bytes(observation.stdout[:EVIDENCE_BYTES])
                (directory / f'{label}.stderr').write_bytes(observation.stderr[:EVIDENCE_BYTES])
                (directory / f'{label}.json').write_text(json.dumps({
                    'termination': str(observation.termination),
                    'effects': observation.effects,
                    'problems': observation.problems,
                }, indent=1) + '\n', encoding='utf-8')
            entry['evidence'] = str(directory)
        self.data['cases'].append(entry)
        return entry

    def write(self, counts: dict) -> Path:
        self.data['counts'] = counts
        self.data['finished'] = datetime.datetime.now(datetime.timezone.utc).isoformat()
        path = SCRATCH / 'receipts' / f'{self.run_id}.json'
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(self.data, indent=1) + '\n', encoding='utf-8')
        print(f'zxsh-parity: {self.data["class"]} run; receipt {path}')
        return path


def git(directory: Path, *args: str) -> str:
    return subprocess.run(['git', '-C', str(directory), *args], capture_output=True, text=True, check=True).stdout.strip()


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def staging_checkout() -> Path:
    common = Path(git(ROOT, 'rev-parse', '--path-format=absolute', '--git-common-dir'))
    return (common.parent if common.name == '.git' else ROOT).resolve()


def new_run_dir(directory: Path | None) -> Path:
    """Where run directories go: under the main checkout, also from a linked
    worktree, so that a path a test builds below its root is as long wherever
    the runner starts. core/tests/test-uu-chmod.xsh builds one within eight
    bytes of the macOS path limit."""
    if directory is not None:
        directory.mkdir(parents=True, exist_ok=True)
        return Path(tempfile.mkdtemp(prefix='', dir=directory.resolve()))
    if override := os.environ.get('ZXSH_PARITY_RUN_ROOT'):
        root = Path(override).resolve()
    else:
        root = staging_checkout() / '.work' / 'tmp' / 'zxsh-parity'
    root.mkdir(parents=True, exist_ok=True)
    return Path(tempfile.mkdtemp(prefix='run.', dir=root))


NC_NATIVE_FILE = 'core/tests/test-nc.xsh'


def native_file_dir(run_dir: Path, path: str, label: str) -> Path:
    return run_dir / ('nc' if path == NC_NATIVE_FILE else label)


def check_native_socket_path(run_dir: Path) -> None:
    base = native_file_dir(run_dir, NC_NATIVE_FILE, '')
    # The pinned nc fixture skips paths over 100 bytes. Include its longest
    # suffix, Linux's maximum PID width and the staged reference rerun.
    socket = base / 'recorded-failure' / 'tmp' / 'nc-4194304-stream'
    size = len(os.fsencode(socket))
    if size > 100:
        raise ValueError(f'native staging path cannot fit Unix sockets ({size} bytes, limit 100): {socket}; '
                         'use a shorter checkout path or --run-root inside it')


def new_native_run_dir(directory: Path | None, platform: str) -> Path:
    if platform != LINUX:
        return new_run_dir(directory)
    checkout = staging_checkout()
    override = os.environ.get('ZXSH_PARITY_RUN_ROOT')
    parent = (directory or (Path(override) if override else checkout / '.work')).resolve()
    if not parent.is_relative_to(checkout):
        raise ValueError(f'native staging must be inside the Git checkout {checkout}: {parent}')
    parent.mkdir(parents=True, exist_ok=True)
    if parent.stat().st_dev != checkout.stat().st_dev:
        raise ValueError(f'native staging must be on the checkout filesystem: {parent}')
    run_dir = Path(tempfile.mkdtemp(prefix='', dir=parent))
    run_dir.chmod(0o700)
    try:
        check_native_socket_path(run_dir)
    except ValueError:
        run_dir.rmdir()
        raise
    return run_dir


def print_outcome(label: str, outcome: Outcome) -> None:
    tag = {'match': 'ok  ', 'differ': 'FAIL', 'invalid': 'INVALID', 'unsupported': 'unsupported',
           'needs_environment': 'SKIP'}[outcome.verdict]
    print(f'{tag} {label}')
    for difference in outcome.differences if outcome.verdict != 'unsupported' else []:
        print('  ' + difference.replace('\n', '\n  '))


def run_selection(reference: Path, candidate: Path, cases: list[Case], target: str, run_dir: Path, timeout: float,
                  receipt: Receipt, trace_tool: Path | None) -> int:
    trace_binaries = (reference.with_name('xsht'), trace_tool or candidate.with_name('zxsht'))
    if any(case.mode in TOOL_MODES for case in cases):
        for tool in trace_binaries:
            if not tool.is_file():
                die(f'xsht-trace, xsht-test, xsht-lint, xsht-check and xsht-cli cases need the trace tool at {tool}')
        receipt.data['trace_tools'] = {
            label: {'path': str(tool), 'sha256': digest(tool)}
            for label, tool in zip(('reference', 'candidate'), trace_binaries, strict=True)
        }
    counts = {'match': 0, 'differ': 0, 'invalid': 0, 'needs_environment': 0}
    helpers = (reference.with_name('xsh-test-helper'), candidate.with_name('xsh-test-helper'))
    if any(case.mode == 'xsh-test-helper' for case in cases):
        if not helpers[0].is_file():
            die(f'xsh-test-helper cases need the reference helper at {helpers[0]}')
        receipt.data['test_helpers'] = {
            label: {'path': str(helper), 'sha256': digest(helper) if helper.is_file() else None}
            for label, helper in zip(('reference', 'candidate'), helpers, strict=True)
        }
    for case in cases:
        ref, cand = (trace_binaries if case.mode in TOOL_MODES else helpers if case.mode == 'xsh-test-helper'
                     else (reference, candidate))
        outcome = run_case(ref, cand, case, target, run_dir / case.case_id.replace('/', '__'), timeout, False)
        counts[outcome.verdict] += 1
        receipt.record(case.case_id, outcome)
        print_outcome(case.case_id, outcome)
    print(f'zxsh-parity: {counts["match"]} of {len(cases)} case(s) matched'
          f'; {counts["differ"]} differ, {counts["invalid"]} invalid,'
          f' {counts["needs_environment"]} need environment')
    receipt.write(counts)
    return 1 if counts['differ'] or counts['invalid'] else 0


def sweep_checked_paths(target: str) -> list[str]:
    """The core commands and their libraries: running one with no arguments
    acts on the host, so the sweep checks them instead."""
    return sorted(p for p in TargetTree.at(target).paths
                  if p.startswith('core/') and not p.startswith('core/tests/') and p.endswith('.xsh'))


def sweep_unmeasured(path: str) -> dict | None:
    reason = SWEEP_UNMEASURED.get(path)
    if reason is None:
        return None
    return {'id': f'xsh/{path.removesuffix(".xsh")}', 'verdict': 'unmeasured', 'reason': reason}


def sweep(reference: Path, candidate: Path, target: str, run_dir: Path, timeout: float, selected: list[Case],
          receipt: Receipt, check_tool: Path | None = None) -> int:
    paths = sweep_paths(target)
    check_tools = (reference.with_name('xsht'), check_tool or candidate.with_name('zxsht'))
    for tool in check_tools:
        if not tool.is_file():
            die(f'the sweep checks the core commands with the tool at {tool}')
    verdicts: dict[str, Outcome] = {}
    for path in SWEEP_UNMEASURED:
        if path not in paths:
            die(f'unmeasured sweep file {path} is not in the sweep at {target}')
    for path in SWEEP_WALL_CLOCK | SWEEP_CONCURRENT_STDERR | set(SWEEP_FIXED_ENV) | {BACKUP_SCRIPT}:
        if path not in paths:
            die(f'sweep file {path}, compared under a named rule, is not in the sweep at {target}')
    for path in paths:
        if unmeasured := sweep_unmeasured(path):
            print(f'unmeasured {path}: {unmeasured["reason"]}')
            receipt.data['cases'].append(unmeasured)
            continue
        case = Case(f'xsh/{path.removesuffix(".xsh")}', f'xsh:{path}', [], env=SWEEP_FIXED_ENV.get(path, {}))
        outcome = run_case(reference, candidate, case, target, run_dir / path.replace('/', '__'), timeout, True,
                           wall_clock=path in SWEEP_WALL_CLOCK, concurrent_stderr=path in SWEEP_CONCURRENT_STDERR)
        verdicts[path] = outcome
        receipt.record(case.case_id, outcome)
        if outcome.verdict in ('differ', 'invalid'):
            print_outcome(f'{path}', outcome)
    checked: dict[str, Outcome] = {}
    for path in sweep_checked_paths(target):
        case = Case(f'check/{path.removesuffix(".xsh")}', f'xsh:{path}', [], mode='xsht-check')
        outcome = run_case(*check_tools, case, target, run_dir / ('check__' + path.replace('/', '__')), timeout, True)
        checked[path] = outcome
        receipt.record(case.case_id, outcome)
        if outcome.verdict in ('differ', 'invalid'):
            print_outcome(f'check {path}', outcome)
    unmatched = [c.source for c in selected if c.source.startswith('xsh:') and not c.args and not c.env
                 and c.source[4:] in verdicts and verdicts[c.source[4:]].verdict != 'match']
    for source in unmatched:
        print(f'SELECTED BUT NOT MATCHING {source}')

    def matched(predicate) -> int:
        return sum(1 for p, o in verdicts.items() if o.verdict == 'match' and predicate(p, o))

    native = lambda p: p.startswith(NATIVE_TEST_ROOTS)
    counts = {
        'files': len(paths),
        'executed': matched(lambda p, o: not native(p) and not o.reference.exited(2)),
        'rejected': matched(lambda p, o: not native(p) and o.reference.exited(2)),
        'native_test_files_as_scripts': matched(lambda p, o: native(p)),
        'native_test_ids_executed': 0,
        'unsupported': sum(1 for o in verdicts.values() if o.verdict == 'unsupported'),
        'differ': sum(1 for o in (*verdicts.values(), *checked.values()) if o.verdict == 'differ'),
        'invalid': sum(1 for o in (*verdicts.values(), *checked.values()) if o.verdict == 'invalid'),
        'unmeasured': len(SWEEP_UNMEASURED),
        'core_checked': sum(1 for o in checked.values() if o.verdict == 'match'),
        'core_unsupported': sum(1 for o in checked.values() if o.verdict == 'unsupported'),
    }
    print(f'zxsh-parity: sweep of {len(paths)} XSH files at {target}: '
          f'{counts["executed"]} executed and matched, {counts["rejected"]} rejected as the reference rejects them, '
          f'{counts["native_test_files_as_scripts"]} native test files matched as scripts (no test body runs), '
          f'{counts["unsupported"]} refused as unsupported, {counts["differ"]} divergent, {counts["invalid"]} invalid, '
          f'{counts["unmeasured"]} unmeasured; of {len(checked)} core commands and libraries, '
          f'{counts["core_checked"]} check as the reference checks them and {counts["core_unsupported"]} are refused as unsupported')
    receipt.write(counts)
    return 1 if counts['differ'] or counts['invalid'] or unmatched else 0


TESTS = APP / 'compat' / 'inventory' / 'tests.tsv'
NATIVE_TIMEOUT = 120.0
# Files that need more on four cores, where the reference itself is near the limit. At XSH b2930301 the
# gates' tests start several hundred commands: 80 seconds for the reference.
NATIVE_FILE_TIMEOUTS = {TEST_GATES: 360.0}
NATIVE_REFERENCE_TIMEOUT = 15 * 60.0


def primary_diagnostics(stderr: bytes, root: Path) -> set[tuple[str, str, int, int]]:
    found = set()
    code = None
    for line in stderr.decode('utf-8', 'replace').splitlines():
        if match := re.match(r'err\[([^]]+)\]:', line):
            code = match.group(1)
        elif code is not None and (match := re.match(r'\s+(.+):(\d+):(\d+)\s*$', line)):
            path = match.group(1)
            if path.startswith(str(root) + '/'):
                path = '<test>/' + path[len(str(root)) + 1:]
            found.add((code, path, int(match.group(2)), int(match.group(3))))
            code = None
    return found


PRIVATE_CAPTURE_SCOPE = re.compile(r'xsh-run-[0-9a-f]{32}')


def require_private_capture_scope(path: Path) -> None:
    # Same post-run ownership/mode contract as the production private scope;
    # no symlink or arbitrary directory is admitted by its name alone.
    meta = path.lstat()
    if (not stat.S_ISDIR(meta.st_mode) or stat.S_IMODE(meta.st_mode) != 0o700
            or meta.st_uid != os.geteuid()):
        raise ValueError(f'cannot map unowned captured run scope {path}')


def capture_temp_base(root: Path) -> Path:
    parent = root.parent
    if PRIVATE_CAPTURE_SCOPE.fullmatch(parent.name):
        require_private_capture_scope(parent)
        return parent.parent
    return parent


def completed_captures(roots: Path, finished: list[dict], runner_pid: int) -> list[tuple[Path, dict]] | None:
    captures = []
    private_captures = []
    private_indices: set[int] = set()
    matched_scope: Path | None = None
    saw_scope = False
    leaf_name = re.compile(r'xsh-test-(\d+)-(\d+)-(\d+)-(.+)')

    def leaf(root: Path) -> re.Match[str]:
        match = leaf_name.fullmatch(root.name)
        if not match:
            raise ValueError(f'cannot map captured test root {root}')
        return match

    for root in sorted(roots.iterdir()):
        if not PRIVATE_CAPTURE_SCOPE.fullmatch(root.name):
            # Preserve historical flat capture layout and nested PID handling.
            match = leaf(root)
            if int(match.group(1)) != runner_pid:
                continue
            index = int(match.group(3))
            if index >= len(finished):
                return None
            if finished[index]['outcome'] != 'timed_out':
                captures.append((root, finished[index]))
            continue

        saw_scope = True
        require_private_capture_scope(root)
        for child in sorted(root.iterdir()):
            if PRIVATE_CAPTURE_SCOPE.fullmatch(child.name):
                require_private_capture_scope(child)
                continue  # another runner's scope, never search its contents
            match = leaf(child)
            if int(match.group(1)) != runner_pid:
                continue
            index = int(match.group(3))
            if index >= len(finished):
                return None
            event = finished[index]
            meta = child.lstat()
            if (not stat.S_ISDIR(meta.st_mode) or meta.st_uid != os.geteuid()
                    or event.get('run_id') != f'{runner_pid}-{match.group(2)}'
                    or event['case_id'].partition('::')[2] != match.group(4)
                    or event['outcome'] == 'not_executed'
                    or index in private_indices
                    or (matched_scope is not None and matched_scope != root)):
                raise ValueError(f'cannot bind captured test root to runner event {child}')
            matched_scope = root
            private_indices.add(index)
            if event['outcome'] != 'timed_out':
                private_captures.append((child, event))

    if matched_scope is not None:
        if captures:
            raise ValueError('ambiguous flat and private captures for one runner')
        required = {index for index, event in enumerate(finished)
                    if event['outcome'] not in ('timed_out', 'not_executed')}
        if not required <= private_indices:
            return None
        return private_captures
    if saw_scope and not captures and any(event['outcome'] not in ('timed_out', 'not_executed') for event in finished):
        return None
    return captures


class CaptureTermination(StrEnum):
    EXIT = 'exit'
    SIGNAL = 'signal'
    STOPPED = 'stopped'


class UnexpectedReferenceSignal(ValueError):
    def __init__(self, case_id: str, number: int):
        self.number = number
        super().__init__(f'{case_id}: diagnostic replay received unexpected signal {number}')


def captured_signal(record: dict) -> int | None:
    kind = CaptureTermination(record.get('termination'))
    code = record.get('status')
    expected = record.get('expected_status')
    if type(code) is not int or type(expected) is not int or not 0 <= code <= 255:
        raise ValueError('invalid captured status')
    if kind == CaptureTermination.SIGNAL:
        if not 0 < code < signal.NSIG:
            raise ValueError('invalid captured signal')
        if expected == 128 + code:
            return code
    return None


def captured_differences(reference: Path, captures: list[tuple[Path, dict]]) -> tuple[dict[str, list[str]], float]:
    differences_by_id: dict[str, list[str]] = {}
    elapsed = 0.0
    for root, case in captures:
        if case['outcome'] != 'passed':
            continue
        roots = capture_temp_base(root)
        workdir = roots.parent
        env = {'PATH': f'{workdir.parent / (workdir.name + "-path")}:{SYSTEM_PATH}', 'HOME': str(workdir),
               'TMPDIR': str(roots), 'LANG': 'C.UTF-8', 'LC_ALL': 'C.UTF-8'}
        records = json.loads((root / 'zxsh-invocations.json').read_text(encoding='utf-8'))
        for record in records:
            if record['expected_status'] is None or record['expected_status'] == 0:
                continue
            expected_signal = captured_signal(record)
            if record['inherited_environment_changed'] and not any(item['name'] == 'PATH' for item in record['environment']):
                raise ValueError(f"{case['case_id']}: cannot replay modified inherited PATH")
            invocation_env = {**env, **{item['name']: item['value'] for item in record['environment']}}
            source = Path(record['source'])
            candidate_stderr = bytes.fromhex(record['stderr_hex'])
            candidate_diagnostics = primary_diagnostics(candidate_stderr, root)
            codes = {d[0] for d in candidate_diagnostics if d[0] != 'zxsh.unsupported'}
            started = time.monotonic()
            child = subprocess.Popen([str(reference), str(source), *record['argv']], cwd=workdir, env=invocation_env,
                                     stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                     start_new_session=True, restore_signals=True)
            problems: list[str] = []
            result = collect(child, DEFAULT_TIMEOUT, problems)
            status, stderr = result.status, result.stderr
            elapsed += time.monotonic() - started
            if status is None or problems:
                raise ValueError(f'{case["case_id"]}: diagnostic replay failed: {problems}')
            termination = Termination('signal', -status) if status < 0 else Termination('exit', status)
            if status < 0 and -status != expected_signal:
                raise UnexpectedReferenceSignal(case['case_id'], -status)
            invalid = reference_invalid(Observation(termination, b'', stderr, {}, problems), expected_signal=expected_signal)
            wire_log = workdir.parent / f'{workdir.name}-tripwire.log'
            if wire_log.exists():
                invalid.append('reference invoked an interpreter through PATH: ' + wire_log.read_text(encoding='utf-8').strip())
            if invalid:
                raise ValueError(f'{case["case_id"]}: reference failed while comparing diagnostics: {invalid}')
            reference_diagnostics = primary_diagnostics(stderr, root)
            for code in sorted(codes):
                candidate_code = {d for d in candidate_diagnostics if d[0] == code}
                reference_code = {d for d in reference_diagnostics if d[0] == code}
                if candidate_code.isdisjoint(reference_code):
                    reference_detail = (str(sorted(reference_code or reference_diagnostics))
                                        if reference_diagnostics else f'exit {status}, no primary diagnostic')
                    differences_by_id.setdefault(case['case_id'], []).append(
                        f'zxsh {sorted(candidate_code)}; Rust {reference_detail}')
    return differences_by_id, elapsed


def same_nested_diagnostics(before: Path, after: Path) -> bool:
    """Compare entire invocation sequences under fresh per-test roots."""
    def sequence(root: Path) -> list[tuple]:
        records = json.loads((root / 'zxsh-invocations.json').read_text(encoding='utf-8'))
        workdir = capture_temp_base(root).parent
        rows = []
        for record in records:
            source = Path(record['source'])
            if not source.is_absolute() or source.is_symlink() or not source.is_file() or record.get('preparation_refused'):
                return []
            relative = source.resolve(strict=True).relative_to(root.resolve(strict=True))
            script = source.read_bytes().replace(os.fsencode(root), b'<test>').replace(os.fsencode(workdir), b'<cwd>')
            inputs = json.dumps([record['argv'], record['environment'], record['expected_status'],
                                 record['expected_stderr'], record['inherited_environment_changed']],
                                sort_keys=True).replace(str(root), '<test>').replace(str(workdir), '<cwd>')
            diagnostics = primary_diagnostics(bytes.fromhex(record['stderr_hex']), root)
            if any(not path.startswith('<test>/') or path == f'<test>/{relative}'
                   for _, path, _, _ in diagnostics):
                return []
            rows.append((relative, script, inputs, record['termination'], record['status'], diagnostics))
        return rows

    try:
        candidate = sequence(before)
        return any(row[-1] for row in candidate) and candidate == sequence(after)
    except (OSError, ValueError, KeyError, TypeError):
        return False


_native_copy_evidence: dict[Path, tuple[tuple, bytes]] = {}
_native_copy_pins: dict[Path, bytes] = {}


def bind_native_copy_pins(products: dict[Path, str]) -> None:
    """Bind an artifact-only scope to its already admitted product triplet."""
    if _native_copy_pins or _native_copy_evidence or len(products) != 3:
        raise ValueError('native copy pin set is not the initial triplet')
    pins = {path.absolute(): bytes.fromhex(sha) for path, sha in products.items()}
    if len(pins) != 3 or any(len(sha) != 32 for sha in pins.values()):
        raise ValueError('invalid native copy pin set')
    _native_copy_pins.update(pins)


def native_copy_identity(info: os.stat_result) -> tuple:
    return (info.st_dev, info.st_ino, info.st_mode, info.st_uid, info.st_gid,
            info.st_size, info.st_mtime_ns, info.st_ctime_ns)


def verify_native_copy(path: Path) -> None:
    """Check a staged proof executable before and after its actual invocation."""
    path = path.absolute()
    evidence = _native_copy_evidence.get(path)
    if evidence is None:
        return  # Reference originals and independently pinned fixture tools.
    expected_identity, expected_sha = evidence
    if path.resolve(strict=True) != path or native_copy_identity(path.lstat()) != expected_identity:
        raise ValueError('native proof executable path or identity changed')
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC | os.O_NONBLOCK), 'rb') as f:
        if (native_copy_identity(os.fstat(f.fileno())) != expected_identity or
                hashlib.file_digest(f, 'sha256').digest() != expected_sha or
                native_copy_identity(os.fstat(f.fileno())) != expected_identity or
                native_copy_identity(path.lstat()) != expected_identity):
            raise ValueError('native proof executable bytes or identity changed')


def verified_native_copy(source: Path, destination: Path) -> None:
    """Stage an executable's exact regular bytes into a private proof directory.

    Product admission already binds expected digests before/after the native
    scope. This copy separately proves transport identity without sharing an
    inode, changing the source mode/owner, or assuming hardlink permission.
    """
    source = source.absolute()
    destination = destination.absolute()
    if source.resolve(strict=True) != source or destination.parent.resolve(strict=True) != destination.parent:
        raise ValueError('native proof copy requires canonical, nonsymlink paths')
    src_info = source.lstat()
    if not stat.S_ISREG(src_info.st_mode) or not os.access(source, os.X_OK):
        raise ValueError('native proof source is not a regular executable')
    dirfd = os.open(destination.parent, os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC)
    created = None
    try:
        parent = os.fstat(dirfd)
        if parent.st_uid != os.geteuid() or stat.S_IMODE(parent.st_mode) != 0o700:
            raise ValueError('native proof destination directory is not private and owned')
        if native_copy_identity(parent) != native_copy_identity(destination.parent.lstat()):
            raise ValueError('native proof destination directory changed before copy')
        with os.fdopen(os.open(source, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC | os.O_NONBLOCK), 'rb') as src:
            if native_copy_identity(os.fstat(src.fileno())) != native_copy_identity(src_info):
                raise ValueError('native proof source changed before copy')
            expected = hashlib.file_digest(src, 'sha256').digest()
            staged = _native_copy_evidence.get(source)
            if staged is not None:
                if staged != (native_copy_identity(src_info), expected):
                    raise ValueError('native proof copied source no longer matches its admitted bytes')
            elif _native_copy_pins and _native_copy_pins.get(source) != expected:
                raise ValueError('native proof source is not the admitted product bytes')
            src.seek(0)
            with os.fdopen(os.open(destination.name, os.O_WRONLY | os.O_CREAT | os.O_EXCL |
                                   os.O_NOFOLLOW | os.O_CLOEXEC, 0o700, dir_fd=dirfd), 'wb') as dst:
                created = os.fstat(dst.fileno())
                shutil.copyfileobj(src, dst, length=1024 * 1024)
                dst.flush()
                os.fchmod(dst.fileno(), 0o500)
                dest_info = os.fstat(dst.fileno())
            src.seek(0)
            if (hashlib.file_digest(src, 'sha256').digest() != expected or
                    native_copy_identity(os.fstat(src.fileno())) != native_copy_identity(src_info) or
                    native_copy_identity(source.lstat()) != native_copy_identity(src_info)):
                raise ValueError('native proof source changed during copy')
        with os.fdopen(os.open(destination.name, os.O_RDONLY | os.O_NOFOLLOW |
                               os.O_CLOEXEC | os.O_NONBLOCK, dir_fd=dirfd), 'rb') as dst:
            info = os.fstat(dst.fileno())
            if (native_copy_identity(info) != native_copy_identity(dest_info) or not stat.S_ISREG(info.st_mode) or
                    stat.S_IMODE(info.st_mode) != 0o500 or info.st_uid != os.geteuid() or
                    info.st_size != src_info.st_size or hashlib.file_digest(dst, 'sha256').digest() != expected or
                    native_copy_identity(os.fstat(dst.fileno())) != native_copy_identity(dest_info)):
                raise ValueError('native proof copied executable identity mismatch')
        current_parent = os.fstat(dirfd)
        if (native_copy_identity(os.stat(destination.name, dir_fd=dirfd, follow_symlinks=False)) != native_copy_identity(dest_info) or
                not os.access(destination, os.X_OK) or
                native_copy_identity(current_parent) != native_copy_identity(destination.parent.lstat()) or
                (parent.st_dev, parent.st_ino) != (current_parent.st_dev, current_parent.st_ino) or
                current_parent.st_uid != os.geteuid() or stat.S_IMODE(current_parent.st_mode) != 0o700):
            raise ValueError('native proof destination changed during copy')
        _native_copy_evidence[destination] = (native_copy_identity(dest_info), expected)
    except BaseException:
        if created is not None:
            try:
                found = os.stat(destination.name, dir_fd=dirfd, follow_symlinks=False)
                if (found.st_dev, found.st_ino) == (created.st_dev, created.st_ino):
                    os.unlink(destination.name, dir_fd=dirfd)
            except FileNotFoundError:
                pass
        raise
    finally:
        os.close(dirfd)


def replay_nested_test(reference: Path, runner: Path, case_id: str, files: dict[str, Staged],
                       base: Path, original: Path) -> bool:
    """Replay the fixture writes in order with Rust handling every nested script."""
    path = case_id.split('::', 1)[0]
    base.mkdir(mode=0o700)
    tool = base / 'zxsht'
    verified_native_copy(runner, tool)
    (base / 'zxsh').symlink_to(reference)
    xsht = reference.with_name('xsht')
    (base / 'xsht').symlink_to(xsht)
    events = base / 'events.jsonl'
    linked = linked_fixture_tools(fixture_tools_needed(files, fixture_tools()), fixture_tools())
    result = observe_tool(tool, ['test', '--keep-temp', '--events-jsonl', str(events), '--exact-id', case_id],
                          Case(f'native/{path}', f'xsh:{path}', []), files, base / 'work',
                          NATIVE_REFERENCE_TIMEOUT, tools={'xsh': reference, 'xsht': xsht, **linked})
    if result.problems or not result.exited(0) or result.runner_pid is None:
        return False
    finished = finished_cases(events)
    if list(finished) != [case_id] or finished[case_id]['outcome'] != 'passed':
        return False
    captures = completed_captures(base / 'work' / 'tmp', list(finished.values()), result.runner_pid)
    return bool(captures and len(captures) == 1 and same_nested_diagnostics(original, captures[0][0]))


def captured_preparation_refusals(captures: list[tuple[Path, dict]]) -> set[str]:
    refused: set[str] = set()
    for root, case in captures:
        records = json.loads((root / 'zxsh-invocations.json').read_text(encoding='utf-8'))
        if any(record.get('preparation_refused', False) for record in records):
            refused.add(case['case_id'])
    return refused


def native_case_verdict(expected: str, event: dict | None, preparation_refusals: set[str]) -> str:
    if event is None:
        return 'missing'
    if event['outcome'] == 'timed_out':
        return 'differ'
    if event['case_id'] in preparation_refusals:
        return 'unsupported'
    outcome = event['outcome']
    if outcome == expected:
        return expected
    if outcome == 'failed' and 'err[zxsh.unsupported]' in failure_detail(event):
        return 'unsupported'
    return 'differ'


TEST_ROOT = re.compile(r"""(?<![^\s"'])/(?:[^/\s"']+/)*xsh-test-\d+-\d+-\d+-[^/\s"']+""")

LINUX_MOLD_RECORDED_SKIP = 'dev/tests/test-lifecycle.xsh::test_docker_image_and_container_failures_are_staged'
LINUX_EXT_RECORDED_SKIP = 'core/tests/test-gnu-rm.xsh::test_gnu_rm_ext3_perf_log'
LINUX_SUPERVISOR_RECORDED_SKIP = 'dev/tests/test-gates.xsh::test_bounded_gate_timeout_consumes_leader_and_descendant_cleanup'
# Recorded as skipped because the recording host refused unprivileged user or
# pid namespaces; a host that allows them is scored by the live reference.
LINUX_NAMESPACE_RECORDED_SKIPS = frozenset({
    'tests/xsh/process-failure-ownership.xsh::test_released_handle_cannot_signal_a_recycled_pid',
    'tests/xsh/stdlib/linux_namespaces.xsh::test_linux_namespaces_reports_a_bound_namespace_file',
    'tests/xsh/stdlib/linux_namespaces.xsh::test_linux_network_state_follows_the_network_namespace',
    'tests/xsh/stdlib/linux_namespaces.xsh::test_linux_run_in_namespaces_fork_relays_the_status_and_signal',
    'tests/xsh/stdlib/linux_namespaces.xsh::test_linux_run_in_namespaces_joins_namespace_files_in_order',
    'tests/xsh/stdlib/linux_namespaces.xsh::test_linux_run_in_namespaces_maps_the_caller_to_root',
    'tests/xsh/stdlib/linux_namespaces.xsh::test_linux_run_in_namespaces_unshares_each_kind',
})


def failure_detail(event: dict) -> str:
    """A failed test's message as either tool's events carry it, with its
    test root and spacing normalized."""
    detail = event.get('detail', (event.get('reason') or {}).get('detail', ''))
    if isinstance(detail, list):
        detail = bytes(detail).decode('utf-8', 'replace')
    return ' '.join(TEST_ROOT.sub('<test-dir>', str(detail)).split())


LINUX_ENVIRONMENT_FAILURES = {
    'core/tests/test-gnu-rm.xsh::test_gnu_rm_deep_2_log':
        ('expected success, status 36, stderr Filename too long at -e line 1.',
         'fixture creation returned ENAMETOOLONG before rm ran'),
    'core/tests/test-rm.xsh::test_rm_recursive_removes_hierarchy_deeper_than_path_max':
        ('fs-root-mkdir: Filename too long (os error 36)',
         'fixture creation returned ENAMETOOLONG before rm ran'),
    'core/tests/test-uu-who.xsh::test_uu_who_login':
        ('unexpected default utmp records of type login_process',
         'host utmp contains login_process records; the fixture requires none'),
    'core/tests/test-uu-who.xsh::test_uu_who_runlevel':
        ('unexpected default utmp records of type run_level',
         'host utmp contains run_level records; the fixture requires none'),
    'tests/xsh/stdlib/mime.xsh::test_mime_lookup_ext_normalizes_the_query_spelling':
        ('assertion failed: plain.exts.join(",") == "txt,text,log"',
         'host /etc/mime.types overrides the built-in text/plain extensions'),
    'tests/xsh/stdlib/mime.xsh::test_mime_lookup_path_tries_longest_suffix_first':
        ('assertion failed: (mime.lookup_path(p"a/b/package.tgz") ?? missing_info()).mime == "application/tar+gzip"',
         'host /etc/mime.types overrides the built-in .tgz type'),
    'formal/tests/scripts/test-check-fresh.xsh::test_real_sandbox_preserves_read_only_sources_and_hides_home':
        ('bwrap: No permissions to create a new namespace',
         'the fixture requires unprivileged user namespace support for bwrap'),
}

NC_DATAGRAM_CASE = NC_NATIVE_FILE + '::test_nc_unix_datagram_listener_answers_a_client'
NC_DATAGRAM_RACE = 'https://github.com/laputa-systems/xsh/issues/251'
NC_EMPTY_REPLY = 'AssertionError.Failed: assertion failed: client.stdout == b"back\\n" left: [] right: [98, 97, 99, 107, 10]'

MOUNTPOINT_SHOW_FAILURES = {
    'core/tests/test-mountpoint.xsh::test_mountpoint_option_prefixes_clusters_and_argument_errors':
        'reference.status == candidate.status: left: 1 right: 0',
    'core/tests/test-mountpoint.xsh::test_mountpoint_show_deleted_working_directory':
        'result.exit_code()? == 0 left: 1 right: 0',
    'core/tests/test-mountpoint.xsh::test_mountpoint_show_on_a_real_mount_and_non_mount_path':
        'reference.status == candidate.status: left: 1 right: 0',
}
MOUNTPOINT_SHOW_UNAVAILABLE = 'util-linux mountpoint --show reports that this system does not support it'
CARGO_MUSL_FAILURES = {
    'dev/tests/test-cargo-steps.xsh::test_linux_test_requires_one_harness_and_matching_target':
        'left: "StageError.MissingTool" right: "StageError.Failed"',
    'dev/tests/test-cargo-steps.xsh::test_cargo_test_unlocks_only_when_the_harness_starts':
        'run-concurrent.sh',
}
CARGO_MUSL_UNAVAILABLE = 'staged PATH lacks x86_64-linux-musl-gcc for the Linux Cargo fixtures'


# These cases open an IPv6 socket. Where the kernel has no IPv6 at all they
# skip or fail before testing anything, under either tool. They still run and
# must match on every host that has IPv6.
IPV6_SOCKET_REFUSED = 'linux-socket: Address family not supported by protocol (os error 97)'
IPV6_CASES = {
    'core/tests/test-nc.xsh::test_nc_connects_over_ipv6_loopback': 'IPv6 TCP socket family is unavailable',
    'core/tests/test-ping.xsh::test_ping_reports_replies_over_ipv6': 'ICMP datagram sockets are not permitted for this group',
    'core/tests/test-tracepath.xsh::test_tracepath_discovers_the_ipv6_loopback_mtu':
        'requires a UDP socket for the requested address family',
    'core/tests/test-traceroute.xsh::test_traceroute_ipv6_loopback': 'IPv6 loopback is unavailable',
    **{f'core/tests/test-ping6.xsh::test_ping6_{name}': 'ICMPv6 datagram sockets are not available' for name in (
        'header_names_the_source_when_an_interface_is_given', 'hop_limit_option_is_applied_to_the_socket',
        'reports_a_failed_send_once_and_does_not_wait_for_a_reply', 'reports_replies_and_statistics_over_loopback',
        'size_and_limits_follow_the_ipv6_header')},
    **{f'core/tests/test-ss.xsh::test_{name}': IPV6_SOCKET_REFUSED for name in (
        'net_sockets_summary_counts_the_scene', 'ss_extended_and_timer_text',
        'ss_filter_expressions_combine_ports_and_prefixes', 'ss_header_suppression_and_ipv6_alignment',
        'ss_lists_listeners_in_the_reference_layout', 'ss_no_queues_and_oneline_layouts',
        'ss_process_column_names_the_owner', 'ss_resolves_names_from_the_configured_databases',
        'ss_shows_established_connections_with_their_queues', 'ss_single_state_filters_drop_the_state_column',
        'ss_summary_reports_the_kernel_counters', 'ss_table_and_family_selection',
        'ss_tcp_info_text_follows_the_reference_order', 'ss_udp_unconnected_and_connected')},
}
IPV6_UNAVAILABLE = 'the kernel has no IPv6 support, so this case was not measured'


@cache
def ipv6_unavailable() -> bool:
    try:
        socket.socket(socket.AF_INET6, socket.SOCK_DGRAM).close()
    except OSError as error:
        return error.errno == errno.EAFNOSUPPORT
    return False


PROC_MODULES_CASES = {
    f'core/tests/test-uu-head.xsh::test_uu_head_read_backwards_{unit}_proc_fs_modules':
        "head: cannot open '/proc/modules' for reading: No such file or directory" for unit in ('bytes', 'lines')
}
PROC_MODULES_UNAVAILABLE = 'the kernel has no /proc/modules, so this case was not measured'


def proc_modules_unavailable() -> bool:
    return not Path('/proc/modules').exists()


# They expect cksum to use AVX-512 wherever the CPU has it, but its CRC needs VPCLMULQDQ too.
CKSUM_AVX512_CASES = {
    f'core/tests/test-uu-cksum-1.xsh::test_uu_cksum_debug_flag_debug_{name}': 'cksum: avx512 support not detected'
    for name in ('flag', 'with_glibc_tunables')
}
CKSUM_AVX512_UNAVAILABLE = 'the CPU has AVX-512 without VPCLMULQDQ, so this case was not measured'


@cache
def cksum_avx512_unavailable() -> bool:
    try:
        lines = Path('/proc/cpuinfo').read_text(encoding='utf-8').splitlines()
    except OSError:
        return False
    flags = next((line.split() for line in lines if line.startswith('flags')), [])
    return 'avx512f' in flags and 'vpclmulqdq' not in flags


def cargo_musl_unavailable() -> bool:
    return shutil.which('x86_64-linux-musl-gcc', path=SYSTEM_PATH) is None


def cargo_musl_fixture_failure(case_id: str, stderr: bytes) -> bool:
    return (not case_id.endswith('::test_cargo_test_unlocks_only_when_the_harness_starts')
            or (b'err: StageError.MissingTool\n' in stderr and b'cargo_steps.xsh.run_test at ' in stderr
                and b'first.xsh:' in stderr))


@cache
def mountpoint_show_unavailable() -> bool:
    try:
        probe = subprocess.run(['/bin/mountpoint', '--show', '--', '/'], env={'LC_ALL': 'C'},
                               stdin=subprocess.DEVNULL, capture_output=True, timeout=5)
    except (OSError, subprocess.TimeoutExpired):
        return False
    return (probe.returncode == 1 and probe.stdout == b''
            and probe.stderr == b'mountpoint: --show is not supported on this system\n')


def unmeasured_reason(case_id: str) -> str:
    """Why a host that lacks a kernel feature cannot measure this case."""
    for cases, reason in ((IPV6_CASES, IPV6_UNAVAILABLE), (PROC_MODULES_CASES, PROC_MODULES_UNAVAILABLE),
                          (MOUNTPOINT_SHOW_FAILURES, MOUNTPOINT_SHOW_UNAVAILABLE),
                          (CKSUM_AVX512_CASES, CKSUM_AVX512_UNAVAILABLE)):
        if case_id in cases:
            return reason
    return ''


def unmeasured_detail(case_id: str) -> str:
    """The message this case stops at on this host, or '' where it can run."""
    for cases, unavailable in ((IPV6_CASES, ipv6_unavailable), (PROC_MODULES_CASES, proc_modules_unavailable),
                               (MOUNTPOINT_SHOW_FAILURES, mountpoint_show_unavailable),
                               (CKSUM_AVX512_CASES, cksum_avx512_unavailable)):
        if case_id in cases:
            return cases[case_id] if unavailable() else ''
    return ''


def linux_environment_reason(case_id: str) -> str:
    if reason := unmeasured_reason(case_id):
        return reason
    if case_id in CARGO_MUSL_FAILURES:
        return CARGO_MUSL_UNAVAILABLE
    return LINUX_ENVIRONMENT_FAILURES[case_id][1]


def live_failure_verdict(candidate: dict | None, reference: dict | None, fixture_failure: str | None = None,
                         *, case_id: str = '', platform: str = '') -> str:
    """Scores a test the reference failed when its outcome was recorded by
    what the reference does with the same staged file now. The candidate must
    reach that outcome, and a failure must carry the same message."""
    if candidate is None:
        return 'missing'
    if platform == LINUX and case_id == NC_DATAGRAM_CASE:
        if candidate['outcome'] == 'failed' and failure_detail(candidate) == NC_EMPTY_REPLY:
            return 'upstream_race'
        if candidate['outcome'] == 'passed' and reference and reference['outcome'] == 'passed':
            return 'not_ratcheted'
        return 'differ'
    if reference is None or candidate['outcome'] != reference['outcome']:
        return 'differ'
    if candidate['outcome'] == 'passed':
        return 'passed'
    if candidate['outcome'] in ('failed', 'skipped'):
        candidate_detail, reference_detail = failure_detail(candidate), failure_detail(reference)
        if fixture_failure and fixture_failure in candidate_detail and fixture_failure in reference_detail:
            return 'needs_environment'
        if candidate['outcome'] == 'skipped':
            return 'skipped'
        if candidate_detail == reference_detail:
            return 'passed'
    return 'differ'


def finished_cases(events: Path) -> dict[str, dict]:
    if not events.exists():
        return {}
    items = (json.loads(line) for line in events.read_text(encoding='utf-8').splitlines())
    return {item['case_id']: item for item in items if item['event'] == 'case_finished'}


def exact_run_cases(observed: Observation, events: Path) -> dict[str, dict]:
    """The cases a reference run of exact ids finished, or none if it broke.
    A run that skipped a selected case exits 2 after reporting every case."""
    if reference_invalid(observed) or not any(observed.exited(status) for status in (0, 1, 2)):
        return {}
    cases = finished_cases(events)
    skipped = any(case['outcome'] == 'skipped' for case in cases.values())
    return cases if skipped or not observed.exited(2) else {}


def live_failure_verdicts(reference: Path, path: str, files: dict[str, Staged], base: Path,
                          case_ids: list[str], platform: str, candidate_stderr: bytes) -> tuple[dict[str, str], dict[str, str]]:
    """Score against a reference run of the same staged file when the
    recorded outcome depends on the recording environment."""
    xsht = reference.with_name('xsht')
    if not xsht.is_file():
        print(f'zxsh-parity: {path}: cannot rerun recorded failures without {xsht}')
        return dict.fromkeys(case_ids, 'differ'), {}
    selection = [arg for case_id in case_ids for arg in ('--exact-id', case_id)]
    events = base / 'recorded-failure-events.jsonl'
    linked = linked_fixture_tools(fixture_tools_needed(files, fixture_tools()), fixture_tools())
    observed = observe_tool(xsht, ['test', '--events-jsonl', str(events), *selection],
                            Case(f'native/{path}', f'xsh:{path}', []), files, base / 'recorded-failure',
                            NATIVE_REFERENCE_TIMEOUT, tools={'xsht': xsht, 'xsh': reference, **linked})
    live = exact_run_cases(observed, events)
    candidate = finished_cases(base / 'events.jsonl')
    fixtures = {case_id: detail for case_id, (detail, _) in LINUX_ENVIRONMENT_FAILURES.items()} if platform == LINUX else {}
    if platform == LINUX:
        fixtures.update((case_id, detail) for case_id in case_ids if (detail := unmeasured_detail(case_id)))
    if platform == LINUX and CARGO_MUSL_FAILURES.keys() & set(case_ids) and cargo_musl_unavailable():
        fixtures.update((case_id, CARGO_MUSL_FAILURES[case_id]) for case_id in CARGO_MUSL_FAILURES.keys() & set(case_ids)
                        if cargo_musl_fixture_failure(case_id, candidate_stderr)
                        and cargo_musl_fixture_failure(case_id, observed.stderr))
    verdicts = {case_id: live_failure_verdict(candidate.get(case_id), live.get(case_id),
                                             fixtures.get(case_id), case_id=case_id, platform=platform)
                for case_id in case_ids}
    outcomes = {case_id: live[case_id]['outcome'] if case_id in live else 'missing' for case_id in case_ids}
    for case_id, verdict in verdicts.items():
        print(f'zxsh-parity: {case_id}: the reference run of the same staged file: '
              f'{outcomes[case_id]}; scored {verdict}')
        if verdict == 'needs_environment':
            print(f'zxsh-parity: {case_id}: Needs environment: {linux_environment_reason(case_id)}')
    return verdicts, outcomes


def live_reference_needed(case_id: str, expected: str | None, verdict: str,
                          candidate: dict | None, platform: str) -> bool:
    if verdict not in ('differ', 'failed'):
        return False
    if expected == 'failed':
        return True
    if platform != LINUX:
        return False
    if expected == 'skipped' and (case_id in (LINUX_MOLD_RECORDED_SKIP, LINUX_EXT_RECORDED_SKIP, LINUX_SUPERVISOR_RECORDED_SKIP)
                                  or case_id in LINUX_NAMESPACE_RECORDED_SKIPS):
        return bool(candidate and candidate['outcome'] == 'passed')
    if unmeasured_reason(case_id) and expected == 'passed':
        detail = unmeasured_detail(case_id)
        return bool(detail and candidate and candidate['outcome'] in ('failed', 'skipped')
                    and detail in failure_detail(candidate))
    fixture = LINUX_ENVIRONMENT_FAILURES.get(case_id, (None, None))[0] or CARGO_MUSL_FAILURES.get(case_id)
    return bool(fixture and candidate and candidate['outcome'] == 'failed'
                and fixture in failure_detail(candidate))


def recorded_failure_controls() -> tuple[int, int]:
    passed = {'outcome': 'passed'}
    failed = lambda detail: {'outcome': 'failed', 'detail': detail}
    reference_failed = lambda detail: {'outcome': 'failed', 'reason': {'detail': detail}}
    table = {
        'both-pass': (passed, passed, 'passed'),
        'both-skip': ({'outcome': 'skipped'}, {'outcome': 'skipped'}, 'skipped'),
        'candidate-passes-alone': (passed, reference_failed('assertion failed'), 'differ'),
        'candidate-fails-alone': (failed('assertion failed'), passed, 'differ'),
        'same-failure': (failed(list(b'assertion  failed in /tmp/xsh-test-1-2-3-a')),
                         reference_failed('assertion failed in /var/t/xsh-test-4-5-6-b'), 'passed'),
        'other-failure': (failed('assertion failed: left'), reference_failed('assertion failed: right'), 'differ'),
        'both-time-out': ({'outcome': 'timed_out'}, {'outcome': 'timed_out'}, 'differ'),
        'candidate-absent': (None, passed, 'missing'),
        'reference-absent': (passed, None, 'differ'),
    }
    failures = 0
    for label, (candidate, reference, expected) in table.items():
        verdict = live_failure_verdict(candidate, reference)
        print(f'{"ok  " if verdict == expected else "FAIL"} control recorded-failure-{label}: {verdict}')
        failures += verdict != expected
    fixture_checks = 0
    empty_reply = failed('AssertionError.Failed: assertion failed: client.stdout == b"back\\n"\n'
                         'left: []\nright: [98, 97, 99, 107, 10]')
    for label, candidate, reference, case_id, platform, expected in (
        ('reference-passed', empty_reply, passed, NC_DATAGRAM_CASE, LINUX, 'upstream_race'),
        ('reference-failed', empty_reply, reference_failed(NC_EMPTY_REPLY), NC_DATAGRAM_CASE, LINUX, 'upstream_race'),
        ('both-passed', passed, passed, NC_DATAGRAM_CASE, LINUX, 'not_ratcheted'),
        ('other-reply', failed(NC_EMPTY_REPLY.replace('left: []', 'left: [1]')), passed,
         NC_DATAGRAM_CASE, LINUX, 'differ'),
        ('other-assertion', failed(NC_EMPTY_REPLY.replace('client.stdout', 'server.stdout')), passed,
         NC_DATAGRAM_CASE, LINUX, 'differ'),
        ('unrelated-failure', failed('Permission denied (os error 13)'), passed, NC_DATAGRAM_CASE, LINUX, 'differ'),
        ('other-platform', empty_reply, passed, NC_DATAGRAM_CASE, DARWIN, 'differ'),
        ('other-case', empty_reply, passed, 'other.xsh::test', LINUX, 'differ'),
    ):
        verdict = live_failure_verdict(candidate, reference, case_id=case_id, platform=platform)
        print(f'{"ok  " if verdict == expected else "FAIL"} control nc-datagram-{label}: {verdict}')
        failures += verdict != expected
        fixture_checks += 1
    for label, case_id, recorded, candidate, platform, expected in (
        ('mold-now-passes', LINUX_MOLD_RECORDED_SKIP, 'skipped', passed, LINUX, True),
        ('mold-failure', LINUX_MOLD_RECORDED_SKIP, 'skipped', failed('assertion failed'), LINUX, False),
        ('mold-other-platform', LINUX_MOLD_RECORDED_SKIP, 'skipped', passed, DARWIN, False),
        ('ext-now-passes', LINUX_EXT_RECORDED_SKIP, 'skipped', passed, LINUX, True),
        ('ext-failure', LINUX_EXT_RECORDED_SKIP, 'skipped', failed('assertion failed'), LINUX, False),
        ('ext-other-platform', LINUX_EXT_RECORDED_SKIP, 'skipped', passed, DARWIN, False),
        ('unrelated-skip', 'other.xsh::test', 'skipped', passed, LINUX, False),
        ('supervised-pass', LINUX_SUPERVISOR_RECORDED_SKIP, 'skipped', passed, LINUX, True),
        ('supervised-failure', LINUX_SUPERVISOR_RECORDED_SKIP, 'skipped', failed('child survived'), LINUX, False),
        ('supervised-other-platform', LINUX_SUPERVISOR_RECORDED_SKIP, 'skipped', passed, DARWIN, False),
        *((f'namespace-skip-{case_id.rsplit("::", 1)[1]}-{suffix}', case_id, 'skipped', candidate, platform, expected)
          for case_id in sorted(LINUX_NAMESPACE_RECORDED_SKIPS)
          for suffix, candidate, platform, expected in (
              ('now-passes', passed, LINUX, True),
              ('failure', failed('assertion failed'), LINUX, False),
              ('other-platform', passed, DARWIN, False))),
    ):
        needed = live_reference_needed(case_id, recorded, 'differ', candidate, platform)
        print(f'{"ok  " if needed == expected else "FAIL"} control {label}: {needed}')
        failures += needed != expected
        fixture_checks += 1
    fixture_details = {label: detail for label, (detail, _) in LINUX_ENVIRONMENT_FAILURES.items()}
    fixture_details.update(CARGO_MUSL_FAILURES)
    for label, detail in fixture_details.items():
        for suffix, reference, expected in (
            ('same-fixture-failure', reference_failed(detail), 'needs_environment'),
            ('reference-passed', passed, 'differ'),
            ('reference-failed-elsewhere', reference_failed('assertion after fixture setup'), 'differ'),
        ):
            verdict = live_failure_verdict(failed(detail), reference, detail)
            print(f'{"ok  " if verdict == expected else "FAIL"} control {label}-{suffix}: {verdict}')
            failures += verdict != expected
            fixture_checks += 1
        for suffix, candidate, platform, expected in (
            ('live-fixture', failed(detail), LINUX, True),
            ('unrelated-failure', failed('assertion after fixture setup'), LINUX, False),
            ('other-platform', failed(detail), 'macos-arm64', False),
        ):
            needed = live_reference_needed(label, 'passed', 'differ', candidate, platform)
            print(f'{"ok  " if needed == expected else "FAIL"} control {label}-{suffix}: {needed}')
            failures += needed != expected
            fixture_checks += 1
    for name, case_id, detail in [(name, *item) for name, cases in (
            ('ipv6', IPV6_CASES), ('proc_modules', PROC_MODULES_CASES), ('mountpoint_show', MOUNTPOINT_SHOW_FAILURES),
            ('cksum_avx512', CKSUM_AVX512_CASES),
    ) for item in cases.items()]:
        outcome = 'skipped' if name == 'ipv6' and detail != IPV6_SOCKET_REFUSED else 'failed'
        refused = {'outcome': outcome, 'reason': {'detail': detail}}
        elsewhere = {'outcome': outcome, 'reason': {'detail': 'another reason'}}
        for label, absent, candidate, reference, expected in (
            ('both-refused', True, refused, refused, 'needs_environment'),
            ('reference-passed', True, refused, passed, 'differ'),
            ('other-reason', True, elsewhere, refused, None),
            ('feature-present', False, refused, refused, None),
        ):
            with patch.dict(globals(), {f'{name}_unavailable': lambda absent=absent: absent}):
                needed = live_reference_needed(case_id, 'passed', 'differ', candidate, LINUX)
            verdict = live_failure_verdict(candidate, reference, detail) if needed else None
            print(f'{"ok  " if verdict == expected else "FAIL"} control {name}-{case_id}-{label}: {verdict}')
            failures += verdict != expected
            fixture_checks += 1
    with tempfile.TemporaryDirectory() as directory:
        events = Path(directory) / 'events.jsonl'
        for label, status, outcome, expected in (
            ('skip', 2, 'skipped', ['a::b']), ('refused', 2, 'failed', []), ('failure', 1, 'failed', ['a::b']),
            ('crash', 101, 'skipped', []),
        ):
            events.write_text(json.dumps({'event': 'case_finished', 'case_id': 'a::b', 'outcome': outcome}) + '\n',
                              encoding='utf-8')
            found = list(exact_run_cases(Observation(Termination('exit', status), b'', b'', {}), events))
            print(f'{"ok  " if found == expected else "FAIL"} control exact-run-{label}: {found}')
            failures += found != expected
            fixture_checks += 1
    return len(table) + fixture_checks, failures


def native_file_verdicts(reference: Path, path: str, expected: dict[str, str], base: Path,
                         observation: Observation, exact: bool = False) -> tuple[dict[str, str], dict[str, list[str]], float]:
    if observation.problems:
        return dict.fromkeys(expected, 'rejected'), {}, 0.0
    events = base / 'events.jsonl'
    finished: list[dict] = []
    rejection = None
    if events.exists():
        for line in events.read_text(encoding='utf-8').splitlines():
            item = json.loads(line)
            if item['event'] == 'case_finished' and item['case_id'] == path:
                rejection = 'rejected'
            elif item['event'] == 'case_finished':
                finished.append(item)
            elif item['event'] == 'file_rejected':
                rejection = item['reason']
    # An exact selection that skipped a test exits 2 after reporting every case.
    incomplete = exact and observation.exited(2) and any(item['outcome'] == 'skipped' for item in finished)
    if rejection is not None or not (observation.exited(0) or observation.exited(1) or incomplete):
        return dict.fromkeys(expected, 'unsupported' if rejection == 'unsupported' else 'rejected'), {}, 0.0
    if observation.runner_pid is None:
        raise ValueError(f'{path}: missing native runner pid')
    captures = completed_captures(base / 'work' / 'tmp', finished, observation.runner_pid)
    if captures is None:
        observation.problems.append('zxsht left a test root without a case_finished event')
        return dict.fromkeys(expected, 'rejected'), {}, 0.0
    preparation_refusals = captured_preparation_refusals(captures)
    got = {item['case_id']: item for item in finished}
    verdicts = {case_id: native_case_verdict(want, got.get(case_id), preparation_refusals)
                for case_id, want in expected.items()}
    for case_id in got.keys() - expected.keys():
        verdicts[case_id] = 'extra'
    try:
        spurious, spent = captured_differences(reference, captures)
    except (OSError, ValueError) as error:
        raise ValueError(f'{path}: cannot compare nested diagnostics: {error}') from error
    for case_id, details in sorted(spurious.items()):
        if verdicts.get(case_id) != 'passed':
            continue
        verdicts[case_id] = 'spurious'
        for detail in details:
            print(f'zxsh-parity: diagnostic replay mismatch: {case_id}: {detail}')
    return verdicts, spurious, spent


@dataclass
class NativeFileRun:
    candidate: Observation
    reference: Observation | None = None
    scaled_timeout: float | None = None
    reference_tests: dict[str, str] = field(default_factory=dict)


def observe_native_file(reference: Path, path: str, files: dict[str, Staged], base: Path,
                        tools: dict[str, Path], timeout: float,
                        reference_timeout: float = NATIVE_REFERENCE_TIMEOUT) -> NativeFileRun:
    case = Case(f'native/{path}', f'xsh:{path}', [])
    extra_tools = linked_fixture_tools(fixture_tools_needed(files, fixture_tools()), fixture_tools())
    events = base / 'events.jsonl'

    def run_candidate(limit: float) -> Observation:
        return observe_tool(tools['xsht'], ['test', '--keep-temp', '--stop-on-unsupported',
                            '--events-jsonl', str(events), path], case, files, base / 'work',
                            limit, tools={**tools, **extra_tools})

    initial = run_candidate(timeout)
    if not initial.watchdog_only:
        return NativeFileRun(initial)

    xsht = reference.with_name('xsht')
    if not xsht.is_file():
        initial.problems.append(f'cannot time the reference without {xsht}')
        return NativeFileRun(initial)
    if problems := remove_tree(base):
        raise OSError(problems[0])
    observed = observe_tool(xsht, ['test', '--events-jsonl', str(events), path], case, files,
                            base / 'work', reference_timeout, tools={'xsht': xsht, 'xsh': reference, **extra_tools})
    result = NativeFileRun(initial, observed)
    if reference_invalid(observed) or not (observed.exited(0) or observed.exited(1)):
        return result
    if not events.exists():
        return result
    for line in events.read_text(encoding='utf-8').splitlines():
        event = json.loads(line)
        if event['event'] == 'case_finished':
            result.reference_tests[event['case_id']] = event['outcome']
        elif event['event'] == 'run_finished':
            if event['reason'] is None and result.reference_tests and observed.wall_seconds >= timeout / 2:
                result.scaled_timeout = 3 * observed.wall_seconds
                if problems := remove_tree(base):
                    raise OSError(problems[0])
                result.candidate = run_candidate(result.scaled_timeout)
            return result
    return result


def native_fixture_check(path: str, missing: list[str], verdicts: dict[str, str]) -> None:
    """A missing fixture tool fails the run when the file scored anything
    but its recorded outcome or a refusal, and is reported otherwise."""
    if not missing:
        return
    if any(verdict not in ('passed', 'skipped', 'unsupported', 'needs_environment', 'upstream_race', 'not_ratcheted')
           for verdict in verdicts.values()):
        raise ValueError(fixture_tool_failure(path, missing))
    print(f'zxsh-parity: {path}: fixture tool(s) {", ".join(missing)} missing from the invoking PATH; '
          f'no test scored a difference')


def native_tools(tool: Path, directory: Path) -> dict[str, Path]:
    directory.mkdir(mode=0o700)
    tools = {'xsht': directory / 'xsht', 'xsh': directory / 'zxsh'}
    sources = {'xsht': tool, 'xsh': tool.with_name('zxsh')}
    helper = tool.with_name('xsh-test-helper')
    if _native_copy_pins or helper.exists() or helper.is_symlink():
        tools[helper.name] = directory / helper.name
        sources[helper.name] = helper
    for name, source in sources.items():
        verified_native_copy(source, tools[name])
    return tools


def recorded_outcomes(tests: Path) -> dict[str, dict[str, str]]:
    recorded: dict[str, dict[str, str]] = {}
    for line in tests.read_text(encoding='utf-8').splitlines()[1:]:
        case_id, outcome = line.split('\t', 1)
        path, _, _ = case_id.partition('::')
        recorded.setdefault(path, {})[case_id] = outcome.split(':', 1)[0]
    return recorded


class Ratchet(StrEnum):
    HELD = 'held'
    NEW = 'new'
    LOST = 'lost'
    BAD_DROP = 'bad-drop'
    UNINITIALIZED = 'uninitialized'


def native(tool: Path, target: str, run_dir: Path, receipt: Receipt, only: list[str], update: bool,
           milestone: str | None, scope: NativeScope, tests: Path, drop: frozenset[str] = frozenset()) -> int:
    """Runs every native test file of the inventory through `zxsht test`
    and compares each test id's outcome with the outcome the reference
    recorded on this target. A file zxsh refuses as unsupported counts
    its tests as unsupported; any other disagreement fails the run."""
    baseline = scope.path('progress', 'passing.txt')
    if update and scope.platform == LINUX and requires_initial_promotion(baseline):
        die('a new Linux pin requires --promote-native with two qualifying runs')
    recorded = recorded_outcomes(tests)
    paths = sorted(p for p in recorded if not only or any(p.startswith(prefix) for prefix in only))
    # A refused file counts every test; a test failing on a refused nested
    # script counts once.
    tree = TargetTree.at(target)
    counts = {'files': len(paths), 'tests': 0, 'passed': 0, 'skipped': 0, 'unsupported': 0, 'differ': 0,
              'rejected': 0, 'missing': 0, 'extra': 0, 'spurious': 0, 'needs_environment': 0,
              'upstream_race': 0, 'not_ratcheted': 0}
    as_recorded: set[str] = set()
    unmeasured: set[str] = set()
    tools = native_tools(tool, run_dir / 'tools')
    print_fixture_tools(fixture_tools())
    reference = Path(receipt.data['reference']['path'])
    reference_time = 0.0
    for path in paths:
        expected = recorded[path]
        counts['tests'] += len(expected)
        base = native_file_dir(run_dir, path, path.replace('/', '__')) if scope.platform == LINUX else run_dir / path.replace('/', '__')
        files = tree.native_files(path)
        missing = missing_fixture_tools(fixture_tools_needed(files, fixture_tools()), fixture_tools())
        run = observe_native_file(reference, path, files, base, tools, NATIVE_FILE_TIMEOUTS.get(path, NATIVE_TIMEOUT))
        observation = run.candidate
        verdicts, spurious, spent = native_file_verdicts(reference, path, expected, base, observation)
        candidate_events = finished_cases(base / 'events.jsonl')
        replayed = []
        if spurious and observation.runner_pid is not None:
            captures = completed_captures(base / 'work' / 'tmp', list(candidate_events.values()), observation.runner_pid)
            for index, (root, event) in enumerate(captures or []):
                case_id = event['case_id']
                if verdicts.get(case_id) != 'spurious':
                    continue
                started = time.monotonic()
                if replay_nested_test(reference, tools['xsht'], case_id, files, base / f'replay-{index}', root):
                    print(f'zxsh-parity: {case_id}: fresh Rust nested diagnostic sequence matched')
                    replayed.append(case_id)
                    verdicts[case_id] = 'passed'
                spent += time.monotonic() - started
        doubted = sorted(case_id for case_id, verdict in verdicts.items()
                         if live_reference_needed(case_id, expected.get(case_id), verdict,
                                                  candidate_events.get(case_id), scope.platform))
        live_outcomes: dict[str, str] = {}
        if doubted:
            live_verdicts, live_outcomes = live_failure_verdicts(reference, path, files, base, doubted, scope.platform,
                                                               observation.stderr)
            verdicts.update(live_verdicts)
        native_fixture_check(path, missing, verdicts)
        reference_time += spent
        for verdict in verdicts.values():
            counts[verdict] += 1
        as_recorded.update(case_id for case_id, verdict in verdicts.items()
                           if verdict in ('passed', 'skipped') and live_outcomes.get(case_id) != 'failed')
        bad = [v for v in verdicts.values() if v in ('differ', 'rejected', 'missing', 'extra', 'spurious')]
        outcome = Outcome('match' if not bad else 'differ',
                          [f'{case_id}: {verdict}' for case_id, verdict in sorted(verdicts.items())
                           if verdict in ('differ', 'rejected', 'missing', 'extra', 'spurious')]
                          + [f'{case_id}: {detail}' for case_id, details in sorted(spurious.items())
                             if verdicts.get(case_id) == 'spurious' for detail in details]
                          + observation.problems,
                          run.reference, observation)
        if bad:
            print_outcome(path, outcome)
        entry = receipt.record(f'native/{path}', outcome)
        entry['tests'] = verdicts
        if replayed:
            entry['nested_diagnostic_replays'] = replayed
        needs_environment = {case_id: linux_environment_reason(case_id) for case_id, verdict in verdicts.items()
                             if verdict == 'needs_environment'}
        if needs_environment:
            entry['needs_environment'] = needs_environment
            unmeasured.update(filter(unmeasured_reason, needs_environment))
        for case_id, verdict in verdicts.items():
            if verdict in ('upstream_race', 'not_ratcheted'):
                entry[verdict] = {case_id: NC_DATAGRAM_RACE}
                print(f'zxsh-parity: {case_id}: {verdict} ({NC_DATAGRAM_RACE}); excluded from passing.txt')
        if live_outcomes:
            entry['recorded_failures_in_reference_now'] = live_outcomes
        entry['candidate_wall_seconds'] = observation.wall_seconds
        if run.reference is not None:
            if 'native_reference_tool' not in receipt.data:
                xsht = reference.with_name('xsht')
                receipt.data['native_reference_tool'] = {'path': str(xsht), 'sha256': digest(xsht)}
            entry['reference_wall_seconds'] = run.reference.wall_seconds
            entry['reference_tests'] = run.reference_tests
            if run.scaled_timeout is not None:
                entry['slow_in_reference'] = True
                entry['scaled_limit_seconds'] = run.scaled_timeout
                print(f'zxsh-parity: {path}: slow in the reference ({run.reference.wall_seconds:.2f}s); '
                      f'candidate {observation.wall_seconds:.2f}s, scaled limit {run.scaled_timeout:.2f}s')
        discard(base)
    print(f'zxsh-parity: native tests at {target}, against recorded {scope.platform} outcomes: {counts["tests"]} tests in '
          f'{counts["files"]} files: {counts["passed"]} passed as recorded, {counts["skipped"]} skipped as recorded, '
          f'{counts["unsupported"]} unsupported, {counts["differ"]} differ, {counts["rejected"]} '
          f'in rejected files, {counts["missing"]} missing, {counts["extra"]} extra, {counts["spurious"]} spurious')
    print(f'zxsh-parity: nested reference runs: {reference_time:.2f}s wall time')
    print(f'zxsh-parity: native cases needing environment: {counts["needs_environment"]}')
    print(f'zxsh-parity: native upstream races: {counts["upstream_race"]}; '
          f'passed but excluded from ratchet: {counts["not_ratcheted"]}')
    slow_files = [case['id'].removeprefix('native/') for case in receipt.data['cases'] if case.get('slow_in_reference')]
    counts['slow_in_reference'] = len(slow_files)
    slow_paths = ' (' + ', '.join(slow_files) + ')' if slow_files else ''
    print(f'zxsh-parity: native files slow in the reference: {len(slow_files)}{slow_paths}')
    disagreed = bool(counts['differ'] or counts['rejected'] or counts['missing'] or counts['extra'] or counts['spurious'])
    ratchet = passing_ratchet(as_recorded, paths, only, update and not disagreed, baseline, drop, scope.platform,
                              frozenset(unmeasured))
    closing = closing_report(recorded, as_recorded, milestone)
    witnessed = milestone is None or witness_report(tool, target, run_dir, receipt, milestone, recorded)
    counts['ratchet'] = ratchet
    receipt.write(counts)
    return 1 if disagreed or ratchet != Ratchet.HELD or not closing or not witnessed else 0


WITNESS_SUFFIX = '.witnesses.txt'


@dataclass(frozen=True)
class Witness:
    """A test id a milestone needs to execute and pass under both runners,
    and the environment variables its fixture reads, passed through from the
    runner's own environment."""
    case_id: str
    fixture: tuple[str, ...] = ()


def read_witnesses(path: Path, recorded: dict[str, dict[str, str]]) -> list[Witness]:
    witnesses = []
    for line in read_lines(path):
        case_id, _, names = line.partition('\t')
        fixture = tuple(names.split())
        file, separator, name = case_id.rpartition('::')
        if not separator or not file or not name:
            die(f'{path.relative_to(ROOT)}: {case_id} is not FILE::NAME')
        if case_id not in recorded.get(file, {}):
            die(f'{path.relative_to(ROOT)}: {case_id} has no recorded outcome for this target')
        reserved = [n for n in fixture if n in RESERVED_ENV]
        if reserved:
            die(f'{path.relative_to(ROOT)}: {case_id} may not pass through {", ".join(reserved)}')
        if any(w.case_id == case_id for w in witnesses):
            die(f'{path.relative_to(ROOT)}: duplicate witness {case_id}')
        witnesses.append(Witness(case_id, fixture))
    return witnesses


def witness_file_verdicts(reference_tool: Path, tools: dict[str, Path], path: str, witnesses: list[Witness],
                          files: dict[str, Staged], base: Path, environ: dict[str, str]) -> dict[str, str]:
    """Runs only the witnesses of one file, by `test --exact-id`, under zxsht
    and the reference xsht, and scores each id by both reports: `match` when
    both ran it and it passed. A fixture variable missing from `environ`, a
    skip in either run, a refusal or an id either run lacks fails it, as
    does a fixture tool missing from the invoking PATH."""
    verdicts: dict[str, str] = {}
    runnable = []
    needed = fixture_tools_needed(files, fixture_tools())
    missing = missing_fixture_tools(needed, fixture_tools())
    if missing:
        print(f'zxsh-parity: {fixture_tool_failure(path, missing)}')
    linked = linked_fixture_tools(needed, fixture_tools())
    for witness in witnesses:
        if all(environ.get(name) for name in witness.fixture) and not missing:
            runnable.append(witness)
        else:
            verdicts[witness.case_id] = 'fixture-absent'
    if not runnable:
        return verdicts
    fixture = {name: environ[name] for witness in runnable for name in witness.fixture}
    case = Case(f'witness/{path}', f'xsh:{path}', [], fixture)
    selection = [arg for witness in runnable for arg in ('--exact-id', witness.case_id)]
    events = base / 'events.jsonl'
    candidate = observe_tool(tools['xsht'], ['test', '--keep-temp', '--stop-on-unsupported', '--events-jsonl',
                             str(events), *selection], case, files, base / 'work', NATIVE_TIMEOUT, tools={**tools, **linked})
    expected = {witness.case_id: 'passed' for witness in runnable}
    got, _, _ = native_file_verdicts(reference_tool.with_name('xsh'), path, expected, base, candidate, exact=True)
    outcomes = {}
    if events.exists():
        for line in events.read_text(encoding='utf-8').splitlines():
            item = json.loads(line)
            if item['event'] == 'case_finished':
                outcomes[item['case_id']] = item['outcome']
    for case_id in expected:
        if b'xsht: missing exact test ID: ' + case_id.encode() + b'\n' in candidate.stderr:
            got[case_id] = 'missing'
        elif outcomes.get(case_id) == 'skipped':
            got[case_id] = 'skipped'
    reference_events = base / 'reference-events.jsonl'
    reference = observe_tool(reference_tool, ['test', '--events-jsonl', str(reference_events), *selection], case, files,
                             base / 'reference', NATIVE_REFERENCE_TIMEOUT, tools={'xsht': reference_tool, 'xsh': reference_tool.with_name('xsh'), **linked})
    reference_outcomes = {}
    if reference_events.exists() and not reference_invalid(reference):
        for line in reference_events.read_text(encoding='utf-8').splitlines():
            item = json.loads(line)
            if item['event'] == 'case_finished':
                reference_outcomes[item['case_id']] = item['outcome']
    for case_id, verdict in got.items():
        if case_id not in expected:
            verdicts[case_id] = verdict
            continue
        theirs = reference_outcomes.get(case_id, 'missing')
        if verdict == 'passed' and theirs == 'passed':
            verdicts[case_id] = 'match'
        elif verdict == 'passed':
            verdicts[case_id] = f'reference-{theirs}'
        else:
            verdicts[case_id] = verdict
    return verdicts


def witness_report(tool: Path, target: str, run_dir: Path, receipt: Receipt, milestone: str,
                   recorded: dict[str, dict[str, str]]) -> bool:
    """Runs the milestone's witness ids, if it lists any, and prints how many
    match. True only when every one does."""
    path = PROGRESS / f'{milestone}{WITNESS_SUFFIX}'
    if not path.exists():
        return True
    witnesses = read_witnesses(path, recorded)
    by_file: dict[str, list[Witness]] = {}
    for witness in witnesses:
        by_file.setdefault(witness.case_id.rpartition('::')[0], []).append(witness)
    tree = TargetTree.at(target)
    tools = native_tools(tool, run_dir / 'witness-tools')
    reference_tool = Path(receipt.data['reference']['path']).with_name('xsht')
    if not reference_tool.is_file():
        die(f'witnesses need the reference test tool at {reference_tool}')
    matched = 0
    for file, listed in sorted(by_file.items()):
        # One run per id, so a refusal in one selected test hides no other.
        verdicts: dict[str, str] = {}
        files = tree.native_files(file)
        for index, witness in enumerate(listed):
            label = f'witness__{file.replace("/", "__")}__{index}'
            base = native_file_dir(run_dir, file, label) if receipt.data['native_platform'] == LINUX else run_dir / label
            verdicts.update(witness_file_verdicts(reference_tool, tools, file, [witness], files, base, dict(os.environ)))
            discard(base)
        matched += sum(1 for w in listed if verdicts.get(w.case_id) == 'match')
        bad = sorted((case_id, verdict) for case_id, verdict in verdicts.items() if verdict != 'match')
        outcome = Outcome('match' if not bad else 'differ', [f'{case_id}: {verdict}' for case_id, verdict in bad])
        if bad:
            print_outcome(f'witness/{file}', outcome)
        receipt.record(f'witness/{file}', outcome)['tests'] = verdicts
    print(f'zxsh-parity: {milestone} witnesses: {matched} of {len(witnesses)} ids match')
    return matched == len(witnesses)


def native_witnesses(tool: Path, target: str, run_dir: Path, receipt: Receipt, milestone: str, tests: Path) -> int:
    if not (PROGRESS / f'{milestone}{WITNESS_SUFFIX}').exists():
        die(f'no witness ids for {milestone} in {PROGRESS.relative_to(ROOT)}')
    witnessed = witness_report(tool, target, run_dir, receipt, milestone, recorded_outcomes(tests))
    receipt.write({'witnesses': milestone, 'matched': witnessed})
    return 0 if witnessed else 1


def read_lines(path: Path) -> list[str]:
    return [line for line in path.read_text(encoding='utf-8').splitlines() if line and not line.startswith('#')]


def promotion_ids(runs: list[dict], expected: dict, recorded: dict[str, dict[str, str]], baseline: set[str],
                  *, initial: bool = False) -> set[str]:
    previous = None
    matched_failures = None
    finished = None
    for run in runs:
        if any(run[key] != value for key, value in expected.items()):
            raise ValueError('native qualification provenance mismatch')
        start = datetime.datetime.strptime(run['run'].split('-')[0], '%Y%m%dT%H%M%SZ').replace(tzinfo=datetime.timezone.utc)
        end = datetime.datetime.fromisoformat(run['finished'])
        if end <= start or (finished and start <= finished):
            raise ValueError('need two distinct completed native runs in chronological order')
        finished = end
        verdicts = {}
        counts = dict.fromkeys(('passed', 'skipped', 'unsupported', 'differ', 'rejected', 'spurious',
                                'needs_environment', 'upstream_race', 'not_ratcheted', 'missing', 'extra'), 0)
        files = {f'native/{path}': tests for path, tests in recorded.items()}
        run_matched_failures = set()
        for case in run['cases']:
            tests = files.pop(case['id'], None)
            if tests is None:
                raise ValueError('duplicate or unknown native file')
            if tests.keys() != case['tests'].keys():
                raise ValueError(f'incomplete or extra test IDs in {case["id"]}')
            bad = False
            for key, verdict in case['tests'].items():
                if verdict not in counts or verdict in ('missing', 'extra'):
                    raise ValueError(f'invalid verdict for {key}')
                if verdict in ('passed', 'skipped') and verdict != tests[key]:
                    live = case.get('recorded_failures_in_reference_now', {}).get(key)
                    if tests[key] == 'failed' and live == 'failed':
                        run_matched_failures.add(key)
                    elif live != verdict or not live_reference_needed(key, tests[key], 'differ', {'outcome': verdict}, LINUX):
                        raise ValueError(f'unverified live outcome for {key}')
                counts[verdict] += 1
                verdicts[key] = verdict
                bad |= verdict in ('differ', 'rejected', 'spurious')
            if case['verdict'] != ('differ' if bad else 'match'):
                raise ValueError(f'inconsistent file verdict for {case["id"]}')
        counts.update(files=len(recorded), tests=len(verdicts))
        if files or any(run['counts'][key] != value for key, value in counts.items()):
            raise ValueError('incomplete native coverage or inconsistent totals')
        required = Ratchet.UNINITIALIZED if initial else Ratchet.NEW
        if Ratchet(run['counts']['ratchet']) != required or run['counts']['slow_in_reference']:
            raise ValueError('need a complete native gain without losses or slow reference cases')
        if previous is not None and verdicts != previous:
            raise ValueError('native runs disagree')
        if matched_failures is not None and run_matched_failures != matched_failures:
            raise ValueError('native runs disagree on live failure outcomes')
        previous = verdicts
        matched_failures = run_matched_failures
        unmeasured = {key for case in run['cases'] for key, reason in case.get('needs_environment', {}).items()
                      if reason and reason == unmeasured_reason(key) and verdicts.get(key) == 'needs_environment'}
    if len(runs) != 2 or not previous:
        raise ValueError('need two complete native receipts')
    ids = {key for key, verdict in previous.items() if verdict in ('passed', 'skipped')} - matched_failures
    ids |= baseline & unmeasured
    if not baseline or not baseline < ids:
        raise ValueError('promotion must strictly extend the committed baseline')
    return ids


def unique_entries(pairs: list[tuple[str, object]]) -> dict:
    values = dict(pairs)
    if len(values) != len(pairs):
        raise ValueError('duplicate JSON key in native receipt')
    return values


def requires_initial_promotion(baseline: Path) -> bool:
    return not baseline.exists() and any(baseline.parent.parent.glob('*/passing.txt'))


def inherited_matches(baseline: Path, recorded: dict[str, dict[str, str]]) -> set[str]:
    protected = set()
    for prior in sorted(baseline.parent.parent.glob('*/passing.txt')):
        protected.update(read_lines(prior))
    surviving = protected.intersection(key for tests in recorded.values() for key in tests)
    for key in sorted(protected - surviving):
        print(f'zxsh-parity: historical ID absent from current inventory: {key}')
    return surviving


def read_receipt(name: str, *modes: Literal['native', 'frontier', 'sweep'], directory: Path = SCRATCH / 'receipts') -> dict:
    match = re.fullmatch(r'[0-9]{8}T[0-9]{6}Z-([a-z]+)-[0-9]+', name)
    if not match or match[1] not in modes:
        raise ValueError(f'expected a {" or ".join(modes)} run ID')
    path = directory / f'{name}.json'
    with open(path, 'rb', opener=lambda p, flags: os.open(p, flags | os.O_NOFOLLOW | os.O_NONBLOCK)) as receipt:
        if not stat.S_ISREG(os.fstat(receipt.fileno()).st_mode):
            raise ValueError('expected a regular receipt file')
        raw = receipt.read()
    run = json.loads(raw, object_pairs_hook=unique_entries)
    if run['run'] != name or run['mode'] != match[1]:
        raise ValueError('receipt name or mode mismatch')
    print(f'zxsh-parity: {name} sha256 {hashlib.sha256(raw).hexdigest()}')
    return run


def artifact_hashes(run: dict, target: str) -> tuple[str, str, str]:
    candidate = run['candidate']
    if (run['target'] != target or run['class'] != 'qualifying' or run['bpoz']['dirty'] is not False
            or candidate['origin'] != 'build'):
        raise ValueError('expected qualifying build for the current target')
    if run['mode'] == 'sweep':
        hashes = candidate['sha256'], candidate['zxsht_sha256'], candidate['xsh_test_helper_sha256']
    else:
        hashes = candidate['zxsh_sha256'], candidate['sha256'], candidate['xsh_test_helper_sha256']
    if not all(re.fullmatch('[0-9a-f]{64}', value) for value in hashes):
        raise ValueError('invalid artifact digest')
    return hashes


def verify_artifacts(target: str, first: str, second: str, directory: Path = SCRATCH / 'receipts') -> None:
    native_run = read_receipt(first, 'native', directory=directory)
    other = read_receipt(second, 'frontier', 'sweep', directory=directory)
    if artifact_hashes(native_run, target) != artifact_hashes(other, target):
        raise ValueError('candidate artifacts differ')


def promote_native(target: str, names: list[str]) -> int:
    scope = NativeScope(APP / 'compat', LINUX, target)
    execution = os.environ.get('ZXSH_PARITY_EXECUTION', '')
    if not execution.startswith('linux-x86-64-fixture:') or source_state(ROOT).changes:
        raise ValueError('promotion requires the Linux fixture and a clean checkout')
    runs = [read_receipt(name, 'native') for name in names]
    revision = runs[0]['bpoz']['revision']
    if not re.fullmatch('[0-9a-f]{40}', revision):
        raise ValueError('invalid qualification revision')
    git(ROOT, 'merge-base', '--is-ancestor', revision, 'HEAD')
    git(ROOT, 'diff', '--exit-code', '--quiet', revision, 'HEAD', '--', '.', ':!docs', ':!TODO.md', ':!scripts/zxsh-parity.py')
    reference = reference_binary(target, build_xsht=True, build_helper=True).resolve()
    tool = Path(runs[0]['candidate']['path'])
    if tool.name != 'zxsht' or not tool.resolve().is_relative_to(ROOT / '.zig-cache') or tool != tool.resolve():
        raise ValueError('expected a local zxsht build artifact')
    tests = native_inputs(scope, reference, tool, True)
    expected = {
        'mode': 'native', 'class': 'qualifying', 'target': target, 'native_platform': LINUX,
        'case_set': digest(tests), 'execution': execution, 'diagnostics': 'structure',
        'fixture_tools': describe_fixture_tools(fixture_tools()),
        'host': {'system': platform.system(), 'release': platform.release(), 'machine': platform.machine()},
        'bpoz': {'revision': revision, 'tree': git(ROOT, 'rev-parse', revision + '^{tree}'), 'dirty': False, 'changes': []},
        'candidate': candidate_record(tool, 'build', 'native'),
        'reference': {'path': str(reference), 'sha256': digest(reference), 'provenance': reference_provenance(target)},
    }
    recorded = recorded_outcomes(tests)
    baseline = scope.path('progress', 'passing.txt')
    initial = requires_initial_promotion(baseline)
    protected = inherited_matches(baseline, recorded) if initial else set(read_lines(baseline))
    ids = promotion_ids(runs, expected, recorded, protected, initial=initial)
    return int(passing_ratchet(ids, sorted(recorded), [], True, baseline, platform_name=LINUX) != Ratchet.HELD)


def passing_ratchet(as_recorded: set[str], paths: list[str], only: list[str], update: bool,
                    baseline_path: Path = PASSING, drop: frozenset[str] = frozenset(), platform_name: str = 'macos-arm64',
                    unmeasured: frozenset[str] = frozenset()) -> Ratchet:
    """Fails when a test id that matched its recorded outcome in the
    committed baseline no longer does. --update-baseline records new ones,
    and is refused on a partial run or when the run lost any id not named
    by --drop. Each --drop id must be in the baseline and lost by this run.
    An `unmeasured` id is neither lost nor new, and stays in the baseline."""
    missing_baseline = False
    try:
        baseline = set(read_lines(baseline_path))
    except FileNotFoundError:
        if not update and platform_name != LINUX:
            raise
        baseline = set()
        missing_baseline = True
    selected = set(paths)
    in_scope = {case_id for case_id in baseline if case_id.partition('::')[0] in selected} if only else baseline
    kept = (in_scope & unmeasured) - as_recorded
    if kept:
        print(f'zxsh-parity: ratchet: {len(kept)} protected ids not measured on this host; they stay protected')
    lost = sorted(in_scope - as_recorded - kept)
    gained = sorted(as_recorded - baseline)
    for case_id in lost:
        named = ' (named by --drop)' if case_id in drop else ''
        print(f'zxsh-parity: ratchet: {case_id} matched its recorded outcome in {baseline_path.name} '
              f'and no longer does{named}')
    print(f'zxsh-parity: ratchet: {len(baseline)} ids in the baseline, {len(lost)} lost, {len(gained)} new')
    if not update:
        drop = frozenset()
    unlost = sorted(drop - set(lost))
    for case_id in unlost:
        print(f'zxsh-parity: ratchet: --drop {case_id} is not an id this run lost')
    if unlost:
        return Ratchet.BAD_DROP
    if set(lost) - drop:
        return Ratchet.LOST
    if not update:
        if missing_baseline:
            print(f'zxsh-parity: ratchet: no baseline recorded at {baseline_path}')
            return Ratchet.UNINITIALIZED
        return Ratchet.HELD if not gained else Ratchet.NEW
    if only:
        die('--update-baseline needs a full native run, without --native-only')
    baseline_path.parent.mkdir(parents=True, exist_ok=True)
    baseline_path.write_text(f'# Native test ids that match their recorded {platform_name} outcome. Written by\n'
                       '# `scripts/zxsh-parity.py` via --update-baseline or --promote-native; never edit by hand.\n'
                       + ''.join(f'{case_id}\n' for case_id in sorted(as_recorded | kept)), encoding='utf-8')
    print(f'zxsh-parity: ratchet: wrote {len(as_recorded | kept)} ids to {baseline_path}')
    return Ratchet.HELD


def closing_report(recorded: dict[str, dict[str, str]], as_recorded: set[str], milestone: str | None) -> bool:
    """Prints each milestone closing set's progress. With a milestone named,
    true only when every test id in its closing files matched."""
    complete = True
    for path in sorted(PROGRESS.glob('Z*.closing.txt')):
        name = path.name.removesuffix('.closing.txt')
        files = read_lines(path)
        unknown = [f for f in files if f not in recorded]
        if unknown:
            die(f'{path.relative_to(ROOT)} names files with no recorded tests: {", ".join(unknown)}')
        ids = [case_id for f in files for case_id in recorded[f]]
        done = sum(1 for case_id in ids if case_id in as_recorded)
        whole = sum(1 for f in files if all(case_id in as_recorded for case_id in recorded[f]))
        print(f'zxsh-parity: {name} closing set: {done} of {len(ids)} tests and {whole} of {len(files)} files match')
        if name == milestone and done != len(ids):
            complete = False
    if milestone is not None and not (PROGRESS / f'{milestone}.closing.txt').exists():
        die(f'no closing set for {milestone} in {PROGRESS.relative_to(ROOT)}')
    return complete


GENERIC_TEST_GAP = 'test: FAIL without a diagnostic'


class FrontierFailure(StrEnum):
    UNSUPPORTED = 'unsupported'
    NESTED_REFUSAL = 'nested-refusal'
    MISSING_EXECUTABLE = 'missing-executable'
    MISSING_FILE = 'missing-file'
    STATUS_KIND = 'status-kind'
    VALIDATION = 'validation'
    EXPECT_STATUS = 'test.expect-status'
    EXPECT_OUTPUT = 'test.expect-output'
    ASSERTION = 'assertion'
    TIMEOUT = 'timeout'
    UNKNOWN = 'unclassified'


def frontier_failure(event: dict[str, object] | None) -> FrontierFailure:
    """Only the terminal event for this ID can classify a failed test."""
    if not event or event.get('schema') != 1:
        return FrontierFailure.UNKNOWN
    if event.get('outcome') == 'timed_out':
        return FrontierFailure.TIMEOUT
    reason = event.get('reason')
    if event.get('outcome') != 'failed' or not isinstance(reason, dict) or reason.get('kind') != 'test_failure':
        return FrontierFailure.UNKNOWN
    kind = reason.get('failure_kind')
    if isinstance(kind, str) and kind != FrontierFailure.TIMEOUT:
        with contextlib.suppress(ValueError):
            return FrontierFailure(kind)
    return FrontierFailure.UNKNOWN


def generic_failure_counts(labels: dict[str, list[str]],
                           cases: Iterable[tuple[str, FrontierFailure]]) -> dict[str, Counter[FrontierFailure]]:
    """Keep the single historical gap per file, even for mixed failure kinds."""
    counts: dict[str, Counter[FrontierFailure]] = {
        path: Counter() for path in sorted(labels) if GENERIC_TEST_GAP in labels[path]
    }
    for case_id, kind in cases:
        path = case_id.partition('::')[0]
        if path in counts:
            counts[path][kind] += 1
    return counts


def gaps(tool: Path, tree: 'TargetTree', path: str, workdir: Path, reference_tool: Path | None = None,
         test_timeout: float = TEST_TIMEOUT, reference_timeout: float = NATIVE_REFERENCE_TIMEOUT,
         receipt: Receipt | None = None, protected: frozenset[str] = frozenset()) -> tuple[list[str], list[str], bool]:
    """Collect check labels and, for a check-clean file, failed test labels.
    A test run that outlives `test_timeout` is rerun under the native gate's
    rule when `reference_tool`, the reference's xsht, is itself slow on the
    file: three times the reference's wall time. A `protected` case that this
    host cannot measure adds no label; any other keeps the label it has."""
    discard(workdir)
    stage(workdir, tree.native_files(path))
    needed = fixture_tools_needed(tree.native_files(path), fixture_tools())
    missing = missing_fixture_tools(needed, fixture_tools())
    linked = linked_fixture_tools(needed, fixture_tools())

    def environment(xsht: Path, xsh: Path) -> dict[str, str]:
        tools = workdir.with_name(f'{workdir.name}-path')
        discard(tools)
        tools.mkdir()
        for name, target in {'xsht': xsht.resolve(), 'xsh': xsh.resolve(), **linked}.items():
            (tools / name).symlink_to(target)
        return {'PATH': f'{tools}:{SYSTEM_PATH}', 'HOME': str(workdir), 'TMPDIR': str(workdir), 'LANG': 'C.UTF-8',
                'LC_ALL': 'C.UTF-8'}

    env = environment(tool, tool.with_name('zxsh'))
    try:
        result = subprocess.run([str(tool), 'check', path], cwd=workdir, env=env, stdin=subprocess.DEVNULL,
                                capture_output=True, timeout=CHECK_TIMEOUT)
    except subprocess.TimeoutExpired:
        return ['CRASH timed out'], [], False
    if result.returncode < 0:
        return [f'CRASH signal {-result.returncode}'], [], False
    kinds = set()
    for line in result.stderr.decode('utf-8', 'replace').splitlines():
        match = re.match(r'err\[([^\]]+)\]: (.*)', line)
        if match is None:
            continue
        code, message = match.groups()
        kinds.add(message.removesuffix(UNSUPPORTED_SUFFIX) if code == 'zxsh.unsupported' else f'ERR {code}')
    if result.returncode != 0 and not kinds:
        kinds.add(f'CRASH exit {result.returncode} without a diagnostic')
    if kinds:
        return sorted(kinds), [], False
    def run_tests(binary: Path, limit: float, options: list[str], environ: dict[str, str]) -> tuple[ProcessOutput, list[str]]:
        child = subprocess.Popen([str(binary), 'test', path, *options], cwd=workdir, env=environ, stdin=subprocess.DEVNULL,
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True, restore_signals=True)
        found: list[str] = []
        return collect(child, limit, found), found

    def candidate_tests(limit: float, environ: dict[str, str]) -> tuple[ProcessOutput, list[str], dict[str, FrontierFailure]]:
        options = ['--stop-on-unsupported']
        if receipt is None:
            return (*run_tests(tool, limit, options, environ), {})
        with tempfile.TemporaryDirectory(dir=workdir.parent) as directory:
            events = Path(directory).resolve() / 'events.jsonl'
            options.extend(['--events-jsonl', str(events)])
            output, problems = run_tests(tool, limit, options, environ | {'ZXSH_FRONTIER_FAILURES': '1'})
            try:
                cases = {case_id: frontier_failure(event) for case_id, event in finished_cases(events).items()}
            except (OSError, ValueError, KeyError, TypeError):
                # An interrupted stream cannot supply reliable annotations.
                cases = {}
            return output, problems, cases

    output, problems, failure_kinds = candidate_tests(test_timeout, env)
    if output.watchdog_only and reference_tool is not None:
        discard(workdir)
        stage(workdir, tree.native_files(path))
        timed, timing_problems = run_tests(reference_tool, reference_timeout, [],
                                           environment(reference_tool, reference_tool.with_name('xsh')))
        if not timing_problems and timed.status in (0, 1) and timed.wall_seconds >= test_timeout / 2:
            limit = 3 * timed.wall_seconds
            print(f'zxsh-parity: frontier: {path}: slow in the reference ({timed.wall_seconds:.2f}s); '
                  f'tests rerun with a {limit:.2f}s limit')
            discard(workdir)
            stage(workdir, tree.native_files(path))
            output, problems, failure_kinds = candidate_tests(limit, environment(tool, tool.with_name('zxsh')))
    status, stdout = output.status, output.stdout
    unmeasured: set[str] = set()
    if receipt is not None:
        sections: dict[str, bytearray] = {}
        current: bytearray | None = None
        for raw_line in stdout.splitlines(keepends=True):
            line = raw_line.decode('utf-8', 'replace').rstrip('\r\n')
            if line.startswith(path + '::') and re.search(r' \.\.\. (?:FAILED|TIMEOUT .*|ok|skipped(?::.*)?)$', line):
                current = None
                if line.endswith(' ... FAILED') or ' ... TIMEOUT ' in line:
                    test_id = line.rsplit(' ... ', 1)[0]
                    sections[test_id] = bytearray(raw_line)
            elif line.startswith('---- ') and line.endswith(' ----'):
                current = sections.get(line[5:-5])
            elif line.startswith('test result: '):
                current = None
            if current is not None:
                current.extend(raw_line)
        termination = None if status is None else Termination('signal' if status < 0 else 'exit', abs(status))
        for test_id, section in sections.items():
            observation = Observation(termination, bytes(section), output.stderr, {}, problems, output.wall_seconds, output.watchdog_only)
            entry = receipt.record(test_id, Outcome('differ', ['frontier test failed'], candidate=observation))
            entry['failure_kind'] = failure_kinds.get(test_id, FrontierFailure.UNKNOWN)
            message = ' '.join(section.decode('utf-8', 'replace').split())
            if test_id in protected and (detail := unmeasured_detail(test_id)) and detail in message:
                unmeasured.add(test_id)
                entry['needs_environment'] = unmeasured_reason(test_id)
                print(f'zxsh-parity: frontier: {test_id}: Needs environment: {unmeasured_reason(test_id)}')
    if problems:
        return [], [f'CRASH {problems[0]}'], False
    if status is None:
        return [], ['CRASH no wait status'], False
    if status < 0:
        return [], [f'CRASH signal {-status}'], False
    result = subprocess.CompletedProcess([str(tool), 'test', path], status, stdout, b'')
    test_kinds = set()
    failed = False
    diagnostic = False
    failures = 0
    passed = False
    for line in result.stdout.decode('utf-8', 'replace').splitlines():
        if line.startswith(path + '::') and re.search(r' \.\.\. (?:FAILED|ok|skipped:.*)$', line):
            if line.removesuffix(' ... FAILED') in unmeasured:
                failures += 1
                continue
            if failed and not diagnostic:
                test_kinds.add(GENERIC_TEST_GAP)
            failed = line.endswith(' ... FAILED')
            failures += int(failed)
            diagnostic = False
        elif line.startswith('test result: '):
            if failed and not diagnostic:
                test_kinds.add(GENERIC_TEST_GAP)
            failed = False
            summary = re.fullmatch(r'test result: ok\. (\d+) passed; 0 failed; 0 skipped', line)
            passed = result.returncode == 0 and summary is not None and int(summary.group(1)) > 0
        elif failed:
            for match in re.finditer(r'err\[([a-z0-9._-]+)\]: ', line):
                code = match.group(1)
                if code == 'zxsh.unsupported':
                    end = line.find(UNSUPPORTED_SUFFIX, match.end())
                    if end < 0:
                        continue
                    # The fixture directory differs on every run; the module's name does not.
                    label = re.sub(r'^(in loaded module )/\S*/', r'\1', line[match.end():end])
                else:
                    label = f'ERR {code}'
                test_kinds.add(f'test: {label}')
                diagnostic = True
    if failed and not diagnostic:
        test_kinds.add(GENERIC_TEST_GAP)
    if result.returncode != (1 if failures else 0):
        test_kinds.add(f'CRASH unexpected exit {result.returncode}')
    if missing and any(kind == GENERIC_TEST_GAP or kind.startswith(('test: ERR ', 'CRASH'))
                       for kind in test_kinds):
        die(f'frontier: {fixture_tool_failure(path, missing)}')
    return [], sorted(test_kinds), passed


def native_paths(tests: Path) -> list[str]:
    return sorted(recorded_outcomes(tests))


def frontier(tool: Path, target: str, run_dir: Path, update: bool, paths: list[str], baseline_path: Path = FRONTIER, allowed_clean_regressions: set[str] | None = None,
             reference_tool: Path | None = None, receipt: Receipt | None = None) -> int:
    """The leading indicator: per native test file, the distinct constructs
    zxsh still refuses. Fails when the run differs from the committed
    baseline or check crashes. --update-baseline records the run, and is
    refused when a file that checked clean no longer does; files that gained
    gaps are printed so the commit can explain them."""
    run_dir.chmod(0o700)
    tree = TargetTree.at(target)
    print_fixture_tools(fixture_tools())
    passing = baseline_path.with_name('passing.txt')
    protected = frozenset(read_lines(passing)) if passing.exists() else frozenset()
    results = {path: gaps(tool, tree, path, run_dir / 'check', reference_tool, receipt=receipt, protected=protected)
               for path in paths}
    checks = {path: result[0] for path, result in results.items()}
    now = {path: sorted(set(result[0] + result[1])) for path, result in results.items()}
    before: dict[str, list[str]] = {}
    for line in read_lines(baseline_path) if baseline_path.exists() or not update else []:
        path, _, *kinds = line.split('\t')
        before[path] = kinds
    crashed = sorted(path for path, kinds in now.items() if any(k.startswith('CRASH') for k in kinds))
    before_checks = {path: [k for k in kinds if not k.startswith('test: ')] for path, kinds in before.items()}
    regressed_clean = sorted(path for path in checks if before_checks.get(path) == [] and checks[path])
    grew = sorted(path for path in now if path in before and len(now[path]) > len(before[path]))
    shrank = sorted(path for path in now if path in before and len(now[path]) < len(before[path]))
    for path in crashed:
        print(f'zxsh-parity: frontier: zxsht crashed on {path}: {now[path]}')
    for path in grew:
        added = sorted(set(now[path]) - set(before[path]))
        print(f'zxsh-parity: frontier: {path}: {len(before[path])} -> {len(now[path])} gaps; new: {added}')
    histogram: dict[int, int] = {}
    for kinds in now.values():
        histogram[min(len(kinds), 11)] = histogram.get(min(len(kinds), 11), 0) + 1
    clean_before = sum(1 for kinds in before_checks.values() if not kinds)
    clean_now = sum(1 for kinds in checks.values() if not kinds)
    print(f'zxsh-parity: frontier: {len(paths)} native files; files by gap count (11 means 11 or more): '
          + ', '.join(f'{k}: {v}' for k, v in sorted(histogram.items())))
    print(f'zxsh-parity: frontier: {clean_now} check clean (baseline {clean_before}); '
          f'{sum(len(k) for k in now.values())} gaps in total (baseline {sum(len(k) for k in before.values())}); '
          f'{len(shrank)} files fewer, {len(grew)} files more')
    print(f'zxsh-parity: frontier: {sum(result[2] for result in results.values())} files with all tests passed')
    if receipt is not None:
        failures = ((case['id'], case['failure_kind']) for case in receipt.data['cases'])
        receipt.data['generic_failure_counts'] = generic_failure_counts(now, failures)
        receipt.write({'files': len(paths), 'gaps': sum(len(k) for k in now.values()),
                       'failed_tests': len(receipt.data['cases'])})
    blocked = sorted(path for path in regressed_clean if not (update and allowed_clean_regressions and path in allowed_clean_regressions))
    waived = sorted(path for path in regressed_clean if update and allowed_clean_regressions and path in allowed_clean_regressions)
    for path in waived:
        print(f'zxsh-parity: frontier: {path} checked clean in the baseline and now refuses {now[path]} (allowed)')
    unused = sorted((allowed_clean_regressions or set()) - set(regressed_clean))
    if unused:
        die(f'--allow-check-regression names no regressed clean file: {", ".join(unused)}')
    if crashed or blocked:
        for path in blocked:
            print(f'zxsh-parity: frontier: {path} checked clean in the baseline and now refuses {now[path]}')
        return 1
    if update:
        baseline_path.parent.mkdir(parents=True, exist_ok=True)
        baseline_path.write_text('# Distinct constructs zxsh refuses per native test file: path, count, labels.\n'
                            '# Written by `scripts/zxsh-parity.py --frontier ZXSHT --update-baseline`; never edit by hand.\n'
                            + ''.join('\t'.join([path, str(len(kinds)), *kinds]) + '\n' for path, kinds in sorted(now.items())),
                            encoding='utf-8')
        print(f'zxsh-parity: frontier: wrote {baseline_path}')
        return 0
    if now != before:
        print('zxsh-parity: frontier: the baseline does not match this run; record it with --update-baseline')
        return 1
    return 0


def observe_tool(binary: Path, argv: list[str], case: Case, files: dict[str, Staged], workdir: Path, timeout: float,
                 tools: dict[str, Path] | None = None) -> Observation:
    """`observe` for a tool command line rather than a script operand. Each
    of `tools` is on PATH under its name, as the reference's own tools were
    when it recorded its outcomes."""
    workdir.mkdir(parents=True)
    (workdir / 'tmp').mkdir()
    stage(workdir, files)
    wires = workdir.parent / f'{workdir.name}-path'
    wire_log = workdir.parent / f'{workdir.name}-tripwire.log'
    tripwires(wires, wire_log)
    for name, tool in (tools or {}).items():
        (wires / name).unlink(missing_ok=True)
        (wires / name).symlink_to(tool.resolve())
    env = {**case.env, 'PATH': f'{wires}:{SYSTEM_PATH}', 'HOME': str(workdir), 'TMPDIR': str(workdir / 'tmp'),
           'LANG': 'C.UTF-8', 'LC_ALL': 'C.UTF-8'}
    problems: list[str] = []
    copied = {path.absolute() for path in (binary, *(tools or {}).values())
              if path.absolute() in _native_copy_evidence}
    for path in copied:
        verify_native_copy(path)
    try:
        child = subprocess.Popen([str(binary), *argv], cwd=workdir, env=env, stdin=subprocess.DEVNULL,
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True, restore_signals=True)
        output = collect(child, timeout, problems)
    finally:
        for path in copied:
            verify_native_copy(path)
    if wire_log.exists():
        problems.append('invoked an interpreter through PATH: ' + wire_log.read_text(encoding='utf-8').strip())
    watchdog_only = output.watchdog_only and not wire_log.exists()
    termination = None
    if output.status is not None:
        termination = Termination('signal', -output.status) if output.status < 0 else Termination('exit', output.status)
        if termination.kind == 'signal':
            problems.append(f'killed by signal {termination.value}')
    return Observation(termination, output.stdout, output.stderr, {}, problems, output.wall_seconds, watchdog_only, child.pid)


def sweep_paths(target: str) -> list[str]:
    listed = sorted(p for p in TargetTree.at(target).paths if p.startswith(tuple(root + '/' for root in SWEEP_ROOTS)))
    # core/tests/data holds helper scripts that act when run; only the test
    # files themselves are swept there.
    return [path for path in listed if path.endswith('.xsh')
            and (not path.startswith('core/tests/') or Path(path).name.startswith('test-'))
            and not path.startswith('core/tests/data/')]


def reference_provenance(target: str) -> dict:
    if platform.system() == 'Linux' and platform.machine() == 'x86_64':
        scope = NativeScope(APP / 'compat', LINUX, target)
        return json.loads(scope.path('inventory', 'reference.json').read_text(encoding='utf-8'))['provenance']
    return {'revision': target, 'built': 'by this runner in .work/tmp/xsh-oracle, verification profile'}


def reference_binary(target: str, *, build_xsht: bool, build_helper: bool = False) -> Path:
    """Rust XSH built in a dedicated worktree at the compatibility target."""
    worktree = ROOT / '.work' / 'tmp' / 'xsh-oracle' / f'rev-{target}'
    if platform.system() == 'Linux' and platform.machine() == 'x86_64':
        scope = NativeScope(APP / 'compat', LINUX, target)
        retained = worktree.with_name(scope.reference_tag())
        if retained.exists():
            worktree = retained
        xsht = worktree / 'target' / LINUX_TRIPLE / 'verification' / 'xsht'
        try:
            reference_worktree(xsht, scope)
            verify_reference(scope, xsht)
        except (OSError, ValueError, subprocess.CalledProcessError) as error:
            die(f'provide the exact owned musl verification build: {error}')
        return xsht.with_name('xsh')
    if not (worktree / '.git').exists():
        worktree.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(['git', '-C', str(XSH_REPO), 'worktree', 'add', '--detach', str(worktree), target], check=True,
                       stdout=subprocess.DEVNULL)
    head = git(worktree, 'rev-parse', 'HEAD')
    if head != target:
        die(f'reference worktree {worktree} is at {head}, expected {target}')
    if git(worktree, 'status', '--porcelain', '--untracked-files=no'):
        die(f'reference worktree {worktree} has local changes')
    rustc = subprocess.run(['rustc', '-vV'], cwd=worktree, capture_output=True, text=True, check=True).stdout
    host = next(line.split(': ', 1)[1] for line in rustc.splitlines() if line.startswith('host: '))
    # The verification profile is the one XSH's own native suite runs.
    command = ['cargo', 'build', '--locked', '--profile', 'verification', '--target', host, '-p', 'xsh', '--bin', 'xsh']
    binary = worktree / 'target' / host / 'verification' / 'xsh'
    wanted = [binary]
    if build_xsht:
        command.extend(('-p', 'xsht', '--bin', 'xsht'))
        wanted.append(binary.with_name('xsht'))
    if build_helper:
        command.extend(('--bin', 'xsh-test-helper'))
        wanted.append(binary.with_name('xsh-test-helper'))
    # On macOS cargo removes and copies a binary again on every build, even a
    # fresh one, so a second runner building here would take the binary away
    # from under a running one. Build once per binary, under a lock shared by
    # every checkout that links this worktree.
    state = worktree.resolve() / 'target'
    state.mkdir(exist_ok=True)
    stamp = state / f'zxsh-parity-{host}.built'
    with open(state / 'zxsh-parity.lock', 'w', encoding='utf-8') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if not reference_built(stamp, wanted):
            subprocess.run(command, cwd=worktree, check=True, stdout=subprocess.DEVNULL)
            built = [path for path in (binary, binary.with_name('xsht'), binary.with_name('xsh-test-helper'))
                     if path.exists()]
            stamp.write_text(json.dumps({path.name: binary_identity(path) for path in built}), encoding='utf-8')
    return binary


def binary_identity(path: Path) -> list[int]:
    found = path.stat()
    return [found.st_size, found.st_mtime_ns]


def reference_built(stamp: Path, wanted: list[Path]) -> bool:
    """Whether the stamp of the last build still describes every wanted binary."""
    try:
        recorded = json.loads(stamp.read_text(encoding='utf-8'))
        return all(recorded.get(path.name) == binary_identity(path) for path in wanted)
    except (OSError, ValueError, AttributeError):
        return False


def fake(directory: Path, name: str, body: str) -> Path:
    path = directory / name
    path.write_text('#!/bin/sh\n' + body, encoding='utf-8')
    path.chmod(0o755)
    return path


def fixture_tool_controls(reference: Path, target: str, directory: Path) -> tuple[int, int]:
    """A named fixture tool must reach both runs on PATH when present, and a
    missing one must fail the case or file that needs it, never score it."""
    directory.mkdir(parents=True)
    name = 'zxsh-parity-fixture'
    present = {name: FixtureTool(fake(directory, name, 'echo fixture ran\n'), 'fixture 1')}
    absent = {name: FixtureTool(None, None)}
    case = Case('control/fixture-tool', 'local:controls/fixture-tool.xsh', [])
    failures = 0
    needs = [(b'spawn run python3.15 -c x\n', ['python3.15']), (b'run python3 -c x\n', ['python3']),
             (b'run /usr/bin/python3 -c x\n', []), (b'let tool = "python3.15x"\n', [])]
    found = [fixture_tools_needed({'a.xsh': source}, FIXTURE_TOOLS) for source, _ in needs]
    ok = found == [want for _, want in needs]
    print(f'{"ok  " if ok else "FAIL"} control fixture-tool-needs: {found}')
    failures += not ok
    outcome = run_case(reference, reference, case, target, directory / 'present', DEFAULT_TIMEOUT, False, present)
    ok = (outcome.verdict == 'match' and outcome.reference is not None
          and outcome.reference.stdout == b'fixture ran\n')
    print(f'{"ok  " if ok else "FAIL"} control fixture-tool-present: {outcome.verdict}')
    failures += not ok
    outcome = run_case(reference, reference, case, target, directory / 'absent', DEFAULT_TIMEOUT, False, absent)
    ok = outcome.verdict == 'invalid' and any(name in difference for difference in outcome.differences)
    print(f'{"ok  " if ok else "FAIL"} control fixture-tool-missing: {outcome.verdict}')
    failures += not ok
    for label, verdicts, refused in [('missing-differ', {'t': 'differ'}, True),
                                     ('missing-rejected', {'t': 'rejected'}, True),
                                     ('missing-unsupported', {'t': 'unsupported'}, False)]:
        try:
            with contextlib.redirect_stdout(io.StringIO()):
                native_fixture_check('control.xsh', [name], verdicts)
        except ValueError as error:
            ok = refused and name in str(error)
        else:
            ok = not refused
        print(f'{"ok  " if ok else "FAIL"} control native-fixture-{label}: {"refused" if refused == ok else "accepted"}')
        failures += not ok
    return 6, failures


def selection_controls(directory: Path) -> tuple[int, int]:
    directory.mkdir(parents=True)
    fixture = directory / 'absolute-case.xsh'
    fixture.write_text('print "absolute fixture"\n', encoding='utf-8')
    selection = directory / 'selection.tsv'
    selection.write_text(f'absolute\tlocal:{fixture}\t[]\n', encoding='utf-8')
    stderr = io.StringIO()
    try:
        with contextlib.redirect_stderr(stderr):
            load_selection(selection)
    except SystemExit as error:
        ok = error.code == 2 and f'{selection}:1: local source must be relative to apps/zxsh/parity' in stderr.getvalue()
    else:
        ok = False
    print(f'{"ok  " if ok else "FAIL"} control absolute-local-selection: {"rejected" if ok else "accepted"}')
    failures = 0
    failures += not ok
    selection.write_text('darwin\tlocal:controls/missing-module.xsh\t[]\t{}\tdarwin-script\n', encoding='utf-8')
    case, = load_selection(selection)
    base = directory / 'darwin'
    with patch.object(platform, 'system', return_value='Linux'):
        outcome = run_case(fixture, fixture, case, '', base, DEFAULT_TIMEOUT, False)
        missing = run_case(fixture, fixture, replace(case, source='local:controls/absent.xsh'),
                           '', base, DEFAULT_TIMEOUT, False)
    ok = outcome.verdict == 'needs_environment' and outcome.differences[0].startswith('Needs environment:') and not base.exists()
    print(f'{"ok  " if ok else "FAIL"} control darwin-script-on-linux: {outcome.verdict}')
    missing_ok = missing.verdict == 'invalid' and missing.differences[0].startswith('missing:')
    print(f'{"ok  " if missing_ok else "FAIL"} control missing-darwin-script-on-linux: {missing.verdict}')
    selection.write_text('linux\tlocal:controls/missing-module.xsh\t[]\t{}\tlinux-musl-script\n', encoding='utf-8')
    linux_case, = load_selection(selection)
    with patch.object(platform, 'system', return_value='Darwin'):
        linux = run_case(fixture, fixture, linux_case, '', base, DEFAULT_TIMEOUT, False)
    linux_ok = linux.verdict == 'needs_environment' and not base.exists()
    print(f'{"ok  " if linux_ok else "FAIL"} control linux-musl-script-on-darwin: {linux.verdict}')
    return 4, failures + (not ok) + (not missing_ok) + (not linux_ok)


def provenance_controls(directory: Path, target: str) -> tuple[int, int]:
    """A receipt qualifies only for the exact committed tree and a candidate
    built from it: a modified or untracked file, a supplied binary or a
    reference built elsewhere each make the run exploratory."""
    directory.mkdir(parents=True)
    repo = directory / 'checkout'
    repo.mkdir()
    identity = ['-c', 'user.name=control', '-c', 'user.email=control@invalid', '-c', 'commit.gpgsign=false']
    subprocess.run(['git', '-C', str(repo), 'init', '-q'], check=True)
    (repo / 'tracked').write_text('one\n', encoding='utf-8')
    (repo / '.gitignore').write_text('ignored\n', encoding='utf-8')
    subprocess.run(['git', '-C', str(repo), 'add', '.'], check=True)
    subprocess.run(['git', '-C', str(repo), *identity, 'commit', '-q', '-m', 'control'], check=True)
    built = {'revision': target}
    elsewhere = {'revision': 'another'}
    states: dict[str, SourceState] = {'clean': source_state(repo)}
    (repo / 'ignored').write_text('scratch\n', encoding='utf-8')
    states['ignored-file'] = source_state(repo)
    (repo / 'untracked').write_text('new\n', encoding='utf-8')
    states['untracked-file'] = source_state(repo)
    (repo / 'untracked').unlink()
    (repo / 'tracked').write_text('two\n', encoding='utf-8')
    states['modified-file'] = source_state(repo)
    # label: (state, reference provenance, candidate origin, expected class)
    table: dict[str, tuple[str, dict | None, CandidateOrigin, str]] = {
        'clean-build': ('clean', built, 'build', 'qualifying'),
        'ignored-file': ('ignored-file', built, 'build', 'qualifying'),
        'untracked-file': ('untracked-file', built, 'build', 'exploratory'),
        'modified-file': ('modified-file', built, 'build', 'exploratory'),
        'supplied-candidate': ('clean', built, 'supplied', 'exploratory'),
        'reference-elsewhere': ('clean', elsewhere, 'build', 'exploratory'),
        'no-provenance': ('clean', None, 'build', 'exploratory'),
        'no-candidate': ('clean', built, 'none', 'qualifying'),
    }
    failures = 0
    for label, (state, provenance, origin, expected) in table.items():
        found = run_class(target, provenance, states[state], origin)
        ok = found == expected
        print(f'{"ok  " if ok else "FAIL"} control provenance-{label}: {found}')
        failures += not ok
    tree_ok = states['modified-file'].tree == states['clean'].tree and states['clean'].changes == ()
    print(f'{"ok  " if tree_ok else "FAIL"} control provenance-tree: {states["clean"].tree}')
    failures += not tree_ok
    return len(table) + 1, failures


def nested_replay_controls(directory: Path) -> tuple[int, int]:
    def write(root: Path, change: str) -> None:
        root.mkdir(parents=True, exist_ok=True)
        script = root / 'script.xsh'
        script.write_text('print "changed"' if change == 'source' else f'print "{root}"', encoding='utf-8')
        line = 2 if change == 'location' else 1
        diagnostic = f'err[check.type-mismatch]: mismatch\n  {root}/generated.xsh:{line}:4\n'
        if change == 'primary':
            diagnostic = diagnostic.replace('generated.xsh', 'script.xsh')
        record = {'source': str(script), 'argv': ['--'], 'expected_status': 2, 'expected_stderr': [],
                  'environment': [{'name': 'FLAG', 'value': 'changed' if change == 'environment' else 'same'}],
                  'inherited_environment_changed': False, 'termination': 'exit',
                  'status': 1 if change == 'status' else 2,
                  'stderr_hex': '' if change == 'missing' else diagnostic.encode().hex()}
        rows = [record, {**record, 'argv': ['--', 'another']}]
        if change == 'order':
            rows.reverse()
        if change == 'length':
            rows.pop()
        if change == 'removed':
            script.unlink()
        if change == 'relative':
            record['source'] = script.name
        if change == 'outside':
            record['source'] = str(Path(__file__).resolve())
        if change == 'symlink':
            link = root / 'link.xsh'
            link.symlink_to(script)
            record['source'] = str(link)
        (root / 'zxsh-invocations.json').write_text(json.dumps(rows), encoding='utf-8')

    original = directory / 'before/tmp/test'
    replay = directory / 'after/tmp/test'
    write(original, 'matching')
    changes = ('matching', 'location', 'missing', 'source', 'status', 'order', 'length', 'environment',
               'removed', 'relative', 'outside', 'primary', 'symlink')
    failures = 0
    for change in changes:
        write(original, 'primary' if change == 'primary' else 'matching')
        write(replay, change)
        ok = same_nested_diagnostics(original, replay) == (change == 'matching')
        print(f'{"ok  " if ok else "FAIL"} control nested-replay-{change}')
        failures += not ok
    # Preserve the actual staged cwd identity when the replay uses the
    # private layout, without adding a new diagnostic normalization rule.
    before = directory / 'flat-context' / 'tmp' / 'test'
    private_base = directory / 'private-context' / 'tmp'
    private_scope = private_base / ('xsh-run-' + 'c' * 32)
    private_scope.mkdir(mode=0o700, parents=True)
    private_scope.chmod(0o700)
    after = private_scope / 'xsh-test-123-456-0-test'
    for root, workdir in ((before, directory / 'flat-context'), (after, directory / 'private-context')):
        write(root, 'matching')
        script = root / 'script.xsh'
        script.write_text(f'print "{root}" "{workdir}"', encoding='utf-8')
        path = root / 'zxsh-invocations.json'
        rows = json.loads(path.read_text(encoding='utf-8'))
        for row in rows:
            row['environment'].append({'name': 'ROOT', 'value': str(workdir)})
        path.write_text(json.dumps(rows), encoding='utf-8')
    ok = same_nested_diagnostics(before, after)
    print(f'{"ok  " if ok else "FAIL"} control nested-replay-private-context')
    failures += not ok
    return len(changes) + 1, failures


def capture_controls(directory: Path) -> tuple[int, int]:
    directory.mkdir(parents=True)
    cases = [('matching', 6, False, True, 2), ('private-matching', 6, False, True, 2), ('wrong-line', 12, True, True, 2),
             ('unobserved-code', 12, False, False, 2), ('runtime-wrong-line', 12, True, True, 1),
             ('message-only', 12, True, True, 2), ('module-env', 6, False, True, 2),
             ('missing-module-env', 12, True, True, 2)]
    failures = 0
    for name, line, expected, checks_code, status in cases:
        base = directory / name
        temp_base = base / 'work' / 'tmp'
        parent = temp_base
        if name == 'private-matching':
            parent = temp_base / ('xsh-run-' + 'd' * 32)
            parent.mkdir(mode=0o700, parents=True)
            parent.chmod(0o700)
        root = parent / 'xsh-test-123-456-0-test'
        root.mkdir(parents=True)
        source = root / 'script.xsh-1'
        source.write_text('invalid\n')
        stderr = f'err[check.type-mismatch]: mismatch\n  {source}:{line}:3\n'.encode()
        record = {'source': str(source), 'argv': ['required argument'], 'termination': 'exit', 'status': status,
                  'stderr_hex': stderr.hex(), 'expected_status': status if checks_code else None,
                  'expected_stderr': ['mismatch'] if name == 'message-only' else (['check.type-mismatch'] if checks_code else []),
                  'environment': [], 'inherited_environment_changed': False}
        if name == 'module-env':
            record['environment'] = [{'name': 'XSH_MODULE_PATH', 'value': str(root / 'modules')}]
        (root / 'modules').mkdir()
        (root / 'modules' / 'kinds.xsh').write_text('module fixture')
        (root / 'zxsh-invocations.json').write_text(json.dumps([record]), encoding='utf-8')
        (base / 'work' / 'fixture.txt').write_text('relative fixture\n')
        module_check = '[ -f "$XSH_MODULE_PATH/kinds.xsh" ] || { printf "err[check.type-mismatch]: missing module\\n  %s:30:3\\n" "$1" >&2; exit 2; }\n' if name in ('module-env', 'missing-module-env') else ''
        if name == 'private-matching':
            module_check += f'[ "$TMPDIR" = "{temp_base}" ] || exit 98\n'
        reference = fake(base, 'xsh', module_check + f'[ -f fixture.txt ] && [ "$2" = "required argument" ] || exit 99\nprintf "err[check.type-mismatch]: mismatch\n  %s:6:3\nerr[check.type-mismatch]: mismatch\n  %s:9:3\n" "$1" "$1" >&2\nexit {status}\n')
        differences, _ = captured_differences(reference, [(root, {'case_id': 'control::test', 'outcome': 'passed'})])
        detected = bool(differences)
        ok = detected == expected
        print(f'{"ok  " if ok else "FAIL"} control capture-{name}: {"spurious" if detected else "match"}')
        failures += not ok
    record['inherited_environment_changed'] = True
    (root / 'zxsh-invocations.json').write_text(json.dumps([record]), encoding='utf-8')
    try:
        captured_differences(reference, [(root, {'case_id': 'control::test', 'outcome': 'passed'})])
    except ValueError as error:
        ok = 'cannot replay modified inherited PATH' in str(error)
    else:
        ok = False
    print(f'{"ok  " if ok else "FAIL"} control capture-modified-path: {"incomplete" if ok else "accepted"}')
    failures += not ok
    reference = fake(base, 'signal', 'kill -TERM "$$"\n')
    signal_cases = [('expected', 'signal', 15, 143, True), ('unexpected', 'signal', 15, 1, False),
                    ('wrong-signal', 'signal', 9, 143, False), ('exit', 'exit', 143, 143, False)]
    for label, kind, code, wanted, allowed in signal_cases:
        invocation = dict(record, termination=kind, status=code, expected_status=wanted, stderr_hex='',
                          expected_stderr=[], inherited_environment_changed=False)
        (root / 'zxsh-invocations.json').write_text(json.dumps([invocation]), encoding='utf-8')
        try:
            differences, _ = captured_differences(reference, [(root, {'case_id': 'control::test', 'outcome': 'passed'})])
        except UnexpectedReferenceSignal as error:
            ok = not allowed and error.number == signal.SIGTERM
        else:
            ok = allowed and not differences
        print(f'{"ok  " if ok else "FAIL"} control capture-signal-{label}')
        failures += not ok
    malformed = [{'termination': 'other'}, {'status': True}, {'status': 0}, {'expected_status': 143.0}]
    for change in malformed:
        try:
            captured_signal({'termination': 'signal', 'status': 15, 'expected_status': 143, **change})
        except ValueError:
            ok = True
        else:
            ok = False
        print(f'{"ok  " if ok else "FAIL"} control malformed-capture-{change}')
        failures += not ok
    preparation_cases = [
        ('passed', 'passed', [{'preparation_refused': True}], 'unsupported'),
        ('failed', 'failed', [{'preparation_refused': True}], 'unsupported'),
        ('wrong-status', 'failed', [], 'differ'),
        ('timeout-after-refusal', 'timed_out', [{'preparation_refused': True}], 'differ'),
    ]
    for name, outcome, records, expected in preparation_cases:
        root = directory / f'preparation-{name}' / 'xsh-test-123-456-0-test'
        root.mkdir(parents=True)
        (root / 'zxsh-invocations.json').write_text(json.dumps(records), encoding='utf-8')
        event = {'case_id': 'control::test', 'outcome': outcome}
        if outcome == 'failed':
            event['detail'] = 'assertion failed: result.status == 0\nleft: 2\nright: 0'
        found = native_case_verdict('passed', event, captured_preparation_refusals([(root, event)]))
        ok = found == expected
        print(f'{"ok  " if ok else "FAIL"} control preparation-{name}: {found}')
        failures += not ok
    binary_detail_cases = [
        (b'tr a\xfe\xffz: err[zxsh.unsupported]: refused', 'unsupported'),
        (b'tr a\xfe\xffz: expected a different result', 'differ'),
    ]
    for detail, expected in binary_detail_cases:
        event = {'case_id': 'control::test', 'outcome': 'failed', 'detail': list(detail)}
        found = native_case_verdict('passed', event, set())
        ok = found == expected
        print(f'{"ok  " if ok else "FAIL"} control native-binary-detail-{expected}: {found}')
        failures += not ok
    text_detail_cases = [
        ('assertion failed: "err[check.type-mismatch]" in checked.stderr: '
         f'err[zxsh.unsupported]: `{REFUSED_NAME}`{UNSUPPORTED_SUFFIX}', 'unsupported'),
        ('assertion failed: "err[check.type-mismatch]" in checked.stderr: err[check.unknown-name]', 'differ'),
    ]
    for detail, expected in text_detail_cases:
        for field, value in [('detail', detail), ('reason', {'kind': 'test_failure', 'detail': detail})]:
            event = {'case_id': 'control::test', 'outcome': 'failed', field: value}
            found = native_case_verdict('passed', event, set())
            ok = found == expected
            print(f'{"ok  " if ok else "FAIL"} control native-text-{field}-{expected}: {found}')
            failures += not ok
    interrupted = directory / 'interrupted'
    (interrupted / 'work/tmp/xsh-test-123-456-0-test').mkdir(parents=True)
    path = 'control.xsh'
    expected = {f'{path}::test': 'passed'}
    for label, termination, problems in [('signal', Termination('signal', 9), ['killed by signal 9']),
                                         ('timeout', None, ['timed out after 120s']),
                                         ('early-exit', Termination('exit', 1), [])]:
        observation = Observation(termination, b'', b'', {}, problems, runner_pid=123)
        verdicts, _, _ = native_file_verdicts(reference, path, expected, interrupted, observation)
        ok = verdicts == {f'{path}::test': 'rejected'}
        print(f'{"ok  " if ok else "FAIL"} control native-interrupted-{label}: {verdicts}')
        failures += not ok
    (interrupted / 'events.jsonl').write_text(json.dumps({'event': 'case_finished', 'case_id': f'{path}::test',
                                                         'outcome': 'timed_out'}), encoding='utf-8')
    verdicts, _, _ = native_file_verdicts(reference, path, expected, interrupted,
                                          Observation(Termination('exit', 1), b'', b'', {}, [], runner_pid=123))
    ok = verdicts == {f'{path}::test': 'differ'}
    print(f'{"ok  " if ok else "FAIL"} control native-case-timeout: {verdicts}')
    failures += not ok
    roots = interrupted / 'work/tmp'
    (roots / 'xsh-test-124-999-0-nested').mkdir()
    finished = [{'case_id': 'control::test', 'outcome': 'passed'}]
    captures = completed_captures(roots, finished, 123)
    ok = captures == [(roots / 'xsh-test-123-456-0-test', finished[0])]
    print(f'{"ok  " if ok else "FAIL"} control native-nested-runner: {captures}')
    failures += not ok
    # The runner now retains an owned xsh-run scope when --keep-temp is set.
    # This is fixture identity mapping, not relaxed diagnostic comparison.
    layout_cases = (
        ('owned', 'match'), ('foreign-nested', 'match'), ('bad-scope-mode', 'reject'),
        ('scope-symlink', 'reject'), ('leaf-symlink', 'reject'), ('wrong-nonce', 'reject'),
        ('wrong-case', 'reject'), ('wrong-index', 'incomplete'), ('missing-root', 'incomplete'),
        ('duplicate-root', 'reject'), ('mixed-layout', 'reject'), ('not-executed', 'reject'),
        ('foreign-pid', 'incomplete'), ('invalid-scope-name', 'reject'), ('unknown-direct-child', 'reject'),
    )
    for label, want in layout_cases:
        private = directory / f'private-{label}'
        private.mkdir()
        scope = private / ('xsh-run-' + 'a' * 32)
        scope.mkdir(mode=0o700)
        scope.chmod(0o700)
        bound = scope / 'xsh-test-123-456-0-test'
        event = {'case_id': 'control::test', 'outcome': 'passed', 'run_id': '123-456'}
        if label == 'wrong-nonce':
            bound = scope / 'xsh-test-123-789-0-test'
        elif label == 'wrong-case':
            bound = scope / 'xsh-test-123-456-0-other'
        elif label == 'wrong-index':
            bound = scope / 'xsh-test-123-456-1-test'
        elif label == 'foreign-pid':
            bound = scope / 'xsh-test-124-456-0-test'
        elif label == 'not-executed':
            event['outcome'] = 'not_executed'
        if label != 'missing-root':
            bound.mkdir()
        if label == 'bad-scope-mode':
            scope.chmod(0o755)
        elif label == 'scope-symlink':
            moved = directory / f'{label}-target'
            scope.rename(moved)
            scope.symlink_to(moved, target_is_directory=True)
        elif label == 'leaf-symlink':
            moved = directory / f'{label}-target'
            bound.rename(moved)
            bound.symlink_to(moved, target_is_directory=True)
        elif label == 'duplicate-root':
            other = private / ('xsh-run-' + 'b' * 32)
            other.mkdir(mode=0o700)
            other.chmod(0o700)
            (other / bound.name).mkdir()
        elif label == 'mixed-layout':
            (private / bound.name).mkdir()
        elif label == 'foreign-nested':
            nested = scope / ('xsh-run-' + 'b' * 32)
            nested.mkdir(mode=0o700)
            nested.chmod(0o700)
            (nested / 'xsh-test-124-789-0-nested').mkdir()
        elif label == 'invalid-scope-name':
            scope.rename(private / ('xsh-run-' + 'A' * 32))
        elif label == 'unknown-direct-child':
            (scope / 'unowned').mkdir()
        try:
            observed = completed_captures(private, [event], 123)
            got = 'match' if observed == [(bound, event)] else 'incomplete' if observed is None else 'unexpected'
        except ValueError:
            got = 'reject'
        ok = got == want
        print(f'{"ok  " if ok else "FAIL"} control native-private-capture-{label}: {got}')
        failures += not ok
    return len(cases) + len(signal_cases) + len(malformed) + 6 + len(preparation_cases) + len(binary_detail_cases) + 2 * len(text_detail_cases) + len(layout_cases), failures


def native_watchdog_controls(directory: Path) -> tuple[int, int]:
    directory.mkdir()
    path = 'control.xsh'
    case_id = f'{path}::test'
    files = {path: b'fixture\n'}
    expected = {case_id: 'passed'}
    finished = json.dumps({'event': 'case_finished', 'case_id': case_id, 'outcome': 'passed'})
    summary = json.dumps({'event': 'run_finished', 'reason': None})
    failures = 0
    cases = [('slow-reference', '1', '1', 'passed', True),
             ('scaled-timeout', '1', '600', 'rejected', True),
             ('fast-reference', '0', '600', 'rejected', False),
             ('reference-timeout', '600', '600', 'rejected', False)]
    for label, reference_sleep, candidate_sleep, verdict, scaled in cases:
        base = directory / label
        base.mkdir()
        attempts = base / 'attempts'
        xsh = fake(base, 'xsh', 'exit 0\n')
        fresh = 'test -d "$TMPDIR" && test "$HOME" = "$PWD" && test ! -e leftover && touch leftover || exit 2\n'
        fake(base, 'xsht', 'test -f "$4" || exit 2\n' + fresh + f'sleep {reference_sleep}\n'
             f'printf "%s\\n" {shlex.quote(finished)} {shlex.quote(summary)} > "$3"\n')
        candidate = fake(base, 'zxsht', 'test -f "$6" || exit 2\n' + fresh
                         + f'echo run >> {shlex.quote(str(attempts))}\nsleep {candidate_sleep}\n'
                         f'printf "%s\\n" {shlex.quote(finished)} > "$5"\n')
        run_base = base / 'run'
        run = observe_native_file(xsh, path, files, run_base, {'xsht': candidate, 'xsh': xsh}, 0.6, 2.5)
        verdicts, _, _ = native_file_verdicts(xsh, path, expected, run_base, run.candidate)
        ok = (verdicts == {case_id: verdict} and run.reference is not None and attempts.exists()
              and len(attempts.read_text(encoding='utf-8').splitlines()) == (2 if scaled else 1))
        if run.scaled_timeout is not None:
            ok = ok and scaled and run.reference is not None and run.scaled_timeout == 3 * run.reference.wall_seconds
        else:
            ok = ok and not scaled
        if verdict == 'rejected':
            ok = ok and run.candidate.watchdog_only
        if label == 'reference-timeout':
            ok = ok and run.reference is not None and run.reference.watchdog_only
        print(f'{"ok  " if ok else "FAIL"} control native-{label}: {verdicts[case_id]}, '
              f'{"scaled" if run.scaled_timeout is not None else "initial"} limit')
        failures += not ok

    pidfile = directory / 'grandchild.pid'
    spawn = ('import fcntl, os, pathlib, time\n'
             'if os.fork() == 0:\n'
             '    os.setpgid(0, 0)\n'
             f'    with pathlib.Path({str(pidfile)!r}).open("w") as lock:\n'
             '        fcntl.flock(lock, fcntl.LOCK_EX)\n'
             '        print(os.getpid(), file=lock, flush=True)\n'
             '        time.sleep(600)\n'
             'time.sleep(600)\n')
    leaker = fake(directory, 'leaker', shlex.join([sys.executable, '-I', '-c', spawn]) + '\n')
    grandchild_gone = False
    pid = None
    try:
        observation = observe_tool(leaker, ['test', path], Case('control/watchdog', f'xsh:{path}', []),
                                   files, directory / 'leaker-run' / 'work', 1.0)
        if pidfile.exists():
            with pidfile.open() as lock:
                if published := lock.read().strip():
                    pid = int(published)
                    try:
                        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    except BlockingIOError:
                        pass
                    else:
                        grandchild_gone = True
        ok = observation.watchdog_only and grandchild_gone
        print(f'{"ok  " if ok else "FAIL"} control native-watchdog-grandchild: '
              f'{"gone" if grandchild_gone else "still live or unobserved"}')
        failures += not ok
    finally:
        if pid is not None and not grandchild_gone:
            kill_group(pid)
    sibling = ('import subprocess; subprocess.Popen(["sleep", "600"], process_group=0, '
               'stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)')
    problems: list[str] = []
    with subprocess.Popen([sys.executable, '-I', '-c', sibling], start_new_session=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE) as child:
        result = collect(child, 3.0, problems)
        try:
            gone = not session_groups(child.pid)
        except (OSError, ValueError) as error:
            problems.append(f'cannot verify sibling cleanup: {error}')
            gone = False
        if not gone:
            stop_session(child)
    ok = result.status == 0 and problems == ['left processes running after exit'] and gone
    print(f'{"ok  " if ok else "FAIL"} control leftover-group: {problems}, gone={gone}')
    failures += not ok
    writer = (f'import time, sys; time.sleep({SETTLE + 0.25}); '
              f'sys.stdout.buffer.write(b"x" * {OUTPUT_LIMIT + 1})')
    leader = f'import subprocess, sys; subprocess.Popen([sys.executable, "-I", "-c", {writer!r}], process_group=0)'
    problems = []
    with subprocess.Popen([sys.executable, '-I', '-c', leader], start_new_session=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE) as child:
        result = collect(child, 8.0, problems)
    ok = (result.status == 0 and not result.watchdog_only and len(result.stdout) == OUTPUT_LIMIT
          and f'stdout exceeded {OUTPUT_LIMIT} bytes while running' in problems and not session_groups(child.pid))
    print(f'{"ok  " if ok else "FAIL"} control late-sibling-overflow: {problems}')
    return len(cases) + 3, failures + (not ok)


def frontier_watchdog_controls(directory: Path) -> tuple[int, int]:
    directory.mkdir()
    path = 'control.xsh'

    class Tree:
        def native_files(self, _path: str) -> dict[str, bytes]:
            return {path: b'fixture\n'}

    report = f'{path}::test ... ok\ntest result: ok. 1 passed; 0 failed; 0 skipped\n'
    failures = 0
    cases = [('slow-reference', 'sleep 1\n', '1', True, 2),
             ('scaled-timeout', 'sleep 1\n', '600', False, 2),
             ('fast-reference', '', '600', False, 1),
             ('failing-reference', 'sleep 1\nexit 2\n', '600', False, 1),
             ('no-reference', None, '600', False, 1)]
    for label, reference_body, candidate_sleep, passes, runs in cases:
        base = directory / label
        base.mkdir()
        attempts = base / 'attempts'
        reference_tool = None if reference_body is None else fake(base, 'xsht', reference_body)
        candidate = fake(base, 'zxsht', 'test "$1" = check && exit 0\n'
                         f'echo run >> {shlex.quote(str(attempts))}\nsleep {candidate_sleep}\n'
                         f'printf %s {shlex.quote(report)}\n')
        checks, tests, passed = gaps(candidate, Tree(), path, base / 'work', reference_tool, 0.6, 2.5)
        ok = (checks == [] and passed == passes and len(attempts.read_text(encoding='utf-8').splitlines()) == runs
              and (tests == [] if passes else len(tests) == 1 and tests[0].startswith('CRASH timed out')))
        print(f'{"ok  " if ok else "FAIL"} control frontier-{label}: {tests if tests else "all tests passed"}')
        failures += not ok
    return len(cases), failures


def frontier_evidence_controls(directory: Path, target: str) -> tuple[int, int]:
    directory.mkdir()
    path = 'control.xsh'

    class Tree:
        def native_files(self, _path: str) -> dict[str, bytes]:
            return {path: b'fixture\n'}

    candidate = fake(directory, 'zxsht',
                     'if [ "$1" = check ]; then exit 0; fi\n'
                     '[ "$ZXSH_FRONTIER_FAILURES" = 1 ] && [ "$4" = --events-jsonl ] || exit 42\n'
                     'cat >"$5" <<EOF\n'
                     '{"schema":1,"event":"case_finished","case_id":"$2::other","outcome":"failed",'
                     '"reason":{"kind":"test_failure","failure_kind":"unsupported"}}\n'
                     '{"schema":1,"event":"case_finished","case_id":"$2::broken","outcome":"failed",'
                     '"reason":{"kind":"test_failure","failure_kind":"test.expect-status"}}\n'
                     '{"schema":1,"event":"case_finished","case_id":"$2::slow","outcome":"timed_out"}\n'
                     'EOF\n'
                     'echo "$2::broken ... FAILED"\n'
                     'echo "$2::unmatched ... FAILED"\n'
                     'echo "$2::slow ... TIMEOUT 2s"\n'
                     'echo "failures:"\n'
                     'echo "---- $2::broken ----"\n'
                     'echo "err[zxsh.unsupported]: nested detail"\n'
                     'echo "---- $2::unmatched ----"\n'
                     'echo "AssertionError.Failed: assertion failed: nested assertion"\n'
                     'echo "---- $2::slow ----"\n'
                     'echo "timeout detail"\n'
                     'echo "test result: FAILED. 0 passed; 3 failed; 0 skipped"\n'
                     'echo "err[zxsh.unsupported]: stderr detail" >&2\nexit 1\n')
    baseline = directory / 'frontier.tsv'
    baseline.write_text(f'{path}\t1\ttest: FAIL without a diagnostic\n', encoding='utf-8')
    with patch.dict(globals(), SCRATCH=directory), patch.object(TargetTree, 'at', return_value=Tree()):
        receipt = Receipt('frontier-control', target, candidate, None, candidate, 'control', 'supplied')
        result = frontier(candidate, target, directory, False, [path], baseline, receipt=receipt)
        data = json.loads((directory / 'receipts' / f'{receipt.run_id}.json').read_text(encoding='utf-8'))
    entry, unmatched, timeout_entry = data['cases']
    evidence = Path(entry['evidence'])
    ok = (result == 0 and data['counts'] == {'files': 1, 'gaps': 1, 'failed_tests': 3}
          and data['generic_failure_counts'] == {path: {'test.expect-status': 1, 'unclassified': 1, 'timeout': 1}}
          and entry['id'] == f'{path}::broken'
          and entry['verdict'] == unmatched['verdict'] == timeout_entry['verdict'] == 'differ'
          and entry['failure_kind'] == 'test.expect-status'
          and unmatched['id'] == f'{path}::unmatched' and unmatched['failure_kind'] == 'unclassified'
          and timeout_entry['id'] == f'{path}::slow' and timeout_entry['failure_kind'] == 'timeout'
          and b'nested detail' in (evidence / 'candidate.stdout').read_bytes()
          and b'stderr detail' in (evidence / 'candidate.stderr').read_bytes()
          and b'timeout detail' in (Path(timeout_entry['evidence']) / 'candidate.stdout').read_bytes())
    print(f'{"ok  " if ok else "FAIL"} control frontier-failure-evidence')
    failures = int(not ok)
    loaded = fake(directory, 'zxsht-loaded',
                  'if [ "$1" = check ]; then exit 0; fi\n'
                  'echo "$2::first ... FAILED"\n'
                  'echo "err[zxsh.unsupported]: in loaded module /tmp/run.a1/case-1/plugin.xsh: this value is not supported by zxsh yet"\n'
                  'echo "$2::second ... FAILED"\n'
                  'echo "err[zxsh.unsupported]: in loaded module /tmp/run.b2/case-2/plugin.xsh: this value is not supported by zxsh yet"\n'
                  'echo "test result: FAILED. 0 passed; 2 failed; 0 skipped"\nexit 1\n')
    found = gaps(loaded, Tree(), path, directory / 'loaded')
    ok = found == ([], ['test: in loaded module plugin.xsh: this value'], False)
    print(f'{"ok  " if ok else "FAIL"} control frontier-loaded-module-label: {found}')
    failures += not ok
    case_id, detail = next(iter(PROC_MODULES_CASES.items()))
    stem = case_id.partition('::')[0]
    for label, absent, message, other, protected, expected in (
        ('unmeasured', True, detail, False, {case_id}, []),
        ('unprotected', True, detail, False, set(), [GENERIC_TEST_GAP]),
        ('feature-present', False, detail, False, {case_id}, [GENERIC_TEST_GAP]),
        ('other-message', True, 'another reason', False, {case_id}, [GENERIC_TEST_GAP]),
        ('other-failure', True, detail, True, {case_id}, [GENERIC_TEST_GAP]),
    ):
        report = ''.join(f'{name} ... FAILED\n---- {name} ----\n{text}\n'
                         for name, text in [(case_id, message), *([(f'{stem}::other', detail)] if other else [])])
        stopped = fake(directory, f'zxsht-{label}', 'if [ "$1" = check ]; then exit 0; fi\n'
                       f'printf %s {shlex.quote(report + "test result: FAILED. 0 passed; 1 failed; 0 skipped" + chr(10))}\nexit 1\n')
        with patch.dict(globals(), SCRATCH=directory, proc_modules_unavailable=lambda absent=absent: absent):
            receipt = Receipt('frontier-control', target, stopped, None, stopped, 'control', 'supplied')
            _, found, _ = gaps(stopped, Tree(), stem, directory / 'stopped', receipt=receipt, protected=frozenset(protected))
        print(f'{"ok  " if found == expected else "FAIL"} control frontier-host-{label}: {found}')
        failures += found != expected
    failed = {'schema': 1, 'outcome': 'failed'}
    reason = {'kind': 'test_failure', 'failure_kind': 'unsupported'}
    controls = {
        'refused': (failed | {'reason': reason}, 'unsupported'),
        'legacy': (failed | {'reason': {'kind': 'test_failure', 'detail': 'err[zxsh.unsupported]: quoted'}}, 'unclassified'),
        'unknown': (failed | {'reason': reason | {'failure_kind': 'new_kind'}}, 'unclassified'),
        'malformed': (failed | {'reason': reason | {'failure_kind': []}}, 'unclassified'),
        'wrong-reason': (failed | {'reason': reason | {'kind': 'test_skip'}}, 'unclassified'),
        'wrong-outcome': (failed | {'reason': reason, 'outcome': 'passed'}, 'unclassified'),
        'wrong-schema': (failed | {'reason': reason, 'schema': 2}, 'unclassified'),
        'timeout-tag': (failed | {'reason': reason | {'failure_kind': 'timeout'}}, 'unclassified'),
        'missing': (None, 'unclassified'),
    }
    for name, (event, expected) in controls.items():
        actual = frontier_failure(event)
        print(f'{"ok  " if actual == expected else "FAIL"} control frontier-failure-{name}: {actual}')
        failures += actual != expected
    return 7 + len(controls), failures


def fixture_controls(target: str, directory: Path, reference: Path) -> tuple[int, int]:
    tree = TargetTree.at(target)
    cases = [
        ('showcase/tests/test-jq.xsh', 'showcase/jq.xsh'),
        ('core/tests/test-cmp.xsh', 'core/tests/data/cmp/fixtures.links.tsv'),
        ('tests/xsh/parser-diagnostics.xsh', 'tests/fixtures/sema/named-argument-pun-missing.xsh'),
        ('tests/xsh/tooling-fmt.xsh', 'tests/fixtures/runtime/cli-args.xsh'),
        ('tests/xsh/tooling-trace.xsh', 'tests/fixtures/runtime/run-trace-argv.xsh'),
        ('tests/xsh/tooling-trace.xsh', 'tests/fixtures/runtime/observed-module.xsh'),
        ('tests/xsh/tooling-trace.xsh', 'tests/fixtures/runtime/par-map-rendezvous.xsh'),
        ('tests/xsh/tooling-trace.xsh', 'tests/fixtures/runtime/trace-many-calls.xsh'),
        ('tests/xsh/tooling-commands.xsh', 'tests/fixtures/runtime/cli-trace.xsh'),
        (TEST_HOST_TRACE, 'formal/corpus/host/cases/argv/argv-union.xsh'),
        (TEST_HOST_TRACE, 'formal/corpus/host/exit-status.jsonl'),
        (TEST_CHECK_INVENTORY, 'xsh-lean.md'),
        (TEST_CHECK_INVENTORY, 'formal/coverage.json'),
        (TEST_CHECK_INVENTORY, 'formal/tests/scripts/fixtures/arena.rs'),
        (TEST_CHECK_INVENTORY, 'dev/verify/aeneas/lean/lakefile.toml'),
        (TEST_CHECK_INVENTORY, 'src/runtime/eval/indexed/full.rs'),
        (TEST_CHECK_INVENTORY, 'crates/xsh-registry/src/stream_parameters.rs'),
        (TEST_GATES, 'core/tests/test-lslocks.xsh'),
        (TEST_GATES, 'core/tests/test-awk.xsh'),
        (TEST_GATES, 'core/tests/test-chown.xsh'),
        (TEST_GATES, 'crates/xsh-allocator/Cargo.toml'),
        (TEST_GATES, 'crates/xsht/src/lib.rs'),
        (TEST_GATES, 'crates/xsh-allocator/tests/allocator.rs'),
        (TEST_TOOLING_TEST, 'tests/xsh/basic.xsh'),
        (TEST_TOOLING_TEST, 'tests/xsh/stdlib/dns.xsh'),
        ('dev/tests/test-consolidation-fixtures.xsh', 'dev/performance/consolidation-fixtures.xsh'),
        ('dev/tests/test-performance-core-bench.xsh', 'dev/performance/core_reference.py'),
        ('dev/tests/test-performance-focused.xsh', 'bench/consolidation/xsh/json.xsh'),
        ('dev/tests/test-performance-par-map.xsh', 'dev/performance/par_map/artifact-hashes.xsh'),
        ('dev/tests/test-performance-workloads.xsh', 'bench/stdlib-port/cold_trivial.xsh'),
        ('dev/tests/test-tokei-scenario.xsh', 'dev/performance/tokei_driver.xsh'),
        ('dev/tests/test-locale-metadata.xsh', 'src/modules/locale/data.json'),
        ('dev/tests/test-performance-abstraction.xsh', 'dev/performance/abstraction/local-return-b.xsh'),
        ('dev/tests/test-performance-abstraction.xsh', 'dev/performance/abstraction/record-b.xsh'),
        ('dev/tests/test-performance-abstraction.xsh', 'dev/performance/abstraction/import-b.xsh'),
    ]
    failures = 0
    for source, fixture in cases:
        staged = tree.native_files(source)
        ok = fixture in staged and staged[fixture] == tree.read(fixture)
        print(f'{"ok  " if ok else "FAIL"} control stage-{Path(fixture).name}')
        failures += not ok
    workdir = directory / 'repository-contract-fixtures'
    stage(workdir, tree.native_files(REPOSITORY_CONTRACTS))
    commands = (
        ('applets', 'ignored_options'), ('applets', 'kernel_reads'), ('exclusions', 'check'),
        ('inventory', 'check'), ('origins', 'check'),
    )
    for module, function in commands:
        probe = workdir / 'dev' / 'probe.xsh'
        probe.write_text(f'use checks.{module}\nprint ({module}.{function}(p".")?)\n', encoding='utf-8')
        result = subprocess.run([str(reference), str(probe)], cwd=workdir, capture_output=True,
                                env={'PATH': SYSTEM_PATH, 'XSH_PREPARED_CACHE': 'off'}, timeout=DEFAULT_TIMEOUT)
        ok = result.returncode == 0
        print(f'{"ok  " if ok else "FAIL"} control stage-{module}-{function}')
        if not ok:
            print(result.stderr.decode('utf-8', 'replace'))
        failures += not ok
    bench_dir = directory / 'bench-fixtures'
    stage(bench_dir, tree.native_files(TEST_BENCH))
    result = subprocess.run([str(reference), 'dev/main.xsh', 'bench', '--tier', 'change',
                             '--area', 'startup', '--dry-run'], cwd=bench_dir, capture_output=True,
                            env={'PATH': SYSTEM_PATH}, timeout=DEFAULT_TIMEOUT)
    ok = result.returncode == 0 and b'excluded stdlib-cold: different area' in result.stdout
    print(f'{"ok  " if ok else "FAIL"} control stage-bench.xsh')
    if not ok:
        print(result.stderr.decode('utf-8', 'replace'))
    failures += not ok
    dev_fixtures = (
        ('dev/tests/test-aeneas-mutate.xsh', 'test_replaces_every_occurrence_of_a_literal_and_keeps_the_rest'),
        ('dev/tests/test-device-numbers.xsh', 'test_prints_the_major_and_minor_of_a_device_node'),
        ('dev/tests/test-jq-score.xsh', 'test_the_showcase_jq_scores_against_a_small_corpus'),
        ('dev/tests/test-performance-corpus-spans.xsh', 'test_apply_spans_erases_the_selected_sites_in_every_file_and_prints_nothing'),
        ('dev/tests/test-performance-corpus-tools.xsh', 'test_command_lines_refuse_as_argparse_does'),
        ('dev/tests/test-performance-corpus-erase-sites.xsh', 'test_an_erasure_that_breaks_the_check_is_reported_with_its_first_error'),
        (TEST_ROUTE, 'a_muse_plan_records_its_route_and_rebuilds_from_it'),
        (TEST_ROUTE, 'a_recorded_muse_run_reads_as_an_attested_reply'),
        (TEST_FROZEN_WITNESSES, 'test_nominal_and_membership_probe_pairs_only_erase_the_target_annotation'),
        (TEST_FROZEN_WITNESSES, 'test_frozen_tables_keep_the_accepted_denominators_and_effect_partition'),
        (TEST_BENCH, 'test_anchors_round_trip_byte_for_byte'),
        (TEST_BENCH, 'test_dry_run_prints_native_harness_and_qualified_commands'),
        ('dev/tests/test-performance-matrix.xsh', 'test_matrix_references_and_family_coverage'),
        ('dev/tests/test-performance-matrix.xsh', 'test_laputa_provenance_matches_a_faithful_checkout'),
        ('dev/tests/test-performance-matrix.xsh', 'test_warm_rebuild_oracle_rejects_build'),
        ('dev/tests/test-performance-matrix.xsh', 'test_parallel_archive_oracle_rejects_dropped_archive'),
        ('dev/tests/test-performance-matrix.xsh', 'test_service_oracle_rejects_stale_pid'),
        ('dev/tests/test-performance-worker-dag.xsh', 'test_closure_shape_and_inputs_are_fixed'),
        ('dev/tests/test-performance-pinned-launch.xsh', 'test_execs_only_a_runtime_with_the_pinned_length_and_digest'),
        ('dev/tests/test-performance-profile-bench.xsh', 'test_profile_case_reports_pairs_and_ratios'),
        ('dev/tests/test-performance-fingerprint.xsh', 'test_harness_runs_end_to_end_through_a_perf_seam'),
        ('dev/tests/test-util-linux-check.xsh', 'test_positive_boundaries_are_real_declared_selectors'),
        (TEST_CHECK_WORKFLOWS, 'test_the_repository_workflows_are_valid'),
        (TEST_CORE_CASES, 'test_the_command_line_prepares_one_case_and_refuses_bad_arguments'),
        ('dev/tests/test-cargo-steps.xsh', 'test_build_steps_run_cargo_under_the_preload_and_test_runs_do_not'),
        (TEST_LIFECYCLE, 'test_a_gate_build_resolves_the_image_from_the_build_not_the_tag'),
        (TEST_LIFECYCLE, 'test_docker_dist_creates_host_scratch_before_pulling_the_image'),
    )
    for i, (path, test) in enumerate(dev_fixtures):
        xsht = reference.with_name('xsht')
        result = observe_tool(xsht, ['test', '--exact-id', f'{path}::{test}'],
                              Case(path, f'xsh:{path}', []), tree.native_files(path),
                              directory / f'dev-fixture-{i}', DEFAULT_TIMEOUT,
                              tools={'xsh': reference, 'xsht': xsht})
        ok = result.exited(0) and not result.problems and b'1 passed; 0 failed; 0 skipped' in result.stdout
        print(f'{"ok  " if ok else "FAIL"} control stage-{test}')
        if not ok:
            print((result.stdout + result.stderr).decode('utf-8', 'replace'))
        failures += not ok
    return len(cases) + len(commands) + 1 + len(dev_fixtures), failures


def witness_controls(directory: Path) -> tuple[int, int]:
    """A witness id must fail when either run lacks it, skips it, refuses it
    or runs a test it did not name, and when its fixture is not set."""
    directory.mkdir()
    path = 'control.xsh'
    case_id = f'{path}::a'
    finished = lambda name, outcome: json.dumps({'event': 'case_finished', 'case_id': f'{path}::{name}', 'outcome': outcome})
    rejected = json.dumps({'event': 'file_rejected', 'file': path, 'reason': 'unsupported'})
    def events(*lines: str) -> str:
        return ''.join(f'{shlex.quote(line)} ' for line in lines)
    passed = events(finished('a', 'passed'))
    selected = '[ "$6" = --exact-id ] && [ "$7" = control.xsh::a ] && [ $# = 7 ] || exit 3\n'
    fixture = '[ "$ZXSH_PARITY_FIXTURE" = ready ] || exit 3\n'
    # label: (candidate body, reference events, fixture names, environment, expected verdicts)
    cases = {
        'match': (selected + f'printf "%s\\n" {passed}> "$5"\n', passed, (), {}, {case_id: 'match'}),
        'skipped': (f'printf "%s\\n" {events(finished("a", "skipped"))}> "$5"; exit 2\n', passed, (), {}, {case_id: 'skipped'}),
        'reference-skipped': (f'printf "%s\\n" {passed}> "$5"\n', events(finished('a', 'skipped')), (), {},
                              {case_id: 'reference-skipped'}),
        'reference-missing': (f'printf "%s\\n" {passed}> "$5"\n', None, (), {}, {case_id: 'reference-missing'}),
        'refused': (f'printf "%s\\n" {events(rejected)}> "$5"; exit 2\n', passed, (), {}, {case_id: 'unsupported'}),
        'passed-then-refused': (f'printf "%s\\n" {passed}{events(rejected)}> "$5"; exit 2\n',
                                passed, (), {}, {case_id: 'unsupported'}),
        'passed-then-error': (f'printf "%s\\n" {passed}> "$5"; exit 2\n', passed, (), {}, {case_id: 'rejected'}),
        'missing': (f'echo "xsht: missing exact test ID: {case_id}" >&2; exit 2\n', passed, (), {}, {case_id: 'missing'}),
        'unselected-ran': (f'printf "%s\\n" {events(finished("a", "passed"), finished("b", "passed"))}> "$5"\n', passed, (), {},
                           {case_id: 'match', f'{path}::b': 'extra'}),
        'fixture-absent': (f'printf "%s\\n" {passed}> "$5"\n', passed, ('ZXSH_PARITY_FIXTURE',), {},
                           {case_id: 'fixture-absent'}),
        'fixture-passed': (fixture + f'printf "%s\\n" {passed}> "$5"\n', passed, ('ZXSH_PARITY_FIXTURE',),
                           {'ZXSH_PARITY_FIXTURE': 'ready'}, {case_id: 'match'}),
    }
    failures = 0
    for label, (candidate, reference_events, names, environ, expected) in cases.items():
        base = directory / label
        base.mkdir()
        fake(base, 'xsh', 'exit 0\n')
        write = 'exit 0\n' if reference_events is None else f'printf "%s\\n" {reference_events}> "$3"\n'
        reference = fake(base, 'xsht', (fixture if names else '') + write)
        tool = fake(base, 'zxsht', candidate)
        verdicts = witness_file_verdicts(reference, {'xsht': tool, 'xsh': base / 'xsh'}, path, [Witness(case_id, names)],
                                         {path: b'fixture\n'}, base / 'run', environ)
        ok = verdicts == expected
        print(f'{"ok  " if ok else "FAIL"} control witness-{label}: {verdicts}')
        failures += not ok
    return len(cases), failures


def witness_zxsht_control(reference: Path, tool: Path, base: Path) -> bool:
    """zxsht runs a named test of a file whose other body it refuses, and
    both runners score the ids alike."""
    xsht = reference.with_name('xsht')
    path = 'tests/exact-ids.xsh'
    files = {path: (APP / 'parity' / 'cases' / 'bpoz238' / 'exact-ids.xsh').read_bytes()}
    if not xsht.is_file():
        print(f'FAIL control witness-zxsht: no reference test tool at {xsht}')
        return False
    base.mkdir(parents=True)
    tools = native_tools(tool, base / 'tools')
    witnesses = [Witness(f'{path}::selected'), Witness(f'{path}::skipped')]
    verdicts = witness_file_verdicts(xsht, tools, path, witnesses, files, base / 'run', {})
    refused = witness_file_verdicts(xsht, tools, path, [Witness(f'{path}::refused')], files, base / 'refused', {})
    ok = (verdicts == {f'{path}::selected': 'match', f'{path}::skipped': 'skipped'}
          and refused == {f'{path}::refused': 'unsupported'})
    print(f'{"ok  " if ok else "FAIL"} control witness-zxsht: {verdicts} {refused}')
    return ok


def native_case_controls(reference: Path, tool: Path, base: Path, source: str, controls: dict[str, str]) -> tuple[int, int]:
    """Runs an authored native test file with zxsht and checks each test's verdict."""
    name = Path(source).stem
    path = f'tests/{name}.xsh'
    case = Case(f'control/{name}', f'local:{source}', [])
    files = {path: (APP / 'parity' / source).read_bytes()}
    failures = 0
    refused = REFUSED_CALL.replace('"', '\\"').encode()
    if refused not in files[path]:
        print(f'FAIL control {name}-refused-call: {source} does not stage {REFUSED_CALL}')
        failures += 1
    events = base / 'events.jsonl'
    observation = observe_tool(tool, ['test', '--keep-temp', '--events-jsonl', str(events), path],
                               case, files, base / 'work', DEFAULT_TIMEOUT, tools={'xsht': tool, 'xsh': tool.with_name('zxsh')})
    expected = {f'{path}::{test}': 'passed' for test in controls}
    verdicts, _, _ = native_file_verdicts(reference, path, expected, base, observation)
    for test, want in controls.items():
        got = verdicts[f'{path}::{test}']
        ok = got == want
        print(f'{"ok  " if ok else "FAIL"} control {name}-{test}: {got}')
        failures += not ok
    return len(controls), failures


def check_preparation_controls(reference: Path, tool: Path, base: Path) -> tuple[int, int]:
    """The refusal controls here, in preparation_descriptor_controls, preparation_output_control and the
    native text-detail control need a call that Rust XSH accepts with the effects their sources declare and
    that zxsh refuses. REFUSED_CALL is that call, and both authored case files spell it as an escaped byte
    string. Rust checks it clean in a [net, error] proc, an [io, error] proc and an unannotated proc, so it
    needs no effect; every linux.* call, which Z6 owns, requires the process effect and fails the [net, error]
    proc. When zxsh supports an empty map in an inferred record, change it here, in the two case files and
    in the exact-id witness to another effect-free call that Rust can also execute successfully, and the
    named form likewise."""
    return native_case_controls(reference, tool, base, 'cases/bpoz202/check-preparation.xsh', {
        'refused_net': 'unsupported',
        'refused_io': 'unsupported',
        'refused_inferred': 'unsupported',
        'splice': 'passed',
        'checked_only': 'passed',
        'ordinary_error': 'passed',
        'mixed_diagnostics': 'passed',
        'mixed_diagnostics_refused': 'unsupported',
        'mixed_files': 'unsupported',
        'mixed_files_refusal_last': 'unsupported',
        'unreadable_and_refused_files': 'unsupported',
        'unreadable_file': 'passed',
        'command_plan_refusal_via_path': 'unsupported',
        'command_plan_exit_two_via_path': 'passed',
    })


def preparation_descriptor_controls(reference: Path, tool: Path, base: Path) -> tuple[int, int]:
    """See docs/roadmap.md, "Progress ratchet", for the descriptor's reach."""
    return native_case_controls(reference, tool, base, 'cases/bpoz232/preparation-descriptor.xsh', {
        'via_shell': 'unsupported',
        'check_via_shell': 'unsupported',
        'via_grandchild': 'unsupported',
        'check_via_grandchild': 'unsupported',
        'via_great_grandchild': 'unsupported',
        'swallowed_via_grandchild': 'unsupported',
        'ordinary_via_grandchild': 'passed',
        'ordinary_via_great_grandchild': 'passed',
        'check_error_via_grandchild': 'passed',
    })


def preparation_output_control(reference: Path, tool: Path, base: Path) -> bool:
    path = 'tests/preparation-output.xsh'
    case = Case('control/preparation-output', f'xsh:{path}', [])
    files: dict[str, Staged] = {
        path: b'test refused {\n'
              b'  let status = run.status xsh refused.xsh\n'
              b'  assert status.exited_with(0)\n'
              b'}\n'
              b'test invalid {\n'
              b'  let status = run.status xsh invalid.xsh\n'
              b'  assert status.exited_with(2)\n'
              b'}\n',
        'refused.xsh': f'proc refused() [net, error] {{\n  let _ = {REFUSED_CALL}\n  let _ = {REFUSED_NAMED_CALL}\n}}\n'.encode(),
        'invalid.xsh': b'let n: Int = "bad"\n',
    }
    events = base / 'events.jsonl'
    observation = observe_tool(tool, ['test', '--keep-temp', '--stop-on-unsupported', '--events-jsonl', str(events), path],
                               case, files, base / 'work', DEFAULT_TIMEOUT, tools={'xsh': tool.with_name('zxsh')})
    expected = {f'{path}::refused': 'passed', f'{path}::invalid': 'passed'}
    verdicts, _, _ = native_file_verdicts(reference, path, expected, base, observation)
    ok = (verdicts == {f'{path}::refused': 'unsupported', f'{path}::invalid': 'passed'}
          and b'err[zxsh.unsupported]' not in observation.stderr
          and f'err[zxsh.unsupported]: `{REFUSED_NAME}`{UNSUPPORTED_SUFFIX}\n'.encode() in observation.stdout
          and f'err[zxsh.unsupported]: `{REFUSED_NAMED_CALL.partition("(")[0]}` with named arguments{UNSUPPORTED_SUFFIX}\n'.encode()
          in observation.stdout
          and b'err[check.type-mismatch]' in observation.stderr)
    print(f'{"ok  " if ok else "FAIL"} control preparation-output: {verdicts}')
    return ok


def self_test(reference: Path, target: str, run_dir: Path, receipt: Receipt, native_tool: Path | None) -> int:
    """Each control must produce its expected verdict; any other outcome
    means the runner can no longer tell a wrong candidate from a right one."""
    controls = run_dir / 'controls'
    controls.mkdir(parents=True)
    probe = Case('control/hello', 'local:cases/control-hello.xsh', [])
    missing = Case('control/missing', 'xsh:docs/snippets/does-not-exist.xsh', [])
    with_env = Case('control/env', 'local:cases/control-hello.xsh', [], {'ZXSH_PARITY_CONTROL': 'set'})
    rejected = Case('control/rejected', 'local:cases/check-errors.xsh', [])
    rewrite = lambda name, expression: fake(controls, name,
                                            f'out=$("{reference}" "$@" 2>&1 >/dev/null)\n'
                                            f'printf "%s\\n" "$out" | sed -E \'{expression}\' >&2\nexit 2\n')
    modules = Case('control/modules', 'xsh:bench/codemode/contexts/checks/candidate/modules.xsh', [])
    no_module = Case('control/missing-module', 'local:controls/missing-module.xsh', [])
    expected_missing = Case('control/expected-missing-module', 'local:controls/missing-module.xsh', [], mode='missing-module')
    directory_module = Case('control/directory-module', 'local:cases/bpoz209/blocked-import/entry.xsh', [])
    refusal = 'echo "err[zxsh.unsupported]: refused" >&2; exit 2\n'
    trace_tool = reference.with_name('xsht')
    traced = Case('control/trace', 'local:cases/bpoz219/trace-check-error.xsh', [], mode='xsht-trace')
    tested = Case('control/test-report', 'local:cases/bpoz247/mock-scope.xsh', ['tests/mock-scope.xsh'], mode='xsht-test')
    retested = lambda name, filter: fake(controls, name,
                                         f'out=$("{trace_tool}" "$@")\nstatus=$?\nprintf "%s\\n" "$out" | {filter}\nexit $status\n')
    linted = Case('control/lint', 'local:cases/bpoz255/dead-region-after-loop-exits.xsh', ['--only', 'lint.dead-code'],
                  mode='xsht-lint')
    relinted = lambda name, expression: fake(controls, name,
                                             f'out=$("{trace_tool}" "$@" 2>&1 >/dev/null)\nstatus=$?\n'
                                             f'printf "%s\\n" "$out" | sed -E \'{expression}\' >&2\nexit $status\n')
    checked = Case('control/check', 'local:cases/bpoz302/check-summary.xsh', ['--summary'], mode='xsht-check')
    retraced = fake(controls, 'retraced', f'"{trace_tool}" "$@" 2>&1 >/dev/null | sed -E \'s/(timed events[^0-9]*)0/\\11/\' >&2\nexit 2\n')
    exited_143 = fake(controls, 'exit143', 'exit 143\n')
    crash = fake(controls, 'crash', 'kill -SEGV $$\n')
    hang = fake(controls, 'hang', 'exec sleep 600\n')
    def file_mode(mode: str) -> Path:
        return fake(controls, f'mode-{mode}', f'touch observed && chmod {mode} observed\n')

    def large_file(last_byte: str) -> Path:
        return fake(controls, f'large-{last_byte}',
                    f'dd if=/dev/zero of=observed bs=1 count=0 seek={SNAPSHOT_FILE_BYTES} 2>/dev/null && '
                    f'printf {last_byte} >> observed\n')

    def clock(name: str, second: int, rest: str) -> Path:
        return fake(controls, name, f'echo "Sun Dec  6 19:05:{second} UTC 2026"\necho {rest}\n')

    def racing(name: str, text: str) -> Path:
        return fake(controls, name, f'printf "{text}" >&2\n')

    wall_clock = ('wall-clock-line', 'wall-clock-other-output')
    concurrent_stderr = ('concurrent-stderr', 'concurrent-stderr-other-bytes')
    # label: (reference, candidate, case, sweep rules, expected verdict, text the differences must contain)
    table = {
        'concurrent-stderr-compared': (racing('race-ab', 'all\\ntest\\n'), racing('race-ba', 'teall\\nst\\n'), probe, False,
                                       'differ', 'stderr differs'),
        'concurrent-stderr': (racing('race-ab', 'all\\ntest\\n'), racing('race-ba', 'teall\\nst\\n'), probe, False, 'match', None),
        'concurrent-stderr-other-bytes': (racing('race-ab', 'all\\ntest\\n'), racing('race-bc', 'all\\ntext\\n'), probe, False,
                                          'differ', 'stderr differs'),
        'wall-clock-compared': (clock('clock-22', 22, 'same'), clock('clock-23', 23, 'same'), probe, False, 'differ',
                                'stdout differs'),
        'wall-clock-line': (clock('clock-22', 22, 'same'), clock('clock-23', 23, 'same'), probe, False, 'match', None),
        'wall-clock-other-output': (clock('clock-22', 22, 'same'), clock('clock-24', 24, 'other'), probe, False, 'differ',
                                    'stdout differs'),
        'identical': (reference, reference, probe, False, 'match', None),
        'file-mode': (file_mode('0600'), file_mode('0755'), probe, False, 'differ', 'effects differ'),
        'file-beyond-bound': (large_file('a'), large_file('b'), probe, False, 'invalid', 'observation limit'),
        'wrong-result': (reference, fake(controls, 'wrong', 'echo wrong\n'), probe, False, 'differ', 'stdout differs'),
        'wrong-status': (reference, fake(controls, 'status', f'"{reference}" "$@"; exit 9\n'), probe, False, 'differ', 'termination'),
        'hang': (reference, hang, probe, False, 'differ', 'timed out'),
        'nested-reference': (reference, fake(controls, 'nested', 'exec xsh "$@"\n'), probe, False, 'differ',
                             'invoked an interpreter through PATH'),
        'leftover-process': (reference, fake(controls, 'leftover', f'sleep 600 &\nexec "{reference}" "$@"\n'), probe, False,
                             'differ', 'left processes running'),
        'stray-effect': (reference, fake(controls, 'effect', f'touch stray\nexec "{reference}" "$@"\n'), probe, False,
                         'differ', 'effects differ'),
        'missing-case': (reference, reference, missing, False, 'invalid', 'missing'),
        'module-closure': (reference, reference, modules, False, 'match', None),
        'missing-module': (reference, reference, no_module, False, 'invalid', 'reference setup failure'),
        'expected-missing-module': (reference, reference, expected_missing, False, 'match', None),
        'missing-module-search-paths': (reference, rewrite('missing-search', '/module search tried/d'),
                                        expected_missing, False, 'differ', 'module search differs'),
        'directory-module': (reference, reference, directory_module, False, 'match', None),
        'clean-refusal': (reference, fake(controls, 'refuse', refusal), probe, True, 'unsupported', None),
        'output-before-refusal': (reference, fake(controls, 'refuse-late', 'echo partial\n' + refusal), probe, True,
                                  'differ', 'stdout differs'),
        'effect-before-refusal': (reference, fake(controls, 'refuse-effect', 'touch stray\n' + refusal), probe, True,
                                  'differ', 'effects differ'),
        'signal-not-exit-143': (exited_143, fake(controls, 'sigterm', 'kill -TERM $$\n'), probe, False, 'differ',
                                'termination exit 143 != signal 15'),
        'tmpdir-residue': (reference, fake(controls, 'tmp', f'touch "$TMPDIR/stray"\nexec "{reference}" "$@"\n'), probe, False,
                           'differ', "'tmp/stray'"),
        'fifo-left': (reference, fake(controls, 'fifo', f'mkfifo pipe\nexec "{reference}" "$@"\n'), probe, False, 'differ',
                      "'pipe': 'fifo'"),
        'output-flood': (reference, fake(controls, 'flood', 'exec yes\n'), probe, False, 'differ', 'exceeded'),
        'reference-crash': (crash, crash, probe, False, 'invalid', 'reference crashed'),
        'reference-timeout': (hang, hang, probe, False, 'invalid', 'reference timed out'),
        'diagnostic-wording': (reference, rewrite('reworded', 's/^(err\\[[^]]*\\]: ).*/\\1reworded/'), rejected, False,
                               'match' if DIAGNOSTICS == 'structure' else 'differ', None if DIAGNOSTICS == 'structure' else 'stderr differs'),
        'diagnostic-code': (reference, rewrite('recoded', 's/^err\\[[^]]*\\]/err[zxsh.other]/'), rejected, False, 'differ',
                            'stderr differs'),
        'env-override': (reference, fake(controls, 'env', 'echo "$ZXSH_PARITY_CONTROL"\n'), with_env, False, 'differ',
                         '--- candidate\nset\n'),
        'trace-identical': (trace_tool, trace_tool, traced, False, 'match', None),
        'trace-summary': (trace_tool, retraced, traced, False, 'differ', 'stderr differs'),
        'test-report-identical': (trace_tool, trace_tool, tested, False, 'match', None),
        'test-report-run-details': (trace_tool, retested('test-run-details',
                                    "sed -E -e '/^running [0-9]+ tests?$/d' -e 's/ [0-9]+ms$//' | "
                                    "awk '/ [.][.][.] /{r[n++]=$0; next} {while (n) print r[--n]; print}'"),
                                    tested, False, 'match', None),
        'test-report-verdict': (trace_tool, retested('test-verdict', "awk '!d && / [.][.][.] ok/ {sub(/ [.][.][.] ok/, \" ... FAILED\"); d = 1} {print}'"),
                                tested, False, 'differ', 'stdout differs'),
        'test-report-dropped-result': (trace_tool, retested('test-dropped', "sed -E '2d'"), tested, False, 'differ',
                                       'stdout differs'),
        'lint-identical': (trace_tool, trace_tool, linted, False, 'match', None),
        'lint-without-summary': (trace_tool, relinted('lint-unsummarized', '/^xsht lint: /d'), linted, False, 'match', None),
        'lint-dropped-finding': (trace_tool, relinted('lint-dropped', '/^warn\\[lint.dead-code\\]/,$d'), linted, False, 'differ',
                                 'stderr differs'),
        'check-identical': (trace_tool, trace_tool, checked, False, 'match', None),
        'check-refusal': (trace_tool, fake(controls, 'refuse-check', refusal), checked, True, 'unsupported', None),
        'check-false-error': (trace_tool, fake(controls, 'false-check-error', 'echo "err[check.type-mismatch]: type mismatch" >&2; exit 2\n'),
                              checked, True, 'differ', 'stderr differs'),
        'check-times': (trace_tool, relinted('check-retimed', 's/[0-9]+[.][0-9]+s/9.99s/g'), checked, False, 'match', None),
        'check-dropped-stage': (trace_tool, relinted('check-unstaged', 's/, check [0-9.]+s//'), checked, False,
                                'match' if DIAGNOSTICS == 'structure' else 'differ',
                                None if DIAGNOSTICS == 'structure' else 'stderr differs'),
        'check-without-summary': (trace_tool, relinted('check-unsummarized', '/^xsht check: /d'), checked, False,
                                  'match' if DIAGNOSTICS == 'structure' else 'differ',
                                  None if DIAGNOSTICS == 'structure' else 'stderr differs'),
        'test-report-header-count': (trace_tool, retested('test-header', "sed -E 's/^running [0-9]+ /running 9 /'"), tested,
                                     False, 'differ', 'stdout differs'),
    }
    failures = 0
    timeout = 3.0
    for label, (ref, candidate, case, sweep_rules, expected, text) in table.items():
        started = time.monotonic()
        outcome = run_case(ref, candidate, case, target, run_dir / label, timeout, sweep_rules,
                           wall_clock=label in wall_clock, concurrent_stderr=label in concurrent_stderr)
        elapsed = time.monotonic() - started
        joined = '\n'.join(outcome.differences)
        ok = outcome.verdict == expected and (text is None or text in joined)
        if label == 'directory-module':
            observed = outcome.reference
            ok = ok and observed is not None and observed.exited(2) and b'err[parse.module-read]' in observed.stderr
        # Every case is bounded: two watchdogs, two settle periods and the
        # final drain, with slack for a loaded host.
        if elapsed > 2 * (timeout + 2 * SETTLE) + 2:
            ok = False
            joined = f'took {elapsed:.1f}s, beyond the per-case bound\n' + joined
        receipt.record(f'control/{label}', outcome)
        first = joined.splitlines()[0] if joined else 'no differences'
        print(f'{"ok  " if ok else "FAIL"} control {label}: {outcome.verdict}: {first}')
        if not ok:
            failures += 1
    top_cpu = 'docs/snippets/tour/14-top-cpu.xsh'
    suffix = b'tar: Child returned status 2\nerr: `tar` exited 2\n'
    canonical = b''.join(TAR_PARENT + TAR_CHILD) + suffix
    interleaved = b''.join(TAR_PARENT[:1] + TAR_CHILD + TAR_PARENT[1:]) + suffix
    pipe = interleaved.removesuffix(suffix) + TAR_BROKEN_PIPE + suffix
    backup_controls = (
        ('interleaved', interleaved, True),
        ('broken-pipe', pipe, True),
        ('missing-parent', b''.join(TAR_CHILD) + TAR_BROKEN_PIPE + suffix, False),
        ('missing-child', b''.join(TAR_PARENT) + TAR_BROKEN_PIPE + suffix, False),
        ('before-child-end', b''.join(TAR_PARENT + TAR_CHILD[:-1]) + TAR_BROKEN_PIPE + TAR_CHILD[-1] + suffix, False),
        ('duplicate-pipe', pipe.replace(TAR_BROKEN_PIPE, TAR_BROKEN_PIPE * 2), False),
        ('early-pipe', TAR_BROKEN_PIPE + interleaved, False),
        ('wrong-destination', pipe.replace(b'app.tgz: Cannot write', b'other: Cannot write'), False),
        ('wrong-status', pipe.replace(b'status 2', b'status 1'), False),
        ('lost', interleaved[1:], False),
        ('reordered', b''.join(TAR_CHILD[::-1] + TAR_PARENT) + suffix, False),
        ('shell', interleaved.replace(b'exited 2', b'exited 3'), False),
        ('duplicate', interleaved + suffix, False),
    )
    for name, data, match in backup_controls:
        ok = (backup_stderr(data) == canonical) == match
        print(f'{"ok  " if ok else "FAIL"} control backup-{name}')
        failures += not ok
    unmeasured = sweep_unmeasured(top_cpu)
    ok = (top_cpu in sweep_paths(target) and unmeasured is not None
          and unmeasured['id'] == 'xsh/docs/snippets/tour/14-top-cpu'
          and unmeasured['verdict'] == 'unmeasured' and '/proc/PID/stat' in unmeasured['reason']
          and sweep_unmeasured('docs/snippets/tour/07-backup.xsh') is None
          and sweep_unmeasured('docs/snippets/tour/14-top-cpu-copy.xsh') is None)
    print(f'{"ok  " if ok else "FAIL"} control sweep-live-top-cpu: {unmeasured}')
    failures += not ok
    ratchets, ratchet_failures = ratchet_controls(target, run_dir / 'ratchets')
    failures += ratchet_failures
    scopes, scope_failures = native_scope_controls(target, run_dir / 'native-scopes', reference)
    failures += scope_failures
    captures, capture_failures = capture_controls(run_dir / 'capture-controls')
    nested_count, nested_failures = nested_replay_controls(run_dir / 'nested-replay-controls')
    captures += nested_count
    capture_failures += nested_failures
    failures += capture_failures
    watchdogs, watchdog_failures = native_watchdog_controls(run_dir / 'watchdog-controls')
    failures += watchdog_failures
    frontier_watchdogs, frontier_watchdog_failures = frontier_watchdog_controls(run_dir / 'frontier-watchdog-controls')
    failures += frontier_watchdog_failures
    frontier_evidence, frontier_evidence_failures = frontier_evidence_controls(run_dir / 'frontier-evidence-controls', target)
    failures += frontier_evidence_failures
    selections, selection_failures = selection_controls(run_dir / 'selection-controls')
    failures += selection_failures
    witnesses, witness_failures = witness_controls(run_dir / 'witness-controls')
    failures += witness_failures
    provenances, provenance_failures = provenance_controls(run_dir / 'provenance-controls', target)
    failures += provenance_failures
    fixtures, fixture_failures = fixture_controls(target, run_dir, reference)
    failures += fixture_failures
    trace_tools, trace_tool_failures = missing_trace_tool_controls(reference, target, run_dir / 'trace-tools', receipt, traced)
    failures += trace_tool_failures
    fixture_tool_count, fixture_tool_failures = fixture_tool_controls(reference, target, run_dir / 'fixture-tools')
    failures += fixture_tool_failures
    removals, removal_failures = removal_controls(run_dir / 'removal-controls')
    failures += removal_failures
    recorded_failures, recorded_failure_failures = recorded_failure_controls()
    failures += recorded_failure_failures
    count = (len(table) + 1 + ratchets + scopes + captures + watchdogs + frontier_watchdogs + frontier_evidence + selections + witnesses + provenances
             + fixtures + trace_tools + fixture_tool_count + removals + recorded_failures + len(backup_controls))
    if native_tool is not None:
        preparations, preparation_failures = check_preparation_controls(reference, native_tool, run_dir / 'check-preparation')
        count += preparations
        failures += preparation_failures
        descriptors, descriptor_failures = preparation_descriptor_controls(reference, native_tool, run_dir / 'preparation-descriptor')
        count += descriptors
        failures += descriptor_failures
        failures += not preparation_output_control(reference, native_tool, run_dir / 'preparation-output')
        failures += not witness_zxsht_control(reference, native_tool, run_dir / 'witness-zxsht')
        count += 2
    receipt.write({'controls': count, 'failed': failures})
    if failures:
        print(f'zxsh-parity: {failures} control(s) did not produce their expected verdict', file=sys.stderr)
        return 1
    print(f'zxsh-parity: all {count} controls produced their expected verdicts')
    return 0


def removal_controls(directory: Path) -> tuple[int, int]:
    """Run directory removal must clear a directory its owner cannot
    traverse and must not follow a symlink out of the tree."""
    directory.mkdir(parents=True)
    sealed_tree = directory / 'sealed-tree'
    inner = sealed_tree / 'sealed' / 'inner'
    inner.mkdir(parents=True)
    (inner / 'held').write_text('held\n', encoding='utf-8')
    inner.chmod(0)
    inner.parent.chmod(0)
    sealed_problems = remove_tree(sealed_tree)
    sealed = 'removed' if not sealed_problems and not os.path.lexists(sealed_tree) else f'left: {sealed_problems}'
    outside = directory / 'outside'
    outside.mkdir()
    kept = outside / 'kept'
    kept.write_text('kept\n', encoding='utf-8')
    kept.chmod(0o400)
    outside.chmod(0o500)
    linked_tree = directory / 'linked-tree'
    hidden = linked_tree / 'sealed'
    hidden.mkdir(parents=True)
    (linked_tree / 'out').symlink_to(outside)
    (hidden / 'out').symlink_to(outside)
    hidden.chmod(0)
    linked_problems = remove_tree(linked_tree)
    intact = (not linked_problems and not os.path.lexists(linked_tree)
              and stat.S_IMODE(os.lstat(outside).st_mode) == 0o500 and stat.S_IMODE(os.lstat(kept).st_mode) == 0o400
              and kept.read_text(encoding='utf-8') == 'kept\n')
    linked = 'removed, outside intact' if intact else f'outside touched or tree left: {linked_problems}'
    outside.chmod(0o700)
    deep_tree = directory / 'deep-tree'
    deep_tree.mkdir()
    component = 'd' * 64
    path_max = os.pathconf(deep_tree, 'PC_PATH_MAX')
    fd = os.open(deep_tree, os.O_RDONLY | os.O_DIRECTORY)
    try:
        for _ in range(path_max // (len(component) + 1) + 1):
            os.mkdir(component, dir_fd=fd)
            child = os.open(component, os.O_RDONLY | os.O_DIRECTORY, dir_fd=fd)
            os.close(fd)
            fd = child
        os.symlink(outside, 'link', dir_fd=fd)
        os.fchmod(fd, 0)
    finally:
        os.close(fd)
    deep_problems = remove_tree(deep_tree)
    deep = ('removed, outside intact' if not deep_problems and not deep_tree.exists() and kept.is_file()
            else f'tree left or outside touched: {len(deep_problems)} removal problem(s)')
    table = {'removal-sealed-directory': (sealed, 'removed'),
             'removal-symlink-not-followed': (linked, 'removed, outside intact'),
             'removal-beyond-path-max': (deep, 'removed, outside intact')}
    failures = 0
    for label, (outcome, expected) in table.items():
        ok = outcome == expected
        print(f'{"ok  " if ok else "FAIL"} control {label}: {outcome}')
        failures += not ok
    return len(table), failures


def missing_trace_tool_controls(reference: Path, target: str, directory: Path, receipt: Receipt,
                                traced: Case) -> tuple[int, int]:
    """A selection with an xsht-trace case must refuse to run when either trace tool is missing."""
    directory.mkdir(parents=True)
    alone = directory / 'alone'
    alone.mkdir()
    lone_reference = fake(alone, 'xsh', f'exec "{reference}" "$@"\n')
    cases = [('candidate', reference, directory / 'absent-zxsht', directory / 'absent-zxsht'),
             ('reference', lone_reference, reference, reference.with_name('xsht'))]
    failures = 0
    for label, ref, candidate, tool in cases:
        message = io.StringIO()
        try:
            with contextlib.redirect_stderr(message):
                run_selection(ref, candidate, [traced], target, directory / label, 3.0, receipt, tool)
        except SystemExit as stop:
            missing = ref.with_name('xsht') if label == 'reference' else tool
            ok = stop.code == 2 and f'need the trace tool at {missing}' in message.getvalue()
        else:
            ok = False
        print(f'{"ok  " if ok else "FAIL"} control trace-tool-missing-{label}: {message.getvalue().strip() or "ran"}')
        failures += not ok
    return len(cases), failures


def ratchet_controls(target: str, directory: Path) -> tuple[int, int]:
    """The progress ratchets must fail on a lost pass, a file that stops
    checking clean, a file that gains a gap and a crashing check, and must
    refuse to record a loss."""
    directory.mkdir(parents=True)
    paths = native_paths(TESTS)[:2]
    first, second = paths
    one = 'echo "err[zxsh.unsupported]: \\`a\\` is not supported by zxsh yet" >&2; exit 2\n'
    two = 'echo "err[zxsh.unsupported]: \\`a\\` is not supported by zxsh yet" >&2\n' \
          'echo "err[parse.expected-expression]: expected expression" >&2; exit 2\n'
    clean_first = f'case "$2" in {first}) exit 0;; esac\n'
    tools = {
        'one': fake(directory, 'one', one),
        'two': fake(directory, 'two', two),
        'clean-first': fake(directory, 'clean-first', clean_first + one),
        'crash': fake(directory, 'check-crash', 'kill -SEGV $$\n'),
        'silent-failure': fake(directory, 'silent', 'exit 1\n'),
        'test-gap': fake(directory, 'test-gap',
                         'if [ "$1" = check ]; then exit 0; fi\n'
                         'echo "$2::one ... FAILED"\n'
                         'echo "err[zxsh.unsupported]: \\`a\\` is not supported by zxsh yet"\n'
                         'echo "$2::three ... FAILED"\n'
                         'echo "err: assertion failed: \\"err[check.\\" in output.stderr: err[zxsh.unsupported]: \\`b\\` is not supported by zxsh yet"\n'
                         'echo "$2::two ... ok"\n'
                         'echo "err[ignored]: ignored"\n'
                         'echo "test result: FAILED. 1 passed; 2 failed; 0 skipped"; exit 1\n'),
        'test-leftover': fake(directory, 'test-leftover',
                              'if [ "$1" = check ]; then exit 0; fi\n'
                              'sleep 30 >/dev/null 2>&1 &\n'
                              'echo "test result: ok. 1 passed; 0 failed; 0 skipped"\n'),
        'test-silent': fake(directory, 'test-silent',
                            'if [ "$1" = check ]; then exit 0; fi\n'
                            'echo "$2::one ... FAILED"\n'
                            'echo "$2::two ... FAILED"\n'
                            'echo "err[check.type-mismatch]: mismatch"\n'
                            'echo "test result: FAILED. 0 passed; 2 failed; 0 skipped"; exit 1\n'),
    }
    def baseline(name: str, rows: dict[str, list[str]]) -> Path:
        path = directory / f'{name}.tsv'
        path.write_text(''.join('\t'.join([p, str(len(k)), *k]) + '\n' for p, k in rows.items()), encoding='utf-8')
        return path
    def quietly(call):
        stdout = sys.stdout
        sys.stdout = open(os.devnull, 'w')
        try:
            return call()
        finally:
            sys.stdout.close()
            sys.stdout = stdout
    a = ['`a`']
    work = directory / 'work'
    work.mkdir()
    work.chmod(0o2700)
    run = lambda tool, rows, update=False: quietly(lambda: frontier(tools[tool], target, work, update, paths,
                                                                  baseline(tool, rows)))
    # label: (outcome, expected)
    tree = TargetTree.at(target)
    fixture = tree.native_files('tests/xsh/full-inference-callables.xsh')
    basename = tree.native_files('core/tests/test-bb-basename.xsh')
    archive = tree.native_files('dev/tests/test-archive-discovery.xsh')
    nested_imports = tree.closure('tests/xsh/typing-imported-pure.xsh')
    bin_dir = directory / 'bin'
    bin_dir.mkdir()
    fake(bin_dir, 'zxsh', 'exit 0\n')
    runner = fake(bin_dir, 'zxsht', 'test -x "${0%/*}/zxsh" && test -x "${0%/*}/xsht"\n')
    installed = native_tools(runner, directory / 'tools')
    sibling_tools = subprocess.run([str(installed['xsht'])], check=False, timeout=DEFAULT_TIMEOUT)
    table = {
        'native-sibling-tools': (sibling_tools.returncode, 0),
        'fixture-directory-index': (tree.directories['core/tests/data/checksum/'],
                                    [path for path in tree.paths if path.startswith('core/tests/data/checksum/')]),
        'fixture-core-dir-parent': ('xsht-config.ini' in archive and archive['xsht-config.ini'] == tree.read('xsht-config.ini'), True),
        'fixture-checkpoint-isolated': ('.git' in tree.native_files(TEST_BENCH), False),
        'fixture-git-root': ({'.git', 'docs/SPEC.md'} <= tree.native_files(TEST_FS).keys(), True),
        'fixture-imported-launcher': ({'core/basename.xsh', 'core/aliases.json', 'core/tests/support/uu-launch.xsh'} <= basename.keys(), True),
        'fixture-imported-directory': ('core/tests/data/uutils/cp/hello_dir/hello.txt' in tree.native_files('core/tests/test-uu-cp-4.xsh'), True),
        'fixture-scene-core-dir': ('core/tests/data/busybox/bunzip2/foo.bz2' in tree.native_files('core/tests/test-bb-bunzip2.xsh'), True),
        'fixture-transitive-checksum-data': ('core/tests/data/checksum/sha1sum.txt' in tree.native_files('core/tests/test-bb-sha1sum.xsh'), True),
        'fixture-file-parent': ('staged' if 'tests/fixtures/modules/full-inference/identity.xsh' in fixture else 'missing', 'staged'),
        'fixture-raw-script-first-import': ('staged' if 'core/lib/sys_source.xsh' in nested_imports else 'missing', 'staged'),
        'fixture-cwd-expression': ('staged' if 'tools/llvm-lines-repeat-offenders.xsh' in tree.native_files('tests/xsh/llvm-lines-repeat-offenders.xsh') else 'missing', 'staged'),
        'fixture-cwd-binding': ('staged' if 'core/tests/data/btop/defaults.json' in tree.native_files('core/tests/test-btop-defaults.xsh') else 'missing', 'staged'),
        'fixture-context-script': ({'tests/fixtures/runtime/assertion-failure.xsh', 'tests/fixtures/runtime/cli-args.xsh'}
                                    <= tree.native_files('tests/xsh/xsh-cli.xsh').keys(), True),
        'frontier-holds': (run('one', {first: a, second: a}), 0),
        'frontier-staging-setgid-parent': (stat.S_IMODE(work.stat().st_mode), 0o700),
        'frontier-progress-unrecorded': (run('clean-first', {first: a, second: a}), 1),
        'frontier-progress-recorded': (run('clean-first', {first: a, second: a}, update=True), 0),
        'frontier-clean-regression': (run('one', {first: [], second: a}), 1),
        'frontier-clean-regression-not-recorded': (run('one', {first: [], second: a}, update=True), 1),
        'frontier-gap-gained': (run('two', {first: a, second: a}), 1),
        'frontier-gap-gained-recorded': (run('two', {first: a, second: a}, update=True), 0),
        'frontier-crash': (run('crash', {first: a, second: a}, update=True), 1),
        'frontier-silent-failure': (run('silent-failure', {first: a, second: a}, update=True), 1),
        'frontier-file-missing': (run('one', {first: a}), 1),
        'frontier-test-gap': (run('test-gap', {first: ['test: `a`', 'test: `b`'], second: ['test: `a`', 'test: `b`']}), 0),
        'frontier-test-silent': (run('test-silent', {first: ['test: ERR check.type-mismatch', 'test: FAIL without a diagnostic'],
                                                    second: ['test: ERR check.type-mismatch', 'test: FAIL without a diagnostic']}), 0),
        'frontier-test-gain-recorded': (run('test-gap', {first: [], second: []}, update=True), 0),
        'frontier-test-leftover': (run('test-leftover', {first: [], second: []}, update=True), 1),
        'frontier-test-clean-regression': (run('one', {first: ['test: `a`'], second: a}, update=True), 1),
    }
    passing = directory / 'passing.txt'
    passing.write_text(f'{first}::t1\n{first}::t2\n', encoding='utf-8')
    ratchet = lambda ids, update=False: quietly(lambda: passing_ratchet(ids, [first], [], update, passing))
    table['passing-holds'] = (ratchet({f'{first}::t1', f'{first}::t2'}), 'held')
    table['passing-new-unrecorded'] = (ratchet({f'{first}::t1', f'{first}::t2', f'{first}::t3'}), 'new')
    initial = directory / 'linux' / 'passing.txt'
    table['passing-linux-first-report'] = (
        quietly(lambda: passing_ratchet({f'{first}::t1'}, [first], [first], False, initial, platform_name=LINUX)),
        'uninitialized',
    )
    table['passing-linux-first-report-not-written'] = (initial.exists(), False)
    table['passing-lost'] = (ratchet({f'{first}::t1'}), 'lost')
    table['passing-lost-not-recorded'] = (ratchet({f'{first}::t1'}, update=True), 'lost')
    drop = lambda ids, names: quietly(lambda: passing_ratchet(ids, [first], [], True, passing, frozenset(names)))
    table['passing-drop-unlost'] = (drop({f'{first}::t1', f'{first}::t2'}, [f'{first}::t2']), 'bad-drop')
    table['passing-drop-without-update'] = (quietly(lambda: passing_ratchet({f'{first}::t1'}, [first], [], False, passing, frozenset([f'{first}::t2']))), 'lost')
    table['passing-drop-other-lost'] = (drop({f'{first}::t3'}, [f'{first}::t2']), 'lost')
    kept = passing.read_text(encoding='utf-8')
    table['passing-drop-named'] = (drop({f'{first}::t1'}, [f'{first}::t2']), 'held')
    dropped = passing.read_text(encoding='utf-8').endswith(f'{first}::t1\n') and f'{first}::t2' not in passing.read_text(encoding='utf-8')
    table['passing-drop-written'] = ('dropped' if dropped else 'kept', 'dropped')
    passing.write_text(kept, encoding='utf-8')
    skipped = lambda ids, names, update: quietly(lambda: passing_ratchet(ids, [first], [], update, passing,
                                                                         unmeasured=frozenset(names)))
    table['passing-unmeasured-other-lost'] = (skipped({f'{first}::t1'}, [f'{first}::t3'], False), 'lost')
    table['passing-unmeasured-held'] = (skipped({f'{first}::t1'}, [f'{first}::t2'], False), 'held')
    table['passing-unmeasured-not-gained'] = (skipped({f'{first}::t1', f'{first}::t2'}, [f'{first}::t3'], False), 'held')
    skipped({f'{first}::t1', f'{first}::t3'}, [f'{first}::t2'], True)
    table['passing-unmeasured-stays-protected'] = (read_lines(passing), [f'{first}::t1', f'{first}::t2', f'{first}::t3'])
    passing.write_text(kept, encoding='utf-8')
    table['passing-whole-file-lost'] = (quietly(lambda: passing_ratchet(set(), [], [], True, passing)), 'lost')
    table.update(promotion_controls(directory))
    failures = 0
    for label, (outcome, expected) in table.items():
        ok = outcome == expected
        print(f'{"ok  " if ok else "FAIL"} control {label}: {outcome}')
        failures += 0 if ok else 1
    if kept != f'{first}::t1\n{first}::t2\n':
        print('FAIL control passing-lost-not-recorded: the baseline was rewritten')
        failures += 1
    return len(table), failures


def artifact_controls(directory: Path, first: dict, zxsh: Path) -> dict:
    native_id = first['run']
    sweep_id = native_id.replace('-native-', '-sweep-')
    native_path = directory / f'{native_id}.json'
    native_path.write_text(json.dumps(dict(first, mode='native')), encoding='utf-8')
    sweep_path = directory / f'{sweep_id}.json'
    candidate = candidate_record(zxsh, 'build', 'sweep')
    sweep = dict(first, run=sweep_id, mode='sweep', candidate=candidate)

    def accepts() -> bool:
        try:
            verify_artifacts('pin', native_id, sweep_id, directory)
        except (ValueError, OSError):
            return False
        return True

    results = {}
    for label, changes in {
        'same': {}, 'dirty': {'bpoz': {'dirty': True}}, 'pin': {'target': 'other'},
        'exploratory': {'class': 'exploratory'}, 'wrong-mode': {'mode': 'frontier'}, 'wrong-name': {'run': native_id},
        'supplied': {'candidate': dict(candidate, origin='supplied')},
        'invalid': {'candidate': dict(candidate, sha256='')},
        'different': {'candidate': dict(candidate, zxsht_sha256=candidate['sha256'])},
    }.items():
        sweep_path.write_text(json.dumps({**sweep, **changes}), encoding='utf-8')
        results[f'artifacts-{label}'] = (accepts(), label == 'same')
    sweep_path.unlink()
    target = directory / 'linked-receipt'
    target.write_text(json.dumps(sweep), encoding='utf-8')
    sweep_path.symlink_to(target.name)
    results['artifacts-symlink'] = (accepts(), False)
    sweep_path.unlink()
    return results


def promotion_controls(directory: Path) -> dict:
    binaries = directory / 'candidate'
    binaries.mkdir()
    tool = binaries / 'zxsht'
    for name in ('zxsht', 'zxsh', 'xsh-test-helper'):
        (binaries / name).write_text(name, encoding='utf-8')
    expected = {'class': 'qualifying', 'candidate': candidate_record(tool, 'build', 'native'), 'case_set': 'b',
                'target': 'pin', 'bpoz': {'dirty': False}, 'reference': {'sha256': 'c'}, 'execution': 'fixture'}
    recorded = {'f': {'f::a': 'passed', 'f::b': 'skipped', 'f::c': 'passed', 'f::d': 'passed'}}
    counts = dict.fromkeys(('unsupported', 'rejected', 'needs_environment', 'upstream_race',
                            'not_ratcheted', 'missing', 'extra', 'slow_in_reference'), 0)
    counts.update(files=1, tests=4, passed=1, skipped=1, differ=1, spurious=1, ratchet='new')
    case = {'id': 'native/f', 'verdict': 'differ', 'tests': dict(recorded['f'], **{'f::c': 'spurious', 'f::d': 'differ'})}
    first = dict(expected, run='20260101T000000Z-native-1', finished='2026-01-01T00:01:00+00:00', cases=[case], counts=counts)
    second = dict(first, run='20260101T000200Z-native-2', finished='2026-01-01T00:03:00+00:00')

    def check(other: dict, baseline: str = 'f::a') -> set[str]:
        try:
            return promotion_ids([first, other], expected, recorded, {baseline})
        except ValueError:
            return set()

    controls = {'promotion-mixed': (check(second), {'f::a', 'f::b'}),
                'promotion-lost': (check(second, 'old::id'), set())}
    failed_recorded = {'f': {'f::a': 'passed', 'f::b': 'skipped', 'f::c': 'failed'}}
    failed_counts = dict(counts, tests=3, passed=2, skipped=1, differ=0, spurious=0)
    failed_case = {'id': 'native/f', 'verdict': 'match', 'tests': {'f::a': 'passed', 'f::b': 'skipped', 'f::c': 'passed'}}
    failed_first = dict(expected, run='20260101T000000Z-native-1', finished='2026-01-01T00:01:00+00:00',
                        cases=[dict(failed_case, recorded_failures_in_reference_now={'f::c': 'failed'})], counts=failed_counts)
    failed_second = dict(failed_first, run='20260101T000200Z-native-2', finished='2026-01-01T00:03:00+00:00')
    controls['promotion-recorded-failure'] = (
        promotion_ids([failed_first, failed_second], expected, failed_recorded, {'f::a'}), {'f::a', 'f::b'})
    live_pass_first = dict(failed_first, cases=[dict(failed_case, recorded_failures_in_reference_now={'f::c': 'passed'})])
    live_pass_second = dict(live_pass_first, run='20260101T000200Z-native-2', finished='2026-01-01T00:03:00+00:00')
    controls['promotion-live-pass'] = (
        promotion_ids([live_pass_first, live_pass_second], expected, failed_recorded, {'f::a'}), {'f::a', 'f::b', 'f::c'})
    ipv6 = next(iter(IPV6_CASES))
    ipv6_recorded = {'f': {'f::a': 'passed', 'f::b': 'skipped', ipv6: 'passed'}}
    ipv6_counts = dict(counts, tests=3, differ=0, spurious=0, needs_environment=1)
    ipv6_case = {'id': 'native/f', 'verdict': 'match', 'tests': {'f::a': 'passed', 'f::b': 'skipped', ipv6: 'needs_environment'}}
    for label, reason, protected, promoted in (
        ('kept', IPV6_UNAVAILABLE, {'f::a', ipv6}, {'f::a', 'f::b', ipv6}),
        ('not-gained', IPV6_UNAVAILABLE, {'f::a'}, {'f::a', 'f::b'}),
        ('other-reason', 'another reason', {'f::a', ipv6}, set()),
    ):
        runs = [dict(expected, run=run['run'], finished=run['finished'], counts=ipv6_counts,
                     cases=[dict(ipv6_case, needs_environment={ipv6: reason})]) for run in (first, second)]
        try:
            ids = promotion_ids(runs, expected, ipv6_recorded, protected)
        except ValueError:
            ids = set()
        controls[f'promotion-ipv6-{label}'] = (ids, promoted)
    prior = directory / 'history' / 'prior' / 'passing.txt'
    prior.parent.mkdir(parents=True)
    prior.write_text('f::a\nretired::test\n', encoding='utf-8')
    current = directory / 'history' / 'current' / 'passing.txt'
    controls['promotion-first-only'] = ((requires_initial_promotion(current), requires_initial_promotion(prior)), (True, False))
    inherited = inherited_matches(current, recorded)
    controls['promotion-surviving'] = (inherited, {'f::a'})
    fresh = [dict(run, counts=dict(counts, ratchet='uninitialized')) for run in (first, second)]
    controls['promotion-initial'] = (promotion_ids(fresh, expected, recorded, inherited, initial=True), {'f::a', 'f::b'})
    for label, runs, protected in (
        ('initial-loss', fresh, inherited | {'f::c'}),
        ('initial-empty', fresh, set()),
        ('initial-mixed', [first, fresh[1]], inherited),
    ):
        try:
            promotion_ids(runs, expected, recorded, protected, initial=True)
        except ValueError:
            controls[f'promotion-{label}'] = (True, True)
        else:
            controls[f'promotion-{label}'] = (False, True)
    original = artifact_hashes(dict(first, mode='native'), 'pin')
    controls.update(artifact_controls(directory, first, binaries / 'zxsh'))
    for binary in binaries.iterdir():
        binary.write_bytes(b'changed')
        changed = candidate_record(tool, 'build', 'native')
        frontier_candidate = candidate_record(tool, 'build', 'frontier')
        controls[f'frontier-{binary.name}-drift'] = (frontier_candidate == changed != expected['candidate'], True)
        sweep_candidate = candidate_record(binaries / 'zxsh', 'build', 'sweep')
        sweep_hashes = artifact_hashes(dict(first, mode='sweep', candidate=sweep_candidate), 'pin')
        frontier_hashes = artifact_hashes(dict(first, mode='frontier', candidate=frontier_candidate), 'pin')
        controls[f'sweep-{binary.name}-drift'] = (sweep_hashes == frontier_hashes != original, True)
        controls[f'promotion-{binary.name}-drift'] = (check(dict(second, candidate=changed)), set())
        binary.write_text(binary.name, encoding='utf-8')
    for label, changes in {
        'reused': first, 'exploratory': {'class': 'exploratory'}, 'dirty': {'bpoz': {'dirty': True}},
        'candidate': {'candidate': {'origin': 'supplied'}}, 'pin': {'target': 'other'},
        'legacy': {'candidate': {'path': str(tool), 'origin': 'build', 'sha256': digest(tool)}},
        'inventory': {'case_set': 'other'}, 'reference': {'reference': {}}, 'fixture': {'execution': 'native'},
        'partial': {'cases': []}, 'duplicate': {'cases': [case, case]}, 'counts': {'counts': dict(counts, passed=2)},
        'missing': {'cases': [dict(case, tests={})]}, 'loss': {'counts': dict(counts, ratchet='lost')},
        'unknown-ratchet': {'counts': dict(counts, ratchet='unknown')},
        'unstable': {'cases': [dict(case, tests={**case['tests'], 'f::c': 'differ', 'f::d': 'spurious'})]},
        'skip': {'cases': [dict(case, tests={**case['tests'], 'f::a': 'skipped', 'f::b': 'passed'})]},
    }.items():
        controls[f'promotion-{label}'] = (check({**second, **changes}), set())
    return controls


def native_inputs(scope: NativeScope, reference: Path, tool: Path, update: bool) -> Path:
    scope.require_host()
    if update and scope.historical:
        raise ValueError('the historical Darwin ratchets are read-only')
    tests = scope.load_inventory()
    if not scope.historical:
        xsht = reference.with_name('xsht')
        reference_worktree(xsht, scope)
        verify_reference(scope, reference)
    if scope.platform == LINUX:
        require_musl(tool)
        require_musl(tool.with_name('zxsh'))
    return tests


def native_scope_controls(target: str, directory: Path, reference: Path) -> tuple[int, int]:
    scope = NativeScope(directory, host_platform(), target)
    receipt = scope.path('inventory', 'reference.json')
    receipt.parent.mkdir(parents=True)
    baseline = scope.path('progress', 'passing.txt')
    baseline.parent.mkdir(parents=True)
    baseline.write_text('unchanged\n', encoding='utf-8')
    wrong_platform = 'macos-arm64' if scope.platform == LINUX else LINUX
    controls = [
        ('platform', {'platform': wrong_platform, 'revision': target}, 'expected '),
        ('abi', {'platform': scope.platform.removesuffix('-musl') + '-gnu', 'revision': target}, 'expected '),
        ('revision', {'platform': scope.platform, 'revision': '0' * 40}, 'expected '),
    ]
    failures = 0
    for label, record, expected in controls:
        receipt.write_text(json.dumps(record), encoding='utf-8')
        try:
            native_inputs(scope, reference, reference, True)
        except ValueError as error:
            ok = str(error).startswith(expected) and baseline.read_text(encoding='utf-8') == 'unchanged\n'
        else:
            ok = False
        print(f'{"ok  " if ok else "FAIL"} control native-scope-{label}')
        failures += not ok
    binaries = [directory / name for name in ('xsh', 'xsht', 'xsh-test-helper')]
    for binary in binaries:
        binary.write_text(binary.name, encoding='utf-8')
    hashes = {binary.name.replace('-', '_') + '_sha256': digest(binary) for binary in binaries}
    receipt.write_text(json.dumps({'platform': scope.platform, 'revision': target, **hashes}), encoding='utf-8')
    verify_reference(scope, binaries[0])
    for binary in binaries:
        binary.write_bytes(b'wrong build')
        try:
            verify_reference(scope, binaries[1])
        except ValueError as error:
            ok = str(error) == f'{binary} does not match the recorded native reference'
        else:
            ok = False
        binary.write_text(binary.name, encoding='utf-8')
        print(f'{"ok  " if ok else "FAIL"} control native-reference-{binary.name}-drift')
        failures += not ok
    checkout = staging_checkout()
    check_linux_scratch({'native_run': {'tmpdir': '/home/compat/project/.work/tmp'}})
    print('ok   control native-staging-workspace-reference-scratch')
    staging = (
        ('missing-reference-scratch', lambda: check_linux_scratch({}), 'Linux reference requires an absolute'),
        ('relative-reference-scratch', lambda: check_linux_scratch({'native_run': {'tmpdir': 'scratch'}}),
         'Linux reference requires an absolute'),
        ('system-reference-scratch', lambda: check_linux_scratch({'native_run': {'tmpdir': '/tmp/a/../run'}}),
         'Linux reference scratch must be outside /tmp'),
        ('socket-path-too-long', lambda: check_native_socket_path(directory / ('a' * 100)),
         'native staging path cannot fit Unix sockets'),
        ('outside-checkout', lambda: new_native_run_dir(checkout.parent, LINUX),
         'native staging must be inside the Git checkout'),
    )
    for label, check, expected in staging:
        try:
            check()
        except ValueError as error:
            ok = str(error).startswith(expected)
        else:
            ok = False
        print(f'{"ok  " if ok else "FAIL"} control native-staging-{label}')
        failures += not ok
    setgid_parent = Path(tempfile.mkdtemp(prefix='m', dir=checkout / '.work'))
    try:
        setgid_parent.chmod(0o2700)
        try:
            staged = new_native_run_dir(setgid_parent, LINUX)
            ok = stat.S_IMODE(staged.stat().st_mode) == 0o700
        except (OSError, ValueError):
            ok = False
    finally:
        remove_tree(setgid_parent)
    print(f'{"ok  " if ok else "FAIL"} control native-staging-setgid-parent')
    failures += not ok
    return len(controls) + len(binaries) + len(staging) + 2, failures


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--candidate', type=Path)
    parser.add_argument('--candidate-from-build', action='store_true',
                        help="the candidate or native/frontier zxsht is this checkout's build artifact; set by build.zig")
    parser.add_argument('--reference', type=Path)
    parser.add_argument('--reference-provenance', type=Path)
    parser.add_argument('--selection', type=Path, default=SELECTION)
    parser.add_argument('--case', action='append', default=[])
    parser.add_argument('--trace-tool', type=Path, metavar='ZXSHT',
                        help='candidate for xsht selection cases (default: zxsht beside --candidate)')
    parser.add_argument('--self-test', action='store_true')
    parser.add_argument('--sweep', action='store_true')
    parser.add_argument('--native', type=Path, metavar='ZXSHT',
                        help='run native tests, or with --self-test run native preparation controls, with this zxsht')
    parser.add_argument('--promote-native', nargs=2, metavar='RUN', help='protect repeated Linux matches from two complete qualifying receipts')
    parser.add_argument('--verify-artifacts', nargs=2, metavar=('NATIVE', 'OTHER'),
                        help='compare qualifying native and frontier or sweep binary hashes')
    parser.add_argument('--native-only', action='append', default=[], metavar='PREFIX')
    parser.add_argument('--frontier', type=Path, metavar='ZXSHT', help='count what zxsht check refuses per native file')
    parser.add_argument('--update-baseline', action='store_true',
                        help='with --native or --frontier: record this run in apps/zxsh/compat/progress')
    parser.add_argument('--drop', action='append', default=[], metavar='ID',
                        help='with --native --update-baseline: let this lost ratchet id leave passing.txt')
    parser.add_argument('--allow-check-regression', action='append', default=[], metavar='PATH',
                        help='with --frontier --update-baseline: let this upstream-changed file leave the check-clean set')
    parser.add_argument('--milestone', metavar='NAME',
                        help="with --native: fail unless NAME's closing set and witness ids match")
    parser.add_argument('--witnesses', metavar='NAME',
                        help="with --native: run only NAME's witness ids and fail unless each matches")
    parser.add_argument('--timeout', type=float, default=DEFAULT_TIMEOUT)
    parser.add_argument('--run-root', type=Path, metavar='DIR', help='stage executions below DIR')
    parser.add_argument('--diagnostics', choices=('structure', 'exact'), default='structure')
    options = parser.parse_args()
    global DIAGNOSTICS
    DIAGNOSTICS = options.diagnostics
    pins = load_pins()
    target = pins['target']
    if options.verify_artifacts:
        if len(sys.argv) != 4:
            die('--verify-artifacts takes only a native and a frontier or sweep run ID')
        try:
            verify_artifacts(target, *options.verify_artifacts)
            print('zxsh-parity: all three candidate hashes match')
            return 0
        except (KeyError, TypeError, OSError, ValueError) as error:
            die(f'cannot compare artifacts: {error}')
    if options.promote_native:
        if len(sys.argv) != 4:
            die('--promote-native takes only two native run IDs')
        try:
            return promote_native(target, options.promote_native)
        except (KeyError, TypeError, AttributeError, OSError, ValueError, subprocess.CalledProcessError) as error:
            die(f'cannot promote native results: {error}')
    if options.update_baseline and options.native is None and options.frontier is None:
        die('--update-baseline needs --native or --frontier')
    if options.drop and (options.native is None or not options.update_baseline):
        die('--drop needs --native and --update-baseline')
    if options.allow_check_regression and (options.frontier is None or not options.update_baseline):
        die('--allow-check-regression needs --frontier and --update-baseline')
    if options.milestone is not None and options.native is None:
        die('--milestone needs --native')
    if options.witnesses is not None and (options.native is None or options.milestone is not None or options.native_only
                                          or options.update_baseline or options.self_test):
        die('--witnesses needs --native, without --milestone, --native-only, --update-baseline or --self-test')
    if options.candidate_from_build and options.candidate is None and options.native is None and options.frontier is None:
        die('--candidate-from-build needs --candidate, --native or --frontier')
    native_only = options.native is not None and not options.self_test
    scope = None
    if native_only or options.frontier is not None:
        try:
            scope = NativeScope(APP / 'compat', host_platform(), target)
        except ValueError as error:
            die(str(error))
    if options.frontier is not None:
        SCRATCH.mkdir(parents=True, exist_ok=True)
        run_dir = new_run_dir(options.run_root)
        try:
            reference = (options.reference if options.reference is not None
                         else reference_binary(target, build_xsht=True)).resolve()
            reference_tool = reference.with_name('xsht')
            provenance = None if options.reference_provenance is None else json.loads(options.reference_provenance.read_text(encoding='utf-8'))
            if options.reference is None:
                provenance = reference_provenance(target)
            tool = options.frontier.resolve()
            tests = native_inputs(scope, reference, tool, options.update_baseline)
            receipt = Receipt('frontier', target, reference, provenance, tool, digest(tests),
                              'build' if options.candidate_from_build else 'supplied')
            receipt.data['native_platform'] = scope.platform
            return frontier(tool, target, run_dir, options.update_baseline, native_paths(tests),
                            scope.path('progress', 'frontier.tsv'), set(options.allow_check_regression),
                            reference_tool=reference_tool if reference_tool.is_file() else None, receipt=receipt)
        except (OSError, ValueError, subprocess.CalledProcessError) as error:
            die(f'frontier: {error}')
        finally:
            discard(run_dir)
    cases = [] if native_only else load_selection(options.selection)
    wanted = set(options.case)
    if wanted and not native_only:
        unknown = wanted - {case.case_id for case in cases}
        if unknown:
            die(f'unknown case id(s): {", ".join(sorted(unknown))}')
        cases = [case for case in cases if case.case_id in wanted]
    if options.reference is None:
        build_trace = options.self_test or options.sweep or any(case.mode in TOOL_MODES for case in cases)
        build_helper = native_only or any(case.mode == 'xsh-test-helper' for case in cases)
        reference = reference_binary(target, build_xsht=native_only or build_trace, build_helper=build_helper).resolve()
        provenance = reference_provenance(target)
    else:
        reference = options.reference.resolve()
        provenance = None
        if options.reference_provenance is not None:
            provenance = json.loads(options.reference_provenance.read_text(encoding='utf-8'))
    candidate = options.candidate.resolve() if options.candidate else None
    tool = options.native.resolve() if options.native is not None else None
    if tool is not None and not options.self_test:
        SCRATCH.mkdir(parents=True, exist_ok=True)
        if not (tool.parent / 'zxsh').is_file():
            die(f'{tool} runs nested scripts with the zxsh beside it, and {tool.parent} has none')
        try:
            tests = native_inputs(scope, reference, tool, options.update_baseline)
        except (OSError, ValueError, subprocess.CalledProcessError) as error:
            die(f'native: {error}')
        case_set = digest(tests) + (' restricted to ' + ','.join(options.native_only) if options.native_only else '')
        if options.witnesses is not None:
            case_set = digest(tests) + f' witnesses of {options.witnesses}'
        try:
            receipt = Receipt('native', target, reference, provenance, tool, case_set,
                              'build' if options.candidate_from_build else 'supplied')
        except OSError as error:
            die(f'native: {error}')
        receipt.data['native_platform'] = scope.platform
        try:
            run_dir = new_native_run_dir(options.run_root, scope.platform)
        except (OSError, ValueError) as error:
            die(f'native: {error}')
        try:
            if options.witnesses is not None:
                return native_witnesses(tool, target, run_dir, receipt, options.witnesses, tests)
            return native(tool, target, run_dir, receipt, options.native_only, options.update_baseline, options.milestone,
                          scope, tests, frozenset(options.drop))
        except (OSError, ValueError) as error:
            die(f'native: {error}')
        finally:
            discard(run_dir)
    if not options.self_test and candidate is None:
        die('--candidate is required')
    if options.self_test and tool is not None:
        candidate = tool
    mode: ReceiptMode = 'self-test' if options.self_test else 'sweep' if options.sweep else 'selection'
    if mode == 'sweep':
        if options.candidate_from_build and options.trace_tool and options.trace_tool.resolve() != candidate.with_name('zxsht'):
            die('a build sweep requires the zxsht beside its zxsh')
        case_set = hashlib.sha256('\n'.join(sweep_paths(target)).encode()).hexdigest()
    else:
        case_set = digest(options.selection)
    if wanted:
        case_set += ' restricted to ' + ','.join(sorted(wanted))
    SCRATCH.mkdir(parents=True, exist_ok=True)
    origin: CandidateOrigin = 'none' if candidate is None else 'build' if options.candidate_from_build else 'supplied'
    receipt = Receipt(mode, target, reference, provenance, candidate, case_set, origin)
    run_dir = new_run_dir(options.run_root)
    try:
        if options.self_test:
            return self_test(reference, target, run_dir, receipt, tool)
        if options.sweep:
            return sweep(reference, candidate, target, run_dir, max(options.timeout, SWEEP_TIMEOUT), cases, receipt,
                         options.trace_tool.resolve() if options.trace_tool else None)
        print(f'zxsh-parity: target {target}; reference {reference}; candidate {candidate}')
        trace_tool = options.trace_tool.resolve() if options.trace_tool else None
        return run_selection(reference, candidate, cases, target, run_dir, options.timeout, receipt, trace_tool)
    finally:
        discard(run_dir)


class Terminated(BaseException):
    """SIGTERM, raised where the runner is so cleanup runs as for Ctrl-C."""


def on_sigterm(signum, frame) -> None:
    raise Terminated()


def cli() -> int:
    signal.signal(signal.SIGTERM, on_sigterm)
    try:
        with TargetTree.readers:
            TargetTree.readers.callback(TargetTree.trees.clear)
            return main()
    except (KeyboardInterrupt, Terminated) as stopped:
        signum = signal.SIGINT if isinstance(stopped, KeyboardInterrupt) else signal.SIGTERM
        print('zxsh-parity: interrupted; no result recorded', file=sys.stderr)
        signal.signal(signum, signal.SIG_DFL)
        os.kill(os.getpid(), signum)
        return 128 + signum


if __name__ == '__main__':
    raise SystemExit(cli())
