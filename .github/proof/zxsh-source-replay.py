"""Independent offline replay of six verifier-only differences, not a new native run."""
import hashlib
import io
import json
from pathlib import Path
import re
import sys
import tarfile
import zipfile

ZIP_SHA = "f18f9529f7c5d7464dcbb2121ccc407ae3c660cccd006a6f70cf6df2e7a7f357"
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
    match = re.fullmatch(re.escape(checkout)+r"/\.work/([a-z0-9]{8})/"+re.escape(expected_file), stage)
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

def replay(path, local_receipt_path):
    zp=Path(path); raw=zp.read_bytes(); assert digest(raw)==ZIP_SHA
    with zipfile.ZipFile(io.BytesIO(raw)) as z:
        assert z.testzip() is None and set(z.namelist())=={"source-evidence.tar","source-evidence.sha256"}
        tar=z.read("source-evidence.tar")
        assert digest(tar)==z.read("source-evidence.sha256").decode().split()[0]
    with tarfile.open(fileobj=io.BytesIO(tar)) as tf:
        def read(p): return tf.extractfile("evidence/"+p).read()
        def load(p): return json.loads(read(p))
        # One authenticated historical proof only; do not overwrite its red verdict.
        old=load("source-verdict.json")
        assert old["disposition"]=="source-only-hold" and old["strict_release_qualified"] is False
        assert old["base"]=="7a091b2c1ef55f1330291661565b3791ab18abe8"
        assert old["head"]=="681004591f8b404ab4e4d664ca175ead65ad2c98"
        assert old["base_tree"]=="ecc7d0b7fb6b3c86912419c1ad5d56a2a56cea2f"
        assert old["head_tree"]=="32af51891586da6e85d4239f817f68d7639f1e61"
        assert old["scope_sha256"]=="ced286e943b28bff2d8de1f38aa0712be7ae2bcf20094a99b32873b3b621568b"
        assert old["protected"]==231 and not old["changed"] and not old["gains"]
        assert set(old["failures"])=={"changed legacy reason: "+x for x in AFFECTED}|{"direct mismatch: "+RC2,"base witness mismatch: "+RC2}
        assert len(old["legacy"])==45 and {case for case,item in old["legacy"].items() if not item["reason_equal"]}==AFFECTED
        assert old["native"]["base"]==old["native"]["head"] and len(old["native"]["base"])==276
        assert {s:list(old["native"]["base"].values()).count(s) for s in set(old["native"]["base"].values())}=={"passed":231,"unsupported":39,"differ":6}
        assert len(old["direct"])==11
        for control in old["direct"]:
            if control["id"]==RC2: continue
            assert control["actual"]["rust"]==control["actual"]["head"]==control["expected"]
            assert (control["actual"]["base"]!=control["expected"])==(control["id"] in ("command-question-words","status-equality"))
        proof={}
        negatives=0
        for case in sorted(AFFECTED):
            arms={}
            for arm in ["base","head"]:
                p=f"{arm}/capture/{case.partition('::')[0].replace('/','__')}/"
                rows=[json.loads(x) for x in read(p+"events.jsonl").splitlines()]
                event,=[x for x in rows if x.get("event")=="case_finished" and x.get("case_id")==case]
                observation=load(p+"observation.json")
                nested=load(p+"invocations.json").get(case,[])
                arms[arm]=fingerprint(arm,case,event,observation,nested)
                # Ensure non-target altered status/message/code would not pass.
                if nested:
                    import copy
                    bad=copy.deepcopy(nested);bad[0]["status"]+=1
                    try: altered=fingerprint(arm,case,event,observation,bad)[0]
                    except (AssertionError,ValueError): negatives+=1
                    else: assert altered != arms[arm][0]; negatives+=1
                import copy
                bad=copy.deepcopy(event);bad["reason"]["detail"]=bad["reason"]["detail"].replace("AssertionError.Failed","UnexpectedFailure",1)
                if bad != event:
                    try: altered=fingerprint(arm,case,bad,observation,nested)[0]
                    except (AssertionError,ValueError): negatives+=1
                    else: assert altered != arms[arm][0]; negatives+=1
            assert arms["base"][0]==arms["head"][0], ("actual diagnostic divergence",case,arms)
            proof[case]={"normalized_sha256":digest(json.dumps(arms["base"][0],ensure_ascii=False,sort_keys=True).encode()),"observed_times":{a:arms[a][1] for a in arms}}
        local_raw=Path(local_receipt_path).read_bytes()
        assert digest(local_raw)=="5b66ba85d16229ae2b119753613ca0a8a9f06b92bfd8a2ab685e46e4111857ae"
        local=json.loads(local_raw)
        target,=[c for c in local["cases"] if c["id"]==RC2]
        import base64
        rust=target["outcomes"]["rust"]; zig=target["outcomes"]["zig"]
        assert rust["stderr_checkout_path_redacted"] and zig["stderr_checkout_path_redacted"]
        expected=base64.b64decode(rust["stderr_b64"],validate=True)
        assert expected==base64.b64decode(zig["stderr_b64"],validate=True) and rust["stderr_sha256"]=="a9eb90d3a87f9a25d97da20266f71da02826348544dc455b2abed4630d9d9838" and rust["exit"]==zig["exit"]==2
        direct={}
        for arm in ("rust","base","head"):
            p=f"direct/{arm}/{RC2}/"
            stderr=read(p+"stderr"); assert read(p+"status")==b"2\n" and read(p+"stdout")==b""
            assert stderr.count(b"/srv/bpoz-q/head/apps/zxsh/parity/cases/proof-pipeline-proc-statement.xsh:2:40")==1
            norm=stderr.replace(b"/srv/bpoz-q/head/apps/zxsh/parity/cases/proof-pipeline-proc-statement.xsh:2:40",b"<checkout>/apps/zxsh/parity/cases/proof-pipeline-proc-statement.xsh:2:40")
            assert norm==expected
            direct[arm]=digest(norm)
        # Additional targeted negative controls for unexpected roots and event order.
        sample=read("head/capture/tests__xsh__signal-hook-pipelines.xsh/invocations.json")
        row=json.loads(sample)[SIGNAL][0]
        p="head/capture/tests__xsh__signal-hook-pipelines.xsh/"
        obs=load(p+"observation.json")
        event,=[json.loads(x) for x in read(p+"events.jsonl").splitlines() if json.loads(x).get("event")=="case_finished" and json.loads(x).get("case_id")==SIGNAL]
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
        print(json.dumps({"disposition":"scoped-offline-replay-only","original_hold":True,"strict_release_qualified":False,
                          "native_ids":276,"protected":231,"unchanged_legacy":45,"reconciled_reasons":proof,
                          "corrected_rc2":direct,"negative_controls":negatives},indent=2))

if __name__=="__main__":
    replay(sys.argv[1],sys.argv[2])
