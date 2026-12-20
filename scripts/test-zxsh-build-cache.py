import fcntl
import os
from pathlib import Path
import runpy
import select
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


class BuildCacheTest(unittest.TestCase):
    def test_filter_usage_never_stages_an_invalid_build(self) -> None:
        cmd = [sys.executable, '-I', Path(__file__).with_name('zxsh-build-cache.py')]
        with tempfile.TemporaryDirectory() as scratch:
            cache = Path(scratch) / 'cache'
            help_text = subprocess.check_output(cmd, text=True)
            self.assertEqual(help_text, subprocess.check_output([*cmd, '-h'], text=True))
            self.assertIn('--test-filter TEXT', help_text)
            for bad in (['--test-filter'], ['--test-filter='], ['--test-filter=x', '--test-filter=y'], ['--test=x']):
                with self.subTest(bad=bad):
                    result = subprocess.run([*cmd, cache, *bad], capture_output=True)
                    self.assertEqual(result.returncode, 2)
                    self.assertTrue(result.stderr)
                    self.assertFalse(cache.exists())

    def test_focused_builds_overlap_and_switch_independent_slots(self) -> None:
        with tempfile.TemporaryDirectory() as scratch:
            base = Path(scratch).resolve()
            roots = [base / 'one', base / 'two']
            for root in roots:
                for name in ('scripts', 'apps/zxsh/src', 'libs', 'vendor/sqlite3/src'):
                    (root / name).mkdir(parents=True)
                shutil.copy(Path(__file__).with_name('zxsh-build-cache.py'), root / 'scripts')
                (root / 'apps/zxsh/build.zig').write_text(root.name)
                (root / 'apps/zxsh/build.zig.zon').write_text('manifest')
                (root / 'apps/zxsh/src/input').write_text(root.name)
                (root / 'vendor/sqlite3/src/input.c').write_text(root.name)
                launcher = root / 'zig'
                launcher.write_text(
                    f'#!{sys.executable}\n'
                    'from pathlib import Path\n'
                    'import os, sys\n'
                    'root = Path(__file__).parent\n'
                    'slot = Path.cwd().parent\n'
                    'assert os.environ["ZIG_GLOBAL_CACHE_DIR"] == str(root / ".work/zig-global")\n'
                    'assert sys.argv[1:] == ["build", "--build-file", "apps/zxsh/build.zig", '
                    '"-Dtarget=x86_64-linux-musl", "-Dnative-tests=true", "test-focused", '
                    '"-Dtest-filter=a list fallback fixes", '
                    '"-j1", "--summary", "all", "--cache-dir", str(slot / "local"), '
                    '"--prefix", str(root / "apps/zxsh/zig-out")]\n'
                    'app = Path("apps/zxsh")\n'
                    'assert not app.is_symlink() and not (app / "build.zig").is_symlink()\n'
                    'print("ready", flush=True)\n'
                    'sys.stdin.read()\n'
                    'for path in ("build.zig", "src/input", "../../vendor/sqlite3/src/input.c"):\n'
                    '    assert (app / path).read_text() == root.name\n'
                )
                launcher.chmod(0o700)
            for first, second in (roots, roots[::-1]):
                commands = [
                    [sys.executable, '-I', root / 'scripts/zxsh-build-cache.py', base / slot,
                     '--test-filter', 'a list fallback fixes']
                    for root, slot in ((first, 'slot-1'), (second, 'slot-2'))
                ]
                with subprocess.Popen(commands[0], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env={}) as held:
                    try:
                        assert held.stdout is not None
                        self.assertTrue(select.select([held.stdout], [], [], 10)[0])
                        self.assertEqual(held.stdout.readline(), b'ready\n')
                        other = subprocess.run(commands[1], input=b'', capture_output=True, env={}, timeout=10)
                        self.assertEqual(other.returncode, 0, other.stderr)
                        self.assertIsNone(held.poll())
                        held.communicate(timeout=10)
                        self.assertEqual(held.returncode, 0)
                    finally:
                        if held.poll() is None:
                            held.kill()

    def test_focused_staging_rejects_redirected_app_inputs(self) -> None:
        build = runpy.run_path(str(Path(__file__).with_name('zxsh-build-cache.py')))['build']
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            app = root / 'apps/zxsh'
            app.mkdir(parents=True)
            (root / 'libs').mkdir()
            (root / 'vendor').mkdir()
            (app / 'build.zig').symlink_to(root / 'unrelated')
            with self.assertRaisesRegex(ValueError, 'outside apps'):
                build(root, app / 'cache', 'example')
            with self.assertRaisesRegex(ValueError, 'cannot stage symlink'):
                build(root, root / 'cache', 'example')
            self.assertFalse((root / 'cache/source').exists())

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
