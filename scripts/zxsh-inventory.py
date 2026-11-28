#!/usr/bin/env python3
"""Inventory the zxsh compatibility target into apps/zxsh/compat/inventory/.

Reads Rust XSH at the target revision in apps/zxsh/compat/pins.json and
writes, sorted and tab-separated:

  files.tsv     every .xsh file: path, category, platform marker
  core.tsv      core commands: name, path, alias target or "-"
  snippets.tsv  documentation snippets: path, kind, expected diagnostic codes
  tests.tsv     native test ids with their recorded macOS outcome
  api.tsv       standard-library API items from `xsht api`
  xsht.tsv      xsht subcommands from `xsht --help`
  ../../src/xsh_names.txt
                every name XSH defines: API modules, functions, methods,
                records and enums from `xsht api summary`, plus the
                registry's builtin symbol and stream-stage lists and the
                checker's builtin calls; zxsh reports a call to one of these
                as unsupported rather than unresolved
  delta.tsv     each foundation contract case: whether its recorded
                observation reproduces at the target, and whether its
                origin still exists there

tests.tsv, api.tsv and xsht.tsv need an xsht built at the target: pass it
with --xsht, and the events of a macOS run of the whole native suite
(`xsht test --events-jsonl EVENTS`) with --macos-events. That run is also
summarized in ../reference/macos-arm64.json. delta.tsv
needs the output of `XSH_ORACLE_REVISION=TARGET scripts/xsh-oracle.sh check`
passed with --replay.

usage: zxsh-inventory.py [--xsht XSHT --macos-events EVENTS.jsonl] [--replay LOG]
example: python3 -I scripts/zxsh-inventory.py \\
             --xsht .work/tmp/xsh-oracle/rev-REV/target/aarch64-apple-darwin/verification/xsht \\
             --macos-events EVENTS.jsonl --replay ORACLE.log

Exit status: 0 on success, 1 when XSH output could not be read, 2 for usage.
"""

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
COMPAT = ROOT / 'apps' / 'zxsh' / 'compat'
OUT = COMPAT / 'inventory'
XSH_REPO = Path(os.environ.get('XSH_REPO', Path.home() / 'repos' / 'laputa-systems' / 'xsh'))

CATEGORIES = (
    ('core/lib/', 'core-lib'),
    ('core/tests/', 'core-test'),
    ('core/', 'core-command'),
    ('docs/snippets/', 'snippet'),
    ('tests/fixtures/', 'fixture'),
    ('tests/', 'test'),
    ('stdlib/', 'stdlib'),
    ('showcase/', 'showcase'),
    ('examples/', 'example'),
    ('dev/', 'dev'),
    ('bench/', 'bench'),
    ('formal/', 'formal'),
    ('crates/', 'crate-fixture'),
    ('tools/', 'tool'),
)


def git(*args: str) -> str:
    return subprocess.run(['git', '-C', str(XSH_REPO), *args], capture_output=True, text=True, check=True).stdout


def category(path: str) -> str:
    for prefix, name in CATEGORIES:
        if path.startswith(prefix):
            if name == 'core-command' and '/' in path[len(prefix):]:
                return 'core-other'
            return name
    return 'other'


def write(name: str, header: str, rows: list[str]) -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    text = header + '\n' + ''.join(row + '\n' for row in sorted(set(rows)))
    (OUT / name).write_text(text, encoding='utf-8')
    print(f'zxsh-inventory: {name}: {len(set(rows))} rows')


def source_inventory(target: str) -> None:
    paths = [p for p in git('ls-tree', '-r', '--name-only', target).splitlines() if p.endswith('.xsh')]
    files = []
    snippets = []
    for path in paths:
        text = git('show', f'{target}:{path}')
        first = text.split('\n', 1)[0]
        platform = first.removeprefix('# platform: ').strip() if first.startswith('# platform: ') else 'any'
        files.append(f'{path}\t{category(path)}\t{platform}')
        if path.startswith('docs/snippets/'):
            numbered = path.split('/')[2] in ('tour', 'spec', 'guide')
            if '/rejected/' in path:
                kind = 'rejected'
            elif numbered and not re.match(r'\d', Path(path).name):
                kind = 'support'
            else:
                kind = 'example'
            codes = ','.join(sorted(set(re.findall(r'# error: ([a-z0-9.-]+)', text)))) or '-'
            snippets.append(f'{path}\t{kind}\t{codes}')
    write('files.tsv', 'path\tcategory\tplatform', files)
    write('snippets.tsv', 'path\tkind\texpected_codes', snippets)

    aliases = json.loads(git('show', f'{target}:core/aliases.json'))['aliases']
    core = [f'{Path(p).stem}\t{p}\t-' for p in paths if category(p) == 'core-command']
    core += [f'{a["name"]}\tcore/{a["target"]}.xsh\t{a["target"]}' for a in aliases]
    write('core.tsv', 'name\tpath\talias_of', core)


