#!/usr/bin/env python3
"""Build Debug zxsh or run focused Linux app tests in a private build slot."""

import argparse
import fcntl
import os
from pathlib import Path
import stat
import sys
import tempfile
from typing import Never


C_SOURCES = tuple(map(Path, (
    'vendor/sqlite3/src', 'libs/datetime/src', 'libs/posix-regex/include',
    'libs/posix-regex/vendor/musl-regex', 'libs/walk/include',
)))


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


def build(root: Path, cache: Path, test_filter: str | None = None) -> Never:
    copies = C_SOURCES
    steps = ['zxsh-build']
    prefix = root / 'zig-out'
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
        with tempfile.TemporaryDirectory(dir=cache) as staging:
            staged = Path(staging) / 'source'
            staged.mkdir(mode=0o700)
            for name in ('build.zig', 'build.zig.zon', 'build', 'apps', 'libs', 'vendor', 'tools', 'support'):
                stage(root, Path(name), source / name, staged / name, copies)
            (staged / '.zxsh-inputs').touch()
            if source.exists():
                source.rename(Path(staging) / 'old')
            staged.rename(source)
        if test_filter is not None:
            global_cache = os.environ.get('ZIG_GLOBAL_CACHE_DIR') or root / '.work/zig-global'
            os.environ['ZIG_GLOBAL_CACHE_DIR'] = str(Path(global_cache).resolve())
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
               'or .work/zig-global in the checkout. Use a private global cache per checkout. '
               'Ctrl-C interrupts Zig. '
               'Usage errors exit 2, setup errors exit 1, otherwise Zig sets the status.',
    )
    parser.add_argument('cache', type=Path, help='private, dedicated scratch directory per build slot')
    parser.add_argument('--test-filter', action='append', metavar='TEXT',
                        help='run x86_64 Linux musl app tests containing TEXT instead of installing')
    args = parser.parse_args(None if len(sys.argv) > 1 else ['--help'])
    if args.test_filter is not None and (len(args.test_filter) != 1 or not args.test_filter[0]):
        parser.error('--test-filter requires one nonempty substring (see -h)')
    try:
        build(Path(__file__).resolve().parents[1], args.cache.resolve(), args.test_filter[0] if args.test_filter else None)
    except BlockingIOError:
        sys.exit(f'{args.cache} is busy, retry after the current build')
    except (OSError, ValueError) as error:
        sys.exit(f'zxsh-build-cache: {error}')
