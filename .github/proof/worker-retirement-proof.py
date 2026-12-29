#!/usr/bin/env python3
import base64, concurrent.futures, hashlib, json, os, random, re, subprocess, sys, time, shutil
from pathlib import Path

source, output, baseline, candidate = map(Path, sys.argv[1:])
output.mkdir(exist_ok=True)
text = source.read_text()
part = text[text.index("test test_repeated_stages_leave_no_extra_threads"):]
m = re.search(r'test\.expect\(ctx, """\n([\s\S]*?)\n""", status: 0\)', part)
assert m is not None
original = (m[1] + "\n").encode()
assert hashlib.sha256(original).hexdigest() == "a128c35e21e0ad95faea72bada1592ef373b68aea97aa3d35b88af60bc381928"
diagnostic = "let tasks = p\"/proc/self/task\"\nlet before = fs.children(tasks)? |> map { |entry| entry.path.display() } |> collect()\nfor round in range(400) {\n  let settled = range(8) |> par-map(jobs: 4, settle: true) { |i| 10 / (i % 3) }\n  assert settled.len() == 8\n  let after = fs.children(tasks)? |> map { |entry| entry.path.display() } |> collect()\n  if after.len() != before.len() {\n    let later = fs.children(tasks)? |> map { |entry| entry.path.display() } |> collect()\n    assert false, f\"round {round}: before {before.join(\",\")}, after {after.join(\",\")}, later {later.join(\",\")}\"\n  }\n}\n".encode()
assert hashlib.sha256(diagnostic).hexdigest() == "5ec031f042dc28d9ba829a6f9888ee7dbfd0391aa587524599314779a9b2b5c1"
fdcheck = b'''let fds = p"/proc/self/fd"
let before = fs.children(fds)? |> count()
for _ in range(100) {
  let values = range(8) |> par-map(jobs: 4) { |i| i }
  assert values.len() == 8
}
let after = fs.children(fds)? |> count()
assert after == before, f"{before} descriptors before, {after} after"
'''
fixtures = {"original": original, "diagnostic": diagnostic, "fd-check": fdcheck}
for name, data in fixtures.items():
    (output / (name + ".xsh")).write_bytes(data)
allowed = sorted(os.sched_getaffinity(0))
assert len(allowed) >= 2, "requires two native CPUs"
cpus = allowed[:2]
os.sched_setaffinity(0, cpus)
assert sorted(os.sched_getaffinity(0)) == cpus
arms = {"before": baseline / "zxsh", "after": candidate / "zxsh"}
reps = {"original": 256, "diagnostic": 80, "fd-check": 4}
seed = 19820261229
randomizer = random.Random(seed)
metadata = {"source_sha256": hashlib.sha256(source.read_bytes()).hexdigest(), "fixtures": {name: hashlib.sha256(value).hexdigest() for name,value in fixtures.items()}, "allowed_cpus": allowed, "affinity": cpus, "pool": 4, "seed": seed, "repetitions_per_arm": reps, "executables": {arm: hashlib.sha256(path.read_bytes()).hexdigest() for arm,path in arms.items()}, "note": "Fixed predeclared controls; diagnostic is ZXSH retirement behavior, not Rust thread-pool equivalence; elapsed is raw provenance, not timing qualification."}
(output / "metadata.json").write_text(json.dumps(metadata, indent=2)+"\n")
def run_one(which, arm, ordinal):
    start = time.monotonic_ns()
    try:
        p = subprocess.run([str(arms[arm]), str(output/(which+".xsh"))], cwd=output, capture_output=True, timeout=25)
        status, stdout, stderr = p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired as e:
        status, stdout, stderr = "timeout", e.stdout or b"", e.stderr or b""
    return {"fixture": which, "arm":arm, "ordinal":ordinal, "status":status, "stdout_base64":base64.b64encode(stdout).decode(), "stderr_base64":base64.b64encode(stderr).decode(), "wall_ns":time.monotonic_ns()-start}
rows=[]
with (output/"raw.jsonl").open("w") as log, concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
    for which, count in reps.items():
        for base in range(0, count, 4):
            order = ["before","after"]
            randomizer.shuffle(order)
            for arm in order:
                block = [pool.submit(run_one,which,arm,i) for i in range(base,base+4)]
                for job in block:
                    row=job.result()
                    rows.append(row)
                    log.write(json.dumps(row)+"\n")
                log.flush()
summary={}
for which,count in reps.items():
    summary[which]={}
    for arm in arms:
        selected=[r for r in rows if r["fixture"]==which and r["arm"]==arm]
        assert len(selected)==count and len({r["ordinal"] for r in selected})==count
        failures=[r for r in selected if r["status"]!=0 or r["stdout_base64"] or r["stderr_base64"]]
        summary[which][arm]={"runs":count,"nonzero_or_output":len(failures),"failures":failures}
(output/"summary.json").write_text(json.dumps(summary,indent=2)+"\n")
print(json.dumps({k:{a:v["nonzero_or_output"] for a,v in d.items()} for k,d in summary.items()}))
fixture_root=output/"native-fixture"
target=fixture_root/"tests/xsh/par-map-repeated-stages.xsh"
target.parent.mkdir(parents=True)
shutil.copyfile(source,target)
exact_id="tests/xsh/par-map-repeated-stages.xsh::test_repeated_stages_leave_no_extra_threads"
native={}
for arm,path in arms.items():
    events=output/(arm+"-native-events.jsonl")
    p=subprocess.run([str(path.with_name("zxsht")),"test","--jobs","1","--events-jsonl",str(events),"--exact-id",exact_id],cwd=fixture_root,capture_output=True,timeout=120,env={**os.environ,"PATH":str(path.parent)+":"+os.environ["PATH"]})
    result={"status":p.returncode,"stdout_base64":base64.b64encode(p.stdout).decode(),"stderr_base64":base64.b64encode(p.stderr).decode()}
    if events.exists():
        records=[json.loads(line) for line in events.read_text().splitlines()]
        result["selected"]=[record["selected"] for record in records if record.get("event")=="run_started"]
        result["finished"]=[record for record in records if record.get("event")=="case_finished"]
    native[arm]=result
(output/"native-summary.json").write_text(json.dumps(native,indent=2)+"\n")
after=native["after"]
passed=after["status"]==0 and after.get("selected")==[[exact_id]] and len(after.get("finished",[]))==1 and after["finished"][0].get("case_id")==exact_id and after["finished"][0].get("outcome")=="passed"
if not passed or any(d["after"]["nonzero_or_output"] for d in summary.values()):
    sys.exit(1)
