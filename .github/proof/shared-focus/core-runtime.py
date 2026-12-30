"""Exact combined core product focus. Existing native fixture is unchanged."""
from __future__ import annotations

import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys

SOURCE = "9ad594730c90b181fdb5d8577b4d7c68a2dcfd5e"
TREE = "3ec92a61ba363d6cfa3023bd344c5071229c0059"
REFERENCE = "b29303014216eda9e3ec3625f37d1b89d9003c34"
REF_HASHES = {
    "xsh": "f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc",
    "xsht": "31195b588f95abbe7d0a9678a82fcfe165e9e5ca032b5eac3f4054b7f39a0b6c",
    "xsh-test-helper": "dae281e5b2e8028673de55191186ac8995d98ffb05a71364546f5fe786bc24c1",
}
DISK = "tests/xsh/module-load-prepared-cache.xsh"
MODULE = "tests/xsh/stdlib/module.xsh"
INPLACE = "tests/xsh/in-place-error-parity.xsh"
PINNED_FILES = {
    DISK: "db747d19aacf3b9c8a7fda589f367399436bfc33",
    MODULE: "d373468b86eba8c44607e1a48b58625c82ab90ce",
    INPLACE: "8814933fc84f44b9e366e00de9605b21ce5969bd",
}
NATIVE = {
    DISK + "::test_module_load_reuses_a_cached_module_program": "match",
    DISK + "::test_module_load_build_failures_stay_catchable_with_a_warm_cache": "match",
    DISK + "::test_loaded_module_declarations_still_run_as_native_tests": "match",
    DISK + "::test_stream_producer_delegates_to_a_loaded_module_export": "known-unsupported",
    DISK + "::test_private_error_families_do_not_enter_the_importer_namespace": "known-unsupported",
    DISK + "::test_a_contract_family_does_not_meet_a_loaded_module_family_of_the_same_name": "known-unsupported",
    MODULE + "::test_module_load_reuses_checked_imports": "match",
}
FUSED_LEDGER = "0a28b86f6bfe9176d0eff6ae6f2cdcf4354b3dae"
FUSED_NAMES = {
    "body-context-message", "body-error", "body-nested", "body-observed",
    "body-plain-barrier", "body-pure-observed", "body-success", "body-try",
    "body-typed-control", "list-body-repropagate", "parse-body-observed",
    "parse-body-repropagate",
}
IMPORT_NAMES = {"import-eager", "import-observed"}
SHARED = '##! Shared.\n## Value.\nexport const value = 42\n'
CHECKED = '''##! Checked module.
use shared

## The shared value.
export let value: Int = shared.value

## Twice the shared value.
export proc doubled() -> Int {
  shared.value * 2
}
'''
REJECTED = '''##! Checked module.
use shared

## The shared value.
export let value: Int = "many"
'''
W9_SHARED = "##! Shared value.\n## The shared value.\nexport const value = 42\n"
W9_PLUGIN = "##! A plugin.\nuse shared\n## The exported value.\nexport let value: Int = shared.value\n"


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def digest(path: Path) -> str:
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def blob(data: bytes) -> str:
    return hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data,
                        usedforsecurity=False).hexdigest()


def git(path: Path, *args: str) -> str:
    return subprocess.check_output(["git", "-C", str(path), *args], text=True).strip()


def observation(o) -> dict:
    return {
        "termination": None if o.termination is None else [o.termination.kind, o.termination.value],
        "stdout_hex": o.stdout.hex(), "stderr_hex": o.stderr.hex(),
        "runner_pid": o.runner_pid, "problems": list(o.problems), "watchdog_only": o.watchdog_only,
    }


def read_events(path: Path) -> list:
    return [json.loads(line) for line in path.read_text().splitlines()] if path.is_file() else []


def exact_reference(row: dict, events: list, case_id: str) -> bool:
    return (row["termination"] == ["exit", 0] and not row["problems"] and not row["watchdog_only"]
            and [(e.get("case_id"), e.get("outcome")) for e in events if e.get("event") == "case_finished"] == [(case_id, "passed")]
            and not any(e.get("event") == "file_rejected" for e in events))


