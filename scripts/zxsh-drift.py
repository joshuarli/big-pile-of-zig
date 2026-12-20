#!/usr/bin/env python3
"""Compare the pinned XSH compatibility target with a later XSH revision.

The Git-only --check-distance exits 1 for a non-descendant or 250 or more
new commits. The full comparison is read-only and expects detached oracles under
.work/tmp/xsh-oracle/rev-REVISION and host verification builds of xsht in each
worktree. stdout carries the report; diagnostics and usage errors use stderr.

Full comparison exit status: 0 when a comparison was produced, including a comparison that
finds drift; 1 when required oracle input is missing, inconsistent or unreadable;
2 for usage errors. When --json is present, stdout is one schema-1 JSON object.
"""

import argparse
import json
import os
import platform
import re
import signal
import subprocess
import sys
from collections import Counter
from enum import Enum
from pathlib import Path
from types import FrameType
from typing import NoReturn

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parent.parent
PINS = ROOT / 'apps' / 'zxsh' / 'compat' / 'pins.json'
XSH_REPO = Path(os.environ.get('XSH_REPO', Path.home() / 'repos' / 'laputa-systems' / 'xsh'))


def fail(message: str) -> NoReturn:
    print(f'zxsh-drift: error: {message}', file=sys.stderr)
    raise SystemExit(1)


class Interrupted(Exception):
    def __init__(self, signum: int) -> None:
        super().__init__(signum)
        self.signum = signum


def interruption(signum: int, frame: FrameType | None) -> None:
    raise Interrupted(signum)


def command(args: list[str], *, cwd: Path, input_text: str | None = None) -> subprocess.CompletedProcess[str]:
    env = {**os.environ, 'LC_ALL': 'C', 'TMPDIR': str(ROOT / '.work' / 'tmp')}
    stdin = subprocess.PIPE if input_text is not None else subprocess.DEVNULL
    process = subprocess.Popen(args, cwd=cwd, stdin=stdin, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env)
    try:
        stdout, stderr = process.communicate(input_text)
    except BaseException:
        if process.poll() is None:
            process.kill()
        process.wait()
        raise
    return subprocess.CompletedProcess(args, process.returncode, stdout, stderr)


def require_command(args: list[str], *, cwd: Path, input_text: str | None = None, what: str) -> str:
    result = command(args, cwd=cwd, input_text=input_text)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip().splitlines()
        suffix = f': {detail[0]}' if detail else ''
        fail(f'could not read {what}{suffix}')
    return result.stdout


def git(repo: Path, *args: str) -> str:
    if not repo.exists():
        fail(f'XSH repository {repo} does not exist; set XSH_REPO')
    return require_command(['git', '-C', str(repo), *args], cwd=ROOT, what=f'git {" ".join(args)}')


def resolve_revision(repo: Path, spelling: str) -> str:
    result = command(['git', '-C', str(repo), 'rev-parse', '--verify', '--end-of-options', f'{spelling}^{{commit}}'], cwd=ROOT)
    if result.returncode != 0:
        fail(f'{spelling} is not a commit in {repo}')
    return result.stdout.strip()


def host_triple() -> str:
    host = (platform.system(), platform.machine())
    if host == ('Darwin', 'arm64'):
        return 'aarch64-apple-darwin'
    if host == ('Linux', 'x86_64'):
        return 'x86_64-unknown-linux-musl'
    if host in (('Linux', 'aarch64'), ('Linux', 'arm64')):
        return 'aarch64-unknown-linux-musl'
    fail(f'no zxsh oracle build layout is known for {host[0]} {host[1]}')
    raise AssertionError


def oracle(revision: str) -> dict:
    worktree = ROOT / '.work' / 'tmp' / 'xsh-oracle' / f'rev-{revision}'
    if not worktree.is_dir():
        fail(f'missing exact oracle worktree {worktree}; create it before comparing {revision}')
    head = require_command(['git', '-C', str(worktree), 'rev-parse', 'HEAD'], cwd=ROOT, what=f'HEAD of {worktree}').strip()
    if head != revision:
        fail(f'{worktree} is at {head}, not the requested exact revision {revision}')
    dirty = require_command(['git', '-C', str(worktree), 'status', '--porcelain', '--untracked-files=no'], cwd=ROOT, what=f'cleanliness of {worktree}')
    if dirty:
        fail(f'{worktree} has tracked local changes')
    xsht = worktree / 'target' / host_triple() / 'verification' / 'xsht'
    if not xsht.is_file():
        fail(f'missing verification xsht at {xsht}; build the exact oracle before comparing')
    return {'revision': revision, 'worktree': worktree, 'xsht': xsht}


