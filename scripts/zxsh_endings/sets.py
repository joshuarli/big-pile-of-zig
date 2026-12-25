"""The systematic sets. Each walks every state it can reach within its limits, and crosses each with every event."""
import hashlib
import itertools
from pathlib import Path
import random

from explore import CORE, EXTRA, JOBS, LIMITS, LOCKS, LOOPS, MIDST, MORE, NATIVE, SLOW, WAITS, allowed, complete, walk
from lifecycle import Machine
from spellings import CALLS, SCOPES, STATEMENTS

CONFIGS = [dict(main=main, hook=hook) for main in (False, True) for hook in (False, True)]
GUARDED = [dict(config, guard=True) for config in CONFIGS]
# With jobs a hook's statements can't be events, since the job goes on while it runs.
JOB_CONFIGS = [dict(main=main, hook=hook) for main in (False, True)
               for hook in (False, ("end",), ("exit", 0), ("exit", 7), ("fail",))]
GUARDED_JOBS = [dict(config, guard=True) for config in JOB_CONFIGS]
# HUP has a status of its own, and without a hook it isn't caught at all.
OTHER_HOOKS = [dict(main=main, hook=True, signal=signal) for main in (False, True) for signal in ("HUP", "INT")]
FEW = [("signal",), ("proc",), ("block",), ("try",), ("defer",), ("errdefer",), ("fail",), ("fault",), ("exit", 0),
         ("return",), ("end",)]
LATE = [("signal",), ("defer",), ("end",), ("exit", 5), ("fail",)]
JOB = [("run", 0), ("run", 1), ("block",), ("defer",), ("errdefer",), ("fail",), ("exit", 0), ("end",), *JOBS]
KINDS = {"block": [("block",)], "proc": [("proc",), ("return",)], "try": [("try",)], "retry": [("retry",)],
         "within": [("within", 300), ("sleep", 400, 0)], "for": [("for",), ("break",)], "lines": [("lines",)],
         "producer": [("producer",), ("body",), ("break",)]}

# name: (events, length of a path, open scopes, actions in a scope)
SETS = {
    "core": (CORE + MORE, 4, 2, 2),        # the basic statements
    "all": (CORE + MORE + WAITS + MIDST + NATIVE + LOOPS + LIMITS + LOCKS, 3, 2, 2),
    "hooks": (CORE + MORE, 3, 2, 1),       # a hook for another signal than TERM
    "deep": (FEW, 5, 2, 1),              # few statements, longer paths
    "jobs": (JOB, 5, 1, 1),                # what one job of a parallel map does, on its own thread and on the script's
    "late job": ([("defer",), ("try",), ("end",), ("fail",), ("exit", 5), ("run", 1), ("pipe", 1), *JOBS], 6, 1, 1),
    "late hook": ([("defer",), ("end",), ("exit", 0), ("within", 200), ("run", 1), ("pipe", 1), ("ask", 1),
                   ("job", 1), ("sleep", 400, 0), ("signal", "INT")], 6, 1, 1),  # the time runs out during the hook
    "late limit": ([("defer",), ("try",), ("end",), ("exit", 0), ("within", 200, "bare"), ("run", 1), ("ask", 1),
                    ("sleep", 400, 0), ("fail",)], 6, 1, 1),  # a `within` as a statement
    "two waits": ([("defer",), ("end",), ("exit", 0), ("run", 1), ("ask", 1), ("block",), ("proc",), ("try",), ("retry",),
                   ("for",), ("producer",), ("body",), ("within", 1000)], 5, 1, 1),  # commands that signals end
    "waits": ([("defer",), ("end",), ("exit", 5), ("fail",), ("pipe", 1), ("status", 1), ("drop", 1), ("text", 1), ("if_err", 1),
               ("retry", 300, 100), ("block",), ("proc",), ("try",), ("for",), ("producer",), ("body",)], 5, 1, 1),
    "slow": ([("defer",), ("errdefer",), ("end",), ("fail",), ("within", 200), ("block",), ("proc",), ("try",),
              ("producer",), ("body",), *SLOW], 6, 1, 1),  # commands that only a time limit ends
    **{f"late {kind}": (LATE + events, 7, 1, 1) for kind, events in KINDS.items()},  # signals in nested cleanup
}


