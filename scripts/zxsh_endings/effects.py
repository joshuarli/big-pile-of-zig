"""What a script that is stopped leaves behind: the commands it started, their order, files, locks and temp directories.

Each script is one kind of work in one place, with one thing that happens to it there. Its commands are small helpers
that say in the FIFO `events` when they start, when they are told to stop and when they end, and that wait for a word
from the runner in a FIFO of their own. So the runner knows when a script has come to a point, and only then sends the
signal. Nothing is ordered by sleeping. `effects.txt` has what XSH at the compatibility target leaves behind.
"""

import fcntl
import itertools
import os
from pathlib import Path
import select
import signal
import time

import stuck

HERE = Path(__file__).resolve().parent
LIMIT = 15  # seconds for one script; the time limits in the scripts take 1
QUIET = 0.2  # how long a script that must go on is watched for doing something else
SOON = 0.03  # within the 150 ms that a command gets, but after a script that ends its commands at once has done so
CLEANED = 2  # how long a command has to say that it has cleaned up; if it doesn't, it was killed before
GONE = 2  # seconds for the kernel to clear away what was killed

HELPERS = {
    # Says that it has started and waits for its word. Ends at once if told to stop.
    "work": 'trap \'trap "" TERM INT; echo "$1 stopped" >events; exit 1\' TERM INT\n'
            'echo "$1 starts" >events\nread -r _ <"go.$1"\necho "$1 ends" >events\n',
    # The same with a child of its own, in the same process group.
    "family": './work "$1-child" &\ntrap \'trap "" TERM INT; wait; echo "$1 stopped" >events; exit 1\' TERM INT\n'
              'echo "$1 starts" >events\nread -r _ <"go.$1"\nwait\necho "$1 ends" >events\n',
    # Cleans up when it is told to stop, and waits for its word there. Prints a line first, for a stream.
    "slow": 'trap \'trap "" TERM INT; echo "$1 stopped" >events; read -r _ <"go.$1"; echo "$1 cleaned" >events; \''
            'exit 1\' TERM INT\necho line\necho "$1 starts" >events\nread -r _ <"go.$1"\n',
    # Says each time that it is told to stop, and goes on. Two stops in a row can come as one.
    "deaf": 'trap \'echo "$1 stopped" >events\' TERM INT\necho line\necho "$1 starts" >events\n'
            'while :; do read -r _ <"go.$1"; done\n',
    # Takes no notice of a stop: it must be killed.
    "stubborn": 'trap "" TERM INT\necho "$1 starts" >events\nread -r _ <"go.$1"\necho "$1 ends" >events\n',
    # Is the lock on the file $1 held?
    "held": 'if flock -n "$1" true; then echo "$1 is free" >events; else echo "$1 is held" >events; fi\n',
}
NAMES = ("a", "a-child", "b", "c", "h", "x")

EFFECTS = "[process, error, io, time, fs]"
START = f"""proc note(line: Str) [fs, error] {{ p"events".write(line + "\\n")? }}
proc word(name: Str) [fs, error] -> Str {{ note("waits"); let _ = p"word".read_text()?; name }}
"""

# What runs: the code, how the runner knows that it runs, what a stop ends, and how the runner lets all of it end.
WORKS = {
    "command": ("run ./work a", ["a starts"], ["a stopped"], ["go a"]),
    "family": ("run ./family a", ["a starts", "a-child starts"], ["a stopped", "a-child stopped"],
               ["go a-child", "go a"]),
    "stubborn": ("run ./stubborn a", ["a starts"], [], ["go a"]),
    "pipeline": ("run ./work a | run ./work b | run ./work c > c.txt", ["a starts", "b starts", "c starts"],
                 ["a stopped", "b stopped", "c stopped"], ["go a", "go b", "go c"]),
    "spawn": ("let child = spawn run ./work a ?; run ./work b", ["a starts", "b starts"], ["b stopped"],
              ["go a", "a ends", "go b"]),
    "wait": ('let child = spawn run ./work a ?; let done = wait child',
             ["a starts"], ["a stopped"], ["go a"]),
    "map": ('let all = ["a", "b", "c"] |> par-map(jobs: 2) { |n| run ./work $n; note(n + " done"); n } |> collect()',
            ["a starts", "b starts"], ["a stopped", "b stopped"],
            ["go a", "a done", "c starts", "go c", "c done", "go b"]),
    "map-1": ('let all = ["a", "b"] |> par-map(jobs: 1) { |n| run ./work $n; note(n + " done"); n } |> collect()',
              ["a starts"], ["a stopped"], ["go a", "go b"]),
}

