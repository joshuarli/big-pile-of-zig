"""One focused graph-product proof; no baseline writes and no qualification promotion."""
from __future__ import annotations

import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import resource
import subprocess
import sys


SOURCE = "9ad594730c90b181fdb5d8577b4d7c68a2dcfd5e"
TREE = "3ec92a61ba363d6cfa3023bd344c5071229c0059"
REFERENCE = "b29303014216eda9e3ec3625f37d1b89d9003c34"
OLD_SOURCE = "a3d60b53ec097565583989b49cdc82098d3876d6"
OLD_TREE = "b1c0f857657b544e1191b337cc82f2a46adc8c78"
REFERENCE_HASHES = {
    "xsh": "f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc",
    "xsht": "31195b588f95abbe7d0a9678a82fcfe165e9e5ca032b5eac3f4054b7f39a0b6c",
    "xsh-test-helper": "dae281e5b2e8028673de55191186ac8995d98ffb05a71364546f5fe786bc24c1",
}
OLD_HASHES = {
    "zxsh": "39c2c4a16ee355b22fe6fede44b9f4cab95e9f0bf2a1eab7aeb80d18fec641c3",
    "zxsht": "3de74e0c8c930ff5dcf5d3eb025a61be116e8c05e645ab72b55944092c896e31",
    "xsh-test-helper": "c3bf603ef0cb2ccab25cf070ed1c362ad23646129a280ac19fb9dad0bf052b83",
}
LEDGERS = {
    "loop": ("zxsh-literal-empty-loop-reachability.json",
             "08f12cf572b6392781cbe69e8262d30fb3d82ac8", 36),
    "result": ("zxsh-broad-ok-diagnostic-span.json",
               "955bb7cc09676a7cbe6b5cd094ccd31e1d58fbf5", 34),
    "flow": ("zxsh-coherent-loop-reachability-oracle.json",
             "25fb6409c89e5a325c2d39b9d07d3b976e722d60", 34),
}
RESTORATION_RECEIPT = "zxsh-checker-focused-a3d60b53-failure.json"
RESTORATION_BLOB = "35f6b562da8b87f40584a4a54ee5ef5979298ea2"
HELD = {
    "loop": {
        "empty-body", "empty-list-splice-return", "inner-break", "inner-continue",
        "known-empty-binding", "outside-loop-nonempty-for-return", "zero-range-return",
    },
    "result": {
        "wrong-any", "wrong-any-int", "wrong-list-any", "wrong-block",
        "wrong-record-field", "wrong-uint", "wrong-unit",
    },
    "flow": set(),
}
NATIVE_IDS = {
    "tests/xsh/checker-control-flow.xsh::test_loop_no_break_uses_only_reachable_breaks":
        "c7ec665ec98c27f5af2ff0e4ed325b1c119875a7",
    "tests/xsh/result-contexts.xsh::test_optional_result_constructor_preserves_other_payload_contracts":
        "91f72decf04eabaa64f14a6aaca6f103f0fcb8ba",
}
# Only the actual trailing checker timing summary is ignored. No diagnostic,
# notes, fixes, labels, or stdout are dropped.
SUMMARY = re.compile(rb"^xsht check: 1 file in [0-9.]+s \(thread time by stage: [^\r\n]*\)\r?\n?\Z", re.MULTILINE)
PANIC = re.compile(rb"^thread [0-9]+ panic: (.*)$", re.MULTILINE)


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def digest(path: Path) -> str:
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def blob(data: bytes) -> str:
    return hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data,
                        usedforsecurity=False).hexdigest()


def git(path: Path, *args: str) -> str:
    return subprocess.check_output(["git", "-C", str(path), *args], text=True).strip()


def hashed(directory: Path, names: list[str]) -> dict[str, str]:
    return {name: digest(directory / name) for name in names}


def exact_check(parity, binary: Path, source: Path, work: Path) -> dict:
    work.mkdir()
    staged = work / source.name
    staged.write_bytes(source.read_bytes())
    env = {
        "PATH": "/usr/bin:/bin", "HOME": str(work), "LC_ALL": "C",
    }
    child = subprocess.Popen([str(binary), "check", str(staged)], cwd=work,
                             env=env, stdin=subprocess.DEVNULL,
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                             start_new_session=True, restore_signals=True)
    problems: list[str] = []
    result = parity.collect(child, 25.0, problems)
    stderr = result.stderr.replace(os.fsencode(work), b"<FIXTURE>")
    return {
        "status": result.status,
        "stdout_hex": result.stdout.hex(),
        "stderr_hex": result.stderr.hex(),
        "normalized_stderr_hex": SUMMARY.sub(b"", stderr).hex(),
        "problems": problems,
        "watchdog_only": result.watchdog_only,
    }


