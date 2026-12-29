#!/usr/bin/env python3
"""Bounded source-bound functional counter controls; deliberately no timing."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(sys.argv[1]).resolve()
PRODS = Path(sys.argv[2]).resolve()
ROOT.mkdir(mode=0o700, parents=True, exist_ok=False)
ARMS = ("baseline", "off", "on")
CASES = []
WORK = ROOT / "work"
WORK.mkdir()

def digest(data):
    return hashlib.sha256(data).hexdigest()

def case(name, source, data=b"", output=b"", status=0, tool="zxsh", mode="ordinary", directory=WORK):
    path = directory / (name + ".xsh")
    path.write_text(source)
    CASES.append((name, path, data, output, status, tool, mode))

for n in (64, 4096):
    data = b"a" * (n // 2 - 1) + "é".encode() + b"b" * (n // 2 - 2) + b"\n"
    assert len(data) == n
    case(f"comprehension-{n}", f'let chunks = [b"a" for _ in range({n})]\nassert chunks.len() == {n}\nassert chunks[-1] == b"a"\n')
    case(f"append-{n}", f'var chunks: List[Bytes] = []\nfor _ in range({n}) {{ chunks += [b"a"] }}\nassert chunks.len() == {n}\nassert chunks[-1] == b"a"\n')
    case(f"concat-{n}", f'let chunks = bytes.concat([b"a" for _ in range({n})])\nassert chunks.len() == {n}\nassert chunks.slice({n-1}, length: 1) == b"a"\n')
    case(f"byte-at-{n}", f"let data = io.stdin_bytes()?\nvar at = 0\nvar total = 0\nwhile at < data.len() {{\n  total += data.byte_at(at) ?? 0\n  at += 1\n}}\nassert total == {sum(data)}\n", data)
    case(f"byte-iter-{n}", f"let data = io.stdin_bytes()?\nvar total = 0\nfor byte in data {{ total += byte }}\nassert total == {sum(data)}\n", data)
    case(f"range-sum-{n}", f"var total = 0\nfor i in range({n}) {{ total += i }}\nassert total == {n*(n-1)//2}\n")

# Taken from exact a0989 native semantic witnesses, excluding unrelated cases.
case("deadline", 'let late: Result[Int] = within 20ms { while true { time.sleep(1s) } }\nprint ${late ?? 9}\n', output=b"9\n", mode="deadline")
case("signal-term", 'let _: Result[Unit] = try {\n  errdefer { print "e" }\n  process.kill(process.current_pid()?, signal: "TERM")?\n}\nprint "no"\n', output=b"e\n", status=3, mode="interrupt")
case("trace", 'let xs = [3, 1, 2]\nlet listed = xs |> count()\nlet kept = xs |> where { |x| x > 1 } |> count()\nprint $listed $kept\n', output=b"3 2\n", tool="zxsht", mode="trace")
case("coverage-refusal", 'test observed { let xs = [3, 1, 2]\nassert xs.len() == 3\n}\n', status=2, tool="zxsht", mode="coverage-refusal")
COVERAGE_DIR = ROOT / "coverage-admitted"
COVERAGE_DIR.mkdir()
case("coverage", 'test observed {\n  let n = 3\n  assert n == 3\n}\n', tool="zxsht", mode="coverage", directory=COVERAGE_DIR)

def normalized_trace(raw):
    rows=[]
    for line in raw.splitlines():
        row=json.loads(line)
        assert "kind" in row and "event_id" in row
        for key in ("start_time_us","duration_us"):
            assert key in row
            del row[key]
        rows.append(row)
    assert rows and sum(r["kind"] == "stream.stage.enter" for r in rows) > 0
    assert sum(r["kind"] == "stream.stage.enter" for r in rows) == sum(r["kind"] == "stream.stage.exit" for r in rows)
    return rows

def record(path, mode):
    data = json.loads(path.read_text())
    assert data["schema"] == 1
    assert data["thread_scope"] == "entry-thread-only" and data["worker_threads_excluded"] is True
    e = data["events"]; o = data["opcodes"]; slots = data["slots"]
    counts = list(e.values()) + list(o.values()) + [v for row in slots.values() for v in row.values()]
    assert all(type(x) is int and 0 <= x < 2**64 - 1 for x in counts)
    assert e["dispatch"] == sum(o.values()) > 0
    assert e["list_new_fresh_success"] <= e["list_new_fresh_attempt"]
    assert e["singleton_list_reuse"] + e["list_new_fresh_attempt"] <= o.get("list_new", 0)
    assert e["new_list_initialization_success"] <= e["new_list_object_success"] <= e["new_list_attempt"]
    assert e["extend_cow_success"] <= e["extend_cow_attempt"] <= e["extend_calls"]
    assert e["extend_capacity_grew"] <= e["extend_calls"]
    assert e["stop_signal_pending"] <= e["stop_point_queries"]
    assert e["worker_present"] <= e["worker_stop_queries"]
    assert e["coverage_mark"] <= e["coverage_path"]
    if mode == "ordinary":
        assert e["singleton_list_reuse"] + e["list_new_fresh_attempt"] == o.get("list_new", 0)
        assert e["new_list_initialization_success"] == e["new_list_attempt"]
        assert e["list_new_fresh_success"] == e["list_new_fresh_attempt"]
        assert e["new_list_initial_capacity"] >= e["new_list_requested_slots"]
        assert e["stop_signal_pending"] == e["coverage_path"] == e["trace_path"] == 0
    elif mode == "deadline":
        assert e["deadline_check_calls"] > 0
    elif mode == "interrupt":
        assert e["stop_signal_pending"] > 0
    elif mode == "trace":
        assert e["trace_path"] > 0
    elif mode == "coverage":
        assert e["coverage_path"] > 0 and e["coverage_mark"] > 0
    return data

records = {}
summaries = []
for name, path, data, expected, status, tool, mode in CASES:
    traces = {}
    wire = {}
    case_dir = ROOT / name; case_dir.mkdir()
    for arm in ARMS + (("on-repeat",) if mode == "ordinary" else ()):
        arm_dir = case_dir / arm; arm_dir.mkdir()
        binary = PRODS / ("on" if arm == "on-repeat" else arm) / "bin" / tool
        home = WORK / "home"
        home.mkdir(exist_ok=True)
        temp = home / "tmp"
        temp.mkdir(exist_ok=True)
        env = {"PATH": "/usr/bin:/bin", "HOME": str(home), "TMPDIR": str(temp), "XDG_CACHE_HOME": str(home / "cache"),
               "LC_ALL": "C.UTF-8", "TZ": "UTC", "XSH_PREPARED_CACHE": "off",
               "ZXSH_EVAL_COUNTS_FILE": str(arm_dir / "counters.json")}
        args = [str(binary), str(path)]
        trace_path = arm_dir / "trace.jsonl"
        coverage_path = arm_dir / "coverage.json"
        if mode == "trace":
            args = [str(binary), "trace", "--raw", "--trace-format", "jsonl", "--trace-file", str(trace_path), str(path)]
        elif mode in ("coverage", "coverage-refusal"):
            selection = path.name if mode == "coverage" else str(path)
            args = [str(binary), "test", "--jobs", "1", "--cov-json", str(coverage_path), selection]
        run = subprocess.run(args, input=data, capture_output=True, env=env, cwd=path.parent, timeout=30)
        (arm_dir / "stdout").write_bytes(run.stdout)
        (arm_dir / "stderr").write_bytes(run.stderr)
        assert run.returncode == status, (name, arm, run.returncode, run.stderr[:400])
        if mode == "coverage":
            assert b"test result: ok. 1 passed; 0 failed; 0 skipped" in run.stdout
            assert coverage_path.is_file()
            traces[arm] = json.loads(coverage_path.read_text())
        elif mode == "coverage-refusal":
            assert run.stdout == b"" and not coverage_path.exists()
            assert run.stderr == b"err[zxsh.unsupported]: coverage requires source statements with unambiguous checkpoints and no unmeasured branches or modules\n", (name, arm, run.stderr)
        else:
            assert run.stdout == expected, (name, arm, run.stdout)
            if mode != "interrupt":
                assert not run.stderr, (name, arm, run.stderr[:400])
        if mode == "trace":
            traces[arm] = normalized_trace(trace_path.read_bytes())
        wire[arm] = (run.returncode, run.stdout, run.stderr)
        receipt = arm_dir / "counters.json"
        if arm.startswith("on") and mode != "coverage-refusal":
            records[(name,arm)] = record(receipt, mode)
        else:
            assert not receipt.exists(), (name,arm,"feature-off wrote record")
        summaries.append({"case": name, "arm": arm, "status": run.returncode,
                          "source_sha256": digest(path.read_bytes()), "stdin_sha256": digest(data),
                          "stdout_sha256": digest(run.stdout), "stderr_sha256": digest(run.stderr)})
    assert all(w == wire["baseline"] for w in wire.values()), (name,"output or status difference")
    assert all(v == traces["baseline"] for v in traces.values()), (name,"trace or coverage structure difference")
    if mode == "ordinary":
        assert records[(name,"on")] == records[(name,"on-repeat")], (name,"nondeterministic counts")

# Materiality witness requires evidence, not an assumed fresh allocation.
for name in ("comprehension", "append", "concat", "byte-at", "byte-iter", "range-sum"):
    low = records[(name+"-64","on")]["events"]
    high = records[(name+"-4096","on")]["events"]
    assert high["dispatch"] > low["dispatch"]
summary = {"schema":1,"cases":len(CASES),"arms":summaries,
           "fuel":"not applicable: no fuel knob identified in pinned evaluator",
           "instrumented_timing":False}
(ROOT / "summary.json").write_text(json.dumps(summary,sort_keys=True,indent=2)+"\n")
print(f"counter diagnostic: {len(CASES)} cases, {len(summaries)} exact arm results; no timing")
