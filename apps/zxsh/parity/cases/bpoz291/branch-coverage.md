# BPOZ-291 counted statement branch coverage

Actual pinned Rust reference 6aa5a740 was run on the unchanged
`branch-coverage.xsh` staged at `tests/branch-coverage.xsh`.
Both commands exited 0:

- `xsht test --cov --cov-json full.json --jobs 1 tests/branch-coverage.xsh`:
  two complete traces, 5/7 lines, 3/3 procedure entries, branch arms
  `arm:0=1`, `else=1`, start offset 35, end offset 85, line 2.
  Raw JSON SHA-256
  `aadb39610768b63a0b28f69fb68671ebaf98e6b9d0f6115362047b50c6d0aefb`.
- `xsht test --cov --cov-json one.json --jobs 1 --exact-id tests/branch-coverage.xsh::test_true`:
  one complete trace, 3/7 lines, 2/3 procedure entries,
  branch arms `arm:0=1`, `else=0`. Raw JSON SHA-256
  `5de78b227275391cac761d6bc9279cc37f8d9b70adf5aff0f1b5fd9df267125f`.

The repeated-arm control separately distinguishes actual dispatch counts
from boolean coverage: on unchanged `tests/branch-repeat-coverage.xsh`,
`xsht test --cov --cov-json report.json --jobs 1 tests/branch-repeat-coverage.xsh`
actually returned 0 with one complete trace, 6/8 lines, 2/2 procedure
entries, `arm:0=2`, `else=1`, same line 2 and exact offsets 35..85.
Raw JSON SHA-256
`6fc2719aec786cec75f57b923007846a708051eb26723d5f3051784470ab5d94`.
Native repeated-arm execution remains unqualified.

The cumulative candidate reuses the optional counted dispatches already
implemented for the child-source producer. The new source-only sidecar
registers actual distinct nonfolded branch targets; the parent independently
checks the exact condition observation at an IR branch with those two targets
and the exact source span. Per-test source counters are bounded and the
worker sends only branch target counts, not its full native counter array.
The collector validates count/bitmap agreement and adds real 64-bit counts,
not one bit per test. The native terminal report remains unchanged because
the pinned terminal format has no branch section; JSON renders typed arm
counts and the exact source interval.

The first admitted shape is a pure function with a single statement if/else
on its named parameter, each arm a sole explicit simple return. Failed,
skipped, timed-out or canceled branch runs, folded/empty/shared targets,
other branching constructs and branches in child scripts remain
unsupported. The synthetic multiplicity and malformed-vector tests validate
protocol semantics independently, not actual execution.

This branch is a cumulative source checkpoint: it includes the child-parent
coverage candidate and must pass the exact complete native app and paired
gates. It is not a production promotion or complete branch coverage claim.
