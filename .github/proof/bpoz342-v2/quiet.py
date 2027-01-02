"""Serialized BPOZ-342 diagnostic; this is never a release gate."""
import collections
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import platform
import subprocess
import sys
import tempfile
import threading
import time

BUNDLE = Path("/bundle")
REPORT = Path("/receipt")
PIN = "b29303014216eda9e3ec3625f37d1b89d9003c34"
FIXTURE = "oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f"
PER_ARM = 24
ARM_PATHS = {"acf": "acf", "f95": "f95", "rust": "rust", "diagnostic-armed": "diagnostic", "diagnostic-unarmed": "diagnostic"}
PINNED = {
    "acf": "f662318fd9ccbe0779e8d2dff03606a534aa34acbd678d94d6bbb1edb158f442",
    "f95": "ce326ec9f4feeb1425f9f288e8f6fb1a49a547516cb103e7026897e0ded7652b",
    "rust": "f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc",
}
SOURCES = {
    "acf": "acf287828320630b8c121a94069d80538362580b",
    "f95": "f95f0d4047e7d72aabe1813d836346b7701e498c",
    "rust": PIN,
    "diagnostic": "9c22281502587aab300345c9d3dd87a36737416a",
}
DIAGNOSTIC_TREE = "3fc0390210f98e781a804faca507ae640e4c2c5f"
DECODER_SOURCE = "9c0584a7f730e827a6c9089619e8569617cbad7c"
DECODER_BLOB = "3f1ac9c054b537e94fc42b3f6ad0eebcd8595c52"
DEADLINE_CONTROL_SHA = "4cd78981d5de5f3116503d75180e2d45309aa9f62f33688cd69dbbcbe303b4a3"
MODEL_KEY = "top guarded; no hook; TERM; within 300; sleep 200 0; run 1"
PRE_MAX_UTIL = 0.05
RUN_MAX_UTIL = 0.25
SIBLING_MAX_UTIL = 0.10
PRE_SAMPLES = 4
SAMPLE_S = 1.0


def require(ok, why):
    if not ok:
        raise ValueError(why)


def dump(name, value):
    (REPORT / name).write_text(json.dumps(value, indent=2, sort_keys=True) + "\n")


def record(handle, value):
    handle.write(json.dumps(value, sort_keys=True) + "\n")
    handle.flush()


def sha(path):
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def paths_text(path):
    try:
        return Path(path).read_text().strip()
    except OSError:
        return None


def read_cpulist(value):
    cpus = set()
    for item in value.split(","):
        lo, mid, hi = item.partition("-")
        cpus.update(range(int(lo), int(hi if mid else lo) + 1))
    return sorted(cpus)


def cpu_stat():
    result = {}
    for line in Path("/proc/stat").read_text().splitlines():
        label, *values = line.split()
        if label.startswith("cpu") and label[3:].isdigit():
            require(len(values) >= 8, "missing per-CPU steal accounting")
            result[int(label[3:])] = [int(value) for value in values[:8]]
    return result


def cgroup_stat():
    raw = paths_text("/sys/fs/cgroup/cpu.stat")
    if not raw:
        return None
    result = dict((name, int(value)) for name, value in (line.split() for line in raw.splitlines()))
    require("nr_throttled" in result and "throttled_usec" in result,
            "missing cgroup throttle accounting")
    return result


def snapshot():
    return {
        "monotonic_ns": time.monotonic_ns(),
        "cpu": cpu_stat(),
        "loadavg": paths_text("/proc/loadavg"),
        "cpu_pressure": paths_text("/proc/pressure/cpu"),
        "cpu_cgroup": cgroup_stat(),
    }


def utilization(old, new, cpu):
    delta = [b - a for a, b in zip(old["cpu"][cpu], new["cpu"][cpu], strict=True)]
    ticks = sum(delta)
    require(ticks > 0 and min(delta) >= 0, f"invalid counter interval on CPU {cpu}")
    idle, wait, steal = delta[3], delta[4], delta[7]
    return {"util": (ticks - idle - wait) / ticks, "steal_ticks": steal,
            "iowait_ticks": wait, "total_ticks": ticks}


