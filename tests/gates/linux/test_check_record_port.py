#!/usr/bin/env python3
"""Migration contract: exact valid/CLI legacy behavior, explicit malformed refusals."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

PIN = "4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f"
DIAGNOSTIC_PIN = "85fab28c92d4d875ac0fd361abc8efed91ea7b90073271fa2d506068744fb0b8"
HERE = Path(__file__).resolve().parent


def fixtures() -> list[tuple[str, str, str, str | None]]:
    valid = {"revision": "abc", "compiler": "0.17.1", "counts": {"native": 1, "emulated": 2}}
    rows = []

    def add(name, value, expected="abc", raw=False, malformed=None):
        rows.append((name, value if raw else json.dumps(value, separators=(",", ":")), expected, malformed))

    add("valid", valid)
    add("unexpected revision", valid, "other")
    add("unknown fields", {**valid, "extra": {"ignored": True}})
    for root in [[], [1], None, True, False, 0, 2.5, "text"]:
        add("root " + repr(root), root, malformed="malformed JSON object in {record}")
    for key in ["revision", "compiler", "counts"]:
        copy = valid.copy()
        del copy[key]
        error = f"missing string field {key} in {{record}}" if key != "counts" else "missing counts object in {record}"
        add("missing " + key, copy, malformed=error)
    for key in ["revision", "compiler"]:
        for value in ["", None, True, 0, 2.5, {}, []]:
            add(key + " " + repr(value), {**valid, key: value}, malformed=f"missing string field {key} in {{record}}")
    for value in [None, True, 0, 1.2, [], [1], "foo"]:
        add("counts " + repr(value), {**valid, "counts": value}, malformed="missing counts object in {record}")
    for key in ["native", "emulated"]:
        for value in [None, True, False, 1.0, 0.5, "1", {}, []]:
            add(key + " " + repr(value), {**valid, "counts": {**valid["counts"], key: value}},
                malformed="malformed execution counts in {record}")
        counts = valid["counts"].copy()
        del counts[key]
        add("missing " + key, {**valid, "counts": counts}, malformed="malformed execution counts in {record}")
    for a, b in [(0, 0), (-1, 0), (-2, 3), (1, -2), (0, 12), (12, 0), (30, 60)]:
        add(f"counts {a},{b}", {**valid, "counts": {"native": a, "emulated": b}},
            malformed="negative execution counts in {record}" if min(a, b) < 0 else None)
    add("wrong compiler", {**valid, "compiler": "0.17.2"})
    add("both wrong", {**valid, "compiler": "0.17.2", "revision": "bad"})
    add("duplicate field", '{"revision":"other","revision":"abc","compiler":"0.17.1",'
        '"counts":{"native":1,"emulated":0}}', raw=True, malformed="malformed JSON in {record}: duplicate key")
    add("max signed integer", {**valid, "counts": {"native": 9223372036854775807, "emulated": 0}})
    add("sum positive overflow", {**valid, "counts": {"native": 9223372036854775807, "emulated": 1}},
        malformed="execution count sum exceeds signed 64-bit range in {record}")
    add("sum negative overflow", {**valid, "counts": {"native": -9223372036854775808, "emulated": -1}},
        malformed="negative execution counts in {record}")
    add("outside signed field", {**valid, "counts": {"native": 9223372036854775808, "emulated": 0}},
        malformed="malformed JSON in {record}: integer exceeds i64")
    add("large unknown field", {**valid, "unknown": 9223372036854775808},
        malformed="malformed JSON in {record}: integer exceeds i64")
    for bad in ["", "{", "[1,]", "{} {}", "false trailing"]:
        add("bad JSON " + repr(bad), bad, raw=True, malformed="malformed JSON in {record}: ")
    add("NaN count", '{"revision":"abc","compiler":"0.17.1","counts":{"native":NaN,"emulated":1}}',
        raw=True, malformed="malformed JSON in {record}: ")

    # Producer-shaped controls: executed counts and fail/unavailable are
    # separate concepts, and repeated profiles remain separate rows.
    for name, profiles in [
        ("native passes", [("m0", "native", "pass"), ("m1", "native", "pass")]),
        ("native failure", [("m0", "native", "fail")]),
        ("emulated unavailable", [("m0", "emulated", "unavailable")]),
        ("repeated profile", [("m0", "native", "pass"), ("m0", "native", "pass")]),
    ]:
        add(name, {
            **valid, "host": "Linux:x86_64", "target": "x86_64-linux-musl", "execution": profiles[0][1],
            "capabilities": {"libc": "musl", "abi": "x86_64", "filesystem_block_bytes": 4096},
            "counts": {**{k: sum(row[1] == k for row in profiles) for k in ("native", "emulated")},
                       "cross_compiled": 0,
                       **{k: sum(row[2] == k for row in profiles)
                          for k in ("pass", "fail", "skip", "unavailable")}},
            "profiles": [{"profile": n, "execution": mode, "status": status} for n, mode, status in profiles],
        })
    return rows


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("xsh", type=Path, help="pinned published b293 Linux x86-64 runtime")
    parser.add_argument("--zxsh", type=Path, help="verified 5ede5607 experimental diagnostic runtime (not qualification)")
    args = parser.parse_args()
    candidates = [("xsh", args.xsh, PIN)]
    if args.zxsh is not None:
        candidates.append(("zxsh", args.zxsh, DIAGNOSTIC_PIN))
    for name, path, expected_sha in candidates:
        with path.open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != expected_sha:
                parser.error(f"wrong {name} product; use the exact pinned Linux x86-64 binary")
    expected_path, actual_path = HERE / "check_record.py", HERE / "check_record.xsh"
    expected = [sys.executable, str(expected_path)]
    compared = 0
    malformed_count = 0
    diffs = 0

    def compare(name: str, argv: list[str], cwd: Path, revision: str | None = None,
                malformed: str | None = None) -> None:
        nonlocal compared, malformed_count, diffs
        env = os.environ.copy()
        env.pop("EXPECTED_REVISION", None)
        if revision is not None:
            env["EXPECTED_REVISION"] = revision

        def run(command: list[str], path: Path) -> tuple[int, str, str]:
            result = subprocess.run(command + argv, cwd=cwd, env=env,
                                    capture_output=True, text=True, timeout=15, check=False)
            # The usage program name is intentionally different. No other normalization.
            return (result.returncode, result.stdout, result.stderr.replace(f"usage: {path} ", "usage: CHECKER "))

        # On valid inputs/CLI controls, preserve exact legacy output/status.
        # Malformed records have a new explicit fail-closed contract, not a
        # requirement to emulate permissive Python parsing or offset prose.
        left = run(expected, expected_path)
        row = {"fixture": name, "legacy": left}
        failed = False
        for label, path, _ in candidates:
            right = run([str(path.resolve()), str(actual_path), "--"], actual_path)
            row[label] = right
            if malformed is None:
                failed |= left != right
            else:
                prefix = "check-record: " + malformed.format(record=cwd / "results.json")
                if malformed.endswith(": "):
                    # Require actionable native parser detail, not a specific
                    # host engine's location message.
                    matches = right[2].startswith(prefix) and bool(right[2][len(prefix):].strip())
                elif malformed.startswith("malformed JSON in {record}: "):
                    matches = right[2].startswith(prefix)
                else:
                    matches = right[2] == prefix + "\n"
                failed |= right[0] != 1 or right[1] != "" or not matches
        if malformed is not None:
            malformed_count += 1
        compared += 1
        if failed:
            diffs += 1
            print(json.dumps(row, ensure_ascii=False))

    with tempfile.TemporaryDirectory(prefix="bpoz331-check-record-") as temporary:
        root = Path(temporary)
        results = root / "results.json"
        for name, payload, revision, malformed in fixtures():
            results.write_text(payload)
            compare(name, [str(root), revision], root, malformed=malformed)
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
        results.unlink()
        results.symlink_to(root / "missing-target")
        compare("record is dangling symlink", [str(root), "abc"], root)
        results.unlink()
        directory_target = root / "directory-target"
        directory_target.mkdir()
        results.symlink_to(directory_target, target_is_directory=True)
        compare("record is symlink to directory", [str(root), "abc"], root)
        results.unlink()
        intermediate = root / "symlink-hop"
        intermediate.symlink_to(target)
        results.symlink_to(intermediate)
        compare("record is chained file symlink", [str(root), "abc"], root)
        results.unlink()
    print(f"{compared - diffs}/{compared} CLI contract controls; {compared - malformed_count} exact legacy, "
          f"{malformed_count} strict malformed, {diffs} divergences, {len(candidates)} runtime(s)")
    return int(bool(diffs))


if __name__ == "__main__":
    sys.exit(main())
