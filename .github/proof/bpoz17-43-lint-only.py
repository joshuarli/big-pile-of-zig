#!/usr/bin/env python3
"""Exact prior-native Ziglint replay: static lint only; no compiler or app build."""
import base64
from collections import Counter
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import zipfile

BASE = "41da9ed14ce32cef9a22068d332bbcdfc0dc22c2"
BASE_TREE = "07629f1ebc23df7f44632adf93790123f456c541"
SOURCE = "82303d202335ddb8a63b009c2f433a861469a9ee"
SOURCE_TREE = "4ec10de9f24f8dc6c51ab003c3c065bb28dad7e0"
PRIOR_RECEIPT = "docs/evidence/bpoz-17-host-ssh-alias-actual-local-proof.json"
PRIOR_RECEIPT_BLOB = "159a7b19a7840d93aafa06b904fb647cafe7c689"
PRIOR_RAW_SHA = "a44b898d8e12eaade95b5e5803cab9b03b5ba59fc9a49671f6e3c974a8af51f6"
ZIP_SHA = "66e79be15e3222ae81d808bf726a8b5aa74a53350afb878d11404f46b994e242"
GZIP_SHA = "b5462ceb80251f7d377da78c58c05600f401a94633dd3c0910f9a6e56b55a3b4"
ELF_SHA = "1e885050ab75de3b0d5408de6a4392e3d3673260a07bfeda1a85427997e74530"
TOOLCHAIN = "zig-0.17.1-x86_64-unknown-linux-musl"
TOOLCHAIN_SHA = "ad95fc0936d90300fbedd1f58afc65ff58bc1a51b14b15dc5e9354eacf4ad335"
TOOLCHAIN_BLOB = "37c9865732e2881e3a815d907564d272db5d500b"
COMPILER_SHA = "54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35"
PAYLOAD_SHA = "aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051"
CHANGES = {
    "src/test_select.zig": ("3daf9a7ae6bed97edb9f48c96c9f7a4db50f749c", "ae2552240887bce6669fb7a434a83107afe19eaa",
        (16,44,141,181,182,183,184,185,186)),
    "src/test_linux_storage.zig": ("039515cd383bc0638c6175c590587778ff19a946", "3f126ec4f335ecdccb1fe8011fe3caf6496e8f85",
        (93,99,124,141,222,337,346,355,386,392,402,410,412,417,433,436,472,474,476,478,480,483,490)),
    "src/handler_tools.zig": ("a5f864552828dd835074d496cbee518f99926056", "53d35c657a681675adde1520de445fb77e99a40f",
        (216,238,245,326,357,369,404,422,423)),
    "src/glob_literal.zig": ("0dc59a86c8064b598d2db2a22ebd3df6dd412e9f", "00b26bce699bdb69faeb6318deeca343d43ad90e",
        (15,35)),
}
ZIP_MEMBERS = {
    "baseline-lint.log", "baseline-lint.status", "candidate-lint.log", "candidate-lint.status",
    "disk", "host", "lint-normalized-added.json", "lint-normalized-baseline.json",
    "lint-normalized-candidate.json", "lint-normalized-removed.json", "lint-result.json",
    "linter-build.log", "linter-build.status", "linter-compressed.sha256", "linter-elf-dynamic",
    "linter-elf-header", "linter-elf-program-headers", "linter-identity", "linter-version",
    "linter-version.status", "linter.command", "linter.sha256", "native-build.command",
    "native-build.log", "native-build.status", "paths.txt", "source-admission.json",
    "test-harness.sha256", "toolchain-archive", "toolchain-binary", "zig-version", "ziglint.elf.gz",
}
DIAG = re.compile(r"^(Z[0-9]{3}): (src/.+?):([0-9]+): .+$")

def require(ok, message):
    if not ok:
        raise SystemExit(message)

def sha(data):
    return hashlib.sha256(data).hexdigest()

def blob(data):
    return hashlib.sha1(f"blob {len(data)}\0".encode()+data).hexdigest()

def git(root, *args):
    return subprocess.check_output(["git", "-C", str(root), *args])

def exact_checkout(root, revision, tree, evidence, label):
    require(git(root,"rev-parse","HEAD").decode().strip()==revision and
            git(root,"rev-parse","HEAD^{tree}").decode().strip()==tree,f"{label}: wrong exact source")
    require(not git(root,"status","--porcelain","--untracked-files=all"),f"{label}: dirty source")
    present = git(root,"ls-files","-z").decode().split("\0")[:-1]
    wanted = git(root,"ls-tree","-r","--name-only","-z","HEAD").decode().split("\0")[:-1]
    require(len(present)==len(set(present))==len(wanted)==20658 and set(present)==set(wanted) and
            all((root/name).is_file() and not (root/name).is_symlink() for name in wanted),
            f"{label}: incomplete source checkout")
    require(all(not line.startswith((b"S ",b"s ")) for line in git(root,"ls-files","-v").splitlines()),
            f"{label}: skip-worktree source")
    raw=git(root,"ls-tree","-r","-z","HEAD")
    full={}
    for entry in raw.decode().split("\0")[:-1]:
        info,name=entry.split("\t",1)
        mode,kind,digest=info.split()
        require(kind=="blob" and mode in ("100644","100755"),f"{label}: unexpected nonregular blob {name}")
        full[name]=(mode,digest)
    (evidence/f"{label}.tree.json").write_text(json.dumps({"revision":revision,"tree":tree,"tracked_entries":len(full)})+"\n")
    return full

