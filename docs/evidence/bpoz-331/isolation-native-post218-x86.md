# BPOZ-331: exact post-218 x86 native isolation reproof

The new exact experimental candidate `8dbf435a7395f410bd80535aa3b8144b60ff22da`
(tree `6cbf2fb53e5944a5047bc7dd11f5e8c81dfe6887`) passed the previously
accepted stronger named abstract AF_UNIX stream witness, preserving the
original Python socketpair and original Zig isolation consumer. This is
separate from full native parity qualification; no caller switch or
canonical promotion. Native ARM64 work remains separate.

[Run 52246763059, job 161568510282](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52246763059)
restored the same exact prior pinned x86 qualification image
`sha256:61dc9a578997fdf35d5ece06cc73a49e9757a842c9ac096a250cce2760ef30ba`.
It authenticated the independently source-built Rust b293 reference archive
17962940897 and actual exact post-218 graph-built candidate archive
18027959571 (build gate0, non-production build-only marker), verified all six
native product byte hashes before and after, and ran the unchanged original
isolation profile on the exact post-218 source. Actual Zig 0.17.1 native
x86_64-musl result: 1/1 pass, no fail, skip, unavailable or emulation.
Outer no-network is only containment; independent nested net and mount
namespaces changed, only loopback, empty IPv4/IPv6 routes, external IPv4
route lookup refused rc2, hidden marker not visible inside and restored
outside. The original Python socketpair and independent named abstract
stream probes both actually passed. Rust XSH and ZXSH both emitted exact
pass output with rc0/no stderr; the visible-source and no-opt-in negatives
for both emitted the exact refusal and rc1/no stdout. The explicit terminal
marker confirms original and alternative gate pass.

Artifact 18028514607 (14925 bytes), SHA-256
`0200beefbea28db8b076255b467a56069d5dbf9c9d277e6065b24c2cc48e70c6`,
was independently downloaded, CRC checked, and all exact raw statuses,
source/product/fixture identities, namespace/route receipts, outputs, and
terminal markers as well as six artifact-bound product hashes verified.
The adjacent JSON retains the actual receipts. This does not claim generic
socketpair equivalence or full ARM/native parity.
