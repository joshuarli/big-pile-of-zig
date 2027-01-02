"""Synthetic custody/format negative controls only; never executable proof."""
import copy
import importlib.util
import io
import json
import pathlib
import tarfile
import tempfile

here=pathlib.Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("transport",here/"bpoz305-split-transport.py")
assert spec and spec.loader
module=importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
lock=json.loads((here/"bpoz305-scalar-guest.lock.json").read_text())
locksha=module.digest(here/"bpoz305-scalar-guest.lock.json")
arm="A";run=123;head="1"*40;tree="2"*40
files={path:(path+"\n").encode() for path in module.entries_for(arm)}
hashes={tool:module.hashlib.sha256(files[f"products/{arm}/{tool}"]).hexdigest() for tool in module.TOOLS}
product=module.manifest_product(lock,arm,hashes)
record={"schema":module.SCHEMA,"arm":arm,"run":run,"head":head,"controller_tree":tree,
        "lock_sha256":locksha,"fixture":lock["fixture"],"product":product,
        "entries":[{"path":path,"mode":mode,"bytes":len(files[path]),
                    "sha256":module.hashlib.sha256(files[path]).hexdigest()}
                   for path,mode in module.entries_for(arm).items()]}

def encode(manifest=record, contents=files, extra=None):
    out=io.BytesIO()
    with tarfile.open(fileobj=out,mode="w:gz") as tar:
        raw=json.dumps(manifest).encode();info=tarfile.TarInfo("arm.json")
        info.size=len(raw);info.mode=0o644
        tar.addfile(info,io.BytesIO(raw))
        for path,raw in contents.items():
            info=tarfile.TarInfo(path);info.mode=module.entries_for(arm)[path];info.size=len(raw)
            tar.addfile(info,io.BytesIO(raw))
        if extra is not None:
            info=tarfile.TarInfo(extra);info.mode=0o644;info.size=1
            tar.addfile(info,io.BytesIO(b"x"))
    return out.getvalue()

def unpack(raw):
    with tempfile.TemporaryDirectory() as temp:
        dest=pathlib.Path(temp)
        return module.unpack_tar(io.BytesIO(raw),dest,lock,locksha,arm,run,head,tree)

assert unpack(encode())==record
negatives=[]
def refuse(name,raw):
    try:
        unpack(raw)
    except (module.legacy.Hold, KeyError, TypeError, ValueError, FileExistsError):
        negatives.append(name)
    else:
        raise AssertionError(f"accepted {name}")

for key,value in (("arm","B"),("run",124),("head","3"*40),("controller_tree","4"*40),
                  ("lock_sha256","0"*64),("fixture","invalid")):
    bad=copy.deepcopy(record);bad[key]=value
    refuse("wrong-"+key,encode(bad))
bad=copy.deepcopy(record);bad["product"]["A"]["manifest"]["experimental_scalar_compare"]="true"
refuse("wrong-arm-flag",encode(bad))
bad=copy.deepcopy(record);bad["entries"][0]["path"]="../outside"
refuse("path-escape",encode(bad))
bad=copy.deepcopy(record);bad["entries"][1]["path"]=bad["entries"][0]["path"]
refuse("duplicate-manifest-member",encode(bad))
bad=copy.deepcopy(record);bad["entries"][0]["mode"]=0o600
refuse("wrong-mode",encode(bad))
bad=copy.deepcopy(record);bad["entries"][0]["sha256"]="0"*64
refuse("wrong-member-sha",encode(bad))
badfiles=copy.copy(files);badfiles[f"products/{arm}/zxsh"]=b"wrong actual bytes"
refuse("wrong-member-bytes",encode(contents=badfiles))
badfiles=copy.copy(files);badfiles.pop(f"products/{arm}/zxsh")
refuse("missing-member",encode(contents=badfiles))
refuse("extra-member",encode(extra="unexpected"))
refuse("duplicate-tar-member",encode(extra="evidence/build-A.log"))
# An extra arm.json with a different offset must fail (only stream's first real
# manifest may be repeated by tarfile iteration).
refuse("duplicate-tar-manifest",encode(extra="arm.json"))
# Outer API metadata must bind exact current-run/head/branch/name and SHA.
with tempfile.TemporaryDirectory() as temp:
    archive=pathlib.Path(temp)/"synthetic.zip"
    archive.write_bytes(b"synthetic metadata bytes, not an executable")
    meta={"name":f"bpoz305-split-{arm}-product","expired":False,"id":1,
          "size_in_bytes":archive.stat().st_size,"digest":"sha256:"+module.digest(archive),
          "workflow_run":{"id":run,"head_sha":head,"head_branch":module.BRANCH}}
    module.check_archive_meta(archive,meta,arm,run,head)
    for name,field,value in (
        ("other-artifact-name","name","other"),("expired","expired",True),
        ("bad-digest","digest","sha256:"+"0"*64),("bad-size","size_in_bytes",1),
        ("invalid-id","id",0)):
        bad=copy.deepcopy(meta);bad[field]=value
        try:
            module.check_archive_meta(archive,bad,arm,run,head)
        except module.legacy.Hold:
            negatives.append(name)
        else:
            raise AssertionError(f"accepted {name}")
    for field,value in (("id",run+1),("head_sha","3"*40),("head_branch","another")):
        bad=copy.deepcopy(meta);bad["workflow_run"][field]=value
        try:
            module.check_archive_meta(archive,bad,arm,run,head)
        except module.legacy.Hold:
            negatives.append("stale-"+field)
        else:
            raise AssertionError("accepted stale run source")
print(f"2 synthetic transport positives and {len(negatives)} negative controls passed; no product executed")
