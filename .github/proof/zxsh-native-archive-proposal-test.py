#!/usr/bin/env python3
"""Offline controls using actual authenticated archives plus synthetic mutations.

Invoke with the same explicit input directory and lock digest as the proposal
tool. It never changes the actual archived inputs or asks for the writer.
"""
import argparse
import copy
import datetime as dt
import io
import json
import runpy
import tempfile
import warnings
import zipfile
from pathlib import Path
from unittest.mock import patch

p=argparse.ArgumentParser(description=__doc__)
p.add_argument("directory",type=Path)
p.add_argument("--lock-sha256",required=True)
args=p.parse_args()
root=args.directory
m=runpy.run_path(str(Path(__file__).with_name("zxsh-native-archive-proposal.py")))
parity=runpy.run_path(str(m["PARITY"]))
raw=(root/"lock.json").read_bytes()
assert m["sha"](raw)==args.lock_sha256
lock=m["read_json"](raw)
admit=m["admit"]
env=admit.__globals__
actual_files={}
for spec in [lock["graph"],*(f[k] for f in lock["fixtures"].values() for k in ("report","admission","oracle"))]:
    actual_files[spec["sha256"]]=m["load_archive"](root,spec)
archive_cache={}
for key,data in actual_files.items():
    if key in {f["report"]["sha256"] for f in lock["fixtures"].values()}:
        archive_cache[key]=m["open_report"](data)
    else:
        archive_cache[key]=m["open_zip"](data,"authenticated control input")
controls=[]
def refused(label, f, expected=None):
    try:
        f()
    except (ValueError,KeyError,TypeError,zipfile.BadZipFile) as e:
        if expected is not None:
            assert expected in str(e),(label,str(e))
        controls.append(label)
    else:
        raise AssertionError(f"accepted negative control: {label}")

# Real artifact authentication: incorrect trusted digest, literal ZIP-byte
# tampering, duplicate members, trailing bytes, strict manifest / EOF.
spec=copy.deepcopy(lock["fixtures"]["first"]["report"])
spec["sha256"]="0"*64
refused("artifact-digest-mismatch",lambda:m["load_archive"](root,spec),"SHA-256 mismatch")
b=actual_files[lock["fixtures"]["first"]["report"]["sha256"]]
refused("archive-trailing-data",lambda:m["open_zip"](b+b"x","bad"),"trailing")
bad=io.BytesIO()
with warnings.catch_warnings():
    warnings.simplefilter("ignore")
    with zipfile.ZipFile(bad,"w") as z:
        z.writestr("same","a")
        z.writestr("same","b")
refused("archive-duplicate-name",lambda:m["open_zip"](bad.getvalue(),"bad"),"duplicate")
refused("duplicate-json-key",lambda:m["read_json"](b'{"schema":1,"schema":1}'),"duplicate JSON")
report_zip=m["open_zip"](b,"actual fixture")
def rebuilt(r):
    buff=io.BytesIO()
    with zipfile.ZipFile(buff,"w",compression=zipfile.ZIP_DEFLATED) as z:
        for k,v in r.items():
            z.writestr(k,v)
    return buff.getvalue()
manifest=m["read_json"](report_zip["report.json"])
manifest["members"].pop()
refused("incomplete-manifest",lambda:m["open_report"](rebuilt(dict(report_zip,**{"report.json":json.dumps(manifest).encode()}))),"incomplete TAR manifest")
raw_tar=report_zip["report.tar"]+b"x"
manifest=m["read_json"](report_zip["report.json"])
manifest["archive"]={"sha256":m["sha"](raw_tar),"size":len(raw_tar)}
refused("tar-trailing-data",lambda:m["open_report"](rebuilt({"report.tar":raw_tar,"report.json":json.dumps(manifest).encode()})),"TAR EOF")

# All following archive-layer controls use already authenticated, immutable
# ZIP bytes / member maps above; patch only the decoder at the trust seam
# to represent a semantic inconsistency after digest authentication.
def cached_load(_directory,spec):
    return actual_files[spec["sha256"]]