def names_inventory(target: str, summary: dict) -> None:
    names: set[str] = set()
    for module in summary['modules']:
        names.add(module['name'])
        names.update(f['name'] for f in module['functions'])
    for key in ('method_receivers', 'records'):
        for item in summary.get(key, []):
            names.add(item['name'] if isinstance(item, dict) else item)
            if isinstance(item, dict):
                names.update(m['name'] for m in item.get('methods', []))
    registry = git('show', f'{target}:crates/xsh-registry/src/lib.rs') + git('show', f'{target}:crates/xsh-registry/src/reference.rs')
    for block in re.findall(r'pub const (?:CORE_BUILTIN_SYMBOLS|FIXED_SEMANTIC_SYMBOLS|STREAM_STAGES): &\[&str\] =\s*&\[(.*?)\];', registry, flags=re.DOTALL):
        names.update(re.findall(r'"([^"]+)"', block))
    calls = git('show', f'{target}:src/sema/check/call.rs')
    for arm in re.findall(r'^ {12}("[A-Za-z_]\w*"(?: \| "[A-Za-z_]\w*")*) =>', calls, flags=re.MULTILINE):
        names.update(re.findall(r'"([^"]+)"', arm))
    identifiers = sorted(n for n in names if re.fullmatch(r'[A-Za-z_]\w*', n))
    path = ROOT / 'apps' / 'zxsh' / 'src' / 'xsh_names.txt'
    header = f'# Generated by scripts/zxsh-inventory.py from XSH {target}.\n'
    path.write_text(header + ''.join(f'{n}\n' for n in identifiers), encoding='utf-8')
    print(f'zxsh-inventory: xsh_names.txt: {len(identifiers)} names')


def macos_outcomes(events: Path, revision: str) -> dict[str, str]:
    """Per-test outcomes of one complete macOS run, and its summary record."""
    outcomes: dict[str, str] = {}
    finished: dict | None = None
    for line in events.read_text(encoding='utf-8').splitlines():
        event = json.loads(line)
        if event['event'] == 'case_finished':
            reason = event.get('reason') or {}
            detail = ' '.join(str(reason.get('detail', '')).split())[:200]
            outcomes[event['case_id']] = event['outcome'] + (f': {detail}' if detail and event['outcome'] != 'passed' else '')
        elif event['event'] == 'run_finished':
            finished = event
    if finished is None or finished['completed'] != finished['selected']:
        raise SystemExit(f'zxsh-inventory: {events} is not a complete run')
    record = {
        'revision': revision,
        'host': 'macOS 27.2 arm64',
        'command': 'xsht test --events-jsonl EVENTS (verification profile, from the repository root)',
        'selected': finished['selected'],
        'counts': finished['counts'],
    }
    reference = COMPAT / 'reference'
    reference.mkdir(parents=True, exist_ok=True)
    (reference / 'macos-arm64.json').write_text(json.dumps(record, indent=2, sort_keys=True) + '\n', encoding='utf-8')
    return outcomes


def tool_inventory(xsht: Path, events: Path, revision: str, worktree: Path) -> None:
    env = {**os.environ, 'TMPDIR': str(ROOT / '.work' / 'tmp')}
    listed = subprocess.run([str(xsht), 'test', '--list-json'], cwd=worktree, capture_output=True, text=True, check=True, env=env)
    ids = json.loads(listed.stdout)
    outcomes = macos_outcomes(events, revision)
    write('tests.tsv', 'id\tmacos_arm64', [f'{i.replace(chr(9), " ")}\t{outcomes.get(i, "not-recorded")}' for i in ids])

    api = subprocess.run([str(xsht), 'api', 'summary', '--format', 'jsonl'], cwd=worktree, capture_output=True, text=True, check=True, env=env)
    summary = json.loads(api.stdout)
    items = [f'module\t{m["name"]}' for m in summary['modules']]
    items += [f'function\t{m["name"]}.{f["name"]}' for m in summary['modules'] for f in m['functions']]
    for group in summary.get('language_groups', []):
        items += [f'language:{group["name"]}\t{item}' for item in group['items']]
    write('api.tsv', 'kind\titem', items)
    names_inventory(worktree_target(worktree), summary)

    helped = subprocess.run([str(xsht), '--help'], cwd=worktree, capture_output=True, text=True, check=True, env=env)
    commands = re.findall(r'^([a-z][a-z-]*) \u2014 ', helped.stdout, flags=re.MULTILINE)
    write('xsht.tsv', 'subcommand', commands)