def quiet_intervals(samples, cpus, chosen, active):
    intervals, complaints = [], []
    for i, (older, newer) in enumerate(zip(samples, samples[1:])):
        elapsed = (newer["monotonic_ns"] - older["monotonic_ns"]) / 1e9
        if elapsed < .75 or elapsed > 1.25:
            complaints.append(f"sample {i}: {elapsed:.3f}s outside monitor cadence")
        usage = {}
        for cpu in cpus:
            usage[cpu] = utilization(older, newer, cpu)
            maximum = (RUN_MAX_UTIL if cpu == chosen else SIBLING_MAX_UTIL) if active else PRE_MAX_UTIL
            if usage[cpu]["util"] > maximum or usage[cpu]["steal_ticks"]:
                complaints.append(f"sample {i}: CPU {cpu} utilization/steal exceeds bound")
        ago, now = older["cpu_cgroup"], newer["cpu_cgroup"]
        if ago is None or now is None:
            complaints.append(f"sample {i}: throttle accounting unavailable")
        elif any(now[key] != ago[key] for key in ("nr_throttled", "throttled_usec")):
            complaints.append(f"sample {i}: observed cgroup throttling")
        intervals.append({"seconds": elapsed, "cpu": usage})
    return intervals, complaints


def classify_trace(case, parser):
    try:
        trace = parser(case["trace"], case["status"], schema=2)
        events = []
        for line in case["trace"].splitlines()[2:-1]:
            _, timestamp, name, x, y, z = line.split("\t")
            ns = int(timestamp)
            require(case["launch_monotonic_ns"] <= ns <= case["exit_observed_monotonic_ns"],
                    "trace timestamp outside actual process observation interval")
            events.append((ns, name, int(x), int(y), int(z)))
    except (TypeError, ValueError) as error:
        return {"invalid_trace": str(error), "chronology": "unavailable"}
    def times(name):
        return [ns for ns, event, *_ in events if event == name]
    chronology = "sealed-trace-observation"
    if case["wrong_success"]:
        handler, deadline = trace["handler_ns"], trace["deadline_ns"]
        timeout, expiry, terminal = (times(n) for n in ("timeout_result", "command_expire_begin", "runtime_status"))
        if (handler is not None and trace["classification"].startswith("primary-handler-")
                and len(timeout) == len(expiry) == len(terminal) == 1
                and deadline <= expiry[0] <= timeout[0] <= terminal[0] and handler <= terminal[0]):
            forwards = [ns for ns, name, sig, *_ in events if name == "relay_forward" and sig == 15]
            details = trace["wait_empty_detail"]
            detail = details[0] if len(details) == 1 else None
            if detail is None or detail["exceptional_revents"] or not detail["scope_first"] or times("wait_term"):
                chronology = "armed-wrong-v2-detail-unavailable-or-ambiguous"
            elif handler >= deadline and detail["relay"] == 0:
                chronology = "armed-wrong-v2-deadline-first-no-prior-relay"
            elif any(handler <= ns < deadline for ns in forwards) and detail["relay"] == 15:
                chronology = ("armed-wrong-v2-timely-relay-terminal-suppressed" if detail["terminal_suppressed"]
                              else "armed-wrong-v2-timely-relay-no-observed-terminal")
            elif handler < deadline and detail["relay"] == 0 and detail["cause"] == "wake" and detail["wake_readable"]:
                chronology = "armed-wrong-v2-early-handler-wake-before-next-checkpoint"
            else:
                chronology = "armed-wrong-v2-unclassified"
        else:
            chronology = "armed-wrong-unclassified"
    return {**trace, "chronology": chronology}


def load_oracle():
    spec = importlib.util.spec_from_file_location("causal", BUNDLE / "zxsh-ending-causal.py")
    require(spec is not None and spec.loader is not None, "cannot import pinned causal driver")
    mod = importlib.util.module_from_spec(spec)
    source = (BUNDLE / "zxsh-ending-causal.py").read_bytes()
    require(hashlib.sha1(f"blob {len(source)}\0".encode() + source).hexdigest() == DECODER_BLOB,
            "wrong v2 decoder bytes")
    spec.loader.exec_module(mod)
    sys.path.insert(0, str(BUNDLE / "model"))
    import sets
    model = sets.named(MODEL_KEY)
    require(model.source() == mod.ORIGINAL and mod.sha(mod.ORIGINAL.encode()) == mod.ORIGINAL_SHA
            and mod.ORIGINAL_SHA == "ac0e8f4b009e1cbab8c1738479cace69a7ba1b924bb59ecbb8ffefc398f35b37",
            "source/model mismatch")
    require(model.status == 3 and not model.tight and not model.lost
            and model.out == mod.EXPECTED == ["s2", "ge", "g"], "changed ending model")
    require(not any(line.startswith(MODEL_KEY + " | ") for line in
                    (BUNDLE / "model/changed.txt").read_text().splitlines()), "disallowed changed row")
    return mod


