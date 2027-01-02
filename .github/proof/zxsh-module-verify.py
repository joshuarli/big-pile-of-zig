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
if scope.get("ready") is not True or scope.get("candidate_commit") != head_rev or scope.get("prospective_tree") != head_tree or scope.get("base") != {"sha":base_rev,"tree":base_tree}:
    raise SystemExit("inactive or stale exact pair; source admission held")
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
    # Exact runner-observed source/staging paths only. New temp-path/detail
    # differences remain raw failures pending independent exact-pair review.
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
require(len(protected) == 17774 and len(expected) == scope["total"] == 372, "wrong frozen inventory")
protected &= expected.keys()
require(sha(evidence/"zxsh-module-native-ids.txt")==scope["frozen_manifest"]["ids_sha256"] and sha(evidence/"zxsh-module-protected-ids.txt")==scope["frozen_manifest"]["protected_sha256"],"selected manifest digests")
require(set((evidence/"zxsh-module-native-ids.txt").read_text().splitlines())==set(expected) and set((evidence/"zxsh-module-protected-ids.txt").read_text().splitlines())==protected,"exact native and protected selection")
require(len(protected) == scope["protected"] == 294, "wrong protected cohort")
maps, reasons = {}, {}
fixture = (evidence/"fixture").read_text().strip().split()
require(len(fixture)==5 and bool(re.fullmatch("[0-9a-f]{64}",fixture[0])) and
        fixture[1]==scope["fixture_image"] and bool(re.fullmatch("sha256:[0-9a-f]{64}",fixture[2])) and
        fixture[3:]==["false","[]"],"stock fixture identity/confinement")
fixture_env=(evidence/"fixture-env").read_text().splitlines()
require(any(line.startswith("uid=1000(") and "gid=1000(" in line for line in fixture_env) and
        any(re.fullmatch(r"CapEff:\s+0+",line) for line in fixture_env) and
        any(re.fullmatch(r"Seccomp:\s+2",line) for line in fixture_env),"stock fixture user/capability/seccomp")
fixture_kernel=[line.split()[2] for line in fixture_env if line.startswith("Linux ") and "x86_64" in line and
                len(fixture)==5 and line.split()[1]==fixture[0][:12]]