HOOK = f'on term {EFFECTS} {{ note("hook")@ }}\n'
ENDS = 'errdefer { note("errdefer") }\ndefer { note("defer") }\n'
# Where it runs and what happens to it: the script, with WORK for the code, and what the runner does. `*` stands for the
# start of the work, `!` for what a stop ends, `...` for the steps that let it end. Jobs of a map are stopped while the
# hook runs, in any order with it: `~` stands for both there.
PLACES = {
    "body, stop": (ENDS + 'WORK\nnote("after")', ["*", "TERM"]),
    "body, stop, hook": (HOOK.replace("@", "") + ENDS + 'WORK\nnote("after")', ["*", "TERM", "~"]),
    "body, hook exits": (HOOK.replace("@", "; exit 5") + ENDS + 'WORK\nnote("after")', ["*", "TERM", "~"]),
    "body, two stops": (HOOK.replace("@", '; run ./work h; note("hook ends")') + ENDS + 'WORK\nnote("after")',
                        ["*", "TERM", "hook", "h starts", "!", "TERM"]),
    "body, limit": (ENDS + 'let r = within 1s { WORK; note("in time") }\nnote("after")', ["*"]),
    "defer, stop": ('defer { note("defer") }\ndefer { WORK; note("after") }', ["*", "TERM", "quiet", "..."]),
    "defer, stop, hook": (HOOK.replace("@", "") + 'defer { note("defer") }\ndefer { WORK; note("after") }',
                          ["*", "TERM", "quiet", "..."]),
    "defer, hook exits": (HOOK.replace("@", "; exit 5") + 'defer { note("defer") }\ndefer { WORK; note("after") }',
                          ["*", "TERM", "quiet", "..."]),
    "defer, two stops": ('defer { note("defer") }\ndefer { WORK; note("after") }', ["*", "TERM", "TERM"]),
    "defer, two stops, hook": (HOOK.replace("@", "") + 'defer { note("defer") }\ndefer { WORK; note("after") }',
                               ["*", "TERM", "quiet", "TERM"]),
    "defer, limit": ('defer { note("defer") }\ndefer { let r = within 1s { WORK; note("in time") }; note("after") }',
                     ["*"]),
    "defer after a stop": ('defer { note("defer") }\ndefer { WORK; note("after") }\nrun ./work x\nnote("never")',
                           ["x starts", "TERM", "*", "..."]),
    "defer after a stop, second stop": (
        'defer { note("defer") }\ndefer { WORK; note("after") }\nrun ./work x\nnote("never")',
        ["x starts", "TERM", "*", "TERM"]),
    "hook": (HOOK.replace("@", '; WORK; note("hook ends")') + ENDS + 'run ./work x\nnote("never")',
             ["x starts", "TERM", "*", "x stopped", "..."]),
    "hook, second stop": (HOOK.replace("@", '; WORK; note("hook ends")') + ENDS + 'run ./work x\nnote("never")',
                          ["x starts", "TERM", "*", "x stopped", "TERM"]),
    "hook, limit": (HOOK.replace("@", '; let r = within 1s { WORK; note("in time") }; note("hook ends")') + ENDS
                    + 'run ./work x\nnote("never")', ["x starts", "TERM", "*"]),
}

# A second stop from the hook, or once it runs, counts at once, however long the interrupted work takes to end.
AGAIN = 'process.kill(process.current_pid()?, signal: "INT")?'
SLOW = {
    "command": ("run ./stubborn a", ["a starts"]),
    "pipeline": ("run ./stubborn a | run ./stubborn b", ["a starts", "b starts"]),
    "map": ('let all = ["a", "b"] |> par-map(jobs: 2) { |n| run ./stubborn $n; n } |> collect()',
            ["a starts", "b starts"]),
}

