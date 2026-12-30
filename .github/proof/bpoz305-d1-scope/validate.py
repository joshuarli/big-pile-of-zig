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

def compiler_args(e, source, retained_compiler=None):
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
    pinned = "54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35"
    if retained_compiler is None:
        assert sha(Path(argv[0])) == pinned
    else:
        # Retrospective replay: compare the archived compiler path/hash witness
        # and independently authenticate an exact local copy; do not claim it ran.
        witness = (e / "zig.sha256").read_text().split()
        assert witness == [pinned, argv[0]], witness
        assert sha(retained_compiler) == pinned
        assert (e / "driver.revision").read_text().strip() == "d50e1aa7b5bb425157f94aecdb8705e50bc705ad"
        assert argv[0] == str(source / ".work/toolchain/linux-x86_64-ad95fc0936d90300fbedd1f58afc65ff58bc1a51b14b15dc5e9354eacf4ad335/bin/zig")
    assert only_option(argv, "--name") == "d1-scope-unit"
    # Zig module options apply to the following -M declaration, not every module.
    # Bind the single root declaration first; nested dependencies have their own
    # target flags, including the regex donor kernels and walker Linux bounds.
    root_indices = [i for i, a in enumerate(argv) if a.startswith("-Mroot=")]
    assert len(root_indices) == 1
    root_i = root_indices[0]
    assert not any(a.startswith("-M") for a in argv[2:root_i])
    assert only_option(argv[2:root_i], "-target") == "x86_64-linux-musl"
    assert argv[2:root_i].count("-Osafe") == 1
    assert not any(a.startswith("-O") and a != "-Osafe" for a in argv[2:root_i])
    root = [argv[root_i].removeprefix("-Mroot=")]
    # Preserve all dependency target tokens and module identities in the raw
    # argv. Only the three exact bounded dependency declarations are admitted.
    start = root_i + 1
    target_witness = []
    bounded = {
        "kernels_x86_ssse3=../../libs/regex/donor/src/kernels/x86_ssse3.zig",
        "kernels_x86_avx2=../../libs/regex/donor/src/kernels/x86_avx2.zig",
        "walker=../../libs/walk/src/walker.zig",
    }
    for i in range(start, len(argv)):
        if not argv[i].startswith("-M"):
            continue
        mod = argv[i][2:].split("=", 1)[0]
        targets = [argv[j+1] for j in range(start, i) if argv[j] == "-target"]
        assert len(targets) <= 1, (mod, targets)
        if targets:
            assert targets[0] == "x86_64-linux-musl" or (argv[i][2:] in bounded and targets[0] == "x86_64-linux.5.10...7.2-musl"), (mod, targets)
            target_witness.append((mod, targets[0]))
        start = i + 1
    assert "-target" not in argv[start:]
    (e / "dependency-targets.json").write_text(json.dumps(target_witness, indent=2) + "\n")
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
    assert len(sys.argv) in (4, 6)
    e, source, binary = map(Path, sys.argv[1:4])
    retained_compiler = None
    if len(sys.argv) == 6:
        assert sys.argv[4] == "--retained"
        retained_compiler = Path(sys.argv[5])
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
    compiler_args(e, source, retained_compiler)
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

