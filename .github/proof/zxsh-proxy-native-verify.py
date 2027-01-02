#!/usr/bin/env python3
"""Proxy source-only native scope check; preserve original scorer verdicts and exact recorded skips."""
from collections import Counter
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
def normalized_reason(values, checkout, observation, case):
    # Only the actually observed native staging root, case/PID-bound test
    # directory, sibling tools and checkout prefix. No port, time, DNS, or
    # diagnostic-message masking; unobserved staging paths are errors.
    path, name = case.split("::",1)
    stage = observation["base"]
    require(observation["path"] == path, "capture path mismatch: "+case)
    if not re.fullmatch(re.escape(checkout)+r"/\.work/[a-z0-9_]{8}/"+re.escape(path.replace("/","__")),stage):
        raise ValueError("unexpected staging root: "+stage)
    runroot = stage.rsplit("/",1)[0]
    pid = observation["runner_pid"]
    def one(text):
        if isinstance(pid,int) and pid>0:
            text = re.sub(re.escape(stage)+r"/work/tmp/xsh-test-"+str(pid)+r"-[0-9]+-[0-9]+-"+re.escape(name)+r"(?=/|\s|[\"']|$)", "<test-dir>", text)
        for tool in ("zxsh","zxsht","xsh-test-helper"):
            text = re.sub(re.escape(runroot+"/tools/"+tool)+r"(?=$|[\s\"'])", "<tools>/"+tool, text)
        text = text.replace(stage, "<stage>")
        if checkout+"/.work/" in text: raise ValueError("unexpected generated path: "+case)
        return text.replace(checkout+"/", "<checkout>/")
    def walk(value):
        if isinstance(value,str): return one(value)
        if isinstance(value,list): return [walk(x) for x in value]
        if isinstance(value,dict): return {k:walk(v) for k,v in value.items()}
        if isinstance(value,tuple): return [walk(x) for x in value]
        return value
    return json.dumps(walk(values),sort_keys=True,ensure_ascii=False)

def raw_terminals(rows, path, scored):
    # Existing scorer may collapse terminals into a dictionary; independently
    # demand complete unique ID coverage for every non-rejected file. Retain
    # original scorer verdicts (nested replays can change a raw outcome's
    # classification). A whole-file unsupported rejection is allowed only if
    # exactly one matching rejection explains every scoped ID in that file.
    if len(rows)==1 and rows[0].get("event")=="file_rejected":
        require(rows[0].get("file")==path and rows[0].get("reason")=="unsupported" and set(scored.values())=={"unsupported"}, "invalid file rejection: "+path)
        return
    require(bool(rows) and rows[0].get("event")=="run_started" and rows[-1].get("event")=="run_finished", "incomplete terminal ledger: "+path)
    if not rows: return
    start,finish=rows[0],rows[-1]
    ids=start.get("selected",[])
    require(isinstance(ids,list) and len(ids)==len(set(ids)) and set(ids)==set(scored), "wrong raw selection: "+path)
    require(all(event.get("schema")==1 and event.get("run_id")==start.get("run_id") for event in rows), "mixed raw run: "+path)
    started,terminal=set(),{}
    for event in rows[1:-1]:
        key=event.get("case_id")
        require(key in scored, "unexpected raw case: "+str(key))
        if event.get("event")=="case_started":
            require(key not in started and key not in terminal, "duplicate/late raw start: "+str(key))
            started.add(key)
        elif event.get("event")=="case_finished":
            require(key in started and key not in terminal, "duplicate/missing-start raw terminal: "+str(key))
            terminal[key]=event.get("outcome")
        else:
            require(False, "unexpected raw event: "+path)
    require(started==set(terminal)==set(scored), "incomplete raw cases: "+path)
    counts=Counter(terminal.values())
    allowed={"passed","failed","skipped","timed_out","cancelled","not_executed"}
    require(set(counts)<=allowed and not any(counts[k] for k in ("timed_out","cancelled","not_executed")), "unmeasured raw execution: "+path)
    require(finish.get("selected")==finish.get("completed")==len(scored) and finish.get("counts")=={k:counts[k] for k in allowed}, "wrong raw terminal counts: "+path)
    require(all(terminal.get(k)=="skipped" for k,v in scored.items() if v=="skipped"),"raw skipped outcome missing: "+path)

def skip_reason(folder, case, wanted):
    observation = load(folder / "observation.json")
    require(not observation["problems"] and not observation["watchdog_only"], "bad skip observation: "+case)
    rows = [json.loads(line) for line in (folder / "events.jsonl").read_text().splitlines()]
    events = [e for e in rows if e.get("event")=="case_finished" and e.get("case_id")==case]
    require(len(events)==1, "missing or duplicate skip: "+case)
    if len(events)!=1: return None
    event=events[0]; reason=event.get("reason") or {}
    require(event.get("outcome")=="skipped" and reason.get("kind")=="test_skip" and reason.get("detail")==wanted,
            "canonical skip reason changed: "+case)
    return reason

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
    return normalized_reason(values, checkout, observation, case)

