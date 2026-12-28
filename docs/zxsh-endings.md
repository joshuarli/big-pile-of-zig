# How a script ends

What XSH does when a script ends, fails or is stopped by a signal, and which exit status it gives. zxsh has to do the
same. Everything here was read in XSH's source and run at `6aa5a740`, the compatibility target at the time. XSH
`b2930301` ends some scripts otherwise: `changed.txt` below has them, and the small set is checked against it.

`scripts/zxsh_endings/lifecycle.py` is this text as a program: the states, and one function that takes a state and the
next statement or signal to the next state. It also writes the script for a list of statements, and says what the
script prints and how it exits. Where the text or the model differs from XSH, XSH is right.

## Checking zxsh

```sh
./zig build zxsh-endings                                       # what every pull request runs, in about a minute
./zig build zxsh-endings -Doptimize=ReleaseSafe -- --full      # every set
python3 -I scripts/zxsh-endings.py "$ZXSH"                     # the same for a zxsh that is built already
python3 -I scripts/zxsh-endings.py "$ZXSH" --set effects       # only what stopped scripts leave behind
python3 -I scripts/zxsh-endings.py "$ZXSH" --random 7          # 5,000 random scripts, the same for the same seed
python3 -I scripts/zxsh-endings.py "$XSH" --xsh --full         # the model against XSH 6aa5a740
python3 -I scripts/zxsh-endings.py "$XSH" --xsh                # the small set against XSH b2930301
python3 -I scripts/zxsh_endings/plant.py                       # what the small set would miss
```

The first two are the check for a release: they run every kept script and the effects, and exit with 0 only if zxsh does
what is expected in each of them.

**What the check can't see:** two things within 80 ms of each other, such as a signal and the end of a time limit, or
two signals. Which comes first is chance there, in XSH too, so the scripts leave it out. More random scripts wouldn't
change that. `effects.py` orders its events by handshakes instead, and so has no such limit for the points it reaches.

`$XSH` is XSH at the compatibility target, as `zxsh-parity` builds it (docs/commands.md). A difference is printed with
the shortest script that shows it, and an exit status of 0 where XSH can't give 0 comes first. A script that is still
there after 20 seconds hangs, and is reported apart, with its processes and, where there is a gdb, a stack trace of each
thread. A script counts as different if three runs in a row are, since a busy machine can stretch a wait. What differed
only at first is printed too: under load two equal signals can reach a script as one. A wrong 0 in any of the runs fails
the check. `--path` prints one script and runs it.

`changed.txt` lists the scripts of the small set that XSH `b2930301` ends in another way than the model says, about 100
of 7,177, with what it does. Its result counts for them, not the model's. The random and the full sets still hold the
model alone, so a difference there has to be compared with XSH itself. `--xsh --record` writes the file from ten runs of
each such script.

`known.txt` lists by name the scripts that zxsh is known to end in another way or to refuse, each with the right result
and with zxsh's. They pass only with exactly that, or also with the right result if the line ends in "or right". A wrong
0 can't be listed there, nor a script that goes on where XSH stops. A line that no longer holds fails the check until it
is taken out.

In the other sets zxsh may refuse whatever it doesn't support, and the messages are printed with their numbers. A script
that has printed something isn't refused: it differs.

A line of events names a script, and the model writes it as it follows the events. `plant.py` also has it read the
finished script back. Where the model never gets to the end of a body, the script has a `print "never"` there, which
shows if zxsh goes on. With `--exit` it is an `exit 0`, which would make that a wrong success. Most scripts begin with a
`defer { print "g"; exit 0 }` and an `errdefer { print "ge" }`, called `guarded` in their names. So cleanup that is
skipped shows, and a stop or a failure that gets lost is a wrong 0. In `scripts/zxsh_endings`:

- `sets.py` walks the model breadth first: every state it reaches within a set's limits, crossed with every event.
  Those are 720,068 scripts, 520,590 of them with a signal. XSH agreed with the model on each of them on 24 December
  2026, or on the 25th for the set "shapes", and on 5,000 random ones for each of the seeds 11, 12 and 13, but for 4 of
  these that it can't compile. All sets take over an hour on four processors, and `--set "late hook"` runs one of them.
- The set "shapes" isn't a walk. It writes out every way to leave one or two of `block`, `try`, `retry` and `within`,
  by `return`, `break`, `continue`, `exit` or a failure, with a `defer` on the way that fails, exits or sends a signal.
  `raise` in a name, as in `within 1000 raise`, is a `?` after it: `let w = within 1000ms { ... } ?`.
- `regressions.txt` has the shortest script for each way in which zxsh, or the model itself, once had an ending wrong.
  When you fix an ending, add its line here.
- `leftovers.txt` has 385 scripts, all but two of the set "leftovers". Each has a statement that leaves the model's
  state as it was, such as a call of `proc unit() { let x = 1 }`, and then something that ends the script. The other
  sets never go on after such a statement, since they walk states. An interpreter may keep something of it all the same: zxsh once took
  the value that nobody used for that of the whole job, after a stop, and ended with 0.
- `module.txt` has 246 scripts of the set "module". That set puts a script's work into a function of a module that the
  script loads. The script calls it, or its hook does, or its last cleanup, with up to two signals.
- `spellings.py` has other ways to write the model's statements, such as `cd` or `match` for a block, `recv` or
  `poll_fds` for a sleep, or a second step in the same `let`. The set "spellings" and the random scripts use them, and
  the last word of an event names one: `block cd`. It also has the functions that a `call` calls. `proc module` is a
  function of a module that the script loads.
- `cases/` has programs that the model can't write, such as comprehensions, work lists or `cli main`. Each once had a
  wrong ending in zxsh, showed a gap in the model, or stands for a wait that nothing else runs. The first line has XSH's
  status and the words that it prints.
- `failures.py` has 4,589 scripts for failures without a signal (section 11). XSH agreed with each on 25 December 2026.
- `effects.py` has 204 scripts for what a stop does outside the script. `effects.txt` has XSH's results (section 10).
- `small.txt` is chosen by `plant.py --choose`, in 40 minutes. It makes wrong models, by leaving out or turning round
  one condition at a time, and takes scripts that notice. The four lists together have 2,307 scripts, and these notice
  689 of 788 wrong models. Of the others, 98 give the right result for every script of the sets "leftovers" and
  "module" and for 40,000 random ones: most of them drop a check that another one repeats.

After a change to the model, run it against XSH with `--full` and with a few seeds, then choose again.

XSH has Lean proofs about signals and cleanup in `formal/`. They were compared with the model and aren't used here:
they describe one script without nested scopes, waits or time limits. On the 541 cases they can state, 365 agree. In
the others XSH itself does something else than the proofs say. One of them is section 9.

## 1. What a scope is left with

A scope is the script, `main`, another proc, a stream producer, a block (also an `if`, a loop round, a `try`, `retry`
or `within` body), a deferred action or a signal hook. It is left with one of these:

| Left with | By | Its `errdefer`s run | Stops at |
|---|---|---|---|
| its end | the last statement | no | |
| a jump | `return`, `break`, `continue` | no | its function or loop |
| `return Err(..)` | | yes | its function, then an error in the caller |
| an error | `?` on an `Err`, `assert`, a failed command | yes | the next `try` or `retry` |
| a timeout | a `within` whose time ran out | yes | that `within` only |
| a fault | a runtime error such as a division by zero, or a hook whose body failed | yes | nothing |
| exit *n* | `exit n`, or a stop, with the stop's status | yes, unless *n* is 0 | nothing |

## 2. Cleanup of one scope

1. The commands that the scope itself spawned are ended first. Then its actions run, last registered first. An
   `errdefer` runs if the table says so, or if an earlier action of the same scope failed.
