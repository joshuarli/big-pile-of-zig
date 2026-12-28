# BPOZ-317: native Linux sparse-copy parity

Disposition: **native Linux x86-64 regular-file qualification passes**. No new
macOS execution or Linux aarch64 proof is claimed; the existing macOS
observation is unchanged (four file hashes identical before/after replay and
to the prior recorded manifest).

The sibling fixture records a real sparse regular file with the exact pinned
Rust foundation `88c37ad65c5261e6b0ca11ace62347496119a425`. The source-built
musl x86-64 debug XSH was verified as static PIE (no PT_INTERP or DT_NEEDED);
its binary SHA-256 is
`e2af25cc75532eae175278a00f3cb28ca0d48ee7361b3e5b13a912b3ec4e24ec`.
The fixture's independent `SEEK_DATA/SEEK_HOLE` witness on the actual
filesystem observed a 4,194,304-byte file with a gap 4096..4190208.
The actual oracle recorded and checked status 0, five true lines, no stderr
and an equivalent persisted effect (expected SHA-256
`20858a3d8345effa6fc5eb0895411a80e71ca87616ef9970d92b76fa4387a4c1`).
The explicit Linux musl target separates host proc macros from static target
linker flags. The ancient CLI does not support `--version` (recorded rc2);
the exact source checkout, cargo lock, compiler, target and product digest
are the identity instead.

The source foundation lock points at the historical x86 native OCI image
`oci.17166969.xyz/xsh/test@sha256:fed05abfa97c947798fd88621278a2ecd9c7334a840ac638a2c7719b461bb0c6`.
Its locked Dockerfile was recovered on `42373ea5`; the later source checkout
differs by the owned Git/PATH update. This is use of that source's pinned
native donor, not reproduction of the later Dockerfile.

Recording [run 52241224542](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52241224542)
actually passed rootfs, but the full registry detected an aggregate 150→151
count, so that first report remains failed. The final exact source
`e1c00c0c162245b8f3a28b1155d66576f7c07e48` (tree `59670b61f69b1a71d8a8db37f27159f5b6c8e00d`) retained the genuine recorded bytes and corrected
the two aggregate assertions. The second [native replay 52242561997](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52242561997)
verified the earlier source-bound record artifact and unchanged oracle/fixture
inputs rather than needlessly rebuilding Rust. Zig 0.17.1 ran the full rootfs
unit/contract suite and registry, actual Linux sparse row passed, both command
statuses zero, and the original Mac fixture hashes were preserved.

Replay artifact 18028568319 (25702 bytes), SHA-256
`6457e01814b1281c48fb98a20b5664b39a3754ae5e085ba2a3d9f36c662b984b`,
was independently downloaded, checked for archive CRC, embedded prior artifact
digest, expected digest, explicit completion marker, actual statuses and
Mac-preservation receipt. See the adjacent JSON for exact inputs, runner,
source blobs, oracle log and replay log. Zig's test harness prints a
`failed command` annotation after ordinary stderr; the explicit command
statuses, registry and actual named fixture verdict are the decisive evidence.
