#!/usr/bin/env python3
"""Independently check fresh ZXSH evidence without updating the ratchet."""

from collections import Counter
from pathlib import Path
import hashlib
import json
import sys

TARGET = "b29303014216eda9e3ec3625f37d1b89d9003c34"
OLD = "6aa5a740ab1fb218bad6ec161c96edbfda9d99c8"
PLATFORM = "linux-x86-64-musl"
REVIEWED_RETIREMENTS = {
    "dev/tests/test-cargo-steps.xsh::test_native_dist_forwards_linker_args_to_both_cargo_builds",
    "dev/tests/test-gates.xsh::test_interactive_feature_harnesses_do_not_share_the_product_target",
    "dev/tests/test-performance-par-map.xsh::test_setup_counts_repeated_workers",
    "dev/tests/test-release-ci.xsh::test_automatic_release_waits_for_both_checks_in_either_order",
    "dev/tests/test-targets.xsh::test_release_validation_requires_exactly_the_nine_expected_products",
    "tests/xsh/checker-boundaries.xsh::test_checker_reports_the_conflicting_standard_record_name_once",
    "tests/xsh/scalar-routes-live-contexts.xsh::test_deadline_expires_during_a_scalar_helper_loop",
    "tests/xsh/scalar-routes-live-contexts.xsh::test_deadline_expires_during_an_integer_pipeline",
    "tests/xsh/scalar-routes-live-contexts.xsh::test_owned_children_cancelled_or_exiting_during_computation_are_observed",
    "tests/xsh/scalar-routes-live-contexts.xsh::test_signal_hook_runs_during_a_scalar_helper_loop",
    "tests/xsh/tooling-check.xsh::test_check_annotate_uses_xsht_config_line_width",
}
NATIVE_VERDICTS = {
    "passed", "skipped", "unsupported", "differ", "rejected", "spurious",
    "needs_environment", "upstream_race", "not_ratcheted", "missing", "extra",
}


def require(ok, reason):
    if not ok:
        raise SystemExit(reason)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read(path):
    return json.loads(path.read_bytes())


def receipt(run, mode):
    paths = list((run / "receipts").glob(f"*-{mode}-*.json"))
    require(len(paths) == 1, f"{run}: expected one {mode} receipt, got {len(paths)}")
    ret = read(paths[0])
    require(ret["mode"] == mode and ret["class"] == "qualifying", f"{run}: nonqualifying {mode}")
    require(ret["bpoz"]["dirty"] is False and ret["bpoz"]["changes"] == [], f"{run}: dirty checkout")
    require(ret["target"] == TARGET and ret["candidate"]["origin"] == "build", f"{run}: wrong input")
    require(ret["execution"] == "linux-x86-64-fixture:bpoz-linux-fixtures", f"{run}: wrong fixture")
    require(ret["bpoz"]["revision"] == (run / "bpoz").read_text().strip(), f"{run}: source mismatch")
    require(ret["host"]["machine"] == "x86_64" and ret["host"]["system"] == "Linux", f"{run}: wrong host")
    return ret


def full_native(run, manifest, inventory, protected):
    record = receipt(run, "native")
    require(record["native_platform"] == PLATFORM and record["case_set"] == manifest, f"{run}: partial native suite")
    counts = record["counts"]
    require(counts["tests"] == len(inventory) and counts["files"] == len(record["cases"]), f"{run}: native denominator")
    require(not counts["slow_in_reference"] and not counts["missing"] and not counts["extra"], f"{run}: incomplete native results")
    by_id = {}
    for case in record["cases"]:
        require(not by_id.keys() & case["tests"].keys(), f"{run}: repeated native case ID")
        by_id.update(case["tests"])
    require(by_id.keys() == inventory.keys(), f"{run}: native identities mismatch")
    seen = Counter(by_id.values())
    require(seen.keys() <= NATIVE_VERDICTS and all(counts[k] == seen[k] for k in NATIVE_VERDICTS), f"{run}: verdict totals mismatch")
    lost = sorted(key for key in protected if by_id[key] not in ("passed", "skipped")
                  or by_id[key] != inventory[key].split(":", 1)[0])
    require(not lost, f"{run}: protected native IDs did not match: {lost}")
    frontier = receipt(run, "frontier")
    require(frontier["case_set"] == manifest, f"{run}: frontier does not bind the full inventory")
    same_product(record, frontier)
    return record, by_id


