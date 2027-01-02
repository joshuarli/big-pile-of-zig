#!/usr/bin/env python3
"""Proof-only isolated replay of the real inventory-ci caller; no build/native suite."""
import argparse
import copy
import datetime
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import zipfile

def require(value, reason):
    if not value:
        raise RuntimeError(reason)

def sha(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()

def git(checkout, *args):
    return subprocess.check_output(["git","-C",str(checkout),*args], text=True).strip()

def read(path):
    return json.loads(path.read_text())

def snapshot(path):
    meta=path.stat(follow_symlinks=False)
    require(stat.S_ISREG(meta.st_mode),f"not regular: {path.name}")
    return {"sha256":sha(path),"ino":meta.st_ino,"mode":stat.S_IMODE(meta.st_mode),
            "mtime_ns":meta.st_mtime_ns,"uid":meta.st_uid,"gid":meta.st_gid}

def archive(scope, path, destination=None):
    require(path.stat().st_size==scope["archive"]["size"] and sha(path)==scope["archive"]["sha256"],"archive identity")
    result={}
    with zipfile.ZipFile(path) as package:
        members=package.infolist()
        require(len(members)==len(scope["members"]) and set(m.filename for m in members)==set(scope["members"]),"archive member set")
        for item in members:
            expected=scope["members"][item.filename]
            require(item.file_size==expected["size"] and not item.is_dir() and
                    not stat.S_ISLNK(item.external_attr >> 16),"archive member metadata")
            digest=hashlib.sha256()
            output=None if destination is None else (destination/expected["name"]).open("xb")
            try:
                with package.open(item) as source:
                    for chunk in iter(lambda:source.read(1024*1024),b""):
                        digest.update(chunk)
                        if output is not None: output.write(chunk)
            finally:
                if output is not None: output.close()
            require(digest.hexdigest()==expected["sha256"],"archive member digest "+item.filename)
            result[expected["name"]]={"size":item.file_size,"sha256":digest.hexdigest()}
    return result

def exact(scope, checkout):
    require(git(checkout,"rev-parse","HEAD")==scope["head"]["sha"] and
            git(checkout,"rev-parse","HEAD^{tree}")==scope["head"]["tree"],"checkout identity")
    require(not git(checkout,"status","--porcelain","--untracked-files=all"),"checkout not clean")
    require(git(checkout,"rev-parse",scope["base"]["sha"]+"^{tree}")==scope["base"]["tree"],"base tree mismatch")
    paths=set(git(checkout,"diff-tree","--no-commit-id","-r","--name-only",scope["base"]["sha"],scope["head"]["sha"]).splitlines())
    require(paths==set(scope["changed"]),"source leaf scope mismatch")
    for path, item in scope["changed"].items():
        require(git(checkout,"ls-tree","HEAD","--",path)==f'{item["mode"]} blob {item["blob"]}\t{path}',"source leaf mismatch "+path)

def checked(args, stdout, stderr, env):
    with stdout.open("xb") as out,stderr.open("xb") as err:
        observed=subprocess.run([str(x) for x in args],stdout=out,stderr=err,env=env)
    require(observed.returncode==0,f"actual command exited {observed.returncode}; preserved logs")

def full(options,scope):
    require(scope["ready"] is True and scope["head"]["sha"] is not None,"unreviewed source scope")
    require(scope["strict_release_qualified"] is False and scope["canonical_promoted"] is False and scope["merge_authorized"] is False,"unexpected authority")
    require(os.environ.get("GITHUB_ACTIONS")=="true" and os.environ.get("RUNNER_ENVIRONMENT")=="github-hosted","authorized disposable hosted executor required")
    require(os.uname().sysname=="Linux" and os.uname().machine=="x86_64" and os.getuid()!=0,"native hosted AMD64 required")
    co=options.checkout.resolve()
    exe=options.runtime.resolve()
    evidence=options.evidence.resolve()
    root=Path("/srv/bpoz344-inventory-replay")
    require(not root.exists(),"existing replay root (do not overwrite)")
    require(not evidence.exists() and evidence.is_absolute() and not evidence.is_relative_to(co),"private new evidence directory required")
    require(sha(exe)==scope["runtime"]["sha256"],"independent runtime hash")
    require(subprocess.check_output([str(exe),"--version"],text=True).strip()==f'xsh 0.0.1 ({scope["runtime"]["revision"]})',"independent runtime revision")
    exact(scope,co)
    meta,run=read(options.metadata),read(options.run_metadata)
    a=scope["archive"]
    require(meta["id"]==a["id"] and meta["name"]==a["name"] and meta["digest"]=="sha256:"+a["sha256"] and
            meta["workflow_run"]["id"]==a["run"] and meta["workflow_run"]["head_sha"]==a["run_head"],"official artifact metadata identity")
    require(run["id"]==a["run"] and run["head_sha"]==a["run_head"] and run["repository"]["full_name"]==a["repo"],"official run metadata identity")
    evidence.mkdir()
    for path,name in ((options.metadata,"artifact-metadata.json"),(options.run_metadata,"run-metadata.json"),(options.scope,"scope.json")):
        shutil.copyfile(path,evidence/name)
    runs=evidence/"runs"
    first=runs/"zxsh-reference-first"
    first.mkdir(parents=True)
    observed_archive=archive(scope,options.archive,first)
    triplet={name:observed_archive[name]["sha256"] for name in ("xsh","xsht","xsh-test-helper")}
    require((first/"sha256").read_text()=="".join(f"{triplet[name]}  {name}\n" for name in ("xsh","xsht","xsh-test-helper")),"archive hash-list mismatch")
    (evidence/"archive-members.json").write_text(json.dumps(observed_archive,indent=2)+"\n")
    pin=scope["source"]["revision"]
    comp=Path("apps/zxsh/compat")
    inv=comp/"inventory"/"linux-x86-64-musl"/pin
    ratchet=comp/"progress"/"linux-x86-64-musl"/pin/"passing.txt"
    canonical=scope["canonical"]
    paths={
        inv/"tests.tsv":canonical["tests_blob"],inv/"reference.json":canonical["reference_blob"],ratchet:canonical["passing_blob"],
        comp/"pins.json":canonical["pins_blob"],comp/"candidate.json":canonical["candidate_blob"]
    }
    before={}
    for path,blob in paths.items():
        require(git(co,"rev-parse",f"HEAD:{path}")==blob and git(co,"hash-object",str(path))==blob,"canonical source input "+str(path))
        before[str(path)]=snapshot(co/path)
    require(before[str(inv/"tests.tsv")]["sha256"]==canonical["tests_sha256"] and
            before[str(inv/"reference.json")]["sha256"]==canonical["reference_sha256"] and
            before[str(ratchet)]["sha256"]==canonical["passing_sha256"],"canonical byte identity")
    target=evidence/"adoption-copy"
    legacy=evidence/"legacy-copy"
    for repo in (target,legacy):
        for path in paths:
            out=repo/path; out.parent.mkdir(parents=True,exist_ok=True); shutil.copy2(co/path,out)
    for path,blob in (("scripts/zxsh-inventory.py",scope["legacy"]["inventory_blob"]),
                      ("scripts/zxsh_native.py",scope["legacy"]["native_blob"])):
        require(git(co,"hash-object",path)==blob,"legacy Python oracle changed")
        out=legacy/path; out.parent.mkdir(parents=True,exist_ok=True); shutil.copy2(co/path,out)
    target_before={str(path):snapshot(target/path) for path in paths}
    origin=read(co/inv/"reference.json")
    # Existing inventory-ci performs only exact reference checkout/restore,
    # live pinned-image metadata probes, list-json and private adoption.
    # Keep its git config in this job's private file; never write global config.
    env=os.environ.copy()
    env["GIT_CONFIG_GLOBAL"]=str(evidence/"gitconfig")
    (evidence/"gitconfig").touch()
    checked([exe,co/"scripts/zxsh-reference.xsh","inventory-ci",target,root,runs],
            evidence/"actual-caller.stdout",evidence/"actual-caller.stderr",env)
    products=root/"xsh/target/x86_64-unknown-linux-musl/verification"
    require(git(root/"xsh","rev-parse","HEAD")==pin and git(root/"xsh","rev-parse","HEAD^{tree}")==scope["source"]["tree"] and
            not git(root/"xsh","status","--porcelain","--untracked-files=no"),"actual restored reference tree")
    require(all(sha(products/name)==digest for name,digest in triplet.items()) and
            sha(root/"first.jsonl")==observed_archive["first.jsonl"]["sha256"],"actual restored product/events bytes")
    provenance=root/"first.provenance.json"
    shutil.copyfile(provenance,evidence/"actual-generated-provenance.json")
    description=read(provenance)
    # The legacy caller reconstructs provenance at replay time; it does not
    # establish an additional historical build/run. Bind stable image/toolchain
    # fields and permit only the actual driver path/date substitutions.
    wanted=copy.deepcopy(origin["provenance"])
    wanted["build"]["date"]=datetime.datetime.fromtimestamp((root/"first.jsonl").stat().st_mtime,datetime.timezone.utc).strftime("%Y-%m-%d")
    wanted["build"]["directory"]=f"{root}/xsh"
    wanted["build"]["script"]="scripts/zxsh-reference.xsh build"
    wanted["environment"]["native_run"]["command"]=f"TMPDIR={root}/scratch ./target/x86_64-unknown-linux-musl/verification/xsht test --events-jsonl EVENTS"
    wanted["environment"]["native_run"]["script"]="scripts/zxsh-reference.xsh run"
    wanted["environment"]["native_run"]["tmpdir"]=f"{root}/scratch"
    require(description==wanted,"live replay provenance differs beyond exact path/date producer fields")
    # Same actual event bytes, same products, same generated real provenance.
    checked(["python3","-I",legacy/"scripts/zxsh-inventory.py","--target",pin,"--xsht",products/"xsht",
             "--linux-events",root/"first.jsonl","--reference-provenance",provenance],
            evidence/"legacy-oracle.stdout",evidence/"legacy-oracle.stderr",env)
    actual=target/inv
    oracle=legacy/inv
    require((actual/"tests.tsv").read_bytes()==(oracle/"tests.tsv").read_bytes()==(co/inv/"tests.tsv").read_bytes(),"complete TSV byte difference")
    require((actual/"reference.json").read_bytes()==(oracle/"reference.json").read_bytes(),"actual caller vs legacy receipt byte difference")
    observed=read(actual/"reference.json")
    require(observed["provenance"]==description and observed["events_sha256"]==observed_archive["first.jsonl"]["sha256"] and
            observed["selected"]==canonical["selected"] and observed["counts"]==canonical["counts"] and
            observed["tests_sha256"]==canonical["tests_sha256"],"receipt identities/outcomes")
    require(all(observed[key.replace("-","_")+"_sha256"]==digest for key,digest in triplet.items()),"receipt product triplet")
    target_after={str(path):snapshot(target/path) for path in paths}
    for path in paths:
        if path!=inv/"reference.json": require(target_after[str(path)]==target_before[str(path)],"private target immutable file changed "+str(path))
    old_ref=target_before[str(inv/"reference.json")]
    new_ref=target_after[str(inv/"reference.json")]
    require(old_ref["ino"]!=new_ref["ino"] and old_ref["mode"]==new_ref["mode"] and
            old_ref["uid"]==new_ref["uid"] and old_ref["gid"]==new_ref["gid"],"atomic same-owner/mode private receipt replacement")
    require(set(p.name for p in actual.iterdir())=={"tests.tsv","reference.json"},"unexpected private adoption files")
    require(all(snapshot(co/path)==before[str(path)] for path in paths),"canonical source metadata changed")
    exact(scope,co)
    require(sha(root/"first.jsonl")==observed_archive["first.jsonl"]["sha256"] and
            all(sha(products/name)==digest for name,digest in triplet.items()),"inputs changed during replay")
    result={"schema":"bpoz.344.archived-caller-proof.v1","disposition":"actual-archived-inventory-caller-pass","scope_sha256":sha(options.scope),
            "archive":a,"archive_members":observed_archive,"source":scope["source"],"candidate":scope["head"],
            "selected":canonical["selected"],"counts":canonical["counts"],"protected_preserved":canonical["protected"],
            "actual_and_legacy_receipt_sha256":sha(actual/"reference.json"),"actual_and_legacy_tests_sha256":sha(actual/"tests.tsv"),
            "actual_provenance_sha256":sha(provenance),"private_before":target_before,"private_after":target_after,"canonical_unchanged":True,
            "native_suite_ran":False,"historical_provenance_note":"Authenticated archived products/events; live pinned-image metadata and replay date, not a newly executed historical run.",
            "canonical_promoted":False,"strict_release_qualified":False,"merge_authorized":False}
    (evidence/"verdict.json").write_text(json.dumps(result,indent=2)+"\n")
    print(json.dumps({k:v for k,v in result.items() if k not in ("private_before","private_after","archive_members")},indent=2))

parser=argparse.ArgumentParser()
parser.add_argument("scope",type=Path)
parser.add_argument("archive",type=Path)
parser.add_argument("--archive-check",action="store_true")
parser.add_argument("--checkout",type=Path)
parser.add_argument("--runtime",type=Path)
parser.add_argument("--metadata",type=Path)
parser.add_argument("--run-metadata",type=Path)
parser.add_argument("--evidence",type=Path)
options=parser.parse_args()
scope=read(options.scope)
if options.archive_check:
    print(json.dumps({"disposition":"archive-bytes-only-no-execution","members":archive(scope,options.archive)},indent=2))
else:
    require(all(getattr(options,key) is not None for key in ("checkout","runtime","metadata","run_metadata","evidence")),"missing proof inputs")
    full(options,scope)