require(len(fixture_kernel)==1,"stock fixture host identity")
native_runs=set()
for arm, rev, tree in (("base", base_rev, base_tree), ("head", head_rev, head_tree)):
    checkout = root / arm
    folder = evidence / arm
    require(sha(checkout / inventory) == scope["inventory_sha256"], "inventory changed: "+arm)
    require(sha(checkout / passing) == scope["passing_sha256"], "ratchet changed: "+arm)
    native = load(folder / "native.json")
    require((folder / "native.status").read_text().strip() in ("0", "1"), "native setup or execution error: "+arm)
    require(native["mode"]=="native" and native["class"]=="qualifying" and bool(native["finished"]) and
            native["execution"]=="linux-x86-64-fixture:bpoz-zxsh-source","incomplete or wrong fixture receipt: "+arm)
    require(native["host"].get("system")=="Linux" and fixture_kernel==[native["host"].get("release")],"fixture kernel drift: "+arm)
    require(native["candidate"]["origin"]=="build" and native["candidate"]["path"]==str(checkout/"zig-out/bin/zxsht"),"candidate origin/path: "+arm)
    require(native["reference"]["provenance"]["revision"]==pin,"reference provenance drift: "+arm)
    require(native["bpoz"] == {"revision":rev,"tree":tree,"dirty":False,"changes":[]}, "source mismatch: "+arm)
    require(native["target"] == pin and native["case_set"] == scope["inventory_sha256"]+" restricted to "+",".join(scope["files"]), "scope mismatch: "+arm)
    require(native["native_platform"] == "linux-x86-64-musl" and native["host"]["machine"] == "x86_64", "not native AMD64")
    require(native["reference"]["sha256"] == scope["reference"]["verification_products_sha256"]["xsh"], "reference mismatch: "+arm)
    hashes = dict(line.split("  ", 1)[::-1] for line in (folder/"products.sha256").read_text().splitlines())
    require(set(hashes) == {"zxsh","zxsht","xsh-test-helper"}, "triplet missing: "+arm)
    require(all(sha(checkout/"zig-out/bin"/name)==sha(folder/"products"/name)==digest for name,digest in hashes.items()),"product changed: "+arm)
    require(native["candidate"]["sha256"] == hashes["zxsht"] and native["candidate"]["zxsh_sha256"] == hashes["zxsh"] and native["candidate"]["xsh_test_helper_sha256"] == hashes["xsh-test-helper"], "native product identity: "+arm)
    require(native["counts"]["tests"] == 372, "wrong native count: "+arm)
    require(set(row["id"] for row in native["cases"]) == {"native/"+p for p in scope["files"]} and len(native["cases"]) == 20, "wrong file cohort: "+arm)
    outcomes, evidence_reasons = {}, {}
    for row in native["cases"]:
        path = row["id"].removeprefix("native/")
        raw = folder / "capture" / path.replace("/", "__")
        observer = load(raw / "observation.json")
        require(set(observer["expected_ids"]) == {case for case in expected if case.partition("::")[0] == path}, "capture scope mismatch: "+path)
        require(not observer["problems"] and not observer["watchdog_only"] and observer["path"]==path,"bad raw capture: "+path)
        require(not row.get("recorded_failures_in_reference_now") and not row.get("nested_diagnostic_replays") and not row.get("needs_environment"),
                "live reference reclassification/replay/unmeasured: "+path)
        stage=observer["base"]
        require(bool(re.fullmatch(re.escape(str(checkout))+r"/\.work/[a-z0-9_]{8}/"+re.escape(path.replace("/","__")),stage)),
                "unbound observed staging root: "+path)
        events=[json.loads(line) for line in (raw/"events.jsonl").read_text().splitlines()]
        finished=[e["case_id"] for e in events if e.get("event")=="case_finished"]
        started=[e["case_id"] for e in events if e.get("event")=="case_started"]
        rejects=[e for e in events if e.get("event")=="file_rejected"]
        run_ids={e.get("run_id") for e in events}
        runner=observer.get("runner_pid")
        require(type(runner) is int and runner>0,"unbound raw runner PID: "+path)
        expected_file={case for case in expected if case.partition("::")[0]==path}
        require(len(finished)==len(set(finished)) and set(finished)<=expected_file,"raw duplicate or extra native event: "+path)
        if rejects:
            # Stock scorer's pre-execution unsupported event has no run_id.
            # Its actual observed runner PID and captured source path remain
            # bound; mixed partial execution or another rejection still holds.
            require(len(events)==len(rejects)==1 and run_ids=={None} and not finished and not started
                    and rejects[0].get("file")==path and rejects[0].get("reason")=="unsupported"
                    and observer["termination"]=="exit 2" and set(row["tests"].values())=={"unsupported"},
                    "unsupported file rejection identity: "+path)
        else:
            require(len(run_ids)==1 and all(isinstance(r,str) and re.fullmatch(f"{runner}-[0-9]+",r) for r in run_ids)
                    and not (run_ids&native_runs),"unbound/repeated raw run: "+path)
            native_runs.update(run_ids)
            starts=[e for e in events if e.get("event")=="run_started"]
            ends=[e for e in events if e.get("event")=="run_finished"]
            require(set(finished)==expected_file and len(started)==len(expected_file) and set(started)==expected_file
                    and len(starts)==len(ends)==1 and set(starts[0].get("selected",[]))==expected_file,
                    "incomplete native raw file: "+path)
        for case, outcome in row["tests"].items():
            require(case in expected and case not in outcomes, "unexpected or duplicate case: "+case)
            require(outcome in ("passed", "skipped", "unsupported", "differ"), "unmeasured/invalid native outcome: "+case+" "+outcome)
            if outcome == "skipped":
                require(expected.get(case) == "skipped" and case == "tests/xsh/tooling-trace.xsh::test_trace_rejects_syscalls_outside_linux", "unexpected native skip: "+case)
                rows = [e for e in map(json.loads,(raw/"events.jsonl").read_text().splitlines()) if e.get("event")=="case_finished" and e.get("case_id")==case]
                require(len(rows)==1 and rows[0].get("outcome")=="skipped" and "syscall tracing is supported on Linux" in json.dumps(rows[0]), "recorded skip witness: "+case)
            elif outcome != "passed":
                evidence_reasons[case] = reason(raw, case, str(checkout))
            outcomes[case] = outcome
    require(set(outcomes) == set(expected), "native ID coverage: "+arm)
    require(all(outcomes.get(case) == expected[case] for case in protected), "protected loss: "+arm)
    counts={k:list(outcomes.values()).count(k) for k in ("passed","skipped","unsupported","differ","rejected","missing","extra","spurious",
            "needs_environment","upstream_race","not_ratcheted")}
    require(all(native["counts"].get(k)==v for k,v in counts.items()),"inconsistent scorer counts: "+arm)
    matching={case for case,outcome in outcomes.items() if outcome in ("passed","skipped")}
    measured_new=matching-protected
    require(native["counts"].get("ratchet")==("new" if measured_new else "held"),"inconsistent scoped ratchet: "+arm)
    require((folder/"native.status").read_text().strip()==("1" if measured_new or counts["differ"] else "0"),
            "inconsistent native scorer exit: "+arm)
    maps[arm], reasons[arm] = outcomes, evidence_reasons

