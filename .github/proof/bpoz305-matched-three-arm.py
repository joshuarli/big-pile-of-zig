#!/usr/bin/env python3
"""One bounded, artifact-only, matched AMD64 diagnostic. No production gate."""
from __future__ import annotations

import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import platform
import resource
import select
import shutil
import signal
import statistics
import subprocess
import tarfile
import tempfile
import time
import zipfile

TOOLS = ("zxsh", "zxsht", "xsh-test-helper")
WORKLOADS = ("byte-at-262144", "byte-iter-262144", "range-sum-262144")
PAIR_TYPES = ("AA", "AB", "BC", "CC", "AC", "BB")
MIXED = ("AB", "BC", "AC")
METRICS = ("cpu_ns", "wall_ns")
CPU_FLAGS = {"avx2", "bmi2", "fma", "movbe", "aes", "pclmulqdq", "adx"}
HZ = os.sysconf("SC_CLK_TCK")
EMPTY = hashlib.sha256(b"").hexdigest()


class Hold(Exception):
    def __init__(self, reason, detail):
        super().__init__(detail)
        self.reason = reason


def require(ok, detail, reason="HOLD_ADMISSION"):
    if not ok:
        raise Hold(reason, detail)


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def hash_bytes(data):
    return hashlib.sha256(data).hexdigest()


def save(path, value):
    path.write_text(json.dumps(value, sort_keys=True, indent=2) + "\n")


def zip_admit(root, record):
    path = root / "download" / (str(record["artifact"]) + ".zip")
    require(path.stat().st_size == record["zip_bytes"] and
            digest(path) == record["zip_sha256"], f"archive bytes: {path.name}")
    archive = zipfile.ZipFile(path)
    members = archive.namelist()
    require(len(set(members)) == len(members) and archive.testzip() is None,
            f"duplicate or corrupt member: {path.name}")
    return archive


def static_musl(binary, receipt):
    env = {**os.environ, "LC_ALL": "C"}
    header = subprocess.run(["readelf", "-h", "-l", "-d", str(binary)],
                            env=env, check=True, capture_output=True).stdout
    receipt["readelf"] = header.decode()
    require(b"Advanced Micro Devices X86-64" in header and
            not any(line.strip().startswith(b"INTERP ") or b"(NEEDED)" in line
                    for line in header.splitlines()), "non-static or non-native ELF")
    if binary.name != "xsh-test-helper":
        sym = subprocess.run(["nm", "-j", str(binary)], env=env,
                             check=True, capture_output=True).stdout
        names = set(sym.splitlines())
        require(b"__init_libc" in names and b"__libc_start_main_impl" not in names,
                "missing musl startup proof")
        receipt["symbols_sha256"] = hash_bytes(sym)
        receipt["musl_startup"] = True


