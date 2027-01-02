"""Immutable one-arm native build custody. No timing or source execution in transport."""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import re
import shutil
import tarfile
import tempfile
import zipfile

HERE = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location("guest", HERE / "bpoz305-scalar-guest.py")
assert SPEC is not None and SPEC.loader is not None
guest = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(guest)
legacy = guest.legacy
SCHEMA = "bpoz305-split-arm-v1"
BRANCH = "proof/bpoz305-observation-free-split-guest-native"
TOOLS = legacy.TOOLS
MAX_MEMBER = 256 * 1024 * 1024


def need(value, why):
    legacy.require(value, why, "HOLD_INFRASTRUCTURE")


def digest(path):
    return legacy.digest(path)


def checksum(value):
    return isinstance(value, str) and re.fullmatch("[0-9a-f]{64}", value) is not None


def entries_for(arm):
    paths = {f"products/{arm}/{tool}": 0o755 for tool in TOOLS}
    paths.update({f"evidence/build-{arm}.{ext}": 0o644 for ext in ("identity", "argv", "log", "sha256")})
    paths.update({f"evidence/elf-{arm}-{tool}.json": 0o644 for tool in TOOLS})
    paths[f"evidence/version-{arm}.stdout"] = 0o644
    paths[f"evidence/producer-{arm}-products.json"] = 0o644
    return paths


def revision(lock, arm):
    return lock["baseline" if arm == "A" else "candidate"]


def manifest_product(lock, arm, hashes):
    rev = revision(lock, arm)
    return {arm: {"name": guest.ARMS[arm], "manifest": {
        "source": rev["source"], "tree": rev["tree"], "optimize": "ReleaseFast",
        "target": "x86_64-linux-musl",
        "experimental_scalar_compare": {"A":"absent","B":"false","C":"true"}[arm],
        "sha256": hashes,
    }}}


def build_checks(root, arm, known):
    rows = (root/"evidence"/f"build-{arm}.sha256").read_text().splitlines()
    expected = {str(root/"products"/arm/tool): sha for tool, sha in known.items()}
    pairs = [line.split() for line in rows]
    need(len(pairs) == len(expected) and all(len(x)==2 for x in pairs), "invalid build checksum receipt")
    need({path: sha for sha,path in pairs} == expected, "build checksum receipt disagrees with artifact bytes")
    message = (root/"evidence"/f"build-{arm}.log").read_text()
    summary = re.findall(r"^Build Summary: (\d+)/(\d+) steps succeeded$", message, re.M)
    need(len(summary)==1 and summary[0][0]==summary[0][1] and int(summary[0][0])>0,
         "no complete successful compiler summary")
    need("install success" in message, "no completed install receipt")


def make_package(root, lockpath, arm, out, run, head, tree):
    lock=json.loads(lockpath.read_text())
    guest.proof_product(root,root/"evidence",lock,[arm])
    product=lock["arms"]
    hashes=product[arm]["manifest"]["sha256"]
    need(product==manifest_product(lock,arm,hashes), "producer manifest identity inconsistency")
    build_checks(root,arm,hashes)
    need((root/"evidence"/f"version-{arm}.stdout").read_text() ==
         f"xsh 0.0.1 ({revision(lock,arm)['source']})\n", "producer version mismatch")
    (root/"evidence"/f"producer-{arm}-products.json").write_text(json.dumps(product,sort_keys=True,indent=2)+"\n")
    entries=[]
    for rel,mode in sorted(entries_for(arm).items()):
        p=root/rel
        need(p.is_file() and not p.is_symlink() and 0<p.stat().st_size<=MAX_MEMBER, f"missing/nonregular producer member {rel}")
        entries.append({"path":rel,"mode":mode,"bytes":p.stat().st_size,"sha256":digest(p)})
    bound = {"schema":SCHEMA,"arm":arm,"run":run,"head":head,"controller_tree":tree,
             "lock_sha256":digest(lockpath),"fixture":lock["fixture"],"product":product,"entries":entries}
    out.mkdir(parents=True)
    name=f"{arm}.tar.gz"
    with tarfile.open(out/name,"w:gz") as tar:
        raw=(json.dumps(bound,indent=2,sort_keys=True)+"\n").encode()
        info=tarfile.TarInfo("arm.json")
        info.mode=0o644;info.size=len(raw)
        tar.addfile(info,io.BytesIO(raw))
        for entry in entries:
            p=root/entry["path"]
            info=tarfile.TarInfo(entry["path"])
            info.mode=entry["mode"];info.size=entry["bytes"]
            with p.open("rb") as st:
                tar.addfile(info,st)
    (out/(name+".sha256")).write_text(f"{digest(out/name)}  {name}\n")