# The set "module" has these in a function of a module that the script loads: called by the script, in the hook, and in
# the last cleanup.
MODULE = [("signal",), ("run", 1), ("pipe", 1), ("sleep", 300, 100), ("proc",), ("try",), ("defer",), ("errdefer",),
          ("fail",), ("exit", 0), ("exit", 5), ("end",)]
IN_MODULE = [[("proc", "module")], [("signal",), ("proc", "module")], [("defer", "silent"), ("exit", 0), ("proc", "module")]]


def spelled():
    """An event for each other way to write a statement."""
    first = {"exit": (5,), "sleep": (300, 100), "accept": (300, 100), "stdin": (9000, 100),
             **dict.fromkeys(("job", "run", "text", "if_err", "status", "hold", "piped", "wait", "ask", "pipe"), (1,))}
    tables = {"proc": CALLS, **SCOPES, **STATEMENTS}
    return [(op, *first.get(op, ()), word) for op, words in tables.items() for word in words]


def shapes():
    """Longer paths, each with one place for every kind of scope and one for every way to end it: what a jump does whose
    cleanup fails, what a stream does that its loop left, and where a time limit is noticed that ran out in cleanup."""
    for jump, scope in (("exit 0", "block"), ("break", "for"), ("break", "loop"), ("break", "lines"), ("continue", "for"),
                        ("return", "proc"), ("return", "proc; for")):
        for inner in ("block", "try", "retry", "within 1000"):
            for end in ("fail", "fault", "exit 0", "signal"):
                yield f"{scope}; errdefer; {inner}; defer; {jump}; {end}"
                yield f"{scope}; {inner}; block; defer; {jump}; {end}"
                yield f"try; {scope}; {inner}; errdefer; block; defer; {jump}; {end}"
    # The same out of two of them, whose own `Err` a `?` may pass on. An `Err` that a `?` finds and a failed command
    # take different ways through an interpreter.
    inside = ("block", "try", "try raise", "retry", "retry raise", "within 1000", "within 1000 raise")
    for jump, scope in (("exit 0", "block"), ("exit 5", "block"), ("break", "for"), ("break", "loop"), ("continue", "for"),
                        ("return", "proc"), ("return_err", "proc"), ("return", "proc; for")):
        for outer, inner in itertools.product(("", *inside), inside):
            if inner == "within 1000 raise" and jump.startswith("exit") and outer.startswith(("try", "retry")):
                continue  # XSH at the target can't compile it
            for end in ("end", "fail", "fail run", "fault", "exit 0", "signal"):
                around = f"{scope}; {outer}" if outer else scope
                yield f"{around}; {inner}; defer; {jump}; {end}"
                yield f"{around}; defer; {inner}; {jump}; {end}"
    for way in ("break", "return", "return_err", "fail", "fault", "exit 0", "exit 5", "signal"):
        for end in ("end", "fail", "fault", "exit 0", "exit 5", "signal"):
            for action in ("defer", "errdefer", "errdefer; defer"):
                yield f"proc; errdefer; producer; {action}; body; {way}; {end}"
                yield f"try; producer; {action}; body; {way}; {end}"
    for way in ("end", "return", "return_err", "break", "fail", "fault", "exit 0", "exit 5"):
        for scope in ("block", "proc", "try; proc", "block; proc", "retry; proc", "errdefer; proc", "proc; proc", "for", "for; block",
                      "proc; block", "try; block", "producer", "producer; body", "producer; errdefer; body",
                      "producer; body; block", "proc; producer; body", "lines", "within 1000"):
            for end in ("end", "fail", "fault", "exit 5"):
                yield f"within 300; {scope}; defer; {way}; sleep 400 0; {end}"
        yield f"defer; within 300; sleep 250 100; sleep 400 0; {way}"
    for way in ("end", "return", "return_err"):
        for scope in ("", "proc; ", "try; proc; "):
            for action in ("defer", "errdefer", "errdefer; defer"):
                for end in ("end", "fail"):
                    yield f"{scope}{action}; block; defer; {way}; signal; {end}"