def checked_products():
    inputs = json.loads((BUNDLE / "inputs.json").read_text())
    require(inputs["schema"] == 2 and inputs["mode"] in ("controls", "cohort"), "invalid v2 mode")
    require(inputs["fixture"] == FIXTURE and inputs["reference"] == PIN and
            inputs["diagnostic_source"] == SOURCES["diagnostic"] and inputs["diagnostic_tree"] == DIAGNOSTIC_TREE and
            inputs["decoder_source"] == DECODER_SOURCE and inputs["decoder_blob"] == DECODER_BLOB,
            "v2 input identity mismatch")
    diag = json.loads((BUNDLE / "provenance/diagnostic.json").read_text())
    require(diag["state"] == "diagnostic-only-never-publish" and diag["source"] == SOURCES["diagnostic"] and
            diag["tree"] == DIAGNOSTIC_TREE and diag["xsh"] == PIN and diag["decoder_source"] == DECODER_SOURCE and
            diag["decoder_blob"] == DECODER_BLOB, "wrong diagnostic manifest provenance")
    pinned = {"diagnostic": diag["product_sha256"]}
    if inputs["mode"] == "cohort":
        pinned = {**PINNED, **pinned}
        require(inputs["reviewed_control"]["product_sha256"] == diag["product_sha256"] and
                inputs["reviewed_control"]["state"] == "V2_RECORD_CONTROLS_PASSED_RELEASE_HOLD",
                "cohort missing exact reviewed control admission")
    require(inputs["binaries"] == pinned, "incorrect v2 input product set")
    tools = {name: BUNDLE / "bin" / name for name in pinned}
    require({name: sha(file) for name, file in tools.items()} == pinned, "incorrect product identity")
    version = subprocess.run([str(tools["diagnostic"]), "--version"], check=True, capture_output=True, text=True, timeout=5)
    require(version.stdout == f"xsh 0.0.1 ({SOURCES['diagnostic']})\n" and not version.stderr,
            "wrong v2 product version")
    return inputs["mode"], pinned, tools


def drain():
    deadline = time.monotonic() + 1.0
    first = None
    while True:
        residual = sorted(int(p.name) for p in Path("/proc").iterdir()
                          if p.name.isdecimal() and int(p.name) not in (1, os.getpid()))
        if first is None:
            first = residual
        if not residual or time.monotonic() >= deadline:
            return {"first": first, "remaining": residual}
        time.sleep(.01)


def record_controls(oracle, tool, root):
    for name, source, expected, no_deadline in (
        ("fd-control", oracle.CONTROL, "diagnostic-fd-closed\n", True),
        ("deadline-control", (BUNDLE / "deadline-control.xsh").read_text(), "diagnostic-v2-deadline\n", False),
    ):
        if not no_deadline:
            require(sha(BUNDLE / "deadline-control.xsh") == DEADLINE_CONTROL_SHA, "wrong synthetic deadline control")
        path = root / name
        path.mkdir()
        (path / "script.xsh").write_text(source)
        case = oracle.run(tool, path, True)
        case.update(stdout_hex=(path / "out").read_bytes().hex(), stderr_hex=(path / "err").read_bytes().hex())
        dump(name + ".json", case)
        require(case["status"] == 0 and case["stdout"] == expected and case["stderr"] == "", name + " failed")
        validated = oracle.parse_trace(case["trace"], case["status"], control=no_deadline, schema=2)
        for line in case["trace"].splitlines()[2:-1]:
            ns = int(line.split("\t")[1])
            require(case["launch_monotonic_ns"] <= ns <= case["exit_observed_monotonic_ns"],
                    "control trace timestamp outside process observation interval")
        if not no_deadline:
            details = validated["wait_empty_detail"]
            require(validated["classification"] == "no-primary-handler" and validated["timeout_result"] and
                    len(details) == 1 and details[0]["cause"] == "deadline" and details[0]["scope_first"] and
                    not details[0]["terminal_observed"] and details[0]["primary"] == details[0]["relay"] == 0 and
                    not details[0]["exceptional_revents"], "deadline control did not produce actual v2 empty/deadline detail")
        dump(name + "-validation.json", validated)
        residual = drain()
        dump(name + "-drain.json", residual)
        require(not residual["remaining"], name + " left live processes")


