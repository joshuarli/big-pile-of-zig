#!/usr/bin/env python3
"""Validate exact native source-only Zig test inventories; never infer success from CI."""
import hashlib
import json
import re
import sys
from pathlib import Path
import zipfile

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



PRIOR_SOURCE = "2271a8d33e7143320528aeddcbf53dc1930406ec"
PRIOR_TREE = "515da3705897ce0d121a0757fc5d0cbcba1b0d11"
PRIOR_DRIVER = "ac27f7025205a71a191f52592c60184f948221d6"
PRIOR_ZIP = "95e2ded74151f7c3bacf6a15d6499469fe524704eba69131a4a4acee17ea6fba"
PRIOR_PROCESS_SHA = {
    "process-admission": "7980bfa7439c0fa68b9282330f59a6b7839f6760d703389d66bb755753b03cd4",
    "process-post-fork": "a5eee40db2a93d0864f8b19657e20d8b179e70f54211db92370595360062b959",
}


def retained_process(path):
    if path.stat().st_size != 27288 or hashlib.sha256(path.read_bytes()).hexdigest() != PRIOR_ZIP:
        raise ValueError("retained process ZIP digest or size differs")
    with zipfile.ZipFile(path) as archive:
        if len(archive.namelist()) != 33 or archive.testzip() is not None:
            raise ValueError("retained process ZIP inventory or CRC differs")
        pull = lambda name: archive.read(name).decode("utf-8")
        for key, value in (("source.revision", PRIOR_SOURCE), ("source.tree", PRIOR_TREE), ("driver.revision", PRIOR_DRIVER)):
            if pull(key) != value + "\n":
                raise ValueError("retained process source identity mismatch")
        if pull("process.build.status") != "0\n":
            raise ValueError("retained process build was not successful")
        results = {}
        for part, binary in PRIOR_PROCESS_SHA.items():
            report = validate_log(pull(part + ".run.log"), EXPECTED[part], OPTIONAL_ANONYMOUS[part])
            elf = pull(part + ".elf")
            fields = pull(part + ".binary.sha256").split()
            if (pull(part + ".run.status") != "0\n" or report["errors"] or report["named_passes"] != 1 or
                    "Advanced Micro Devices X86-64" not in elf or re.search(r"INTERP|\(NEEDED\)", elf) or
                    len(fields) != 2 or fields[0] != binary):
                raise ValueError("retained actual process observation differs: " + part)
            results[part] = {"origin_run": 52668254119, "artifact": 18207645861, "binary_sha256": binary, "report": report}
        return results


def main(evidence, prior_path):
    root = Path(evidence)
    errors = []
    results = {}
    reused = {}
    try:
        reused = retained_process(Path(prior_path))
    except (OSError, ValueError, zipfile.BadZipFile, KeyError) as failure:
        errors.append("retained process evidence: " + str(failure))
    path = root / "app.build.status"
    if not path.is_file() or path.read_text() != "0\n":
        errors.append("missing/nonzero actual app build status")
    log_path = root / "app.run.log"
    status_path = root / "app.run.status"
    if not log_path.is_file() or not status_path.is_file():
        errors.append("missing actual app execution")
    else:
        report = validate_log(log_path.read_text(encoding="utf-8"), EXPECTED["app"], OPTIONAL_ANONYMOUS["app"])
        if status_path.read_text() != "0\n":
            report["errors"].append("nonzero actual executable status")
        if report["named_passes"] != len(EXPECTED["app"]):
            report["errors"].append("expected nine independently executed named app tests")
        results["app"] = report
        errors.extend("app: " + problem for problem in report["errors"])

    receipt = {
        "scope": "app source units rerun; retained process receipts on byte-identical inputs; no integration/product qualification",
        "fresh_named_passes": results.get("app", {}).get("named_passes", 0),
        "expected_fresh_named": len(EXPECTED["app"]),
        "reused_named_passes": sum(r["report"]["named_passes"] for r in reused.values()),
        "expected_reused_named": len(PRIOR_PROCESS_SHA),
        "fresh_results": results,
        "reused_results": reused,
        "errors": errors,
        "disposition": "UNIT_PROOF_ONLY" if not errors else "HOLD_UNIT_PROOF_FAILED",
    }
    encoded = json.dumps(receipt, indent=2, sort_keys=True) + "\n"
    (root / "validation.json").write_text(encoded)
    print(encoded, end="")
    return 1 if errors else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1], sys.argv[2]))