def origin_present(origin: str, target: str, native_ids: set[str]) -> str:
    """Whether every part of a registry origin exists at the target:
    `present`, `moved` (a part no longer exists there), or `external`."""
    parts = [part for part in re.split(r'\+\+?', origin) if part]
    states = []
    for part in parts:
        part = re.sub(r'^xsh@[0-9a-f]+:', '', part)
        if part.startswith(('xsh@', 'xsh-')) or '@' in part.split('/')[0] or re.match(r'[a-z-]+-[0-9.]+/', part):
            states.append('external')
            continue
        path, _, item = part.partition('::')
        if part in native_ids:
            states.append('present')
            continue
        shown = subprocess.run(['git', '-C', str(XSH_REPO), 'show', f'{target}:{path}'], capture_output=True, text=True, check=False)
        if shown.returncode != 0:
            states.append('moved')
            continue
        leaf = item.split('::')[-1] if item else ''
        states.append('present' if not leaf or leaf in shown.stdout else 'moved')
    if 'moved' in states:
        return 'moved'
    return 'present' if 'present' in states else 'external'


def delta_inventory(target: str, replay: Path, native_ids: set[str]) -> None:
    verdicts: dict[str, str] = {}
    for line in replay.read_text(encoding='utf-8').splitlines():
        if line.startswith('ok '):
            verdicts[line[3:]] = 'reproduces'
        elif line.startswith('MISMATCH '):
            verdicts[line[9:]] = 'differs'
    rows = []
    registry = ROOT / 'tests' / 'xsh-contract' / 'registry.tsv'
    for line in registry.read_text(encoding='utf-8').splitlines():
        case, origin = line.split('\t')[:2]
        # xsh-oracle.sh names a case by its library and final directory.
        key = case.split('/')[0] + '/' + case.split('/')[-1]
        rows.append(f'{case}\t{verdicts.get(key, "not-replayed")}\t{origin_present(origin, target, native_ids)}\t{origin}')
    write('delta.tsv', 'case\tat_target\torigin_at_target\torigin', rows)


def worktree_target(worktree: Path) -> str:
    return subprocess.run(['git', '-C', str(worktree), 'rev-parse', 'HEAD'], capture_output=True, text=True, check=True).stdout.strip()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--xsht', type=Path, help='xsht built at the target')
    parser.add_argument('--macos-events', type=Path, help='events of a complete macOS native-suite run')
    parser.add_argument('--macos-revision', help='the XSH revision that run tested (default: the target)')
    parser.add_argument('--replay', type=Path, help='xsh-oracle.sh check output at the target')
    options = parser.parse_args()
    if (options.xsht is None) != (options.macos_events is None):
        parser.error('--xsht and --macos-events go together')
    target = json.loads((COMPAT / 'pins.json').read_text(encoding='utf-8'))['target']
    try:
        source_inventory(target)
        if options.xsht is not None:
            top = subprocess.run(['git', '-C', str(options.xsht.resolve().parent), 'rev-parse', '--show-toplevel'],
                                 capture_output=True, text=True, check=True)
            worktree = Path(top.stdout.strip())
            head = subprocess.run(['git', '-C', str(worktree), 'rev-parse', 'HEAD'], capture_output=True, text=True, check=True).stdout.strip()
            if head != target:
                print(f'zxsh-inventory: {options.xsht} is from {head}, not the target {target}', file=sys.stderr)
                return 2
            tool_inventory(options.xsht.resolve(), options.macos_events, options.macos_revision or target, worktree)
        if options.replay is not None:
            ids_path = OUT / 'tests.tsv'
            native = {line.split('\t')[0] for line in ids_path.read_text(encoding='utf-8').splitlines()[1:]} if ids_path.exists() else set()
            delta_inventory(target, options.replay, native)
    except subprocess.CalledProcessError as error:
        print(f'zxsh-inventory: {" ".join(error.cmd)} failed: {error.stderr}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
