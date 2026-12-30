"""One immutable linked-product fixture replay, preserving every real result."""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

MODE, source_arg, ref_arg, receipt_arg, tools_arg = sys.argv[1:]
assert MODE in ("run", "validate")
source, reference, receipt, tools = map(lambda x: Path(x).resolve(strict=True), (source_arg, ref_arg, receipt_arg, tools_arg))
proof = Path(__file__).resolve().parent
selection = json.loads((proof / "selection.json").read_text())
assert (receipt / "selection.json").read_bytes() == (proof / "selection.json").read_bytes()
baseline = selection["baseline"]
rust = selection["reference_artifact"]
candidate = json.loads((receipt / "product-manifest.json").read_text())
root = tools.parent
assert root == Path("/srv/bpoz-q")
out = receipt / "product"
fixture_id = (out / "fixture.id").read_text().strip()
assert re.fullmatch("[0-9a-f]{64}", fixture_id)
label = os.environ["GITHUB_RUN_ID"] + "." + os.environ["GITHUB_RUN_ATTEMPT"] + ".selected"
fixture = selection["fixture_image"]
assert subprocess.check_output(["docker", "inspect", "--format", '{{.Id}} {{index .Config.Labels "org.laputa.zxsh-proof"}} {{.Config.Image}}', fixture_id], text=True).strip() == f"{fixture_id} {label} {fixture}"

def sha(p):
    with p.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()

def require_regular(p):
    assert p.is_file() and not p.is_symlink(), p

def check_source():
    assert subprocess.check_output(["git", "-C", str(source), "rev-parse", "HEAD"], text=True).strip() == selection["source"]
    assert subprocess.check_output(["git", "-C", str(source), "rev-parse", "HEAD^{tree}"], text=True).strip() == selection["tree"]
    assert not subprocess.check_output(["git", "-C", str(source), "status", "--porcelain", "--untracked-files=all"], text=True)
    for path, blob in selection["source_blobs"].items():
        assert subprocess.check_output(["git", "-C", str(source), "hash-object", path], text=True).strip() == blob
    for path, identity in selection["fixtures"].items():
        assert sha(reference/path) == identity["sha256"]
    assert sha(reference/"tests/xsh/coverage-decisions.xsh") == selection["counted_fixture"]["sha256"]

def bind_products():
    for arm, m in [("rust",rust["products"]),("baseline",baseline["products"]),("zig",candidate)]:
        for name, identity in m.items():
            digest, size = (identity["sha256"],identity["size"]) if arm=="zig" else identity
            p=tools/arm/name
            require_regular(p)
            assert p.stat().st_size==size and sha(p)==digest
        if arm!="rust":
            for alias, orig in [("xsh","zxsh"),("xsht","zxsht")]:
                require_regular(tools/arm/alias)
                assert sha(tools/arm/alias)==sha(tools/arm/orig)

def sudo(*args):
    subprocess.run(["sudo", *map(str,args)],check=True)

def exists_priv(p):
    return subprocess.run(["sudo","test","-e",str(p)]).returncode==0 or subprocess.run(["sudo","test","-L",str(p)]).returncode==0

def private_copy(path,dst, *, mode=None, limit=16*1024*1024):
    if not exists_priv(path): return False
    sudo("test","!","-L",path)
    sudo("test","-f",path)
    row=subprocess.check_output(["sudo","stat","-c","%u %a %h %s",str(path)],text=True).split()
    uid,perm,links,size=row
    assert uid=="1000" and links=="1" and 0<=int(size)<=limit
    if mode is not None: assert perm==mode and int(size)>0
    assert not dst.exists() and not dst.is_symlink()
    sudo("install","-m0600","-o",os.getuid(),"-g",os.getgid(),"--",path,dst)
    require_regular(dst)
    assert dst.stat().st_size==int(size)
    dst.with_name(dst.name+".sha256").write_text(sha(dst)+"\n")
    return True

def own(path):
    sudo("chown","-hR","1000:1000",path)