def leftovers():
    """A statement that leaves the model as it was, and then what ends the script. The walks over states never go on
    after such a statement, but an interpreter may keep something of it, such as the value of a call."""
    places = ("", "proc", "proc module", "block", "try", "for", "within 1000", "retry", "producer", "producer; body",
              "job 1", "job 1 bare", "job 1; proc module", "job 2",  # and in deferred actions:
              "defer; end", "defer silent; end", "defer silent; exit 0", "defer; end; proc module",
              "defer silent; exit 0; proc module", "errdefer; fail", "proc; defer; end", "proc module; defer; end",
              "job 1; defer; end", "job 2; defer silent; end", "signal", "signal; proc")  # the last two are in the hook
    whole = ("print", "call", *(f"call {word}" for word in STATEMENTS["call"]), "proc; end", "proc; return",
             "proc let; end", "proc statement; end", "proc; run 0; end", "block; end", "for; end", "for; break",
             "loop; end", "try; end; tell", "try; fail; tell", "try; proc; fail; tell", "within 1000; end; tell",
             "within 1000; call; end; tell", "retry; end", "producer; end", "producer; body; end; end",
             "block; defer; end; end", "job 1; end", "job 1 bare; end", "job 1; call; end", "job 2; end",
             "job 2; call; end", "run 0", "pipe 0; tell", "wait 0; tell", "text 0", "status 0", "drop 0", "ask 0",
             "if_err 0", "look 0; end", "hold 0", "lock 0", "spawn", "tell")
    ways = ("end", "fail", "exit 0", "exit 5", "signal", "signal INT", "run 1", "pipe 1", "pipe 1; tell", "sleep 300 100",
            "hold 1")
    other = []
    for op, *args, word in spelled():
        if op not in ("call", "exit", "return", "fail", "fault", "sleep", "accept", "stdin"):
            args = [0 if op in STATEMENTS else 1] * len(args)
            other.append(" ".join(map(str, (op, *args, word))) + "; end" * (op in SCOPES or op == "proc"))
    few = ("", "proc", "proc module", "job 1", "job 1 bare", "job 2", "defer; end", "signal")
    for crossed in ((places, whole, ways), (few, other, ("signal", "run 1", "sleep 300 100"))):
        for events_in_order in itertools.product(*crossed):
            yield "; ".join(filter(None, events_in_order))


def follow(config, path):
    """The machine after these events, or None if one of them may not stand there."""
    m = Machine(**config)
    for event in path:
        if m.status is not None or not allowed(m, event, 6, 3):
            return None
        m.step(event)
    return m


def events(text):
    """The path that a line like `defer; exit 5; signal INT` names."""
    return [tuple(int(word) if word.isdigit() else word for word in event.split()) for event in text.split(";")]


def configs(chosen):
    """The basic set is plain. The others have the `defer` that turns a lost stop into a success."""
    if chosen == "core":
        return CONFIGS
    if chosen == "hooks":
        return OTHER_HOOKS
    if chosen in ("jobs", "late job", "waits"):
        return GUARDED_JOBS
    wanted = {"late hook": True, "slow": False}  # the others have both
    return [config for config in GUARDED if config["hook"] == wanted.get(chosen, config["hook"])]


