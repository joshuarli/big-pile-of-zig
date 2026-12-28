#!/usr/bin/env python3
"""Bounded hosted diagnostic for the already-qualified native timing binary."""
import hashlib
import itertools
import json
import math
import os
import pathlib
import random
import re
import resource
import statistics
import struct
import subprocess
import sys
import time
import zipfile

SOURCE = "479b395fc1384c5102c60571e0ad18a6bce42f1c"
PRIOR_WORKFLOW = "e6cfdb4514e4135a3e49316189db78746b3ddb70"
ARCHIVES = {
    "amd64": ("912f0f0dea4b83a3a7a66414d264b55317c0d8b85c9bedcab78c9420bac59fc2",
              "30ab212fdcf5a4d4b8c95ee124b109c3a2051df73a5e0afff2f03adeace41e38", 62, "x86_64"),
    "arm64": ("36e1e13f1cd745b599d7d2fc34d9a2f95e7794fca3c2eab20013a49fcafc3e4d",
              "f8c0199ae5ac00dda6536d7391776f874a66df00d26afb85c8f28e4ed28f4c98", 183, "aarch64"),
}
OPS = ("x25519", "chacha20-poly1305", "aes-256-gcm", "sha256")
SAMPLES = 512
REPEATS = 5
ORDER_SEED = 0xB0F27
# Fixed before execution; no data-dependent repeats, filtering or retuning.
POLICY = {
    "min_child_cpu_wall_ratio": 0.95, "max_context_switches_per_second": 5,
    "context_switch_floor": 3, "max_guest_busy_fraction": 0.03,
    "guest_tick_allowance": 2, "max_median_same_arm_drift": 0.05,
    "max_same_arm_drift": 0.10, "max_abs_t": 10.0,
    "settle_seconds": 8, "idle_window_seconds": 2, "per_run_idle_seconds": 0.5,
    "max_run_seconds": 30, "repeats_each": REPEATS, "samples_each_class": SAMPLES,
    "outer_order_seed": ORDER_SEED,
}
LINE = re.compile(r"^qualification: timing (\S+) kind=(\S+) iterations=(\d+) samples_per_class=(\d+) "
                  r"t=([-+0-9.]+) fixed_ns_per_op=([0-9.]+) varied_ns_per_op=([0-9.]+) result=(\S+)$")


def dump(path, obj):
    path.write_text(json.dumps(obj, indent=2, sort_keys=True, allow_nan=False) + "\n")


def digest(data):
    return hashlib.sha256(data).hexdigest()


