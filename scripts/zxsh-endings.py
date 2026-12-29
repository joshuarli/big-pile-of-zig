"""Does zxsh end scripts as XSH does?

Runs scripts that the model in `zxsh_endings/lifecycle.py` writes, and compares what they print and their exit status
with the model's. `docs/zxsh-endings.md` has the rules, and how the model was checked against XSH.

    python3 -I scripts/zxsh-endings.py ZXSH                 the small set, what was wrong before, `cases`, effects and failures
    python3 -I scripts/zxsh-endings.py ZXSH --set effects   what stopped scripts leave behind, see `effects.py`
    python3 -I scripts/zxsh-endings.py ZXSH --set failures  how a failure moves up without a signal, see `failures.py`
    python3 -I scripts/zxsh-endings.py ZXSH --random 7      5,000 random scripts, the same for the same seed
    python3 -I scripts/zxsh-endings.py ZXSH --full          every set, about 720,000 scripts
    python3 -I scripts/zxsh-endings.py XSH --xsh            the small set, against XSH at the compatibility target
    python3 -I scripts/zxsh-endings.py XSH --xsh --full     the model itself, against the XSH that it describes
    python3 -I scripts/zxsh-endings.py ZXSH --path 'top; hook; TERM; signal; defer; end; fail'     one script, shown

Exit status 1 if anything differs. `known.txt` lists what zxsh is known to end in another way. It passes with exactly
the result given there, and never with a wrong 0 or if zxsh goes on where XSH stops. In the small set zxsh may refuse
only what is listed there too, elsewhere anything that it doesn't support. Refused scripts are counted.
"""

import argparse
import collections
import concurrent.futures
import itertools
import os
from pathlib import Path
import shutil
import signal
import sys
import tempfile
import time

sys.dont_write_bytecode = True  # an untracked file in the checkout stops the release tools
HERE = Path(__file__).resolve().parent / "zxsh_endings"
sys.path.insert(0, str(HERE))

import effects  # noqa: E402
import failures  # noqa: E402
import sets  # noqa: E402
import stuck  # noqa: E402
from lifecycle import STOPPED  # noqa: E402

LIMIT = 20  # seconds for one script
TOO_MANY = 20  # and no more after this many that took longer
HANGS = "hangs"
WRONG = "success where XSH can't"
GOES_ON = "goes on where XSH stops"  # an `exit 0` in the place of the `print "never"` could be a wrong success
REFUSED = "refused"
KNOWN = "known"
# The only ways to 0, of `by_table` in the model. A 0 without one is what `success where XSH can't` finds.
WAYS = {1: "an exit that ended the body", 2: "an exit in the script's own cleanup", 3: "the hook's exit",
        4: "a script that ran to its end"}


def run(tool, source, directory):
    """The exit status (negative for a signal, None after LIMIT), the words that the script prints, and its errors."""
    directory.mkdir()
    script, *others = source.split("\n### FILE ")
    (directory / "script.xsh").write_text(script + "\n")
    for other in others:
        name, text = other.split("\n", 1)
        (directory / name).write_text(text)
    # In a session of its own, away from the terminal's signals, and with every signal that matters at its default.
    # Its commands have process groups of their own: what a script leaves behind ends by itself within 5 seconds.
    # Not `subprocess`: its `preexec_fn` copies this whole process for each script.
    waits = "io.stdin" in source or "fd: 0" in source  # then nothing ever comes there, and no end either
    if waits:
        os.mkfifo(directory / "in")
    start = f'cd "$1" && exec "$2" script.xsh {"0<>in" if waits else "</dev/null"} >out 2>err'
    child = os.posix_spawn("/bin/sh", ["sh", "-c", start, "sh", str(directory), tool],
                           {"PATH": "/usr/bin:/bin", "HOME": str(directory)}, setsid=True,
                           setsigdef=[signal.SIGHUP, signal.SIGINT, signal.SIGTERM, signal.SIGPIPE, signal.SIGXFSZ])
    end, where = time.monotonic() + LIMIT, ""
    while (done := os.waitpid(child, os.WNOHANG)) == (0, 0):
        if time.monotonic() > end:
            where = stuck.trace(child)
            os.killpg(child, signal.SIGKILL)
            os.waitpid(child, 0)
            break
        time.sleep(0.002)
    out, errors = ((directory / name).read_text(errors="replace") for name in ("out", "err"))
    return os.waitstatus_to_exitcode(done[1]) if done[0] else None, out.split(), errors + where


def refusal(errors, xsh=False):
    """The first line of what zxsh says about a script that it doesn't support, or XSH if it fails to compile one."""
    return next((line for line in errors.splitlines() if line.startswith("err[" if xsh else "err[zxsh.unsupported]")), None)


