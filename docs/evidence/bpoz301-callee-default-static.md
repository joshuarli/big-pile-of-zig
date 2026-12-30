# BPOZ-301: callee-owned static default expressions
Source-only candidate based on `8a535ee5fe08b045a84d6b8a999ce2c0fdceb519` (tree
`6353c5978e379b8794eca718a73598ce910bb556`). No pin, inventory, ratchet, release,
or live integration change. This tranche covers non-generic, statically bound
pure/proc defaults whose expressions fit the closed leaf/collection/checked
list-get or integer-parse path. All runtime initializers of a moved declaration
move together. Prepared UInt, complex/control/recursive and other initializer
paths remain on their prior route, as do erased callable and dynamic module
argument binding. Do not equate this tranche with general default closure.

The direct caller snapshots written operands in source order and performs
supplied-slot guards before entering the actual function. It carries omitted
operands as `ir.none`, not as an initialized Null value. The reused presence
branch executes inside that call frame (after any frame scope entry), skips
supplied parameters, initializes omitted typed parameters, and falls through
to the same body. The verified boundary checks body-only captures after an
omission, while globals read only by defaults retain checked access at their
source sites. This inherits the ordinary evaluator failure path, trace frame,
Result observation and allocation/unwind logic, not a reconstructed diagnostic.

The verifier requires ordered entry-only initializer blocks, the boundary and
definite parameter initialization, no backward entry from the body, and no
missing required operand. Cache schema 9 rejects older images. Stream default
emission, presence and pull remain on the pre-existing cursor path.

## Exact remaining-three replay
Run 52598992300 job 162759678729 restored product 18177965097 and b293
`b29303014216eda9e3ec3625f37d1b89d9003c34` without rebuilding. Independently
downloaded artifact 18177688467: 13,497 bytes, 19 member CRCs checked, SHA-256
`f94a7fc95080f45c53ce52fa77807cdfb027d51db79da5249cd0a519d3e41167`.
All three pinned reference outcomes passed. Unmodified core candidate:
- `coverage-decisions.xsh::test_nested_coverage_counted_wire_requires_reader_opt_in`:
  unsupported; branch-free child proof refused.
- `in-place-error-parity.xsh::test_method_failure_in_enclosing_expressions`:
  differ; correct list failure and origin, missing actual `proc read` frame.
- `tooling-test.xsh::test_runner_cov_exact_prints_coverage_sections`:
  isolated unsupported; unlike full-file predecessor final600 differ, no
  sibling interaction in this selection. Neither scratch nor coverage is closed.

The 37 prior raw b293 inputs/outputs/statuses were independently re-hashed
against `9e3a9ce7573e6cc4da5c24aa3638ad1b32740603` and match (16 status0,
4 status2, 17 status3). Five additional actual pinned b293 witnesses use
the new unit source cases; the Rust executable SHA-256 was
`f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc`.
Original eager witness returned 3, no stdout, origin `t.xsh:1:23-1:34`,
frame `proc read at t.xsh:2:9-2:15`. Observed Err printed
`list index 2 is out of bounds` and returned 0. Named supplied argument printed
`7`; explicit Null and required+omitted parameter controls returned 0, both
without output. Only executable identity differs in the intended diagnostic
comparison; spans, status, call path and message are exact.

Pinned Zig 0.17.1 executable SHA-256
`54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35`
ran ast-check and parsed formatter input for all six changed source files.
No native candidate compile/run is claimed. Additive verifier mutations and
runtime allocation-fault sweep are present but **not executed**. Next:
bounded native unit proof (new static cases, existing fused-body, verifier
stream-default, capture ordering, recursive-default and prepared-cache tests);
then re-observe the unchanged upstream exact ID on an independently bound
product with the frozen reference. No release or acceptance exception.

#212 and scratch evaluator launch/argv changes are outside the touched
ordinary call, frame, stream presence and capture code. Pattern lowering
changes are outside these call/default routines; additive test EOF hunks
may need manual combination. BPOZ-339's one prepared-cache manifest-line
change is separate from the schema header and must be retained when combined.
