#!/usr/bin/env python3
"""Build ZXSH or an ordinary standalone package in a private build slot."""

import argparse
import fcntl
import os
from pathlib import Path
import re
import stat
import sys
import tempfile
from typing import Never


C_SOURCES = tuple(map(Path, (
    'vendor/sqlite3/src', 'libs/datetime/src', 'libs/posix-regex/include',
    'libs/posix-regex/vendor/musl-regex', 'libs/walk/include',
)))


STAGED_INPUTS = (
    'build.zig', 'build.zig.zon', 'build', 'apps', 'libs', 'vendor', 'tools', 'support',
)
PACKAGE_STEPS = ('install', 'check', 'test')
OPTIMIZE_MODES = ('Debug', 'ReleaseSafe', 'ReleaseFast')


def overlaps(a: Path, b: Path) -> bool:
    return a.is_relative_to(b) or b.is_relative_to(a)


def validate_package(root: Path, package: Path) -> None:
    if (len(package.parts) != 2 or package.parts[0] not in ('libs', 'tools')
            or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]*', package.parts[1])):
        raise ValueError('package must be a direct libs/ or tools/ package')
    roots = tuple(root / name for name in ('apps', 'libs', 'vendor', 'tools', 'support'))
    pending = [root / package]
    seen: set[Path] = set()
    while pending:
        directory = pending.pop()
        if directory in seen:
            continue
        seen.add(directory)
        if (directory.resolve() != directory or not directory.is_dir()
                or not any(directory.is_relative_to(path) for path in roots)):
            raise ValueError(f'package outside staged inputs or redirected: {directory}')
        script = directory / 'build.zig'
        manifest = directory / 'build.zig.zon'
        if any(path.is_symlink() or not path.is_file() for path in (script, manifest)):
            raise ValueError(f'not a standalone package with regular build files: {directory}')
        # The staged root deliberately has no .git or whole-repository fixtures.
        # Reject explicit dependencies on those inputs rather than changing
        # product version/fixture behavior through an incomplete checkout.
        build_text = script.read_text()
        if (re.search(r'\b(?:runFallible|run|addSystemCommand)\s*\(\s*&\.\{\s*"git"', build_text)
                or '".git"' in build_text):
            raise ValueError(f'package build requires checkout Git state: {directory}')
        for match in re.finditer(r'\bb\.path\("(\.\.[^"]*)"\)', build_text):
            target = (directory / match.group(1)).resolve()
            if not any(target.is_relative_to(path) for path in roots):
                raise ValueError(f'package uses an unstaged checkout path: {target}')
        # Active fleet manifests use ordinary local .path strings. The compiler
        # remains responsible for validating the rest of the ZON syntax.
        zon = re.sub(r'(?m)^\s*//.*$', '', manifest.read_text())
        if re.search(r'\.url\s*=', zon):
            raise ValueError(f'package has a non-local dependency: {manifest}')
        for match in re.finditer(r'\.path\s*=', zon):
            value = re.match(r'\s*"([^"\\]+)"', zon[match.end():])
            if value is None or Path(value.group(1)).is_absolute():
                raise ValueError(f'package has an unsupported dependency path: {manifest}')
            dependency = directory / value.group(1)
            lexical = Path(os.path.abspath(dependency))
            if dependency.resolve() != lexical:
                raise ValueError(f'package dependency aliases another path: {dependency}')
            pending.append(lexical)


