"""Same retained product, corrected proof mapper; no product build or ratchet."""
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def blob(path):
    data = path.read_bytes()
    return hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data, usedforsecurity=False).hexdigest()


def git(root, *args):
    return subprocess.check_output(["git", "-C", str(root), *args], text=True).strip()


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    require(spec is not None and spec.loader is not None, "module loading")
    result = importlib.util.module_from_spec(spec)
    sys.modules[name] = result
    spec.loader.exec_module(result)
    return result


def regular_copy(src, dst):
    require(src.is_file() and not src.is_symlink(), f"not regular {src}")
    shutil.copyfile(src, dst)


def reference_hold_witness(reference, bins, ids, out):
    """Actual pinned Rust reference execution is mandatory for a surprise pass."""
    if not ids:
        return {"selected": [], "passed": True, "executed": False}
    with tempfile.TemporaryDirectory(dir=out.parent, prefix="known-hold-reference-") as tmp:
        work=Path(tmp)
        project=work/"project"
        project.mkdir()
        home, temp=work/"home", work/"tmp"
        home.mkdir(); temp.mkdir()
        for name in sorted({i.partition("::")[0] for i in ids}):
            source=reference/name
            dest=project/name
            dest.parent.mkdir(parents=True, exist_ok=True)
            regular_copy(source,dest)
        ids_path=work/"ids.json"
        events=work/"events.jsonl"
        ids_path.write_text(json.dumps(ids)+"\n")
        argv=[str(bins/"xsht"),"test","--jobs","1","--exact-ids-file",str(ids_path),"--events-jsonl",str(events)]
        env={"HOME":str(home),"TMPDIR":str(temp),"PATH":f"{bins}:/usr/local/bin:/usr/bin:/bin","LC_ALL":"C","XSH_PREPARED_CACHE":"off"}
        try:
            run=subprocess.run(argv,cwd=project,env=env,stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=180)
            status,stdout,stderr=run.returncode,run.stdout,run.stderr
        except subprocess.TimeoutExpired as exc:
            status,stdout,stderr=124,exc.stdout or b"",exc.stderr or b""
        (out/"known-hold-reference.stdout").write_bytes(stdout)
        (out/"known-hold-reference.stderr").write_bytes(stderr)
        (out/"known-hold-reference.argv.json").write_text(json.dumps(argv)+"\n")
        (out/"known-hold-reference.status").write_text(f"{status}\n")
        if not events.is_file() or events.is_symlink():
            return {"selected":ids,"passed":False,"executed":True,"status":status}
        regular_copy(events,out/"known-hold-reference.events.jsonl")
        try:
            data=[json.loads(line) for line in events.read_text().splitlines()]
            starts=[x for x in data if x["event"]=="run_started"]
            begins=[x for x in data if x["event"]=="case_started"]
            done=[x for x in data if x["event"]=="case_finished"]
            ends=[x for x in data if x["event"]=="run_finished"]
            ok=(status==0 and len(starts)==len(ends)==1 and sorted(starts[0]["selected"])==sorted(ids)
                and sorted(x["case_id"] for x in begins)==sorted(ids) and sorted(x["case_id"] for x in done)==sorted(ids)
                and all(x["outcome"]=="passed" for x in done) and ends[0]["selected"]==ends[0]["completed"]==len(ids)
                and ends[0]["status"]==0 and len({x["run_id"] for x in data})==1 and all(x["schema"]==1 for x in data))
        except (ValueError, KeyError, TypeError, OSError):
            ok=False
        return {"selected":ids,"passed":bool(ok),"executed":True,"status":status}


