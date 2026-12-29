#!/usr/bin/env python3
"""Admit two archived independent native fixtures; never promote the checkout.

The lock is external trust input: pin its SHA-256 from authenticated artifact
metadata and the frozen source, not from the archives supplied to this tool.
All files are read only. A native-only proposal, if explicitly requested and
eligible, is written only to a fresh temporary directory using the canonical
ratchet writer. Other campaign gates and actual owner approval remain separate.
"""
import argparse
import contextlib
import datetime as dt
import hashlib
import io
import os
import json
import re
import runpy
import stat
import sys
import tarfile
import tempfile
import zipfile
from collections import Counter
from pathlib import Path, PurePosixPath

PARITY = Path(__file__).resolve().parents[2] / "scripts" / "zxsh-parity.py"
PRODUCTS = ("zxsh", "zxsht", "xsh-test-helper")
ORACLE = {"zxsh": "xsh", "zxsht": "xsht", "xsh-test-helper": "xsh-test-helper"}
NATIVE_TARGET = "x86_64-linux-musl"
PLATFORM = "linux-x86-64-musl"
EXECUTION = "linux-x86-64-fixture:bpoz-linux-fixtures"
BAD_NATIVE = ("missing", "extra", "rejected", "upstream_race", "not_ratcheted", "slow_in_reference")
VERDICTS = {"passed", "skipped", "unsupported", "differ", "spurious", "needs_environment",
            *BAD_NATIVE[:-1]}
REQUIRED_GATES = {
    "first": {"artifact-admission", "native", "frontier", "controls", "paired",
              "sweep", "archive", "zxsh-archive", "endings"},
    "second": {"artifact-admission", "native", "frontier", "workflow-lint", "buildlib", "repomod"},
}


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def unique(pairs):
    result = {}
    for k, v in pairs:
        require(k not in result, f"duplicate JSON key {k}")
        result[k] = v
    return result


def read_json(data):
    return json.loads(data, object_pairs_hook=unique)


def strict_keys(data, keys, context):
    require(type(data) is dict and set(data) == set(keys), f"{context}: wrong schema")


def digest_ok(value, length=64):
    return isinstance(value, str) and re.fullmatch(r"[0-9a-f]{" + str(length) + "}", value) is not None


def checked(path, pin):
    strict_keys(pin, {"sha256", "size"}, f"{path.name} pin")
    require(digest_ok(pin["sha256"]) and type(pin["size"]) is int and pin["size"] >= 0,
            f"{path.name}: malformed pin")
    with open(path, "rb", opener=lambda p, flags: os.open(p, flags | os.O_NOFOLLOW | os.O_NONBLOCK)) as stream:
        info = os.fstat(stream.fileno())
        require(stat.S_ISREG(info.st_mode) and info.st_size == pin["size"], f"{path.name}: missing or wrong size")
        data = stream.read(pin["size"]+1)
    require(len(data) == pin["size"], f"{path.name}: byte size changed")
    require(sha(data) == pin["sha256"], f"{path.name}: SHA-256 mismatch")
    return data


def safe_path(name):
    p = PurePosixPath(name)
    return (not p.is_absolute() and p.as_posix() == name and bool(p.parts)
            and not {"", ".", ".."} & set(p.parts) and "\\" not in name)


def open_zip(data, label):
    # The trusted complete archive digest includes EOCD, not just members.
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        members = z.infolist()
        names = [m.filename for m in members]
        require(len(names) == len(set(names)) and all(
            safe_path(m.filename) and not m.is_dir()
            and stat.S_IFMT(m.external_attr >> 16) in (0, stat.S_IFREG)
            for m in members), f"{label}: duplicate, unsafe or nonregular member")
        eocd = data.rfind(b"PK\x05\x06")
        require(eocd >= 0 and len(data) == eocd + 22 + int.from_bytes(data[eocd+20:eocd+22], "little"),
                f"{label}: trailing or incomplete ZIP")
        # ZipFile.read validates each member CRC as it reaches EOF.
        return {m.filename: z.read(m) for m in members}


