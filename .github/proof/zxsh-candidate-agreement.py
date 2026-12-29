#!/usr/bin/env python3
"""Independently check fresh ZXSH evidence without updating the ratchet."""

from collections import Counter
from pathlib import Path
import hashlib
import json
import sys
import subprocess
import re
import runpy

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


def unique(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, f'duplicate JSON key {key}')
        result[key] = value
    return result


def read(path):
    return json.loads(path.read_bytes(), object_pairs_hook=unique)


def gate_statuses(run, wanted):
    entries = [line.split('\t') for line in (run / 'gates.tsv').read_text().splitlines()]
    require(all(len(row) == 2 and row[1].isdecimal() for row in entries), f'{run}: malformed gate statuses')
    statuses = {k: int(v) for k, v in entries}
    require(len(statuses) == len(entries) and statuses.keys() == wanted, f'{run}: incomplete gate statuses')
    return statuses


def products(run, early, expected_revision, expected_tree, mode, statuses):
    # Hash actual executable bytes from the early artifact, then bind the
    # later gate report and every per-gate hash snapshot to that artifact.
    for name in ("product.json","products.sha256","product-abi.log","bpoz","fixture","host",
                 "reference-receipt.json","reference.archive.sha256","producer-product.json",
                 "producer-product-abi.log","producer-products.sha256","producer-artifact.sha256",
                 "producer-artifact.id","producer-fixture","producer-host",
                 "producer-gates.tsv","producer-build-only.txt","producer-build.log"):
        require((early/name).read_bytes() == (run/name).read_bytes(), f"{run}: early product receipt differs: {name}")
    require((early/"product-abi.log").read_text().strip() == "static Linux x86-64; zxsh and zxsht musl verified",
            f"{run}: early native ABI admission missing")
    meta = read(early / 'product.json')
    require(meta['revision'] == expected_revision and meta['tree'] == expected_tree
            and meta['reference'] == TARGET and meta['target'] == 'x86_64-linux-musl'
            and meta['optimize'] == 'ReleaseSafe' and meta['native_tests'] is True and meta['mode'] == mode
            and meta['origin'] == 'restored-exact-build-artifact' and meta['producer_artifact'] == 18159263094,
            f'{run}: wrong product provenance')
    require(all(meta[k] and meta[k] != 'unknown' for k in ('runner','run','attempt')), f'{run}: missing independent runner identity')
    require(meta['install_path'] == '/srv/bpoz-q/bpoz/zig-out/bin', f'{run}: wrong source build install path')
    producer = read(early / 'producer-product.json')
    require(producer == {"revision": expected_revision, "tree": expected_tree, "reference": TARGET,
                         "install_path": "/srv/bpoz-q/bpoz/zig-out/bin", "target": "x86_64-linux-musl",
                         "optimize": "ReleaseSafe", "native_tests": True, "runner": "GitHub Actions 1000074400",
                         "run": "52547211112", "attempt": "1", "mode": "first"},
            f'{run}: frozen producer metadata differs')
    require((early/'producer-artifact.id').read_text().strip() == '18159263094' and
            (early/'producer-artifact.sha256').read_text().strip() ==
            'c75ba4132f4b8ea8c1e377918d77e2a5356de198a5e72ce61c6ab3d07916a419',
            f'{run}: wrong frozen build archive')
    require((early/'producer-product-abi.log').read_text().strip() ==
            'static Linux x86-64; zxsh and zxsht musl verified',
            f'{run}: original graph-build ABI missing')
    require((early/'producer-gates.tsv').read_text() == 'build\t0\n' and
            (early/'producer-build-only.txt').read_text().strip() ==
            'GRAPH BUILD: exact applet-repair successor. This single product is eligible only for the named focused evidence; no broad qualification yet.',
            f'{run}: original exact graph-build status missing')
    require((early/'producer-products.sha256').read_bytes() == (run/'products.sha256').read_bytes(),
            f'{run}: restored product differs from original graph build')
    require(meta['run'] != producer['run'] and meta['runner'] != producer['runner'],
            f'{run}: frozen producer is not an independent fresh executor')
    names = ('zxsh', 'zxsht', 'xsh-test-helper')
    entries = [line.split() for line in (run / 'products.sha256').read_text().splitlines()]
    require(len(entries) == 3 and all(len(entry) == 2 for entry in entries), f'{run}: malformed product hashes')
    hashes = {name: value for value,name in entries}
    require(hashes == {
        "zxsh":"d58e6103ee8f1a2ef32718a84041219953385e8722bd35bed16f07f2231618ac",
        "zxsht":"ec88bab108bdf55d2219c72e808e776266e9867e0e57b3247a35a9a5cdcd4b44",
        "xsh-test-helper":"cc96702b83c1b779fc4b813ede57d0e4e11010b086b68aa79e12ce7ae9813a86"},
        f'{run}: actual product hashes differ from frozen candidate')
    for name in names:
        product = early / 'products' / name
        require(product.is_file() and not product.is_symlink() and re.fullmatch('[0-9a-f]{64}', hashes[name])
                and hashes[name] == sha(product), f'{run}: actual product digest differs: {name}')
    bindings = run / "gate-products"
    wanted = {f"{gate}.{moment}" for gate in statuses for moment in ("before","after")}
    require({p.name for p in bindings.iterdir()} == wanted, f"{run}: incomplete gate product snapshots")
    for name in wanted:
        require((bindings/name).read_bytes() == (run/"products.sha256").read_bytes(),
                f"{run}: product bytes changed at {name}")
    return meta, tuple(hashes[name] for name in names)


