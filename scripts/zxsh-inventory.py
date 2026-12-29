#!/usr/bin/env python3
"""Inventory the zxsh compatibility target into apps/zxsh/compat/inventory/.

Reads Rust XSH at the target revision in apps/zxsh/compat/pins.json and
writes, sorted and tab-separated:

  files.tsv     every .xsh file: path, category, platform marker
  core.tsv      core commands: name, path, alias target or "-"
  snippets.tsv  documentation snippets: path, kind, expected diagnostic codes
  PLATFORM/REVISION/tests.tsv and reference.json
                native test ids, recorded outcomes and reference identity,
                including the helper hash (required for Linux) and build
                provenance (required for Linux)
  api.jsonl     canonical API metadata, one item per line by id: every
                module, module function, receiver method, standard record
                and language item from `xsht api --details full`
                (signatures, effects, contracts), builtin enums by their
                registry names, and from the registry source the error
                families (fields, variants, facets) and managed-resource
                rules the API export does not carry
  api.tsv       derived view of api.jsonl: kind, id, one signature per row,
                effects
  xsht.tsv      xsht subcommands from `xsht --help`
  ../../src/xsh_modules.txt
                the standard module names, which `use` accepts without a file
  ../../src/xsh_names.txt
                every name XSH defines: API modules, functions, methods,
                records and enums from `xsht api summary`, plus the
                registry's builtin symbol and stream-stage lists and the
                checker's builtin calls; zxsh reports a call to one of these
                as unsupported rather than unresolved
  PLATFORM/REVISION/delta.tsv
                each foundation contract case: whether its recorded
                observation reproduces at the target, and whether its
                origin still exists there

api.jsonl, api.tsv and xsht.tsv need an xsht built at the target: pass it
with --xsht. The target-scoped native inventory also needs the events of
the whole suite (`xsht test --events-jsonl EVENTS`), passed with
--linux-events or --macos-events on the corresponding native host. Linux
native receipts also require --reference-provenance, a JSON object naming
the target revision and recording the build and toolchain environment. delta.tsv
needs the output of `XSH_ORACLE_REVISION=TARGET scripts/xsh-oracle.sh check`
passed with --replay.

usage: zxsh-inventory.py --compare-events FIRST.jsonl SECOND.jsonl
       zxsh-inventory.py [--target REVISION] [--xsht XSHT [--linux-events EVENTS.jsonl | --macos-events EVENTS.jsonl]
                          [--reference-provenance JSON]] [--replay LOG]
example: python3 -I scripts/zxsh-inventory.py \\
             --xsht .work/tmp/xsh-oracle/rev-REV/target/x86_64-unknown-linux-musl/verification/xsht \\
             --linux-events EVENTS.jsonl --reference-provenance PROVENANCE.json --replay ORACLE.log

Exit status: 0 on success, 1 when XSH output could not be read, 2 for usage.

To provision the Linux oracle without regenerating the inventory, set
XSH_REPO to the Rust checkout and run on the host before starting the fixture:
  python3 -I scripts/zxsh-inventory.py --restore-linux-reference
"""

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from collections import Counter
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from zxsh_native import DARWIN, LINUX, LINUX_TRIPLE, NativeScope, check_linux_scratch, host_platform, reference_worktree, sha256, verify_reference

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


def write(name: str, header: str, rows: list[str], *, directory: Path = OUT) -> None:
    directory.mkdir(parents=True, exist_ok=True)
    text = header + '\n' + ''.join(row + '\n' for row in sorted(set(rows)))
    (directory / name).write_text(text, encoding='utf-8')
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
    modules = sorted(m['name'] for m in summary['modules'])
    module_file = ROOT / 'apps' / 'zxsh' / 'src' / 'xsh_modules.txt'
    module_file.write_text(f'# Generated by scripts/zxsh-inventory.py from XSH {target}.\n' + ''.join(f'{m}\n' for m in modules), encoding='utf-8')
    print(f'zxsh-inventory: xsh_modules.txt: {len(modules)} standard modules')
    identifiers = sorted(n for n in names if re.fullmatch(r'[A-Za-z_]\w*', n))
    path = ROOT / 'apps' / 'zxsh' / 'src' / 'xsh_names.txt'
    header = f'# Generated by scripts/zxsh-inventory.py from XSH {target}.\n'
    path.write_text(header + ''.join(f'{n}\n' for n in identifiers), encoding='utf-8')
    print(f'zxsh-inventory: xsh_names.txt: {len(identifiers)} names')


