#!/usr/bin/env python3
"""Fail-closed artifact-only replay of exact successful graph builds."""
import hashlib,json,pathlib,sys,zipfile
BASE,OPT,RECEIPTS,ROOT=map(pathlib.Path,sys.argv[1:])
expected=[
    (BASE,53560994,"17ecf9b601db66ce650fc5c03c6a0227ca3723ae9636e4279becabc65e6f1741"),
    (OPT,53555399,"e3b77ebbb6078192df1103888206c19e3c6e3e613cc0d9f61ef183b24be5922f"),
    (RECEIPTS,44120,"6da5459c4bb65600fa5a2306db8aa1073a68c8be0264798c4bb87bde84ef07b1")]
def sha(b):return hashlib.sha256(b).hexdigest()
for path,sz,h in expected:
    assert path.stat().st_size==sz and sha(path.read_bytes())==h,path.name
root=ROOT/"evidence"
assert not root.exists()
products=root/"products"; receipts=root/"receipts";receipts.mkdir(parents=True)
def open_zip(p):
    z=zipfile.ZipFile(p);names=z.namelist()
    assert len(names)==len(set(names)) and not z.testzip(),p.name
    return z
def find(z,p):
    hits=[n for n in z.namelist() if n==p or n.endswith("/"+p)]
    assert len(hits)==1,(p,hits)
    return z.read(hits[0])
base=open_zip(BASE);opt=open_zip(OPT);proof=open_zip(RECEIPTS)
b=json.loads(find(base,"product.json"));o=json.loads(find(proof,"opt-product.json"))
assert b["revision"]=="8dbf435a7395f410bd80535aa3b8144b60ff22da" and b["tree"]=="6cbf2fb53e5944a5047bc7dd11f5e8c81dfe6887"
assert o["revision"]=="15d6fffc1c07b7c3c2c99789b45750f013c8fd73" and o["tree"]=="cbfa79a856f2932a8701888ca6072358c64bf661"
assert o["version_stamp"]==b["revision"]
for p in (b,o):
    assert p["native_tests"] and p["target"]=="x86_64-linux-musl" and p["optimize"]=="ReleaseSafe"
    assert p["reference"]=="b29303014216eda9e3ec3625f37d1b89d9003c34"
assert find(proof,"opt-build.status")==b"0\n" and find(base,"gates.tsv")==b"build\t0\n"
previous=json.loads(find(proof,"int-store/correctness.json"))
assert previous["controls"]==20 and not previous["all_match"]
# Original failure: only known executable path line. Verify actual receipts
# before the independent re-execution; do not normalize new actual outcomes.
for k in ("guard-par-map","overflow"):
    a=find(proof,f"int-store/control-{k}-baseline/stderr")
    c=find(proof,f"int-store/control-{k}-opt/stderr")
    assert a!=c and a.replace(b"executable: /srv/bpoz-q/evidence/products/baseline/bin/zxsh\n",
                             b"executable: /srv/bpoz-q/evidence/products/opt/bin/zxsh\n")==c
ledgers={"baseline":find(base,"products.sha256"),"opt":find(proof,"opt-products.sha256")}
for arm,z in (("baseline",base),("opt",opt)):
    dest=products/arm/"bin";dest.mkdir(parents=True)
    ledger=dict(line.split()[::-1] for line in ledgers[arm].decode().splitlines())
    assert set(ledger)=={"zxsh","zxsht","xsh-test-helper"}
    for n,h in ledger.items():
        raw=find(z,"products/"+n if arm=="baseline" else n)
        assert raw[:4]==b"\x7fELF" and sha(raw)==h
        p=dest/n;p.write_bytes(raw);p.chmod(0o755)
    (receipts/(arm+"-products.sha256")).write_bytes(ledgers[arm])
    (receipts/(arm+"-product.json")).write_text(json.dumps(b if arm=="baseline" else o,indent=2,sort_keys=True)+"\n")
(receipts/"input-archives.json").write_text(json.dumps([{"name":p.name,"bytes":sz,"sha256":h} for p,sz,h in expected],indent=2)+"\n")
