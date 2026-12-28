#!/usr/bin/env python3
"""Compare every result against the exact generated protocol's record count."""

import re
import sys
from collections import Counter
from pathlib import Path


def read(path):
    raw = Path(path).read_bytes()
    if not raw or not raw.endswith(b"\n"):
        raise SystemExit(f"compare: empty or incomplete file: {path}")
    return raw.split(b"\n")[:-1]


def protocol(path, vectors):
    lines = read(path)
    if vectors:
        lines = [line for line in lines if line and not line.startswith(b"#")]
    elif any(not line or line.startswith((b"#", b"skip ")) for line in lines):
        raise SystemExit("compare: differential protocol must contain only case rows")
    if not lines:
        raise SystemExit("compare: empty protocol")
    return lines


def rows(path, expected_count):
    lines = read(path)
    if len(lines) != expected_count:
        raise SystemExit(
            f"compare: record count differs: {path}={len(lines)} "
            f"protocol={expected_count}"
        )
    for index, line in enumerate(lines, 1):
        fields = line.split(b" ")
        if len(fields) < 2 or fields[0] != str(index).encode("ascii") or b"" in fields:
            raise SystemExit(f"compare: malformed or nonsequential result: {path}:{index}")
        yield fields


def summary(mode, path, input_path):
    inputs = protocol(input_path, vectors=True)
    counts = Counter()
    for index, (fields, case) in enumerate(zip(rows(path, len(inputs)), inputs), 1):
        status = fields[1]
        parts = case.split()
        if not parts:
            raise SystemExit(f"compare: malformed protocol row: {input_path}:{index}")
        if parts[0] == b"skip":
            valid = len(parts) >= 2 and fields[1:] == [b"skip", parts[1]]
        elif status == b"pass":
            valid = len(fields) == 2
        elif status == b"fail":
            valid = (len(fields) == 4 and fields[2].startswith(b"expected=")
                     and fields[3].startswith(b"got="))
        else:
            valid = False
        if not valid:
            raise SystemExit(f"compare: malformed or unexpected vector result: {path}:{index}")
        counts[status] += 1
        if status == b"fail":
            print("compare: " + b" ".join(fields).decode("ascii"), file=sys.stderr)
    print(f"qualification: {mode} results pass={counts[b'pass']} fail={counts[b'fail']} skip={counts[b'skip']}")
    if counts[b"fail"] or counts[b"pass"] == 0:
        raise SystemExit(1)


# Both drivers emit one canonical result: accept, reject, a dash for an
# empty byte string, or lower-case hex containing whole bytes.
RESULT = re.compile(rb"(?:accept|reject|-|(?:[0-9a-f]{2})+)")


def differential(left_path, right_path, input_path):
    total = len(protocol(input_path, vectors=False))
    counts = Counter()
    for index, (native, oracle) in enumerate(zip(rows(left_path, total), rows(right_path, total)), 1):
        if any(len(fields) != 2 or RESULT.fullmatch(fields[1]) is None
               for fields in (native, oracle)):
            raise SystemExit(f"compare: malformed differential result at case {index}")
        if native[1] == oracle[1]:
            counts["agree"] += 1
        else:
            counts["disagree"] += 1
            if counts["disagree"] <= 10:
                print(f"compare: case={index} native={native[1]!r} graviola={oracle[1]!r}",
                      file=sys.stderr)
    print(
        f"qualification: differential results agree={counts['agree']} "
        f"disagree={counts['disagree']} total={total}"
    )
    if counts["disagree"] or counts["agree"] != total:
        raise SystemExit(1)


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode == "vectors" and len(sys.argv) == 4:
        summary("vectors", sys.argv[2], sys.argv[3])
    elif mode == "differential" and len(sys.argv) == 5:
        differential(sys.argv[2], sys.argv[3], sys.argv[4])
    else:
        raise SystemExit("usage: compare.py vectors RESULTS INPUT | differential NATIVE ORACLE INPUT")
