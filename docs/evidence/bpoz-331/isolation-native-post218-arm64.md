# BPOZ-331 exact post-218 native ARM64 isolation witness

Actual native ARM64 source qualification of the stronger named abstract
AF_UNIX stream alternative passes, alongside the original unchanged Python
socketpair probe and original native Zig isolation consumer. This is not a
generic socketpair equivalence claim and not an ARM64 full native XSH
parity inventory. No caller switch, product release or reference pin move.

[Native run 52246522457, job 161567739451](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52246522457)
built exact Rust source b293 (tree0bc50ffddcef2dda4f770373a394a0fd36e72438)
in its own locked OCI test image (actual Linux arm64 image), original
verification profile with native aarch64-musl compiler target, no release
substitute. It built the exact Zig graph candidate8dbf435a7395f410bd80535aa3b8144b60ff22da
(tree6cbf2fb53e5944a5047bc7dd11f5e8c81dfe6887), pinned native Zig 0.17.1,
ReleaseSafe, native-tests, aarch64-linux-musl, with exact source-version
forwarding. It restored the actual prior qualified native ARM64 image
sha256:c3b805353f3a40d00590ae63c377cbc5f8c496361152efd5f93e8429fd4b9255.
The existing source isolation gate recipe, Python probe, shim and Zig
consumer blobs match the earlier successful native image source.

The exact source-bound six products artifact18030941624 (97,772,302 bytes,
SHA-256 b6729e65b3ca49cfc87fcf37ca06786307bb0ae581152047dbf0eb556f7875d3)
was independently downloaded and every member CRC checked while streaming
every full product hash. All six are native static AArch64 ELF, no PT_INTERP
or DT_NEEDED; each interpreter/test runner's actual build receipt has the
musl startup symbol and no glibc startup symbol. The actual bytes and
provenance match the witness archive's before/after hashes exactly.

Witness artifact18029598968 (24,370 bytes, SHA-256
db029b6da376f741e0ac3bfdcbb00fd6ffdd4c60832ed1afc3dff27ab51a2604)
was independently downloaded, CRC checked and all exact source, product,
fixture, original gate and alternative control receipts inspected.
Original native ARM64 musl profile 1/1 pass, 0 emulated/cross/fail/skip/
unavailable. Independently changed nested net and mount namespaces, only
loopback, empty main routes and external IPv4 route lookup refused rc2,
marker hidden inside and restored outside. Original Python and independent
named-stream byte-exchange controls both status0; source Rust and candidate
Zig probe exact successful output/no stderr/status0. Both outer guarded
negative controls per runtime exact refusal/no stdout/status1. Raw terminal
marker and container status0. Full actual source provenance and receipts
are in adjacent JSON.

The matching exact post-218 x86 evidence already exists. Further caller
integration requires the independently qualified reference and a coherent
bootstrap contract; this evidence alone does not change production.
