#!/usr/bin/env python3
"""Replay the narrow, previously reviewed verifier corrections only.

Works directly on the hosted evidence directory or the authenticated inner
tar for independent offline verification. The original scorer and its raw
red receipt remain unchanged. A pass is never authorization to merge or
release.
"""
import base64
import copy
import hashlib
import json
from pathlib import Path
import re
import sys
import tarfile

SIGNAL = "tests/xsh/signal-hook-pipelines.xsh::test_self_send_checkpoint_preserves_effect_trace"
PARSER_DIAG = "tests/xsh/parser-diagnostics.xsh::test_stream_stage_flag_migration_offers_no_fix_when_ambiguous"
PARSER_FORM = "tests/xsh/parser-forms.xsh::test_a_computed_key_without_brackets_is_named"
OTHER = {
    "tests/xsh/par-map-thread-limit.xsh::test_a_stage_goes_on_with_the_workers_it_has",
    "tests/xsh/par-map-thread-limit.xsh::test_a_stage_without_workers_fails_after_cleanup",
    "tests/xsh/statement-propagation.xsh::test_statement_propagation_matches_in_stream_callbacks",
}
AFFECTED = OTHER | {SIGNAL, PARSER_DIAG, PARSER_FORM}
RC2 = "proof-pipeline-proc-statement"

def digest(b):
    return hashlib.sha256(b).hexdigest()

def stable_path_normalizer(arm, case, observation, raw):
    checkout = f"/srv/bpoz-q/{arm}"
    file, name = case.split("::")
    expected_file = file.replace("/", "__")
    stage = observation["base"]
    assert observation["path"] == file
    match = re.fullmatch(re.escape(checkout)+r"/\.work/([a-z0-9_]{8})/"+re.escape(expected_file), stage)
    assert match, stage
    runroot = stage.rsplit("/", 1)[0]
    pid = observation["runner_pid"]
    assert isinstance(pid,int) and pid > 0
    roots = set(re.findall(re.escape(stage)+r"/work/tmp/xsh-test-"+str(pid)+r"-[0-9]+-[0-9]+-"+re.escape(name)+r"(?=/|\s|$)", raw))
    assert len(roots) == 1, (case, arm, roots)
    testroot = roots.pop()
    def normalize(text):
        # Only known complete root prefixes. Filenames, spans and messages survive.
        text = text.replace(testroot+"/", "<test>/")
        for tool in ("zxsh","zxsht"):
            text = re.sub(re.escape(runroot+"/tools/"+tool)+r"(?=$|[\s\"'])", "<tools>/"+tool, text)
        assert checkout+"/.work/" not in text, ("unexpected generated path", text)
        assert "/srv/bpoz-q/" not in text, ("unexpected checkout path", text)
        return text
    return normalize, testroot

def trace(text):
    lines = text.splitlines(keepends=True)
    assert len(lines) == 8 and all(line.endswith("\n") for line in lines)
    norm, times = [], []
    for i,line in enumerate(lines, 1):
        m = re.fullmatch(r'(id=(\d+) parent=(?:-|\d+) depth=\d+ kind=[a-z.]+ name="[^"]+"(?: api_id="[^"]+")? span=<test>/[^:\s]+:\d+:\d+-\d+:\d+ start_us=)(\d+)( duration_us=(\d+))?(.*)\n', line)
        assert m and int(m[2]) == i, ("invalid trace field or event order",line)
        start = int(m[3]); duration = int(m[5]) if m[5] is not None else None
        assert start > 0 and (duration is None or duration >= 0)
        assert "start_us=" not in m[6] and "duration_us=" not in m[6]
        norm.append(m[1]+"<observed>"+(" duration_us=<observed>" if duration is not None else "")+m[6]+"\n")
        times.append((i,start,duration))
    assert all(a[1] <= b[1] for a,b in zip(times[:6],times[1:7]))
    assert times[7][1] == times[0][1] and times[7][2] is not None
    assert times[7][1]+times[7][2] >= times[6][1]
    assert times[4][1] == times[3][1] and times[4][2] is not None
    assert times[4][1]+times[4][2] <= times[5][1]
    return "".join(norm),times

