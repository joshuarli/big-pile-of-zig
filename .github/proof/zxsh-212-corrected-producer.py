#!/usr/bin/env python3
"""Admission for the exact focused #212 emitted product and unit artifacts."""
import hashlib
from io import BytesIO
import json
from pathlib import Path
import sys
import zipfile

SOURCE = "6658d2f9d2384dc03c78796000cd37fecef5ead4"
TREE = "1eed10b16dc15b8e25201d6faeea6d81782d58b1"
TARGET = "b29303014216eda9e3ec3625f37d1b89d9003c34"
DRIVER = "1930630e3b2d6b45558afd28a855d35531a0e8b2"
PRODUCER_RUN = 52684470541
PRODUCER_JOB = 163046187730
PRODUCT = (18214623916, 53586155, "961ca385573db3ca99215a5abf1987cea805ac0ca4468b5909b7eeba3350897b")
UNIT = (18214973022, 23048159, "f1b2c8a71f1d0ff7116df3502598ef99e6ad68181150ee40b54aa451cec9b0d4")
# Literal complete original archive inventories, independently read from actual ZIP bytes.
PRODUCT_MEMBERS = {
    "product.json": [
        816,
        "91dff873fa35c4809f86955fa3cb10bd0bf61b2c92eaa6aca5fd4c0b4a7e3fa6"
    ],
    "products.sha256": [
        225,
        "5027de69942ed837e7842947ae5574e275176ae1dd45b45217642e125f1de7c9"
    ],
    "xsh-test-helper": [
        4744896,
        "b40829a5bc10c040b83b070e4d5b7a93e4099ee866899767dbe679609a620b21"
    ],
    "xsh-test-helper.elf": [
        2351,
        "b7912730b6baae6769c8b40e26e7c883879b48e55c16c79b067dc924fbadd1c6"
    ],
    "zxsh": [
        79213440,
        "71232dc7c8099f20d95e01207c5ab0bd064ae5313761c65926d93d3ebfc34935"
    ],
    "zxsh.elf": [
        2710,
        "80b33c675230b0579c79a6f6fcf47b7be1cb99c4594cde364cc6eebc55b84a74"
    ],
    "zxsht": [
        94507992,
        "d9589519a239243bc427b1ed6b9943d396ad04225ee3e72f84643788f2cdc775"
    ],
    "zxsht.elf": [
        2710,
        "0bcaff50b417206ec6529954b1fe35fd46b831841a9841044c0bd56ca7a93c55"
    ]
}
UNIT_MEMBERS = {
    "actual-test-selection.txt": [
        103,
        "54024069a6c61ad55f9b4d65c4980874128ad90b0b5f84bdcb378b284f06a4e0"
    ],
    "driver-identities": [
        82,
        "932371305e44a6f031762a77e8eae28fcd1227925b55425870cf8070404fd62d"
    ],
    "generated-test-paths.zig": [
        699,
        "28b92872eb505c7032553df582a46c70d454261bd19768269516aaad90fd9f6c"
    ],
    "generated-zxsh-options.zig": [
        122,
        "0b0c57ce06c9e3b9b9c19fc90583c1201e40b9df296ea4c51f7d36c30c5678e4"
    ],
    "host": [
        106,
        "06f25083b05db3a69bcf2bc118f00a44bb06ffca2a63780e9d3720a7d5e9576a"
    ],
    "identity": [
        105,
        "3b571455c0d877f73c06e4deeb36c52e5f91eebdbf8e5fefdcf3c5ab1ef838c7"
    ],
    "product-retention.json": [
        710,
        "7e5ba2987d71557509a29d6807e77a1b4657ca94a34ff8d66f249d4450251a86"
    ],
    "source-identities": [
        246,
        "c78469198b23a983c7ff6825bed53919fd960f8a0be18e009672a669c0d422f0"
    ],
    "toolchain-binary": [
        175,
        "977b6cfd2ea15e1fe50632a42c4e224301030028abdfbc1590c1da4d4e8894f8"
    ],
    "unit-admission.json": [
        17484,
        "50479137a0cb93ef228129a7334ada5121bebfe5fc3f4f64ab641354a22b1253"
    ],
    "unit-retention.json": [
        740,
        "e1660c9e8ff88418d771e5e3a44bad402e00d62635ca5082fdd1a69fe533576b"
    ],
    "unit-test-binary": [
        75627504,
        "50211ac8912cf06e916f95c96e627ab87c4fad9a88dad526f612cad9919608dc"
    ],
    "unit.command": [
        279,
        "3e002225772cea84c0de814c99e5a5520f911a19424d25e5708addaaa189b2a4"
    ],
    "unit.elf": [
        2699,
        "681eac34989c5094cdc27c44c9a4724ab3d6104f13ec7589d1542e78a7d32517"
    ],
    "unit.log": [
        45356,
        "bee5a887fd3f9daf8112f71a50bce7723b1b5cbcd73102c55494cc6c92f1cf49"
    ],
    "unit.status": [
        2,
        "9a271f2a916b0b6ee6cecb2426f0b3206ef074578be55d9bc94f6f3fe3ab86aa"
    ],
    "verifier-sha256": [
        118,
        "be42e1754a0f3a3bb7282c03dd0ae3861f265e5b23f92a08d015d76b29e85906"
    ],
    "verifier.status": [
        2,
        "9a271f2a916b0b6ee6cecb2426f0b3206ef074578be55d9bc94f6f3fe3ab86aa"
    ],
    "zig-version": [
        7,
        "cd81ec19767ffb807bada6d48578a18d77a29adb394e09e9cdfcd5ea9eebb6a2"
    ]
}
PRODUCT_NAMES = ("zxsh", "zxsht", "xsh-test-helper")
PRODUCER_HOSTNAME = "runnervmee2he"
PRODUCER_JOB_KEYS = {"id","run_id","run_attempt","runner_name","runner_id","head_sha","status","conclusion","name"}
TEST_SYMBOLS = ["tests.test.process plans preserve argv, environment, streams, and exit status","tests.test_0","zxsh.test_0"]

