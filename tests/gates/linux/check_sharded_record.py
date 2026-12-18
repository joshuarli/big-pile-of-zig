#!/usr/bin/env python3
import csv
import json
import os
import re
import sys
from pathlib import Path
from typing import Any

from check_record import check_record

EXPECTED_PROFILES = (
    "isolation",
    "M0",
    "M1",
    "M2",
    "M3",
    "M4",
    "offline-checkout",
    "offline-relocated",
    "tests-compress",
    "tests-system",
    "tests-network",
)
FIXED_STEPS = ("test-component", "test-xsh-contract", "fuzz-http")
STEP_RE = re.compile(r"^(test-unit-[a-z0-9-]+|test-component|test-xsh-contract|fuzz-http) success$")
RUN_TEST_RE = re.compile(r"^[\s|]*\+\- run test(?:\s|$)")


def failure(message: str) -> ValueError:
    return ValueError("check-sharded-record: " + message)


def repo_root() -> Path:
    return Path(__file__).resolve().parents[3]


def required_modules() -> list[str]:
    modules: set[str] = set()
    registry = repo_root() / "tests/xsh-contract/registry.tsv"
    with registry.open(newline="") as handle:
        for row in csv.reader(handle, delimiter="\t"):
            if len(row) >= 7 and row[5] == "behavior" and row[6] == "required" and row[2] != "-":
                modules.add(row[2])
    modules.add("stdx")
    return sorted(modules)


def require_object(value: Any, record: Path) -> dict[str, Any]:
    if not isinstance(value, dict):
        raise failure("malformed JSON object in " + str(record))
    return value


def read_record(path: Path) -> dict[str, Any]:
    try:
        return require_object(json.loads(path.read_text()), path)
    except json.JSONDecodeError as error:
        raise failure("malformed JSON in " + str(path) + ": " + str(error)) from error


def successful_steps(log: Path) -> tuple[dict[str, int], dict[str, bool]]:
    counts: dict[str, int] = {}
    has_run_test: dict[str, bool] = {}
    current: str | None = None
    current_has_run = False

    def finish_current() -> None:
        if current is not None:
            has_run_test[current] = has_run_test.get(current, False) or current_has_run

    for line in log.read_text().splitlines():
        match = STEP_RE.match(line)
        if match:
            finish_current()
            current = match.group(1)
            counts[current] = counts.get(current, 0) + 1
            current_has_run = False
        elif current is not None and RUN_TEST_RE.match(line):
            current_has_run = True
    finish_current()
    return counts, has_run_test


def merged_steps(logs: list[Path]) -> tuple[dict[str, int], dict[str, tuple[Path, bool]]]:
    counts: dict[str, int] = {}
    run_tests: dict[str, tuple[Path, bool]] = {}
    for log in logs:
        log_counts, log_run_tests = successful_steps(log)
        for step, count in log_counts.items():
            counts[step] = counts.get(step, 0) + count
            previous = run_tests.get(step)
            has_run = log_run_tests.get(step, False)
            if previous is None:
                run_tests[step] = (log, has_run)
            else:
                run_tests[step] = (previous[0], previous[1] or has_run)
    return counts, run_tests


def validate_record(shard_dir: Path, expected_revision: str, expected_target_prefix: str) -> list[str]:
    record_path = shard_dir / "results.json"
    try:
        check_record(shard_dir, expected_revision)
    except ValueError as error:
        raise failure(str(error)) from error
    record = read_record(record_path)
    execution = record.get("execution")
    if execution != "native":
        raise failure(shard_dir.name + ": expected native execution, got " + str(execution))
    target = record.get("target")
    if expected_target_prefix:
        prefix = expected_target_prefix + "-linux"
        if not isinstance(target, str) or not target.startswith(prefix):
            arch = os.environ.get("QUALIFICATION_ARCH", "")
            raise failure(shard_dir.name + ": target is " + str(target) + ", expected " + prefix + " for " + arch)
    profiles = record.get("profiles")
    if not isinstance(profiles, list):
        raise failure(shard_dir.name + ": missing profiles list")
    names: list[str] = []
    not_passed: list[str] = []
    for profile in profiles:
        if not isinstance(profile, dict) or not isinstance(profile.get("profile"), str):
            raise failure(shard_dir.name + ": malformed profile record")
        name = profile["profile"]
        names.append(name)
        if profile.get("status") != "pass":
            not_passed.append(name)
    if not_passed:
        raise failure(shard_dir.name + ": profiles did not pass: " + ",".join(not_passed))
    return names