def contract(row: dict) -> tuple:
    return (row["status"], row["stdout_hex"], row["normalized_stderr_hex"])


def frozen_contract(row: dict) -> tuple:
    return (row["status"], row["stdout"].encode().hex(),
            SUMMARY.sub(b"", row["stderr"].encode()).hex())


def known_splice_crash(before: dict, after: dict) -> bool:
    # A predeclared *unqualified* existing signal may remain visible. Do not
    # compare unstable raw crash addresses/PIDs as diagnostics or call it pass.
    if (before["status"] != -6 or after["status"] != -6 or before["problems"]
            or after["problems"] or before["watchdog_only"] or after["watchdog_only"]):
        return False
    b = bytes.fromhex(before["stderr_hex"])
    a = bytes.fromhex(after["stderr_hex"])
    pb, pa = PANIC.search(b), PANIC.search(a)
    return bool(pb and pa and pb[1] == pa[1] and before["stdout_hex"] == after["stdout_hex"])


def direct_controls(parity, ledger_root: Path, reference: Path, old: Path, new: Path, work: Path) -> list[dict]:
    work.mkdir()
    rows = []
    restoration_raw = (ledger_root / RESTORATION_RECEIPT).read_bytes()
    require(blob(restoration_raw) == RESTORATION_BLOB, "restoration receipt changed")
    restoration = json.loads(restoration_raw)
    require(restoration["source"] == OLD_SOURCE and restoration["tree"] == OLD_TREE
            and restoration["candidate_hashes"] == OLD_HASHES, "restoration baseline identity")
    restores = [r for r in restoration["all_direct_nonmatches"]
                if r["family"] == "result" and r["id"] == "wrong-uint"]
    require(len(restores) == 1 and restores[0]["predeclared_held"]
            and restores[0]["verdict"] == "unexpected-difference", "missing precise UInt receipt")
    restored = restores[0]["observed"]
    require(restored["before"]["status"] == restored["after"]["status"] == 2
            and restored["rust"]["status"] == 0, "malformed UInt restoration contract")
    for family, (path, expected_blob, count) in LEDGERS.items():
        raw = (ledger_root / path).read_bytes()
        require(blob(raw) == expected_blob, f"{family} ledger changed")
        ledger = json.loads(raw)
        witnesses = ledger["rows"]
        ids = [row["id"] for row in witnesses]
        require(len(ids) == count and len(set(ids)) == count and HELD[family] <= set(ids),
                f"{family} invalid witness inventory")
        for witness in witnesses:
            name = witness["id"]
            require(re.fullmatch(r"[a-z0-9-]+", name) is not None, f"invalid witness name {name}")
            data = witness["source"].encode()
            require(hashlib.sha256(data).hexdigest() == witness["source_sha256"], f"{name}: source hash")
            base = work / f"{family}-{name}"
            base.mkdir()
            source = base / f"{name}.xsh"
            source.write_bytes(data)
            observed = {
                "rust": exact_check(parity, reference / "xsht", source, base / "rust"),
                "before": exact_check(parity, old / "zxsht", source, base / "before"),
                "after": exact_check(parity, new / "zxsht", source, base / "after"),
            }
            rust, before, after = (observed[arm] for arm in ("rust", "before", "after"))
            frozen = witness["actual"]["b293"]
            if rust["problems"] or rust["watchdog_only"] or contract(rust) != frozen_contract(frozen):
                verdict = "reference-drift"
            elif family == "result" and name == "wrong-uint":
                # This one known diagnostic collateral regression is reverted
                # to the authentic 600 bytes, not accepted as a Rust match.
                verdict = ("held-restored" if not before["problems"] and not after["problems"]
                           and not before["watchdog_only"] and not after["watchdog_only"]
                           and contract(before) == contract(restored["after"])
                           and contract(after) == contract(restored["before"])
                           else "unexpected-uint-restoration")
            elif after["problems"] or after["watchdog_only"]:
                if family == "loop" and name == "empty-list-splice-return" and known_splice_crash(before, after):
                    verdict = "held-known-crash"
                else:
                    verdict = "candidate-rejected"
            elif contract(after) == contract(rust):
                verdict = "match"
            elif (name in HELD[family] and not before["problems"] and not before["watchdog_only"]
                  and contract(before) == contract(after)):
                verdict = "held-unchanged"
            elif family == "loop" and name == "empty-list-splice-return" and known_splice_crash(before, after):
                verdict = "held-known-crash"
            else:
                verdict = "unexpected-difference"
            # A held existing false acceptance cannot be newly introduced.
            if rust["status"] != 0 and after["status"] == 0 and before["status"] != 0:
                verdict = "new-false-acceptance"
            row = {
                "family": family, "id": name, "source_sha256": witness["source_sha256"],
                "predeclared_held": name in HELD[family],
                "verdict": verdict, "observed": observed,
            }
            rows.append(row)
            (work.parent / "direct-checks.json").write_text(json.dumps(rows, indent=2) + "\n")
            print(f"{family}/{name}: {verdict}", flush=True)
    return rows