def require(ok, reason):
    if not ok:
        raise SystemExit(reason)

def sha(data):
    return hashlib.sha256(data).hexdigest()

def unique(pairs):
    out = {}
    for k, v in pairs:
        require(k not in out, f"duplicate JSON key {k}")
        out[k] = v
    return out

def decode(data):
    return json.loads(data, object_pairs_hook=unique)

def literal(row):
    return {"bytes":row[0],"sha256":row[1]}

def verify_zip(path, identity, members):
    data = path.read_bytes()
    require((len(data),sha(data)) == identity[1:], f"{path}: changed ZIP identity")
    with zipfile.ZipFile(BytesIO(data)) as z:
        names = z.namelist()
        require(len(names) == len(members) and set(names) == set(members), f"{path}: changed members")
        require(all(not m.is_dir() for m in z.infolist()) and z.testzip() is None, f"{path}: invalid ZIP")
        out = {}
        for name, row in members.items():
            value=z.read(name)
            require((len(value),sha(value)) == tuple(row), f"{path}: bad {name}")
            out[name]=value
    return out

def verify_job(job):
    require(job.keys() == PRODUCER_JOB_KEYS and job["id"] == PRODUCER_JOB and job["run_id"] == PRODUCER_RUN and
            job["run_attempt"] == 1 and job["head_sha"] == DRIVER and job["status"] == "completed" and
            job["conclusion"] == "success" and job["name"] == "unit" and
            isinstance(job["runner_id"],int) and job["runner_id"]>0 and isinstance(job["runner_name"],str) and
            job["runner_name"].startswith("GitHub Actions ") and job["runner_name"].split()[-1].isdigit(),
            "missing exact producer job/runner identity")

def validate_receipts(product, unit):
    products = {name:literal(PRODUCT_MEMBERS[name]) for name in PRODUCT_NAMES}
    require(decode(product["product.json"]) == {
        "revision":SOURCE, "tree":TREE, "reference":TARGET, "target":"x86_64-linux-musl",
        "optimize":"ReleaseSafe","native_tests":True,"products":products,
        "origin":"actual emitted test-focused graph prerequisites",
        "state":"not release or native qualification","raw_graph_status":0}, "wrong original product provenance")
    verdict=decode(unit["unit-admission.json"])
    require(verdict["source"]==SOURCE and verdict["tree"]==TREE and verdict["actual_test_symbols"]==TEST_SYMBOLS and
            verdict["actual_test_count"]==3 and verdict["actual_test_executions"]==1 and
            verdict["summary"]==[["3","3"]] and verdict["raw_graph_status"]==0 and verdict["verdict"]=="pass" and
            verdict["products"]==products and verdict["product_manifest_sha256"]==sha(product["product.json"]) and
            verdict["raw_log_sha256"]==sha(unit["unit.log"]) and
            verdict["binary_sha256"]==sha(unit["unit-test-binary"]) and
            verdict["binary_bytes"]==len(unit["unit-test-binary"]) and
            verdict["unit_retention"]=="admitted" and verdict["product_retention"]=="admitted" and
            unit["unit.status"]==unit["verifier.status"]==b"0\n",
            "focused unit receipt not exact")
    retention=decode(unit["product-retention.json"])
    require(retention["state"]=="admitted" and retention["source"]==SOURCE and retention["tree"]==TREE and
            retention["actual_verified_products"]==products and retention["raw_graph_status"]==0 and
            retention["product_manifest_sha256"]==sha(product["product.json"]), "product retention failed")
    require(unit["host"].decode().split()[1]==PRODUCER_HOSTNAME, "producer hostname differs")
    return products

def main():
    product_path,unit_path,job_path,root=(Path(s) for s in sys.argv[1:])
    product=verify_zip(product_path,PRODUCT,PRODUCT_MEMBERS)
    unit=verify_zip(unit_path,UNIT,UNIT_MEMBERS)
    job=decode(job_path.read_bytes())
    verify_job(job)
    validate_receipts(product,unit)
    # No extracted arbitrary paths: only these exact already-authenticated bytes.
    evidence=root/"evidence"
    dest=evidence/"products"
    dest.mkdir()
    for name in PRODUCT_NAMES:
        (dest/name).write_bytes(product[name])
    for name in ("product.json","products.sha256","zxsh.elf","zxsht.elf","xsh-test-helper.elf"):
        (evidence/("producer-"+name)).write_bytes(product[name])
    # Retain actual focused receipts, source/options, status and log. The separately
    # retained producer archive contains the unit ELF; don't replicate 75MB here.
    for name in UNIT_MEMBERS:
        if name=="unit-test-binary":continue
        (evidence/("producer-unit-"+name)).write_bytes(unit[name])
    (evidence/"producer-job.json").write_text(json.dumps(job,sort_keys=True)+"\n")
    for stem, spec in (("producer-artifact",PRODUCT),("producer-unit-artifact",UNIT)):
        for suffix,val in zip(("id","bytes","sha256"),spec):
            (evidence/f"{stem}.{suffix}").write_text(str(val)+"\n")

if __name__ == "__main__":
    main()