def record_file(path: Path, root: Path, *, content: bool = False) -> dict:
    require(path.resolve().is_relative_to(root.resolve()) and not path.is_symlink(), "evidence escaped private root")
    s = path.stat()
    require(stat.S_ISREG(s.st_mode), "nonregular cache/trace evidence")
    require(s.st_size <= 16 * 1024 * 1024, "oversized focused evidence")
    raw = path.read_bytes()
    return {"path": path.relative_to(root).as_posix(), "inode": s.st_ino, "mtime_ns": s.st_mtime_ns,
            "bytes": len(raw), "mode": oct(stat.S_IMODE(s.st_mode)), "sha256": sha(raw),
            **({"raw_hex": raw.hex()} if content else {})}


def module_images(root: Path, *, nested: bool = True) -> list[dict]:
    if not root.exists():
        return []
    paths = root.rglob("*.module.xshprep") if nested else root.glob("*.module.xshprep")
    return [record_file(p, root) for p in sorted(paths)]


def script_images(root: Path) -> list[dict]:
    if not root.exists():
        return []
    return [record_file(p, root) for p in sorted(root.iterdir())
            if p.name.endswith((".whole.xshprep", ".zxshprep"))]


def trace_record(path: Path, root: Path, *, candidate: bool) -> dict:
    row = record_file(path, root, content=True)
    lines = bytes.fromhex(row["raw_hex"]).decode().splitlines()
    selected = [line.split("\t") for line in lines if "/shared.xsh" in line]
    events = [r[6] for r in selected]
    row.update({"shared_events": events, "checked": events.count("checked"), "check_hit": events.count("check_hit")})
    if candidate:
        require(lines and lines[0].split("\t")[0:2] == ["W9CACHE", "2"], "missing W9 actual trace")
        rows = [l.split("\t") for l in lines]
        require(all(len(r) == 13 for r in rows), "trace column count")
        require([int(r[3]) for r in rows] == list(range(len(rows))), "trace sequence")
        require(len({r[2] for r in rows}) == 1 and len({r[4] for r in rows}) == 1, "trace ownership")
        require(events == ["requested", "prepared", "checked"] + ["requested", "reuse", "check_hit"] * 4,
                "wrong shared actual events")
        paths = {json.loads(r[7]) for r in selected}
        require(len(paths) == 1 and len({r[8] for r in selected}) == 1, "changed checked fact identity")
        source = Path(next(iter(paths)))
        require(source.resolve().is_relative_to(root.resolve()) and not source.is_symlink()
                and source.name == "shared.xsh" and source.read_bytes() == W9_SHARED.encode(), "wrong checked leaf")
        require(all(r[9:13] == ["0", "1", "User", "Str"] for r in selected), "wrong fact role/domain/range")
        row.update({"owner": rows[0][4], "pid": rows[0][2], "source_id": selected[0][8],
                    "source_sha256": digest(source), "domain": "Str", "role": "User"})
    require(row["checked"] == 1 and row["check_hit"] == 4, "wrong shared trace counts")
    return row


