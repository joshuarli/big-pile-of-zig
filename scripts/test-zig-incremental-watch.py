#!/usr/bin/env python3
"""Opt-in Zig 0.17.1 incremental Watch probe; no fleet/qualification effects."""

import argparse
import ctypes
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import time

BUILD = """const std = @import("std");
pub fn build(b: *std.Build) void {
    const exe = b.addExecutable(.{
        .name = "watch-probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("main.zig"),
            .target = b.standardTargetOptions(.{}),
            .optimize = .debug,
        }),
    });
    b.installArtifact(exe);
}
"""
MAIN = """const std = @import("std");
pub fn main(init: std.process.Init) !void {
    try std.Io.File.stdout().writeStreamingAll(init.io, @import("payload.zig").text);
}
"""
# Same lengths deliberately exercise source-content invalidation, not file size.
VALUES = ("alpha", "bravo", "gamma", None, "alpha")
TIMEOUT = 120
BOOTSTRAP_TIMEOUT = 300

def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()

def preflight(directory):
    # Exact Linux Maker Watch.zig API/flags. This is a permission/filesystem
    # probe, not proof the Zig watch loop itself works.
    if os.uname().machine != "x86_64" or sys.platform != "linux":
        raise OSError(38, "this native Watch probe requires Linux x86-64")
    libc = ctypes.CDLL(None, use_errno=True)
    # x86-64 Linux syscall numbers, matched to the pinned watcher API.
    syscall = libc.syscall
    syscall.restype = ctypes.c_long
    class Handle(ctypes.Structure):
        _fields_ = [("bytes", ctypes.c_uint), ("kind", ctypes.c_int), ("data", ctypes.c_ubyte * 128)]
    handle = Handle(bytes=128)
    mount = ctypes.c_int()
    encoded = os.fsencode(directory)
    if syscall(303, -100, ctypes.c_char_p(encoded), ctypes.byref(handle), ctypes.byref(mount), 0x200):
        raise OSError(ctypes.get_errno(), "name_to_handle_at(AT_HANDLE_FID)")
    # CLASS_NOTIF | CLOEXEC | NONBLOCK | FID | DIR_FID | NAME | TARGET_FID.
    fd = syscall(300, 0x1e03, 0)
    if fd < 0:
        raise OSError(ctypes.get_errno(), "fanotify_init")
    try:
        # CLOSE_WRITE | CREATE | DELETE | DELETE_SELF | EVENT_ON_CHILD |
        # MOVED_FROM | MOVED_TO | MOVE_SELF | ONDIR.
        if syscall(301, fd, 0x9, ctypes.c_uint64(0x48000fc8), -100, ctypes.c_char_p(encoded)):
            raise OSError(ctypes.get_errno(), "fanotify_mark")
    finally:
        os.close(fd)
    return {"mount_id": mount.value, "file_handle_bytes": handle.bytes}

def bootstrap_digest(root, build_id):
    if root.is_symlink() or not root.is_dir() or set(p.name for p in root.iterdir()) != {build_id}:
        raise ValueError("bootstrap seed must contain only the verified owned build ID")
    namespace = root/build_id
    allowed = {"maker", "maker_zcu.o", "libcompiler_rt.a", "compiler_rt_zcu.o"}
    # Only the failed-before-configuration compiler-tool cache may be used;
    # no app or other executable is allowed in the output-object namespace.
    if (namespace/"tmp").exists() and any((namespace/"tmp").iterdir()):
        raise ValueError("bootstrap seed has unfinished compiler artifacts")
    result = hashlib.sha256()
    for path in sorted(root.rglob("*")):
        if path.is_symlink() or not (path.is_file() or path.is_dir()):
            raise ValueError("bootstrap seed contains redirected/special path")
        if not path.is_file():
            continue
        rel = path.relative_to(root)
        if rel.parts[1] == "o" and path.name not in allowed:
            raise ValueError("bootstrap seed contains a non-compiler-tool object: " + str(rel))
        result.update(str(rel).encode()+b"\0"+digest(path).encode()+b"\n")
    return result.hexdigest()

def mutate(path, value):
    source = 'pub const text = "unterminated;\n' if value is None else f'pub const text = "{value}\\n";\n'
    path.write_text(source)

def stop(process):
    try:
        os.killpg(process.pid, signal.SIGTERM)
    except ProcessLookupError:
        pass
    try:
        process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        os.killpg(process.pid, signal.SIGKILL)
        process.wait()

def checked_run(argv, cwd, log, timeout, env):
    start = time.monotonic_ns()
    with log.open("wb") as out:
        proc = subprocess.Popen(argv, cwd=cwd, env=env, stdout=out, stderr=subprocess.STDOUT, start_new_session=True)
        try:
            status = proc.wait(timeout=timeout)
        finally:
            stop(proc)
    return status, time.monotonic_ns()-start