def run():
    require(platform.system() == "Linux" and platform.machine() == "x86_64" and os.getuid() != 0,
            "native nonroot Linux AMD64 required")
    status = dict(line.split(":", 1) for line in Path("/proc/self/status").read_text().splitlines() if ":" in line)
    require(int(status["CapEff"], 16) == 0 and int(status["Seccomp"]) == 2,
            "expected cap-free standard seccomp fixture")
    require(os.environ.get("BPOZ342_FIXTURE") == FIXTURE, "wrong fixture identity")
    supported = set(Path("/proc/cpuinfo").read_text().split())
    require({"avx2", "bmi2", "fma", "movbe", "aes", "pclmulqdq", "adx"} <= supported,
            "native processor lacks pinned product ISA")
    cpu_set = sorted(os.sched_getaffinity(0))
    require(len(cpu_set) >= 2, "need one test CPU plus a separate monitor core")
    topology = {}
    for cpu in cpu_set:
        base = Path(f"/sys/devices/system/cpu/cpu{cpu}/topology")
        siblings = read_cpulist((base / "thread_siblings_list").read_text().strip())
        require(cpu in siblings, "incomplete CPU topology")
        topology[cpu] = {
            "siblings": siblings, "core": paths_text(base / "core_id"),
            "package": paths_text(base / "physical_package_id"),
        }
    mode, pinned, tools = checked_products()
    oracle = load_oracle()
    if mode == "controls":
        require(os.getppid() == 1 and not drain()["remaining"], "expected exclusive disposable PID namespace")
        # This path never executes the original fixture or a cohort.
        with tempfile.TemporaryDirectory(prefix="bpoz342-v2-controls-") as path:
            record_controls(oracle, tools["diagnostic"], Path(path))
        require({name: sha(file) for name, file in tools.items()} == pinned, "v2 binary hash changed")
        dump("summary.json", {
            "state": "V2_RECORD_CONTROLS_PASSED_RELEASE_HOLD", "original_executions": 0,
            "sources": SOURCES, "diagnostic_tree": DIAGNOSTIC_TREE, "decoder_source": DECODER_SOURCE,
            "decoder_blob": DECODER_BLOB, "product_sha256": pinned["diagnostic"], "fixture": FIXTURE,
            "host": list(os.uname()), "uid": os.getuid(), "cap_eff": status["CapEff"].strip(),
            "seccomp": status["Seccomp"].strip(), "qualification": "negative/positive record controls only; release HOLD",
        })
        return 0
    (REPORT / "original.xsh").write_text(oracle.ORIGINAL)
    dump("plan.json", {
        "model_case": MODEL_KEY, "original_sha256": oracle.ORIGINAL_SHA,
        "binary_sha256": pinned, "sources": SOURCES, "fixture": FIXTURE,
        "decoder_source": DECODER_SOURCE, "decoder_blob": DECODER_BLOB, "trace_schema": 2,
        "reference": PIN, "samples_per_arm": PER_ARM, "arms": list(ARM_PATHS),
        "workers": 1, "before_window_s": PRE_SAMPLES * SAMPLE_S, "pre_max_util": PRE_MAX_UTIL,
        "active_max_util": RUN_MAX_UTIL, "sibling_max_util": SIBLING_MAX_UTIL,
        "no_retries": True, "no_artificial_delay_in_fixture": True,
        "release": "HOLD; no zero-failure or diagnostic-only result can qualify the shipping artifact",
    })
    dump("environment.json", {
        "uname": list(os.uname()), "uid": os.getuid(), "gid": os.getgid(), "initial_affinity": cpu_set,
        "cap_eff": status["CapEff"].strip(), "seccomp": status["Seccomp"].strip(),
        "cpu_max": paths_text("/sys/fs/cgroup/cpu.max"), "cgroup": paths_text("/proc/self/cgroup"),
        "vcpu_topology": topology, "processor": next((l for l in Path("/proc/cpuinfo").read_text().splitlines()
                                                     if l.startswith("model name")), None),
        "physical_host_exclusivity": "unobservable on shared cloud; thresholds qualify observed vCPU conditions only",
    })
    pre = [snapshot()]
    for _ in range(PRE_SAMPLES):
        time.sleep(SAMPLE_S)
        pre.append(snapshot())
    dump("preflight-raw.json", pre)
    candidates = []
    for cpu in cpu_set:
        siblings = topology[cpu]["siblings"]
        monitors = [other for other in cpu_set if not set(siblings) & set(topology[other]["siblings"])]
        if not monitors:
            continue
        require(all(sib in pre[0]["cpu"] for sib in siblings), "unobservable SMT siblings")
        deltas, refusals = quiet_intervals(pre, siblings, cpu, active=False)
        score = max(v["util"] for d in deltas for v in d["cpu"].values())
        candidates.append({"cpu": cpu, "monitors": monitors, "score": score,
                           "observations": deltas, "refusals": refusals})
    admitted = sorted((row for row in candidates if not row["refusals"]), key=lambda r: (r["score"], r["cpu"]))
    dump("quiet-admission.json", {"admitted": bool(admitted), "candidates": candidates,
                                  "selected": admitted[0] if admitted else None})
    if not admitted:
        dump("summary.json", {"state": "HOLD_QUIET_NOT_ADMITTED", "observed": 0})
        return 4
    selected = admitted[0]["cpu"]
    eligible_monitors = set(admitted[0]["monitors"])
    monitor_cpu = min(eligible_monitors, key=lambda c: (-max(utilization(a,b,c)["util"] for a,b in zip(pre,pre[1:])), c))
    siblings = topology[selected]["siblings"]

    samples, problems = [], []
    stop, ready = threading.Event(), threading.Event()
    def watch():
        try:
            os.sched_setaffinity(0, {monitor_cpu})
            require(os.sched_getaffinity(0) == {monitor_cpu}, "monitor affinity mismatch")
            with (REPORT / "scheduler.jsonl").open("x") as evidence:
                while True:
                    sample = {**snapshot(), "monitor_affinity": sorted(os.sched_getaffinity(0))}
                    samples.append(sample)
                    record(evidence, sample)
                    ready.set()
                    if stop.wait(SAMPLE_S):
                        break
        except Exception as error:
            problems.append(f"{type(error).__name__}: {error}")
            ready.set()

    os.sched_setaffinity(0, {selected})
    require(os.sched_getaffinity(0) == {selected}, "test affinity mismatch")
    dump("affinity.json", {"diagnostic_and_children": [selected], "monitor": [monitor_cpu],
                           "smt_siblings_accounted": siblings})
    thread = threading.Thread(target=watch, name="bpoz342-scheduler", daemon=True)
    thread.start()
    rows = []

    try:
        require(ready.wait(3) and not problems, f"monitor failed: {problems}")
        require(os.getppid() == 1 and not drain()["remaining"], "expected exclusive disposable PID namespace")
        child = subprocess.run([sys.executable, "-I", "-B", "-c",
                                "import os; print(*sorted(os.sched_getaffinity(0)))"],
                               capture_output=True, text=True, check=True, start_new_session=True, timeout=5)
        require(child.stdout == f"{selected}\n" and not child.stderr, "child did not inherit chosen CPU")
        dump("child-affinity-control.json", {"cpu": selected, "stdout": child.stdout,
                                             "parent": os.getppid(), "namespace": os.readlink("/proc/self/ns/pid")})
        with tempfile.TemporaryDirectory(prefix="bpoz342-") as temp:
            root = Path(temp)
            record_controls(oracle, tools["diagnostic"], root)
            require(not drain()["remaining"], "record controls left live processes; no overlapping trial")
            arms = tuple(ARM_PATHS)
            schedule = [(n, arms[(n + position) % len(arms)]) for n in range(PER_ARM) for position in range(len(arms))]
            dump("schedule.json", schedule)
            with (REPORT / "events.jsonl").open("x") as evidence:
                for n, arm in schedule:
                    require(not problems and os.sched_getaffinity(0) == {selected}, "affinity or monitor changed")
                    path = root / f"{arm}-{n}"
                    path.mkdir()
                    (path / "script.xsh").write_text(oracle.ORIGINAL)
                    armed = arm == "diagnostic-armed"
                    case = oracle.run(tools[ARM_PATHS[arm]], path, armed)
                    stdout, stderr = (path / "out").read_bytes(), (path / "err").read_bytes()
                    case.update(arm=arm, ordinal=n, launch_thread_affinity=sorted(os.sched_getaffinity(0)), stdout_hex=stdout.hex(),
                                stderr_hex=stderr.hex(), wrong_success=case["status"] == 0,
                                model_match=(case["status"] == 3 and case["stdout"].split() == oracle.EXPECTED))
                    if armed:
                        case["trace_validation"] = classify_trace(case, oracle.parse_trace)
                    case["drain"] = drain()
                    record(evidence, case)
                    rows.append(case)
                    require(not case["drain"]["remaining"], "previous specimen left live processes; no overlapping trial")
                    # Rust can create preparing/cache files under this
                    # case's private HOME. Keep each fresh, distinct directory
                    # until our enclosing TemporaryDirectory cleans the tree.
                    if case["status"] is None or "invalid_trace" in case.get("trace_validation", {}):
                        raise ValueError("timeout or invalid trace; preserved raw, no retry")
    finally:
        # Get one final full sample covering the last case. The tested process
        # has already exited; this only keeps the scheduler monitor alive.
        time.sleep(SAMPLE_S)
        stop.set()
        thread.join(3)
        os.sched_setaffinity(0, set(cpu_set))

    require(not thread.is_alive() and len(samples) >= 2 and not problems, f"scheduler observation failed: {problems}")
    require(samples[0]["monotonic_ns"] <= rows[0]["launch_monotonic_ns"]
            and samples[-1]["monotonic_ns"] >= rows[-1]["exit_observed_monotonic_ns"], "scheduler observation doesn't cover runs")
    intervals, noise = quiet_intervals(samples, siblings, selected, active=True)
    dump("quiet-run.json", {"observed_quiet": not noise, "intervals": intervals, "refusals": noise})
    verify = {name: sha(file) for name, file in tools.items()}
    require(verify == pinned, "binary hash changed")
    per_arm = {}
    for arm in ARM_PATHS:
        records = [row for row in rows if row["arm"] == arm]
        require([r["ordinal"] for r in records] == list(range(PER_ARM)), "incomplete arm")
        per_arm[arm] = {**collections.Counter("match" if r["model_match"] else "nonmatch" for r in records),
                        "wrong_success": [r["ordinal"] for r in records if r["wrong_success"]],
                        "chronologies": dict(collections.Counter(
                            r["trace_validation"]["chronology"] for r in records if "trace_validation" in r))}
    false_acf = per_arm["acf"]["wrong_success"]
    witnessed = [r["trace_validation"]["chronology"] for r in rows
                 if r["arm"] == "diagnostic-armed" and r["status"] == 0
                 and r["stdout_hex"] == b"s2\nge\ng\n".hex() and not r["stderr_hex"]]
    matching_acf = any(r["arm"] == "acf" and r["status"] == 0
                       and r["stdout_hex"] == b"s2\nge\ng\n".hex() and not r["stderr_hex"] for r in rows)
    if noise:
        state = "HOLD_QUIET_WINDOW_VIOLATED"
    elif matching_acf and witnessed and any(c in (
        "armed-wrong-v2-deadline-first-no-prior-relay",
        "armed-wrong-v2-timely-relay-terminal-suppressed",
        "armed-wrong-v2-timely-relay-no-observed-terminal",
        "armed-wrong-v2-early-handler-wake-before-next-checkpoint",
    ) for c in witnessed):
        state = "HOLD_SHIPPING_WRONG_AND_ARMED_V2_WAIT_OBSERVATION"
    elif false_acf or any(v["wrong_success"] for v in per_arm.values()):
        state = "HOLD_WRONG_SUCCESS_CAUSE_NOT_ESTABLISHED"
    else:
        state = "HOLD_NO_WRONG_SUCCESS_OBSERVED"
    dump("summary.json", {
        "state": state, "rows": len(rows), "observed_quiet": not noise, "per_arm": per_arm,
        "after_binary_sha256": verify, "matching_shipping_wrong_status_observed": matching_acf,
        "armed_matching_wrong_chronologies": witnessed,
        "limitation": "Armed distinct product timeline is causal evidence for that occurrence, not proof of exact shipping internal mechanism. No release or waiver.",
    })
    return 4 if noise else 5 if any(v["wrong_success"] for v in per_arm.values()) else 3


if __name__ == "__main__":
    try:
        sys.exit(run())
    except Exception as failure:
        dump("failure.json", {"state": "HOLD_INFRA_OR_TRACE_REFUSAL",
                              "error": f"{type(failure).__name__}: {failure}"})
        raise
