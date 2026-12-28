#!/usr/bin/env python3
"""Linux-only differential fixture for the qualification-image helper port."""
import argparse
import json
import os
from pathlib import Path
import re
import resource
import signal
import subprocess
import sys
import tempfile
import time

FAKE_DOCKER = r'''#!/bin/sh
kind=$1
shift
if [ "$kind" = load ]; then
  echo loaded
  exit "${FAKE_STATUS:-0}"
fi
[ "$kind" = save ] || exit 2
output=
while [ "$#" -gt 0 ]; do
  if [ "$1" = -o ]; then shift; output=$1; fi
  shift
done
case "${FAKE_MODE:-normal}" in
  missing) ;;
  empty) : > "$output" ;;
  signaled) printf partial-image > "$output"; kill -TERM "$$" ;;
  slow) printf partial-image > "$output"; printf '%s\n' "$$" > "$FAKE_READY"; while :; do sleep 0.1; done ;;
  *) printf partial-image > "$output" ;;
esac
exit "${FAKE_STATUS:-0}"
'''

# Name, arguments, initial regular file, docker mode/status, tar/image env.
CASES = (
    ("save", ["save"], None, "normal", 0, True, True),
    ("replace", ["save"], b"old", "normal", 0, True, True),
    ("failed-save", ["save"], None, "normal", 7, True, True),
    ("failed-replace", ["save"], b"old", "normal", 7, True, True),
    ("empty", ["save"], b"old", "empty", 0, True, True),
    ("missing-output", ["save"], b"old", "missing", 0, True, True),
    ("load", ["load"], b"old", "normal", 0, True, True),
    ("load-fail", ["load"], b"old", "normal", 9, True, True),
    ("missing-tar", ["load"], None, "normal", 0, True, True),
    ("missing-env", ["save"], None, "normal", 0, False, True),
    ("missing-image", ["save"], None, "normal", 0, True, False),
    ("invalid-mode", ["bad"], None, "normal", 0, True, True),
    ("no-args", [], None, "normal", 0, True, True),
    ("child-signaled", ["save"], b"old", "signaled", 0, True, True),
    ("empty-tar-env", ["save"], None, "normal", 0, "", True),
    ("empty-image-env", ["save"], None, "normal", 0, True, ""),
    ("load-no-image", ["load"], b"old", "normal", 0, True, False),
)


def identity(pid: int) -> tuple[str, str] | None:
    try:
        tail = Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()
        return tail[0], tail[19]
    except (FileNotFoundError, ProcessLookupError):
        return None


def env_for(fake_bin: Path, tar: Path, tar_env: bool | str, image_env: bool | str) -> dict[str, str]:
    env = os.environ.copy()
    env["PATH"] = str(fake_bin) + os.pathsep + env.get("PATH", "")
    env.pop("QUALIFICATION_IMAGE_TAR", None)
    env.pop("BPOZ_LINUX_QUALIFICATION_IMAGE", None)
    if tar_env is not False:
        env["QUALIFICATION_IMAGE_TAR"] = str(tar) if tar_env is True else tar_env
    if image_env is not False:
        env["BPOZ_LINUX_QUALIFICATION_IMAGE"] = "image:test" if image_env is True else image_env
    return env


def ordinary(arms: dict[str, list[str]], root: Path, fake_bin: Path) -> list[dict]:
    results = []
    for label, args, initial, mode, status, tar_env, image_env in CASES:
        rows = []
        for arm, cmd in arms.items():
            case = root / label / arm
            case.mkdir(parents=True)
            tar = case / "image.tar"
            if initial is not None:
                tar.write_bytes(initial)
            env = env_for(fake_bin, tar, tar_env, image_env)
            env.update(FAKE_MODE=mode, FAKE_STATUS=str(status))
            proc = subprocess.run(cmd + args, cwd=case, env=env, capture_output=True, text=True, timeout=10)
            stderr = proc.stderr.replace(str(case), "CASE").replace(cmd[-1], "PROGRAM")
            stderr = re.sub(r"\.tmp\.\d+", ".tmp.PID", stderr)
            rows.append(dict(case=label, arm=arm, rc=proc.returncode, stdout=proc.stdout,
                             stderr=stderr, final=tar.read_bytes().hex() if tar.exists() else None,
                             temps=sorted(x.name for x in case.glob("*.tmp.*"))))
        expected = {k: v for k, v in rows[0].items() if k != "arm"}
        for row in rows:
            row["pass"] = {k: v for k, v in row.items() if k != "arm"} == expected
        results.extend(rows)
    return results