legacy, gains, new = {}, [], []
for case in sorted(expected):
    before, after = maps["base"].get(case), maps["head"].get(case)
    if before == after == "passed" or (before == after == "skipped" and expected[case]=="skipped"):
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
        if "exact_stderr_location" in case:
            suffix=("/"+case["exact_stderr_location"]).encode()
            marker=str(root/"head").encode()+suffix
            require(stderr.count(marker)==1,"unexpected direct source-locus bytes: "+case["id"]+" "+arm)
            stderr=stderr.replace(marker,b"<checkout>"+suffix,1)
        outs[arm] = (int((d/"status").read_text()), hashlib.sha256(stdout).hexdigest(), hashlib.sha256(stderr).hexdigest())
    target = (case["exit"], case["stdout_sha256"], case["stderr_sha256"])
    require(outs["rust"] == target and outs["head"] == target, "direct mismatch: "+case["id"])
    require((outs["base"] != target) == case["expected_base_difference"], "base witness mismatch: "+case["id"])
    direct.append({"id":case["id"],"expected":target,"actual":outs})

# The non-verification product and all current Buildlib data are separately
# bound. The comparator itself is unchanged; raw event fds retained after its
# cleanup prevent a summarized matched count from hiding missing/extra IDs.
m=evidence/"module"
def digest_bytes(data):
    return hashlib.sha256(data).hexdigest()
def observation(name):
    return (int((m/f"{name}.status").read_text()),(m/f"{name}.stdout").read_bytes(),(m/f"{name}.stderr").read_bytes())
def finished(path, expected_ids, label, allow_failed=False):
    events=[json.loads(s) for s in path.read_text().splitlines()]
    rows=[x for x in events if x.get("event")=="case_finished"]
    require(not any(x.get("event")=="file_rejected" for x in events),"raw file rejection: "+label)
    ids=[x.get("case_id") for x in rows]
    require(len(ids)==len(set(ids)) and set(ids)==set(expected_ids),"raw exact ID coverage: "+label)
    allowed={"passed","skipped","failed"} if allow_failed else {"passed","skipped"}
    require(all(x.get("outcome") in allowed for x in rows),"raw unmeasured outcome: "+label)
    return {x["case_id"]:x for x in rows}
def rows_as_outcomes(rows):
    return {k:v["outcome"] for k,v in rows.items()}
def check_graph_pair(graph):
    observations={}
    for arm,revision in (("rust",scope["buildlib"]["runtime"]),("head",head_rev)):
        status,stdout,stderr=observation(f"{arm}-{graph}")
        require(status==0 and not stderr,"consumer graph failed: "+arm+" "+graph)
        row=json.loads(stdout)
        require(row.get("schema_version")==1 and row.get("runtime_revision")==revision,"consumer graph identity: "+arm+" "+graph)
        require(isinstance(row.get("entries"),list) and isinstance(row.get("modules"),list),"consumer graph schema: "+arm+" "+graph)
        observations[arm]={k:v for k,v in row.items() if k!="runtime_revision"}
    require(observations["rust"]==observations["head"],"consumer graph differed: "+graph)