def open_report(data):
    z = open_zip(data, "report")
    strict_keys(z, {"report.json", "report.tar"}, "report ZIP")
    manifest = read_json(z["report.json"])
    strict_keys(manifest, {"schema", "archive", "members", "excluded"}, "report manifest")
    raw = z["report.tar"]
    require(manifest["schema"] == 1 and manifest["excluded"] == ["products/"]
            and manifest["archive"] == {"sha256": sha(raw), "size": len(raw)}, "report manifest identity")
    with tarfile.open(fileobj=io.BytesIO(raw), mode="r:") as t:
        entries = t.getmembers()
        require(len(entries) == len(manifest["members"]) == len({m.name for m in entries}),
                "report: duplicate or incomplete TAR manifest")
        result = {}
        for m, row in zip(entries, manifest["members"], strict=True):
            strict_keys(row, {"path", "size", "sha256"}, "TAR member manifest")
            require(safe_path(m.name) and m.name == row["path"] and m.isfile()
                    and not m.name.startswith("products/") and m.uid == m.gid == m.mtime == 0
                    and m.mode == 0o644 and m.size == row["size"], "report: unexpected TAR member")
            content = t.extractfile(m).read()
            require(len(content) == row["size"] and sha(content) == row["sha256"], "report: member digest mismatch")
            result[m.name] = content
        require(len(raw) - t.offset >= 1024 and not any(raw[t.offset:]), "report: incomplete TAR EOF or trailing data")
    return result


def table(data, label):
    result = {}
    for line in data.decode().splitlines():
        k, v = line.split("\t")
        require(k not in result and re.fullmatch(r"[0-9]+", v) is not None, f"{label}: invalid status table")
        result[k] = int(v)
    return result


def timestamp(value):
    result = dt.datetime.fromisoformat(value.replace("Z", "+00:00"))
    require(result.tzinfo is not None and result.utcoffset() == dt.timedelta(0), "expected UTC timestamp")
    return result


def oracle_events(data, inventory, expected_counts):
    lines = data.splitlines()
    require(data.endswith(b"\n") and len(lines) == len(inventory)*2+2, "oracle events: truncated stream")
    rows = [read_json(line) for line in lines]
    start, end = rows[0], rows[-1]
    require(start["event"] == "run_started" and end["event"] == "run_finished"
            and start["schema"] == end["schema"] == 1
            and start["run_id"] == end["run_id"] and bool(start["run_id"])
            and len(start["selected"]) == len(set(start["selected"])) == len(inventory)
            and set(start["selected"]) == inventory.keys()
            and end["selected"] == end["completed"] == len(inventory)
            and end["counts"] == expected_counts, "oracle events: wrong run envelope")
    started, finished = set(), {}
    for row in rows[1:-1]:
        case = row["case_id"]
        require(row["run_id"] == start["run_id"] and row["schema"] == 1 and case in inventory,
                "oracle events: invalid ID or run")
        if row["event"] == "case_started":
            require(case not in started and case not in finished, "oracle events: duplicate start")
            started.add(case)
        else:
            require(row["event"] == "case_finished" and case in started and case not in finished,
                    "oracle events: duplicate/missing finish")
            finished[case] = row["outcome"]
    require(started == inventory.keys() and finished == inventory, "oracle events: exact outcomes differ")
    return start["run_id"]


def native_map(run):
    all_ids, annotations = {}, {}
    for case in run["cases"]:
        require(type(case["tests"]) is dict and not all_ids.keys() & case["tests"].keys(), "duplicate native ID")
        all_ids.update(case["tests"])
        for k in ("recorded_failures_in_reference_now", "needs_environment"):
            values = case.get(k, {})
            require(type(values) is dict and values.keys() <= case["tests"].keys(), "unexpected native annotation")
            for name, value in values.items():
                annotations[(k, name)] = value
    return all_ids, annotations


def load_archive(directory, spec):
    strict_keys(spec, {"file", "artifact", "sha256", "size"}, "archive pin")
    require(spec["file"].endswith(".zip") and PurePosixPath(spec["file"]).name == spec["file"]
            and type(spec["artifact"]) is int and spec["artifact"] > 0, "invalid artifact identity")
    return checked(directory/spec["file"], {k: spec[k] for k in ("sha256", "size")})


