# process

`Child.releasePid(io)` closes parent streams and transfers waiting to the caller without signalling the child. Finish concurrent operations first.

XSH process, job and terminal semantics over `std.Io`, ported from
`pedronaugusto/conduit` at `17c3270` and `rockorager/rush` at `1da97fb`.
Byte-exact donor snapshots are in `donor/`; the maintained modules in `src/`
are what consumers import.

## Supported targets

macOS arm64 and Linux x86_64 and aarch64. Other targets fail at compile time
rather than compiling a partial implementation.

## Contract

`Child.spawn(gpa, io, options)` starts a POSIX process with a private status
owner. `argv[0]` is searched on `PATH` unless it contains a `/`. The default `.supplied`
argv-zero policy passes the supplied name to the child; `.resolved_executable`
passes the absolute path of the candidate that starts successfully. Every stream
can be inherited, ignored, a pipe or a borrowed `Io.File`. `inherited_file`
borrows one open descriptor numbered at least 3 and passes it at the same number
to the child without changing the parent's descriptor flags. A child leads its
own process group by default; `.inherited`, `.join` and `.new_session` select
other arrangements, and a terminal can be made controlling or foreground as
part of the spawn. Supplementary groups, uid, gid, umask, inherited signal
dispositions, ignored signals and SIGPIPE are set before `execve`.

All reapers defer to one `Status`. `reap` is the only `waitpid` caller and
publishes one terminal status; `tryWait` and `wait` poll that same owner.
`signal`, `signalGroup`, `cancel` and `cancelGroup` check the owner while a
mutex is held, so cancellation never signals a PID that has already been
reaped. For an inherited process group, `cancelGroup` signals only the child.
For a managed group, `cancelGroup` escalates TERM to KILL even after
the leader's status is reaped, because descendants can outlive the leader.
Stop notifications from `WUNTRACED` are published separately without
consuming the final status.

`output` and `exchange` service stdout, stderr and stdin from the calling
task through one `std.Io.Batch`: each descriptor is nonblocking and is read or
written when the `Io` implementation reports it ready, so a full pipe cannot
deadlock another and no thread is involved. zio drives the pipes from its
event loop; `std.Io.Threaded` polls them. Capture is bounded by
`max_bytes`. A capture buffer grows on demand up to that bound rather than
being reserved up front, and truncation is reported in `Output` only when
the stream produced more than `max_bytes`. `enforcement` chooses what an
overflow or the deadline does to the child. Under the default `.report`,
bytes beyond the bound are read into a fixed discard buffer while the child
still runs. Under `.kill_group`, the first byte beyond the bound on either
captured stream, or the deadline, sends `SIGKILL` to the child's process
group at once (to the child alone when it leads none); capture stops there
and the child is reaped, so the call returns promptly even for a writer that
never stops or ignores `SIGTERM`. That is XSH's capture-limit and timeout
policy. With `.kill_on_overflow`, overflow has the same immediate kill policy.
A timeout returns the still-owned child to the caller for scoped cancellation.
`killGroup` applies the same kill and reap to a child the caller
waits on without capturing, such as one with inherited output. `end` chooses
when a capture that neither overflowed nor timed out is complete. Under the
default `.end_of_file`, it is complete once every captured stream reaches end
of file and the child has exited. Under `.child_exit`, it is complete once
the child exits and what its streams already hold has been read, so a
descendant that keeps a stream open does not hold the call; the exit is
checked every 10 ms while the streams are idle. That is XSH's capture.
A `checkpoint` in the options, or passed to `waitChecking`, runs at least
every 10 ms until the child is reaped and receives the child's status owner,
so the caller can signal the child it owns while it waits; XSH relays a
cancellation signal to the child's process group this way.
An interrupt requested by the checkpoint returns `error.Interrupted` with
the child and its open pipes still owned by the caller. Bytes already sent
to the child stay sent. Collected output is discarded.
`exchange` borrows its input for the call and writes it as the child accepts
it, closing stdin once the input
is written. A child that closes stdin early, or exits without reading it,
abandons the rest of the input without an error, as in XSH; any other write
failure is returned after the outputs are drained. A timeout ends capture,
marks the result as timed out and uses the same absolute deadline for the
child-status wait, so the deadline bounds the whole exchange rather than only
the output loop.

