#!/usr/bin/env python3
"""Strict, scope-driven evidence verifier. No promotion or temp-name rewriting."""
from collections import Counter
import csv
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import sys

ALLOWED = {"passed", "unsupported", "differ"}
BAD = {"skipped", "rejected", "missing", "extra", "spurious", "needs_environment",
       "upstream_race", "not_ratcheted"}
REF_PRODUCTS = {"xsh", "xsht", "xsh-test-helper"}
PRODUCTS = {"zxsh", "zxsht", "xsh-test-helper"}

def need(condition, message):
    if not condition:
        raise ValueError(message)

def sha(data):
    return hashlib.sha256(data).hexdigest()

def read(path):
    return path.read_bytes()

def load(path):
    return json.loads(read(path))

def hexid(value, size):
    return isinstance(value, str) and re.fullmatch(r"[0-9a-f]{%d}" % size, value) is not None

def relative(value):
    p = PurePosixPath(value)
    return not p.is_absolute() and p.as_posix() == value and ".." not in p.parts and value != "."

def exact_prefix(text, path, marker):
    # Only a recorded absolute directory and exact component boundary may be
    # normalized. Unknown temporary directory names, PIDs and timing stay raw.
    need(path.startswith("/") and not path.endswith("/"), "invalid observed path")
    return re.sub(r"(?<![A-Za-z0-9_./-])" + re.escape(path) + r"(?=$|[/\s:'\"])", marker, text)

def reason_value(value, checkout, staging):
    if isinstance(value, str):
        return exact_prefix(exact_prefix(value, staging, "<stage>"), checkout, "<checkout>")
    if isinstance(value, list):
        return [reason_value(v, checkout, staging) for v in value]
    if isinstance(value, dict):
        return {k: reason_value(v, checkout, staging) for k, v in value.items()}
    return value

def legacy_reason(raw, case, path, checkout, observer, events, invokes):
    staging = observer["base"]
    need(staging.startswith(checkout + "/.work/") and
         PurePosixPath(staging).name == path.replace("/", "__"), "unexpected staging: " + case)
    matched = [e for e in events if e.get("event") == "case_finished" and e.get("case_id") == case]
    need(len(matched) <= 1, "duplicate legacy event: " + case)
    if matched:
        event = matched[0]
        need(event["outcome"] not in ("timed_out", "cancelled", "not_executed", "skipped"),
             "unmeasured legacy: " + case)
        nested = [[r.get("preparation_refused"), r.get("termination"), r.get("status"),
                   r.get("expected_status"), bytes.fromhex(r["stderr_hex"]).decode("utf-8", "strict")]
                  for r in invokes.get(case, [])]
        values = [event["outcome"], event.get("reason"), event.get("detail"), nested]
        need(bool(event.get("reason") or event.get("detail") or any(row[4] for row in nested)),
             "missing legacy detail: " + case)
    else:
        rejected = [e for e in events if e.get("event") == "file_rejected" or
                    (e.get("event") == "case_finished" and e.get("case_id") == path)]
        need(len(rejected) == 1, "no unique file rejection: " + case)
        e = rejected[0]
        values = [e.get("event"), e.get("outcome"), e.get("reason"), e.get("detail"),
                  read(raw / "stderr").decode("utf-8", "strict"),
                  read(raw / "stdout").decode("utf-8", "strict")]
        need(bool(values[2] or values[3] or values[4] or values[5]), "missing rejection detail: " + case)
    return reason_value(values, checkout, staging)

def index_unique(rows, key):
    out = {}
    for item in rows:
        ident = key(item)
        need(ident not in out, "duplicate: " + ident)
        out[ident] = item
    return out

def parse_tree(path):
    return index_unique([(line.split("\t", 1)[1], line.split("\t", 1)[0])
                         for line in path.read_text().splitlines()], lambda item: item[0])