def run_xsht(item: dict, *args: str, input_text: str | None = None) -> str:
    return require_command([str(item['xsht']), *args], cwd=item['worktree'], input_text=input_text, what=f'xsht {" ".join(args)} at {item["revision"]}')


def api_summary(item: dict) -> dict:
    return json.loads(run_xsht(item, 'api', 'summary', '--format', 'jsonl'))


def api_selectors(summary: dict) -> list[str]:
    selectors = []
    for module in summary['modules']:
        selectors.append(f'module:{module["name"]}')
        selectors.extend(f'api:{module["name"]}.{function["name"]}' for function in module['functions'])
    aliases = {'Path constructor': 'Path', 'Path methods': 'Path'}
    for receiver in summary.get('method_receivers', []):
        name = aliases.get(receiver['name'], receiver['name'])
        for method in receiver.get('methods', []):
            if not method['name'].startswith('constructor -> '):
                selectors.append(f'method:{name}.{method["name"]}')
    selectors.extend(f'record:{record}' for record in summary.get('records', []))
    for group in summary.get('language_groups', []):
        selectors.extend(f'language:{group["name"]}.{entry}' for entry in group['items'])
    return sorted(set(selectors))


def api_items(item: dict) -> dict[str, dict]:
    selectors = api_selectors(api_summary(item))
    output = run_xsht(item, 'api', '--stdin', '--strict', '--format', 'jsonl', '--details', 'full',
                      input_text='\n'.join(selectors) + '\n')
    items = {}
    for line in output.splitlines():
        row = json.loads(line)
        for match in row.get('matches', []):
            items[match['id']] = match
    if not items:
        fail(f'xsht api at {item["revision"]} returned no comparable items')
    return items


def canonical(value: object) -> str:
    return json.dumps(value, sort_keys=True, separators=(',', ':'), ensure_ascii=True)


def compare_api(base: dict, head: dict) -> dict:
    left, right = api_items(base), api_items(head)
    left_ids, right_ids = set(left), set(right)
    common = left_ids & right_ids
    return {
        'base': len(left_ids),
        'head': len(right_ids),
        'added': sorted(right_ids - left_ids),
        'removed': sorted(left_ids - right_ids),
        'changed': sorted(item for item in common if canonical(left[item]) != canonical(right[item])),
    }


def test_ids(item: dict) -> set[str]:
    return set(json.loads(run_xsht(item, 'test', '--list-json')))


def xsht_help(item: dict) -> tuple[set[str], dict[str, str]]:
    top = run_xsht(item, '--help')
    names = set(re.findall(r'^([a-z][a-z-]*) \u2014 ', top, flags=re.MULTILINE))
    pages = {'--help': top}
    for name in sorted(names):
        result = command([str(item['xsht']), 'help', name], cwd=item['worktree'])
        if result.returncode == 0:
            pages[name] = result.stdout
    return names, pages


class SourceChangeKind(Enum):
    ADDED = 'A'
    MODIFIED = 'M'
    REMOVED = 'D'
    RENAMED = 'R'
    TYPE_CHANGED = 'T'


def source_change_kind(status: str) -> SourceChangeKind:
    try:
        return SourceChangeKind(status[0])
    except (IndexError, ValueError):
        fail(f'git diff returned an unrecognized file-change status {status!r}')


