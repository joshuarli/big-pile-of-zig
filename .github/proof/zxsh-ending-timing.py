"""Bounded exact-case diagnostic. A completed probe is never a release pass."""
import concurrent.futures
import hashlib
import json
import os
from pathlib import Path
import re
import selectors
import signal
import sys
import tempfile
import time

ORIGINAL = '''error E = Bad(m: Str)
defer {
  print "g"
  exit 0
}
errdefer { print "ge" }
let w1: Result[Unit] = within 300ms {
  time.sleep(200ms)?
  print "s2"
  run sh -c r"kill -TERM $PPID; sleep 0.3; echo r3"
  print "never"
}
print "never"
'''
ORIGINAL_SHA = "ac0e8f4b009e1cbab8c1738479cace69a7ba1b924bb59ecbb8ffefc398f35b37"
# Only the separately labelled instrumented arm changes the script. Linux
# /proc/uptime uses BOOTTIME; 10ms quantisation makes its values intervals.
INSTRUMENTED = ORIGINAL.replace(
    "  time.sleep(200ms)?", '  print "probe within entered"\n  time.sleep(200ms)?'
).replace(
    "kill -TERM $PPID; sleep",
    r"read t _ < /proc/uptime; printf 'probe before %s parent=%s\n' $t $PPID >&2; "
    r"kill -TERM $PPID; rc=$?; read t _ < /proc/uptime; "
    r"printf 'probe after %s parent=%s rc=%s\n' $t $PPID $rc >&2; sleep",
)
ARMS = ("acf", "f95", "rust")
EXPECTED = ["s2", "ge", "g"]
SAMPLES = {"original": 24, "instrumented": 12}
LIMIT_S = 20
SHELL_SIGNAL_DEFAULTS = [signal.SIGHUP, signal.SIGINT, signal.SIGTERM, signal.SIGPIPE, signal.SIGXFSZ]


def now():
    return time.clock_gettime_ns(time.CLOCK_BOOTTIME)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def classify(witness, row):
    if not witness:
        words = row["stdout"].split()
        row["model_match"] = row["status"] == 3 and words == EXPECTED
        row["wrong_success"] = row["status"] == 0
        return
    words = [line for line in row["stdout"].splitlines() if line != "probe within entered"]
    row["model_match"] = row["status"] == 3 and words == EXPECTED
    row["wrong_success"] = row["status"] == 0
    before = re.findall(r"^probe before (\d+\.\d{2}) parent=(\d+)$", row["stderr"], re.M)
    after = re.findall(r"^probe after (\d+\.\d{2}) parent=(\d+) rc=(\d+)$", row["stderr"], re.M)
    entry = next((e["boottime_ns"] for e in row["lines"] if e["fd"] == "stdout" and e["text"] == "probe within entered"), None)
    row["signal_request"] = "not-observed-or-incomplete"
    if len(before) != 1 or len(after) != 1 or entry is None:
        return
    def lower(t):
        whole, fraction = t.split(".")
        return int(whole) * 1_000_000_000 + int(fraction) * 10_000_000
    request = {
        "before_lower_ns": lower(before[0][0]),
        "after_upper_ns": lower(after[0][0]) + 10_000_000,
        "parent": int(before[0][1]),
        "after_parent": int(after[0][1]),
        "kill_rc": int(after[0][2]),
        "earliest_deadline_ns": row["launch_boottime_ns"] + 300_000_000,
        "latest_deadline_ns": entry + 300_000_000,
    }
    row["request_bounds"] = request
    if request["parent"] != row["pid"] or request["after_parent"] != row["pid"] or request["kill_rc"] != 0:
        row["signal_request"] = "target-or-kill-refused"
    elif request["after_upper_ns"] < request["earliest_deadline_ns"]:
        row["signal_request"] = "accepted-before-earliest-possible-deadline"
    elif request["before_lower_ns"] > request["latest_deadline_ns"]:
        row["signal_request"] = "requested-after-latest-possible-deadline"
    else:
        row["signal_request"] = "deadline-interval-overlap"
    # A successful kill is kernel acceptance, never proof of user-space
    # handler delivery before the deadline. A cancellation diagnostic is
    # evidence that the runtime observed a signal, not an exact timestamp.
    row["runtime_reports_signal_cancellation"] = "signal 15" in row["stderr"] and "canceled" in row["stderr"]


