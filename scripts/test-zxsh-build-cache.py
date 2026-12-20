from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


class BuildCacheTest(unittest.TestCase):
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