def admit_products(root, evidence, lock):
    results = {}
    for arm, record in lock["arms"].items():
        directory = root / "products" / arm
        directory.mkdir(parents=True)
        with zip_admit(root, record) as z:
            expected = {m["path"]: m for m in record["members"]}
            require(set(z.namelist()) == set(expected), "wrong exact ZIP member inventory")
            for name, m in expected.items():
                with z.open(name) as stream:
                    require(z.getinfo(name).file_size == m["size"] and
                            hashlib.file_digest(stream, "sha256").hexdigest() == m["sha256"],
                            f"wrong ZIP member: {arm} {name}")
            tar_bytes = z.read(record["tar"])
            with tarfile.open(fileobj=io.BytesIO(tar_bytes), mode="r:gz") as t:
                expect = {m["path"]: m for m in record["tar_members"]}
                members = t.getmembers()
                require(len(members) == len(expect) and
                        {m.name for m in members} == set(expect) and
                        set(expect) == set(TOOLS) | {"manifest.json"},
                        f"wrong exact tar inventory: {arm}")
                for m in members:
                    wanted = expect[m.name]
                    require(m.isfile() and m.size == wanted["size"] and m.mode == wanted["mode"],
                            f"wrong member mode/size/type: {arm}/{m.name}")
                    with t.extractfile(m) as stream, (directory / m.name).open("xb") as output:
                        shutil.copyfileobj(stream, output)
                    path = directory / m.name
                    require(digest(path) == wanted["sha256"], f"tar member hash: {arm}/{m.name}")
                    path.chmod(m.mode)
            if arm == "A":
                require(z.read("manifest.json") == (directory / "manifest.json").read_bytes(),
                        "outer release manifest differs")
                (evidence / "A-original-archive.json").write_bytes(z.read("archive.json"))
                (evidence / "A-original-SHA256SUMS").write_bytes(z.read("SHA256SUMS"))
                (evidence / "A-original-build.log").write_bytes(z.read("build.log"))
        manifest = json.loads((directory / "manifest.json").read_text())
        require(manifest == record["manifest"], f"wrong manifest: {arm}")
        require(manifest["native_tests"] is False and
                manifest["target"] == "x86_64-linux-musl" and
                manifest["cpu"] == "x86-64-v3+aes+pclmul+adx" and
                manifest["optimize"] == "ReleaseSafe" and manifest["zig"] == "0.17.1" and
                manifest["xsh"] == "b29303014216eda9e3ec3625f37d1b89d9003c34" and
                manifest["version"] == "experimental-" + record["source"],
                f"profile/pin/version mismatch: {arm}")
        result = {"record": record, "elf": {}}
        for name in TOOLS:
            path = directory / name
            require(digest(path) == manifest["sha256"][name], f"manifest disagrees: {arm} {name}")
            result["elf"][name] = {}
            static_musl(path, result["elf"][name])
        outputs = subprocess.run([str(directory / "zxsh"), "--version"],
                                 check=True, capture_output=True)
        require(outputs.stdout == ("xsh 0.0.1 (" + record["source"] + ")\n").encode()
                and not outputs.stderr, f"wrong actual version {arm}")
        result["version"] = outputs.stdout.decode()
        results[arm] = result
        save(evidence / "admitted-products.json", results)
    return results


def verify_products(root, lock):
    for arm, record in lock["arms"].items():
        for name in TOOLS:
            require(digest(root / "products" / arm / name) == record["manifest"]["sha256"][name],
                    f"product mutated: {arm}/{name}", "HOLD_CONTROL")


