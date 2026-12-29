"""Scope a single owner-approved raw diagnostic difference; never rewrite it."""

from pathlib import Path
import hashlib
import json
import re

TARGET = "b29303014216eda9e3ec3625f37d1b89d9003c34"
CASE = "xsh/docs/snippets/spec/rejected/31-rel-path-unvalidated"
SOURCE_SHA = "f2b1485f63bc6ce88ee37f11e9ab02444d9459f17287a1789f0af95d827c6e24"
REFERENCE_XSH_SHA = "f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc"
REFERENCE_STDERR_SHA = "b407d17fcdc479045766549f9bb0b035215884c9d76e88e11bacdb889e9a41d5"
CANDIDATE_STDERR_SHA = "9cf85163f0035d302de222df95d71349a5ad30d73de17fed5720482c2fa9585b"
DUPLICATE_BLOCK_SHA = "29d73480412e43bd15cf39cc45d008e6ece55de3b0152a763699300178227b8e"
POLICY = "b293-relpath-one-redundant-oracle-diagnostic"
PRODUCTS = ("zxsh", "zxsht", "xsh-test-helper")


def require(test, reason):
    if not test:
        raise ValueError(reason)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def unique(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, f"duplicate JSON key {key}")
        result[key] = value
    return result


def read(path):
    return json.loads(path.read_bytes(), object_pairs_hook=unique)


def hashes(meta):
    return (meta["sha256"], meta["zxsht_sha256"], meta["xsh_test_helper_sha256"])


def verify_duplicate(*, mode, case_id, target, source, reference_sha, candidate_hashes,
                     verified_hashes, raw_status, raw_differences, invalid,
                     reference, candidate, reference_stdout, candidate_stdout,
                     reference_stderr, candidate_stderr):
    """A proof predicate, not a diagnostic normalizer or a comparator."""
    require(mode == "sweep" and case_id == CASE and target == TARGET, "wrong exception scope")
    require(sha(source) == SOURCE_SHA and reference_sha == REFERENCE_XSH_SHA, "wrong oracle identity")
    require(tuple(candidate_hashes) == tuple(verified_hashes) and len(verified_hashes) == 3
            and all(re.fullmatch(r"[0-9a-f]{64}", value) for value in verified_hashes),
            "wrong currently admitted native product")
    require(raw_status == 1 and raw_differences == 1 and invalid == 0, "wrong raw gate status")
    require(reference == candidate == {"termination": "exit 2", "effects": {}, "problems": []}
            and reference_stdout == candidate_stdout == b"", "different rejection behavior")
    require(sha(reference_stderr) == REFERENCE_STDERR_SHA
            and sha(candidate_stderr) == CANDIDATE_STDERR_SHA, "different raw diagnostics")
    ref = [b for b in re.split(rb"(?=^err\[)", reference_stderr, flags=re.M) if b]
    got = [b for b in re.split(rb"(?=^err\[)", candidate_stderr, flags=re.M) if b]
    require(len(ref) == 9 and len(got) == 8 and ref[6] == ref[7]
            and len(ref[6]) == 395 and sha(ref[6]) == DUPLICATE_BLOCK_SHA
            and b"31-rel-path-unvalidated.xsh:14:24\n" in ref[6], "wrong duplicate block")
    require(b"".join(ref[:7] + ref[8:]) == candidate_stderr,
            "another ordered diagnostic difference")
    return {
        "policy": POLICY,
        "owner_decision": "Allow this one duplicate exception",
        "owner_decision_received_local": "2026-12-29T08:41:50-08:00",
        "source": CASE + ".xsh",
        "source_sha256": SOURCE_SHA,
        "target": TARGET,
        "reference_sha256": reference_sha,
        "candidate_sha256": dict(zip(PRODUCTS, verified_hashes, strict=True)),
        "raw_sweep_status": raw_status,
        "raw_differ": raw_differences,
        "raw_invalid": invalid,
        "raw_reference_stderr_sha256": REFERENCE_STDERR_SHA,
        "raw_candidate_stderr_sha256": CANDIDATE_STDERR_SHA,
        "raw_reference_diagnostics": 9,
        "raw_candidate_diagnostics": 8,
        "redundant_reference_block_sha256": DUPLICATE_BLOCK_SHA,
        "redundant_reference_ordinals": [7, 8],
        "disposition": "approved_exact_oracle_duplicate",
    }


