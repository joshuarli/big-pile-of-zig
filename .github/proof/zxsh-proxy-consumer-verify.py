#!/usr/bin/env python3
"""Verify exact retained proxy consumer evidence. No rescoring or product execution."""
import hashlib
import json
from pathlib import Path
import re
import sys

evidence, scope_path = map(Path, sys.argv[1:])
e = evidence / "consumer"
scope = json.loads(scope_path.read_text())
contract = scope["buildlib"]
current = contract["current"]
failures = []
def require(ok, message):
    if not ok: failures.append(message)
def text(name): return (e / name).read_text()
def status(name): return int(text(name+".status").strip())
def sha(name): return hashlib.sha256((e/name).read_bytes()).hexdigest()

# Preserve the original canonical gate, including its exact expected stale
# difference report validation. Its exit status is authoritative.
for arm in ("base","head"):
    name = arm+"-canonical-buildlib"
    require(status(name)==0,"canonical Buildlib gate failed: "+arm)
    require(f'Buildlib {contract["canonical"]["revision"]}: 579 of 579 native test cases and 10 of 10 commands match.' in text(name+".log"),
            "canonical Buildlib summary missing: "+arm)

# Current Buildlib unmodified comparator: all exact listed exceptions remain
# legacy, the one demonstrated new failure disappears, and no other row moves.
# Its listed text reports the existing contract's reason, not a fresh stderr.
known = {f"listed: {id}: {reason}" for id,reason in current["known_differences"].items()}
# Latest Buildlib has an unlisted Crabc failure on prior ZXSH products only.
# Require actual receipts and original red comparator statuses. This first
# proof cannot turn this NEW row into a listed exception or a source pass.
crabc_contract = current["explicit_unlisted_crabc_review"]
review_required = crabc_contract["requires_independent_review"]
require(review_required is True, "unlisted Crabc review guard not enabled")
new_crabc = f'NEW: {crabc_contract["row"]}: XSH passed, ZXSH failed'
for arm, matched in (("base",current["expected_base_matched"]),("head",current["expected_head_matched"])):
    wanted_status = 1
    name = arm+"-current-buildlib"
    require(status(name)==wanted_status,"unexpected actual Buildlib comparator status: "+arm)
    rows = [row for row in text(name+".log").splitlines() if row]
    summary = f'Buildlib {current["revision"]}: {matched} of {current["tests"]} native test cases and {current["commands"]} of {current["commands"]} commands match.'
    wanted = known|{summary,new_crabc}
    if arm=="base":
        wanted |= {f'NEW: {current["expected_base_extra"]}: XSH passed, ZXSH failed'}
    require(set(rows)==wanted and len(rows)==len(wanted),"new, gone, incomplete, or unreviewed current Buildlib comparator rows: "+arm)

# Independent list-only selection was retained by the driver. Rehash it rather
# than interpreting a successful comparator's summary as proof of its universe.
ids=[]
for suite in ("src/buildlib/xsh","tests/xsh"):
    rows=json.loads(text(f"current-{suite.replace('/','-')}.ids.json"))
    require(len(rows)==len(set(rows)),"duplicate current Buildlib reference IDs")
    ids.extend(suite+"/"+id.removeprefix("./") for id in rows)
selection=("\n".join(sorted(ids))+"\n").encode()
require(len(ids)==len(set(ids))==current["tests"] and hashlib.sha256(selection).hexdigest()==current["reference_ids_sha256"],"wrong current Buildlib reference IDs")

# Complete actual six-case install ledgers, including the genuine old direct
# DNS route failure. The expected red row is not a waiver for any head failure.
install={}
for arm in ("rust","base","head"):
    label=arm+"-install"
    rows=[json.loads(line) for line in text(label+".events.jsonl").splitlines()]
    require(bool(rows) and rows[0]["event"]=="run_started" and rows[-1]["event"]=="run_finished","incomplete install ledger: "+arm)
    start,finish=rows[0],rows[-1]
    require(len(start["selected"])==len(set(start["selected"]))==6 and set(start["selected"])==set(current["install_ids"]),"wrong install selection: "+arm)
    terminal={}
    for event in rows[1:-1]:
        require(event["run_id"]==start["run_id"] and event["event"] in ("case_started","case_finished"),"mixed or invalid install event: "+arm)
        if event["event"]=="case_finished":
            require(event["case_id"] not in terminal,"duplicate install terminal: "+arm)
            terminal[event["case_id"]]=event
    require(set(terminal)==set(current["install_ids"]),"wrong install terminal IDs: "+arm)
    expected={id:"failed" if arm=="base" and id==current["install_target"] else "passed" for id in current["install_ids"]}
    require({id:event["outcome"] for id,event in terminal.items()}==expected,"unexpected install outcome: "+arm)
    wanted={"passed":5 if arm=="base" else 6,"failed":1 if arm=="base" else 0,"skipped":0,"timed_out":0,"cancelled":0,"not_executed":0}
    require(finish["run_id"]==start["run_id"] and finish["selected"]==finish["completed"]==6 and finish["counts"]==wanted,
            "incomplete install counts: "+arm)
    require(finish["status"]==status(label)==(1 if arm=="base" else 0),"wrong install exit: "+arm)
    if arm=="base":
        reason=terminal[current["install_target"]].get("reason") or {}
        detail=reason.get("detail","")
        require(reason.get("kind")=="test_failure" and
                detail.startswith('AssertionError.Failed: assertion failed: "proxy 127.0.0.1:0:" in narrow.stderr: ') and
                'https://github.com/laputa-systems/rg/releases/download/t1/rg-x86_64-unknown-linux-musl.tar.xz: failed to lookup address information:' in detail,
                "expected defect's explicit direct DNS witness not reproduced")
    install[arm] = {id:event["outcome"] for id,event in terminal.items()}

