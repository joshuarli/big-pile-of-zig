import argparse
import os
from pathlib import Path
import signal
import subprocess
import tempfile
import time

argp = argparse.ArgumentParser()
argp.add_argument("case", nargs="+")
argp.add_argument("--timeout", type=float, default=5)
argp.add_argument("--signal", action="append", default=[])
argp.add_argument("--ready")
argp.add_argument("--deadline-marker", type=float)
args = argp.parse_args()
root = Path(__file__).resolve().parent
rust = Path("/Users/josh/.xsh-z2-2c92eebef/target/aarch64-apple-darwin/verification")
zig = Path("/Users/josh/repos/big-pile-of-zig/.work/main-build/bin")
for name in args.case:
    source = root / "cases" / (name + ".xsh")
    for binary in (rust / "xsh", zig / "zxsh"):
        case = Path(tempfile.mkdtemp(dir=root, prefix=name + "-" + binary.name + "-"))
        tmp = case / "tmp"
        tmp.mkdir()
        (case / "probe.xsh").write_bytes(source.read_bytes())
        fixture = root / "cases" / (name + ".setup")
        env = dict(PATH="/usr/bin:/bin:/usr/sbin:/sbin", TMPDIR=str(tmp), HOME=str(case), LC_ALL="C")
        if fixture.is_file():
            subprocess.run(["/bin/sh", str(fixture)], cwd=case, env=env, check=True)
        with (case / "stdout").open("w+b") as out, (case / "stderr").open("w+b") as err:
            start = time.monotonic()
            proc = subprocess.Popen([str(binary), "probe.xsh"], cwd=case, env=env, stdin=subprocess.DEVNULL, stdout=out, stderr=err, start_new_session=True)
            timed_out = False
            if args.ready:
                while proc.poll() is None and not (case / args.ready).exists() and time.monotonic() - start < args.timeout:
                    time.sleep(0.003)
            for event in args.signal:
                sig, delay = event.split(":")
                time.sleep(float(delay))
                if proc.poll() is None:
                    proc.send_signal(getattr(signal, "SIG" + sig))
            if args.deadline_marker is not None:
                time.sleep(args.deadline_marker)
                (case / "deadline").touch()
            try:
                proc.wait(timeout=max(0.01, args.timeout - (time.monotonic() - start)))
            except subprocess.TimeoutExpired:
                timed_out = True
                os.killpg(proc.pid, signal.SIGKILL)
                proc.wait(timeout=2)
            elapsed = time.monotonic() - start
            out.seek(0)
            err.seek(0)
            stdout = out.read(10000)
            stderr = err.read(14000)
        effects = [(str(f.relative_to(case)), f.read_bytes()[:300]) for f in sorted(case.iterdir()) if f.is_file() and f.name not in {"probe.xsh", "stdout", "stderr"}]
        print(name, binary.name, "timeout" if timed_out else str(proc.returncode), f"{elapsed:.3f}s", "stdout", repr(stdout), "stderr", repr(stderr), "files", repr(effects), "cwd", case.name, flush=True)
        for fname in ("owned-group", "owned-pid"):
            entry = case / fname
            if entry.is_file():
                for line in entry.read_text().splitlines():
                    try:
                        pid = int(line)
                        if pid > 1:
                            os.kill(-pid if fname == "owned-group" else pid, signal.SIGKILL)
                    except (ValueError, ProcessLookupError):
                        pass
