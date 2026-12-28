#!/usr/bin/env python3
"""Owned one-job 40/30/4 replay of the unchanged native tee test."""
import concurrent.futures
import hashlib
import json
import os
from pathlib import Path
import signal
import stat
import subprocess
import sys
import threading
import time

CASE = "core/tests/test-uu-tee.xsh::test_uu_tee_linux_only_pipe_error_warn_nopipe_3"
EXPECTED_SIZE = 588895
EXPECTED_SHA = "b2bc7d3f8b652d2ec96865b68ad8f80e22cca174abe1aed7889e242a747d590f"
PRODUCTS = {"reference": "/products/rust/xsht", "candidate": "/products/zig/zxsht"}
OUT = Path("/evidence")
WORK = Path("/work")
WORKERS, HOGS, CPUS = 40, 30, 4
TRIAL_TIMEOUT = 120
HOG_READY_TIMEOUT = 30


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n")


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def stop(child):
    # Only a process spawned by this proof, never a user/system process.
    if child.poll() is None:
        child.terminate()
    try:
        child.wait(timeout=8)
    except subprocess.TimeoutExpired:
        child.kill()
        child.wait(timeout=8)


def copy_failure_tree(root, dest):
    # Retain exact relative paths and raw regular bytes, never open FIFO,
    # socket or symlink evidence. Generated test outputs are <1 MB.
    dest.mkdir()
    rows = []
    for directory, dirs, names in os.walk(root, followlinks=False):
        for name in dirs + names:
            path = Path(directory) / name
            try:
                info = path.lstat()
            except FileNotFoundError:
                continue
            relative = path.relative_to(root)
            row = {"path": str(relative), "mode": stat.S_IFMT(info.st_mode)}
            if stat.S_ISREG(info.st_mode):
                row.update(size=info.st_size, sha256=digest(path))
                if info.st_size <= 16 * 1024 * 1024:
                    target = dest / relative
                    target.parent.mkdir(parents=True, exist_ok=True)
                    target.write_bytes(path.read_bytes())
                    row["retained"] = True
                else:
                    row["retained"] = False
            rows.append(row)
    write_json(dest / "inventory.json", rows)