def assertion_detail(case, detail, nested, norm):
    if case not in {PARSER_DIAG,PARSER_FORM,SIGNAL}:
        return norm(detail),None
    expect, expr = {
        PARSER_DIAG: ("err[parse.stream-option-migration]", " in stderr"),
        PARSER_FORM: ("a computed map key needs brackets", " in rejected.stderr"),
        SIGNAL: ('kind=module.result name="process.kill"', " in signal[0]"),
    }[case]
    body, rest = detail.split("\nleft: ",1)
    left, rest = rest.split("\nright: ",1)
    right, unified = rest.split("\ndiff:\n",1)
    assert json.loads(left) == expect and right.endswith("…")
    preview = json.loads(right[:-1])
    lines = unified.splitlines()
    assert lines[:2] == ["--- original","+++ modified"]
    assert lines[3:5] == ["-"+expect, r"\ No newline at end of file"]
    prefix = "AssertionError.Failed: assertion failed: "+json.dumps(expect,ensure_ascii=False)+expr+": "
    # The published assertion formatter has redundant previews; independently
    # reconstruct and verify them before comparing the full observation.
    assert body.startswith(prefix), body
    plus = lines[5:]
    if case == SIGNAL:
        assert len(nested) == 1 and nested[0]["termination"] == "exit" and nested[0]["status"] == 7
        full = bytes.fromhex(nested[0]["stderr_hex"]).decode("utf-8")
        assert body.endswith("…") and full.startswith(body[len(prefix):-1])
        assert lines[2] == "@@ -1 +1,2 @@" and plus[-1] == r"\ No newline at end of file"
        added = plus[:-1]
        assert len(added) == 2 and all(l.startswith("+") for l in added)
        assert full.startswith("\n".join(l[1:] for l in added))
        assert full.startswith(preview)
        result,times = trace(norm(full))
        return [prefix,expect,result],times
    assert all(l.startswith("+") for l in plus)
    assert lines[2] == f"@@ -1 +1,{len(plus)} @@"
    full = "\n".join(l[1:] for l in plus)+"\n"
    assert body == prefix+full
    assert full.startswith(preview)
    if case == PARSER_FORM:
        assert len(nested) == 1
        assert full == bytes.fromhex(nested[0]["stderr_hex"]).decode("utf-8")
    else:
        assert not nested  # exact recorded xsht check diagnostics retained in full by assertion
    return [prefix,expect,norm(full)],None

def fingerprint(arm,case,event,observation,nested):
    assert event["event"] == "case_finished" and event["case_id"] == case and event["outcome"] == "failed"
    assert not observation["problems"] and not observation["watchdog_only"]
    assert event["reason"]["kind"] == "test_failure" and event.get("detail") is None
    raw = event["reason"]["detail"]+"\n"+"\n".join(bytes.fromhex(x["stderr_hex"]).decode("utf-8") for x in nested)
    norm,testroot = stable_path_normalizer(arm,case,observation,raw)
    detail,times = assertion_detail(case,event["reason"]["detail"],nested,norm)
    invs=[]
    for rec in nested:
        source = rec["source"]
        assert source.startswith(testroot+"/")
        stderr = norm(bytes.fromhex(rec["stderr_hex"]).decode("utf-8"))
        if case == SIGNAL:
            stderr,again=trace(stderr)
            assert again == times
        # Preserve all actual captured status and preparation metadata.
        invs.append([source.removeprefix(testroot+"/"), rec.get("preparation_refused"), rec["termination"],
                     rec["status"], rec["expected_status"], rec["argv"], rec["expected_stderr"],
                     rec["environment"], rec["inherited_environment_changed"], stderr])
    return [event["outcome"],event["reason"]["kind"],detail,invs],times

class Evidence:
    def __init__(self, path):
        self.path = Path(path)
        self.tar = None if self.path.is_dir() else tarfile.open(self.path, "r")
    def open(self, name):
        if self.tar is not None:
            member = self.tar.getmember("evidence/" + name)
            assert member.isfile()
            return self.tar.extractfile(member)
        return (self.path / name).open("rb")
    def read(self, name):
        with self.open(name) as f:
            return f.read()
    def load(self, name):
        return json.loads(self.read(name))
    def sha(self, name):
        with self.open(name) as f:
            return hashlib.file_digest(f, "sha256").hexdigest()