def native_outcomes(events: Path) -> tuple[dict[str, str], dict]:
    """The outcome of every case of a complete run, with its reason, and the
    run's last event."""
    outcomes: dict[str, str] = {}
    labels: Counter[str] = Counter()
    ledger = [json.loads(line) for line in events.read_text(encoding='utf-8').splitlines()]
    if not ledger or ledger[0]['event'] != 'run_started' or ledger[-1]['event'] != 'run_finished':
        raise ValueError(f'{events} is not a complete run')
    started, finished = ledger[0], ledger[-1]
    for event in ledger[1:-1]:
        if event['run_id'] != started['run_id'] or event['event'] not in ('case_started', 'case_finished'):
            raise ValueError(f'{events} mixes native runs')
        if event['event'] == 'case_finished':
            reason = event.get('reason') or {}
            detail = str(reason.get('detail', ''))
            detail = re.sub(r"""(?<![^\s"'])/(?:[^/\s"']+/)*xsh-test-\d+-\d+-\d+-[^/\s"']+""", '<test-dir>', detail)
            detail = ' '.join(detail.split())[:200].rstrip()
            case_id, label = event['case_id'], event['outcome']
            if case_id in outcomes:
                raise ValueError(f'{events} repeats {case_id}')
            labels[label] += 1
            outcomes[case_id] = label + (f': {detail}' if detail and label != 'passed' else '')
    if (finished['run_id'] != started['run_id'] or set(started['selected']) != outcomes.keys()
            or finished['completed'] != len(outcomes) or finished['selected'] != len(outcomes)
            or labels != Counter(finished['counts']) or set(labels) - {'passed', 'failed', 'skipped', 'timed_out'}):
        raise ValueError(f'{events} is not a complete run')
    return outcomes, finished


def compare_events(first: Path, second: Path) -> int:
    """Prints each case on which two complete runs differ; the number of them."""
    (left, _), (right, finished) = native_outcomes(first), native_outcomes(second)
    differ = [case for case in sorted(left.keys() | right.keys()) if left.get(case) != right.get(case)]
    for case in differ:
        print(f'{case}\n  {left.get(case, "not selected")}\n  {right.get(case, "not selected")}')
    counts = ', '.join(f'{count} {label}' for label, count in finished['counts'].items() if count)
    print(f'zxsh-inventory: {len(left)} and {len(right)} cases ({counts}), {len(differ)} differ')
    return len(differ)


def native_inventory(xsht: Path, worktree: Path, events: Path, scope: NativeScope, provenance: dict | None = None) -> Path:
    listed = subprocess.run([str(xsht), 'test', '--list-json'], cwd=worktree, capture_output=True, text=True, check=True)
    ids = set(json.loads(listed.stdout))
    outcomes, finished = native_outcomes(events)
    if not ids or outcomes.keys() != ids:
        raise ValueError(f'{events} does not cover the full native inventory')
    record = {
        'platform': scope.platform,
        'revision': scope.revision,
        'command': 'xsht test --events-jsonl EVENTS (verification profile, from the repository root)',
        'events_sha256': sha256(events),
        'xsh_sha256': sha256(xsht.with_name('xsh')),
        'xsht_sha256': sha256(xsht),
        'selected': finished['selected'],
        'counts': finished['counts'],
    }
    helper = xsht.with_name('xsh-test-helper')
    if scope.platform == LINUX and not helper.is_file():
        raise ValueError(f'{helper} is missing')
    if helper.is_file():
        record['xsh_test_helper_sha256'] = sha256(helper)
    if provenance is not None:
        record['provenance'] = provenance
    tests = scope.path('inventory', 'tests.tsv')
    tests.parent.mkdir(parents=True, exist_ok=True)
    tests.write_text('id\toutcome\n' + ''.join(f'{i}\t{outcomes[i]}\n' for i in sorted(ids)), encoding='utf-8')
    record['tests_sha256'] = sha256(tests)
    scope.path('inventory', 'reference.json').write_text(json.dumps(record, indent=2, sort_keys=True) + '\n', encoding='utf-8')
    print(f'zxsh-inventory: {scope.platform} tests.tsv: {len(ids)} rows')
    return tests


