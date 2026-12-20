#!/usr/bin/env python3
import subprocess, sys
from pathlib import Path

root = Path('/home/josh/repos/big-pile-of-zig')
ref = root/'.work/tmp/reference-attempt-no-rustflags/xsht'
cand = root/'apps/zxsh/zig-out/bin/zxsht'
outdir = root/'.work/tmp/pure-diff-current'
outdir.mkdir(parents=True, exist_ok=True)
sources = sorted((root/'.work/tmp/pure-parity-matrix').glob('*.xsh')) + sorted((root/'.work/tmp/pure-fuzz-probes').glob('*.xsh'))
rule = 'lint.prefer-inferred-pure-return'

def run(tool, path):
    return subprocess.run([str(tool), 'lint', '--fix', '--only', rule, str(path)], stdout=subprocess.PIPE, stderr=subprocess.PIPE)

def digest(result, path):
    lines = result.stderr.decode('utf-8', 'replace').splitlines()
    lines = [line for line in lines if not line.startswith('xsht lint: ')]
    return result.returncode, lines, path.read_bytes()

mismatches = []
for index, source in enumerate(sources):
    probe = outdir/f'{index:02d}-{source.name}'
    original = source.read_bytes()
    try:
        probe.write_bytes(original)
        first = digest(run(ref, probe), probe)
        probe.write_bytes(original)
        second = digest(run(cand, probe), probe)
        if first != second:
            mismatches.append((source.name, first, second))
    finally:
        probe.write_bytes(original)
print(f'{len(sources)} probes; {len(mismatches)} mismatches')
for name, first, second in mismatches:
    print(f'--- {name}')
    print('ref rc', first[0], 'cand rc', second[0])
    print('ref stderr', first[1])
    print('cand stderr', second[1])
    print('ref bytes', first[2].decode('utf-8','replace'))
    print('cand bytes', second[2].decode('utf-8','replace'))
sys.exit(1 if mismatches else 0)
