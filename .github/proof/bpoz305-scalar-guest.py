#!/usr/bin/env python3
"""Proof-only A/O/N guest diagnostic adapter to the frozen f1493960 controller.

The historical Python proof machinery remains local to this experimental
branch; no runtime or release tooling depends on it.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import shlex
import statistics
import subprocess

LEGACY = Path(__file__).with_name("bpoz305-matched-three-arm.py")
# Original f1493960 bytes plus exactly the wait4 peak RSS field.
assert hashlib.sha256(LEGACY.read_bytes()).hexdigest() == "e011bf2af1042d76812bb893a2c507238f400a890de8da5e3bc63365d2e568d7"
spec = importlib.util.spec_from_file_location("bpoz305_legacy", LEGACY)
assert spec is not None and spec.loader is not None
legacy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(legacy)

IR_FIELDS = ("files", "source_bytes", "exprs", "funcs", "ir_insts", "ir_types", "ir_strings", "ir_spans", "ir_extra")
NEW_CASES = tuple(f"{case}-{size}" for case in ("byte-at", "byte-iter", "range-sum", "append", "concat", "comprehension") for size in (64, 4096))
ARMS = {"A": "baseline", "B": "OFF", "C": "ON"}

def schedule():
    old = legacy.plan()
    # Same 72 rows and mixed order, but gate all fixed 36 same-arm rows
    # before any mixed row. No repeats or post-hoc filtering.
    return [p for p in old if p["pair"][0] == p["pair"][1]] + [p for p in old if p["pair"][0] != p["pair"][1]]

def noise(pairs):
    same = [p for p in schedule() if p["pair"][0] == p["pair"][1]]
    legacy.require(len(pairs) == len(same), "incomplete same-arm preflight", "HOLD_CONTROL")
    report = {}
    for row, expected in zip(pairs, same):
        legacy.require(all(row[k] == v for k, v in expected.items()), "same-arm order drift", "HOLD_CONTROL")
        a, b = row["samples"]
        legacy.require(a["control_ok"] and b["control_ok"] and a["host"]["admitted"] and b["host"]["admitted"], "same-arm host/control", "HOLD_HOST")
        for metric in legacy.METRICS:
            x = b[metric] / a[metric]
            key = f'{row["case"]}/{row["pair"]}/{metric}'
            report[key] = max(report.get(key, 0), max(x, 1 / x) - 1)
    return {"admitted": all(v <= .05 for v in report.values()), "maximum_drift": report}

def effect(pairs):
    # Reuse the original strict analyzer for the same set, reassembled by its
    # old logical keys. The raw actual order remains in the published receipt.
    old = legacy.plan()
    legacy.require(len(pairs) == len(old), "partial mixed matrix", "HOLD_CONTROL")
    lookup = {(p["round"], p["case"], p["pair"]):p for p in pairs}
    legacy.require(len(lookup) == len(old), "duplicate matrix row", "HOLD_CONTROL")
    base = legacy.analyze([lookup[(p["round"], p["case"], p["pair"])] for p in old])
    reasons = []
    for name, record in base["results"].items():
        for metric, row in record.items():
            mixed = row["mixed"]
            for pair, value in mixed.items():
                unchanged = pair == "AB" or name == "byte-at-262144"
                if unchanged:
                    if value["median"] > 1.03 or any(x > 1 + value["noise_bound"] for x in value["ratios"]):
                        reasons.append(f"unchanged budget: {name}/{metric}/{pair}")
                elif not value["robust_improvement"] or (metric == "cpu_ns" and value["median"] > .80):
                    reasons.append(f"20% and robust effect unmet: {name}/{metric}/{pair}")
    disposition = base["disposition"]
    if disposition == "BOUNDED_MATCHED_EFFECT_NOT_PROMOTION":
        disposition = "HOLD_EFFECT" if reasons else "GUEST_ONLY_BOUNDED_EFFECT_NOT_PROMOTION"
    base.update(disposition=disposition, mode="guest-diagnostic", extra_effect_reasons=reasons,
                physical_exclusivity="not established", formal_acceptance="HOLD_HOST",
                scope="three pinned cache-disabled interpreter workloads; no product or consumer promotion")
    return base

def self_test():
    legacy.self_test()
    def rows(*, off=100, on=79, n=.0, indexed=100):
        out = []
        for p in schedule():
            d = {"A":100, "B":off, "C":on if p["case"] != "byte-at-262144" else indexed}
            samples = []
            for i, arm in enumerate(p["order"]):
                v = d[arm] * (1+n if p["pair"] == "AA" and i == 1 else 1)
                samples.append({"arm":arm,"case":p["case"],"cpu_ns":v,"wall_ns":v,"control_ok":True,"host":{"admitted":True}})
            out.append({**p,"samples":samples})
        return out
    legacy.require(noise(rows()[:36])["admitted"],"noise positive")
    legacy.require(not noise(rows(n=.06)[:36])["admitted"],"noise negative")
    legacy.require(effect(rows())["disposition"] == "GUEST_ONLY_BOUNDED_EFFECT_NOT_PROMOTION","effect positive")
    for bad in (rows(off=104),rows(on=81),rows(indexed=104)):
        legacy.require(effect(bad)["disposition"] == "HOLD_EFFECT","threshold weakened")
    print("6 additional split-admission, budget and effect controls passed; synthetic only")
    compiler = "/proof/.work/toolchain/linux-x86_64-" + ("a" * 64) + "/bin/zig"
    good = [
        f"info(verbose): {compiler} build-exe -Ofast -target x86_64-linux-musl "
        f"-Mroot=src/{module}.zig -Ofast -target x86_64-linux-musl -Mdep=dep.zig --name {name}"
        for name, module in (("zxsh", "main"), ("zxsht", "main_xsht"), ("xsh-test-helper", "test_helper"))
    ]
    native_compile_receipts("\n".join(good), "a" * 64)
    for bad in (
        good[1:],
        good + good[:1],
        [good[0].replace("-Ofast", "-Osafe", 1), *good[1:]],
        [good[0].replace("x86_64-linux-musl", "x86_64-linux-gnu", 1), *good[1:]],
        [good[0].replace("-Mroot=src/main.zig", "-Mroot=src/different.zig"), *good[1:]],
        [good[0].replace("a" * 64, "b" * 64), *good[1:]],
        [good[0].replace(" --name zxsh", " --name unrelated --name zxsh"), *good[1:]],
    ):
        try:
            native_compile_receipts("\n".join(bad), "a" * 64)
        except legacy.Hold:
            pass
        else:
            raise AssertionError("native root receipt negative admitted")
    print("8 native root compile receipt controls passed; synthetic only")

def native_compile_receipts(log, archive_sha):
    # Pinned Zig 0.17.1 spells ReleaseFast as -Ofast in the emitted
    # build-exe command. Check the root module, not dependency flags.
    roots = {"zxsh": "src/main.zig", "zxsht": "src/main_xsht.zig",
             "xsh-test-helper": "src/test_helper.zig"}
    compiler = f"/.work/toolchain/linux-x86_64-{archive_sha}/bin/zig"
    seen = set()
    for line in log.splitlines():
        if not line.startswith("info(verbose): "):
            continue
        cmd = shlex.split(line.removeprefix("info(verbose): "))
        if len(cmd) < 2 or cmd[1] != "build-exe":
            continue
        names = [cmd[i+1] for i, arg in enumerate(cmd[:-1]) if arg == "--name"]
        relevant = [name for name in names if name in roots]
        if not relevant:
            continue
        name = relevant[0]
        modules = [i for i, arg in enumerate(cmd) if arg.startswith("-M")]
        legacy.require(names == [name] and name not in seen and cmd[0].endswith(compiler)
                       and modules and cmd[modules[0]] == "-Mroot=" + roots[name],
                       f"ambiguous native product command: {name}")
        flags = cmd[2:modules[0]]
        targets = [flags[i+1:i+2] for i, arg in enumerate(flags) if arg == "-target"]
        legacy.require([arg for arg in flags if arg.startswith("-O")] == ["-Ofast"]
                       and targets == [["x86_64-linux-musl"]],
                       f"ReleaseFast native root command differs: {name}")
        seen.add(name)
    legacy.require(seen == set(roots), "incomplete ReleaseFast native product commands")


def proof_product(root, evidence, lock, selected_arms=None):
    records = {}
    selected_arms = tuple(ARMS) if selected_arms is None else tuple(selected_arms)
    legacy.require(selected_arms and len(set(selected_arms)) == len(selected_arms)
                   and all(arm in ARMS for arm in selected_arms), "invalid proof arm selection")
    for arm in selected_arms:
        name = ARMS[arm]
        source = lock["baseline" if arm == "A" else "candidate"]
        product = root / "products" / arm
        meta = (evidence / f"build-{arm}.identity").read_text().splitlines()
        flag = "absent" if arm == "A" else "true" if arm == "C" else "false"
        legacy.require(meta == [source["source"], source["tree"], "ReleaseFast", "x86_64-linux-musl", flag,
                               lock["zig_archive_sha256"], lock["zig_binary_sha256"]], "wrong build identity")
        argv=(evidence / f"build-{arm}.argv").read_text().splitlines()
        want=["build","-Dtarget=x86_64-linux-musl","-Doptimize=ReleaseFast","-Dnative-tests=false",
              "-Dsource-revision="+source["source"],"-j1","--prefix",str(root/"install"/arm),"--verbose","--summary","all"]
        if flag!="absent":
            want.append("-Dexperimental-scalar-compare="+flag)
        legacy.require(argv==want,"build argument drift")
        native_compile_receipts((evidence/f"build-{arm}.log").read_text(), lock["zig_archive_sha256"])
        known = {}
        for tool in legacy.TOOLS:
            binary = product / tool
            receipt = {"file":tool,"bytes":binary.stat().st_size,"sha256":legacy.digest(binary)}
            legacy.static_musl(binary, receipt)
            legacy.save(evidence / f"elf-{arm}-{tool}.json", receipt)
            known[tool] = receipt["sha256"]
        version = subprocess.run([str(product/"zxsh"),"--version"],check=True,capture_output=True,timeout=10)
        legacy.require(version.stderr == b"" and source["source"].encode() in version.stdout,"binary revision differs")
        (evidence/f"version-{arm}.stdout").write_bytes(version.stdout)
        records[arm] = {"name":name,"manifest":{"source":source["source"],"tree":source["tree"],"optimize":"ReleaseFast",
                        "target":"x86_64-linux-musl","experimental_scalar_compare":flag,"sha256":known}}
    lock["arms"] = records
    legacy.save(evidence/"actual-products.json", records)

def untimed(root, evidence, lock):
    # Preserve original archive bytes, all source files and prior counter/trace
    # outputs unmodified. Only an explicit subset is executed on new products.
    base = root/"untimed"
    base.mkdir()
    srcroot = base/"scripts"
    srcroot.mkdir()
    with legacy.zip_admit(root, lock["original_counts"]) as archive:
        legacy.require(len(archive.namelist())==lock["original_counts"]["members"],"counter archive inventory")
        for name in (*NEW_CASES,"deadline","signal-term","trace","coverage"):
            (srcroot/(name+".xsh")).write_bytes(archive.read("functional/work/"+name+".xsh"))
        expected = {name: (archive.read(f"functional/{name}/baseline/stdout"), archive.read(f"functional/{name}/baseline/stderr"))
                    for name in (*NEW_CASES,"deadline","signal-term","trace")}
    generator = root/"generator.xsh"
    legacy.require(legacy.digest(generator)==lock["input_generator_sha256"],"input generator drift")
    common = {"PATH":"/usr/bin:/bin","HOME":str(base),"TMPDIR":str(base),"XDG_CACHE_HOME":str(base/"cache"),
              "XSH_PREPARED_CACHE":"off","LC_ALL":"C.UTF-8","TZ":"UTC"}
    literal = root/"literal-bin"
    for tool in legacy.TOOLS:
        (literal/tool).unlink(missing_ok=True)
        os.link(root/"products"/"A"/tool,literal/tool)
    g = subprocess.run([str(literal/"zxsh"),str(generator)],cwd=base,env=common,capture_output=True,timeout=30)
    (evidence/"generator.stdout").write_bytes(g.stdout)
    (evidence/"generator.stderr").write_bytes(g.stderr)
    legacy.require(g.returncode==0 and g.stdout==g.stderr==b"", "generator failure","HOLD_CONTROL")
    for path, sha in lock["inputs"].items():
        legacy.require(legacy.digest(base/path)==sha,"generated input drift")
        shutil.copyfile(base/path,evidence/path)
    inputs = {64:(base/"stdin-64.bin").read_bytes(),4096:(base/"stdin-4096.bin").read_bytes()}
    profiles = {}
    for name in (*NEW_CASES,"deadline","signal-term","trace"):
        samples = {}
        script = srcroot/(name+".xsh")
        data=inputs[int(name.split("-")[-1])] if name.startswith("byte-") else b""
        for arm in ARMS:
            target=evidence/"untimed"/name/arm
            target.mkdir(parents=True)
            for tool in legacy.TOOLS:
                (literal/tool).unlink(missing_ok=True)
                os.link(root/"products"/arm/tool,literal/tool)
            env={**common}
            # Profiles are untimed, never set in native sample().
            if name in NEW_CASES:
                env["ZXSH_PREP_PROFILE_FILE"]=str(target/"profile.json")
            p=subprocess.run([str(literal/"zxsh"),str(script)],cwd=base,env=env,input=data,capture_output=True,timeout=30)
            (target/"stdout").write_bytes(p.stdout)
            (target/"stderr").write_bytes(p.stderr)
            legacy.save(target/"receipt.json",{"arm":arm,"status":p.returncode,"source_sha256":legacy.digest(script),
                 "stdin_sha256":legacy.hash_bytes(data),"stdout_sha256":legacy.hash_bytes(p.stdout),"stderr_sha256":legacy.hash_bytes(p.stderr)})
            legacy.require((p.stdout,p.stderr)==expected[name],f"archived output drift {name}/{arm}","HOLD_CONTROL")
            legacy.require(p.returncode!=0 if name=="signal-term" else p.returncode==0, f"failed control {name}/{arm}", "HOLD_CONTROL")
            profile= None
            if name in NEW_CASES:
                raw=json.loads((target/"profile.json").read_text())
                legacy.require(raw["cache_status"]=="disabled","wrong profile cache mode","HOLD_CONTROL")
                profile=tuple(raw[key] for key in IR_FIELDS)
            samples[arm]=(p.returncode,p.stdout,p.stderr,profile)
        legacy.require(samples["A"]==samples["B"]==samples["C"],f"matched untimed control {name}","HOLD_CONTROL")
        profiles[name]=samples["A"][3]

    # Exercise actual product trace fallback. Volatile event times alone
    # are normalized; preserve raw JSONL and all exact output bytes.
    normalized = {}
    for arm in ARMS:
        target=evidence/"untimed"/"trace-tool"/arm
        target.mkdir(parents=True)
        for tool in legacy.TOOLS:
            (literal/tool).unlink(missing_ok=True)
            os.link(root/"products"/arm/tool,literal/tool)
        p=subprocess.run([str(literal/"zxsht"),"trace","--raw","--trace-format","jsonl","--trace-file",
                          str(target/"trace.jsonl"),str(srcroot/"trace.xsh")],cwd=base,env=common,capture_output=True,timeout=30)
        (target/"stdout").write_bytes(p.stdout)
        (target/"stderr").write_bytes(p.stderr)
        legacy.require(p.returncode==0 and (p.stdout,p.stderr)==expected["trace"],"trace control output","HOLD_CONTROL")
        events=[json.loads(line) for line in (target/"trace.jsonl").read_text().splitlines()]
        legacy.require(events and all(isinstance(event,dict) for event in events),"trace events absent","HOLD_CONTROL")
        for event in events:
            for key in ("duration_us","start_time_us"):
                if key in event:
                    event[key]=None
        normalized[arm]=events
        legacy.save(target/"normalized-events.json",events)
    legacy.require(normalized["A"]==normalized["B"]==normalized["C"],"raw trace semantic drift","HOLD_CONTROL")
    legacy.save(evidence/"profile-shape.json",{"fields":IR_FIELDS,"cases":profiles})
    shutil.copytree(srcroot,evidence/"untimed-scripts")

def main(root, lock_path, phase, mode):
    evidence=root/"evidence"
    evidence.mkdir(parents=True,exist_ok=True)
    lock=json.loads(lock_path.read_text())
    pairs=[]
    try:
        if mode == "qualification":
            # This stock hosted recipe has no independently verifiable physical
            # host exclusivity contract. No text input or visible idle counter
            # may promote it to formal acceptance.
            raise legacy.Hold("HOLD_HOST","physical CPU/SMT exclusivity unestablished in hosted qualification mode")
        legacy.require(mode=="guest-diagnostic","unknown mode")
        if phase=="preflight":
            cpu,siblings=legacy.choose_cpu(evidence)
            legacy.idle_gate(evidence,"prebuild",cpu,siblings)
            legacy.save(evidence/"guest-preflight.json",{"admitted":True,"cpu":cpu,"siblings":sorted(siblings),"physical_exclusivity":"not established"})
            return 0
        prior=json.loads((evidence/"guest-preflight.json").read_text())
        legacy.require(prior["admitted"] is True,"guest preflight absent","HOLD_HOST")
        (root/"literal-bin").mkdir()
        (root/"attempts").mkdir()
        (evidence/"samples").mkdir()
        proof_product(root,evidence,lock)
        producer_receipts = [evidence / f"producer-{arm}-products.json" for arm in ARMS]
        if any(path.exists() for path in producer_receipts):
            legacy.require(all(path.is_file() for path in producer_receipts), "incomplete producer custody", "HOLD_INFRASTRUCTURE")
            for arm, path in zip(ARMS, producer_receipts, strict=True):
                legacy.require(json.loads(path.read_text()) == {arm: lock["arms"][arm]},
                               f"producer/consumer product identity mismatch: {arm}", "HOLD_INFRASTRUCTURE")
        workloads=legacy.admit_controls(root,evidence,lock)
        for name,(source,data,_) in workloads.items():
            shutil.copyfile(source,evidence/(name+".xsh"))
            (evidence/(name+".stdin")).write_bytes(data)
        untimed(root,evidence,lock)
        cpu,siblings=legacy.choose_cpu(evidence)
        legacy.require(cpu==prior["cpu"] and sorted(siblings)==prior["siblings"],"guest topology changed","HOLD_HOST")
        legacy.idle_gate(evidence,"before-warm",cpu,siblings)
        for name in legacy.WORKLOADS:
            for arm in ARMS:
                row=legacy.sample(root,evidence,lock,workloads,cpu,siblings,arm,name,f"warm-{name}-{arm}")
                legacy.require(row["host"]["admitted"],"warm guest host gate","HOLD_HOST")
        legacy.idle_gate(evidence,"before-timing",cpu,siblings)
        plan=schedule()
        legacy.save(evidence/"fixed-schedule.json",plan)
        for index,p in enumerate(plan,1):
            samples=[]
            for ordinal,arm in enumerate(p["order"],1):
                row=legacy.sample(root,evidence,lock,workloads,cpu,siblings,arm,p["case"],f"{index:03d}-{ordinal}-{p['case']}-{arm}")
                legacy.require(row["host"]["admitted"],"sample guest host gate","HOLD_HOST")
                samples.append(row)
            pairs.append({**p,"samples":samples})
            legacy.save(evidence/"raw-pairs.json",pairs)
            if index==36:
                admitted=noise(pairs)
                legacy.save(evidence/"same-arm-noise.json",admitted)
                legacy.require(admitted["admitted"],"same-arm drift >5%; no mixed samples","HOLD_NOISE")
        legacy.verify_products(root,lock)
        report=effect(pairs)
        legacy.save(evidence/"result.json",report)
        return 0 if report["disposition"]=="GUEST_ONLY_BOUNDED_EFFECT_NOT_PROMOTION" else 2
    except legacy.Hold as err:
        legacy.save(evidence/"result.json",{"disposition":err.reason,"detail":str(err),"completed_pairs":len(pairs),"mode":mode,"physical_exclusivity":"not established","formal_acceptance":"HOLD_HOST"})
        print(f"{err.reason}: {err}")
        return 2
    except Exception as err:
        legacy.save(evidence/"result.json",{"disposition":"HOLD_INFRASTRUCTURE","detail":str(err),"completed_pairs":len(pairs),"mode":mode,"physical_exclusivity":"not established","formal_acceptance":"HOLD_HOST"})
        raise

if __name__ == "__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--self-test",action="store_true")
    parser.add_argument("--phase",choices=("preflight","run"),default="preflight")
    parser.add_argument("--mode",choices=("qualification","guest-diagnostic"),default="qualification")
    parser.add_argument("root",type=Path,nargs="?")
    parser.add_argument("lock",type=Path,nargs="?")
    args=parser.parse_args()
    if args.self_test:
        self_test()
    else:
        if args.root is None or args.lock is None:
            parser.error("root and immutable lock required")
        raise SystemExit(main(args.root.resolve(),args.lock.resolve(),args.phase,args.mode))