def require_cycle_graph(arm,where):
    status,out,err=observation(f"{arm}-cycle-graph")
    chain=f"`{where}/cycle/a.xsh` imports `{where}/cycle/b.xsh` imports `{where}/cycle/a.xsh`".encode()
    require(status==2 and out==b"" and b"[parse.module-cycle]" in err and f"{where}/cycle/b.xsh:2:1".encode() in err and chain in err,"graph cycle chain: "+arm)
def require_root_rejection(arm,kind,where):
    status,out,err=observation(f"{arm}-{kind}-graph")
    require(status==2 and out==b"" and b"module is outside the module root" in err and f"{where}/outer/outside/tool".encode() in err and b"beside.xsh" not in err,"root rejection witness: "+arm+" "+kind)
require((m/"head.source").read_text().splitlines()==[head_rev,head_tree],"consumer source pair")
bl=scope["buildlib"]
require((m/"buildlib.source").read_text().splitlines()==[bl["source"],bl["tree"]],"consumer Buildlib identity")
def blob(path):
    data=path.read_bytes()
    return hashlib.sha1(b"blob "+str(len(data)).encode()+b"\0"+data).hexdigest()
require(blob(m/"buildlib-differences.txt")==bl["difference_list"],"consumer difference list blob")
require(blob(m/"old-donor.xsh")==scope["donor"]["original_blob"],"frozen old donor fixture blob")
for name in ("unit-zxsh","unit-rootfs"):
    rc,out,err=observation(name)
    require(rc==0 and (out or err),"ordinary unit test witness: "+name)
consumer_hashes=dict(line.split("  ",1)[::-1] for line in (m/"products.sha256").read_text().splitlines())
require(set(consumer_hashes)=={"zxsh","zxsht","xsh-test-helper"} and all(sha(m/"products"/k)==v for k,v in consumer_hashes.items()),"consumer product triplet")
for name in consumer_hashes:
    require("Advanced Micro Devices X86-64" in (m/f"{name}.elf-header").read_text() and "INTERP" not in (m/f"{name}.elf-segments").read_text() and "NEEDED" not in (m/f"{name}.elf-dynamic").read_text(),"consumer product ABI: "+name)
expected_all=(evidence/"zxsh-module-buildlib-all-ids.txt").read_text().splitlines()
expected_module=(evidence/"zxsh-module-buildlib-ids.txt").read_text().splitlines()
require(sha(evidence/"zxsh-module-buildlib-all-ids.txt")==bl["reference_ids_sha256"] and len(expected_all)==len(set(expected_all))==bl["reference_ids"]==658,"consumer complete manifest")
require(load(m/"f95.json")==bl["f95"],"f95 locked product provenance")
require(sha(evidence/"zxsh-module-buildlib-ids.txt")==bl["module_ids_sha256"] and len(expected_module)==len(set(expected_module))==12,"consumer focused manifest")
require(set("tests/xsh/"+x.removeprefix("./") for x in expected_module)<=set(expected_all),"module IDs outside consumer scope")
listed_ids=[]
for suite in ("src/buildlib/xsh","tests/xsh"):
    rows=load(m/f"list-{suite.replace('/','-')}.json")
    require(len(rows)==len(set(rows)),"duplicate consumer list IDs")
    listed_ids.extend(suite+"/"+r.removeprefix("./") for r in rows)
require(sorted(listed_ids)==expected_all,"current Rust discovery drift")
for graph in ("tool","package"):
    check_graph_pair(graph)
for arm in ("rust","head"):
    rc,out,err=observation(f"{arm}-nested")
    exact=finished(m/f"{arm}-nested.events.jsonl",expected_module,f"{arm} focused")
    require(rc==0 and all(r["outcome"]=="passed" for r in exact.values()),"consumer focused twelve failed: "+arm)
