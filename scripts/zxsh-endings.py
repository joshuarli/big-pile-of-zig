"""Does zxsh end scripts as XSH does?

Runs scripts that the model in `zxsh_endings/lifecycle.py` writes, and compares what they print and their exit status
with the model's. `docs/zxsh-endings.md` has the rules, and how the model was checked against XSH.

    python3 -I scripts/zxsh-endings.py ZXSH                 the small set, what was wrong before, and `cases`
    python3 -I scripts/zxsh-endings.py ZXSH --random 7      5,000 random scripts, the same for the same seed
    python3 -I scripts/zxsh-endings.py ZXSH --full          every set, about 257,000 scripts
    python3 -I scripts/zxsh-endings.py XSH --xsh --full     the model itself, against XSH at the compatibility target
    python3 -I scripts/zxsh-endings.py ZXSH --path 'top; hook; TERM; signal; defer; end; fail'     one script, shown

Exit status 1 if anything differs. In the small set zxsh may refuse only what `GAPS` lists, elsewhere anything that
it doesn't support. Refused scripts are counted.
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

import sets  # noqa: E402
from lifecycle import STOPPED  # noqa: E402

LIMIT = 20  # seconds for one script
HANGS = 20  # and no more after this many that took longer
WRONG = "success where XSH can't"
REFUSED = "refused"
# What zxsh may refuse in the small set: the message, the statement in which it may refuse, and the statements that it may refuse there.
GAPS = {"err[zxsh.unsupported]: retry in this context is not supported":
        ([("defer",), ("errdefer",)], ("retry",)),
        "err[zxsh.unsupported]: control transfer in a multi-worker par-map callback is not supported":
        ([("job", 1), ("job", 2)], ("exit", "return", "return_err", "break", "continue")),
        "err[zxsh.unsupported]: external effects or nested workers in a multi-worker par-map callback":
        ([("job", 1), ("job", 2)], ("lines",))}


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
    start = 'cd "$1" && exec "$2" script.xsh </dev/null >out 2>err'
    child = os.posix_spawn("/bin/sh", ["sh", "-c", start, "sh", str(directory), tool],
                           {"PATH": "/usr/bin:/bin", "HOME": str(directory)}, setsid=True,
                           setsigdef=[signal.SIGHUP, signal.SIGINT, signal.SIGTERM, signal.SIGPIPE, signal.SIGXFSZ])
    end = time.monotonic() + LIMIT
    while (done := os.waitpid(child, os.WNOHANG)) == (0, 0):
        if time.monotonic() > end:
            os.killpg(child, signal.SIGKILL)
            os.waitpid(child, 0)
            break
        time.sleep(0.002)
    out, errors = ((directory / name).read_text(errors="replace") for name in ("out", "err"))
    return os.waitstatus_to_exitcode(done[1]) if done[0] else None, out.split(), errors


def refusal(errors):
    """The first line of what zxsh says about a script that it doesn't support."""
    return next((line for line in errors.splitlines() if line.startswith("err[zxsh.unsupported]")), None)


def may_refuse(m, errors, options):
    if options.full or options.random is not None:  # any clear refusal, and `main` prints which there were
        return refusal(errors) is not None
    for message, (around, refused) in GAPS.items():
        if message in errors:
            starts = [m.path.index(event) for event in around if event in m.path]
            return bool(starts) and any(event[0] in refused for event in m.path[min(starts):])
    return False


def expected(m, xsh):
    """The status. XSH's own slip gives 0 after a stop, and zxsh gives 3 there: `docs/zxsh-endings.md`, section 9."""
    return STOPPED if m.lost and not xsh else m.status


def difference(m, status, words, errors, options):
    """What is wrong with a run of the model's script, or None."""
    if status == 2 and may_refuse(m, errors, options):
        return REFUSED
    right = expected(m, options.xsh)
    if isinstance(m, Case):
        same = sorted(words) == m.out
    elif ("job", 2) in m.path:  # what the job's commands write and what the script prints come in no fixed order
        apart = [[w for w in ws if (w[0] in "rqw") == command] for ws in (words, m.out) for command in (True, False)]
        same = apart[:2] == apart[2:]
    else:
        same = words == m.out
    if status == right and same:
        return None
    if status is None:
        return "hangs"
    if status == 0 != right:
        return WRONG
    return "status" if status != right else "output"