def app_inventory(root, full, expected, evidence, label):
    app=root/"apps"/"zxsh"
    entries={name.removeprefix("apps/zxsh/"):digest for name,(_mode,digest) in full.items()
             if name.startswith("apps/zxsh/src/")}
    actual={str(p.relative_to(app)) for p in (app/"src").rglob("*") if p.is_file() or p.is_symlink()}
    require(len(entries)==144 and entries==expected and actual==set(entries), f"{label}: incomplete or changed app scope")
    for name,digest in entries.items():
        p=app/name
        require(p.is_file() and not p.is_symlink() and blob(p.read_bytes())==digest,
                f"{label}: actual source blob differs: {name}")
    (evidence/f"{label}.source-blobs").write_text("".join(f"{entries[n]}  {n}\n" for n in sorted(entries)))
    return entries

def toolchain(root, candidate, proof, evidence):
    path=root/"toolchain"/f"{TOOLCHAIN}.tar.xz"
    data=path.read_bytes()
    require(len(data)==51465500 and sha(data)==TOOLCHAIN_SHA and blob(data)==TOOLCHAIN_BLOB and
            sha((candidate/"toolchain"/path.name).read_bytes())==TOOLCHAIN_SHA,"wrong toolchain archive")
    (evidence/"toolchain-archive.sha256").write_text(TOOLCHAIN_SHA+"\n")
    with tarfile.open(fileobj=io.BytesIO(data),mode="r:xz") as tar:
        members=tar.getmembers()
        require(len(members)==20815 and len({m.name for m in members})==len(members) and
                all((m.name==TOOLCHAIN or m.name.startswith(TOOLCHAIN+"/")) and
                    ".." not in Path(m.name).parts and (m.isfile() or m.isdir()) for m in members),
                "wrong toolchain member inventory")
        tar.extractall(proof,filter="data")
    extracted=proof/TOOLCHAIN
    records=sorted(f"{sha(p.read_bytes())}  ./{p.relative_to(extracted)}\n" for p in extracted.rglob("*") if p.is_file())
    manifest="".join(records).encode()
    require(len(records)==19529 and sha(manifest)==PAYLOAD_SHA,"wrong complete toolchain payload")
    require(sha((extracted/"bin"/"zig").read_bytes())==COMPILER_SHA,"wrong compiler binary")
    (evidence/"toolchain-files.sha256").write_bytes(manifest)
    return extracted/"lib"/"zig"

def linter(artifact, proof, evidence):
    data=artifact.read_bytes()
    require(len(data)==459953 and sha(data)==ZIP_SHA,"wrong original linter archive")
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        names=z.namelist()
        require(len(names)==32 and set(names)==ZIP_MEMBERS and z.testzip() is None,"wrong original artifact members")
        gz=z.read("ziglint.elf.gz")
    require(len(gz)==408007 and sha(gz)==GZIP_SHA,"wrong compressed linter")
    binary=gzip.decompress(gz)
    require(len(binary)==1003096 and sha(binary)==ELF_SHA,"wrong linter executable")
    path=proof/"ziglint"
    path.write_bytes(binary)
    path.chmod(0o755)
    for arg,name in (("-h","header"),("-l","program-headers"),("-d","dynamic")):
        (evidence/f"linter.elf.{name}").write_bytes(subprocess.check_output(["readelf",arg,str(path)]))
    h=(evidence/"linter.elf.header").read_text()
    require("ELF64" in h and "Advanced Micro Devices X86-64" in h and re.search(r"Type:\s+EXEC",h) and
            "INTERP" not in (evidence/"linter.elf.program-headers").read_text() and
            "(NEEDED)" not in (evidence/"linter.elf.dynamic").read_text(),"wrong linter native ABI")
    ver=subprocess.run([str(path),"--version"],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,check=False)
    (evidence/"linter-version").write_bytes(ver.stdout)
    (evidence/"linter-version.status").write_text(str(ver.returncode)+"\n")
    require(ver.returncode==0 and ver.stdout.strip()==b"ziglint 0.9.0","wrong linter version")
    (evidence/"linter.identity.json").write_text(json.dumps({
        "artifact":18174666287,"zip_sha256":ZIP_SHA,"zip_bytes":len(data),"zip_crc_members":32,
        "gzip_sha256":GZIP_SHA,"gzip_bytes":len(gz),"elf_sha256":ELF_SHA,"elf_bytes":len(binary),
    },indent=2)+"\n")
    return path