# What the places can't show. `./held` says whether the lock is held, and what is left at the end is always looked at.
LOCK = 'let lock = fs.lock(p"one.lock")?; '
SCRATCH = 'tempdir scratch { fp"{scratch}/file".write("text")?; '
MORE = {
    "lock: stop": (LOCK + '\ndefer { run ./held one.lock }\nrun ./work a', ["a starts", "TERM"]),
    "lock: hook exits": (HOOK.replace("@", "; run ./held one.lock; exit 5") + LOCK + "\nrun ./work a",
                         ["a starts", "TERM"]),
    "lock: two stops": (HOOK.replace("@", "; run ./work h") + LOCK + "\nrun ./work a",
                        ["a starts", "TERM", "h starts", "a stopped", "TERM"]),
    "lock: stop in a block": ("defer { run ./held one.lock }\ntry { " + LOCK + "run ./work a }?",
                              ["a starts", "TERM"]),
    "lock: limit": ("let r = within 1s { " + LOCK + "run ./work a }\nrun ./held one.lock", []),
    "lock: two stops in a defer": ("defer { " + LOCK + "run ./work a }", ["a starts", "TERM", "TERM"]),
    "tempdir: stop": (SCRATCH + "run ./work a }", ["a starts", "TERM"]),
    "tempdir: hook exits": (HOOK.replace("@", "; exit 5") + SCRATCH + "run ./work a }", ["a starts", "TERM"]),
    "tempdir: two stops": (HOOK.replace("@", "; run ./work h") + SCRATCH + "run ./work a }",
                           ["a starts", "TERM", "h starts", "a stopped", "TERM"]),
    "tempdir: limit": ("let r = within 1s { " + SCRATCH + "run ./work a } }", []),
    "tempdir: two stops in a defer": (
        f"proc work() {EFFECTS} {{ {SCRATCH}run ./work a }} }}\ndefer {{ work() }}", ["a starts", "TERM", "TERM"]),
    "files: stop in a loop": ('for n in ["a", "b", "c"] { run ./work $n; fp"{n}.txt".write(n)? }',
                              ["a starts", "go a", "b starts", "TERM"]),
    "files: stop in a row": ("run ./work a > a.txt\nrun ./work b > b.txt\nrun ./work c > c.txt",
                             ["a starts", "go a", "b starts", "TERM"]),
    "files: limit in a row": ("let r = within 1s { run ./work a > a.txt; run ./work b > b.txt }\nrun ./work c > c.txt",
                              ["a starts", "c starts", "go c"]),
    "detached: stop": ('let plan = process.command_argv("./work", ["./work", "a"], detach: true)\n'
                       "let child = spawn plan ?\nrun ./work b", ["a starts", "b starts", "TERM"]),
    # Shows that the runner sees all that can be left behind.
    "detached: stop, with a lock and a file": (
        'let plan = process.command_argv("flock", ["flock", "one.lock", "./work", "a"], detach: true)\n'
        'let child = spawn plan ?\nrun sh -c r"echo text > $TMPDIR/file"\nrun ./work b',
        ["a starts", "b starts", "TERM"]),
    "job cleanup: stop": ('let all = ["a", "b"] |> par-map(jobs: 1) { |n| defer { note(n + " cleanup") }; '
                          "run ./work $n; n } |> collect()", ["a starts", "TERM"]),
    "job cleanup: hook exits in a defer": (
        HOOK.replace("@", "; exit 5") + 'defer { let all = ["a", "b", "c"] |> par-map(jobs: 2) { |n| '
        'defer { note(n + " cleanup") }; run ./work $n; note(n + " done") } |> collect() }',
        ["a starts", "b starts", "TERM"]),
    **{f"slow {work}: the hook stops the script again": (
        HOOK.replace("@", f'; {AGAIN}; time.sleep(50ms); p"late.txt".write("late")?; note("never")') + ENDS + code,
        [*starts, "TERM"]) for work, (code, starts) in SLOW.items()},
    **{f"slow {work}: second stop once the hook runs": (
        HOOK.replace("@", '; let _ = word("h"); time.sleep(50ms); p"late.txt".write("late")?; note("never")')
        + ENDS + code, [*starts, "TERM", "waits", "TERM", "go word"]) for work, (code, starts) in SLOW.items()},
    "stop as a command starts": ('run ./work (word("a"))', ["waits", "TERM", "go word"], "a starts"),
    "stop as a pipeline starts": ('run ./work (word("a")) | run ./work b | run ./work c > c.txt',
                                  ["waits", "TERM", "go word"], "a starts"),
    "stop as a map starts": (
        'let all = [word("a"), "b", "c"] |> par-map(jobs: 2) { |n| run ./work $n; n } |> collect()',
        ["waits", "TERM", "go word"], "a starts", "b starts"),
    "stop as a map of one job starts": (
        'let all = [word("a"), "b"] |> par-map(jobs: 1) { |n| run ./work $n; n } |> collect()',
        ["waits", "TERM", "go word"], "a starts"),
    "stop as a child is spawned": ('let child = spawn run ./work (word("a")) ?\nlet done = wait child',
                                   ["waits", "TERM", "go word"], "a starts"),
    "second stop as a command starts": ('defer { run ./work (word("a")) }\nrun ./work x',
                                        ["x starts", "TERM", "waits", "TERM", "go word"], "a starts"),
    "second stop as a pipeline starts": (
        'defer { run ./work (word("a")) | run ./work b | run ./work c > c.txt }\nrun ./work x',
        ["x starts", "TERM", "waits", "TERM", "go word"], "a starts"),
    "second stop as a map starts": (
        'defer { let all = [word("a"), "b", "c"] |> par-map(jobs: 2) { |n| run ./work $n; n } |> collect() }\n'
        "run ./work x", ["x starts", "TERM", "waits", "TERM", "go word"], "a starts", "b starts"),
}

