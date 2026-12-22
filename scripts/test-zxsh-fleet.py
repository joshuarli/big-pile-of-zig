"""Negative controls for the offline fleet comparison."""
from contextlib import redirect_stderr, redirect_stdout
from datetime import datetime, timezone
from functools import partial
from io import StringIO
import json
from pathlib import Path
import runpy
import signal
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

# Stands in for either interpreter on the paths and languages cases, by file name. Caches when its own settings
# ask for it and reports what it did. A file named after it with a fault suffix makes it misbehave.
STAND_IN = """#!/bin/sh
case $0 in
    *rust | *shipped) dir=$HOME/.cache/xsh/prepared name=$(printf %064d 7).whole.xshprep on=1 ;;
    *) dir=$HOME/.cache/zxsh/prepared name=$(printf %064d 7).zxshprep on=
       [ "$XSH_PREPARED_CACHE" != on ] || [ -n "$XSH_PREPARED_CACHE_RECEIPT" ] || on=1 ;;
esac
status=disabled work=1
if [ -n "$on" ]; then
    status=hit work=0
    if [ ! -e "$dir/$name" ] || [ -e "$0.stale" ]; then
        status=miss work=1
        parts=$name
        case $0-$* in *zxsh-*language-tags*) parts="$name $(printf %064d 8).zxshprep $(printf %064d 9).zxshprep" ;; esac
        mkdir -p "$dir" && for part in $parts; do echo entry > "$dir/new" && mv "$dir/new" "$dir/$part"; done
        case $0 in *zxsh) echo id > "$dir/.exe-id-v1" ;; esac
    fi
fi
[ ! -e "$0.stray" ] || : > "$HOME/leaked.tmp"
[ -z "$ZXSH_PREP_PROFILE_FILE" ] || cat > "$ZXSH_PREP_PROFILE_FILE" <<END
{"cache_status":"$status","verify_cpu_ns":1,"cache_decode_cpu_ns":1,"parse_cpu_ns":$work,"check_cpu_ns":$work,"lower_cpu_ns":$work}
END
if [ -n "$XSH_PREPARED_CACHE_RECEIPT" ]; then
    store=none proof=none
    if [ $status = miss ]; then store=stored
    elif [ -e "$HOME.promoted" ]; then proof=trusted
    else proof=promoted; : > "$HOME.promoted"; fi
    cat > "$XSH_PREPARED_CACHE_RECEIPT" <<END
{"receipt":"xsh-prepared-cache","version":1,"pid":$$,"policy":"default",
"entry":{"lookup":"$status","store":"$store","proof":"$proof"},
"modules":{"disabled":0,"miss":0,"rejected":0},"units":{"built":0}}
END
fi
[ ! -e "$0.wrong" ] || echo
case $* in
    *language-tags*) echo '[{"rule":"language-tags","repository":"laputa-systems/buildlib","message":"XSH source is present but the catalog has no xsh tag"}]' ;;
    *) echo code=false; echo 'groups={"code":false}' ;;
esac
"""


