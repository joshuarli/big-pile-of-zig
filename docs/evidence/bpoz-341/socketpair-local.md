# BPOZ-341 anonymous socketpair capability

The initial socketpair candidate `471c2c2a76757d46adaed61fead9d6a900d588f5` and
independently verified oracle-suite CI wiring `09d8ab33dcff5d70606d11eb86ebab6868f7c9a4`
have disjoint paths on the common parent `e8b74537b787c7c673294cc74c6d034f74e32872`.
They are combined for a single normal native CI qualification; this
adds no workflow or qualifier job and deletes no frozen Python oracle. The frozen legacy
`probe.py` (blob `02bb72e48343a497404894ab023c9c46bc4710a0`)
uses real anonymous `socket.socketpair(AF_UNIX, SOCK_STREAM)`; the
admitted XSH `probe.xsh` (unchanged
`455d16efd2167ac1db605a3eced391823e9c47e3`) exercises a distinct
owned abstract named AF_UNIX stream. Do not treat one as the other.

The exact published b293 native XSH API has `linux.socket`, bind,
listen, connect and descriptor read/write, but no `linux.socketpair`,
`unix.socketpair` or other socketpair search result. Zig 0.17.1's
`std.Io.net.Socket.createPair` options currently expose only
`IpAddress.Family`; its actual Threaded implementation selects
`AF_INET` or `AF_INET6`, not `AF_UNIX`. The existing Linux-only
Zig qualification consumer is therefore the narrowest honest seam.

The candidate creates a real anonymous
`std.os.linux.socketpair(AF.UNIX, SOCK.STREAM | SOCK.CLOEXEC |
SOCK.NONBLOCK, 0, ...)`, verifies distinct unnamed AF_UNIX endpoints
and actual close-on-exec (`F_GETFD`) and nonblocking (`F_GETFL`
with the target `linux.O.NONBLOCK` mask) flags, exchanges the original four-byte `peer`
payload and a reverse four-byte `back` payload, bounds short reads/
writes and EINTR handling, explicitly closes one endpoint and checks
EOF on the other, then closes the remaining endpoint. Both closed
descriptors must report BADF; defers release either owned descriptor
on any earlier failure. No new process or dependency: it runs inside
the already existing Zig consumer. The existing XSH named AF_UNIX,
loopback, external-egress negative, source-visibility checks and
original child-status consumer are unchanged.

The consumer prints its explicit anonymous socketpair success only
after both peers close. Each original fresh and relocated isolated
stage requires this exact success line once, as well as the existing
Zig/XSH success lines and fresh compiler cache check. Only then does
the stage record
`gate-linux: isolation fresh anonymous AF_UNIX socketpair PASS`
or its relocated counterpart in retained `isolation.log`. The
original aggregate success and sentinel still gate the overall
result. The outer preflight remains unchanged and does not claim an
anonymous pair; the actual existing inner profiles must prove it.

## Actual local unprivileged controls

- Pinned native Zig 0.17.1 binary SHA-256
  `54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35`,
  toolchain lock `62b8b88311d7c82d1ae56aa4c5dd474def263622`
  (AMD64 archive pin
  `ad95fc0936d90300fbedd1f58afc65ff58bc1a51b14b15dc5e9354eacf4ad335`).
- Exact final candidate `main.zig` SHA-256
  `fb505190937077c6bacdfd707df1b30c900bc1a704ab54acd22b1e8652508c02`,
  `gate-linux.sh` SHA-256
  `cd6a68b868b17c53f8d1e0556aee2912b598639eb307937f9afbde28495c9587`.
- `zig test main.zig -target x86_64-linux-musl -O Debug` actual
  owned socketpair test passed 1/1, with 64 successive actual pairs,
  actual close-on-exec and nonblocking flags, bidirectional exchange,
  EOF and both closed FD checks
  per pair. The observed final cached native static ELF64/x86-64
  test product was 14,924,306 bytes, SHA-256
  `4e858fadc6d66361f96e68a0ba1856194f66fbb10826fde7b5ec0534bb6fe9e8`,
  no PT_INTERP. The complete candidate consumer also passed
  `zig build-exe main.zig -target x86_64-linux-musl -fno-emit-bin`
  and `zig fmt --check`; shell syntax passed.
- The unchanged exact Python `check_unix()` subroutine was separately
  executed 64/64 times using actual anonymous AF_UNIX pairs, no
  external-connect test. This establishes the original property
  independently of XSH.
- The unchanged XSH named-stream function was locally checked, but
  the unprivileged environment refused its standalone invocation with
  `Operation not permitted (os error 1)`. No retry, workaround,
  privilege change, sandbox setup or egress probe was attempted.
  The existing native AMD64/ARM64 isolated proof already qualified
  the XSH named stream, loopback and original restriction checks.
  The local anonymous pair result is additional capability-only
  evidence, **not** a native sandbox pass.

The combined candidate's existing normal CI already has the native
AMD64 and ARM64 isolation-M0 shard and aggregate evidence job. Both
actual isolation logs must retain one fresh and one relocated anonymous
socketpair marker, and the unchanged outer/inner success/negative and
sentinel contracts; the aggregate must independently pass the 173
maintained oracle controls and original production validators. Verify
these exact native shard artifacts and aggregate receipts before
retiring the frozen Python helper files. No separate hosted proof,
full matrix repetition, new workflow, or Python deletion is part of
this candidate. The local named-stream refusal remains recorded and
does not imply any new local sandbox capability.