def main():
    mode = sys.argv[1]
    candidate, reference, driver, out = map(Path, sys.argv[2:])
    m = json.loads((driver / "selection.json").read_text())
    p, r, mapper = m["product"], m["reference"], m["mapper"]
    require(mode in {"module", "structural", "applet"}, "unknown scope")
    require(os.geteuid() == 1000 and os.getegid() == 1000, "fixture UID/GID")
    require("CapEff:\t0000000000000000" in Path("/proc/self/status").read_text(), "nonempty capabilities")
    require(Path.cwd() == candidate and not out.exists() and not out.is_symlink(), "fixture cwd or output")
    out.mkdir(mode=0o700)
    require(git(candidate, "rev-parse", "HEAD") == p["source"] and git(candidate, "rev-parse", "HEAD^{tree}") == p["tree"], "candidate source")
    require(git(reference, "rev-parse", "HEAD") == r["source"], "reference source")
    require(not git(candidate, "status", "--porcelain", "--untracked-files=all") and not git(reference, "status", "--porcelain", "--untracked-files=all"), "dirty source")
    for name, expected in [
        ("zxsh-parity.py", mapper["blob"]), ("zxsh_native.py", mapper["helper_blob"]),
        ("core-runtime.py", mapper["core_runtime_blob"]),
        ("prior-selection.json", mapper["selection_blob"]),
    ]:
        require(blob(driver / name) == expected, f"wrong proof input {name}")
    prior = json.loads((driver / "prior-selection.json").read_text())
    require(m["structural51"] == prior["native"]["protected_default"] + prior["native"]["original_in_place"] + prior["native"]["pattern_previously_unsupported"], "changed original structural selection")
    canonical = candidate / f'apps/zxsh/compat/inventory/linux-x86-64-musl/{r["source"]}/reference.json'
    require(blob(canonical) == r["canonical_receipt_blob"] and blob(canonical.with_name("tests.tsv")) == r["canonical_inventory_blob"], "canonical inputs")
    passing = candidate / f'apps/zxsh/compat/progress/linux-x86-64-musl/{r["source"]}/passing.txt'
    require(blob(passing) == r["canonical_passing_blob"], "canonical protection")
    inventory = dict(line.split("\t") for line in canonical.with_name("tests.tsv").read_text().splitlines()[1:])
    require(m["applet28"] == [i for i in inventory if i.startswith("tests/xsh/lint-commands.xsh::")], "changed applet scope")
    require(len(inventory) == 18939 and len(m["structural51"]) == len(set(m["structural51"])) == 51
            and len(m["applet28"]) == len(set(m["applet28"])) == 28, "canonical denominators")
    for path, expected in m["fixture_blobs"].items():
        require(blob(reference / path) == expected, f"fixture source {path}")

    candidate_bin = candidate / "zig-out/bin"
    reference_bin = reference / f'target/{r["target"]}/{r["profile"]}'

    def check_products():
        for base, product in ((candidate_bin, p), (reference_bin, r)):
            for name, (sha, size) in product["products"].items():
                path = base / name
                require(path.is_file() and not path.is_symlink() and path.stat().st_size == size and digest(path) == sha, f"wrong binary {name}")
    check_products()
    require(subprocess.check_output([str(candidate_bin / "zxsh"), "--version"], text=True).strip().endswith(f' ({p["source"]})'), "candidate banner")

    # Keep the real product checkout immutable. The separately authenticated
    # proof mapper has the same runtime source but one script-only correction.
    # Rebind its repository context, never its comparison/diagnostic functions.
    parity = module("zxsh_parity_retained_mapper", driver / "zxsh-parity.py")
    core = module("zxsh_core_retained", driver / "core-runtime.py")
    parity.bind_native_copy_pins({candidate_bin / name: item[0] for name, item in p["products"].items()})
    require(core.SOURCE == p["source"] and core.TREE == p["tree"] and core.REFERENCE == r["source"], "core proof product binding")
    parity.ROOT = candidate
    parity.APP = candidate / "apps/zxsh"
    parity.PINS = parity.APP / "compat/pins.json"
    parity.SELECTION = parity.APP / "parity/selection.tsv"
    parity.PROGRESS = parity.APP / "compat/progress"
    parity.FRONTIER = parity.PROGRESS / "frontier.tsv"
    parity.PASSING = parity.PROGRESS / "passing.txt"
    parity.SCRATCH = candidate / ".work/tmp/zxsh-parity"
    parity.TESTS = parity.APP / "compat/inventory/tests.tsv"
    parity.XSH_REPO = reference
    os.environ["XSH_REPO"] = str(reference)
    require(not git(candidate, "status", "--porcelain", "--untracked-files=all"), "dirty candidate before replay")
    (out / "identity.json").write_text(json.dumps({
        "source": p["source"], "tree": p["tree"], "product_artifact": p["artifact"],
        "products": p["products"], "reference": r, "mapper": mapper,
        "scope": mode, "origin": "retained_build_artifact_exploratory_proof", "build": False,
    }, indent=2) + "\n")

    # Observe real harness invocations without changing argv, environment,
    # deadlines, events or result. Capture each before the harness discards.
    called = parity.observe_tool
    counter = 0
    def record(*args, **kwargs):
        nonlocal counter
        result = called(*args, **kwargs)
        argv = list(args[1])
        event_bytes = None
        if "--events-jsonl" in argv:
            path = Path(argv[argv.index("--events-jsonl") + 1])
            if path.is_file() and not path.is_symlink():
                require(path.resolve().is_relative_to((candidate / ".work").resolve()), "event file outside private checkout")
                event_bytes = path.read_bytes().hex()
        row = {"ordinal": counter, "tool": str(args[0]), "argv": [str(x) for x in argv],
               "observation": core.observation(result), "events_hex": event_bytes}
        with (out / "actual-invocations.jsonl").open("a") as f:
            f.write(json.dumps(row) + "\n")
        counter += 1
        return result
    parity.observe_tool = record

    if mode == "module":
        require(core.NATIVE == m["module7"] and len(core.NATIVE) == 7, "changed module selection")
        with parity.TargetTree.readers:
            parity.TargetTree.readers.callback(parity.TargetTree.trees.clear)
            tree = parity.TargetTree.at(r["source"])
            run = parity.new_native_run_dir(None, parity.LINUX)
            try:
                rows = core.native_focus(parity, tree, reference_bin, candidate_bin, run, out)
            finally:
                parity.discard(run)
        actual = {x["id"]: x["verdicts"].get(x["id"]) for x in rows}
        known = {i: "unsupported" for i, expected in m["module7"].items() if expected == "known-unsupported"}
        intended = set(m["module7"]) - set(known)
        require(len(known)==3 and len(intended)==4, "module known hold identities")
        unresolved = {i: actual.get(i) for i in known if actual.get(i) != "match"}
        ok = (len(rows)==7 and set(actual)==set(m["module7"])
              and all(x["accepted"] and len(x["observed"])==2 and not x["errors"] for x in rows)
              and all(actual[i]=="match" for i in intended)
              and all(verdict==known[i] for i,verdict in unresolved.items()))
        partial_ok = ok
        full = ok and not unresolved
        partial = {"attempted":7,"intended_required":4,"intended_passed":sum(actual.get(i)=="match" for i in intended),
                   "known_attempted":known,"known_unresolved":unresolved,
                   "diagnostic_partial_accepted":bool(partial_ok),"full_strict_accepted":bool(full)}
        (out / "partial-diagnostic.json").write_text(json.dumps(partial,indent=2)+"\n")
        status = 0 if ok else 1
    else:
        ids = m["structural51"] if mode == "structural" else m["applet28"]
        files = sorted({i.partition("::")[0] for i in ids})
        receipt_dir = parity.SCRATCH / "receipts"
        before = set(receipt_dir.glob("*.json"))
        sys.argv = ["zxsh-parity-mapper-proof", "--native", str(candidate_bin / "zxsht"),
                    "--reference", str(reference_bin / "xsh"), "--reference-provenance", str(canonical)]
        for path in files:
            sys.argv += ["--native-only", path]
        # Supplied immutable artifact, not a local fresh build. Never pass
        # --candidate-from-build or a baseline/promotion mutation option.
        try:
            native_status = parity.cli()
        except SystemExit as error:
            native_status = int(error.code) if isinstance(error.code, int) else 2
        after = set(receipt_dir.glob("*.json")) - before
        (out / "native.status").write_text(f"{native_status}\n")
        ok = False
        partial_ok = False
        partial = {"attempted": len(ids), "classification": "missing raw receipt"}
        if len(after) == 1:
            receipt_path = next(iter(after))
            regular_copy(receipt_path, out / "native.json")
            receipt = json.loads(receipt_path.read_text())
            actual = {}
            duplicate = False
            for case in receipt["cases"]:
                for i, value in case["tests"].items():
                    duplicate |= i in actual
                    actual[i] = value
            counts = receipt["counts"]
            ok = (native_status == 0 and receipt["class"] == "exploratory"
                  and receipt["bpoz"]["revision"] == p["source"] and receipt["bpoz"]["tree"] == p["tree"] and not receipt["bpoz"]["dirty"]
                  and receipt["candidate"]["sha256"] == p["products"]["zxsht"][0]
                  and receipt["reference"]["sha256"] == r["products"]["xsh"][0]
                  and not duplicate and set(actual) == set(ids) and all(value == "passed" for value in actual.values())
                  and counts["tests"] == len(ids) and counts["passed"] == len(ids) and counts["ratchet"] == "held"
                  and all(counts[key] == 0 for key in ("differ", "rejected", "missing", "extra", "spurious", "needs_environment", "unsupported", "skipped")))
            known = m["structural_known_holds"] if mode == "structural" else {}
            require((mode=="applet" and not known) or (len(known)==4 and set(known)<=set(ids) and len(ids)==51
                    and m["structural_expected_intended_matches"]==47 and all(v=="unsupported" for v in known.values())), "known hold identity")
            surprise = sorted(i for i in known if actual.get(i)=="passed")
            reference_hold = reference_hold_witness(reference,reference_bin,surprise,out)
            intended = [i for i in ids if i not in known]
            unresolved = {i:actual.get(i) for i in known if actual.get(i)!="passed"}
            partial_ok = (receipt["class"]=="exploratory" and receipt["bpoz"]["revision"]==p["source"]
                and receipt["bpoz"]["tree"]==p["tree"] and not receipt["bpoz"]["dirty"]
                and receipt["candidate"]["sha256"]==p["products"]["zxsht"][0] and receipt["reference"]["sha256"]==r["products"]["xsh"][0]
                and not duplicate and set(actual)==set(ids) and all(actual[i]=="passed" for i in intended)
                and all(verdict==known[i] for i,verdict in unresolved.items()) and reference_hold["passed"]
                and counts["tests"]==len(ids) and counts["passed"]==len(ids)-len(unresolved) and counts["unsupported"]==len(unresolved)
                and counts["ratchet"]=="held" and all(counts[key]==0 for key in ("differ","rejected","missing","extra","spurious","needs_environment","skipped"))
                and (native_status==0 or (native_status==1 and bool(unresolved))))
            # A surprise pass must be independently confirmed even if the old full gate would otherwise be green.
            ok = ok and partial_ok and not unresolved
            partial = {"attempted":len(ids),"intended_required":len(intended),"intended_passed":sum(actual.get(i)=="passed" for i in intended),
                       "known_attempted":known,"known_unresolved":unresolved,"surprise_pass_reference":reference_hold,
                       "diagnostic_partial_accepted":bool(partial_ok),"full_strict_accepted":bool(ok)}
            (out/"partial-diagnostic.json").write_text(json.dumps(partial,indent=2)+"\n")
            (out / "dispositions.json").write_text(json.dumps({"expected": ids, "actual": actual, "counts": counts, "accepted": ok}, indent=2) + "\n")
        status = 0 if ok else 1
    check_products()
    require(not git(candidate, "status", "--porcelain", "--untracked-files=all") and not git(reference, "status", "--porcelain", "--untracked-files=all"), "dirty source after replay")
    (out / "result.json").write_text(json.dumps({"scope": mode, "status": status, "passed_contract": status == 0,
        "native_invocations": counter, "product_hashes_unchanged": True,
        "diagnostic_partial_accepted": partial_ok, "partial": partial,
        "classification": "artifact-only focused proof, no release or canonical ratchet mutation"}, indent=2) + "\n")
    return status


if __name__ == "__main__":
    raise SystemExit(main())
