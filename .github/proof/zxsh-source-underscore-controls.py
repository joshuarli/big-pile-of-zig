#!/usr/bin/env python3
"""Prove the one-character tempfile alphabet correction, not a new product run."""
import copy
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import sys
import tempfile

archive, reviewer_path, parity_path, result_path = sys.argv[1:]
reviewer_path = Path(reviewer_path)
raw = reviewer_path.read_bytes()
assert hashlib.sha256(raw).hexdigest() == "81119c37081bda55c548ce356c35f4e2dd4528c4c806b804646788c13b473402"
spec = importlib.util.spec_from_file_location("source_review", reviewer_path)
review = importlib.util.module_from_spec(spec)
spec.loader.exec_module(review)
evidence = review.Evidence(archive)
old = evidence.read("zxsh-source-review.py")
assert hashlib.sha256(old).hexdigest() == "89f1a80a10f16ec71688ecaecbf677934b6a1a304db6a1b26ddd057928129843"
assert old.count(b"[a-z0-9]{8}") == 1 and raw == old.replace(b"[a-z0-9]{8}", b"[a-z0-9_]{8}", 1)

parity = Path(parity_path).read_bytes()
blob = hashlib.sha1(b"blob "+str(len(parity)).encode()+b"\0"+parity).hexdigest()
assert blob == "641e54d68cf55791d545672a4e52513582728fb6"
generator = parity.split(b"def new_native_run_dir(", 1)[1].split(b"\ndef ", 1)[0]
assert b"run_dir = Path(tempfile.mkdtemp(prefix='', dir=parent))" in generator
alphabet = tempfile._RandomNameSequence.characters
assert alphabet == "abcdefghijklmnopqrstuvwxyz0123456789_"
assert len(next(tempfile._RandomNameSequence())) == 8

scope = evidence.load("zxsh-source-scope.json")
roots = {}
for arm in ("base","head"):
    tree = dict(row.split("\t", 1)[::-1] for row in evidence.read(arm+"/tree").decode().splitlines())
    assert tree["scripts/zxsh-parity.py"].endswith(" blob "+blob)
    observed = set()
    for file in scope["files"]:
        folder = f"{arm}/capture/{file.replace('/','__')}/"
        obs = evidence.load(folder+"observation.json")
        assert obs["path"] == file and not obs["problems"] and not obs["watchdog_only"]
        match = re.fullmatch(r"/srv/bpoz-q/"+arm+r"/\.work/([a-z0-9_]{8})/"+re.escape(file.replace("/","__")), obs["base"])
        assert match
        observed.add(match[1])
    assert len(observed) == 1
    roots[arm] = observed.pop()
assert roots == {"base":"fqeypm3_","head":"kdilw5r6"}
case = "tests/xsh/par-map-thread-limit.xsh::test_a_stage_goes_on_with_the_workers_it_has"
folder = "base/capture/tests__xsh__par-map-thread-limit.xsh/"
event, = [x for x in (json.loads(row) for row in evidence.read(folder+"events.jsonl").splitlines()) if x.get("event") == "case_finished" and x.get("case_id") == case]
obs = evidence.load(folder+"observation.json")
nested = evidence.load(folder+"invocations.json").get(case, [])
raw_detail = event["reason"]["detail"]+"\n"+"\n".join(bytes.fromhex(n["stderr_hex"]).decode("utf-8") for n in nested)
norm, testroot = review.stable_path_normalizer("base",case,obs,raw_detail)
assert norm(raw_detail) and testroot.startswith(obs["base"]+"/work/tmp/xsh-test-"+str(obs["runner_pid"])+"-")
review.fingerprint("base",case,event,obs,nested)

# Reject malformed tokens even with internally consistent fake metadata/raw
# paths. Reject valid-looking but unobserved paths and wrong fixture/PID.
observed_root = obs["base"].rsplit("/",1)[0]
controls = {}
def reject(label, changed_obs, changed_raw):
    try:
        normalize,_ = review.stable_path_normalizer("base",case,changed_obs,changed_raw)
        normalize(changed_raw)
    except AssertionError:
        controls[label] = "rejected"
    else:
        raise AssertionError("admitted "+label)
for label, token in (
    ("uppercase","Fqeypm3_"), ("hyphen","fqeypm3-"),
    ("short","fqeypm3"), ("long","fqeypm3__"), ("period","fqeypm3."),
):
    changed_root = observed_root.rsplit("/",1)[0]+"/"+token
    changed = copy.deepcopy(obs)
    changed["base"] = obs["base"].replace(observed_root,changed_root)
    reject(label,changed,raw_detail.replace(observed_root,changed_root))
fake_root = observed_root.rsplit("/",1)[0]+"/fqeypm3a"
reject("unobserved_valid_token",obs,raw_detail.replace(observed_root,fake_root))
reject("mixed_unobserved_valid_token",obs,raw_detail+"\n"+fake_root+"/tools/zxsh")
changed = copy.deepcopy(obs)
changed["base"] = observed_root+"/tests__xsh__parser-forms.xsh"
reject("wrong_fixture",changed,raw_detail.replace(obs["base"],changed["base"]))
changed = copy.deepcopy(obs)
changed["runner_pid"] += 1
reject("wrong_runner_pid",changed,raw_detail)
assert len(controls) == 9
review_result = json.loads(Path(result_path).read_bytes())
assert review_result["disposition"] == "scoped-source-review-pass" and review_result["negative_controls"] == 25
assert review_result["base"] == "8d0c4f4cdf386be9dad710eab229c4c917406924" and review_result["head"] == "1116ea1e8ab5877ea9042477ceadc5e2d16101bf"
print(json.dumps({"scope":"exact current tempfile alphabet correction only","source_blob":blob,"alphabet":alphabet,"suffix_length":8,
    "observed_roots":roots,"positive":"authenticated underscore root admitted only with exact fixture and PID",
    "original_negative_controls":25,"additional_negative_controls":len(controls),"negative_controls":controls,
    "total_negative_controls":25+len(controls),"strict_release_qualified":False,"merge_authorized":False},indent=2))
