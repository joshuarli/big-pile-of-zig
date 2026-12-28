from pathlib import Path
from collections import Counter
import re
import sys
import json

root = Path(sys.argv[1])
counts = Counter()
per = {}
# A source census, not a syntax tree or executable reachability audit.
# All tests in this pin have their opening brace on the declaration line.
for p in sorted(root.rglob("*.zig")):
    rel = p.relative_to(root)
    lines = p.read_text().splitlines()
    n = len(lines)
    counts["all"] += n
    counts["files"] += 1
    if rel.parts[0] != "src":
        counts["outside_src"] += n
        continue
    if p.stem.endswith("_bench") or p.stem == "bench":
        counts["bench"] += n
        continue
    counts["src_other"] += n
    depth = 0
    inside = False
    tests = set()
    for i, line in enumerate(lines):
        t = line.lstrip()
        # Strip whole multiline-string lines, regular string and char
        # literals, and line comments. Braces in those are not syntax.
        code = "" if t.startswith("\\\\") else re.sub(
            r'"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|//.*', "", line
        )
        if not inside and re.match(r"\s*test(?:\s|\{|$)", code):
            if "{" not in code:
                raise RuntimeError((str(rel), i + 1, "test declaration lacks opening brace"))
            inside = True
            depth = 0
            counts["test_declarations"] += 1
        if inside:
            tests.add(i)
            depth += code.count("{") - code.count("}")
            if depth < 0:
                raise RuntimeError((str(rel), i + 1, "unbalanced test"))
            if depth == 0:
                inside = False
    if inside:
        raise RuntimeError((str(rel), "unterminated test"))
    counts["test_blocks"] += len(tests)
    comment_blank = sum(
        1 for i, line in enumerate(lines)
        if i not in tests and (not line.strip() or line.lstrip().startswith("//"))
    )
    counts["comment_blank_non_test"] += comment_blank
    residual = n - len(tests) - comment_blank
    counts["residual_code"] += residual
    key = rel.parts[1].removesuffix(".zig")
    v = per.setdefault(key, Counter())
    v["lines"] += n
    v["test_blocks"] += len(tests)
    v["non_test_nonblank_comment"] += residual
assert counts["all"] == sum(counts[k] for k in (
    "outside_src", "bench", "test_blocks", "comment_blank_non_test", "residual_code"
))
print(json.dumps({"totals": dict(counts), "modules": {k: dict(v) for k, v in sorted(per.items())}}, indent=2))