def validate_lanes(root: Path) -> None:
    modules = required_modules()
    if not modules:
        raise failure("no required contract modules found for the test lanes")
    logs = sorted(root.glob("*/logs/tests-*.log"))
    counts, run_tests = merged_steps(logs)

    for module in modules:
        step = "test-unit-" + module
        count = counts.get(step, 0)
        if count != 1:
            raise failure(step + " succeeded " + str(count) + " times across the shards, expected exactly once")

    expected_units = {"test-unit-" + module for module in modules}
    actual_units = {step for step in counts if step.startswith("test-unit-")}
    if actual_units != expected_units:
        missing = sorted(expected_units - actual_units)
        extra = sorted(actual_units - expected_units)
        raise failure("executed unit test steps do not match the required module set; missing=" + ",".join(missing) + " extra=" + ",".join(extra))

    for step in FIXED_STEPS:
        count = counts.get(step, 0)
        if count != 1:
            raise failure(step + " succeeded " + str(count) + " times across the shards, expected exactly once")

    for step in sorted(set(expected_units) | set(FIXED_STEPS)):
        location, has_run = run_tests.get(step, (Path("<missing>"), False))
        if not has_run:
            raise failure(step + " succeeded without a nested run test step in " + str(location))


def check_sharded_record(root: Path, expected_revision: str, qualification_arch: str) -> str:
    if not root.is_dir():
        raise failure("missing shard results directory: " + str(root))
    target_prefixes = {"": "", "amd64": "x86_64", "arm64": "aarch64"}
    if qualification_arch not in target_prefixes:
        raise failure("unknown QUALIFICATION_ARCH: " + qualification_arch)
    expected_target_prefix = target_prefixes[qualification_arch]

    record_paths = sorted(root.glob("*/results.json"))
    if not record_paths:
        raise failure("no shard results found under " + str(root))
    profiles: list[str] = []
    for record_path in record_paths:
        profiles.extend(validate_record(record_path.parent, expected_revision, expected_target_prefix))

    counts: dict[str, int] = {}
    for profile in profiles:
        counts[profile] = counts.get(profile, 0) + 1
    duplicates = sorted(profile for profile, count in counts.items() if count > 1)
    if duplicates:
        raise failure("profiles appear in more than one shard: " + ",".join(duplicates))
    if set(profiles) != set(EXPECTED_PROFILES):
        missing = sorted(set(EXPECTED_PROFILES) - set(profiles))
        extra = sorted(set(profiles) - set(EXPECTED_PROFILES))
        raise failure("sharded profiles do not match the required profile set; missing=" + ",".join(missing) + " extra=" + ",".join(extra))

    validate_lanes(root)
    return "check-sharded-record: " + str(len(record_paths)) + " shards passed with every required profile and test lane exactly once"


def main(argv: list[str]) -> int:
    if len(argv) not in (2, 3):
        print("usage: " + argv[0] + " SHARD-RESULTS-DIR [EXPECTED-REVISION]", file=sys.stderr)
        return 2
    expected_revision = argv[2] if len(argv) == 3 else os.environ.get("EXPECTED_REVISION", "")
    if not expected_revision:
        print("usage: " + argv[0] + " SHARD-RESULTS-DIR EXPECTED-REVISION", file=sys.stderr)
        print("or set EXPECTED_REVISION", file=sys.stderr)
        return 2
    try:
        message = check_sharded_record(Path(argv[1]), expected_revision, os.environ.get("QUALIFICATION_ARCH", ""))
    except ValueError as error:
        print(str(error), file=sys.stderr)
        return 1
    print(message)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