def verify_binary(archive, out, arch):
    zip_sha, binary_sha, machine, uname = ARCHIVES[arch]
    if os.uname().machine != uname or digest(archive.read_bytes()) != zip_sha:
        raise ValueError("architecture or original proof ZIP digest mismatch")
    with zipfile.ZipFile(archive) as z:
        names = [n for n in z.namelist() if not n.endswith("/")]
        if len(names) != len(set(names)) or any(n.startswith("/") or ".." in n.split("/") for n in names):
            raise ValueError("unsafe or duplicate proof ZIP entry")
        hashes = {}
        for line in z.read("SHA256SUMS.receipt").decode().splitlines():
            sha, name = line.split(None, 1)
            if not name.startswith("./") or name[2:] in hashes:
                raise ValueError("invalid proof manifest")
            hashes[name[2:]] = sha
        if len(hashes) != 35 or set(hashes) != set(names) - {"SHA256SUMS.receipt"}:
            raise ValueError("wrong proof manifest coverage")
        for n, sha in hashes.items():
            if digest(z.read(n)) != sha:
                raise ValueError("proof manifest mismatch: " + n)
        identity = dict(line.split("=", 1) for line in z.read("identity.txt").decode().splitlines())
        if (identity["source"], identity["workflow"], identity["arch"]) != (SOURCE, PRIOR_WORKFLOW, arch):
            raise ValueError("wrong source/workflow/architecture in prior proof")
        binary = z.read("qualification-primitives")
        if digest(binary) != binary_sha or not z.read("executables.sha256").decode().splitlines()[-1].startswith(binary_sha + " "):
            raise ValueError("wrong previously statically verified binary")
        prior_image = json.loads(z.read("qa-image.json"))[0]
    # Exact previous static verification and checksum are authoritative; check
    # ELF machine and no loader/needed dynamic objects again, without mutation.
    if binary[:6] != b"\x7fELF\x02\x01" or struct.unpack_from("<H", binary, 18)[0] != machine:
        raise ValueError("wrong native ELF")
    phoff = struct.unpack_from("<Q", binary, 32)[0]
    entsize, num = struct.unpack_from("<HH", binary, 54)
    if entsize < 56 or phoff + entsize * num > len(binary):
        raise ValueError("bad ELF program headers")
    for i in range(num):
        kind, _, off, _, _, size, _, _ = struct.unpack_from("<IIQQQQQQ", binary, phoff + i * entsize)
        if kind == 3:  # PT_INTERP
            raise ValueError("unexpected dynamic ELF loader")
        if kind == 2:  # PT_DYNAMIC
            if off + size > len(binary) or size % 16:
                raise ValueError("invalid ELF dynamic segment")
            for j in range(off, off + size, 16):
                tag, _ = struct.unpack_from("<qQ", binary, j)
                if tag == 0:
                    break
                if tag == 1:  # DT_NEEDED
                    raise ValueError("unexpected dynamic ELF dependency")
    # The original binary is retained in the prior immutable proof ZIP.
    # Execute this exact temporary copy, rather than duplicating it in the new receipt.
    path = pathlib.Path("/tmp/bpoz11-qualified-native")
    path.write_bytes(binary)
    path.chmod(0o500)
    dump(out / "binary-identity.json",
         {"source": SOURCE, "prior_workflow": PRIOR_WORKFLOW, "arch": arch,
          "prior_zip_sha256": zip_sha, "binary_sha256": binary_sha,
          "prior_qa_image_id": prior_image["Id"], "manifest_members": len(hashes),
          "static_elf": "exact earlier verified bytes, native machine, no PT_INTERP/DT_NEEDED"})
    return path


def cpulist(text):
    result = set()
    for part in text.strip().split(","):
        a, sep, b = part.partition("-")
        if a:
            result.update(range(int(a), int(b) + 1) if sep else [int(a)])
    return result


def cpu_stats():
    result = {}
    for line in pathlib.Path("/proc/stat").read_text().splitlines():
        parts = line.split()
        if parts and re.fullmatch(r"cpu\d+", parts[0]):
            result[int(parts[0][3:])] = tuple(map(int, parts[1:9]))
    return result


def stat_delta(before, after, cpus):
    result = {}
    for cpu in sorted(cpus):
        d = [b - a for a, b in zip(before[cpu], after[cpu])]
        if len(d) != 8 or min(d) < 0:
            raise ValueError("CPU accounting invalid")
        # user,nice,system,idle,iowait,irq,softirq,steal; count iowait as noise.
        result[cpu] = {"total": sum(d), "busy": sum(d) - d[3],
                       "idle": d[3], "iowait": d[4], "irq": d[5] + d[6],
                       "steal": d[7]}
    return result


def busy_limit(d):
    return max(POLICY["guest_tick_allowance"], POLICY["max_guest_busy_fraction"] * d["total"])


def idle_ok(d):
    return d["total"] > 0 and d["steal"] == 0 and d["busy"] <= busy_limit(d)


def sample_idle(cpus, seconds):
    a = cpu_stats()
    time.sleep(seconds)
    return stat_delta(a, cpu_stats(), cpus)


def read_optional(path):
    try:
        return pathlib.Path(path).read_text().strip()
    except OSError:
        return None


def cgroup_cpu():
    result = {}
    for line in pathlib.Path("/sys/fs/cgroup/cpu.stat").read_text().splitlines():
        name, value = line.split()
        result[name] = int(value)
    if not {"nr_throttled", "throttled_usec"} <= result.keys():
        raise ValueError("cgroup CPU bandwidth counters unavailable")
    return result


