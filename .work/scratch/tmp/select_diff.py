#!/usr/bin/env python3
import subprocess
import sys

path = sys.argv[1]
markers = sys.argv[2:]
diff = subprocess.check_output(["git", "diff", "--", path], text=True)
lines = diff.splitlines(keepends=True)
first = next((index for index, line in enumerate(lines) if line.startswith("@@ ")), len(lines))
header = lines[:first]
hunks = []
start = first
for index in range(first + 1, len(lines) + 1):
    if index == len(lines) or lines[index].startswith("@@ "):
        if start != index:
            hunks.append(lines[start:index])
        start = index
selected = [hunk for hunk in hunks if any(marker in "".join(hunk) for marker in markers)]
if not selected:
    raise SystemExit(f"no hunks matched in {path}")
sys.stdout.write("".join(header) + "".join("".join(hunk) for hunk in selected))