def validate_scope(scope, folder):
    need(scope["schema"] == "bpoz.zxsh-source-scope.v2" and isinstance(scope["ready"], bool), "scope schema")
    need(all(hexid(scope[k], 40) for k in ("base", "base_tree", "head", "head_tree")), "source IDs")
    need(scope["base"] != scope["head"] and scope["base_tree"] != scope["head_tree"], "empty source pair")
    prior=scope["prior_baseline"]
    need(hexid(prior["source"],40) and hexid(prior["checker_blob"],40)
         and hexid(prior["product_sha256"],64) and hexid(prior["raw_receipt_sha256"],64), "prior baseline identity")
    need(scope["reference"]["artifact_id"] > 0 and hexid(scope["reference"]["artifact_sha256"], 64)
         and hexid(scope["reference"]["source"], 40) and hexid(scope["reference"]["tree"], 40), "reference IDs")
    rh = scope["reference"]["verification_products_sha256"]
    need(set(rh) == REF_PRODUCTS and all(hexid(v,64) for v in rh.values()), "reference product IDs")
    files = scope["files"]
    need(files and files == sorted(set(files)) and all(relative(p) and p.endswith(".xsh") for p in files),
         "scope files")
    need(scope["total"] > 0 and 0 < scope["protected"] <= scope["total"]
         and scope["frozen_total"] >= scope["total"] and scope["frozen_protected"] >= scope["protected"],
         "invalid counts")
    for p, h in scope["changed"].items():
        need(relative(p) and hexid(h,40), "invalid scope change: " + p)
    for name, key in [("scope-files.txt","scope_files_sha256"),("scope-inventory.tsv","scope_inventory_sha256"),
                      ("scope-protected.txt","scope_protected_sha256"),("direct-selection.tsv","direct_selection_sha256"),
                      ("direct-expected.tsv","direct_expected_sha256")]:
        need(sha(read(folder/name)) == scope[key], "bound scope file: " + name)
    need((folder/"scope-files.txt").read_text().splitlines() == files, "scope file list differs")
    expected_rows = index_unique(list(csv.DictReader((folder/"direct-expected.tsv").read_text().splitlines(),delimiter="\t")), lambda r:r["id"])
    selected = index_unique([ln.split("\t") for ln in (folder/"direct-selection.tsv").read_text().splitlines()], lambda r:r[0])
    direct = index_unique(scope["direct"], lambda r:r["id"])
    need(direct and set(direct) == set(selected) == set(expected_rows), "direct scope missing or extra ID")
    need(len(set(r["id"].replace("/", "_") for r in direct.values())) == len(direct), "duplicate direct evidence leaf")
    for ident, case in direct.items():
        row, expected = selected[ident], expected_rows[ident]
        need(len(row) == 4 and ident.startswith("local/") and relative(ident), "invalid direct selection")
        need(case["input"] == "apps/zxsh/parity/" + row[1].removeprefix("local:") and row[1].startswith("local:")
             and relative(case["input"]) and scope["changed"].get(case["input"]) == case["blob"], "fixture identity")
        need(case["args"] == json.loads(row[2]) == [] and case["env"] == json.loads(row[3])
             and case["env"] in ({"XSH_PREPARED_CACHE":"off"},{"XSH_PREPARED_CACHE":"off","XSH_INTERNAL_TEST_FORCE_FRAMES":"1"}), "direct argv/environment")
        need(expected["input"] == row[1] and int(expected["reference_exit"]) == case["exit"]
             and expected["reference_stdout_sha256"] == case["stdout_sha256"]
             and expected["reference_stderr_normalized_sha256"] == case["stderr_sha256"]
             and (expected["baseline_exact"] == "differ") == case["expected_base_difference"]
             and int(expected["baseline_exit"])==case["baseline_exit"]
             and expected["baseline_stdout_sha256"]==case["baseline_stdout_sha256"]
             and expected["baseline_stderr_normalized_sha256"]==case["baseline_stderr_sha256"]
             and case["exit"] in (0,1,2) and case["baseline_exit"] in (0,1,2)
             and all(hexid(case[k],64) for k in ("stdout_sha256","stderr_sha256","baseline_stdout_sha256","baseline_stderr_sha256"))
             and all(hexid(expected[k],64) for k in ("baseline_status_raw_sha256","baseline_stderr_raw_sha256")),
             "direct expected row")
        base_tuple=(case["baseline_exit"],case["baseline_stdout_sha256"],case["baseline_stderr_sha256"])
        reference_tuple=(case["exit"],case["stdout_sha256"],case["stderr_sha256"])
        need((base_tuple!=reference_tuple)==case["expected_base_difference"], "prior witness classification")
    return direct

