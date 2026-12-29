"""Three remaining exact native witnesses, using restored immutable core product."""
from __future__ import annotations
import hashlib, importlib.util, json, os
from pathlib import Path
import subprocess, sys

SOURCE = "8a535ee5fe08b045a84d6b8a999ce2c0fdceb519"
TREE = "6353c5978e379b8794eca718a73598ce910bb556"
REFERENCE = "b29303014216eda9e3ec3625f37d1b89d9003c34"
PRODUCTS = {"zxsh":"b637de2f13820a5cd8e473210438a65f5237631b189b0bfa013dab5982437912",
            "zxsht":"b4b63947755430308687eda16fcf2f65659809828afd85470ff00aeb7fcc0362",
            "xsh-test-helper":"d1a30589333f1a96185c0fc89a20f407fe3c806ed07c736e5e3ac038c93ecf63"}
REF_HASHES = {"xsh":"f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc",
              "xsht":"31195b588f95abbe7d0a9678a82fcfe165e9e5ca032b5eac3f4054b7f39a0b6c",
              "xsh-test-helper":"dae281e5b2e8028673de55191186ac8995d98ffb05a71364546f5fe786bc24c1"}
GAPS = {
    "tests/xsh/coverage-decisions.xsh::test_nested_coverage_counted_wire_requires_reader_opt_in":
        {"blob":"3a6ddcb2bb7301846d753f47aa7503849cf73fcc","canonical":"differ","final600":"unsupported","owner":"counted child wire/source-site plan (experimental prior leaf only)"},
    "tests/xsh/in-place-error-parity.xsh::test_method_failure_in_enclosing_expressions":
        {"blob":"8814933fc84f44b9e366e00de9605b21ce5969bd","canonical":"unsupported","final600":"differ","owner":"default lowering/call-path boundary, design only, needs assigned implementation"},
    "tests/xsh/tooling-test.xsh::test_runner_cov_exact_prints_coverage_sections":
        {"blob":"43a77977a930a5a3e3eca3c953a547d2acfbf1d8","canonical":"unsupported","final600":"differ","owner":"experimental_release_sol scratch/relative TMPDIR integration; isolation may not reproduce full-file sibling scratch"},
}


def require(ok, why):
    if not ok: raise ValueError(why)


def sha(data): return hashlib.sha256(data).hexdigest()


def digest(path):
    with path.open("rb") as f: return hashlib.file_digest(f,"sha256").hexdigest()


def blob(data):
    return hashlib.sha1(b"blob "+str(len(data)).encode()+b"\0"+data,usedforsecurity=False).hexdigest()


def git(path,*args): return subprocess.check_output(["git","-C",str(path),*args],text=True).strip()


def obs(o):
    return {"termination": None if o.termination is None else [o.termination.kind,o.termination.value],
            "stdout_hex":o.stdout.hex(),"stderr_hex":o.stderr.hex(),"problems":list(o.problems),
            "watchdog_only":o.watchdog_only,"runner_pid":o.runner_pid}


def events(path):
    return [json.loads(l) for l in path.read_text().splitlines()] if path.is_file() else []


def exact_pass(o,rows,id):
    return (o["termination"]==["exit",0] and not o["problems"] and not o["watchdog_only"]
            and [(r.get("case_id"),r.get("outcome")) for r in rows if r.get("event")=="case_finished"]==[(id,"passed")]
            and not any(r.get("event")=="file_rejected" for r in rows))