pin = scope["reference"]["source"]
rel = Path("apps/zxsh/compat")
inventory = rel / "inventory/linux-x86-64-musl" / pin / "tests.tsv"
passing = rel / "progress/linux-x86-64-musl" / pin / "passing.txt"
expected, recorded = {}, {}
for line in (root / "base" / inventory).read_text().splitlines()[1:]:
    case, outcome = line.split("\t", 1)
    if case.partition("::")[0] in scope["files"]:
        require(case not in expected, "duplicate frozen ID: "+case)
        expected[case] = outcome.split(":", 1)[0]
        recorded[case] = outcome
protected = {line for line in (root / "base" / passing).read_text().splitlines() if line and not line.startswith("#")}
require(len(protected) == 17774 and len(expected) == scope["total"] == 283, "wrong frozen inventory")
protected &= expected.keys()
require(len(protected) == scope["protected"] == 241 and sorted(protected)==scope["protected_ids"], "wrong protected cohort")
require(recorded==scope["expected_outcomes"],"frozen scoped outcomes differ")
skips = scope["recorded_skip_reasons"]
require(skips == {case:value.removeprefix("skipped: ") for case,value in recorded.items() if value.startswith("skipped: ")} and len(skips)==16 and skips.keys()<=protected,"wrong exact skip cohort")
# Bind the stock fixture used by the actual native run. This is a source
# evidence execution context, not a claim of strict environment admission.
fixture=(evidence/"fixture").read_text().split()
expected_image="oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f"
require(len(fixture)>=5 and re.fullmatch(r"[0-9a-f]{64}",fixture[0]) is not None and fixture[1]==expected_image and fixture[2]=="sha256:"+expected_image.split("sha256:")[1] and fixture[3]=="false", "unexpected native fixture identity")
require((evidence/"fixture-policy").read_text().strip()=="false 0 0", "nonstock fixture policy")
fixture_env=(evidence/"fixture-env").read_text()
require(re.search(r"^uid=1000\([^)]*\) gid=1000\([^)]*\)",fixture_env,re.M) is not None and re.search(r"^Seccomp:\s*2$",fixture_env,re.M) is not None and re.search(r"^Linux .* x86_64 GNU/Linux$",fixture_env,re.M) is not None,"wrong native fixture user/confinement/architecture")
maps, reasons = {}, {}
for arm, rev, tree in (("base", base_rev, base_tree), ("head", head_rev, head_tree)):
    checkout = root / arm
    folder = evidence / arm
    require(sha(checkout / inventory) == scope["inventory_sha256"], "inventory changed: "+arm)
    require(sha(checkout / passing) == scope["passing_sha256"], "ratchet changed: "+arm)
    native = load(folder / "native.json")
    require((folder / "native.status").read_text().strip() in ("0", "1"), "native setup or execution error: "+arm)
    require(native["mode"] == "native" and native["class"]=="qualifying" and native["execution"]=="linux-x86-64-fixture:bpoz-zxsh-proxy" and bool(native["finished"]), "incomplete or wrong-source execution receipt: "+arm)
    require(native["bpoz"] == {"revision":rev,"tree":tree,"dirty":False,"changes":[]}, "source mismatch: "+arm)
    require(native["target"] == pin and native["case_set"] == scope["inventory_sha256"]+" restricted to "+",".join(scope["files"]), "scope mismatch: "+arm)
    require(native["native_platform"] == "linux-x86-64-musl" and native["host"]["machine"] == "x86_64" and native["host"]["system"]=="Linux", "not native Linux AMD64")
    require(native["reference"]["sha256"] == scope["reference"]["verification_products_sha256"]["xsh"] and native["reference"]["provenance"]["revision"]==pin, "reference mismatch: "+arm)
    require(native["candidate"]["origin"]=="build" and native["candidate"]["path"]==str(checkout/"zig-out/bin/zxsht"), "candidate source origin/path mismatch: "+arm)
    require("fixture tool(s)" not in (folder/"native.log").read_text(),"missing fixture tool: "+arm)
    hashes = dict(line.split("  ", 1)[::-1] for line in (folder/"products.sha256").read_text().splitlines())
    require(set(hashes) == {"zxsh","zxsht","xsh-test-helper"}, "triplet missing: "+arm)
    require(all(sha(checkout/"zig-out/bin"/name) == sha(folder/"products"/name) == digest for name,digest in hashes.items()), "live or archived product changed: "+arm)
    require(native["candidate"]["sha256"] == hashes["zxsht"] and native["candidate"]["zxsh_sha256"] == hashes["zxsh"] and native["candidate"]["xsh_test_helper_sha256"] == hashes["xsh-test-helper"], "native product identity: "+arm)
    require(native["counts"]["tests"] == scope["total"] and native["counts"]["ratchet"] in ("held","new"), "wrong native count or ratchet: "+arm)
    require(all(native["counts"][k]==0 for k in ("rejected","missing","extra","spurious","needs_environment","upstream_race","not_ratcheted")), "unmeasured or incomplete native cohort: "+arm)
    require(set(row["id"] for row in native["cases"]) == {"native/"+p for p in scope["files"]} and len(native["cases"]) == len(scope["files"]), "wrong file cohort: "+arm)
    outcomes, evidence_reasons = {}, {}
    for row in native["cases"]:
        path = row["id"].removeprefix("native/")
        raw = folder / "capture" / path.replace("/", "__")
        require(not row.get("recorded_failures_in_reference_now"),"live recorded failure reclassification requires separate proof: "+path)
        raw_terminals([json.loads(line) for line in (raw/"events.jsonl").read_text().splitlines()],path,row["tests"])
        observer = load(raw / "observation.json")
        require(set(observer["expected_ids"]) == {case for case in expected if case.partition("::")[0] == path}, "capture scope mismatch: "+path)
        require(not observer["problems"] and not observer["watchdog_only"], "bad raw capture: "+path)
        for case, outcome in row["tests"].items():
            require(case in expected and case not in outcomes, "unexpected or duplicate case: "+case)
            require(outcome in ("passed", "unsupported", "differ") or (outcome=="skipped" and case in skips), "unmeasured/invalid native outcome: "+case+" "+outcome)
            if outcome == "skipped" and case in skips:
                evidence_reasons[case] = skip_reason(raw, case, skips[case])
            elif outcome != "passed":
                evidence_reasons[case] = reason(raw, case, str(checkout))
            outcomes[case] = outcome
    require(set(outcomes) == set(expected), "native ID coverage: "+arm)
    require(all(outcomes.get(case) == expected[case] for case in protected), "protected loss: "+arm)
    # Original passing_ratchet NEW denotes a gain relative to the frozen
    # passing ledger, not necessarily a base->head gain. Recompute exactly
    # from this arm's complete observed IDs after checking no protected loss.
    arm_gains = {case for case,outcome in outcomes.items() if case not in protected and outcome==expected[case]}
    require(native["counts"]["ratchet"] == ("new" if arm_gains else "held"), "ratchet count not substantiated by exact outcomes: "+arm)
    counted=Counter(outcomes.values())
    require(all(native["counts"].get(v)==counted[v] for v in ("passed","skipped","unsupported","differ")), "scorer counts do not match exact map: "+arm)
    expected_status=int(bool(counted["differ"] or arm_gains))
    require((folder/"native.status").read_text().strip()==str(expected_status),"scorer return does not match ratchet and differences: "+arm)
    maps[arm], reasons[arm] = outcomes, evidence_reasons