def cached_zip(data,_label):
    return archive_cache[m["sha"](data)]
def cached_report(data):
    return archive_cache[m["sha"](data)]
def mutate_lock(label,fn,expect):
    x=copy.deepcopy(lock);fn(x)
    refused(label,lambda:admit(root,x,parity),expect)
before=(root/"passing.txt").read_bytes()
with patch.dict(env,{"load_archive":cached_load,"open_zip":cached_zip,"open_report":cached_report}):
    real=admit(root,lock,parity,proposal=True)
    assert real["admission"]=="verified" and real["disposition"]=="hold_changed_gaps"
    assert real["native_ids"]==18939 and real["protected_lost"]==0 and real["prospective"]==17931
    assert len(real["changed_gaps"])==8 and real["proposal"] is None
    mutate_lock("wrong-source",lambda x:x.update(source="a"*40),"source")
    mutate_lock("wrong-tree",lambda x:x.update(tree="a"*40),"source")
    mutate_lock("wrong-pin",lambda x:x.update(target="a"*40),"reference mismatch")
    mutate_lock("wrong-product",lambda x:x["products"].update(zxsh="a"*64),"binary identity")
    mutate_lock("wrong-schema",lambda x:x.update(schema=2),"invalid qualification lock")
    mutate_lock("wrong-cohort",lambda x:x.update(attempt="9"),"cohort")
    mutate_lock("wrong-native-host",lambda x:x["fixtures"]["first"]["host"].update(machine="aarch64"),"host architecture")
    mutate_lock("wrong-timing",lambda x:x["fixtures"]["first"].update(started="2030-01-01T00:00:00Z"),"job duration")
    mutate_lock("wrong-receipt",lambda x:x["fixtures"]["first"].update(native_receipt_sha256="a"*64),"receipt pin")
    mutate_lock("reused-runner",lambda x:x["fixtures"]["second"].update(runner=x["fixtures"]["first"]["runner"]),"reused runner")
    mutate_lock("reused-fixture",lambda x:x["fixtures"]["second"].update(fixture=x["fixtures"]["first"]["fixture"]),"reused fixture")
    mutate_lock("reused-job",lambda x:x["fixtures"]["second"].update(job=x["fixtures"]["first"]["job"]),"reused job")
    mutate_lock("reused-oracle-artifact",lambda x:x["fixtures"]["second"].update(oracle=x["fixtures"]["first"]["oracle"]),"reused artifact")
    mutate_lock("reused-oracle-bytes",lambda x:x["fixtures"]["second"]["oracle"].update(sha256=x["fixtures"]["first"]["oracle"]["sha256"]),"reused archive_sha")
    f=lock["fixtures"]["first"]["report"]["sha256"]
    report=archive_cache[f]
    archive_cache[f]=dict(report,**{"gates.tsv":report["gates.tsv"].replace(b"native\t1\n",b"")})
    try:
        refused("missing-gate-status",lambda:admit(root,lock,parity),"missing or unknown gate")
    finally:
        archive_cache[f]=report
assert (root/"passing.txt").read_bytes()==before and m["sha"](before)==lock["inputs"]["passing.txt"]["sha256"]

# Direct controls of the canonical promotion core (no data provenance is
# synthesized for the actual archive). The original sequential controls
# still exercise ordinary --promote-native unchanged.
with tempfile.TemporaryDirectory(prefix="zxsh-promotion-controls-") as td:
    old=parity["promotion_controls"](Path(td))
    assert all(a==b for a,b in old.values()),[k for k,(a,b) in old.items() if a!=b]
runs=[]
for mode in ("first","second"):
    report=archive_cache[lock["fixtures"][mode]["report"]["sha256"]]
    names=[n for n in report if n.startswith("gate-receipts/native/") and n.count("/")==2]
    runs.append(m["read_json"](report[names[0]]))
