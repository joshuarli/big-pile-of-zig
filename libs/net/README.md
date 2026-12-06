# net

A bounded network runtime for zio. It owns admission, one deadline, phase
cancellation and terminal completion; protocol work lives in callbacks.

## Contract

- `Runtime.init(allocator, .{ .max_active, .max_pending })` bounds admitted
  work. `submit` returns `error.AdmissionRejected` once
  `max_active + max_pending` operations are admitted, and no callback runs for
  the rejected operation. If the I/O runtime cannot dispatch concurrently,
  `submit` returns `error.ConcurrencyUnavailable` and releases the admission.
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
- `Counters` exposes task, timer, resource, completion and reclamation
  activity. A `Handle` owns one completed result until `Runtime.retire`;
  repeated `wait` calls observe the same result while that ownership is valid,
  and a retired or reclaimed handle reports `error.InvalidHandle`. An
  operation is reclaimed only after its terminal completion, callbacks,
  timers and race tasks have drained, so storage tracks live or deliberately
  retained ownership rather than total history.
- `Runtime.quiesce(io)` reclaims retired, drained operations and waits for
  outstanding work and timers. `Runtime.quiesceResult(io)` performs the same
  work and reports `.drained` with the reclaimed count, `.incomplete` with
  retained counts while valid handles remain, or `.timed_out` with live work
  counts when the polling budget expires.
- `bounded` holds the ported zurl read limits: a stall deadline on a fill, a
  maximum line length, and an exact byte count with a short-stream error.
  `tcp.Pipeline` supplies real DNS, connect, handshake and transfer phases.
- `dns.buildQuery` writes one RD=1 A or AAAA question with no OPT record.
  `dns.lookup` sends it over UDP to an explicit server, accepts only a reply
  from that peer with a matching ID, and returns the address records with
  their owner name, TTL and formatted value. CNAME answers are skipped, so a
  chain resolves to the owner of its terminal address record. The response is
  bounded by a caller-owned buffer and by `dns.max_records`.
- `dns.parseResponse` rejects a short header, an ID mismatch, a non-response,
  a truncated reply, NXDOMAIN, server failure, other rcodes, a reply whose
  single question is not the one asked (name compared without case, type and
  class `IN`), malformed names, compression loops and short records. `dns.parseServer` accepts `ip:port`,
  `[v6]:port`, a bare IP (port 53) or a hostname resolved through the caller's
  `Io`.
- `dns.Pipeline` runs a single query as the runtime's DNS phase. It passes
  `Operation.deadline` to the UDP receive, so the same absolute deadline that
  covers admission, connect and transfer also bounds DNS. A deadline or an
  explicit cancellation closes the socket and yields one terminal result.
- `dns.resolveHost` is the no-server path: it filters `Io` host resolution by
  the requested family and keeps it separate from explicit UDP queries.
- `resolver` holds XSH's platform-resolver paths. `resolver.hostAddresses`
  returns every distinct `getaddrinfo` address in resolver order, kept to a
  family; an IP literal answers itself. With a `resolver.Limit` the call runs
  on a worker thread and the caller returns `error.TimedOut` at the limit;
  the worker keeps the platform call and frees its own state with the
  limit's thread-safe allocator. `resolver.reverse` asks `getnameinfo` for
  a required name. `resolver.parseNameservers` reads the `nameserver`
  entries of `resolv.conf` text. `resolver.parseServer` parses an explicit
  server as XSH does: `ip:port`, `[v6]:port`, a bare IP on port 53, or
  `host[:port]` through `getaddrinfo`. `resolver.parseIp` and
  `resolver.formatIp` follow XSH's address spelling. A failed platform call
  fills a `resolver.Diagnostic` with the platform message or errno. These
  paths need libc and return `error.Unsupported` without it.

## Differences from XSH

- XSH's `NetRuntime` owns its transport driver, file lane and evaluator-facing
  `NetJob` values. This library exposes phases over `std.Io` and leaves job
  values, trace buffers and file staging to the caller.
- XSH's `NetJob` values are evaluator-owned without an explicit retirement
  step. Here a `Handle` is an ownership token: the caller retires it to allow
  reclamation, and a stale handle cannot read a reclaimed result.
- XSH's per-phase flags (`dns_timeout`, `connect_timeout`, `tls_timeout`,
  `headers_timeout`, `body_idle_timeout`) narrow distinct waits. Here one
  deadline spans the whole operation, and `bounded.stallTimeout` narrows a
  transfer wait without widening the operation deadline.
- Resources are registered explicitly rather than inferred from a transport
  type; that is what lets a late connection be closed without a second
  completion.
- XSH derives a query ID from a hash of the name, type, server, process id and
  clock. Here the caller supplies `id`, or `Pipeline` uses a fixed default, so
  a replay is deterministic; a fixture echoes the ID just as a real server
  does.
- XSH accepts only the first datagram from the configured peer. This resolver
  does the same: no retries, no TCP fallback, no EDNS0 and no DNSSEC. A
  truncated datagram is an error, not a reason to reconnect.
- `dns.resolveHost` returns one `Io`-resolved address rather than XSH's full
  `getaddrinfo` list, because `Io.net.IpAddress.resolve` exposes one address.
  `resolver.hostAddresses` is the full list.
- XSH reports a malformed reply with its DNS library's decoder message; this
  library returns a distinct error per defect and leaves the wording to the
  caller.

## Provenance

`donor/zurl/lib/zurl-net/bounded.zig` is an unmodified snapshot of
`LilithSemi/zurl@05e334d` (Apache-2.0). The maintained port is `src/bounded.zig`;
its zurl `Connection` and `tcp` imports were replaced by runtime callbacks.
