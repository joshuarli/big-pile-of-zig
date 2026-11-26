#!/usr/bin/env python3
"""Replay the imported donor corpus through the ported differential harnesses.

`deflate-puff` compares raw DEFLATE through puff.c with `compress.flate`.
`zstd-compare` decodes with `compress.zstd`; this script supplies the other
side from CPython's zstd bindings, as the donor's CMake/AFL setup supplied it
from its zstd submodule. Every case is counted as pass or fail; skips are
reported separately and never counted as passes.
"""

import argparse
import subprocess
import sys
from pathlib import Path

try:
    from compression import zstd
except ImportError:
    print("corpus-check: Python 3.14+ with compression.zstd is required", file=sys.stderr)
    raise SystemExit(2)


def run_case(executable: str, data: bytes) -> tuple[int, bytes, str]:
    process = subprocess.run(
        [executable], input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60
    )
    return process.returncode, process.stdout, process.stderr.decode("utf-8", "replace").strip()


def deflate_cases(executable: str, donor: Path) -> tuple[int, int, int, int]:
    passed = failed = skipped = 0
    files = sorted((donor / "inputs" / "deflate").iterdir())
    for path in files:
        if not path.is_file():
            skipped += 1
            continue
        code, _out, detail = run_case(executable, path.read_bytes())
        if code == 0:
            passed += 1
        else:
            failed += 1
            print("corpus-check: deflate {} failed: {}".format(path.name, detail), file=sys.stderr)
    return passed, failed, skipped, len(files)


def zstd_cases(executable: str, donor: Path) -> tuple[int, int, int, int]:
    passed = failed = skipped = 0
    files = sorted((donor / "inputs" / "zstandard").glob("*.zst"))
    for path in files:
        data = path.read_bytes()
        try:
            expected = zstd.decompress(data)
            reference_ok = True
        except zstd.ZstdError:
            expected = None
            reference_ok = False
        code, out, detail = run_case(executable, data)
        zig_ok = code == 0
        if reference_ok == zig_ok and (not reference_ok or out == expected):
            passed += 1
        else:
            failed += 1
            print(
                "corpus-check: zstd {} failed: reference accepted={}, zig accepted={}, {}".format(
                    path.name, reference_ok, zig_ok, detail
                ),
                file=sys.stderr,
            )
    return passed, failed, skipped, len(files)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--deflate-puff", required=True)
    parser.add_argument("--zstd-compare", required=True)
    parser.add_argument("--donor", required=True)
    args = parser.parse_args()
    donor = Path(args.donor)

    d_pass, d_fail, d_skip, d_total = deflate_cases(args.deflate_puff, donor)
    z_pass, z_fail, z_skip, z_total = zstd_cases(args.zstd_compare, donor)
    print(
        "corpus-check: deflate-puff {}/{} pass, {} fail, {} skip; "
        "zstd-compare {}/{} pass, {} fail, {} skip".format(
            d_pass, d_total, d_fail, d_skip, z_pass, z_total, z_fail, z_skip
        )
    )
    return 1 if d_fail or z_fail else 0


if __name__ == "__main__":
    raise SystemExit(main())
