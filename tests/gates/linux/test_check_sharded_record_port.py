#!/usr/bin/env python3
"""Structured-primary migration of the existing sharded native receipt corpus."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

import test_check_sharded_record as fixture

HERE = Path(__file__).resolve().parent
CHECKER = HERE / "check_sharded_record.xsh"
PIN = "4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f"
DIAGNOSTIC_PIN = "85fab28c92d4d875ac0fd361abc8efed91ea7b90073271fa2d506068744fb0b8"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("--zxsh", type=Path, required=True)
    parser.add_argument("--receipt", type=Path)
    parser.add_argument("--native-artifact-root", type=Path,
                        help="Already extracted, independently verified combined actual native artifact")
    parser.add_argument("--native-revision")
    args = parser.parse_args()
    if bool(args.native_artifact_root) != bool(args.native_revision):
        parser.error("supply both --native-artifact-root and --native-revision")
    arms = [("reference", args.reference.resolve(), PIN),
            ("zxsh", args.zxsh.resolve(), DIAGNOSTIC_PIN)]
    for name, executable, digest in arms:
        with executable.open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != digest:
                parser.error(f"wrong {name} product")

    rows = []
    legacy_run = fixture.run_validator

    def evaluate(root: Path, needle: str | None = None, arch: str = "amd64") -> None:
        legacy = legacy_run(root, arch)
        expected_code = int(needle is not None)
        if legacy.returncode != expected_code or (needle is not None and needle not in legacy.stderr):
            raise AssertionError(f"legacy fixture {root.name}: {legacy}")
        row = {"case": root.name, "arch": arch, "expected": needle,
               "legacy": [legacy.returncode, legacy.stdout, legacy.stderr]}
        for name, executable, _ in arms:
            env = {**os.environ, "QUALIFICATION_ARCH": arch}
            result = subprocess.run([str(executable), str(CHECKER), str(root), fixture.REVISION],
                                    cwd=fixture.REPO, env=env, text=True,
                                    capture_output=True, timeout=20, check=False)
            # Malformed parser offsets and prose are runtime specific. All
            # other old fixture messages, status and success output are exact.
            if needle == "malformed JSON":
                good = (result.returncode == 1 and not result.stdout and
                        result.stderr.startswith("check-sharded-record: malformed JSON in ") and
                        needle in result.stderr)
            else:
                good = ((result.returncode, result.stdout, result.stderr) ==
                        (legacy.returncode, legacy.stdout, legacy.stderr))
            row[name] = [result.returncode, result.stdout, result.stderr, good]
        rows.append(row)

    # Run every existing fixture without copying or weakening its construction.
    fixture.expect_pass = evaluate
    fixture.expect_fail = evaluate
    fixture.main()

    # Real JSON types and pathname coverage are qualification boundaries.
    # These focused mutations complement rather than replace legacy fixtures.
    with tempfile.TemporaryDirectory(prefix="bpoz331-sharded-migration-") as temporary:
        root = Path(temporary)
        valid = root / "valid"
        valid.mkdir()
        fixture.valid_fixture(valid)
        receipt = Path("tests-compress/execution/tests-compress.json")
        for case, mutate, needle in [
            ("bool-run-id", lambda d: d["runs"][0].update(id=False), "unexecuted or malformed run"),
            ("float-run-id", lambda d: d["runs"][0].update(id=0.0), "unexecuted or malformed run"),
            ("integer-cached", lambda d: d["runs"][0].update(cached=0), "unexecuted or malformed run"),
            ("bool-reference", lambda d: d["lanes"][0]["runs"].append(True), "missing or duplicate run reference"),
            ("float-reference", lambda d: d["lanes"][0]["runs"].append(0.0), "missing or duplicate run reference"),
            ("driver-not-test", lambda d: [row.update(kind="driver") for row in d["runs"]], "lane lacks a test execution"),
            ("empty-graph", lambda d: d.update(runs=[]), "empty or malformed execution graph"),
            ("unknown-receipt-field", lambda d: d.update(extra=True), "invalid execution receipt fields"),
        ]:
            dest = root / case
            shutil.copytree(valid, dest)
            path = dest / receipt
            doc = json.loads(path.read_text())
            mutate(doc)
            path.write_text(json.dumps(doc))
            evaluate(dest, needle)
        hidden = root / "hidden-receipt"
        shutil.copytree(valid, hidden)
        shutil.copyfile(hidden / receipt, hidden / "tests-compress/execution/.rogue.json")
        evaluate(hidden, "undeclared execution receipts")
        hidden_shard = root / "hidden-shard"
        shutil.copytree(valid, hidden_shard)
        (hidden_shard / "m1").rename(hidden_shard / ".m1")
        evaluate(hidden_shard)
        stray = root / "stray-no-record"
        shutil.copytree(valid, stray)
        (stray / "rogue/logs").mkdir(parents=True)
        (stray / "rogue/logs/tests-extra.log").write_text("test-component success\n")
        evaluate(stray, "undeclared or missing test-lane logs")
        data = root / "unknown-arch"
        shutil.copytree(valid, data)
        evaluate(data, "unknown QUALIFICATION_ARCH", "unknown")
        evaluate(root / "absent", "missing shard results directory")
        empty = root / "empty"
        empty.mkdir()
        evaluate(empty, "no shard results found")

        # Both commands retain the same CLI/env and lexical path contract;
        # only normalize the program filename in usage text.
        for name, argv, inherited, arch in [
            ("cli-no-args", [], None, "amd64"),
            ("cli-extra-arg", ["a", "b", "c"], None, "amd64"),
            ("cli-missing-revision", [str(valid)], None, "amd64"),
            ("cli-env-revision", [str(valid)], fixture.REVISION, "amd64"),
            ("cli-relative-path", [os.path.relpath(valid, fixture.REPO), fixture.REVISION], None, "amd64"),
            ("cli-dot-path", ["./missing", fixture.REVISION], None, "amd64"),
            ("cli-lexical-parent", ["./foo//bar/../baz", fixture.REVISION], None, "amd64"),
            ("cli-double-root", ["//nonexistent-bpoz-shard", fixture.REVISION], None, "amd64"),
            ("cli-triple-root", ["///nonexistent-bpoz-shard", fixture.REVISION], None, "amd64"),
        ]:
            env = {**os.environ, "QUALIFICATION_ARCH": arch}
            env.pop("EXPECTED_REVISION", None)
            if inherited is not None:
                env["EXPECTED_REVISION"] = inherited
            def invoke(command, path):
                p = subprocess.run(command + argv, cwd=fixture.REPO, env=env, text=True,
                                   capture_output=True, timeout=20, check=False)
                return [p.returncode, p.stdout, p.stderr.replace(f"usage: {path} ", "usage: CHECKER ")]
            legacy = invoke([sys.executable, str(fixture.VALIDATOR)], fixture.VALIDATOR)
            row = {"case": name, "legacy": legacy, "arch": arch}
            for arm, executable, _ in arms:
                result = invoke([str(executable), str(CHECKER), "--"], CHECKER)
                row[arm] = result + [result == legacy]
            rows.append(row)

        # The legacy unqualified-arch mode accepted matching null targets;
        # the new validator must fail closed even when callers omit the arch.
        harden = root / "non-string-target"
        shutil.copytree(valid, harden)
        for path in [harden / "tests-compress/results.json", harden / receipt]:
            doc = json.loads(path.read_text())
            doc["target"] = None
            path.write_text(json.dumps(doc))
        base = legacy_run(harden, "")
        assert base.returncode == 0
        row = {"case": harden.name, "arch": "", "legacy": [base.returncode, base.stdout, base.stderr]}
        for arm, executable, _ in arms:
            result = subprocess.run([str(executable), str(CHECKER), str(harden), fixture.REVISION],
                                    cwd=fixture.REPO, env={**os.environ, "QUALIFICATION_ARCH": ""},
                                    text=True, capture_output=True, timeout=20, check=False)
            row[arm] = [result.returncode, result.stdout, result.stderr,
                        result.returncode == 1 and not result.stdout and "missing string field target" in result.stderr]
        rows.append(row)

    if args.native_artifact_root:
        # Native archives originate in the two target runners; all validators
        # themselves run on the verifier host. Copy to temporary paths before
        # altering any presentation or receipt bytes.
        with tempfile.TemporaryDirectory(prefix="bpoz331-native-primary-") as temp:
            for arch in ("amd64", "arm64"):
                source = args.native_artifact_root / f"qualification-shards-{arch}"
                assert source.is_dir()
                root = Path(temp) / arch
                shutil.copytree(source, root)
                def actual(case, required_status, diagnostic=None):
                    env = {**os.environ, "QUALIFICATION_ARCH": arch}
                    def invoke(command):
                        r = subprocess.run(command + [str(root), args.native_revision],
                                           cwd=fixture.REPO, env=env, text=True,
                                           capture_output=True, timeout=30, check=False)
                        return [r.returncode, r.stdout, r.stderr]
                    legacy = invoke([sys.executable, str(fixture.VALIDATOR)])
                    assert legacy[0] == required_status
                    if diagnostic:
                        assert diagnostic in legacy[2]
                    row = {"case": case, "arch": arch, "legacy": legacy}
                    for arm, executable, _ in arms:
                        result = invoke([str(executable), str(CHECKER)])
                        row[arm] = result + [result == legacy]
                    rows.append(row)
                actual("actual-native-pristine", 0)
                for path in root.glob("*/logs/tests-*.log"):
                    path.write_bytes(b"arbitrary presentation only\n"
                                     b"test-unit-false success\n"
                                     b"test-unit-false success\n"
                                     b"\xff invalid UTF8 does not affect proof\n")
                actual("actual-native-replaced-presentation", 0)
                path = sorted(root.glob("*/execution/*.json"))[0]
                receipt = json.loads(path.read_text())
                receipt["runs"][0]["cached"] = True
                path.write_text(json.dumps(receipt))
                actual("actual-native-cached-run-refusal", 1, "unexecuted or malformed run")

    failures = [row for row in rows if any(not row[arm[0]][3] for arm in arms)]
    payload = {"schema": 1, "rows": rows}
    if args.receipt:
        args.receipt.write_text(json.dumps(payload, indent=2) + "\n")
    for row in failures:
        print(json.dumps(row), file=sys.stderr)
    print(f"{len(rows) - len(failures)}/{len(rows)} sharded fixture controls, {len(arms)} runtime(s)")
    return int(bool(failures))


if __name__ == "__main__":
    sys.exit(main())