def artifacts(run):
    c = run["candidate"]
    return (c["sha256"], c["zxsht_sha256"], c["xsh_test_helper_sha256"]) if run["mode"] == "sweep" else (
        c["zxsh_sha256"], c["sha256"], c["xsh_test_helper_sha256"])


def same_product(a, b):
    require(a["bpoz"] == b["bpoz"] and a["reference"] == b["reference"] and artifacts(a) == artifacts(b),
            "qualification products differ")


def passing(compat, revision):
    p = compat / "progress" / PLATFORM / revision / "passing.txt"
    return {row for row in p.read_text().splitlines() if row and not row.startswith("#")}


root, first, second = map(Path, sys.argv[1:])
compat = root / "apps" / "zxsh" / "compat"
record_dir = compat / "inventory" / PLATFORM / TARGET
published_reference = read(record_dir / "reference.json")
manifest = sha(record_dir / "tests.tsv")
require(published_reference["tests_sha256"] == manifest, "reference inventory changed")
inv = dict(line.split("\t", 1) for line in (record_dir / "tests.tsv").read_text().splitlines()[1:])
require(len(inv) == published_reference["selected"] == 18939, "reference denominator changed")
old_protected, protected = passing(compat, OLD), passing(compat, TARGET)
retired = old_protected - inv.keys()
require(len(old_protected) == 16797 and len(protected) == 17774 and retired == REVIEWED_RETIREMENTS,
        "wrong protected denominator or retirement count")
require(old_protected - retired <= protected <= inv.keys(), "new protection loses historical IDs")

a, av = full_native(first, manifest, inv, protected)
b, bv = full_native(second, manifest, inv, protected)
same_product(a, b)
require(a["run"] != b["run"] and (first / "fixture").read_text() != (second / "fixture").read_text(),
        "expected independent fixture executions")
require(av == bv, "fresh native verdicts disagree")
for directory, result in ((first, a), (second, b)):
    require(read(directory / "reference-receipt.json") == published_reference, f"{directory}: wrong Rust receipt")
    require(sha(directory / "reference-tests.tsv") == manifest, f"{directory}: wrong Rust inventory")
    require(result["reference"]["sha256"] == published_reference["xsh_sha256"], f"{directory}: wrong Rust executable")

paired = receipt(first, "selection")
counts = paired["counts"]
require(counts == {"match": 6041, "differ": 0, "invalid": 0, "needs_environment": 1},
        f"unexpected paired comparison: {counts}")
left = [c["id"] for c in paired["cases"] if c["verdict"] == "needs_environment"]
require(left == ["local/bpoz300-kernel-calls-unsupported"], f"unexpected paired omission: {left}")
require(paired["candidate"]["sha256"] == artifacts(a)[0] and paired["trace_tools"]["candidate"]["sha256"] == artifacts(a)[1]
        and paired["test_helpers"]["candidate"]["sha256"] == artifacts(a)[2], "paired candidate binaries changed")
same_product(a, receipt(first, "sweep"))
for consumer in ("buildlib", "repomod"):
    digests = list(first.glob(f".work/tmp/zxsh-{consumer}.*/binaries.sha256"))
    require(len(digests) == 1, f"missing {consumer} product receipt")
    files = {Path(line.split(None, 1)[1]).name: line.split()[0] for line in digests[0].read_text().splitlines()}
    require(tuple(files.get(name) for name in ("zxsh", "zxsht", "xsh-test-helper")) == artifacts(a),
            f"{consumer}: executable changed")

print("Retired old protected IDs (compare their upstream commits with the roadmap):")
for name in sorted(retired):
    print(" ", name)
print("Paired Darwin-only case (verify attribution with the receipt):", left[0])
print(f"agreed: {len(av)} native IDs; {len(protected)} protected exact outcomes; binaries={artifacts(a)}")