def select_inventory(scope, evidence, folder):
    test_raw, passing_raw = read(evidence/"frozen-tests.tsv"), read(evidence/"frozen-passing.txt")
    need(sha(test_raw) == scope["inventory_sha256"] and sha(passing_raw) == scope["passing_sha256"], "canonical inventory changed")
    lines = test_raw.decode().splitlines()
    need(lines[0] == "id\toutcome" and len(lines)-1 == scope["frozen_total"], "frozen header/count")
    all_rows = index_unique([row.split("\t",1) for row in lines[1:]], lambda row:row[0])
    files = set(scope["files"])
    picked = {k:v[1] for k,v in all_rows.items() if k.partition("::")[0] in files}
    need(len(picked) == scope["total"] and {k.partition("::")[0] for k in picked} == files, "scope count/coverage")
    expected = {k:v.split(":",1)[0] for k,v in picked.items()}
    need(set(expected.values()) == {"passed"}, "non-passed reference needs separate exact policy")
    protected_rows = [ln for ln in passing_raw.decode().splitlines() if ln and not ln.startswith("#")]
    need(len(protected_rows) == len(set(protected_rows)) == scope["frozen_protected"], "frozen protected count")
    protected = set(protected_rows) & expected.keys()
    need(len(protected) == scope["protected"], "scope protected count")
    need((folder/"scope-inventory.tsv").read_text() == "id\toutcome\n" +
         "".join(k+"\t"+v+"\n" for k,v in picked.items()), "scope inventory changed")
    need((folder/"scope-protected.txt").read_text() == "".join(k+"\n" for k in protected_rows if k in protected), "scope protected changed")
    need(set(scope["required_gains"]) <= expected.keys() - protected, "required gain outside scope or already protected")
    return expected, protected

def fixture_receipt(scope, evidence):
    f=scope["fixture"]
    need(f["uid"]==f["gid"]==1000 and f["host_system"]=="Linux" and f["host_machine"]=="x86_64", "wrong fixture policy")
    actual=load(evidence/"fixture-identity.json")
    job,=load(evidence/"executor-job.json")
    driver=(evidence/"driver-revision").read_text().strip()
    need(hexid(driver,40) and job["head_sha"]==driver and job["name"]=="source-pair" and job["run_attempt"]==1
         and job["run_id"]>0 and job["id"]>0 and job["runner_id"]>0, "invalid executor identity")
    need(hexid(actual["id"],64) and actual["name"]=="/"+f["name"] and actual["image"]==f["image"]
         and actual["image_id"]==f["image"].split("@",1)[1] and actual["privileged"] is False
         and actual["security_opt"]==[] and actual["sysctls"]=={}
         and actual["label"]==str(job["run_id"])+"."+str(job["run_attempt"]), "fixture identity/confinement")
    lines=(evidence/"fixture-env").read_text().splitlines()
    need(len(lines)>=5 and lines[0]=="uid=1000(compat) gid=1000(compat) groups=1000(compat)"
         and "Seccomp:\t2" in lines and "CapEff:\t0000000000000000" in lines, "fixture is not unprivileged stock")
    host=(evidence/"host").read_text().split()
    guest=lines[1].split()
    need(host[0]==guest[0]=="Linux" and host[2]==guest[2] and "x86_64" in host and "x86_64" in guest
         and guest[1]==actual["id"][:12], "host/fixture kernel identity")
    return {"id":actual["id"],"release":guest[2],"execution":f["execution"]}