def make_project(case, *, tiny=False):
    work=root/"work"/case
    assert not work.exists() and not work.is_symlink()
    p=work/"project"
    (p/"tests/xsh").mkdir(parents=True,mode=0o755)
    (work/"home").mkdir(mode=0o755)
    (work/"tmp").mkdir(mode=0o755)
    # No chmod of admitted original project or ancestors: ordinary mkdir 0755
    # under explicit umask, exact copied authored sources.
    if tiny:
        (p/"tests/xsh/tiny.xsh").write_text("test test_tiny { assert 1 == 1 }\n")
    else:
        for name in ("basic.xsh","tooling-test.xsh"):
            shutil.copyfile(reference/"tests/xsh"/name,p/"tests/xsh"/name)
    return work,p

def run(arm,work,project,dest,argv, *, selected=False,tmp=None,timeout=90):
    dest.parent.mkdir(parents=True,exist_ok=True)
    pair=tools/arm
    tmp=tmp or work/"tmp"
    env={"HOME":str(work/"home"),"TMPDIR":str(tmp),"PATH":f"{pair}:/usr/local/bin:/usr/bin:/bin","LC_ALL":"C"}
    if selected: env["ZXSH_SELECTED_WORKER_PROOF"]="1"
    # Override rather than inherit any unrelated runner environment.
    cmd=["docker","exec","--user","1000:1000","--workdir",str(project)]
    for k,v in env.items(): cmd+=["--env",f"{k}={v}"]
    cmd += [fixture_id]+[str(v) for v in argv]
    dest.with_suffix(".argv.json").write_text(json.dumps(cmd,indent=2)+"\n")
    with dest.with_suffix(".stdout").open("xb") as stdout,dest.with_suffix(".stderr").open("xb") as stderr:
        try:
            proc=subprocess.run(cmd,stdout=stdout,stderr=stderr,timeout=timeout)
            status=proc.returncode
        except subprocess.TimeoutExpired:
            dest.with_suffix(".status").write_text("124\n")
            raise  # never continue other invocations while timed-out exec may be live
    dest.with_suffix(".status").write_text(str(status)+"\n")
    return status

def load_status(dest):
    return int(dest.with_suffix(".status").read_text())

def output(dest,kind):
    return dest.with_suffix("."+kind).read_bytes()

check_source(); bind_products()
assert subprocess.check_output(["docker","inspect","--format","{{.HostConfig.NetworkMode}}",fixture_id],text=True).strip()=="none"
assert subprocess.check_output(["docker","inspect","--format","{{.HostConfig.Privileged}}",fixture_id],text=True).strip()=="false"

