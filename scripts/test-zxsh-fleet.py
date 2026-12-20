"""Negative controls for the offline fleet comparison."""
from datetime import datetime, timezone
import json
from pathlib import Path
import runpy
import signal
import subprocess
import sys
import tempfile
import unittest

fleet = runpy.run_path(str(Path(__file__).with_name('zxsh-fleet.py')))
compare = fleet['comparable']


class Fleet(unittest.TestCase):
    def test_dist_requires_matching_locked_build_and_distinct_runtime(self) -> None:
        exe = Path(sys.executable)
        build = dict(xsh_commit=fleet['RUST'], target=fleet['DIST_TARGET'], profile='dist', rustc='rustc 1.95',
                     libc='musl', cflags='-march=x86-64-v3', rustflags=fleet['DIST_RUSTFLAGS'],
                     argv=fleet['DIST_ARGS'], cargo_lock_sha256='a' * 64, sha256=fleet['digest'](exe))
        reference = dict(sha256='b' * 64, provenance=dict(build=dict(cargo_lock_sha256='a' * 64)))
        receipt = dict(reference=reference)
        tool = fleet['production_tool']
        self.assertEqual(tool(exe, build, receipt)['bytes'], exe.stat().st_size)
        for invalid in (dict(xsh_commit='b' * 40), dict(profile='verification'), dict(argv=['cargo', 'build']),
                        dict(libc='other'), dict(cflags='-march=native'), dict(rustflags='-C target-cpu=native'),
                        dict(target='wrong'), dict(rustc=''), dict(cargo_lock_sha256='c' * 64), dict(sha256='d' * 64)):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                tool(exe, build | invalid, receipt)
        with self.assertRaises(ValueError):
            tool(exe, build, dict(reference=reference | dict(sha256=build['sha256'])))

    def test_cache_must_be_from_this_process_and_trusted_after_promotion(self) -> None:
        check = fleet['check_cache']
        cold = dict(lookup='miss', store='stored', proof='none')
        promoted = dict(lookup='hit', store='none', proof='promoted')
        trusted = promoted | dict(proof='trusted')
        receipt = dict(receipt='xsh-prepared-cache', version=1, policy='default', pid=9, entry=trusted)
        row = dict(pid=9, cache_bytes=100, cache_receipt=receipt)
        check(row | dict(cache_receipt=receipt | dict(entry=cold)), -2)
        check(row | dict(cache_receipt=receipt | dict(entry=promoted)), -1)
        check(row, 0)
        for invalid in (dict(pid=10), dict(canceled=True), dict(entry=promoted), dict(preparations=[cold])):
            with self.assertRaises(ValueError):
                check(row | dict(cache_receipt=receipt | invalid), 0)
        with self.assertRaises(ValueError):
            check(row | dict(cache_receipt=None), 0)

    def test_throughput_uses_total_time_and_pairs_whole_batches(self) -> None:
        fast = dict(cpu_ns=1000000000, wall_ns=2000000000)
        slow = dict(cpu_ns=3000000000, wall_ns=6000000000)
        totals = fleet['throughput'](dict(reference=[fast, slow], candidate=[slow, slow]))
        self.assertEqual(totals['reference']['invocations'], 8)
        self.assertEqual(totals['reference']['per_wall_second'], 1)
        self.assertEqual(totals['reference']['per_cpu_second'], 2)
        self.assertEqual(totals['cpu_ratio'], dict(median=2, minimum=1, maximum=3))

    def test_repeated_operations_check_actual_results(self) -> None:
        row = dict(status=0, stderr='', problems=[], stdout='code=false\ngroups={"code":false}\n')
        self.assertEqual(compare('paths', row), row['stdout'])
        self.assertEqual(compare('aggregate', dict(status=1, stderr='not ok: ci-filter failure\n',
                                                   problems=[], stdout='')), '')
        for case, changed in [('paths', 'code=true\n'), ('aggregate', ''), ('languages', '[]'),
                              ('workflows', '{"paths":[],"problems":[]}')]:
            with self.assertRaises(ValueError):
                compare(case, row | dict(stdout=changed))

    def test_interrupted_runner_reaps_orphan_and_stops_before_next_sample(self) -> None:
        script = Path(fleet['__file__']).resolve()
        exe = Path(sys.executable)
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / 'work').mkdir()
            entry = root / 'source/stuff/xsh/repomod/cli.xsh'
            entry.parent.mkdir(parents=True)
            entry.write_text(
                'import os, signal, subprocess\n'
                'subprocess.Popen(["sleep", "10"], start_new_session=True)\n'
                'os.kill(os.getppid(), signal.SIGINT)\n')
            meta = dict(script_sha256=fleet['digest'](script),
                        tools=dict(reference=dict(path=str(exe), sha256=fleet['digest'](exe))))
            (root / 'inputs.json').write_text(json.dumps(meta))
            run = subprocess.run([exe, '-I', script, '--measure', root], capture_output=True, timeout=5)
            self.assertEqual(run.returncode, -signal.SIGINT, run.stderr)
            self.assertIn(b'interrupted', run.stderr)
            row = json.loads((root / 'samples.jsonl').read_text())
            self.assertIn('live descendants', row['problems'][0])
            self.assertFalse((root / 'pending.json').exists())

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