def receipt(run, mode):
    gate = {"self-test":"controls","selection":"paired"}.get(mode,mode)
    paths = list((run / "gate-receipts" / gate).glob(f"*-{mode}-*.json"))
    require(len(paths) == 1, f"{run}: expected one {mode} receipt, got {len(paths)}")
    ret = read(paths[0])
    require(ret["mode"] == mode and ret["class"] == "qualifying" and paths[0].name == ret["run"] + ".json", f"{run}: nonqualifying {mode}")
    install_path = read(run / "product.json")["install_path"]
    product_name = "zxsh" if mode in ("selection","sweep") else "zxsht"
    require(ret["candidate"]["path"] == install_path + "/" + product_name, f"{run}: {mode} used another build path")
    require(ret["bpoz"]["dirty"] is False and ret["bpoz"]["changes"] == [], f"{run}: dirty checkout")
    require(ret["target"] == TARGET and ret["candidate"]["origin"] == "build", f"{run}: wrong input")
    require(ret["execution"] == "linux-x86-64-fixture:bpoz-linux-fixtures", f"{run}: wrong fixture")
    require(ret['bpoz']['revision'] == (run / 'bpoz').read_text().strip() == expected_revision
            and ret['bpoz']['tree'] == expected_tree, f'{run}: source or tree mismatch')
    require(ret["host"]["machine"] == "x86_64" and ret["host"]["system"] == "Linux", f"{run}: wrong host")
    return ret


def full_native(run, manifest, inventory, protected, status):
    record = receipt(run, "native")
    require(record["native_platform"] == PLATFORM and record["case_set"] == manifest, f"{run}: partial native suite")
    counts = record["counts"]
    require(counts["tests"] == len(inventory) and counts["files"] == len(record["cases"]) == 1338, f"{run}: native denominator")
    require(not any(counts[k] for k in ("slow_in_reference","missing","extra","rejected","upstream_race","not_ratcheted")),
            f"{run}: incomplete or unclassified native results")
    require(counts["ratchet"] in ("held","new"), f"{run}: ratchet not held")
    by_id = {}
    files = set()
    live = {}
    for case in record["cases"]:
        require(case["id"].startswith("native/") and case["id"] not in files
                and all(key.partition("::")[0] == case["id"][7:] for key in case["tests"]), f"{run}: invalid/duplicate native file")
        files.add(case["id"])
        require(not by_id.keys() & case["tests"].keys(), f"{run}: repeated native case ID")
        expected_file = "differ" if any(v in ("differ", "rejected", "spurious") for v in case["tests"].values()) else "match"
        require(case["verdict"] == expected_file, f"{run}: inconsistent native file verdict")
        by_id.update(case["tests"])
        require(not live.keys() & case.get('recorded_failures_in_reference_now', {}).keys(), f'{run}: repeated live reference outcome')
        live.update(case.get('recorded_failures_in_reference_now', {}))
    require(by_id.keys() == inventory.keys(), f"{run}: native identities mismatch")
    seen = Counter(by_id.values())
    require(seen.keys() <= NATIVE_VERDICTS and all(counts[k] == seen[k] for k in NATIVE_VERDICTS), f"{run}: verdict totals mismatch")
    lost = sorted(key for key in protected if by_id[key] not in ("passed", "skipped")
                  or by_id[key] != inventory[key].split(":", 1)[0])
    require(not lost, f"{run}: protected native IDs did not match: {lost}")
    unavailable = {k for k,v in by_id.items() if v == "needs_environment"}
    require(unavailable <= {BPOZ328}, f"{run}: unexpected unmeasured native IDs {unavailable}")
    for key, verdict in by_id.items():
        oracle = inventory[key].split(":",1)[0]
        if verdict in ("passed","skipped") and oracle != verdict:
            # This independent reporting gate cannot infer exceptions from changed outcomes.
            require(key == BPOZ328 and oracle == 'failed' and verdict == 'passed' and live.get(key) == 'passed',
                    f'{run}: unexpected oracle outcome {key}: {oracle} -> {verdict}')
    require(all(seen[k] <= old_open_counts[k] for k in old_open_counts),
            f"{run}: more open cases than the recorded proposal; investigate")
    expected_rc = int(bool(seen["differ"] or seen["spurious"] or counts["ratchet"] != "held"))
    require(status == expected_rc, f"{run}: unexpected native gate exit {status}, calculated {expected_rc}")
    frontier = receipt(run, "frontier")
    require(frontier["case_set"] == manifest and frontier["counts"]["files"] == 1338, f"{run}: partial frontier")
    same_product(record, frontier)
    return record, by_id, frontier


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