def source_changes(repo: Path, base: str, head: str) -> dict:
    rows = []
    kinds = []
    for line in git(repo, 'diff', '--name-status', base, head, '--', '*.xsh').splitlines():
        parts = line.split('\t')
        status, path = parts[0], parts[-1]
        kind = source_change_kind(status)
        kinds.append(kind)
        rows.append({'kind': kind.value, 'status': status, 'path': path})
    counts = Counter(kinds)
    base_count = len([p for p in git(repo, 'ls-tree', '-r', '--name-only', base).splitlines() if p.endswith('.xsh')])
    head_count = len([p for p in git(repo, 'ls-tree', '-r', '--name-only', head).splitlines() if p.endswith('.xsh')])
    return {
        'base': base_count,
        'head': head_count,
        'added': counts[SourceChangeKind.ADDED],
        'modified': counts[SourceChangeKind.MODIFIED],
        'removed': counts[SourceChangeKind.REMOVED],
        'renamed': counts[SourceChangeKind.RENAMED],
        'changes': rows,
    }


def semantic_changes(repo: Path, base: str, head: str) -> list[str]:
    paths = ['src/sema', 'src/syntax', 'src/runtime', 'crates/xsh-registry', 'formal/Xsh']
    return git(repo, 'diff', '--name-only', base, head, '--', *paths).splitlines()


def foundation_replay(path: Path) -> dict:
    if not path.is_file():
        fail(f'foundation replay log {path} does not exist')
    lines = path.read_text(encoding='utf-8', errors='replace').splitlines()
    ok = [line[3:].strip() for line in lines if line.startswith('ok ')]
    mismatches = [line[len('MISMATCH '):].strip() for line in lines if line.startswith('MISMATCH ')]
    return {
        'log': str(path),
        'reproduced': len(ok),
        'mismatched': len(mismatches),
        'total': len(ok) + len(mismatches),
        'mismatches': mismatches,
    }


def grouped_ids(ids: list[str]) -> dict[str, int]:
    counts = Counter(item.split('/', 1)[0] for item in ids)
    return dict(sorted(counts.items()))


def check_distance(base: str, head: str) -> int:
    pin = resolve_revision(XSH_REPO, base)
    upstream = resolve_revision(XSH_REPO, head)
    if git(XSH_REPO, 'merge-base', pin, upstream).strip() != pin:
        fail(f'{pin} is not an ancestor of {upstream}. Inspect XSH history before retargeting')
    distance = int(git(XSH_REPO, 'rev-list', '--count', f'{pin}..{upstream}'))
    print(f'{pin}..{upstream} {distance} commits')
    if distance >= 250:
        fail('250-commit review threshold reached. Run the full comparison and qualify a new target')
    return 0


def compare(args: argparse.Namespace) -> dict:
    base_revision = resolve_revision(XSH_REPO, args.base)
    head_revision = resolve_revision(XSH_REPO, args.head)
    if base_revision == head_revision:
        fail('base and head resolve to the same revision')
    base, head = oracle(base_revision), oracle(head_revision)
    merge_base = git(XSH_REPO, 'merge-base', base_revision, head_revision).strip()
    ahead = int(git(XSH_REPO, 'rev-list', '--count', f'{base_revision}..{head_revision}').strip())
    left_tests, right_tests = test_ids(base), test_ids(head)
    base_commands, base_pages = xsht_help(base)
    head_commands, head_pages = xsht_help(head)
    common_pages = base_commands & head_commands
    help_changed = sorted(name for name in common_pages | {'--help'} if base_pages.get(name) != head_pages.get(name))
    result = {
        'schema': 1,
        'base': {'revision': base_revision, 'worktree': str(base['worktree']), 'xsht': str(base['xsht'])},
        'head': {'revision': head_revision, 'worktree': str(head['worktree']), 'xsht': str(head['xsht'])},
        'commits': {'ahead': ahead, 'linear': merge_base == base_revision},
        'source_xsh': source_changes(XSH_REPO, base_revision, head_revision),
        'semantic_sources_changed': semantic_changes(XSH_REPO, base_revision, head_revision),
        'native_tests': {
            'base': len(left_tests),
            'head': len(right_tests),
            'added': sorted(right_tests - left_tests),
            'removed': sorted(left_tests - right_tests),
        },
        'api': compare_api(base, head),
        'xsht': {
            'commands_added': sorted(head_commands - base_commands),
            'commands_removed': sorted(base_commands - head_commands),
            'help_changed': help_changed,
        },
        'foundation_replay': foundation_replay(Path(args.replay)) if args.replay else None,
    }
    return result


