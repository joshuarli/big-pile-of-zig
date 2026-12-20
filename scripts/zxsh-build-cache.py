#!/usr/bin/env python3
"""Build native Debug zxsh in a private scratch directory shared across worktrees."""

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


def stage(root: Path, relative: Path, previous: Path, destination: Path) -> None:
    source = root / relative
    if not any(path.is_relative_to(relative) or relative.is_relative_to(path) for path in C_SOURCES):
        destination.symlink_to(source)
    elif source.is_symlink() or previous.is_symlink():
        raise ValueError(f'cannot stage symlink {source}')
    elif source.is_dir():
        destination.mkdir()
        for child in source.iterdir():
            stage(root, relative / child.name, previous / child.name, destination / child.name)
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


def build(root: Path, cache: Path) -> Never:
    if any(cache.is_relative_to(root / name) for name in ('libs', 'vendor')):
        raise ValueError('cache must be outside libs and vendor')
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
                stage(root, Path(name), source / name, staged / name)
            (staged / '.zxsh-inputs').touch()
            if source.exists():
                source.rename(Path(staging) / 'old')
            staged.rename(source)
        os.chdir(source)
        os.set_inheritable(lock, True)
        launcher = root / 'zig'
        os.execv(launcher, [
            launcher, 'build', 'zxsh-build', '-j1', '--summary', 'all',
            '--cache-dir', cache / 'local', '--prefix', root / 'zig-out',
        ])
    finally:
        os.close(lock)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(
        description=__doc__,
        epilog='Example: python3 -I scripts/zxsh-build-cache.py .work/tmp/dev. '
               'Outputs go to zig-out/bin. Ctrl-C interrupts Zig. '
               'Usage errors exit 2, setup errors exit 1, otherwise Zig sets the status.',
    )
    parser.add_argument('cache', type=Path, help='private, dedicated scratch directory')
    args = parser.parse_args(None if len(sys.argv) > 1 else ['--help'])
    try:
        build(Path(__file__).resolve().parents[1], args.cache.resolve())
    except BlockingIOError:
        sys.exit(f'{args.cache} is busy, retry after the current build')
    except (OSError, ValueError) as error:
        sys.exit(f'zxsh-build-cache: {error}')