if MODE=="run":
    os.umask(0o022)
    (root/"work").mkdir(mode=0o755)
    host = subprocess.check_output(["docker","exec","--user","1000:1000",fixture_id,"sh","-ec",'id; test "$(id -u):$(id -g)" = 1000:1000; grep -E "^(CapEff|CapPrm|NoNewPrivs|Seccomp):" /proc/self/status; grep -Eq "^CapEff:[[:space:]]+0000000000000000$" /proc/self/status'],text=True)
    (out/"fixture-host").write_text(host)
    for arm,revision in (("zig",selection["source"]),("baseline",baseline["source"])):
        version=subprocess.check_output(["docker","exec","--user","1000:1000",fixture_id,str(tools/arm/"xsh"),"--version"],text=True)
        (out/(arm+"-version.txt")).write_text(version)
        assert version.strip().endswith("("+revision+")"),version
    idfile=root/"original-ids.json"
    idfile.write_text(json.dumps(selection["native_original"])+"\n")
    (out/"original-ids.json").write_bytes(idfile.read_bytes())

    # Exact prior outer native and direct list controls; zero alterations to the
    # copied original project. Evidence opt-in is only for explicit direct CLI
    # invocations, never for the two original outer tests.
    for arm in ("rust","zig"):
        work,p=make_project("original-"+arm)
        d=out/"original"/arm; d.mkdir(parents=True)
        own(work)
        pair=tools/arm
        event=work/"events.jsonl"
        run(arm,work,p,d/"native",[pair/"xsht","test","--jobs","1","--exact-ids-file",idfile,"--events-jsonl",event])
        private_copy(event,d/"events.jsonl")
        proof_path=p/".selected-worker-proof"
        if arm=="zig":
            sudo("install","-d","-m0700","-o","1000","-g","1000",proof_path)
            meta=subprocess.check_output(["docker","exec","--user","1000:1000","--workdir",str(p),fixture_id,"sh","-ec","pwd -P; stat -c '%u %a %h %n' . .selected-worker-proof"],text=True)
            (d/"project-identity.txt").write_text(meta)
            assert meta.splitlines()[0]==str(p)
            assert re.fullmatch(r"1000 755 \d+ \.",meta.splitlines()[1])
            assert re.fullmatch(r"1000 700 \d+ \.selected-worker-proof",meta.splitlines()[2])
            assert not exists_priv(proof_path/"selected-worker-raw.receipt")
        run(arm,work,p,d/"coverage",[pair/"xsht","test","--cov","--exact","tests/xsh/basic.xsh::test_pass"],selected=arm=="zig")
        if arm=="zig":
            raw=d/"selected-direct";raw.mkdir(mode=0o700)
            (raw/"selection.json").write_bytes((proof/"selection.json").read_bytes())
            (raw/"direct-work-root").write_text(str(p)+"\n")
            (raw/"overlay").mkdir()
            for name in ("basic.xsh","tooling-test.xsh"):
                shutil.copyfile(reference/"tests/xsh"/name,raw/"overlay"/name)
            if private_copy(proof_path/"selected-worker-raw.receipt",raw/"selected-worker-raw.receipt",mode="600"):
                (raw/"selected-worker-raw.sha256").write_text(sha(raw/"selected-worker-raw.receipt")+"\n")
            # Retain the original proof; list cannot overwrite or write a new one.
            if exists_priv(proof_path/"selected-worker-raw.receipt"):
                sudo("rm","--",proof_path/"selected-worker-raw.receipt")
        run(arm,work,p,d/"list",[pair/"xsht","test","--cov","--list","--exact","tests/xsh/basic.xsh::test_pass"])
        assert not exists_priv(proof_path/"selected-worker-raw.receipt")
        for name in ("basic.xsh","tooling-test.xsh"):
            assert sha(p/"tests/xsh"/name)==selection["fixtures"]["tests/xsh/"+name]["sha256"]

    # Preserve the exact old native counted-child wire control, including its
    # original scoped reader negotiation; both Rust and candidate execute it.
    cidfile=root/"counted-ids.json";cidfile.write_text(json.dumps([selection["counted_original"]])+"\n")
    for arm in ("rust","zig"):
        work=root/"work"/("counted-"+arm);p=work/"project";(p/"tests/xsh").mkdir(parents=True)
        (work/"home").mkdir();(work/"tmp").mkdir()
        path=p/"tests/xsh/coverage-decisions.xsh"
        shutil.copyfile(reference/"tests/xsh/coverage-decisions.xsh",path)
        assert sha(path)==selection["counted_fixture"]["sha256"]
        d=out/"counted"/arm;d.mkdir(parents=True)
        own(work)
        pair=tools/arm;event=work/"events.jsonl"
        run(arm,work,p,d/"native",[pair/"xsht","test","--jobs","1","--keep-temp","--exact-ids-file",cidfile,"--events-jsonl",event])
        private_copy(event,d/"events.jsonl")
        for format in ("legacy","stale-reader","counted-v1"):
            # After the worker exits, only regular files below the exact private
            # fixture tmp tree; no symlink traversal or broad filesystem reads.
            listing=subprocess.check_output(["sudo","find",str(work/"tmp"),"-type","f","-path",f"*/{format}/*.jsonl"],text=True).splitlines()
            (d/(format+".paths")).write_text("\n".join(listing)+"\n")
            if len(listing)==1:
                item=Path(listing[0])
                assert item.is_relative_to(work/"tmp")
                private_copy(item,d/(format+".jsonl"))
        assert sha(path)==selection["counted_fixture"]["sha256"]

    # Exact previous direct counted negotiation/failure script; no live inputs.
    counted_driver=root/"counted-direct.xsh"
    shutil.copyfile(proof/"bpoz291-counted-child-replay.xsh",counted_driver)
    assert sha(counted_driver)==selection["counted_direct_sha256"]
    counted_source=root/"counted-fixture"
    shutil.copytree(source/"apps/zxsh/src/coverage-child-wire-fixture",counted_source)
    work=root/"work"/"counted-direct";work.mkdir();(work/"home").mkdir();(work/"tmp").mkdir()
    own(work)
    d=out/"counted-direct";d.mkdir()
    run("rust",work,work,d/"replay",[tools/"rust/xsh",counted_driver,"--",tools/"zig/zxsh",tools/"rust/xsh",counted_source,work/"receipt",selection["source"],candidate["zxsh"]["sha256"]],timeout=150)
    # Copy only this controlled direct receipt, after exit and regular-file tree validation.
    result=work/"receipt"
    if exists_priv(result):
        sudo("test","!","-L",result);sudo("test","-d",result)
        assert not subprocess.check_output(["sudo","find",str(result),"!","-type","f","!","-type","d","-print","-quit"],text=True).strip()
        sudo("chown","-hR",f"{os.getuid()}:{os.getgid()}",result)
        shutil.copytree(result,d/"receipt")

    # Each negative runs real baseline then candidate with the exact same
    # project path/bytes and fresh controlled output. Opt-in evidence on the
    # candidate negative makes the absence assertion non-vacuous; it still
    # never authorizes admission. No new failure injection hooks.
    for case in selection["negative_cases"]:
        tiny=case.startswith("ordinary-static")
        work,p=make_project(case,tiny=tiny)
        basic=p/"tests/xsh/basic.xsh"
        if case=="same-line":
            basic.write_bytes(b"test test_extra { assert 2 == 2 } "+basic.read_bytes())
        if case=="config":
            (p/"xsht-config.ini").write_text("[coverage]\nexclude=tests/xsh/tooling-test.xsh\n")
        if case=="import":
            basic.write_bytes(b"use helper\n\n"+basic.read_bytes().replace(b"assert 1 == 1",b"assert helper.value() == 1",1))
            (p/"tests/xsh/helper.xsh").write_text("##! Private import control.\n## Returns one.\nexport pure value() -> Int { 1 }\n")
        tmp=work/"tmp"
        if case=="scratch-inside-project": tmp=p/"scratch";tmp.mkdir()
        proof_path=p/".selected-worker-proof";proof_path.mkdir(mode=0o700)
        source_paths=sorted(x for x in p.rglob("*") if x.is_file())
        contents={str(x.relative_to(p)):sha(x) for x in source_paths}
        own(work)
        row=out/"negative"/case;row.mkdir(parents=True)
        (row/"fixture.sha256.json").write_text(json.dumps(contents,indent=2)+"\n")
        test_id="tests/xsh/tiny.xsh::test_tiny" if tiny else "tests/xsh/basic.xsh::test_pass"
        if case=="missing":test_id="tests/xsh/basic.xsh::test_does_not_exist"
        if case=="nonclosed":test_id="tests/xsh/basic.xsh::test_guard_failure_controls_enclosing_loop"
        if case=="nested-child":test_id="tests/xsh/basic.xsh::test_typed_integer_augmented_assignment_keeps_results_and_errors"
        args=["test","--cov","--exact",test_id]
        if case=="api":args.insert(2,"--api")
        if case in ("json","ordinary-static-json"):args=["test","--cov-json",str(p/"coverage.json"),"--exact",test_id]
        if case=="list":args.insert(2,"--list")
        for arm in ("baseline","zig"):
            dest=row/arm;dest.mkdir()
            run(arm,work,p,dest/"cli",[tools/arm/"xsht",*args],selected=arm=="zig",tmp=tmp)
            if exists_priv(proof_path/"selected-worker-raw.receipt"):
                private_copy(proof_path/"selected-worker-raw.receipt",dest/"UNEXPECTED-selected.receipt",mode="600")
                sudo("rm","--",proof_path/"selected-worker-raw.receipt")
            if exists_priv(p/"coverage.json"):
                private_copy(p/"coverage.json",dest/"coverage.json")
                sudo("rm","--",p/"coverage.json")
        for rel,digest in contents.items():assert sha(p/rel)==digest

    check_source();bind_products()
    (out/"collected").write_text("actual immutable products, original and bounded controls, no retries\n")
    sys.exit(0)