def expected(m):
    """The status. The model has a slip of an older XSH, a 0 after a stop: `docs/zxsh-endings.md`, section 9."""
    return STOPPED if m.lost else m.status


def difference(m, status, words, errors, xsh):
    """What is wrong with a run of the model's script, or None."""
    if status == 2 and not words and refusal(errors, xsh):  # what has run already isn't refused
        return REFUSED
    right = expected(m)
    if ("job", 2) in m.path:  # what the job's commands write and what the script prints come in no fixed order
        apart = [[w for w in ws if (w[0] in "rqw") == command] for ws in (words, m.out) for command in (True, False)]
        same = apart[:2] == apart[2:]
    else:
        same = words == m.out
    if status == right and same:
        return None
    if status is None:
        return HANGS
    if status == 0 != right:
        return WRONG
    if "never" in words or isinstance(m, Effect) and m.more(words):
        return GOES_ON
    return "status" if status != right else "output"


def once(options, m, directory):
    if isinstance(m, Effect):
        status, seen, errors = effects.run(options.tool, m.text, m.steps, m.chance, directory)
        return status, seen.split(), errors
    return run(options.tool, m.source("exit 0") if options.exit and not isinstance(m, Case) else m.source(), directory)


def check(options, machines, listed):
    """Yields each machine with its difference, status, words and errors, and the same of all its runs.

    A script that differs runs twice more, since a busy machine can stretch a wait: only the third time counts. But no
    busy machine makes a stopped script do more outside itself."""
    with tempfile.TemporaryDirectory(prefix="zxsh-endings-") as scratch, \
            concurrent.futures.ThreadPoolExecutor(options.jobs) as pool:
        numbers = itertools.count()

        def go(m):
            results = []
            for _ in range(3):
                directory = Path(scratch) / str(next(numbers))
                status, words, errors = once(options, m, directory)
                shutil.rmtree(directory)
                kind = difference(m, status, words, errors, options.xsh)
                if kind not in (None, REFUSED, WRONG, GOES_ON) and result(status, words) == listed.get(m.source()):
                    kind = KNOWN
                results.append((kind, status, words, errors))
                if kind in (None, REFUSED, KNOWN, HANGS) or kind == GOES_ON and isinstance(m, Effect):
                    break
            return m, *results[-1], results

        try:
            while chunk := list(itertools.islice(machines, 1000)):
                yield from pool.map(go, chunk)
        finally:
            pool.shutdown(cancel_futures=True)  # if the caller has seen enough


class Case:
    """A program that the model can't write. Its first line has the right status and the words that it prints."""
    lost = False

    def __init__(self, file):
        self.file, self.path = file, [("case", file.stem)]
        self.text = file.read_text()
        status, lines = self.text.split("\n", 1)[0].removeprefix("# ").split(" ", 1)
        self.recorded = "kill" in self.text
        self.status, self.out = int(status), lines[1:-1].split("|") if lines != "[]" else []

    def source(self):
        return self.text


class Effect(Case):
    """A script of `effects.py`. Its words are what is seen of it from outside, as `effects.txt` has them."""

    def __init__(self, title, source, steps, chance, right):
        self.file, self.path, self.steps, self.chance = Path(title), [("effects", title)], steps, chance
        self.text = f"{source}# The runner: {', '.join(steps) or 'only looks'}.\n"
        self.recorded = "TERM" in steps
        status, seen = right.split(" | ")
        self.status, self.out = int(status), seen.split()

    def more(self, words):
        """Does it do anything that XSH doesn't, or leave more behind? To be told to stop doesn't count."""
        return {event for event in set(" ".join(words).split(" / ")) - set(" ".join(self.out).split(" / "))
                if not event.endswith(" stopped")}


class Failure(Case):
    """A script of `failures.py`, with the result that its rule gives."""

    def __init__(self, key):
        script, *others = failures.files(*key).items()
        self.file, self.path = Path("; ".join(key)), [("failure", failures.start(key[0]))]
        self.text = "".join([script[1], *(f"### FILE {name}\n{text}" for name, text in others)])
        self.recorded = False
        self.status, words = failures.right(*key)
        self.out = " ".join(words).split()


def name(m):
    if isinstance(m, Failure):
        return f"failures/{m.file}"
    return f"{'effects' if isinstance(m, Effect) else 'cases'}/{m.file.name}" if isinstance(m, Case) else sets.name(m)


def cases():
    for file in sorted((HERE / "cases").glob("*.xsh")):
        yield Case(file)


def left_behind():
    right = dict(line.split(" | ", 1) for line in (HERE / "effects.txt").read_text().splitlines())
    for title, *script in effects.scripts():
        yield Effect(title, *script, right.pop(title))
    if right:
        raise ValueError(f"effects.txt has scripts that effects.py doesn't: {', '.join(right)}")


