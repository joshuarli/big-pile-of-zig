#!/usr/bin/env python3
"""Export consumer packages with their production build logic intact."""

import json
import os
import re
import shutil
import signal
import sys
import tempfile
import uuid
from dataclasses import dataclass
from pathlib import Path
from typing import TypedDict

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / 'zig-out' / 'export'
C_TRANSLATION_SUPPORT = (ROOT / 'support' / 'c-translation').resolve()

EXTRA_INPUTS = {
    'compress': ('donor/aegis/src',),
    'dirs': ('known-folders.zig',),
    'encoding': ('gen',),
    'patch': ('aegis.zig',),
    'posix-regex': ('include', 'vendor/musl-regex'),
    'regex': (
        'deps/aegis/src',
        'deps/ladar/src',
        'deps/xenoglyph/src',
        'donor/src',
    ),
    'tls': (
        'include',
        'integrations/tls-nonblocking/src',
        'integrations/tls-std/src',
        'integrations/tls-ktls/src',
    ),
    'tracy': ('vendor/tracy',),
    'utf': ('build/pools.zig',),
    'walk': ('include',),
    'zxsh': ('compat/inventory/api.tsv',),
}

DONOR_ROOTS = ('donor', 'deps', 'tb-donor')
NOTICE_FILES = {'README.md', 'THIRD_PARTY.md'}
NOTICE_PREFIXES = ('LICENSE', 'NOTICE', 'THIRD_PARTY', 'COPYING')
CACHE_NAMES = {'.zig-cache', 'zig-cache', 'zig-out', '.zig-out', '__pycache__'}

class ExportInterrupted(Exception):
    def __init__(self, signum: int):
        super().__init__(signum)
        self.signum = signum


def raise_interrupted(signum: int, _frame: object) -> None:
    raise ExportInterrupted(signum)

@dataclass(frozen=True)
class Token:
    kind: str
    value: str
    start: int
    end: int

@dataclass(frozen=True)
class DependencySpan:
    key: str
    open: int
    close: int

@dataclass(frozen=True)
class DependencyFields:
    path: Token | None
    url: Token | None
    hash: Token | None
    lazy: bool

@dataclass(frozen=True)
class DependencyEntry:
    key: str
    open: int
    close: int
    path: Token | None
    url: Token | None
    hash: Token | None
    lazy: bool

class LocalDependencyManifest(TypedDict):
    path: str
    lazy: bool

class RemoteDependencyManifest(TypedDict):
    url: str
    hash: str
    lazy: bool

DependencyManifest = LocalDependencyManifest | RemoteDependencyManifest

class ExportResult(TypedDict):
    dependencies: dict[str, DependencyManifest]
    paths: list[str]
    files: int
    bytes: int

def tokenize(text: str, zon_path: Path) -> list[Token]:
    tokens = []
    i = 0
    while i < len(text):
        c = text[i]
        if c.isspace():
            i += 1
            continue
        if text.startswith('//', i):
            end = text.find('\n', i)
            i = len(text) if end == -1 else end + 1
            continue
        if c == '"':
            start = i
            i += 1
            value = []
            while i < len(text):
                if text[i] == '"':
                    i += 1
                    break
                if text[i] != '\\':
                    value.append(text[i])
                    i += 1
                    continue
                if i + 1 >= len(text):
                    raise ValueError(f'unterminated escape in {zon_path}')
                escape = text[i + 1]
                escapes = {'n': '\n', 'r': '\r', 't': '\t', '\\': '\\', '"': '"', '0': '\0'}
                if escape not in escapes:
                    raise ValueError(f'unsupported string escape \\{escape} in {zon_path}')
                value.append(escapes[escape])
                i += 2
            else:
                raise ValueError(f'unterminated string in {zon_path}')
            tokens.append(Token('string', ''.join(value), start, i))
            continue
        if c in '{},=':
            tokens.append(Token(c, c, i, i + 1))
            i += 1
            continue
        start = i
        while i < len(text) and not text[i].isspace() and text[i] not in '{},="':
            if text.startswith('//', i):
                break
            i += 1
        if start == i:
            raise ValueError(f'cannot tokenize {zon_path} at byte {i}')
        tokens.append(Token('atom', text[start:i], start, i))
    return tokens

