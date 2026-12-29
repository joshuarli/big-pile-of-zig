# Zig 0.18 float qualification: separate experimental lane

Production remains on Zig 0.17.1. This branch neither builds a BPOZ release nor
changes the toolchain, ZXSH reference pin, or any production qualification gate.

## Historical evidence and a false pass

[Development Zig run 52068968554](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52068968554)
used [source 8e124e85](https://github.com/joshuarli/big-pile-of-zig/commit/8e124e85aa99ad8bbca9ff20cca88cdb92a1a03f)
and checked the upstream minisign signature, archive name and SHA-256 for
`0.18.0-dev.2026+93ba569b8` on each host. The float step actually ran on both.
These are the old glibc, stable-first, best-of-25 diagnostics, not matched
shipping-product numbers:

| Native host | Format, ns/value (stable → next) | Parse, ns/value (stable → next) |
| --- | ---: | ---: |
| Linux x86-64 | 73 → 53 | 61 → 46 |
| Linux ARM64 | 54 → 35 | 41 → 33 |

Both matched all 210,181 emitted rows. Each arm had no f32/f64 parsing,
f64 round-trip or tested shortestness discrepancies. The development compiler
had zero observed f80 misses and fixed-precision disagreements versus one f80
miss and 2,524/123,027/203,867 disagreements in the stable two-decimal,
17-digit and 40-digit checks. These are outcomes for the frozen fixture, not a
claim about all inputs or libc implementations.

**The original package test green is invalid on both hosts.** The actual logs
report ambiguous operator precedence during `development build --help` in
`libs/encoding/gen/layouts/japanese_paged.zig:40:66` and
`libs/encoding/gen/layouts/runs.zig:128:48`.
The discovery pipeline was `development build --help | awk ...`, in a
`#!/bin/sh` script without pipefail. The shell saw the successful awk exit, an
empty discovery list ran zero packages, and empty expected/observed failure
lists compared equal. This is not a package compatibility result. Before using
that package lane, capture and check producer exit first; compare nonempty
exact expected/discovered package IDs; and require one recorded result for
every ID. Do not relabel zero tested packages as a passing run.

## Fresh replay

[Run 52434434405](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52434434405)
is a dedicated x86-64 job with no package matrix and no apt setup. It uses the
same historically signature-verified development archive digest and unchanged
bundled stable toolchain. Its correctness control is glibc; its two timing
executables are static musl release-safe builds with the same baseline CPU
target. The benchmark verifies identical seeded f64 bit patterns and decimal
inputs, uses one allowed CPU, brackets ABBA/BAAB with independent A/A checks,
and retains all 25 samples per arm in each of 12 process invocations. Report
median paired ratios and A/A dispersion, not a selected best sample. Keep the
ARM64 replay separate; this branch is not evidence of fresh ARM64 qualification.

### Result: 2026-12-29, native Linux x86-64

The [exact revision](https://github.com/joshuarli/big-pile-of-zig/commit/400207d8066abf91cef0c00a9918a158db5411e1)
passed job 162201821718 on Ubuntu 26.04 runner image 20261214.36.1. The two
static musl timing binaries had neither an ELF interpreter nor a needed dynamic
library; compiler binaries and the glibc correctness oracle are separate.
Both benchmark arms verified 100,000 entries, corpus hash
`e45da32d33e70064`, on all 12 invocations.

| f64 metric | Stable ns/value | Development ns/value | Median adjacent A/B speedup | Pair range | Largest A/A ratio departure |
| --- | ---: | ---: | ---: | ---: | ---: |
| Shortest scientific formatting | 65.81 | 47.50 | 1.386× | 1.382–1.390× | 0.94% |
| Parsing the same decimal strings | 47.53 | 39.40 | 1.207× | 1.198–1.221× | 0.05% |

Each process median is computed from all 25 passes. Columns show the median
process median within each arm; the speedup is the median of four ratios of
adjacent process medians. The A/A rows were not used for A/B medians. No sample
was dropped. This is one isolated microbenchmark replay, not a BPOZ/ZXSH
workload speedup, cross-architecture result, or criteria for changing a pin.
The complete ReleaseSafe fixture binary grew from 5,244,624 to 5,771,296 bytes
(+10.0%); this is not a production binary-size measurement.

The glibc oracle reconfirmed the historical counts above; both emitted
210,181 byte-identical output rows with SHA-256
`5d121dd69d3b14792d5e40af370ab1010626d4143b31658bf78de245bdb666f8`.
Fixture source SHA-256:
`646f49612c8297f8b46b9e8224a1154c1b342371527db41e776572be06d736e8`.

The [raw receipts](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52434434405/artifacts/18107808442)
are artifact 18107808442 (12,497 bytes, SHA-256
`4dc7b483309d056e2655f675be8cccf907a2b12716651e8b39c9c4cfc4149997`).
The [complete raw samples](evidence/zig18-float-52434434405.tsv) were also
recovered from the remote job log and saved here for use after the artifact
expires. They include twelve corpus rows and 300 timings in nanoseconds per
100,000 values. Raw TSV SHA-256:
`66c15dd08682bd1482ccd981419e7d38baeeb120b6070fd4fcc7850bd2dbf98c`.

### Result: 2026-12-29, native Linux ARM64

The [exact ARM replay](https://github.com/joshuarli/big-pile-of-zig/commit/86d107dc831267a2460ce12309e3aa6ce067aa87)
passed [job 162205459461](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52435507821/job/162205459461)
on Ubuntu 26.04 ARM runner image 20261213.214.1. The compiler versions, source
fixture, common corpus hash, static-musl timing flags, affinity policy and
all-sample method match the x86 run. The versioned ARM development archive's
historical signature and independently rechecked SHA-256 are architecture-specific.

| f64 metric | Stable ns/value | Development ns/value | Median adjacent A/B speedup | Pair range | Largest A/A ratio departure |
| --- | ---: | ---: | ---: | ---: | ---: |
| Shortest scientific formatting | 53.26 | 34.29 | 1.552× | 1.522–1.554× | 1.13% |
| Parsing the same decimal strings | 41.71 | 33.51 | 1.246× | 1.236–1.252× | 0.09% |

Both glibc oracle arms again emitted 210,181 byte-identical rows with the same
digest as x86; fixed-precision and f80 outcomes also reproduced. Both timing
binaries passed the no-interpreter/no-needed-library check. The ARM ReleaseSafe
fixture grew from 5,108,320 to 5,524,864 bytes (+8.2%).

The [full ARM receipts](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52435507821/artifacts/18109456921)
are artifact 18109456921 (11,991 bytes, SHA-256
`96443e82f6306659b8e8462add1ceea1d77f76d9cedae8f553153758eba8ea95`).
The [raw ARM samples](evidence/zig18-float-52435507821.tsv) were recovered from
the remote job log and retain twelve corpus rows and 300 timings.
Raw TSV SHA-256: `8c1602f6a2e2b017a116848b4bed51c508b9a14a3b386c7e83dbf534632b55d9`.

These results qualify this fixture on the two tested native Linux architectures
only. They do not qualify BPOZ packages, change either production pin, or
establish an end-to-end ZXSH improvement.