def wait_status(pid, deadline):
    while now() < deadline:
        got, status = os.waitpid(pid, os.WNOHANG)
        if got:
            return os.waitstatus_to_exitcode(status)
        time.sleep(0.002)
    os.killpg(pid, signal.SIGKILL)
    os.waitpid(pid, 0)
    return None


def run_original(tool, path):
    # Same launch, fixture environment, fresh directory, redirects, session
    # and signal defaults as the exact frozen script-ending gate.
    command = 'cd "$1" && exec "$2" script.xsh </dev/null >out 2>err'
    launch = now()
    pid = os.posix_spawn("/bin/sh", ["sh", "-c", command, "sh", str(path), str(tool)],
                         {"PATH": "/usr/bin:/bin", "HOME": str(path)}, setsid=True,
                         setsigdef=SHELL_SIGNAL_DEFAULTS)
    status = wait_status(pid, launch + LIMIT_S * 1_000_000_000)
    done = now()
    return {"pid": pid, "launch_boottime_ns": launch, "exit_observed_boottime_ns": done,
            "status": status, "stdout": (path / "out").read_text(errors="replace"),
            "stderr": (path / "err").read_text(errors="replace")}


def run_instrumented(tool, path):
    # The same explicit environment and own child/session, but pipes permit
    # receipt timestamps for each marker. No artificial sleep or perf/ptrace.
    pipes = [os.pipe(), os.pipe()]
    launch = now()
    pid = os.posix_spawn(
        "/bin/sh", ["sh", "-c", 'cd "$1" && exec "$2" script.xsh </dev/null', "sh", str(path), str(tool)],
        {"PATH": "/usr/bin:/bin", "HOME": str(path)}, setsid=True, setsigdef=SHELL_SIGNAL_DEFAULTS,
        file_actions=[(os.POSIX_SPAWN_DUP2, pipes[0][1], 1), (os.POSIX_SPAWN_DUP2, pipes[1][1], 2)],
    )
    buffers = {"stdout": bytearray(), "stderr": bytearray()}
    pending = {"stdout": b"", "stderr": b""}
    lines = []
    deadline = launch + LIMIT_S * 1_000_000_000
    status = None
    reaped = False
    with selectors.DefaultSelector() as sel:
        for (r, w), fd in zip(pipes, buffers, strict=True):
            os.close(w)
            sel.register(r, selectors.EVENT_READ, fd)
        try:
            while (sel.get_map() or not reaped) and now() < deadline:
                for key, _ in sel.select(timeout=0.01):
                    data = os.read(key.fd, 65536)
                    stamp = now()
                    if not data:
                        sel.unregister(key.fd)
                        continue
                    fd = key.data
                    buffers[fd].extend(data)
                    pending[fd] += data
                    while b"\n" in pending[fd]:
                        line, pending[fd] = pending[fd].split(b"\n", 1)
                        lines.append({"fd": fd, "boottime_ns": stamp, "text": line.decode(errors="replace")})
                if not reaped:
                    got, raw = os.waitpid(pid, os.WNOHANG)
                    if got:
                        status, reaped = os.waitstatus_to_exitcode(raw), True
                        exit_observed = now()
        finally:
            if not reaped:
                os.killpg(pid, signal.SIGKILL)
                os.waitpid(pid, 0)
                exit_observed = now()
            for r, _ in pipes:
                os.close(r)
    return {"pid": pid, "launch_boottime_ns": launch, "exit_observed_boottime_ns": exit_observed,
            "status": status, "stdout": buffers["stdout"].decode(errors="replace"),
            "stderr": buffers["stderr"].decode(errors="replace"), "lines": lines}