recorded=parity["recorded_outcomes"](root/"tests.tsv")
protected=set(parity["read_lines"](root/"passing.txt"))
provenance_keys=("mode","class","target","native_platform","case_set","execution","diagnostics","fixture_tools","host","bpoz","candidate","reference")
expected=[{k:r[k] for k in provenance_keys} for r in runs]
def promote(pair,expect=expected):
    return parity["promotion_ids"](pair,{},recorded,protected,independent_expected=expect)
assert len(promote(runs))==17931
refused("ordinary-sequential-overlap",lambda:parity["promotion_ids"](runs,expected[0],recorded,protected),"chronological")
refused("duplicate-native-receipt",lambda:promote([runs[0],runs[0]]),"distinct")
r=copy.deepcopy(runs[1]);r["cases"].append(r["cases"][0])
refused("duplicate-native-file",lambda:promote([runs[0],r]),"duplicate or unknown native file")
r=copy.deepcopy(runs[1]);r["cases"][0]["tests"].pop(next(iter(r["cases"][0]["tests"])))
refused("missing-native-ID",lambda:promote([runs[0],r]),"incomplete or extra test IDs")
r=copy.deepcopy(runs[1]);r["counts"]["passed"]-=1
refused("wrong-native-count",lambda:promote([runs[0],r]),"inconsistent totals")
r=copy.deepcopy(runs[1]); r["finished"]="2020-01-01T00:00:00Z"
refused("invalid-receipt-completion",lambda:promote([runs[0],r]),"chronological")
r=copy.deepcopy(runs[1]); r["host"]["machine"]="aarch64"
refused("different-host-provenance",lambda:promote([runs[0],r]),"provenance mismatch")
r=copy.deepcopy(runs[1]); r["candidate"]["sha256"]="a"*64
refused("different-candidate-provenance",lambda:promote([runs[0],r]),"provenance mismatch")
# Two consistent full maps except one genuine admitted versus unsupported
# outcome, while raw counts and file verdict stay internally self-consistent.
r=copy.deepcopy(runs[1]); changed=False
for case in r["cases"]:
    for key,value in case["tests"].items():
        if value=="unsupported" and key not in protected and recorded[key.partition("::")[0]][key]=="passed":
            case["tests"][key]="passed"
            r["counts"]["unsupported"]-=1;r["counts"]["passed"]+=1;changed=True;break
    if changed:break
assert changed
refused("independent-native-map-disagreement",lambda:promote([runs[0],r]),"native runs disagree")
# A protected loss in both receipts cannot be rescued by agreement.
pair=copy.deepcopy(runs)
key=next(k for k in sorted(protected) if k in {i for r in runs[:1] for c in r["cases"] for i,v in c["tests"].items() if v=="passed"})
for r in pair:
    for case in r["cases"]:
        if key in case["tests"]:
            case["tests"][key]="unsupported";r["counts"]["passed"]-=1;r["counts"]["unsupported"]+=1;break
refused("protected-loss-despite-agreement",lambda:promote(pair),"strictly extend")
# Only a synthetic two-ID example exercises the scratch writer; it does not
# grant any actual 600 proposal or claim campaign qualification.
scratch=m["scratch_proposal"](parity,{"f::a","f::b"},{"f":{"f::a":"passed","f::b":"passed"}},b"f::a\n")
path=Path(scratch["path"])
assert path.read_bytes().endswith(b"f::a\nf::b\n") and m["sha"](path.read_bytes())==scratch["sha256"]
assert path.parent.name.startswith("zxsh-native-proposal-") and path!=root/"passing.txt"
path.unlink();path.parent.rmdir()
assert (root/"passing.txt").read_bytes()==before
print(json.dumps({"scratch_writer_synthetic":True,"actual_admission":real["disposition"],"changed_gaps":len(real["changed_gaps"]),
                  "legacy_controls":len(old),"negative_controls":len(controls),"controls":controls,
                  "canonical_unchanged":True,"proposal":None},indent=2))
