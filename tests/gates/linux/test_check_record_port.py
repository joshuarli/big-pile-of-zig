#!/usr/bin/env python3
"""Strict differential migration fixture. Existing Python remains authoritative."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

PIN = "4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f"
HERE = Path(__file__).resolve().parent


def fixtures() -> list[tuple[str, str, str]]:
    valid = {"revision": "abc", "compiler": "0.17.1", "counts": {"native": 1, "emulated": 2}}
    rows = []

    def add(name, value, expected="abc", raw=False):
        rows.append((name, value if raw else json.dumps(value, separators=(",", ":")), expected))

    add("valid", valid)
    add("unexpected revision", valid, "other")
    add("unknown fields", {**valid, "extra": {"ignored": True}})
    for root in [[], [1], None, True, False, 0, 2.5, "text"]:
        add("root " + repr(root), root)
    for key in ["revision", "compiler", "counts"]:
        copy = valid.copy()
        del copy[key]
        add("missing " + key, copy)
    for key in ["revision", "compiler"]:
        for value in ["", None, True, 0, 2.5, {}, []]:
            add(key + " " + repr(value), {**valid, key: value})
    for value in [None, True, 0, 1.2, [], [1], "foo"]:
        add("counts " + repr(value), {**valid, "counts": value})
    for key in ["native", "emulated"]:
        for value in [None, True, False, 1.0, 0.5, "1", {}, []]:
            add(key + " " + repr(value), {**valid, "counts": {**valid["counts"], key: value}})
        counts = valid["counts"].copy()
        del counts[key]
        add("missing " + key, {**valid, "counts": counts})
    for a, b in [(0, 0), (-1, 0), (-2, 3), (1, -2), (0, 12), (12, 0), (30, 60)]:
        add(f"counts {a},{b}", {**valid, "counts": {"native": a, "emulated": b}})
    add("wrong compiler", {**valid, "compiler": "0.17.2"})
    add("both wrong", {**valid, "compiler": "0.17.2", "revision": "bad"})
    add("duplicate field", '{"revision":"other","revision":"abc","compiler":"0.17.1",'
        '"counts":{"native":1,"emulated":0}}', raw=True)
    add("max signed integer", {**valid, "counts": {"native": 9223372036854775807, "emulated": 0}})
    add("sum positive overflow", {**valid, "counts": {"native": 9223372036854775807, "emulated": 1}})
    add("sum negative overflow", {**valid, "counts": {"native": -9223372036854775808, "emulated": -1}})
    add("outside signed field", {**valid, "counts": {"native": 9223372036854775808, "emulated": 0}})
    add("large unknown field", {**valid, "unknown": 9223372036854775808})
    for bad in ["", "{", "[1,]", "{} {}", "false trailing"]:
        add("bad JSON " + repr(bad), bad, raw=True)
    add("NaN count", '{"revision":"abc","compiler":"0.17.1","counts":{"native":NaN,"emulated":1}}', raw=True)
    return rows


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("xsh", type=Path, help="pinned published b293 Linux x86-64 runtime")
    args = parser.parse_args()
    with args.xsh.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != PIN:
            parser.error("wrong XSH product; use the published b293 Linux x86-64 binary")
    expected_path, actual_path = HERE / "check_record.py", HERE / "check_record.xsh"
    expected = [sys.executable, str(expected_path)]
    actual = [str(args.xsh.resolve()), str(actual_path), "--"]
    compared = 0
    diffs = 0

    def compare(name: str, argv: list[str], cwd: Path, revision: str | None = None) -> None:
        nonlocal compared, diffs
        env = os.environ.copy()
        env.pop("EXPECTED_REVISION", None)
        if revision is not None:
            env["EXPECTED_REVISION"] = revision

        def run(command: list[str], path: Path) -> tuple[int, str, str]:
            result = subprocess.run(command + argv, cwd=cwd, env=env,
                                    capture_output=True, text=True, timeout=15, check=False)
            # The usage program name is intentionally different. No other normalization.
            return (result.returncode, result.stdout, result.stderr.replace(f"usage: {path} ", "usage: CHECKER "))

        left, right = run(expected, expected_path), run(actual, actual_path)
        compared += 1
        if left != right:
            diffs += 1
            print(json.dumps({"fixture": name, "legacy": left, "xsh": right}, ensure_ascii=False))

    with tempfile.TemporaryDirectory(prefix="bpoz331-check-record-") as temporary:
        root = Path(temporary)
        results = root / "results.json"
        for name, payload, revision in fixtures():
            results.write_text(payload)
            compare(name, [str(root), revision], root)
        results.unlink()
        missing = root / "absent"
        cli = [
            ("no args", [], None), ("one arg no revision", [str(missing)], None),
            ("too many", ["a", "b", "c"], None),
            ("env revision", [str(missing)], "abc"),
            ("relative dot", ["./missing", "abc"], None),
            ("empty dir", ["", "abc"], None),
            ("absolute missing", [str(missing), "abc"], None),
            ("parent segments", ["./foo//bar/../baz", "abc"], None),
            ("double root", ["//nonexistent-bpoz-record-fixture", "abc"], None),
            ("triple root", ["///nonexistent-bpoz-record-fixture", "abc"], None),
        ]
        for name, argv, revision in cli:
            compare(name, argv, root, revision)
        results.mkdir()
        compare("record is directory", [str(root), "abc"], root)
        results.rmdir()
        target = root / "symlink-target"
        target.write_text(fixtures()[0][1])
        results.symlink_to(target)
        compare("record is file symlink", [str(root), "abc"], root)
    print(f"{compared - diffs}/{compared} exact CLI results; {diffs} divergences")
    return int(bool(diffs))


if __name__ == "__main__":
    sys.exit(main())