def check_output(path, value):
    result = subprocess.run([path], capture_output=True, timeout=15)
    if (result.returncode, result.stdout, result.stderr) != (0, (value+"\n").encode(), b""):
        raise ValueError(f"wrong executable output after {value}: {result.returncode}, {result.stdout!r}, {result.stderr!r}")
    return {"stdout_hex": result.stdout.hex(), "sha256": digest(path)}

def compiler_children(root_pid):
    # Record only our own descendants. Stable PID and /proc starttime prove
    # reuse rather than comparing output-path or executable timestamps.
    seen = set()
    work = [root_pid]
    found = []
    while work:
        pid = work.pop()
        if pid in seen:
            continue
        seen.add(pid)
        base = Path(f"/proc/{pid}")
        try:
            for t in (base/"task").iterdir():
                try:
                    work.extend(map(int, (t/"children").read_text().split()))
                except FileNotFoundError:
                    continue
            args = (base/"cmdline").read_bytes().split(b"\0")
            if b"build-exe" in args and b"--listen=-" in args:
                start = (base/"stat").read_text().rsplit(")",1)[1].split()[19]
                found.append(f"{pid}:{start}")
        except (FileNotFoundError, ProcessLookupError):
            continue
    return sorted(found)

def wait_summary(proc, log, offset, expected, timeout):
    began = time.monotonic()
    while time.monotonic()-began < timeout:
        text = log.read_bytes()[offset:].decode(errors="replace")
        if "Build Summary:" in text:
            match = re.search(r"(?m)^install (success|transitive failure|failure)(?:\s|$)",text)
            if match:
                if (match.group(1) == "success") != expected:
                    raise ValueError("watch update had wrong result: " + match.group(1))
                # Maker prints the tree before rearming Watch. Leave a fixed
                # quiet interval, then require a wholly new summary.
                observed_ns = time.monotonic_ns()
                time.sleep(0.75)
                if proc.poll() is not None:
                    raise ValueError("watch process exited after summary; see log")
                return log.stat().st_size, observed_ns
        if proc.poll() is not None:
            raise ValueError("watch process exited before update; see log")
        time.sleep(0.05)
    raise TimeoutError("no fresh watch summary; no incremental result accepted")

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--zig",type=Path,required=True,help="pinned BPOZ Zig launcher or verified exact native executable")
    p.add_argument("--compiler-sha256",required=True,help="expected SHA-256 of the owned native compiler from verified toolchain receipt")
    p.add_argument("--bootstrap-seed",type=Path,help="optional verified compiler-tool-only seed from an earlier failed-before-configuration run")
    p.add_argument("--bootstrap-seed-sha256",help="expected sorted relative-path/file SHA-256 digest for the seed")
    p.add_argument("--cache-root",type=Path,help="new private cache root; default below output, may be another filesystem")
    p.add_argument("--output",type=Path,required=True,help="new disposable directory on intended worktree filesystem")
    p.add_argument("--isolated",action="store_true",help="coordinator granted idle build slot")
    a=p.parse_args()
    if not a.isolated:
        p.error("run only in an explicitly granted isolated build slot")
    if bool(a.bootstrap_seed) != bool(a.bootstrap_seed_sha256):
        p.error("bootstrap seed and its SHA-256 must be provided together")
    a.zig=a.zig.resolve(); a.output=a.output.resolve()
    a.output.mkdir(parents=False, mode=0o700)
    cache_root=(a.cache_root if a.cache_root else a.output/"cache").resolve()
    cache_root.mkdir(parents=False,mode=0o700,exist_ok=False)
    # The outer compiler-tool bootstrap is private too. The explicit
    # ordinary/watch caches below remain distinct; no shared app artifacts.
    os.environ["ZIG_GLOBAL_CACHE_DIR"]=str(cache_root/"bootstrap-global")
    os.environ.pop("ZIG_LOCAL_CACHE_DIR",None)
    os.environ.pop("ZIG_LOCAL_PKG_DIR",None)
    source=a.output/"source"; source.mkdir()
    (source/"build.zig").write_text(BUILD); (source/"main.zig").write_text(MAIN)
    payload=source/"payload.zig"; mutate(payload,VALUES[0])
    version=subprocess.check_output([a.zig,"version"],text=True).strip()
    if version != "0.17.1":
        raise ValueError("requires exact pinned Zig 0.17.1")
    compiler_env=subprocess.check_output([a.zig,"env"],text=True)
    exe_match=re.search(r'^\s*\.zig_exe = "([^"]+)"',compiler_env,re.M)
    build_id=re.search(r'^\s*\.build_id = "([0-9a-f]{64})"',compiler_env,re.M)
    provenance=re.search(r'^\s*\.provenance = "([^"]+)"',compiler_env,re.M)
    if not exe_match or not build_id or not provenance:
        raise ValueError("missing owned compiler identity in zig env")
    compiler_path=Path(exe_match.group(1))
    if not compiler_path.is_absolute() or digest(compiler_path)!=a.compiler_sha256:
        raise ValueError("owned compiler binary SHA mismatch")
    meta={"compiler_version":version,"launcher_or_compiler_sha256":digest(a.zig),
          "compiler_env":compiler_env,"compiler_sha256":a.compiler_sha256,
          "provenance_sha256":digest(Path(provenance.group(1))),"owned_build_id":build_id.group(1),
          "fixture_sha256":{p.name:digest(p) for p in [source/"build.zig",source/"main.zig",payload]},
          "cache_root":str(cache_root),"bootstrap_timeout_s":BOOTSTRAP_TIMEOUT,"edit_timeout_s":TIMEOUT,
          "qualification":"development-loop probe only; never a qualification artifact"}
    try:
        meta["watch_preflight"]=preflight(source)
    except OSError as e:
        meta["watch_preflight"]={"unsupported":str(e),"errno":e.errno}
        (a.output/"inputs.json").write_text(json.dumps(meta,indent=2)+"\n")
        print("watch unavailable:",e,file=sys.stderr)
        return 75
    if a.bootstrap_seed:
        seed=a.bootstrap_seed.resolve()
        if bootstrap_digest(seed,build_id.group(1)) != a.bootstrap_seed_sha256:
            raise ValueError("bootstrap seed digest mismatch")
        for kind in ("ordinary","watch"):
            destination=cache_root/(kind+"-global")
            shutil.copytree(seed,destination)
            if bootstrap_digest(destination,build_id.group(1)) != a.bootstrap_seed_sha256:
                raise ValueError("private bootstrap copy digest mismatch")
        meta["bootstrap_seed_sha256"]=a.bootstrap_seed_sha256
    (a.output/"inputs.json").write_text(json.dumps(meta,indent=2)+"\n")
    def mode_env(kind):
        env=os.environ.copy()
        env["ZIG_GLOBAL_CACHE_DIR"]=str(cache_root/(kind+"-global"))
        return env
    def command(kind,inc):
        return [str(a.zig),"build","-Dtarget=x86_64-linux-musl","-j1","--summary","all","--color","off",
                "--cache-dir",str(cache_root/(kind+"-local")),
                "--prefix",str(a.output/(kind+"-install")),*inc]
    with (a.output/"observations.jsonl").open("w") as record:
        def row(**kwargs):
            record.write(json.dumps(kwargs)+"\n"); record.flush()
        # Ordinary fresh invocation baseline in the exact same source path.
        for i,value in enumerate(VALUES):
            if i: mutate(payload,value)
            status,elapsed=checked_run(command("ordinary",["-fno-incremental"]),source,a.output/f"ordinary-{i}.log",BOOTSTRAP_TIMEOUT if i==0 else TIMEOUT,mode_env("ordinary"))
            if (status == 0) != (value is not None):
                raise ValueError(f"ordinary build had wrong status at edit {i}: {status}")
            result=check_output(a.output/"ordinary-install/bin/watch-probe",value) if value is not None else None
            row(mode="ordinary",edit=i,value=value,status=status,elapsed_ns=elapsed,output=result,payload_sha256=digest(payload))
        # Ordinary loop ended by restoring alpha. Watch uses fresh private
        # local/global caches, no cross-mode artifacts or symlinked inputs.
        log=a.output/"watch.log"; offset=0
        with log.open("wb",buffering=0) as out:
            began=time.monotonic_ns()
            proc=subprocess.Popen(command("watch",["-fincremental","--watch"]),cwd=source,env=mode_env("watch"),
                                  stdout=out,stderr=subprocess.STDOUT,start_new_session=True)
            try:
                identities=[]
                for i,value in enumerate(VALUES):
                    if i:
                        began=time.monotonic_ns(); mutate(payload,value)
                    offset, observed_ns=wait_summary(proc,log,offset,value is not None,BOOTSTRAP_TIMEOUT if i==0 else TIMEOUT)
                    result=check_output(a.output/"watch-install/bin/watch-probe",value) if value is not None else None
                    children=compiler_children(proc.pid)
                    row(mode="watch",edit=i,value=value,status="success" if value is not None else "failure",
                        elapsed_ns=observed_ns-began,output=result,compiler_children=children,
                        payload_sha256=digest(payload))
                    if i<3:
                        identities.append(set(children))
                if not set.intersection(*identities):
                    raise ValueError("correct outputs but no proven persistent compiler reuse")
            finally:
                stop(proc)
    print("watch probe passed: actual persistent compiler, forward edits, refusal and restoration")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