def main():
    if len(sys.argv) != 6:
        raise SystemExit("Usage: ENDING_PROBE ACF F95 RUST REPORT MODEL_DIRECTORY")
    tools = dict(zip(ARMS, map(Path, sys.argv[1:4]), strict=True))
    report = Path(sys.argv[4])
    assert sha(ORIGINAL.encode()) == ORIGINAL_SHA
    model_directory = Path(sys.argv[5])
    sys.path.insert(0, str(model_directory))
    import sets
    key = "top guarded; no hook; TERM; within 300; sleep 200 0; run 1"
    machine = sets.named(key)
    assert machine.source() == ORIGINAL and machine.status == 3 and not machine.lost and not machine.tight and machine.out == EXPECTED
    assert not any(line.startswith(key + " | ") for line in (model_directory / "changed.txt").read_text().splitlines())
    assert "probe" not in ORIGINAL and "probe within entered" in INSTRUMENTED
    identities = {arm: sha(tool.read_bytes()) for arm, tool in tools.items()}
    expected = {
        "acf": "f662318fd9ccbe0779e8d2dff03606a534aa34acbd678d94d6bbb1edb158f442",
        "f95": "ce326ec9f4feeb1425f9f288e8f6fb1a49a547516cb103e7026897e0ded7652b",
        "rust": "f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc",
    }
    assert identities == expected
    (report / "original.xsh").write_text(ORIGINAL)
    (report / "instrumented.xsh").write_text(INSTRUMENTED)
    # Validate uptime clock and quantum on the actual fixture; no wall time
    # or scheduler polling is used to infer shell kill acceptance.
    def uptime_interval():
        stamp = Path("/proc/uptime").read_text().split()[0]
        whole, fraction = stamp.split(".")
        return int(whole) * 1_000_000_000 + int(fraction) * 10_000_000
    a = now()
    stamp = uptime_interval()
    b = now()
    assert stamp <= b and stamp + 10_000_000 >= a
    workers = min(24, 4 * (os.cpu_count() or 1))
    plan = {
        "source": "acf287828320630b8c121a94069d80538362580b",
        "source_path": "top guarded; no hook; TERM; within 300; sleep 200 0; run 1",
        "source_sha256": ORIGINAL_SHA, "instrumented_sha256": sha(INSTRUMENTED.encode()),
        "products": identities, "samples_per_arm": SAMPLES, "workers": workers,
        "cpu_count": os.cpu_count(), "clock": "CLOCK_BOOTTIME and /proc/uptime 10ms intervals",
        "no_artificial_delay": True, "no_retries": True,
        "effect_boundary": "No handler-delivery timestamp available; kill rc0 proves kernel accepted the request only.",
    }
    (report / "plan.json").write_text(json.dumps(plan, indent=2) + "\n")
    results = []
    with tempfile.TemporaryDirectory(prefix="zxsh-ending-witness-") as root:
        for mode, n in SAMPLES.items():
            # Latin rotation balances position, deterministic and fixed before
            # observing any result. Both suites retain their distinct samples.
            schedule = [(i, ARMS[(i + j) % len(ARMS)]) for i in range(n) for j in range(len(ARMS))]
            def one(item):
                i, arm = item
                work = Path(root) / f"{mode}-{arm}-{i}"
                work.mkdir()
                (work / "script.xsh").write_text(ORIGINAL if mode == "original" else INSTRUMENTED)
                row = (run_original if mode == "original" else run_instrumented)(tools[arm], work)
                row.update(mode=mode, arm=arm, ordinal=i)
                classify(mode == "instrumented", row)
                return row
            with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
                for row in pool.map(one, schedule):
                    results.append(row)
                    print(mode, row["arm"], row["ordinal"], row["status"], row.get("signal_request"), flush=True)
                    with (report / "events.jsonl").open("a") as out:
                        out.write(json.dumps(row, sort_keys=True) + "\n")
    assert len(results) == sum(SAMPLES.values()) * len(ARMS)
    summary = {}
    for mode, n in SAMPLES.items():
        for arm in ARMS:
            rows = [r for r in results if r["mode"] == mode and r["arm"] == arm]
            assert sorted(r["ordinal"] for r in rows) == list(range(n))
            summary[f"{mode}/{arm}"] = {
                "samples": n, "model_match": sum(r["model_match"] for r in rows),
                "wrong_success": sum(r["wrong_success"] for r in rows),
                "timeout": sum(r["status"] is None for r in rows),
                "classifications": {key: sum(r.get("signal_request") == key for r in rows)
                                    for key in sorted({r["signal_request"] for r in rows if "signal_request" in r})},
                "predeadline_wrong_success": sum(r["wrong_success"] and r.get("signal_request") == "accepted-before-earliest-possible-deadline" for r in rows),
            }
    (report / "summary.json").write_text(json.dumps({"state": "release-hold-diagnostic-only", "summary": summary}, indent=2) + "\n")


if __name__ == "__main__":
    main()