def choose_cpu(out):
    allowed = os.sched_getaffinity(0)
    online = cpulist(pathlib.Path("/sys/devices/system/cpu/online").read_text())
    siblings = {i: cpulist(pathlib.Path(f"/sys/devices/system/cpu/cpu{i}/topology/thread_siblings_list").read_text()) & online
                for i in allowed}
    watched = set().union(*siblings.values())
    if not watched or not allowed <= watched:
        raise ValueError("guest CPU topology unavailable")
    quota_text = pathlib.Path("/sys/fs/cgroup/cpu.max").read_text().strip()
    quota, period = quota_text.split()
    if quota != "max" and int(quota) < int(period):
        raise ValueError("guest CPU quota below one core")
    # Only whitelisted non-identifying CPU fields.
    fields = {"processor", "vendor_id", "model name", "cpu family", "model", "stepping",
              "flags", "Features", "CPU implementer", "CPU architecture", "CPU part", "CPU revision"}
    cpu_info = []
    for line in pathlib.Path("/proc/cpuinfo").read_text().splitlines():
        if ":" in line and line.split(":", 1)[0].strip() in fields:
            cpu_info.append(line)
    time.sleep(POLICY["settle_seconds"])
    initial = sample_idle(watched, POLICY["idle_window_seconds"])
    candidates = []
    for target in sorted(allowed):
        for monitor in sorted(allowed - siblings[target]):
            if siblings[target] & siblings[monitor]:
                continue
            if all(idle_ok(initial[cpu]) for cpu in siblings[target]):
                score = max(initial[cpu]["busy"] / initial[cpu]["total"] for cpu in siblings[target])
                candidates.append((score, target, monitor))
    hardware = {"allowed": sorted(allowed), "online": sorted(online),
                "siblings": {str(k): sorted(v) for k, v in siblings.items()},
                "initial_idle": initial, "cpu_info": cpu_info, "quota": quota_text,
                "cpuset_effective": read_optional("/sys/fs/cgroup/cpuset.cpus.effective"),
                "cpu_pressure": read_optional("/sys/fs/cgroup/cpu.pressure"),
                "clock_ticks": os.sysconf("SC_CLK_TCK"), "monotonic_resolution": time.get_clock_info("monotonic").resolution,
                "hypervisor_isolation": "not provable from guest counters"}
    if not candidates:
        dump(out / "hardware.json", hardware)
        raise ValueError("no quiet guest target plus separate monitor core")
    _, target, monitor = min(candidates)
    os.sched_setaffinity(0, {monitor})
    if os.sched_getaffinity(0) != {monitor}:
        raise ValueError("monitor affinity failed")
    hardware.update({"target": target, "monitor": monitor,
                     "target_siblings": sorted(siblings[target]),
                     "frequency_governor": read_optional(f"/sys/devices/system/cpu/cpu{target}/cpufreq/scaling_governor"),
                     "frequency_khz": read_optional(f"/sys/devices/system/cpu/cpu{target}/cpufreq/scaling_cur_freq")})
    dump(out / "hardware.json", hardware)
    return target, monitor, siblings[target]


def parse_rows(text, iterations):
    rows = {}
    for line in text.splitlines():
        m = LINE.fullmatch(line)
        if not m:
            if line.startswith("qualification: timing "):
                raise ValueError("malformed timing result")
            continue
        op, kind, iters, samples, t, fixed, varied, result = m.groups()
        if op not in OPS or op in rows or int(iters) != iterations or int(samples) != SAMPLES:
            raise ValueError("unexpected operation or timing dimensions")
        expected_kind = "repeatability-only" if op == "sha256" else "fixed-versus-varied-secret"
        if kind != expected_kind:
            raise ValueError("incorrect timing population")
        t, fixed, varied = map(float, (t, fixed, varied))
        if not all(map(math.isfinite, (t, fixed, varied))) or min(fixed, varied) <= 0:
            raise ValueError("invalid timing statistics")
        good = "control_stable" if op == "sha256" else "below_threshold"
        bad = "control_unstable" if op == "sha256" else "threshold_exceeded"
        if result not in (good, bad) or (result == good and abs(t) > POLICY["max_abs_t"]):
            raise ValueError("inconsistent timing verdict")
        rows[op] = {"kind": kind, "t": t, "fixed_ns_per_op": fixed, "varied_ns_per_op": varied,
                    "result": result, "pass": result == good}
    return rows


