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


    def package_checkout(self, root: Path) -> Path:
        for name in ('scripts', 'tools/docgen/src', 'libs/cli/src', 'vendor/sqlite3/src'):
            (root / name).mkdir(parents=True)
        wrapper = Path(shutil.copy(Path(__file__).with_name('zxsh-build-cache.py'), root / 'scripts'))
        (root / 'tools/docgen/build.zig').write_text('docgen build')
        (root / 'tools/docgen/build.zig.zon').write_text('.{.dependencies=.{.cli=.{.path="../../libs/cli"}}}')
        (root / 'tools/docgen/src/version').write_text('original')
        (root / 'libs/cli/build.zig').write_text('.{ .file = "git" }')
        (root / 'libs/cli/build.zig.zon').write_text('.{}')
        (root / 'libs/cli/src/version').write_text('library')
        (root / 'vendor/sqlite3/src/input.c').write_text('unchanged')
        launcher = root / 'zig'
        launcher.write_text(
            f'#!{sys.executable}\n'
            'from pathlib import Path\n'
            'import os, sys\n'
            'root = Path(__file__).parent\n'
            'slot = Path.cwd().parent\n'
            'package = Path(os.environ["PACKAGE"])\n'
            'want = ["build", "--build-file", str(package / "build.zig")]\n'
            'if opt := os.environ.get("OPTIMIZE"): want.append("-Doptimize=" + opt)\n'
            'want += [os.environ["STEP"], "-j1", "--summary", "all", "--cache-dir", str(slot / "local"), '
            '"--prefix", str(root / package / "zig-out")]\n'
            'assert sys.argv[1:] == want\n'
            'assert os.environ["ZIG_GLOBAL_CACHE_DIR"] == str(slot / "global")\n'
            'assert not package.is_symlink() and not (package / "build.zig").is_symlink()\n'
            'assert (package / "build.zig").read_bytes() == (root / package / "build.zig").read_bytes()\n'
            'assert (package / "src").resolve() == root / package / "src"\n'
            'assert (Path("libs/cli/src/version")).read_text() == "library"\n'
            'c = Path("vendor/sqlite3/src/input.c")\n'
            'assert not c.is_symlink() and not c.samefile(root / c)\n'
            'assert c.read_bytes() == (root / c).read_bytes()\n'
            'version = (package / "src/version").read_text()\n'
            'prefix = root / package / "zig-out"\n'
            'prefix.mkdir(exist_ok=True)\n'
            '(prefix / "product").write_text(version)\n'
            'print(version, flush=True)\n'
            'if os.environ.get("PAUSE"): sys.stdin.read()\n'
        )
        launcher.chmod(0o700)
        return wrapper

    def test_package_build_switches_identical_and_changed_inputs_in_one_slot(self) -> None:
        with tempfile.TemporaryDirectory() as scratch:
            base = Path(scratch).resolve()
            roots = [base / 'a', base / 'b']
            wrappers = [self.package_checkout(root) for root in roots]
            cache = base / 'slot'
            package = 'tools/docgen'
            env = {'PACKAGE': package, 'STEP': 'install', 'OPTIMIZE': 'ReleaseFast',
                   'ZIG_GLOBAL_CACHE_DIR': str(cache / 'global')}
            inodes = []
            for index, version in ((0, 'original'), (1, 'original'), (1, 'changed'), (0, 'original')):
                (roots[index] / package / 'src/version').write_text(version)
                result = subprocess.run(
                    [sys.executable, '-I', wrappers[index], cache, '--package', package,
                     '--step', 'install', '--optimize', 'ReleaseFast'],
                    capture_output=True, text=True, env=env, timeout=10,
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.strip(), version)
                self.assertEqual((roots[index] / package / 'zig-out/product').read_text(), version)
                source = cache / 'source'
                self.assertEqual((source / '.zxsh-inputs').read_text(), 'package:tools/docgen\n')
                inodes.append(((source / package / 'build.zig').stat().st_ino,
                               (source / 'vendor/sqlite3/src/input.c').stat().st_ino))
            self.assertEqual(inodes, [inodes[0]] * 4)

            # A package slot remains exclusive while the real launcher runs.
            command = [sys.executable, '-I', wrappers[0], cache, '--package', package,
                       '--step', 'install', '--optimize', 'ReleaseFast']
            with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  env={**env, 'PAUSE': '1'}) as active:
                try:
                    assert active.stdout is not None
                    self.assertTrue(select.select([active.stdout], [], [], 10)[0])
                    self.assertEqual(active.stdout.readline(), b'original\n')
                    blocked = subprocess.run(command, capture_output=True, timeout=10, env=env)
                    self.assertEqual(blocked.returncode, 1, blocked.stderr)
                    self.assertIn(b'is busy', blocked.stderr)
                    active.communicate(timeout=10)
                    self.assertEqual(active.returncode, 0)
                finally:
                    if active.poll() is None:
                        active.kill()

            for bad in ([], ['--package', 'libs/cli']):
                result = subprocess.run([sys.executable, '-I', wrappers[0], cache, *bad],
                                        capture_output=True, timeout=10, env=env)
                self.assertEqual(result.returncode, 1)
                self.assertIn(b'another package or build mode', result.stderr)
                self.assertEqual((cache / 'source/.zxsh-inputs').read_text(), 'package:tools/docgen\n')

            # Generic ordinary library steps use their own slot and package install path.
            library_cache = base / 'library-slot'
            result = subprocess.run(
                [sys.executable, '-I', wrappers[0], library_cache, '--package', 'libs/cli', '--step', 'test'],
                capture_output=True, text=True, timeout=10,
                env={'PACKAGE': 'libs/cli', 'STEP': 'test', 'ZIG_GLOBAL_CACHE_DIR': str(library_cache / 'global')},
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.strip(), 'library')

    def test_package_options_and_cache_aliases_never_mutate_sources(self) -> None:
        with tempfile.TemporaryDirectory() as scratch:
            base = Path(scratch).resolve()
            root = base / 'repo'
            wrapper = self.package_checkout(root)
            cache = base / 'slot'
            command = [sys.executable, '-I', wrapper, cache]
            for bad in (
                ['--step', 'test'],
                ['--optimize', 'Debug'],
                ['--package', 'tools/docgen', '--step', 'verify'],
                ['--package', 'tools/docgen', '--step', 'test', '--step', 'install'],
                ['--package', 'tools/docgen', '--package', 'libs/cli'],
                ['--package', 'tools/docgen', '--test-filter', 'x'],
                ['--package', 'tools/docgen', '--optimize', 'ReleaseSmall'],
                ['--package', 'tools/docgen', '--optimize', 'Debug', '--optimize', 'ReleaseFast'],
            ):
                result = subprocess.run([*command, *bad], capture_output=True, timeout=10, env={})
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertFalse(cache.exists())
            for package in ('apps/zxsh', '../outside', 'libs/../cli', 'tools', 'tools/docgen/src', 'libs/missing'):
                result = subprocess.run([*command, '--package', package], capture_output=True, timeout=10, env={})
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertFalse(cache.exists())
            for candidate, global_cache in (
                (root, root / '.work/zig-global'),
                (base, root / '.work/zig-global'),
                (root / 'tools/slot', root / '.work/zig-global'),
                (root / 'support/slot', root / '.work/zig-global'),
                (cache, cache / 'source/cache'),
                (cache, cache / 'local'),
                (cache, cache),
            ):
                result = subprocess.run(
                    [sys.executable, '-I', wrapper, candidate, '--package', 'tools/docgen'],
                    env={'ZIG_GLOBAL_CACHE_DIR': str(global_cache)}, capture_output=True, timeout=10,
                )
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertFalse((candidate / 'source').exists())

            redirected = root / 'libs/redirected'
            redirected.symlink_to(root / 'tools/docgen')
            result = subprocess.run([*command, '--package', 'libs/redirected'], capture_output=True, timeout=10, env={})
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertFalse(cache.exists())
            cache.mkdir()
            (cache / 'local').symlink_to(root / 'tools/docgen/src')
            result = subprocess.run([*command, '--package', 'tools/docgen'], capture_output=True, timeout=10, env={})
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertTrue((cache / 'local').is_symlink())
            self.assertFalse((cache / 'source').exists())
            (cache / 'local').unlink()
            other = base / 'other-slot'
            (other / 'source').mkdir(parents=True)
            (other / 'source/.zxsh-inputs').touch()
            result = subprocess.run(
                [*command, '--package', 'tools/docgen'],
                env={'ZIG_GLOBAL_CACHE_DIR': str(other / 'source/global')}, capture_output=True, timeout=10,
            )
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertFalse((cache / 'source').exists())
            (cache / 'source').mkdir(parents=True)
            (cache / 'source/.zxsh-inputs').touch()
            result = subprocess.run(
                [sys.executable, '-I', wrapper, cache / 'source/alias', '--package', 'tools/docgen'],
                env={}, capture_output=True, timeout=10,
            )
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertFalse((cache / 'source/alias').exists())

    def test_package_rejects_unstaged_and_git_dependent_inputs(self) -> None:
        with tempfile.TemporaryDirectory() as scratch:
            base = Path(scratch).resolve()
            root = base / 'repo'
            wrapper = self.package_checkout(root)
            cache = base / 'slot'
            package = root / 'tools/docgen'
            command = [sys.executable, '-I', wrapper, cache, '--package', 'tools/docgen']
            (root / 'outside').mkdir()
            (root / 'outside/build.zig').write_text('external')
            (root / 'outside/build.zig.zon').write_text('.{}')
            (root / 'libs/alias').symlink_to(root / 'outside')
            for content in (
                '.{.dependencies=.{.outside=.{.path="../../outside"}}}',
                '.{.dependencies=.{.alias=.{.path="../../libs/alias"}}}',
                '.{.dependencies=.{.network=.{.url="https://example.invalid"}}}',
            ):
                (package / 'build.zig.zon').write_text(content)
                result = subprocess.run(command, capture_output=True, timeout=10, env={})
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertFalse(cache.exists())
            (package / 'build.zig.zon').write_text('.{.dependencies=.{.cli=.{.path="../../libs/cli"}}}')
            for content in (
                'b.path("../../tests/xsh-contract");',
                'b.runFallible(&.{ "git", "describe" }, .{});',
            ):
                (package / 'build.zig').write_text(content)
                result = subprocess.run(command, capture_output=True, timeout=10, env={})
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertFalse(cache.exists())


if __name__ == '__main__':
    unittest.main()
