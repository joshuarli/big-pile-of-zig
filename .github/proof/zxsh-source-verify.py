#!/usr/bin/env python3
"""Fail-closed source-only receipt check; consumes original scorer verdicts."""
import hashlib
import json
from pathlib import Path
import re
import sys

root, scope_path, base_rev, base_tree, head_rev, head_tree = sys.argv[1:]
root, scope_path = Path(root), Path(scope_path)
scope = json.loads(scope_path.read_text())
evidence = root / "evidence"
failures = []
def require(ok, message):
    if not ok:
        failures.append(message)
def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()
def load(path):
    return json.loads(path.read_text())
def normalize(text, checkout, staging):
    # Only the known temporary path prefixes and the existing scorer's test-root shape.
    text = re.sub(r'''(?<![^\s"'])/(?:[^/\s"']+/)*xsh-test-\d+-\d+-\d+-[^/\s"']+''', '<test-dir>', text)
    return text.replace(staging, '<stage>').replace(checkout, '<checkout>')
def reason(folder, case, checkout):
    observation = load(folder / "observation.json")
    require(not observation["problems"] and not observation["watchdog_only"], "bad observation: "+case)
    events = [json.loads(line) for line in (folder / "events.jsonl").read_text().splitlines()]
    matched = [e for e in events if e.get("event") == "case_finished" and e.get("case_id") == case]
    require(len(matched) <= 1, "duplicate event: "+case)
    invocations = load(folder / "invocations.json")
    if matched:
        event = matched[0]
        require(event.get("outcome") not in ("timed_out", "cancelled", "not_executed", "skipped"), "unmeasured legacy: "+case)
        nested = [[r.get("preparation_refused"), r.get("termination"), r.get("status"), r.get("expected_status"),
                   bytes.fromhex(r["stderr_hex"]).decode("utf-8", "replace")] for r in invocations.get(case, [])]
        values = [event.get("outcome"), event.get("reason"), event.get("detail"), nested]
        require(bool(event.get("reason") or event.get("detail") or any(row[4] for row in nested)), "missing legacy detail: "+case)
    else:
        rejects = [e for e in events if e.get("event") == "file_rejected"]
        require(len(rejects) == 1, "no unique file rejection: "+case)
        values = [[(e.get("reason"), e.get("detail")) for e in rejects],
                  (folder / "stderr").read_text(errors="replace"), (folder / "stdout").read_text(errors="replace")]
        require(bool(values[0] or values[1] or values[2]), "missing file rejection evidence: "+case)
    # Normalize only paths, not arbitrary error text or status.
    return normalize(json.dumps(values, sort_keys=True, ensure_ascii=False), checkout, observation["base"])

pin = scope["reference"]["source"]
rel = Path("apps/zxsh/compat")
inventory = rel / "inventory/linux-x86-64-musl" / pin / "tests.tsv"
passing = rel / "progress/linux-x86-64-musl" / pin / "passing.txt"
expected = {}
for line in (root / "base" / inventory).read_text().splitlines()[1:]:
    case, outcome = line.split("\t", 1)
    if case.partition("::")[0] in scope["files"]:
        require(case not in expected, "duplicate frozen ID: "+case)
        expected[case] = outcome.split(":", 1)[0]