def brace_pairs(tokens: list[Token]) -> dict[int, int]:
    stack = []
    pairs: dict[int, int] = {}
    for index, token in enumerate(tokens):
        if token.kind == '{':
            stack.append(index)
        elif token.kind == '}':
            if not stack:
                raise ValueError('unbalanced closing brace')
            open_index = stack.pop()
            pairs[open_index] = index
    if stack:
        raise ValueError('unbalanced opening brace')
    return pairs

def value_object(tokens: list[Token], index: int) -> tuple[int, int]:
    if tokens[index].kind != '=':
        raise ValueError(f'expected =, got {tokens[index].value}')
    index += 1
    start = index
    if tokens[index].kind == 'atom' and tokens[index].value == '.':
        index += 1
    if tokens[index].kind != '{':
        raise ValueError(f'expected object, got {tokens[index].value}')
    return start, index

def top_level_object(tokens: list[Token], pairs: dict[int, int], field: str) -> tuple[int, int, int] | None:
    root_open = next(index for index, token in enumerate(tokens) if token.kind == '{')
    root_close = pairs[root_open]
    depth = 0
    index = root_open + 1
    while index < root_close:
        token = tokens[index]
        if depth == 0 and token.kind == 'atom' and token.value == f'.{field}':
            value_start, open_index = value_object(tokens, index + 1)
            close_index = pairs[open_index]
            return tokens[value_start].start, open_index, close_index
        if token.kind == '{':
            depth += 1
        elif token.kind == '}':
            depth -= 1
        index += 1
    return None

def dependency_entries(tokens: list[Token], pairs: dict[int, int], open_index: int) -> list[DependencySpan]:
    close_index = pairs[open_index]
    entries: list[DependencySpan] = []
    depth = 0
    index = open_index + 1
    while index < close_index:
        token = tokens[index]
        if depth == 0 and token.kind == 'atom' and token.value.startswith('.') and len(token.value) > 1:
            if index + 1 >= close_index or tokens[index + 1].kind != '=':
                raise ValueError(f'expected dependency assignment after {token.value}')
            _, entry_open = value_object(tokens, index + 1)
            entry_close = pairs[entry_open]
            entries.append(DependencySpan(
                key=token.value[1:],
                open=entry_open,
                close=entry_close,
            ))
            index = entry_close + 1
            continue
        if token.kind == '{':
            depth += 1
        elif token.kind == '}':
            depth -= 1
        index += 1
    return entries

def entry_fields(tokens: list[Token], pairs: dict[int, int], entry: DependencySpan) -> DependencyFields:
    path_token = None
    url_token = None
    hash_token = None
    lazy = False
    depth = 0
    index = entry.open + 1
    close_index = entry.close
    while index < close_index:
        token = tokens[index]
        if depth == 0 and token.kind == 'atom' and token.value in {'.path', '.url', '.hash', '.lazy'}:
            if tokens[index + 1].kind != '=':
                raise ValueError(f'expected assignment after {token.value}')
            value = tokens[index + 2]
            if token.value == '.path':
                if value.kind != 'string':
                    raise ValueError('dependency path is not a string')
                path_token = value
            elif token.value == '.url':
                if value.kind != 'string':
                    raise ValueError('dependency url is not a string')
                url_token = value
            elif token.value == '.hash':
                if value.kind != 'string':
                    raise ValueError('dependency hash is not a string')
                hash_token = value
            elif value.kind == 'atom' and value.value == 'true':
                lazy = True
        if token.kind == '{':
            depth += 1
        elif token.kind == '}':
            depth -= 1
        index += 1
    return DependencyFields(path=path_token, url=url_token, hash=hash_token, lazy=lazy)

