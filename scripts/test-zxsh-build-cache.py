import fcntl
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


class BuildCacheTest(unittest.TestCase):
    def test_first_use_requires_cache_lock_and_publishes_marker_atomically(self) -> None:
        build = runpy.run_path(str(Path(__file__).with_name('zxsh-build-cache.py')))['build']
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            cache = root / 'cache'
            cache.mkdir()
            (root / 'libs').mkdir()
            (root / 'vendor').mkdir()
            source = cache / 'source'
            lock = os.open(cache, os.O_DIRECTORY)
            try:
                fcntl.flock(lock, fcntl.LOCK_EX)
                with patch.object(Path, 'touch', side_effect=InterruptedError), self.assertRaises(BlockingIOError):
                    build(root, cache)
            finally:
                os.close(lock)
            self.assertFalse(source.exists())
            with patch.object(Path, 'touch', side_effect=KeyboardInterrupt), self.assertRaises(KeyboardInterrupt):
                build(root, cache)
            self.assertFalse(source.exists())
            source.mkdir()
            (source / 'libs').mkdir()
            (source / 'libs/input').write_text('foreign')
            with self.assertRaises(ValueError):
                build(root, cache)
            self.assertEqual((source / 'libs/input').read_text(), 'foreign')
            self.assertFalse((source / '.zxsh-inputs').exists())

    def test_symlinked_marker_does_not_authorize_source_replacement(self) -> None:
        build = runpy.run_path(str(Path(__file__).with_name('zxsh-build-cache.py')))['build']
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            (root / 'libs').mkdir()
            (root / 'vendor').mkdir()
            cache = root / 'cache'
            source = cache / 'source'
            source.mkdir(parents=True)
            (source / 'foreign').write_text('preserve')
            target = root / 'marker'
            target.touch()
            marker = source / '.zxsh-inputs'
            marker.symlink_to(target)
            with patch.object(os, 'chdir'), patch.object(os, 'execv') as launch:
                with self.assertRaises(ValueError):
                    build(root, cache)
                launch.assert_not_called()
            self.assertEqual(marker.readlink(), target)
            self.assertEqual((source / 'foreign').read_text(), 'preserve')

    def test_interrupted_copy_never_publishes_partial_inputs(self) -> None:
        build = runpy.run_path(str(Path(__file__).with_name('zxsh-build-cache.py')))['build']

        def interrupt(path: Path, data: bytes) -> None:
            with path.open('wb') as stream:
                stream.write(data[:1])
            raise KeyboardInterrupt

        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            cache = root / 'cache'
            source = cache / 'source'
            (root / 'libs').mkdir()
            relative = Path('vendor/sqlite3/src/input.c')
            (root / relative).parent.mkdir(parents=True)
            (root / relative).write_bytes(b'changed')
            for reuse in (False, True):
                if reuse:
                    (source / relative).parent.mkdir(parents=True)
                    (source / relative).write_bytes(b'previous')
                    (source / '.zxsh-inputs').touch()
                with patch.object(Path, 'write_bytes', interrupt), self.assertRaises(KeyboardInterrupt):
                    build(root, cache)
                self.assertEqual(list(cache.iterdir()), [source] if reuse else [])
                if reuse:
                    self.assertEqual((source / relative).read_bytes(), b'previous')
                    self.assertEqual(set(source.iterdir()), {source / '.zxsh-inputs', source / 'vendor'})

    def test_refuse_redirected_source_directory(self) -> None:
        with tempfile.TemporaryDirectory() as scratch:
            cache = Path(scratch)
            target = cache / 'unrelated'
            target.mkdir()
            (target / '.zxsh-inputs').touch()
            (cache / 'source').symlink_to(target)
            scripts = cache / 'scripts'
            scripts.mkdir()
            wrapper = shutil.copy(Path(__file__).with_name('zxsh-build-cache.py'), scripts)
            result = subprocess.run([sys.executable, '-I', wrapper, cache], capture_output=True, timeout=5)
            self.assertEqual(result.returncode, 1)
            self.assertEqual(list(target.iterdir()), [target / '.zxsh-inputs'])

    def test_switch_and_exclusion(self) -> None:
        with tempfile.TemporaryDirectory() as scratch:
            cache = Path(scratch) / 'cache'
            cached = cache / 'source/vendor/sqlite3/src'
            inodes = []
            for index in (1, 2):
                root = Path(scratch) / str(index)
                scripts = root / 'scripts'
                scripts.mkdir(parents=True)
                launcher = root / 'zig'
                launcher.write_text(
                    '#!/bin/sh\n'
                    'test "$1" = build && test "$2" = zxsh-build || exit 81\n'
                    'test -z "$NESTED" || exit 84\n'
                    'NESTED=1 "$PYTHON" -I "$WRAPPER" "$CACHE" && exit 82\n'
                    'test "$?" = 1 || exit 83\n'
                    'cat apps/input\n'
                    'exit 37\n'
                )
                launcher.chmod(0o700)
                (root / 'apps').mkdir()
                (root / 'apps/input').write_text(str(index))
                (root / 'libs').mkdir()
                inputs = root / 'vendor/sqlite3/src'
                inputs.mkdir(parents=True)
                (inputs / 'changed.c').write_text(str(index))
                (inputs / 'constant.h').write_text('unchanged')
                if index == 1:
                    (inputs / 'removed.h').touch()
                wrapper = shutil.copy(Path(__file__).with_name('zxsh-build-cache.py'), scripts)
                cmd = [sys.executable, '-I', wrapper, cache]
                result = subprocess.run(
                    cmd, capture_output=True, text=True, timeout=10,
                    env={'PYTHON': sys.executable, 'WRAPPER': str(wrapper), 'CACHE': str(cache)},
                )
                self.assertEqual(result.returncode, 37, result.stderr)
                self.assertEqual(result.stdout, str(index))
                self.assertEqual((cached / 'changed.c').read_text(), str(index))
                self.assertEqual((cached / 'removed.h').exists(), index == 1)
                shared = cached / 'constant.h'
                self.assertFalse(shared.samefile(inputs / 'constant.h'))
                inodes.append(shared.stat().st_ino)
            self.assertEqual(inodes[0], inodes[1])


if __name__ == '__main__':
    unittest.main()
