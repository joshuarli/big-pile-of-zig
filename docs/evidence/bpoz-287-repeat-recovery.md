# BPOZ-287 — removed repeat recovery, inert source-only

The exact historical f08 ERR labels, retained 6aa5/b293 frontier and
actual independent final600 map are reconciled in the adjacent structured
frontier audit. Historical issue #36 had 27 files; final600 all native
IDs pass in 11 of them (363 pass,190 unsupported,3 differ across556);
canonical b293 ERR-labelled 30 paths have 298 pass,243 unsupported,
15 differ and1 spurious across557 IDs. The union is36 paths/659 IDs.
Reuse the already-admitted final600 map, not a fabricated new checker
frontier. Do not close or rewrite the ticket/ratchet on this audit.

## Exact causality

The only nonmatching case in `tests/xsh/repeat.xsh` (14/15 pass on
final600) is the original
`tests/xsh/repeat.xsh::test_repeat_statement_is_rejected_with_the_range_loop_to_write`,
pinned Rust file blob `aef71cec873e21c17d1f0964722b8ee35c75e416`.
Rust b293's syntax parser `src/syntax/parser/sugar.rs` blob
`4e0a42dd6cd11235f1a1b86e8133acb876bda19b` recognizes the complete
obsolete head, parses the expression and block, emits an error, and
keeps a normal range-loop recovery AST (not a supported repeat feature).
Its replacement note trims the rewritten full line and strips exactly
one enclosing balanced pair from the count.

Existing ZXSH `parseRepeat` accepted only the *diagnostic path* for an
immediate Int token, emitted a note using raw leading indentation, and
returned error.Reported so nested old repeat statements were lost.
A composite/parenthesized count instead produced zxsh.unsupported.
Source-only change applies on c71 exact
`c71a4bf5ea37fc099a85fd4ec51b70603d2ee112`, tree
`b0d10ca6e384bb7b41ceb46caac81d64eb5a4b43`.
New parser blob `2c0f2dfbab332671b9e088d9c26422f0bfc6da39` in source `9f88576007d9e7e472cce2dec35d0fd9aa4a06d9`,
tree `6ca5dd4b62769458b173ed4654a412f6484ea6ad`. It consumes the count with the ordinary parser,
reports the same parse error and exact head span/trimmed replacement,
parses the block with existing loop-body recovery and returns only the
canonical range-loop recovery AST. The recorded parse error remains;
no acceptance, execution or language feature is added. Existing
contextual-word recognition, literal stream repeat and old malformed
syntax outside that recognition are unchanged. Checker/runtime untouched.

Two narrow named parser test additions:
- removed repeat reports both exact migration notes and recovers a range tree
- repeat migration trims only one enclosing count pair

The first checks two exact codes/messages/labels/spans/notes, four
retained statements, normal for/range shape and both bodies. The second
checks plain count, one pair, double pair and non-enclosing parentheses.
Do not accept a passing syntax-only parse as qualification.

## Actual old product vs pinned Rust control evidence

Private ordinary finite fixture comparison (no broad graph, no timing):
exact source-bound retained old781 ZXSH SHA
`ec23871d7b4af532b70097ec02b6f75656abce0a6f8505c9b3993235acb8aa65`,
reference b293 Rust XSH SHA
`f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc`.
Six exact source hashes and all raw exit/stdout/stderr bytes in
`bpoz-287-repeat-baseline.json` SHA256
`fed097e09c9deabfc25530607d5d5d3e08acfae5cc915a04a291706a2d26aa38`.
Four negative programs: Rust status2, empty output, 9 exact migration
diagnostics. Old781 status2/empty output, only two migration diagnostics
and six unsupported diagnostics, missing nested inner and retaining
indentation on its one nested migration note. Two positive contextual
identifier/ordinary range and literal repeat-stream cases both products
status0 and equal output (5 newline, empty). No new candidate binary
exists; no claim the repair passes native tests.

Full exact revised parser AST-check with pinned Zig0.17.1 compiler SHA
`54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35`
returned0. New local excerpt format checked, actual linked parser unit
and full product remain unexecuted.

## Next qualification (inert, no activation)

Preserve exact 6,580 existing selection rows (including header) and
six newly appended `local/bpoz287-repeat/...` fixtures. Each exact
negative compares actual Rust status2/empty stdout and diagnostics
including count/message, primary position and trimmed migration note;
do not rely only on the old harness's structural comparator to check
notes. Compare full stderr after only the test fixture source-path
normalization if paths differ. Positive controls must continue to
match exact stdout/status/stderr, including ordinary repeat/times names
and repeat stream stage. Execute both named native parser tests and
the unchanged original 15 `tests/xsh/repeat.xsh` IDs; preserve all14
already-matching outcomes and require the fifteenth test to pass.
Reuse a single eventual combined product graph, not a new graph per
parser leaf. Scope does not overlap tooling's single scanCommand
--accept hunk (separate parser location) or its EOF test append;
coordinator should combine exact independent changes only after review.
No workflow, live PR, production reference or typed state changed.

The remaining unowned BPOZ-287 loop-no-break path is a separate bounded
read-only causal audit: final600 checker-control-flow 6 pass,3 unsupported,
2 differ, including test_loop_no_break_uses_only_reachable_breaks in
pinned c7ec665e source. Old600/current781 already implement LoopReach;
do not infer the entire analysis is absent. Isolate the original ten
checker witnesses and actual first differences before changing any rule.
This repeat source makes no checker changes.