def diagnostics(raw):
    lines=raw.decode("utf-8").splitlines()
    require(lines.count("┌─ src (121 files)")==1 and
            len([l for l in lines if l.startswith("└─ total:")])==1 and
            len([l for l in lines if l.startswith("Total time:")])==1, "incomplete verbose lint report")
    found=Counter()
    for line in lines:
        if DIAG.fullmatch(line):
            found[line]+=1
        else:
            require(not line or line.startswith(("│","┌","└","Total time:")),f"unclassified lint output: {line}")
    return found

def expected_delta(old):
    wanted={(path,n) for path,(_before,_after,lines) in CHANGES.items() for n in lines}
    matches={}
    for line,number in old.items():
        rule,path,at=DIAG.fullmatch(line).groups()
        if (path,int(at)) in wanted and rule=="Z011":
            require(number==1 and (path,int(at)) not in matches,"ambiguous scoped Z011 finding")
            matches[(path,int(at))]=line
    require(len(wanted)==43 and matches.keys()==wanted,"prior raw source scope mismatch")
    return Counter(matches.values())

def run_lint(root, binary, zig_lib, evidence, label):
    require(sha(binary.read_bytes())==ELF_SHA and not git(root,"status","--porcelain","--untracked-files=all"),
            f"{label}: inputs changed")
    argv=[str(binary),"--zig-lib-path",str(zig_lib),"--verbose","src"]
    (evidence/f"{label}.argv.json").write_text(json.dumps(argv)+"\n")
    result=subprocess.run(argv,cwd=root/"apps"/"zxsh",env={**os.environ,"NO_COLOR":"1"},
                          stdout=subprocess.PIPE,stderr=subprocess.STDOUT,check=False)
    (evidence/f"{label}.log").write_bytes(result.stdout)
    (evidence/f"{label}.status").write_text(str(result.returncode)+"\n")
    require(result.returncode==1 and sha(binary.read_bytes())==ELF_SHA and
            not git(root,"status","--porcelain","--untracked-files=all"),f"{label}: linter status or inputs changed")
    return diagnostics(result.stdout)

def main():
    root,candidate,artifact,proof=map(Path,sys.argv[1:])
    evidence=proof/"evidence"
    before=exact_checkout(root,BASE,BASE_TREE,evidence,"baseline")
    after=exact_checkout(candidate,SOURCE,SOURCE_TREE,evidence,"candidate")
    require(before.keys()==after.keys() and {p for p in before if before[p]!=after[p]}==
            {"apps/zxsh/"+p for p in CHANGES},"unexpected whole-tree delta")
    prior_bytes=(root/PRIOR_RECEIPT).read_bytes()
    require(blob(prior_bytes)==PRIOR_RECEIPT_BLOB,"wrong original lint receipt")
    prior=json.loads(prior_bytes)["arms"]["candidate"]
    require(prior["finding_count"]==2074 and prior["reported_linted_files"]==121 and prior["status"]==1,
            "wrong prior lint denominator")
    prior_raw=gzip.decompress(base64.b64decode(prior["raw_log"]["gzip_base64"],validate=True))
    require(sha(prior_raw)==PRIOR_RAW_SHA,"wrong original exact raw log")
    expected=diagnostics(prior_raw)
    require(expected.total()==2074,"wrong prior total")
    delta=expected_delta(expected)
    expected_files={row.split("  ",1)[1]:row.split("  ",1)[0] for row in prior["source_files"]}
    next_files=expected_files.copy()
    for path,(before_blob,after_blob,_lines) in CHANGES.items():
        require(expected_files[path]==before_blob,"wrong prior preimage")
        next_files[path]=after_blob
    app_inventory(root,before,expected_files,evidence,"baseline")
    app_inventory(candidate,after,next_files,evidence,"candidate")
    zig_lib=toolchain(root,candidate,proof,evidence)
    binary=linter(artifact,proof,evidence)
    actual_old=run_lint(root,binary,zig_lib,evidence,"baseline")
    actual_new=run_lint(candidate,binary,zig_lib,evidence,"candidate")
    removed=actual_old-actual_new
    added=actual_new-actual_old
    result={"disposition":"HOLD","baseline":BASE,"candidate":SOURCE,"complete_scope":144,
        "baseline_count":actual_old.total(),"candidate_count":actual_new.total(),
        "baseline_raw_multiset_equals_prior":actual_old==expected,
        "removed":dict(removed),"added":dict(added),"expected_removed":dict(delta),
        "baseline_raw_log_sha256":sha((evidence/"baseline.log").read_bytes()),
        "candidate_raw_log_sha256":sha((evidence/"candidate.log").read_bytes()),
        "qualification":"actual full-rule static lint only; no native app or device/test execution"}
    ok=actual_old==expected and actual_new==expected-delta and removed==delta and not added and actual_new.total()==2031
    if ok:
        result["disposition"]="PASS_LINT_ONLY"
    (evidence/"result.json").write_text(json.dumps(result,indent=2,sort_keys=True)+"\n")
    require(ok,"raw lint multiset or exact expected removals differ")
    print("PASS: 2074 -> 2031, exactly 43 known Z011 removals; no added findings. Static lint only.")

if __name__=="__main__":
    main()
