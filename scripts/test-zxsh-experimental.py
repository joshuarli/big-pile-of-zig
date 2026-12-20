"""Check the experimental archive boundary without building or running a tool."""
import argparse
import importlib.util
import io
from pathlib import Path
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

    def test_members(self):
        for files in (dict(FILES, zxsh=FILES['zxsht']), dict(FILES, zxsh=b'wrong'),
                      {'zxsh': FILES['zxsh']}, {**FILES, '../xsh': b'x'}, {**FILES, 'manifest.json': b'x'}):
            data = bundle(files)
            with self.assertRaises(ValueError):
                trial.verify(data, trial.digest(data), REVISION, PIN)


if __name__ == '__main__':
    unittest.main()