def current_review(path, scope_path, tests_path, passing_path, focused_path,
                   base, base_tree, head, head_tree):
    evidence = Evidence(path)
    read, load = evidence.read, evidence.load
    scope_raw = Path(scope_path).read_bytes()
    assert digest(scope_raw) == "ced286e943b28bff2d8de1f38aa0712be7ae2bcf20094a99b32873b3b621568b"
    scope = json.loads(scope_raw)
    old = load("source-verdict.json")
    assert old["schema"] == "bpoz.zxsh-source-evidence.v1"
    assert old["disposition"] == "source-only-hold" and old["strict_release_qualified"] is False
    assert (old["base"], old["base_tree"], old["head"], old["head_tree"]) == (base,base_tree,head,head_tree)
    assert old["scope_sha256"] == digest(scope_raw)
    tests_raw, passing_raw = Path(tests_path).read_bytes(), Path(passing_path).read_bytes()
    assert digest(tests_raw) == scope["inventory_sha256"] and digest(passing_raw) == scope["passing_sha256"]
    expected = {}
    for row in tests_raw.decode().splitlines()[1:]:
        case, outcome = row.split("\t",1)
        if case.partition("::")[0] in scope["files"]:
            assert case not in expected
            expected[case] = outcome.split(":",1)[0]
    protected = {line for line in passing_raw.decode().splitlines() if line and not line.startswith("#")}
    assert len(protected) == 17774 and len(expected) == scope["total"] == 276
    protected &= expected.keys()
    assert len(protected) == scope["protected"] == old["protected"] == 231
    native_maps = {}
    trees = {}
    products = {}
    for arm,rev,tree in (("base",base,base_tree),("head",head,head_tree)):
        assert read(arm+"/source").decode().splitlines() == [rev,tree]
        trees[arm] = dict(line.split("\t",1)[::-1] for line in read(arm+"/tree").decode().splitlines())
        n = load(arm+"/native.json")
        assert n["bpoz"] == {"revision":rev,"tree":tree,"dirty":False,"changes":[]}
        assert n["mode"] == "native" and n["finished"] and n["native_platform"] == "linux-x86-64-musl" and n["host"]["machine"] == "x86_64"
        assert n["target"] == scope["reference"]["source"]
        assert n["case_set"] == scope["inventory_sha256"]+" restricted to "+",".join(scope["files"])
        assert n["reference"]["sha256"] == scope["reference"]["verification_products_sha256"]["xsh"]
        assert n["counts"]["tests"] == 276
        hashes = dict(line.split("  ",1)[::-1] for line in read(arm+"/products.sha256").decode().splitlines())
        assert set(hashes) == {"zxsh","zxsht","xsh-test-helper"}
        assert all(evidence.sha(arm+"/products/"+name) == hash_ for name,hash_ in hashes.items())
        assert n["candidate"]["sha256"] == hashes["zxsht"] and n["candidate"]["zxsh_sha256"] == hashes["zxsh"] and n["candidate"]["xsh_test_helper_sha256"] == hashes["xsh-test-helper"]
        products[arm] = hashes
        assert len(n["cases"]) == 13 and {row["id"] for row in n["cases"]} == {"native/"+file for file in scope["files"]}
        native = {}
        for row in n["cases"]:
            for case,result in row["tests"].items():
                assert case not in native and case in expected and result in ("passed","unsupported","differ")
                native[case] = result
        assert set(native) == set(expected)
        assert all(native[case] == expected[case] for case in protected)
        assert old["native"][arm] == native
        native_maps[arm] = native
    changed = {p for p in trees["base"].keys()|trees["head"].keys() if trees["base"].get(p)!=trees["head"].get(p)}
    assert changed == scope["changed"].keys()
    assert all(trees["head"][p] == "100644 blob "+blob for p,blob in scope["changed"].items())
    # A successor pilot may not silently turn a genuine new disagreement or
    # an unexpected gain into a verifier correction. Preserve all old evidence.
    assert native_maps["base"] == native_maps["head"] and not old["changed"] and not old["gains"]
    legacy = {case for case,result in native_maps["base"].items() if result != "passed"}
    assert set(old["legacy"]) == legacy and AFFECTED <= legacy
    assert all(old["legacy"][case]["verdict"] == native_maps["base"][case] for case in legacy)
    assert all(old["legacy"][case]["verdict"] == ("unsupported" if case.startswith("tests/xsh/statement-propagation.xsh::") else "differ") for case in AFFECTED)
    mismatched = {case for case,item in old["legacy"].items() if not item["reason_equal"]}
    assert mismatched <= AFFECTED
    assert set(old["failures"]) == {"changed legacy reason: "+case for case in mismatched}|{"direct mismatch: "+RC2,"base witness mismatch: "+RC2}
    assert len(old["failures"]) == len(set(old["failures"]))
    assert len(old["direct"]) == 11 and {r["id"] for r in old["direct"]} == {r["id"] for r in scope["direct"]}
    for control in old["direct"]:
        if control["id"] == RC2: continue
        assert control["actual"]["rust"] == control["actual"]["head"] == control["expected"]
        assert (control["actual"]["base"] != control["expected"]) == (control["id"] in ("command-question-words","status-equality"))
        for arm in ("rust","base","head"):
            leaf = f"direct/{arm}/{control['id'].replace('/','_')}/"
            actual = [int(read(leaf+"status")),digest(read(leaf+"stdout")),digest(read(leaf+"stderr").replace(b"/srv/bpoz-q/head",b"<checkout>"))]
            assert actual == control["actual"][arm]
    proof={}
    negatives=0
    for case in sorted(AFFECTED):
        arms={}
        for arm in ("base","head"):
            p=f"{arm}/capture/{case.partition('::')[0].replace('/','__')}/"
            rows=[json.loads(x) for x in read(p+"events.jsonl").splitlines()]
            event,=[x for x in rows if x.get("event")=="case_finished" and x.get("case_id")==case]
            observation=load(p+"observation.json")
            nested=load(p+"invocations.json").get(case,[])
            arms[arm]=fingerprint(arm,case,event,observation,nested)
            if nested:
                bad=copy.deepcopy(nested);bad[0]["status"]+=1
                try: altered=fingerprint(arm,case,event,observation,bad)[0]
                except (AssertionError,ValueError): negatives+=1
                else: assert altered != arms[arm][0]; negatives+=1
            bad=copy.deepcopy(event);bad["reason"]["detail"]=bad["reason"]["detail"].replace("AssertionError.Failed","UnexpectedFailure",1)
            if bad != event:
                try: altered=fingerprint(arm,case,bad,observation,nested)[0]
                except (AssertionError,ValueError): negatives+=1
                else: assert altered != arms[arm][0]; negatives+=1
        assert arms["base"][0]==arms["head"][0], ("actual diagnostic divergence",case,arms)
        proof[case]={"normalized_sha256":digest(json.dumps(arms["base"][0],ensure_ascii=False,sort_keys=True).encode()),"observed_times":{a:arms[a][1] for a in arms}}
    local_raw = Path(focused_path).read_bytes()
    assert digest(local_raw) == "5b66ba85d16229ae2b119753613ca0a8a9f06b92bfd8a2ab685e46e4111857ae"
    local = json.loads(local_raw)
    target, = [c for c in local["cases"] if c["id"]==RC2]
    rust,zig = target["outcomes"]["rust"],target["outcomes"]["zig"]
    assert rust["stderr_checkout_path_redacted"] and zig["stderr_checkout_path_redacted"]
    expected_rc2 = base64.b64decode(rust["stderr_b64"],validate=True)
    assert expected_rc2==base64.b64decode(zig["stderr_b64"],validate=True) and rust["stderr_sha256"]=="a9eb90d3a87f9a25d97da20266f71da02826348544dc455b2abed4630d9d9838" and rust["exit"]==zig["exit"]==2
    direct={}
    for arm in ("rust","base","head"):
        p=f"direct/{arm}/{RC2}/"
        stderr=read(p+"stderr"); assert read(p+"status")==b"2\n" and read(p+"stdout")==b""
        assert stderr.count(b"/srv/bpoz-q/head/apps/zxsh/parity/cases/proof-pipeline-proc-statement.xsh:2:40")==1
        norm=stderr.replace(b"/srv/bpoz-q/head/apps/zxsh/parity/cases/proof-pipeline-proc-statement.xsh:2:40",b"<checkout>/apps/zxsh/parity/cases/proof-pipeline-proc-statement.xsh:2:40")
        assert norm==expected_rc2
        direct[arm]=digest(norm)
    p="head/capture/tests__xsh__signal-hook-pipelines.xsh/"
    row=load(p+"invocations.json")[SIGNAL][0]
    obs=load(p+"observation.json")
    raw_trace=bytes.fromhex(row["stderr_hex"]).decode()
    normalizer,_=stable_path_normalizer("head",SIGNAL,obs,raw_trace)
    canonical,_=trace(normalizer(raw_trace))
    for changed in [raw_trace.replace("pre_cancel_ms=150","pre_cancel_ms=151",1),raw_trace.replace('kind=signal.received','kind=signal.forward',1),raw_trace.replace(':8:1-9:1',':8:2-9:1',1)]:
        other,_=trace(normalizer(changed));assert other!=canonical; negatives+=1
    lines=raw_trace.splitlines(keepends=True)
    reordered=lines[0]+lines[2]+lines[1]+"".join(lines[3:])
    for changed in [reordered, raw_trace.replace(obs["base"],obs["base"]+"-unobserved")]:
        try: trace(normalizer(changed))
        except AssertionError: negatives+=1
        else: raise AssertionError("admitted unexpected path/order")
    assert negatives == 25
    print(json.dumps({"schema":"bpoz.zxsh-source-evidence-reviewed.v2","disposition":"scoped-source-review-pass",
        "raw_disposition":old["disposition"],"raw_failures":old["failures"],"strict_release_qualified":False,
        "merge_authorized":False,"base":base,"base_tree":base_tree,"head":head,"head_tree":head_tree,
        "scope_sha256":digest(scope_raw),"native_ids":len(expected),"protected":len(protected),"unchanged_legacy":len(legacy),
        "native_count":{s:list(native_maps["base"].values()).count(s) for s in ("passed","unsupported","differ")},
        "products":products,"reconciled_reasons":proof,"corrected_rc2":direct,"negative_controls":negatives},indent=2))

if __name__ == "__main__":
    current_review(*sys.argv[1:])