# How long a command may take to clean up: while the hook runs as long as it wants, and 150 ms once the hook has ended.
# `HELPER` is `./slow`, or `./deaf` where the steps count how often it is told. The hook ends when `h` gets its word.
LONG_HOOK = HOOK.replace("@", '; run ./work h; note("hook ends")')
CLEANING = {
    "command": ("run HELPER a", "a"),
    "text": ("let text = run.text HELPER a ?", "a"),
    "wait": ("let child = spawn run HELPER a ?; let done = wait child", "a"),
    "map-1": ('let all = ["a"] |> par-map(jobs: 1) { |n| run HELPER $n; n } |> collect()', "a"),
    "nested": (f"proc work() {EFFECTS} {{ let r = within 60s {{ run HELPER a }} }}\nlet r = try {{ work() }}", "a"),
    "stream": ("for line in run.stream --text HELPER a { let _ = line }", "a"),
    "pipeline": ("run HELPER a | run HELPER b", "ab"),
}
DURING = {
    "may take long while the hook runs": ("slow", ["quiet", "quiet", "*go", "*cleaned", "go h"]),
    "is killed after the hook": ("slow", ["quiet", "quiet", "go h"]),
    "is told again after the hook": ("deaf", ["go h"]),
    "is killed by a second stop": ("slow", ["TERM"]),
}


def cleaning():
    """The scripts for that, as in `MORE`."""
    for work, (code, names) in CLEANING.items():
        def each(what, first=False):
            return [f"{what} {name}" if first else f"{name} {what}" for name in names]
        code = f"{ENDS}{code}\nnote(\"after\")"
        for title, (helper, then) in DURING.items():
            if work == "stream" and helper == "deaf":
                continue  # it is told and killed at once
            steps = [part for step in then for part in
                     {"*go": each("go", True), "*cleaned": each("cleaned?")}.get(step, [step])]
            yield (f"cleanup, {work}: {title}",
                   (LONG_HOOK + code.replace("HELPER", f"./{helper}"),
                    [*each("starts"), "TERM", "hook", "h starts", *each("stopped"), *steps]))
        early, late = (LONG_HOOK.replace("on term", f"on term --pre-cancel={time}") for time in ("0ms", "60s"))
        yield (f"cleanup, {work}: told as the hook begins",
               (early + code.replace("HELPER", "./slow"),
                [*each("starts"), "TERM", "hook", "h starts", *each("stopped"), "quiet", "quiet",
                 *each("go", True), *each("cleaned?"), "go h"]))
        if work != "stream":
            yield (f"cleanup, {work}: told only after the hook",
                   (late + code.replace("HELPER", "./slow"),
                    [*each("starts"), "TERM", "hook", "h starts", "quiet", "quiet", "go h"]))
    loop = "for line in run.stream --text ./slow a { run ./slow b }"
    both = ["a starts", "b starts", "TERM", "hook", "h starts", "a stopped", "b stopped"]
    yield ("cleanup, command in a stream: may take long while the hook runs",
           (LONG_HOOK + ENDS + loop, [*both, "quiet", "quiet", "go b", "b cleaned?", "go a", "a cleaned?", "go h"]))
    yield ("cleanup, command in a stream: is killed as the hook ends",
           (LONG_HOOK + ENDS + loop, [*both, "quiet", "go h", "hook ends", "soon", "go b", "go a"]))
    yield ("cleanup, map: is killed while the hook runs",
           (LONG_HOOK + ENDS + 'let all = ["a", "b"] |> par-map(jobs: 2) { |n| run ./slow $n; n } |> collect()',
            [*both, "quiet", "quiet", "go a", "go b", "go h"]))
    yield ("cleanup, spawn: is told only after the hook if nobody waits for it",
           (LONG_HOOK + ENDS + "let child = spawn run ./deaf a ?; run ./slow b",
            ["a starts", "b starts", "TERM", "hook", "h starts", "b stopped", "quiet", "quiet", "go b", "b cleaned?",
             "go h"]))