def tool_inventory(xsht: Path, worktree: Path) -> None:
    env = {**os.environ, 'TMPDIR': str(ROOT / '.work' / 'tmp')}

    api = subprocess.run([str(xsht), 'api', 'summary', '--format', 'jsonl'], cwd=worktree, capture_output=True, text=True, check=True, env=env)
    summary = json.loads(api.stdout)
    target = worktree_target(worktree)
    api_inventory(xsht, worktree, env, summary, target)
    names_inventory(target, summary)

    helped = subprocess.run([str(xsht), '--help'], cwd=worktree, capture_output=True, text=True, check=True, env=env)
    commands = re.findall(r'^([a-z][a-z-]*) \u2014 ', helped.stdout, flags=re.MULTILINE)
    write('xsht.tsv', 'subcommand', commands)


# `xsht api summary` lists Path's methods under two display receivers; both
# query as `Path`.
RECEIVER_ALIASES = {'Path constructor': 'Path', 'Path methods': 'Path'}


def api_inventory(xsht: Path, worktree: Path, env: dict, summary: dict, target: str) -> None:
    """Writes api.jsonl, the canonical metadata, and api.tsv derived from it.
    Fails when the export and the summary disagree about an item."""
    selectors = []
    constructors = []
    for module in summary['modules']:
        selectors.append(f'module:{module["name"]}')
        selectors += [f'api:{module["name"]}.{f["name"]}' for f in module['functions']]
    for receiver in summary['method_receivers']:
        name = RECEIVER_ALIASES.get(receiver['name'], receiver['name'])
        for method in receiver['methods']:
            if method['name'].startswith('constructor -> '):
                constructors.append((name, method['name'].removeprefix('constructor -> ')))
            else:
                selectors.append(f'method:{name}.{method["name"]}')
    selectors += [f'record:{record}' for record in summary['records']]
    for group in summary['language_groups']:
        selectors += [f'language:{group["name"]}.{item}' for item in group['items']]
    enums_source = git('show', f'{target}:crates/xsh-registry/src/enums.rs')
    selectors += [f'enum:{name}' for name in builtin_enums(enums_source)]
    queried = subprocess.run([str(xsht), 'api', '--stdin', '--strict', '--format', 'jsonl', '--details', 'full'],
                             input='\n'.join(dict.fromkeys(selectors)), cwd=worktree, capture_output=True, text=True, check=True, env=env)
    items: dict[str, dict] = {}
    for line in queried.stdout.splitlines():
        for match in json.loads(line)['matches']:
            items[match['id']] = match
    for receiver, function in constructors:
        items[f'constructor.{receiver}.{function}'] = {'id': f'constructor.{receiver}.{function}', 'kind': 'constructor',
                                                       'receiver': receiver, 'function': function}
    for family in error_families(git('show', f'{target}:crates/xsh-registry/src/errors.rs')):
        items[family['id']] = family
    for rule in resource_rules(git('show', f'{target}:crates/xsh-registry/src/managed_resource.rs')):
        items[rule['id']] = rule
    kinds = {item['kind'] for item in items.values()}
    for required in ('module-function', 'method', 'record', 'enum', 'error-family', 'managed-resource'):
        if required not in kinds:
            raise SystemExit(f'zxsh-inventory: the API metadata has no {required} items')
    OUT.mkdir(parents=True, exist_ok=True)
    canonical = ''.join(json.dumps(items[key], sort_keys=True, ensure_ascii=False) + '\n' for key in sorted(items))
    (OUT / 'api.jsonl').write_text(canonical, encoding='utf-8')
    print(f'zxsh-inventory: api.jsonl: {len(items)} items')
    rows = []
    for item in items.values():
        effects = ','.join(item.get('effects', [])) or '-'
        signatures = item.get('signatures') or [derived_signature(item)]
        rows += [f'{item["kind"]}\t{item["id"]}\t{" ".join(signature.split())}\t{effects}' for signature in signatures]
    write('api.tsv', 'kind\tid\tsignature\teffects', rows)