def stand_in(path: Path) -> Path:
    path.write_text(STAND_IN)
    path.chmod(0o755)
    return path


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

    def test_shipped_runtime_is_the_pinned_release_executable(self) -> None:
        exe = Path(sys.executable).resolve()
        tool = fleet['shipped_tool']
        with self.assertRaises(ValueError):
            tool(exe)
        with patch.dict(tool.__globals__, SHIPPED_SHA256=fleet['digest'](exe)):
            self.assertEqual(tool(exe)['revision'], fleet['SHIPPED'])
        with tempfile.NamedTemporaryFile() as plain, self.assertRaisesRegex(ValueError, 'not executable'):
            with patch.dict(tool.__globals__, SHIPPED_SHA256=fleet['digest'](Path(plain.name))):
                tool(Path(plain.name))
        run = subprocess.run([exe, '-I', fleet['__file__'], '--receipt', 'r', '--xsh', 'x', '--stuff', 's', '--buildlib', 'b',
                              '--shipped-xsh', 'x'], capture_output=True, text=True)
        self.assertEqual(run.returncode, 2)
        self.assertIn('--shipped-xsh requires --production-xsh', run.stderr)

    def test_each_mode_selects_only_its_own_cache_settings(self) -> None:
        record = Path('/run/record.json')
        env = {launch: fleet['cache_env'](launch, record) for home in fleet['CACHE_HOMES'] for launch in home}
        receipt, profile = dict(XSH_PREPARED_CACHE_RECEIPT=str(record)), dict(ZXSH_PREP_PROFILE_FILE=str(record))
        cached = dict(XSH_PREPARED_CACHE='on')
        self.assertEqual(env, {
            'rust-cold': receipt, 'rust-promote': receipt, 'rust-warm': receipt,
            'zxsh-off': {}, 'zxsh-off-profile': profile, 'zxsh-fill': cached, 'zxsh-warm': cached,
            'zxsh-warm-profile': cached | profile, 'zxsh-fill-profile': cached | profile,
            'shipped-cold': receipt, 'shipped-promote': receipt, 'shipped-warm': receipt})
        for probe in ('reference', 'candidate', 'shipped'):
            self.assertEqual(fleet['cache_env'](probe, record), {})
        self.assertFalse([launch for launch in fleet['MEASURED'] if 'profile' in launch or 'promote' in launch])

    def test_rust_cache_must_be_from_this_process_and_trusted_after_promotion(self) -> None:
        check = fleet['check_rust_cache']
        cold = dict(lookup='miss', store='stored', proof='none')
        promoted = dict(lookup='hit', store='none', proof='promoted')
        trusted = promoted | dict(proof='trusted')
        idle = dict(modules=dict(disabled=0, miss=0, rejected=0), units=dict(built=0))
        receipt = dict(receipt='xsh-prepared-cache', version=1, policy='default', pid=9, entry=trusted, **idle)
        row = dict(pid=9, cache_bytes=100, cache_record=receipt)
        for tool in ('rust', 'shipped'):
            check(row | dict(cache_record=receipt | dict(entry=cold)), tool + '-cold')
            check(row | dict(cache_record=receipt | dict(entry=promoted)), tool + '-promote')
            check(row, tool + '-warm')
            with self.assertRaises(ValueError):
                check(row | dict(cache_record=receipt | dict(entry=promoted)), tool + '-warm')
            with self.assertRaises(ValueError):
                check(row, tool + '-cold')
        for invalid in (dict(pid=10), dict(canceled=True), dict(entry=promoted), dict(preparations=[cold]),
                        dict(modules=idle['modules'] | dict(miss=1)), dict(units=dict(built=1))):
            with self.assertRaises(ValueError):
                check(row | dict(cache_record=receipt | invalid), 'rust-warm')
        for entry in (trusted, promoted, cold | dict(store='store_failed'), cold | dict(lookup='rejected')):
            with self.assertRaises(ValueError):
                check(row | dict(cache_record=receipt | dict(entry=entry)), 'rust-cold')
        with self.assertRaises(ValueError):
            check(row | dict(cache_record=None), 'rust-warm')

    def test_zxsh_warm_requires_an_untouched_entry_and_a_verified_hit(self) -> None:
        check = partial(fleet['check_zxsh_cache'], 'paths')
        area = '.cache/zxsh/prepared/'
        files = {area + '.exe-id-v1': [80, 1, 5], area + 'a' * 64 + '.zxshprep': [900, 2, 6]}
        refilled = files | {area + 'a' * 64 + '.zxshprep': [900, 3, 7]}
        profile = dict(cache_status='hit', verify_cpu_ns=5, cache_decode_cpu_ns=4, parse_cpu_ns=0, check_cpu_ns=0, lower_cpu_ns=0)
        off = dict(cache_before={}, cache_files={}, cache_record=None)
        fill = off | dict(cache_files=files)
        warm = dict(cache_before=files, cache_files=files, cache_record=None)
        check(off, 'zxsh-off')
        check(off | dict(cache_record=profile | dict(cache_status='disabled')), 'zxsh-off-profile')
        check(fill, 'zxsh-fill')
        check(fill | dict(cache_record=profile | dict(cache_status='miss')), 'zxsh-fill-profile')
        check(warm, 'zxsh-warm')
        check(warm | dict(cache_record=profile), 'zxsh-warm-profile')
        two, three = [files | {f'{area}{str(i) * 64}.zxshprep': [900, i, 6] for i in range(3, end)} for end in (4, 5)]
        for case, stored in dict(paths=files, aggregate=files, workflows=three, languages=three).items():
            for found in (files, two, three, three | {area + 'f' * 64 + '.zxshprep': [900, 9, 6]}):
                for launch, row in [('zxsh-fill', off | dict(cache_files=found)),
                                    ('zxsh-warm', dict(cache_before=found, cache_files=found, cache_record=None))]:
                    if found == stored:
                        fleet['check_zxsh_cache'](case, row, launch)
                    else:
                        with self.subTest(case=case, launch=launch, found=found), self.assertRaisesRegex(ValueError, 'prepared entries'):
                            fleet['check_zxsh_cache'](case, row, launch)
        for launch, row in [
            ('zxsh-off', fill), ('zxsh-off-profile', off | dict(cache_record=profile)),
            ('zxsh-fill', off), ('zxsh-fill', warm), ('zxsh-fill-profile', fill | dict(cache_record=profile)),
            ('zxsh-warm', off), ('zxsh-warm', fill), ('zxsh-warm', warm | dict(cache_files=refilled)),
            ('zxsh-warm-profile', warm),
            *[('zxsh-warm-profile', warm | dict(cache_record=profile | change)) for change in (
                dict(cache_status='miss'), dict(cache_status='disabled'), dict(verify_cpu_ns=0), dict(cache_decode_cpu_ns=0),
                dict(parse_cpu_ns=1), dict(check_cpu_ns=1), dict(lower_cpu_ns=1))],
        ]:
            with self.subTest(launch=launch, row=row), self.assertRaises(ValueError):
                check(row, launch)

    def test_samples_observe_fills_hits_refills_and_stray_files(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            exe = stand_in(root / 'zxsh')

            def run(home: str, launch: str) -> dict:
                row = fleet['sample']('paths', root, dict(path=str(exe)), root / home, launch)
                compare('paths', row)
                fleet['check_zxsh_cache']('paths', row, launch)
                return row

            for home in fleet['CACHE_HOMES'][1:4]:
                rows = [run(home[0], launch) for launch in home]
                self.assertEqual([bool(row['cache_bytes']) for row in rows], ['off' not in launch for launch in home])
            (root / 'zxsh.stale').touch()
            with self.assertRaisesRegex(ValueError, 'refilled'):
                run('zxsh-fill', 'zxsh-warm')
            (root / 'zxsh.stale').unlink()
            (root / 'zxsh.stray').touch()
            with self.assertRaisesRegex(ValueError, 'lifecycle'):
                run('zxsh-fill', 'zxsh-warm')

    def test_measure_orders_modes_and_withholds_figures_after_any_failure(self) -> None:
        def measure(*faults: str, case: str = 'paths', shipped: bool = True) -> tuple[int, list[dict], dict]:
            with tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                (root / 'work').mkdir()
                names = dict(reference='rust', candidate='zxsh') | (dict(shipped='shipped') if shipped else {})
                tools = {role: stand_in(root / name) for role, name in names.items()}
                for fault in faults:
                    (root / fault).touch()
                (root / 'inputs.json').write_text(json.dumps(dict(
                    script_sha256=fleet['digest'](Path(fleet['__file__'])), production_receipt_sha256='0' * 64,
                    tools={role: dict(path=str(exe), sha256=fleet['digest'](exe)) for role, exe in tools.items()})))
                cases = dict(WARM_CASES=(case,), CHECKS={})
                with patch.dict(fleet['measure'].__globals__, cases), redirect_stdout(StringIO()), redirect_stderr(StringIO()):
                    status = fleet['measure'](root)
                rows = [json.loads(line) for line in (root / 'samples.jsonl').read_text().splitlines()]
                return status, rows, json.loads((root / 'pending.json').read_text())

        status, rows, result = measure()
        self.assertEqual((status, result['differences']), (0, []))
        forward = [launch for home in fleet['CACHE_HOMES'] for launch in home]
        backward = [launch for home in reversed(fleet['CACHE_HOMES']) for launch in home]
        self.assertEqual([row['launch'] for row in rows], (forward + backward) * 3)
        self.assertEqual(len({row['cwd'] for row in rows}), 6 * len(fleet['CACHE_HOMES']))
        modes = {'rust-cold', 'rust-warm', 'zxsh-off', 'zxsh-fill', 'zxsh-warm', 'shipped-cold', 'shipped-warm'}
        self.assertEqual(set(result['cases']['paths']) - {'cpu_ratios', 'profiles'}, modes)
        self.assertEqual(set(result['cases']['aggregate_throughput']) - {'cpu_ratios'}, modes)
        own = {'zxsh-off/rust-cold', 'zxsh-fill/rust-cold', 'zxsh-off/rust-warm', 'zxsh-warm/rust-warm', 'zxsh-warm/zxsh-off'}
        beside = {'shipped-cold/rust-cold', 'shipped-warm/rust-warm', 'zxsh-off/shipped-cold', 'zxsh-fill/shipped-cold',
                  'zxsh-off/shipped-warm', 'zxsh-warm/shipped-warm'}
        self.assertEqual(set(result['cases']['paths']['cpu_ratios']), own | beside)
        self.assertEqual(set(result['cases']['aggregate_throughput']['cpu_ratios']), own | beside)
        # Without the shipped runtime the other launches keep their order.
        status, rows, result = measure(shipped=False)
        self.assertEqual((status, [row['launch'] for row in rows]),
                         (0, [launch for launch in (forward + backward) * 3 if not launch.startswith('shipped')]))
        self.assertEqual(set(result['cases']['aggregate_throughput']) - {'cpu_ratios'},
                         {mode for mode in modes if not mode.startswith('shipped')})
        self.assertEqual(set(result['cases']['aggregate_throughput']['cpu_ratios']), own)
        for faults in (['shipped.stale'], ['shipped.stray'], ['shipped.wrong'], ['rust.stale'],
                       ['zxsh.stale'], ['zxsh.stray'], ['zxsh.wrong'], ['rust.wrong', 'zxsh.wrong']):
            with self.subTest(faults=faults):
                status, rows, result = measure(*faults)
                self.assertEqual((status, result['cases'], len(rows)), (1, {}, 72))
                self.assertTrue(result['differences'])
        # A blank line is valid JSON padding, so only comparing the interpreters can notice it.
        self.assertEqual(measure(case='languages')[0], 0)
        status, _, result = measure('zxsh.wrong', case='languages')
        self.assertEqual((status, result['cases']), (1, {}))
        zxsh = 'zxsh-off, zxsh-off-profile, zxsh-fill, zxsh-warm, zxsh-warm-profile, zxsh-fill-profile'
        self.assertEqual(result['differences'][0], 'languages 0: different output from rust-cold: ' + zxsh)
        self.assertEqual(len(result['differences']), 6)
        self.assertEqual(measure('shipped.wrong', case='languages')[2]['differences'][0],
                         'languages 0: different output from rust-cold: shipped-cold, shipped-promote, shipped-warm')

    def test_lifecycle_probes_measure_every_runtime(self) -> None:
        self.assertEqual([home for home, in fleet['PROBE_HOMES']], ['reference', 'candidate', 'shipped'])
        self.assertLessEqual({'reference', 'candidate', 'shipped'}, set(fleet['MEASURED']))
        rows = {role: [dict(cpu_ns=cpu)] for role, cpu in (('reference', 4), ('candidate', 1), ('shipped', 2))}
        self.assertEqual({name: ratio['median'] for name, ratio in fleet['cpu_ratios'](rows).items()},
                         {'candidate/reference': 0.25, 'shipped/reference': 0.5, 'candidate/shipped': 0.5})

    def test_throughput_uses_total_time_and_pairs_whole_batches(self) -> None:
        fast = dict(cpu_ns=1000000000, wall_ns=2000000000)
        slow = dict(cpu_ns=3000000000, wall_ns=6000000000)
        totals = fleet['throughput']({'rust-warm': [fast, slow], 'zxsh-warm': [slow, slow]})
        self.assertEqual(totals['rust-warm']['invocations'], 8)
        self.assertEqual(totals['rust-warm']['per_wall_second'], 1)
        self.assertEqual(totals['rust-warm']['per_cpu_second'], 2)
        self.assertEqual(totals['cpu_ratios'], {'zxsh-warm/rust-warm': dict(median=2, minimum=1, maximum=3)})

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

    def test_only_known_prepared_cache_files_are_accepted_for_their_runtime(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            rust, zxsh = root / '.cache/xsh/prepared', root / '.cache/zxsh/prepared'
            entries = [rust / ('b' * 64 + '.whole.xshprep'), zxsh / ('c' * 64 + '.zxshprep'), zxsh / '.exe-id-v1']
            strays = [rust / 'leaked.tmp', zxsh / ('c' * 64 + '.zxshprep.tmp.9.0'), zxsh / 'notes']
            for path in (*entries, *strays):
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b'123')
            (zxsh / ('d' * 64 + '.zxshprep')).symlink_to(entries[1])

            def accepted(launch: str) -> list[Path]:
                return [root / name for name in fleet['prepared_files'](root, launch)]

            self.assertEqual(accepted('rust-warm'), entries[:1])
            self.assertEqual(accepted('reference') + accepted('shipped') + accepted('shipped-warm'), entries[:1] * 3)
            self.assertEqual(accepted('zxsh-warm-profile'), sorted(entries[1:]))
            self.assertEqual(accepted('zxsh-off') + accepted('candidate'), [])

    def test_missing_preserves_bytes(self):
        row = dict(status=1, stderr="repomod: no owned substitute for 'no-such-fleet-tool'\n", problems=[])
        self.assertNotEqual(compare('missing', dict(row, stdout='[]')), compare('missing', dict(row, stdout='[]\n')))
        with self.assertRaises(ValueError):
            compare('missing', dict(row, stdout='[1]'))


if __name__ == '__main__':
    unittest.main()