def text_report(result: dict) -> str:
    source = result['source_xsh']
    tests = result['native_tests']
    api = result['api']
    xsht = result['xsht']
    lines = [
        f"zxsh-drift: {result['base']['revision']} -> {result['head']['revision']} ({result['commits']['ahead']} commits)",
        f"source .xsh: {source['base']} -> {source['head']} (+{source['added']} added, {source['modified']} modified, {source['removed']} removed, {source['renamed']} renamed)",
        f"semantic sources: {len(result['semantic_sources_changed'])} files changed",
        f"native tests: {tests['base']} -> {tests['head']} (+{len(tests['added'])}, -{len(tests['removed'])}); added by area {grouped_ids(tests['added'])}",
        f"api export: {api['base']} -> {api['head']} (+{len(api['added'])}, -{len(api['removed'])}, {len(api['changed'])} changed)",
        f"xsht commands: +{len(xsht['commands_added'])}, -{len(xsht['commands_removed'])}; help changed: {', '.join(xsht['help_changed']) or 'none'}",
    ]
    if api['added']:
        lines.append('api added: ' + ', '.join(api['added']))
    if api['removed']:
        lines.append('api removed: ' + ', '.join(api['removed']))
    if api['changed']:
        lines.append(f"api changed: {len(api['changed'])} ids; query either xsht api for details")
    replay = result['foundation_replay']
    if replay:
        lines.append(f"foundation replay: {replay['reproduced']}/{replay['total']} reproduced; mismatches: {', '.join(replay['mismatches']) or 'none'}")
    else:
        lines.append('foundation replay: not supplied; pass --replay ORACLE.log after scripts/xsh-oracle.sh check')
    if not result['commits']['linear']:
        lines.append('warning: base is not an ancestor of head; inspect the comparison before batching')
    return '\n'.join(lines) + '\n'


def parser() -> argparse.ArgumentParser:
    description = __doc__.split('\n\n', 1)[0]
    result = argparse.ArgumentParser(
        prog='zxsh-drift.py',
        description=description,
        epilog='''examples:
  python3 -I scripts/zxsh-drift.py
  python3 -I scripts/zxsh-drift.py --check-distance
  python3 -I scripts/zxsh-drift.py --head origin/master --replay .work/tmp/xsh-oracle-check.log
  python3 -I scripts/zxsh-drift.py --base 065c8f98 --head 1cfc3c26 --json

exit status: 0 comparison produced, 1 missing or inconsistent input,
2 usage error. Only --check-distance fails for drift.
Ctrl-C or SIGTERM stops the current oracle query, kills the child it started,
writes no partial report, and exits by that signal.''',
        formatter_class=argparse.RawDescriptionHelpFormatter)
    default_base = json.loads(PINS.read_text(encoding='utf-8'))['target']
    result.add_argument('--base', default=default_base, help=f'base revision (default: the pinned target {default_base})')
    result.add_argument('--head', default='origin/master', help='head revision (default: origin/master in XSH_REPO)')
    result.add_argument('--check-distance', action='store_true',
                        help='Git only. Exit 1 on divergence or 250 or more new commits')
    result.add_argument('--replay', help='xsh-oracle.sh check log to classify against recorded foundation observations')
    result.add_argument('--json', action='store_true', help='write one stable schema-1 JSON object to stdout')
    return result


def main() -> int:
    cli = parser()
    args = cli.parse_args()
    if args.check_distance and (args.json or args.replay is not None):
        cli.error('--check-distance cannot be combined with --json or --replay')
    signal.signal(signal.SIGINT, interruption)
    signal.signal(signal.SIGTERM, interruption)
    try:
        if args.check_distance:
            return check_distance(args.base, args.head)
        result = compare(args)
    except Interrupted as error:
        print('zxsh-drift: interrupted; no comparison written', file=sys.stderr)
        signal.signal(error.signum, signal.SIG_DFL)
        os.kill(os.getpid(), error.signum)
        raise AssertionError('the interrupt signal did not terminate the process')
    if args.json:
        print(json.dumps(result, sort_keys=True, separators=(',', ':')))
    else:
        print(text_report(result), end='')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