def drift(values):
    differences = [abs(a - b) / ((a + b) / 2) for a, b in itertools.combinations(values, 2)]
    return {"median": statistics.median(differences), "max": max(differences),
            "pass": statistics.median(differences) <= POLICY["max_median_same_arm_drift"]
                    and max(differences) <= POLICY["max_same_arm_drift"]}


def run_one(binary, out, number, iterations, target, monitor, watched):
    stem = f"run-{number:02d}-i{iterations}"
    before_idle = sample_idle(watched, POLICY["per_run_idle_seconds"])
    before = cpu_stats()
    before_cgroup = cgroup_cpu()
    before_usage = resource.getrusage(resource.RUSAGE_CHILDREN)
    start = time.monotonic_ns()
    def bind():
        os.sched_setaffinity(0, {target})
    with (out / (stem + ".stdout")).open("wb") as stdout, (out / (stem + ".stderr")).open("wb") as stderr:
        proc = subprocess.Popen([str(binary), "timing", str(iterations), str(SAMPLES)],
                                stdout=stdout, stderr=stderr, preexec_fn=bind)
        try:
            affinity = sorted(os.sched_getaffinity(proc.pid))
        except ProcessLookupError:
            affinity = []
        timed_out = False
        try:
            rc = proc.wait(timeout=POLICY["max_run_seconds"])
        except subprocess.TimeoutExpired:
            proc.kill()
            rc = proc.wait()
            timed_out = True
    wall = (time.monotonic_ns() - start) / 1e9
    after_usage = resource.getrusage(resource.RUSAGE_CHILDREN)
    after_cgroup = cgroup_cpu()
    measured = stat_delta(before, cpu_stats(), watched)
    cpu = (after_usage.ru_utime + after_usage.ru_stime) - (before_usage.ru_utime + before_usage.ru_stime)
    niv = after_usage.ru_nivcsw - before_usage.ru_nivcsw
    nv = after_usage.ru_nvcsw - before_usage.ru_nvcsw
    target_stat = measured[target]
    outside_busy = max(0., target_stat["busy"] - cpu * os.sysconf("SC_CLK_TCK"))
    checks = {
        "target_affinity": affinity == [target], "monitor_affinity": os.sched_getaffinity(0) == {monitor},
        "initial_idle": all(idle_ok(d) for d in before_idle.values()),
        "no_steal": all(d["steal"] == 0 for d in measured.values()),
        "sibling_idle": all(idle_ok(d) for i, d in measured.items() if i != target),
        "target_other_busy": target_stat["total"] > 0 and outside_busy <= busy_limit(target_stat),
        "cpu_wall": wall > 0 and cpu / wall >= POLICY["min_child_cpu_wall_ratio"],
        "involuntary_context": niv <= max(POLICY["context_switch_floor"],
                                            math.ceil(wall * POLICY["max_context_switches_per_second"])),
        "no_cgroup_throttle": after_cgroup["nr_throttled"] == before_cgroup["nr_throttled"] and
                                after_cgroup["throttled_usec"] == before_cgroup["throttled_usec"],
    }
    text = (out / (stem + ".stderr")).read_text(errors="replace") + (out / (stem + ".stdout")).read_text(errors="replace")
    parser_error = None
    try:
        rows = parse_rows(text, iterations)
    except ValueError as exc:
        rows = {}
        parser_error = str(exc)
    result = {"run": number, "iterations": iterations, "return_code": rc, "timeout": timed_out,
              "affinity": affinity, "wall_seconds": wall, "child_cpu_seconds": cpu, "cpu_wall_ratio": cpu/wall,
              "involuntary_context_switches": niv, "voluntary_context_switches": nv,
              "target_outside_busy_ticks_estimate": outside_busy,
              "idle_before": before_idle, "guest_cpu_delta": measured, "cgroup_before": before_cgroup,
              "cgroup_after": after_cgroup, "admission": checks, "rows": rows, "parser_error": parser_error,
              "guest_admitted": all(checks.values()),
              "screen_pass": rc == 0 and not timed_out and set(rows) == set(OPS) and all(row["pass"] for row in rows.values())}
    dump(out / (stem + ".json"), result)
    print(stem, "guest_admitted", result["guest_admitted"], "screen_pass", result["screen_pass"], flush=True)
    return result


