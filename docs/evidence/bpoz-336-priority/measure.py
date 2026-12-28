from pathlib import Path
from statistics import median
import json
import math
import resource
import subprocess
import sys
import time

binary = Path(sys.argv[1]).resolve()
receipt = Path(sys.argv[2])
initial = {
    "push_pop": 1_000_000,
    "update": 250_000,
    "mixed": 1_000_000,
    "existing_push_pop": 30_000,
}
# Exactly matched products in the same executable. The coordinator must
# give this driver an exclusive compiler/timing slot, with no other
# compilation, benchmark or extraction running on the host.
def measure(arm, mode, iterations):
    pre = resource.getrusage(resource.RUSAGE_CHILDREN)
    start = time.perf_counter()
    run = subprocess.run(
        [str(binary), arm, mode, str(iterations)],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60
    )
    elapsed = time.perf_counter() - start
    post = resource.getrusage(resource.RUSAGE_CHILDREN)
    if run.returncode != 0 or run.stdout or not run.stderr.strip():
        raise RuntimeError((arm, mode, run.returncode, run.stdout, run.stderr))
    digest = run.stderr.strip().decode()
    int(digest, 16)
    return {
        "arm": arm, "mode": mode, "iterations": iterations,
        "user": post.ru_utime - pre.ru_utime,
        "sys": post.ru_stime - pre.ru_stime,
        "wall": elapsed, "digest": digest,
    }

def cpu(row):
    return row["user"] + row["sys"]

pairs = [
    ("baseline", "candidate"),
    ("candidate", "baseline"),
    ("baseline", "baseline"),
    ("candidate", "baseline"),
    ("baseline", "candidate"),
    ("baseline", "baseline"),
]
all_modes = {}
for mode, n in initial.items():
    calibration = []
    while True:
        row = measure("baseline", mode, n)
        calibration.append(row)
        if cpu(row) >= .55:
            break
        n *= 2
        if n > 100_000_000:
            raise RuntimeError("calibration cap hit: " + mode)
    expected = calibration[-1]["digest"]
    rows = []
    ab = []
    aa = []
    wall_ab = []
    for first, second in pairs:
        a = measure(first, mode, n)
        b = measure(second, mode, n)
        if a["digest"] != expected or b["digest"] != expected:
            raise RuntimeError(("digest mismatch", mode, expected, a, b))
        rows.append([a, b])
        if first == second:
            aa.append(cpu(b) / cpu(a))
        else:
            old, new = (a, b) if first == "baseline" else (b, a)
            ab.append(cpu(new) / cpu(old))
            wall_ab.append(new["wall"] / old["wall"])
    noise = max(max(x, 1 / x) - 1 for x in aa)
    summary = {
        "iterations": n, "digest": expected, "calibration": calibration,
        "paired_runs": rows, "cpu_candidate_over_baseline": ab,
        "cpu_baseline_over_baseline": aa,
        "median_cpu_candidate_over_baseline": median(ab),
        "median_wall_candidate_over_baseline": median(wall_ab),
        "worst_multiplicative_aa_noise": noise,
    }
    all_modes[mode] = summary
    print(mode, n, expected, "CPU A/B median", round(median(ab), 5),
          "A/A worst noise", round(noise, 5), flush=True)
    # Write a durable receipt after each complete mode, even if another
    # later mode fails. No statistical or production qualification is
    # automatically inferred from these four measurements.
    receipt.write_text(json.dumps(all_modes, indent=2) + "\n")
