"""How an XSH script ends: explicit states, events and one transition function.

The state is what the runtime has recorded about stop signals, plus a stack of open scopes. An event is one
statement of the script, run where control is: in a body, in a deferred action that cleanup started, or in a
signal hook. `Machine.step(event)` moves the state, records what the script prints, and writes the statement
into the source at that place. So a list of events is both a path through the model and a real script.
`Machine.status` is the exit status once the script has ended.

XSH at the compatibility target is the authority, and `docs/zxsh-endings.md` has these rules in
words. Names in brackets are XSH's own, in `src/runtime/eval.rs`.
"""

import re
from collections import namedtuple

STOPPED = 3  # a failure, and a stop by INT or TERM
DEFAULT = {"TERM": 3, "INT": 3, "HUP": 129}  # how a handled signal ends the script [default_signal_status]
OTHER = {"TERM": "INT", "INT": "TERM", "HUP": "INT"}
MARGIN = 80  # milliseconds that a real run may be late

# What a scope is left with. None is the end of its body. Three more are tuples: ("exit", n) is `exit n`, or a stop
# with status n, ("timeout", depth) means that the time of the `within` at that depth ran out, and ("broken", jump,
# failure) is a jump whose cleanup failed: a new failure where the jump was going. ("closed", jump, failure) is the
# same once it has left a loop over a stream: there the failure has started already.
RETURN, BREAK, CONTINUE = JUMPS = ("return", "break", "continue")
RETURN_ERR = "return_err"  # `return Err(..)`: an error for `errdefer`, but no `try` catches it before the caller's
FAIL = "fail"      # an `Err` on its way out: the next `try` catches it
RAISED = "raised"  # the same from a cleanup or a stream; it differs only as the end of a hook
SWAPPED = "swapped"  # the same in place of an `exit`: a call that it leaves doesn't fail anew
ERRORS = (FAIL, RAISED, SWAPPED)
FOUND = "found"    # an `Err` that the `?` after the `try` finds
FAULT = "fault"    # a failure that no `try` catches: a runtime error, or a hook whose body failed

COMMANDS = ("run", "piped", "status", "drop", "text", "pipe", "wait", "ask", "look", "if_err")
COMMAND_NAMES = {"pipe": "q", "piped": "q", "status": "r", "drop": "r"}  # to tell what a command prints from `print`
QUIET = ("text", "ask", "look", "if_err")  # what these print isn't shown
SLEEPS = ("sleep", "accept", "stdin")
LOOPS = ("for", "loop", "lines")
BLOCKS = ("block", "try", "retry", "within", *LOOPS, "body", "item")  # scopes inside a function
OPENS = ("proc", "producer", *BLOCKS)
TARGETS = {RETURN: ("proc", "main"), BREAK: (*LOOPS, "body", "producer"), CONTINUE: (*LOOPS, "body")}

from spellings import CALLS, FUNCTIONS, SCOPES, STATEMENTS, VALUES

Step = namedtuple("Step", "op args name body", defaults=((), None, None))
END = Step("end")
MODULE = "loaded.xsh"


def is_exit(cause):
    return isinstance(cause, tuple) and cause[0] == "exit"


def is_timeout(cause):
    return isinstance(cause, tuple) and cause[0] == "timeout"


def is_broken(cause):
    return isinstance(cause, tuple) and cause[0] in ("broken", "closed")


def is_error(cause):
    """Whether a scope left this way runs its `errdefer` actions."""
    return cause is not None and cause not in JUMPS and cause != ("exit", 0)


def with_functions(lines):
    """The text of a file with those of FUNCTIONS that it calls."""
    text = "\n".join(lines) + "\n"
    for function, line in FUNCTIONS.items():  # each stands after those that use it
        if re.search(rf"\b{function}\(", text):
            text = f"{line}\n{text}"
    return text


def unfinished(lines):
    """Whether the script never gets to the end of a body. A `print "never"` stands there, to show it if it does."""
    last = lines[-1] if lines else None
    jump = isinstance(last, list) and last and re.match(r"exit |return |break$|continue$|\d+$", last[0])
    return last != [] and not jump


class Scope:
    """kind: script, main, action, hook, or one of OPENS. "lines" is a loop over a running command's output,
    "producer" a stream written in the script, and "body" the loop over it, open while the producer yields."""

    def __init__(self, kind, lines, deadline=None, then=None):
        self.kind, self.lines = kind, lines
        self.actions = []        # registered (only_on_error, name, lines, rest); the last one runs first
        self.cause = None        # what the scope is left with, once its actions run
        self.with_error = False  # whether `errdefer` actions are due
        self.failure = None      # the first failure of its actions
        self.failed = False      # cleanup failed in a scope inside it, on the way of an exit or a jump
        self.abandoned = False   # a producer that the loop over it left
        self.spawned = False     # it owns a running command
        self.again = False       # a `retry` on its second attempt, or a producer that has yielded
        self.deadline, self.delivered = deadline, False  # a `within`'s
        self.bare = False        # its `Err` is an error there, not a value: a `within` as a statement, or any with a `?`
        self.value = False       # its block is an expression
        self.then = then         # a hook's: the step that the signal interrupted
        self.loaded = False      # a function of the module that the script loads
        self.name = None         # of the variable that gets its value
        self.last = None         # the variable of the last statement here, if that can be asked for `Ok`
        self.told = None         # and whether it is one

    def key(self, now):
        limit = self.deadline and max(self.deadline - now, 0)
        op, args, *_ = self.then or END
        if op == "command":
            args = args[0]
        elif op in ("sleeping", "listening", "reading", "pausing"):
            args = (args[0] - now, *((at - now, signal) for at, signal in args[1]))
        return (self.kind, tuple((a[0], a[3]) for a in self.actions), self.cause, self.with_error, self.failure, self.failed,
                self.abandoned, self.spawned, self.again, self.bare, self.value, limit, self.delivered, op, args)