def main():
    checkout,oracle,out=map(Path,sys.argv[1:])
    require(git(checkout,"rev-parse","HEAD")==SOURCE and git(checkout,"rev-parse","HEAD^{tree}")==TREE,"source")
    require(not git(checkout,"status","--porcelain","--untracked-files=all"),"dirty source")
    require(git(oracle,"rev-parse","HEAD")==REFERENCE,"reference revision")
    bin=checkout/"zig-out/bin"; ref=oracle/"target/x86_64-unknown-linux-musl/verification"
    require({n:digest(bin/n) for n in PRODUCTS}==PRODUCTS,"candidate bytes")
    require({n:digest(ref/n) for n in REF_HASHES}==REF_HASHES,"reference bytes")
    protected=checkout/"apps/zxsh/compat/progress/linux-x86-64-musl"/REFERENCE/"passing.txt"
    protected_bytes=protected.read_bytes()
    require(blob(protected_bytes)=="12fca8a70d785302b1a3e73bf742afc3f8c3f9ae","protected inventory")
    protected_ids={r for r in protected_bytes.decode().splitlines() if r and not r.startswith("#")}
    require(len(protected_ids)==17774 and not (set(GAPS)&protected_ids),"known gap identities changed")
    inventory=checkout/"apps/zxsh/compat/inventory/linux-x86-64-musl"/REFERENCE/"tests.tsv"
    require(blob(inventory.read_bytes())=="591834f76a56640ff6cf6a6f50c30cb811718e71","test inventory")
    recorded={r.split("\t",1)[0]:r.split("\t",1)[1] for r in inventory.read_text().splitlines()[1:]}
    require(len(recorded)==18939 and all(recorded[id]=="passed" for id in GAPS),"reference outcome inventory")
    spec=importlib.util.spec_from_file_location("zxsh_parity_remaining",checkout/"scripts/zxsh-parity.py")
    require(spec is not None and spec.loader is not None,"parity module")
    parity=importlib.util.module_from_spec(spec); sys.modules[spec.name]=parity; spec.loader.exec_module(parity)
    parity.XSH_REPO=oracle; os.environ["XSH_REPO"]=str(oracle)
    tree=parity.TargetTree.at(REFERENCE)
    run=parity.new_native_run_dir(None,parity.LINUX)
    tools=parity.native_tools(bin/"zxsht",run/"tools")
    rows=[]
    original=parity.observe_tool
    for i,(id,prior) in enumerate(GAPS.items()):
        path=id.partition("::")[0]; base=parity.native_file_dir(run,path,f"case-{i}")
        base.mkdir(); response={}; raw=[]; errors=[]
        require(blob(tree.read(path))==prior["blob"],f"changed original source: {path}")
        files=tree.native_files(path)
        manifest={}
        for rel,content in files.items():
            if isinstance(content,bytes): manifest[rel]={"sha256":sha(content),"blob":blob(content)}
            elif isinstance(content,parity.Executable): manifest[rel]={"executable":True,"sha256":sha(content.data),"blob":blob(content.data)}
            else: manifest[rel]={"kind":type(content).__name__,"target":getattr(content,"target",None)}
        def record(*args,**kwargs):
            observed=original(*args,**kwargs)
            raw.append({"argv":list(args[1]),"observation":obs(observed)})
            return observed
        parity.observe_tool=record
        try:
            response=parity.witness_file_verdicts(ref/"xsht",tools,path,[parity.Witness(id)],files,base,os.environ)
        except (OSError,ValueError,subprocess.CalledProcessError) as error:
            errors.append(str(error))
        finally: parity.observe_tool=original
        ev=events(base/"events.jsonl"); rev=events(base/"reference-events.jsonl")
        reference_ok=len(raw)==2 and exact_pass(raw[1]["observation"],rev,id)
        v=response.get(id)
        candidate_ok=(len(raw)==2 and v=="match" and set(response)=={id} and exact_pass(raw[0]["observation"],ev,id))
        captures=[]
        tmp=base/"work"/"tmp"
        if tmp.is_dir():
            for file in sorted(tmp.rglob("zxsh-invocations.json")):
                require(not file.is_symlink() and file.resolve().is_relative_to(tmp.resolve()),"unsafe evidence path")
                d=file.read_bytes()
                require(len(d)<=16*1024*1024,"oversized witness capture")
                captures.append({"path":file.relative_to(tmp).as_posix(),"sha256":sha(d),"raw_hex":d.hex()})
        row={"id":id,"prior":prior,"actual_verdicts":response,"reference_passed":reference_ok,"candidate_passed":candidate_ok,
             "raw_observations":raw,"candidate_events":ev,"reference_events":rev,"staged_sources":manifest,
             "nested_captures":captures,"errors":errors,"scope":"exact selected original ID; isolated pass cannot prove prior full-file sibling-scratch regression fixed"}
        rows.append(row)
        (out/"remaining-three.json").write_text(json.dumps(rows,indent=2)+"\n")
        print(f"{id}: {v}; Rust pass={reference_ok}; errors={errors}",flush=True)
    require({n:digest(bin/n) for n in PRODUCTS}==PRODUCTS,"candidate mutated")
    require({n:digest(ref/n) for n in REF_HASHES}==REF_HASHES,"reference mutated")
    require(not git(checkout,"status","--porcelain","--untracked-files=all"),"dirty candidate")
    summary={"schema":1,"source":SOURCE,"tree":TREE,"reference":REFERENCE,"product_hashes":PRODUCTS,
             "protected_count_unchanged":len(protected_ids),"exact_original_ids":list(GAPS),
             "all_reference_passed":len(rows)==3 and all(r["reference_passed"] for r in rows),
             "all_candidate_passed":len(rows)==3 and all(r["candidate_passed"] for r in rows),
             "verdicts":{r["id"]:r["actual_verdicts"] for r in rows},
             "scope":"three exact selected native IDs; unchanged full native/ratchet held, no source changes, no waiver"}
    (out/"remaining-three-summary.json").write_text(json.dumps(summary,indent=2)+"\n")
    return 0 if summary["all_reference_passed"] and summary["all_candidate_passed"] else 1


if __name__=="__main__":
    raise SystemExit(main())
