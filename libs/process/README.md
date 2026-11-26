# process

XSH process, job and terminal semantics over `std.Io`, ported from
`pedronaugusto/conduit` at `17c3270` and `rockorager/rush` at `1da97fb`.
Byte-exact donor snapshots are in `donor/`; the maintained modules in `src/`
are what consumers import.

## Supported targets

macOS arm64 and Linux (glibc and musl) POSIX targets. Other targets, including
Windows, fail at compile time rather than compiling a partial implementation.

## Contract

`Child.spawn(gpa, io, options)` starts a POSIX process with a private status
owner. `argv[0]` is searched on `PATH` unless it contains a `/`. Every stream
can be inherited, ignored, a pipe or a borrowed `Io.File`. A child leads its
own process group by default; `.inherited`, `.join` and `.new_session` select
other arrangements, and a terminal can be made controlling or foreground as
part of the spawn. Supplementary groups, uid, gid, umask, inherited signal
dispositions, ignored signals and SIGPIPE are set before `execve`.

All reapers defer to one `Status`. `reap` is the only `waitpid` caller and
publishes one terminal status; `tryWait` and `wait` poll that same owner.
`signal`, `signalGroup`, `cancel` and `cancelGroup` check the owner while a
mutex is held, so cancellation never signals a PID that has already been
reaped. `cancelGroup` escalates TERM to KILL for the process group even after
the leader's status is reaped, because descendants can outlive the leader.
Stop notifications from `WUNTRACED` are published separately without
consuming the final status.

`output` and `exchange` drain stdout and stderr concurrently from the calling
task using non-blocking reads, so a full pipe cannot deadlock the other.
Capture is bounded by `max_bytes`; excess bytes are discarded while the child
still runs, and truncation is reported in `Output`. `exchange` writes input
from a separate OS thread through a non-blocking stdin descriptor. The writer
returns on a broken pipe or when the caller asks it to stop, and closes that
descriptor itself. A timeout ends capture, marks the result as timed out and
uses the same absolute deadline for the child-status wait, so the deadline
bounds the whole exchange rather than only the output loop.

### Cleanup policy

Any completion path — success, deadline, broken pipe, read or setup failure,
allocation failure, task cancellation — settles the writer, its descriptor,
the captured output descriptors and the child status before returning. The
writer checks its stop flag between writes and backs off for one millisecond
when the pipe is full, so joining it is bounded. The final wait for writer
completion is a cancellable `Io.sleep`, so cancelling the task that owns an
exchange releases it even with no operation deadline, both after captured
outputs reach EOF and when outputs are not captured at all. Closing the output descriptors
does not block because they are non-blocking. A timed-out capture takes one
non-blocking status observation; it never waits for a child that outlives the
deadline. The documented cleanup budget after the deadline is 100 ms. The
non-reading-child regression measures the full 100 ms exchange and its cleanup
on each run.

`post_fork` holds the precomputed `Setup` for the fork child. Its entry point
takes only a pointer to that immutable structure: no allocator, no mutex and
no `Io` reach the child between `fork` and `execve`. `tests/post_fork.zig`
asserts this structurally and runs the setup in a forked child while the parent
holds an `Io.Mutex`.

`job` carries signal-mask helpers from rush, process-group membership queries,
terminal foreground handoff with `SIGTTOU` blocked, signal-disposition queries
and supplementary-group reads.

## Failure paths

Failed post-fork setup writes an eight-byte record to a close-on-exec pipe;
the parent maps it to a typed `SpawnError` and reaps the child. Short reads,
`EINTR`, broken input pipes, child stops, cancellation after reap, bounded
capture and non-terminal descriptors are covered by the tests.

## XSH contract cases

`tests/xsh-contract/process/` holds four cases recorded from XSH at the pinned
baseline by `scripts/xsh-oracle.sh`: stream ownership on early break, stream
completion, process-group leadership and failed spawn hygiene. Their origins
are named in each `case.zon`. `libs/process/tests/xsh_replay.zig` replays each
observation against this implementation.

## Differences from XSH and the donors

- The interpreter and its stream types stay outside this tree; callers map
  captured bytes to XSH values themselves.
- Conduit's reactor, aegis scalars, cgroups, supervisor tree and Windows
  backend are not imported. Over `std.Io`, concurrent draining uses
  non-blocking descriptors and the caller's task rather than a second runtime.
- `ENOEXEC` fallback through `/bin/sh` is not implemented; the spawn reports
  `error.InvalidExe` instead.
- Timeouts end capture; they do not automatically escalate to process-group
  cancellation. Callers that need escalation use `cancel`/`cancelGroup`.
- Rush's editor, event loop, SQLite and shell evaluator are not imported; only
  the host primitives named above are ported.

## License

MIT; the donors' licenses and READMEs are retained under `donor/`.
