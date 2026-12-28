#!/usr/bin/env python3
"""Opt-in BPOZ-320 gate: real delegated cgroup CPU enforcement, not a fake root."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
import uuid

QUOTA = "20000 100000"
WINDOW = 1.6


class NeedsEnvironment(Exception):
    pass


def require(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def actual_cgroup_root(path):
    path = path.resolve(strict=True)
    mounts = []
    for row in Path("/proc/self/mountinfo").read_text().splitlines():
        before, after = row.split(" - ", 1)
        if after.split()[0] != "cgroup2":
            continue
        name = re.sub(r"\\([0-7]{3})", lambda m: chr(int(m[1], 8)), before.split()[4])
        mounts.append(Path(name).resolve())
    if not any(path != mount and path.is_relative_to(mount) for mount in mounts):
        raise NeedsEnvironment("provide a non-root cgroup v2 delegation")
    return path


def permitted_child(parent):
    try:
        parent = actual_cgroup_root(parent)
        if (parent / "cgroup.procs").read_text().strip():
            raise NeedsEnvironment("delegated parent must contain no processes")
        if "cpu" not in (parent / "cgroup.subtree_control").read_text().split():
            raise NeedsEnvironment("CPU controller must already be enabled by the owner")
        return parent
    except OSError as error:
        raise NeedsEnvironment(f"delegated cgroup unavailable: {error}") from error


def stats(scope):
    return {name: int(value) for name, value in
            (line.split() for line in (scope / "cpu.stat").read_text().splitlines())}


def worker(root, join):
    root = actual_cgroup_root(root)
    require(root.name.startswith("bpoz320-"), "expected private qualification scope")
    if join:
        # The control moves only itself into its own leaf. Never migrate another process.
        (root / "control" / "cgroup.procs").write_text(str(os.getpid()))
    scopes = [scope for scope in root.iterdir()
              if scope.is_dir() and str(os.getpid()) in
              (scope / "cgroup.procs").read_text().split()]
    require(len(scopes) == 1, "child was not placed in exactly one private scope")
    scope = scopes[0]
    require((scope / "cgroup.procs").read_text().split() == [str(os.getpid())],
            "unexpected process in measurement scope")
    before = stats(scope)
    cpu, wall = time.process_time(), time.monotonic()
    while time.monotonic() - wall < WINDOW:
        pass
    cpu = time.process_time() - cpu
    wall = time.monotonic() - wall
    after = stats(scope)
    print(json.dumps({"scope": scope.name, "membership": Path("/proc/self/cgroup").read_text(),
        "quota": (scope / "cpu.max").read_text().strip(), "cpu": cpu, "wall": wall,
        "throttled": after["nr_throttled"] - before["nr_throttled"],
        "usage_usec": after["usage_usec"] - before["usage_usec"]}))


def perform(argv):
    run = subprocess.run(argv, capture_output=True, text=True, timeout=12, check=False)
    print(json.dumps({"argv": argv, "exit": run.returncode,
                      "stdout": run.stdout, "stderr": run.stderr}), flush=True)
    require(run.returncode == 0, "child launch failed")
    return validated_sample(run.stdout)


def validated_sample(output):
    result = json.loads(output)
    require(result["wall"] >= WINDOW and result["cpu"] > 0
            and abs(result["usage_usec"] / 1e6 - result["cpu"]) < .15,
            "invalid independent CPU observations")
    return result


def capped(result):
    return (result["quota"] == QUOTA and result["throttled"] > 0
            and .07 <= result["cpu"] / result["wall"] <= .35)


def authorize_products(args, repo):
    pin = json.loads((repo / "apps/zxsh/compat/pins.json").read_text())["target"]
    committed = repo / "apps/zxsh/compat/inventory/linux-x86-64-musl" / pin / "reference.json"
    require(args.reference_receipt.read_bytes() == committed.read_bytes(), "wrong committed reference receipt")
    reference = json.loads(args.reference_receipt.read_text())
    native = reference["provenance"]["build"]
    require(reference["revision"] == pin and reference["platform"] == "linux-x86-64-musl"
            and native["target"] == "x86_64-unknown-linux-musl"
            and native["profile"] == "verification"
            and digest(args.reference) == reference["xsh_sha256"],
            "wrong canonical source-built Rust verification product")
    selection = json.loads(args.candidate_receipt.read_text())
    require(selection["mode"] == "selection" and selection["class"] == "qualifying"
            and selection["target"] == pin and selection["bpoz"]["dirty"] is False
            and selection["candidate"]["origin"] == "build"
            and re.fullmatch(r"[0-9a-f]{40}", selection["bpoz"]["revision"])
            and selection["execution"].startswith("linux-x86-64-fixture:")
            and selection["reference"]["provenance"] == reference["provenance"]
            and selection["reference"]["sha256"] == reference["xsh_sha256"]
            and selection["candidate"]["sha256"] == digest(args.candidate),
            "wrong independently qualified candidate product")
    print(json.dumps({"target": pin, "candidate_revision": selection["bpoz"]["revision"],
                      "reference_sha256": digest(args.reference),
                      "candidate_sha256": digest(args.candidate),
                      "reference_receipt_sha256": digest(args.reference_receipt),
                      "candidate_receipt_sha256": digest(args.candidate_receipt)}), flush=True)


def execute(args):
    if sys.platform != "linux" or os.uname().machine != "x86_64":
        raise NeedsEnvironment("native Linux x86-64 required")
    parent = permitted_child(args.delegated_root)
    authorize_products(args, Path(__file__).resolve().parent.parent)
    print(json.dumps({"kernel": os.uname().release, "delegated_root": str(parent),
                      "controller": "cpu", "parent_cpu_max": (parent / "cpu.max").read_text().strip()}),
          flush=True)
    root = parent / ("bpoz320-" + uuid.uuid4().hex)
    try:
        root.mkdir()
    except OSError as error:
        raise NeedsEnvironment(f"cannot create private child: {error}") from error
    try:
        control = root / "control"
        try:
            # Only change the newly created private subgroup, never the caller's parent.
            (root / "cgroup.subtree_control").write_text("+cpu")
            control.mkdir()
            (control / "cpu.max").write_text("max 100000")
            child = [sys.executable, str(Path(__file__).resolve()), "--worker", str(root)]
            uncapped = perform([*child, "--join"])
            if uncapped["quota"] != "max 100000" or uncapped["cpu"] / uncapped["wall"] < .65:
                raise NeedsEnvironment("not enough uncapped CPU headroom")
            (control / "cpu.max").write_text(QUOTA)
            if not capped(perform([*child, "--join"])):
                raise NeedsEnvironment("independent kernel quota control did not throttle")
        except (OSError, RuntimeError, subprocess.TimeoutExpired) as error:
            raise NeedsEnvironment(f"delegation/control preflight failed: {error}") from error
        finally:
            if control.exists():
                control.rmdir()

        with tempfile.TemporaryDirectory(prefix="bpoz320-") as tmp:
            script = Path(tmp) / "probe.xsh"
            words = " ".join(json.dumps(word) for word in child)
            forms = {
                "run": f"run --cpumax=20 {words}\n",
                "plan": "let command = process.command_argv(" + json.dumps(child[0]) + ", "
                        + json.dumps(child) + ", cpu_max: 20)\n"
                        + "let handle = spawn command?\nlet status = wait handle?\nassert status.ok\n",
            }
            for form, source in forms.items():
                script.write_text(source)
                for label, runtime in (("rust", args.reference), ("zig", args.candidate)):
                    print(json.dumps({"form": form, "runtime": label}), flush=True)
                    env = os.environ.copy()
                    env["XSH_CGROUP_ROOT"] = str(root)
                    # Change only this invocation's environment, not the parent shell.
                    run = subprocess.run([str(runtime.resolve()), str(script)], env=env,
                                         capture_output=True, text=True, timeout=12, check=False)
                    print(json.dumps({"exit": run.returncode, "stdout": run.stdout,
                                      "stderr": run.stderr}), flush=True)
                    require(run.returncode == 0, f"{label}/{form} failed")
                    result = validated_sample(run.stdout)
                    require(capped(result), f"{label}/{form} did not enforce the kernel CPU quota")
                    require(not any(p.is_dir() for p in root.iterdir()),
                            f"{label}/{form} left a scope")
        print("PASS: both runtimes enforced the quota and cleaned each scope")
    finally:
        # No recursive deletion, kills, or writes to caller-owned cgroup controls.
        root.rmdir()


def self_test():
    good = {"quota": QUOTA, "throttled": 12, "cpu": .32, "wall": 1.6}
    require(capped(good), "valid quota sample refused")
    for change in ({"quota": "max 100000"}, {"throttled": 0}, {"cpu": 1.6}, {"cpu": .04}):
        require(not capped({**good, **change}), "invalid quota sample accepted")
    print("5 classifier controls passed (not actual cgroup enforcement)")


def main():
    if sys.argv[1:] == ["--self-test"]:
        self_test()
        return 0
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--worker", type=Path, help=argparse.SUPPRESS)
    parser.add_argument("--join", action="store_true", help=argparse.SUPPRESS)
    for flag in ("delegated-root", "reference", "reference-receipt", "candidate", "candidate-receipt"):
        parser.add_argument("--" + flag, type=Path)
    args = parser.parse_args()
    try:
        if args.worker:
            worker(args.worker, args.join)
        else:
            if None in (args.delegated_root, args.reference, args.reference_receipt,
                        args.candidate, args.candidate_receipt):
                parser.error("delegated root and exact product receipts required")
            execute(args)
    except NeedsEnvironment as error:
        print(f"needs_environment: {error}", file=sys.stderr)
        return 77
    return 0


if __name__ == "__main__":
    sys.exit(main())