def validate_package_cache(root: Path, cache: Path, prefix: Path, global_cache: Path) -> None:
    if root.is_relative_to(cache):
        raise ValueError('package cache must not contain the checkout')
    protected = (*STAGED_INPUTS, '.git', 'zig', 'toolchain', '.work/toolchain', 'zig-out', '.zig-cache')
    for name in protected:
        for path in (root / name, (root / name).resolve()):
            if overlaps(cache, path) or overlaps(global_cache, path):
                raise ValueError(f'package cache must not overlap staged inputs: {path}')
    if has_source_marker(cache) or any(
        has_source_marker(parent) or has_source_marker(parent / 'source') for parent in cache.parents
    ):
        raise ValueError('package cache must not be inside another build slot')
    if any(
        has_source_marker(parent) or (parent != cache and has_source_marker(parent / 'source'))
        for parent in (global_cache, *global_cache.parents)
    ):
        raise ValueError('package global cache must not point into another stage or slot')
    if prefix.resolve() != prefix or overlaps(cache, prefix) or overlaps(global_cache, prefix):
        raise ValueError('package install prefix must be inside the invoking package without cache aliases')
    if (global_cache == cache or cache.is_relative_to(global_cache)
            or overlaps(global_cache, cache / 'source') or overlaps(global_cache, cache / 'local')
            or (cache / 'local').is_symlink()):
        raise ValueError('package global, local and source caches must not alias')


def stage(root: Path, relative: Path, previous: Path, destination: Path, copies: tuple[Path, ...]) -> None:
    source = root / relative
    if not any(path.is_relative_to(relative) or relative.is_relative_to(path) for path in copies):
        destination.symlink_to(source)
    elif source.is_symlink() or previous.is_symlink():
        raise ValueError(f'cannot stage symlink {source}')
    elif source.is_dir():
        destination.mkdir()
        for child in source.iterdir():
            stage(root, relative / child.name, previous / child.name, destination / child.name, copies)
    elif source.is_file():
        data = source.read_bytes()
        if previous.is_file() and previous.read_bytes() == data:
            destination.hardlink_to(previous)
        else:
            destination.write_bytes(data)
    else:
        raise ValueError(f'expected a source file or directory at {source}')


def has_source_marker(source: Path) -> bool:
    try:
        return stat.S_ISREG((source / '.zxsh-inputs').lstat().st_mode)
    except (FileNotFoundError, NotADirectoryError):
        return False


