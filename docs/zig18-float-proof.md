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
