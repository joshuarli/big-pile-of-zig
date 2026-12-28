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


def unique_object(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    result: dict[str, Any] = {}
    for key, value in pairs:
        if key in result:
            raise failure("duplicate JSON key " + key)
        result[key] = value
    return result


def read_record(path: Path) -> dict[str, Any]:
    try:
        return require_object(json.loads(path.read_text(), object_pairs_hook=unique_object), path)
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


def validate_execution_receipt(
    shard_dir: Path, record: dict[str, Any], profile: dict[str, Any]
) -> set[str]:
    name = profile["profile"]
    path = shard_dir / "execution" / (name + ".json")
    if not path.is_file():
        raise failure("missing execution receipt " + str(path))
    receipt = read_record(path)
    if set(receipt) != {"schema", "revision", "target", "profile", "invocation", "lanes", "runs"}:
        raise failure("invalid execution receipt fields in " + str(path))
    nonce = profile.get("receipt_invocation")
    if not isinstance(nonce, str) or not nonce or (
        receipt["schema"], receipt["revision"], receipt["target"], receipt["profile"], receipt["invocation"]
    ) != ("bpoz.linux.test-execution.v1", record["revision"], record["target"], name, nonce):
        raise failure("execution receipt identity mismatch in " + str(path))
    runs = receipt["runs"]
    lanes = receipt["lanes"]
    if not isinstance(runs, list) or not runs or not isinstance(lanes, list) or not lanes:
        raise failure("empty or malformed execution graph in " + str(path))
    kinds: dict[int, str] = {}
    for run in runs:
        if (
            not isinstance(run, dict)
            or set(run) != {"id", "name", "kind", "disposition", "cached"}
            or type(run["id"]) is not int
            or run["id"] != len(kinds)
            or not isinstance(run["name"], str)
            or not run["name"]
            or run["kind"] not in ("test", "driver", "command")
            or run["disposition"] != "accepted"
            or run["cached"] is not False
        ):
            raise failure("unexecuted or malformed run in " + str(path))
        kinds[run["id"]] = run["kind"]
    lane_names: set[str] = set()
    referenced: set[int] = set()
    for lane in lanes:
        if not isinstance(lane, dict) or set(lane) != {"name", "runs"} or not isinstance(lane["name"], str):
            raise failure("malformed lane in " + str(path))
        lane_name = lane["name"]
        ids = lane["runs"]
        if lane_name in lane_names or not isinstance(ids, list) or not ids:
            raise failure("duplicate or empty lane in " + str(path))
        if any(type(index) is not int or index not in kinds for index in ids) or len(set(ids)) != len(ids):
            raise failure("missing or duplicate run reference in " + str(path))
        acceptable = ("test", "driver") if lane_name == "fuzz-http" else ("test",)
        if not any(kinds[index] in acceptable for index in ids):
            raise failure("lane lacks a test execution in " + str(path))
        lane_names.add(lane_name)
        referenced.update(ids)
    if referenced != set(kinds):
        raise failure("unreferenced run in " + str(path))
    # Keep the legacy acceptance check throughout the shadow migration.
    log = shard_dir / "logs" / (name + ".log")
    if not log.is_file():
        raise failure("missing test-lane log " + str(log))
    counts, _ = successful_steps(log)
    if set(counts) != lane_names or any(count != 1 for count in counts.values()):
        raise failure("structured and legacy lane coverage disagree in " + str(path))
    return lane_names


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


def validate_lane_counts(counts: dict[str, int]) -> set[str]:
    modules = required_modules()
    if not modules:
        raise failure("no required contract modules found for the test lanes")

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

    expected = expected_units | set(FIXED_STEPS)
    if set(counts) != expected:
        raise failure("unexpected executed test lane: " + ",".join(sorted(set(counts) - expected)))
    return expected


def validate_lanes(logs: list[Path]) -> None:
    counts, run_tests = merged_steps(logs)
    for step in sorted(validate_lane_counts(counts)):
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

    # Only declared profiles may contribute legacy or structured execution.
    # A stray log in another shard must never satisfy a missing required lane.
    declared: list[tuple[Path, dict[str, Any], dict[str, Any]]] = []
    logs: list[Path] = []
    receipts: set[Path] = set()
    for record_path in record_paths:
        record = read_record(record_path)
        for profile in record["profiles"]:
            name = profile["profile"]
            if name in ("tests-compress", "tests-system", "tests-network"):
                declared.append((record_path.parent, record, profile))
                logs.append(record_path.parent / "logs" / (name + ".log"))
                receipts.add(record_path.parent / "execution" / (name + ".json"))
    if set(root.glob("*/logs/tests-*.log")) != set(logs):
        raise failure("undeclared or missing test-lane logs")
    if set(root.glob("*/execution/*.json")) - receipts:
        raise failure("undeclared execution receipts")
    validate_lanes(sorted(logs))
    structured_counts: dict[str, int] = {}
    for shard_dir, record, profile in declared:
        for lane in validate_execution_receipt(shard_dir, record, profile):
            structured_counts[lane] = structured_counts.get(lane, 0) + 1
    validate_lane_counts(structured_counts)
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