root, first, second, first_products, second_products, output = map(Path, sys.argv[1:])
expected_revision = subprocess.check_output(["git","-C",str(root),"rev-parse","HEAD"],text=True).strip()
expected_tree = subprocess.check_output(["git","-C",str(root),"rev-parse","HEAD^{tree}"],text=True).strip()
BPOZ328 = "formal/tests/scripts/test-check-fresh.xsh::test_real_sandbox_preserves_read_only_sources_and_hides_home"
old_open_counts = {"unsupported":1072,"differ":87,"spurious":4}
base_statuses = {"artifact-admission","native","frontier"}
first_extras = {"controls","paired","sweep","archive","zxsh-archive","endings"}
second_extras = {"workflow-lint","buildlib","repomod"}
first_status = gate_statuses(first, base_statuses | first_extras)
second_status = gate_statuses(second, base_statuses | second_extras)
a_meta,a_bins = products(first,first_products,expected_revision,expected_tree,"first",first_status)
b_meta,b_bins = products(second,second_products,expected_revision,expected_tree,"second",second_status)
require(a_bins == b_bins and (a_meta["runner"] != b_meta["runner"]) and
        (a_meta["run"],a_meta["attempt"]) == (b_meta["run"],b_meta["attempt"]), "independent execution provenance or frozen product mismatch")
# Independently report the owner-approved duplicate, even if later native or
# frontier checks fail. All original receipts/statuses remain unmodified.
sweep = receipt(first, "sweep")
oracle_policy = runpy.run_path(str(Path(__file__).with_name("zxsh-sweep-disposition.py")))
oracle_graph_path = Path(__file__).parent / "evidence" / "semantic-graph-admission.json"
oracle_graph = read(oracle_graph_path)
oracle_disposition = oracle_policy["admit_report"](
    first, sweep, first_status["sweep"], oracle_graph, expected_revision, expected_tree,
    a_bins, (first / "sweep-duplicate-source.xsh").read_bytes())
approved_sweep_count = int(oracle_disposition is not None)
if oracle_disposition is not None:
    disposition_path = output.with_name("sweep-oracle-disposition.json")
    require(not disposition_path.exists(), "refusing to overwrite oracle disposition")
    disposition_path.write_text(json.dumps(oracle_disposition, indent=2) + "\n")
    print("Owner-approved scoped oracle difference; original sweep status retained:", first_status["sweep"])
    subprocess.run([sys.executable, "-I", str(Path(__file__).with_name("zxsh-sweep-disposition-test.py")),
                    str(first), str(oracle_graph_path), str(first / "sweep-duplicate-source.xsh")], check=True)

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

a, av, af = full_native(first, manifest, inv, protected, first_status["native"])
b, bv, bf = full_native(second, manifest, inv, protected, second_status["native"])
require(artifacts(a) == a_bins and artifacts(b) == b_bins, "actual product bytes differ from native receipt")
require(af["counts"] == bf["counts"], "fresh frontier counts disagree")
# Frontier has diagnostic failures per test rather than the entire native
# inventory; compare stable failure identities/kinds, not duration or absolute path.
require({(c["id"], c["failure_kind"]) for c in af["cases"]} ==
        {(c["id"], c["failure_kind"]) for c in bf["cases"]}, "fresh frontier failure classifications disagree")
same_product(a, b)
require(a["run"] != b["run"] and (first / "fixture").read_text() != (second / "fixture").read_text(),
        "expected independent fixture executions")
