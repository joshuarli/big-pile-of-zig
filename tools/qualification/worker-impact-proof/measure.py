"""Separate process observer; unchanged, pinned script fixtures and products."""
import base64
import hashlib
import json
import os
import pathlib
import resource
import signal
import subprocess
import tempfile
import time

ROOT = pathlib.Path("/proof")
OUT = pathlib.Path("/out")
PRODUCTS = ROOT / "arm"
FIXTURE = ROOT / "fixture"

def receipt(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

# Predeclared arguments, expected bytes, fixed invocation count and timing order.
cases = [
    ("stage-100", "stress", "par-map-item-cost.xsh", ["stage", "100"], b"value=100\n"),
    ("queue-512", "parallel-queue", "par-map-item-cost.xsh", ["queue", "512"], b"value=512\n"),
    ("stream-par-8192", "parallel-batch", "stream-stage-cost.xsh", ["par-map", "8192"], b"value=8192\n"),
    ("stream-serial-8192", "serial", "stream-stage-cost.xsh", ["map-where", "8192"], b"value=8192\n"),
    ("worker-process", "parallel-effects", "par-map-worker-run-capture.xsh", [], b"3\nitem 3\nfalse false\n"),
    ("worker-files", "parallel-effects", "par-map-worker-fs.xsh", [], b"4\n4\nvalue 4\n\n"),
    ("worker-sqlite", "parallel-effects", "par-map-worker-sqlite-scope.xsh", [], b"true true\ndone\n"),
    ("serial-spawn", "serial-effects", "spawn.xsh", [], b"".join(("probe %s\n" % i).encode() for i in range(128))),
    ("serial-checksum", "serial", "checksum_batch.xsh", [], b"22500\n"),
]
slots = ["base", "base", "base", "fix", "fix", "base", "fix", "base", "base", "fix", "base", "base"]
repeats = 2

def b64(s):
    return base64.b64encode(s).decode("ascii")

def cpu():
    r = resource.getrusage(resource.RUSAGE_CHILDREN)
    return int((r.ru_utime + r.ru_stime) * 1e9)

with (OUT / "samples.jsonl").open("w", encoding="utf-8") as raw:
    for slot, arm in enumerate(slots, 1):
        for case, family, file, args, expected in cases:
            for rep in range(repeats):
                binary = PRODUCTS / arm / "zxsh"
                case_path = FIXTURE / file
                with tempfile.TemporaryDirectory(prefix="zxsh-impact-") as td:
                    home = pathlib.Path(td) / "home"
                    home.mkdir()
                    env = {"PATH": "/usr/bin:/bin", "HOME": str(home), "TMPDIR": td, "LC_ALL": "C", "TZ": "UTC"}
                    cmd = [str(binary), str(case_path), *args]
                    start_cpu, start_wall = cpu(), time.perf_counter_ns()
                    child = subprocess.Popen(cmd, cwd=td, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
                    timed_out = False
                    try:
                        stdout, stderr = child.communicate(timeout=4)
                    except subprocess.TimeoutExpired:
                        timed_out = True
                        os.killpg(child.pid, signal.SIGKILL)
                        stdout, stderr = child.communicate()
                    row = {"case": case, "family": family, "slot": slot, "arm": arm, "rep": rep,
                           "status": child.returncode, "timeout": timed_out,
                           "wall_ns": time.perf_counter_ns() - start_wall, "cpu_ns": cpu() - start_cpu,
                           "stdout": b64(stdout), "stderr": b64(stderr), "expect": b64(expected),
                           "passed": not timed_out and child.returncode == 0 and stdout == expected and not stderr}
                    raw.write(json.dumps(row, separators=(",", ":"), sort_keys=True) + "\n")
                    raw.flush()
                    # Keep exact denominator and raw logs independent of pass/fail.
                    print(json.dumps(row, separators=(",", ":"), sort_keys=True), flush=True)