def native_focus(parity, tree, reference: Path, candidate: Path, run: Path, evidence: Path) -> list[dict]:
    tools = parity.native_tools(candidate / "zxsht", run / "tools")
    rows = []
    original_observe = parity.observe_tool
    for i, (case_id, expectation) in enumerate(NATIVE.items()):
        path = case_id.partition("::")[0]
        files = tree.native_files(path)
        base = parity.native_file_dir(run, path, f"case-{i}")
        base.mkdir()
        observed, errors = [], []
        verdicts = {}
        def record(*args, **kwargs):
            result = original_observe(*args, **kwargs)
            observed.append({"argv": list(args[1]), "observation": observation(result)})
            return result
        parity.observe_tool = record
        try:
            verdicts = parity.witness_file_verdicts(reference / "xsht", tools, path,
                         [parity.Witness(case_id)], files, base, os.environ)
        except (OSError, ValueError, subprocess.CalledProcessError) as error:
            errors.append(str(error))
        finally:
            parity.observe_tool = original_observe
        ref_events, new_events = read_events(base / "reference-events.jsonl"), read_events(base / "events.jsonl")
        verdict = verdicts.get(case_id)
        accepted = False
        if len(observed) == 2:
            new, ref = observed[0]["observation"], observed[1]["observation"]
            accepted = (not errors and exact_reference(ref, ref_events, case_id)
                        and set(verdicts) == {case_id} and not new["problems"] and not new["watchdog_only"]
                        and (verdict == "match" or (expectation == "known-unsupported" and verdict == "unsupported")))
            if verdict == "match":
                accepted = accepted and exact_reference(new, new_events, case_id)
        else:
            errors.append("not exactly two actual observations")
        tmp = base / "work" / "tmp"
        refusal_evidence = None
        if verdict == "unsupported":
            # Same existing classifier evidence, not a new normalization.
            # The only allowed cases are the three predeclared prior gaps.
            file_refused = any(e.get("event") == "file_rejected" and e.get("reason") == "unsupported" for e in new_events)
            finished = [e for e in new_events if e.get("event") == "case_finished" and e.get("case_id") != path]
            nested_refused = False
            if tmp.is_dir() and len(observed) == 2:
                pid = observed[0]["observation"]["runner_pid"]
                if type(pid) is int:
                    captured = parity.completed_captures(tmp, finished, pid)
                    if captured is not None:
                        nested_refused = case_id in parity.captured_preparation_refusals(captured)
            failure_refused = any(e.get("case_id") == case_id and e.get("outcome") == "failed"
                                  and "err[zxsh.unsupported]" in parity.failure_detail(e) for e in finished)
            refusal_evidence = {"file_rejected_unsupported": file_refused,
                                "nested_preparation_refused": nested_refused,
                                "unsupported_failure_detail": failure_refused}
            accepted = accepted and any(refusal_evidence.values())
        images, captures, traces = [], [], []
        try:
            images = module_images(tmp)
            captures = [record_file(p, tmp, content=True) for p in sorted(tmp.rglob("zxsh-invocations.json"))] if tmp.exists() else []
            if i in (0, 1) and verdict == "match":
                accepted = accepted and len(images) == 1 and all(int(r["mode"], 8) & 0o077 == 0 for r in images)
            if i == 6:
                paths = sorted(tmp.rglob("trace.tsv"))
                require(len(paths) == 1, "W9 original native trace missing or ambiguous")
                traces.append(record_file(paths[0], tmp, content=True))
                if verdict == "match":
                    traces[-1] = trace_record(paths[0], tmp, candidate=True)
        except (OSError, ValueError) as error:
            errors.append(str(error))
            accepted = False
        row = {"id": case_id, "prior": expectation, "verdicts": verdicts, "accepted": accepted,
               "source_blob": PINNED_FILES[path], "observed": observed, "errors": errors,
               "reference_events": ref_events, "candidate_events": new_events,
               "unsupported_refusal_evidence": refusal_evidence,
               "images": images, "captures": captures, "trace": traces}
        rows.append(row)
        (evidence / "module-native.json").write_text(json.dumps(rows, indent=2) + "\n")
        print(f"native {case_id}: {verdict}, {'admitted' if accepted else 'FAIL'}", flush=True)
    return rows


