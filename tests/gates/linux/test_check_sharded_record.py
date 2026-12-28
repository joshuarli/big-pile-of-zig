#!/usr/bin/env python3
import csv
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parents[3]
REVISION = "0123456789abcdef0123456789abcdef01234567"
VALIDATOR = Path("tests/gates/linux/check_sharded_record.py")
SHARDS = {
    "isolation-m0": ["isolation", "M0"],
    "m1": ["M1"],
    "m2": ["M2"],
    "m3": ["M3"],
    "m4": ["M4"],
    "offline-checkout": ["offline-checkout"],
    "offline-relocated": ["offline-relocated"],
    "tests-compress": ["tests-compress"],
    "tests-system": ["tests-system"],
    "tests-network": ["tests-network"],
}
TEST_SHARDS = ["tests-compress", "tests-system", "tests-network"]
FIXED_STEPS = {
    "tests-compress": "test-component",
    "tests-system": "test-xsh-contract",
    "tests-network": "fuzz-http",
}


def required_modules() -> list[str]:
    modules = set()
    with (REPO / "tests/xsh-contract/registry.tsv").open(newline="") as handle:
        for row in csv.reader(handle, delimiter="\t"):
            if len(row) >= 7 and row[5] == "behavior" and row[6] == "required" and row[2] != "-":
                modules.add(row[2])
    modules.add("stdx")
    return sorted(modules)


def write_result(root: Path, shard: str, profiles: list[str]) -> None:
    directory = root / shard
    (directory / "logs").mkdir(parents=True)
    record = {
        "revision": REVISION,
        "host": "Linux x86_64",
        "target": "x86_64-linux.7.2.9...7.2.9-musl",
        "compiler": "0.17.1",
        "execution": "native",
        "capabilities": {},
        "counts": {
            "native": len(profiles),
            "emulated": 0,
            "cross_compiled": 0,
            "pass": len(profiles),
            "fail": 0,
            "skip": 0,
            "unavailable": 0,
        },
        "profiles": [
            {
                "profile": profile,
                "execution": "native",
                "status": "pass",
                "detail": "exit 0; see logs/" + profile + ".log",
            }
            for profile in profiles
        ],
    }
    (directory / "results.json").write_text(json.dumps(record))


def valid_fixture(root: Path) -> None:
    for shard, profiles in SHARDS.items():
        write_result(root, shard, profiles)
    modules = required_modules()
    assignments = {shard: [] for shard in TEST_SHARDS}
    for index, module in enumerate(modules):
        assignments[TEST_SHARDS[index % len(TEST_SHARDS)]].append(module)
    for shard in TEST_SHARDS:
        lines = [FIXED_STEPS[shard] + " success\n", "+- run test success 1ms\n"]
        for module in assignments[shard]:
            lines.extend(["test-unit-" + module + " success\n", "+- run test success 1ms\n"])
        (root / shard / "logs" / (shard + ".log")).write_text("".join(lines))
        lane_names = [FIXED_STEPS[shard]] + ["test-unit-" + module for module in assignments[shard]]
        runs = [{"id": i, "name": "run " + lane, "kind": "driver" if lane == "fuzz-http" else "test",
                 "disposition": "accepted", "cached": False} for i, lane in enumerate(lane_names)]
        lanes = [{"name": lane, "runs": [i]} for i, lane in enumerate(lane_names)]
        # Shared Run graph node, referenced by both lanes; not a duplicated record.
        if len(runs) > 1:
            lanes[0]["runs"].append(1)
        result_path = root / shard / "results.json"
        result = json.loads(result_path.read_text())
        nonce = "fixture:" + shard
        result["profiles"][0]["receipt_invocation"] = nonce
        result_path.write_text(json.dumps(result))
        receipt = {"schema": "bpoz.linux.test-execution.v1", "revision": REVISION, "target": result["target"],
                   "profile": shard, "invocation": nonce, "lanes": lanes, "runs": runs}
        directory = root / shard / "execution"
        directory.mkdir()
        (directory / (shard + ".json")).write_text(json.dumps(receipt))


def run_validator(root: Path, arch: str = "amd64") -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    env["QUALIFICATION_ARCH"] = arch
    return subprocess.run(
        [sys.executable, str(VALIDATOR), str(root), REVISION],
        cwd=REPO,
        env=env,
        text=True,
        capture_output=True,
        check=False,
    )


def expect_pass(root: Path) -> None:
    result = run_validator(root)
    if result.returncode != 0:
        raise AssertionError("valid fixture failed:\n" + result.stdout + result.stderr)


def expect_fail(root: Path, needle: str, arch: str = "amd64") -> None:
    result = run_validator(root, arch)
    output = result.stdout + result.stderr
    if result.returncode == 0:
        raise AssertionError(needle + " fixture unexpectedly passed")
    if needle not in output:
        raise AssertionError(needle + " fixture failed without the expected diagnostic:\n" + output)