MORE.update(cleaning())


def scripts():
    """Every script: its name, source, what the runner does, and the events that are chance."""
    for place, (source, steps) in PLACES.items():
        for work, (code, starts, stops, finish) in WORKS.items():
            parts = {"*": starts, "!": stops, "...": finish, "~": ["hook", *stops] if work == "map" else []}
            yield (f"{work}: {place}", START + source.replace("WORK", code) + "\n",
                   [step for part in steps for step in parts.get(part, [part])], ())
    for name, (source, steps, *chance) in MORE.items():
        yield name, START + source + "\n", steps, chance


def pending(pid):
    """Is a signal still on its way to the process?"""
    try:
        lines = Path(f"/proc/{pid}/status").read_text().splitlines()
    except (FileNotFoundError, ProcessLookupError):
        return False
    return any(line.startswith(("SigPnd:", "ShdPnd:")) and int(line.split()[1], 16) for line in lines)


def settled(processes):
    """Do they all sleep? A script or a helper that has said that it comes to a wait does so once it is in it."""
    for pid in processes:
        try:
            if any((task / "stat").read_text().rsplit(")", 1)[1].split()[0] != "S"
                   for task in Path(f"/proc/{pid}/task").iterdir()):
                return False
        except (FileNotFoundError, ProcessLookupError):
            return False
    return True


def alive(mark):
    """The processes that the script has started, found by a mark in their environment."""
    found = {}
    for process in Path("/proc").iterdir():
        if process.name.isdigit():
            try:
                if mark in (process / "environ").read_bytes().split(b"\0"):
                    found[int(process.name)] = " ".join(Path(word).name for word in
                                                          (process / "cmdline").read_text().strip("\0").split("\0"))
            except (FileNotFoundError, ProcessLookupError, PermissionError):
                pass
    return found


def ordered(events, steps, told, chance):
    """The events without what is chance.

    What the runner waits for together comes in no fixed order, nor do things of the same kind in a row, such as three
    stages that are stopped. Whether a helper still says that it is stopped before a second stop kills it is chance
    (`told` events came before that), and also whether one that is started into a stop comes to say anything (`chance`).
    """
    if steps.count("TERM") > 1:
        events = [event for i, event in enumerate(events) if i < told or not event.endswith(" stopped")]
    events, steps = [event for event in events if event not in chance], [step.rstrip("?") for step in steps]
    for waits, together in itertools.groupby(steps, lambda step: step != "TERM" and not step.startswith("go ")):
        together = [step for step in together if step in events] if waits else []
        for place, step in zip(sorted(events.index(step) for step in together), together):
            events[place] = step
    result = []
    for event in events:
        if result and " " in event and event.split(" ", 1)[1] == result[-1][0].partition(" ")[2]:
            result[-1].append(event)
        else:
            result.append([event])
    return [event for row in result for event in sorted(row)]