def direct(parity, binary: Path, fixture: Path, name: str, env: dict[str, str], source: bytes, *, relative: bool = False) -> dict:
    fixture.mkdir(parents=True, exist_ok=True)
    tmp = fixture / "tmp"
    tmp.mkdir(exist_ok=True)
    script = fixture / name
    if not script.exists() or script.read_bytes() != source:
        script.write_bytes(source)
    # Same private direct fixture environment throughout an arm. No native
    # test runner observation, TMPDIR or fixture policy is altered.
    child = subprocess.Popen([str(binary), name if relative else str(script)], cwd=fixture,
                             env={"PATH": parity.SYSTEM_PATH, "HOME": str(fixture),
                                  "TMPDIR": str(tmp), "LANG": "C.UTF-8", "LC_ALL": "C.UTF-8", **env},
                             stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                             start_new_session=True, restore_signals=True)
    problems = []
    out = parity.collect(child, 30, problems)
    return {"status": out.status, "stdout_hex": out.stdout.hex(), "stderr_hex": out.stderr.hex(),
            "problems": problems, "watchdog_only": out.watchdog_only, "script_sha256": sha(source)}


def normalized(row: dict, root: Path) -> tuple:
    err = bytes.fromhex(row["stderr_hex"])
    err = re.sub(rb"(?m)^executable: [^\r\n]*$", b"executable: zxsh", err)
    err = err.replace(os.fsencode(root / "t.xsh"), b"t.xsh")
    return row["status"], bytes.fromhex(row["stdout_hex"]), err


def fused_focus(parity, tree, reference: Path, candidate: Path, run: Path, evidence: Path, ledger: Path) -> list[dict]:
    raw = ledger.read_bytes()
    require(blob(raw) == FUSED_LEDGER, "changed frozen fused reference ledger")
    data = json.loads(raw)
    controls = {r["name"]: r for r in data["controls"]}
    require({r["name"] for r in data["controls"] if r["unit_control"]} == FUSED_NAMES, "wrong fused twelve controls")
    rows = []
    # Twelve already scoped ordinary body controls, plus two actual imported
    # calls; defaults are deliberately not represented as fixed.
    for name in sorted(FUSED_NAMES | IMPORT_NAMES):
        item = controls[name]
        source = item["source"].encode()
        require(sha(source) == item["source_sha256"], "fused source changed")
        recorded = item["rust"]
        expected = (recorded["status"], recorded["stdout"].encode(), recorded["stderr"].encode())
        observed = {}
        for arm, binary in (("rust", reference / "xsh"), ("zig", candidate / "zxsh")):
            root = run / f"fused-{name}-{arm}"
            root.mkdir()
            if name in IMPORT_NAMES:
                helper = controls["helper"]
                material = helper["source"].encode()
                require(sha(material) == helper["source_sha256"], "import helper changed")
                (root / "helper.xsh").write_bytes(material)
            # The previous independent exact replay identified one path-owner
            # fixture issue for import-eager, not a compiler exception. Reuse
            # only that actual relative command and require exact raw fields.
            row = direct(parity, binary, root, "t.xsh", {}, source,
                         relative=(name == "import-eager"))
            observed[arm] = row
            if name == "import-eager":
                require(sha((root / "t.xsh").read_bytes()) == item["source_sha256"]
                        and sha((root / "helper.xsh").read_bytes()) == controls["helper"]["source_sha256"],
                        "import-eager private sources changed")
                err = bytes.fromhex(row["stderr_hex"])
                executable = b"executable: " + os.fsencode(binary) + b"\n"
                owner = b"  1. proc " + os.fsencode(root / "helper.xsh") + b".read at t.xsh:2:9-2:24\n"
                require(err.count(executable) == 1 and err.count(owner) == 1,
                        "import-eager exact executable and owner fields missing or duplicated")
                norm = (row["status"], bytes.fromhex(row["stdout_hex"]),
                        err.replace(executable, b"executable: zxsh\n", 1)
                           .replace(owner, b"  1. proc helper.xsh.read at t.xsh:2:9-2:24\n", 1))
                row["approved_exact_fixture_binding"] = {"helper": str(root / "helper.xsh"),
                                                        "executable": str(binary)}
            else:
                norm = normalized(row, root)
            observed[arm]["normalized"] = [norm[0], norm[1].hex(), norm[2].hex()]
        admitted = all(not row["problems"] and not row["watchdog_only"] and
                       tuple(row["normalized"]) == (expected[0], expected[1].hex(), expected[2].hex())
                       for row in observed.values())
        rows.append({"name": name, "scope": "body" if name in FUSED_NAMES else "import", "accepted": admitted,
                     "source_sha256": item["source_sha256"], "observed": observed})
        (evidence / "fused-focus.json").write_text(json.dumps(rows, indent=2) + "\n")
        print(f"fused {name}: {'match' if admitted else 'FAIL'}", flush=True)
    # Independently execute all six body forms frozen in the unchanged
    # upstream test. Its seventh default expression remains an open gap.
    original = tree.read(INPLACE).decode()
    test = original.split("test test_method_failure_in_enclosing_expressions { |ctx|", 1)[1].split("\npure choose(", 1)[0]
    template = re.search(r'let source = r"""(.*?)"""', test, re.S)
    items = re.findall(r'\{body: ("(?:\\.|[^"\\])*"), span: ("[^"]+"), context: ("(?:\\.|[^"\\])*")\}', test)
    require(template is not None and len(items) == 6, "original body capability inventory changed")
    for i, triple in enumerate(items):
        body, span, context = (json.loads(v) for v in triple)
        material = template.group(1).replace("BODY", body).encode()
        observed = {}
        for arm, binary in (("rust", reference / "xsh"), ("zig", candidate / "zxsh")):
            root = run / f"original-body-{i}-{arm}"
            root.mkdir()
            result = direct(parity, binary, root, "t.xsh", {}, material)
            norm = normalized(result, root)
            result["normalized"] = [norm[0], norm[1].hex(), norm[2].hex()]
            observed[arm] = result
        rust, zig = observed["rust"], observed["zig"]
        stderr = bytes.fromhex(rust["normalized"][2])
        accepted = (rust["normalized"] == zig["normalized"] and rust["status"] == 3 and
                    rust["stdout_hex"] == "" and all(not r["problems"] and not r["watchdog_only"] for r in observed.values()) and
                    f"err: index-out-of-bounds: list index 0 is out of bounds{context}\n".encode() in stderr and
                    f"{span}\ncall path:\n  1. proc read at ".encode() in stderr and b":4:9-4:17\n" in stderr)
        rows.append({"name": f"original-body-{i}", "scope": "original-body", "accepted": accepted,
                     "original_source_blob": PINNED_FILES[INPLACE], "source_sha256": sha(material), "observed": observed})
        (evidence / "fused-focus.json").write_text(json.dumps(rows, indent=2) + "\n")
        print(f"fused original-body-{i}: {'match' if accepted else 'FAIL'}", flush=True)
    return rows