def moved_up():
    for key in failures.keys():
        yield Failure(key)


def changes():
    """`changed.txt`: by name, the scripts that XSH at the compatibility target ends in another way than the model."""
    lines = (HERE / "changed.txt").read_text().splitlines()
    return {script: right for script, right in (line.split(" | ") for line in lines if line and not line.startswith("#"))}


def changed(m, by_name):
    """The machine with the status and the words of `changed.txt`."""
    if right := by_name.get(name(m)):
        status, words = right.split(" ", 1)
        m.status, m.lost = int(status), False
        setattr(m, "out" if isinstance(m, Case) else "printed", words[1:-1].split())
    return m


def record(options):
    """Writes `effects.txt` from what XSH does, if it does the same ten times, and `changed.txt` in the same way.

    A script that differs from the model but comes to different ends keeps the line that it has, or is named."""
    with tempfile.TemporaryDirectory(prefix="zxsh-endings-") as scratch, \
            concurrent.futures.ThreadPoolExecutor(options.jobs) as pool:
        def ten(script):
            seen = {effects.run(options.tool, *script[1:], Path(scratch) / f"{number} {script[0]}")[:2]
                    for number in range(10)}
            if len(seen) != 1 or None in dict(seen):
                raise ValueError(f"{script[0]} comes to different ends: {seen}")
            return f"{script[0]} | {' | '.join(map(str, *seen))}\n"

        (HERE / "effects.txt").write_text("".join(list(pool.map(ten, effects.scripts()))))
        before, numbers = changes(), itertools.count()

        def other(m):
            """The line of a script that XSH ends in another way than the model."""
            seen = set()
            for _ in range(10):
                directory = Path(scratch) / f"script {next(numbers)}"
                status, words, errors = once(options, m, directory)
                shutil.rmtree(directory)
                if difference(m, status, words, errors, xsh=True) == REFUSED or \
                        not seen and difference(m, status, words, errors, xsh=True) is None:
                    return ""
                seen.add(result(status, words))
            if len(seen) == 1:
                return f"{name(m)} | {seen.pop()}\n"
            print(f"comes to different ends, {' or '.join(sorted(seen))}: {name(m)}", flush=True)
            return f"{name(m)} | {before[name(m)]}\n" if name(m) in before else ""

        comment = "".join(line for line in (HERE / "changed.txt").read_text().splitlines(True) if line.startswith("#"))
        lines = pool.map(other, itertools.chain(cases(), moved_up(), sets.small()))
        (HERE / "changed.txt").write_text(comment + "".join(lines))


def named(script):
    if script.startswith("failures/"):
        return Failure(script.removeprefix("failures/").split("; "))
    for kind in (cases, left_behind):
        if script.startswith(("cases/", "effects/")):
            for m in kind():
                if name(m) == script:
                    return m
    return sets.named(script)


def result(status, words):
    return f"{status} [{' '.join(words)}]"


def known():
    """`known.txt`: by source, each script that zxsh is known to refuse or to end in another way, and what it does.

    With them the sources of those that are right at times."""
    listed, sometimes = {}, set()
    by_name = changes()
    for line in (HERE / "known.txt").read_text().splitlines():
        if line and not line.startswith("#"):
            script, right, here = line.removesuffix(" or right").split(" | ")
            m = changed(named(script), by_name)
            left_out = set(m.out) - set(here.split("[")[-1].rstrip("]").split())
            wrong = here.startswith("zxsh 0") and (expected(m) != 0 or left_out)
            wrong = wrong or isinstance(m, Effect) and "[" in here and m.more(here.split("[")[1].rstrip("]").split())
            if right != f"right {result(expected(m), m.out)}" or wrong or "never" in here:
                raise ValueError(f"known.txt can't list this: {line}")
            listed[m.source()] = REFUSED if here == "zxsh refuses" else here.removeprefix("zxsh ")
            if line.endswith(" or right"):
                sometimes.add(m.source())
    return listed, sometimes