def copy_fixture(source: Path, destination: Path) -> None:
    shutil.copytree(source, destination)


def change_lane(root: Path, lane_name: str, operation: str) -> None:
    for path in sorted(root.glob("*/execution/*.json")):
        data = json.loads(path.read_text())
        found = next((lane for lane in data["lanes"] if lane["name"] == lane_name), None)
        if found is None:
            continue
        if operation == "duplicate":
            data["lanes"].append({**found, "runs": found["runs"].copy()})
        elif operation == "remove":
            data["lanes"].remove(found)
            used = sorted({index for lane in data["lanes"] for index in lane["runs"]})
            remap = {old: new for new, old in enumerate(used)}
            data["runs"] = [{**data["runs"][old], "id": remap[old]} for old in used]
            for lane in data["lanes"]:
                lane["runs"] = [remap[index] for index in lane["runs"]]
        elif operation == "no-test":
            for index in found["runs"]:
                data["runs"][index]["kind"] = "command"
        else:
            raise AssertionError("unknown mutation")
        path.write_text(json.dumps(data))
        return
    raise AssertionError("fixture has no lane " + lane_name)


def verify_inventory_without_logs() -> None:
    # The structured graph inventory is checked independently of human output.
    from check_sharded_record import validate_lane_counts
    expected = {"test-unit-" + module for module in required_modules()} | set(FIXED_STEPS.values())
    counts = dict.fromkeys(expected, 1)
    assert validate_lane_counts(counts) == expected
    step = "test-unit-" + required_modules()[0]
    for broken in ({**counts, step: 0}, {**counts, step: 2}, {**counts, "unexpected": 1}):
        try:
            validate_lane_counts(broken)
        except ValueError:
            pass
        else:
            raise AssertionError("invalid structured inventory unexpectedly accepted")


