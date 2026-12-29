# BPOZ-291 test-only coverage source sites

The source-site planner is separate from serialized instructions, the verifier
and the prepared cache. A coverage-enabled test preparation records the real
dispatch PC and original source span; it does not alter instruction
checkpoints, deadlines, hook handling or ordinary execution.

The exact `coverage_sites.zig` blob
`9bb77ac9e229fba1f26c04223e7ceab814ec0634` and `source.zig` blob
`060555f25856acf3a21b6f0733771bf4fb2c5168` passed four focused tests and
`./zig fmt --check coverage_sites.zig` via pinned Zig launcher
`bc758a6e` with the 0.17.1 Linux x86-64 musl payload SHA-256
`aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`.
The tests cover deterministic deduplication retaining distinct spans, sparse
PC masks, rejection of invalid sites, source scalar offsets, and changed
imports, load order or PCs producing a different coverage identity.

These are source-site unit tests, not evidence that a full zxsht binary or
any module coverage case has qualified. Branch outcomes, child script
coverage, dynamic module coverage and cache changes are not part of this step.