def terminal_ids(events,observer,path,scoped):
    # The runner emits one file-level rejection OR one complete unique run.
    need(bool(events), "empty raw event stream: "+path)
    if len(events)==1 and events[0].get("event")=="file_rejected":
        need(events[0].get("file")==path and events[0].get("reason")=="unsupported", "invalid raw file rejection: "+path)
        return None
    need(events[0].get("event")=="run_started" and events[-1].get("event")=="run_finished", "missing raw run terminals: "+path)
    runs={e.get("run_id") for e in events}
    pid=observer["runner_pid"]
    need(type(pid) is int and pid>0 and len(runs)==1 and
         re.fullmatch(str(pid)+r"-[0-9]+",next(iter(runs)) or ""), "raw run identity: "+path)
    need(sum(e.get("event")=="run_started" for e in events)==1 and sum(e.get("event")=="run_finished" for e in events)==1
         and not any(e.get("event")=="file_rejected" for e in events), "duplicate/conflicting run terminals: "+path)
    started=[e.get("case_id") for e in events if e.get("event")=="case_started"]
    finished=[e.get("case_id") for e in events if e.get("event")=="case_finished"]
    need(len(started)==len(set(started))==len(finished)==len(set(finished))==len(scoped)
         and set(started)==set(finished)==scoped,"duplicate/missing raw terminals: "+path)
    return next(iter(runs))

