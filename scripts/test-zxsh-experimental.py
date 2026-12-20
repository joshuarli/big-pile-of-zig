"""Check the experimental archive boundary without building or running a tool."""
import argparse
import importlib.util
import io
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('experimental', Path(__file__).with_name('zxsh-experimental.py'))
assert spec is not None and spec.loader is not None
trial = importlib.util.module_from_spec(spec)
spec.loader.exec_module(trial)
REVISION = '1' * 40
PIN = '2' * 40
FILES = {name: b'\x7fELF\x02\x01' + bytes(12) + b'\x3e\x00' + name.encode() for name in trial.TOOLS}


def bundle(files: dict[str, bytes]) -> bytes:
    stream = io.BytesIO()
    trial.archive(stream, trial.metadata(REVISION, PIN, 'test', FILES), files)
    return stream.getvalue()


class Distribution(unittest.TestCase):
    def test_round_trip(self):
        data = bundle(FILES)
        self.assertEqual(data, bundle(FILES))
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / 'bundle'
            archive.write_bytes(data)
            output = archive.with_name('bin')
            args = argparse.Namespace(archive=archive, output=output, sha256='0' * 64, revision=REVISION, xsh=PIN)
            with self.assertRaises(ValueError):
                trial.unpack(args)
            self.assertFalse(output.exists())
            args.sha256 = trial.digest(data)
            trial.unpack(args)
            self.assertEqual({path.name: path.read_bytes() for path in output.iterdir()}, FILES)
            with self.assertRaises(FileExistsError):
                trial.unpack(args)

    def test_provenance(self):
        data = bundle(FILES)
        for revision, pin in ((PIN, PIN), (REVISION, REVISION)):
            with self.assertRaises(ValueError):
                trial.verify(data, trial.digest(data), revision, pin)
        with self.assertRaises(ValueError):
            trial.verify(data + b'x', trial.digest(data), REVISION, PIN)

    def test_cancel_before_work(self):
        trial.interrupted = signal.SIGINT
        try:
            with self.assertRaises(InterruptedError):
                trial.unpack(argparse.Namespace())
        finally:
            trial.interrupted = 0

    def test_interrupt_during_install(self):
        program = """
import os, runpy, signal, sys
def interrupt(fd):
    os.kill(os.getpid(), signal.SIGINT)
os.fsync = interrupt
sys.argv.pop(0)
runpy.run_path(sys.argv[0], run_name='__main__')
"""
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / 'trial.tar.gz'
            data = bundle(FILES)
            archive.write_bytes(data)
            result = subprocess.run(
                [sys.executable, '-I', '-B', '-c', program, trial.__file__, 'unpack', archive,
                 archive.with_name('tools'), '--sha256', trial.digest(data), '--revision', REVISION, '--xsh', PIN],
                capture_output=True, timeout=15, check=False)
            self.assertEqual(result.returncode, -signal.SIGINT, result.stderr)
            self.assertIn(b'Interrupted', result.stderr)
            self.assertEqual(list(archive.parent.iterdir()), [archive])

    def test_members(self):
        for files, reason in (
            (dict(FILES, zxsh=FILES['zxsht']), 'tool digest mismatch'),
            (dict(FILES, zxsh=b'wrong'), 'expected an x86-64'),
            ({'zxsh': FILES['zxsh']}, 'all three executables'),
            ({**FILES, '../xsh': b'x'}, 'unexpected archive member'),
            ({**FILES, 'manifest.json': b'x'}, 'unexpected archive member'),
        ):
            data = bundle(files)
            with self.assertRaisesRegex(ValueError, reason):
                trial.verify(data, trial.digest(data), REVISION, PIN)


if __name__ == '__main__':
    unittest.main()