require(av == bv, "fresh native verdicts disagree")
for directory, result, archive_hash in ((first, a, '5ef7711bdd2defc8432443b31e52dde3505d8524bd6763ed753c272448b0c5d5'), (second, b, '07b94450ef87c6b143ec04d696c772ac580420223a00113c1df58467af32f754')):
    require((directory/'reference.archive.sha256').read_text().strip() == archive_hash, f'{directory}: wrong source archive')
    require(read(directory / "reference-receipt.json") == published_reference, f"{directory}: wrong Rust receipt")
    require(sha(directory / "reference-tests.tsv") == manifest, f"{directory}: wrong Rust inventory")
    require(result["reference"]["sha256"] == published_reference["xsh_sha256"], f"{directory}: wrong Rust executable")

# Publish a NEW observation for owner review, not an historical allowlist or
# an updated canonical ratchet. Writes are outside the checked-out candidate.
gap_rows = [{"id":k,"verdict":v} for k,v in sorted(av.items()) if v not in ("passed","skipped")]
# This is the older independently retained *observed* complete partition, not
# a recovered historical #198 allowlist. Explicitly report new/removed IDs
# to the owner, even when raw gap counts are unchanged.
prior_path = root / "docs/evidence/zxsh-reference-observed-native-gaps.json"
require(sha(prior_path) == "37fd1380f2c576c58d73a0a21f894b86ada07b36b6d1e306d6d63e9f94e26b45",
        "promoted b293 comparison partition changed")
prior = read(prior_path)
require(prior["target"] == TARGET and prior["source"] == "4b885ddbf7ac9f9318550e5273f146de05db0b1e" and
        prior["protected"] == len(protected), "wrong promoted baseline provenance")
prior_gaps = {row["id"]: row["verdict"] for row in prior["gaps"]}
require(len(prior_gaps) == len(prior["gaps"]) == 1164 and prior_gaps.keys() <= inv.keys() and
        not (prior_gaps.keys() & protected), "promoted baseline partition malformed")
current_gaps = {row["id"]:row["verdict"] for row in gap_rows}
added = [{"id":k, "verdict":v} for k,v in sorted(current_gaps.items()) if prior_gaps.get(k) != v]
removed = [{"id":k, "verdict":v} for k,v in sorted(prior_gaps.items()) if current_gaps.get(k) != v]
print("Delta against actual promoted b293 observation:", len(added), "added/changed;",
      len(removed), "removed/changed.")
require(not output.exists(), "refusing to replace observation")
output.write_text(json.dumps({"schema":"zxsh.reference-observed-gaps.v1","source":expected_revision,
                             "tree":expected_tree,"target":TARGET,"candidate_sha256":a_bins,
                             "producer_artifact":18159263094,
                             "native_receipts":[a["run"],b["run"]],"protected":len(protected),
                             "historical_partition_available":False,"gaps":gap_rows,
                             "gates":{"first":first_status,"second":second_status},
                             "frontier":{"first":af["counts"],"second":bf["counts"]},
                             "prior_observed_partition":{"source":prior["source"],
                               "run":52439758027,"artifact":18113298786,
                               "added_or_changed":added,"removed_or_changed":removed}}, indent=2)+"\n")
print("New gap partition:", sha(output), Counter(row["verdict"] for row in gap_rows))
for k in sorted(old_open_counts | {"needs_environment":1}):
    ids = [row["id"] for row in gap_rows if row["verdict"] == k]
    print(k, len(ids), hashlib.sha256(("\n".join(ids)+"\n").encode()).hexdigest())
print("Native gate statuses retained:", first_status["native"], second_status["native"])
print("Frontier statuses and counts retained:", first_status["frontier"], second_status["frontier"], af["counts"])
require(not added, f"new or changed gaps against the promoted observation: {added}")
non_native = [(str(d),k,v) for d,status in ((first,first_status),(second,second_status))
              for k,v in status.items() if k != "native" and v]
print("Non-native original gate failures retained:", non_native)

controls = receipt(first, "self-test")
require(controls["counts"]["controls"] >= 597 and controls["counts"]["failed"] == 0
        and controls["candidate"]["sha256"] == a_bins[1], "control receipt failed or used another product")
paired = receipt(first, "selection")
require(paired["case_set"] == sha(compat.parent / "parity" / "selection.tsv"), "paired selection identity differs")
counts = paired["counts"]
require(counts == {"match": 6529, "differ": 0, "invalid": 0, "needs_environment": 1},
        f"unexpected paired comparison: {counts}")
