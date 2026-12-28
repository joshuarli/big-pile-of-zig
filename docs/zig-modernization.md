# Zig modernization

What Zig changed in 2026, where this repository stands on it, and what its own code
still has to justify. Production is Zig 0.17.1 (`docs/toolchain.md`). The development
compiler 0.18.0-dev.2026+93ba569b8 is tested in a lane of its own, which builds no
product and is never a fallback.

The campaign started at `b7cef9ea1`. Its first aim is less code to maintain.

## Coverage

"In 0.17.1" was checked by compiling a sample or reading the pinned standard library.
Dates and links are those of the [2026 devlog](https://ziglang.org/devlog/2026/).

| Upstream change | In 0.17.1 | State here |
| --- | --- | --- |
| Apr to Jun: `std.Io` passed by the caller | yes | Compiles, partly adopted. Libraries take `io`; global or self-made runtimes remain in `stdx.stdio`, `walk`, `testingx` and a few drivers |
| Feb 13: `Io.Evented` on io_uring and GCD | yes, experimental upstream | Deliberate divergence: `vendor/zio` stays until upstream finishes error handling and the missing functions ([31199](https://codeberg.org/ziglang/zig/issues/31199), [31200](https://codeberg.org/ziglang/zig/issues/31200)) |
| Mar 10: type resolution | yes | Adopted with the compiler |
| May 26: configurer and maker, cached configuration | yes | Adopted through `addPassthruArgs`. `grpc` and `protobuf` still carry a fallback to `b.args` for older compilers, which can go |
| Jun 25: `@bitCast` by logical bits | yes ([35711](https://codeberg.org/ziglang/zig/pulls/35711)) | Compiles. The casts between arrays, vectors and integers still need a review by hand |
| Jun 30: package management in the build system | yes | Adopted. No build downloads anything |
| Aug 27: `ArrayList.lockPointers` | yes | Available. The first audit of the libraries found no place that needed a lock |
| Oct 13: `zig build --print-tree` | no | For 0.18. May replace part of `build/graph.zig` |
| Oct 20: metadata for naked packages | no | Does not apply: every package has a manifest |
| Oct 24: operators without an order ([30160](https://codeberg.org/ziglang/zig/pulls/30160)) | no | Missing: 0.18 refuses about 600 expressions that 0.17.1 accepts |
| Dec 4: one version per package fingerprint ([37435](https://codeberg.org/ziglang/zig/pulls/37435)) | no | For 0.18. Compare with the export checks before removing any of them |
| Dec 21: assignments as nested bodies ([37535](https://codeberg.org/ziglang/zig/pulls/37535)) | no | For 0.18, where it makes code clearer |
| Dec 24: new float parsing and formatting ([37793](https://codeberg.org/ziglang/zig/pulls/37793)) | no | For 0.18. To be compared with 0.17.1 and with the C library |
| SPIR-V, Windows native API | yes | Does not apply |

## Allocation failure

A function that allocates has a test that makes each of its allocations fail. See
[test accounting](testing.md#allocation-failure).

## Code that must justify itself

| Code | Lines | Why it is here |
| --- | --- | --- |
| `libs/stdx` | 42,500 | Reviewed against Zig 0.17.1 and external consumers; 26 of 44 public modules have no direct repository user but retained public/semantic obligations |
| `vendor/zio` | 82,900 | Cancellation and evented I/O for ZXSH and its libraries. See `Io.Evented` above |

BPOZ-336 closed after PR #215: 110 net maintained physical lines removed across
10 files, one eager docgen→stdx dependency and one internal fmt→static_map edge
removed, no public declarations removed. The original package's 42,631 lines
include 12,950 lexical test-block lines and 8,172 non-test comment/blank lines;
only 14,309 residual lines are even an upper bound on implementation. External
users and exact semantics justify retaining the no-direct-use exports. Native
Linux AMD64/ARM64 qualification passed 19 shards with every required lane and
profile exactly once. Focused tests and independent differential controls are
archived at the evidence branches for #215. The additional priority-queue
standard-library reuse candidate passed exact parity but showed inconclusive
high-noise runtime measurements and adverse update/legacy trends, so the
incumbent compact heap remains. Revisit only with quiet matched evidence.

Add a row when a review keeps something, with the evidence.
