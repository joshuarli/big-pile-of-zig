# net

A bounded network runtime for zio. It owns admission, one deadline, phase
cancellation and terminal completion; protocol work lives in callbacks.

## Contract

- `Runtime.init(allocator, .{ .max_active, .max_pending })` bounds admitted
  work. `submit` returns `error.AdmissionRejected` once
  `max_active + max_pending` operations are admitted, and no callback runs for
  the rejected operation.
- `submit` converts the caller's `std.Io.Timeout` to an absolute deadline at
  admission. The same deadline covers admission waiting, DNS, connect,
  handshake and transfer. Time spent queued does not extend it.
- Each accepted operation runs its four `Steps` callbacks in order. A deadline,
  an explicit `cancel`, or a phase error produces one terminal `Result`. The
  `completion.event` is set once; `wait` can be called repeatedly and observes
  the same terminal result.
- Cancellation is observed in every phase: the runtime cancels the race around
  the phase, so an `std.Io` wait in a callback returns `error.Canceled` at its
  next cancellation point. `Completion.phase` records where the operation
  stopped.
- A phase registers a descriptor or buffer with `Operation.registerResource`.
  The runtime releases it exactly once, even when the phase finishes after its
  operation completed and stopped waiting for it.
- `Counters` exposes task, timer, resource and completion activity.
  `Runtime.quiesce(io)` waits until the tasks and timers owned by admitted work
  have drained, so cleanup can be checked after a terminal completion.
- `bounded` holds the ported zurl read limits: a stall deadline on a fill, a
  maximum line length, and an exact byte count with a short-stream error.
  `tcp.Pipeline` supplies real DNS, connect, handshake and transfer phases.

## Differences from XSH

- XSH's `NetRuntime` owns its transport driver, file lane and evaluator-facing
  `NetJob` values. This library exposes phases over `std.Io` and leaves job
  values, trace buffers and file staging to the caller.
- XSH's per-phase flags (`dns_timeout`, `connect_timeout`, `tls_timeout`,
  `headers_timeout`, `body_idle_timeout`) narrow distinct waits. Here one
  deadline spans the whole operation, and `bounded.stallTimeout` narrows a
  transfer wait without widening the operation deadline.
- Resources are registered explicitly rather than inferred from a transport
  type; that is what lets a late connection be closed without a second
  completion.
- Explicit UDP A and AAAA queries are out of scope here (BPOZ-65).

## Provenance

`donor/zurl/lib/zurl-net/bounded.zig` is an unmodified snapshot of
`LilithSemi/zurl@05e334d` (Apache-2.0). The maintained port is `src/bounded.zig`;
its zurl `Connection` and `tcp` imports were replaced by runtime callbacks.