def obs_record(observation) -> dict:
    term = observation.termination
    return {
        "termination": None if term is None else [term.kind, term.value],
        "stdout_hex": observation.stdout.hex(), "stderr_hex": observation.stderr.hex(),
        "problems": observation.problems, "watchdog_only": observation.watchdog_only,
        "runner_pid": observation.runner_pid,
    }


def exact_events(path: Path, case_id: str) -> tuple[list, bool]:
    events = [json.loads(line) for line in path.read_text().splitlines()] if path.is_file() else []
    finished = [(row.get("case_id"), row.get("outcome")) for row in events if row.get("event") == "case_finished"]
    refused = any(row.get("event") == "file_rejected" for row in events)
    return events, finished == [(case_id, "passed")] and not refused


def native_controls(parity, reference: Path, new: Path, work: Path) -> list[dict]:
    work.mkdir()
    tools = parity.native_tools(new / "zxsht", work / "candidate-tools")
    tree = parity.TargetTree.at(REFERENCE)
    fixture = parity.fixture_tools()
    rows = []
    for index, (case_id, expected_blob) in enumerate(NATIVE_IDS.items()):
        path = case_id.partition("::")[0]
        require(blob(tree.read(path)) == expected_blob, f"{path}: upstream source changed")
        files = tree.native_files(path)
        needed = parity.fixture_tools_needed(files, fixture)
        missing = parity.missing_fixture_tools(needed, fixture)
        require(not missing, f"{case_id}: missing fixtures {missing}")
        linked = parity.linked_fixture_tools(needed, fixture)
        base = work / f"case-{index}"
        base.mkdir()
        case = parity.Case(f"witness/{path}", f"xsh:{path}", [])
        selection = ["--exact-id", case_id, "--jobs", "1"]
        events = base / "events.jsonl"
        after = parity.observe_tool(
            tools["xsht"], ["test", "--keep-temp", "--stop-on-unsupported",
                            "--events-jsonl", str(events), *selection],
            case, files, base / "work", parity.NATIVE_TIMEOUT, tools={**tools, **linked})
        try:
            verdicts, spurious, _ = parity.native_file_verdicts(
                reference / "xsh", path, {case_id: "passed"}, base, after, exact=True)
        except (OSError, ValueError) as error:
            verdicts = {case_id: "proof-error"}
            spurious = {case_id: [str(error)]}
        oracle_events = base / "reference-events.jsonl"
        rust = parity.observe_tool(
            reference / "xsht", ["test", "--events-jsonl", str(oracle_events), *selection],
            case, files, base / "reference", parity.NATIVE_REFERENCE_TIMEOUT,
            tools={"xsht": reference / "xsht", "xsh": reference / "xsh", **linked})
        a_events, a_ok = exact_events(events, case_id)
        r_events, r_ok = exact_events(oracle_events, case_id)
        captures = []
        for captured in sorted((base / "work" / "tmp").glob("*/zxsh-invocations.json")):
            require(captured.resolve().is_relative_to(base.resolve()), "capture escaped proof root")
            require(captured.is_file() and not captured.is_symlink(), "nonregular capture")
            captures.append({"path": captured.relative_to(base).as_posix(),
                             "raw_hex": captured.read_bytes().hex()})
        accepted = (a_ok and r_ok and after.exited(0) and rust.exited(0)
                    and not after.problems and not parity.reference_invalid(rust)
                    and verdicts == {case_id: "passed"} and not spurious)
        rows.append({
            "id": case_id, "source_blob": expected_blob, "accepted": accepted,
            "reference": obs_record(rust), "candidate": obs_record(after),
            "reference_events": r_events, "candidate_events": a_events,
            "nested_verdicts": verdicts, "spurious": spurious, "captures": captures,
        })
        (work.parent / "native-checks.json").write_text(json.dumps(rows, indent=2) + "\n")
        print(f"native: {case_id}: {'match' if accepted else 'differ'}", flush=True)
    return rows