def admit_report(run, sweep, status, graph, expected_revision, expected_tree,
                 verified_hashes, source):
    """Bind the approved predicate to the actual independently admitted graph."""
    require(sweep["mode"] == "sweep" and sweep["target"] == TARGET
            and sweep["class"] == "qualifying", "not the qualifying sweep")
    require(sweep["bpoz"]["revision"] == expected_revision
            and sweep["bpoz"]["tree"] == expected_tree and sweep["bpoz"]["dirty"] is False,
            "wrong sweep source")
    manifest = graph["product"]
    require(manifest["reference"] == TARGET and manifest["revision"] == expected_revision
            and manifest["tree"] == expected_tree and manifest["native_tests"] is True
            and manifest["optimize"] == "ReleaseSafe"
            and manifest["target"] == "x86_64-linux-musl", "wrong admitted graph source")
    require(tuple(graph["executables"][name]["sha256"] for name in PRODUCTS)
            == tuple(verified_hashes), "wrong admitted graph hashes")
    product = read(run / "product.json")
    require(product["producer_artifact"] == graph["artifact"]
            and product["revision"] == expected_revision and product["tree"] == expected_tree
            and product["origin"] == "restored-exact-build-artifact" and product["mode"] == "first"
            and (run / "producer-artifact.id").read_text().strip() == str(graph["artifact"])
            and (run / "producer-artifact.sha256").read_text().strip() == graph["zip_sha256"],
            "wrong frozen product provenance")
    require(read(run / "producer-product.json") == manifest
            and hashes(sweep["candidate"]) == tuple(verified_hashes),
            "wrong exact sweep product bytes")
    require(sweep["reference"]["sha256"] == REFERENCE_XSH_SHA, "wrong reference executable")
    counts = sweep["counts"]
    case_ids = [case["id"] for case in sweep["cases"]]
    require(len(case_ids) == len(set(case_ids)), "duplicate sweep case IDs")
    matches = [case for case in sweep["cases"] if case["id"] == CASE]
    differences = [case["id"] for case in sweep["cases"] if case["verdict"] == "differ"]
    invalid = [case for case in sweep["cases"] if case["verdict"] == "invalid"]
    require(len(matches) == 1, "wrong approved-case denominator")
    if status == 0 and counts["differ"] == 0 and counts["invalid"] == 0:
        require(not differences and not invalid and matches[0]["verdict"] == "match",
                "green sweep receipt inconsistent")
        return None
    require(differences == [CASE] and not invalid and matches[0]["verdict"] == "differ",
            "sweep contains a different or additional failure")
    run_id = sweep["run"]
    require(re.fullmatch(r"\d{8}T\d{6}Z-sweep-\d+", run_id), "wrong sweep receipt name")
    # The evidence archive has already been validated and unpacked. Do not
    # follow arbitrary paths stored in the receipt.
    evidence = run / "gate-receipts" / "sweep" / run_id / CASE.replace("/", "__")
    files = {name: evidence / name for name in (
        "reference.json", "candidate.json", "reference.stdout", "candidate.stdout",
        "reference.stderr", "candidate.stderr")}
    require(all(path.is_file() and not path.is_symlink() for path in files.values()),
            "missing raw sweep evidence")
    disposition = verify_duplicate(mode=sweep["mode"], case_id=CASE, target=sweep["target"],
        source=source, reference_sha=sweep["reference"]["sha256"],
        candidate_hashes=hashes(sweep["candidate"]), verified_hashes=verified_hashes,
        raw_status=status, raw_differences=counts["differ"], invalid=counts["invalid"],
        reference=read(files["reference.json"]), candidate=read(files["candidate.json"]),
        reference_stdout=files["reference.stdout"].read_bytes(),
        candidate_stdout=files["candidate.stdout"].read_bytes(),
        reference_stderr=files["reference.stderr"].read_bytes(),
        candidate_stderr=files["candidate.stderr"].read_bytes())
    return {**disposition, "candidate_revision": expected_revision,
            "candidate_tree": expected_tree, "producer_artifact": graph["artifact"],
            "producer_zip_sha256": graph["zip_sha256"], "raw_sweep_receipt": run_id,
            "raw_sweep_receipt_sha256": sha((run / "gate-receipts" / "sweep" / (run_id + ".json")).read_bytes())}
