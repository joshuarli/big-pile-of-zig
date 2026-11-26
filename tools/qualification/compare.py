#!/usr/bin/env python3
"""Compare qualification result files and report exact counts."""

import re
import sys
from collections import Counter
from pathlib import Path


def read(path):
    return Path(path).read_text().splitlines()


def summary(mode, path):
    lines = read(path)
    counts = Counter()
    for line in lines:
        fields = line.split()
        if len(fields) < 2:
            raise SystemExit(f"compare: malformed result line: {line!r}")
        counts[fields[1]] += 1
    print(f"qualification: {mode} results pass={counts['pass']} fail={counts['fail']} skip={counts['skip']}")
    if counts["fail"]:
        for line in lines:
            if " fail " in line:
                print("compare: " + line, file=sys.stderr)
        raise SystemExit(1)
    if counts["pass"] == 0:
        print("compare: no passing cases", file=sys.stderr)
        raise SystemExit(1)


def differential(left_path, right_path):
    left = [line.split(maxsplit=2) for line in read(left_path)]
    right = [line.split(maxsplit=2) for line in read(right_path)]
    if len(left) != len(right):
        print(f"compare: record count differs: native={len(left)} graviola={len(right)}", file=sys.stderr)
        raise SystemExit(1)
    counts = Counter()
    mismatches = []
    for a, b in zip(left, right):
        if len(a) < 2 or len(b) < 2:
            raise SystemExit("compare: malformed differential result")
        detail_a = a[2] if len(a) > 2 else ""
        detail_b = b[2] if len(b) > 2 else ""
        if a[0] == b[0] and detail_a == detail_b:
            counts["agree"] += 1
        else:
            counts["disagree"] += 1
            if len(mismatches) < 10:
                mismatches.append((a, b))
    print(
        f"qualification: differential results agree={counts['agree']} "
        f"disagree={counts['disagree']} total={len(left)}"
    )
    for a, b in mismatches:
        print(f"compare: native={a} graviola={b}", file=sys.stderr)
    if counts["disagree"] or counts["agree"] == 0:
        raise SystemExit(1)


if __name__ == "__main__":
    mode = sys.argv[1]
    if mode == "vectors":
        summary("vectors", sys.argv[2])
    elif mode == "differential":
        differential(sys.argv[2], sys.argv[3])
    else:
        raise SystemExit(f"unknown mode {mode}")