def build(root: Path, cache: Path, test_filter: str | None = None, *, package: Path | None = None,
          step: str | None = None, optimize: str | None = None) -> Never:
    copies = C_SOURCES
    steps = ['zxsh-build']
    prefix = root / 'zig-out'
    marker = ''
    global_cache: Path | None = None
    if package is not None:
        if test_filter is not None:
            raise ValueError('package mode cannot run focused app tests')
        step = 'install' if step is None else step
        if step not in PACKAGE_STEPS or (optimize is not None and optimize not in OPTIMIZE_MODES):
            raise ValueError('unsupported ordinary package build step or optimization mode')
        validate_package(root, package)
        build_file = package / 'build.zig'
        copies += (build_file, package / 'build.zig.zon')
        steps = ['--build-file', str(build_file)]
        if optimize is not None:
            steps.append('-Doptimize=' + optimize)
        steps.append(step)
        prefix = root / package / 'zig-out'
        global_cache = Path(os.environ.get('ZIG_GLOBAL_CACHE_DIR') or root / '.work/zig-global').resolve()
        validate_package_cache(root, cache, prefix, global_cache)
        marker = f'package:{package}\n'
    elif step is not None or optimize is not None:
        raise ValueError('--step and --optimize require --package')
    if test_filter is not None:
        # Resolve the app's ../../libs and ../../vendor under the staged root.
        copies += (Path('apps/zxsh/build.zig'), Path('apps/zxsh/build.zig.zon'))
        steps = ['--build-file', 'apps/zxsh/build.zig', '-Dtarget=x86_64-linux-musl',
                 '-Dnative-tests=true', 'test-focused', '-Dtest-filter=' + test_filter]
        prefix = root / 'apps/zxsh/zig-out'
    if any(cache.is_relative_to(root / name) for name in ('libs', 'vendor')):
        raise ValueError('cache must be outside libs and vendor')
    if test_filter is not None and cache.is_relative_to(root / 'apps'):
        raise ValueError('focused cache must be outside apps')
    source = cache / 'source'
    cache.mkdir(mode=0o700, parents=True, exist_ok=True)
    lock = os.open(cache, os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if source.is_symlink() or (source.exists() and not has_source_marker(source)):
            raise ValueError(f'unrecognized source directory {source}')
        if source.exists() and (source / '.zxsh-inputs').read_text() != marker:
            raise ValueError(f'source slot belongs to another package or build mode: {source}')
        if package is not None and (cache / 'local').is_symlink():
            raise ValueError('package local cache must not be redirected')
        with tempfile.TemporaryDirectory(dir=cache) as staging:
            staged = Path(staging) / 'source'
            staged.mkdir(mode=0o700)
            for name in STAGED_INPUTS:
                stage(root, Path(name), source / name, staged / name, copies)
            if marker:
                (staged / '.zxsh-inputs').write_text(marker)
            else:
                (staged / '.zxsh-inputs').touch()
            if source.exists():
                source.rename(Path(staging) / 'old')
            staged.rename(source)
        if test_filter is not None:
            global_cache = Path(os.environ.get('ZIG_GLOBAL_CACHE_DIR') or root / '.work/zig-global').resolve()
        if global_cache is not None:
            os.environ['ZIG_GLOBAL_CACHE_DIR'] = str(global_cache)
        os.chdir(source)
        os.set_inheritable(lock, True)
        launcher = root / 'zig'
        os.execv(launcher, [
            launcher, 'build', *steps, '-j1', '--summary', 'all',
            '--cache-dir', cache / 'local', '--prefix', prefix,
        ])
    finally:
        os.close(lock)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(
        description=__doc__,
        allow_abbrev=False,
        epilog='Example: python3 -I scripts/zxsh-build-cache.py .work/tmp/dev. '
               'Default builds install to zig-out/bin. Focused tests use ZIG_GLOBAL_CACHE_DIR '
               'or .work/zig-global in the checkout. Package mode is for ordinary standalone steps only; '
               'keep a dedicated slot per package. Use a private global cache per checkout or package slot. '
               'Ctrl-C interrupts Zig. '
               'Usage errors exit 2, setup errors exit 1, otherwise Zig sets the status.',
    )
    parser.add_argument('cache', type=Path, help='private, dedicated scratch directory per build slot')
    parser.add_argument('--test-filter', action='append', metavar='TEXT',
                        help='run x86_64 Linux musl app tests containing TEXT instead of installing')
    parser.add_argument('--package', type=Path, action='append', metavar='PATH',
                        help='build a direct libs/ or tools/ package in its own slot')
    parser.add_argument('--step', action='append', choices=PACKAGE_STEPS,
                        help='ordinary package step (default: install)')
    parser.add_argument('--optimize', action='append', choices=OPTIMIZE_MODES,
                        help='package optimization mode (default: package default)')
    args = parser.parse_args(None if len(sys.argv) > 1 else ['--help'])
    if args.test_filter is not None and (len(args.test_filter) != 1 or not args.test_filter[0]):
        parser.error('--test-filter requires one nonempty substring (see -h)')
    if args.package is not None and (len(args.package) != 1 or args.test_filter is not None):
        parser.error('--package requires one path and cannot be used with --test-filter')
    if any(value is not None and (args.package is None or len(value) != 1)
           for value in (args.step, args.optimize)):
        parser.error('--step and --optimize require --package and may be given only once')
    try:
        build(Path(__file__).resolve().parents[1], args.cache.resolve(), args.test_filter[0] if args.test_filter else None,
              package=args.package[0] if args.package else None, step=args.step[0] if args.step else None,
              optimize=args.optimize[0] if args.optimize else None)
    except BlockingIOError:
        sys.exit(f'{args.cache} is busy, retry after the current build')
    except (OSError, ValueError) as error:
        sys.exit(f'zxsh-build-cache: {error}')
