#!/usr/bin/env python3
"""Narrow live Docker and native capability checks; never the full gate."""
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import subprocess
import sys
import tarfile
import tempfile

def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f,"sha256").hexdigest()

def invoke(argv, env=None):
    p=subprocess.run([str(x) for x in argv],env=env,capture_output=True,text=True,check=False,timeout=120)
    if p.returncode!=0:
        print(json.dumps({"args":list(map(str,argv)),"rc":p.returncode,"out":p.stdout,"err":p.stderr}))
        raise RuntimeError("unexpected command failure")
    return {"rc":p.returncode,"out":p.stdout,"err":p.stderr}

def inspect(tag):
    return json.loads(invoke(["docker","image","inspect",tag])["out"])[0]

def archive_identity(tar,tag):
    with tarfile.open(tar,"r") as archive:
        manifests=json.load(archive.extractfile("manifest.json"))
        selected=[x for x in manifests if tag in (x.get("RepoTags") or [])]
        assert len(selected)==1,selected
        manifest=selected[0]
        config=archive.extractfile(manifest["Config"]).read()
        obj=json.loads(config)
        layers=obj["rootfs"]["diff_ids"]
        assert layers and len(layers)==len(manifest["Layers"])
        return {"config":"sha256:"+hashlib.sha256(config).hexdigest(),"rootfs":layers,
                "manifest_config_path":manifest["Config"],"layer_members":manifest["Layers"]}

def live():
    proof=Path(sys.argv[2]).resolve()
    supplied=Path(sys.argv[3]).resolve()
    expected=sys.argv[4]
    arch=sys.argv[5]
    rows=[]
    products=(("bootstrap",proof/"bootstrap"),("native",proof/"native"))
    source_tag="bpoz-linux-qualification:"+arch
    cache_before=digest(supplied)
    original=archive_identity(supplied,source_tag)
    print(json.dumps({"source_cache_sha":cache_before,"source_archive":original,"expected_docker_id":expected}),flush=True)
    # The bootstrap is a published, separately acquired Rust XSH, before any
    # container or ZXSH source build. No fallback to Python if this fails.
    env={**os.environ,"QUALIFICATION_IMAGE_TAR":str(supplied)}
    result=invoke([products[0][1],proof/"qualification_image.xsh","load"],env)
    source=inspect(source_tag)
    assert source["Id"]==expected
    assert source["RootFS"]["Layers"]==original["rootfs"]
    rows.append({"case":"pre-image-bootstrap-live-load","result":result,"image":expected})
    for name,exe in products:
        with tempfile.TemporaryDirectory(prefix="bpoz331-cache-") as tmp:
            tar=Path(tmp)/"image.tar"
            tag="bpoz331-helper-shadow:"+name
            invoke(["docker","tag",source_tag,tag])
            env={**os.environ,"QUALIFICATION_IMAGE_TAR":str(tar),"BPOZ_LINUX_QUALIFICATION_IMAGE":tag}
            saved=invoke([exe,proof/"qualification_image.xsh","save"],env)
            assert tar.is_file() and tar.stat().st_size>0 and not list(tar.parent.glob("*.tmp.*"))
            saved_identity=archive_identity(tar,tag)
            print(json.dumps({"product":name,"source_config":original["config"],"saved_archive":saved_identity}),flush=True)
            assert saved_identity["config"]==original["config"]
            assert saved_identity["rootfs"]==original["rootfs"]
            size=tar.stat().st_size
            sha=digest(tar)
            invoke(["docker","image","rm",tag])  # Only this unique disposable alias.
            assert inspect(source_tag)["Id"]==expected
            loaded=invoke([exe,proof/"qualification_image.xsh","load"],env)
            loaded_identity=inspect(tag)
            print(json.dumps({"product":name,"loaded_docker_id":loaded_identity["Id"],"loaded_rootfs":loaded_identity["RootFS"]["Layers"]}),flush=True)
            assert loaded_identity["Id"]==expected
            assert loaded_identity["RootFS"]["Layers"]==original["rootfs"]
            invoke(["docker","image","rm",tag])
            rows.append({"case":name+"-actual-image-save-restore","bytes":size,"archive_sha":sha,
                         "config":saved_identity["config"],"rootfs":saved_identity["rootfs"],"saved":saved,"loaded":loaded})
    assert digest(supplied)==cache_before
    print(json.dumps({"native_host":os.uname().machine,"cache_sha":cache_before,"rows":rows},indent=2))

def capabilities():
    proof=Path(sys.argv[2]).resolve()
    # Native Alpine apk v3's info flags are not a stable version-query ABI.
    # Read the authoritative installed database, not remote repositories or
    # an inferred version from the statically-linked executable.
    database=Path("/lib/apk/db/installed").read_text()
    stanzas=[r.splitlines() for r in database.split("\n\n") if "P:musl" in r.splitlines()]
    assert len(stanzas)==1 and stanzas[0].count("P:musl")==1
    versions=[line[2:] for line in stanzas[0] if line.startswith("V:")]
    assert len(versions)==1 and re.fullmatch(r"[0-9][A-Za-z0-9._+-]*-r[0-9]+",versions[0]),versions
    version=versions[0]
    package=["musl-"+version]
    print(json.dumps({"apk_database_sha256":digest(Path("/lib/apk/db/installed")),
                      "installed_musl_record_sha256":hashlib.sha256(("\n".join(stanzas[0])+"\n").encode()).hexdigest(),
                      "musl_package":package[0]}),flush=True)
    legacy=json.loads(invoke([sys.executable,proof/"capabilities.py"])["out"])
    assert legacy["libc"]=="musl"
    assert legacy["abi"]==os.uname().machine
    rows=[]
    for name in ("bootstrap","native"):
        for mode,v in (("legacy-exact",legacy["libc_version"]),("package-provenance-explicit",version)):
            before=os.statvfs(".")
            observation=invoke([proof/name,proof/"capabilities.xsh","musl",v])
            after=os.statvfs(".")
            result=json.loads(observation["out"])
            expected={**legacy,"libc_version":v}
            assert result.keys()==expected.keys()
            assert {k:v for k,v in result.items() if k!="filesystem_available_blocks"}=={k:v for k,v in expected.items() if k!="filesystem_available_blocks"}
            assert min(before.f_bavail,after.f_bavail)<=result["filesystem_available_blocks"]<=max(before.f_bavail,after.f_bavail)
            rows.append({"product":name,"mode":mode,"expected":expected,"observed":result,"before":before.f_bavail,"after":after.f_bavail})
    print(json.dumps({"native_host":os.uname().machine,"musl_package":package[0],"legacy":legacy,"rows":rows},indent=2))

if sys.argv[1]=="live":
    live()
elif sys.argv[1]=="capabilities":
    capabilities()
else:
    raise SystemExit("unknown proof mode")