def read_comparator(which):
    compare=m/f"compare-{which}"
    require((m/f"compare-{which}.capture-exit").read_text().strip()=="0"
            and (compare/"capture.status").read_text().strip()=="0","comparator raw capture incomplete: "+which)
    require((compare/"comparator.status").read_text().strip()==("1" if which=="head" else "0"),"comparator expected exit: "+which)
    require((compare/"comparator.stderr").read_bytes()==b"","comparator stderr: "+which)
    actual={}
    for arm in ("xsh","zxsh"):
        raw={}
        for suite in ("src/buildlib/xsh","tests/xsh"):
            ex=[x.removeprefix(suite+"/") for x in expected_all if x.startswith(suite+"/")]
            events=[json.loads(s) for s in (compare/f"{arm}-{suite.replace('/','-')}.events.jsonl").read_text().splitlines()]
            require(not any(r.get("event")=="file_rejected" for r in events),"whole consumer file rejection: "+which+" "+arm)
            done=[r for r in events if r.get("event")=="case_finished"]
            ids=[r.get("case_id","").removeprefix("./") for r in done]
            require(len(ids)==len(set(ids)) and set(ids)==set(ex),"whole consumer IDs: "+which+" "+arm+" "+suite)
            for id,row in zip(ids,done):
                require(row.get("outcome") in ("passed","skipped","failed"),"whole consumer unmeasured: "+which+" "+id)
                raw[suite+"/"+id]=row
        require(set(raw)==set(expected_all),"whole consumer union: "+which+" "+arm)
        actual[arm]=raw
    return actual,(compare/"comparator.stdout").read_text().splitlines()
known={}
for line in (m/"buildlib-differences.txt").read_text().splitlines():
    if line and not line.startswith("#"):
        id,why=line.split("\t",1)
        require(id not in known,"duplicate known difference")
        known[id]=why
module_diff={"test tests/xsh/"+x.removeprefix("./") for x in expected_module}
remaining=set(known)-module_diff
require(len(known)==14 and len(remaining)==2,"whole consumer baseline scope")
compared={}
for which,expected_diff,expected_gone,expected_match in (
    ("f95",set(known),set(),bl["f95_comparator_matches_expected"]),
    ("head",remaining,module_diff,bl["comparator_matches_expected"]),
):
    actual,text=read_comparator(which)
    raw_diff={"test "+id for id in expected_all if actual["xsh"].get(id,{}).get("outcome")!=actual["zxsh"].get(id,{}).get("outcome")}
    require(raw_diff==expected_diff,"whole consumer raw differences: "+which)
    for id in expected_all:
        rust=actual["xsh"].get(id,{})
        zig=actual["zxsh"].get(id,{})
        require(rust.get("outcome") in ("passed","skipped"),"Rust comparator failed: "+which+" "+id)
        if rust.get("outcome")==zig.get("outcome")=="skipped":
            require((rust.get("reason"),rust.get("detail"))==(zig.get("reason"),zig.get("detail")),"consumer skipped reason differs: "+which+" "+id)
        if id in bl["new_crabc_ids"]:
            require(rust.get("outcome")==zig.get("outcome")=="passed","new Crabc witness not actually passed: "+which+" "+id)
    require(f"Buildlib {bl['source']}: {expected_match} of {bl['reference_ids']} native test cases and 10 of 10 commands match." in text,
            "comparator summary mismatch: "+which)
    require(not any(line.startswith("NEW: ") for line in text),"comparator NEW difference: "+which)
    gone={line.removeprefix("GONE: ").split(" now matches;",1)[0] for line in text if line.startswith("GONE: ")}
    listed={line.removeprefix("listed: ").split(": ",1)[0] for line in text if line.startswith("listed: ")}
    require(gone==expected_gone and listed==expected_diff,"comparator listed/GONE mismatch: "+which)
    compared[which]={"raw_differences":sorted(raw_diff),"gone":sorted(gone),"observed":actual}
require(set(bl["new_crabc_ids"])<=set(expected_all) and len(set(bl["new_crabc_ids"]))==3,"new Crabc scope")
for id in expected_all:
    a=compared["f95"]["observed"]["xsh"].get(id,{})
    b=compared["head"]["observed"]["xsh"].get(id,{})
    require(tuple(a.get(k) for k in ("outcome","reason","detail"))==tuple(b.get(k) for k in ("outcome","reason","detail")),
            "same locked Rust comparator changed: "+id)
for entry in compared.values():
    del entry["observed"]

# Old post-pin donor and actual split witnesses. Do not convert a known raw
# difference to a pass, even with good direct causal evidence. A separate
# exact-pair independent review and approval is required for source-only admission.
expected_donor={"./module-graph.xsh::"+name for name in scope["donor"]["original_ids"]}
old={}
for arm in ("rust","head"):
    rc,_,_=observation(f"{arm}-old-donor")
    rows=finished(m/f"{arm}-old-donor.events.jsonl",expected_donor,arm+" old donor",allow_failed=True)
    old[arm]=rows_as_outcomes(rows)
    require(rc==(0 if all(v=="passed" for v in old[arm].values()) else 1),"old donor exit identity: "+arm)