def loader(module: Path) -> bytes:
    return ('''type Checked = module {
  export let value: Int
  export proc doubled() -> Int
}
match module.load(p"''' + str(module) + '''") {
  Ok(loaded) => {
    let checked = loaded.require(Checked)?
    print f"loaded {checked.value} {checked.doubled()}"
  }
  Err(error) => print f"error {error.message}"
}
print "after"
''').encode()


def scoped_loader(module: Path, scoped: str) -> bytes:
    return ('''type Checked = module {
  export let value: Int
  export proc doubled() -> Int
}
env ({XSH_PREPARED_CACHE: "''' + scoped + '''"}) {
  let checked = module.load(p"''' + str(module) + '''")?.require(Checked)?
  print f"loaded {checked.value} {checked.doubled()}"
}
''').encode()


def assert_output(row: dict, stdout: bytes) -> bool:
    return (row["status"] == 0 and not row["problems"] and not row["watchdog_only"]
            and bytes.fromhex(row["stdout_hex"]) == stdout and row["stderr_hex"] == "")


def cache_focus(parity, reference: Path, candidate: Path, run: Path, evidence: Path) -> list[dict]:
    rows = []
    for arm, binary in (("rust", reference / "xsh"), ("zig", candidate / "zxsh")):
        root = run / f"disk-{arm}"
        root.mkdir()
        module, shared, cache = root / "checked.xsh", root / "shared.xsh", root / "cache"
        module.write_text(CHECKED)
        shared.write_text(SHARED)
        env = {"XSH_MODULE_PATH": str(root)}
        source = loader(module)
        def step(name, mode, *, material=source):
            result = direct(parity, binary, root, "loader.xsh", {**env, "XSH_PREPARED_CACHE": mode}, material)
            result.update({"arm": arm, "stage": name, "images": module_images(cache, nested=False),
                           "script_images": script_images(cache),
                           "module_sha256": digest(module), "shared_sha256": digest(shared)})
            rows.append(result)
            (evidence / "module-direct.json").write_text(json.dumps(rows, indent=2) + "\n")
            return result
        fresh = step("fresh-off", "off")
        cold = step("absolute-cold", str(cache))
        warm = step("absolute-warm-1", str(cache))
        warm2 = step("absolute-warm-2", str(cache))
        expected = b"loaded 42 84\nafter\n"
        require(all(assert_output(r, expected) for r in (fresh, cold, warm, warm2)), f"{arm}: cold/warm output")
        require(not fresh["images"] and len(cold["images"]) == len(warm["images"]) == len(warm2["images"]) == 1,
                f"{arm}: actual cache image count")
        require(warm["images"] == warm2["images"] and cold["images"][0]["path"] == warm["images"][0]["path"],
                f"{arm}: warm image identity not stable")
        kept = warm2["images"]
        script_kept = warm2["script_images"]
        require(warm["script_images"] == script_kept, f"{arm}: existing script cache not stable")
        require(all(int(r["mode"], 8) & 0o077 == 0 for r in kept), f"{arm}: nonprivate image")
        module.write_text(REJECTED)
        rejected_off = step("rejected-off", "off")
        rejected_on = step("rejected-warm", str(cache))
        require(rejected_off["status"] == rejected_on["status"] == 0 and
                not rejected_off["problems"] and not rejected_on["problems"] and
                rejected_off["stdout_hex"] == rejected_on["stdout_hex"] and
                rejected_off["stderr_hex"] == rejected_on["stderr_hex"] and
                bytes.fromhex(rejected_on["stdout_hex"]).startswith(f"error module `{module}` failed to check: ".encode()) and
                bytes.fromhex(rejected_on["stdout_hex"]).endswith(b"\nafter\n") and
                rejected_on["images"] == kept, f"{arm}: rejected build rewrote cache or changed catchable output")
        module.write_text(CHECKED)
        shared.write_text(SHARED.replace("42", "43"))
        changed = step("changed-shared", str(cache))
        require(assert_output(changed, b"loaded 43 86\nafter\n") and len(changed["images"]) == 2 and
                kept[0] in changed["images"], f"{arm}: changed import invalidation")
        # Repair one actual private fixture image. This never touches user
        # files or the canonical store; the corrupt bytes must not be reused.
        new = next(x for x in changed["images"] if x["path"] != kept[0]["path"])
        image_path = cache / new["path"]
        require(image_path.resolve().is_relative_to(cache.resolve()) and not image_path.is_symlink(), "unsafe image test path")
        image_path.write_bytes(b"invalid-module-image")
        corrupted = module_images(cache, nested=False)
        repaired = step("corrupt-repair", str(cache))
        repaired["corrupt_preimage"] = corrupted
        (evidence / "module-direct.json").write_text(json.dumps(rows, indent=2) + "\n")
        second = step("corrupt-repair-warm", str(cache))
        require(assert_output(repaired, b"loaded 43 86\nafter\n") and assert_output(second, b"loaded 43 86\nafter\n") and
                len(repaired["images"]) == 2 and kept[0] in repaired["images"] and
                repaired["images"] != corrupted and repaired["images"] == second["images"] and
                all(r["sha256"] != sha(b"invalid-module-image") for r in repaired["images"]), f"{arm}: corrupt image not repaired/stable")
        require(all(row["script_images"] == script_kept for row in (rejected_on, changed, repaired, second)),
                f"{arm}: module path changed existing script image identities")
        # Preserve the exact prior direct scope probes as separate fresh
        # cache roots, not any changes to the original native fixture env.
        scope_root = run / f"scope-{arm}"
        scope_root.mkdir()
        scoped_module = scope_root / "checked.xsh"
        scoped_module.write_text(CHECKED)
        (scope_root / "shared.xsh").write_text(SHARED)
        outer, inner = scope_root / "outer", scope_root / "inner"
        for stage, process, scoped, expected_count in (("process-off-scope-on", "off", str(inner), 0),
                                                       ("process-on-scope-off", str(outer), "off", 1)):
            r = direct(parity, binary, scope_root, "scoped.xsh",
                       {"XSH_MODULE_PATH": str(scope_root), "XSH_PREPARED_CACHE": process},
                       scoped_loader(scoped_module, scoped))
            r.update({"arm": arm, "stage": stage, "outer_images": module_images(outer, nested=False),
                      "inner_images": module_images(inner, nested=False)})
            rows.append(r)
            (evidence / "module-direct.json").write_text(json.dumps(rows, indent=2) + "\n")
            require(assert_output(r, b"loaded 42 84\n") and len(r["outer_images"]) == expected_count and
                    not r["inner_images"], f"{arm}: scoped cache intent")
        # Actual W9 direct child output and trace, independent of original
        # native test's captured assertions.
        w9 = run / f"w9-{arm}"
        w9.mkdir()
        (w9 / "shared.xsh").write_text(W9_SHARED)
        for n in "abcde":
            (w9 / (n + ".xsh")).write_text(W9_PLUGIN)
        trace = w9 / "trace.tsv"
        script = ('''type Plugin = module {
  export let value: Int
}
for name in ["a", "b", "c", "d", "e"] {
  let plugin = module.load(fp"''' + str(w9) + '''/{name}.xsh")?.require(Plugin)?
  print ${plugin.value}
}
''').encode()
        r = direct(parity, binary, w9, "main.xsh",
                   {"XSH_MODULE_PATH": str(w9), "XSH_W9_CACHE_TRACE": str(trace)}, script)
        require(assert_output(r, b"42\n42\n42\n42\n42\n"), f"{arm}: W9 actual child output")
        r.update({"arm": arm, "stage": "w9-direct", "trace": trace_record(trace, w9, candidate=(arm == "zig"))})
        rows.append(r)
        (evidence / "module-direct.json").write_text(json.dumps(rows, indent=2) + "\n")
    # Both implementations must produce identical actual outputs on the
    # fixture-derived stages, except normalized per-arm private path names.
    by_stage = {}
    for row in rows:
        key = row["stage"]
        root = run / (f"disk-{row['arm']}" if key not in {
            "process-off-scope-on", "process-on-scope-off", "w9-direct"} else
            (f"w9-{row['arm']}" if key == "w9-direct" else f"scope-{row['arm']}"))
        stdout = bytes.fromhex(row["stdout_hex"]).replace(os.fsencode(root), b"<FIXTURE>")
        stderr = bytes.fromhex(row["stderr_hex"]).replace(os.fsencode(root), b"<FIXTURE>")
        by_stage.setdefault(key, {})[row["arm"]] = (row["status"], stdout.hex(), stderr.hex())
    require(all(set(arms) == {"rust", "zig"} and arms["rust"] == arms["zig"] for arms in by_stage.values()),
            "actual cache/direct cross-reference output mismatch")
    return rows