legacy, gains, new = {}, [], []
for case in sorted(expected):
    before, after = maps["base"].get(case), maps["head"].get(case)
    if before == after == "passed":
        continue
    if before == after == "skipped" and case in skips:
        require(reasons["base"].get(case)==reasons["head"].get(case),"changed canonical skip evidence: "+case)
        continue
    if after == "passed" and before in ("unsupported", "differ") and expected[case]=="passed":
        gains.append(case)
    elif before == after and before in ("unsupported", "differ"):
        legacy[case] = {"verdict": after, "reason_equal":reasons["base"].get(case) == reasons["head"].get(case)}
        require(legacy[case]["reason_equal"], "changed legacy reason: "+case)
    else:
        new.append({"id":case,"base":before,"head":after})
require(not new, "new or changed native disagreements")

report = {"schema":"bpoz.zxsh-proxy-native-source-evidence.v1","disposition":"proxy-native-source-pass" if not failures else "proxy-native-source-hold",
          "base":base_rev,"base_tree":base_tree,"head":head_rev,"head_tree":head_tree,
          "scope_sha256":sha(scope_path),"protected":len(protected),"native_ids":len(expected),"matched_recorded_skips":len(skips),
          "native":maps,"legacy":legacy,"gains":gains,"changed":new,"failures":failures,
          "strict_release_qualified":False,"merge_authorized":False}
(evidence/"proxy-native-verdict.json").write_text(json.dumps(report,indent=2)+"\n")
print(json.dumps({k:v for k,v in report.items() if k not in ("native","legacy")},indent=2))
raise SystemExit(bool(failures))