def admit_controls(root, evidence, lock):
    controls = lock["controls"]
    scripts = root / "scripts"
    scripts.mkdir()
    n = 262144
    data = b"a" * (n // 2 - 1) + "é".encode() + b"b" * (n // 2 - 2) + b"\n"
    require(len(data) == n, "wrong byte input width")
    workloads = {}
    with zip_admit(root, controls) as z:
        require(len(z.namelist()) == controls["members"], "wrong correctness archive inventory")
        for path, count, script_count in (("scalar-corridor/correctness.json", 51, 45),
                                           ("previous-correctness.json", 48, 43)):
            raw = z.read(path)
            old = json.loads(raw)
            require(old["all_match"] is True and old["controls"] == count and
                    old["script_controls"] == script_count and old["arms"] == 2 and
                    len(old["cases"]) == count and
                    all(v and all(x is True for x in v.values()) for v in old["cases"].values()),
                    "old correctness control failure")
            (evidence / Path(path).name).write_bytes(raw)
        for name in WORKLOADS:
            exp = controls["workloads"][name]
            path = scripts / (name + ".xsh")
            path.write_bytes(z.read("scalar-corridor/scripts/" + path.name))
            require(path.read_bytes() == z.read("controls/scripts/" + path.name) and
                    digest(path) == exp["source_sha256"], "source fixture drift")
            stdin = data if name.startswith("byte-") else b""
            require(hash_bytes(stdin) == exp["stdin_sha256"] and
                    exp["stdout_sha256"] == exp["stderr_sha256"] == EMPTY and exp["status"] == 0,
                    "control byte fixture drift")
            for arm in ("baseline", "opt"):
                base = f"scalar-corridor/control-{name}-{arm}/"
                old = json.loads(z.read(base + "receipt.json"))
                require(old["expected_match"] is True and old["status"] == exp["status"] and
                        all(old[k] == exp[k] for k in ("source_sha256", "stdin_sha256",
                                                        "stdout_sha256", "stderr_sha256")) and
                        z.read(base + "stdout") == z.read(base + "stderr") == b"",
                        "raw original frozen control mismatch")
                save(evidence / f"prior-{name}-{arm}.json", old)
            workloads[name] = (path, stdin, exp)
    return workloads


def parse_cpulist(raw):
    result = set()
    for field in raw.strip().split(","):
        if "-" in field:
            start, end = map(int, field.split("-"))
            result.update(range(start, end + 1))
        else:
            result.add(int(field))
    return result


def read_optional(path):
    try:
        return Path(path).read_text().strip()
    except OSError:
        return None


def cpuinfo():
    records = {}
    for part in Path("/proc/cpuinfo").read_text().strip().split("\n\n"):
        row = dict((a.strip(), b.strip()) for line in part.splitlines()
                   if ":" in line for a, b in [line.split(":", 1)])
        if "processor" in row:
            records[int(row["processor"])] = row
    return records


def cpu_stats():
    out = {}
    for line in Path("/proc/stat").read_text().splitlines():
        fields = line.split()
        if fields[0].startswith("cpu") and fields[0][3:].isdigit():
            data = list(map(int, fields[1:]))
            require(len(data) >= 8, "incomplete CPU accounting", "HOLD_HOST")
            out[int(fields[0][3:])] = data
    return out


def cgroup_stats():
    # Docker's current cgroup namespace path is considered; do not change it.
    group = next((line[3:] for line in Path("/proc/self/cgroup").read_text().splitlines()
                  if line.startswith("0::")), None)
    require(group is not None, "v2 cgroup unavailable", "HOLD_HOST")
    root = Path("/sys/fs/cgroup")
    path = root / group.lstrip("/") / "cpu.stat"
    if not path.is_file():
        # In a private cgroup namespace the mounted root represents this group.
        require(group == "/", "no exact cpu.stat group", "HOLD_HOST")
    stats = dict((key, int(value)) for key, value in
                 (line.split() for line in path.read_text().splitlines()))
    require({"nr_throttled", "throttled_usec"} <= stats.keys(),
            "throttle counters missing", "HOLD_HOST")
    return stats


def host_snapshot(cpu, siblings):
    counters = cpu_stats()
    require(siblings <= counters.keys(), "visible topology changed", "HOLD_HOST")
    return {"monotonic_ns": time.monotonic_ns(),
            "controller_cpu_ns": time.process_time_ns(),
            "affinity": sorted(os.sched_getaffinity(0)),
            "counters": {str(c): counters[c] for c in sorted(siblings)},
            "loadavg": Path("/proc/loadavg").read_text().strip(),
            "cpu_pressure": read_optional("/proc/pressure/cpu"),
            "cpu_stat": cgroup_stats(),
            "governor": read_optional(f"/sys/devices/system/cpu/cpu{cpu}/cpufreq/scaling_governor"),
            "frequency_khz": read_optional(f"/sys/devices/system/cpu/cpu{cpu}/cpufreq/scaling_cur_freq")}


def choose_cpu(evidence):
    original = sorted(os.sched_getaffinity(0))
    raw = Path("/proc/cpuinfo").read_text()
    (evidence / "cpuinfo").write_text(raw)
    records = cpuinfo()
    (evidence / "self.status").write_text(Path("/proc/self/status").read_text())
    (evidence / "self.cgroup").write_text(Path("/proc/self/cgroup").read_text())
    (evidence / "proc-stat-initial").write_text(Path("/proc/stat").read_text())
    require(platform.system() == "Linux" and platform.machine() == "x86_64",
            "not native AMD64 Linux", "HOLD_HOST")
    require(original, "empty affinity", "HOLD_HOST")
    # Choose before observing idle metrics; no best/quietest-core search.
    cpu = original[0]
    topology = Path(f"/sys/devices/system/cpu/cpu{cpu}/topology")
    topology_raw = read_optional(topology / "thread_siblings_list")
    require(topology_raw is not None, "visible SMT topology unavailable", "HOLD_HOST")
    siblings = parse_cpulist(topology_raw)
    require(cpu in siblings and siblings <= cpu_stats().keys() and siblings <= records.keys(),
            "incomplete CPU or SMT accounting", "HOLD_HOST")
    require(all(CPU_FLAGS <= set(records[c].get("flags", "").split()) for c in siblings),
            "incompatible selected CPU", "HOLD_HOST")
    topo = {str(c): {name: read_optional(f"/sys/devices/system/cpu/cpu{c}/topology/{name}")
                     for name in ("thread_siblings_list", "core_id", "physical_package_id")}
            for c in siblings}
    require(all(v["thread_siblings_list"] is not None and
                parse_cpulist(v["thread_siblings_list"]) == siblings for v in topo.values()),
            "inconsistent SMT topology", "HOLD_HOST")
    save(evidence / "topology.json", {"kernel": platform.uname()._asdict(),
        "uid": os.getuid(), "euid": os.geteuid(), "selected": cpu, "visible_siblings": sorted(siblings),
        "original_affinity": original, "topology": topo, "clock_ticks": HZ,
        "cpu": {str(c): records[c] for c in siblings},
        "physical_exclusivity": "not established by guest topology or idle counters"})
    require(os.geteuid() != 0 and hasattr(os, "pidfd_open"),
            "ordinary native user and pidfd wait required", "HOLD_HOST")
    os.sched_setaffinity(0, {cpu})
    require(os.sched_getaffinity(0) == {cpu}, "affinity did not bind", "HOLD_HOST")
    return cpu, siblings


def host_delta(before, after, cpu, siblings, *, idle, child_cpu_ns=0):
    reasons = []
    rows = {}
    if before["affinity"] != [cpu] or after["affinity"] != [cpu]:
        reasons.append("controller affinity changed")
    if any(before["cpu_stat"][key] != after["cpu_stat"][key]
           for key in ("nr_throttled", "throttled_usec")):
        reasons.append("observed cgroup throttling")
    if before["governor"] != after["governor"]:
        reasons.append("observable governor changed")
    elapsed = after["monotonic_ns"] - before["monotonic_ns"]
    controller = after["controller_cpu_ns"] - before["controller_cpu_ns"]
    for c in sorted(siblings):
        diffs = [b - a for a, b in zip(before["counters"][str(c)], after["counters"][str(c)])]
        # Guest and guest_nice are already included in user/nice.
        total = sum(diffs[:8])
        if len(diffs) < 8 or any(x < 0 for x in diffs[:8]) or total <= 0:
            reasons.append(f"missing or nonmonotonic CPU ticks {c}")
            continue
        busy = diffs[0] + diffs[1] + diffs[2] + diffs[5] + diffs[6]
        idle_fraction = diffs[3] / total
        rows[str(c)] = {"ticks": diffs, "idle_fraction": idle_fraction,
                        "busy_ns": busy * 1_000_000_000 / HZ, "steal_ticks": diffs[7]}
        if diffs[7]:
            reasons.append(f"nonzero steal CPU {c}")
        if idle:
            if idle_fraction < .90:
                reasons.append(f"idle below 90% CPU {c}")
        elif c != cpu:
            # 2 ticks account for finite sampling endpoints, never hide steal.
            if total - diffs[3] > total * .10 + 2:
                reasons.append(f"visible sibling busy CPU {c}")
        else:
            # Guest busy minus observed owned child/controller CPU is a
            # conservative residual, not proof of exclusive physical hosting.
            residual = max(0, rows[str(c)]["busy_ns"] - child_cpu_ns - controller)
            bound = 2 * 1_000_000_000 / HZ + .05 * elapsed
            rows[str(c)].update(residual_guest_busy_ns=residual, allowance_ns=bound)
            if residual > bound:
                reasons.append(f"unexplained guest CPU activity {c}")
    return {"admitted": not reasons, "reasons": reasons, "elapsed_ns": elapsed,
            "controller_cpu_ns": controller, "cpus": rows}


def idle_gate(evidence, label, cpu, siblings):
    before = host_snapshot(cpu, siblings)
    time.sleep(2)
    after = host_snapshot(cpu, siblings)
    result = host_delta(before, after, cpu, siblings, idle=True)
    save(evidence / f"idle-{label}.json", {"before": before, "after": after, "gate": result})
    require(result["elapsed_ns"] >= 2_000_000_000 and result["admitted"],
            f"idle admission {label}: {result['reasons']}", "HOLD_HOST")


def sample(root, evidence, lock, workloads, cpu, siblings, arm, name, label):
    script, data, expected = workloads[name]
    receipt = evidence / "samples" / label
    receipt.mkdir(parents=True)
    home = root / "attempts" / label
    home.mkdir(parents=True)
    (home / "tmp").mkdir()
    exe = root / "literal-bin" / "zxsh"
    exe.unlink(missing_ok=True)
    product = root / "products" / arm / "zxsh"
    os.link(product, exe)
    require(os.path.samefile(product, exe), "not exact hardlink", "HOLD_CONTROL")
    env = {"PATH": "/usr/bin:/bin", "HOME": str(home), "TMPDIR": str(home / "tmp"),
           "XDG_CACHE_HOME": str(home / "cache"), "LC_ALL": "C.UTF-8", "TZ": "UTC",
           "XSH_PREPARED_CACHE": "off"}
    before = host_snapshot(cpu, siblings)
    with tempfile.TemporaryFile() as inp, tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        inp.write(data)
        inp.seek(0)
        start = time.monotonic_ns()
        proc = subprocess.Popen([str(exe), str(script)], cwd=home, env=env,
                                stdin=inp, stdout=out, stderr=err, start_new_session=True)
        timed_out = False
        child_affinity = None
        try:
            try:
                child_affinity = sorted(os.sched_getaffinity(proc.pid))
            except ProcessLookupError:
                pass
            fd = os.pidfd_open(proc.pid)
            try:
                timed_out = not select.select([fd], [], [], 30)[0]
            finally:
                os.close(fd)
            if timed_out:
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
            pid, status, usage = os.wait4(proc.pid, 0)
        except BaseException:
            # Reap only the owned sample, even when a monitor failed.
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            try:
                _, status, _ = os.wait4(proc.pid, 0)
                proc.returncode = os.waitstatus_to_exitcode(status)
            except ChildProcessError:
                pass
            raise
        duration = time.monotonic_ns() - start
        proc.returncode = os.waitstatus_to_exitcode(status)
        out.seek(0)
        err.seek(0)
        # Always retain complete actual output (these scripts expect empty).
        with (receipt / "stdout").open("xb") as stream:
            shutil.copyfileobj(out, stream)
        with (receipt / "stderr").open("xb") as stream:
            shutil.copyfileobj(err, stream)
    # Exclude receipt file copies from CPU residual via controller process time.
    after = host_snapshot(cpu, siblings)
    child_cpu = round((usage.ru_utime + usage.ru_stime) * 1_000_000_000)
    observation = {"label": label, "arm": arm, "case": name, "status": proc.returncode,
        "timed_out": timed_out, "pid": pid, "argv": [str(exe), str(script)], "cwd": str(home),
        "env": env, "child_affinity": child_affinity, "cpu_ns": child_cpu, "wall_ns": duration,
        "user_ns": round(usage.ru_utime * 1_000_000_000),
        "system_ns": round(usage.ru_stime * 1_000_000_000),
        "max_rss_kib": usage.ru_maxrss, "minflt": usage.ru_minflt, "majflt": usage.ru_majflt,
        "voluntary_context_switches": usage.ru_nvcsw, "involuntary_context_switches": usage.ru_nivcsw,
        "source_sha256": digest(script), "stdin_sha256": hash_bytes(data),
        "stdout_sha256": digest(receipt / "stdout"), "stderr_sha256": digest(receipt / "stderr"),
        "binary_sha256": lock["arms"][arm]["manifest"]["sha256"]["zxsh"],
        "before": before, "after": after,
        "host": host_delta(before, after, cpu, siblings, idle=False, child_cpu_ns=child_cpu)}
    observation["control_ok"] = (not timed_out and duration > 0 and child_cpu > 0 and
        observation["status"] == expected["status"] and
        all(observation[k] == expected[k] for k in ("source_sha256", "stdin_sha256",
                                                    "stdout_sha256", "stderr_sha256")))
    if child_affinity != [cpu]:
        observation["host"]["admitted"] = False
        observation["host"]["reasons"].append("actual child affinity not observed on selected CPU")
    save(receipt / "receipt.json", observation)
    require(observation["control_ok"], f"actual sample control failure {label}", "HOLD_CONTROL")
    return observation


def rotate(values, offset):
    offset %= len(values)
    return values[offset:] + values[:offset]


def plan():
    pairs = []
    for round_index in range(4):
        for name in rotate(WORKLOADS, round_index):
            for pair in rotate(PAIR_TYPES, round_index):
                order = pair[::-1] if pair in MIXED and round_index in (1, 2) else pair
                pairs.append({"round": round_index + 1, "case": name, "pair": pair, "order": order})
    require(len(pairs) == 72 and len({(p["round"], p["case"], p["pair"]) for p in pairs}) == 72,
            "wrong fixed sample schedule")
    return pairs


def analyze(pairs):
    expected = plan()
    require(len(pairs) == len(expected), "partial timing matrix", "HOLD_CONTROL")
    results = {}
    host_ok = True
    for row, exp in zip(pairs, expected):
        require(all(row[k] == v for k, v in exp.items()) and len(row["samples"]) == 2,
                "timing order changed", "HOLD_CONTROL")
        for sample_row, arm in zip(row["samples"], exp["order"]):
            require(sample_row["control_ok"] and sample_row["arm"] == arm and
                    sample_row["case"] == exp["case"] and
                    all(sample_row[k] > 0 for k in METRICS),
                    "nonmatching actual sample", "HOLD_CONTROL")
            host_ok = host_ok and sample_row["host"]["admitted"]
    maximum_drift = .05
    noise_ok = True
    effect_ok = True
    reasons = []
    for name in WORKLOADS:
        record = {}
        for metric in METRICS:
            ratios = {}
            for pair in PAIR_TYPES:
                selected = [r for r in pairs if r["case"] == name and r["pair"] == pair]
                require(len(selected) == 4, "wrong pair count", "HOLD_CONTROL")
                values = []
                for row in selected:
                    x, y = (s[metric] for s in row["samples"])
                    if pair[0] != pair[1] and row["order"] != pair:
                        x, y = y, x
                    values.append(y / x)
                ratios[pair] = values
            drift = {a: max(max(x, 1 / x) - 1 for x in ratios[a + a]) for a in "ABC"}
            if any(x > maximum_drift for x in drift.values()):
                noise_ok = False
                reasons.append(f"same-arm drift >5%: {name}/{metric}")
            mixed = {}
            for pair in MIXED:
                bound = max(drift[pair[0]], drift[pair[1]])
                values = ratios[pair]
                median = statistics.median(values)
                robust_improvement = all(x < 1 / (1 + bound) for x in values)
                robust_regression = all(x > 1 + bound for x in values)
                mixed[pair] = {"median": median, "ratios": values, "noise_bound": bound,
                               "robust_improvement": robust_improvement,
                               "robust_regression": robust_regression}
                if pair not in ("AC", "BC"):
                    continue
                if name == "byte-iter-262144":
                    if not robust_improvement or (metric == "cpu_ns" and median > .85):
                        effect_ok = False
                        reasons.append(f"direct-byte target not achieved: {pair}/{metric}")
                elif median > 1.03 or any(x > 1 + bound for x in values):
                    effect_ok = False
                    reasons.append(f"other primary regression: {name}/{pair}/{metric}")
            record[metric] = {"same_arm_ratios": {a + a: ratios[a + a] for a in "ABC"},
                              "same_arm_max_drift": drift, "mixed": mixed}
        results[name] = record
    disposition = ("HOLD_HOST" if not host_ok else "HOLD_NOISE" if not noise_ok else
                   "HOLD_EFFECT" if not effect_ok else "BOUNDED_MATCHED_EFFECT_NOT_PROMOTION")
    return {"disposition": disposition, "sample_count": 144, "pair_count": 72,
            "host_controls_admitted": host_ok, "noise_admitted": noise_ok,
            "effect_target_met": effect_ok, "reasons": reasons, "results": results,
            "physical_exclusivity": "not established",
            "scope": "three frozen interpreter workloads, no language-wide or production conclusion"}


def self_test():
    def rows(sizes, *, drift=False, host=True, other_regression=False):
        data = []
        for p in plan():
            scale = sizes if p["case"] == "byte-iter-262144" else (
                {"A": 100, "B": 100, "C": 110} if other_regression else {"A": 100, "B": 100, "C": 100})
            obs = []
            for i, arm in enumerate(p["order"]):
                t = scale[arm]
                if drift and p["pair"] == "AA" and i == 1:
                    t *= 1.06
                obs.append({"arm": arm, "case": p["case"], "cpu_ns": t, "wall_ns": t,
                            "control_ok": True, "host": {"admitted": host}})
            data.append({**p, "samples": obs})
        return data
    good = rows({"A": 100, "B": 100, "C": 80})
    require(analyze(good)["disposition"] == "BOUNDED_MATCHED_EFFECT_NOT_PROMOTION", "synthetic effect gate")
    require(analyze(rows({"A": 100, "B": 100, "C": 86}))["disposition"] == "HOLD_EFFECT", "weak effect gate")
    require(analyze(rows({"A": 100, "B": 100, "C": 80}, drift=True))["disposition"] == "HOLD_NOISE", "noise gate")
    require(analyze(rows({"A": 100, "B": 100, "C": 80}, host=False))["disposition"] == "HOLD_HOST", "host gate")
    require(analyze(rows({"A": 100, "B": 100, "C": 80}, other_regression=True))["disposition"] == "HOLD_EFFECT",
            "other workload regression gate")
    for bad in (good[:-1], [good[1], good[0], *good[2:]]):
        try:
            analyze(bad)
        except Hold:
            continue
        raise RuntimeError("synthetic partial or reordered matrix accepted")
    def snap(t, busy, idle, sibling_busy=0, steal=0, throttle=0, affinity=None, governor="test"):
        total = 2 * HZ
        return {"monotonic_ns": t, "controller_cpu_ns": 0,
                "affinity": [0] if affinity is None else affinity,
                "counters": {"0": [busy, 0, 0, idle, 0, 0, 0, steal],
                             "1": [sibling_busy, 0, 0, total - sibling_busy if t else 0, 0, 0, 0, 0]},
                "cpu_stat": {"nr_throttled": throttle, "throttled_usec": throttle},
                "governor": governor}
    start = snap(0, 0, 0)
    end = snap(2_000_000_000, HZ, HZ)
    def gate(b, *, idle=False):
        return host_delta(start, b, 0, {0, 1}, idle=idle, child_cpu_ns=1_000_000_000)["admitted"]
    require(gate(end), "normal owned CPU observation")
    require(gate(snap(2_000_000_000, HZ // 10, 2 * HZ - HZ // 10), idle=True), "idle pass control")
    require(not gate(end, idle=True), "idle below 90% accepted")
    require(not gate(snap(2_000_000_000, HZ, HZ, steal=1)), "steal accepted")
    require(not gate(snap(2_000_000_000, HZ, HZ, throttle=1)), "throttling accepted")
    require(not gate(snap(2_000_000_000, HZ, HZ, sibling_busy=HZ // 2)), "busy sibling accepted")
    require(not gate(snap(2_000_000_000, HZ * 2, 0)), "unexplained guest CPU accepted")
    require(not gate(snap(2_000_000_000, HZ, HZ, affinity=[0, 1])), "broad affinity accepted")
    require(not gate(snap(2_000_000_000, HZ, HZ, governor="changed")), "changed governor accepted")
    print("7 synthetic analyzer and 9 host admission controls passed; no workload execution")


def main(root, lock_path):
    evidence = root / "evidence"
    evidence.mkdir(exist_ok=True)
    (evidence / "samples").mkdir()
    (root / "attempts").mkdir()
    (root / "literal-bin").mkdir()
    lock = json.loads(lock_path.read_text())
    (evidence / "lock.json").write_bytes(lock_path.read_bytes())
    pairs = []
    try:
        admit_products(root, evidence, lock)
        workloads = admit_controls(root, evidence, lock)
        cpu, siblings = choose_cpu(evidence)
        idle_gate(evidence, "before-warm", cpu, siblings)
        # One excluded warm/preflight per arm/workload; no adaptive warmup.
        for name in WORKLOADS:
            for arm in "ABC":
                row = sample(root, evidence, lock, workloads, cpu, siblings, arm, name, f"warm-{name}-{arm}")
                require(row["host"]["admitted"], f"warm sample host controls: {row['host']['reasons']}", "HOLD_HOST")
        idle_gate(evidence, "before-timing", cpu, siblings)
        schedule = plan()
        save(evidence / "fixed-schedule.json", schedule)
        for index, p in enumerate(schedule, 1):
            selected = []
            for ordinal, arm in enumerate(p["order"], 1):
                label = f"{index:03d}-{ordinal}-{p['case']}-{arm}"
                selected.append(sample(root, evidence, lock, workloads, cpu, siblings, arm, p["case"], label))
            pairs.append({**p, "samples": selected})
            save(evidence / "raw-pairs.json", pairs)
        verify_products(root, lock)
        result = analyze(pairs)
        save(evidence / "result.json", result)
        return 0 if result["disposition"] == "BOUNDED_MATCHED_EFFECT_NOT_PROMOTION" else 2
    except Hold as e:
        save(evidence / "result.json", {"disposition": e.reason, "detail": str(e),
             "completed_pairs": len(pairs), "physical_exclusivity": "not established"})
        print(f"{e.reason}: {e}")
        return 2
    except Exception as e:
        save(evidence / "result.json", {"disposition": "HOLD_INFRASTRUCTURE",
             "detail": str(e), "error_type": type(e).__name__, "completed_pairs": len(pairs),
             "physical_exclusivity": "not established"})
        raise  # retain the original fault and failed workflow, not an accepted hold


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("root", type=Path, nargs="?")
    parser.add_argument("lock", type=Path, nargs="?")
    args = parser.parse_args()
    if args.self_test:
        self_test()
    else:
        if args.root is None or args.lock is None:
            parser.error("root and immutable lock required")
        raise SystemExit(main(args.root.resolve(), args.lock.resolve()))