def main() -> int:
    checkout, oracle, evidence, ledger_root = map(Path, sys.argv[1:])
    require(git(checkout, "rev-parse", "HEAD") == SOURCE and git(checkout, "rev-parse", "HEAD^{tree}") == TREE, "wrong source")
    require(not git(checkout, "status", "--porcelain", "--untracked-files=all"), "dirty source")
    require(git(oracle, "rev-parse", "HEAD") == REFERENCE, "wrong oracle revision")
    products = checkout / "zig-out/bin"
    reference = oracle / "target/x86_64-unknown-linux-musl/verification"
    before = {n: digest(products / n) for n in ("zxsh", "zxsht", "xsh-test-helper")}
    require({n: digest(reference / n) for n in REF_HASHES} == REF_HASHES, "wrong reference bits")
    mapper = Path("/srv/bpoz-q/proof-mapper")
    require(blob((mapper / "zxsh-parity.py").read_bytes()) == "95010751685347df23dd0a6e31da2ad152a44d7c", "wrong proof mapper")
    require(blob((mapper / "zxsh_native.py").read_bytes()) == "d8cb9851ad45dbe15736bcd62c10c48e96cf7ab5", "wrong proof mapper dependency")
    spec = importlib.util.spec_from_file_location("zxsh_parity_core", mapper / "zxsh-parity.py")
    require(spec is not None and spec.loader is not None, "parity module unavailable")
    parity = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = parity
    spec.loader.exec_module(parity)
    parity.ROOT = checkout
    parity.APP = checkout / "apps/zxsh"
    parity.PINS = parity.APP / "compat/pins.json"
    parity.SELECTION = parity.APP / "parity/selection.tsv"
    parity.PROGRESS = parity.APP / "compat/progress"
    parity.FRONTIER = parity.PROGRESS / "frontier.tsv"
    parity.PASSING = parity.PROGRESS / "passing.txt"
    parity.SCRATCH = checkout / ".work/tmp/zxsh-parity"
    parity.TESTS = parity.APP / "compat/inventory/tests.tsv"
    parity.XSH_REPO = oracle
    os.environ["XSH_REPO"] = str(oracle)
    tree = parity.TargetTree.at(REFERENCE)
    for path, expected in PINNED_FILES.items():
        require(blob(tree.read(path)) == expected, f"pinned test source changed: {path}")
    run = parity.new_native_run_dir(None, parity.LINUX)
    evidence.mkdir(exist_ok=True)
    errors = {}
    results = {}
    # Keep remaining focused controls even if one class genuinely fails.
    for kind, action in (
        ("native", lambda: native_focus(parity, tree, reference, products, run, evidence)),
        ("cache", lambda: cache_focus(parity, reference, products, run, evidence)),
        ("fused", lambda: fused_focus(parity, tree, reference, products, run, evidence, ledger_root / "bpoz301-list-get-result-body-reference.json")),
    ):
        try:
            results[kind] = action()
        except (OSError, ValueError, subprocess.CalledProcessError) as error:
            errors[kind] = str(error)
            print(f"{kind} FAIL: {error}", flush=True)
    native = results.get("native", [])
    fused = results.get("fused", [])
    cache = results.get("cache", [])
    ok = (not errors and len(native) == 7 and all(r["accepted"] for r in native)
          and len(fused) == 20 and all(r["accepted"] for r in fused)
          and len(cache) == 24)
    require({n: digest(products / n) for n in before} == before, "candidate product changed")
    require({n: digest(reference / n) for n in REF_HASHES} == REF_HASHES, "reference changed")
    require(not git(checkout, "status", "--porcelain", "--untracked-files=all"), "dirty candidate after focus")
    report = {"schema": 1, "source": SOURCE, "tree": TREE, "reference": REFERENCE,
              "product_hashes": before, "accepted_focus": ok, "errors": errors,
              "native_counts": {str(v): sum(str(r["verdicts"].get(r["id"])) == str(v) for r in native)
                                for v in sorted({r["verdicts"].get(r["id"]) for r in native}, key=str)},
              "native_required_passes": sum(r["prior"] == "match" and r["verdicts"].get(r["id"]) == "match" for r in native),
              "native_rows": len(native), "cache_rows": len(cache), "fused_rows": len(fused),
              "default_caller_frame": "outside this core subset; separate original default scope required",
              "module_graph_acf": "excluded from core source and qualification",
              "coverage": "held, not claimed repaired"}
    (evidence / "core-runtime-summary.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report), flush=True)
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