def grouped(found):
    """Puts each difference under the shortest one of its kind whose events it contains."""
    groups = []
    for difference in sorted(found, key=lambda difference: len(difference[0].path)):
        for group in groups:
            rest = iter(difference[0].path)
            if group[0][1] == difference[1] and all(event in rest for event in group[0][0].path):
                group.append(difference)
                break
        else:
            groups.append([difference])
    return sorted(groups, key=lambda group: (group[0][1] != WRONG, group[0][1] != GOES_ON, group[0][1], -len(group)))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("tool", type=os.path.abspath)
    parser.add_argument("--xsh", action="store_true", help="the tool is XSH itself")
    which = parser.add_mutually_exclusive_group()
    which.add_argument("--full", action="store_true")
    which.add_argument("--set", metavar="NAME", choices=[*sets.SETS, "shapes", "spellings", "leftovers", "module", "effects", "failures"],
                       help="one set of --full")
    which.add_argument("--random", metavar="SEED", type=int, help="random scripts, the same for the same seed")
    parser.add_argument("--exit", action="store_true", help='`exit 0`, not `print "never"`, where XSH never comes')
    parser.add_argument("--count", type=int, default=5000, help="how many of them")
    which.add_argument("--path")
    parser.add_argument("--jobs", type=int, default=4 * (os.cpu_count() or 1), help="scripts at once; most of them wait")
    parser.add_argument("--record", action="store_true", help="with --xsh: write effects.txt and changed.txt")
    parser.add_argument("--times", type=int, default=1, help="run each script so many times")
    options = parser.parse_args()
    if options.record:
        return record(options) if options.xsh else parser.error("--record needs --xsh")

    if options.path:
        m = changed(named(options.path), changes())
        with tempfile.TemporaryDirectory() as scratch:
            status, words, errors = once(options, m, Path(scratch) / "one")
        print(m.source("exit 0") if options.exit and not isinstance(m, Case) else m.source(),
              f"right: {expected(m)} {' '.join(m.out)}", f"tool:  {status} {' '.join(words)}", errors, sep="\n")
        return difference(m, status, words, errors, options.xsh) not in (None, REFUSED)

    small = not (options.xsh or options.full or options.set) and options.random is None
    (listed, chance), met, sometimes = ({}, ()) if options.xsh else known(), set(), []
    start, counts, refusals, found = time.monotonic(), collections.Counter(), collections.Counter(), []
    if options.random is not None:
        machines = sets.random_machines(options.random, options.count)
    elif options.set == "effects":
        machines = left_behind()
    elif options.set == "failures":
        machines = moved_up()
    elif options.set:
        machines = sets.machines([options.set])
    else:
        machines = itertools.chain(cases(), left_behind(), moved_up(), sets.machines() if options.full else sets.small())
    by_name = changes()
    machines = (changed(m, by_name) for m in machines for _ in range(options.times))
    for m, kind, status, words, errors, runs in check(options, machines, listed):
        counts.update(["scripts", kind, "signal" if m.recorded else "quiet"])
        if status == 0 and not isinstance(m, Case):
            counts["way", m.table[1]] += 1
        if kind == REFUSED:
            refusals[refusal(errors, options.xsh)] += 1
        here = listed.get(m.source())
        met.add(m.source())
        if small and (here == REFUSED) != (kind == REFUSED) or here and kind is None and m.source() not in chance:
            print(f"known.txt is out of date, this is now {kind or 'right'}: {name(m)}", flush=True)
            counts["stale"] += 1
        if kind not in (None, REFUSED, KNOWN):
            found.append((m, kind, status, words))
            if kind == HANGS:
                print(f"hangs, after {result(status, words)}: {name(m)}\n{errors}", flush=True)
            elif len(found) <= 20:
                print(f"{kind}: {name(m)}", flush=True)
        elif runs[0][0] != kind:
            print(f"only at first, {runs[0][0]}, {result(*runs[0][1:3])}: {name(m)}", flush=True)
        if kind != WRONG and any(run[0] == WRONG for run in runs):
            sometimes.append(name(m))
        if counts[HANGS] == TOO_MANY:
            print("too many scripts hang, the rest is left out", flush=True)
            break
    if small and (absent := listed.keys() - met):
        print(f"known.txt has {len(absent)} scripts that aren't in the small set", flush=True)
        counts["stale"] += 1
    for group in grouped(found):
        m, kind, status, words = group[0]
        print(f"\n{kind}, {len(group)} scripts, the shortest: {name(m)}\n"
              f"    right is {expected(m)} [{' '.join(m.out)}], here {status} [{' '.join(words)}]")
    print("", *(f"refused {number}: {message}" for message, number in refusals.most_common()), sep="\n")
    print(f"{counts['scripts']} scripts, {counts['signal']} of them with a signal, in {time.monotonic() - start:.0f} s: "
          f"{counts[HANGS]} hang, {len(found) - counts[HANGS]} differ, {counts[WRONG]} report success where XSH can't, {counts[GOES_ON]} go on where XSH stops, "
          f"{counts[REFUSED]} refused, {counts[KNOWN]} known")
    print("0 comes from " + ", ".join(f"{what} {counts['way', way]}" for way, what in WAYS.items()))
    if sometimes:
        print(f"{len(sometimes)} more did so in some runs: {', '.join(sometimes)}")
    if sometimes and not options.xsh:  # XSH itself does that once in many thousand scripts
        return True
    return bool(found) or counts["stale"] > 0 or not counts["scripts"]


if __name__ == "__main__":
    sys.exit(main())