2. An action that fails doesn't stop the others. The first failure is kept, later ones are only reported.
3. The scope's end or jump becomes the kept failure. If a jump turns into an error this way, that error starts where
   the jump was going: a `try` on the way doesn't catch it.
4. An error, a timeout, a fault or `return Err` stays what it was. The kept failure is only reported.
5. `exit n` becomes the kept failure when the scope is a function, the script, a producer or a hook, the failure is
   not itself an exit, and no stop status is stored. In a block or an action it stays `exit n`.
6. When cleanup fails on the way of an `exit 0` or a jump, the blocks around it, up to the function (for a jump: up to
   where it goes), run their `errdefer`s.
7. A producer that its loop left (by `break`, `return`, an error or an exit) runs its `defer`s right after the loop
   round's own cleanup, and its `errdefer`s only when a time limit ran out or the script is stopping with a status
   other than 0, whatever the loop was left with. The reason for leaving stays, as in 4, also for an exit.

## 3. Signals

The handler only records: the first signal, and a second one of any kind. Later ones change nothing. The script looks
at the record at **checkpoints**: before every statement, at the end of every body, before and after every top-level
statement, before the `defer`s of a function run (if it ended well or was left by a `return`, `return Err` too), and
while it waits.

| Recorded | A checkpoint then |
|---|---|
| a second signal | stores the first signal's default status, over any other. A hook that hasn't run never runs |
| one signal, its hook not yet run | runs the hook here, once |
| one signal, hook running, or already handled | does nothing |
| one signal, no hook, success decided | marks it handled, without a status |
| one signal, no hook | marks it handled, with the signal's default status. If a spawned command or a loop over a command is open, that is canceled, and this is a fault here |

**Default status:** 3 for INT and TERM, 128 + *n* for the others. A signal other than INT and TERM that has no hook
isn't caught at all: the system ends the process. A signal that was ignored when XSH started stays ignored. The second
signal may be of another kind, and its own hook doesn't run.

**After it is handled**, unless success is decided, the next statement outside cleanup doesn't run: it is an exit with
the stop's status, or 3 if there is none. At the top level the script simply ends. Inside a deferred action statements
and new waits go on.

**The hook's end:**

| Hook | Then |
|---|---|
| ends | status = the signal's default, unless success is decided |
| `exit n` | status = *n*. If success is decided, only a non-zero *n* counts, as an `exit n` at the interrupted statement |
| fails | no status. The failure goes on at the interrupted statement: a fault if the hook's body failed, an error if only cleanup or a stream in it did, a timeout if a `within` around it ran out |

## 4. Waits

A command (`run`, a pipeline, `wait`, a parallel map) goes on to its own end if the hook is running, if success is
decided, or if the signal was handled in this cleanup before. Otherwise the first signal ends it, after the hook if
there is one (it is told so at most 150 ms after the hook began, see section 10). A second signal ends every wait at
once, and every later one as soon as it starts.

