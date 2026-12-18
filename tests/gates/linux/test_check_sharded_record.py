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


def main() -> None:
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
        with (duplicate_module / "tests-compress/logs/tests-compress.log").open("a") as handle:
            handle.write("test-unit-" + module + " success\n+- run test success 1ms\n")
        expect_fail(duplicate_module, "test-unit-" + module + " succeeded 2 times")

        missing_module = temporary_path / "missing-module"
        copy_fixture(valid, missing_module)
        for log in missing_module.glob("tests-*/logs/tests-*.log"):
            lines = log.read_text().splitlines(keepends=True)
            if any(line.startswith("test-unit-" + module + " success") for line in lines):
                kept: list[str] = []
                skip_next = False
                for index, line in enumerate(lines):
                    if line.startswith("test-unit-" + module + " success"):
                        skip_next = index + 1 < len(lines) and lines[index + 1].startswith("+- run test")
                        continue
                    if skip_next:
                        skip_next = False
                        continue
                    kept.append(line)
                log.write_text("".join(kept))
                break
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
        log = missing_fixed / "tests-compress/logs/tests-compress.log"
        log.write_text("".join(line for line in log.read_text().splitlines(keepends=True) if not line.startswith("test-component success")))
        expect_fail(missing_fixed, "test-component succeeded 0 times")

        empty_lane = temporary_path / "empty-lane"
        copy_fixture(valid, empty_lane)
        log = empty_lane / "tests-compress/logs/tests-compress.log"
        lines = log.read_text().splitlines(keepends=True)
        first = lines.index("test-component success\n")
        del lines[first + 1]
        log.write_text("".join(lines))
        expect_fail(empty_lane, "test-component succeeded without a nested run test step")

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

        wrong_architecture = temporary_path / "wrong-architecture"
        copy_fixture(valid, wrong_architecture)
        expect_fail(wrong_architecture, "expected aarch64-linux for arm64", "arm64")

    print("test-check-sharded-record: positive, duplicate, missing, empty-lane, and incomplete fixtures behaved as required")


if __name__ == "__main__":
    main()
