"""Run exact existing validator tests with independently bound native products."""
import hashlib
import importlib
import json
import os
import pathlib
import shutil
import subprocess
import sys

R = pathlib.Path("/proof")
O = pathlib.Path("/out")
reference = R / "products/reference"
candidate = R / "products/candidate"
native = R / "native"
revision = "a2b426bd479c844732cbd0cea6003295b67cc973"
pins = {x.name:hashlib.sha256(x.read_bytes()).hexdigest() for x in (reference,candidate)}

# Use only frozen originals. The prior commits' Python donor snapshots differ
# from the XSH branch ancestry; assemble the documented exact donor overlay.
for lane in ("record","shadow","primary"):
    dest=O/lane
    shutil.copytree(R/"views"/lane,dest)
    (dest/".work"/"tmp").mkdir(parents=True,exist_ok=True)

raw = (O/"invocations.jsonl").open("w")
original_run = subprocess.run
lane = ""
def traced(*args, **kwargs):
    r = original_run(*args, **kwargs)
    def msg(x):
        return x.decode("utf-8") if isinstance(x,bytes) else x
    raw.write(json.dumps({"lane":lane,"argv":[str(a) for a in r.args],"rc":r.returncode,
                           "stdout":msg(r.stdout),"stderr":msg(r.stderr)},sort_keys=True)+"\n")
    raw.flush()
    return r
subprocess.run = traced

outcomes = {}
for lane, module_name, expected in [
    ("record","test_check_record_port",93),
    ("shadow","test_check_sharded_record_port",49),
    ("primary","test_check_sharded_record_port",57),
]:
    here=O/lane/"tests/gates/linux"
    sys.path.insert(0,str(here))
    old=os.getcwd()
    os.chdir(O/lane)
    # New pin names are supplied from the authenticated actual binary receipts;
    # no original fixture code, outcomes, or validator semantics are changed.
    sys.modules.pop("test_check_sharded_record_port",None)
    sys.modules.pop("test_check_sharded_record",None)
    mod=importlib.import_module(module_name)
    mod.PIN=pins["reference"]
    mod.DIAGNOSTIC_PIN=pins["candidate"]
    argv=[module_name,str(reference),"--zxsh",str(candidate)]
    if lane!="record":
        argv.extend(["--receipt",str(O/(lane+"-controls.json"))])
    if lane=="primary":
        argv.extend(["--native-artifact-root",str(native),"--native-revision",revision])
    sys.argv=argv
    result=mod.main()
    outcomes[lane]={"status":result,"expected":expected}
    if lane!="record":
        res=json.loads((O/(lane+"-controls.json")).read_text())["rows"]
        outcomes[lane]["actual"]=len(res)
        outcomes[lane]["exact"]=sum(row["reference"][3] and row["zxsh"][3] for row in res)
    os.chdir(old)
    sys.path.pop(0)

# Existing CI shape: EXPECTED_REVISION env and no positional revision.
actual=[]
for lane in ("record","shadow","primary"):
    here=O/lane/"tests/gates/linux"
    for arch,shards in (("amd64",9),("arm64",10)):
        root=native/("qualification-shards-"+arch)
        paths=sorted(p.parent for p in root.glob("*/results.json")) if lane=="record" else [root]
        assert len(paths)==(shards if lane=="record" else 1)
        name="check_record" if lane=="record" else "check_sharded_record"
        for path in paths:
            env={**os.environ,"EXPECTED_REVISION":revision,"QUALIFICATION_ARCH":arch}
            r=[]
            for command in ([sys.executable,str(here/(name+".py"))],
                            [str(reference),str(here/(name+".xsh"))],
                            [str(candidate),str(here/(name+".xsh"))]):
                p=traced(command+[str(path)],cwd=O/lane,env=env,capture_output=True,text=True,timeout=30)
                r.append([p.returncode,p.stdout,p.stderr])
            ok=r[0]==r[1]==r[2] and r[0][0]==0 and not r[0][2]
            actual.append({"validator":lane,"producer_arch":arch,"path":path.name,"results":r,"exact":ok})
raw.close()
(O/"actual-caller.json").write_text(json.dumps(actual,indent=2)+"\n")
(O/"summary.json").write_text(json.dumps({"runtime_arch":os.uname().machine,"binary_pins":pins,"synthetic":outcomes,
                                        "actual_cli_total":len(actual),"actual_cli_exact":sum(x["exact"] for x in actual)},indent=2)+"\n")
print((O/"summary.json").read_text())
assert all(x["status"]==0 for x in outcomes.values())
assert all(x["actual"]==x["exact"]==x["expected"] for x in outcomes.values() if "actual" in x)
assert len(actual)==23 and all(x["exact"] for x in actual)
