# Branch-free static module coverage controls

The paired source under `module/fixtures/tests/` requires one executed test,
`probe` defined in both called modules, and a loaded but uncalled fourth
source. The report must attribute each procedure to its own file and must
not invent a hit for the unused module. The same paired run compares JSON
side effects byte for byte.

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