protected = {line for line in (root / "base" / passing).read_text().splitlines() if line and not line.startswith("#")}
require(len(protected) == 17774 and len(expected) == scope["total"] == 276, "wrong frozen inventory")
protected &= expected.keys()
require(len(protected) == scope["protected"] == 231, "wrong protected cohort")
maps, reasons = {}, {}
for arm, rev, tree in (("base", base_rev, base_tree), ("head", head_rev, head_tree)):
    checkout = root / arm
    folder = evidence / arm
    require(sha(checkout / inventory) == scope["inventory_sha256"], "inventory changed: "+arm)
    require(sha(checkout / passing) == scope["passing_sha256"], "ratchet changed: "+arm)
    native = load(folder / "native.json")
    require((folder / "native.status").read_text().strip() in ("0", "1"), "native setup or execution error: "+arm)
    require(native["mode"] == "native" and bool(native["finished"]), "incomplete receipt: "+arm)
    require(native["bpoz"] == {"revision":rev,"tree":tree,"dirty":False,"changes":[]}, "source mismatch: "+arm)
    require(native["target"] == pin and native["case_set"] == scope["inventory_sha256"]+" restricted to "+",".join(scope["files"]), "scope mismatch: "+arm)
    require(native["native_platform"] == "linux-x86-64-musl" and native["host"]["machine"] == "x86_64", "not native AMD64")
    require(native["reference"]["sha256"] == scope["reference"]["verification_products_sha256"]["xsh"], "reference mismatch: "+arm)
    hashes = dict(line.split("  ", 1)[::-1] for line in (folder/"products.sha256").read_text().splitlines())
    require(set(hashes) == {"zxsh","zxsht","xsh-test-helper"}, "triplet missing: "+arm)
    require(all(sha(checkout/"zig-out/bin"/name) == digest for name,digest in hashes.items()), "product changed: "+arm)
    require(native["candidate"]["sha256"] == hashes["zxsht"] and native["candidate"]["zxsh_sha256"] == hashes["zxsh"] and native["candidate"]["xsh_test_helper_sha256"] == hashes["xsh-test-helper"], "native product identity: "+arm)
    require(native["counts"]["tests"] == 276, "wrong native count: "+arm)
    require(set(row["id"] for row in native["cases"]) == {"native/"+p for p in scope["files"]} and len(native["cases"]) == 13, "wrong file cohort: "+arm)
    outcomes, evidence_reasons = {}, {}
    for row in native["cases"]:
        path = row["id"].removeprefix("native/")
        raw = folder / "capture" / path.replace("/", "__")
        observer = load(raw / "observation.json")
        require(set(observer["expected_ids"]) == {case for case in expected if case.partition("::")[0] == path}, "capture scope mismatch: "+path)
        require(not observer["problems"] and not observer["watchdog_only"], "bad raw capture: "+path)
        for case, outcome in row["tests"].items():
            require(case in expected and case not in outcomes, "unexpected or duplicate case: "+case)
            require(outcome in ("passed", "unsupported", "differ"), "unmeasured/invalid native outcome: "+case+" "+outcome)
            if outcome != "passed":
                evidence_reasons[case] = reason(raw, case, str(checkout))
            outcomes[case] = outcome
    require(set(outcomes) == set(expected), "native ID coverage: "+arm)
    require(all(outcomes.get(case) == expected[case] for case in protected), "protected loss: "+arm)
    maps[arm], reasons[arm] = outcomes, evidence_reasons

legacy, gains, new = {}, [], []
for case in sorted(expected):
    before, after = maps["base"].get(case), maps["head"].get(case)
    if before == after == "passed":
        continue
    if after == "passed" and before in ("unsupported", "differ"):
        gains.append(case)
    elif before == after and before in ("unsupported", "differ"):
        legacy[case] = {"verdict": after, "reason_equal":reasons["base"].get(case) == reasons["head"].get(case)}
        require(legacy[case]["reason_equal"], "changed legacy reason: "+case)
    else:
        new.append({"id":case,"base":before,"head":after})
require(not new, "new or changed native disagreements")

direct = []
for case in scope["direct"]:
    leaf = case["id"].replace("/", "_")
    outs = {}
    for arm in ("rust","base","head"):
        d = evidence/"direct"/arm/leaf
        stdout, stderr = (d/"stdout").read_bytes(), (d/"stderr").read_bytes()
        # All arms execute the same exact head fixture on the same native stock container.
        stderr = stderr.replace(str(root/"head").encode(), b"<checkout>")
        outs[arm] = (int((d/"status").read_text()), hashlib.sha256(stdout).hexdigest(), hashlib.sha256(stderr).hexdigest())
    target = (case["exit"], case["stdout_sha256"], case["stderr_sha256"])
    require(outs["rust"] == target and outs["head"] == target, "direct mismatch: "+case["id"])
    require((outs["base"] != target) == case["expected_base_difference"], "base witness mismatch: "+case["id"])
    direct.append({"id":case["id"],"expected":target,"actual":outs})
report = {"schema":"bpoz.zxsh-source-evidence.v1","disposition":"source-only-pass" if not failures else "source-only-hold",
          "base":base_rev,"base_tree":base_tree,"head":head_rev,"head_tree":head_tree,
          "scope_sha256":sha(scope_path),"protected":len(protected),"native":maps,"legacy":legacy,
          "gains":gains,"changed":new,"direct":direct,"failures":failures,"strict_release_qualified":False}
(evidence/"source-verdict.json").write_text(json.dumps(report,indent=2)+"\n")
print(json.dumps({k:v for k,v in report.items() if k not in ("native","legacy","direct")},indent=2))
raise SystemExit(bool(failures))
