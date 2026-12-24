"""What a script that reached its limit was doing: its processes, and where each thread of the script stands."""
from pathlib import Path
import shutil
import subprocess


def processes(session):
    """The processes of a session, each with its state, what the kernel has it wait in, and its command."""
    for stat in sorted(Path("/proc").glob("[0-9]*/stat"), key=lambda path: int(path.parent.name)):
        try:
            state, parent, _, its_session = stat.read_text().rpartition(")")[2].split()[:4]
            if int(its_session) != session:
                continue
            command = stat.with_name("cmdline").read_bytes().replace(b"\0", b" ").decode(errors="replace").strip()
            tasks = [f"{task.name} {(task / 'wchan').read_text() or '0'}" for task in stat.with_name("task").iterdir()]
            signals = [line.replace("\t", " ") for line in stat.with_name("status").read_text().splitlines()
                       if line.startswith(("SigPnd", "ShdPnd", "SigBlk"))]
        except (OSError, ValueError):  # it ended in the meantime
            continue
        yield f"{stat.parent.name} of {parent}, {state}, {', '.join(tasks)}; {', '.join(signals)}: {command}"


def trace(script):
    """script: the process that runs it, which leads a session and is still there."""
    lines = ["what hangs:", *processes(script)]
    if debugger := shutil.which("gdb"):
        command = [debugger, "-nx", "-batch", "-ex", "set debuginfod enabled off", "-p", str(script),
                   "-ex", "thread apply all backtrace 40"]
        try:
            done = subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="replace",
                                  timeout=60, cwd="/")
            lines += [line for line in done.stdout.splitlines() if line.startswith(("Thread ", "#"))]
        except subprocess.TimeoutExpired:
            lines.append("gdb took longer than 60 s")
    else:
        lines.append("without gdb there is no stack trace")
    return "\n".join(lines) + "\n"