def signal_case(cmd: list[str], arm: str, sig: signal.Signals, case: Path, fake_bin: Path) -> dict:
    case.mkdir(parents=True)
    tar = case / "image.tar"
    tar.write_bytes(b"old")
    ready = case / "ready"
    env = env_for(fake_bin, tar, True, True)
    env.update(FAKE_MODE="slow", FAKE_READY=str(ready))
    child = subprocess.Popen(cmd + ["save"], cwd=case, env=env, stdout=subprocess.PIPE,
                             stderr=subprocess.PIPE, text=True, start_new_session=True)
    owned_pid, owned_start = None, None
    try:
        deadline = time.monotonic() + 4
        while not ready.exists() and child.poll() is None and time.monotonic() < deadline:
            time.sleep(.02)
        if not ready.exists():
            raise RuntimeError("fake child not ready")
        owned_pid = int(ready.read_text())
        before = identity(owned_pid)
        if before is None:
            raise RuntimeError("fake child already gone")
        owned_start = before[1]
        os.kill(child.pid, sig)
        timed_out = False
        try:
            stdout, stderr = child.communicate(timeout=4)
        except subprocess.TimeoutExpired:
            timed_out = True
            stdout, stderr = "", ""
        time.sleep(.12)
        after = identity(owned_pid)
        live = after is not None and after[1] == owned_start and after[0] != "Z"
        row = dict(signal=sig.name, arm=arm, parent_rc=child.poll(), timed_out=timed_out,
                   child_alive=live, final_bytes=tar.read_bytes().hex(),
                   temps=len(list(case.glob("*.tmp.*"))), stdout=stdout,
                   stderr=stderr.replace(str(case), "CASE"))
        expected_rc = -int(sig) if arm == "legacy" else 128 + int(sig)
        row["pass"] = (row["parent_rc"] == expected_rc and not timed_out and not live
                       and row["final_bytes"] == b"old".hex() and row["temps"] == 0
                       and not stdout and not stderr)
        return row
    finally:
        if child.poll() is None:
            try:
                os.killpg(child.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            child.communicate(timeout=3)
        if owned_pid is not None and (after := identity(owned_pid)) is not None:
            if after[1] == owned_start and after[0] != "Z":
                try:
                    os.kill(owned_pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path, help="pinned published Rust xsh")
    parser.add_argument("--zxsh", type=Path, help="optional experimental executable")
    parser.add_argument("--receipt", type=Path, help="write exact normalized outcomes")
    args = parser.parse_args()
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    source = Path(__file__).resolve().parent
    arms = {
        "legacy": [sys.executable, str(source / "qualification_image.py")],
        "reference": [str(args.reference.resolve()), str(source / "qualification_image.xsh")],
    }
    if args.zxsh:
        arms["zxsh"] = [str(args.zxsh.resolve()), str(source / "qualification_image.xsh")]
    with tempfile.TemporaryDirectory(prefix="bpoz331-image-") as temp:
        root = Path(temp)
        fake_bin = root / "bin"
        fake_bin.mkdir()
        fake = fake_bin / "docker"
        fake.write_text(FAKE_DOCKER)
        fake.chmod(0o700)
        rows = ordinary(arms, root / "ordinary", fake_bin)
        signals = [
            signal_case(cmd, arm, sig, root / "signals" / sig.name / arm, fake_bin)
            for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP, signal.SIGQUIT)
            for arm, cmd in arms.items()
        ]
    records = rows + signals
    failures = [r for r in records if not r["pass"]]
    for row in failures:
        print(json.dumps(row), file=sys.stderr)
    if args.receipt:
        args.receipt.write_text(json.dumps({"ordinary": rows, "signals": signals}, indent=2) + "\n")
    print(f"{len(records) - len(failures)}/{len(records)} controls; {len(CASES)} ordinary and 4 signal cases, {len(arms)} arms")
    return int(bool(failures))


if __name__ == "__main__":
    raise SystemExit(main())
