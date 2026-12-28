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
