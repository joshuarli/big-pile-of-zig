"""Paths through the model: which events may stand where, and walks over the states."""
import collections
import copy

from lifecycle import COMMANDS, OPENS, SLEEPS, TARGETS, Machine

CORE = [("print",), ("signal",), ("run", 0), ("run", 1), ("proc",), ("block",), ("try",), ("defer",), ("errdefer",),
        ("fail",), ("fault",), ("exit", 0), ("exit", 5), ("return",), ("end",)]
MORE = [("run", 2), ("signal", "INT"), ("return_err",), ("value", 7), ("value", 300)]
WAITS = [("pipe", 0), ("pipe", 1), ("wait", 0), ("wait", 1), ("wait", 2), ("spawn",)]
# Not in the walks: a call and a silent action don't change the state, and what a statement gave isn't part of it.
EXTRA = [("call",), ("tell",), ("defer", "silent")]
JOBS = [("job", 1), ("job", 2)]
# A wait in the middle of an expression, and waits for something other than a command.
MIDST = [(op, signals) for op in ("ask", "look", "if_err", "text", "status", "drop", "piped") for signals in (0, 1, 2)]
SLOW = [(op, 0, 300) for op in ("run", "ask", "text", "status", "drop", "piped")]
NATIVE = [("accept", 200, 0), ("accept", 200, 100), ("stdin", 9000, 100), ("hold", 0), ("hold", 1), ("hold", 2)]
LOCKS = [("lock", 0), ("lock", 1)]
LOOPS = [("for",), ("loop",), ("lines",), ("producer",), ("body",), ("break",), ("continue",)]
LIMITS = [("within", 300), ("within", 300, "bare"), ("within", 1000), ("sleep", 20, 0), ("sleep", 400, 0),
          ("sleep", 250, 100), ("retry",), ("retry", 300, 100)]


def allowed(m, event, scopes, actions):
    """Whether the statement may stand here, and stays within the limits."""
    if m.job:
        return event[0] not in ("job", "value", "signal", "stdin") and allowed(m.job, event, scopes, actions)
    op, kinds = event[0], [scope.kind for scope in m.stack]
    top = m.stack[-1]
    if op in ("loop", "lines", "break", "continue"):  # a hook's own text can't hold these
        text = [k for k, inner in zip(kinds, [*kinds[1:], None])
                if k in ("hook", "proc", "main", "script", "job") or k == "producer" and inner != "body"]
        if text[-1] == "hook":
            return False
    if op == "tell":
        return None not in (top.last, top.told)
    if op == "job":
        return (event[1] == 1 or "within" not in kinds) and "job" not in kinds and "item" not in kinds
    if op == "value":
        return top.kind == "script"
    if op == "body":
        return top.kind == "producer" and not top.again
    if op == "within":
        function = max(at for at, kind in enumerate(kinds) if kind in ("script", "job", "hook", "main", "proc", "producer"))
        if "bare" in event and kinds[function] in ("main", "proc", "producer") and {"try", "retry"} & set(kinds[function:]):
            return False  # XSH at the target can't compile it
        return kinds.count("within") < 2
    if op == "retry" and len(event) > 2 and m.recorded == 2:
        return False
    if event == ("proc", "module") and any(s.loaded for s in m.stack):
        return False  # one module is enough
    if op in OPENS or op == "look" and (event[1] == 0 or m.recorded < 2 and not (event[1] == 2 and m.signal == "HUP")):
        return sum(k in OPENS and k != "within" for k in kinds) < scopes
    if op in ("defer", "errdefer"):
        return sum(rest is None for *_, rest in top.actions) < actions and kinds.count("action") < 2
    if op in ("return", "return_err", "break", "continue"):
        targets = [kind for kind in TARGETS[op.split("_")[0]] if kind != "producer"]
        if op == "continue":  # it would go round again
            targets = [kind for kind in targets if kind not in ("loop", "lines")]
        through = ["block", "try", "retry", "within"]
        if op.startswith("return"):
            through += ["for", "loop", "lines", "body", "producer"]
        inner = None
        for kind in reversed(kinds):
            if kind in targets:
                return True
            if kind not in through or kind == "producer" and inner != "body":
                return False
            inner = kind
        return False
    if op == "signal" or op in (*COMMANDS, "hold", "lock") and event[1] or op in SLEEPS and event[2]:
        return m.recorded < 2 and not (event[1:] == (2,) and m.signal == "HUP")  # which one comes first is chance
    return True


def complete(m):
    """Ends the open scopes. The status must be the one that the table of section 8 gives, too."""
    while m.status is None:
        m.step(("print",))
        if m.status is None:
            m.step(("end",))
    if m.table[0] != m.status:
        raise AssertionError(f"the model gives {m.status} and the table {m.table[0]}: {m.path}")
    return m


def walk(config, depth, scopes=2, actions=2, events=CORE, begin=()):
    """Breadth first over states: yields each new state's shortest path with one more event, and the
    machine after it. begin: the events that every path begins with."""
    start = Machine(**config)
    for event in begin:
        start.step(event)
    seen, queue = {start.key()}, collections.deque([(tuple(begin), start)])
    while queue:
        path, base = queue.popleft()
        for event in events:
            if not allowed(base, event, scopes, actions):
                continue
            m = copy.deepcopy(base)
            m.step(event)
            new = (*path, event)
            if m.status is None and len(new) - len(begin) < depth and m.key() not in seen:
                seen.add(m.key())
                queue.append((new, copy.deepcopy(m)))
            if not m.tight:
                yield new, m