def check_manifest(record, lock, locksha, arm, run, head, tree):
    need(set(record)=={"schema","arm","run","head","controller_tree","lock_sha256","fixture","product","entries"},
         "unknown/missing producer manifest fields")
    need(record["schema"]==SCHEMA and record["arm"]==arm and record["run"]==run and record["head"]==head and
         record["controller_tree"]==tree and record["lock_sha256"]==locksha and record["fixture"]==lock["fixture"],
         "producer source/fixture/run/lock identity changed")
    product=record["product"]
    need(isinstance(product,dict) and set(product)=={arm}, "producer arm mismatch")
    hashes=product[arm]["manifest"]["sha256"]
    need(set(hashes)==set(TOOLS) and all(checksum(v) for v in hashes.values()) and
         product==manifest_product(lock,arm,hashes), "producer exact product manifest mismatch")
    entries=record["entries"]
    need(isinstance(entries,list) and len(entries)==len(entries_for(arm)), "incomplete manifest member count")
    bypath={}
    for entry in entries:
        need(set(entry)=={"path","mode","bytes","sha256"} and entry["path"] not in bypath and
             entry["path"] in entries_for(arm) and entry["mode"]==entries_for(arm)[entry["path"]] and
             type(entry["bytes"]) is int and 0<entry["bytes"]<=MAX_MEMBER and checksum(entry["sha256"]),
             "unsafe or duplicate manifest member")
        bypath[entry["path"]]=entry
    need(set(bypath)==set(entries_for(arm)), "wrong producer member inventory")
    need(all(bypath[f"products/{arm}/{tool}"]["sha256"]==sha for tool,sha in hashes.items()),
         "producer product digest/entry disagreement")
    return bypath


def unpack_tar(stream, root, lock, locksha, arm, run, head, tree):
    with tarfile.open(fileobj=stream,mode="r|gz") as t:
        first=t.next()
        need(first is not None and first.name=="arm.json" and first.isfile() and
             first.mode==0o644 and 0<first.size<=65536, "missing exact first producer manifest")
        record=json.load(t.extractfile(first))
        entries=check_manifest(record,lock,locksha,arm,run,head,tree)
        seen=set()
        for member in t:
            # tarfile streaming iteration may yield the first member once more.
            if member.name=="arm.json" and member.offset==first.offset:
                continue
            need(member.name in entries and member.name not in seen and member.isfile(),"unexpected/duplicate/nonregular archive member")
            want=entries[member.name]
            need((member.size,member.mode)==(want["bytes"],want["mode"]), "producer tar member size/mode drift")
            dest=root/member.name
            dest.parent.mkdir(parents=True,exist_ok=True)
            with t.extractfile(member) as data,dest.open("xb") as out:
                shutil.copyfileobj(data,out)
            dest.chmod(member.mode)
            need(digest(dest)==want["sha256"],f"producer member digest: {member.name}")
            seen.add(member.name)
        need(seen==set(entries),"incomplete producer tar")
    return record


def check_archive_meta(archive, meta, arm, run, head):
    workflow=meta["workflow_run"]
    need(meta["name"]==f"bpoz305-split-{arm}-product" and not meta["expired"] and
         workflow["id"]==run and workflow["head_sha"]==head and workflow["head_branch"]==BRANCH and
         type(meta["id"]) is int and meta["id"]>0, "artifact is not from current exact proof run")
    need(meta["digest"].startswith("sha256:") and checksum(meta["digest"][7:]) and
         archive.stat().st_size==meta["size_in_bytes"] and digest(archive)==meta["digest"][7:],
         "immutable service artifact bytes differ")


def admit_package(root, lockpath, arm, archive, meta_path, run, head, tree):
    lock=json.loads(lockpath.read_text())
    meta=json.loads(meta_path.read_text())
    check_archive_meta(archive,meta,arm,run,head)
    name=f"{arm}.tar.gz"
    with zipfile.ZipFile(archive) as z:
        need(set(z.namelist())=={name,name+".sha256"} and len(z.namelist())==2 and z.testzip() is None,
             "unexpected/corrupt outer producer ZIP")
        need(z.getinfo(name).file_size<=3*MAX_MEMBER and z.getinfo(name+".sha256").file_size<256,
             "invalid producer archive sizes")
        receipt=z.read(name+".sha256").decode().split()
        need(len(receipt)==2 and checksum(receipt[0]) and receipt[1]==name,"invalid producer tar checksum")
        with z.open(name) as st:
            need(hashlib.file_digest(st,"sha256").hexdigest()==receipt[0],"producer tar digest changed")
        with z.open(name) as st:
            record=unpack_tar(st,root,lock,digest(lockpath),arm,run,head,tree)
    product=record["product"]
    need(json.loads((root/"evidence"/f"producer-{arm}-products.json").read_text())==product,
         "producer product receipt disagrees with manifest")
    build_checks(root,arm,product[arm]["manifest"]["sha256"])
    legacy.save(root/"evidence"/f"producer-{arm}-custody.json",
                {"artifact":meta,"inner_sha256":receipt[0],"manifest":record})
    # Full ELF/version/flags/product re-admission remains in guest.proof_product
    # just before the single consumer measurement, inside its native fixture.


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("mode",choices=("produce","admit"))
    parser.add_argument("root",type=Path)
    parser.add_argument("lock",type=Path)
    parser.add_argument("arm",choices=tuple(guest.ARMS))
    parser.add_argument("run",type=int)
    parser.add_argument("head")
    parser.add_argument("tree")
    parser.add_argument("archive_or_output",type=Path)
    parser.add_argument("metadata",type=Path,nargs="?")
    args=parser.parse_args()
    need(re.fullmatch("[0-9a-f]{40}",args.head) and re.fullmatch("[0-9a-f]{40}",args.tree),
         "invalid controller git identity")
    if args.mode=="produce":
        need(args.metadata is None,"unexpected producer metadata")
        make_package(args.root.resolve(),args.lock.resolve(),args.arm,args.archive_or_output,
                     args.run,args.head,args.tree)
    else:
        need(args.metadata is not None,"missing exact API artifact metadata")
        admit_package(args.root.resolve(),args.lock.resolve(),args.arm,args.archive_or_output,args.metadata,
                      args.run,args.head,args.tree)


if __name__=="__main__":
    main()
