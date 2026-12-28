# Branch-free static module coverage controls

The paired source under `module/fixtures/tests/` requires one executed test,
`probe` defined in both called modules, and a loaded but uncalled fourth
source. The report must attribute each procedure to its own file and must
not invent a hit for the unused module. This is a text-only paired case.
Requesting `--cov-json report.json` with those imports must refuse before
running the case or producing a report, not silently omit import observations.
The separate no-import fixture still pairs text and JSON bytes.

`unmeasured-child-coverage.xsh` is a refusal control, not a matched selection.
Stage it by itself under `tests/`, then run ordinary zxsht test and separately
`zxsht test --cov --cov-json report.json --jobs 1 tests/unmeasured-child-coverage.xsh`.
The coverage run must explicitly refuse before a child executes or publishes a
report. This fixture deliberately uses the ordinary child route, not the
stdin/environment-specific child opcode. Child coverage is still held.

## First oracle run

The first draft of the module witness at `cdd75d29937fb9b7284bf1baac14ee7a2b9a3397`
failed before running any case under the pinned Rust `6aa5a740` reference.
Exit status was 1, with one missing trace, zero observed files out of four,
and 9 executable source lines across four declarations. The checker
reported `check.missing-module-doc` and `check.missing-public-doc` for
`coverage_helper.xsh` (`probe`, original line 1),
`coverage_unused.xsh` (`unused`, original line 1), and
`coverage_outer.xsh` (`probe`, original line 4). The original fixture is
retained in that commit (module source blobs
`1edc15af1cde596acad99f408b217d20a81adbd4`,
`6a239f8b82ca60da362d5beaecb455db6262293b` and
`b01dc311ed460b058a845a9c894a4204a6e2216a`, respectively).
The next revision adds only the required module and public callable docs; it
does not modify the candidate or relax the reference.

## Exact documented-source oracle

The pinned Rust `6aa5a740ab1fb218bad6ec161c96edbfda9d99c8` product
(xsht SHA-256 `0ff6b21691ebf308fc036db54ca31915f60fc1f3eb64af1935e09b4791c7d5ab`)
returned 0 for
`xsht test --cov --cov-json report.json --jobs 1 tests/module-coverage.xsh`
after staging the documented module inputs from `9d563d0f`. One test passed
with one complete trace; all four source files were observed. AST lines were
5/9 (55.5%), with 3/4 procedure entries (75.0%). Helper and outer each
reported 2/3 lines (66.6%) and 1/1 procedures, unused 0/2 lines and 0/1
procedures, and the test source 1/1 line and 1/1 procedure.

`module-coverage-rust-oracle.json` is the unmodified report, SHA-256
`750c062e8a5f51eb1896051bcb9dde644989b0c4bb505e85c167ab6ce8477718`.
Rust links the test to the outer module's import lines 3 and 4 and the root
test's import line 1 in JSON even though none is an executable denominator
line. The verified source-site plan intentionally makes no such JSON claim
until it measures those source actions. This is Rust evidence, not a native
ZXSH pass or promotion.

## Child refusal and Zig parse receipts

The exact ordinary-child witness `unmeasured-child-coverage.xsh` (blob
`4e94dcb1daeddb7aca8b374a78e43b094167cecb`) was staged alone under `tests/`.
The same pinned Rust product exited 0 with one complete parent-test trace.
Its raw JSON SHA-256 was
`1c27f0b67e6da397a2519eaed80bc608802d3e9e053165c1928269bda8781358`.
The report says `unobserved_children_possible: true`; it does not certify
the executed child as covered. It also contains an observed match arm
at the discarded Result binding. ZXSH refuses this child path and refuses
JSON for discarded bindings until their additional observations are measured.

The seven exact Zig file blobs at
`50ef60d311a2d91cb9d88515ee37b06c8d9f225f` all passed pinned `./zig ast-check`.
That syntax receipt is not a native build or a test pairing.