def verify_product(bundle, expected, lock):
    actual = tuple(sha(bundle[f"products/{name}"]) for name in PRODUCTS)
    require(actual == expected, "product binary identity differs")
    manifest = "".join(f"{h}  {n}\n" for h,n in zip(expected,PRODUCTS,strict=True)).encode()
    require(bundle["products.sha256"] == manifest, "product digest inventory differs")
    product = read_json(bundle["product.json"])
    require(product["revision"] == lock["source"] and product["tree"] == lock["tree"]
            and product["reference"] == lock["target"] and product["target"] == NATIVE_TARGET
            and product["optimize"] == lock["optimize"] and product["native_tests"] is True,
            "product source, target or build profile differs")
    return product, manifest


def scratch_proposal(parity, ids, recorded, baseline):
    """Only the native writer operates on this newly allocated private copy."""
    path = Path(tempfile.mkdtemp(prefix="zxsh-native-proposal-"))/"passing.txt"
    path.write_bytes(baseline)
    with contextlib.redirect_stdout(sys.stderr):
        require(parity["passing_ratchet"](ids,sorted(recorded),[],True,path,platform_name=PLATFORM)
                == parity["Ratchet"].HELD, "scratch ratchet writer refused")
    require(set(parity["read_lines"](path))==ids,"scratch proposal differs")
    return {"path":str(path),"sha256":sha(path.read_bytes())}


