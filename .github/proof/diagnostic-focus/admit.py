"""Admit the single retained product graph before any focused execution."""
import hashlib
import json
import pathlib
import re
import shlex
import subprocess
import sys
from collections import Counter

root = pathlib.Path(sys.argv[1]).resolve(strict=True)
checkout = root / "bpoz"
evidence = root / "evidence"
proof = root / "proof"
plan = json.loads((proof / "plan.json").read_bytes())
oracle = pathlib.Path((evidence / "oracle.path").read_text().strip())
bin_dir = checkout / "zig-out/bin"
raw_unit = evidence / "raw-unit/shared-focused-test"

def require(ok, message):
    if not ok:
        raise ValueError(message)

def sha(path):
    require(path.is_file() and not path.is_symlink(), f"not regular: {path}")
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()

def git(path, *args):
    return subprocess.check_output(["git", "-c", f"safe.directory={path}", "-C", str(path), *args], text=True).strip()

def canonical(path):
    path = path.absolute()
    require(path.resolve(strict=True) == path and not any(p.is_symlink() for p in (path, *path.parents)), f"noncanonical path {path}")
    return path

def sums(path):
    rows = [line.split() for line in path.read_text().splitlines()]
    require(len(rows)==len({r[1] for r in rows}) and all(len(r)==2 and re.fullmatch("[0-9a-f]{64}",r[0]) for r in rows), "invalid digest list")
    return {name:digest for digest,name in rows}
def static(path, name):
    data = subprocess.check_output(["readelf","-h","-l","-d",str(path)], text=True)
    (evidence / f"{name}.elf").write_text(data)
    require("ELF64" in data and "Advanced Micro Devices X86-64" in data and not re.search(r"\bINTERP\b|\(NEEDED\)", data), f"wrong static AMD64 ABI {name}")

require(root == pathlib.Path("/srv/bpoz-q"), "proof root")
require(git(checkout,"rev-parse","HEAD")==plan["source"] and git(checkout,"rev-parse","HEAD^{tree}")==plan["tree"], "source identity")
require(git(oracle,"rev-parse","HEAD")==plan["reference"]["revision"], "reference identity")
require(not git(checkout,"status","--porcelain","--untracked-files=all") and not git(oracle,"status","--porcelain","--untracked-files=all"), "dirty checkout")
require((evidence/"source-before.sha256").read_bytes()==(evidence/"source-after.sha256").read_bytes(), "source restored")
require((checkout/"apps/zxsh/build.zig").read_bytes()==(evidence/"base-build.zig").read_bytes(), "restored build")
require(git(checkout,"hash-object","apps/zxsh/build.zig")==plan["source_delta"]["unchanged_build"], "build preimage")
for path, item in plan["source_delta"]["only_paths"].items():
    require(git(checkout,"hash-object",path)==item["blob"], f"source blob {path}")
require((evidence/"proof-build.zig").read_bytes()==(proof/"app-build.zig").read_bytes(), "proof build bytes")
require(all((evidence/name).read_text().strip()=="0" for name in ("build.status","build.tee.status","source-restore.status","source-manifest.status")), "build/restore/manifest status")
meta=json.loads((evidence/"product.json").read_bytes())
require(all(meta[k]==v for k,v in {"revision":plan["source"],"tree":plan["tree"],"reference":plan["reference"]["revision"],"target":"x86_64-linux-musl","optimize":"ReleaseSafe","native_tests":True,"install_path":str(bin_dir),"attempt":"1"}.items()), "product metadata")
products=sums(evidence/"products.sha256")
require(set(products)=={"zxsh","zxsht","xsh-test-helper"}, "three emitted products")
for name,digest in products.items():
    installed, retained=canonical(bin_dir/name), canonical(evidence/"products"/name)
    require(sha(installed)==sha(retained)==digest, f"emitted product {name}")
    static(retained,name)
unit_digest=sums(evidence/"raw-unit/unit.sha256")
require(set(unit_digest)=={"shared-focused-test"} and sha(canonical(raw_unit))==sha(canonical(bin_dir/"shared-focused-test"))==unit_digest["shared-focused-test"], "unit identity")
static(raw_unit,"shared-focused-test")
reference=sums(evidence/"reference-products.sha256")
require(reference==plan["reference"]["products"], "pinned reference digest map")
refbin=oracle/"target/x86_64-unknown-linux-musl/verification"
for name,digest in reference.items():
    require(sha(canonical(refbin/name))==digest, f"reference {name}")
    static(refbin/name,"rust-"+name)
for path, expected in plan["reference"]["fixture_blobs"].items():
    require(git(oracle,"hash-object",path)==expected, f"fixture blob {path}")