### Cleanup policy

Any completion path — success, deadline, broken pipe, read failure,
allocation failure, task cancellation — cancels the batch's pending
operations before closing stdin and the captured output descriptors, so no
operation can observe a reused descriptor, and leaves the child with its one
status owner. Task cancellation interrupts the batch wait itself, so cancelling
the task that owns an exchange releases it with no operation deadline, both
after captured outputs reach EOF and when outputs are not captured at all.
Under `.report`, a timed-out capture takes one non-blocking status
observation; it never waits for a child that outlives the deadline, and it
never signals the child: a child still running after the deadline stays owned
by the caller, who may `cancel`, `cancelGroup` or `killGroup` it. Under
`.kill_group`, the result's `term` is the status reaped after the kill.
Under `.kill_on_overflow`, a timeout leaves the output pipes on the child so
the caller can terminate it while its writes still have a reader.
Under `.end_of_file`, output held open by a descendant after the child exits
keeps capture running until the deadline; the result then reports both the
reaped status and `timed_out`. The documented cleanup budget after the
deadline is 100 ms. The non-reading-child regression measures the full
exchange and its cleanup on each run.

`post_fork` holds the precomputed `Setup` for the fork child. Its entry point
takes only a pointer to that immutable structure: no allocator, no mutex and
no `Io` reach the child between `fork` and `execve`. `tests/post_fork.zig`
asserts this structurally and runs the setup in a forked child while the parent
holds an `Io.Mutex`.

`job` carries signal-mask helpers from rush, process-group membership queries,
terminal foreground handoff with `SIGTTOU` blocked, signal-disposition queries
and supplementary-group reads.

## Failure paths

An argument, working directory or environment key or value containing a NUL
byte is refused with `error.ContainsNul` before any descriptor is created,
as Rust's `Command` refuses it for XSH; a C string would silently truncate it.
Pipe and `/dev/null` failures before fork keep their errno, so descriptor
exhaustion is `ProcessFdQuotaExceeded` or `SystemFdQuotaExceeded`, and every
descriptor created so far is closed. Failed post-fork setup writes an
eight-byte record to a close-on-exec pipe; the parent maps it to a typed
`SpawnError` and reaps the child. A file the
kernel refuses to execute (`ENOEXEC`, such as a script without a `#!` line
or an empty file) is `error.InvalidExe`; as in XSH, which fails such a
command with `exec-format`, it is never retried through `/bin/sh`. Short reads,
`EINTR`, broken input pipes, child stops, cancellation after reap, bounded
capture, non-terminal descriptors, NUL refusal and spawning under descriptor
exhaustion are covered by the tests; the last two come from Node's
`test-child-process-reject-null-bytes` and `test-child-process-emfile`.

## XSH contract cases

`tests/xsh-contract/process/` holds four cases recorded from XSH at the pinned
baseline by `scripts/xsh-oracle.sh`: stream ownership on early break, stream
completion, process-group leadership and failed spawn hygiene. Their origins
are named in each `case.zon`. `libs/process/tests/xsh_replay.zig` replays each
observation against this implementation.

## Differences from XSH and the donors

- The interpreter and its stream types stay outside this package; callers
  map captured bytes to XSH values themselves.
- Conduit's reactor, aegis scalars, cgroups, supervisor tree and Windows
  backend are not imported. Over `std.Io`, concurrent draining uses
  non-blocking descriptors and the caller's task rather than a second runtime.
- XSH fails with `capture-limit` or `timeout` after killing the process
  group, and ends a capture when the child exits. This package does both
  under `.kill_group` and `.child_exit` and reports truncation and
  `timed_out`; naming the failure is the caller's. The defaults `.report`
  and `.end_of_file` instead leave the child running for the caller and wait
  for every captured stream to reach end of file.
- Input is a borrowed byte slice. XSH materializes command input as `Bytes`
  before spawning, so no reader-fed input entry point exists.
- Rush's editor, event loop, SQLite and shell evaluator are not imported; only
  the host primitives named above are ported.

## License

MIT; the donors' licenses and READMEs are retained under `donor/`.
