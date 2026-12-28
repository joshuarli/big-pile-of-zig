from pathlib import Path
from collections import Counter
import hashlib
import json
import re
import shutil
import subprocess
import sys
import tarfile

root=Path(sys.argv[1]).resolve()
docgen=Path(sys.argv[2]).resolve()
revision=sys.argv[3]
repo_url="https://github.com/joshuarli/big-pile-of-zig"
src=root/"src"
dest=root/"generated"
src.mkdir(parents=True,exist_ok=False)
dest.mkdir()
archive="https://codeload.github.com/joshuarli/big-pile-of-zig/tar.gz/"+revision
proc=subprocess.Popen(["curl","--max-time","120","-LfsS",archive],stdout=subprocess.PIPE)
exports=set()
source_bytes=0
selected_c={"vendor/sqlite3/README.md","vendor/sqlite3/src/sqlite3.h"}
with tarfile.open(fileobj=proc.stdout,mode="r|gz") as tar:
    for member in tar:
        path=member.name.partition("/")[2]
        if not member.isfile():
            continue
        if re.fullmatch(r"(?:libs|apps)/[^/]+/build\.zig\.zon",path):
            exports.add(path.removesuffix("/build.zig.zon"))
        elif path in {"vendor/zio/build.zig.zon","vendor/sqlite3/build.zig.zon"}:
            exports.add(path.removesuffix("/build.zig.zon"))
        if not (path.endswith(".zig") or path in selected_c):
            continue
        rel=Path(path)
        if rel.is_absolute() or ".." in rel.parts:
            raise RuntimeError(f"invalid source path {path!r}")
        target=src/rel
        target.parent.mkdir(parents=True,exist_ok=True)
        with target.open("xb") as f:
            shutil.copyfileobj(tar.extractfile(member),f)
        source_bytes+=member.size
        if source_bytes > 116 * 1024 * 1024:
            raise RuntimeError("source stage exceeded fixed limit")
if proc.wait() != 0:
    raise RuntimeError("archive fetch failed")

catalog=(src/"build/catalog.zig").read_text()
rows=re.findall(r'\.\{\s*\.name\s*=\s*"([^"]+)"([\s\S]*?)\},',catalog)
library_names=sorted(name for name,fields in rows if not re.search(r"\.tier\s*=\s*\.(?:app|tool|support_vendor)",fields))
primary=[(name,f"libs/{name}/src/{'main.zig' if name=='tui' else 'root.zig'}", name) for name in library_names]
primary.extend([("zxsh","apps/zxsh/src/zxsh.zig","zxsh"),("zio","vendor/zio/src/zio.zig","zio")])
assert set("libs/"+n for n in library_names)|{"apps/zxsh","vendor/zio","vendor/sqlite3"} == exports, (len(library_names),exports)
public_module_names={}
for name in sorted(exports):
    file=src/name/"build.zig"
    public_module_names[name]=re.findall(r'\.addModule\(\s*"([^"]+)"',file.read_text()) if file.is_file() else []
print("declared package modules: " + json.dumps(public_module_names,sort_keys=True),flush=True)
extras=[("known-folders","libs/dirs/known-folders.zig","dirs/known-folders"),
        ("aegis","libs/patch/aegis.zig","patch/aegis"),
        ("parallax","libs/patch/src/parallax.zig","patch/parallax"),
        ("dirent","libs/walk/src/walker/dirent.zig","walk/dirent"),
        ("walker","libs/walk/src/walker.zig","walk/walker"),
        ("zlob_flags","libs/walk/src/flags.zig","walk/zlob_flags"),
        ("zlob_core","libs/walk/src/zlob.zig","walk/zlob_core"),
        ("zlob","libs/walk/src/lib.zig","walk/zlob"),
        ("quic-io","libs/quic/src/io.zig","quic/quic-io"),
        ("quic-tls","libs/quic/src/tls.zig","quic/quic-tls"),
        ("http_tls","libs/http/src/http_tls.zig","http/http_tls"),
        ("grpc_tls","libs/grpc/src/tls.zig","grpc/grpc_tls"),
        ("tls_nonblocking","libs/tls/integrations/tls-nonblocking/src/root.zig","tls/tls_nonblocking"),
        ("tls_std","libs/tls/integrations/tls-std/src/root.zig","tls/tls_std"),
        ("tls_ktls","libs/tls/integrations/tls-ktls/src/root.zig","tls/tls_ktls")]
print(f"exact archive {revision}: {len(exports)} export packages; {len(primary)} primary Zig refs, {len(extras)} integration refs; {source_bytes} extracted source bytes",flush=True)
receipts=[]
for title,path,output in primary+extras:
    out=dest/output
    out.mkdir(parents=True,exist_ok=True)
    run=subprocess.run([str(docgen),"--root",path,"--title",title,"--repo-url",repo_url,"--rev",revision,"--format","json","--out",str(out)],cwd=src,stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=30)
    if run.returncode:
        raise RuntimeError((title,run.returncode,run.stdout,run.stderr))
    data=(out/"api.json").read_bytes()
    obj=json.loads(data)
    header=obj["package"]
    assert header["name"]==title and header["root"]==path and header["repo_url"]==repo_url and header["rev"]==revision, (title,header)
    assert obj["schema_version"]==1 and not obj["diagnostics"], (title,obj["diagnostics"])
    symbols=obj["symbols"]
    assert symbols, (title,"no documented symbols")
    missing=[]
    for sym in symbols:
        file=Path(sym["file"])
        # All source links must name files inside this pinned checkout.
        if file.is_absolute() or ".." in file.parts or not (src/file).is_file() or sym["line"] < 1:
            missing.append(sym["file"])
    if missing:
        raise RuntimeError((title,"broken source links",sorted(set(missing))[:10]))
    receipts.append({"package":title,"root":path,"symbols":len(symbols),"bytes":len(data),"sha256":hashlib.sha256(data).hexdigest()})
    print(f"{title}: {len(symbols)} symbols, {len(data)} bytes",flush=True)
    if sum(r["bytes"] for r in receipts) > 70 * 1024 * 1024:
        raise RuntimeError("docgen output exceeded limit")
sqlite=dest/"sqlite3"
sqlite.mkdir()
for name in selected_c:
    f=src/name
    target=sqlite/f.name
    shutil.copyfile(f,target)
    assert hashlib.sha256(f.read_bytes()).digest()==hashlib.sha256(target.read_bytes()).digest()
assert len(list(dest.rglob("api.json")))==len(primary)+len(extras)
assert len(list(dest.iterdir()))==len(exports)
summary={"revision":revision,"packages":len(exports),"primary":len(primary),"secondary":len(extras),
         "symbols":sum(r["symbols"] for r in receipts),"json_bytes":sum(r["bytes"] for r in receipts),"records":receipts}
(root/"receipt.json").write_text(json.dumps(summary,indent=2)+"\n")
print(f"all {len(exports)} package directories: {len(receipts)} nonempty API documents, {summary['symbols']} symbols, {summary['json_bytes']} JSON bytes",flush=True)