def arm_receipt(scope, evidence, arm, expected, protected, root, fixture):
    folder = evidence/arm
    rev, tree = scope[arm], scope[arm+"_tree"]
    need((folder/"source").read_text().splitlines()==[rev,tree], "source manifest: "+arm)
    n=load(folder/"native.json")
    need((folder/"native.status").read_text().strip() in ("0","1"), "native setup/execution: "+arm)
    need(n["bpoz"]=={"revision":rev,"tree":tree,"dirty":False,"changes":[]} and n["mode"]=="native"
         and n["finished"] and n["native_platform"]=="linux-x86-64-musl"
         and n["host"]["machine"]=="x86_64" and n["host"]["system"]=="Linux" and n["host"]["release"]==fixture["release"]
         and n["execution"]==fixture["execution"] and n["class"]=="qualifying", "native source/host/fixture: "+arm)
    need(n["target"]==scope["reference"]["source"] and n["case_set"]==scope["inventory_sha256"]+" restricted to "+",".join(scope["files"])
         and n["reference"]["sha256"]==scope["reference"]["verification_products_sha256"]["xsh"], "reference/scope: "+arm)
    hashes=index_unique([(ln.split("  ",1)[1],ln.split("  ",1)[0]) for ln in (folder/"products.sha256").read_text().splitlines()],lambda v:v[0])
    products={k:v[1] for k,v in hashes.items()}
    need(set(products)==PRODUCTS and all(hexid(h,64) for h in products.values()), "product manifest: "+arm)
    need(all(sha(read(folder/"products"/name))==h for name,h in products.items()), "archived product hashes: "+arm)
    need(n["candidate"]["origin"]=="build" and n["candidate"]["path"]==root+"/"+arm+"/zig-out/bin/zxsht" and n["candidate"]["sha256"]==products["zxsht"] and n["candidate"]["zxsh_sha256"]==products["zxsh"]
         and n["candidate"]["xsh_test_helper_sha256"]==products["xsh-test-helper"], "product receipt: "+arm)
    cases=index_unique(n["cases"],lambda r:r["id"])
    need(set(cases)=={"native/"+f for f in scope["files"]}, "native file cohort: "+arm)
    need(n["counts"]["tests"]==scope["total"] and n["counts"]["files"]==len(scope["files"]), "native counts: "+arm)
    need(not any(n["counts"].get(v,0) for v in BAD), "native invalid or unmeasured: "+arm)
    all_out, reasons, run_ids={},{},set()
    for label,row in cases.items():
        path=label.removeprefix("native/")
        need(not row.get("recorded_failures_in_reference_now"), "live reference changed: "+path)
        raw=folder/"capture"/path.replace("/","__")
        observer=load(raw/"observation.json")
        scoped={k for k in expected if k.partition("::")[0]==path}
        need(observer["path"]==path and set(observer["expected_ids"])==set(row["tests"])==scoped
             and len(observer["expected_ids"])==len(scoped), "raw capture IDs: "+path)
        need(not observer["problems"] and not observer["watchdog_only"], "bad raw capture: "+path)
        events=[json.loads(ln) for ln in (raw/"events.jsonl").read_text().splitlines()]
        run_id=terminal_ids(events,observer,path,scoped)
        if run_id is not None:
            need(run_id not in run_ids,"repeated raw native run identity")
            run_ids.add(run_id)
        else:
            need(set(row["tests"].values())=={"unsupported"},"raw file rejection disagrees with scorer")
        finished=[e for e in events if e.get("event")=="case_finished" and e.get("case_id")!=path]
        ids=[e["case_id"] for e in finished]
        need(len(ids)==len(set(ids)) and set(ids)<=scoped, "duplicate/unexpected raw case event: "+path)
        invokes=load(raw/"invocations.json")
        need(set(invokes)<=scoped, "unknown raw invocation case: "+path)
        for case,out in row["tests"].items():
            need(case not in all_out and out in ALLOWED, "unmeasured/duplicate outcome: "+case)
            all_out[case]=out
            if out!="passed":
                reasons[case]=legacy_reason(raw,case,path,root+"/"+arm,observer,events,invokes)
    need(set(all_out)==set(expected), "missing whole cohort: "+arm)
    for k in ALLOWED: need(n["counts"][k]==Counter(all_out.values())[k], "verdict count: "+arm+"/"+k)
    need(all(all_out.get(k)==expected[k] for k in protected), "protected loss: "+arm)
    # The unchanged native scorer exits 1 on a newly matching unprotected
    # outcome, even with zero losses. That is an observed gain, not a
    # ratchet promotion. Recalculate from the exact recorded inventory.
    new_matches = any(out=="passed" and case not in protected for case,out in all_out.items())
    ratchet = "new" if new_matches else "held"
    expected_rc = "1" if ratchet=="new" or any(out=="differ" for out in all_out.values()) else "0"
    need(n["counts"]["ratchet"]==ratchet, "native ratchet verdict inconsistent: "+arm)
    need((folder/"native.status").read_text().strip()==expected_rc, "native return code inconsistent: "+arm)
    return all_out, reasons, products, run_ids

def compare_native(maps,reasons,required):
    legacy,gains,changed={},[],[]
    for case in sorted(maps["base"]):
        before,after=maps["base"][case],maps["head"][case]
        if before==after=="passed":continue
        if after=="passed" and before in ("unsupported","differ"): gains.append(case)
        elif before==after and before in ("unsupported","differ"):
            same=reasons["base"].get(case)==reasons["head"].get(case)
            legacy[case]={"verdict":before,"reason_equal":same}
            if not same: changed.append({"id":case,"base":before,"head":after,"reason":"actual legacy evidence changed"})
        else: changed.append({"id":case,"base":before,"head":after})
    need(set(required)<=set(gains), "required original native gain absent")
    need(not changed,"new/changed disagreements: "+json.dumps(changed))
    return legacy,gains

