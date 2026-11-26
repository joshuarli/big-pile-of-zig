# shakedown (port)

Test-only fault injection over a real `std.Io`, ported from
`pedronaugusto/shakedown` at `30e11346e853b9b76beb1f659f07cbca2c18040e`.
The byte-for-byte pinned source is kept in `donor/`; the maintained modules in
`src/` are what consumers import.

## Contract

`FaultIo.init(gpa, base, options)` allocates an `Io` wrapper. Calls and
`operate` operations are counted and stepped; a plan can inject an error, a
short transfer, a cancel, a lost answer, a delay or an allocation refusal at a
chosen step or n-th call. `FaultIo.io()` returns the `Io` to hand to code under
test, and `count`, `fired`, `trace` and `faultsNotMade` report what happened.
The wrapper does not change the base's task model; it is safe to share.

`everyFault(gpa, base, context, options)` runs the context once clean, then
once per fault that applies at every clean-run step. The context supplies
`setUp(fio)`, `run(io)`, `check(io, result, injected)` and `tearDown()`. A
faulted run is held to the clean run's calls up to the fault's step; a
divergence fails the sweep as `Nondeterministic`. The returned report names
the seed, every injected site (step, call, fault), the run count and any
failure with its trace. `EveryFaultReport.deinit` releases the report.

`tests/fault_sites.zig` is the acceptance sweep: a staged write, sync and
rename through zio's `Io`, where every failure either leaves no destination or
a complete one.

## Differences from the donor

- The donor's `Sim`, shuttle fibers, `Clock`, allocators, crash replay,
  exhaustive schedule search and shrinking are not part of this import. The
  sweep uses the caller's real `Io`; it has no `sim` option.
- The donor's aegis scalar and lock types are replaced by a small local layer
  over `std.atomic.Value`, `std.Io.Mutex` and `std.Io.futexWait`, so no
  second synchronization package enters the graph. The layer lives in
  `src/aegis.zig`; it is not a public API.
- `EveryFaultReport` gains `seed` and `sites` so a sweep prints each injected
  fault with the seed that reproduces it.
- The donor's `stall` waits on a futex of the base `Io` rather than on an
  aegis condition; cancellation behavior is unchanged.

## License

MIT; see `LICENSE`. The donor's own license and README are in `donor/`.