def by_table(left, cleanup, stop, value):
    """The status of a script, and by which of the only four ways it is 0.

    left: what left its body, or that of `main`: None, an exit or an error. cleanup: the same for the first of its own
    actions that didn't end well. stop: the status that a stop has stored, or None."""
    if left is not None and not is_exit(left):
        return STOPPED, None
    if left is not None:
        status = STOPPED if cleanup is not None and not is_exit(cleanup) and stop is None else left[1]
        return status, 1 if status == 0 else None
    if cleanup is not None:
        status = cleanup[1] if is_exit(cleanup) else STOPPED
        return status, 2 if status == 0 else None
    if stop is not None:
        return stop, 3 if stop == 0 else None
    return STOPPED if value > 255 else value, 4 if value == 0 else None


class World:
    """What a script and its jobs share."""

    def __init__(self):
        self.primary = None      # the first signal
        self.recorded = 0        # 0, 1 or 2 signals; the second one escalates
        self.now = 0             # milliseconds; only waits take time
        self.tight = False       # two things happen so close together that a real run may swap them
        self.names = 0
        self.second = None       # when a command would send another signal, if the hook takes that long


class Machine:
    """hook: False, True if its statements are events too, or the one event that is all of it.
    guard: the script starts with a `defer` and an `errdefer` that show whether its cleanup runs. The `defer` says
    `exit 0`, so a stop or a failure that gets lost is a success.
    A job of a parallel map is a machine of its own, and `script` is the one that waits for it."""

    def __init__(self, main=False, hook=False, signal="TERM", guard=False, script=None):
        self.signal, self.has_hook = signal, hook
        self.world = script.world if script else World()
        self.script = script
        self.earlier = self.world.recorded  # before a job began; the same state for XSH, but maybe not for zxsh
        self.job, self.gave_up = None, None  # the running job, and why the script no longer wants it
        self.abandoned, self.delivered = False, False  # a job's: the script gave it up, and this statement knows
        self.hook = "armed" if hook else "none"  # then running, then over
        self.handled = False     # a checkpoint acted on the signal [shutdown_complete]
        self.verdict = None      # the status that chose [shutdown_status]
        self.decided = False     # the script's success is settled [outcome_decided]
        self.value = 0           # the script's own last value
        self.status = None
        self.table = None        # the same as `by_table` has it, and the way to 0
        self.path = []
        self.lost = False        # XSH's own slip: a stop without a status, which reads as 0 at the top level
        self.printed = []
        self.top, self.hook_lines = [[]] if main else [], []  # beside a `main` nothing stands there
        self.main_lines = [] if main else None
        if isinstance(hook, tuple):
            self.write(self.hook_lines, hook[0], hook[1:], "h", [])
        self.stack = [Scope("job" if script else "script", self.top)]
        self.guard = guard
        if guard:
            self.top.insert(0, ['defer {', '  print "g"', '  exit 0', '}', 'errdefer { print "ge" }'])
            self.stack[0].actions = [(False, "g", [], Step("exit", (0,))), (True, "ge", [], END)]
        if main:
            self.stack.append(Scope("main", self.main_lines))

    def key(self):
        return (self.job and self.job.key(), self.script and self.earlier, self.gave_up, self.abandoned,
                self.delivered, self.world.primary, self.world.recorded, self.hook, self.handled, self.verdict,
                self.decided, self.value, tuple(scope.key(self.world.now) for scope in self.stack))

    @property
    def out(self):
        return self.printed

    @property
    def tight(self):
        return bool(self.world.tight)

    @property
    def recorded(self):
        return self.world.recorded

    # ---- the transition function

    def step(self, event):
        if self.job:
            return self.job.step(event)
        op, *args = event
        self.path.append(event)
        self.world.names += 1
        name = f"{COMMAND_NAMES.get(op, op[0])}{self.world.names}"
        body = [f'print "{name}"'] if op in ("defer", "errdefer") and not args else [[], []] if op == "retry" else []
        word = args.pop() if op in STATEMENTS and args and isinstance(args[-1], str) else None
        scope = self.stack[-1]
        if op == "tell":  # what the statement before has given
            args.append(scope.last)
        self.write(scope.lines, op, args, name, body, word)
        scope.last = name if op in ("pipe", "wait") and word is None else None
        self.start(op, args, name, body, word)

    def start(self, op, args, name, body, word=None):
        if op != "tell":
            self.stack[-1].told = None
        self.checkpoint(Step(op, (*args, *[word] * (word is not None and op in ("hold", "fail", "call"))), name, body))

    def checkpoint(self, step):
        """The runtime looks at time limits and signals before each statement and at the end of each body."""
        if self.world.second and self.world.now > self.world.second - MARGIN:
            self.world.tight = True
        if step.op not in ("sleeping", "listening", "reading", "pausing"):
            self.rearm()
        if not self.service(step):
            self.proceed(step)

    def rearm(self):
        """A time limit that somebody took as a value is due again [rearm_swallowed_interruptions]."""
        self.delivered = False
        for scope in self.stack:
            scope.delivered = False

    def service(self, then=None):
        """Acts on what has happened [service_pending_signal]. True if control moved, `then` runs after a hook."""
        looks = then and then.op != "leaving"
        if looks and self.abandoned and not self.delivered:
            self.delivered = True
            self.leave(FAULT)
            return True
        if looks and self.due():
            self.leave(self.timeout())
            return True
        if self.world.recorded == 2:
            self.handled, self.verdict = True, DEFAULT[self.world.primary]
        elif self.world.recorded == 1 and not self.handled and self.hook != "running":
            if self.hook == "armed" and self.world.primary == self.signal:
                self.hook = "running"
                self.stack.append(Scope("hook", self.hook_lines, then=then))
                self.checkpoint(Step("print", name="hook"))
                if isinstance(self.has_hook, tuple):
                    self.checkpoint(Step(self.has_hook[0], self.has_hook[1:]))
                return True
            self.handled = True
            if not self.decided:
                self.verdict = DEFAULT[self.world.primary]
                working = any(scope.kind == "lines" or scope.spawned for scope in self.stack)
                if looks and (then.op == "listening" or working):
                    self.raises(FAULT, then)  # the stop cancels the running work, and that fails here
                    return True
        return False

    def raises(self, cause, then):
        if then.op in ("watch", "leaving"):
            self.gave_up = cause  # it still waits for its job, or leaves already
            self.leave_on(then)
        elif then.op == "reading" and not is_exit(cause):
            self.checkpoint(Step("print", name=then.name))  # standard input gives any failure as an `Err` value
        else:
            self.leave(cause)

    def stopping(self):
        """Whether no further statement runs. Cleanup goes on [shutting_down]."""
        return self.handled and not self.decided and not self.in_cleanup()

    def in_cleanup(self):
        return any(scope.kind == "action" for scope in self.stack)

    def stop(self):
        return ("exit", STOPPED if self.verdict is None else self.verdict)

    def proceed(self, step):
        op, args, name, body = step
        scope = self.stack[-1]
        if op == "command":  # interrupted by a hook, told to stop when the hook ends, or 150 ms after it began
            self.world.second = None
            return self.cut(*args)
        if op == "pausing":  # between two attempts; what ends it ends the `retry` too, as an `Err` value
            if self.stopping():
                return self.next_statement()
            if self.advance(*args):
                return self.checkpoint(Step("retry", ("again",), name, body))
            return self.checkpoint(step)
        if op in ("sleeping", "listening", "reading"):
            if self.world.recorded == 2 or self.stopping():
                return self.leave(self.stop())
            return self.sleep(op, name, *args)
        if op == "branch":  # still the same statement
            return self.leave(self.stop()) if self.stopping() else self.next_statement()
        if scope.kind == "script":
            if self.handled:
                return self.leave(None)
        elif self.stopping():
            return self.leave(self.stop())
        if op in (*COMMANDS, *SLEEPS, "lock", "lines") and self.world.recorded == 2:
            if op in SLEEPS:
                self.service()  # it looks before it waits
            if op == "lines":
                self.world.tight = True  # the command's first line may come before it is killed
            return self.cut(op, body)
        if op == "fail" and args and args[0] in ("run", "text", "missing", "piped") and self.world.recorded == 2:
            self.world.tight = self.world.tight or args[0] == "piped"  # it may end before it is killed
            return self.cut("run")  # a command that fails by itself
        if op == "print":
            self.printed.append(name)
            if args:
                return self.checkpoint(args[0])
        elif op == "tell":
            self.printed.append("true" if scope.told else "false")
        elif op == "call":
            if args == ("shown",):
                self.printed.append(name)
        elif op == "signal":
            self.record(args[0] if args else self.signal)
        elif op == "retry" and len(args) > 1 and args[0] != "again":  # its first attempt starts a command that sends the signal, and fails
            return self.checkpoint(Step("pausing", (self.world.now + args[0], [(self.world.now + args[1], self.signal)]),
                                        name, body))
        elif op in OPENS:
            scope.again = scope.again or op == "body"
            self.stack.append(Scope(op, body, deadline=self.world.now + args[0] if op == "within" else None))
            self.stack[-1].loaded = op == "proc" and "module" in args
            self.stack[-1].name = name if op in ("try", "within") and args[-1:] not in (("bare",), ("raise",), ("value",)) else None
            self.stack[-1].bare = "bare" in args or "raise" in args
            self.stack[-1].value = bool(args) and args[-1] in VALUES
            if op == "retry":
                self.stack[-1].again = "again" in args
                self.attempt()
            return
        elif op in ("defer", "errdefer"):
            scope.actions.append((op == "errdefer", None if args else name, body, None))
        elif op == "job":
            if args[0] == 1:  # it runs on the script's own thread
                self.stack += [Scope("item", body), Scope("block", body)]
            else:
                self.job = type(self)(signal=self.signal, script=self)
                self.job.top, self.job.decided = body, self.outlives()
                self.job.stack.append(Scope("block", body))
            return
        elif op == "spawn":
            scope.spawned = True
        elif op in COMMANDS:
            second = self.world.now + (5 if op == "wait" else 105)
            signals = [(self.world.now + 5, self.signal), (second, OTHER[self.signal])][:args[0]]
            lasts = 10 if args == (0,) else 400 if args[0] == 2 else 300
            return self.command(name, op, body, self.world.now + lasts, signals)
        elif op == "hold":  # `process.wait_timeout` looks at nothing
            scope.spawned = scope.spawned or len(args) == 1  # the other ones end with their command
            if args[0] and self.world.recorded == 2:
                return self.cut("run")  # the command that would send the signals
            self.world.now += 300
            self.world.tight = self.world.tight or any(s.then and s.then.op == "command" for s in self.stack)
            self.record(*[self.signal, OTHER[self.signal]][:args[0]])
        elif op == "lock":  # any signal ends the system call, and the script gets an `Err` value
            self.world.now += 100 if args[0] else 200
            if args[0] and self.script:  # the system may give the signal to another thread
                self.world.tight = True
            self.world.tight = self.world.tight or any(s.then and s.then.op == "command" for s in self.stack)
            if args[0]:
                self.record(self.signal)
            else:
                return self.checkpoint(Step("print", name=name))
        elif op in SLEEPS:
            signals = [(self.world.now + args[1], self.signal)] if args[1] else []
            waiting = {"sleep": "sleeping", "accept": "listening", "stdin": "reading"}[op]
            return self.checkpoint(Step(waiting, (self.world.now + args[0], signals), name))
        elif op in ("fail", "fault"):
            return self.fail({"fail": FAIL, "fault": FAULT}[op], tried=op == "fail")
        elif op == "exit":
            return self.leave(("exit", args[0]))
        elif op == "value":
            self.value = args[0]
            return self.leave(None)
        else:
            return self.leave(None if op == "end" else op)
        self.next_statement()

    def next_statement(self):
        """At the top level the signal is looked at after a statement too, and then ends the script."""
        kind = self.stack[-1].kind
        if kind in ("retry", "item", "job"):
            self.checkpoint(END)  # each is one block here
        elif kind == "script" and not self.service(END) and self.handled:
            self.leave(None)

    def attempt(self):
        """A `retry` runs its body, and once more if that fails."""
        self.stack.append(Scope("block", self.stack[-1].lines[self.stack[-1].again]))

    def record(self, *signals):
        for signal in signals:
            self.world.primary = self.world.primary or signal
            self.world.recorded = min(self.world.recorded + 1, 2)
        if self.script and signals:
            self.script.watch()  # quicker than the job's next statement

    # ---- waits

    def outlives(self):
        """Whether a command goes on after one signal [waits_outlive_primary]."""
        return self.hook == "running" or self.decided or self.handled and self.in_cleanup()

    def watch(self):
        """While its job waits, the script looks at signals. If it stops, or a hook fails, it gives the job up."""
        if self.gave_up is None:
            self.service(Step("watch"))
            if self.gave_up is None and self.stopping():
                self.gave_up = self.stop()
            self.job.abandoned = self.gave_up is not None

    def join(self, cause, printed):
        """The job ended with this. What it printed is shown now, unless it did more than fail."""
        gave_up, self.job, self.gave_up = self.gave_up, None, None
        if gave_up is None and cause in (None, FAIL):
            self.printed += printed
        if gave_up is None and cause is None:
            self.next_statement()
        else:
            self.leave(cause if gave_up is None else gave_up)

    def command(self, name, kind, body, until, signals):
        """Waits for a command until it ends, or a signal or a time limit ends it [check_process_group]."""
        while True:
            given_up = self.abandoned and not self.delivered
            if given_up or self.due() or self.world.recorded == 2 or self.world.recorded == 1 and not self.outlives():
                if self.world.recorded == 1 and not self.due() and not given_up \
                        and self.hook == "armed" and self.world.primary == self.signal:
                    self.world.second = signals and signals[0][0]
                    self.service(Step("command", (kind, body), name))
                    return
                return self.cut(kind, body)
            if self.advance(until, signals):
                if kind not in QUIET:
                    (self.script or self).printed.append(name)  # a command writes its output itself
                self.stack[-1].told = True
                return self.go_on(kind, body)

    def go_on(self, kind, body):
        """The script has the value of the wait. An `if` around it goes into its block with that."""
        if kind == "look":
            self.stack.append(Scope("block", body))
        elif kind in ("if_err", "drop"):
            self.checkpoint(Step("branch"))
        else:
            self.next_statement()

    def cut(self, kind, body=None):
        """The command was killed. A pipeline, a `wait` or a status hands that over as a value, the others fail."""
        self.world.now += 150 if kind == "text" else 5  # what a captured command started gets time to end, too
        if kind in ("run", "status", "drop", "text", *SLEEPS, "lock") \
                and (self.stopping() or self.world.recorded == 2 and self.handled):
            self.leave(self.stop())
        elif kind in ("status", "drop", "pipe", "wait", "look", "if_err"):
            self.stack[-1].told = kind != "wait"  # a pipeline that was ended has a status, too: it isn't an `Err`
            self.go_on(kind, body)
        else:
            self.rearm()
            self.fail(RAISED if kind == "lines" else FAIL, tried=kind in ("ask", "text"))

    def sleep(self, op, name, until, signals):
        """A sleep and a network wait look at signals and time limits all the time."""
        if self.advance(until, signals):
            self.world.tight = self.world.tight or op == "reading"  # nothing ends it
            return self.checkpoint(Step("print", name=name))
        self.checkpoint(Step(op, (until, signals), name))

    def advance(self, until, signals):
        """Goes on to the next thing that happens. True if that is the end of the wait."""
        times = [until, *(at for at, _ in signals)]
        times += [limit for scope in self.stack if (limit := scope.deadline) is not None and limit > self.world.now]
        first = min(times)
        self.world.tight = self.world.tight or sorted(times)[1:] and sorted(times)[1] - first < MARGIN
        self.world.now = max(self.world.now, first)
        arrived = [name for at, name in signals if at <= first]
        del signals[:len(arrived)]
        self.record(*arrived)
        return first == until

    # ---- time limits

    def due(self):
        """The open `within` whose time ran out, the earliest first. A deferred action doesn't see those around it."""
        found = None
        for scope in reversed(self.stack):
            if scope.kind == "action":
                break
            if scope.deadline is not None and not scope.delivered:
                self.world.tight = self.world.tight or 0 < scope.deadline - self.world.now < MARGIN
                if scope.deadline <= self.world.now and (found is None or scope.deadline <= found.deadline):
                    found = scope
        return found

    def timeout(self):
        scope = self.due()
        scope.delivered = True
        return ("timeout", self.stack.index(scope))

    def raised(self, scope, failure=RAISED):
        """Failed cleanup is a new failure in the body it belongs to, so a time limit that has passed goes first."""
        self.stack.append(scope)
        cause = self.timeout() if self.due() else failure
        self.stack.pop()
        return cause

    def fail(self, cause, tried=False):
        """A failure starts here. If a time limit has passed, it leaves as that instead.

        tried: it is an `Err` that a `?` found."""
        self.leave(self.timeout() if self.due() and not (tried and self.leaves_action()) else cause)

    def leaves_action(self):
        """Whether a `?` leaves a deferred action. That isn't looked at as the start of a failure, except in an action
        of the script itself, which runs on its own."""
        # The body of a loop over a stream stands in the code around the stream.
        place = max(at for at, scope in enumerate(self.stack) if scope.kind in ("try", "retry") or scope.kind not in BLOCKS
                    and not (scope.kind == "producer" and at + 1 < len(self.stack) and self.stack[at + 1].kind == "body"))
        return self.stack[place].kind == "action" and self.stack[place - 1].kind != "script"

    # ---- leaving scopes

    def leave(self, cause, abandoned=False, failed=False, main_failed=False, resumed=False):
        """The innermost body is over, and its actions run before the code around it hears of it.

        abandoned: it is a producer that the loop over it left.
        failed: cleanup failed in a scope inside it, on the way of an exit or a jump.
        main_failed: after that the script doesn't look at signals again."""
        scope = self.stack[-1]
        overdue = abandoned and self.due()
        scope.with_error = scope.with_error or bool(overdue)
        if overdue and cause == RETURN:
            cause = ("closed", RETURN, self.timeout())  # it stops the closing, and the `return` takes it along
        if abandoned or scope.kind == "script" and not main_failed:
            # In the end the hook comes back here, unless it is one step and is over at once.
            again = () if isinstance(self.has_hook, tuple) else (cause, abandoned, failed)
            if not resumed and self.service(Step("leaving", again)) and self.stack[-1] is not scope:
                return
            if scope.kind == "script" and self.gave_up is not None:
                cause = self.gave_up
            self.gave_up = None
        if scope.kind in ("proc", "main") and scope.actions and cause in (None, RETURN_ERR, *JUMPS):
            if self.due():
                cause = self.timeout()
            elif self.stopping():
                cause = self.stop()  # a signal arrived in the cleanup of a block that a `return` left
        scope.cause, scope.abandoned, scope.failed, scope.spawned = cause, abandoned, failed, False
        # A producer that the loop left hears of a time limit or a stop, whatever else the loop was left with.
        error = is_timeout(cause) or self.stopping() and self.verdict != 0 if abandoned else is_error(cause)
        scope.with_error = scope.with_error or error or failed and scope.kind in (*BLOCKS, "action")
        if scope.kind == "main" and not is_error(cause) and cause != ("exit", 0):
            self.decided = True
        if scope.kind == "script":
            scope.with_error = scope.with_error or self.verdict is not None
            if cause is None and self.verdict is None and not self.decided:
                self.decided, self.lost = True, self.handled
        self.clean()

    def leave_on(self, then):
        """The hook that ran while a scope was left is over."""
        if then.op == "leaving" and then.args:
            self.leave(*then.args, resumed=True)

    def clean(self):
        """Starts the next action that is due, or closes the scope."""
        scope = self.stack[-1]
        while scope.actions:
            only_on_error, name, lines, rest = scope.actions.pop()
            if scope.with_error or not only_on_error:
                self.stack.append(Scope("action", lines))
                if name is None:  # it begins with the next event
                    return
                self.checkpoint(Step("print", (rest,) if rest else (), name))
                return
        self.stack.pop()
        self.close(scope)

    def ending(self, scope):
        """What the code around the scope sees, after the scope's own actions."""
        kind, cause = scope.kind, scope.cause
        failure = RAISED if scope.failure in ERRORS else scope.failure
        if cause is None and failure in (RAISED, FAULT):
            cause = self.raised(scope, failure)
        elif cause is None:
            cause = failure
        elif cause in JUMPS:
            cause = ("broken", cause, failure) if failure in (RAISED, FAULT) else failure or cause
        elif is_exit(cause) and kind not in (*BLOCKS, "action") and not scope.abandoned and self.verdict is None:
            # A status that the script chose gives way to a failure.
            cause = cause if is_exit(failure) else SWAPPED if failure == RAISED else failure or cause
        if is_broken(cause) and kind in TARGETS[cause[1]]:
            how, jump, cause = cause
            if is_timeout(cause):
                cause = cause if cause[1] < len(self.stack) else FAULT  # its `within` may be left already
            elif how == "broken" and (kind, jump) != ("body", BREAK):
                cause = self.raised(scope, cause)
        if kind in ("proc", "main"):
            if cause in (FAIL, RAISED, RETURN_ERR) and self.due():
                return self.timeout()  # the call fails anew in the caller
            cause = FAIL if cause in (RAISED, RETURN_ERR) else cause
        if cause in JUMPS and kind in TARGETS[cause] and (kind, cause) != ("body", BREAK):
            return None
        if kind == "producer" and cause in (*ERRORS, FAULT) and not scope.abandoned:
            return self.raised(scope, FAULT if cause == FAULT else RAISED)
        if kind == "try" and cause in ERRORS:
            return FOUND if scope.bare else None
        if kind == "within" and cause == ("timeout", len(self.stack)):
            return cause if scope.bare else None
        return cause

    def close(self, scope):
        kind, cause, passes = scope.kind, self.ending(scope), scope.cause
        if kind == "script":
            if is_exit(cause):
                self.status = cause[1]
            elif cause is None and self.verdict is not None:
                self.status = self.verdict
            else:
                self.status = STOPPED if cause or self.value > 255 else self.value
            self.table = by_table(passes, scope.failure, self.verdict, self.value)
            self.lost = self.lost and cause is None  # an action may still end the script in its own way
        elif kind == "job":
            self.script.join(cause, self.printed)
        elif kind == "action":
            owner = self.stack[-1]
            owner.failure = owner.failure or cause
            owner.with_error = owner.with_error or cause is not None
            self.clean()
        elif kind == "hook":
            self.close_hook(FAULT if passes == FAIL else cause, scope.then)
        elif kind == "main" and cause is None:
            if not self.service(END):
                self.leave(None)
        elif kind == "retry" and cause in ERRORS:
            if scope.again:
                return self.fail(FAIL, tried=True) if scope.bare else self.next_statement()
            again = Step("retry", ("again", "raise") if scope.bare else ("again",), body=scope.lines)
            if not self.service(again):
                self.proceed(again)
        elif cause == FOUND or cause == ("timeout", len(self.stack)):  # its `Err` is a failure there
            self.fail(FAIL, tried=True)
        elif cause is None:
            if scope.name:
                self.stack[-1].last, self.stack[-1].told = scope.name, passes is None and scope.failure is None
            if self.stack[-1].kind == "script" and kind in ("block", "producer", *LOOPS) \
                    and not scope.value and self.stopping():
                self.service()
                self.leave(self.stop())  # the end of a statement's own block is a checkpoint inside it
            else:
                self.next_statement()
        else:
            arrived = passes in JUMPS and kind in TARGETS[passes]
            failed = (is_exit(passes) or passes in JUMPS and not arrived) and bool(scope.failed or scope.failure)
            if kind == "body" and is_broken(cause):
                cause = ("closed", *cause[1:])
            self.leave(cause, abandoned=kind == "body", failed=failed and (kind in BLOCKS or scope.abandoned),
                       main_failed=kind == "main")

    def close_hook(self, cause, then):
        """What the hook ended with chooses the status, and the interrupted statement goes on or stops."""
        self.hook, self.handled = "over", True
        if is_exit(cause):
            if cause[1] != 0 or not self.decided:
                self.verdict = cause[1]
                if self.decided:
                    return self.raises(cause, then)
        elif cause is not None:
            if then.op != "command":  # a command reports its own end, and the hook's failure is lost
                return self.raises(self.timeout() if self.due() else cause, then)
        elif not self.decided:
            self.verdict = DEFAULT[self.world.primary]
        if then.op == "leaving":
            self.leave_on(then)
        elif then.op != "watch":
            self.proceed(then)

    # ---- the script

    def write(self, lines, op, args, name, body, word=None):
        signals = [self.signal, OTHER[self.signal]][:args[0]] if op in (*COMMANDS, "hold") else []
        kills = "".join(f"kill -{s} $PPID; " for s in signals)
        if (op == "wait" or word == "wait") and signals:
            kills = "sleep 0.03; " + kills  # so that the script waits already
        if len(signals) == 2 and op not in ("hold", "wait"):  # one after the other, unless the first one ends the command
            kills = kills.replace("; ", "; sleep 0.1; ", 1)
        elif len(signals) == 2:
            kills = f"kill -STOP $PPID; {kills}kill -CONT $PPID; "  # so that both arrive at once
        command = f'run sh -c r"{kills}sleep {0.01 if tuple(args) == (0,) else 0.3}; echo {name}"'
        quiet = command.replace(f"; echo {name}", "")
        delay = {"sleep": args[1:], "lock": [100 * n for n in args]}.get("sleep" if op in SLEEPS else op, ())
        late = f"(sleep {delay[0] / 1000}; kill -{self.signal} $PPID) >/dev/null 2>&1 & " if any(delay) else ""
        later = [f'run sh -c r"{late}"'] if late else []
        if op == "retry" and len(args) > 1 and args[0] != "again":
            body[0] = [[f'run sh -c r"(sleep {args[1] / 1000}; kill -{self.signal} $PPID) >/dev/null 2>&1 &"',
                        'let _ = p"/nope/x".read_text()?']]
        if op == "hold":
            later = [f'run sh -c r"(sleep 0.1; {kills}) >/dev/null 2>&1 &"'] if kills else []
        if other := STATEMENTS.get(op, {}).get(word):
            inside = (quiet if op in QUIET else command).removeprefix("run ")
            return lines.append([line.format(name=name, run=inside, shell=inside.removeprefix("sh -c "),
                                             late=later[0] if later else "", number=args and args[0]) for line in other])
        lines.append({
            "print": [f'print "{name}"'],
            "call": ["unit()"],
            "tell": [f"print ({args and args[0]} is Ok(_))"],
            "signal": [f'process.kill(process.current_pid()?, signal: "{args[0] if args else self.signal}")?'],
            "run": [command],
            "pipe": [f"let {name} = {command} | run cat"],
            "wait": [f"let {name}h = spawn {command}?", f"let {name} = wait {name}h"],
            "look": ("look", (quiet,), name, body),
            "if_err": ("if_err", (quiet,), name, body),
            "ask": [f"let {name} = {quiet} | run cat ?"],
            "piped": [f"{command} | run cat ?"],
            "status": [f"let {name} = {command.replace('run', 'run.status', 1)}"],
            "drop": [command.replace("run", "run.status", 1)],
            "text": [f"let {name} = {quiet.replace('run', 'run.text', 1)}"],
            "hold": [f"let {name}h = spawn run sleep 5?", *later,
                     f"let {name} = process.wait_timeout([{name}h], 300ms)"],
            "accept": [f'let {name}l = net.listen("127.0.0.1", 0)?', *later,
                       f"let {name} = {name}l.accept(timeout: {args[0] if args else 0}ms)", f'print "{name}"'],
            "stdin": [*later, f"let {name} = io.stdin_line()", f'print "{name}"'],
            "sleep": [*later, f"time.sleep({args[0] if args else 0}ms)?", f'print "{name}"'],
            "lock": [f'run sh -c r"(flock {name} sleep 0.2; true) >/dev/null 2>&1 & {late}sleep 0.05"',
                     f'let {name} = fs.lock(p"{name}")', f'if {name} is Ok(_) {{ print "{name}" }}'],
            "spawn": [f"let {name} = spawn run sleep 5?"],
            "fail": ['let _ = p"/nope/x".read_text()?'],
            "fault": ["let _ = 1 / (1 - 1)"],
            "return": ["return Ok()"],
            "return_err": ['return Err(E.Bad(m: "q"))'],
            "break": ["break"],
            "continue": ["continue"],
            "exit": [f"exit {args[0] if args else 0}"],
            "value": [str(args[0] if args else 0)],
            "end": [],
        }.get(op, (op, args, name, body)))

    def source(self, never='print "never"'):
        """The script. never: the statement that stands where the model never comes, outside jobs."""
        effects = "[process, fs, error, io, time, net]"
        callables, exports, helpers = [], [], []  # the last two in a module that the script loads
        here = callables

        def render(lines, depth, in_job=False):
            pad = "  " * depth
            if unfinished(lines):
                lines = [*lines, 'print "never"' if in_job else never]
            for line in lines:
                if isinstance(line, str):
                    yield pad + line
                elif isinstance(line, list):
                    yield from (pad + part for part in line)
                else:
                    yield from (pad + part for part in nested(*line, in_job))

        def spelled_out(lines):
            """zxsh takes `?` in a retry only on a name or a call of the script's own."""
            for number, line in enumerate(lines):
                if call := re.fullmatch(r"( *)(?:let _ = )?((?:p|process|time)[\".].*\))\?", line):
                    pad, call = call.groups()
                    if "current_pid()?" in call:
                        yield f"{pad}let pid{number} = process.current_pid()"
                    yield f"{pad}let result{number} = {call.replace('process.current_pid()?', f'pid{number} ?? 0')}"
                    yield f"{pad}let _ = result{number}?"
                else:
                    yield line

        def nested(op, args, name, body, in_job):
            if op == "proc":
                if "module" in args:
                    exports.append((f"export proc {name}() {effects} -> Result[Unit, Error] {{", body, "Ok()"))
                else:
                    here.append((f"proc {name}() -> Result[Unit] {{", body, "Ok()"))
                return [CALLS.get(args[-1] if args and isinstance(args[-1], str) else None, "{name}()?").format(name=name)]
            if op == "body":
                return ["yield 1"]
            if op == "producer":
                here.append((f"stream {name}() {effects} -> Stream[Int] {{", body, "if false { yield 1 }"))
                body = next((line[3] for line in body if isinstance(line, tuple) and line[0] == "body"), [])
            if op == "retry":
                raises, delay = "raise" in args, args[0] if len(args) > 1 else 1
                return [f"var {name} = 0", f"let {name}r: {'Unit' if raises else 'Result[Unit]'} = retry [{delay}ms] {{", f"  {name} += 1",
                        f"  if {name} == 1 {{", *spelled_out(render(body[0], 2, in_job)), "    let _ = 0", "  } else {",
                        *spelled_out(render(body[1], 2, in_job)), "    let _ = 0", "  }", "} ?" if raises else "}"]
            if args and (other := SCOPES.get(op, {}).get(args[-1])):
                return [other[0].format(name=name), *render(body, 1, in_job or op == "job"),
                        *(line.format(name=name) for line in other[1])]
            items = "[1]" if args and args[0] == 1 else "[1, 2]"
            value = "" if "bare" in args else f"let {name} = " if "raise" in args else f"let {name}: Result[Unit] = "
            head = {"block": "if true {", "look": f"if ({args and args[0]} | run cat) is Ok(_) or true {{",
                    "if_err": f"if ({args and args[0]} | run cat) is Err(_) {{",
                    "try": f"let {name}: Result[Unit] = try {{", "for": "for _ in [1] {",
                    "within": f"{value}within {args and args[0]}ms {{",
                    "lines": 'for _ in run.stream --text sh -c r"echo a; exec sleep 5" {',
                    "job": f"let {name} = {items} |> par-map(jobs: 2) {{ |n| if n == 1 {{",
                    "producer": f"for _ in {name}() {{"}.get(op, op + " {")
            last = ["  break", "}"] if op in ("loop", "lines") else ["}; n } |> collect()" if op == "job" else "} ?" if "raise" in args else "}"]
            if op == "try" and "raise" in args:  # zxsh can't tell the type of a `try` with a `?` that a jump always leaves
                last = ["}", f"{name}?"]
            return [head, *render(body, 1, in_job or op == "job"), *last]

        text = [*render(self.top, 0)]
        if self.has_hook:
            hook = [f"on {self.signal} {effects} {{", '  print "hook"', *render(self.hook_lines, 1), "  let _ = 0", "}"]
            text = [*hook, *text]
        if self.main_lines is not None:
            callables.append(("proc main() -> Result[Unit] {", self.main_lines, "Ok()"))
        head = ["error E = Bad(m: Str)"]
        for start, body, last in callables:  # grows while it is rendered
            head += [start, *render(body, 1), "  " + last, "}"]
        if not exports:
            return with_functions(head + text)
        module, signatures, here = ["error E = Bad(m: Str)"], [], helpers
        for start, body, last in exports:
            signatures.append("  " + start.removesuffix(" {"))
            module += ["## One of the script's functions.", start, *render(body, 1), "  " + last, "}"]
        for start, body, last in helpers:
            module += [start, *render(body, 1), "  " + last, "}"]
        load = ["type Loaded = module {", *signatures, "}", f'let loaded = module.load(p"{MODULE}")?.require(Loaded)?']
        return "".join([with_functions(load + head + text), f"### FILE {MODULE}\n##! What the script loads.\n",
                        with_functions(module)])
