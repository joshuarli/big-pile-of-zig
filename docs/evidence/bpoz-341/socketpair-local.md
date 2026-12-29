# BPOZ-341 anonymous socketpair capability

Source parent `e8b74537b787c7c673294cc74c6d034f74e32872`, separate from the additive
native oracle suite and its aggregate wiring. The frozen legacy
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
and close-on-exec flags, exchanges the original four-byte `peer`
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
  `a2713c77a19ba48bf1d1fe0fc0850783934144a25f4567c5ca426ee1c4ed573f`,
  `gate-linux.sh` SHA-256
  `cd6a68b868b17c53f8d1e0556aee2912b598639eb307937f9afbde28495c9587`.
- `zig test main.zig -target x86_64-linux-musl -O Debug` actual
  owned socketpair test passed 1/1, with 64 successive actual pairs,
  independent bidirectional exchange, EOF and both closed FD checks
  per pair. The observed final cached native static ELF64/x86-64
  test product was 14,924,603 bytes, SHA-256
  `3230eda712325a0c938110969d4660f9c26447576eea997ffc9732163f88b296`,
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

Next actual qualification requires the original bounded native
isolation-only profile on AMD64 and ARM64 to retain one exact anonymous
socketpair marker for fresh and one for relocated, plus all unchanged
outer and inner success/negative receipts. Do not rerun the full
package matrix solely for this test and do not remove the frozen
Python socketpair oracle before this actual native proof. The
separate maintained oracle suite and its CI wiring remain separate.