def trial(arm, batch, index, ready):
    name = f"{batch:02d}-{arm}-{index:02d}"
    out = OUT / "trials" / name
    scratch = WORK / "trials" / name
    out.mkdir()
    scratch.mkdir()
    tmp = scratch / "tmp"
    home = scratch / "home"
    tmp.mkdir()
    home.mkdir()
    env = dict(os.environ, TMPDIR=str(tmp), HOME=str(home), XSH_PREPARED_CACHE="off")
    events = out / "events.jsonl"
    command = [PRODUCTS[arm], "test", "--exact-id", CASE, "--jobs", "1",
               "--events-jsonl", str(events), "--keep-temp"]
    row = {"arm": arm, "batch": batch, "trial": index, "name": name,
           "command": command}
    try:
        ready.wait(timeout=60)
        start = time.monotonic()
        with (out / "stdout").open("wb") as stdout, (out / "stderr").open("wb") as stderr:
            child = subprocess.Popen(command, cwd="/reference", env=env, stdout=stdout,
                                     stderr=stderr, start_new_session=True)
            try:
                row["status"] = child.wait(timeout=TRIAL_TIMEOUT)
            except subprocess.TimeoutExpired:
                row["outer_timeout"] = True
                # Kill only this proof's own exact child session if still running.
                if child.poll() is None:
                    try:
                        os.killpg(child.pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
                row["status"] = child.wait(timeout=10)
        row["wall_seconds"] = time.monotonic() - start
        actual_events = [json.loads(line) for line in events.read_text().splitlines()] if events.is_file() else []
        finished = [event for event in actual_events if event.get("event") == "case_finished"]
        row["finished"] = [{key: event.get(key) for key in ("case_id", "outcome")} for event in finished]
        files = [path for path in tmp.rglob("tee_file_out_a") if not path.is_symlink() and path.is_file()]
        row["files"] = [{"relative": str(path.relative_to(tmp)), "bytes": path.stat().st_size,
                         "sha256": digest(path)} for path in files]
        row["passed"] = (row["status"] == 0 and not row.get("outer_timeout", False)
                         and row["finished"] == [{"case_id": CASE, "outcome": "passed"}]
                         and len(files) == 1 and row["files"][0]["bytes"] == EXPECTED_SIZE
                         and row["files"][0]["sha256"] == EXPECTED_SHA)
    except Exception as e:
        row.update(passed=False, proof_error=repr(e))
    if not row["passed"]:
        copy_failure_tree(tmp, out / "failed-fixture")
    write_json(out / "result.json", row)
    return row


def loaded_batch(arm, batch):
    root = WORK / f"load-{batch}"
    root.mkdir()
    hogs = []
    try:
        # Each hog publishes a ready marker then burns a CPU until its exact
        # Popen handle is stopped. All inherit the four-CPU container affinity.
        for index in range(HOGS):
            marker = root / str(index)
            code = "import pathlib,sys; pathlib.Path(sys.argv[1]).write_text('ready')\nwhile True: pass"
            hogs.append(subprocess.Popen([sys.executable, "-I", "-B", "-c", code, str(marker)],
                                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                         stderr=subprocess.DEVNULL))
        start = time.monotonic()
        while not all((root / str(index)).is_file() for index in range(HOGS)):
            if time.monotonic() - start > HOG_READY_TIMEOUT or any(h.poll() is not None for h in hogs):
                raise RuntimeError("30 independent CPU hogs did not become live")
            time.sleep(0.05)
        load = {"batch": batch, "arm": arm, "workers": WORKERS, "hog_count": len(hogs),
                "hog_pids": [h.pid for h in hogs], "affinity": sorted(os.sched_getaffinity(0))}
        write_json(OUT / f"load-{batch}.json", load)
        ready = threading.Barrier(WORKERS)
        with concurrent.futures.ThreadPoolExecutor(max_workers=WORKERS) as pool:
            futures = [pool.submit(trial, arm, batch, index, ready) for index in range(WORKERS)]
            results = [future.result() for future in futures]
        if any(h.poll() is not None for h in hogs):
            raise RuntimeError("a controlled CPU hog stopped during the batch")
        return results
    finally:
        for hog in hogs:
            stop(hog)


def run():
    if sys.platform != "linux" or os.uname().machine != "x86_64" or os.getuid() == 0:
        print("needs_environment: native ordinary Linux x86-64 required")
        return 77
    affinity = sorted(os.sched_getaffinity(0))
    if len(affinity) != CPUS:
        print("needs_environment: exact four-CPU affinity required", affinity)
        return 77
    cgroup = Path("/sys/fs/cgroup/cpu.max")
    quota = cgroup.read_text().strip() if cgroup.is_file() else None
    write_json(OUT / "environment.json", {"kernel": os.uname().release, "uid": os.getuid(),
               "affinity": affinity, "cpu_max": quota, "cgroup": Path("/proc/self/cgroup").read_text()})
    if quota is not None:
        limit, period = quota.split()
        if limit != "max" and int(limit) < CPUS * int(period):
            print("needs_environment: cgroup quota below four CPUs", quota)
            return 77
    versions = {}
    for arm, binary in (("reference", "/products/rust/xsh"), ("candidate", "/products/zig/zxsh")):
        version = subprocess.run([binary, "--version"], capture_output=True, text=True, timeout=10, check=True)
        versions[arm] = {"stdout": version.stdout, "stderr": version.stderr}
    if "a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35" not in versions["candidate"]["stdout"]:
        raise RuntimeError("frozen candidate source version missing")
    write_json(OUT / "versions.json", versions)
    (OUT / "trials").mkdir()
    (WORK / "trials").mkdir()
    rows = []
    # Balanced order; independent 40-worker/30-hog cohorts, 80 trials/arm.
    for batch, arm in enumerate(("reference", "candidate", "candidate", "reference")):
        rows += loaded_batch(arm, batch)
        print(arm, batch, sum(row["passed"] for row in rows if row["batch"] == batch), "/40", flush=True)
    by_arm = {arm: sum(row["arm"] == arm for row in rows) for arm in PRODUCTS}
    pass_arm = {arm: sum(row["passed"] for row in rows if row["arm"] == arm) for arm in PRODUCTS}
    complete = len(rows) == 160 and all(by_arm[arm] == 80 for arm in PRODUCTS)
    summary = {"complete": complete, "total": len(rows), "passed": sum(pass_arm.values()),
               "by_arm": by_arm, "passed_by_arm": pass_arm,
               "max_wall_seconds": {arm: max(row.get("wall_seconds", 0) for row in rows if row["arm"] == arm)
                                    for arm in PRODUCTS},
               "failed": [row["name"] for row in rows if not row["passed"]],
               "test": CASE, "expected_size": EXPECTED_SIZE, "expected_sha256": EXPECTED_SHA,
               "workers": WORKERS, "hogs": HOGS, "cpus": CPUS}
    write_json(OUT / "summary.json", summary)
    print(json.dumps(summary, sort_keys=True))
    return 0 if complete and summary["passed"] == 160 else 1


if __name__ == "__main__":
    raise SystemExit(run())
