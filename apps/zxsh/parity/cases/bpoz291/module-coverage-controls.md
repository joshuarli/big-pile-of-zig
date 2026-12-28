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
