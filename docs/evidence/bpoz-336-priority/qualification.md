# BPOZ-336 borrowed priority heap qualification (HOLD)

Source candidate `4789de92adea70ceeb54779aaed5488b1210a2c7` is unchanged
from the initial 57-line subtraction, exact blob
`3a1668e6c6ea8839328106f3342c433da9805466`.
Baseline `7abd9d1b394a548e29559d563f3f44bd406c757c` exact file blob
`de70ef9656504f70add25779bd704389a17d73a4`.

Native Linux x86-64 static musl, pinned Zig 0.17.1 launcher, verified
payload tree SHA-256
`aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`.
This is exact focused payload verification, not a bundled archive reinstall.
Candidate source passed pinned format and actual ziglint 0.9.0 exit 0.

The first independent oracle tried zero-capacity mutation not supported by
the incumbent. Both baseline and candidate refused to compile:
baseline `buffer[0]` on empty array; candidate attempted increment of u0.
Preserved in `first-test.log`. Corrected the harness only (blob
`3a189ff0be4fd6940b9f246846f5f374471b59b6`) to test zero-capacity
representation/count and four nonzero capacities' behavior, both ordering
directions. No source relaxation or candidate change.

ReleaseSafe parity passed all 19 tests: 9 baseline, 9 candidate, and
one independent 32,768-operation control covering exact heap storage,
distinct tied IDs, returned results, comparator call sequence and live
count, min/max heap invariants, layout, and move semantics. Both compiled
executables were static x86-64 ELF. Exact SHA-256:

```text
a4235511c8771136edcbf2a617740741b23cc65e194f92ef73fc48eff4a8ad17  parity-test
83e474e44e114f4c61f9e6c909c06aeb2639ec1d051c50243c595b96c14e97c6  heap-bench
```

## Matched performance measurements

Measured the shared ReleaseFast executable in one coordinator-exclusive
slot with no concurrent compiler or lane timing process. Calibrated to
at least 0.55 seconds baseline CPU; then used four balanced A/B pairs
and two same-product A/A pairs per workload, exact digests required.
Raw calibrated and paired process CPU/wall samples in `measure.json`.

| Workload | Iterations | Median CPU candidate/base | Worst A/A noise | Digest parity |
| --- | ---: | ---: | ---: | --- |
| push/pop | 16,000,000 | 0.97515 | 14.206% | exact |
| update | 16,000,000 | 1.16712 | 18.191% | exact |
| mixed | 32,000,000 | 0.97287 | 59.683% | exact |
| existing stdx 256-capacity, 32-item push/pop | 1,920,000 bursts | 1.08384 | 26.538% | exact |

A/A noise overlaps every median effect. Update candidate is slower on
all four A/B pairs (ratios 1.454, 1.034, 1.203, 1.131), so the trend
is adverse even though not robust against this host's noise. No performance
win or regression rate is established; do not merge merely for LOC.

## Generated code review (actual ReleaseFast benchmark)

Using shared binary's symbol table and dispatch call sites, baseline and
candidate specialized run symbols are respectively 23/24 (push/pop),
25/26 (update), 27/28 (mixed), and 29/30 (existing workload).
The dispatch compares the 8-byte literal "baseline" before calling odd
symbols and the 9-byte literal "candidate" before calling even symbols.
Symbol sizes in bytes:

| Workload | Baseline | Candidate |
| --- | ---: | ---: |
| push/pop | 997 | 885 |
| update | 1029 | 981 |
| mixed | 1523 | 1392 |
| existing | 487 | 471 |

These are specialized benchmark function sizes, not full product or
library binary savings. `update-disassembly.txt` records actual two
functions. The void-context comparator and the borrowed std view are
inlined, not indirect or copied objects. Both use 0x408 stack frame and
the same three-instruction linear search (`cmp`, incrementing `lea`,
`jne`), with no extra comparator call. The candidate's standardized
usize-index siftDown retains a `test/js` overflow guard on child
position that the compact-index incumbent eliminates. That is a plausible
small extra instruction/branch cost, not a measured causal explanation.
A specialized update fallback would retain the original sift logic and
undermine the purpose of the subtraction; no speculative variant tested.

**Disposition:** held, separate WIP, no new production PR or merge. Keep
incumbent until a quieter dedicated host reruns the exact paired workloads
and independently qualifies performance. Do not weaken comparator
observation or the inline-storage contract to make the test pass.