def parse_manifest(zon_path: Path) -> tuple[str, list[Token], dict[int, int], list[DependencyEntry], tuple[int, int, int]]:
    text = zon_path.read_text(encoding='utf-8')
    tokens = tokenize(text, zon_path)
    pairs = brace_pairs(tokens)
    dependencies_location = top_level_object(tokens, pairs, 'dependencies')
    paths_location = top_level_object(tokens, pairs, 'paths')
    if dependencies_location is None:
        raise ValueError(f'missing dependencies object: {zon_path}')
    if paths_location is None:
        raise ValueError(f'missing paths object: {zon_path}')
    entries: list[DependencyEntry] = []
    for entry in dependency_entries(tokens, pairs, dependencies_location[1]):
        fields = entry_fields(tokens, pairs, entry)
        if fields.path is None:
            # Only the isolated experimental translator may carry an external,
            # lazy, immutable dependency. No production remote edge is admitted.
            if (zon_path.parent.resolve() != C_TRANSLATION_SUPPORT or entry.key != 'translate_c'
                    or not fields.lazy or fields.url is None or fields.hash is None
                    or re.fullmatch(r'https://codeberg\.org/ziglang/translate-c/archive/[0-9a-f]{40}\.tar\.gz', fields.url.value) is None
                    or re.fullmatch(r'translate_c-[0-9A-Za-z.\-]+-[A-Za-z0-9_\-]{44}', fields.hash.value) is None):
                raise ValueError(f'dependency {entry.key} is not an admitted pinned lazy translator: {zon_path}')
        elif fields.url is not None or fields.hash is not None:
            raise ValueError(f'mixed local/remote dependency {entry.key}: {zon_path}')
        entries.append(DependencyEntry(
            key=entry.key,
            open=entry.open,
            close=entry.close,
            path=fields.path,
            url=fields.url,
            hash=fields.hash,
            lazy=fields.lazy,
        ))
    return text, tokens, pairs, entries, paths_location

VENDOR_PACKAGES = tuple((ROOT / 'vendor' / name).resolve() for name in ('zio', 'sqlite3'))

def rewritten_path(pkg: Path, raw_path: str, lazy: bool, zon_path: Path) -> str:
    source = (pkg / raw_path).resolve()
    libs = (ROOT / 'libs').resolve()
    if source.parent == libs or source in VENDOR_PACKAGES or source == C_TRANSLATION_SUPPORT:
        return f'../{source.name}'
    if not lazy:
        raise ValueError(f'production dependency escapes libs/: {zon_path}: {raw_path}')
    return f'../{source.name}'

def zon_string(value: str) -> str:
    return '"' + value.replace('\\', '\\\\').replace('"', '\\"') + '"'

def reject_symlinks(source: Path) -> None:
    if source.is_symlink():
        raise ValueError(f'package input is a symlink: {source}')
    if not source.is_dir():
        return
    for path in source.rglob('*'):
        if path.is_symlink():
            raise ValueError(f'package input is a symlink: {path}')


def copy_input(source: Path, destination: Path) -> None:
    reject_symlinks(source)
    if source.is_dir():
        shutil.copytree(
            source,
            destination,
            ignore=lambda _, names: [name for name in names if name in CACHE_NAMES],
        )
    elif source.is_file():
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, destination)
    else:
        raise ValueError(f'missing production input: {source}')

def notice_names(pkg: Path) -> list[str]:
    names = []
    for source in pkg.iterdir():
        if not source.is_file():
            continue
        if source.name in NOTICE_FILES or source.name.startswith('LICENSE'):
            names.append(source.name)
    return sorted(names)

def is_notice(name: str) -> bool:
    return name.startswith(NOTICE_PREFIXES)

def donor_notices(pkg: Path) -> list[str]:
    names = []
    for root in DONOR_ROOTS:
        base = pkg / root
        if not base.is_dir():
            continue
        for snapshot in base.iterdir():
            if snapshot.is_file():
                if is_notice(snapshot.name):
                    names.append(snapshot.relative_to(pkg).as_posix())
                continue
            if not snapshot.is_dir():
                continue
            if is_notice(snapshot.name):
                for notice in snapshot.iterdir():
                    if notice.is_file():
                        names.append(notice.relative_to(pkg).as_posix())
                continue
            for notice in snapshot.iterdir():
                if notice.is_file() and is_notice(notice.name):
                    names.append(notice.relative_to(pkg).as_posix())
    return sorted(set(names))