def run(tool, source, steps, chance, directory):
    """Runs a script and does the steps. Returns the status, or None if it hangs, and what is seen from outside."""
    directory.mkdir()
    (directory / "tmp").mkdir()
    (directory / "script.xsh").write_text(source)
    for helper, text in HELPERS.items():
        (directory / helper).write_text("#!/bin/sh\n" + text)
        (directory / helper).chmod(0o755)
    pipes = {}
    for name in ("events", *(f"go.{name}" for name in NAMES)):
        os.mkfifo(directory / name)
        pipes[name] = os.open(directory / name, os.O_RDWR | os.O_NONBLOCK | os.O_CLOEXEC)
    os.mkfifo(directory / "word")  # the script itself reads it to its end, so it must not stay open here
    before = {path.name for path in directory.iterdir()}
    mark = f"ZXSH_EFFECTS={directory}"
    child = os.posix_spawn("/bin/sh", ["sh", "-c", 'cd "$1" && exec "$2" script.xsh </dev/null >out 2>err', "sh",
                                       str(directory), tool],
                           {"PATH": "/usr/bin:/bin", "HOME": str(directory), "TMPDIR": str(directory / "tmp"),
                            **dict([mark.split("=", 1)])}, setsid=True,
                           setsigdef=[signal.SIGHUP, signal.SIGINT, signal.SIGTERM, signal.SIGPIPE, signal.SIGXFSZ])
    handle = os.pidfd_open(child)
    events, rest = [], b""
    end = time.monotonic() + LIMIT

    def look(seconds):
        """Waits for the next event or the end of the script. True once the script has ended."""
        nonlocal rest
        ready = select.select([pipes["events"], handle], [], [], max(0, seconds))[0]
        if pipes["events"] in ready:
            *lines, rest = (rest + os.read(pipes["events"], 65536)).split(b"\n")
            events.extend(line.decode() for line in lines)
        return ready == [handle]

    def reach(done, until=end):
        """Waits until `done()`. False if the script ends or its time is up before."""
        while not done():
            if look(until - time.monotonic()) or time.monotonic() > until:
                return False
        return True

    missed, told = None, 0
    for step in steps:
        if step == "TERM":
            while not look(0) and not settled(alive(mark.encode())) and time.monotonic() < end:
                time.sleep(0.002)
            told = len(events)
            os.kill(child, signal.SIGTERM)  # the child isn't reaped yet, so its number can't be another's
            while pending(child) and time.monotonic() < end:
                time.sleep(0.0005)
        elif step == "quiet":
            until = time.monotonic() + QUIET
            while time.monotonic() < until and not look(until - time.monotonic()):
                pass
        elif step == "soon":
            time.sleep(SOON)
        elif step == "go word":
            while time.monotonic() < end and not look(0):
                try:
                    os.close(os.open(directory / "word", os.O_WRONLY | os.O_NONBLOCK | os.O_CLOEXEC))
                    break
                except OSError:  # nobody reads yet
                    time.sleep(0.001)
        elif step.startswith("go "):
            os.write(pipes[step.replace(" ", ".")], b"go\n")
        elif step.endswith("?"):
            reach(lambda: step[:-1] in events, time.monotonic() + CLEANED)
        elif not reach(lambda: step in events):
            missed = step
            break
    hangs = not reach(lambda: False) and time.monotonic() > end
    where = stuck.trace(child) if hangs else ""
    if hangs:
        os.kill(child, signal.SIGKILL)
    status = os.waitstatus_to_exitcode(os.waitpid(child, 0)[1])
    os.close(handle)
    handle = pipes["go.x"]  # nothing to read there any more
    locked = []
    for path in directory.glob("*.lock"):
        with path.open() as file:
            try:
                fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                locked.append(path.name)
    until = time.monotonic() + GONE
    while (left := alive(mark.encode())) and time.monotonic() < until:
        time.sleep(0.01)
    while select.select([pipes["events"]], [], [], 0)[0]:
        look(0)
    seen = ordered(events, steps, told, chance)
    if hangs and missed:
        seen.append(f"NOT REACHED: {missed}")
    for pid in left:
        os.kill(pid, signal.SIGKILL)
    if left:
        seen.append("LEFT RUNNING: " + " & ".join(sorted(left.values())))
    if locked:
        seen.append("STILL LOCKED: " + " & ".join(sorted(locked)))
    if temporary := [path.name for path in (directory / "tmp").iterdir()]:
        seen.append(f"TEMPORARY FILES: {len(temporary)}")
    for path in sorted(directory.iterdir()):
        if path.name not in before | {"out", "err"} and path.is_file() and path.suffix != ".lock":
            seen.append(f"FILE {path.name}: {' '.join(path.read_text().split())}")
    for pipe in pipes.values():
        os.close(pipe)
    return None if hangs else status, " / ".join(seen), (directory / "err").read_text(errors="replace") + where
