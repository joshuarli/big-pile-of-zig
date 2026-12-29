# BPOZ-291 written structural grep and refactor

This isolated candidate starts from the same experimental source as the
actual diagnostic binaries, commit 5ede56077bb4ad90232b7aa54f4775842647c6e4, tree d5a3d6c3f37fd27343eae4118609bed160ac7480.
No canonical pin or ratchet changes. It replaces the expression matcher
with a testable AST-only leaf, keeping the existing search discovery and
command entrypoint. No parser/checker/runtime changes.

The exact actual reference test source (both b293 and canonical 6aa5)
is tests/xsh/grep-tool.xsh blob b09d01e7f91157b95a245ba535e773ab1e65aab0.
Pinned published b293 grep implementation blob
549ed3736a8451d62c12e7a27bf2b2b23218f32d.

The archived oracle.json is the unmodified output of 204 isolated
syntax-only commands across 28 fixtures (grep, dry-run and scratch
refactor), three real products. SHA-256:
8ff04c2a5c903ecdce80cdd978c8c1cd43547e6c7ff439efc442c954e1b22012.
Git blob 75e7e35bedf572cb2fa4c15c2b53d2600d3ab2ea.
The exact products' hashes, fixture source, argv, stdout/stderr/status,
output byte hashes and post-command file bytes are embedded. No workload
was executed as a script. The old diagnostic incorrectly returns three
matches vs two for list plain item and three vs one for plain call
argument; splicing must not disappear when a metavariable binds.
The fresh diagnostic is not byte-identical to the previous observed
candidate-second product: it is a diagnostic, not ratchet qualification.

The implementation restores written argument order across the separate
parser positional and named arrays; distinguishes named labels,
ordinary arguments, positional splices, and named spreads; preserves
guarded selectors and exact missing slice endpoints, static record
labels vs paths vs computed map keys, and record shorthand vs explicit
field. Repeated metavariables compare target source bytes. Admits
single-expression capture and lexical context. Unmeasured resource scope,
value-pipeline explicit hole identity, arbitrary pattern aliases and
complex block forms remain outside this tranche.

The replacement leaf preserves the pinned asymmetry: records and calls
substitute children, selector/list/capture fallback retains template
source. Call/guarded selector dry-run pretty-printer normalization vs
installed formatting still has a separate discrepancy (see actual
oracle guarded-method and positional-spread rows); this candidate does
not claim full refactor parity. Existing retry/pattern-test renderer is
kept. Full native matcher+parser+search+refactor replay outstanding;
unit controls in the AST-only leaf establish data-structure behavior,
not CLI qualification. No unsupported rows are promoted yet.

## Frozen integrated controls

Actual b293 and 6aa5 agree for all 68 operations: status, exact stdout,
stderr and resulting fixture bytes. Prior diagnostic agrees on only
3/68 (guarded-method grep, named-spread-operand grep and invalid
record-colon-pun). The committed integrated test inside xsht_grep.zig
replays all 28 patterns (including the invalid case), exact line numbers,
and the expected applied bytes from all 20 actual refactor cases.
It deliberately does not equate the old source-edit display bytes with
the pinned pretty-printer (notably @(...), guarded receiver parentheses).
This is a frozen future native integration gate, not an executed result.
The archived report remains the full exact CLI oracle for a real binary
paired replay.

## Focused actual native evidence

Pinned Zig 0.17.1 Linux x86-64 musl payload SHA-256
aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051.
Exact AST-only matcher blob 53aa588210c761cb677d5425bdca4b23c519d928
passed `zig test xsht_grep_match.zig -O ReleaseSafe -target x86_64-linux-musl`
with isolated caches. Actual test log SHA-256
b51555e57ae458c47b5ed1502e8e99471375259ce28babcad0615fdb722249a7:

```
1/5 xsht_grep_match.test.written argument order and splice identity are distinct...OK
2/5 xsht_grep_match.test.metavariable repetition uses byte identity, not numeric equivalence...OK
3/5 xsht_grep_match.test.guarded selector, spliced list and record label identity...OK
4/5 xsht_grep_match.test.replacement recursively expands record values but preserves selector surface...OK
5/5 source.test.scalar offsets agree with decoding from either end...OK
All 5 tests passed.
```

Exact dependency Git blobs ast d02466868c6cd583533455c98a1efe6ecf7434ce,
ir d9291f818e9e2ae2e08e9eb478828042a70813b0,
types 3c0a3dbd8af8b3bb9e9d7121c6e15e1ae8dfca20,
source 060555f25856acf3a21b6f0733771bf4fb2c5168,
cli_form 72d966a7f200837192bb3290941de6aa70cb7f7f and
cli 2541d9118df496b799662b9c3f77c04a0c182685.
Matcher pinned ast-check/fmt both passed. Adapter exact original
b87c3ff1cf9d28bfb5fa623e115fb68f97877834 passed pinned ast-check;
the exact formatter output 34b3549362ec4e43d83c90fffc49687df0e6127a
is now committed (whitespace only in generated frozen controls).
No integrated parser or CLI run on the new candidate; the 28/20
frozen assertions are not yet executed. This is not a ratchet,
production or full native app qualification.
