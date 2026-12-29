#!/usr/bin/env python3
"""Validate exact native source-only Zig test inventories; never infer success from CI."""
import json
import re
import sys
from pathlib import Path

EXPECTED = {
    "app": {
        "runner_scratch.test.proc status streaming admission rejects incomplete and over-limit input",
        "runner_scratch.test.pre-fork peer credentials bind real worker and nested scope transfers",
        "runner_scratch.test.native executable pin rejects replacement and nonnative child",
        "runner_scratch.test.descriptor transfer rejects forged path identity and extra rights",
        "xsht_test_options.test.private coverage route distinguishes options values and literal words",
        "xsht_discovery.test.owned scope skips only default coverage descent and never explicit sources",
        "main_xsht.test.empty and rejected native selections need no private scope",
        "main_xsht.test.scratch temp base normalization is separate from private authority",
        "Coverage.test.coverage root exclusion retains nonselected rows and real collection",
    },
    "process-admission": {
        "root.test.private socket requires an owned stream and pinned same native executable",
    },
    "process-post-fork": {
        "post_fork.test.private and ordinary inherited descriptors clear only in the forked child",
    },
}
# Zig may include a compiler-generated anonymous root test. Its actual
# record, if present, must also pass and be included in the raw denominator.
OPTIONAL_ANONYMOUS = {
    "app": {"scratch_unit_tests.test_0"},
    "process-admission": {"root.test_0"},
    "process-post-fork": {"post_fork.test_0"},
}


def validate_log(raw, expected, optional):
    records = []
    totals = []
    errors = []
    for line in raw.splitlines():
        match = re.fullmatch(r"(\d+)/(\d+) (.+)\.\.\.(OK|SKIP|FAIL.*)", line)
        if match:
            number, denominator, name, outcome = match.groups()
            records.append((int(number), int(denominator), name, outcome))
        elif re.match(r"^\d+/\d+ ", line):
            errors.append(f"unrecognized test result: {line}")
        summary = re.fullmatch(r"All (\d+) tests passed\.", line)
        if summary:
            totals.append(int(summary.group(1)))
        if re.search(r"\b(?:skipped|failed)\b", line, re.IGNORECASE) and not summary:
            errors.append(f"non-green summary: {line}")
    names = [r[2] for r in records]
    count = len(records)
    if len(names) != len(set(names)):
        errors.append("duplicate test ID")
    if not expected.issubset(names):
        errors.append(f"missing named tests: {sorted(expected - set(names))}")
    unknown = set(names) - expected - optional
    if unknown:
        errors.append(f"unexpected test IDs: {sorted(unknown)}")
    if any(r[3] != "OK" for r in records):
        errors.append("failed or skipped test")
    if [r[0] for r in records] != list(range(1, count + 1)) or any(r[1] != count for r in records):
        errors.append("incomplete test sequence or denominator")
    if totals != [count]:
        errors.append(f"missing or mismatched success summary: {totals}")
    return {
        "expected_names": sorted(expected),
        "actual_names": names,
        "named_passes": sum(r[2] in expected and r[3] == "OK" for r in records),
        "anonymous_passes": [r[2] for r in records if r[2] in optional and r[3] == "OK"],
        "records": [dict(ordinal=r[0], denominator=r[1], name=r[2], outcome=r[3]) for r in records],
        "errors": errors,
    }


def main(evidence):
    root = Path(evidence)
    results = {}
    errors = []
    for build in ("app", "process"):
        path = root / f"{build}.build.status"
        if not path.is_file() or path.read_text() != "0\n":
            errors.append(f"missing/nonzero actual {build} build status")
    for key, expected in EXPECTED.items():
        log_path = root / f"{key}.run.log"
        status_path = root / f"{key}.run.status"
        if not log_path.is_file() or not status_path.is_file():
            errors.append(f"missing actual execution: {key}")
            continue
        result = validate_log(log_path.read_text(encoding="utf-8"), expected, OPTIONAL_ANONYMOUS[key])
        if status_path.read_text() != "0\n":
            result["errors"].append("nonzero actual executable status")
        results[key] = result
        errors.extend(f"{key}: {error}" for error in result["errors"])
    total = sum(r["named_passes"] for r in results.values())
    if total != 11:
        errors.append(f"expected 11 independently executed named tests, got {total}")
    receipt = {
        "scope": "source-only unit controls, not integrated runner/product qualification",
        "named_passes": total,
        "expected_named": 11,
        "results": results,
        "errors": errors,
        "disposition": "UNIT_PROOF_ONLY" if not errors else "HOLD_UNIT_PROOF_FAILED",
    }
    encoded = json.dumps(receipt, indent=2, sort_keys=True) + "\n"
    (root / "validation.json").write_text(encoded)
    print(encoded, end="")
    return 1 if errors else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1]))