def main() -> None:
    verify_inventory_without_logs()
    scratch = REPO / ".work" / "tmp"
    scratch.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="check-sharded-record-test.", dir=scratch) as temporary:
        temporary_path = Path(temporary)
        valid = temporary_path / "valid"
        valid.mkdir()
        valid_fixture(valid)
        expect_pass(valid)

        module = required_modules()[0]
        duplicate_module = temporary_path / "duplicate-module"
        copy_fixture(valid, duplicate_module)
        change_lane(duplicate_module, "test-unit-" + module, "duplicate")
        expect_fail(duplicate_module, "duplicate or empty lane")

        missing_module = temporary_path / "missing-module"
        copy_fixture(valid, missing_module)
        change_lane(missing_module, "test-unit-" + module, "remove")
        expect_fail(missing_module, "test-unit-" + module + " succeeded 0 times")

        duplicate_profile = temporary_path / "duplicate-profile"
        copy_fixture(valid, duplicate_profile)
        result_path = duplicate_profile / "m2/results.json"
        result = json.loads(result_path.read_text())
        result["profiles"].append({"profile": "M1", "execution": "native", "status": "pass", "detail": "duplicate"})
        result["counts"]["native"] += 1
        result["counts"]["pass"] += 1
        result_path.write_text(json.dumps(result))
        expect_fail(duplicate_profile, "profiles appear in more than one shard")

        missing_fixed = temporary_path / "missing-fixed"
        copy_fixture(valid, missing_fixed)
        change_lane(missing_fixed, "test-component", "remove")
        expect_fail(missing_fixed, "test-component succeeded 0 times")

        empty_lane = temporary_path / "empty-lane"
        copy_fixture(valid, empty_lane)
        change_lane(empty_lane, "test-component", "no-test")
        expect_fail(empty_lane, "lane lacks a test execution")

        missing_profile = temporary_path / "missing-profile"
        copy_fixture(valid, missing_profile)
        shutil.rmtree(missing_profile / "offline-relocated")
        expect_fail(missing_profile, "sharded profiles do not match")

        combined_shard = temporary_path / "combined-shard"
        copy_fixture(valid, combined_shard)
        source = combined_shard / "isolation-m0"
        target = combined_shard / "isolation-m0-tests-network"
        source.rename(target)
        network = combined_shard / "tests-network"
        (network / "execution").rename(target / "execution")
        for log in (network / "logs").iterdir():
            log.rename(target / "logs" / log.name)
        result_path = target / "results.json"
        combined_result = json.loads(result_path.read_text())
        network_result = json.loads((network / "results.json").read_text())
        combined_result["profiles"].extend(network_result["profiles"])
        combined_result["counts"]["native"] += 1
        combined_result["counts"]["pass"] += 1
        result_path.write_text(json.dumps(combined_result))
        shutil.rmtree(network)
        expect_pass(combined_shard)

        receipt_name = Path("tests-compress/execution/tests-compress.json")
        for name, field, value, needle in [
            ("stale-revision", "revision", "a" * 40, "execution receipt identity mismatch"),
            ("stale-invocation", "invocation", "wrong", "execution receipt identity mismatch"),
            ("wrong-profile", "profile", "tests-network", "execution receipt identity mismatch"),
        ]:
            destination = temporary_path / name
            copy_fixture(valid, destination)
            path = destination / receipt_name
            data = json.loads(path.read_text())
            data[field] = value
            path.write_text(json.dumps(data))
            expect_fail(destination, needle)

        for name, mutation, needle in [
            ("cached", lambda d: d["runs"][0].update(cached=True), "unexecuted or malformed run"),
            ("failed", lambda d: d["runs"][0].update(disposition="failure"), "unexecuted or malformed run"),
            ("duplicate-run", lambda d: d["runs"].append(d["runs"][0]), "unexecuted or malformed run"),
            ("missing-run", lambda d: d["lanes"][0]["runs"].append(999), "missing or duplicate run reference"),
            ("duplicate-reference", lambda d: d["lanes"][0]["runs"].append(0), "missing or duplicate run reference"),
            ("unexpected-lane", lambda d: d["lanes"][0].update(name="fake"), "test-component succeeded 0 times"),
            ("unreferenced-run", lambda d: d["runs"].append({**d["runs"][0], "id": len(d["runs"])}), "unreferenced run"),
        ]:
            destination = temporary_path / name
            copy_fixture(valid, destination)
            path = destination / receipt_name
            data = json.loads(path.read_text())
            mutation(data)
            path.write_text(json.dumps(data))
            expect_fail(destination, needle)

        missing_receipt = temporary_path / "missing-receipt"
        copy_fixture(valid, missing_receipt)
        (missing_receipt / receipt_name).unlink()
        expect_fail(missing_receipt, "missing execution receipt")

        truncated = temporary_path / "truncated-receipt"
        copy_fixture(valid, truncated)
        (truncated / receipt_name).write_text("{")
        expect_fail(truncated, "malformed JSON")

        duplicate_key = temporary_path / "duplicate-key"
        copy_fixture(valid, duplicate_key)
        path = duplicate_key / receipt_name
        path.write_text(path.read_text().replace('{"schema":', '{"schema":"wrong", "schema":', 1))
        expect_fail(duplicate_key, "duplicate JSON key schema")

        stray = temporary_path / "stray-log"
        copy_fixture(valid, stray)
        source_log = stray / "tests-compress/logs/tests-compress.log"
        lines = source_log.read_text().splitlines(keepends=True)
        first = lines.index("test-component success\n")
        moved = lines[first:first + 2]
        del lines[first:first + 2]
        source_log.write_text("".join(lines))
        (stray / "m2/logs/tests-stray.log").write_text("".join(moved))
        path = stray / receipt_name
        data = json.loads(path.read_text())
        del data["lanes"][0]
        del data["runs"][0]
        for row in data["runs"]:
            row["id"] -= 1
        for lane in data["lanes"]:
            lane["runs"] = [index - 1 for index in lane["runs"]]
        path.write_text(json.dumps(data))
        # A rogue log is forbidden even if its names would make the old global
        # regex inventory look complete.
        expect_fail(stray, "undeclared or missing test-lane logs")

        stray_receipt = temporary_path / "stray-receipt"
        copy_fixture(valid, stray_receipt)
        shutil.copyfile(stray_receipt / receipt_name, stray_receipt / "tests-compress/execution/stray.json")
        expect_fail(stray_receipt, "undeclared execution receipts")

        presentation = temporary_path / "presentation-only"
        copy_fixture(valid, presentation)
        (presentation / "tests-compress/logs/tests-compress.log").write_text(
            "arbitrary presentation replacement\n"
            "test-unit-false success\n"
            "test-unit-false success\n"
        )
        expect_pass(presentation)

        directory_log = temporary_path / "directory-at-log"
        copy_fixture(valid, directory_log)
        logfile = directory_log / "tests-compress/logs/tests-compress.log"
        logfile.unlink()
        logfile.mkdir()
        expect_fail(directory_log, "missing or non-file test-lane log")

        missing_log = temporary_path / "missing-log"
        copy_fixture(valid, missing_log)
        (missing_log / "tests-compress/logs/tests-compress.log").unlink()
        expect_fail(missing_log, "undeclared or missing test-lane logs")

        wrong_architecture = temporary_path / "wrong-architecture"
        copy_fixture(valid, wrong_architecture)
        expect_fail(wrong_architecture, "expected aarch64-linux for arm64", "arm64")

    print("test-check-sharded-record: positive, duplicate, missing, empty-lane, and incomplete fixtures behaved as required")


if __name__ == "__main__":
    main()