# Strict independent admission of retained actual output; no command reruns.
assert (out/"collected").is_file()
def ledger(path,ids):
    events=[json.loads(x) for x in path.read_text().splitlines()]
    assert len(events)==2+2*len(ids) and len({x["run_id"] for x in events})==1
    assert all(x["schema"]==1 for x in events)
    assert [x["event"] for x in events]==["run_started"]+[kind for _ in ids for kind in ("case_started","case_finished")]+["run_finished"]
    assert events[0]["selected"]==ids and events[0]["workers"]==1
    for i,name in enumerate(ids):
        assert events[1+2*i]["case_id"]==name
        assert events[2+2*i]["case_id"]==name and events[2+2*i]["outcome"]=="passed"
    end=events[-1]
    assert end["selected"]==end["completed"]==len(ids) and end["status"]==0
    assert end["counts"]=={"passed":len(ids),"failed":0,"skipped":0,"timed_out":0,"cancelled":0,"not_executed":0}

for arm in ("rust","zig"):
    d=out/"original"/arm
    assert all(load_status(d/name)==0 for name in ("native","coverage","list")),arm
    ledger(d/"events.jsonl",selection["native_original"])
    assert output(d/"list","stdout")==b"tests/xsh/basic.xsh::test_pass\n" and output(d/"list","stderr")==b""
    assert output(d/"coverage","stderr")==b""
    c=out/"counted"/arm
    assert load_status(c/"native")==0
    ledger(c/"events.jsonl",[selection["counted_original"]])
    for form in ("legacy","stale-reader","counted-v1"):
        assert len((c/(form+".paths")).read_text().splitlines())==1
        require_regular(c/(form+".jsonl"))
        assert (c/(form+".jsonl")).stat().st_size>0
