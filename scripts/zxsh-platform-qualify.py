#!/usr/bin/env python3
"""BPOZ-325: opt-in real platform probes, only inside an existing private namespace."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile

OPTIONS = "size=4m,nosuid,nodev,noexec"


class NeedsEnvironment(Exception):
    pass


def require(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def mounts(text):
    result = {}
    for line in text.splitlines():
        before, after = line.split(" - ", 1)
        items, info = before.split(), after.split()
        path = re.sub(r"\\([0-7]{3})", lambda m: chr(int(m[1], 8)), items[4])
        if path in result:
            raise NeedsEnvironment("stacked mountpoints make isolation ambiguous")
        result[path] = {"type": info[0], "options": items[5].split(","), "propagation": items[6:]}
    return result


def current_mounts():
    return mounts(Path("/proc/self/mountinfo").read_text())


def private(entries):
    return not any(any(value.startswith(("shared:", "master:", "propagate_from:"))
                       for value in entry["propagation"]) for entry in entries.values())


def authorize_environment(args):
    if sys.platform != "linux" or os.uname().machine != "x86_64":
        raise NeedsEnvironment("native Linux x86-64 required")
    caps = {line.split(":", 1)[0]: line.split(":", 1)[1].strip()
            for line in Path("/proc/self/status").read_text().splitlines() if ":" in line}
    if not int(caps["CapEff"], 16) & (1 << 21):
        raise NeedsEnvironment("caller has no existing mount-namespace administrator capability")
    here = os.readlink("/proc/self/ns/mnt")
    try:
        pid1 = os.readlink("/proc/1/ns/mnt")
    except OSError as error:
        raise NeedsEnvironment("cannot independently establish namespace isolation") from error
    if here != args.authorized_namespace or here == pid1 or not private(current_mounts()):
        raise NeedsEnvironment("explicit separate private mount namespace required")
    try:
        scratch = args.scratch.resolve(strict=True)
    except OSError as error:
        raise NeedsEnvironment("scratch directory unavailable") from error
    if not scratch.is_dir():
        raise NeedsEnvironment("scratch must be an existing private directory")
    for tool in ("mount", "umount", "unshare", "readlink"):
        if shutil.which(tool) is None:
            raise NeedsEnvironment(f"independent {tool} control unavailable")
    print(json.dumps({"kernel": os.uname().release, "namespace": here,
                      "pid1_namespace": pid1, "cap_eff": caps["CapEff"]}), flush=True)
    return scratch, here, bool(int(caps["CapEff"], 16) & (1 << 27))


def command(argv, control=False):
    try:
        run = subprocess.run(argv, capture_output=True, text=True, timeout=12, check=False)
    except subprocess.TimeoutExpired as error:
        raise RuntimeError(f"bounded child timed out: {argv}") from error
    print(json.dumps({"argv": argv, "status": run.returncode,
                      "stdout": run.stdout, "stderr": run.stderr}), flush=True)
    if run.returncode and control:
        raise NeedsEnvironment("independent platform control failed")
    require(run.returncode == 0, f"command failed: {argv}")
    return run.stdout.strip()


def path_literal(path):
    return "p" + json.dumps(str(path))


def run_script(runtime, path, source):
    path.write_text(source)
    return command([str(runtime.resolve()), str(path)])


def checked_mount(target):
    current = current_mounts()
    entry = current.get(str(target))
    require(entry is not None and entry["type"] == "tmpfs"
            and {"nodev", "nosuid", "noexec"} <= set(entry["options"])
            and private(current), "expected private nodev/nosuid/noexec tmpfs")


def clean_mount(target):
    entry = current_mounts().get(str(target))
    if entry is not None:
        require(entry["type"] == "tmpfs" and private(current_mounts()),
                f"unexpected mount at owned path {target}; refusing cleanup")
        command(["umount", "--", str(target)])
    require(str(target) not in current_mounts(), f"mount remained at {target}")


def node_is_null_metadata(path):
    info = path.lstat()
    return stat.S_ISCHR(info.st_mode) and os.major(info.st_rdev) == 1 and os.minor(info.st_rdev) == 3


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
    scratch, namespace, may_mknod = authorize_environment(args)
    authorize_products(args, Path(__file__).resolve().parent.parent)
    try:
        root = Path(tempfile.mkdtemp(prefix="bpoz325-", dir=scratch))
    except OSError as error:
        raise NeedsEnvironment("private scratch creation refused") from error
    target = root / "mount"
    target.mkdir()
    script, output = root / "probe.xsh", root / "namespace.txt"
    marker, node = target / "marker", target / "null-node"
    device_covered = False
    try:
        # Independent positive control; all changes are to the owned mountpoint.
        command(["mount", "-t", "tmpfs", "-o", OPTIONS, "none", str(target)], control=True)
        try:
            checked_mount(target)
            if may_mknod:
                try:
                    os.mknod(node, stat.S_IFCHR | 0o600, os.makedev(1, 3))
                    require(node_is_null_metadata(node), "independent char-node control failed")
                    device_covered = True
                    node.unlink()
                except PermissionError:
                    print("needs_environment: existing policy refuses disposable char device", flush=True)
        finally:
            clean_mount(target)
        readlink = shutil.which("readlink")
        require(readlink is not None, "missing readlink control")
        # No user namespace, UID/GID mapping or privilege acquisition.
        control = command(["unshare", "--mount", "--propagation", "private",
                           readlink, "/proc/self/ns/mnt"], control=True)
        require(re.fullmatch(r"mnt:\[\d+\]", control) and control != namespace,
                "namespace control did not produce a distinct mount namespace")
        for label, runtime in (("rust", args.reference), ("zig", args.candidate)):
            print(json.dumps({"runtime": label}), flush=True)
            p = path_literal(target)
            try:
                run_script(runtime, script, f'linux.mount(b"none", {p}, fstype: "tmpfs", '
                           'options: ["size=4m", "nosuid", "nodev", "noexec"])?\n'
                           f'assert linux.is_mountpoint({p})?\n')
                checked_mount(target)
                marker.write_text("bpoz325\n")
                run_script(runtime, script, f'assert {path_literal(marker)}.read_text()? == "bpoz325\\n"\n')
                marker.unlink()
                if device_covered:
                    run_script(runtime, script, f'linux.mknod({path_literal(node)}, "char", 1, 3)?\n')
                    require(node_is_null_metadata(node), "wrong disposable char-device metadata")
                    node.unlink()  # Never open or read the device itself.
                run_script(runtime, script, f'linux.umount({p})?\nassert !linux.is_mountpoint({p})?\n')
                require(str(target) not in current_mounts(), "runtime failed to unmount owned tmpfs")
            finally:
                clean_mount(target)
            argv = json.dumps([readlink, "/proc/self/ns/mnt"])
            run_script(runtime, script,
                       f'let plan = process.command_argv({json.dumps(readlink)}, {argv}, '
                       f'{path_literal(root)}, {{}}, b"", {path_literal(output)})\n'
                       'let status = linux.run_in_namespaces(plan, unshare: ["mnt"], propagation: "private")?\n'
                       'assert status.exited_with(0)\n')
            observed = output.read_text().strip()
            print(json.dumps({"inner_mount_namespace": observed}), flush=True)
            require(re.fullmatch(r"mnt:\[\d+\]", observed) and observed != namespace
                    and os.readlink("/proc/self/ns/mnt") == namespace,
                    "namespace child or parent identity mismatch")
            output.unlink()
        print("PASS: real tmpfs/umount and private mount namespace parity")
        print("NOT MEASURED: loop, block, partition, swap and other platform operations")
        if device_covered:
            print("PASS: disposable char-node metadata parity; no device opened")
        else:
            raise NeedsEnvironment("disposable char-node parity not measured")
    finally:
        # Only remove known owned files. Never recurse into a mounted tree.
        clean_mount(target)
        for path in (script, output):
            path.unlink(missing_ok=True)
        target.rmdir()
        root.rmdir()


def self_test():
    good = "31 20 0:28 / /scratch rw,nosuid,nodev,noexec - tmpfs none rw\n"
    require(private(mounts(good)), "private fixture refused")
    require(not private(mounts(good.replace(" - ", " shared:4 - "))), "shared mount accepted")
    require(not private(mounts(good.replace(" - ", " master:2 - "))), "slave mount accepted")
    require("/scratch space" in mounts(good.replace("/scratch", "/scratch\\040space")),
            "mountinfo escape mishandled")
    try:
        mounts(good + good)
    except NeedsEnvironment:
        pass
    else:
        raise RuntimeError("stacked mounts accepted")
    print("5 mountinfo classifier controls passed (not native qualification)")


def main():
    if sys.argv[1:] == ["--self-test"]:
        self_test()
        return 0
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--authorized-namespace", required=True)
    for flag in ("scratch", "reference", "reference-receipt", "candidate", "candidate-receipt"):
        parser.add_argument("--" + flag, type=Path, required=True)
    try:
        execute(parser.parse_args())
    except NeedsEnvironment as error:
        print(f"needs_environment: {error}", file=sys.stderr)
        return 77
    return 0


if __name__ == "__main__":
    sys.exit(main())