# Compare fresh, complete Crabc event streams from exact pinned Rust and each
# actual ZXSH arm. Only the known checkout path can vary between diagnostics.
crabc = {}
for arm in ("rust","base","head"):
    label = arm + "-crabc"
    rows = [json.loads(line) for line in text(label + ".events.jsonl").splitlines()]
    ids = set(crabc_contract["ids"])
    expected_bad = {} if arm == "rust" else crabc_contract["differences_sha256"]
    terminal = {}
    if not rows or rows[0]["event"] != "run_started" or rows[-1]["event"] != "run_finished":
        require(False, "incomplete Crabc ledger: " + arm)
        continue
    start, finish = rows[0], rows[-1]
    require(len(ids) == len(start["selected"]) == 14 and set(start["selected"]) == ids,
            "wrong Crabc selection: " + arm)
    started = set()
    cart = "/srv/bpoz-q/consumer-install-" + arm + "/repo/src/buildlib/xsh/crabc_cargo.xsh"
    for event in rows[1:-1]:
        op, case = event.get("event"), event.get("case_id")
        require(event.get("run_id") == start["run_id"] and case in ids and op in ("case_started","case_finished"),
                "unexpected Crabc event: " + arm)
        if op == "case_started":
            require(case not in started, "duplicate Crabc start: " + arm)
            started.add(case)
        elif op == "case_finished":
            require(case in started and case not in terminal, "duplicate or unstarted Crabc terminal: " + arm)
            terminal[case] = event
    require(started == set(terminal) == ids, "missing Crabc case: " + arm)
    for case, event in terminal.items():
        if case not in expected_bad:
            require(event["outcome"] == "passed", "unexpected Crabc failure: " + arm + ": " + case)
            continue
        reason = event.get("reason") or {}
        raw = reason.get("detail", "")
        digest = hashlib.sha256(raw.replace(cart, "<CRABC_CARGO>").encode()).hexdigest()
        require(event["outcome"] == "failed" and reason.get("kind") == "test_failure"
                and cart in raw and digest == expected_bad[case], "different Crabc diagnostic: " + arm + ": " + case)
    expected_exit = int(bool(expected_bad))
    require(finish["run_id"] == start["run_id"] and finish["selected"] == finish["completed"] == 14
            and finish["counts"] == {"passed":14-len(expected_bad),"failed":len(expected_bad),
                                     "skipped":0,"timed_out":0,"cancelled":0,"not_executed":0}
            and finish["status"] == status(label) == expected_exit, "incomplete Crabc result: " + arm)
    crabc[arm] = {case:event["outcome"] for case,event in terminal.items()}

# Actual external HTTP library's loopback TLS integration suite and the
# focused candidate selector/host-admission tests. No generic package pass
# substitutes for these exact tests; unexpected counts remain a hold.
for arm, wanted in (("base",12),("head",14)):
    name=arm+"-http-integration"
    require(status(name)==0,"HTTP integration failed: "+arm)
    require(re.search(rf"\b{wanted} passed, 0 failed, 0 skipped \(of {wanted} total\)",text(name+".log")) is not None,
            "TLS connection suite not evidenced: "+arm)
require(status("head-proxy-selector")==0,"proxy selector tests failed")
require("All 5 tests passed." in text("head-proxy-selector.log"), "five selector tests not evidenced")
require(status("head-proxy-host")==0,"proxy host admission test failed")
require(re.search(r"\b1/1 tests passed\b|\bAll 1 tests passed\b|\b1 passed, 0 failed, 0 skipped\b",text("head-proxy-host.log")) is not None,
        "single exact host admission test not evidenced")

# Exact positive applications on each approved product; private overlay,
# pooled batch and loopback redirect verified by unmodified witness script.
for arm in ("rust","head"):
    for role in ("client","server"):
        stem=f"{arm}-application-{role}"
        require(status(stem)==0,"application witness failed: "+stem)
        require(not text(stem+".err"),"unexpected application witness stderr: "+stem)
        require(sha(stem+".log")==scope["direct"][role+"_output_sha256"],"application witness output differs: "+stem)

report={"schema":"bpoz.zxsh-proxy-consumer-source-evidence.v1","disposition":"proxy-consumer-source-hold",
        "canonical_buildlib_tests":579,"current_buildlib_tests":current["tests"],"current_commands":10,
        "install":install,"crabc":crabc,"failures":failures,
        "requires_independent_review":True,"review_pending_row":crabc_contract["row"],"strict_release_qualified":False,"merge_authorized":False}
(evidence/"proxy-consumer-verdict.json").write_text(json.dumps(report,indent=2)+"\n")
print(json.dumps(report,indent=2))
raise SystemExit(2)  # New unlisted consumer outcome always requires independent review.