require(len(expected_donor)==9 and set(old["rust"].values())=={"passed"},"old donor Rust control")
old_fail={k for k,v in old["head"].items() if v!="passed"}
expected_old_fail={"./module-graph.xsh::a_link_out_of_the_root_is_refused","./module-graph.xsh::an_import_cycle_is_refused_with_its_members"}
require(not (old_fail-expected_old_fail),"additional old donor mismatch")
where=(m/"direct-root").read_text().strip()
direct_seen=set()
for line in (m/"direct-inputs.sha256").read_text().splitlines():
    digest, name=line.split("  ",1)
    relative=Path(name).relative_to(where)
    require(str(relative) not in direct_seen,"duplicate direct synthetic input")
    direct_seen.add(str(relative))
    require(sha(m/"direct-inputs"/relative)==digest,"direct synthetic input changed: "+str(relative))
require(direct_seen=={"cycle/main.xsh","cycle/a.xsh","cycle/b.xsh","outer/outside/tool","outer/outside/beside.xsh","outer/root/plain.xsh","outer/root/transitive.xsh"},"direct synthetic fixture set")
require((m/"direct-inputs/outer/root/alias.xsh").is_symlink() and (m/"direct-inputs/outer/root/alias.xsh").readlink()==Path("plain.xsh"),"contained alias source identity")
require((m/"direct-inputs/outer/root/tool.xsh").is_symlink() and (m/"direct-inputs/outer/root/tool.xsh").readlink()==Path("../outside/tool"),"outside alias source identity")
for arm in ("rust","head"):
    require_cycle_graph(arm,where)
for kind in ("external","transitive"):
    require_root_rejection("head",kind,where)
status,out,err=observation("head-contained-graph")
row=json.loads(out)
require(status==0 and not err and row.get("schema_version")==1 and row.get("runtime_revision")==head_rev and row.get("entries")==["alias.xsh"] and [v.get("path") for v in row.get("modules",[])]==["plain.xsh"],"contained alias acquisition")
require(observation("head-cycle-run")==observation("b293-cycle-run"),"ordinary cycle differs from canonical b293")
require(observation("head-cycle-run")[0] not in (0,124) and b"[parse.module-cycle]" in observation("head-cycle-run")[2],"ordinary cycle refusal")
revised=load(m/"revised-donor-status.json")
require(revised=={"disposition":"not-admitted-unexecuted","candidate":scope["donor"]["new_candidate"],"fixture":scope["donor"]["proposed_fixture"],"selected":11,"executed":0,"strict_release_qualified":False,"merge_authorized":False} and scope.get("donor",{}).get("revised_admitted") is False,"unqualified revised donor used")
if old_fail:
    require(old_fail==expected_old_fail,"unexpected changed original donor behavior")
    failures.append("raw old donor disagreement; separate exact source-boundary/cycle witness review required")
else:
    failures.append("unexpected old donor full parity; independent source-boundary witness review required")
# This draft measures witnesses but is not the separate authorization for
# source-only acceptance of divergences; never issue a release or merge grant.
report={"schema":"bpoz.zxsh-module-source-evidence.v1","disposition":"source-only-pass" if not failures else "source-only-hold",
        "base":base_rev,"base_tree":base_tree,"head":head_rev,"head_tree":head_tree,
        "scope_sha256":sha(scope_path),"protected":len(protected),"native":maps,"legacy":legacy,
        "gains":gains,"changed":new,"direct":direct,
        "consumer":{"ids":len(expected_all),"module_ids":len(expected_module),"compared":compared,"old_donor":old,"old_donor_disagreements":sorted(old_fail),"revised_donor":revised},
        "failures":failures,"strict_release_qualified":False,"merge_authorized":False}
(evidence/"source-verdict.json").write_text(json.dumps(report,indent=2)+"\n")
print(json.dumps({k:v for k,v in report.items() if k not in ("native","legacy","direct")},indent=2))
raise SystemExit(bool(failures))