def export_package(pkg: Path, out: Path) -> ExportResult:
    zon_path = pkg / 'build.zig.zon'
    text, tokens, _, entries, paths_location = parse_manifest(zon_path)
    copied = {'build.zig', 'build.zig.zon', 'src'}
    copied.update(EXTRA_INPUTS.get(pkg.name, ()))
    copied.update(notice_names(pkg))
    copied.update(donor_notices(pkg))

    dest = out / pkg.name
    dest.mkdir(parents=True)
    for relative in sorted(copied - {'build.zig.zon'}):
        copy_input(pkg / relative, dest / relative)

    replacements: list[tuple[int, int, str]] = []
    dependency_manifest: dict[str, DependencyManifest] = {}
    for entry in entries:
        path_token = entry.path
        if path_token is None:
            if entry.url is None or entry.hash is None or not entry.lazy:
                raise ValueError(f'incomplete translator dependency: {zon_path}')
            dependency_manifest[entry.key] = {
                'url': entry.url.value,
                'hash': entry.hash.value,
                'lazy': True,
            }
            continue
        rewritten = rewritten_path(pkg, path_token.value, entry.lazy, zon_path)
        replacements.append((path_token.start, path_token.end, zon_string(rewritten)))
        dependency_manifest[entry.key] = {
            'path': rewritten,
            'lazy': entry.lazy,
        }

    paths_start, paths_open, paths_close = paths_location
    path_lines = '.{\n' + ''.join(f'        {zon_string(path)},\n' for path in sorted(copied)) + '    }'
    replacements.append((paths_start, tokens[paths_close].end, path_lines))
    for start, end, replacement in sorted(replacements, reverse=True):
        text = text[:start] + replacement + text[end:]
    (dest / 'build.zig.zon').write_text(text, encoding='utf-8')

    files = sorted(path for path in dest.rglob('*') if path.is_file())
    return {
        'dependencies': dependency_manifest,
        'paths': sorted(copied),
        'files': len(files),
        'bytes': sum(path.stat().st_size for path in files),
    }

def build_export_tree(out: Path, packages: list[Path]) -> None:
    manifest: dict[str, ExportResult] = {}
    for pkg in packages:
        manifest[pkg.name] = export_package(pkg, out)
    (out / 'manifest.json').write_text(json.dumps(manifest, indent=2, sort_keys=True) + '\n', encoding='utf-8')
    validate_export_tree(out, packages)


def validate_export_tree(out: Path, packages: list[Path]) -> None:
    for pkg in packages:
        for name in ('build.zig', 'build.zig.zon'):
            if not (out / pkg.name / name).is_file():
                raise RuntimeError(f'incomplete export package: {out / pkg.name / name}')
    if not (out / 'manifest.json').is_file():
        raise RuntimeError(f'incomplete export manifest: {out / "manifest.json"}')


def report_cleanup_failure(path: Path, error: OSError) -> None:
    print(f'export: could not remove {path}: {error}', file=sys.stderr)


def cleanup_tree(path: Path) -> None:
    try:
        shutil.rmtree(path)
    except OSError as error:
        report_cleanup_failure(path, error)


def publish_export(out: Path, packages: list[Path]) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    temp = Path(tempfile.mkdtemp(prefix=f'.{out.name}.tmp-', dir=out.parent))
    backup: Path | None = None
    published = False
    try:
        try:
            build_export_tree(temp, packages)
            if out.exists():
                backup = out.with_name(f'.{out.name}.backup-{uuid.uuid4().hex}')
                os.replace(out, backup)
            os.replace(temp, out)
            published = True
        except BaseException:
            if backup is not None and backup.exists() and not out.exists():
                try:
                    os.replace(backup, out)
                except OSError as error:
                    print(f'export: could not restore {backup} to {out}: {error}', file=sys.stderr)
            raise
    finally:
        if temp.exists():
            cleanup_tree(temp)
        if published and backup is not None and backup.exists():
            cleanup_tree(backup)


def main(out: Path = OUT) -> None:
    # A gate snapshot that consumes only libraries leaves apps/ out.
    apps = ROOT / 'apps'
    candidates = (*(ROOT / 'libs').iterdir(), *(apps.iterdir() if apps.is_dir() else ()), *VENDOR_PACKAGES, C_TRANSLATION_SUPPORT)
    packages = sorted(path for path in candidates if (path / 'build.zig.zon').is_file())
    publish_export(out, packages)
    print(f'exported {len(packages)} packages to {out.relative_to(ROOT)}')

def cli() -> None:
    signums = (signal.SIGINT, signal.SIGTERM)
    previous = {signum: signal.getsignal(signum) for signum in signums}
    for signum in signums:
        signal.signal(signum, raise_interrupted)
    try:
        try:
            main()
        except ExportInterrupted as interruption:
            name = signal.Signals(interruption.signum).name
            print(f'export: interrupted by {name}', file=sys.stderr)
            signal.signal(interruption.signum, signal.SIG_DFL)
            os.kill(os.getpid(), interruption.signum)
            raise SystemExit(128 + interruption.signum)
    finally:
        for signum, handler in previous.items():
            if signal.getsignal(signum) is raise_interrupted:
                signal.signal(signum, handler)


if __name__ == '__main__':
    cli()