def compare_direct(scope,evidence,root):
    results=[]
    for case in scope["direct"]:
        leaf=case["id"].replace("/","_")
        path=(root+"/head/"+case["input"]).encode()
        target=(case["exit"],case["stdout_sha256"],case["stderr_sha256"])
        outs={}; raw={}
        for arm in ("rust","base","head"):
            p=evidence/"direct"/arm/leaf
            status=int((p/"status").read_text().strip())
            need(status in (0,1,2), "timeout/setup direct: "+case["id"]+"/"+arm)
            out,err=read(p/"stdout"),read(p/"stderr")
            # Both products use precisely the same fixture path. Raw equality
            # is mandatory; only the historical local reference hash maps
            # this exact fixture pathname, never temp roots or diagnostics.
            raw[arm]=(status,out,err)
            outs[arm]=(status,sha(out),sha(err.replace(path,b"<CASE>")))
        need(outs["rust"]==target and outs["head"]==target and raw["head"]==raw["rust"], "direct mismatch: "+case["id"])
        base_target=(case["baseline_exit"],case["baseline_stdout_sha256"],case["baseline_stderr_sha256"])
        need(outs["base"]==base_target and (raw["base"]!=raw["rust"])==case["expected_base_difference"],
             "base exact witness changed: "+case["id"])
        results.append({"id":case["id"],"expected":target,"actual":outs})
    return results

def verify(evidence,scope_path,root="/srv/bpoz-q"):
    scope=load(scope_path)
    report={"schema":"bpoz.zxsh-source-evidence.v2","disposition":"source-only-hold",
            "strict_release_qualified":False,"merge_authorized":False,
            **{k:scope[k] for k in ("base","base_tree","head","head_tree")},
            "scope_sha256":sha(read(scope_path)),"failures":[]}
    try:
        need(scope["ready"] is True,"source admission draft is not activated")
        validate_scope(scope,evidence)
        expected,protected=select_inventory(scope,evidence,evidence)
        report.update(native_ids=len(expected),protected=len(protected))
        # The archived trees must be the exact permitted delta, not a subset.
        trees={a:{k:v[1] for k,v in parse_tree(evidence/a/"tree").items()} for a in ("base","head")}
        delta={p for p in trees["base"].keys()|trees["head"].keys() if trees["base"].get(p)!=trees["head"].get(p)}
        need(delta==scope["changed"].keys() and all(trees["head"][p]=="100644 blob "+v for p,v in scope["changed"].items()),"unexpected delta")
        for path,blob in scope["driver_input_blobs"].items():
            need(all(trees[a].get(path)=="100644 blob "+blob or trees[a].get(path)=="100755 blob "+blob for a in trees),"runner/input changed: "+path)
        fixture=fixture_receipt(scope,evidence)
        maps,reasons,products,run_ids={},{},{},{}
        for arm in ("base","head"):maps[arm],reasons[arm],products[arm],run_ids[arm]=arm_receipt(scope,evidence,arm,expected,protected,root,fixture)
        need(not (run_ids["base"] & run_ids["head"]), "cross-arm repeated native run identity")
        report.update(native=maps,products=products,fixture=fixture,raw_run_ids={a:sorted(r) for a,r in run_ids.items()})
        # Store raw evidence separately, record canonical comparison fingerprints
        # only for independent review. No changed reason can pass.
        report["legacy_reason_sha256"]={a:{k:sha(json.dumps(v,ensure_ascii=False,sort_keys=True).encode()) for k,v in reasons[a].items()} for a in reasons}
        legacy,gains=compare_native(maps,reasons,scope["required_gains"])
        report.update(legacy=legacy,gains=gains,unchanged_legacy=len(legacy))
        report["direct"]=compare_direct(scope,evidence,root)
        report["disposition"]="source-only-pass"
    except (ValueError,KeyError,TypeError,IndexError,OSError,UnicodeError) as exc:
        report["failures"].append(str(exc))
    (evidence/"source-verdict.json").write_text(json.dumps(report,indent=2)+"\n")
    return report

if __name__=="__main__":
    evidence,scope=map(Path,sys.argv[1:])
    result=verify(evidence,scope)
    print(json.dumps({k:v for k,v in result.items() if k not in ("native","legacy","legacy_reason_sha256","direct")},indent=2))
    raise SystemExit(result["disposition"]!="source-only-pass")