r=output(out/"original/rust/coverage","stdout")
z=output(out/"original/zig/coverage","stdout")
r,n=re.subn(rb"(?m)^(tests/xsh/basic\.xsh::test_pass \.\.\. ok) [0-9]+ms$",rb"\1",r)
assert n==1 and r==z
for exact in (
 b"coverage traces complete: 1",b"coverage traces incomplete: 0",b"coverage traces missing: 0",
 b"scope: 2 source files (1 observed)",b"source lines (ast): 1/478 (0.2%)",b"proc entries (ast): 1/46 (2.1%)",
 b"source lines (lines): 0/0 (n/a)",b"proc entries (lines): 0/0 (n/a)",
 b"source lines: 1/478 (0.2%)",b"proc entries: 1/46 (2.1%)",
 b"  tests/xsh/tooling-test.xsh       lines   0.0% procs   0.0%",b"  tests/xsh/basic.xsh              lines   0.4% procs   4.1%",
 b"unavailable source files\n  none",b"test result: ok. 1 passed; 0 failed; 0 skipped"):
    assert exact in z,exact
assert b"API coverage" not in z and b"uncovered standard APIs" not in z
raw=out/"original/zig/selected-direct"
subprocess.run([sys.executable,"-I","-B",str(source/".github/proof/scratch-denominator/validate_selected_product_raw.py"),str(raw),str(source)],check=True)
d=out/"counted-direct"
assert load_status(d/"replay")==0
report=json.loads((d/"receipt/result.json").read_text())
assert report["source"]==selection["source"] and report["candidate_sha256"]==candidate["zxsh"]["sha256"]
assert report["reference_sha256"]==rust["products"]["xsh"][0]
assert isinstance(report["checks"],dict) and len(report["completed"])==len(report["checks"])==10
assert set(report["completed"])==set(report["checks"]) and all(v is True for v in report["checks"].values())
for case in selection["negative_cases"]:
    d=out/"negative"/case;b=d/"baseline/cli";c=d/"zig/cli"
    assert not (d/"zig/UNEXPECTED-selected.receipt").exists(),case
    assert load_status(b)==load_status(c) and output(b,"stdout")==output(c,"stdout") and output(b,"stderr")==output(c,"stderr"),case
    bjson=d/"baseline/coverage.json";cjson=d/"zig/coverage.json"
    assert bjson.exists()==cjson.exists(),case
    if bjson.exists():assert bjson.read_bytes()==cjson.read_bytes(),case
    if case in ("ordinary-static-text","ordinary-static-json","list"):
        assert load_status(c)==0,case
    if case=="ordinary-static-json":assert cjson.is_file()
    if case=="json":assert not cjson.exists()
check_source();bind_products()
(out/"verdict.json").write_text(json.dumps({"source":selection["source"],"native_original":"2/2 per arm","counted_original":"1/1 per arm","counted_direct":10,"external_selected":"raw complete six dispatches; independently validated","same_program_scope":"same original direct full report and list","negative_and_legacy":len(selection["negative_cases"]),"production_claim":False},indent=2)+"\n")