def paths(chosen):
    """Yields a configuration, a path and the machine after it."""
    if chosen in ("shapes", "leftovers"):
        for shape in shapes() if chosen == "shapes" else leftovers():
            for config in GUARDED_JOBS if chosen == "leftovers" and "job 2" in shape else GUARDED:
                if m := follow(config, events(shape)):  # a `break` without a loop, say, makes no script
                    yield config, events(shape), m
    elif chosen == "module":
        for config, begin in itertools.product([*GUARDED, *(c for c in GUARDED_JOBS if c not in GUARDED)], IN_MODULE):
            if begin[0] != ("signal",) or config["hook"] is True:  # else the function isn't in the hook
                for path, m in walk(config, 4, 2, 1, MODULE, begin):
                    yield config, path, m
    elif chosen == "spellings":
        for event in spelled():
            around = [("proc",)] if event[0] == "return" else [("run", 1), ("pipe", 1)]
            # XSH at the target can't compile a `ctx` as a statement of a function.
            for config in [config for config in GUARDED if event != ("block", "ctx") or not config["main"]]:
                for path, m in walk(config, 4, 2, 1, [event, ("defer",), ("end",), ("fail",), ("signal",), *around]):
                    if event in path:
                        yield config, path, m
    else:
        among, depth, scopes, actions = SETS[chosen]
        for config in configs(chosen):
            for path, m in walk(config, depth, scopes, actions, among):
                yield config, path, m


def machines(names=(*SETS, "shapes", "spellings", "leftovers", "module")):
    """The finished machines of the sets, each script once."""
    seen = set()
    for one in names:
        for config, path, m in paths(one):
            complete(m)
            key = hashlib.sha1(m.source().encode()).digest()
            if key not in seen and not m.tight:
                seen.add(key)
                m.path, m.set = path, one
                yield m


def random_machines(seed, count):
    """The same `count` scripts of 4 to 12 random events for the same seed, and of one group of statements each."""
    chance, seen = random.Random(seed), set()
    other = [event for event in spelled() if event != ("block", "ctx")]
    groups = [CORE, CORE + MORE, WAITS, MIDST, NATIVE, LOOPS, LIMITS + SLOW, LOCKS, JOBS, other, other]
    while count > 0:
        jobs, group = chance.random() < 0.15, chance.choice(groups)
        hook = chance.choice((False, True) if group is not JOBS and not jobs else [c["hook"] for c in JOB_CONFIGS])
        among = CORE + EXTRA + group + JOBS * jobs
        config = dict(main=chance.random() < 0.5, hook=hook, guard=chance.random() < 0.5,
                      signal=chance.choice(("TERM", "INT", "HUP")) if hook else "TERM")
        m, path = Machine(**config), []
        for _ in range(chance.randint(4, 12)):
            events_here = [event for event in among if m.status is None and allowed(m, event, 4, 3)]
            if not events_here:
                break
            path.append(chance.choice(events_here))
            m.step(path[-1])
        complete(m)
        if len(path) > 3 and not m.tight and m.source() not in seen:
            seen.add(m.source())
            m.path, m.set, count = path, "random", count - 1
            yield m


def small():
    """What every pull request runs: `small.txt`, a few scripts that tell the model from the wrong ones that `plant.py`
    makes of it, `regressions.txt`, and some of the sets "leftovers" and "module"."""
    seen = set()
    for file in ("small.txt", "regressions.txt", "leftovers.txt", "module.txt"):
        for line in (Path(__file__).parent / file).read_text().splitlines():
            if line and not line.startswith("#") and (m := named(line)).source() not in seen:
                seen.add(m.source())
                yield m


def name(m):
    """A machine in one line. `named` makes it again."""
    hook = "no hook" if not m.has_hook else "hook" if m.has_hook is True else " ".join(["hook", *map(str, m.has_hook)])
    place = ("top" if m.main_lines is None else "main") + " guarded" * m.guard
    return "; ".join([place, hook, m.signal, *(" ".join(map(str, event)) for event in m.path)])


def named(line):
    place, hook, signal, path = line.split("; ", 3)
    hook = {"no hook": False, "hook": True}.get(hook) if hook in ("no hook", "hook") else events(hook)[0][1:]
    place, *guard = place.split()
    m = follow(dict(main=place == "main", hook=hook, signal=signal, guard=bool(guard)), events(path))
    if m is None or complete(m).tight:
        raise ValueError(f"no such script, or a run of it depends on chance: {line}")
    m.path = events(path)
    return m
