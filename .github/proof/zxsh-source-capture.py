#!/usr/bin/env python3
"""Observation-only sidecar for the existing scoped native scorer."""
import importlib.util
import json
from pathlib import Path
import sys

out = Path(sys.argv[1])
out.mkdir()
source = Path("scripts/zxsh-parity.py").resolve()
spec = importlib.util.spec_from_file_location("parity", source)
runner = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = runner
sys.path.insert(0, str(source.parent))
spec.loader.exec_module(runner)
original = runner.native_file_verdicts

def capture(reference, path, expected, base, observation, exact=False):
    folder = out / path.replace("/", "__")
    folder.mkdir()  # fail on a duplicate, retain evidence rather than overwrite
    events = base / "events.jsonl"
    raw = events.read_bytes() if events.exists() else b""
    (folder / "events.jsonl").write_bytes(raw)
    (folder / "stdout").write_bytes(observation.stdout)
    (folder / "stderr").write_bytes(observation.stderr)
    rows = [json.loads(line) for line in raw.splitlines()]
    cases = [row for row in rows if row["event"] == "case_finished" and row["case_id"] != path]
    records = {}
    if observation.runner_pid is not None and (base / "work" / "tmp").is_dir():
        captures = runner.completed_captures(base / "work" / "tmp", cases, observation.runner_pid)
        if captures is None:
            raise ValueError("incomplete capture")
        for root, event in captures:
            case = event["case_id"]
            if case in records:
                raise ValueError("duplicate capture: "+case)
            records[case] = json.loads((root / "zxsh-invocations.json").read_text())
    (folder / "invocations.json").write_text(json.dumps(records))
    (folder / "observation.json").write_text(json.dumps({
        "path": path, "base": str(base), "termination": str(observation.termination),
        "problems": observation.problems, "watchdog_only": observation.watchdog_only,
        "runner_pid": observation.runner_pid, "expected_ids": sorted(expected),
    }))
    return original(reference, path, expected, base, observation, exact)

runner.native_file_verdicts = capture
sys.argv = [str(source), *sys.argv[2:]]
raise SystemExit(runner.cli())