def derived_signature(item: dict) -> str:
    """A one-line signature for an item the export gives none."""
    if item['kind'] == 'enum':
        return ' | '.join(variant['name'] for variant in item['variants'])
    if item['kind'] == 'error-family':
        fields = ', '.join(f'{f["name"]}: {f["type"]}' for f in item['fields'])
        return f'{item["name"]} {{{fields}}} variants ' + ' | '.join(v['name'] for v in item['variants'])
    if item['kind'] == 'managed-resource':
        return f'{item["name"]}: {item["resource_kind"]}, consumed by {", ".join(item["consuming"])}; repeat {item["repeat"]}; ' \
               f'scope release {item["scope_release"]}; with release {item["with_release"] or "-"}'
    if item['kind'] == 'constructor':
        return f'{item["receiver"]} <- {item["function"]}'
    return '-'


def builtin_enums(source: str) -> list[str]:
    """The registry names of the builtin enums in enums.rs."""
    constants = dict(re.findall(r'pub const ([A-Z_]+): &str = "([^"]+)";', source))
    table = source[source.index('static BUILTIN_ENUMS'):]
    names = [constants[name] for name in re.findall(r'BuiltinEnum \{\s*name: ([A-Z_]+),', table)]
    if not names:
        raise SystemExit('zxsh-inventory: no builtin enums found in enums.rs')
    return names


def error_families(source: str) -> list[dict]:
    """Every `ErrorFamily { name, fields, variants }` constructed in errors.rs,
    with its variants' facets. Whitespace is normalized first, since rustfmt
    writes a short literal on one line and a long one across several."""
    flat = ' '.join(source.split())
    def variants_of(body: str) -> list[dict]:
        return [{'name': v, 'facets': re.findall(r'ErrorFacet::(\w+)', facets)}
                for v, facets in re.findall(r'ErrorVariant \{ name: "(\w+)", facets: &\[([^\]]*)\],? \}', body)]

    variant_tables = {name: variants_of(body) for name, body in re.findall(r'pub const ([A-Z_]+): &\[ErrorVariant\] = &\[(.*?)\];', flat)}
    families = []
    pattern = r'ErrorFamily \{ name: "(\w+)", fields: vec!\[([^\]]*)\],? variants: (?:([A-Z_]+)|&\[((?:ErrorVariant \{[^}]*\},? ?)+)\]),'
    for name, fields, table, inline in re.findall(pattern, flat):
        families.append({
            'id': f'error.{name}',
            'kind': 'error-family',
            'name': name,
            'fields': [{'name': f, 'type': t.strip()} for f, t in re.findall(r'ErrorField \{ name: "(\w+)", ty: (.*?),? \}', fields)],
            'variants': variant_tables[table] if table else variants_of(inline),
            'source': 'crates/xsh-registry/src/errors.rs',
        })
    declared = len(re.findall(r'-> ErrorFamily \{', flat))
    if not families or len(families) != declared:
        raise SystemExit(f'zxsh-inventory: parsed {len(families)} of {declared} error families in errors.rs')
    return families


