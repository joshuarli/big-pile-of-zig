#!/usr/bin/env python3
"""Admit only the exact direct-eval D1 native unit artifact and raw results."""
import hashlib
import json
import re
import shlex
import sys
from pathlib import Path

NAMES = (
    "nested empty scope specialization matches actual generic report and failure state",
    "nested empty scope admission preserves allocation and rejects nonlocal state",
    "nested empty scope source programs match canonical evaluator",
)
EXPECTED = {"eval.test." + name for name in NAMES} | {"zxsh.test_0"}

def sha(path):
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()

def only_option(argv, opt):
    values = [argv[i + 1] for i, arg in enumerate(argv) if arg == opt and i + 1 < len(argv)]
    assert len(values) == 1, (opt, values)
    return values[0]

def compiler_args(e, source):
    raw = (e / "unit.build.log").read_text()
    commands = []
    for line in raw.splitlines():
        if line.startswith("info(verbose): "):
            argv = shlex.split(line.removeprefix("info(verbose): "))
            if len(argv) > 1 and argv[1] == "test":
                commands.append(argv)
            if len(argv) > 1 and argv[1] == "build-exe":
                assert not any(
                    a == "--name" and i + 1 < len(argv) and argv[i + 1] in
                    ("zxsh", "zxsht", "xsh-test-helper")
                    for i, a in enumerate(argv)
                ), "unexpected app executable compile"
            assert "test_paths" not in argv and not any(
                a.startswith("-Mtest_paths=") for a in argv
            ), "unexpected native product test_paths dependency"
    assert len(commands) == 1, ("actual test compiler invocations", len(commands))
    argv = commands[0]
    assert sha(Path(argv[0])) == "54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35"
    assert only_option(argv, "--name") == "d1-scope-unit"
    assert only_option(argv, "-target") == "x86_64-linux-musl"
    assert "-Osafe" in argv
    root = [a.removeprefix("-Mroot=") for a in argv if a.startswith("-Mroot=")]
    assert len(root) == 1
    path = Path(root[0])
    if not path.is_absolute():
        path = source / "apps/zxsh" / path
    assert path.resolve() == (source / "apps/zxsh/src/eval.zig").resolve()
    filters = [argv[i + 1] for i, a in enumerate(argv) if a == "--test-filter"]
    assert filters == list(NAMES), filters
    (e / "actual-compiler-argv.json").write_text(json.dumps(argv, indent=2) + "\n")
    return argv

def test_result(e):
    lines = [line for line in (e / "unit.run.log").read_text().splitlines() if line]
    seen, counters = [], {}
    index = 0
    test_line = re.compile(r"^([0-9]+)/([0-9]+) (.+?)\.\.\.(OK)?$")
    count_line = re.compile(
        r"^D1_SCOPE_COUNTS case=([0-2]) reference_reports=([0-9]+) candidate_reports=([0-9]+) specialized=([0-9]+)$"
    )
    while index < len(lines) and len(seen) < 4:
        m = test_line.fullmatch(lines[index])
        assert m, ("unrecognized test output", lines[index])
        ordinal, denominator, name, terminal = m.groups()
        assert int(ordinal) == len(seen) + 1 and int(denominator) == 4
        assert name in EXPECTED and name not in seen
        seen.append(name)
        index += 1
        if name == "eval.test." + NAMES[2]:
            assert terminal is None, "missing actual program counter receipts"
            for _ in range(3):
                c = count_line.fullmatch(lines[index])
                assert c, ("missing source counter", lines[index])
                case, reference, candidate, specialized = map(int, c.groups())
                assert case not in counters and reference == candidate and 0 < specialized <= candidate
                counters[case] = dict(reference_reports=reference, candidate_reports=candidate, specialized=specialized)
                index += 1
            assert lines[index] == "OK"
            index += 1
        else:
            assert terminal == "OK", ("case needs an actual pass", name)
    assert set(seen) == EXPECTED and set(counters) == {0, 1, 2}
    assert lines[index:] == ["All 4 tests passed."], lines[index:]
    return seen, counters

def main():
    e, source, binary = map(Path, sys.argv[1:])
    assert (e / "unit.build.status").read_text() == "0\n"
    assert (e / "unit.run.status").read_text() == "0\n"
    assert (e / "source-before.sha256").read_bytes() == (e / "source-after.sha256").read_bytes()
    assert (e / "source.revision").read_text().strip() == "d8059fcd201d569e036fe06de52376134135c7f6"
    assert (e / "source.tree").read_text().strip() == "0505aae945872310b03c66cb45ee151fd42f5b17"
    elf = (e / "unit.elf").read_text()
    assert "ELF64" in elf and "Advanced Micro Devices X86-64" in elf
    assert not re.search(r"\bINTERP\b|\(NEEDED\)", elf)
    digest = sha(binary)
    assert (e / "unit.binary.sha256").read_text().split()[0] == digest
    assert (e / "unit.binary.after.sha256").read_text().split()[0] == digest
    compiler_args(e, source)
    names, counters = test_result(e)
    # Actual linked unit receipt, no extrapolation to timing or shipping.
    result = {
        "source": (e / "source.revision").read_text().strip(),
        "tree": (e / "source.tree").read_text().strip(),
        "driver": (e / "driver.revision").read_text().strip(),
        "binary_sha256": digest,
        "names": names,
        "named_passes": len(NAMES),
        "anonymous_passes": 1,
        "scope_counts": counters,
        "oom_and_report_error_control": "linked actual machine test; injected report error is synthetic, not external writer failure",
        "scope": "direct-eval native musl source units, no product triplet, no timing",
    }
    (e / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps(result, indent=2))

if __name__ == "__main__":
    main()