def check(options, machines):
    """Yields each machine with its difference, status, words and errors, and the same of its first run.

    A script that differs runs twice more, since a busy machine can stretch a wait: only the third time counts."""
    with tempfile.TemporaryDirectory(prefix="zxsh-endings-") as scratch, \
            concurrent.futures.ThreadPoolExecutor(options.jobs) as pool:
        numbers = itertools.count()

        def go(m):
            results = []
            for _ in range(3):
                directory = Path(scratch) / str(next(numbers))
                status, words, errors = run(options.tool, m.source(), directory)
                shutil.rmtree(directory)
                results.append((difference(m, status, words, errors, options), status, words, errors))
                if results[-1][0] in (None, REFUSED, "hangs"):
                    break
            return m, *results[-1], results[0]

        try:
            while chunk := list(itertools.islice(machines, 1000)):
                yield from pool.map(go, chunk)
        finally:
            pool.shutdown(cancel_futures=True)  # if the caller has seen enough


class Case:
    """A program that the model can't write. Its first line has the right status and the words that it prints, sorted."""
    lost = False

    def __init__(self, file):
        self.file, self.path = file, [("case", file.stem)]
        self.text = file.read_text()
        status, lines = self.text.split("\n", 1)[0].removeprefix("# ").split(" ", 1)
        self.recorded = "kill" in self.text
        self.status, self.out = int(status), lines[1:-1].split("|") if lines != "[]" else []

    def source(self):
        return self.text


def name(m):
    return f"cases/{m.file.name}" if isinstance(m, Case) else sets.name(m)


def cases():
    for file in sorted((HERE / "cases").glob("*.xsh")):
        yield Case(file)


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
    return sorted(groups, key=lambda group: (group[0][1] != WRONG, group[0][1], -len(group)))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("tool", type=os.path.abspath)
    parser.add_argument("--xsh", action="store_true", help="the tool is XSH itself")
    which = parser.add_mutually_exclusive_group()
    which.add_argument("--full", action="store_true")
    which.add_argument("--random", metavar="SEED", type=int, help="random scripts, the same for the same seed")
    parser.add_argument("--count", type=int, default=5000, help="how many of them")
    which.add_argument("--path")
    parser.add_argument("--jobs", type=int, default=4 * (os.cpu_count() or 1), help="scripts at once; most of them wait")
    options = parser.parse_args()

    if options.path:
        m = sets.named(options.path)
        with tempfile.TemporaryDirectory() as scratch:
            status, words, errors = run(options.tool, m.source(), Path(scratch) / "one")
        print(m.source(), f"right: {expected(m, options.xsh)} {' '.join(m.out)}", f"tool:  {status} {' '.join(words)}", errors, sep="\n")
        return difference(m, status, words, errors, options) not in (None, REFUSED)

    start, counts, refusals, found = time.monotonic(), collections.Counter(), collections.Counter(), []
    if options.random is not None:
        machines = sets.random_machines(options.random, options.count)
    else:
        machines = itertools.chain(cases(), sets.machines() if options.full else sets.small())
    for m, kind, status, words, errors, first in check(options, machines):
        counts.update(["scripts", kind, "signal" if m.recorded else "quiet"])
        if kind == REFUSED:
            refusals[refusal(errors)] += 1
        if kind not in (None, REFUSED):
            found.append((m, kind, status, words))
            if len(found) <= 20:
                print(f"{kind}: {name(m)}", flush=True)
        elif first[0] != kind:
            print(f"only at first, {first[0]}, {first[1]} [{' '.join(first[2])}]: {name(m)}", flush=True)
        if counts["hangs"] == HANGS:
            print("too many scripts hang, the rest is left out", flush=True)
            break
    for group in grouped(found):
        m, kind, status, words = group[0]
        print(f"\n{kind}, {len(group)} scripts, the shortest: {name(m)}\n"
              f"    right is {expected(m, options.xsh)} [{' '.join(m.out)}], here {status} [{' '.join(words)}]")
    print("", *(f"refused {number}: {message}" for message, number in refusals.most_common()), sep="\n")
    print(f"{counts['scripts']} scripts, {counts['signal']} of them with a signal, in {time.monotonic() - start:.0f} s: "
          f"{len(found)} differ, {counts[WRONG]} report success where XSH can't, {counts[REFUSED]} refused")
    return bool(found) or not counts["scripts"]


if __name__ == "__main__":
    sys.exit(main())