def resource_rules(source: str) -> list[dict]:
    """The rows of the `resource_table!` in managed_resource.rs."""
    table = source[source.index('resource_table! {'):]
    rules = []
    for name, body in re.findall(r'^    (\w+) => \(Type::[^,]*(?:\([^)]*\))?, ResourceRule \{(.*?)^    \}\),', table,
                                 flags=re.DOTALL | re.MULTILINE):
        field = lambda key: re.search(rf'{key}: (.*?),\n', body).group(1)
        rules.append({
            'id': f'resource.{name}',
            'kind': 'managed-resource',
            'name': name,
            'resource_kind': field('kind').removeprefix('ResourceKind::'),
            'consuming': re.findall(r'ResourceConsumption::(\w+(?:\(RuntimeOp::\w+\))?)', body),
            'repeat': field('repeat').removeprefix('ResourceRepeat::'),
            'scope_release': field('scope_release').removeprefix('ResourceScopeRelease::'),
            'with_release': None if field('with_release') == 'None' else field('with_release').removeprefix('Some(RuntimeOp::').removesuffix(')'),
            'source': 'crates/xsh-registry/src/managed_resource.rs',
        })
    if not rules:
        raise SystemExit('zxsh-inventory: no managed-resource rules found in managed_resource.rs')
    return rules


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


def delta_inventory(scope: NativeScope, replay: Path, native_ids: set[str]) -> None:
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
        rows.append(f'{case}\t{verdicts.get(key, "not-replayed")}\t{origin_present(origin, scope.revision, native_ids)}\t{origin}')
    write('delta.tsv', 'case\tat_target\torigin_at_target\torigin', rows,
          directory=scope.path('inventory', 'delta.tsv').parent)


def worktree_target(worktree: Path) -> str:
    return subprocess.run(['git', '-C', str(worktree), 'rev-parse', 'HEAD'], capture_output=True, text=True, check=True).stdout.strip()