def main(archive, out, arch):
    summary = {"policy": POLICY, "source": SOURCE, "arch": arch,
               "production_signoff": "HELD", "formal_dudect": "NOT RUN",
               "physical_core_exclusivity": "not established on hosted VM",
               "individual_samples": "not emitted by the unchanged native binary; raw process wire reports retained"}
    dump(out / "summary.json", summary | {"decision": "STARTED"})
    try:
        binary = verify_binary(archive, out, arch)
        target, monitor, watched = choose_cpu(out)
    except (OSError, ValueError, KeyError, zipfile.BadZipFile, struct.error) as exc:
        dump(out / "summary.json", summary | {"decision": "HOLD_HOST_OR_INPUT", "error": str(exc)})
        return 1
    # Equal count of each batch size; fixed synthetic seed randomizes the
    # outer process order. Inside each process fixed/varied pairs are
    # separately balanced and pseudorandomized by the unchanged harness.
    schedule = [1] * REPEATS + [8] * REPEATS
    random.Random(ORDER_SEED).shuffle(schedule)
    summary["schedule"] = schedule
    dump(out / "summary.json", summary | {"decision": "PREDECLARED_SCHEDULE"})
    runs = []
    try:
        for i, n in enumerate(schedule, 1):
            runs.append(run_one(binary, out, i, n, target, monitor, watched))
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        dump(out / "summary.json", summary | {"decision": "HOLD_EXECUTION_ERROR",
                                             "error": str(exc), "runs": runs})
        return 1
    summary["runs"] = runs
    summary["binary_unchanged"] = digest(binary.read_bytes()) == ARCHIVES[arch][1]
    same_arm = {}
    for n in (1, 8):
        applicable = [r for r in runs if r["iterations"] == n]
        for op in OPS:
            for arm in ("fixed_ns_per_op", "varied_ns_per_op"):
                if all(op in r["rows"] for r in applicable):
                    same_arm[f"i{n}/{op}/{arm}"] = drift([r["rows"][op][arm] for r in applicable])
    summary["same_arm"] = same_arm
    admission = all(r["guest_admitted"] for r in runs)
    screen = all(r["screen_pass"] for r in runs)
    noise = len(same_arm) == 16 and all(r["pass"] for r in same_arm.values())
    passed = admission and screen and noise and summary["binary_unchanged"]
    summary["decision"] = ("ADMITTED_HOSTED_BOUNDED_SCREEN_PASS" if passed
                           else "HOLD_GUEST_NOISE_OR_SCREEN_FAILURE")
    summary["all_guest_admitted"] = admission
    summary["all_screen_pass"] = screen
    summary["all_same_arm_noise_pass"] = noise
    dump(out / "summary.json", summary)
    return 0 if passed else 1


def self_test():
    line = "qualification: timing x25519 kind=fixed-versus-varied-secret iterations=1 samples_per_class=512 t=2.500 fixed_ns_per_op=10.0 varied_ns_per_op=10.1 result=below_threshold"
    assert parse_rows(line, 1)["x25519"]["pass"]
    assert not parse_rows(line.replace("2.500", "10.001").replace("below_threshold", "threshold_exceeded"), 1)["x25519"]["pass"]
    for bad in (line + "\n" + line, line.replace("512", "511"), line.replace("2.500", "nan"),
                line.replace("2.500", "10.001"), line.replace("10.0", "0.0"), line.replace("fixed-versus-varied-secret", "repeatability-only")):
        try:
            parse_rows(bad, 1)
        except ValueError:
            pass
        else:
            raise AssertionError("invalid report accepted")
    assert len(parse_rows(line, 1)) != len(OPS)  # incomplete cannot pass
    assert drift([100, 100, 101, 99, 100])["pass"]
    assert not drift([100, 100, 100, 100, 120])["pass"]
    assert idle_ok({"total": 100, "steal": 0, "busy": 1})
    assert not idle_ok({"total": 100, "steal": 1, "busy": 1})
    assert not idle_ok({"total": 100, "steal": 0, "busy": 10})
    print("timing controller self-controls passed")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    else:
        sys.exit(main(pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3]))