| Wait that was ended | Then |
|---|---|
| `run` | an exit with the stop's status if the script is stopping or the second signal was already handled, else an error |
| `let r = run a \| run b`, `let r = wait h` | an `Err` **value**, and the script goes on to its next statement |
| the same with a `?`: `let r = run a \| run b ?` | an error, also if the hook chose a status |
| the same as the condition of an `if` or `while`, in a `match` or an `assert`, or `run.status a \| run b` as a statement | the `Err` value or the status. Then the end of the statement, or its block, looks at the signal: at the top level a stop is an exit there |
| `run a \| run b` as a statement, with a `?` or without | an error, also if the hook chose a status |
| `let r = run.status a`, `let r = run a`, `run.text`, `run.bytes`, `run.capture` | as `run` if the signal is handled by then. If not, the first two give a value and the captures an error. A capture always takes 150 ms to end, so a time limit may run out meanwhile |
| the pause of a `retry` | ends the `retry` if the script is stopping, with its last error as an `Err` value. In cleanup the pause goes on after the hook, and then the next attempt |
| parallel map | on two or more jobs the script itself looks at the signal first, so it is a stop at once; else as `run` |
| `time.sleep`, `unix.poll_fds` | each looks at the signals itself: the hook runs in it, and then it is an exit or it sleeps on. A second signal in the hook is seen as it starts, and its status replaces the hook's |
| a network wait (`accept`, `recv`, a job's `wait`) | as `time.sleep`. Without a hook a signal cancels it, which is a fault at the wait, also in cleanup, unless success is decided |
| reading stdin | as `time.sleep`, without a time limit. But a failure there, also of the hook, is the `Err` value of the read |
| `process.wait_timeout`, `wait_any`, `wait_ready`, `cancel`, reading a FIFO | looks at no signal. The next checkpoint does |
| `fs.copy_file` from a FIFO | a signal ends it as it ends a command, with an `Err` value |
| `fs.lock` | any signal ends the system call, also in cleanup and in a hook, and gives an `Err` value |
| first line of a loop over a command | an error, unless the line came first. After a second signal either happens, so no script does this |

If the hook failed while a command (not a sleep, a lock or a map on two jobs) was waited for, the hook's failure is
lost, and only the wait's own end counts.

A wait that gives a value doesn't end its statement: the next step of the same `let` still runs. If that step looks at
signals (a `sleep`, a call, `if`, `try` or `within` as a value, each stage of a list pipeline), the stop is an exit
there. A list comprehension, `join`, `len` and reading or writing a file don't look.

## 5. Time limits

A `within` that ran out is noticed at checkpoints, before signals, and wherever a failure starts, which then becomes
the timeout. A failure starts:

- at the statement that fails,
- where a scope that had ended well, or that a jump was going to, gives its kept failure (section 2) to the code
  around it,
- at the call, when an error leaves a function (but not one that took the place of an `exit`), and at the loop, when
  an error or a fault leaves a producer,
- at the interrupted statement, when a hook failed, and at a `?` on an `Err`. The exception is a `?` in an expression
  (`let v = run a | run b ?`, or a `run.text` that fails) that leaves a deferred action, unless the action belongs to
  the script itself: it goes out with its own error, and the `within` in the action doesn't catch it.

A command that a time limit ended takes the failure of its hook along (section 4). The limit is then due again at the
next statement in the `within`.

A `return` out of a loop over a producer whose round took too long in its cleanup carries the timeout to its function.
From there only a `within` that is still open catches it.

The `within` gives an `Err` value. Where it is a statement of its own, that is an error there.

It ends commands and sleeps, not `fs.lock`. If several ran out, the earliest does it. A deferred action doesn't see
the `within`s around it. A hook does.

## 6. Parallel maps

With two or more jobs each item runs on a thread of its own, as a function without a hook. With one job or one item
the script runs it itself, like a block. What follows is about the threads.

- Success counts as decided in a thread if the script's own waits outlive a signal (section 4), so one signal ends
  nothing in it. But each thread keeps its own note of a handled signal, and makes it at its next statement. A second
  signal then ends the thread as a stop, which no `try` catches, not even one around the map. If the command that it
  ends was already running when the first signal came, there is no such note: the command fails with an error, a `try`
  around it or around the map catches that, and the cleanup goes on.
- When the script stops, or its hook fails, it gives the threads up. The next statement of each, also in its cleanup,
  is then a fault, and their commands are ended.
- What a job prints is shown when it ended, or failed with an error. After a fault or an exit it is lost. What its
  commands print is shown at once.
- The map ends when all jobs have, and fails with what its job failed with. The tests let only one job do more than
  print.

## 7. When success is decided

- The outermost `main` ended or returned well, and its cleanup is about to start.
- Without `main`: the last top-level statement ended well and no stop status is stored.

When `main` failed or exited, the script doesn't look at signals again before its own `defer`s. One that came during
the last wait stays unseen.

One signal from then on can't take the success away. A second one can, and so can a cleanup that fails and a hook's
`exit n`.

## 8. The status

1. An error, timeout or fault left the body of the script: 3, whatever cleanup does.
2. Else an exit left it, which is an `exit n` or a stop inside a statement: its *n*. Only if the first of the script's
   own actions that didn't end well failed, and no stop status is stored, it is 3.
3. Else the first of the script's own actions that didn't end well: *m* if that was an `exit m`, 3 if it failed.
4. Else the stop's status, if one is stored.
5. Else the script's last value (or what `main` returns), and 0 without one. A value over 255 is 3.

So these are the only ways to 0, apart from `--help` of a `cli main`:

- an exit with 0 left the body: an `exit 0`, or a stop inside a statement after a hook's `exit 0`,
- nothing left the body before its end, and the first of the script's own actions that didn't end well did `exit 0`,
- neither, and the stop's status is 0, from a hook's `exit 0`,
- none of these, and the last value is 0. A signal then came after success was decided, or nobody looked at it any more,
  or it is the slip in section 9.

The list was made twice from XSH's source, by two readers who didn't see each other's. `by_table` in the model is this
section. Each script that the model ends is also checked against it, and the check says how many zeros came each way.

**When a stop is an exit inside a statement:** at the top level a `let`, an assignment or an expression ends well when
its wait gave a value, and the script simply ends after it: then cleanup and the stored status decide. In any other
statement, and in a block, `try`, `within` or `retry` in a `let`, the stop is an exit, and only an `exit 0` before it
counts.

## 9. XSH's own slip

**The rule:** at the top level a stop without a stored status reads as 0, and everywhere else as 3. A stop has no
status when its hook failed. Normally that failure ends the script with 3 by itself. It reads as 0 when something
takes the failure away before the top level sees it:

- the interrupted wait hands its end over as a value: `let r = run a | run b`, `let r = wait h`, or a `try` around
  either,
- a `try` or `retry` catches it, when only a `defer` or a stream in the hook failed,
- the `within` around the interrupted statement runs out during the hook.

The cause is in `src/runtime/eval.rs`: `service_pending_signal` marks the signal as handled without a status when the
hook fails (5535-5581), and the top level takes a status only if there is one (6984), where the rest says
`unwrap_or(3)` (5207). The model marks these paths with `lost`.

**zxsh keeps 3 there, on purpose**, as decided on 23 December 2026, and XSH `b2930301` gives 3 there too. The check
expects 3 on these paths and XSH's own result on all others. The shortest ones are at the end of `regressions.txt`.

## 10. What a stop does outside the script

The model knows only what a script prints and its status. `effects.py` looks from outside: which commands start, are
told to stop (TERM) and end, in which order, which files they and the script write, and what is left when the script has
ended: child processes, locks, temporary directories. Its scripts cross eight kinds of work with sixteen places.

| Work | Place | Event |
|---|---|---|
| a command, one with a child, one that ignores TERM | the body | a stop, with a hook or without |
| a pipeline of three | a `defer`, before a stop and after one | a second stop |
| a spawned command, waited for or not | the hook | a hook with `exit 5` |
| a map of three items on two threads, and of two on one | | a time limit |

Another 44 look at commands that clean up when they are told to stop, while a hook runs and after it: a command, a
captured one, a waited-for one, a map of one job, a command in a function, a `within` and a `try`, a stream, a pipeline,
a command in a stream's loop, a map and a spawned one.

The other 32 hold a lock or a temporary directory, write files one after the other, clean up in a job, or are stopped
just as a command, a pipeline, a map or a child is about to start, or once more by or during the hook while the
interrupted work takes its time to end. XSH does this:

- A command that is ended by a time limit, or by a stop without a hook, is told so, together with its children, and
  killed if it is still there 150 ms later. The script's cleanup starts only after that. All commands of a pipeline are told.
- What is left in a command's process group when the command has ended has the same 150 ms and is then killed. A shell
  starts a background process with SIGINT ignored, so Ctrl-C ends the shell and not that process. **Here zxsh follows
  newer XSH (63ed0d193), not the target**: 6aa5a740 leaves such a process running, except beside a captured command and
  beside a job of a work list. `effects.py` has no such process.
- With a hook, the hook runs first. The interrupted command is told when the hook ends, or already 150 ms after the hook
  began, or after the hook's `--pre-cancel` time if it has one. **As long as the hook runs it isn't killed**, however
  long its own cleanup takes. When the hook has ended, it is told once more, and only then the 150 ms begin. This holds
  for all commands of a pipeline too.
- If a program's stream (`run.stream`) is open when the hook ends, everything that still runs is killed at once, also a
  command in the body of the loop.
- A spawned command that nothing waits for is told only when the hook has ended.
- The jobs of a map on threads are told while the hook runs, and killed 150 ms later, also if it still runs. What the
  hook starts isn't told of the first stop.
- A second stop kills everything at once. Cleanup goes on, but each command in it is killed too.
- After a stop that ends a wait nothing more starts: no later command of a pipeline, no further item of a map, no file
  for them. In cleanup that outlives the stop everything starts as usual.
- A hook with `exit 5` in a `defer` runs after the command there has ended, but beside a map on threads, whose jobs are
  then stopped.
- A lock and a temporary directory are there until their own scope's cleanup has run, and gone afterwards.
- When the script has ended, none of its children runs. Only a detached one does.

Nothing there is ordered by sleeping. Each command says in a FIFO when it starts and ends, and waits for a word before
it ends. The runner sends a signal only when it has heard of everything that should run and the system shows the script
and all its commands asleep, so in their waits. Then XSH does the same in every run, also on an overloaded machine: 204
scripts gave one result each, ten times. `--xsh --record` does that and writes `effects.txt`, with `changed.txt`.

There are two pauses. One of 0.2 seconds, or twice that, before a command in cleanup may end gives zxsh time to stop it
wrongly. One of 0.03 seconds after a hook lets XSH kill what it kills at once. They can hide a mistake but not make one
up.

The 150 ms after the hook come from `check_process_group` and `forward_primary_to_active` in `src/runtime/eval.rs`
(8959-9040, 5754) and `Cancellation` in `src/runtime/process.rs` (3521, 4126-4160): while the hook runs the signal is
passed on once, and a cancellation, which counts the time, starts only when the wait goes on after the hook. The end of
everything at an open stream is `kill_active_process_groups` where the hook ends (`eval.rs`, 5525-5533).

Whatever zxsh starts, writes or leaves behind beyond what XSH does counts as going on after the stop. One run of it is
enough, and `known.txt` can't list it.

What no handshake reaches, so that nothing checks it:

- a second signal before the first is recorded, and a signal between the starts of two commands of a pipeline: only one
  while the words of the pipeline's first command are worked out is checked;
- a signal between `spawn` and the `wait` after it, or between two statements;
- whether a job on threads still runs its `defer`s when it is stopped: in XSH that is chance;
- whether a command that is killed has just come to start or to hear of the stop. Such words are left out;
- how long anything takes. That 150 ms pass is seen only from the order. That a command may still finish its cleanup in
  the 150 ms after the hook isn't checked, only that it is told again and then killed;
- a child that moves to a session of its own, and network connections.

## 11. How a failure moves up without a signal

A failure starts in a function and moves up until something takes it. `failures.py` has the places where it can start
and stand, the functions it can leave and the callers, one short script for each combination, and the rules below as a
function that gives the right result. The rules are in XSH's description (docs/SPEC.md 8.3, 8.7, 9.3, 10.4 and 13.4) and
in `src/runtime/eval/lowered_run/indexed_run/explicit_run.rs`, whose lines are given here.

There are five kinds of failure. The first two look alike in the function where they arise, but not to its callers:

| Kind | Starts with | A function that returns a `Result` | Any other function | `try`, a `retry` attempt |
|---|---|---|---|---|
| its own | `?` on an `Err`, an `as`, `fail`, `assert`, `run`, a statement or condition that is an `Err`, a pull from a stream that fails (`complete_call`, 11735) | returns it as its `Err` | its call fails: from there on it is *passed up* | takes it |
| passed up | a call of a function that couldn't return its failure (`finish_call`, 13017) | **fails too, and doesn't return it** (`finish_error_call`, 12843) | its call fails | takes it (`unwind_error_frame`, 3964) |
| of cleanup | the first failure of a `defer`, if nothing had failed before (12711) | returns it, if its type of error allows that; else it is passed up | its call fails | takes it |
| a fault | an index, a division | fails | fails | doesn't take it (`capture_checked_error`, values.rs 187) |
| `exit` | `exit n` | ends the script with n | the same | doesn't take it |

So `let r = work()` has an `Err` only from what `work` itself met. What a function below could not return ends the script
with 3, unless a `try` or `retry` stands around some call on the way:

```xsh
proc count() -> Int { load()?; 1 }                # `load` fails
proc work() -> Result[Unit] { let n = count(); Ok() }
let r = work()                                    # ends the script with 3
let s = try { work()? }                           # `s` is an `Err`
```

- **What a function returns.** `Result[..]` counts, and so does a proc that doesn't say what it returns, for its own
  failures and those of its cleanup. A pure function that doesn't say so doesn't count, nor do `Unit`, an optional, `Any`
  or any other type.
- **Streams.** A failure in a producer comes out where the next item is pulled, as if a `?` stood there. So it is the
  own failure of the function that pulls, whatever kind it was in the producer, but a fault stays one.
- **Where the value stands** makes no difference: an argument, a condition, a text, a match arm, a comprehension, a
  callback. A failure keeps its kind on the way out of a callback and of a map, on threads too. What the jobs of a map on
  threads have printed is dropped if the map fails with a failure passed up, a fault or an `exit`. After a job's own `?`
  the output up to and with that job stays.
- **A default argument** belongs to the function called, not to its caller: what fails there is passed up if that
  function doesn't return a `Result`.
- **Blocks, loops, `if`, `match`, `cd`, `env`, `ctx`, `tempdir`, `with` and `within`** don't take a failure. A `within`
  takes only the end of its own time.
- **`??` and a handler** take the `Err` of the value before them, and nothing that is passed up.
- **`defer`** fails its own scope. After an earlier failure, what it meets is only reported, an `exit` too.
- **Modules** make no difference, those of `module.load` neither.
- **The script** ends with 3 for each failure that reaches its top, after its `errdefer`.

## 12. Not covered

- More than one round of a loop, more than two attempts of a `retry`, a producer that yields twice.
- A signal that a job of a parallel map sends with `process.kill`, and one that arrives between two of its statements:
  which comes first is chance.
- SQLite, `time.measure`, `run_in_namespaces`, `pid1` and the waits of network jobs, which look at signals in their own
  ways. Of the network waits only `accept` and `recv` are run.
- A command that waits for a FIFO to open: XSH itself waits there for good, in cleanup and with `run.status`.
- Reading standard input in a map on two threads, or when there is input. A signal while a module loads.
- A hook's own `--pre-cancel` time, in the model. The effects have 0 ms and 60 s.
- A `within` as a statement in a `try` or `retry` of a function, and an `exit` out of a `within ... ?` in one: XSH at
  the target can't compile either.
- `main` calling itself. Top-level statements beside a `main` other than the leading `defer` and `errdefer`.
- HUP without a hook, in the model: XSH and zxsh don't catch it, so the scripts of the sets send it only with a hook.
- Two things within 80 ms of each other, such as a signal and the end of a time limit: which comes first is chance. The
  sets leave such scripts out, and the files with their names can't name one.
- A loaded module that loads another one, and streams, constants or a hook of its own.
- A `main` that gives nothing or a number back, and functions that call themselves, except in `cases/`.
- Messages on stderr. Apart from section 10 only the printed words and the status are compared, and for a map on two
  threads not in which order the output of its commands and of `print` come.