require(sha(oracle/"tests/xsh/string-patterns.xsh")==plan["reference"]["text_fixture_sha256"],"text fixture")
compiler=canonical(checkout/".work/toolchain"/("linux-x86_64-"+plan["build"]["compiler"]["archive_sha256"])/"bin/zig")
require(sha(compiler)==plan["build"]["compiler"]["binary_sha256"], "pinned compiler")
require(sha(checkout/"toolchain/zig-0.17.1-x86_64-unknown-linux-musl.tar.xz")==plan["build"]["compiler"]["archive_sha256"], "pinned toolchain archive")
log=(evidence/"build.log").read_text()
commands=[shlex.split(line.removeprefix("info(verbose): ")) for line in log.splitlines() if line.startswith("info(verbose): ")]
root_tests=[row for row in commands if len(row)>1 and row[1]=="test"]
require(len(root_tests)==1, "exactly one test compiler invocation")
argv=root_tests[0]
require(pathlib.Path(argv[0]).resolve()==compiler and "-Mroot=src/tests.zig" in argv, "compiler/root")
root_index=argv.index("-Mroot=src/tests.zig")
root_args=argv[:root_index]
targets=[root_args[i+1] for i,a in enumerate(root_args) if a=="-target"]
require(targets==["x86_64-linux-musl"] and "-Osafe" in root_args, "root target/optimization")
filters=[argv[i+1] for i,a in enumerate(argv) if a=="--test-filter"]
names=plan["gates"]["linked_unit"]["named"]
require(filters==[q["name"] for q in names] and len(filters)==len(set(filters))==15, "exact focused filters")
for name in products:
    rows=[row for row in commands if len(row)>1 and row[1]=="build-exe" and "--name" in row and row[row.index("--name")+1]==name]
    require(len(rows)==1 and pathlib.Path(rows[0][0]).resolve()==compiler, f"exact app root compiler {name}")
require(not re.search(r"\brun test\b",log), "build graph must not execute unit")
def generated(option):
    args=[a.removeprefix(option+"=") for a in argv if a.startswith(option+"=")]
    require(len(args)==1, f"generated option {option}")
    path=pathlib.Path(args[0])
    if not path.is_absolute():
        path=checkout/"apps/zxsh"/path
    path=canonical(path)
    require(path.is_relative_to(checkout) and path.is_file(), "graph-owned generated options")
    return path
options=generated("-Mzxsh_options")
paths=generated("-Mtest_paths")
options_text=options.read_text()
require("pub const native_tests: bool = true;" in options_text and re.search(r'pub const source_revision: .*"'+plan["source"]+r'";',options_text), "generated options source/feature")
for key,name in (("zxsh","zxsh"),("zxsht","zxsht"),("xsh_test_helper","xsh-test-helper")):
    found=re.findall(r'^pub const '+key+r': [^=]+ = "([^"]+)";$',paths.read_text(),re.M)
    require(len(found)==1, f"actual generated path {key}")
    path=pathlib.Path(found[0])
    if not path.is_absolute():
        path=checkout/"apps/zxsh"/path
    path=canonical(path)
    require(path.is_relative_to(checkout) and sha(path)==products[name],f"linked same graph product {name}")
(evidence/"compiler.argv.json").write_text(json.dumps(argv,indent=2)+"\n")
(evidence/"build-options.zig").write_bytes(options.read_bytes())
(evidence/"test-paths.zig").write_bytes(paths.read_bytes())
# Pre-run symbol admission: the selected units contain no nested symbol helpers.
# A previous full shared root did contain two distinct helper symbols; do not
# silently count or drop unexpected names in this narrow root.
expected=[q["compiled"] for q in names]+plan["gates"]["linked_unit"]["anonymous"]
require(len(expected)==len(set(expected))==17,"expected named and anonymous denominator")
raw=subprocess.check_output(["nm","-a","--defined-only",str(raw_unit)],text=True)
(evidence/"unit-symbols.raw").write_text(raw)
actual=[]
for line in raw.splitlines():
    match=re.fullmatch(r"[0-9a-fA-F]+\s+[tT]\s+(.+)",line)
    if match and re.search(r"\.test(?:\.|_[0-9]+(?:$|\.))",match[1]):
        actual.append(match[1])
(evidence/"unit-symbols.actual").write_text("\n".join(sorted(actual))+"\n")
require(Counter(actual)==Counter(expected),"defined native symbols: "+repr(actual))
(evidence/"graph-admission.json").write_text(json.dumps({"source":plan["source"],"tree":plan["tree"],"products":products,"reference":reference,"compiler":sha(compiler),"unit":unit_digest["shared-focused-test"],"filters":filters,"defined":sorted(actual),"classification":"one actual verification-only product graph, focused proof only"},indent=2)+"\n")