def main() -> int:
    checkout, old, oracle, evidence, ledger_root = map(Path, sys.argv[1:])
    require(git(checkout, "rev-parse", "HEAD") == SOURCE, "wrong candidate source")
    require(git(checkout, "rev-parse", "HEAD^{tree}") == TREE, "wrong candidate tree")
    require(not git(checkout, "status", "--porcelain", "--untracked-files=all"), "dirty candidate")
    require(git(oracle, "rev-parse", "HEAD") == REFERENCE, "wrong Rust source")
    new = checkout / "zig-out/bin"
    reference = oracle / "target/x86_64-unknown-linux-musl/verification"
    require(hashed(reference, list(REFERENCE_HASHES)) == REFERENCE_HASHES, "Rust product hash mismatch")
    require(hashed(old, list(OLD_HASHES)) == OLD_HASHES, "old graph product hash mismatch")
    require(subprocess.check_output([str(old / "zxsh"), "--version"], text=True).strip().endswith(f" ({OLD_SOURCE})"),
            "old graph runtime revision mismatch")
    new_hashes = hashed(new, list(OLD_HASHES))
    reference_hashes = hashed(reference, list(REFERENCE_HASHES))
    mapper = Path("/srv/bpoz-q/proof-mapper")
    require(blob((mapper / "zxsh-parity.py").read_bytes()) == "95010751685347df23dd0a6e31da2ad152a44d7c", "wrong proof mapper")
    require(blob((mapper / "zxsh_native.py").read_bytes()) == "d8cb9851ad45dbe15736bcd62c10c48e96cf7ab5", "wrong proof mapper dependency")
    spec = importlib.util.spec_from_file_location("zxsh_parity_focused", mapper / "zxsh-parity.py")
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
    os.environ["XSH_REPO"] = str(oracle)
    parity.XSH_REPO = oracle
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    direct = direct_controls(parity, ledger_root, reference, old, new, evidence / "direct")
    native = native_controls(parity, reference, new, evidence / "native")
    require(hashed(new, list(new_hashes)) == new_hashes, "new graph product changed")
    require(hashed(reference, list(REFERENCE_HASHES)) == reference_hashes, "reference changed")
    require(hashed(old, list(OLD_HASHES)) == OLD_HASHES, "old graph product changed")
    require(not git(checkout, "status", "--porcelain", "--untracked-files=all"), "dirty candidate after proof")
    allowed = {"match", "held-unchanged", "held-known-crash", "held-restored"}
    ok = (len(direct) == 104 and all(row["verdict"] in allowed for row in direct)
          and len(native) == 2 and all(row["accepted"] for row in native))
    report = {
        "schema": 1, "scope": "focused graph product; no promotion",
        "source": SOURCE, "tree": TREE, "reference": REFERENCE,
        "baseline": {"source": OLD_SOURCE, "tree": OLD_TREE, "hashes": OLD_HASHES},
        "candidate_hashes": new_hashes, "reference_hashes": reference_hashes,
        "direct": direct, "native": native, "accepted_focus": ok,
        "wrong_uint_restoration_receipt_blob": RESTORATION_BLOB,
        "counts": {verdict: sum(r["verdict"] == verdict for r in direct)
                   for verdict in sorted({r["verdict"] for r in direct})},
    }
    (evidence / "checker-focus.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({"accepted_focus": ok, "counts": report["counts"]}), flush=True)
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
