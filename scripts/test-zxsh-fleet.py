"""Negative controls for the offline fleet comparison."""
from datetime import datetime, timezone
import json
from pathlib import Path
import runpy
import sys
import tempfile
import unittest

fleet = runpy.run_path(str(Path(__file__).with_name('zxsh-fleet.py')))
compare = fleet['comparable']


class Fleet(unittest.TestCase):
    def test_opt_in_requires_matching_clean_build(self):
        executable = Path(sys.executable)
        receipt = dict(target=fleet['RUST'], mode='selection', **{'class': 'qualifying'},
                       execution='linux-x86-64-fixture:' + fleet['FIXTURE'],
                       reference=dict(sha256=fleet['digest'](executable)))
        tools = fleet['tools']
        self.assertEqual(list(tools(receipt, executable, None)), ['reference'])
        candidate = Path('/bin/sh')
        receipt.update(candidate=dict(origin='build', sha256='0' * 64),
                       bpoz=dict(revision='f' * 40, dirty=False))
        with self.assertRaises(ValueError):
            tools(receipt, executable, candidate)
        receipt['candidate']['sha256'] = fleet['digest'](candidate)
        self.assertEqual(tools(receipt, executable, candidate)['candidate']['revision'], 'f' * 40)
        receipt['bpoz']['dirty'] = True
        with self.assertRaises(ValueError):
            tools(receipt, executable, candidate)

    def test_interruption_requires_signal_and_cleanup(self):
        row = dict(status=-15, signaled=True, stdout='', stderr='buildlib: interrupted; stopping checks\n', problems=[])
        self.assertEqual(compare('term', row), '')
        for change in (dict(status=1), dict(stderr=''), dict(signaled=False), dict(stdout='data'), dict(problems=['live child'])):
            with self.assertRaises(ValueError):
                compare('term', row | change)

    def test_timeout_preserves_child_result_and_checks_clock(self):
        def result(duration=1.1, name='child', cwd='/run'):
            report = dict(ready=False, observed_at=datetime.fromtimestamp(10, timezone.utc).isoformat(),
                          target=dict(cwd=cwd), results=[dict(name=name, state='failed', duration_seconds=duration, evidence='timed out')])
            return compare('timeout', dict(stdout=json.dumps(report), status=1, stderr='', problems=[],
                                           cwd='/run', started=9, ended=11, wall_ns=2_000_000_000))

        self.assertEqual(result(), result(1.2))
        with self.assertRaises(ValueError):
            result(name='other')
        for change in (dict(duration=0), dict(duration=4), dict(duration=float('nan')), dict(cwd='/wrong')):
            with self.assertRaises(ValueError):
                result(**change)

    def test_only_known_prepared_cache_files_are_counted(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            cache = root / '.cache/xsh/prepared'
            cache.mkdir(parents=True)
            (cache / ('b' * 64 + '.whole.xshprep')).write_bytes(b'123')
            (cache / 'leaked.tmp').write_bytes(b'unexpected')
            expected = set()
            self.assertEqual(fleet['prepared_bytes'](root, expected), 3)
            self.assertNotIn('.cache/xsh/prepared/leaked.tmp', expected)

    def test_missing_preserves_bytes(self):
        row = dict(status=1, stderr="repomod: no owned substitute for 'no-such-fleet-tool'\n", problems=[])
        self.assertNotEqual(compare('missing', dict(row, stdout='[]')), compare('missing', dict(row, stdout='[]\n')))
        with self.assertRaises(ValueError):
            compare('missing', dict(row, stdout='[1]'))


if __name__ == '__main__':
    unittest.main()