def admit(directory, lock, parity, *, proposal=False):
    strict_keys(lock, {"schema", "source", "tree", "target", "optimize", "workflow_run", "attempt",
                      "graph", "products", "inputs", "fixtures"}, "admission lock")
    require(lock["schema"] == 1 and all(digest_ok(lock[k], 40) for k in ("source", "tree", "target"))
            and type(lock["workflow_run"]) is int and lock["workflow_run"] > 0
            and type(lock["attempt"]) is str and lock["attempt"].isdigit(), "invalid qualification lock")
    strict_keys(lock["products"], PRODUCTS, "product lock")
    product_hashes = tuple(lock["products"][n] for n in PRODUCTS)
    require(all(digest_ok(h) for h in product_hashes), "invalid locked product digest")
    strict_keys(lock["inputs"], {"tests.tsv", "passing.txt", "reference.json", "prior-gaps.json"}, "input lock")
    inputs = {k: checked(directory/k, v) for k,v in lock["inputs"].items()}
    with tempfile.TemporaryDirectory(prefix="zxsh-native-admission-") as authenticated:
        root=Path(authenticated)
        (root/"tests.tsv").write_bytes(inputs["tests.tsv"])
        (root/"passing.txt").write_bytes(inputs["passing.txt"])
        recorded = parity["recorded_outcomes"](root/"tests.tsv")
        baseline = parity["read_lines"](root/"passing.txt")
    rows = inputs["tests.tsv"].decode().splitlines()[1:]
    inventory = {k:v for group in recorded.values() for k,v in group.items()}
    require(len(rows) == len(inventory) and all(v in ("passed","skipped","failed") for v in inventory.values()),
            "duplicate or invalid canonical test IDs")
    # Check exact pinned bytes twice; shared writer never touches this path.
    require(baseline and len(baseline)==len(set(baseline)) and set(baseline) <= inventory.keys(), "bad protected inventory")
    protected = set(baseline)
    canonical = read_json(inputs["reference.json"])
    require(canonical["revision"] == lock["target"] and canonical["selected"] == len(inventory)
            and canonical["tests_sha256"] == sha(inputs["tests.tsv"]), "canonical reference mismatch")
    prior = read_json(inputs["prior-gaps.json"])
    prior_gaps = {r["id"]:r["verdict"] for r in prior["gaps"]}
    require(prior["target"] == lock["target"] and len(prior_gaps)==len(prior["gaps"])
            and prior_gaps.keys() <= inventory.keys() and not protected & prior_gaps.keys()
            and all(v in VERDICTS-{"passed","skipped"} for v in prior_gaps.values()),
            "invalid previous gap observation")
    graph = open_zip(load_archive(directory,lock["graph"]), "producer")
    strict_keys(graph, {*(f"products/{n}" for n in PRODUCTS),"products.sha256","product-abi.log",
                        "product.json","bpoz","fixture","host","reference-receipt.json","reference.archive.sha256",
                        "build.log","gates.tsv","build-only.txt"}, "producer ZIP")
    graph_product, manifest = verify_product(graph, product_hashes, lock)
    strict_keys(graph_product, {"revision","tree","reference","install_path","target","optimize","native_tests",
                                "runner","run","attempt","mode"}, "producer metadata")
    require(graph_product["mode"] == "first" and table(graph["gates.tsv"], "producer") == {"build":0},
            "producer graph did not pass build gate")
    require(graph["bpoz"].decode().strip() == lock["source"], "producer source differs")
    fixtures = lock["fixtures"]
    strict_keys(fixtures, {"first","second"}, "fixture pair")
    runs, expected_rows, maps, annotations, info = [], [], [], [], []
    identity_sets = {k:set() for k in ("artifact","archive_sha","runner","fixture","job","oracle_run","native_run","oracle_events")}
    identity_sets["artifact"].add(lock["graph"]["artifact"])
    identity_sets["archive_sha"].add(lock["graph"]["sha256"])
    for mode, fixture in fixtures.items():
        strict_keys(fixture, {"admission","report","oracle","runner","fixture","job","host","started","finished",
                              "native_receipt_sha256","fixture_tools"}, "independent fixture lock")
        for field in ("runner","fixture","job"):
            require(fixture[field] not in identity_sets[field], f"reused {field} identity")
            identity_sets[field].add(fixture[field])
        require(digest_ok(fixture["fixture"]) and fixture["runner"] != graph_product["runner"]
                and type(fixture["job"]) is int and fixture["job"] > 0, "bad independent fixture identity")
        for field in ("admission","report","oracle"):
            for identity,key in (("artifact","artifact"),("archive_sha","sha256")):
                value=fixture[field][key]
                require(value not in identity_sets[identity], f"reused {identity} identity")
                identity_sets[identity].add(value)
        admitted = open_zip(load_archive(directory,fixture["admission"]), "fixture admission")
        strict_keys(admitted, {*(f"products/{n}" for n in PRODUCTS),"products.sha256","product.json","product-abi.log",
                             "bpoz","fixture","host","reference-receipt.json","reference.archive.sha256",
                             "producer-artifact.id","producer-artifact.sha256","producer-build-only.txt",
                             "producer-build.log","producer-fixture","producer-gates.tsv","producer-host",
                             "producer-product-abi.log","producer-product.json","producer-products.sha256"},
                    "fixture admission ZIP")
        product, admitted_manifest = verify_product(admitted, product_hashes, lock)
        strict_keys(product, set(graph_product)|{"origin","producer_artifact"}, "fixture metadata")
        require(admitted_manifest == manifest and product["mode"] == mode and product["runner"] == fixture["runner"]
                and product["run"] == str(lock["workflow_run"]) and product["attempt"] == lock["attempt"]
                and product["origin"] == "restored-exact-build-artifact" and product["producer_artifact"] == lock["graph"]["artifact"],
                "fixture admission belongs to a different cohort")
        require(admitted["fixture"].decode().split()[0]==fixture["fixture"]
                and admitted["producer-product.json"] == graph["product.json"]
                and admitted["producer-products.sha256"] == manifest
                and admitted["producer-artifact.sha256"].decode().strip()==lock["graph"]["sha256"]
                and int(admitted["producer-artifact.id"]) == lock["graph"]["artifact"],
                "fixture admission producer or fixture differs")
        report = open_report(load_archive(directory,fixture["report"]))
        for member in admitted.keys()-{f"products/{n}" for n in PRODUCTS}:
            require(report[member] == admitted[member], f"fixture admission changed: {member}")
        raw_gates = table(report["gates.tsv"], "raw gates")
        require(set(raw_gates)==REQUIRED_GATES[mode] and raw_gates["artifact-admission"]==0, "missing or unknown gate")
        for gate in raw_gates:
            require(all(report[f"gate-products/{gate}.{phase}"]==manifest for phase in ("before","after")),
                    "product changed during gate")
        require(report["reference-tests.tsv"] == inputs["tests.tsv"]
                and read_json(report["reference-receipt.json"]) == canonical
                and report["reference.archive.sha256"].decode().strip()==fixture["oracle"]["sha256"],
                "reference source or inventory differs")
        oracle = open_zip(load_archive(directory,fixture["oracle"]), "oracle source")
        prefix="srv/zxsh-reference/xsh/target/x86_64-unknown-linux-musl/verification/"
        strict_keys(oracle, {*(prefix+n for n in ORACLE.values()),f"srv/zxsh-reference/{mode}.jsonl",
                            f"srv/zxsh-reference/{mode}.log","home/runner/work/_temp/sha256"}, "source oracle ZIP")
        for name, rust_name in ORACLE.items():
            require(sha(oracle[prefix+rust_name])==canonical[rust_name.replace("-","_")+"_sha256"], "Rust binary differs")
        event_bytes = oracle[f"srv/zxsh-reference/{mode}.jsonl"]
        require(event_bytes==report["reference.jsonl"], "oracle events differ from authenticated source archive")
        oracle_id = oracle_events(event_bytes,inventory,canonical["counts"])
        for field,value in (("oracle_run",oracle_id),("oracle_events",sha(event_bytes))):
            require(value not in identity_sets[field], "reused source oracle run")
            identity_sets[field].add(value)
        native_names = [n for n in report if re.fullmatch(r"gate-receipts/native/\d{8}T\d{6}Z-native-\d+\.json",n)]
        require(len(native_names)==1,"missing or duplicate native receipt")
        native_bytes=report[native_names[0]]
        require(sha(native_bytes)==fixture["native_receipt_sha256"],"native receipt pin differs")
        run=read_json(native_bytes)
        require(native_names[0].endswith("/"+run["run"]+".json") and run["run"] not in identity_sets["native_run"],
                "native receipt name reused or mismatched")
        identity_sets["native_run"].add(run["run"])
        start=dt.datetime.strptime(run["run"].split("-")[0],"%Y%m%dT%H%M%SZ").replace(tzinfo=dt.timezone.utc)
        require(timestamp(fixture["started"]) <= start < timestamp(run["finished"]) <= timestamp(fixture["finished"]),
                "native receipt outside authenticated job duration")
        host=fixture["host"]
        strict_keys(host, {"system","release","machine"}, "native host lock")
        require(host["system"]=="Linux" and host["machine"]=="x86_64"
                and report["host"].decode().split()[0]=="Linux" and report["host"].decode().split()[2]==host["release"]
                and report["host"].decode().split()[-2]=="x86_64", "wrong native host architecture")
        reference_path=run["reference"]["path"]
        require(isinstance(reference_path,str) and reference_path.startswith("/srv/bpoz-q/bpoz/.work/tmp/xsh-oracle/")
                and reference_path.endswith("/target/x86_64-unknown-linux-musl/verification/xsh"), "wrong Rust oracle path")
        candidate_path=str(PurePosixPath(product["install_path"])/"zxsht")
        require(PurePosixPath(product["install_path"]).is_absolute() and candidate_path.startswith("/srv/bpoz-q/"),
                "wrong candidate path")
        expected={"mode":"native","class":"qualifying","target":lock["target"],"native_platform":PLATFORM,
                  "case_set":sha(inputs["tests.tsv"]),"execution":EXECUTION,"diagnostics":"structure",
                  "fixture_tools":fixture["fixture_tools"],"host":host,
                  "bpoz":{"revision":lock["source"],"tree":lock["tree"],"dirty":False,"changes":[]},
                  "candidate":{"path":candidate_path,"sha256":product_hashes[1],"origin":"build",
                               "zxsh_sha256":product_hashes[0],"xsh_test_helper_sha256":product_hashes[2]},
                  "reference":{"path":reference_path,"sha256":canonical["xsh_sha256"],"provenance":canonical["provenance"]}}
        require(parity["artifact_hashes"](run,lock["target"])==product_hashes, "native candidate differs")
        cases, notes=native_map(run)
        require(cases.keys()==inventory.keys() and set(cases.values()) <= VERDICTS, "native ID or verdict inventory differs")
        strict_keys(run["counts"], VERDICTS|{"slow_in_reference","ratchet","files","tests"}, "native counts")
        require(all(type(v) is int and v >= 0 for k,v in run["counts"].items() if k!="ratchet"),
                "invalid native count type or value")
        require(not any(run["counts"][v] for v in BAD_NATIVE), "invalid native outcome status")
        require(all(cases[k] in ("passed","skipped") and cases[k]==inventory[k] for k in protected),
                "protected native outcome loss")
        unavailable={k for k,v in cases.items() if v=="needs_environment"}
        declared={k:v for (kind,k),v in notes.items() if kind=="needs_environment"}
        require(declared.keys()==unavailable and all(v and v==parity["linux_environment_reason"](k) for k,v in declared.items()),
                "unknown unmeasured native reason")
        require(run["counts"]["ratchet"]=="new" and raw_gates["native"]==1, "wrong raw native or ratchet status")
        runs.append(run); expected_rows.append(expected); maps.append(cases); annotations.append(notes)
        info.append({"mode":mode,"native_run":run["run"],"native_receipt_sha256":sha(native_bytes),
                     "report_artifact":fixture["report"]["artifact"],"oracle_artifact":fixture["oracle"]["artifact"],
                     "oracle_events_sha256":sha(event_bytes),"raw_gates":raw_gates})
    require(maps[0]==maps[1] and annotations[0]==annotations[1], "independent native map or annotation disagreement")
    ids = parity["promotion_ids"](runs,{},recorded,protected,independent_expected=expected_rows)
    gaps = {k:v for k,v in maps[0].items() if v not in ("passed","skipped")}
    changed = [{"id":k,"previous":prior_gaps.get(k),"observed":v} for k,v in sorted(gaps.items()) if prior_gaps.get(k)!=v]
    # Native-only proposal is not an authorization to install. No unknown
    # newly exposed statuses may reach even the scratch writer.
    require(protected < ids, "no strict protected gain")
    with tempfile.TemporaryDirectory(prefix="zxsh-native-admission-") as authenticated:
        path=Path(authenticated)/"passing.txt"
        path.write_bytes(inputs["passing.txt"])
        with contextlib.redirect_stdout(sys.stderr):
            require(parity["passing_ratchet"](ids,sorted(recorded),[],False,path,platform_name=PLATFORM)
                    == parity["Ratchet"].NEW,"read-only ratchet rejected")
        require(path.read_bytes()==inputs["passing.txt"],"read-only ratchet wrote data")
    output={"schema":1,"admission":"verified","disposition":"hold_changed_gaps" if changed else "native_proposal_eligible",
            "source":lock["source"],"tree":lock["tree"],"target":lock["target"],"fixtures":info,
            "native_ids":len(inventory),"protected":len(protected),"protected_lost":0,"prospective":len(ids),
            "prospective_ids_sha256":sha("".join(k+"\n" for k in sorted(ids)).encode()),"gaps":dict(Counter(gaps.values())),
            "changed_gaps":changed,"canonical_write":False,"proposal":None}
    if proposal and not changed:
        output["proposal"]=scratch_proposal(parity,ids,recorded,inputs["passing.txt"])
        require(checked(directory/"passing.txt",lock["inputs"]["passing.txt"])==inputs["passing.txt"],
                "canonical input changed")
    return output


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory",type=Path)
    parser.add_argument("--lock-sha256",required=True)
    parser.add_argument("--proposal",action="store_true",help="native-only scratch proposal when no changed gaps")
    arg=parser.parse_args()
    try:
        lock_file=arg.directory/"lock.json"
        require(lock_file.is_file() and not lock_file.is_symlink() and digest_ok(arg.lock_sha256), "invalid admission lock")
        raw=lock_file.read_bytes()
        require(sha(raw)==arg.lock_sha256,"admission lock SHA-256 mismatch")
        result=admit(arg.directory,read_json(raw),runpy.run_path(str(PARITY)),proposal=arg.proposal)
    except (ValueError, OSError, KeyError, TypeError, IndexError, tarfile.TarError, zipfile.BadZipFile) as e:
        print(f"archive admission refused: {e}",file=sys.stderr)
        return 2
    print(json.dumps(result,indent=2))
    return int(result["disposition"]!="native_proposal_eligible")


if __name__=="__main__":
    sys.exit(main())
