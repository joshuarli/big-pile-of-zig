# BPOZ-305: compare/branch executor, held experiment

Parent: the six-source recognition proof at `037e6918716fc31d278679d8ce4b94fe76d73468`. This branch is a local opt-in execution experiment for the single Int compare/branch motif, not product integration. No CLI enables it, no release/pin/ratchet change, no benchmark.

## Design and boundary preservation

The canonical preamble is shared: ordinary dispatch and both original PCs of a selected group call the same `beginInstruction`. This includes all original wait/stop/hook checks, worker-stop check, coverage and trace hooks, deadline and statement checks, and PC advance. A source comparison against the parent confirms the preamble's existing statements are unchanged except union-return wrapping, indentation and proof observations. The grouped comparison invokes the existing Int equality/order functions on real slots. Branching invokes the same helper as the ordinary branch arm. After the first row, the second original preamble may return an ordinary Step or error; if it returns a ready instruction but the region no longer qualifies, that instruction enters the generic dispatch without running its preamble again. Plans borrow original immutable IR without allocation, are examined once per root invocation, and select only one natural-loop compare header. There is no per-iteration IR scan, duplicated scalar arithmetic, cache schema or PC model.

The proof-only host switch is unset by default; trace, coverage, script-host, module, worker and other nonplain contexts stay canonical. The indexed workload deliberately stays canonical because its backedge targets a global load rather than the compare motif; this tranche does not attempt optional-path fusion. No whole-program or native release qualification is implied.

## Native narrow differential

Pinned source unchanged outside experimental eval seam and tests. Both arms use the same canonical shared preamble (disabled vs enabled opt-in on the same native build; not independently compiled pre-change shipping product). Source fixtures are the archived originals recovered by the preceding proof. The direct/indexed Bytes inputs are a new explicit 64-byte synthetic vector (63 bytes of value 100, one of value 21) matching 6321, not the historical binary input.

| Case | Completed compare groups, ON | Result |
| --- | ---: | --- |
| Archived range 64 | 65 | equal status/output/PC+cleanup transcript |
| Archived range 4096 | 4097 | equal status/output/PC+cleanup transcript |
| Archived direct Bytes 64 | 65 | equal status/output/PC+cleanup transcript |
| Archived indexed Bytes 64 | 0 | canonical path and optional success arm |
| Empty direct Bytes, failing assertion | 1 | equal failure/status/diagnostic/PC transcript |
| Signal injected at checkpointed second PC | 0 (one started) | equal nonzero outcome and attempted/ready PCs |
| Coverage-enabled range | 0 | identical coverage bitmap |
| Exhaustive runtime allocator failure sweep | no extra planner allocation | separate both-arm checkAllAllocationFailures passes |
| Already-expired inherited deadline at checkpointed second PC | 0 (ON one started) | both return WithinExpired at unchanged branch PC |

Both arms' runtime allocator accounting (allocations, reallocations, frees, bytes, live and peak) agrees on compared cases. The deadline witness uses manually injected inherited deadline on a private root Machine and tests exact preamble/PC, not a native worker/caller deadline or its full unwind. Interrupt injection uses the actual shutdown recorder before the branch checkpoint; test additionally exercises host drive and compares final status. Cleanup depth is part of every observed attempted/ready PC, not a demonstration of arbitrary defer/hook/worker contexts. This scope deliberately excludes them. Indexed absent option path and broader trace differential are still future work.

Reproduction (Linux AMD64, pinned Zig 0.17.1):
```sh
cd apps/zxsh
../../zig build test-scalar-executor -Dtarget=x86_64-linux-musl -Doptimize=Debug -j1
```

Build and direct replay **7/7** (six named and one anonymous). Source eval.zig SHA-256 `d7b64df09db97781b0ec206e7d1415f46f5b3716c172682436e8f451d2091272`; scalar_plan_executor_test.zig SHA-256 `a1c5d8a85734c91a7e4b14f349958d9940792f3249caa63fafc37be10e510356`. Test ELF 172,892,354 bytes, SHA-256 `3dae301c10561b01977dfc17d0b562d194518b54542764c7ff4fbfe68cedb153`; ELF64 AMD64 static, no interpreter or DT_NEEDED. Compiler/archive pins unchanged from source-admission proof. Direct replay output is in [native receipt](bpoz-305-scalar-compare-executor.txt).

**Hold:** no timing or product activation. Independent review against the exact current semantic integration head, matched native shipping-product controls (including trace, deadline/cancellation/cleanup and worker gates, plus no-change behavior under disabled probe), and admitted quiet timing remain necessary. No claim that extracting the shared preamble is free, or that any previous HOLD_HOST candidate was improved.
