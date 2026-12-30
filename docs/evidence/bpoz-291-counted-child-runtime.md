# BPOZ-291 direct counted child runtime

Status: staged source only; no native product claim and no reference or
release changes. Root comparison build/activation is a separate decision.

- Parent source: `8a535ee5fe08b045a84d6b8a999ce2c0fdceb519`.
- Verified prior red: native run `52598992300`, job `162759678729`;
  receipt `18177688467`, SHA-256
  `f94a7fc95080f45c53ce52fa77807cdfb027d51db79da5249cd0a519d3e41167`.
  The actual nested child exits 2 before evaluator entry; no child trace is
  written. Pinned Rust succeeds.
- Sidecar contract: a bounded, one-source AST and actual verified dispatch
  sites must agree in both directions. Statement PCs, conditional branch
  outcomes (including zero opposite outcomes), authored Result propagation,
  checked explicit jobs binding, and actual definition-to-function identity
  are bound independently. Named spreads, dynamic/imported modules, and
  general branch/pipeline coverage remain held.
- Runtime: ordinary trace is unchanged. Child-only Bytes events use the same
  live Trace path as other VM events, including actual worker callbacks.
  Synthetic worker frames are not user procedure entries. A true synthetic
  binding arm is observed after jobs validation, not inferred from job count.
  Static-list collection's identity stage gets an opt-in completion boundary
  rather than a fabricated event pair. Bounded, validated buffers precede
  exclusive-file publication. Parent collector and prepared caches retain
  the original strict v1 plan and its original fingerprint.

## Unchanged oracle and next gate

Use Rust XSH `b2930301`, exact retained binary identity
`f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc`.
First run the unchanged
`tests/xsh/coverage-decisions.xsh::test_nested_coverage_counted_wire_requires_reader_opt_in`
on exact AMD64 static-musl products. Then replay the four frozen inputs under
`apps/zxsh/src/coverage-child-wire-fixture/` (Rust output, inherited
from source `f5255b3e97d42b5a7d1d771a065006c5a2ea9226`). Compare full
row identities and multiplicities (normalize only source path and the optional
verified source digest). Legacy and stale readers retain seven uncounted API
rows; matching counted reader retains two API rows (4+3), the real loop and
try controls, actual proc definition, matched checked binding, stage lifecycle,
and all three logical jobs. Legacy ordering among concurrent jobs is not an
independent identity; preserve local call/result and global lifecycle ordering.
Treat any nonzero status, missing/extra row, or prefix-only receipt as failure.

Independently run the existing exact branch-free child coverage and ordinary
trace/cache regressions. Verify no trace is published without opt-in, and that
unadmitted imports/branches do not execute or publish through this route.
Do not use shell-generated event rows in the proof or weaken the strict parent
decoder. Successful source formatting or the older encoder unit proof are
not the acceptance result.
