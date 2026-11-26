#!/usr/bin/env python3
"""Independent bzip2 conformance for the ported codec.

The Zig oracle harness writes streams that the reference `bzip2` and Python's
`bz2` must decode, and reads streams those references wrote. Covers levels
1-9, concatenation, and rejection of malformed or truncated input.
"""

import bz2
import pathlib
import shutil
import subprocess
import sys
import tempfile
from typing import NoReturn

HARNESS = pathlib.Path("zig-out/bin/bzip2-oracle")
SCRATCH = pathlib.Path("../../.work/tmp/bzip2-oracle")


def fail(message: str) -> NoReturn:
    print(f"bzip2 oracle: {message}", file=sys.stderr)
    raise SystemExit(1)


def main() -> int:
    if not HARNESS.is_file():
        fail(f"missing harness {HARNESS}")
    bzip2 = shutil.which("bzip2")
    if bzip2 is None:
        fail("reference bzip2 is not on PATH")

    SCRATCH.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="run-", dir=SCRATCH) as dirname:
        root = pathlib.Path(dirname)
        payload = (
            b"bzip2 oracle: independent reference conformance\n" * 1200
            + bytes(range(256)) * 40
        )
        source = root / "plain.bin"
        source.write_bytes(payload)

        checked = 0
        for level in range(1, 10):
            ours = subprocess.check_output(
                [str(HARNESS), "encode", str(source), str(level)], timeout=120
            )
            if bz2.decompress(ours) != payload:
                fail(f"Python bz2 rejected our level {level} stream")
            reference = subprocess.check_output([bzip2, "-dc"], input=ours, timeout=120)
            if reference != payload:
                fail(f"bzip2 rejected our level {level} stream")

            theirs_path = root / f"ref-{level}.bz2"
            theirs_path.write_bytes(bz2.compress(payload, compresslevel=level))
            decoded = subprocess.check_output(
                [str(HARNESS), "decode", str(theirs_path)], timeout=120
            )
            if decoded != payload:
                fail(f"our decoder rejected Python bz2 level {level}")

            theirs_path.write_bytes(
                subprocess.check_output([bzip2, "-c", f"-{level}", str(source)], timeout=120)
            )
            decoded = subprocess.check_output(
                [str(HARNESS), "decode", str(theirs_path)], timeout=120
            )
            if decoded != payload:
                fail(f"our decoder rejected bzip2 level {level}")
            checked += 3

        level_one = subprocess.check_output([str(HARNESS), "encode", str(source), "1"], timeout=120)
        level_nine = subprocess.check_output(
            [str(HARNESS), "encode", str(source), "9"], timeout=120
        )
        joined = level_one + level_nine
        joined_path = root / "concatenated.bz2"
        joined_path.write_bytes(joined)
        if bz2.decompress(joined) != payload * 2:
            fail("Python bz2 rejected concatenated streams")
        if subprocess.check_output([bzip2, "-dc"], input=joined, timeout=120) != payload * 2:
            fail("bzip2 rejected concatenated streams")
        decoded_joined = subprocess.check_output(
            [str(HARNESS), "decode", str(joined_path)], timeout=120
        )
        if decoded_joined != payload * 2:
            fail("our decoder rejected concatenated streams")
        checked += 3

        big = subprocess.check_output(
            [str(HARNESS), "encode", str(source), "2", "--concatenated"], timeout=120
        )
        big_path = root / "multi-block.bz2"
        big_path.write_bytes(big)
        if subprocess.check_output([bzip2, "-dc"], input=big, timeout=120) != payload:
            fail("bzip2 rejected our multi-block concatenated stream")
        checked += 1

        cases = {
            "bad magic": b"XZh9" + level_one[4:],
            "bad level": level_one[:3] + b"0" + level_one[4:],
            "truncated": level_one[:-12],
            "trailing": level_one + b"junk",
            "crc": level_one[: len(level_one) // 2]
            + bytes([level_one[len(level_one) // 2] ^ 0x40])
            + level_one[len(level_one) // 2 + 1 :],
            "empty": b"",
        }
        for name, data in cases.items():
            path = root / "malformed.bz2"
            path.write_bytes(data)
            ours = subprocess.run(
                [str(HARNESS), "decode", str(path)], capture_output=True, timeout=120
            )
            if ours.returncode == 0:
                fail(f"our decoder accepted {name}")
            if name in {"bad magic", "truncated", "crc", "empty"}:
                theirs = subprocess.run(
                    [bzip2, "-dc"], input=data, capture_output=True, timeout=120
                )
                if theirs.returncode == 0:
                    fail(f"reference bzip2 accepted {name}")
            checked += 1

    print(f"bzip2 oracle: {checked} independent checks passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
