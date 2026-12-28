# BPOZ-291: bounded source coverage witness

Stage `source-coverage.xsh` (the explicit-return witness) unchanged as `tests/source-coverage.xsh` in
an otherwise empty working tree. These observations are for Linux x86-64
musl Rust reference products, not a native ZXSH qualification.

| Rust XSH revision | xsht SHA-256 |
| --- | --- |
| `6aa5a740ab1fb218bad6ec161c96edbfda9d99c8` (current compatibility ref) | `0ff6b21691ebf308fc036db54ca31915f60fc1f3eb64af1935e09b4791c7d5ab` |
| `b29303014216eda9e3ec3625f37d1b89d9003c34` (refresh candidate) | `8083ce60ddf32bf51e7036a4b2a30a996f99e1eebede9d4e1d82bdfced582fa7` |

Both commands below produced the same coverage text on both references.
The paired runner compares that text and status, ignoring only its existing
per-case result timing and ordering differences.

- `xsht test --cov --jobs 1 tests/source-coverage.xsh`: exit 0, 2
  complete traces. One observed file, AST source lines 4/7 (57.1%),
  procedures 3/4 (75.0%). Lines-basis totals 0/0 (n/a).
- `xsht test --cov --jobs 1 --exact-id tests/source-coverage.xsh::test_measured`:
  exit 0, 1 complete trace. One observed file, AST source lines 3/7
  (42.8%), procedures 2/4 (50.0%). Lines-basis totals 0/0 (n/a).

The current compatibility reference also exited 0 with identical coverage text
after adding `--cov-json report.json` to the first command. The JSON file
SHA-256 is `5a15a436bb0b50ca6b32deb62d8a720d271c5e144f813bdd171f30249c71bd8c`.
Its executable line numbers are 2, 3, 4, 7, 8, 11 and 15;
`test_measured` observed lines 2, 3 and 11; `test_assert_only` observed
line 15. It reports both traces complete and no unavailable sources.
The paired case compares the produced file as well as stdout and status.

The source contains no modules, child scripts, coverage configuration or branch
sites. This witness neither qualifies those cases nor advances the Buildlib
coverage-dependent promotion gate.

The exact earlier input is retained as `source-coverage-implicit-tail.xsh`.
With an initializer followed by an implicit value tail, current lowering
does not mark the tail with a checkpoint; the narrow collector refuses the
ambiguous mapping rather than guessing a hit. Do not add that input to the
matched selection until it has direct source-site instrumentation. The two
Rust reference products produced the same coverage text for both inputs,
and the pinned canonical JSON hash above is unchanged.