def restore_linux_reference(scope: NativeScope, worktree: Path) -> None:
    scope.require_host()
    scope.load_inventory()
    receipt = scope.path('inventory', 'reference.json')
    tag = scope.reference_tag()
    if not worktree.exists():
        worktree.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(['git', '-C', str(XSH_REPO), 'worktree', 'add', '--detach', str(worktree), scope.revision], check=True)
    if worktree_target(worktree) != scope.revision or not (worktree / '.git').exists():
        raise ValueError(f'{worktree} is not the pinned XSH checkout')
    dest = worktree / 'target' / LINUX_TRIPLE / 'verification'
    if dest.resolve() != dest:
        raise ValueError(f'refusing linked reference directory {dest}')
    names = ('xsh', 'xsht', 'xsh-test-helper')
    if not all((dest / name).is_file() for name in names):
        dest.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=dest) as temporary:
            stage = Path(temporary)
            subprocess.run(['gh', 'release', 'download', tag, '--repo', 'joshuarli/big-pile-of-zig',
                            '--dir', temporary, *[arg for name in (*names, receipt.name) for arg in ('--pattern', name)]],
                           check=True)
            if (stage / receipt.name).read_bytes() != receipt.read_bytes():
                raise ValueError(f'{tag} does not match {receipt}')
            verify_reference(scope, stage / 'xsh')
            for name in names:
                target = dest / name
                if target.is_symlink() or (target.exists() and sha256(target) != sha256(stage / name)):
                    raise ValueError(f'refusing to replace {target}')
            for name in names:
                (stage / name).chmod(0o755)
                if not (dest / name).exists():
                    os.link(stage / name, dest / name)
    verify_reference(scope, dest / 'xsh')
    for name in names:
        if not os.access(dest / name, os.X_OK):
            raise ValueError(f'{dest / name} is not executable')
    reference_worktree(dest / 'xsht', scope)
    print(f'zxsh-inventory: verified {tag} in {dest}')


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--xsht', type=Path, help='xsht built at the target')
    parser.add_argument('--restore-linux-reference', action='store_true',
                        help='restore the exact Linux binaries from GitHub Releases with gh and verify against the local inventory')
    events = parser.add_mutually_exclusive_group()
    events.add_argument('--macos-events', type=Path, help='events of a complete native Darwin run at the target')
    events.add_argument('--linux-events', type=Path, help='events of a complete native Linux musl run at the target')
    parser.add_argument('--compare-events', type=Path, nargs=2, metavar=('FIRST', 'SECOND'),
                        help='compare two complete native runs and exit: 0 when every outcome and reason agrees, 1 otherwise')
    parser.add_argument('--target', metavar='REVISION',
                        help='write the native inventory of a revision that is being qualified, beside the pinned one, and nothing else')
    parser.add_argument('--replay', type=Path, help='xsh-oracle.sh check output at the target')
    parser.add_argument('--reference-provenance', type=Path,
                        help='JSON provenance of the native reference build; required with --linux-events')
    options = parser.parse_args()
    native_events = options.linux_events or options.macos_events
    if native_events is not None and options.xsht is None:
        parser.error('native events need --xsht')
    if options.linux_events is not None and options.reference_provenance is None:
        parser.error('--linux-events needs --reference-provenance')
    if options.target is not None and options.linux_events is None:
        parser.error('--target needs --linux-events')
    target = options.target or json.loads((COMPAT / 'pins.json').read_text(encoding='utf-8'))['target']
    try:
        if options.compare_events is not None:
            return int(compare_events(*options.compare_events) != 0)
        if options.restore_linux_reference:
            if any((options.xsht, options.replay, options.reference_provenance)):
                parser.error('--restore-linux-reference cannot regenerate inventory')
            scope = NativeScope(COMPAT, LINUX, target)
            restore_linux_reference(scope, ROOT / '.work' / 'tmp' / 'xsh-oracle' / scope.reference_tag())
            return 0
        provenance = None
        if options.reference_provenance is not None:
            provenance = json.loads(options.reference_provenance.read_text(encoding='utf-8'))
            if not isinstance(provenance, dict):
                raise ValueError(f'{options.reference_provenance} must contain a JSON object')
            for field in ('revision', 'build', 'toolchain', 'environment'):
                if not provenance.get(field):
                    raise ValueError(f'{options.reference_provenance} provenance is missing {field}')
            if provenance['revision'] != target:
                raise ValueError(f'{options.reference_provenance} names {provenance["revision"]}, not target {target}')
            if options.linux_events:
                check_linux_scratch(provenance['environment'])
        scope = None
        ids_path = None
        if options.xsht is not None:
            xsht = options.xsht.resolve()
            if native_events is not None:
                scope = NativeScope(COMPAT, LINUX if options.linux_events else DARWIN, target)
                if scope.historical:
                    raise ValueError('the historical Darwin inventory is read-only')
                worktree = reference_worktree(xsht, scope)
                ids_path = native_inventory(xsht, worktree, native_events, scope, provenance)
                if options.target is not None:
                    return 0
            else:
                worktree = Path(subprocess.check_output(
                    ['git', '-C', str(xsht.parent), 'rev-parse', '--show-toplevel'], text=True).strip())
                if worktree_target(worktree) != target:
                    raise ValueError(f'{xsht} is not from the target {target}')
            tool_inventory(xsht, worktree)
        source_inventory(target)
        if options.replay is not None:
            if scope is None:
                scope = NativeScope(COMPAT, host_platform(), target)
            if scope.historical:
                raise ValueError('the historical Darwin inventory is read-only')
            if ids_path is None:
                ids_path = scope.load_inventory()
            native = {line.split('\t')[0] for line in ids_path.read_text(encoding='utf-8').splitlines()[1:]}
            delta_inventory(scope, options.replay, native)
    except subprocess.CalledProcessError as error:
        print(f'zxsh-inventory: {" ".join(error.cmd)} failed: {error.stderr}', file=sys.stderr)
        return 1
    except (OSError, ValueError) as error:
        print(f'zxsh-inventory: {error}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