paired_ids = [line.split("\t", 1)[0] for line in (compat.parent / "parity" / "selection.tsv").read_text().splitlines()
              if line.strip() and not line.startswith("#")]
actual_ids = [case["id"] for case in paired["cases"]]
require(len(paired_ids) == len(set(paired_ids)) == 6530 and len(actual_ids) == len(set(actual_ids)) == 6530 and
        set(actual_ids) == set(paired_ids), "paired cases are incomplete, duplicated, or extraneous")
left = [c["id"] for c in paired["cases"] if c["verdict"] == "needs_environment"]
require(left == ["local/bpoz300-kernel-calls-unsupported"], f"unexpected paired omission: {left}")
require(paired["candidate"]["sha256"] == artifacts(a)[0] and paired["trace_tools"]["candidate"]["sha256"] == artifacts(a)[1]
        and paired["test_helpers"]["candidate"]["sha256"] == artifacts(a)[2], "paired candidate binaries changed")
same_product(a, sweep)
# The original sweep must compare the exact named fixture, and the same native
# executor must retain the curl compatibility probe without substituting curl.
curl_cases = [c for c in sweep["cases"] if c["id"] == "xsh/docs/snippets/tour/25-retry-curl"]
require(len(curl_cases) == 1 and curl_cases[0]["verdict"] == "match", "named curl fixture did not match")
require((first / "curl-fixture.source").read_text().split()[0] ==
        "5242da749a30dbc36d1f46f66e52e863b0ca114e0ece5f916de2d176223727ef" and
        (first / "curl-fixture.version").read_text().startswith("curl 8.23.0 (x86_64-alpine-linux-musl)") and
        (first / "curl-fixture.status").read_text() == "5\n" and
        (first / "curl-fixture.stdout").read_bytes() == b"" and
        (first / "curl-fixture.stderr").read_bytes() ==
        b"curl: (5) Unsupported proxy syntax in 'http://[': Bad IPv6 address\n",
        "curl fixture provenance differs from the independently qualified control")
archive_contracts = {
    "collision-refuse-replace", "corrupt-tar-trailer", "entry-budget", "hardlink-strip",
    "link-policy", "output-budget", "tar-gzip-extract", "unsafe-names",
}
archive_passes = {name.decode("ascii") for name in re.findall(rb"^xsh-contract: case extract/([\w-]+) pass$", (first / "archive.log").read_bytes(), re.M)}
require(archive_contracts <= archive_passes, f"missing extraction contract witnesses: {archive_contracts - archive_passes}")
sc = sweep["counts"]
require(sc["files"] == 2208 and sc["unmeasured"] == 7 and sc["differ"] == approved_sweep_count and sc["invalid"] == 0
        and sc["unsupported"] <= 114 and sc["executed"]+sc["rejected"]+sc["native_test_files_as_scripts"] >= 2087
        and sc["executed"]+sc["rejected"]+sc["native_test_files_as_scripts"]+sc["unsupported"]+sc["unmeasured"]+approved_sweep_count == sc["files"],
        f"unexpected sweep totals {sc}")
require("579 of 579 native test cases and 10 of 10 commands match." in (second / "buildlib.log").read_text(),
        "missing exact Buildlib summary")
require("Repomod: all 1396 pinned cases passed" in (second / "repomod.log").read_text(), "missing exact Repomod summary")
for consumer in ("buildlib", "repomod"):
    digests = list(second.glob(f".work/tmp/zxsh-{consumer}.*/binaries.sha256"))
    require(len(digests) == 1, f"missing {consumer} product receipt")
    files = {Path(line.split(None, 1)[1]).name: line.split()[0] for line in digests[0].read_text().splitlines()}
    require(tuple(files.get(name) for name in ("zxsh", "zxsht", "xsh-test-helper")) == artifacts(a),
            f"{consumer}: executable changed")

print("Retired old protected IDs (compare their upstream commits with the roadmap):")
for name in sorted(retired):
    print(" ", name)
print("Paired Darwin-only case (verify attribution with the receipt):", left[0])
print(f"reporting agreement: {len(av)} native IDs; {len(protected)} protected exact outcomes; binaries={artifacts(a)}")
unapproved_non_native = [(d,k,v) for d,k,v in non_native
                         if not (approved_sweep_count == 1 and d == str(first) and k == "sweep" and v == 1)]
require(not unapproved_non_native, f"non-native original gates failed: {unapproved_non_native}")
print("Integrated qualification evidence only; known native gaps and raw status retained. No baseline or consumer pin promotion.")
